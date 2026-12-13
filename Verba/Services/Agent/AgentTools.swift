import Foundation

/// 智能体专用工具的「定义」与参数解析。
/// 这两个工具不注册进 BuiltinToolRegistry，由 ChatViewModel 在「智能体模式」下动态注入并分发。
enum AgentTools {
    static let delegateName = "delegate"
    static let handoffName = "handoff"

    // MARK: - handoff

    static var handoffDefinition: ToolDefinition {
        ToolDefinition(
            name: handoffName,
            description: toolText("""
            把当前任务交接给另一个更合适的智能体来继续。当你判断另一个智能体的专长更匹配当前任务时调用，
            传入其「名称」。交接后由对方接手，你不必再重复已经完成的工作。
            """, """
            Hand off the current task to another, better-suited agent. Call it when another agent's expertise fits the
            task better, passing that agent's name. After the handoff the other agent takes over; do not repeat work
            already done.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "agent": .object([
                        "type": .string("string"),
                        "description": .string("目标智能体名称（见可交接智能体列表）")
                    ]),
                    "reason": .object([
                        "type": .string("string"),
                        "description": .string("交接原因（可选）")
                    ])
                ]),
                "required": .array([.string("agent")])
            ])
        )
    }

    // MARK: - delegate

    static var delegateDefinition: ToolDefinition {
        ToolDefinition(
            name: delegateName,
            description: toolText("""
            把一段相对独立的子任务委派给一个「子代理」完成。子代理拥有自己的上下文与工具（联网搜索、网页抓取等），
            适合：需要多步检索、多来源调研，或与主任务相对独立的子任务。请传入清晰、自包含的 task 描述；
            子代理会返回一段结论文本，你再据此继续。不要用它处理一句话即可回答的问题。
            """, """
            Delegate a relatively independent subtask to a sub-agent. The sub-agent has its own context and tools
            (web search, fetch, etc.). Suitable for multi-step retrieval, multi-source research, or subtasks fairly
            independent from the main task. Pass a clear, self-contained task description; the sub-agent returns a
            conclusion you can build on. Do not use it for one-sentence questions.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "task": .object([
                        "type": .string("string"),
                        "description": .string("交给子代理的自包含任务描述")
                    ])
                ]),
                "required": .array([.string("task")])
            ])
        )
    }
}
