import Foundation

/// 内置工具注册表：集中管理工具清单、开关与执行分发。
enum BuiltinToolRegistry {
    /// 全部内置工具（顺序即设置页展示顺序）
    static let all: [BuiltinTool] = [
        SearchWebTool(),
        WebFetchTool(),
        SearchKnowledgeTool(),
        CalculatorTool(),
        UnitConvertTool(),
        TimeZoneConvertTool(),
        SaveFileTool(),
        SaveToKnowledgeTool(),
        ListDirTool(),
        SearchTextTool(),
        ReadFileTool(),
        EditFileTool(),
        WriteFileTool(),
        DeleteFileTool(),
        RunCommandTool(),
        RunTaskTool(),
        GitStatusTool(),
        GitDiffTool(),
        OpenTool(),
        RunWorkflowTool(),
        GenerateImageTool(),
        ComposeDocumentTool(),
        FetchFontTool()
    ]

    /// 工具调用最大轮数默认值
    static let defaultMaxLoops = 4
    /// 工具调用最大轮数存储键
    static let maxLoopsDefaultsKey = "tools.maxLoops"

    /// 读取工具调用最大轮数；无存储时回退默认值，并限制在 1...50
    static var maxLoops: Int {
        get {
            let stored = UserDefaults.standard.object(forKey: maxLoopsDefaultsKey) as? Int
            return min(max(stored ?? defaultMaxLoops, 1), 50)
        }
        set {
            UserDefaults.standard.set(min(max(newValue, 1), 50), forKey: maxLoopsDefaultsKey)
        }
    }

    /// 并发上限默认值（图片生成 / 并行迭代）
    static let defaultParallelLimit = 3
    static let parallelLimitDefaultsKey = "tools.parallelLimit"

    /// 读取并发上限；无存储时回退默认值，并限制在 1...8
    static var parallelLimit: Int {
        get {
            let stored = UserDefaults.standard.object(forKey: parallelLimitDefaultsKey) as? Int
            return min(max(stored ?? defaultParallelLimit, 1), 8)
        }
        set {
            UserDefaults.standard.set(min(max(newValue, 1), 8), forKey: parallelLimitDefaultsKey)
        }
    }

    /// 按名字查找工具
    static func tool(named name: String) -> BuiltinTool? {
        all.first { $0.name == name }
    }

    /// 读取单工具开关；无存储时回退到默认值
    static func isEnabled(_ tool: BuiltinTool) -> Bool {
        UserDefaults.standard.object(forKey: tool.defaultsKey) as? Bool ?? tool.enabledByDefault
    }

    /// 写入单工具开关
    static func setEnabled(_ enabled: Bool, for tool: BuiltinTool) {
        UserDefaults.standard.set(enabled, forKey: tool.defaultsKey)
    }

    /// 组装实际要发送给模型的工具定义。
    /// 先按各工具自身开关过滤，再对受联网总开关约束者要求 webSearchEnabled。
    static func activeDefinitions(webSearchEnabled: Bool) -> [ToolDefinition] {
        all.filter { tool in
            guard isEnabled(tool) else { return false }
            // 未配置默认图片模型时不暴露图片生成工具
            if tool.name == "generate_image",
               UserDefaults.standard.string(forKey: ModelsStore.imageModelKey) == nil {
                return false
            }
            if tool.gatedBySearchToggle { return webSearchEnabled }
            return true
        }
        .map { $0.definition }
    }

    /// 分发执行单个工具调用（未命中返回可读文本）。
    /// contextLimit 为当前模型的上下文字符预算，供需要控制返回大小的工具使用。
    static func execute(_ call: ToolCall,
                        report: @MainActor @Sendable (String?) -> Void,
                        contextLimit: Int,
                        context: ToolContext) async -> String {
        guard let tool = tool(named: call.name) else {
            return String(format: L("未知工具：%@"), call.name)
        }
        return await tool.execute(arguments: call.arguments,
                                  report: report,
                                  contextLimit: contextLimit,
                                  context: context)
    }
}
