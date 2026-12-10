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

/// 派生来源：这条用户消息是由某条消息「编辑」或「重新回答」追加而来
enum DerivationKind: String, Codable {
    case edit
    case reask

    var displayName: String {
        switch self {
        case .edit: return L("编辑")
        case .reask: return L("重新回答")
        }
    }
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
    /// 派生来源消息 id（编辑/重新回答时，指向被编辑/被重问的那条消息）
    var derivedFromMessageID: UUID?
    /// 派生类型（编辑 / 重新回答）
    var derivation: DerivationKind?
    /// 本轮生成对应的运行轨迹 id（仅本次会话内存中有对应轨迹）
    var traceRunID: UUID?
    /// 工具结果的展示详情（如改动 diff / 命令）；仅用于界面展示，不发送给模型
    var toolDetail: String?
    /// 推理模型的思考内容（reasoning_content / reasoning）；仅用于界面展示，不发送给模型
    var reasoning: String?
    /// 推理消耗的 token 数（若服务端提供）
    var reasoningTokens: Int?
    /// 本轮自动检索命中的本地知识库文件（绝对路径）；仅展示
    var knowledgeSources: [String]?
    /// 与 knowledgeSources 对应的相似度
    var knowledgeScores: [Float]?
    /// 命中文件中的图片（本地绝对路径或远程 URL）；仅展示
    var knowledgeImages: [String]?
    /// 与 knowledgeSources 对应的显示名（如笔记标题）
    var knowledgeSourceNames: [String]?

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
         duration: TimeInterval? = nil,
         derivedFromMessageID: UUID? = nil,
         derivation: DerivationKind? = nil,
         traceRunID: UUID? = nil,
         toolDetail: String? = nil,
         reasoning: String? = nil,
         reasoningTokens: Int? = nil,
         knowledgeSources: [String]? = nil,
         knowledgeScores: [Float]? = nil,
         knowledgeImages: [String]? = nil,
         knowledgeSourceNames: [String]? = nil) {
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
        self.derivedFromMessageID = derivedFromMessageID
        self.derivation = derivation
        self.traceRunID = traceRunID
        self.toolDetail = toolDetail
        self.reasoning = reasoning
        self.reasoningTokens = reasoningTokens
        self.knowledgeSources = knowledgeSources
        self.knowledgeScores = knowledgeScores
        self.knowledgeImages = knowledgeImages
        self.knowledgeSourceNames = knowledgeSourceNames
    }

    private enum CodingKeys: String, CodingKey {
        case id, role, content, toolCalls, toolCallID, name, createdAt
        case imageLocalPath, imageWidth, imageHeight, status, duration
        case derivedFromMessageID, derivation, traceRunID, toolDetail, reasoning, reasoningTokens
        case knowledgeSources, knowledgeScores, knowledgeImages, knowledgeSourceNames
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
        derivedFromMessageID = try c.decodeIfPresent(UUID.self, forKey: .derivedFromMessageID)
        derivation = try c.decodeIfPresent(DerivationKind.self, forKey: .derivation)
        traceRunID = try c.decodeIfPresent(UUID.self, forKey: .traceRunID)
        toolDetail = try c.decodeIfPresent(String.self, forKey: .toolDetail)
        reasoning = try c.decodeIfPresent(String.self, forKey: .reasoning)
        reasoningTokens = try c.decodeIfPresent(Int.self, forKey: .reasoningTokens)
        knowledgeSources = try c.decodeIfPresent([String].self, forKey: .knowledgeSources)
        knowledgeScores = try c.decodeIfPresent([Float].self, forKey: .knowledgeScores)
        knowledgeImages = try c.decodeIfPresent([String].self, forKey: .knowledgeImages)
        knowledgeSourceNames = try c.decodeIfPresent([String].self, forKey: .knowledgeSourceNames)
    }
}
