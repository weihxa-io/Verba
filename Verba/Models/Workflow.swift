import Foundation

/// 工作流步骤类型
enum WorkflowStepKind: String, Codable, CaseIterable, Identifiable {
    case llm
    case approval

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .llm: return L("模型步骤")
        case .approval: return L("人工确认")
        }
    }
}

/// 一个工作流步骤
struct WorkflowStep: Identifiable, Codable, Equatable {
    var id: UUID
    var kind: WorkflowStepKind
    var title: String
    /// 提示词；支持占位符 {{input}}（用户输入）与 {{prev}}（上一步输出）
    var prompt: String
    /// 可选：用某智能体的系统提示词与模型
    var agentID: UUID?
    var enabled: Bool

    init(id: UUID = UUID(),
         kind: WorkflowStepKind = .llm,
         title: String = "",
         prompt: String = "",
         agentID: UUID? = nil,
         enabled: Bool = true) {
        self.id = id
        self.kind = kind
        self.title = title
        self.prompt = prompt
        self.agentID = agentID
        self.enabled = enabled
    }
}

/// 一个线性工作流
struct Workflow: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var description: String
    /// 默认模型（步骤未指定智能体时使用）
    var modelConfigID: UUID?
    var steps: [WorkflowStep]
    var isBuiltin: Bool

    init(id: UUID = UUID(),
         name: String = "",
         description: String = "",
         modelConfigID: UUID? = nil,
         steps: [WorkflowStep] = [],
         isBuiltin: Bool = false) {
        self.id = id
        self.name = name
        self.description = description
        self.modelConfigID = modelConfigID
        self.steps = steps
        self.isBuiltin = isBuiltin
    }
}

/// 内置工作流预设
enum WorkflowPresets {
    static var draft: Workflow { Workflow(
        id: UUID(uuidString: "B0A1C000-0000-4000-8000-000000000001")!,
        name: L("写作流水线"),
        description: L("起草 → 润色 → 审校（可直接改提示词或步骤）"),
        steps: [
            WorkflowStep(title: L("起草"),
                         prompt: toolText("请围绕下面的主题起草一篇文章的初稿，结构清晰、内容充实：\n\n{{input}}",
                                          "Draft an article on the topic below: clear structure and substantial content.\n\n{{input}}")),
            WorkflowStep(title: L("润色"),
                         prompt: toolText("请对下面的稿件做润色，保持原意，去掉冗余、让表达更自然：\n\n{{prev}}",
                                          "Polish the following draft, preserving meaning, removing redundancy, and making the prose more natural:\n\n{{prev}}")),
            WorkflowStep(title: L("审校"),
                         prompt: toolText("请以审校者视角检查下面文字的事实、逻辑与语病，给出修改后的最终稿（只输出成稿）：\n\n{{prev}}",
                                          "As a proofreader, check the facts, logic, and grammar of the text below and output only the final revised version:\n\n{{prev}}"))
        ],
        isBuiltin: true
    ) }

    static var builtin: [Workflow] { [draft] }
}
