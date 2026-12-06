import Foundation

/// 智能体编辑草稿（新建 / 编辑 / 从会话生成时的可编辑内容）
struct AgentDraft {
    var name: String = ""
    var symbol: String = "person.crop.circle"
    var systemPrompt: String = ""
    var modelConfigID: UUID?
    /// 是否限定工具（false = 不限制，随全局）
    var limitTools: Bool = false
    var toolIDs: Set<String> = []
    /// 是否限定技能（false = 不限制）
    var limitSkills: Bool = false
    var skillIDs: Set<String> = []
    var planning: Bool = false
    var delegation: Bool = false
    var overrideModelPrompt: Bool = false

    init() {}

    init(agent: AgentConfig) {
        name = agent.name
        symbol = agent.symbol
        systemPrompt = agent.systemPrompt
        modelConfigID = agent.modelConfigID
        limitTools = agent.toolIDs != nil
        toolIDs = Set(agent.toolIDs ?? [])
        limitSkills = agent.skillIDs != nil
        skillIDs = Set(agent.skillIDs ?? [])
        planning = agent.planning
        delegation = agent.delegation
        overrideModelPrompt = agent.overrideModelPrompt
    }

    func build(id: UUID = UUID(), isBuiltin: Bool = false) -> AgentConfig {
        AgentConfig(id: id,
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    symbol: symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "person.crop.circle" : symbol,
                    systemPrompt: systemPrompt,
                    modelConfigID: modelConfigID,
                    toolIDs: limitTools ? Array(toolIDs).sorted() : nil,
                    skillIDs: limitSkills ? Array(skillIDs).sorted() : nil,
                    planning: planning,
                    delegation: delegation,
                    overrideModelPrompt: overrideModelPrompt,
                    isBuiltin: isBuiltin)
    }
}
