import Foundation

/// 运行会话：供底部「运行面板」实时显示命令输出，并支持从界面停止。
/// 同一时刻只保留一个会话（新的运行会替换旧的）。
@MainActor
final class RunSessionStore: ObservableObject {
    static let shared = RunSessionStore()

    struct Session: Identifiable, Equatable {
        let id: UUID
        var command: String
        var directory: String
        var output: String
        var isRunning: Bool
        var exitCode: Int32?
        var startedAt: Date
        var finishedAt: Date?
    }

    @Published private(set) var session: Session?

    /// 停止当前运行的钩子（由正在运行的工具设置）
    private var cancelHandler: (() -> Void)?

    private init() {}

    func begin(command: String, directory: String) -> UUID {
        let id = UUID()
        session = Session(id: id,
                          command: command,
                          directory: directory,
                          output: "",
                          isRunning: true,
                          exitCode: nil,
                          startedAt: Date(),
                          finishedAt: nil)
        return id
    }

    func setCancelHandler(_ handler: (() -> Void)?) {
        cancelHandler = handler
    }

    func append(_ text: String, id: UUID) {
        guard var s = session, s.id == id else { return }
        s.output += text
        if s.output.count > 400_000 { s.output = String(s.output.suffix(400_000)) }
        session = s
    }

    func finish(id: UUID, exitCode: Int32, cancelled: Bool) {
        guard var s = session, s.id == id else { return }
        s.isRunning = false
        s.exitCode = exitCode
        s.finishedAt = Date()
        if cancelled { s.output += "\n" + L("（已取消）") }
        session = s
        cancelHandler = nil
    }

    /// 界面点「停止」
    func cancelCurrent() {
        cancelHandler?()
    }

    func clear() {
        session = nil
        cancelHandler = nil
    }
}
