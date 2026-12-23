import SwiftUI

/// 右侧检查器：编辑选中节点的配置（引导式：可用变量、工具参数表 + 自动 JSON、条件构建器）。
struct WorkflowNodeInspector: View {
    @Binding var node: GraphNode
    /// 图为「开始」节点时提供输入参数编辑（绑定到 WorkflowGraph.inputs）
    var inputs: Binding<[WorkflowInput]>? = nil
    /// 当前节点可引用的变量名（不含花括号）
    var availableVariables: [String] = []
    /// 开始节点的输入键（用于工具参数智能预填）
    var inputKeys: [String] = []
    /// 当前节点的校验徽标
    var badge: GraphValidator.Badge? = nil
    /// 是否可进入子流程（迭代节点）
    var canEnterSub: Bool = false
    /// 当前是否正在编辑该节点的子流程
    var inSub: Bool = false
    var onEnterSub: () -> Void = {}
    var onExitSub: () -> Void = {}
    /// 可移入的迭代节点（id, 标题）
    var moveTargets: [(id: String, title: String)] = []
    var onMoveInto: (String) -> Void = { _ in }
    var onMoveOut: () -> Void = {}
    let onChanged: (GraphNode) -> Void

    @ObservedObject private var agentStore = AgentStore.shared
    @ObservedObject private var skillStore = SkillStore.shared

    @State private var lastAutoSkeleton: String?
    @State private var rawJSON = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Image(systemName: node.type.symbol).foregroundStyle(AppTheme.Colors.assistantAccent)
                    Text(node.type.displayName).font(.headline)
                }
                if let badge {
                    HStack(spacing: 5) {
                        Image(systemName: badge.level == .error ? "exclamationmark.triangle.fill" : "exclamationmark.circle")
                        Text(badge.message).font(AppTheme.Typography.small)
                    }
                    .foregroundStyle(badge.level == .error ? AppTheme.Colors.danger : .orange)
                    .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                    .background((badge.level == .error ? AppTheme.Colors.danger : Color.orange).opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }

                field(L("标题")) {
                    TextField("", text: $node.title).textFieldStyle(.roundedBorder)
                        .onChange(of: node.title) { _ in onChanged(node) }
                }
                field(L("输出变量")) {
                    VStack(alignment: .leading, spacing: 3) {
                        TextField("", text: $node.outputVar).textFieldStyle(.roundedBorder)
                            .onChange(of: node.outputVar) { _ in onChanged(node) }
                        Text(L("其它节点可用 {{变量名}} 引用本节点输出（名称限 A-Za-z0-9_.-）"))
                            .font(.system(size: 10)).foregroundStyle(AppTheme.Colors.secondaryText)
                    }
                }

                Divider()
                kindFields
                moveSection
                if !availableVariables.isEmpty { variableSection }
                iterateSection
            }
            .padding(14)
        }
        .background(AppTheme.Colors.floatingBackground)
        .onAppear {
            if node.type == .tool, !node.config.toolName.isEmpty { autofillTool(auto: true) }
        }
    }

    // MARK: 各类型字段

    @ViewBuilder
    private var kindFields: some View {
        switch node.type {
        case .start:
            Text(L("「开始」节点定义本工作流的输入参数。")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            if let inputs { inputsEditor(inputs) }
        case .end:
            Text(L("工作流结束节点。")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
        case .llm:
            editor(L("提示词"), text: $node.config.prompt)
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
            toolFields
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
            conditionBuilder
        }
    }

    // MARK: 工具节点

    private var toolFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("工具")).font(AppTheme.Typography.small)
                Picker("", selection: $node.config.toolName) {
                    Text(L("选择工具")).tag("")
                    ForEach(allToolNames, id: \.self) { name in
                        toolRow(name).tag(name)
                    }
                }.labelsHidden()
                .onChange(of: node.config.toolName) { _ in autofillTool(auto: true) }
            }
            let params = ToolSchema.params(named: node.config.toolName)
            if !params.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("参数字段")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    ForEach(params) { p in
                        HStack(alignment: .top, spacing: 6) {
                            Text(p.name).font(.system(size: 11, design: .monospaced))
                            Text(p.type).font(.system(size: 10)).foregroundStyle(AppTheme.Colors.secondaryText)
                            if p.required { Text("*").font(.system(size: 10)).foregroundStyle(AppTheme.Colors.danger) }
                            if !p.desc.isEmpty {
                                Text(p.desc).font(.system(size: 10)).foregroundStyle(AppTheme.Colors.secondaryText).lineLimit(2)
                            }
                            Spacer(minLength: 0)
                            Button(L("填变量")) { insertVariable("{{input.\(p.name)}}", intoTool: p.name) }
                                .buttonStyle(.borderless).font(.system(size: 10))
                        }
                    }
                }
                .padding(8).background(AppTheme.Colors.codeBackground).clipShape(RoundedRectangle(cornerRadius: 6))
            }
            HStack(spacing: 8) {
                Toggle(L("直接编辑 JSON"), isOn: $rawJSON).toggleStyle(.checkbox).font(AppTheme.Typography.small)
                Spacer()
                Button(L("重置为示例 JSON")) { autofillTool(auto: false, force: true) }.buttonStyle(.borderless)
            }
            if rawJSON {
                editor(L("参数（JSON，含 {{变量}}）"), text: $node.config.toolArguments)
            } else {
                toolForm(params)
            }
        }
    }

    @ViewBuilder
    private func toolForm(_ params: [ToolSchema.Param]) -> some View {
        let dict = parseArgs()
        VStack(alignment: .leading, spacing: 8) {
            ForEach(params) { p in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(p.name).font(AppTheme.Typography.small)
                        Spacer()
                        variableMenu { insertVariable("{{\($0)}}", intoTool: p.name) }
                    }
                    switch p.type {
                    case "boolean":
                        Toggle("", isOn: Binding(
                            get: { if case let .bool(b) = dict[p.name] ?? .null { return b }; return false },
                            set: { setArg(p.name, .bool($0)) }
                        )).labelsHidden()
                    default:
                        TextField("", text: Binding(
                            get: { stringValue(dict[p.name]) },
                            set: { setArg(p.name, .string($0)) }
                        )).textFieldStyle(.roundedBorder)
                    }
                }
            }
        }
    }

    private func parseArgs() -> [String: JSONValue] {
        if case let .object(o) = (try? JSONDecoder().decode(JSONValue.self, from: Data(node.config.toolArguments.utf8))) ?? .null {
            return o
        }
        return [:]
    }

    private func stringValue(_ v: JSONValue?) -> String {
        switch v {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n)
        case .bool(let b): return b ? "true" : "false"
        case .null, .none: return ""
        default: return ""
        }
    }

    private func setArg(_ key: String, _ value: JSONValue) {
        var dict = parseArgs()
        dict[key] = value
        writeArgs(dict)
    }

    private func writeArgs(_ dict: [String: JSONValue]) {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        if let data = try? enc.encode(JSONValue.object(dict)), let s = String(data: data, encoding: .utf8) {
            node.config.toolArguments = s
        }
        onChanged(node)
    }

    /// 选中工具后自动填 JSON 骨架（仅当为空或仍是上次自动生成的骨架）
    private func autofillTool(auto: Bool, force: Bool = false) {
        let tool = node.config.toolName
        guard !tool.isEmpty else { return }
        let prefill = ToolSchema.prefill(named: tool, inputKeys: inputKeys)
        let skel = ToolSchema.skeleton(named: tool, prefill: prefill)
        let existing = node.config.toolArguments.trimmingCharacters(in: .whitespacesAndNewlines)
        if force || existing.isEmpty || existing == lastAutoSkeleton {
            node.config.toolArguments = skel
            lastAutoSkeleton = skel
            onChanged(node)
        }
    }

    private func insertVariable(_ token: String, intoTool key: String) {
        var dict = parseArgs()
        let cur = stringValue(dict[key])
        dict[key] = .string(cur + token)
        writeArgs(dict)
    }

    // MARK: 条件构建器

    private var conditionBuilder: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("条件")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            HStack(spacing: 6) {
                Picker("", selection: Binding(get: { node.config.condition }, set: { setConditionKind($0) })) {
                    Text(L("手写表达式")).tag("")
                }.labelsHidden().frame(width: 0).opacity(0)
                Button(L("变量 contains 值")) { buildCondition(" contains ") }
                Button(L("= 相等")) { buildCondition(" == ") }
                Button(L("≠ 不等")) { buildCondition(" != ") }
            }
            editor(L("条件表达式（支持 contains / == / != / 真值；可 and / or 或“且/或”组合）"), text: $node.config.condition)
            HStack(spacing: 8) {
                Button(L("＋且")) { node.config.condition += " and "; onChanged(node) }
                Button(L("＋或")) { node.config.condition += " or "; onChanged(node) }
            }.buttonStyle(.borderless).font(AppTheme.Typography.small)
            Text(L("从节点底部「是 / 否」两个出口分别连线。")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        }
    }

    private func setConditionKind(_ v: String) {}
    private func buildCondition(_ op: String) {
        let v = availableVariables.first.map { "{{\($0)}}" } ?? ""
        if node.config.condition.trimmingCharacters(in: .whitespaces).isEmpty {
            node.config.condition = "\(v)\(op)"
        } else {
            node.config.condition += " \(op) "
        }
        onChanged(node)
    }

    // MARK: 可用变量

    private var variableSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Text(L("可用变量（点击插入到主字段）")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(availableVariables, id: \.self) { v in
                    Button("{{\(v)}}") { insertVariable("{{\(v)}}") }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11, design: .monospaced))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(AppTheme.Colors.codeBackground).clipShape(Capsule())
                }
            }
        }
    }

    /// 插入到该节点的主文本字段（提示词/模板/确认/参数）
    private func insertVariable(_ token: String) {
        switch node.type {
        case .transform: node.config.template += token
        case .approval: node.config.message += token
        case .tool: node.config.toolArguments += token
        default: node.config.prompt += token
        }
        onChanged(node)
    }

    private func variableMenu(_ action: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(availableVariables, id: \.self) { v in
                Button("{{\(v)}}") { action(v) }
            }
        } label: {
            Image(systemName: "plus.circle").font(.system(size: 11))
        }
        .menuStyle(.borderlessButton).fixedSize()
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
                .padding(6).background(AppTheme.Colors.codeBackground).clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private func field<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }

    @ViewBuilder
    private func editor(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                variableMenu { v in insertVariable("{{\(v)}}") }
            }
            TextEditor(text: text)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 90)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
                .onChange(of: text.wrappedValue) { _ in onChanged(node) }
        }
    }

    private var toolsLimit: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("限定工具（收窄；关闭则随绑定智能体或全部启用）"), isOn: Binding(
                get: { node.toolIDs != nil }, set: { on in node.toolIDs = on ? (node.toolIDs ?? []) : nil }
            ))
            if node.toolIDs != nil {
                ForEach(BuiltinToolRegistry.all, id: \.name) { tool in
                    Toggle(tool.displayName, isOn: Binding(
                        get: { node.toolIDs?.contains(tool.name) ?? false },
                        set: { on in var s = Set(node.toolIDs ?? []); if on { s.insert(tool.name) } else { s.remove(tool.name) }; node.toolIDs = Array(s) }
                    ))
                }
            }
        }
    }

    private var skillsLimit: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("限定技能（收窄；关闭则随绑定智能体或全部启用）"), isOn: Binding(
                get: { node.skillIDs != nil }, set: { on in node.skillIDs = on ? (node.skillIDs ?? []) : nil }
            ))
            if node.skillIDs != nil {
                if skillStore.skills.isEmpty {
                    Text(L("（暂无技能）")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                } else {
                    ForEach(skillStore.skills) { skill in
                        Toggle(skill.name, isOn: Binding(
                            get: { node.skillIDs?.contains(skill.id) ?? false },
                            set: { on in var s = Set(node.skillIDs ?? []); if on { s.insert(skill.id) } else { s.remove(skill.id) }; node.skillIDs = Array(s) }
                        ))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var moveSection: some View {
        if node.type != .start && node.type != .end {
            if inSub {
                Button { onMoveOut() } label: { Label(L("移出到上层"), systemImage: "arrow.up") }
                    .buttonStyle(.borderless).font(AppTheme.Typography.small)
            } else if !moveTargets.isEmpty {
                Menu {
                    ForEach(moveTargets, id: \.id) { t in Button(t.title) { onMoveInto(t.id) } }
                } label: {
                    Label(L("移到子流程…"), systemImage: "arrow.down")
                }
                .menuStyle(.borderlessButton).fixedSize().font(AppTheme.Typography.small)
            }
        }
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
                    Toggle(L("并行执行各列表项"), isOn: Binding(
                        get: { node.config.parallelIteration },
                        set: { node.config.parallelIteration = $0; onChanged(node) }
                    ))
                    .font(AppTheme.Typography.small)
                    if inSub {
                        Button { onExitSub() } label: { Label(L("返回上级"), systemImage: "chevron.left") }
                            .buttonStyle(.borderless).font(AppTheme.Typography.small)
                    } else {
                        Button { onEnterSub() } label: { Label(L("编辑子流程（多步）"), systemImage: "arrow.down.right.and.arrow.up.left") }
                            .buttonStyle(.borderless).font(AppTheme.Typography.small)
                    }
                }
            }
        }
    }

    private var allToolNames: [String] {
        BuiltinToolRegistry.all.map { $0.name }
            + CustomToolStore.shared.toolDefinitions.map { $0.function.name }
            + MCPManager.shared.toolDefinitions.map { $0.function.name }
    }

    /// 工具行：内置工具显示本地化名称 + 英文原名小字；自定义/MCP 本就是用户命名，直接显示
    @ViewBuilder
    private func toolRow(_ name: String) -> some View {
        if let tool = BuiltinToolRegistry.tool(named: name) {
            HStack(spacing: 6) {
                Text(tool.displayName)
                Text(tool.name)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
        } else {
            Text(name)
        }
    }
}
