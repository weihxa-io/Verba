import Foundation

/// MCP 接入形式
enum MCPTransport: String, Codable, CaseIterable, Identifiable {
    /// 本地子进程（command + args），JSON-RPC over stdio
    case stdio
    /// 远程 Streamable HTTP（单一 URL，POST JSON-RPC，响应可为 JSON 或 SSE）
    case http

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .stdio: return L("本地命令（stdio）")
        case .http: return L("HTTP 接口")
        }
    }
}

/// 一个 MCP 服务器配置（支持 stdio 或 Streamable HTTP）。
struct MCPServerConfig: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var transport: MCPTransport
    // stdio
    var command: String
    var args: [String]
    var env: [String: String]
    // http
    var url: String
    var headers: [String: String]
    var enabled: Bool

    init(id: UUID = UUID(),
         name: String = "",
         transport: MCPTransport = .stdio,
         command: String = "",
         args: [String] = [],
         env: [String: String] = [:],
         url: String = "",
         headers: [String: String] = [:],
         enabled: Bool = true) {
        self.id = id
        self.name = name
        self.transport = transport
        self.command = command
        self.args = args
        self.env = env
        self.url = url
        self.headers = headers
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, transport, command, args, env, url, headers, enabled
    }

    // 容错解码：旧配置没有 transport/url/headers 字段
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        transport = try c.decodeIfPresent(MCPTransport.self, forKey: .transport) ?? .stdio
        command = try c.decodeIfPresent(String.self, forKey: .command) ?? ""
        args = try c.decodeIfPresent([String].self, forKey: .args) ?? []
        env = try c.decodeIfPresent([String: String].self, forKey: .env) ?? [:]
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        headers = try c.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }

    /// 用于工具名前缀的安全标识
    var slug: String {
        var out = ""
        for scalar in name.lowercased().unicodeScalars {
            let v = scalar.value
            if (v >= 97 && v <= 122) || (v >= 48 && v <= 57) {
                out.unicodeScalars.append(scalar)
            } else if scalar == " " || scalar == "-" || scalar == "_" {
                out.append("-")
            }
        }
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if out.isEmpty { out = String(format: "srv-%08x", stableHash(name)) }
        return String(out.prefix(24))
    }

    private func stableHash(_ string: String) -> UInt32 {
        var hash: UInt32 = 2_166_136_261
        for byte in string.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return hash
    }
}

/// 归一化后的对外工具名：mcp__{serverSlug}__{toolName}
enum MCPToolNaming {
    static let prefix = "mcp__"
    static func exposedName(server: MCPServerConfig, tool: String) -> String {
        "\(prefix)\(server.slug)__\(tool)"
    }
    static func isMCPTool(_ name: String) -> Bool { name.hasPrefix(prefix) }
}
