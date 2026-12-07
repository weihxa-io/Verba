import Foundation

/// 自定义工具仓库：持久化用户自建工具，暴露给模型，并负责 HTTP / 本地命令的执行。
@MainActor
final class CustomToolStore: ObservableObject {
    static let shared = CustomToolStore()

    @Published private(set) var tools: [CustomTool] = []
    /// HTTP 工具总开关
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }
    /// 本地命令工具总开关（默认关）
    @Published var allowShell: Bool {
        didSet { UserDefaults.standard.set(allowShell, forKey: Self.shellKey) }
    }

    private static let enabledKey = "customtools.enabled"
    private static let shellKey = "customtools.allowShell"
    private var saveTask: Task<Void, Never>?

    private init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        allowShell = UserDefaults.standard.object(forKey: Self.shellKey) as? Bool ?? false
        load()
    }

    // MARK: - 暴露给模型

    var toolDefinitions: [ToolDefinition] {
        guard isEnabled else { return [] }
        return tools
            .filter { $0.enabled && ($0.kind == .http || allowShell) }
            .map { tool in
                ToolDefinition(name: tool.exposedName,
                               description: tool.description.isEmpty ? tool.name : tool.description,
                               parameters: schemaValue(tool.parametersSchema))
            }
    }

    func isCustomTool(_ name: String) -> Bool {
        tools.contains { $0.exposedName == name }
    }

    // MARK: - 执行

    func callTool(exposedName: String, argumentsJSON: String) async -> String {
        guard let tool = tools.first(where: { $0.exposedName == exposedName }) else {
            return String(format: L("未找到自定义工具：%@"), exposedName)
        }
        guard tool.enabled else { return String(format: L("自定义工具《%@》已停用。"), tool.name) }
        let args = ToolArguments.object(argumentsJSON)
        switch tool.kind {
        case .http:
            guard isEnabled else { return L("HTTP 自定义工具未启用。") }
            return await runHTTP(tool, args: args)
        case .shell:
            guard allowShell else { return L("本地命令工具未启用（可在「工具」中开启）。") }
            return await runShell(tool, args: args)
        }
    }

    private func runHTTP(_ tool: CustomTool, args: [String: Any]) async -> String {
        let urlString = substitute(tool.urlTemplate, args: args)
        guard let url = URL(string: urlString) else { return String(format: L("URL 无效：%@"), urlString) }
        var request = URLRequest(url: url)
        request.httpMethod = tool.method.isEmpty ? "GET" : tool.method.uppercased()
        request.timeoutInterval = 30
        for (key, value) in tool.headers {
            request.setValue(substitute(value, args: args), forHTTPHeaderField: key)
        }
        let method = request.httpMethod
        if method != "GET", method != "HEAD", !tool.bodyTemplate.isEmpty {
            request.httpBody = substitute(tool.bodyTemplate, args: args).data(using: .utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let body = String(decoding: data, as: UTF8.self)
            let clipped = body.count > 8000 ? String(body.prefix(8000)) + "\n…（已截断）" : body
            return "HTTP \(status)\n\(clipped)"
        } catch {
            return String(format: L("HTTP 请求失败：%@"), error.localizedDescription)
        }
    }

    private func runShell(_ tool: CustomTool, args: [String: Any]) async -> String {
        let argsList = tool.argsTemplate.map { substitute($0, args: args) }
        let allowed = await ToolConfirmation.shared.request(
            title: L("运行自定义命令"),
            message: String(format: L("即将执行：\n\n%@ %@\n\n该命令会在本机执行，请确认来源可信。"), tool.command, argsList.joined(separator: " ")),
            confirmTitle: L("运行")
        )
        guard allowed else { return L("已取消运行。") }
        let command = tool.command
        let output = await Task.detached(priority: .userInitiated) {
            Self.runProcess(command: command, args: argsList)
        }.value
        VerbaLog.tools.notice("自定义命令 \(tool.name, privacy: .public)")
        return output
    }

    nonisolated private static func runProcess(command: String, args: [String]) -> String {
        let process = Process()
        if command.hasPrefix("/") {
            process.executableURL = URL(fileURLWithPath: command)
            process.arguments = args
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [command] + args
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return String(format: L("命令启动失败：%@"), error.localizedDescription)
        }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: killer)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = text.count > 8000 ? String(text.prefix(8000)) + L("\n…（已截断）") : text
        return clipped.isEmpty
            ? String(format: L("命令执行完成（退出码 %d，无输出）"), process.terminationStatus)
            : String(format: L("退出码 %d：\n%@"), process.terminationStatus, clipped)
    }

    private func substitute(_ template: String, args: [String: Any]) -> String {
        var result = template
        for (key, value) in args {
            let string = (value as? String) ?? "\(value)"
            result = result.replacingOccurrences(of: "{\(key)}", with: string)
        }
        return result
    }

    private func schemaValue(_ text: String) -> JSONValue {
        guard let data = text.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return .object(["type": .string("object"), "properties": .object([:])])
        }
        return value
    }

    // MARK: - 增删改

    func add(_ tool: CustomTool) { tools.append(tool); sortAndSave() }
    func update(_ tool: CustomTool) {
        guard let index = tools.firstIndex(where: { $0.id == tool.id }) else { return }
        tools[index] = tool
        sortAndSave()
    }
    func remove(_ id: UUID) { tools.removeAll { $0.id == id }; sortAndSave() }

    // MARK: - 持久化

    private static func fileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("customtools.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL()),
              let decoded = try? JSONDecoder().decode([CustomTool].self, from: data) else { return }
        tools = decoded
    }

    private func sortAndSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(tools) else { return }
            let url = Self.fileURL()
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}
