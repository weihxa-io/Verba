import Foundation

/// 运行轨迹仓库：内存保留最近若干次生成的时间线（按会话可查）。
@MainActor
final class TraceStore: ObservableObject {
    static let shared = TraceStore()

    /// 全部运行（新→旧），上限 maxRuns 条
    @Published private(set) var runs: [RunTrace] = []
    /// runID → 下标（快速定位）
    private var indexByID: [UUID: Int] = [:]

    /// 内存缓存的运行条数上限
    private let maxRuns = 20
    /// 每个会话在数据库中保留的轨迹条数上限
    private static let keepPerConversation = 20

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

    /// 结束运行（完成后仅此一次持久化到 verba.sqlite）
    func finish(_ runID: UUID?) {
        guard let runID, let index = indexByID[runID], runs.indices.contains(index) else { return }
        runs[index].finishedAt = Date()
        let run = runs[index]
        persist(run)
    }

    // MARK: - 持久化

    private func persist(_ run: RunTrace) {
        guard let data = try? JSONEncoder().encode(run) else { return }
        VerbaDB.shared.saveTrace(id: run.id,
                                 conversationID: run.conversationID,
                                 startedAt: run.startedAt,
                                 finishedAt: run.finishedAt,
                                 data: data)
        VerbaDB.shared.pruneTraces(conversationID: run.conversationID, keep: Self.keepPerConversation)
    }

    /// 内存未命中时从数据库按需加载（用于查看较早的运行详情）
    func loadIfNeeded(_ runID: UUID) {
        guard indexByID[runID] == nil else { return }
        guard let data = VerbaDB.shared.traceData(id: runID),
              let run = try? JSONDecoder().decode(RunTrace.self, from: data) else { return }
        runs.insert(run, at: 0)
        reindex()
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
