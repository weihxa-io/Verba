import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 运行视图（只读）：左 = 只读画布（图快照），右 = 运行记录（步骤/输出/产物）。
struct WorkflowRunView: View {
    let runID: UUID

    @ObservedObject private var controller = WorkflowCanvasController.shared
    @ObservedObject private var runController = GraphRunController.shared
    @ObservedObject private var runStore = WorkflowRunStore.shared
    @ObservedObject private var appLanguage = AppLanguage.shared
    @Environment(\.openWindow) private var openWindow

    @State private var showLog = true

    private var active: GraphRunController.ActiveRun? { runController.run(for: runID) }
    private var record: WorkflowRunRecord? { runStore.records.first { $0.id == runID } }
    private var name: String { active?.name ?? record?.name ?? L("运行") }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                WorkflowCanvasView(controller: controller)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showLog {
                    Divider()
                    if let active {
                        ActiveRunLog(runner: active.runner, nodes: active.graph.nodes,
                                     status: active.status).frame(width: 440)
                    } else if let rec = record {
                        RecordLog(record: rec).frame(width: 440)
                    } else {
                        Text(L("运行记录不可用")).font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .frame(width: 440)
                    }
                }
            }
        }
        .background(AppTheme.Colors.messageBackground)
        .overlay(alignment: .topLeading) {
            // 始终存在（即使记录折叠）：把节点状态转发给画布 + 跟随居中
            if let active {
                RunStatusForwarder(runner: active.runner, controller: controller)
            }
        }
        .task(id: runID) { pushReadonly() }
        .onChange(of: controller.isReady) { ready in if ready { pushReadonly() } }
        .onChange(of: appLanguage.resolvedCode) { _ in controller.sendStrings(WorkflowCanvasController.strings()) }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "play.circle").foregroundStyle(AppTheme.Colors.assistantAccent)
            Text(name).font(.headline).lineLimit(1)
            if let active {
                statusPill(activeStatus(active.status))
            } else if let rec = record {
                statusPill(recordStatus(rec.status))
            }
            Spacer(minLength: 8)
            Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(finalText, forType: .string) } label: {
                Image(systemName: "doc.on.doc")
            }.buttonStyle(.borderless).help(L("复制最终输出")).disabled(finalText.isEmpty)
            Menu {
                Button(L("文本 (.txt)")) { saveAs("txt") }
                Button(L("Markdown (.md)")) { saveAs("md") }
                Button(L("PDF (.pdf)")) { saveAs("pdf") }
                Button(L("Word (.docx)")) { saveAs("docx") }
                Button(L("Excel (.xlsx)")) { saveAs("xlsx") }
                Button(L("CSV (.csv)")) { saveAs("csv") }
                Button(L("PPT (.pptx)")) { saveAs("pptx") }
            } label: {
                Image(systemName: "square.and.arrow.down")
            }.menuStyle(.borderlessButton).fixedSize().help(L("另存为")).disabled(finalText.isEmpty)
            if let active, active.status == .running || active.status == .queued || active.status == .needsApproval {
                Button { runController.cancel(active.id) } label: { Label(L("停止"), systemImage: "stop.fill") }
                    .buttonStyle(.bordered).tint(AppTheme.Colors.danger)
            }
            Button { showLog.toggle() } label: { Image(systemName: showLog ? "sidebar.right" : "sidebar.left") }
                .buttonStyle(.borderless).help(L("显示/隐藏运行记录"))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private var finalText: String {
        active?.runner.finalOutput ?? record?.finalOutput ?? ""
    }

    private func saveAs(_ ext: String) {
        let text = finalText
        guard !text.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name).\(ext)"
        if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try DocumentTextWriter.write(text, to: url)
                Task { @MainActor in ToolNotice.shared.showSaved(url, batchID: runID) }
            } catch {}
        }
    }

    private func statusPill(_ pill: StatusPill) -> some View {
        HStack(spacing: 4) {
            Circle().fill(pill.color).frame(width: 7, height: 7)
            Text(pill.text).font(AppTheme.Typography.small).foregroundStyle(pill.color)
        }
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(pill.color.opacity(0.12)).clipShape(Capsule())
    }

    private struct StatusPill { let text: String; let color: Color }

    private func activeStatus(_ s: GraphRunController.RunStatus) -> StatusPill {
        switch s {
        case .queued: return StatusPill(text: L("排队中"), color: AppTheme.Colors.secondaryText)
        case .running: return StatusPill(text: L("运行中"), color: AppTheme.Colors.assistantAccent)
        case .needsApproval: return StatusPill(text: L("需要确认"), color: AppTheme.Colors.danger)
        case .done: return StatusPill(text: L("已完成"), color: AppTheme.Colors.assistantAccent)
        case .failed: return StatusPill(text: L("失败"), color: AppTheme.Colors.danger)
        case .cancelled: return StatusPill(text: L("已终止"), color: AppTheme.Colors.secondaryText)
        }
    }

    private func recordStatus(_ s: String) -> StatusPill {
        switch s {
        case "done": return StatusPill(text: L("已完成"), color: AppTheme.Colors.assistantAccent)
        case "cancelled": return StatusPill(text: L("已终止"), color: AppTheme.Colors.secondaryText)
        default: return StatusPill(text: L("失败"), color: AppTheme.Colors.danger)
        }
    }

    private func pushReadonly() {
        controller.onGraphChanged = nil
        controller.onNodeSelected = { _ in }
        controller.sendStrings(WorkflowCanvasController.strings())
        guard controller.isReady else { return }
        if let active {
            controller.sendGraph(active.graph, readonly: true)
        } else if let rec = record {
            if let g = rec.graph { controller.sendGraph(g, readonly: true) }
            // 回放历史状态（steps 与 graph.nodes 顺序一致）
            if let g = rec.graph {
                for (i, s) in rec.steps.enumerated() where i < g.nodes.count {
                    controller.sendStatusRaw(g.nodes[i].id, s.status == "error" ? "failed" : s.status)
                }
            }
        }
    }
}

// MARK: - 活动运行记录（实时）

private struct ActiveRunLog: View {
    @ObservedObject var runner: GraphRunner
    let nodes: [GraphNode]
    let status: GraphRunController.RunStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if status == .queued {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text(L("排队中…")).font(AppTheme.Typography.small) }
                    }
                    stepsList
                    if !runner.finalOutput.isEmpty {
                        block(L("最终输出"), runner.finalOutput)
                    }
                    if let err = runner.errorMessage {
                        Text(err).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.danger)
                    }
                }
                .padding(12)
            }
        }
        .background(AppTheme.Colors.floatingBackground)
        .confirmationDialog(runner.pendingApproval ?? "", isPresented: approvalBinding, titleVisibility: .visible) {
            Button(L("继续")) { runner.respondApproval(true) }
            Button(L("取消"), role: .cancel) { runner.respondApproval(false) }
        }
    }

    private var approvalBinding: Binding<Bool> {
        Binding(get: { runner.pendingApproval != nil }, set: { _ in })
    }

    private var stepsList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(nodes) { node in
                let st = runner.nodeStatus[node.id] ?? .pending
                HStack(alignment: .top, spacing: 8) {
                    statusIcon(st)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(node.title.isEmpty ? node.type.displayName : node.title)
                                .font(AppTheme.Typography.body)
                            kindBadge(node.type)
                        }
                        if let out = runner.nodeOutputs[node.id], !out.isEmpty {
                            Text(out).font(AppTheme.Typography.small)
                                .foregroundStyle(AppTheme.Colors.secondaryText)
                                .lineLimit(4).textSelection(.enabled)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func statusIcon(_ s: GraphRunStatus) -> some View {
        Group {
            switch s {
            case .pending: Image(systemName: "circle").foregroundStyle(AppTheme.Colors.secondaryText)
            case .running: ProgressView().controlSize(.small)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.Colors.assistantAccent)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.Colors.danger)
            case .skipped: Image(systemName: "minus.circle").foregroundStyle(AppTheme.Colors.secondaryText)
            }
        }
        .font(AppTheme.Typography.small).frame(width: 16)
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            Text(text).font(AppTheme.Typography.small).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10).background(AppTheme.Colors.codeBackground).clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - 历史运行记录（只读）

private struct RecordLog: View {
    let record: WorkflowRunRecord

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !record.inputSummary.isEmpty { block(L("输入"), record.inputSummary) }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(record.steps.enumerated()), id: \.offset) { _, s in
                        HStack(alignment: .top, spacing: 8) {
                            statusIcon(s.status)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(s.title).font(AppTheme.Typography.body)
                                    if let k = s.kind.flatMap({ WorkflowNodeType(rawValue: $0) }) { kindBadge(k) }
                                }
                                if let o = s.output, !o.isEmpty {
                                    Text(o).font(AppTheme.Typography.small)
                                        .foregroundStyle(AppTheme.Colors.secondaryText)
                                        .lineLimit(4).textSelection(.enabled)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                if !record.finalOutput.isEmpty { block(L("最终输出"), record.finalOutput) }
                if !record.artifacts.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(String(format: L("产物 · %d"), record.artifacts.count))
                            .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                        ForEach(record.artifacts) { a in
                            HStack(spacing: 8) {
                                Image(systemName: "doc").foregroundStyle(AppTheme.Colors.assistantAccent)
                                Text(a.name).font(AppTheme.Typography.small).lineLimit(1)
                                Spacer()
                                Button(L("打开")) { NSWorkspace.shared.open(a.url) }.buttonStyle(.borderless)
                                Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([a.url]) }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .padding(12)
        }
        .background(AppTheme.Colors.floatingBackground)
    }

    private func statusIcon(_ status: String) -> some View {
        Group {
            switch status {
            case "done": Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.Colors.assistantAccent)
            case "skipped": Image(systemName: "minus.circle").foregroundStyle(AppTheme.Colors.secondaryText)
            default: Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.Colors.danger)
            }
        }
        .font(AppTheme.Typography.small).frame(width: 16)
    }

    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            Text(text).font(AppTheme.Typography.small).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10).background(AppTheme.Colors.codeBackground).clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// 节点类型小徽标
private func kindBadge(_ t: WorkflowNodeType) -> some View {
    Text(t.displayName)
        .font(.system(size: 10))
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .padding(.horizontal, 5).padding(.vertical, 1)
        .background(AppTheme.Colors.codeBackground).clipShape(Capsule())
}

/// 观测活动运行的 runner：把节点状态转发给画布（着色）+ 按设置跟随居中。
/// 独立于记录面板的显隐，始终生效。
private struct RunStatusForwarder: View {
    @ObservedObject var runner: GraphRunner
    let controller: WorkflowCanvasController

    private var followEnabled: Bool {
        UserDefaults.standard.object(forKey: "workflow.followRunning") as? Bool ?? true
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear { forward() }
            .onChange(of: runner.nodeStatus) { _ in forward() }
    }

    private func forward() {
        for (id, st) in runner.nodeStatus { controller.sendStatus(id, st) }
        guard followEnabled else { return }
        if let running = runner.nodeStatus.first(where: { $0.value == .running })?.key {
            controller.focusNode(running)
        }
    }
}
