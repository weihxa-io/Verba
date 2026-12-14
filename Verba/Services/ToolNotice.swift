import Foundation

/// 工具执行的轻提示（非模态）：如"文件已保存"，可带一个"打开文件夹"的动作。
@MainActor
final class ToolNotice: ObservableObject {
    static let shared = ToolNotice()

    struct Notice: Identifiable, Equatable {
        let id = UUID()
        var message: String
        /// 本次通知涉及的文件（「在访达中显示」会一并选中）
        var fileURLs: [URL] = []
        var folderURL: URL?
        /// 运行标识：同一次运行的多次保存合并为一条
        var batchID: UUID?
    }

    @Published var notice: Notice?

    private var clearTask: Task<Void, Never>?
    /// 普通通知自动消失时长（秒）
    private let autoDismissSeconds: UInt64 = 6
    /// 保存类通知停留更久（秒）
    private let savedDismissSeconds: UInt64 = 12

    private init() {}

    func show(message: String, folderURL: URL? = nil) {
        schedule(Notice(message: message, fileURLs: [], folderURL: folderURL, batchID: nil),
                 seconds: autoDismissSeconds)
    }

    /// 文件已保存：同一次运行（batchID 相同）内多次保存合并为一条（"已保存 N 个文件"）。
    func showSaved(_ url: URL, batchID: UUID?) {
        var files: [URL]
        if let n = notice, let b = batchID, n.batchID == b {
            files = n.fileURLs
            if !files.contains(url) { files.append(url) }
        } else {
            files = [url]
        }
        let message = files.count <= 1
            ? String(format: L("已保存：%@"), url.lastPathComponent)
            : String(format: L("已保存 %d 个文件"), files.count)
        schedule(Notice(message: message, fileURLs: files,
                        folderURL: url.deletingLastPathComponent(), batchID: batchID),
                 seconds: savedDismissSeconds)
    }

    private func schedule(_ value: Notice, seconds: UInt64) {
        clearTask?.cancel()
        notice = value
        clearTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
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
