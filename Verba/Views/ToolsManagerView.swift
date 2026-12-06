import SwiftUI

/// 统一的「工具」管理页：内置 / 自定义 / MCP / 技能·智能体派生
struct ToolsManagerView: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var guardrails = GuardrailStore.shared
    @ObservedObject private var customTools = CustomToolStore.shared
    @ObservedObject private var mcp = MCPManager.shared
    @ObservedObject private var skillStore = SkillStore.shared
    @ObservedObject private var agentStore = AgentStore.shared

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
        Section("内置工具") {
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
            Stepper(value: maxLoopsBinding, in: 1...50) {
                HStack {
                    Text("工具调用最大轮数")
                    Spacer()
                    Text("\(BuiltinToolRegistry.maxLoops)").monospacedDigit()
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
            }
            note("「询问」会在每次调用前弹确认；「禁止」直接拦截。")
        }
    }

    private var customSection: some View {
        Section("自定义工具") {
            Toggle("启用 HTTP 工具", isOn: $customTools.isEnabled)
            Toggle("允许本地命令工具（危险，逐次确认）", isOn: $customTools.allowShell)
            HStack {
                Text("共 \(customTools.tools.count) 个")
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Button("管理自定义工具…") { openWindow(id: "manager", value: "customtools") }
            }
        }
    }

    private var mcpSection: some View {
        Section("MCP 工具") {
            HStack {
                Text(mcp.isEnabled ? "已启用 · \(mcp.tools.count) 个工具" : "未启用")
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Button("管理 MCP 服务器…") { openWindow(id: "manager", value: "mcp") }
            }
        }
    }

    private var derivedSection: some View {
        Section("来自技能 / 智能体") {
            HStack {
                Text("技能 \(skillStore.enabledSkills.count) 个 · 智能体 \(agentStore.allAgents.count) 个")
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Button("技能…") { openWindow(id: "manager", value: "skills") }
                Button("智能体…") { openWindow(id: "manager", value: "agents") }
            }
            note("技能与智能体在工具循环中按需注入（load_skill / todo_write / delegate / handoff 等）。")
        }
    }

    private func enabledBinding(for tool: BuiltinTool) -> Binding<Bool> {
        Binding(
            get: { BuiltinToolRegistry.isEnabled(tool) },
            set: { BuiltinToolRegistry.setEnabled($0, for: tool) }
        )
    }

    private func policyBinding(for name: String) -> Binding<ToolPolicy> {
        Binding(
            get: { GuardrailStore.shared.policy(for: name) },
            set: { GuardrailStore.shared.setPolicy($0, for: name) }
        )
    }

    private var maxLoopsBinding: Binding<Int> {
        Binding(
            get: { BuiltinToolRegistry.maxLoops },
            set: { BuiltinToolRegistry.maxLoops = $0 }
        )
    }

    private func note(_ text: String) -> some View {
        Text(text).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
    }
}
