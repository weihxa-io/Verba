import Foundation

/// 通过 Streamable HTTP 与 MCP 服务器通信（POST JSON-RPC；响应为 JSON 或 SSE）。
final class MCPHTTPClient: MCPConnection, @unchecked Sendable {
    let config: MCPServerConfig
    private let lock = NSLock()
    private var nextID = 1
    private var sessionID: String?
    private(set) var isRunning = false

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 300
        return URLSession(configuration: cfg)
    }()

    init(config: MCPServerConfig) { self.config = config }

    func start() async throws {
        _ = try await request(method: "initialize", params: .object([
            "protocolVersion": .string("2024-11-05"),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("Verba"), "version": .string("1.0")])
        ]))
        try await notify(method: "notifications/initialized")
        isRunning = true
    }

    func stop() {
        isRunning = false
        sessionID = nil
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

    // MARK: - JSON-RPC over HTTP

    private func request(method: String, params: JSONValue?) async throws -> JSONValue {
        let id = allocateID()
        var dict: [String: JSONValue] = ["jsonrpc": .string("2.0"), "id": .number(Double(id)), "method": .string(method)]
        if let params { dict["params"] = params }
        let text = try await post(JSONEncoder().encode(JSONValue.object(dict)))
        guard let obj = Self.firstResponse(text, id: id) else {
            throw MCPError.rpc("未收到匹配的响应")
        }
        if case .object(let err)? = obj["error"] {
            let message = { if case .string(let m)? = err["message"] { return m }; return "未知错误" }()
            throw MCPError.rpc(message)
        }
        return obj["result"] ?? .null
    }

    private func notify(method: String) async throws {
        var dict: [String: JSONValue] = ["jsonrpc": .string("2.0"), "method": .string(method)]
        _ = dict // params 省略
        _ = try await post(JSONEncoder().encode(JSONValue.object(dict)))
    }

    private func post(_ body: Data) async throws -> String {
        guard let url = URL(string: config.url), !config.url.isEmpty else {
            throw MCPError.rpc(String(format: L("URL 无效：%@"), config.url))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        for (key, value) in config.headers { request.setValue(value, forHTTPHeaderField: key) }
        let sid = currentSessionID()
        if let sid { request.setValue(sid, forHTTPHeaderField: "Mcp-Session-Id") }
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MCPError.rpc("无效的服务器响应") }
        if let newSession = http.value(forHTTPHeaderField: "Mcp-Session-Id") {
            lock.lock(); sessionID = newSession; lock.unlock()
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MCPError.rpc("HTTP \(http.statusCode)：\(String(decoding: data, as: UTF8.self).prefix(200))")
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func allocateID() -> Int {
        lock.lock(); defer { lock.unlock() }
        let value = nextID; nextID += 1; return value
    }

    private func currentSessionID() -> String? {
        lock.lock(); defer { lock.unlock() }
        return sessionID
    }

    /// 从响应文本中解析 JSON-RPC 响应对象（纯 JSON 或 SSE 的 data: 事件）
    private static func firstResponse(_ text: String, id: Int) -> [String: JSONValue]? {
        let candidates = jsonObjects(in: text)
        for obj in candidates {
            if case .number(let n)? = obj["id"], Int(n) == id { return obj }
        }
        return candidates.first
    }

    private static func jsonObjects(in text: String) -> [[String: JSONValue]] {
        if let data = text.data(using: .utf8),
           let value = try? JSONDecoder().decode(JSONValue.self, from: data),
           case .object(let obj) = value {
            return [obj]
        }
        var results: [[String: JSONValue]] = []
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard !payload.isEmpty else { continue }
            if let data = payload.data(using: .utf8),
               let value = try? JSONDecoder().decode(JSONValue.self, from: data),
               case .object(let obj) = value {
                results.append(obj)
            }
        }
        return results
    }
}
