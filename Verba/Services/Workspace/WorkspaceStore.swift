import Foundation

/// 工作区全局设置与最近列表。
/// 工作区根目录按会话保存（见 `Conversation.workspacePath`），此处仅存全局开关与历史记录。
@MainActor
final class WorkspaceStore: ObservableObject {
    static let shared = WorkspaceStore()

    /// 是否允许文件写入工具（edit_file / write_file / delete_file）；逐次仍需确认
    @Published var allowWrite: Bool {
        didSet { UserDefaults.standard.set(allowWrite, forKey: Self.allowWriteKey) }
    }
    /// 是否允许运行命令（run_command / run_task）；逐次仍需确认
    @Published var allowShell: Bool {
        didSet { UserDefaults.standard.set(allowShell, forKey: Self.allowShellKey) }
    }
    /// 最近使用的工作区路径（最新在前）
    @Published private(set) var recentPaths: [String] {
        didSet { UserDefaults.standard.set(recentPaths, forKey: Self.recentKey) }
    }
    /// 每个工作区的命令配置（键为标准化后的根路径）
    @Published private(set) var commandConfigs: [String: WorkspaceCommandConfig] {
        didSet {
            if let data = try? JSONEncoder().encode(commandConfigs) {
                UserDefaults.standard.set(data, forKey: Self.commandsKey)
            }
        }
    }

    private static let allowWriteKey = "workspace.allowWrite"
    private static let allowShellKey = "workspace.allowShell"
    private static let recentKey = "workspace.recent"
    private static let commandsKey = "workspace.commands"
    private static let recentLimit = 8

    private init() {
        allowWrite = UserDefaults.standard.object(forKey: Self.allowWriteKey) as? Bool ?? true
        allowShell = UserDefaults.standard.object(forKey: Self.allowShellKey) as? Bool ?? false
        recentPaths = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
        if let data = UserDefaults.standard.data(forKey: Self.commandsKey),
           let decoded = try? JSONDecoder().decode([String: WorkspaceCommandConfig].self, from: data) {
            commandConfigs = decoded
        } else {
            commandConfigs = [:]
        }
    }

    /// 标准化后的工作区键
    static func normalize(_ path: String) -> String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
    }

    /// 取某工作区的命令配置：优先已保存的，其次按目录探测
    func commandConfig(for path: String) -> WorkspaceCommandConfig {
        let key = Self.normalize(path)
        if let stored = commandConfigs[key] { return stored }
        return WorkspaceCommandConfig.detected(root: URL(fileURLWithPath: key))
    }

    func setCommandConfig(_ config: WorkspaceCommandConfig, for path: String) {
        commandConfigs[Self.normalize(path)] = config
    }

    /// 记录一个工作区路径到最近列表
    func remember(_ path: String) {
        let normalized = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            .standardizedFileURL.path
        var list = recentPaths.filter { $0 != normalized }
        list.insert(normalized, at: 0)
        if list.count > Self.recentLimit { list = Array(list.prefix(Self.recentLimit)) }
        recentPaths = list
    }

    func forget(_ path: String) {
        recentPaths.removeAll { $0 == path }
    }

    /// 会话绑定的工作区根 URL。
    /// 只要路径非空即返回（不在此处校验存在性/权限），避免重启后因目录暂不可达
    /// 而被静默丢弃、造成「芯片显示了工作区却提示未选择」的不一致。
    func rootURL(for conversation: Conversation?) -> URL? {
        guard let path = conversation?.workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty else { return nil }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
    }
}
