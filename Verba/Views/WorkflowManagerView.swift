import SwiftUI
import AppKit

/// 工作流管理窗口：我的/内置工作流 + 运行历史；新建/编辑/导入导出/运行。
struct WorkflowManagerView: View {
    @ObservedObject private var store = WorkflowStore.shared
    @State private var editing: EditorMode?
    @State private var running: Workflow?
    @State private var showHistory = false

    private struct EditorMode: Identifiable {
        let id = UUID()
        let existing: Workflow?
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
        .frame(minWidth: 720, minHeight: 560)
        .sheet(item: $editing) { mode in
            WorkflowEditorSheet(existing: mode.existing) { wf in running = wf }
        }
        .sheet(item: $running) { wf in
            WorkflowRunPanel(workflow: wf, presetInput: [:], onSendToChat: nil)
        }
        .sheet(isPresented: $showHistory) { WorkflowHistoryView() }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text(L("工作流")).font(.headline)
            Spacer()
            Button { showHistory = true } label: { Label(L("运行历史"), systemImage: "clock.arrow.circlepath") }
            Button { importWorkflow() } label: { Label(L("导入"), systemImage: "square.and.arrow.down") }
            Button { editing = EditorMode(existing: nil) } label: { Label(L("新建"), systemImage: "plus") }
        }
        .padding(12)
    }

    @ViewBuilder
    private var content: some View {
        List {
            Section(L("我的工作流")) {
                if store.userWorkflows.isEmpty {
                    Text(L("还没有自定义工作流")).foregroundStyle(.secondary).font(AppTheme.Typography.small)
                }
                ForEach(store.userWorkflows) { wf in row(wf) }
            }
            Section(L("内置模板")) {
                ForEach(WorkflowPresets.builtin) { wf in row(wf) }
            }
        }
    }

    private func row(_ wf: Workflow) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .foregroundStyle(AppTheme.Colors.assistantAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(wf.name).font(AppTheme.Typography.body)
                Text(wf.description.isEmpty ? "\(wf.steps.count) " + L("步") : wf.description)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(L("运行")) { running = wf }.buttonStyle(.borderless)
            Button(L("编辑")) { editing = EditorMode(existing: wf) }.buttonStyle(.borderless)
            Menu {
                Button(L("复制为自定义")) { _ = store.duplicateAsUser(wf) }
                Button(L("导出…")) { exportWorkflow(wf) }
                if !wf.isBuiltin { Button(L("删除"), role: .destructive) { store.remove(wf.id) } }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).fixedSize()
        }
        .padding(.vertical, 2)
    }

    private func exportWorkflow(_ wf: Workflow) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(wf.name).workflow.json"
        if panel.runModal() == .OK, let url = panel.url {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(wf) { try? data.write(to: url) }
        }
    }

    private func importWorkflow() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url),
           let wf = try? JSONDecoder().decode(Workflow.self, from: data) {
            var copy = wf; copy.id = UUID(); copy.isBuiltin = false
            store.add(copy)
        }
    }
}

// MARK: - 编辑器

private struct WorkflowEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = WorkflowStore.shared

    let existing: Workflow?
    var onRun: (Workflow) -> Void = { _ in }

    @State private var name = ""
    @State private var description = ""
    @State private var modelConfigID: UUID?
    @State private var workspacePath = ""
    @State private var inputs: [WorkflowInput] = []
    @State private var steps: [WorkflowStep] = []
    @State private var trigger = WorkflowTrigger()
    @State private var pendingDelete = false

    init(existing: Workflow?, onRun: @escaping (Workflow) -> Void = { _ in }) {
        self.existing = existing
        self.onRun = onRun
        if let w = existing {
            _name = State(initialValue: w.name)
            _description = State(initialValue: w.description)
            _modelConfigID = State(initialValue: w.modelConfigID)
            _workspacePath = State(initialValue: w.workspacePath ?? "")
            _inputs = State(initialValue: w.inputs)
            _steps = State(initialValue: w.steps)
            _trigger = State(initialValue: w.trigger ?? WorkflowTrigger())
        }
    }

    private var editable: Bool { existing?.isBuiltin != true }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView { form }
            Divider()
            footer
        }
        .frame(width: 700, height: 720)
        .confirmationDialog(L("删除该工作流？"), isPresented: $pendingDelete, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) { if let existing { store.remove(existing.id) }; dismiss() }
            Button(L("取消"), role: .cancel) {}
        }
    }

    private var header: some View {
        HStack {
            Image(systemName: "point.3.connected.trianglepath.dotted")
            Text(existing == nil ? L("新建工作流") : (editable ? L("编辑工作流") : L("查看工作流"))).font(.headline)
            Spacer()
        }
        .padding(14)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            WorkflowField(title: L("名称")) {
                TextField(L("如 资料型报告"), text: $name).textFieldStyle(.roundedBorder).disabled(!editable)
            }
            WorkflowField(title: L("描述")) {
                TextField("", text: $description).textFieldStyle(.roundedBorder).disabled(!editable)
            }
            WorkflowField(title: L("默认模型（步骤未指定智能体/覆盖模型时使用）")) {
                Picker("", selection: $modelConfigID) {
                    Text(L("自动（第一个对话模型）")).tag(UUID?.none)
                    ForEach(chatModels) { Text($0.displayName).tag(UUID?.some($0.id)) }
                }.labelsHidden().disabled(!editable)
            }
            WorkflowField(title: L("工作区（供智能体/工具步骤使用，可选）")) {
                HStack {
                    TextField(L("未选择"), text: $workspacePath).textFieldStyle(.roundedBorder).disabled(!editable)
                    Button(L("选择…")) { pickWorkspace() }.disabled(!editable)
                    if !workspacePath.isEmpty { Button(L("清除")) { workspacePath = "" }.disabled(!editable) }
                }
            }
            Divider()
            triggerEditor
            Divider()
            inputsEditor
            Divider()
            stepsEditor
        }
        .padding(14)
    }

    private var footer: some View {
        HStack {
            Button(L("取消")) { dismiss() }
            Spacer()
            if existing != nil && editable {
                Button(role: .destructive) { pendingDelete = true } label: { Text(L("删除")) }
            }
            Button(L("运行")) { onRun(buildWorkflow()); dismiss() }
            if editable { Button(L("保存")) { save() }.keyboardShortcut(.defaultAction) }
        }
        .padding(14)
    }

    private var chatModels: [ModelConfig] { ModelsStore.shared.models.filter { $0.kind == .chat } }

    // MARK: 触发器

    private var triggerEditor: some View {
        WorkflowField(title: L("触发器（应用运行期自动执行）")) {
            VStack(alignment: .leading, spacing: 6) {
                Picker("", selection: $trigger.mode) {
                    ForEach(WorkflowTriggerMode.allCases) { Text($0.displayName).tag($0) }
                }.labelsHidden().disabled(!editable)
                triggerFields
            }
        }
    }

    @ViewBuilder
    private var triggerFields: some View {
        switch trigger.mode {
        case .off:
            EmptyView()
        case .interval:
            Stepper(String(format: L("每隔 %d 分钟"), trigger.intervalMinutes),
                    value: $trigger.intervalMinutes, in: 1...1440).disabled(!editable)
        case .daily:
            HStack(spacing: 6) {
                Text(L("每天")).font(AppTheme.Typography.small)
                Stepper("\(String(format: "%02d", trigger.dailyHour)):\(String(format: "%02d", trigger.dailyMinute))",
                        onIncrement: { advanceDaily(30) }, onDecrement: { advanceDaily(-30) })
                .disabled(!editable)
            }
        case .watch:
            HStack(spacing: 6) {
                TextField(L("监视目录"), text: $trigger.watchPath).textFieldStyle(.roundedBorder).disabled(!editable)
                Button(L("选择…")) { pickWatch() }.disabled(!editable)
            }
            Text(L("触发时把「最新文件路径」写入下方输入")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
        }
        if trigger.mode != .off {
            HStack(spacing: 6) {
                Text(L("触发值写入输入")).font(AppTheme.Typography.small)
                TextField("input", text: $trigger.inputKey).textFieldStyle(.roundedBorder).frame(width: 140).disabled(!editable)
            }
        }
    }

    private func advanceDaily(_ minutes: Int) {
        let total = trigger.dailyHour * 60 + trigger.dailyMinute + minutes
        let wrapped = ((total % 1440) + 1440) % 1440
        trigger.dailyHour = wrapped / 60
        trigger.dailyMinute = wrapped % 60
    }

    private func pickWatch() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { trigger.watchPath = url.path }
    }

    // MARK: 输入参数

    private var inputsEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("输入参数")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                if editable { Button { inputs.append(WorkflowInput()) } label: { Label(L("添加参数"), systemImage: "plus") }.buttonStyle(.borderless) }
            }
            ForEach($inputs) { $input in
                WorkflowInputRow(input: $input, editable: editable) { inputs.removeAll { $0.id == input.id } }
            }
        }
    }

    // MARK: 步骤（扁平 + 缩进）

    private var stepsEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("步骤")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                if editable { Button { steps.append(WorkflowStep()) } label: { Label(L("添加步骤"), systemImage: "plus") }.buttonStyle(.borderless) }
            }
            ForEach($steps) { $step in
                WorkflowStepEditor(
                    step: $step,
                    allSteps: steps,
                    editable: editable,
                    onAddChild: { branch in addChild(parentID: step.id, branch: branch) },
                    onDelete: { removeSubtree(step.id) },
                    onMoveUp: { moveSibling(step.id, -1) },
                    onMoveDown: { moveSibling(step.id, 1) }
                )
            }
        }
    }

    private func pickWorkspace() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { workspacePath = url.path }
    }

    // 子树范围（扁平数组按前序排列：子树连续）
    private func subtreeRange(_ rootID: UUID) -> Range<Int> {
        guard let start = steps.firstIndex(where: { $0.id == rootID }) else { return 0..<0 }
        let desc = descendants(rootID)
        var end = start + 1
        while end < steps.count, desc.contains(steps[end].id) { end += 1 }
        return start..<end
    }

    private func descendants(_ rootID: UUID) -> Set<UUID> {
        var result: Set<UUID> = [rootID]
        var changed = true
        while changed {
            changed = false
            for s in steps {
                if let p = s.parentID, result.contains(p), !result.contains(s.id) { result.insert(s.id); changed = true }
            }
        }
        return result
    }

    private func addChild(parentID: UUID, branch: Int) {
        let insertAt = subtreeRange(parentID).upperBound
        steps.insert(WorkflowStep(parentID: parentID, branch: branch), at: insertAt)
    }

    private func removeSubtree(_ rootID: UUID) {
        steps.removeSubrange(subtreeRange(rootID))
    }

    private func moveSibling(_ id: UUID, _ delta: Int) {
        guard let step = steps.first(where: { $0.id == id }) else { return }
        let sibs = steps.filter { $0.parentID == step.parentID && $0.branch == step.branch }
        guard let pos = sibs.firstIndex(where: { $0.id == id }) else { return }
        let target = pos + delta
        guard target >= 0, target < sibs.count else { return }
        let aRange = subtreeRange(id)
        let blockA = Array(steps[aRange])
        if delta < 0 {
            let bRange = subtreeRange(sibs[target].id)
            guard bRange.upperBound == aRange.lowerBound else { return }
            steps.removeSubrange(aRange)
            steps.insert(contentsOf: blockA, at: bRange.lowerBound)
        } else {
            let cRange = subtreeRange(sibs[target].id)
            let blockC = Array(steps[cRange])
            steps.replaceSubrange(aRange.lowerBound..<cRange.upperBound, with: blockC + blockA)
        }
    }

    private func buildWorkflow() -> Workflow {
        Workflow(id: existing?.id ?? UUID(),
                 name: name.trimmingCharacters(in: .whitespaces),
                 description: description,
                 inputs: inputs.filter { !$0.key.trimmingCharacters(in: .whitespaces).isEmpty },
                 modelConfigID: modelConfigID,
                 workspacePath: workspacePath.isEmpty ? nil : workspacePath,
                 steps: steps,
                 isBuiltin: false,
                 trigger: trigger.mode == .off ? nil : trigger)
    }

    private func save() {
        let wf = buildWorkflow()
        if existing == nil || existing?.isBuiltin == true { store.add(wf) } else { store.update(wf) }
        dismiss()
    }
}

/// 统一风格的带标签字段容器
private struct WorkflowField<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }
}

private struct WorkflowInputRow: View {
    @Binding var input: WorkflowInput
    let editable: Bool
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                TextField(L("键"), text: $input.key).textFieldStyle(.roundedBorder).frame(width: 110).disabled(!editable)
                TextField(L("标签"), text: $input.label).textFieldStyle(.roundedBorder).frame(width: 120).disabled(!editable)
                Picker("", selection: $input.type) { ForEach(WorkflowInputType.allCases) { Text($0.displayName).tag($0) } }
                    .labelsHidden().frame(width: 110).disabled(!editable)
                Toggle(L("必填"), isOn: $input.required).disabled(!editable)
                if editable { Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }.buttonStyle(.borderless) }
            }
            HStack(spacing: 6) {
                TextField(L("默认值"), text: $input.defaultValue).textFieldStyle(.roundedBorder).frame(width: 160).disabled(!editable)
                if input.type == .select {
                    TextField(L("选项（逗号分隔）"), text: optionsBinding).textFieldStyle(.roundedBorder).disabled(!editable)
                }
            }
        }
    }

    private var optionsBinding: Binding<String> {
        Binding(get: { input.options.joined(separator: ", ") },
                set: { input.options = $0.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } })
    }
}

/// 单个步骤编辑器（扁平：loop/branch 的子步骤通过按钮添加，缩进显示）
private struct WorkflowStepEditor: View {
    @Binding var step: WorkflowStep
    let allSteps: [WorkflowStep]
    let editable: Bool
    let onAddChild: (Int) -> Void
    let onDelete: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void

    @ObservedObject private var agentStore = AgentStore.shared

    private var depth: Int {
        var byID: [UUID: WorkflowStep] = [:]
        for i in 0..<allSteps.count { byID[allSteps[i].id] = allSteps[i] }
        var d = 0
        var cur = step
        while let p = cur.parentID, let parent = byID[p], d < 32 { d += 1; cur = parent }
        return d
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            fields
        }
        .padding(8)
        .background(AppTheme.Colors.hoverColor.opacity(0.4))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .padding(.leading, CGFloat(depth) * 16)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: step.kind.symbol).foregroundStyle(AppTheme.Colors.assistantAccent)
            TextField(L("步骤名"), text: $step.title).textFieldStyle(.roundedBorder).frame(width: 130).disabled(!editable)
            Picker("", selection: $step.kind) { ForEach(WorkflowStepKind.allCases) { Text($0.displayName).tag($0) } }
                .labelsHidden().frame(width: 120).disabled(!editable)
            TextField(L("输出变量"), text: $step.outputVar).textFieldStyle(.roundedBorder).frame(width: 110).disabled(!editable)
            Toggle(L("启用"), isOn: $step.enabled).disabled(!editable)
            Spacer(minLength: 0)
            if editable {
                Button(action: onMoveUp) { Image(systemName: "arrow.up") }.buttonStyle(.borderless)
                Button(action: onMoveDown) { Image(systemName: "arrow.down") }.buttonStyle(.borderless)
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash") }.buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder
    private var fields: some View {
        switch step.kind {
        case .llm:
            textEditor(L("提示词（支持 {{input.key}} / {{prev}} / {{变量}}）"), text: $step.config.prompt)
        case .agent:
            textEditor(L("提示词"), text: $step.config.prompt)
            HStack {
                Text(L("智能体")).font(AppTheme.Typography.small)
                Picker("", selection: $step.config.agentID) {
                    Text(L("无（仅用提示词+模型）")).tag(UUID?.none)
                    ForEach(agentStore.allAgents) { Text($0.name).tag(UUID?.some($0.id)) }
                }.labelsHidden().disabled(!editable)
            }
        case .tool:
            HStack {
                Text(L("工具")).font(AppTheme.Typography.small)
                Picker("", selection: $step.config.toolName) {
                    Text(L("选择工具")).tag("")
                    ForEach(BuiltinToolRegistry.all.map { $0.name }, id: \.self) { Text($0).tag($0) }
                }.labelsHidden().disabled(!editable)
            }
            textEditor(L("参数（JSON，含占位符）"), text: $step.config.toolArguments)
        case .transform:
            textEditor(L("模板（{{变量}} 拼接）"), text: $step.config.template)
        case .approval:
            textEditor(L("确认提示"), text: $step.config.message)
        case .loop:
            textEditor(L("列表表达式（按行/逗号分项，如 {{hits}}）"), text: $step.config.itemsExpression)
            HStack {
                Text(L("项变量名")).font(AppTheme.Typography.small)
                TextField("item", text: $step.config.itemVar).textFieldStyle(.roundedBorder).frame(width: 100).disabled(!editable)
            }
            childButton(L("子步骤（每项执行）"), branch: 0)
        case .branch:
            textEditor(L("条件（如 {{var}} contains 紧急 / {{var}} == yes）"), text: $step.config.condition)
            childButton(L("命中（then）"), branch: 0)
            childButton(L("否则（else）"), branch: 1)
        }
    }

    private func childButton(_ title: String, branch: Int) -> some View {
        HStack(spacing: 8) {
            Text(title).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            if editable {
                Button { onAddChild(branch) } label: { Label(L("添加步骤"), systemImage: "plus") }.buttonStyle(.borderless)
            }
        }
    }

    private func textEditor(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            TextEditor(text: text)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 64)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
                .disabled(!editable)
        }
    }
}

// MARK: - 运行面板

struct WorkflowRunPanel: View {
    @Environment(\.dismiss) private var dismiss
    let workflow: Workflow
    let presetInput: [String: String]
    let onSendToChat: ((String) -> Void)?

    @StateObject private var run = WorkflowRun()
    @State private var inputs: [String: String] = [:]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView { bodyView }
            Divider()
            footer
        }
        .frame(width: 640, height: 680)
        .onAppear(perform: primeInputs)
    }

    private var header: some View {
        HStack {
            Image(systemName: "point.3.connected.trianglepath.dotted")
            Text(String(format: L("运行：%@"), workflow.name)).font(.headline)
            Spacer()
            if run.isRunning { ProgressView().controlSize(.small) }
        }
        .padding(14)
    }

    private var bodyView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !workflow.inputs.isEmpty { inputForm }
            if !run.steps.isEmpty { stepList }
            if let approval = run.pendingApproval { approvalBox(approval) }
            if let error = run.errorMessage { Text(error).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.danger) }
            if !run.isRunning, !run.finalOutput.isEmpty { finalBox }
        }
        .padding(14)
    }

    private var footer: some View {
        HStack {
            Button(L("关闭")) { run.cancel(); dismiss() }
            Spacer()
            if run.isRunning { Button(L("停止")) { run.cancel() } }
            Button(L("运行")) { run.start(workflow, inputs: resolvedInputs) }
                .keyboardShortcut(.defaultAction)
                .disabled(run.isRunning)
        }
        .padding(14)
    }

    private var resolvedInputs: [String: String] {
        var out = inputs
        if let first = workflow.inputs.first { out["input"] = inputs[first.key] ?? "" }
        return out
    }

    private var inputForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(workflow.inputs) { input in
                VStack(alignment: .leading, spacing: 4) {
                    Text(input.label.isEmpty ? input.key : input.label)
                        .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    inputField(input)
                }
            }
        }
    }

    @ViewBuilder
    private func inputField(_ input: WorkflowInput) -> some View {
        switch input.type {
        case .longText:
            TextEditor(text: binding(input.key)).font(.system(size: 12)).frame(height: 80)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
        case .filePath:
            HStack { TextField("", text: binding(input.key)).textFieldStyle(.roundedBorder); Button(L("选择…")) { pick(input.key, dir: false) } }
        case .dirPath:
            HStack { TextField("", text: binding(input.key)).textFieldStyle(.roundedBorder); Button(L("选择…")) { pick(input.key, dir: true) } }
        case .select:
            Picker("", selection: binding(input.key)) { ForEach(input.options, id: \.self) { Text($0).tag($0) } }.labelsHidden()
        case .text:
            TextField("", text: binding(input.key)).textFieldStyle(.roundedBorder)
        }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { inputs[key] ?? "" }, set: { inputs[key] = $0 })
    }

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(run.steps) { step in
                runStepRow(step)
            }
        }
    }

    private func runStepRow(_ step: WorkflowRun.StepState) -> some View {
        HStack(alignment: .top, spacing: 8) {
            statusIcon(step.status)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title).font(AppTheme.Typography.body)
                if let out = step.output, !out.isEmpty {
                    Text(out).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                        .lineLimit(step.status == .running ? 6 : 3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(step.depth) * 14)
    }

    private func approvalBox(_ approval: WorkflowRun.ApprovalPrompt) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("需要确认")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            Text(approval.message).font(AppTheme.Typography.body)
            HStack {
                Button(L("继续")) { run.respondApproval(true) }.keyboardShortcut(.defaultAction)
                Button(L("取消")) { run.respondApproval(false) }
            }
        }
        .padding(10)
        .background(AppTheme.Colors.hoverColor)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var finalBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("最终输出")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            ScrollView {
                Text(run.finalOutput).font(AppTheme.Typography.small).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 120)
            .padding(6)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
            HStack {
                Button(L("复制")) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(run.finalOutput, forType: .string) }
                Button(L("另存为文件…")) { saveOutput() }
                if let onSendToChat { Button(L("发到对话")) { onSendToChat(run.finalOutput); dismiss() } }
            }
        }
    }

    private func statusIcon(_ status: WorkflowRun.StepStatus) -> some View {
        Group {
            switch status {
            case .pending: Image(systemName: "circle").foregroundStyle(.secondary)
            case .running: ProgressView().controlSize(.small)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.Colors.assistantAccent)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.Colors.danger)
            case .waitingApproval: Image(systemName: "hand.raised.fill").foregroundStyle(AppTheme.Colors.danger)
            case .skipped: Image(systemName: "minus.circle").foregroundStyle(.secondary)
            }
        }
        .font(AppTheme.Typography.small)
        .frame(width: 16)
    }

    private func primeInputs() {
        for input in workflow.inputs where inputs[input.key] == nil {
            inputs[input.key] = presetInput[input.key] ?? input.defaultValue
        }
        for (k, v) in presetInput where inputs[k] == nil { inputs[k] = v }
    }

    private func pick(_ key: String, dir: Bool) {
        let panel = NSOpenPanel(); panel.canChooseDirectories = dir; panel.canChooseFiles = !dir
        if panel.runModal() == .OK, let url = panel.url { inputs[key] = url.path }
    }

    private func saveOutput() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "\(workflow.name).txt"
        if panel.runModal() == .OK, let url = panel.url { try? run.finalOutput.write(to: url, atomically: true, encoding: .utf8) }
    }
}

// MARK: - 运行历史

struct WorkflowHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = WorkflowRunStore.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("运行历史")).font(.headline)
                Spacer()
                Button(L("清空")) { store.clear() }.disabled(store.records.isEmpty)
            }
            .padding(12)
            Divider()
            if store.records.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 26)).foregroundStyle(.tertiary)
                    Text(L("暂无运行记录")).foregroundStyle(AppTheme.Colors.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(store.records) { record in
                        recordRow(record)
                    }
                }
            }
            Divider()
            HStack { Spacer(); Button(L("关闭")) { dismiss() }.keyboardShortcut(.defaultAction) }.padding(12)
        }
        .frame(width: 620, height: 620)
    }

    private func recordRow(_ record: WorkflowRunRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: record.status == "done" ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .foregroundStyle(record.status == "done" ? AppTheme.Colors.assistantAccent : AppTheme.Colors.danger)
                Text(record.name).font(AppTheme.Typography.body)
                Spacer()
                Text(Self.time(record.finishedAt)).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            }
            if !record.inputSummary.isEmpty {
                Text(record.inputSummary).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText).lineLimit(2)
            }
            if !record.finalOutput.isEmpty {
                Text(record.finalOutput).font(AppTheme.Typography.small).lineLimit(3).textSelection(.enabled)
            }
        }
        .padding(.vertical, 2)
        .contextMenu { Button(L("删除"), role: .destructive) { store.delete(record.id) } }
    }

    private static func time(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"; return f.string(from: date)
    }
}
