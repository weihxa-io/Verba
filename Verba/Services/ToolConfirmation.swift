import Foundation

/// 工具执行的二次确认：工具在需要用户许可时挂起，等待界面回复后再继续。
/// 由 `ChatDetail` 观察 `pending` 并弹出确认对话框。
/// 支持并发：多个会话的生成同时请求确认时，**串行排队**逐个处理，互不打断。
@MainActor
final class ToolConfirmation: ObservableObject {
    static let shared = ToolConfirmation()

    struct Request: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let confirmTitle: String
    }

    @Published private(set) var pending: Request?
    private var queue: [(request: Request, continuation: CheckedContinuation<Bool, Never>)] = []

    private init() {}

    /// 请求确认；返回用户是否允许
    func request(title: String, message: String, confirmTitle: String) async -> Bool {
        await withCheckedContinuation { continuation in
            queue.append((Request(title: title, message: message, confirmTitle: confirmTitle), continuation))
            if pending == nil { presentNext() }
        }
    }

    /// 界面回复当前请求，并推进到下一个
    func respond(_ allowed: Bool) {
        guard !queue.isEmpty else { return }
        let (_, continuation) = queue.removeFirst()
        continuation.resume(returning: allowed)
        presentNext()
    }

    private func presentNext() {
        pending = queue.first?.request
    }
}
