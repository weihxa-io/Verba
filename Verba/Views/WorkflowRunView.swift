import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - 共享：状态

private enum NodeStatus {
    case pending, running, done, failed, waiting, skipped

    var color: Color {
        switch self {
        case .running: return AppTheme.Colors.assistantAccent
        case .done: return AppTheme.Colors.assistantAccent
        case .failed, .waiting: return AppTheme.Colors.danger
        case .pending, .skipped: return AppTheme.Colors.secondaryText
        }
    }

    @ViewBuilder var icon: some View {
        switch self {
        case .running: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark.circle.fill")
        case .failed: Image(systemName: "xmark.circle.fill")
        case .waiting: Image(systemName: "hand.raised.fill")
        case .pending: Image(systemName: "circle")
        case .skipped: Image(systemName: "minus.circle")
        }
    }

    var text: String {
        switch self {
        case .pending: return L("待执行")
        case .running: return L("进行中")
        case .done: return L("已完成")
        case .failed: return L("失败")
        case .waiting: return L("需要确认")
        case .skipped: return L("已跳过")
        }
    }
}

private func nodeStatus(_ s: WorkflowRun.StepStatus) -> NodeStatus {
    switch s {
    case .pending: return .pending
    case .running: return .running
    case .done: return .done
    case .failed: return .failed
    case .waitingApproval: return .waiting
    case .skipped: return .skipped
    }
}

private func nodeStatus(_ s: String) -> NodeStatus {
    switch s {
    case "running": return .running
    case "done": return .done
    case "failed", "error": return .failed
    case "waiting": return .waiting
    case "skipped": return .skipped
    default: return .pending
    }
}

/// 运行级状态胶囊
private struct RunStatusPill: View {
    let status: NodeStatus
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(status.color).frame(width: 7, height: 7)
            Text(status.text).font(AppTheme.Typography.small).foregroundStyle(status.color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(status.color.opacity(0.12))
        .clipShape(Capsule())
    }
}

// MARK: - 共享：时间线步骤行

private struct StepTimelineRow: View {
    let status: NodeStatus
    let title: String
    let output: String?
    let depth: Int
    let isLast: Bool
    let live: Bool   // 进行中：不折叠、显示全部

    @State private var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                status.icon
                    .font(.system(size: 13))
                    .foregroundStyle(status.color)
                    .frame(width: 18, height: 18)
                if !isLast {
                    Rectangle().fill(AppTheme.Colors.separator).frame(width: 2).frame(maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title).font(AppTheme.Typography.body)
                    Spacer(minLength: 0)
                    Text(status.text).font(AppTheme.Typography.small).foregroundStyle(status.color)
                }
                if let output, !output.isEmpty {
                    outputText(output)
                }
            }
        }
        .padding(.leading, CGFloat(depth) * 16)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func outputText(_ text: String) -> some View {
        let long = text.count > 200 || text.contains("\n")
        VStack(alignment: .leading, spacing: 3) {
            Text(text)
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .textSelection(.enabled)
                .lineLimit(live || expanded ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            if long && !live {
                Button(expanded ? L("收起") : L("展开")) { expanded.toggle() }
                    .buttonStyle(.plain)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.assistantAccent)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.codeBackground)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

// MARK: - 共享：产物卡片

private struct OutputCard: View {
    let text: String
    let name: String
    var batchID: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("最终输出")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Button(L("复制")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                .buttonStyle(.borderless)
                Menu {
                    Button(L("文本 (.txt)")) { save("txt") }
                    Button(L("Markdown (.md)")) { save("md") }
                    Button(L("PDF (.pdf)")) { save("pdf") }
                    Button(L("Word (.docx)")) { save("docx") }
                    Button(L("Excel (.xlsx)")) { save("xlsx") }
                    Button(L("CSV (.csv)")) { save("csv") }
                    Button(L("PPT (.pptx)")) { save("pptx") }
                } label: {
                    Label(L("另存为"), systemImage: "square.and.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            ScrollView {
                Text(text).font(AppTheme.Typography.small).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 160)
        }
        .padding(12)
        .background(AppTheme.Colors.floatingBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
    }

    private func save(_ ext: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name).\(ext)"
        if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try DocumentTextWriter.write(text, to: url)
                Task { @MainActor in ToolNotice.shared.showSaved(url, batchID: batchID) }
            } catch {}
        }
    }
}

// MARK: - 启动页

struct WorkflowLaunchView: View {
    let workflow: Workflow
    var preset: [String: String] = [:]
    let onRun: (Workflow, [String: String]) -> Void

    @State private var inputs: [String: String] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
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
                HStack {
                    Spacer()
                    Button {
                        onRun(workflow, resolvedInputs)
                    } label: {
                        Label(L("运行"), systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(maxWidth: 640, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.messageBackground)
        .onAppear(perform: prime)
    }

    private var resolvedInputs: [String: String] {
        var out = inputs
        if let first = workflow.inputs.first { out["input"] = inputs[first.key] ?? "" }
        return out
    }

    private var inputForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(workflow.inputs) { input in
                VStack(alignment: .leading, spacing: 4) {
                    Text(input.label.isEmpty ? input.key : input.label)
                        .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    WorkflowInputField(input: input, value: binding(input.key))
                }
            }
        }
        .padding(14)
        .background(AppTheme.Colors.floatingBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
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

// MARK: - 运行页（实时）

struct WorkflowActiveRunView: View {
    @ObservedObject var run: WorkflowRun
    let workflowName: String
    let onStop: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView { bodyView }
            if run.isRunning {
                Divider()
                HStack { Spacer(); Button(L("停止")) { onStop() } }.padding(12)
            }
        }
        .background(AppTheme.Colors.messageBackground)
    }

    private var runStatus: NodeStatus {
        if run.pendingApproval != nil { return .waiting }
        if run.isRunning { return .running }
        if run.errorMessage != nil { return .failed }
        return .done
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .foregroundStyle(AppTheme.Colors.assistantAccent)
            Text(workflowName).font(.headline)
            RunStatusPill(status: runStatus)
            Spacer(minLength: 0)
            if !run.steps.isEmpty {
                Text("\(doneCount)/\(run.steps.count)").font(AppTheme.Typography.small).monospacedDigit()
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
        }
        .padding(14)
    }

    private var doneCount: Int {
        run.steps.reduce(0) { $0 + (($1.status == .done || $1.status == .failed || $1.status == .skipped) ? 1 : 0) }
    }

    private var bodyView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if run.isRunning { ProgressView(value: Double(doneCount), total: Double(max(1, run.steps.count))).controlSize(.small) }
            if !run.steps.isEmpty { stepList }
            if let approval = run.pendingApproval { approvalBox(approval) }
            if let error = run.errorMessage {
                Text(error).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.danger)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.Colors.danger.opacity(0.1)).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if !run.isRunning, !run.finalOutput.isEmpty {
                OutputCard(text: run.finalOutput, name: workflowName, batchID: run.runID)
            }
        }
        .padding(14)
    }

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(run.steps.enumerated()), id: \.element.id) { index, step in
                StepTimelineRow(status: nodeStatus(step.status), title: step.title, output: step.output,
                                depth: step.depth, isLast: index == run.steps.count - 1,
                                live: step.status == .running)
            }
        }
    }

    private func approvalBox(_ approval: WorkflowRun.ApprovalPrompt) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L("需要确认"), systemImage: "hand.raised.fill")
                .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.danger)
            Text(approval.message).font(AppTheme.Typography.body)
            HStack {
                Button(L("继续")) { run.respondApproval(true) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                Button(L("取消")) { run.respondApproval(false) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.danger.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(AppTheme.Colors.danger.opacity(0.4), lineWidth: 1))
    }
}

// MARK: - 运行页（历史只读）

struct WorkflowRunRecordView: View {
    let record: WorkflowRunRecord

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView { bodyView }
        }
        .background(AppTheme.Colors.messageBackground)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(AppTheme.Colors.secondaryText)
            Text(record.name).font(.headline)
            RunStatusPill(status: nodeStatus(record.status))
            Spacer(minLength: 0)
            Text(Self.time(record.finishedAt)).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        .padding(14)
    }

    private var bodyView: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !record.inputSummary.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("输入")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    Text(record.inputSummary).font(AppTheme.Typography.small).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(AppTheme.Colors.codeBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if !record.steps.isEmpty { stepList }
            if !record.finalOutput.isEmpty {
                OutputCard(text: record.finalOutput, name: record.name, batchID: record.id)
            }
        }
        .padding(14)
    }

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(record.steps.enumerated()), id: \.offset) { index, step in
                StepTimelineRow(status: nodeStatus(step.status), title: step.title, output: step.output,
                                depth: step.depth, isLast: index == record.steps.count - 1, live: false)
            }
        }
    }

    private static func time(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; return f.string(from: date)
    }
}

// MARK: - 输入项控件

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
