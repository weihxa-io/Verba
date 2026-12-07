import Foundation

/// 内置工具：查询本地知识库（RAG）
struct SearchKnowledgeTool: BuiltinTool {
    let name = "search_knowledge"
    var displayName: String { L("查本地知识库") }
    let defaultsKey = "tools.search_knowledge"
    let enabledByDefault = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            在用户导入的本地知识库中检索相关内容。当问题可能涉及用户的本地文档/资料时调用。
            传入检索用的查询语句（可用用户问题的关键信息）。
            """, """
            Retrieve relevant content from the user's imported local knowledge base. Call it when the question may involve
            the user's own documents/materials. Pass a query (the key information from the user's question is fine).
            """),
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
        await report(toolText("正在检索本地知识库…", "Searching the knowledge base…"))
        let context = await RAGStore.shared.context(for: query)
        await report(nil)
        guard let context else {
            let enabled = await MainActor.run { RAGStore.shared.isEnabled }
            return enabled ? "本地知识库未命中相关内容。" : "本地知识库未启用（可在「本地知识库」中开启并导入文档）。"
        }
        return context
    }
}
