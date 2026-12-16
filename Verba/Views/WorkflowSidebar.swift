import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 工作流分区的选中项
enum WorkflowSelection: Hashable {
    case workflow(String)
    case run(UUID)
}

/// 工作流分区 · 第二栏：工作流列表（编辑）+「运行」列表（运行中置顶 + 历史）。
struct WorkflowSidebar: View {
    @Binding var selection: WorkflowSelection?
    let onNew: () -> Void
    let onDuplicate: (WorkflowGraph) -> Void
    let onDelete: (WorkflowGraph) -> Void

    @ObservedObject private var store = GraphStore.shared
    @ObservedObject private var runStore = WorkflowRunStore.shared
    @ObservedObject private var runController = GraphRunController.shared

    @State private var search = ""

    private static let historyLimit = 20

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    searchField
                    sectionTitle(L("内置模板"))
                    ForEach(builtinList) { g in row(g) }
                    sectionTitle(L("我的工作流"))
                    if userList.isEmpty {
                        Text(L("还没有自定义工作流")).font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                    } else {
                        ForEach(userList) { g in row(g) }
                    }
                    runSection
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .scrollContentBackground(.hidden)
        }
        .background(AppTheme.Colors.messageBackground.ignoresSafeArea())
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

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(AppTheme.Colors.secondaryText)
            TextField(L("搜索"), text: $search).textFieldStyle(.plain).font(AppTheme.Typography.small)
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(AppTheme.Colors.codeBackground)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .padding(.bottom, 4)
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(AppTheme.Typography.sessionTitle).foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.horizontal, 6).padding(.top, 8).padding(.bottom, 2)
    }

    private func matches(_ g: WorkflowGraph) -> Bool {
        search.isEmpty || g.name.localizedCaseInsensitiveContains(search)
    }
    private var builtinList: [WorkflowGraph] { GraphStore.builtin.filter(matches) }
    private var userList: [WorkflowGraph] { store.userGraphs.filter(matches) }
    private var historyList: [WorkflowRunRecord] {
        runStore.records.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            .prefix(Self.historyLimit).map { $0 }
    }

    // MARK: 行

    private func row(_ g: WorkflowGraph) -> some View {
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
            if !g.isBuiltinGraph { Button(L("删除"), role: .destructive) { onDelete(g) } }
        }
    }

    @ViewBuilder
    private var runSection: some View {
        sectionTitle(L("运行"))
        if runController.activeRuns.isEmpty && historyList.isEmpty {
            Text(L("暂无运行记录")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .padding(.horizontal, 6).padding(.vertical, 3)
        }
        // 运行中/排队 置顶
        ForEach(runController.activeRuns) { ar in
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
        ForEach(historyList) { rec in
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
        }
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
}
