import Foundation

/// 内置工具：抓取指定网页正文
struct WebFetchTool: BuiltinTool {
    let name = "web_fetch"
    let displayName = "网页抓取"
    let defaultsKey = "tools.web_fetch"
    let enabledByDefault = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: "当用户给出一个具体网址、或你需要阅读某个已知 URL 的完整内容时，调用本工具抓取该网页正文。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "url": .object([
                        "type": .string("string"),
                        "description": .string("要抓取的网页地址（需以 http/https 开头）")
                    ])
                ]),
                "required": .array([.string("url")])
            ])
        )
    }

    /// 正文截断字符数
    private static let limit = 4000

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        guard let url = ToolArguments.string(arguments, "url") else {
            return "抓取失败：网址参数为空"
        }
        do {
            let text = try await WebContentLoader.shared.fetch(urlString: url, limit: Self.limit)
            return "以下为 \(url) 的正文内容：\n\n\(text)"
        } catch let error as WebContentError {
            return "抓取失败：\(error.errorDescription ?? "未知错误")"
        } catch {
            return "抓取失败：\(error.localizedDescription)"
        }
    }
}
