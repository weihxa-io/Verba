import Foundation

/// 工具在会话内的展示辅助：内联白名单、显示名、图标，以及执行前计算的展示详情。
enum ToolPresentation {
    /// 改动 / 命令类：内联为可展开卡片（含 diff）
    static let actionNames: Set<String> = [
        "edit_file", "write_file", "delete_file",
        "run_command", "run_task",
        "git_status", "git_diff",
        "save_to_knowledge", "generate_image", "compose_document"
    ]

    /// 读取 / 搜索类：内联为一行折叠提示
    static let readNames: Set<String> = [
        "read_file", "search_text", "list_dir"
    ]

    /// 是否在会话内联展示
    static func isShown(_ name: String?) -> Bool {
        guard let name else { return false }
        return actionNames.contains(name) || readNames.contains(name)
    }

    /// 是否为「改动 / 命令」类（用卡片样式；读取类更轻）
    static func isAction(_ name: String?) -> Bool {
        guard let name else { return false }
        return actionNames.contains(name)
    }

    /// 执行前计算展示详情（edit/write 的 diff、run 的命令等）；无则 nil。
    static func detail(for call: ToolCall, context: ToolContext) async -> String? {
        guard let tool = BuiltinToolRegistry.tool(named: call.name) else { return nil }
        return await tool.confirmationDetail(arguments: call.arguments, context: context)
    }

    static func displayName(_ name: String?) -> String {
        guard let name, !name.isEmpty else { return L("工具") }
        if let tool = BuiltinToolRegistry.tool(named: name) { return tool.displayName }
        return name
    }

    static func icon(_ name: String?) -> String {
        switch name {
        case "edit_file", "write_file": return "square.and.pencil"
        case "delete_file": return "trash"
        case "run_command", "run_task": return "terminal"
        case "git_status", "git_diff": return "arrow.triangle.branch"
        case "save_to_knowledge": return "books.vertical"
        default: return "wrench.and.screwdriver"
        }
    }
}
