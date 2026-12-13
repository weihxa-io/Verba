import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 启动页：填写输入 → 运行（不弹窗）
struct WorkflowLaunchView: View {
    let workflow: Workflow
    var preset: [String: String] = [:]
    let onRun: (Workflow, [String: String]) -> Void

    @State private var inputs: [String: String] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(workflow.name).font(.title3).bold()
                    if !workflow.description.isEmpty {
                        Text(workflow.description).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    }
                }
                if workflow.inputs.isEmpty {
                    Text(L("该工作流无需输入，直接运行即可。")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                } else {
                    inputForm
                }
                Button(L("运行")) { onRun(workflow, resolvedInputs) }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(AppTheme.Colors.messageBackground)
        .onAppear(perform: prime)
    }

    private var resolvedInputs: [String: String] {
        var out = inputs
        if let first = workflow.inputs.first { out["input"] = inputs[first.key] ?? "" }
        return out
    }

    private var inputForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(workflow.inputs) { input in
                VStack(alignment: .leading, spacing: 4) {
                    Text(input.label.isEmpty ? input.key : input.label)
                        .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    WorkflowInputField(input: input, value: binding(input.key))
                }
            }
        }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { inputs[key] ?? "" }, set: { inputs[key] = $0 })
    }

    private func prime() {
        for input in workflow.inputs where inputs[input.key] == nil {
            inputs[input.key] = preset[input.key] ?? input.defaultValue
        }
        for (k, v) in preset where inputs[k] == nil { inputs[k] = v }
    }
}

/// 运行页：实时步骤 / 确认 / 产物（观察某个运行）
struct WorkflowActiveRunView: View {
    @ObservedObject var run: WorkflowRun
    let workflowName: String
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView { bodyView }
            Divider()
            footer
        }
        .background(AppTheme.Colors.messageBackground)
    }

    private var header: some View {
        HStack {
            Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(AppTheme.Colors.assistantAccent)
            Text(String(format: L("运行：%@"), workflowName)).font(.headline)
            Spacer()
            if run.isRunning { ProgressView().controlSize(.small) }
        }
        .padding(14)
    }

    private var bodyView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !run.steps.isEmpty { stepList }
            if let approval = run.pendingApproval { approvalBox(approval) }
            if let error = run.errorMessage {
                Text(error).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.danger)
            }
            if !run.isRunning, !run.finalOutput.isEmpty { finalBox }
        }
        .padding(14)
    }

    private var footer: some View {
        HStack {
            Spacer()
            if run.isRunning { Button(L("停止")) { onStop() } }
        }
        .padding(14)
    }

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(run.steps) { step in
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
        }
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
            .frame(height: 140)
            .padding(6)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
            HStack {
                Button(L("复制")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(run.finalOutput, forType: .string)
                }
                Menu {
                    Button(L("文本 (.txt)")) { saveOutput("txt") }
                    Button(L("Markdown (.md)")) { saveOutput("md") }
                    Button(L("PDF (.pdf)")) { saveOutput("pdf") }
                    Button(L("Word (.docx)")) { saveOutput("docx") }
                    Button(L("Excel (.xlsx)")) { saveOutput("xlsx") }
                    Button(L("CSV (.csv)")) { saveOutput("csv") }
                    Button(L("PPT (.pptx)")) { saveOutput("pptx") }
                } label: {
                    Label(L("另存为"), systemImage: "square.and.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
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

    private func saveOutput(_ ext: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(workflowName).\(ext)"
        if let type = UTType(filenameExtension: ext) {
            panel.allowedContentTypes = [type]
        }
        if panel.runModal() == .OK, let url = panel.url {
            try? DocumentTextWriter.write(run.finalOutput, to: url)
        }
    }
}

/// 输入项控件（按类型）
struct WorkflowInputField: View {
    let input: WorkflowInput
    @Binding var value: String

    var body: some View {
        switch input.type {
        case .longText:
            TextEditor(text: $value).font(.system(size: 12)).frame(height: 80)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
        case .filePath:
            HStack { TextField("", text: $value).textFieldStyle(.roundedBorder); Button(L("选择…")) { pick(dir: false) } }
        case .dirPath:
            HStack { TextField("", text: $value).textFieldStyle(.roundedBorder); Button(L("选择…")) { pick(dir: true) } }
        case .select:
            Picker("", selection: $value) { ForEach(input.options, id: \.self) { Text($0).tag($0) } }.labelsHidden()
        case .text:
            TextField("", text: $value).textFieldStyle(.roundedBorder)
        }
    }

    private func pick(dir: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = dir
        panel.canChooseFiles = !dir
        if panel.runModal() == .OK, let url = panel.url { value = url.path }
    }
}
