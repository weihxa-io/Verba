import Foundation

enum MessageRole: String, Codable {
    case system
    case user
    case assistant
    /// 工具返回消息（阶段 9 预留）
    case tool
}

/// 助手消息的处理状态（主要用于图片生成）；旧数据缺省视为已完成
enum MessageStatus: String, Codable {
    case done
    case generating
    case failed
}

struct Message: Identifiable, Codable, Equatable {
    let id: UUID
    var role: MessageRole
    var content: String
    /// assistant 消息可携带的工具调用（阶段 9 预留）
    var toolCalls: [ToolCall]?
    /// 工具消息对应的调用 ID（阶段 9 预留）
    var toolCallID: String?
    /// 工具名（阶段 9 预留）
    var name: String?
    var createdAt: Date
    /// 图片文件名（相对 images 目录），仅图片消息有值
    var imageLocalPath: String?
    var imageWidth: Int?
    var imageHeight: Int?
    /// 处理状态；nil 与 .done 等价
    var status: MessageStatus?
    /// 本轮问答的总耗时（秒），仅最终助手回答有值
    var duration: TimeInterval?

    init(id: UUID = UUID(),
         role: MessageRole,
         content: String,
         toolCalls: [ToolCall]? = nil,
         toolCallID: String? = nil,
         name: String? = nil,
         createdAt: Date = Date(),
         imageLocalPath: String? = nil,
         imageWidth: Int? = nil,
         imageHeight: Int? = nil,
         status: MessageStatus? = nil,
         duration: TimeInterval? = nil) {
        self.id = id
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.name = name
        self.createdAt = createdAt
        self.imageLocalPath = imageLocalPath
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.status = status
        self.duration = duration
    }

    private enum CodingKeys: String, CodingKey {
        case id, role, content, toolCalls, toolCallID, name, createdAt
        case imageLocalPath, imageWidth, imageHeight, status, duration
    }

    // 容错解码：旧文件默认 assistant / 空内容 / 已完成状态
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        role = try c.decodeIfPresent(MessageRole.self, forKey: .role) ?? .assistant
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        toolCalls = try c.decodeIfPresent([ToolCall].self, forKey: .toolCalls)
        toolCallID = try c.decodeIfPresent(String.self, forKey: .toolCallID)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        imageLocalPath = try c.decodeIfPresent(String.self, forKey: .imageLocalPath)
        imageWidth = try c.decodeIfPresent(Int.self, forKey: .imageWidth)
        imageHeight = try c.decodeIfPresent(Int.self, forKey: .imageHeight)
        // 旧数据没有 status 字段，只要没有图片路径就视为已完成
        let decodedStatus = try c.decodeIfPresent(MessageStatus.self, forKey: .status)
        status = decodedStatus ?? (imageLocalPath == nil ? nil : .done)
        duration = try c.decodeIfPresent(TimeInterval.self, forKey: .duration)
    }
}
