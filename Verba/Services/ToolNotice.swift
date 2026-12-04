import Foundation

/// 工具执行的轻提示（非模态）：如"文件已保存"，可带一个"打开文件夹"的动作。
@MainActor
final class ToolNotice: ObservableObject {
    static let shared = ToolNotice()

    struct Notice: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let folderURL: URL?
    }

    @Published var notice: Notice?

    private var clearTask: Task<Void, Never>?
    /// 自动消失时长（秒）
    private let autoDismissSeconds: UInt64 = 6

    private init() {}

    func show(message: String, folderURL: URL? = nil) {
        clearTask?.cancel()
        notice = Notice(message: message, folderURL: folderURL)
        clearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: autoDismissSeconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.notice = nil
        }
    }

    func dismiss() {
        clearTask?.cancel()
        clearTask = nil
        notice = nil
    }
}
