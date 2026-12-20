import Foundation
import Combine

/// 图式工作流运行控制器：支持**并行**（含同一工作流多次）+ **排队** + 系统通知。
/// 每次运行独立 `GraphRunner` + 图快照，完成后从活动列表移除（进入历史）。
@MainActor
final class GraphRunController: ObservableObject {
    static let shared = GraphRunController()

    enum RunStatus: Equatable {
        case queued, running, needsApproval, done, failed, cancelled
    }

    @MainActor
    final class ActiveRun: Identifiable {
        let graph: WorkflowGraph
        let inputs: [String: String]
        let runner = GraphRunner()
        var status: RunStatus = .queued
        let startedAt = Date()
        var cancellables: [AnyCancellable] = []
        var name: String { graph.name }
        var graphID: String { graph.id }
        /// 与 GraphRunner.runID（即历史记录 id）保持一致
        var id: UUID { runner.runID }
        init(graph: WorkflowGraph, inputs: [String: String]) {
            self.graph = graph; self.inputs = inputs
        }
    }

    /// 活动 + 排队的运行（完成后移除）
    @Published private(set) var activeRuns: [ActiveRun] = []

    var maxConcurrent: Int {
        get { max(1, (UserDefaults.standard.object(forKey: Self.maxKey) as? Int) ?? 3) }
        set { UserDefaults.standard.set(max(1, newValue), forKey: Self.maxKey) }
    }
    private static let maxKey = "workflow.maxConcurrent"

    private init() {}

    @discardableResult
    func start(_ graph: WorkflowGraph, inputs: [String: String]) -> UUID {
        Task { await NotificationService.shared.requestAuthorizationIfNeeded() }
        let ar = ActiveRun(graph: graph, inputs: inputs)
        activeRuns.append(ar)
        pump()
        return ar.id
    }

    func run(for id: UUID) -> ActiveRun? { activeRuns.first { $0.id == id } }

    func cancel(_ id: UUID) {
        guard let ar = activeRuns.first(where: { $0.id == id }) else { return }
        if ar.status == .queued {
            activeRuns.removeAll { $0.id == id }
            pump(); objectWillChange.send(); return
        }
        ar.runner.cancel()
        pump(); objectWillChange.send()
    }

    func approve(_ id: UUID, _ ok: Bool) {
        activeRuns.first(where: { $0.id == id })?.runner.respondApproval(ok)
    }

    // MARK: - 调度

    private var inFlight: Int {
        activeRuns.reduce(0) { $0 + (($1.status == .running || $1.status == .needsApproval) ? 1 : 0) }
    }

    private func pump() {
        for ar in activeRuns where ar.status == .queued {
            if inFlight >= maxConcurrent { break }
            launch(ar)
        }
        objectWillChange.send()
    }

    private func launch(_ ar: ActiveRun) {
        ar.status = .running
        ar.runner.start(ar.graph, inputs: ar.inputs) { _, _ in }

        ar.cancellables.append(ar.runner.$pendingApproval.sink { [weak self] pending in
            guard let self else { return }
            ar.status = (pending != nil) ? .needsApproval : (ar.runner.isRunning ? .running : ar.status)
            self.objectWillChange.send()
        })
        ar.cancellables.append(ar.runner.$isRunning.sink { [weak self] running in
            guard let self, !running else { return }
            self.finish(ar)
        })
    }

    private func finish(_ ar: ActiveRun) {
        guard activeRuns.contains(where: { $0.id == ar.id }) else { return }
        ar.status = ar.runner.wasCancelled ? .cancelled : (ar.runner.errorMessage == nil ? .done : .failed)
        ar.cancellables.forEach { $0.cancel() }
        activeRuns.removeAll { $0.id == ar.id }   // 完成后进历史
        pump()
        objectWillChange.send()
    }
}
