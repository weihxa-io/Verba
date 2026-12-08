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
        systemPrompt: toolText("你是资深软件工程师，可在当前工作区内读取、检索与修改代码，并运行构建/测试。先了解现状再动手；改动前用 diff 说明意图；完成后尽量运行构建或测试验证。",
                               "You are a senior software engineer. You can read, search and edit code within the current workspace and run builds/tests. Understand the current state first; explain changes with a diff before editing; verify with a build or test when possible."),
        toolIDs: ["list_dir", "search_text", "read_file", "edit_file", "write_file",
                  "delete_file", "run_command", "run_task", "git_status", "git_diff"],
        skillIDs: ["code-review"],
        planning: true,
        delegation: false,
        isBuiltin: true
    ) }

    static var documents: AgentConfig { AgentConfig(
        id: UUID(uuidString: "A9E1B000-0000-4000-8000-000000000004")!,
        name: L("文件助手"),
        symbol: "folder",
        systemPrompt: toolText("你是文档与资料整理助手，可在当前工作区内查看、检索、改写与整理文本文件（笔记、Markdown、CSV 等）。改动前用 diff 说明意图，避免破坏原有内容。",
                               "You are a document and notes assistant. You can view, search, rewrite and organize text files (notes, Markdown, CSV, etc.) within the current workspace. Explain changes with a diff before editing and avoid damaging existing content."),
        toolIDs: ["list_dir", "search_text", "read_file", "edit_file", "write_file"],
        skillIDs: nil,
        planning: false,
        delegation: false,
        isBuiltin: true
    ) }

    static var builtin: [AgentConfig] { [general, research, coder, documents] }
}
