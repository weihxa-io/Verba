import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - 共享：状态

private enum NodeStatus {
    case pending, running, done, failed, waiting, skipped, cancelled

    var color: Color {
        switch self {
        case .running: return AppTheme.Colors.assistantAccent
        case .done: return AppTheme.Colors.assistantAccent
        case .failed, .waiting: return AppTheme.Colors.danger
        case .cancelled: return AppTheme.Colors.secondaryText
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
        case .cancelled: Image(systemName: "stop.circle")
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
        case .cancelled: return L("已终止")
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
    case "cancelled": return .cancelled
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
        // 运行中只渲染尾部，约束文本布局成本；完成后渲染全文
        let cap = 6000
        let display = (live && text.count > cap)
            ? String(format: L("… 已省略 %d 字\n"), text.count - cap) + String(text.suffix(cap))
            : text
        let base = Text(display)
            .font(AppTheme.Typography.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .lineLimit(live || expanded ? nil : 3)
            .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 3) {
            if live {
                base
            } else {
                base.textSelection(.enabled)
            }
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
                Task { @MainActor in
                    ToolNotice.shared.showSaved(url, batchID: batchID)
                    ArtifactStore.shared.record(url, runID: batchID, kind: .saved)
                }
            } catch {}
        }
    }
}

// MARK: - 产物卡片

private struct ArtifactCard: View {
    let artifacts: [WorkflowArtifact]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "shippingbox").font(.system(size: AppTheme.Typography.smallSize))
                Text(String(format: L("产物 · %d"), artifacts.count)).font(AppTheme.Typography.small)
                Spacer(minLength: 8)
                Button(L("在访达中显示")) {
                    NSWorkspace.shared.activateFileViewerSelecting(artifacts.map(\.url))
                }
                .buttonStyle(.borderless)
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.assistantAccent)
                .contentShape(Rectangle())
            }
            .foregroundStyle(AppTheme.Colors.secondaryText)

            ForEach(artifacts) { a in
                HStack(spacing: 8) {
                    Image(systemName: Self.icon(a))
                        .font(.system(size: 12))
                        .foregroundStyle(AppTheme.Colors.assistantAccent)
                    Text(a.name)
                        .font(AppTheme.Typography.small)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Button(L("打开")) { NSWorkspace.shared.open(a.url) }
                        .buttonStyle(.borderless)
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.assistantAccent)
                        .contentShape(Rectangle())
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([a.url])
                    } label: {
                        Image(systemName: "magnifyingglass").font(.system(size: 11))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background(AppTheme.Colors.codeBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(12)
        .background(AppTheme.Colors.floatingBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
    }

    private static func icon(_ a: WorkflowArtifact) -> String {
        switch a.kind {
        case .saved: return "square.and.arrow.down"
        case .created: return "doc.badge.plus"
        case .edited: return "square.and.pencil"
        }
    }
}

// MARK: - 启动页

struct WorkflowLaunchView: View {
    let workflow: Workflow
    var preset: [String: String] = [:]
    /// 该工作流当前活动运行 id（存在则顶栏显示"停止"）
    var activeRunID: UUID?
    let onRun: (Workflow, [String: String]) -> Void
    let onStop: (UUID) -> Void

    @State private var inputs: [String: String] = [:]
    @State private var pendingStop = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if workflow.inputs.isEmpty {
                        Text(L("该工作流无需输入，直接点右上角运行即可。"))
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .frame(maxWidth: 720, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .center)
                    } else {
                        inputForm
                            .frame(maxWidth: 720)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    flowTimeline
                }
                .padding(20)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(AppTheme.Colors.messageBackground)
        .onAppear(perform: prime)
        .confirmationDialog(L("终止这次运行？终止后不保留本次运行的产物。"), isPresented: $pendingStop, titleVisibility: .visible) {
            Button(L("终止"), role: .destructive) { if let rid = activeRunID { onStop(rid) } }
            Button(L("取消"), role: .cancel) {}
        }
    }

    // MARK: 顶栏

    private var topBar: some View {
        HStack(spacing: 10) {
            Text(workflow.name).font(.headline)
            tagPill
            Spacer(minLength: 8)
            if activeRunID != nil {
                Button { pendingStop = true } label: {
                    Label(L("停止"), systemImage: "stop.fill")
                }
                .buttonStyle(.bordered)
                .tint(AppTheme.Colors.danger)
            } else {
                Button { onRun(workflow, resolvedInputs) } label: {
                    Label(L("运行"), systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(canRun ? AppTheme.Colors.assistantAccent : AppTheme.Colors.secondaryText)
                .keyboardShortcut(.defaultAction)
                .disabled(!canRun)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var tagPill: some View {
        Text(workflow.isBuiltin ? L("内置") : L("我的工作流"))
            .font(AppTheme.Typography.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(AppTheme.Colors.codeBackground)
            .clipShape(Capsule())
    }

    // MARK: 输入

    private var canRun: Bool {
        workflow.inputs.allSatisfy { input in
            !input.required || !(inputs[input.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private var resolvedInputs: [String: String] {
        var out = inputs
        if let first = workflow.inputs.first { out["input"] = inputs[first.key] ?? "" }
        return out
    }

    private var inputForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(workflow.inputs) { input in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        Text(input.label.isEmpty ? input.key : input.label)
                            .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                        if input.required {
                            Text("*").font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.danger)
                        }
                    }
                    WorkflowInputField(input: input, value: binding(input.key))
                }
            }
        }
        .padding(14)
        .background(AppTheme.Colors.messageBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { inputs[key] ?? "" }, set: { inputs[key] = $0 })
    }

    // MARK: 流程时间线（只读预览）

    private var flowSteps: [(step: WorkflowStep, depth: Int)] {
        var out: [(WorkflowStep, Int)] = []
        func walk(_ parent: UUID?, _ depth: Int) {
            for s in workflow.steps.filter({ $0.parentID == parent }).sorted(by: { $0.branch < $1.branch }) {
                out.append((s, depth))
                walk(s.id, depth + 1)
            }
        }
        walk(nil, 0)
        return out
    }

    private var flowTimeline: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("流程")).font(AppTheme.Typography.sessionTitle)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            let steps = flowSteps
            ForEach(Array(steps.enumerated()), id: \.element.step.id) { index, item in
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 0) {
                        Image(systemName: item.step.kind.symbol)
                            .font(.system(size: 12))
                            .foregroundStyle(AppTheme.Colors.assistantAccent)
                            .frame(width: 20, height: 20)
                            .background(AppTheme.Colors.assistantAccent.opacity(0.12))
                            .clipShape(Circle())
                        if index != steps.count - 1 {
                            Rectangle().fill(AppTheme.Colors.separator)
                                .frame(width: 2).frame(maxHeight: .infinity)
                        }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.step.title.isEmpty ? item.step.kind.displayName : item.step.title)
                            .font(AppTheme.Typography.body)
                        Text(item.step.kind.displayName)
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                    }
                    .padding(.top, 1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, CGFloat(item.depth) * 16)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.messageBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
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

    @ObservedObject private var artifactStore = ArtifactStore.shared
    @State private var pendingStop = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView { bodyView }
            if run.isRunning {
                Divider()
                HStack { Spacer(); Button(L("停止")) { pendingStop = true } }.padding(12)
            }
        }
        .background(AppTheme.Colors.messageBackground)
        .confirmationDialog(L("终止这次运行？终止后不保留本次运行的产物。"), isPresented: $pendingStop, titleVisibility: .visible) {
            Button(L("终止"), role: .destructive) { onStop() }
            Button(L("取消"), role: .cancel) {}
        }
    }

    private var runStatus: NodeStatus {
        if run.wasCancelled { return .cancelled }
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
            let arts = artifactStore.artifacts(for: run.runID)
            if !arts.isEmpty {
                ArtifactCard(artifacts: arts)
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
            if !record.artifacts.isEmpty {
                ArtifactCard(artifacts: record.artifacts)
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
            TextEditor(text: $value)
                .font(AppTheme.Typography.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 84)
                .background(AppTheme.Colors.messageBackground)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
        case .filePath:
            HStack(spacing: 8) { field; pickButton(dir: false) }
        case .dirPath:
            HStack(spacing: 8) { field; pickButton(dir: true) }
        case .select:
            Picker("", selection: $value) { ForEach(input.options, id: \.self) { Text($0).tag($0) } }
                .labelsHidden()
        case .text:
            field
        }
    }

    private var field: some View {
        TextField("", text: $value)
            .textFieldStyle(.plain)
            .font(AppTheme.Typography.body)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(AppTheme.Colors.messageBackground)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
    }

    private func pickButton(dir: Bool) -> some View {
        Button(L("选择…")) { pick(dir: dir) }
            .buttonStyle(.bordered)
    }

    private func pick(dir: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = dir
        panel.canChooseFiles = !dir
        if panel.runModal() == .OK, let url = panel.url { value = url.path }
    }
}
