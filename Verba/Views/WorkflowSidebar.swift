import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 工作流分区的选中项
enum WorkflowSelection: Hashable {
    case workflow(String)
    case run(UUID)
}

/// 工作流分区 · 第二栏：顶部全局搜索 + 三个可折叠卡片（内置模板 / 我的工作流 / 运行历史），标题条到顶吸附。
struct WorkflowSidebar: View {
    @Binding var selection: WorkflowSelection?
    let onNew: () -> Void
    let onDuplicate: (WorkflowGraph) -> Void

    @ObservedObject private var store = GraphStore.shared
    @ObservedObject private var runStore = WorkflowRunStore.shared
    @ObservedObject private var runController = GraphRunController.shared

    @State private var search = ""
    @State private var showBuiltin = false
    @State private var showUser = false
    @State private var showHistory = true
    @State private var pendingDeleteWorkflow: WorkflowGraph?
    @State private var pendingDeleteRecord: UUID?
    @State private var confirmClearHistory = false
    @State private var tick = 0

    private static let historyLimit = 20

    var body: some View {
        let _ = tick
        VStack(spacing: 0) {
            header
            Divider()
            searchField
                .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    Section {
                        if showBuiltin { builtinContent }
                    } header: { sectionHeader(L("内置模板"), count: builtinList.count, expanded: $showBuiltin) }

                    Section {
                        if showUser { userContent }
                    } header: { sectionHeader(L("我的工作流"), count: userList.count, expanded: $showUser) }

                    Section {
                        if showHistory { historyContent }
                    } header: { sectionHeader(L("运行历史"),
                                             count: runController.activeRuns.count + historyList.count,
                                             expanded: $showHistory,
                                             onClear: { confirmClearHistory = true }) }
                }
                .padding(.bottom, 12)
            }
            .scrollContentBackground(.hidden)
        }
        .background(AppTheme.Colors.messageBackground.ignoresSafeArea())
        .confirmationDialog(L("删除该工作流？"), isPresented: deleteWorkflowBinding, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) {
                if let g = pendingDeleteWorkflow {
                    store.remove(g.id)
                    if selection == .workflow(g.id) { selection = nil }
                }
                pendingDeleteWorkflow = nil
            }
            Button(L("取消"), role: .cancel) { pendingDeleteWorkflow = nil }
        }
        .confirmationDialog(L("删除这条运行记录？"), isPresented: deleteRecordBinding, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) {
                if let id = pendingDeleteRecord {
                    runStore.delete(id)
                    if selection == .run(id) { selection = nil }
                }
                pendingDeleteRecord = nil
            }
            Button(L("取消"), role: .cancel) { pendingDeleteRecord = nil }
        }
        .confirmationDialog(L("清空全部运行历史？"), isPresented: $confirmClearHistory, titleVisibility: .visible) {
            Button(L("清空"), role: .destructive) {
                runStore.clear()
                selection = nil
            }
            Button(L("取消"), role: .cancel) {}
        }
        .onReceive(runController.objectWillChange) { _ in tick &+= 1 }
        .onReceive(runStore.objectWillChange) { _ in tick &+= 1 }
    }

    private var deleteWorkflowBinding: Binding<Bool> {
        Binding(get: { pendingDeleteWorkflow != nil }, set: { if !$0 { pendingDeleteWorkflow = nil } })
    }
    private var deleteRecordBinding: Binding<Bool> {
        Binding(get: { pendingDeleteRecord != nil }, set: { if !$0 { pendingDeleteRecord = nil } })
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text(L("工作流")).font(.headline)
            Spacer(minLength: 0)
            Button(action: onNew) { Image(systemName: "plus") }.buttonStyle(.plain).help(L("新建"))
            Button(action: importGraph) { Image(systemName: "square.and.arrow.down") }.buttonStyle(.plain).help(L("导入"))
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(AppTheme.Colors.secondaryText)
            TextField(L("搜索"), text: $search).textFieldStyle(.plain).font(AppTheme.Typography.small)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(AppTheme.Colors.codeBackground)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func sectionHeader(_ title: String, count: Int, expanded: Binding<Bool>,
                               onClear: (() -> Void)? = nil) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(AppTheme.AnimatedTokens.quick) { expanded.wrappedValue.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(AppTheme.Colors.secondaryText).frame(width: 12)
                        Text(title).font(AppTheme.Typography.sessionTitle)
                        Spacer(minLength: 0)
                        if count > 0 {
                            Text("\(count)").font(AppTheme.Typography.small)
                                .foregroundStyle(AppTheme.Colors.secondaryText).monospacedDigit()
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if let onClear, count > 0 {
                    Button(action: onClear) { Image(systemName: "trash") }
                        .buttonStyle(.plain).font(.system(size: 11))
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .help(L("清空全部"))
                        .contentShape(Rectangle())
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            Divider()
        }
        .background(AppTheme.Colors.messageBackground)
    }

    private func matches(_ s: String) -> Bool { search.isEmpty || s.localizedCaseInsensitiveContains(search) }
    private func matches(_ g: WorkflowGraph) -> Bool { matches(g.name) || matches(g.description) }

    private var builtinList: [WorkflowGraph] { GraphStore.builtin.filter(matches) }
    private var userList: [WorkflowGraph] { store.userGraphs.filter(matches) }
    private var historyList: [WorkflowRunRecord] {
        runStore.records.filter { matches($0.name) }.prefix(Self.historyLimit).map { $0 }
    }

    // MARK: 内容

    @ViewBuilder
    private var builtinContent: some View {
        if builtinList.isEmpty {
            emptyRow(L("没有匹配的工作流"))
        } else {
            ForEach(builtinList) { g in wfRow(g).padding(.horizontal, 6) }
        }
    }

    @ViewBuilder
    private var userContent: some View {
        if userList.isEmpty {
            emptyRow(search.isEmpty ? L("还没有自定义工作流") : L("没有匹配的工作流"))
        } else {
            ForEach(userList) { g in wfRow(g).padding(.horizontal, 6) }
        }
    }

    @ViewBuilder
    private var historyContent: some View {
        if runController.activeRuns.isEmpty && historyList.isEmpty {
            emptyRow(search.isEmpty ? L("暂无运行记录") : L("没有匹配的记录"))
        }
        if search.isEmpty {
            ForEach(runController.activeRuns) { ar in
                // 行身份区分于历史行，且含状态：避免"活动行→历史行"同 id 被复用导致展示陈旧
                runRowWrapper(ar)
                    .padding(.horizontal, 6)
                    .id("run-active-\(ar.id.uuidString)-\(activeStatusKey(ar.status))")
            }
        }
        ForEach(historyList) { rec in
            historyRow(rec)
                .padding(.horizontal, 6)
                .id("run-done-\(rec.id.uuidString)")
        }
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.horizontal, 14).padding(.vertical, 6)
    }

    // MARK: 行

    private func wfRow(_ g: WorkflowGraph) -> some View {
        rowButton(selected: selection == .workflow(g.id)) { selection = .workflow(g.id) } content: {
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(AppTheme.Colors.assistantAccent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(g.name).font(AppTheme.Typography.body).lineLimit(1)
                    if !g.description.isEmpty {
                        Text(g.description).font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .contextMenu {
            Button(L("复制为自定义")) { onDuplicate(g) }
            Button(L("导出…")) { exportGraph(g) }
            if !g.isBuiltinGraph { Button(L("删除"), role: .destructive) { pendingDeleteWorkflow = g } }
        }
    }

    private func runRowWrapper(_ ar: GraphRunController.ActiveRun) -> some View {
        rowButton(selected: selection == .run(ar.id)) { selection = .run(ar.id) } content: {
            HStack(spacing: 8) {
                activeStatusIcon(ar.status)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ar.name).font(AppTheme.Typography.body).lineLimit(1)
                    Text(activeStatusText(ar.status)).font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                Spacer(minLength: 0)
            }
        }
        .contextMenu { Button(L("停止"), role: .destructive) { runController.cancel(ar.id) } }
    }

    private func historyRow(_ rec: WorkflowRunRecord) -> some View {
        rowButton(selected: selection == .run(rec.id)) { selection = .run(rec.id) } content: {
            HStack(spacing: 8) {
                historyIcon(rec.status)
                VStack(alignment: .leading, spacing: 1) {
                    Text(rec.name).font(AppTheme.Typography.body).lineLimit(1)
                    Text(Self.time(rec.finishedAt)).font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                Spacer(minLength: 0)
            }
        }
        .contextMenu { Button(L("删除"), role: .destructive) { pendingDeleteRecord = rec.id } }
    }

    private func rowButton<Content: View>(selected: Bool, action: @escaping () -> Void,
                                          @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            content()
                .padding(.horizontal, 8).padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(selected ? AppTheme.Colors.selectionFill : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.sidebarRow))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func activeStatusIcon(_ s: GraphRunController.RunStatus) -> some View {
        switch s {
        case .queued: Image(systemName: "clock").foregroundStyle(AppTheme.Colors.secondaryText)
        case .running: ProgressView().controlSize(.small)
        case .needsApproval: Image(systemName: "hand.raised.fill").foregroundStyle(AppTheme.Colors.danger)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.Colors.assistantAccent)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.Colors.danger)
        case .cancelled: Image(systemName: "stop.circle").foregroundStyle(AppTheme.Colors.secondaryText)
        }
    }

    private func activeStatusText(_ s: GraphRunController.RunStatus) -> String {
        switch s {
        case .queued: return L("排队中")
        case .running: return L("运行中")
        case .needsApproval: return L("需要确认")
        case .done: return L("已完成")
        case .failed: return L("失败")
        case .cancelled: return L("已终止")
        }
    }

    private func activeStatusKey(_ s: GraphRunController.RunStatus) -> String {
        switch s {
        case .queued: return "queued"
        case .running: return "running"
        case .needsApproval: return "approval"
        case .done: return "done"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        }
    }

    @ViewBuilder
    private func historyIcon(_ status: String) -> some View {
        switch status {
        case "done": Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.Colors.assistantAccent)
        case "cancelled": Image(systemName: "stop.circle").foregroundStyle(AppTheme.Colors.secondaryText)
        default: Image(systemName: "xmark.circle.fill").foregroundStyle(AppTheme.Colors.danger)
        }
    }

    private static func time(_ date: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"; return f.string(from: date)
    }

    private func exportGraph(_ g: WorkflowGraph) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(g.name).workflow.json"
        if let type = UTType(filenameExtension: "json") { panel.allowedContentTypes = [type] }
        if panel.runModal() == .OK, let url = panel.url {
            let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(g) { try? data.write(to: url) }
        }
    }

    private func importGraph() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url),
           var g = try? JSONDecoder().decode(WorkflowGraph.self, from: data) {
            g.id = UUID().uuidString
            GraphStore.shared.add(g)
        }
    }
}
