import SwiftUI
import AppKit

/// 工作流管理窗口
struct WorkflowManagerView: View {
    @ObservedObject private var store = WorkflowStore.shared
    @State private var editing: EditorMode?
    @State private var running: Workflow?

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
        .frame(minWidth: 560, minHeight: 480)
        .sheet(item: $editing) { mode in
            WorkflowEditorSheet(existing: mode.existing)
        }
        .sheet(item: $running) { workflow in
            WorkflowRunSheet(workflow: workflow)
        }
    }

    private var toolbar: some View {
        HStack {
            Text(L("工作流")).font(.headline)
            Spacer()
            Button { editing = EditorMode(existing: nil) } label: { Label(L("新建"), systemImage: "plus") }
        }
        .padding(12)
    }

    @ViewBuilder
    private var content: some View {
        if store.allWorkflows.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 28))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Text(L("还没有工作流")).foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                if !userWorkflows.isEmpty {
                    Section(L("自定义")) { ForEach(userWorkflows) { row($0) } }
                }
                if !builtinWorkflows.isEmpty {
                    Section(L("内置")) { ForEach(builtinWorkflows) { row($0) } }
                }
            }
        }
    }

    private var userWorkflows: [Workflow] { store.allWorkflows.filter { !$0.isBuiltin } }
    private var builtinWorkflows: [Workflow] { store.allWorkflows.filter { $0.isBuiltin } }

    private func row(_ workflow: Workflow) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .foregroundStyle(AppTheme.Colors.secondaryText)
            VStack(alignment: .leading, spacing: 2) {
                Text(workflow.name).font(AppTheme.Typography.body)
                Text(workflow.description.isEmpty ? String(format: L("%d 个步骤"), workflow.steps.count) : workflow.description)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(L("运行")) { running = workflow }
                .buttonStyle(.borderless)
                .foregroundStyle(AppTheme.Colors.assistantAccent)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture { editing = EditorMode(existing: workflow) }
    }
}

/// 工作流编辑弹窗
private struct WorkflowEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = WorkflowStore.shared
    @ObservedObject private var models = ModelsStore.shared
    @ObservedObject private var agents = AgentStore.shared

    let existing: Workflow?

    @State private var name = ""
    @State private var description = ""
    @State private var modelConfigID: UUID?
    @State private var steps: [WorkflowStep] = []
    @State private var pendingDelete = false

    private var editable: Bool { existing == nil || !(existing?.isBuiltin ?? false) }
    private var chatModels: [ModelConfig] { models.models.filter { $0.kind == .chat } }

    init(existing: Workflow?) {
        self.existing = existing
        if let existing {
            _name = State(initialValue: existing.name)
            _description = State(initialValue: existing.description)
            _modelConfigID = State(initialValue: existing.modelConfigID)
            _steps = State(initialValue: existing.steps)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                Text(existing == nil ? L("新建工作流") : (existing?.isBuiltin == true ? L("查看内置工作流") : L("编辑工作流"))).font(.headline)
                Spacer()
                if existing?.isBuiltin == true { Text(L("内置只读")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText) }
            }
            .padding(14)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    field("名称") { TextField(L("工作流名称"), text: $name).textFieldStyle(.roundedBorder).disabled(!editable) }
                    field("说明") { TextField(L("一句话说明"), text: $description).textFieldStyle(.roundedBorder).disabled(!editable) }
                    field("默认模型") {
                        Picker("", selection: $modelConfigID) {
                            Text(L("自动（第一个对话模型）")).tag(UUID?.none)
                            ForEach(chatModels) { Text($0.displayName).tag(UUID?.some($0.id)) }
                        }.labelsHidden().disabled(!editable)
                    }

                    HStack {
                        Text(L("步骤")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                        Spacer()
                        if editable { Button(L("添加步骤")) { steps.append(WorkflowStep()) }.buttonStyle(.link) }
                    }
                    ForEach($steps) { $step in
                        stepEditor($step)
                    }
                    Text(L("提示词可用 {{input}}（用户输入）与 {{prev}}（上一步输出）。"))
                        .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                }
                .padding(14)
            }
            Divider()

            HStack {
                Button(editable ? L("取消") : L("关闭")) { dismiss() }
                Spacer()
                if existing?.isBuiltin == true {
                    Button(L("运行")) { runOnly() }
                    Button(L("复制为自定义")) { duplicate() }.keyboardShortcut(.defaultAction)
                } else {
                    Button(L("保存")) { save() }.keyboardShortcut(.defaultAction)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(14)
        }
        .frame(width: 620, height: 620)
    }

    private func stepEditor(_ step: Binding<WorkflowStep>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Picker("", selection: step.kind) {
                    ForEach(WorkflowStepKind.allCases) { Text($0.displayName).tag($0) }
                }.labelsHidden().frame(width: 120).disabled(!editable)
                TextField(L("步骤标题"), text: step.title).textFieldStyle(.roundedBorder).disabled(!editable)
                Toggle("", isOn: step.enabled).labelsHidden().disabled(!editable).help(L("启用该步骤"))
                if editable {
                    Button { move(step.wrappedValue.id, -1) } label: { Image(systemName: "arrow.up") }.buttonStyle(.borderless)
                    Button { move(step.wrappedValue.id, 1) } label: { Image(systemName: "arrow.down") }.buttonStyle(.borderless)
                    Button { steps.removeAll { $0.id == step.wrappedValue.id } } label: { Image(systemName: "trash") }.buttonStyle(.borderless).foregroundStyle(AppTheme.Colors.danger)
                }
            }
            TextEditor(text: step.prompt)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 60)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
                .disabled(!editable)
            if step.kind.wrappedValue == .llm {
                Picker(L("使用智能体（可选）"), selection: step.agentID) {
                    Text(L("无")).tag(UUID?.none)
                    ForEach(agents.allAgents) { Text($0.name).tag(UUID?.some($0.id)) }
                }.disabled(!editable)
            }
        }
        .padding(8)
        .background(AppTheme.Colors.hoverColor)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L(title)).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }

    private func move(_ id: UUID, _ delta: Int) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        let target = index + delta
        guard steps.indices.contains(target) else { return }
        steps.swapAt(index, target)
    }

    private func build(id: UUID, isBuiltin: Bool) -> Workflow {
        Workflow(id: id, name: name.trimmingCharacters(in: .whitespaces), description: description,
                 modelConfigID: modelConfigID, steps: steps, isBuiltin: isBuiltin)
    }

    private func save() {
        if let existing, !existing.isBuiltin {
            store.update(build(id: existing.id, isBuiltin: false))
        } else {
            store.add(build(id: UUID(), isBuiltin: false))
        }
        dismiss()
    }

    private func duplicate() {
        if let existing { store.duplicateAsUser(existing) }
        dismiss()
    }

    private func runOnly() {
        // 直接运行内置（不改动），通过 WorkflowRunSheet；此处先关闭
        dismiss()
    }
}

/// 工作流运行弹窗
private struct WorkflowRunSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workflow: Workflow

    @StateObject private var run = WorkflowRun()
    @State private var input = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "play.circle")
                Text(String(format: L("运行：%@"), workflow.name)).font(.headline)
                Spacer()
            }
            .padding(14)
            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text(L("输入")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                TextEditor(text: $input)
                    .font(AppTheme.Typography.body)
                    .frame(height: 80)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
                    .disabled(run.isRunning)

                if !run.steps.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(run.steps) { step in
                            HStack(spacing: 8) {
                                statusIcon(step.status)
                                Text(step.title).font(AppTheme.Typography.small)
                                Spacer()
                            }
                        }
                    }
                }

                if !run.finalOutput.isEmpty {
                    Text(L("输出")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    ScrollView {
                        Text(run.finalOutput)
                            .font(AppTheme.Typography.body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 160)
                    .padding(8)
                    .background(AppTheme.Colors.hoverColor)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if let error = run.errorMessage {
                    Text(error).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.danger)
                }
            }
            .padding(14)

            Divider()
            HStack {
                Button(L("关闭")) { run.cancel(); dismiss() }
                Spacer()
                if run.isRunning {
                    Button(L("停止")) { run.cancel() }
                } else {
                    Button(L("运行")) { run.start(workflow, input: input) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(14)
        }
        .frame(width: 560, height: 560)
    }

    @ViewBuilder
    private func statusIcon(_ status: WorkflowRun.StepStatus) -> some View {
        switch status {
        case .pending: Image(systemName: "circle").foregroundStyle(AppTheme.Colors.secondaryText)
        case .running: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.Colors.assistantAccent)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(AppTheme.Colors.danger)
        case .waitingApproval: Image(systemName: "hand.raised").foregroundStyle(AppTheme.Colors.assistantAccent)
        case .skipped: Image(systemName: "minus.circle").foregroundStyle(AppTheme.Colors.secondaryText)
        }
    }
}
