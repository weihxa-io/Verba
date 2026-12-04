import Foundation

/// 模型类别：决定该模型用于对话还是图片生成
enum ModelKind: String, Codable {
    case chat
    case image
}
