import Foundation

/// 工具调用结构（阶段 9 使用）
struct ToolCall: Codable, Hashable {
    var id: String
    var name: String
    /// 原始 JSON 字符串参数
    var arguments: String

    init(id: String, name: String, arguments: String) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}
