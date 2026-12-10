import Foundation

/// 内置工具：把一段内容整理保存到本地知识库（虚拟笔记，不落磁盘文件）。
struct SaveToKnowledgeTool: BuiltinTool {
    let name = "save_to_knowledge"
    var displayName: String { L("保存到知识库") }
    let defaultsKey = "tools.save_to_knowledge"
    let enabledByDefault = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            把一段整理好的内容保存进用户的本地知识库（作为一篇笔记，便于以后检索）。
            当用户要求“把这次讨论/结果整理进知识库”“记到知识库”时调用。
            content 应是你已经组织好的最终 Markdown 文本，而不是原始对话或搜索结果。
            """, """
            Save a piece of organized content into the user's local knowledge base (as a note, for later retrieval).
            Call it when the user asks to "save/organize this into the knowledge base" or "remember this". content should be
            your final organized Markdown text, not the raw conversation or search results.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "title": .object([
                        "type": .string("string"),
                        "description": .string("笔记标题（可选，默认取内容首行）")
                    ]),
                    "content": .object([
                        "type": .string("string"),
                        "description": .string("要保存的完整 Markdown 内容")
                    ])
                ]),
                "required": .array([.string("content")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        guard let content = ToolArguments.string(arguments, "content") else {
            return L("保存失败：内容为空")
        }
        let configured = await MainActor.run { RAGStore.shared.isEnabled && !RAGStore.shared.embeddingModels.isEmpty }
        guard configured else {
            return L("知识库未启用或未配置向量模型（可在「本地知识库」中设置）。")
        }
        let rawTitle = ToolArguments.string(arguments, "title")
        let title = rawTitle ?? content.components(separatedBy: "\n").first.map { String($0.prefix(40)) } ?? L("未命名笔记")

        await report(toolText("正在保存到知识库…", "Saving to the knowledge base…"))
        let ok = await RAGStore.shared.saveNote(title: title, content: content)
        await report(nil)
        if ok {
            await MainActor.run { ToolNotice.shared.show(message: String(format: L("已保存到知识库：%@"), title)) }
            return String(format: L("已保存到知识库《%@》。"), title)
        }
        return L("保存到知识库失败。")
    }
}
