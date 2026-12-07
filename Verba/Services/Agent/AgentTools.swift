import Foundation

/// 智能体专用工具的「定义」与参数解析。
/// 这两个工具不注册进 BuiltinToolRegistry，由 ChatViewModel 在「智能体模式」下动态注入并分发。
enum AgentTools {
    static let todoWriteName = "todo_write"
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

    // MARK: - todo_write

    static var todoWriteDefinition: ToolDefinition {
        ToolDefinition(
            name: todoWriteName,
            description: toolText("""
            维护当前任务的待办清单（计划）。当任务包含多个步骤、或需要持续跟踪进度时，先调用本工具列出计划，
            并在推进过程中随时更新每条的状态。每次调用请传入「完整的清单」（整体覆盖旧值），而不是只传增量。
            """, """
            Maintain a todo list (plan) for the current task. When a task has multiple steps or needs progress tracking,
            first call this tool to lay out the plan, and update each item's status as you proceed. Pass the COMPLETE list
            each time (it fully overwrites the previous one), not just the delta.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "todos": .object([
                        "type": .string("array"),
                        "description": .string("完整的待办清单"),
                        "items": .object([
                            "type": .string("object"),
                            "properties": .object([
                                "content": .object([
                                    "type": .string("string"),
                                    "description": .string("事项内容")
                                ]),
                                "status": .object([
                                    "type": .string("string"),
                                    "enum": .array([
                                        .string("pending"),
                                        .string("in_progress"),
                                        .string("completed")
                                    ])
                                ])
                            ]),
                            "required": .array([.string("content"), .string("status")])
                        ])
                    ])
                ]),
                "required": .array([.string("todos")])
            ])
        )
    }

    /// 解析 todo_write 参数为待办列表
    static func parseTodos(_ arguments: String) -> [TodoItem] {
        let object = ToolArguments.object(arguments)
        guard let array = object["todos"] as? [[String: Any]] else { return [] }
        return array.compactMap { item in
            guard let content = (item["content"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !content.isEmpty else { return nil }
            let raw = (item["status"] as? String ?? "pending").lowercased()
            let status: TodoStatus
            switch raw {
            case "in_progress", "in-progress", "doing", "active": status = .inProgress
            case "completed", "done", "complete": status = .completed
            default: status = .pending
            }
            return TodoItem(content: content, status: status)
        }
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
