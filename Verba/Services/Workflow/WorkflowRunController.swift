import Foundation
import Combine

/// 工作流运行控制器：管理多个**并行**运行（含排队），并触发系统通知。
@MainActor
final class WorkflowRunController: ObservableObject {
    static let shared = WorkflowRunController()

    enum RunStatus: Equatable {
        case queued
        case running
        case needsApproval
        case done
        case failed
        case cancelled
    }

    @MainActor
    final class ActiveRun: Identifiable {
        let id = UUID()
        let workflow: Workflow
        let inputs: [String: String]
        let run = WorkflowRun()
        var status: RunStatus = .queued
        let startedAt = Date()
        var cancellables: [AnyCancellable] = []
        var workflowID: UUID { workflow.id }
        var name: String { workflow.name }
        init(workflow: Workflow, inputs: [String: String]) {
            self.workflow = workflow
            self.inputs = inputs
        }
    }

    @Published private(set) var activeRuns: [ActiveRun] = []

    var needsAttentionCount: Int { activeRuns.reduce(0) { $0 + ($1.status == .needsApproval ? 1 : 0) } }
    var inFlightCount: Int { activeRuns.reduce(0) { $0 + (($1.status == .running || $1.status == .needsApproval) ? 1 : 0) } }

    /// 并发上限（默认 3，可在设置里改）
    var maxConcurrent: Int {
        get { (UserDefaults.standard.object(forKey: Self.maxKey) as? Int) ?? 3 }
        set { UserDefaults.standard.set(max(1, newValue), forKey: Self.maxKey) }
    }
    private static let maxKey = "workflow.maxConcurrent"

    private init() {}

    @discardableResult
    func start(_ workflow: Workflow, inputs: [String: String]) -> UUID {
        // 首次运行工作流时请求一次系统通知授权
        Task { await NotificationService.shared.requestAuthorizationIfNeeded() }
        let ar = ActiveRun(workflow: workflow, inputs: inputs)
        activeRuns.append(ar)
        pump()
        return ar.id
    }

    func cancel(_ id: UUID) {
        guard let ar = activeRuns.first(where: { $0.id == id }) else { return }
        ar.run.cancel()
        ar.status = .cancelled
        ar.cancellables.forEach { $0.cancel() }
        pump()
        objectWillChange.send()
    }

    /// 清理已结束（完成/失败/取消）的运行条目
    func clearFinished() {
        activeRuns.removeAll { $0.status == .done || $0.status == .failed || $0.status == .cancelled }
        objectWillChange.send()
    }

    func run(for id: UUID) -> WorkflowRun? {
        activeRuns.first(where: { $0.id == id })?.run
    }

    func activeRun(for id: UUID) -> ActiveRun? {
        activeRuns.first(where: { $0.id == id })
    }

    // MARK: - 调度

    private func pump() {
        for ar in activeRuns where ar.status == .queued {
            if inFlightCount >= maxConcurrent { break }
            launch(ar)
        }
        objectWillChange.send()
    }

    private func launch(_ ar: ActiveRun) {
        ar.status = .running
        ar.run.start(ar.workflow, inputs: ar.inputs)

        ar.cancellables.append(ar.run.$pendingApproval.sink { [weak self] pending in
            guard let self else { return }
            ar.status = (pending != nil) ? .needsApproval : (ar.run.isRunning ? .running : ar.status)
            if let pending {
                NotificationService.shared.notifyWorkflowNeedsApproval(name: ar.name, runID: ar.id, message: pending.message)
            }
            self.objectWillChange.send()
        })

        ar.cancellables.append(ar.run.$isRunning.sink { [weak self] running in
            guard let self, !running else { return }
            self.finish(ar)
        })
    }

    private func finish(_ ar: ActiveRun) {
        guard activeRuns.contains(where: { $0.id == ar.id }) else { return }
        // 被终止：不发"完成"通知，状态记为已取消
        if ar.run.wasCancelled {
            ar.status = .cancelled
            ar.cancellables.forEach { $0.cancel() }
            trimFinished()
            pump()
            objectWillChange.send()
            return
        }
        let failed = ar.run.errorMessage != nil
        ar.status = failed ? .failed : .done
        ar.cancellables.forEach { $0.cancel() }
        NotificationService.shared.notifyWorkflowFinished(name: ar.name, runID: ar.id, failed: failed,
                                                          preview: ar.run.finalOutput)
        trimFinished()
        pump()
        objectWillChange.send()
    }

    /// 只保留最近 20 条已结束运行
    private func trimFinished() {
        let finished = activeRuns.filter { $0.status == .done || $0.status == .failed || $0.status == .cancelled }
        guard finished.count > 20 else { return }
        let drop = Set(finished.prefix(finished.count - 20).map { $0.id })
        activeRuns.removeAll { drop.contains($0.id) }
    }
}
