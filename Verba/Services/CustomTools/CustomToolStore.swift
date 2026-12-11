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

    func callTool(exposedName: String, argumentsJSON: String, context: ToolContext) async -> String {
        guard let tool = tools.first(where: { $0.exposedName == exposedName }) else {
            return String(format: L("未找到自定义工具：%@"), exposedName)
        }
        guard tool.enabled else { return String(format: L("自定义工具《%@》已停用。"), tool.name) }
        let args = ToolArguments.object(argumentsJSON)
        switch tool.kind {
        case .http:
            guard isEnabled else { return L("HTTP 自定义工具未启用。") }
            return await runHTTP(tool, args: args, context: context)
        case .shell:
            guard allowShell else { return L("本地命令工具未启用（可在「工具」中开启）。") }
            return await runShell(tool, args: args, context: context)
        }
    }

    /// 编辑器「测试」用：按当前配置发一次请求（无工作区上下文）；args 由编辑器按 Schema 提供
    func testHTTP(_ tool: CustomTool, args: [String: Any]) async -> String {
        await runHTTP(tool, args: args, context: .none)
    }

    // MARK: - HTTP

    private func runHTTP(_ tool: CustomTool, args: [String: Any], context: ToolContext) async -> String {
        var missing = Set<String>()
        let urlString = substitute(tool.urlTemplate, args: args, cwd: nil,
                                   workspace: context.workspaceRoot, home: NSHomeDirectory(),
                                   missing: &missing, encodeValues: true)
        if !missing.isEmpty { return missingSecretMessage(missing) }
        let leftover = Self.leftoverParams(urlString)
        if !leftover.isEmpty { return missingParamsMessage(leftover) }
        guard let url = URL(string: urlString), !urlString.isEmpty else {
            return String(format: L("URL 无效：%@"), urlString)
        }

        var request = URLRequest(url: url)
        request.httpMethod = tool.method.isEmpty ? "GET" : tool.method.uppercased()
        request.timeoutInterval = 30
        for (key, value) in tool.headers {
            request.setValue(substitute(value, args: args, cwd: nil,
                                        workspace: context.workspaceRoot, home: NSHomeDirectory(), missing: &missing),
                             forHTTPHeaderField: key)
        }
        if !missing.isEmpty { return missingSecretMessage(missing) }
        let method = request.httpMethod
        if method != "GET", method != "HEAD", !tool.bodyTemplate.isEmpty {
            request.httpBody = substitute(tool.bodyTemplate, args: args, cwd: nil,
                                          workspace: context.workspaceRoot, home: NSHomeDirectory(), missing: &missing)
                .data(using: .utf8)
            if !missing.isEmpty { return missingSecretMessage(missing) }
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let raw = String(decoding: data, as: UTF8.self)
            return renderHTTP(status: status, raw: raw, tool: tool)
        } catch {
            return String(format: L("HTTP 请求失败：%@"), error.localizedDescription)
        }
    }

    private func renderHTTP(status: Int, raw: String, tool: CustomTool) -> String {
        let limit = max(200, tool.responseLimit)
        let path = tool.responsePath.trimmingCharacters(in: .whitespaces)
        var bodyText = raw
        var note = ""
        if !path.isEmpty {
            if let json = try? JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8)),
               let extracted = Self.extract(json, path: path) {
                bodyText = extracted
            } else {
                note = "\n" + String(format: L("（未匹配响应路径 %@，已返回原始响应）"), path)
            }
        }
        let clipped = bodyText.count > limit ? String(bodyText.prefix(limit)) + "\n…（已截断）" : bodyText
        return "HTTP \(status)\(note)\n\(clipped)"
    }

    // MARK: - 本地命令

    private func runShell(_ tool: CustomTool, args: [String: Any], context: ToolContext) async -> String {
        let home = NSHomeDirectory()
        let workspace = context.workspaceRoot

        // 工作目录解析
        var cwd: URL
        switch tool.workingDirMode {
        case .followWorkspace:
            cwd = workspace ?? URL(fileURLWithPath: home)
        case .home:
            cwd = URL(fileURLWithPath: home)
        case .fixed:
            let fixed = (tool.fixedWorkingDir as NSString).expandingTildeInPath.trimmingCharacters(in: .whitespaces)
            if fixed.isEmpty {
                cwd = URL(fileURLWithPath: home)
            } else {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: fixed, isDirectory: &isDir), isDir.boolValue else {
                    return String(format: L("工作目录不存在：%@"), fixed)
                }
                cwd = URL(fileURLWithPath: fixed)
            }
        }

        // 模型指定目录：有工作区时必须落在工作区内
        if let dirArg = args["dir"] as? String, !dirArg.isEmpty {
            let resolved = URL(fileURLWithPath: (dirArg as NSString).expandingTildeInPath).standardizedFileURL
            if let ws = workspace {
                let wsPath = ws.standardizedFileURL.path
                guard resolved.path == wsPath || resolved.path.hasPrefix(wsPath + "/") else {
                    return String(format: L("目录 %@ 不在工作区内，已拒绝。"), resolved.path)
                }
            }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue else {
                return String(format: L("目录不存在：%@"), resolved.path)
            }
            cwd = resolved
        }

        var missing = Set<String>()
        let resolvedArgs = tool.argsTemplate.map {
            substitute($0, args: args, cwd: cwd, workspace: workspace, home: home, missing: &missing)
        }
        if !missing.isEmpty { return missingSecretMessage(missing) }

        let executable: URL
        let finalArgs: [String]
        let display: String
        if tool.useShell {
            let cmdLine = substitute(tool.command, args: args, cwd: cwd, workspace: workspace, home: home, missing: &missing)
            if !missing.isEmpty { return missingSecretMessage(missing) }
            let full = ([cmdLine] + resolvedArgs).filter { !$0.isEmpty }.joined(separator: " ")
            executable = URL(fileURLWithPath: "/bin/bash")
            finalArgs = ["-lc", full]
            display = full
        } else if tool.command.hasPrefix("/") {
            executable = URL(fileURLWithPath: tool.command)
            finalArgs = resolvedArgs
            display = ([tool.command] + resolvedArgs).joined(separator: " ")
        } else {
            executable = URL(fileURLWithPath: "/usr/bin/env")
            finalArgs = [tool.command] + resolvedArgs
            display = ([tool.command] + resolvedArgs).joined(separator: " ")
        }

        if !ToolConfirmation.shared.isApproved(tool.exposedName) {
            let allowed = await ToolConfirmation.shared.request(
                title: L("运行自定义命令"),
                message: String(format: L("即将在 %@ 执行：\n\n%@\n\n该命令会在本机执行，请确认来源可信。"), cwd.path, display),
                confirmTitle: L("运行"),
                toolName: tool.exposedName
            )
            guard allowed else { return L("已取消运行。") }
        }

        let timeout = tool.timeout > 0 ? TimeInterval(tool.timeout) : 60
        let output = await WorkspaceShell.run(executable: executable,
                                              arguments: finalArgs,
                                              directory: cwd,
                                              displayDirectory: cwd.path,
                                              displayCommand: display,
                                              timeout: timeout)
        VerbaLog.tools.notice("自定义命令 \(tool.name, privacy: .public)")
        return output
    }

    // MARK: - 占位符替换

    private func missingSecretMessage(_ names: Set<String>) -> String {
        String(format: L("缺少密钥：%@（请在「自定义工具 → 密钥」中配置）"), names.sorted().joined(separator: ", "))
    }

    private func missingParamsMessage(_ names: Set<String>) -> String {
        String(format: L("缺少参数：%@（请检查工具的 JSON Schema 与模型传参）"), names.sorted().joined(separator: ", "))
    }

    /// URL 中参数值的可编码字符集（仅保留 unreserved，避免空格/中文/&/= 破坏查询串）
    private static let urlValueAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

    /// 依次替换：`{{secret:名称}}`、`{{workspace}}`、`{{cwd}}`、`{{home}}`、模型参数 `{名称}`
    /// - Parameter encodeValues: 为真时对参数值做百分号编码（用于 URL）
    private func substitute(_ template: String,
                            args: [String: Any],
                            cwd: URL?,
                            workspace: URL?,
                            home: String,
                            missing: inout Set<String>,
                            encodeValues: Bool = false) -> String {
        var result = template
        result = Self.replaceSecrets(result, missing: &missing)
        result = result.replacingOccurrences(of: "{{workspace}}", with: workspace?.path ?? "")
        result = result.replacingOccurrences(of: "{{cwd}}", with: cwd?.path ?? "")
        result = result.replacingOccurrences(of: "{{home}}", with: home)
        for (key, value) in args {
            var string = (value as? String) ?? "\(value)"
            if encodeValues {
                string = string.addingPercentEncoding(withAllowedCharacters: Self.urlValueAllowed) ?? string
            }
            result = result.replacingOccurrences(of: "{\(key)}", with: string)
        }
        return result
    }

    // MARK: - Schema 辅助（测试 / 缺参校验）

    private static let leftoverRegex = try? NSRegularExpression(pattern: "\\{([A-Za-z0-9_]+)\\}")

    /// 文本中残留的 `{参数名}`（未被替换）——说明缺少对应参数
    static func leftoverParams(_ text: String) -> Set<String> {
        guard let regex = leftoverRegex else { return [] }
        let ns = text as NSString
        var out = Set<String>()
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges > 1 {
            out.insert(ns.substring(with: m.range(at: 1)))
        }
        return out
    }

    /// 解析 Schema 中的参数名（properties 键）
    static func schemaParamNames(_ schema: String) -> [String] {
        schemaProperties(schema).map(\.key).sorted()
    }

    /// 为测试生成样例参数：优先 default → example → 参数名
    static func sampleArgs(_ schema: String) -> [String: String] {
        var out: [String: String] = [:]
        for (name, spec) in schemaProperties(schema) {
            var value = name
            if case .object(let s) = spec {
                if case .string(let d)? = s["default"] { value = d }
                else if case .string(let e)? = s["example"] { value = e }
            }
            out[name] = value
        }
        return out
    }

    private static func schemaProperties(_ schema: String) -> [(key: String, value: JSONValue)] {
        guard let data = schema.data(using: .utf8),
              let v = try? JSONDecoder().decode(JSONValue.self, from: data),
              case .object(let obj) = v,
              case .object(let props)? = obj["properties"] else { return [] }
        return props.map { ($0.key, $0.value) }
    }

    private static let secretRegex = try? NSRegularExpression(pattern: "\\{\\{secret:([A-Za-z0-9_.\\-]+)\\}\\}")

    private static func replaceSecrets(_ text: String, missing: inout Set<String>) -> String {
        guard let regex = secretRegex else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var result = text
        // 逆序替换，避免位置偏移
        for match in matches.reversed() {
            guard match.numberOfRanges > 1 else { continue }
            let full = ns.substring(with: match.range)
            let name = ns.substring(with: match.range(at: 1))
            let value: String
            if let v = CustomSecretStore.shared.value(for: name), !v.isEmpty {
                value = v
            } else {
                missing.insert(name)
                value = ""
            }
            result = result.replacingOccurrences(of: full, with: value)
        }
        return result
    }

    // MARK: - 响应提取

    private enum PathComponent {
        case key(String)
        case index(Int)
    }

    /// 简单路径取值：`a.b.c` / `a[0].b`。未命中返回 nil。
    static func extract(_ value: JSONValue, path: String) -> String? {
        guard let components = tokenize(path) else { return nil }
        var current: JSONValue = value
        for component in components {
            switch component {
            case .key(let key):
                guard case .object(let obj) = current, let next = obj[key] else { return nil }
                current = next
            case .index(let idx):
                guard case .array(let arr) = current, arr.indices.contains(idx) else { return nil }
                current = arr[idx]
            }
        }
        return stringify(current)
    }

    private static func tokenize(_ path: String) -> [PathComponent]? {
        var out: [PathComponent] = []
        for segment in path.split(separator: ".", omittingEmptySubsequences: true) {
            var name = ""
            var i = segment.startIndex
            while i < segment.endIndex, segment[i] != "[" {
                name.append(segment[i]); i = segment.index(after: i)
            }
            if !name.isEmpty { out.append(.key(String(name))) }
            while i < segment.endIndex {
                guard segment[i] == "[" else { return nil }
                i = segment.index(after: i)
                var num = ""
                while i < segment.endIndex, segment[i] != "]" {
                    num.append(segment[i]); i = segment.index(after: i)
                }
                guard i < segment.endIndex, segment[i] == "]", let idx = Int(num) else { return nil }
                i = segment.index(after: i)
                out.append(.index(idx))
            }
        }
        return out.isEmpty ? nil : out
    }

    private static func stringify(_ value: JSONValue) -> String {
        switch value {
        case .string(let s):
            return s
        case .number(let n):
            if n == n.rounded(), abs(n) < 1e15 { return String(Int(n)) }
            return String(n)
        case .bool(let b):
            return b ? "true" : "false"
        case .null:
            return "null"
        case .object, .array:
            if let data = try? JSONEncoder().encode(value), let s = String(data: data, encoding: .utf8) {
                return s
            }
            return String(describing: value)
        }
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
        tools = PersistKV.load(store: "customtools", legacy: Self.fileURL(), as: [CustomTool].self, decoder: JSONDecoder()) ?? []
    }

    private func sortAndSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            PersistKV.save(tools, store: "customtools", encoder: JSONEncoder())
        }
    }
}
