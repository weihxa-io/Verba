import Foundation

/// 内置工具统一协议：无状态，可被注册表枚举并分发执行。
protocol BuiltinTool: Sendable {
    /// 工具名（= LLM 看到的 function name）
    var name: String { get }
    /// 设置页展示名
    var displayName: String { get }
    /// UserDefaults 开关键
    var defaultsKey: String { get }
    /// 无存储时的默认开关状态
    var enabledByDefault: Bool { get }
    /// 是否额外受聊天页「联网搜索」总开关约束
    var gatedBySearchToggle: Bool { get }
    /// 暴露给模型的工具定义
    var definition: ToolDefinition { get }

    /// 执行工具；arguments 为模型给出的原始 JSON 字符串。
    /// report 用于上报“进行中”状态文本（如搜索关键词），nil 表示结束。
    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String

    /// 带上下文预算的执行入口（协议要求，确保经存在类型调用时能动态派发到具体实现）。
    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int) async -> String

    /// 带工作区上下文的执行入口（协议要求）。
    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String

    /// 默认审批策略（协议要求）。
    var defaultPolicy: ToolPolicy { get }

    /// 二次确认时展示的补充说明（如将发生的 diff）；默认无（协议要求）。
    func confirmationDetail(arguments: String,
                            context: ToolContext) async -> String?
}

extension BuiltinTool {
    var gatedBySearchToggle: Bool { false }

    /// 带上下文预算的执行入口（默认忽略预算，转调基础实现）。
    /// 需要按模型上下文控制返回大小的工具（如联网搜索）覆写本方法。
    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int) async -> String {
        await execute(arguments: arguments, report: report)
    }

    /// 带工作区上下文的执行入口（默认忽略上下文，转调预算版）。
    /// 需要操作工作区文件的工具覆写本方法。
    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        await execute(arguments: arguments, report: report, contextLimit: contextLimit)
    }

    /// 默认审批策略；可由具体工具覆写（如写入类工具默认「询问」）
    var defaultPolicy: ToolPolicy { .auto }

    /// 二次确认时展示的补充说明（如将发生的 diff）；默认无
    func confirmationDetail(arguments: String,
                            context: ToolContext) async -> String? { nil }
}

/// 工具参数解析辅助：JSON 结构取值，字符串做 trim。
enum ToolArguments {
    static func object(_ arguments: String) -> [String: Any] {
        guard let data = arguments.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return object
    }

    static func string(_ arguments: String, _ key: String) -> String? {
        guard let value = object(arguments)[key] as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func double(_ arguments: String, _ key: String) -> Double? {
        let raw = object(arguments)[key]
        if let value = raw as? Double { return value }
        if let value = raw as? Int { return Double(value) }
        if let value = raw as? String { return Double(value) }
        return nil
    }

    static func int(_ arguments: String, _ key: String) -> Int? {
        if let value = object(arguments)[key] as? Int { return value }
        if let value = object(arguments)[key] as? Double { return Int(value) }
        if let value = object(arguments)[key] as? String { return Int(value) }
        return nil
    }

    static func bool(_ arguments: String, _ key: String) -> Bool {
        let raw = object(arguments)[key]
        if let value = raw as? Bool { return value }
        if let value = raw as? String { return ["true", "1", "yes"].contains(value.lowercased()) }
        if let value = raw as? Int { return value != 0 }
        return false
    }
}
