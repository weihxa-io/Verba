import SwiftUI

/// 工作流分区的选中项
enum WorkflowSelection: Hashable {
    case workflow(UUID)
    case run(UUID)
}

/// 工作流分区：侧栏（运行/我的/内置）+ 详情（启动页 / 运行页）
struct WorkflowStudioView: View {
    @ObservedObject private var store = WorkflowStore.shared
    @ObservedObject private var controller = WorkflowRunController.shared
    @ObservedObject private var nav = AppNavigation.shared

    @State private var selection: WorkflowSelection?
    @State private var editing: Workflow?
    @State private var showNew = false
    @State private var showHistory = false

    var body: some View {
        NavigationSplitView {
            WorkflowSidebar(selection: $selection,
                            onEdit: { editing = $0 },
                            onNew: { showNew = true },
                            onHistory: { showHistory = true })
        } detail: {
            detail
        }
        .sheet(item: $editing) { WorkflowEditorSheet(existing: $0) }
        .sheet(isPresented: $showNew) { WorkflowEditorSheet(existing: nil) }
        .sheet(isPresented: $showHistory) { WorkflowHistoryView() }
        .onAppear(perform: consumePending)
        .onChange(of: nav.pendingWorkflowID) { _ in consumePending() }
        .onChange(of: nav.pendingRunID) { _ in consumePending() }
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .run(let id):
            if let ar = controller.activeRun(for: id) {
                WorkflowActiveRunView(run: ar.run, workflowName: ar.name) { controller.cancel(id) }
            } else {
                placeholder
            }
        case .workflow(let id):
            if let wf = store.workflow(for: id) {
                WorkflowLaunchView(workflow: wf, preset: nav.pendingPresetInput) { wf, inputs in
                    let runID = controller.start(wf, inputs: inputs)
                    selection = .run(runID)
                }
            } else {
                placeholder
            }
        case .none:
            placeholder
        }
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
        .background(AppTheme.Colors.messageBackground)
    }

    private func consumePending() {
        if let runID = nav.pendingRunID {
            selection = .run(runID)
            nav.pendingRunID = nil
        } else if let wfID = nav.pendingWorkflowID {
            selection = .workflow(wfID)
            nav.pendingWorkflowID = nil
        }
    }
}
