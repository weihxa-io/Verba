import Foundation

/// 会话类别：创建时定死，决定会话可用的模型范围
enum ConversationKind: String, Codable {
    case chat
    case image
}
