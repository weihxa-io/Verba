import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 工作流分区的选中项
enum WorkflowSelection: Hashable {
    case workflow(UUID)
    case run(UUID)
    case history(UUID)
}

/// 工作流分区的列表栏（第二栏）：顶端动作 + 运行/我的/内置
struct WorkflowSidebar: View {
    @Binding var selection: WorkflowSelection?
    let onEdit: (Workflow) -> Void
    let onNew: () -> Void
    let onHistory: () -> Void

    @ObservedObject private var store = WorkflowStore.shared
    @ObservedObject private var controller = WorkflowRunController.shared
    @ObservedObject private var runStore = WorkflowRunStore.shared

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            List(selection: $selection) {
                if !controller.activeRuns.isEmpty {
                    Section(L("运行")) {
                        ForEach(controller.activeRuns) { ar in
                            runRow(ar).tag(WorkflowSelection.run(ar.id))
                        }
                    }
                }
                if !runStore.records.isEmpty {
                    Section(L("最近运行")) {
                        ForEach(Array(runStore.records.prefix(20))) { rec in
                            historyRow(rec).tag(WorkflowSelection.history(rec.id))
                        }
                    }
                }
                Section(L("我的工作流")) {
                    if store.userWorkflows.isEmpty {
                        Text(L("还没有自定义工作流")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    }
                    ForEach(store.userWorkflows) { wf in
                        wfRow(wf).tag(WorkflowSelection.workflow(wf.id))
                    }
                }
                Section(L("内置模板")) {
                    ForEach(WorkflowPresets.builtin) { wf in
                        wfRow(wf).tag(WorkflowSelection.workflow(wf.id))
                    }
                }
            }
            .scrollContentBackground(.hidden)
        }
        .background(AppTheme.Colors.messageBackground.ignoresSafeArea())
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(L("工作流")).font(.headline)
            Spacer(minLength: 0)
            Button(action: onNew) { Image(systemName: "plus") }
                .buttonStyle(.plain).help(L("新建"))
            Button(action: importWorkflow) { Image(systemName: "square.and.arrow.down") }
                .buttonStyle(.plain).help(L("导入"))
            Button(action: onHistory) { Image(systemName: "clock.arrow.circlepath") }
                .buttonStyle(.plain).help(L("运行历史"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func runRow(_ ar: WorkflowRunController.ActiveRun) -> some View {
        HStack(spacing: 8) {
            statusDot(ar.status)
            VStack(alignment: .leading, spacing: 1) {
                Text(ar.name).font(AppTheme.Typography.body).lineLimit(1)
                Text(statusText(ar.status)).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            }
            Spacer(minLength: 0)
        }
    }

    private func wfRow(_ wf: Workflow) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .foregroundStyle(AppTheme.Colors.assistantAccent)
            VStack(alignment: .leading, spacing: 1) {
                Text(wf.name).font(AppTheme.Typography.body).lineLimit(1)
                if !wf.description.isEmpty {
                    Text(wf.description).font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .contextMenu {
            Button(L("编辑")) { onEdit(wf) }
            Button(L("复制为自定义")) { _ = store.duplicateAsUser(wf) }
            Button(L("导出…")) { exportWorkflow(wf) }
            if !wf.isBuiltin { Button(L("删除"), role: .destructive) { store.remove(wf.id) } }
        }
    }

    private func statusDot(_ status: WorkflowRunController.RunStatus) -> some View {
        Group {
            switch status {
            case .queued: Image(systemName: "clock").foregroundStyle(AppTheme.Colors.secondaryText)
            case .running: ProgressView().controlSize(.small)
            case .needsApproval: Image(systemName: "hand.raised.fill").foregroundStyle(AppTheme.Colors.danger)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.Colors.assistantAccent)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.Colors.danger)
            case .cancelled: Image(systemName: "minus.circle").foregroundStyle(.secondary)
            }
        }
        .font(AppTheme.Typography.small)
        .frame(width: 16)
    }

    private func statusText(_ status: WorkflowRunController.RunStatus) -> String {
        switch status {
        case .queued: return L("排队中")
        case .running: return L("运行中")
        case .needsApproval: return L("需要确认")
        case .done: return L("已完成")
        case .failed: return L("失败")
        case .cancelled: return L("已取消")
        }
    }

    private func historyRow(_ rec: WorkflowRunRecord) -> some View {
        HStack(spacing: 8) {
            Image(systemName: rec.status == "done" ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(AppTheme.Typography.small)
                .foregroundStyle(rec.status == "done" ? AppTheme.Colors.assistantAccent : AppTheme.Colors.danger)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(rec.name).font(AppTheme.Typography.body).lineLimit(1)
                Text(Self.historyTime(rec.finishedAt)).font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            Spacer(minLength: 0)
        }
    }

    private static func historyTime(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"; return f.string(from: date)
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

/// 工作流分区的详情栏（第三栏）：启动页 / 运行页
struct WorkflowDetail: View {
    let selection: WorkflowSelection?
    var preset: [String: String] = [:]
    let onStart: (Workflow, [String: String]) -> Void
    let onStop: (UUID) -> Void

    @ObservedObject private var store = WorkflowStore.shared
    @ObservedObject private var controller = WorkflowRunController.shared
    @ObservedObject private var runStore = WorkflowRunStore.shared

    var body: some View {
        Group {
            switch selection {
            case .run(let id):
                if let ar = controller.activeRun(for: id) {
                    WorkflowActiveRunView(run: ar.run, workflowName: ar.name) { onStop(id) }
                } else {
                    placeholder
                }
            case .history(let id):
                if let rec = runStore.records.first(where: { $0.id == id }) {
                    WorkflowRunRecordView(record: rec)
                } else {
                    placeholder
                }
            case .workflow(let id):
                if let wf = store.workflow(for: id) {
                    WorkflowLaunchView(workflow: wf, preset: preset) { wf, inputs in onStart(wf, inputs) }
                } else {
                    placeholder
                }
            case .none:
                placeholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.Colors.messageBackground)
    }

    private var placeholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 28))
                .foregroundStyle(AppTheme.Colors.secondaryText)
            Text(L("选择一个工作流，或查看正在运行的运行")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
