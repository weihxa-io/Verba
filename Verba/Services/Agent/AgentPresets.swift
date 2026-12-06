import Foundation

/// 内置智能体预设（只读）。使用固定 UUID，保证会话引用在多次启动间稳定。
enum AgentPresets {
    static let general = AgentConfig(
        id: UUID(uuidString: "A9E1B000-0000-4000-8000-000000000001")!,
        name: "通用助手",
        symbol: "bubble.left.and.bubble.right",
        systemPrompt: "你是一个乐于助人、表达清晰的中文助手。回答准确、简洁，必要时分点说明。",
        planning: false,
        delegation: false,
        isBuiltin: true
    )

    static let research = AgentConfig(
        id: UUID(uuidString: "A9E1B000-0000-4000-8000-000000000002")!,
        name: "深度调研",
        symbol: "magnifyingglass.circle",
        systemPrompt: "你是严谨的研究助手。优先用工具获取一手信息，多来源交叉核实，给出带出处的结论，不确定处如实说明。",
        toolIDs: ["web_search", "web_fetch"],
        skillIDs: ["web-research"],
        planning: true,
        delegation: true,
        isBuiltin: true
    )

    static let coder = AgentConfig(
        id: UUID(uuidString: "A9E1B000-0000-4000-8000-000000000003")!,
        name: "代码助手",
        symbol: "chevron.left.forwardslash.chevron.right",
        systemPrompt: "你是资深软件工程师。回答代码问题时注重正确性、可读性与边界处理，给出可执行的方案与示例。",
        toolIDs: ["read_file", "save_file", "web_search"],
        skillIDs: ["code-review"],
        planning: false,
        delegation: false,
        isBuiltin: true
    )

    static var builtin: [AgentConfig] { [general, research, coder] }
}
