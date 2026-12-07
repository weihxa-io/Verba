import Foundation

/// 智能体仓库：内置预设（只读）+ 用户智能体（JSON 持久化到 Application Support/agents.json）。
@MainActor
final class AgentStore: ObservableObject {
    static let shared = AgentStore()

    @Published private(set) var userAgents: [AgentConfig] = []
    private var saveTask: Task<Void, Never>?

    /// 内置 + 用户，按名称排序
    var allAgents: [AgentConfig] {
        (AgentPresets.builtin + userAgents)
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    func agent(for id: UUID) -> AgentConfig? {
        allAgents.first { $0.id == id }
    }

    private init() { load() }

    // MARK: - 增删改

    func add(_ agent: AgentConfig) {
        userAgents.append(agent)
        sortAndSave()
    }

    func update(_ agent: AgentConfig) {
        guard let index = userAgents.firstIndex(where: { $0.id == agent.id }) else { return }
        userAgents[index] = agent
        sortAndSave()
    }

    func remove(_ id: UUID) {
        userAgents.removeAll { $0.id == id }
        sortAndSave()
    }

    @discardableResult
    func duplicateAsUser(_ agent: AgentConfig) -> AgentConfig {
        var copy = agent
        copy.id = UUID()
        copy.isBuiltin = false
        copy.name = agent.isBuiltin ? agent.name + L("（副本）") : agent.name
        add(copy)
        return copy
    }

    // MARK: - 导入 / 导出

    @discardableResult
    func importAgent(from url: URL) throws -> AgentConfig {
        let data = try Data(contentsOf: url)
        var agent = try JSONDecoder().decode(AgentConfig.self, from: data)
        agent.id = UUID()
        agent.isBuiltin = false
        add(agent)
        return agent
    }

    func export(_ agent: AgentConfig, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(agent)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - 持久化

    private static func fileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("agents.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL()) else { return }
        guard let decoded = try? JSONDecoder().decode([AgentConfig].self, from: data) else {
            VerbaLog.general.error("智能体解码失败，已忽略本地数据")
            return
        }
        userAgents = decoded.filter { !$0.isBuiltin }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    private func sortAndSave() {
        userAgents.sort { $0.name.localizedCompare($1.name) == .orderedAscending }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    private func saveNow() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(userAgents) else {
            VerbaLog.general.error("智能体编码失败")
            return
        }
        let url = Self.fileURL()
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            VerbaLog.general.error("智能体保存失败：\(error.localizedDescription, privacy: .public)")
        }
    }
}
