import SwiftUI

struct ConversationSidebar: View {
    @ObservedObject var store: ConversationStore
    @ObservedObject var listVM: ConversationListViewModel
    @ObservedObject var chatVM: ChatViewModel

    @State private var searchText = ""
    @State private var renamingID: UUID?
    @State private var renameText: String = ""
    @State private var hoveredID: UUID?
    @State private var pendingDeleteID: UUID?
    @State private var isDeletingAll = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if store.conversations.isEmpty {
                emptyHint
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(groups, id: \.title) { group in
                            sectionHeader(group.title)
                            ForEach(group.conversations) { conversation in
                                row(conversation)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                }
                deleteAllFooter
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(AppTheme.Colors.messageBackground.ignoresSafeArea())
        .searchable(text: $searchText, placement: .sidebar, prompt: "搜索会话")
        .alert(L("重命名会话"), isPresented: renameAlertBinding) {
            TextField(L("标题"), text: $renameText)
            Button(L("取消"), role: .cancel) { renamingID = nil }
            Button(L("确定")) {
                if let id = renamingID {
                    store.rename(id: id, title: renameText)
                }
                renamingID = nil
            }
        }
        .confirmationDialog(L("删除对话？"), isPresented: deleteConfirmBinding, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) {
                if let id = pendingDeleteID {
                    chatVM.removeGeneration(in: id)
                    store.delete(id: id)
                }
                pendingDeleteID = nil
            }
            Button(L("取消"), role: .cancel) { pendingDeleteID = nil }
        } message: {
            Text(L("此操作无法撤销"))
        }
        .confirmationDialog(L("删除全部会话？"), isPresented: $isDeletingAll, titleVisibility: .visible) {
            Button(L("全部删除"), role: .destructive) {
                store.deleteAll()
            }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(String(format: L("将删除全部 %d 个会话，此操作无法撤销"), store.conversations.count))
        }
    }

    /// 顶部：标题 + 新建对话
    private var header: some View {
        HStack(spacing: 8) {
            Text(L("会话")).font(.headline)
            Spacer(minLength: 0)
            Button {
                listVM.newConversation(kind: .chat)
            } label: {
                Image(systemName: "square.and.pencil")
            }
            .buttonStyle(.plain)
            .help(L("新对话"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    /// 底部：清空全部会话按钮
    private var deleteAllFooter: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                isDeletingAll = true
            } label: {
                HStack(spacing: 6) {
                    Spacer(minLength: 0)
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                    Text(L("删除全部会话"))
                        .font(AppTheme.Typography.small)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .padding(.horizontal, 16)
                .frame(height: AppTheme.Spacing.sidebarRowHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("删除全部会话"))
        }
    }

    // MARK: - 分组

    private var emptyHint: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 26))
                .foregroundStyle(.tertiary)
            Text(L("暂无会话"))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private struct Group {
        let title: String
        let conversations: [Conversation]
    }

    private var filtered: [Conversation] {
        guard !searchText.isEmpty else { return store.conversations }
        return store.conversations.filter {
            $0.title.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var groups: [Group] {
        let calendar = Calendar.current
        let now = Date()
        var today: [Conversation] = []
        var week: [Conversation] = []
        var earlier: [Conversation] = []

        for conversation in filtered {
            if calendar.isDateInToday(conversation.updatedAt) {
                today.append(conversation)
            } else if let days = calendar.dateComponents([.day], from: conversation.updatedAt, to: now).day, days < 7 {
                week.append(conversation)
            } else {
                earlier.append(conversation)
            }
        }

        var result: [Group] = []
        if !today.isEmpty { result.append(Group(title: "今天", conversations: today)) }
        if !week.isEmpty { result.append(Group(title: "本周", conversations: week)) }
        if !earlier.isEmpty { result.append(Group(title: "更早", conversations: earlier)) }
        return result
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(L(title))
            .font(AppTheme.Typography.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 2)
    }

    // MARK: - 会话行

    private func row(_ conversation: Conversation) -> some View {
        let selected = store.selectedID == conversation.id
        let hovered = hoveredID == conversation.id

        return HStack(spacing: 6) {
            Text(conversation.title)
                .font(AppTheme.Typography.sessionTitle)
                .lineLimit(1)
                .foregroundStyle(.primary)

            Spacer(minLength: 0)

            if chatVM.generatingConversationIDs.contains(conversation.id) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.6)
            } else if chatVM.unreadConversationIDs.contains(conversation.id) {
                Circle()
                    .fill(AppTheme.Colors.assistantAccent)
                    .frame(width: 8, height: 8)
                    .help(L("有新消息"))
            }

            Button {
                pendingDeleteID = conversation.id
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .frame(width: 20, height: AppTheme.Spacing.sidebarRowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(hovered ? 1 : 0)
            .allowsHitTesting(hovered)
            .animation(AppTheme.AnimatedTokens.quick, value: hovered)
            .help(L("删除"))
        }
        .padding(.horizontal, 8)
        .frame(height: AppTheme.Spacing.sidebarRowHeight)
        .background(selected ? AppTheme.Colors.selectionFill : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.sidebarRow))
        .contentShape(Rectangle())
        .onTapGesture { store.selectedID = conversation.id }
        .onHover { hovering in hoveredID = hovering ? conversation.id : nil }
        .help(timestampString(conversation.updatedAt))
        .contextMenu {
            Button(L("重命名")) {
                renamingID = conversation.id
                renameText = conversation.title
            }
            Button(L("删除"), role: .destructive) {
                pendingDeleteID = conversation.id
            }
        }
    }

    private func timestampString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private var renameAlertBinding: Binding<Bool> {
        Binding(
            get: { renamingID != nil },
            set: { if !$0 { renamingID = nil } }
        )
    }

    private var deleteConfirmBinding: Binding<Bool> {
        Binding(
            get: { pendingDeleteID != nil },
            set: { if !$0 { pendingDeleteID = nil } }
        )
    }
}
