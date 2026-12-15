import Foundation

/// 图式工作流运行中心：按图 id 持有 `GraphRunner`，
/// 使运行在切换工作流后仍**后台继续**（并天然支持多图**并行**）。
@MainActor
final class GraphRunCenter: ObservableObject {
    static let shared = GraphRunCenter()

    private var runners: [String: GraphRunner] = [:]

    private init() {}

    /// 取（或创建）某图对应的运行器
    func runner(for graphID: String) -> GraphRunner {
        if let r = runners[graphID] { return r }
        let r = GraphRunner()
        runners[graphID] = r
        return r
    }

    /// 是否有任意运行在进行
    var hasActive: Bool { runners.values.contains { $0.isRunning } }
}
