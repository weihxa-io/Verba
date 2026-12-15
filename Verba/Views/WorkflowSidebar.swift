import SwiftUI

/// 工作流分区 · 第二栏：图列表（内置模板 / 我的工作流）+ 新建。
struct WorkflowSidebar: View {
    @Binding var selection: String?
    let onNew: () -> Void
    let onDuplicate: (WorkflowGraph) -> Void
    let onDelete: (WorkflowGraph) -> Void

    @ObservedObject private var store = GraphStore.shared
    @State private var search = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    searchField
                    section(L("内置模板"), builtinList)
                    section(L("我的工作流"), userList)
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
            Button(action: onNew) { Image(systemName: "plus") }
                .buttonStyle(.plain).help(L("新建"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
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

    private func matches(_ g: WorkflowGraph) -> Bool {
        search.isEmpty || g.name.localizedCaseInsensitiveContains(search)
    }

    private var builtinList: [WorkflowGraph] { GraphStore.builtin.filter(matches) }
    private var userList: [WorkflowGraph] { store.userGraphs.filter(matches) }

    @ViewBuilder
    private func section(_ title: String, _ list: [WorkflowGraph]) -> some View {
        Text(title)
            .font(AppTheme.Typography.sessionTitle)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.horizontal, 6).padding(.top, 8).padding(.bottom, 2)
        if list.isEmpty {
            if title == L("我的工作流") {
                Text(L("还没有自定义工作流")).font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .padding(.horizontal, 6).padding(.vertical, 4)
            }
        } else {
            ForEach(list) { g in row(g) }
        }
    }

    private func row(_ g: WorkflowGraph) -> some View {
        Button {
            selection = g.id
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .foregroundStyle(AppTheme.Colors.assistantAccent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(g.name).font(AppTheme.Typography.body).lineLimit(1)
                    if !g.description.isEmpty {
                        Text(g.description).font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selection == g.id ? AppTheme.Colors.selectionFill : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.sidebarRow))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L("复制为自定义")) { onDuplicate(g) }
            if !g.isBuiltinGraph { Button(L("删除"), role: .destructive) { onDelete(g) } }
        }
    }
}
