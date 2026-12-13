import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 工作流分区的侧栏：运行（含排队/进行/已结束）/ 我的 / 内置
struct WorkflowSidebar: View {
    @Binding var selection: WorkflowSelection?
    let onEdit: (Workflow) -> Void
    let onNew: () -> Void
    let onHistory: () -> Void

    @ObservedObject private var store = WorkflowStore.shared
    @ObservedObject private var controller = WorkflowRunController.shared

    var body: some View {
        List(selection: $selection) {
            if !controller.activeRuns.isEmpty {
                Section(L("运行")) {
                    ForEach(controller.activeRuns) { ar in
                        runRow(ar).tag(WorkflowSelection.run(ar.id))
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
        .navigationTitle(L("工作流"))
        .toolbar {
            ToolbarItem {
                Button(action: onNew) { Label(L("新建"), systemImage: "plus") }
            }
            ToolbarItem {
                Button(action: importWorkflow) { Label(L("导入"), systemImage: "square.and.arrow.down") }
            }
            ToolbarItem {
                Button(action: onHistory) { Label(L("运行历史"), systemImage: "clock.arrow.circlepath") }
            }
        }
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
