import Foundation

struct Conversation: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var messages: [Message]
    /// 当前使用的模型配置
    var modelConfigID: UUID
    var createdAt: Date
    var updatedAt: Date
    /// 较早对话的滚动摘要（压缩后的上下文）
    var summary: String?
    /// 摘要覆盖到的最后一条消息；其后的消息按原文发送
    var summaryCutoffMessageID: UUID?
    /// 智能体模式：注入规划/子代理能力（已弃用，由 agentID 取代，保留以兼容旧数据）
    var agentMode: Bool
    /// 当前会话使用的智能体；nil = 普通对话
    var agentID: UUID?
    /// 本会话绑定的工作区根目录（绝对路径）；nil = 未选择工作区（文件工具不可用）
    var workspacePath: String?
    /// 工作区模式（仅绑定工作区时生效）；nil 视为 .work
    var workspaceMode: WorkspaceMode?
    /// 本会话是否在每条消息自动检索本地知识库；nil 视为 true
    var knowledgeEnabled: Bool?

    /// 有效工作区模式（未设置→工作）
    var effectiveWorkspaceMode: WorkspaceMode { workspaceMode ?? .work }
    /// 是否处于「计划模式」且已绑定工作区
    var isPlanMode: Bool { workspacePath != nil && effectiveWorkspaceMode == .plan }

    init(id: UUID = UUID(),
         title: String = "新对话",
         messages: [Message] = [],
         modelConfigID: UUID = UUID(),
         createdAt: Date = Date(),
         updatedAt: Date = Date(),
         summary: String? = nil,
         summaryCutoffMessageID: UUID? = nil,
         agentMode: Bool = false,
         agentID: UUID? = nil,
         workspacePath: String? = nil,
         workspaceMode: WorkspaceMode? = nil,
         knowledgeEnabled: Bool? = nil) {
        self.id = id
        self.title = title
        self.messages = messages
        self.modelConfigID = modelConfigID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.summary = summary
        self.summaryCutoffMessageID = summaryCutoffMessageID
        self.agentMode = agentMode
        self.agentID = agentID
        self.workspacePath = workspacePath
        self.workspaceMode = workspaceMode
        self.knowledgeEnabled = knowledgeEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, messages, modelConfigID, createdAt, updatedAt
        case summary, summaryCutoffMessageID, agentMode, agentID, workspacePath, workspaceMode, knowledgeEnabled
    }

    // 全部字段容错解码：开发期允许旧文件缺字段
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "新对话"
        messages = try c.decodeIfPresent([Message].self, forKey: .messages) ?? []
        modelConfigID = try c.decodeIfPresent(UUID.self, forKey: .modelConfigID) ?? UUID()
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        summaryCutoffMessageID = try c.decodeIfPresent(UUID.self, forKey: .summaryCutoffMessageID)
        agentMode = try c.decodeIfPresent(Bool.self, forKey: .agentMode) ?? false
        agentID = try c.decodeIfPresent(UUID.self, forKey: .agentID)
        workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
        workspaceMode = try c.decodeIfPresent(WorkspaceMode.self, forKey: .workspaceMode)
        knowledgeEnabled = try c.decodeIfPresent(Bool.self, forKey: .knowledgeEnabled)
    }
}
