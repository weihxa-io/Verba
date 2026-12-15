import SwiftUI
import AppKit

/// 工作流编辑弹窗（由 WorkflowEditorWindowController 以独立窗口承载）
struct WorkflowEditorSheet: View {
    @ObservedObject private var store = WorkflowStore.shared

    let existing: Workflow?
    let onClose: () -> Void

    @State private var name = ""
    @State private var description = ""
    @State private var modelConfigID: UUID?
    @State private var workspacePath = ""
    @State private var inputs: [WorkflowInput] = []
    @State private var steps: [WorkflowStep] = []
    @State private var trigger = WorkflowTrigger()
    @State private var pendingDelete = false

    init(existing: Workflow?, onClose: @escaping () -> Void = {}) {
        self.existing = existing
        self.onClose = onClose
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
        .frame(minWidth: 700, minHeight: 480)
        .confirmationDialog(L("删除该工作流？"), isPresented: $pendingDelete, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) { if let existing { store.remove(existing.id) }; onClose() }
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
            Button(L("取消")) { onClose() }
            Spacer()
            if existing != nil && editable {
                Button(role: .destructive) { pendingDelete = true } label: { Text(L("删除")) }
            }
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
        onClose()
    }
}

/// 统一风格的带标签字段容器
struct WorkflowField<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }
}

struct WorkflowInputRow: View {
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
struct WorkflowStepEditor: View {
    @Binding var step: WorkflowStep
    let allSteps: [WorkflowStep]
    let editable: Bool
    let onAddChild: (Int) -> Void
    let onDelete: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void

    @ObservedObject private var agentStore = AgentStore.shared
    @ObservedObject private var skillStore = SkillStore.shared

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
            toolsLimitSection
            skillsLimitSection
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

    private var toolsLimitSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("限定工具（收窄；关闭则随绑定智能体或全部启用）"), isOn: limitToolsBinding).disabled(!editable)
            if step.toolIDs != nil {
                ForEach(BuiltinToolRegistry.all, id: \.name) { tool in
                    Toggle(tool.displayName, isOn: toolBinding(tool.name)).disabled(!editable)
                }
            }
        }
    }

    private var skillsLimitSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("限定技能（收窄；关闭则随绑定智能体或全部启用）"), isOn: limitSkillsBinding).disabled(!editable)
            if step.skillIDs != nil {
                if skillStore.skills.isEmpty {
                    Text(L("（暂无技能）")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                } else {
                    ForEach(skillStore.skills) { skill in
                        Toggle(skill.name, isOn: skillBinding(skill.id)).disabled(!editable)
                    }
                }
            }
        }
    }

    private var limitToolsBinding: Binding<Bool> {
        Binding(get: { step.toolIDs != nil }, set: { on in step.toolIDs = on ? (step.toolIDs ?? []) : nil })
    }
    private var limitSkillsBinding: Binding<Bool> {
        Binding(get: { step.skillIDs != nil }, set: { on in step.skillIDs = on ? (step.skillIDs ?? []) : nil })
    }
    private func toolBinding(_ name: String) -> Binding<Bool> {
        Binding(get: { step.toolIDs?.contains(name) ?? false },
                set: { on in var s = Set(step.toolIDs ?? []); if on { s.insert(name) } else { s.remove(name) }; step.toolIDs = Array(s) })
    }
    private func skillBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { step.skillIDs?.contains(id) ?? false },
                set: { on in var s = Set(step.skillIDs ?? []); if on { s.insert(id) } else { s.remove(id) }; step.skillIDs = Array(s) })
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

/// 工作流编辑窗口控制器：单实例复用，独立可拖动、可缩放的窗口。
@MainActor
final class WorkflowEditorWindowController: NSObject, NSWindowDelegate {
    static let shared = WorkflowEditorWindowController()

    private var window: NSWindow?
    private var hosting: NSHostingController<WorkflowEditorSheet>?

    private override init() { super.init() }

    func open(existing: Workflow?) {
        let title = existing == nil
            ? L("新建工作流")
            : (existing!.isBuiltin ? L("查看工作流") : L("编辑工作流"))
        let root = WorkflowEditorSheet(existing: existing) { [weak self] in self?.close() }

        if let window {
            hosting?.rootView = root
            window.title = title
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 720),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false)
        win.title = title
        win.minSize = NSSize(width: 700, height: 480)
        win.maxSize = NSSize(width: 100_000, height: 100_000)
        win.isReleasedWhenClosed = false
        win.delegate = self
        let host = NSHostingController(rootView: root)
        win.contentViewController = host
        win.setContentSize(NSSize(width: 760, height: 720))
        win.setFrameAutosaveName("WorkflowEditorWindow")
        win.center()
        window = win
        hosting = host
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.close()
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        Task { @MainActor in
            self.window = nil
            self.hosting = nil
        }
    }
}
