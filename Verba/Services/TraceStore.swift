import Foundation

/// 运行轨迹仓库：内存保留最近若干次生成的时间线（按会话可查）。
@MainActor
final class TraceStore: ObservableObject {
    static let shared = TraceStore()

    /// 全部运行（新→旧），上限 maxRuns 条
    @Published private(set) var runs: [RunTrace] = []
    /// runID → 下标（快速定位）
    private var indexByID: [UUID: Int] = [:]

    private let maxRuns = 20

    private init() {}

    // MARK: - 生命周期

    /// 开始一次运行，返回 runID
    @discardableResult
    func beginRun(conversationID: UUID) -> UUID {
        let run = RunTrace(id: UUID(), conversationID: conversationID, startedAt: Date(), events: [])
        runs.insert(run, at: 0)
        reindex()
        VerbaLog.chat.debug("轨迹开始 会话=\(conversationID.uuidString, privacy: .public)")
        return run.id
    }

    /// 追加一个事件
    func record(_ runID: UUID?, _ event: TraceEvent) {
        guard let runID, let index = indexByID[runID], runs.indices.contains(index) else { return }
        runs[index].events.append(event)
    }

    /// 结束运行
    func finish(_ runID: UUID?) {
        guard let runID, let index = indexByID[runID], runs.indices.contains(index) else { return }
        runs[index].finishedAt = Date()
    }

    // MARK: - 查询

    func trace(_ runID: UUID?) -> RunTrace? {
        guard let runID, let index = indexByID[runID], runs.indices.contains(index) else { return nil }
        return runs[index]
    }

    func latest(for conversationID: UUID) -> RunTrace? {
        runs.first { $0.conversationID == conversationID }
    }

    // MARK: - 内部

    private func reindex() {
        if runs.count > maxRuns {
            let removed = runs.suffix(from: maxRuns)
            for run in removed { indexByID.removeValue(forKey: run.id) }
            runs = Array(runs.prefix(maxRuns))
        }
        indexByID.removeAll(keepingCapacity: true)
        for (index, run) in runs.enumerated() { indexByID[run.id] = index }
    }
}
