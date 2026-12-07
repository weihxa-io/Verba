import Foundation

enum MCPError: LocalizedError {
    case notStarted
    case launchFailed(String)
    case rpc(String)

    var errorDescription: String? {
        switch self {
        case .notStarted: return L("MCP 服务器未启动")
        case .launchFailed(let d): return String(format: L("MCP 启动失败：%@"), d)
        case .rpc(let d): return String(format: L("MCP 调用失败：%@"), d)
        }
    }
}

/// 远端（MCP 服务器）暴露的工具
struct MCPRemoteTool {
    let name: String
    let description: String
    let inputSchema: JSONValue
}

/// MCP 响应解析（stdio 与 HTTP 共用）
enum MCPParsing {
    static func tools(from result: JSONValue) -> [MCPRemoteTool] {
        guard case .object(let obj) = result, case .array(let arr)? = obj["tools"] else { return [] }
        return arr.compactMap { value -> MCPRemoteTool? in
            guard case .object(let t) = value, case .string(let name)? = t["name"] else { return nil }
            let desc = { if case .string(let d)? = t["description"] { return d }; return "" }()
            let schema = t["inputSchema"] ?? .object(["type": .string("object"), "properties": .object([:])])
            return MCPRemoteTool(name: name, description: desc, inputSchema: schema)
        }
    }

    static func renderResult(_ result: JSONValue) -> String {
        guard case .object(let obj) = result, case .array(let content)? = obj["content"] else {
            return String(describing: result)
        }
        var parts: [String] = []
        for item in content {
            guard case .object(let c) = item, case .string(let type)? = c["type"] else { continue }
            if type == "text", case .string(let text)? = c["text"] {
                parts.append(text)
            } else {
                parts.append("[\(type)]")
            }
        }
        let isError = { if case .bool(let e)? = obj["isError"] { return e }; return false }()
        let text = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (isError ? L("MCP 工具返回错误：\n") : "") + (text.isEmpty ? L("(空)") : text)
    }
}

/// MCP 连接抽象：stdio 与 HTTP 两种实现共用
protocol MCPConnection: AnyObject {
    var isRunning: Bool { get }
    func start() async throws
    func stop()
    func listTools() async throws -> [MCPRemoteTool]
    func callTool(name: String, arguments: JSONValue) async throws -> String
}

/// 通过 stdio 用 JSON-RPC 2.0 与 MCP 服务器通信的轻量客户端。
final class MCPStdioClient: MCPConnection, @unchecked Sendable {
    let config: MCPServerConfig
    private let process = Process()
    private var stdinHandle: FileHandle?
    private let lock = NSLock()
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var nextID = 1
    private var lineBuffer = Data()
    private(set) var isRunning = false

    init(config: MCPServerConfig) { self.config = config }

    func start() async throws {
        if config.command.hasPrefix("/") {
            process.executableURL = URL(fileURLWithPath: config.command)
            process.arguments = config.args
        } else {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = [config.command] + config.args
        }
        var environment = ProcessInfo.processInfo.environment
        for (key, value) in config.env { environment[key] = value }
        environment["PATH"] = environment["PATH"] ?? "/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin"
        process.environment = environment

        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        process.standardInput = inPipe
        process.standardOutput = outPipe
        process.standardError = errPipe
        stdinHandle = inPipe.fileHandleForWriting

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.consume(data)
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, let text = String(data: data, encoding: .utf8), !text.isEmpty else { return }
            VerbaLog.general.debug("MCP[\(self.config.name, privacy: .public)] \(text.trimmingCharacters(in: .whitespacesAndNewlines), privacy: .public)")
        }

        do {
            try process.run()
        } catch {
            throw MCPError.launchFailed(error.localizedDescription)
        }
        isRunning = true
        try await initialize()
    }

    func stop() {
        isRunning = false
        (process.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        (process.standardError as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        if process.isRunning { process.terminate() }
        lock.lock()
        let continuations = pending
        pending.removeAll()
        lock.unlock()
        for (_, continuation) in continuations { continuation.resume(throwing: MCPError.notStarted) }
    }

    // MARK: - MCP 方法

    private func initialize() async throws {
        _ = try await request(method: "initialize", params: .object([
            "protocolVersion": .string("2024-11-05"),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("Verba"), "version": .string("1.0")])
        ]))
        try sendNotification(method: "notifications/initialized", params: nil)
    }

    func listTools() async throws -> [MCPRemoteTool] {
        let result = try await request(method: "tools/list", params: nil)
        return MCPParsing.tools(from: result)
    }

    func callTool(name: String, arguments: JSONValue) async throws -> String {
        let result = try await request(method: "tools/call", params: .object([
            "name": .string(name),
            "arguments": arguments
        ]))
        return MCPParsing.renderResult(result)
    }

    // MARK: - JSON-RPC

    private func request(method: String, params: JSONValue?) async throws -> JSONValue {
        guard isRunning, let stdinHandle else { throw MCPError.notStarted }
        let id = allocateID()
        var dict: [String: JSONValue] = ["jsonrpc": .string("2.0"), "id": .number(Double(id)), "method": .string(method)]
        if let params { dict["params"] = params }
        try stdinHandle.write(contentsOf: encodeLine(dict))
        return try await withCheckedThrowingContinuation { continuation in
            lock.lock(); pending[id] = continuation; lock.unlock()
        }
    }

    private func sendNotification(method: String, params: JSONValue?) throws {
        guard let stdinHandle else { return }
        var dict: [String: JSONValue] = ["jsonrpc": .string("2.0"), "method": .string(method)]
        if let params { dict["params"] = params }
        try stdinHandle.write(contentsOf: encodeLine(dict))
    }

    private func allocateID() -> Int {
        lock.lock(); defer { lock.unlock() }
        let value = nextID; nextID += 1; return value
    }

    private func encodeLine(_ dict: [String: JSONValue]) throws -> Data {
        var data = try JSONEncoder().encode(JSONValue.object(dict))
        data.append(0x0A)
        return data
    }

    private func consume(_ data: Data) {
        lock.lock()
        lineBuffer.append(data)
        var lines: [Data] = []
        while let newline = lineBuffer.firstIndex(of: 0x0A) {
            let lineData = lineBuffer[lineBuffer.startIndex..<newline]
            lineBuffer.removeSubrange(lineBuffer.startIndex...newline)
            lines.append(Data(lineData))
        }
        lock.unlock()
        for line in lines { handleLine(line) }
    }

    private func handleLine(_ line: Data) {
        guard !line.isEmpty,
              let value = try? JSONDecoder().decode(JSONValue.self, from: line),
              case .object(let obj) = value,
              case .number(let idNumber)? = obj["id"] else { return }
        let id = Int(idNumber)
        lock.lock(); let continuation = pending.removeValue(forKey: id); lock.unlock()
        guard let continuation else { return }
        if case .object(let err)? = obj["error"] {
            let message = { if case .string(let m)? = err["message"] { return m }; return "未知错误" }()
            continuation.resume(throwing: MCPError.rpc(message))
        } else {
            continuation.resume(returning: obj["result"] ?? .null)
        }
    }
}
