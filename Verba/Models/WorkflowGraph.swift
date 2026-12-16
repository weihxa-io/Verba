import Foundation

/// 图式工作流的节点类型（P0 子集；迭代/聚合/知识库/HTTP 等后续阶段加入）
enum WorkflowNodeType: String, Codable, CaseIterable, Identifiable {
    case start
    case llm
    case agent
    case tool
    case knowledge
    case transform
    case aggregator
    case ifElse
    case approval
    case end

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .start: return L("开始")
        case .llm: return L("模型")
        case .agent: return L("智能体")
        case .tool: return L("工具")
        case .knowledge: return L("知识库")
        case .transform: return L("转换")
        case .aggregator: return L("聚合")
        case .ifElse: return L("条件")
        case .approval: return L("人工确认")
        case .end: return L("结束")
        }
    }

    var symbol: String {
        switch self {
        case .start: return "play.circle"
        case .llm: return "text.bubble"
        case .agent: return "person.crop.circle"
        case .tool: return "wrench.and.screwdriver"
        case .knowledge: return "books.vertical"
        case .transform: return "arrow.triangle.2.circlepath"
        case .aggregator: return "arrow.triangle.merge"
        case .ifElse: return "arrow.triangle.branch"
        case .approval: return "hand.raised"
        case .end: return "stop.circle"
        }
    }

    /// 是否需要模型
    var needsModel: Bool { self == .llm || self == .agent }
}

/// 节点在图上的坐标
struct GraphPoint: Codable, Equatable {
    var x: Double
    var y: Double

    init(x: Double = 0, y: Double = 0) { self.x = x; self.y = y }
}

/// 图节点：结构 + 位置 + 配置（config 复用 StepConfig）
struct GraphNode: Identifiable, Codable, Equatable {
    var id: String
    var type: WorkflowNodeType
    var title: String
    var position: GraphPoint
    var outputVar: String
    var config: StepConfig
    /// 仅 .agent：限定工具（nil=不限制）
    var toolIDs: [String]?
    /// 仅 .agent：限定技能（nil=不限制）
    var skillIDs: [String]?
    /// 是否对本节点「逐项执行」（配合 config.itemsExpression / itemVar）
    var iterates: Bool

    init(id: String = UUID().uuidString, type: WorkflowNodeType = .llm, title: String = "",
         position: GraphPoint = GraphPoint(), outputVar: String = "", config: StepConfig = StepConfig(),
         toolIDs: [String]? = nil, skillIDs: [String]? = nil, iterates: Bool = false) {
        self.id = id; self.type = type; self.title = title
        self.position = position; self.outputVar = outputVar; self.config = config
        self.toolIDs = toolIDs; self.skillIDs = skillIDs; self.iterates = iterates
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, title, position, outputVar, config, toolIDs, skillIDs, iterates
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        type = try c.decodeIfPresent(WorkflowNodeType.self, forKey: .type) ?? .llm
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        position = try c.decodeIfPresent(GraphPoint.self, forKey: .position) ?? GraphPoint()
        outputVar = try c.decodeIfPresent(String.self, forKey: .outputVar) ?? ""
        config = try c.decodeIfPresent(StepConfig.self, forKey: .config) ?? StepConfig()
        toolIDs = try c.decodeIfPresent([String].self, forKey: .toolIDs)
        skillIDs = try c.decodeIfPresent([String].self, forKey: .skillIDs)
        iterates = try c.decodeIfPresent(Bool.self, forKey: .iterates) ?? false
    }
}

/// 图边：source → target；branch 用于条件分支标签（P1+）
struct GraphEdge: Identifiable, Codable, Equatable {
    var id: String
    var source: String
    var target: String
    var sourceHandle: String?
    var targetHandle: String?
    var branch: String?

    init(id: String = UUID().uuidString, source: String, target: String,
         sourceHandle: String? = nil, targetHandle: String? = nil, branch: String? = nil) {
        self.id = id; self.source = source; self.target = target
        self.sourceHandle = sourceHandle; self.targetHandle = targetHandle; self.branch = branch
    }

    private enum CodingKeys: String, CodingKey { case id, source, target, sourceHandle, targetHandle, branch }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        target = try c.decodeIfPresent(String.self, forKey: .target) ?? ""
        sourceHandle = try c.decodeIfPresent(String.self, forKey: .sourceHandle)
        targetHandle = try c.decodeIfPresent(String.self, forKey: .targetHandle)
        branch = try c.decodeIfPresent(String.self, forKey: .branch)
    }
}

/// 一个图式工作流
/// 迭代节点的「子流程」体（多步）；扁平存储，避免递归值类型
struct SubGraph: Codable, Equatable {
    var nodes: [GraphNode]
    var edges: [GraphEdge]

    init(nodes: [GraphNode] = [], edges: [GraphEdge] = []) {
        self.nodes = nodes; self.edges = edges
    }

    private enum CodingKeys: String, CodingKey { case nodes, edges }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nodes = try c.decodeIfPresent([GraphNode].self, forKey: .nodes) ?? []
        edges = try c.decodeIfPresent([GraphEdge].self, forKey: .edges) ?? []
    }

    /// 用画布几何数据更新（保留已存在节点 config；新增给默认）
    mutating func applyCanvas(_ p: WorkflowGraph.CanvasPayload) {
        let existing = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        nodes = p.nodes.map { cn in
            if var old = existing[cn.id] {
                old.type = cn.type; old.title = cn.title; old.position = cn.position
                return old
            }
            return GraphNode(id: cn.id, type: cn.type, title: cn.title, position: cn.position)
        }
        edges = p.edges.map {
            GraphEdge(id: $0.id, source: $0.source, target: $0.target,
                      sourceHandle: $0.sourceHandle, targetHandle: $0.targetHandle, branch: $0.branch)
        }
    }
}

struct WorkflowGraph: Identifiable, Codable, Equatable {
    var version: Int
    var id: String
    var name: String
    var description: String
    var inputs: [WorkflowInput]
    var modelConfigID: UUID?
    var workspacePath: String?
    var trigger: WorkflowTrigger?
    var nodes: [GraphNode]
    var edges: [GraphEdge]
    /// 迭代节点的子流程体：key = 迭代节点 id（全局扁平映射，避免递归值类型）
    var subgraphs: [String: SubGraph]

    init(version: Int = 1, id: String = UUID().uuidString, name: String = "", description: String = "",
         inputs: [WorkflowInput] = [], modelConfigID: UUID? = nil, workspacePath: String? = nil,
         trigger: WorkflowTrigger? = nil, nodes: [GraphNode] = [], edges: [GraphEdge] = [],
         subgraphs: [String: SubGraph] = [:]) {
        self.version = version; self.id = id; self.name = name; self.description = description
        self.inputs = inputs; self.modelConfigID = modelConfigID; self.workspacePath = workspacePath
        self.trigger = trigger; self.nodes = nodes; self.edges = edges; self.subgraphs = subgraphs
    }

    private enum CodingKeys: String, CodingKey {
        case version, id, name, description, inputs, modelConfigID, workspacePath, trigger, nodes, edges, subgraphs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        inputs = try c.decodeIfPresent([WorkflowInput].self, forKey: .inputs) ?? []
        modelConfigID = try c.decodeIfPresent(UUID.self, forKey: .modelConfigID)
        workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
        trigger = try c.decodeIfPresent(WorkflowTrigger.self, forKey: .trigger)
        nodes = try c.decodeIfPresent([GraphNode].self, forKey: .nodes) ?? []
        edges = try c.decodeIfPresent([GraphEdge].self, forKey: .edges) ?? []
        subgraphs = try c.decodeIfPresent([String: SubGraph].self, forKey: .subgraphs) ?? [:]
    }

    var uuid: UUID? { UUID(uuidString: id) }

    func node(_ id: String) -> GraphNode? { nodes.first { $0.id == id } }

    /// 环检测：拓扑排序能覆盖所有节点则无环
    var hasCycle: Bool {
        var indeg: [String: Int] = [:]
        for n in nodes { indeg[n.id] = 0 }
        for e in edges where indeg[e.target] != nil { indeg[e.target, default: 0] += 1 }
        var queue = indeg.filter { $0.value == 0 }.map { $0.key }
        var visited = 0
        var adj: [String: [String]] = [:]
        for e in edges { adj[e.source, default: []].append(e.target) }
        while let cur = queue.popLast() {
            visited += 1
            for next in adj[cur] ?? [] {
                indeg[next, default: 0] -= 1
                if indeg[next] == 0 { queue.append(next) }
            }
        }
        return visited != nodes.count
    }

    // MARK: - 与画布（JS）交换的几何载荷

    struct CanvasNode: Codable {
        var id: String; var type: WorkflowNodeType; var title: String; var position: GraphPoint
        /// 是否迭代节点（可打开子流程）
        var iterates: Bool?
    }
    struct CanvasEdge: Codable {
        var id: String; var source: String; var target: String
        var sourceHandle: String?; var targetHandle: String?; var branch: String?
    }
    struct CanvasPayload: Codable {
        var version: Int; var id: String; var name: String; var description: String
        var nodes: [CanvasNode]; var edges: [CanvasEdge]
        var inputs: [String] = []
        /// 只读（运行视图）；JS 回传时可缺省
        var readonly: Bool?
    }

    /// 发送给画布的几何数据（不含 config，避免暴露提示词）
    func canvasPayload(readonly: Bool = false) -> CanvasPayload {
        CanvasPayload(
            version: version, id: id, name: name, description: description,
            nodes: nodes.map { CanvasNode(id: $0.id, type: $0.type, title: $0.title, position: $0.position, iterates: $0.iterates) },
            edges: edges.map { CanvasEdge(id: $0.id, source: $0.source, target: $0.target,
                                          sourceHandle: $0.sourceHandle, targetHandle: $0.targetHandle, branch: $0.branch) },
            inputs: inputs.map { $0.key.isEmpty ? $0.label : $0.key },
            readonly: readonly
        )
    }

    /// 用画布回传的几何数据更新（保留已存在节点的 config；新增节点给默认 config）
    mutating func applyCanvas(_ p: CanvasPayload) {
        let existing = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        nodes = p.nodes.map { cn in
            if var old = existing[cn.id] {
                old.type = cn.type; old.title = cn.title; old.position = cn.position
                return old
            }
            return GraphNode(id: cn.id, type: cn.type, title: cn.title, position: cn.position)
        }
        edges = p.edges.map {
            GraphEdge(id: $0.id, source: $0.source, target: $0.target,
                      sourceHandle: $0.sourceHandle, targetHandle: $0.targetHandle, branch: $0.branch)
        }
        if !p.name.isEmpty { name = p.name }
        description = p.description
    }
}

/// 工作流相关错误的可读信息（供图执行器等使用）
enum WorkflowError: LocalizedError {
    case noModel
    case noKey
    case noSteps
    case toolMissing(String)
    case graphCycle
    case graphStuck

    var errorDescription: String? {
        switch self {
        case .noModel: return L("没有可用模型：请在工作流里指定默认模型，或先配置一个对话模型。")
        case .noKey: return L("所选模型的服务商未配置 API Key。")
        case .noSteps: return L("该工作流没有启用的步骤。")
        case .toolMissing(let name): return String(format: L("未找到工具：%@"), name)
        case .graphCycle: return L("工作流图存在环，无法执行。")
        case .graphStuck: return L("工作流图无法推进（可能存在不可达或死锁的节点）。")
        }
    }
}
