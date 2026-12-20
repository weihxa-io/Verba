import Foundation

/// 工具执行上下文：携带本次会话的工作区根目录与全局开关。
/// 由 `ChatViewModel` 按会话构建并下传；无工作区的工具忽略即可。
struct ToolContext: Sendable {
    /// 工作区根目录；nil = 未选择工作区
    let workspaceRoot: URL?
    /// 本次运行标识（用于把同一次运行的多次保存合并为一条通知）
    let runID: UUID?
    /// 是否允许写入
    let allowWrite: Bool
    /// 是否允许运行命令
    let allowShell: Bool
    /// 逐张产出图片时的实时回调（用于对话内渐进显示）；默认无
    var onImage: (@MainActor @Sendable (String) -> Void)?

    init(workspaceRoot: URL?, runID: UUID? = nil, allowWrite: Bool, allowShell: Bool,
         onImage: (@MainActor @Sendable (String) -> Void)? = nil) {
        self.workspaceRoot = workspaceRoot
        self.runID = runID
        self.allowWrite = allowWrite
        self.allowShell = allowShell
        self.onImage = onImage
    }

    static let none = ToolContext(workspaceRoot: nil, allowWrite: false, allowShell: false)

    /// 要求存在工作区，否则抛出可读错误
    func requireRoot() throws -> URL {
        guard let workspaceRoot else { throw WorkspaceError.noWorkspace }
        return workspaceRoot
    }
}
