import Foundation

/// 工具执行的二次确认：工具在需要用户许可时挂起，等待界面回复后再继续。
/// 由 `ChatDetail` 观察 `pending` 并弹出确认面板。
/// 支持并发：多个会话的生成同时请求确认时，**串行排队**逐个处理，互不打断。
/// 支持「一次授权」：本会话按工具记住 / 本会话一刀切 / 始终记住（写入工具策略）。
@MainActor
final class ToolConfirmation: ObservableObject {
    static let shared = ToolConfirmation()

    /// 用户决策
    enum Decision {
        case deny
        case allowOnce
        /// 本会话内该工具不再询问
        case allowSession
        /// 始终该工具不再询问（写入工具策略=自动）
        case allowAlways
    }

    struct Request: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let confirmTitle: String
        /// 可选的 diff/详情文本（逐行 +/- 前缀），用于着色展示
        var diff: String?
        /// 工具名（用于「记住」）
        var toolName: String?
    }

    @Published private(set) var pending: Request?
    private var queue: [(request: Request, continuation: CheckedContinuation<Bool, Never>)] = []

    /// 本会话已按工具授权的工具名
    private var sessionAllowed: Set<String> = []
    /// 本会话一刀切：所有工具操作自动允许
    private var sessionAllowAll = false

    private init() {}

    /// 该工具是否已被本会话授权（含一刀切）
    func isApproved(_ toolName: String?) -> Bool {
        if sessionAllowAll { return true }
        guard let toolName else { return false }
        return sessionAllowed.contains(toolName)
    }

    func isSessionAllowAll() -> Bool { sessionAllowAll }

    /// 请求确认；返回用户是否允许（决策内部消化）
    func request(title: String,
                 message: String,
                 confirmTitle: String,
                 diff: String? = nil,
                 toolName: String? = nil) async -> Bool {
        await withCheckedContinuation { continuation in
            var req = Request(title: title, message: message, confirmTitle: confirmTitle)
            req.diff = diff
            req.toolName = toolName
            queue.append((req, continuation))
            if pending == nil { presentNext() }
        }
    }

    /// 界面回复当前请求，并推进到下一个
    func respond(_ decision: Decision) {
        guard !queue.isEmpty else { return }
        let (request, continuation) = queue.removeFirst()

        // 记录「记住」决策
        switch decision {
        case .allowSession:
            if let name = request.toolName { sessionAllowed.insert(name) }
        case .allowAlways:
            if let name = request.toolName {
                sessionAllowed.insert(name)
                GuardrailStore.shared.setPolicy(.auto, for: name)
            }
        case .deny, .allowOnce:
            break
        }

        continuation.resume(returning: decision != .deny)
        presentNext()
    }

    /// 本会话一刀切：允许所有工具操作（并放行当前挂起项）
    func allowAllForSession() {
        sessionAllowAll = true
        respond(.allowOnce)
    }

    private func presentNext() {
        pending = queue.first?.request
    }
}
