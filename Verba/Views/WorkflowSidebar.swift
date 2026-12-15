import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 工作流分区的选中项
enum WorkflowSelection: Hashable {
    case workflow(UUID)
    case run(UUID)
    case history(UUID)
}

/// 工作流分区的列表栏（第二栏）：内置模板 / 我的工作流 / 运行历史 三张可折叠卡片，
/// 标题条到顶自动吸附（原生 sectionHeaders），每区可独立搜索。
struct WorkflowSidebar: View {
    @Binding var selection: WorkflowSelection?
    let onEdit: (Workflow) -> Void
    let onNew: () -> Void
    let onHistory: () -> Void

    @ObservedObject private var store = WorkflowStore.shared
    @ObservedObject private var controller = WorkflowRunController.shared
    @ObservedObject private var runStore = WorkflowRunStore.shared

    @State private var showBuiltin = false
    @State private var showUser = false
    @State private var showHistory = true
    @State private var searchBuiltin = ""
    @State private var searchUser = ""
    @State private var searchHistory = ""
    @State private var pendingDeleteRecord: UUID?
    @State private var pendingStopID: UUID?

    private static let historyLimit = 50

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        Section {
                            if showBuiltin { builtinContent }
                        } header: {
                            sectionHeader(L("内置模板"), count: builtinList.count,
                                          expanded: $showBuiltin, search: $searchBuiltin)
                        }

                        Section {
                            if showUser { userContent }
                        } header: {
                            sectionHeader(L("我的工作流"), count: userList.count,
                                          expanded: $showUser, search: $searchUser)
                        }

                        Section {
                            if showHistory { historyContent }
                        } header: {
                            sectionHeader(L("运行历史"),
                                          count: controller.inFlightRuns.count + historyList.count,
                                          expanded: $showHistory, search: $searchHistory)
                        }
                    }
                    .padding(.bottom, 12)
                }
                .scrollContentBackground(.hidden)
                .onChange(of: controller.highlightRunID) { id in
                    guard let id else { return }
                    showHistory = true
                    withAnimation(AppTheme.AnimatedTokens.standard) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
        .background(AppTheme.Colors.messageBackground.ignoresSafeArea())
        .confirmationDialog(L("删除这条运行记录？"), isPresented: deleteRecordBinding, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) {
                if let id = pendingDeleteRecord { runStore.delete(id) }
                pendingDeleteRecord = nil
            }
            Button(L("取消"), role: .cancel) { pendingDeleteRecord = nil }
        }
        .confirmationDialog(L("终止这次运行？终止后不保留本次运行的产物。"), isPresented: stopBinding, titleVisibility: .visible) {
            Button(L("终止"), role: .destructive) {
                if let id = pendingStopID { controller.cancel(id) }
                pendingStopID = nil
            }
            Button(L("取消"), role: .cancel) { pendingStopID = nil }
        }
    }

    private var deleteRecordBinding: Binding<Bool> {
        Binding(get: { pendingDeleteRecord != nil },
                set: { if !$0 { pendingDeleteRecord = nil } })
    }

    private var stopBinding: Binding<Bool> {
        Binding(get: { pendingStopID != nil },
                set: { if !$0 { pendingStopID = nil } })
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 12) {
            Text(L("工作流")).font(.headline)
            Spacer(minLength: 0)
            Button(action: onNew) { Image(systemName: "plus") }
                .buttonStyle(.plain).help(L("新建"))
            Button(action: importWorkflow) { Image(systemName: "square.and.arrow.down") }
                .buttonStyle(.plain).help(L("导入"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// 可折叠分组标题（含搜索框，展开时显示）；背景不透明以便吸附时不透出。
    private func sectionHeader(_ title: String, count: Int,
                               expanded: Binding<Bool>, search: Binding<String>) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(AppTheme.AnimatedTokens.quick) { expanded.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .frame(width: 12)
                    Text(title).font(AppTheme.Typography.sessionTitle)
                    Spacer(minLength: 0)
                    if count > 0 {
                        Text("\(count)")
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .monospacedDigit()
                    }
                }
                .contentShape(Rectangle())
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
            }
            .buttonStyle(.plain)

            if expanded.wrappedValue {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                    TextField(L("搜索"), text: search)
                        .textFieldStyle(.plain)
                        .font(AppTheme.Typography.small)
                    if !search.wrappedValue.isEmpty {
                        Button {
                            search.wrappedValue = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(AppTheme.Colors.secondaryText)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(AppTheme.Colors.codeBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            }
            Divider()
        }
        .background(AppTheme.Colors.messageBackground)
    }

    // MARK: - 过滤后的列表

    private var userList: [Workflow] {
        let list = store.userWorkflows
        return searchUser.isEmpty ? list : list.filter { matches($0, searchUser) }
    }

    private var builtinList: [Workflow] {
        let list = WorkflowPresets.builtin
        return searchBuiltin.isEmpty ? list : list.filter { matches($0, searchBuiltin) }
    }

    private var historyList: [WorkflowRunRecord] {
        let list = Array(runStore.records.prefix(Self.historyLimit))
            .sorted { $0.finishedAt > $1.finishedAt }
        return searchHistory.isEmpty ? list : list.filter { matches($0.name, searchHistory) }
    }

    private func matches(_ wf: Workflow, _ q: String) -> Bool {
        wf.name.localizedCaseInsensitiveContains(q) || wf.description.localizedCaseInsensitiveContains(q)
    }

    private func matches(_ name: String, _ q: String) -> Bool {
        name.localizedCaseInsensitiveContains(q)
    }

    // MARK: - 各分区内容

    @ViewBuilder
    private var builtinContent: some View {
        if builtinList.isEmpty {
            emptyRow
        } else {
            ForEach(builtinList) { wf in
                wfRow(wf).padding(.horizontal, 6)
            }
        }
    }

    @ViewBuilder
    private var userContent: some View {
        if userList.isEmpty {
            Text(searchUser.isEmpty ? L("还没有自定义工作流") : L("没有匹配的工作流"))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .padding(.horizontal, 14).padding(.vertical, 6)
        } else {
            ForEach(userList) { wf in
                wfRow(wf).padding(.horizontal, 6)
            }
        }
    }

    private var historyContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // 在飞的运行置顶（新→旧）；已结束的在下面的历史记录里
            if searchHistory.isEmpty {
                ForEach(controller.inFlightRuns) { ar in
                    runRowWrapper(ar)
                        .padding(.horizontal, 6)
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                                removal: .opacity))
                }
            }
            if historyList.isEmpty && controller.inFlightRuns.isEmpty {
                Text(searchHistory.isEmpty ? L("暂无运行记录") : L("没有匹配的记录"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .padding(.horizontal, 14).padding(.vertical, 6)
            } else {
                ForEach(historyList) { rec in
                    historyRow(rec).padding(.horizontal, 6)
                }
            }
        }
        .padding(.top, 4)
        .animation(AppTheme.AnimatedTokens.standard, value: controller.inFlightRuns.count)
    }

    private var emptyRow: some View {
        Text(L("没有匹配的工作流"))
            .font(AppTheme.Typography.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.horizontal, 14).padding(.vertical, 6)
    }

    // MARK: - 行

    private func runRowWrapper(_ ar: WorkflowRunController.ActiveRun) -> some View {
        let highlight = controller.highlightRunID == ar.id
        return rowButton(selected: selection == .run(ar.id)) {
            selection = .run(ar.id)
        } content: {
            runRow(ar)
        }
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Radius.sidebarRow)
                .fill(AppTheme.Colors.assistantAccent.opacity(highlight ? 0.18 : 0))
                .allowsHitTesting(false)
        )
        .animation(AppTheme.AnimatedTokens.standard, value: highlight)
        .id(ar.id)
        .contextMenu {
            Button(L("停止"), role: .destructive) { pendingStopID = ar.id }
        }
    }

    private func wfRow(_ wf: Workflow) -> some View {
        rowButton(selected: selection == .workflow(wf.id)) {
            selection = .workflow(wf.id)
        } content: {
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
        }
        .contextMenu {
            Button(L("编辑")) { onEdit(wf) }
            Button(L("复制为自定义")) { _ = store.duplicateAsUser(wf) }
            Button(L("导出…")) { exportWorkflow(wf) }
            if !wf.isBuiltin { Button(L("删除"), role: .destructive) { store.remove(wf.id) } }
        }
    }

    private func historyRow(_ rec: WorkflowRunRecord) -> some View {
        rowButton(selected: selection == .history(rec.id)) {
            selection = .history(rec.id)
        } content: {
            HStack(spacing: 8) {
                historyIcon(rec.status)
                VStack(alignment: .leading, spacing: 1) {
                    Text(rec.name).font(AppTheme.Typography.body).lineLimit(1)
                    Text(Self.historyTime(rec.finishedAt)).font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                Spacer(minLength: 0)
            }
        }
        .contextMenu {
            Button(L("删除"), role: .destructive) { pendingDeleteRecord = rec.id }
        }
    }

    /// 统一的行容器：选中高亮 + hover 背景。
    private func rowButton<Content: View>(selected: Bool,
                                          action: @escaping () -> Void,
                                          @ViewBuilder content: () -> Content) -> some View {
        Button(action: action) {
            content()
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(selected ? AppTheme.Colors.selectionFill : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.sidebarRow))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

    @ViewBuilder
    private func historyIcon(_ status: String) -> some View {
        switch status {
        case "done":
            Image(systemName: "checkmark.circle.fill").font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.assistantAccent).frame(width: 16)
        case "cancelled":
            Image(systemName: "stop.circle").font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText).frame(width: 16)
        default:
            Image(systemName: "xmark.circle.fill").font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.danger).frame(width: 16)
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
            case .cancelled: Image(systemName: "stop.circle").foregroundStyle(AppTheme.Colors.secondaryText)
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
        case .cancelled: return L("已终止")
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
                    WorkflowLaunchView(workflow: wf, preset: preset,
                                       activeRunID: activeRunID(for: wf.id),
                                       onRun: { wf, inputs in onStart(wf, inputs) },
                                       onStop: { onStop($0) })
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

    /// 该工作流当前是否有活动运行（用于启动页顶栏显示"停止"）
    private func activeRunID(for workflowID: UUID) -> UUID? {
        controller.activeRuns.first {
            $0.workflowID == workflowID && ($0.status == .running || $0.status == .queued || $0.status == .needsApproval)
        }?.id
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
