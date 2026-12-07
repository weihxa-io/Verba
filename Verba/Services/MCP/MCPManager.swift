import Foundation

/// 一个已暴露给模型的 MCP 工具
struct MCPExposedTool {
    let exposedName: String
    let serverID: UUID
    let serverName: String
    let toolName: String
    /// 原始描述（用于 UI 展示）
    let toolDescription: String
    let definition: ToolDefinition
}

/// MCP 服务器管理：加载配置、连接、拉取工具、转发调用。
@MainActor
final class MCPManager: ObservableObject {
    static let shared = MCPManager()

    @Published private(set) var servers: [MCPServerConfig] = []
    @Published private(set) var tools: [MCPExposedTool] = []
    /// 每个服务器的状态文案（UI 展示）
    @Published private(set) var statuses: [UUID: String] = [:]
    /// 总开关
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    private var clients: [UUID: MCPConnection] = [:]
    private var saveTask: Task<Void, Never>?

    private static let enabledKey = "mcp.enabled"

    private init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? false
        load()
    }

    // MARK: - 工具

    /// 供工具循环使用的定义（未启用时为空）
    var toolDefinitions: [ToolDefinition] {
        isEnabled ? tools.map(\.definition) : []
    }

    func isMCPTool(_ name: String) -> Bool { MCPToolNaming.isMCPTool(name) }

    /// 转发一次 MCP 工具调用
    func callTool(exposedName: String, argumentsJSON: String) async -> String {
        guard isEnabled, let exposed = tools.first(where: { $0.exposedName == exposedName }) else {
            return String(format: L("未知的 MCP 工具：%@"), exposedName)
        }
        guard let client = clients[exposed.serverID], client.isRunning else {
            return String(format: L("MCP 服务器《%@》未连接。"), exposed.serverName)
        }
        let arguments = ToolArguments.object(argumentsJSON)
        var json: [String: JSONValue] = [:]
        for (key, value) in arguments { json[key] = Self.toJSONValue(value) }
        do {
            let output = try await client.callTool(name: exposed.toolName, arguments: .object(json))
            VerbaLog.tools.notice("MCP 调用 \(exposed.serverName, privacy: .public)/\(exposed.toolName, privacy: .public)")
            return output
        } catch {
            return String(format: L("MCP 调用失败：%@"), (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    // MARK: - 连接 / 刷新

    /// 重新连接所有启用服务器并刷新工具列表
    func refresh() async {
        guard isEnabled else {
            disconnectAll()
            tools = []
            for server in servers { statuses[server.id] = L("未启用") }
            return
        }
        for server in servers where !server.enabled {
            clients[server.id]?.stop()
            clients[server.id] = nil
            statuses[server.id] = L("已停用")
        }

        var exposed: [MCPExposedTool] = []
        for server in servers where server.enabled {
            // 配置校验
            switch server.transport {
            case .stdio:
                guard !server.command.trimmingCharacters(in: .whitespaces).isEmpty else {
                    statuses[server.id] = L("未配置命令")
                    continue
                }
            case .http:
                guard !server.url.trimmingCharacters(in: .whitespaces).isEmpty else {
                    statuses[server.id] = L("未配置 URL")
                    continue
                }
            }
            let client: MCPConnection
            if let existing = clients[server.id], existing.isRunning {
                client = existing
            } else {
                statuses[server.id] = L("连接中…")
                client = server.transport == .http ? MCPHTTPClient(config: server) : MCPStdioClient(config: server)
                do {
                    try await client.start()
                    clients[server.id] = client
                } catch {
                    statuses[server.id] = String(format: L("错误：%@"), (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                    continue
                }
            }
            do {
                let remoteTools = try await client.listTools()
                statuses[server.id] = String(format: L("已连接 · %d 个工具"), remoteTools.count)
                for remote in remoteTools {
                    let name = MCPToolNaming.exposedName(server: server, tool: remote.name)
                    exposed.append(MCPExposedTool(
                        exposedName: name,
                        serverID: server.id,
                        serverName: server.name,
                        toolName: remote.name,
                        toolDescription: remote.description,
                        definition: ToolDefinition(name: name,
                                                   description: "[MCP·\(server.name)] \(remote.description)",
                                                   parameters: remote.inputSchema)
                    ))
                }
            } catch {
                statuses[server.id] = String(format: L("错误：%@"), (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
        tools = exposed
        VerbaLog.general.notice("MCP 刷新完成：\(exposed.count, privacy: .public) 个工具")
    }

    private func disconnectAll() {
        for (_, client) in clients { client.stop() }
        clients.removeAll()
    }

    // MARK: - 配置增删改

    func add(_ server: MCPServerConfig) { servers.append(server); sortAndSave() }
    func update(_ server: MCPServerConfig) {
        guard let index = servers.firstIndex(where: { $0.id == server.id }) else { return }
        servers[index] = server
        clients[server.id]?.stop()
        clients[server.id] = nil
        sortAndSave()
    }
    func remove(_ id: UUID) {
        clients[id]?.stop()
        clients[id] = nil
        statuses[id] = nil
        servers.removeAll { $0.id == id }
        sortAndSave()
    }

    // MARK: - 持久化

    private static func fileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("mcp.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL()),
              let decoded = try? JSONDecoder().decode([MCPServerConfig].self, from: data) else { return }
        servers = decoded
    }

    private func sortAndSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(servers) else { return }
            let url = Self.fileURL()
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - 辅助

    private static func toJSONValue(_ any: Any) -> JSONValue {
        switch any {
        case let value as String: return .string(value)
        case let value as Bool: return .bool(value)
        case let value as Double: return .number(value)
        case let value as Int: return .number(Double(value))
        case let value as [Any]: return .array(value.map { toJSONValue($0) })
        case let value as [String: Any]:
            var dict: [String: JSONValue] = [:]
            for (k, v) in value { dict[k] = toJSONValue(v) }
            return .object(dict)
        default: return .null
        }
    }
}
