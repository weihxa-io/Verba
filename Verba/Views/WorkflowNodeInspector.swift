import SwiftUI

/// 右侧检查器：编辑选中节点的配置（复用旧编辑器的字段形态）。
struct WorkflowNodeInspector: View {
    @Binding var node: GraphNode
    /// 图为「开始」节点时提供输入参数编辑（绑定到 WorkflowGraph.inputs）
    var inputs: Binding<[WorkflowInput]>? = nil
    let onChanged: (GraphNode) -> Void

    @ObservedObject private var agentStore = AgentStore.shared
    @ObservedObject private var skillStore = SkillStore.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Image(systemName: node.type.symbol).foregroundStyle(AppTheme.Colors.assistantAccent)
                    Text(node.type.displayName).font(.headline)
                }

                field(L("标题")) {
                    TextField("", text: $node.title).textFieldStyle(.roundedBorder)
                        .onChange(of: node.title) { _ in onChanged(node) }
                }
                field(L("输出变量")) {
                    TextField("", text: $node.outputVar).textFieldStyle(.roundedBorder)
                        .onChange(of: node.outputVar) { _ in onChanged(node) }
                }

                Divider()
                kindFields
                iterateSection
            }
            .padding(14)
        }
        .background(AppTheme.Colors.floatingBackground)
    }

    @ViewBuilder
    private var iterateSection: some View {
        if [WorkflowNodeType.llm, .agent, .tool, .knowledge, .transform].contains(node.type) {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L("对列表逐项执行"), isOn: Binding(
                    get: { node.iterates }, set: { node.iterates = $0; onChanged(node) }
                ))
                if node.iterates {
                    editor(L("列表表达式（按行/逗号分项，如 {{items}}）"), text: $node.config.itemsExpression)
                    HStack(spacing: 6) {
                        Text(L("项变量名")).font(AppTheme.Typography.small)
                        TextField("item", text: $node.config.itemVar).textFieldStyle(.roundedBorder).frame(width: 110)
                            .onChange(of: node.config.itemVar) { _ in onChanged(node) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var kindFields: some View {
        switch node.type {
        case .start:
            Text(L("「开始」节点定义本工作流的输入参数。")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            if let inputs { inputsEditor(inputs) }
        case .end:
            Text(L("工作流结束节点。")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        case .llm:
            editor(L("提示词（支持 {{input.key}} / {{prev}} / {{变量}}）"), text: $node.config.prompt)
        case .agent:
            editor(L("提示词"), text: $node.config.prompt)
            HStack {
                Text(L("智能体")).font(AppTheme.Typography.small)
                Picker("", selection: $node.config.agentID) {
                    Text(L("无（仅用提示词+模型）")).tag(UUID?.none)
                    ForEach(agentStore.allAgents) { Text($0.name).tag(UUID?.some($0.id)) }
                }.labelsHidden()
            }
            toolsLimit
            skillsLimit
        case .tool:
            HStack {
                Text(L("工具")).font(AppTheme.Typography.small)
                Picker("", selection: $node.config.toolName) {
                    Text(L("选择工具")).tag("")
                    ForEach(BuiltinToolRegistry.all.map { $0.name }, id: \.self) { Text($0).tag($0) }
                }.labelsHidden()
            }
            editor(L("参数（JSON，含占位符）"), text: $node.config.toolArguments)
        case .transform:
            editor(L("模板（{{变量}} 拼接）"), text: $node.config.template)
        case .knowledge:
            editor(L("检索内容（支持 {{变量}}，默认取上一步输出）"), text: $node.config.prompt)
        case .aggregator:
            Text(L("把上游各节点输出合并为一段文本。")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        case .approval:
            editor(L("确认提示（支持 {{变量}}）"), text: $node.config.message)
        case .ifElse:
            editor(L("条件（如 {{var}} contains 紧急 / {{var}} == yes）"), text: $node.config.condition)
            Text(L("从节点底部「是 / 否」两个出口分别连线。")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        }
    }

    // MARK: 子字段

    private func inputsEditor(_ inputs: Binding<[WorkflowInput]>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("输入参数")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Button { inputs.wrappedValue.append(WorkflowInput()) } label: { Label(L("添加参数"), systemImage: "plus") }
                    .buttonStyle(.borderless)
            }
            ForEach(inputs.wrappedValue.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        TextField(L("键"), text: inputs[i].key).textFieldStyle(.roundedBorder).frame(width: 90)
                        TextField(L("标签"), text: inputs[i].label).textFieldStyle(.roundedBorder)
                        Button(role: .destructive) { inputs.wrappedValue.remove(at: i) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                    HStack(spacing: 6) {
                        Picker("", selection: inputs[i].type) { ForEach(WorkflowInputType.allCases) { Text($0.displayName).tag($0) } }
                            .labelsHidden().frame(width: 110)
                        Toggle(L("必填"), isOn: inputs[i].required)
                        TextField(L("默认值"), text: inputs[i].defaultValue).textFieldStyle(.roundedBorder)
                    }
                }
                .padding(6)
                .background(AppTheme.Colors.codeBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private func field<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }

    private func editor(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            TextEditor(text: text)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 90)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
        }
    }

    private var toolsLimit: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("限定工具（收窄；关闭则随绑定智能体或全部启用）"), isOn: Binding(
                get: { node.toolIDs != nil },
                set: { on in node.toolIDs = on ? (node.toolIDs ?? []) : nil }
            ))
            if node.toolIDs != nil {
                ForEach(BuiltinToolRegistry.all, id: \.name) { tool in
                    Toggle(tool.displayName, isOn: Binding(
                        get: { node.toolIDs?.contains(tool.name) ?? false },
                        set: { on in
                            var s = Set(node.toolIDs ?? [])
                            if on { s.insert(tool.name) } else { s.remove(tool.name) }
                            node.toolIDs = Array(s)
                        }
                    ))
                }
            }
        }
    }

    private var skillsLimit: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("限定技能（收窄；关闭则随绑定智能体或全部启用）"), isOn: Binding(
                get: { node.skillIDs != nil },
                set: { on in node.skillIDs = on ? (node.skillIDs ?? []) : nil }
            ))
            if node.skillIDs != nil {
                if skillStore.skills.isEmpty {
                    Text(L("（暂无技能）")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                } else {
                    ForEach(skillStore.skills) { skill in
                        Toggle(skill.name, isOn: Binding(
                            get: { node.skillIDs?.contains(skill.id) ?? false },
                            set: { on in
                                var s = Set(node.skillIDs ?? [])
                                if on { s.insert(skill.id) } else { s.remove(skill.id) }
                                node.skillIDs = Array(s)
                            }
                        ))
                    }
                }
            }
        }
    }
}
