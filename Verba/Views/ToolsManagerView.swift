import SwiftUI

/// 统一的「工具」管理页：内置 / 自定义 / MCP / 技能·智能体派生
struct ToolsManagerView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var guardrails = GuardrailStore.shared
    @ObservedObject private var customTools = CustomToolStore.shared
    @ObservedObject private var mcp = MCPManager.shared
    @ObservedObject private var skillStore = SkillStore.shared
    @ObservedObject private var agentStore = AgentStore.shared

    /// 工具开关无独立可观察存储：改动时自增以触发重绘
    @State private var enabledRevision = 0
    /// 数值设置：用 @AppStorage 绑定，保证界面即时刷新（与注册表同键）
    @AppStorage(BuiltinToolRegistry.maxLoopsDefaultsKey) private var maxLoops: Int = 4
    @AppStorage(BuiltinToolRegistry.parallelLimitDefaultsKey) private var parallelLimit: Int = 3

    var body: some View {
        Form {
            builtinSection
            customSection
            mcpSection
            derivedSection
        }
        .formStyle(.grouped)
        .frame(minWidth: 520, minHeight: 520)
    }

    private var builtinSection: some View {
        Section(L("内置工具")) {
            ForEach(BuiltinToolRegistry.all, id: \.name) { tool in
                HStack {
                    Toggle(tool.displayName, isOn: enabledBinding(for: tool))
                    Spacer()
                    Picker("", selection: policyBinding(for: tool.name)) {
                        ForEach(ToolPolicy.allCases) { Text($0.displayName).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 88)
                }
            }
            .id(enabledRevision)
            Stepper(value: $maxLoops, in: 1...50) {
                HStack {
                    Text(L("工具调用最大轮数"))
                    Spacer()
                    Text("\(maxLoops)").monospacedDigit()
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
            }
            Stepper(value: $parallelLimit, in: 1...8) {
                HStack {
                    Text(L("并发上限（图片生成 / 并行迭代）"))
                    Spacer()
                    Text("\(parallelLimit)").monospacedDigit()
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
            }
            note("「询问」会在每次调用前弹确认；「禁止」直接拦截。")
        }
    }

    private var customSection: some View {
        Section(L("自定义工具")) {
            Toggle(L("启用 HTTP 工具"), isOn: $customTools.isEnabled)
            Toggle(L("允许本地命令工具（危险，逐次确认）"), isOn: $customTools.allowShell)
            HStack {
                Text(String(format: L("共 %d 个"), customTools.tools.count))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Button(L("管理自定义工具…")) { openWindow(id: "manager", value: "customtools") }
            }
        }
    }

    private var mcpSection: some View {
        Section(L("MCP 工具")) {
            HStack {
                Text(mcp.isEnabled ? String(format: L("已启用 · %d 个工具"), mcp.tools.count) : L("未启用"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Button(L("管理 MCP 服务器…")) { openWindow(id: "manager", value: "mcp") }
            }
        }
    }

    private var derivedSection: some View {
        Section(L("来自技能 / 智能体")) {
            HStack {
                Text(String(format: L("技能 %d 个 · 智能体 %d 个"), skillStore.enabledSkills.count, agentStore.allAgents.count))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Button(L("技能…")) { openWindow(id: "manager", value: "skills") }
                Button(L("智能体…")) { openWindow(id: "manager", value: "agents") }
            }
            note("技能与智能体在工具循环中按需注入（load_skill / delegate / handoff 等）。")
        }
    }

    private func enabledBinding(for tool: BuiltinTool) -> Binding<Bool> {
        Binding(
            get: { BuiltinToolRegistry.isEnabled(tool) },
            set: {
                BuiltinToolRegistry.setEnabled($0, for: tool)
                enabledRevision &+= 1
            }
        )
    }

    private func policyBinding(for name: String) -> Binding<ToolPolicy> {
        Binding(
            get: { GuardrailStore.shared.policy(for: name) },
            set: { GuardrailStore.shared.setPolicy($0, for: name) }
        )
    }

    private func note(_ text: String) -> some View {
        Text(L(text)).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
    }
}
