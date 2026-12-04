import Foundation

struct Conversation: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var messages: [Message]
    /// 会话类别，创建时定死
    var kind: ConversationKind
    /// 当前使用的模型配置
    var modelConfigID: UUID
    var createdAt: Date
    var updatedAt: Date
    /// 较早对话的滚动摘要（压缩后的上下文）
    var summary: String?
    /// 摘要覆盖到的最后一条消息；其后的消息按原文发送
    var summaryCutoffMessageID: UUID?

    init(id: UUID = UUID(),
         title: String = "新对话",
         messages: [Message] = [],
         kind: ConversationKind = .chat,
         modelConfigID: UUID = UUID(),
         createdAt: Date = Date(),
         updatedAt: Date = Date(),
         summary: String? = nil,
         summaryCutoffMessageID: UUID? = nil) {
        self.id = id
        self.title = title
        self.messages = messages
        self.kind = kind
        self.modelConfigID = modelConfigID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.summary = summary
        self.summaryCutoffMessageID = summaryCutoffMessageID
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, messages, kind, modelConfigID, createdAt, updatedAt
        case summary, summaryCutoffMessageID
    }

    // 全部字段容错解码：开发期允许旧文件缺字段
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "新对话"
        messages = try c.decodeIfPresent([Message].self, forKey: .messages) ?? []
        kind = try c.decodeIfPresent(ConversationKind.self, forKey: .kind) ?? .chat
        modelConfigID = try c.decodeIfPresent(UUID.self, forKey: .modelConfigID) ?? UUID()
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        summaryCutoffMessageID = try c.decodeIfPresent(UUID.self, forKey: .summaryCutoffMessageID)
    }
}
