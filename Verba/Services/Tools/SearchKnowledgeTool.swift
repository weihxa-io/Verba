import Foundation

/// 内置工具：查询本地知识库（RAG）
struct SearchKnowledgeTool: BuiltinTool {
    let name = "search_knowledge"
    let displayName = "查本地知识库"
    let defaultsKey = "tools.search_knowledge"
    let enabledByDefault = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: """
            在用户导入的本地知识库中检索相关内容。当问题可能涉及用户的本地文档/资料时调用。
            传入检索用的查询语句（可用用户问题的关键信息）。
            """,
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "query": .object([
                        "type": .string("string"),
                        "description": .string("检索查询")
                    ])
                ]),
                "required": .array([.string("query")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        guard let query = ToolArguments.string(arguments, "query") else {
            return "检索失败：查询为空"
        }
        await report("正在检索本地知识库…")
        let context = await RAGStore.shared.context(for: query)
        await report(nil)
        guard let context else {
            let enabled = await MainActor.run { RAGStore.shared.isEnabled }
            return enabled ? "本地知识库未命中相关内容。" : "本地知识库未启用（可在「本地知识库」中开启并导入文档）。"
        }
        return context
    }
}
