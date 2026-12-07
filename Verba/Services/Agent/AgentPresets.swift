import Foundation

/// 内置智能体预设（只读）。使用固定 UUID，保证会话引用在多次启动间稳定。
enum AgentPresets {
    static var general: AgentConfig { AgentConfig(
        id: UUID(uuidString: "A9E1B000-0000-4000-8000-000000000001")!,
        name: L("通用助手"),
        symbol: "bubble.left.and.bubble.right",
        systemPrompt: toolText("你是一个乐于助人、表达清晰的助手。回答准确、简洁，必要时分点说明。",
                               "You are a helpful, clear assistant. Answer accurately and concisely; use bullet points when helpful."),
        planning: false,
        delegation: false,
        isBuiltin: true
    ) }

    static var research: AgentConfig { AgentConfig(
        id: UUID(uuidString: "A9E1B000-0000-4000-8000-000000000002")!,
        name: L("深度调研"),
        symbol: "magnifyingglass.circle",
        systemPrompt: toolText("你是严谨的研究助手。优先用工具获取一手信息，多来源交叉核实，给出带出处的结论，不确定处如实说明。",
                               "You are a rigorous research assistant. Prefer tools to gather first-hand information, cross-check multiple sources, give conclusions with citations, and be honest about uncertainty."),
        toolIDs: ["web_search", "web_fetch"],
        skillIDs: ["web-research"],
        planning: true,
        delegation: true,
        isBuiltin: true
    ) }

    static var coder: AgentConfig { AgentConfig(
        id: UUID(uuidString: "A9E1B000-0000-4000-8000-000000000003")!,
        name: L("代码助手"),
        symbol: "chevron.left.forwardslash.chevron.right",
        systemPrompt: toolText("你是资深软件工程师。回答代码问题时注重正确性、可读性与边界处理，给出可执行的方案与示例。",
                               "You are a senior software engineer. For code questions, focus on correctness, readability, and edge cases, and give actionable solutions with examples."),
        toolIDs: ["read_file", "save_file", "web_search"],
        skillIDs: ["code-review"],
        planning: false,
        delegation: false,
        isBuiltin: true
    ) }

    static var builtin: [AgentConfig] { [general, research, coder] }
}
