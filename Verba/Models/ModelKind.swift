import Foundation

/// 模型类别：决定该模型用于对话、图片生成还是向量嵌入
enum ModelKind: String, Codable {
    case chat
    case image
    case embedding
}
