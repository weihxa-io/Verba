import Foundation

/// 智能体：把「系统提示词 + 模型 + 工具子集 + 技能子集 + 规划/委派」打包成一个可命名、可复用的配置。
struct AgentConfig: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    /// SF Symbol 名称
    var symbol: String
    var systemPrompt: String
    /// 绑定的模型；nil = 跟随会话当前模型
    var modelConfigID: UUID?
    /// 限定工具（只收窄，不能授予）；nil = 不限制（随全局开关）
    var toolIDs: [String]?
    /// 限定技能；nil = 不限制（随技能启用状态）
    var skillIDs: [String]?
    /// 注入 todo_write 规划能力
    var planning: Bool
    /// 注入 delegate 子代理能力
    var delegation: Bool
    /// true = 智能体提示词替换模型 systemPrompt；false = 追加
    var overrideModelPrompt: Bool
    var isBuiltin: Bool

    init(id: UUID = UUID(),
         name: String,
         symbol: String = "person.crop.circle",
         systemPrompt: String = "",
         modelConfigID: UUID? = nil,
         toolIDs: [String]? = nil,
         skillIDs: [String]? = nil,
         planning: Bool = false,
         delegation: Bool = false,
         overrideModelPrompt: Bool = false,
         isBuiltin: Bool = false) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.systemPrompt = systemPrompt
        self.modelConfigID = modelConfigID
        self.toolIDs = toolIDs
        self.skillIDs = skillIDs
        self.planning = planning
        self.delegation = delegation
        self.overrideModelPrompt = overrideModelPrompt
        self.isBuiltin = isBuiltin
    }

    /// 是否具备智能体能力（规划或委派）
    var isAgentic: Bool { planning || delegation }
}
