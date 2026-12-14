import Foundation

/// 统一的「执行单个工具调用」入口：内置工具 / 技能工具 / 自定义工具 / MCP。
/// 供对话（ChatViewModel）与工作流（WorkflowRun）共用，避免两处分发漂移。
/// 只负责「按来源分发执行」；审批策略、预算、轨迹记录由调用方自行处理。
@MainActor
enum ToolInvoker {
    static func execute(_ call: ToolCall,
                        context: ToolContext,
                        report: @escaping @MainActor @Sendable (String?) -> Void,
                        contextLimit: Int,
                        allowSkills: Bool = true,
                        allowCustom: Bool = true,
                        allowMCP: Bool = true) async -> String {
        // MCP 工具
        if allowMCP, MCPManager.shared.isMCPTool(call.name) {
            return await MCPManager.shared.callTool(exposedName: call.name, argumentsJSON: call.arguments)
        }
        // 自定义工具（HTTP / 本地命令）
        if allowCustom, CustomToolStore.shared.isCustomTool(call.name) {
            return await CustomToolStore.shared.callTool(exposedName: call.name, argumentsJSON: call.arguments, context: context)
        }
        // 技能工具（不在内置工具表内，单独分发）
        if allowSkills {
            if call.name == LoadSkillTool().name || call.name == ReadSkillResourceTool().name {
                guard SkillStore.shared.isEnabled else { return L("技能功能未启用。") }
                let tool: BuiltinTool = call.name == LoadSkillTool().name ? LoadSkillTool() : ReadSkillResourceTool()
                return await tool.execute(arguments: call.arguments, report: report, contextLimit: contextLimit)
            }
            if call.name == RunSkillScriptTool().name {
                guard SkillStore.shared.isEnabled, SkillStore.shared.allowScripts else {
                    return L("技能脚本未启用（可在「技能」设置中开启）。")
                }
                if !ToolConfirmation.shared.isApproved(call.name) {
                    guard let id = ToolArguments.string(call.arguments, "id"),
                          let file = ToolArguments.string(call.arguments, "file"),
                          let skill = SkillStore.shared.skill(id: id) else {
                        return L("运行脚本失败：参数不完整或技能不存在。")
                    }
                    let args = ToolArguments.string(call.arguments, "args") ?? ""
                    let allowed = await ToolConfirmation.shared.request(
                        title: L("运行技能脚本"),
                        message: String(format: L("即将运行技能《%@》中的脚本：\n\n%@ %@\n\n该脚本会在本机执行，可能访问你的文件或网络。请确认来源可信后再运行。"), skill.name, file, args),
                        confirmTitle: L("运行"),
                        toolName: call.name)
                    guard allowed else { return L("已取消运行脚本。") }
                }
                return await RunSkillScriptTool().execute(arguments: call.arguments, report: report, contextLimit: contextLimit)
            }
        }
        // 内置工具
        guard let tool = BuiltinToolRegistry.tool(named: call.name) else {
            return String(format: L("未知工具：%@"), call.name)
        }
        guard BuiltinToolRegistry.isEnabled(tool) else {
            return String(format: L("工具 %@ 已停用，未执行。"), tool.displayName)
        }
        return await BuiltinToolRegistry.execute(call, report: report, contextLimit: contextLimit, context: context)
    }
}
