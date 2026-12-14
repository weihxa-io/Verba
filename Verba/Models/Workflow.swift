import Foundation

/// 工作流步骤类型（确定性编排）
enum WorkflowStepKind: String, Codable, CaseIterable, Identifiable {
    case llm        // 模型步骤（流式）
    case agent      // 智能体步骤（带工具，简版工具循环）
    case tool       // 工具步骤（确定性调用内置工具）
    case transform  // 转换步骤（模板拼接，无模型）
    case approval   // 人工确认
    case loop       // 循环（对列表逐项跑子步骤）
    case branch     // 分支（条件 → then/else）

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .llm: return L("模型步骤")
        case .agent: return L("智能体步骤")
        case .tool: return L("工具步骤")
        case .transform: return L("转换步骤")
        case .approval: return L("人工确认")
        case .loop: return L("循环")
        case .branch: return L("分支")
        }
    }

    var symbol: String {
        switch self {
        case .llm: return "text.bubble"
        case .agent: return "person.crop.circle"
        case .tool: return "wrench.and.screwdriver"
        case .transform: return "arrow.triangle.2.circlepath"
        case .approval: return "hand.raised"
        case .loop: return "arrow.triangle.2.circlepath.circle"
        case .branch: return "arrow.triangle.branch"
        }
    }

    /// 是否可容纳子步骤
    var isContainer: Bool { self == .loop || self == .branch }
}

/// 工作流输入参数类型
enum WorkflowInputType: String, Codable, CaseIterable, Identifiable {
    case text
    case longText
    case filePath
    case dirPath
    case select

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .text: return L("文本")
        case .longText: return L("长文本")
        case .filePath: return L("文件路径")
        case .dirPath: return L("目录路径")
        case .select: return L("单选")
        }
    }
}

/// 工作流的输入参数
struct WorkflowInput: Identifiable, Codable, Equatable {
    var id: UUID
    var key: String
    var label: String
    var type: WorkflowInputType
    var required: Bool
    var defaultValue: String
    var options: [String]
    var description: String

    init(id: UUID = UUID(), key: String = "", label: String = "", type: WorkflowInputType = .text,
         required: Bool = true, defaultValue: String = "", options: [String] = [], description: String = "") {
        self.id = id; self.key = key; self.label = label; self.type = type
        self.required = required; self.defaultValue = defaultValue; self.options = options; self.description = description
    }

    private enum CodingKeys: String, CodingKey {
        case id, key, label, type, required, defaultValue, options, description
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        key = try c.decodeIfPresent(String.self, forKey: .key) ?? ""
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        type = try c.decodeIfPresent(WorkflowInputType.self, forKey: .type) ?? .text
        required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? true
        defaultValue = try c.decodeIfPresent(String.self, forKey: .defaultValue) ?? ""
        options = try c.decodeIfPresent([String].self, forKey: .options) ?? []
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
    }
}

/// 步骤的 kind 相关配置（非递归的普通结构体，聚合字段以缩小 WorkflowStep）
struct StepConfig: Codable, Equatable {
    var prompt: String
    var agentID: UUID?
    var modelConfigID: UUID?
    var toolName: String
    var toolArguments: String
    var template: String
    var message: String
    var itemsExpression: String
    var itemVar: String
    var condition: String

    init(prompt: String = "", agentID: UUID? = nil, modelConfigID: UUID? = nil,
         toolName: String = "", toolArguments: String = "", template: String = "",
         message: String = "", itemsExpression: String = "", itemVar: String = "item", condition: String = "") {
        self.prompt = prompt; self.agentID = agentID; self.modelConfigID = modelConfigID
        self.toolName = toolName; self.toolArguments = toolArguments; self.template = template
        self.message = message; self.itemsExpression = itemsExpression; self.itemVar = itemVar; self.condition = condition
    }

    private enum CodingKeys: String, CodingKey {
        case prompt, agentID, modelConfigID, toolName, toolArguments, template, message, itemsExpression, itemVar, condition
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        agentID = try c.decodeIfPresent(UUID.self, forKey: .agentID)
        modelConfigID = try c.decodeIfPresent(UUID.self, forKey: .modelConfigID)
        toolName = try c.decodeIfPresent(String.self, forKey: .toolName) ?? ""
        toolArguments = try c.decodeIfPresent(String.self, forKey: .toolArguments) ?? ""
        template = try c.decodeIfPresent(String.self, forKey: .template) ?? ""
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
        itemsExpression = try c.decodeIfPresent(String.self, forKey: .itemsExpression) ?? ""
        itemVar = try c.decodeIfPresent(String.self, forKey: .itemVar) ?? "item"
        condition = try c.decodeIfPresent(String.self, forKey: .condition) ?? ""
    }
}

/// 一个工作流步骤（**扁平表示**：子树通过 `parentID` 关联，避免递归值类型）
struct WorkflowStep: Identifiable, Codable, Equatable {
    var id: UUID
    var kind: WorkflowStepKind
    var title: String
    var enabled: Bool
    /// 命名输出，供后续 `{{var}}` 引用
    var outputVar: String
    var config: StepConfig
    /// 父步骤 id；nil = 顶层
    var parentID: UUID?
    /// 隶属分支：0 = 顺序体 / loop 体 / branch 的 then；1 = branch 的 else
    var branch: Int
    /// 仅 `.agent` 步骤：限定工具（nil = 不限制，随绑定智能体或全部启用）
    var toolIDs: [String]?
    /// 仅 `.agent` 步骤：限定技能（nil = 不限制）
    var skillIDs: [String]?

    init(id: UUID = UUID(), kind: WorkflowStepKind = .llm, title: String = "", enabled: Bool = true,
         outputVar: String = "", config: StepConfig = StepConfig(), parentID: UUID? = nil, branch: Int = 0,
         toolIDs: [String]? = nil, skillIDs: [String]? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.enabled = enabled
        self.outputVar = outputVar; self.config = config; self.parentID = parentID; self.branch = branch
        self.toolIDs = toolIDs; self.skillIDs = skillIDs
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, title, enabled, outputVar, config, parentID, branch, toolIDs, skillIDs
        // 兼容旧版（递归 children/elseChildren 或平铺字段）
        case prompt, agentID, modelConfigID, toolName, toolArguments, template, message, itemsExpression, itemVar, condition
        case children, elseChildren
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try c.decodeIfPresent(WorkflowStepKind.self, forKey: .kind) ?? .llm
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        outputVar = try c.decodeIfPresent(String.self, forKey: .outputVar) ?? ""
        parentID = try c.decodeIfPresent(UUID.self, forKey: .parentID)
        branch = try c.decodeIfPresent(Int.self, forKey: .branch) ?? 0
        toolIDs = try c.decodeIfPresent([String].self, forKey: .toolIDs)
        skillIDs = try c.decodeIfPresent([String].self, forKey: .skillIDs)
        if let cfg = try c.decodeIfPresent(StepConfig.self, forKey: .config) {
            config = cfg
        } else {
            // 兼容旧字段平铺
            config = StepConfig(
                prompt: try c.decodeIfPresent(String.self, forKey: .prompt) ?? "",
                agentID: try c.decodeIfPresent(UUID.self, forKey: .agentID),
                modelConfigID: try c.decodeIfPresent(UUID.self, forKey: .modelConfigID),
                toolName: try c.decodeIfPresent(String.self, forKey: .toolName) ?? "",
                toolArguments: try c.decodeIfPresent(String.self, forKey: .toolArguments) ?? "",
                template: try c.decodeIfPresent(String.self, forKey: .template) ?? "",
                message: try c.decodeIfPresent(String.self, forKey: .message) ?? "",
                itemsExpression: try c.decodeIfPresent(String.self, forKey: .itemsExpression) ?? "",
                itemVar: try c.decodeIfPresent(String.self, forKey: .itemVar) ?? "item",
                condition: try c.decodeIfPresent(String.self, forKey: .condition) ?? "")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(title, forKey: .title)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(outputVar, forKey: .outputVar)
        try c.encode(config, forKey: .config)
        try c.encodeIfPresent(parentID, forKey: .parentID)
        try c.encode(branch, forKey: .branch)
        try c.encodeIfPresent(toolIDs, forKey: .toolIDs)
        try c.encodeIfPresent(skillIDs, forKey: .skillIDs)
    }
}

/// 工作流触发器
enum WorkflowTriggerMode: String, Codable, CaseIterable, Identifiable {
    case off
    case interval
    case daily
    case watch

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return L("关闭")
        case .interval: return L("每隔 N 分钟")
        case .daily: return L("每天定时")
        case .watch: return L("目录变化时")
        }
    }
}

struct WorkflowTrigger: Codable, Equatable {
    var mode: WorkflowTriggerMode
    var intervalMinutes: Int
    var dailyHour: Int
    var dailyMinute: Int
    var watchPath: String
    var inputKey: String

    init(mode: WorkflowTriggerMode = .off, intervalMinutes: Int = 60, dailyHour: Int = 9,
         dailyMinute: Int = 0, watchPath: String = "", inputKey: String = "input") {
        self.mode = mode; self.intervalMinutes = intervalMinutes; self.dailyHour = dailyHour
        self.dailyMinute = dailyMinute; self.watchPath = watchPath; self.inputKey = inputKey
    }

    private enum CodingKeys: String, CodingKey {
        case mode, intervalMinutes, dailyHour, dailyMinute, watchPath, inputKey
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decodeIfPresent(WorkflowTriggerMode.self, forKey: .mode) ?? .off
        intervalMinutes = try c.decodeIfPresent(Int.self, forKey: .intervalMinutes) ?? 60
        dailyHour = try c.decodeIfPresent(Int.self, forKey: .dailyHour) ?? 9
        dailyMinute = try c.decodeIfPresent(Int.self, forKey: .dailyMinute) ?? 0
        watchPath = try c.decodeIfPresent(String.self, forKey: .watchPath) ?? ""
        inputKey = try c.decodeIfPresent(String.self, forKey: .inputKey) ?? "input"
    }
}

/// 一个工作流（确定性编排）。`steps` 为**扁平**列表（按执行顺序排列）。
struct Workflow: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var description: String
    var inputs: [WorkflowInput]
    var modelConfigID: UUID?
    var workspacePath: String?
    var steps: [WorkflowStep]
    var isBuiltin: Bool
    var trigger: WorkflowTrigger?

    init(id: UUID = UUID(), name: String = "", description: String = "", inputs: [WorkflowInput] = [],
         modelConfigID: UUID? = nil, workspacePath: String? = nil, steps: [WorkflowStep] = [],
         isBuiltin: Bool = false, trigger: WorkflowTrigger? = nil) {
        self.id = id; self.name = name; self.description = description; self.inputs = inputs
        self.modelConfigID = modelConfigID; self.workspacePath = workspacePath
        self.steps = steps; self.isBuiltin = isBuiltin; self.trigger = trigger
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, inputs, modelConfigID, workspacePath, steps, isBuiltin, trigger
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        inputs = try c.decodeIfPresent([WorkflowInput].self, forKey: .inputs) ?? []
        modelConfigID = try c.decodeIfPresent(UUID.self, forKey: .modelConfigID)
        workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
        steps = try c.decodeIfPresent([WorkflowStep].self, forKey: .steps) ?? []
        isBuiltin = try c.decodeIfPresent(Bool.self, forKey: .isBuiltin) ?? false
        trigger = try c.decodeIfPresent(WorkflowTrigger.self, forKey: .trigger)
    }

    /// 顶层步骤
    var rootSteps: [WorkflowStep] { steps.filter { $0.parentID == nil } }

    /// 某步骤在指定分支下的直接子步骤（保持数组顺序）
    func children(of id: UUID, branch: Int = 0) -> [WorkflowStep] {
        steps.filter { $0.parentID == id && $0.branch == branch }
    }
}

/// 内置工作流模板（只读）
enum WorkflowPresets {
    static var builtin: [Workflow] { [writingPipeline, meetingActions, knowledgeReport, singleFileOrganize, illustratedPlan] }

    static var writingPipeline: Workflow { Workflow(
        id: UUID(uuidString: "B0A1C000-0000-4000-8000-000000000001")!,
        name: L("写作流水线"),
        description: L("起草 → 润色 → 审校（可直接改提示词或步骤）"),
        inputs: [WorkflowInput(key: "topic", label: L("主题"), type: .longText)],
        steps: [
            WorkflowStep(kind: .llm, title: L("起草"), outputVar: "draft", config: StepConfig(
                prompt: toolText("请围绕下面的主题起草一篇文章的初稿，结构清晰、内容充实：\n\n{{input.topic}}",
                                 "Draft an article on the topic below: clear structure and substantial content.\n\n{{input.topic}}"))),
            WorkflowStep(kind: .llm, title: L("润色"), outputVar: "polished", config: StepConfig(
                prompt: toolText("请对下面的稿件做润色，保持原意，去掉冗余、让表达更自然：\n\n{{draft}}",
                                 "Polish the following draft, preserving meaning, removing redundancy, and making the prose more natural:\n\n{{draft}}"))),
            WorkflowStep(kind: .llm, title: L("审校"), outputVar: "final", config: StepConfig(
                prompt: toolText("请以审校者视角检查下面文字的事实、逻辑与语病，只输出最终成稿：\n\n{{polished}}",
                                 "As a proofreader, check the facts, logic, and grammar of the text below and output only the final version:\n\n{{polished}}")))
        ],
        isBuiltin: true
    ) }

    static var meetingActions: Workflow { Workflow(
        id: UUID(uuidString: "B0A1C000-0000-4000-8000-000000000002")!,
        name: L("会议纪要 → 行动项"),
        description: L("转录文本 → 要点 → 行动项 →（确认）→ 写入 actions.md"),
        inputs: [
            WorkflowInput(key: "transcript", label: L("会议转录"), type: .longText),
            WorkflowInput(key: "path", label: L("输出文件（相对工作区）"), type: .text, defaultValue: "actions.md")
        ],
        steps: [
            WorkflowStep(kind: .llm, title: L("提取要点"), outputVar: "points", config: StepConfig(
                prompt: toolText("从下面的会议转录中提取要点（分点，简洁）：\n\n{{input.transcript}}",
                                 "Extract the key points (bulleted, concise) from the meeting transcript below:\n\n{{input.transcript}}"))),
            WorkflowStep(kind: .llm, title: L("整理行动项"), outputVar: "actions", config: StepConfig(
                prompt: toolText("基于以下要点，整理出「行动项」清单（负责人/事项/建议期限，缺失则标注待定）：\n\n{{points}}",
                                 "From the key points below, produce an action-items list (owner/task/suggested due; mark unknown as TBD):\n\n{{points}}"))),
            WorkflowStep(kind: .approval, title: L("确认写入"), config: StepConfig(message: L("将把行动项写入工作区文件，确认继续？"))),
            WorkflowStep(kind: .tool, title: L("写入文件"), config: StepConfig(
                toolName: "write_file",
                toolArguments: "{\"path\": \"{{input.path}}\", \"content\": \"{{actions}}\"}"))
        ],
        isBuiltin: true
    ) }

    static var knowledgeReport: Workflow { Workflow(
        id: UUID(uuidString: "B0A1C000-0000-4000-8000-000000000003")!,
        name: L("资料型报告"),
        description: L("问题 → 检索知识库 → 作答 → 审校 → 保存为 .md"),
        inputs: [
            WorkflowInput(key: "question", label: L("问题"), type: .longText),
            WorkflowInput(key: "path", label: L("输出文件（相对工作区）"), type: .text, defaultValue: "report.md")
        ],
        steps: [
            WorkflowStep(kind: .tool, title: L("检索知识库"), outputVar: "hits", config: StepConfig(
                toolName: "search_knowledge", toolArguments: "{\"query\": \"{{input.question}}\"}")),
            WorkflowStep(kind: .llm, title: L("撰写答案"), outputVar: "answer", config: StepConfig(
                prompt: toolText("结合下面的知识库检索结果，回答问题；如资料不足请明确说明。\n\n问题：{{input.question}}\n\n检索结果：\n{{hits}}",
                                 "Answer the question using the knowledge-base results below; state clearly if the material is insufficient.\n\nQuestion: {{input.question}}\n\nResults:\n{{hits}}"))),
            WorkflowStep(kind: .llm, title: L("审校"), outputVar: "final", config: StepConfig(
                prompt: toolText("请检查下面文字的事实、逻辑与语病，只输出最终成稿：\n\n{{answer}}",
                                 "Check the facts, logic and grammar of the text below; output only the final version:\n\n{{answer}}"))),
            WorkflowStep(kind: .tool, title: L("保存报告"), config: StepConfig(
                toolName: "write_file", toolArguments: "{\"path\": \"{{input.path}}\", \"content\": \"{{final}}\"}"))
        ],
        isBuiltin: true
    ) }

    /// 图文计划：联网检索 → 生成自包含 HTML 报告/计划页 → 保存到「知言输出」
    static var illustratedPlan: Workflow { Workflow(
        id: UUID(uuidString: "B0A1C000-0000-4000-8000-000000000005")!,
        name: L("图文计划"),
        description: L("联网检索 → 用模型生成自包含 HTML 报告/计划页（内联 SVG 示意图）→ 保存到「知言输出」"),
        inputs: [WorkflowInput(key: "topic", label: L("主题 / 需求"), type: .longText)],
        steps: [
            WorkflowStep(kind: .agent, title: L("生成图文页面"), outputVar: "page", config: StepConfig(
                prompt: toolText("""
                为「{{input.topic}}」生成一个**完整、自包含的 HTML 报告 / 计划页面**。
                要求：
                - 需要事实 / 攻略时先用 web_search（必要时 web_fetch）检索；
                - 从 <!doctype html> 开始，含 <head>（charset、viewport、title）与 <body>；所有样式写在 <style> 内，用**简洁的浅色设计**（配色/排版/卡片/时间线/响应式），**布局与创意可自由发挥**；**不引用任何外部资源**；
                - 行程路线 / 地图示意 / 时间线 / 图标用**内联 <svg>** 绘制，辅以 emoji；**不要使用网络图片**；
                - 内容自包含、离线可看、结构清晰。
                最后用 save_file 保存：filename 以 .html 结尾，content 为完整 HTML（会存到「知言输出」）。
                对话里只回简短说明，不要粘贴整段 HTML。
                """, """
                Produce a **complete, self-contained HTML report / plan page** for "{{input.topic}}".
                Requirements:
                - For facts / guides, first use web_search (and web_fetch when needed);
                - Start with <!doctype html>, include <head> (charset, viewport, title) and <body>; put all CSS inside <style> with a clean light design system (cards, timeline, responsive, proper typography); do NOT reference any external resources;
                - Draw routes / map sketches / timelines / icons with **inline <svg>**, plus emoji; do NOT use network images;
                - Keep it self-contained, readable offline, and well structured.
                Finally save with save_file: filename ending in .html, content = the full HTML (saved to the "知言输出" folder).
                In the chat, give only a short note; do not paste the whole HTML.
                """)))
        ],
        isBuiltin: true
    ) }

    static var singleFileOrganize: Workflow { Workflow(
        id: UUID(uuidString: "B0A1C000-0000-4000-8000-000000000004")!,
        name: L("单文件整理"),
        description: L("读取文件 → 摘要/改写 → 写回（默认先确认）"),
        inputs: [WorkflowInput(key: "path", label: L("文件（相对工作区）"), type: .filePath)],
        steps: [
            WorkflowStep(kind: .tool, title: L("读取文件"), outputVar: "content", config: StepConfig(
                toolName: "read_file", toolArguments: "{\"path\": \"{{input.path}}\"}")),
            WorkflowStep(kind: .llm, title: L("整理"), outputVar: "organized", config: StepConfig(
                prompt: toolText("请把下面的内容整理得更清晰、结构更好（保持原意与事实）：\n\n{{content}}",
                                 "Reorganize the content below to be clearer and better structured (preserve meaning and facts):\n\n{{content}}"))),
            WorkflowStep(kind: .approval, title: L("确认写回"), config: StepConfig(message: L("将把整理后的内容写回原文件，确认继续？"))),
            WorkflowStep(kind: .tool, title: L("写回文件"), config: StepConfig(
                toolName: "write_file", toolArguments: "{\"path\": \"{{input.path}}\", \"content\": \"{{organized}}\"}"))
        ],
        isBuiltin: true
    ) }
}

/// 工作流运行产物：一次运行中生成或保存的文件。
struct WorkflowArtifact: Identifiable, Codable, Equatable, Hashable {
    enum Kind: String, Codable {
        case saved    // save_file 导出
        case created  // write_file 新建
        case edited   // write_file/edit_file 修改
    }

    var id: UUID
    var path: String
    var name: String
    var kind: Kind
    var createdAt: Date

    init(id: UUID = UUID(), url: URL, kind: Kind, createdAt: Date = Date()) {
        self.id = id
        self.path = url.path
        self.name = url.lastPathComponent
        self.kind = kind
        self.createdAt = createdAt
    }

    var url: URL { URL(fileURLWithPath: path) }

    private enum CodingKeys: String, CodingKey { case id, path, name, kind, createdAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? (path as NSString).lastPathComponent
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .saved
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}
