import Foundation

/// 提供给模型的工具定义（OpenAI tools 格式）
struct ToolDefinition: Encodable {
    struct Function: Encodable {
        let name: String
        let description: String
        let parameters: JSONValue
    }

    let type: String
    let function: Function

    init(name: String, description: String, parameters: JSONValue) {
        self.type = "function"
        self.function = Function(name: name, description: description, parameters: parameters)
    }
}
