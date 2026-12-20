import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 运行视图（只读）：左 = 只读画布（图快照，可下钻子流程），右 = 运行记录（步骤/输出/产物）。
struct WorkflowRunView: View {
    let runID: UUID

    @ObservedObject private var controller = WorkflowCanvasController.shared
    @ObservedObject private var runController = GraphRunController.shared
    @ObservedObject private var runStore = WorkflowRunStore.shared
    @ObservedObject private var appLanguage = AppLanguage.shared
    @Environment(\.openWindow) private var openWindow

    @State private var showLog = true
    /// 画布下钻栈：空=顶层；末位=正在查看其子流程的迭代节点 id
    @State private var scopeStack: [String] = []

    private var active: GraphRunController.ActiveRun? { runController.run(for: runID) }
    private var record: WorkflowRunRecord? { runStore.records.first { $0.id == runID } }
    private var baseGraph: WorkflowGraph? { active?.graph ?? record?.graph }
    private var name: String { active?.name ?? record?.name ?? L("运行") }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if !scopeStack.isEmpty { Divider(); breadcrumb }
            Divider()
            HStack(spacing: 0) {
                WorkflowCanvasView(controller: controller)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay {
                        if baseGraph == nil {
                            Text(L("该运行没有可显示的流程图"))
                                .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                        }
                    }
                if showLog {
                    Divider()
                    if let active {
                        ActiveRunLog(runner: active.runner, graph: active.graph, status: active.status,
                                     onEnterSub: { enterSub($0) }).frame(width: 440)
                    } else if let rec = record {
                        RecordLog(record: rec, onEnterSub: { enterSub($0) }).frame(width: 440)
                    } else {
                        Text(L("运行记录不可用")).font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .frame(width: 440)
                    }
                }
            }
        }
        .background(AppTheme.Colors.messageBackground)
        .task(id: runID) { scopeStack = []; attach(); pushRunScope() }
        .onChange(of: controller.isReady) { ready in if ready { pushRunScope() } }
        .onChange(of: active?.id) { _ in attach(); pushRunScope() }
        .onChange(of: record?.id) { _ in pushRunScope() }
        .onChange(of: appLanguage.resolvedCode) { _ in controller.sendStrings(WorkflowCanvasController.strings()) }
        .onDisappear {
            active?.runner.onNodeStatus = nil
            controller.onNodeSelected = nil
            controller.onNodeEnter = nil
        }
    }

    // MARK: 顶栏 / 面包屑

    private var topBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "play.circle").foregroundStyle(AppTheme.Colors.assistantAccent)
            Text(name).font(.headline).lineLimit(1)
            if let active, active.runner.isRunning {
                ProgressView().controlSize(.small)
            }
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

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            Button { exitToRoot() } label: { Label(name, systemImage: "chevron.left") }.buttonStyle(.borderless)
            ForEach(Array(scopeStack.enumerated()), id: \.offset) { idx, id in
                Text("›").foregroundStyle(AppTheme.Colors.secondaryText)
                Button { exitTo(depth: idx + 1) } label: {
                    Text(baseGraph?.node(id)?.title ?? id).font(AppTheme.Typography.small)
                }.buttonStyle(.borderless).disabled(idx == scopeStack.count - 1)
            }
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(AppTheme.Colors.codeBackground)
    }

    // MARK: 作用域

    private func scopedGraph() -> WorkflowGraph? {
        guard let g = baseGraph else { return nil }
        if scopeStack.isEmpty { return g }
        guard let s = scopeStack.last, let sub = g.subgraphs[s] else { return g }
        return WorkflowGraph(id: g.id, name: g.name, inputs: g.inputs, modelConfigID: g.modelConfigID,
                             workspacePath: g.workspacePath, nodes: sub.nodes, edges: sub.edges, subgraphs: g.subgraphs)
    }

    private func enterSub(_ id: String) {
        guard baseGraph?.subgraphs[id] != nil else { return }
        scopeStack.append(id)
        pushRunScope()
    }
    private func exitToRoot() { scopeStack.removeAll(); pushRunScope() }
    private func exitTo(depth: Int) { while scopeStack.count > depth { scopeStack.removeLast() }; pushRunScope() }

    private func attach() {
        controller.onGraphChanged = nil
        controller.onNodeSelected = { id in if self.baseGraph?.subgraphs[id] != nil { self.enterSub(id) } }
        controller.onNodeEnter = { id in self.enterSub(id) }
        active?.runner.onNodeStatus = { id, st in
            controller.sendStatus(id, st)
            // 节点跟踪：运行中的节点自动居中（可在设置关闭）
            if st == .running, Self.followRunning, controller.isReady {
                controller.focusNode(id)
            }
        }
    }

    private static var followRunning: Bool {
        (UserDefaults.standard.object(forKey: "workflow.followRunning") as? Bool) ?? true
    }

    private func pushRunScope() {
        controller.setReadonly(true)
        controller.sendStrings(WorkflowCanvasController.strings())
        guard controller.isReady else { return }
        if let sg = scopedGraph() {
            controller.sendGraph(sg, readonly: true)
            forwardSnapshot()
        } else {
            controller.clearCanvas()
        }
    }

    /// 推送当前状态快照（活动→runner；历史→记录）
    private func forwardSnapshot() {
        if let r = active?.runner {
            for (id, st) in r.nodeStatus { controller.sendStatus(id, st) }
            for (id, st) in r.subStatus { controller.sendStatus(id, st) }
            return
        }
        guard let sg = scopedGraph(), let rec = record else { return }
        let scope = scopeStack.last
        let rel = rec.steps.filter { $0.parent == scope }
        for (i, s) in rel.enumerated() where i < sg.nodes.count {
            controller.sendStatusRaw(sg.nodes[i].id, s.status == "error" ? "failed" : s.status)
        }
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
}

// MARK: - 活动运行记录（实时，含子流程体嵌套）

private struct ActiveRunLog: View {
    @ObservedObject var runner: GraphRunner
    let graph: WorkflowGraph
    let status: GraphRunController.RunStatus
    let onEnterSub: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if status == .queued {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text(L("排队中…")).font(AppTheme.Typography.small) }
                }
                ForEach(graph.nodes) { node in
                    row(node, status: runner.nodeStatus[node.id] ?? .pending, output: runner.nodeOutputs[node.id], depth: 0)
                    if let sub = graph.subgraphs[node.id], !sub.nodes.isEmpty {
                        ForEach(sub.nodes) { b in
                            row(b, status: runner.subStatus[b.id] ?? .pending, output: nil, depth: 1)
                        }
                        Button { onEnterSub(node.id) } label: { Label(L("画布中查看子流程"), systemImage: "arrow.down.right.and.arrow.up.left") }
                            .buttonStyle(.borderless).font(AppTheme.Typography.small)
                            .padding(.leading, 24)
                    }
                }
                if !runner.finalOutput.isEmpty { block(L("最终输出"), runner.finalOutput) }
                if let err = runner.errorMessage {
                    Text(err).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.danger)
                }
            }
            .padding(12)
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

    private func row(_ node: GraphNode, status: GraphRunStatus, output: String?, depth: Int) -> some View {
        HStack(alignment: .top, spacing: 8) {
            statusIcon(status)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.title.isEmpty ? node.type.displayName : node.title).font(AppTheme.Typography.body)
                    kindBadge(node.type)
                }
                if let output, !output.isEmpty {
                    Text(output).font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText).lineLimit(4).textSelection(.enabled)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(depth) * 16)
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

// MARK: - 历史运行记录（只读，含嵌套）

private struct RecordLog: View {
    let record: WorkflowRunRecord
    let onEnterSub: (String) -> Void

    private struct DisplayStep: Identifiable {
        let id: Int
        let title: String
        let status: String
        let kind: String?
        let output: String?
        let depth: Int
        let enterID: String?
    }

    private var rows: [DisplayStep] {
        var out: [DisplayStep] = []
        var n = 0
        let tops = record.steps.filter { $0.parent == nil }
        if let g = record.graph {
            for (i, node) in g.nodes.enumerated() {
                let enter = (node.iterates && g.subgraphs[node.id] != nil) ? node.id : nil
                if i < tops.count {
                    let s = tops[i]
                    out.append(DisplayStep(id: n, title: s.title, status: s.status, kind: s.kind, output: s.output, depth: 0, enterID: enter)); n += 1
                }
                for b in record.steps where b.parent == node.id {
                    out.append(DisplayStep(id: n, title: b.title, status: b.status, kind: b.kind, output: b.output, depth: 1, enterID: nil)); n += 1
                }
            }
        } else {
            for s in tops {
                out.append(DisplayStep(id: n, title: s.title, status: s.status, kind: s.kind, output: s.output, depth: 0, enterID: nil)); n += 1
            }
        }
        return out
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !record.inputSummary.isEmpty { block(L("输入"), record.inputSummary) }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows) { s in
                        stepRow(s)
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

    private func stepRow(_ s: DisplayStep) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top, spacing: 8) {
                statusIcon(s.status)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(s.title).font(AppTheme.Typography.body)
                        if let k = s.kind.flatMap({ WorkflowNodeType(rawValue: $0) }) { kindBadge(k) }
                    }
                    if let output = s.output, !output.isEmpty {
                        Text(output).font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText).lineLimit(4).textSelection(.enabled)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(s.depth) * 16)
            if let eid = s.enterID {
                Button { onEnterSub(eid) } label: { Label(L("画布中查看子流程"), systemImage: "arrow.down.right.and.arrow.up.left") }
                    .buttonStyle(.borderless).font(AppTheme.Typography.small)
                    .padding(.leading, CGFloat(s.depth) * 16 + 24)
            }
        }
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
