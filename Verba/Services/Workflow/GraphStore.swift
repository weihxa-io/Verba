import Foundation

/// 图式工作流仓库：内置模板（由图 JSON 生成，只读）+ 用户工作流（JSON 持久化）。
@MainActor
final class GraphStore: ObservableObject {
    static let shared = GraphStore()

    @Published private(set) var userGraphs: [WorkflowGraph] = []
    private var saveTask: Task<Void, Never>?

    private init() {
        Self.migrateFromLegacyIfNeeded()
        load()
    }

    /// 一次性迁移：切换为图式模型，清空旧的用户工作流与运行历史（存量不保留）。
    private static func migrateFromLegacyIfNeeded() {
        let key = "workflow.graphModel.v1"
        let ud = UserDefaults.standard
        guard !ud.bool(forKey: key) else { return }
        // 清空旧「扁平」用户工作流（内置模板为代码常量，不受影响）
        PersistKV.save([Workflow](), store: "workflows", encoder: JSONEncoder())
        // 清空旧运行历史
        VerbaDB.shared.clearWorkflowRuns()
        WorkflowRunStore.shared.reload()
        ud.set(true, forKey: key)
    }

    var allGraphs: [WorkflowGraph] {
        (Self.builtin + userGraphs)
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    func graph(for id: String) -> WorkflowGraph? { allGraphs.first { $0.id == id } }

    func add(_ g: WorkflowGraph) { userGraphs.append(g); sortAndSave() }

    func update(_ g: WorkflowGraph) {
        guard let i = userGraphs.firstIndex(where: { $0.id == g.id }) else { return }
        userGraphs[i] = g
        sortAndSave()
    }

    func remove(_ id: String) { userGraphs.removeAll { $0.id == id }; sortAndSave() }

    // MARK: - 内置模板（由旧扁平模板转换而来）

    static var builtin: [WorkflowGraph] {
        WorkflowPresets.builtin.map { WorkflowGraph.fromLegacy($0) }
    }

    // MARK: - 持久化

    private static func fileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("workflow-graphs.json")
    }

    private func load() {
        let decoded = PersistKV.load(store: "workflowGraphs", legacy: Self.fileURL(), as: [WorkflowGraph].self, decoder: JSONDecoder()) ?? []
        userGraphs = decoded.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    private func sortAndSave() {
        userGraphs.sort { $0.name.localizedCompare($1.name) == .orderedAscending }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            PersistKV.save(userGraphs, store: "workflowGraphs", encoder: JSONEncoder())
        }
    }
}

extension WorkflowGraph {
    /// 是否为内置模板
    var isBuiltinGraph: Bool { WorkflowPresets.builtin.contains { $0.id.uuidString == id } }

    /// 旧「扁平树」工作流 → 图（P0：线性排布；容器子步骤随后平铺）
    static func fromLegacy(_ wf: Workflow) -> WorkflowGraph {
        var nodes: [GraphNode] = []
        var edges: [GraphEdge] = []
        var y = 0.0
        let startID = "start"
        nodes.append(GraphNode(id: startID, type: .start, title: L("开始"), position: GraphPoint(x: 0, y: y)))
        var prev = startID
        y += 130

        func walk(_ list: [WorkflowStep]) {
            for s in list {
                let nid = s.id.uuidString
                let t = Self.mapKind(s.kind)
                nodes.append(GraphNode(id: nid, type: t,
                                       title: s.title.isEmpty ? s.kind.displayName : s.title,
                                       position: GraphPoint(x: 0, y: y),
                                       outputVar: s.outputVar, config: s.config,
                                       toolIDs: s.toolIDs, skillIDs: s.skillIDs))
                edges.append(GraphEdge(id: "e-\(prev)-\(nid)", source: prev, target: nid,
                                       branch: s.branch == 1 ? "else" : nil))
                prev = nid; y += 130
                walk(wf.children(of: s.id, branch: 0))
                walk(wf.children(of: s.id, branch: 1))
            }
        }
        walk(wf.rootSteps)

        let endID = "end"
        nodes.append(GraphNode(id: endID, type: .end, title: L("结束"), position: GraphPoint(x: 0, y: y)))
        edges.append(GraphEdge(id: "e-\(prev)-\(endID)", source: prev, target: endID))

        return WorkflowGraph(id: wf.id.uuidString, name: wf.name, description: wf.description,
                             inputs: wf.inputs, modelConfigID: wf.modelConfigID,
                             workspacePath: wf.workspacePath, trigger: wf.trigger,
                             nodes: nodes, edges: edges)
    }

    private static func mapKind(_ kind: WorkflowStepKind) -> WorkflowNodeType {
        switch kind {
        case .llm: return .llm
        case .agent: return .agent
        case .tool: return .tool
        case .transform: return .transform
        case .approval: return .transform   // P2 增加 approval 节点
        case .loop: return .transform       // P2 增加 iteration 节点
        case .branch: return .ifElse
        }
    }
}
