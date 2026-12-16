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

    // MARK: - 内置模板（旧扁平模板转换 + 手绘综合示例）

    private static var builtinCache: [WorkflowGraph]?

    static var builtin: [WorkflowGraph] {
        if let c = builtinCache { return c }
        let v = WorkflowPresets.builtin.map { WorkflowGraph.fromLegacy($0) } + [sampleGraph, sampleIterateGraph]
        builtinCache = v
        return v
    }

    /// 内置图 id 集合（非隔离，供 isBuiltinGraph 使用，避免反复重建）
    nonisolated static let builtinIDs: Set<String> = {
        var s = Set(WorkflowPresets.builtin.map { $0.id.uuidString })
        s.insert(sampleGraph.id)
        s.insert(sampleIterateGraph.id)
        return s
    }()

    /// 手绘综合示例：用上全部节点类型（并行/汇聚/分支/逐项/人工确认/产物）。
    nonisolated static var sampleGraph: WorkflowGraph {
        let inputs = [
            WorkflowInput(key: "topic", label: L("主题"), type: .longText, required: true),
            WorkflowInput(key: "items", label: L("关注点（每行一个）"), type: .longText)
        ]

        func p(_ x: Double, _ y: Double) -> GraphPoint { GraphPoint(x: x, y: y) }

        let nodes: [GraphNode] = [
            GraphNode(id: "start", type: .start, title: L("开始"), position: p(0, 0)),
            GraphNode(id: "kb", type: .knowledge, title: L("检索知识库"), position: p(-160, 150),
                      outputVar: "kb", config: StepConfig(prompt: "{{input.topic}}")),
            GraphNode(id: "web", type: .tool, title: L("联网检索"), position: p(160, 150),
                      outputVar: "web", config: StepConfig(toolName: "search_web",
                                                           toolArguments: "{\"query\": \"{{input.topic}}\"}")),
            GraphNode(id: "agg", type: .aggregator, title: L("汇总资料"), position: p(0, 290),
                      outputVar: "refs"),
            GraphNode(id: "agent", type: .agent, title: L("逐项调研"), position: p(0, 410),
                      outputVar: "findings",
                      config: StepConfig(prompt: "针对「{{item}}」，结合参考要点给出该关注点的调研结论（要点式）：\n\n{{refs}}",
                                         itemsExpression: "{{input.items}}", itemVar: "item"),
                      iterates: true),
            GraphNode(id: "branch", type: .ifElse, title: L("是否有参考资料"), position: p(0, 540),
                      config: StepConfig(condition: "{{refs}}")),
            GraphNode(id: "draftTrue", type: .llm, title: L("撰写报告"), position: p(-200, 670),
                      outputVar: "report",
                      config: StepConfig(prompt: "基于以下调研要点，撰写一份结构清晰的《{{input.topic}} 竞品调研报告》：\n\n{{findings}}")),
            GraphNode(id: "appr", type: .approval, title: L("人工确认"), position: p(220, 670),
                      config: StepConfig(message: L("未检索到参考资料，将基于已有信息直接撰写，确认继续？"))),
            GraphNode(id: "draftFalse", type: .llm, title: L("保守撰写"), position: p(220, 800),
                      outputVar: "report",
                      config: StepConfig(prompt: "在参考资料较少的情况下，基于以下要点撰写一份《{{input.topic}} 竞品调研报告》（对不确定处标注）：\n\n{{findings}}")),
            GraphNode(id: "transform", type: .transform, title: L("拼装成稿"), position: p(0, 930),
                      outputVar: "final",
                      config: StepConfig(template: "# {{input.topic}} 竞品调研报告\n\n{{report}}")),
            GraphNode(id: "save", type: .tool, title: L("保存文件"), position: p(0, 1050),
                      config: StepConfig(toolName: "save_file",
                                         toolArguments: "{\"content\": \"{{final}}\", \"filename\": \"{{input.topic}}-竞品调研.md\"}")),
            GraphNode(id: "end", type: .end, title: L("结束"), position: p(0, 1170))
        ]

        let edges: [GraphEdge] = [
            GraphEdge(id: "e-start-kb", source: "start", target: "kb"),
            GraphEdge(id: "e-start-web", source: "start", target: "web"),
            GraphEdge(id: "e-kb-agg", source: "kb", target: "agg"),
            GraphEdge(id: "e-web-agg", source: "web", target: "agg"),
            GraphEdge(id: "e-agg-agent", source: "agg", target: "agent"),
            GraphEdge(id: "e-agent-branch", source: "agent", target: "branch"),
            GraphEdge(id: "e-branch-true", source: "branch", target: "draftTrue",
                      sourceHandle: "true", branch: "true"),
            GraphEdge(id: "e-branch-false", source: "branch", target: "appr",
                      sourceHandle: "false", branch: "false"),
            GraphEdge(id: "e-appr-draftFalse", source: "appr", target: "draftFalse"),
            GraphEdge(id: "e-draftTrue-transform", source: "draftTrue", target: "transform"),
            GraphEdge(id: "e-draftFalse-transform", source: "draftFalse", target: "transform"),
            GraphEdge(id: "e-transform-save", source: "transform", target: "save"),
            GraphEdge(id: "e-save-end", source: "save", target: "end")
        ]

        return WorkflowGraph(
            id: "B0A1C000-0000-4000-8000-000000000099",
            name: L("综合示例 · 竞品调研报告"),
            description: L("联网+知识库并行检索 → 汇总 → 智能体逐项调研 → 条件分支（有无资料）→ 人工确认 → 起草 → 拼装 → 保存文件（演示全部节点类型）"),
            inputs: inputs, nodes: nodes, edges: edges)
    }

    /// 手绘示例：演示「迭代子图（多步 body）」——对列表每项跑「模型→转换」两步。
    nonisolated static var sampleIterateGraph: WorkflowGraph {
        func p(_ x: Double, _ y: Double) -> GraphPoint { GraphPoint(x: x, y: y) }

        let nodes: [GraphNode] = [
            GraphNode(id: "start", type: .start, title: L("开始"), position: p(0, 0)),
            GraphNode(id: "iter", type: .llm, title: L("逐项整理"), position: p(0, 170),
                      outputVar: "result",
                      config: StepConfig(prompt: "整理这一项：{{item}}",
                                         itemsExpression: "{{input.items}}", itemVar: "item"),
                      iterates: true),
            GraphNode(id: "summary", type: .transform, title: L("汇总"), position: p(0, 340),
                      outputVar: "final",
                      config: StepConfig(template: "整理结果：\n\n{{result}}")),
            GraphNode(id: "end", type: .end, title: L("结束"), position: p(0, 510))
        ]
        let edges: [GraphEdge] = [
            GraphEdge(id: "e-start-iter", source: "start", target: "iter"),
            GraphEdge(id: "e-iter-summary", source: "iter", target: "summary"),
            GraphEdge(id: "e-summary-end", source: "summary", target: "end")
        ]

        // 迭代体的「多步」子流程：模型 → 转换
        let bodyNodes: [GraphNode] = [
            GraphNode(id: "b-model", type: .llm, title: L("整理并润色"), position: p(0, 0),
                      outputVar: "one",
                      config: StepConfig(prompt: "把下面这一项整理并润色成更简洁通顺的一句话：\n\n{{item}}")),
            GraphNode(id: "b-trans", type: .transform, title: L("要点化"), position: p(0, 170),
                      outputVar: "bullet",
                      config: StepConfig(template: "• {{one}}"))
        ]
        let bodyEdges: [GraphEdge] = [
            GraphEdge(id: "e-b-model-trans", source: "b-model", target: "b-trans")
        ]

        return WorkflowGraph(
            id: "B0A1C000-0000-4000-8000-000000000098",
            name: L("逐项整理（迭代子图示例）"),
            description: L("对「清单」的每一项，跑子流程「模型→转换」两步，再把结果汇总（演示迭代子图/多步 body）"),
            inputs: [WorkflowInput(key: "items", label: L("待整理清单（每行一项）"), type: .longText, required: true)],
            nodes: nodes, edges: edges,
            subgraphs: ["iter": SubGraph(nodes: bodyNodes, edges: bodyEdges)])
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
            WorkflowTriggerService.shared.reload()
        }
    }
}

extension WorkflowGraph {
    /// 是否为内置模板
    var isBuiltinGraph: Bool { GraphStore.builtinIDs.contains(id) }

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
        case .approval: return .approval
        case .loop: return .transform       // 逐项执行后续以节点开关表达
        case .branch: return .ifElse
        }
    }
}
