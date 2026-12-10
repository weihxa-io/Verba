import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ChatView: View {
    @EnvironmentObject private var models: ModelsStore
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var appLanguage = AppLanguage.shared

    @StateObject private var store: ConversationStore
    @StateObject private var listVM: ConversationListViewModel
    @StateObject private var chatVM: ChatViewModel
    @StateObject private var imageVM: ImageViewModel
    @ObservedObject private var updater = UpdateChecker.shared

    @MainActor
    init() {
        let store = ConversationStore.shared
        _store = StateObject(wrappedValue: store)
        _listVM = StateObject(wrappedValue: ConversationListViewModel(store: store))
        _chatVM = StateObject(wrappedValue: ChatViewModel(store: store))
        _imageVM = StateObject(wrappedValue: ImageViewModel(store: store))
    }

    var body: some View {
        NavigationSplitView {
            ConversationSidebar(store: store, listVM: listVM, chatVM: chatVM)
        } detail: {
            detailContent
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    listVM.newConversation(kind: .chat)
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .help(L("新对话"))
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openWindow(id: "usage")
                } label: {
                    Image(systemName: "chart.bar.xaxis")
                }
                .help(L("用量统计"))
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openWindow(id: "manager", value: "tools")
                } label: {
                    Image(systemName: "wrench.and.screwdriver")
                }
                .help(L("工具与管理"))
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .help(L("设置"))
            }
        }
        .onChange(of: models.models) { _ in
            // 模型增删后校准会话绑定
            listVM.reconcile()
        }
        .onChange(of: models.providers) { _ in
            // 服务商/Key 变更后失效已缓存的 API Key
            chatVM.clearKeyCache()
        }

        .alert(missingTitle, isPresented: missingBinding) {
            Button(L("去设置")) { openSettings() }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("前往设置添加服务商与模型后即可开始。"))
        }
        .alert(updater.prompt?.title ?? "", isPresented: updateBinding, presenting: updater.prompt) { prompt in
            switch prompt {
            case .available(let release):
                Button(L("前往下载")) { NSWorkspace.shared.open(release.htmlURL) }
                Button(L("跳过此版本"), role: .destructive) { updater.skip(release) }
                Button(L("稍后"), role: .cancel) {}
            case .upToDate, .failed:
                Button(L("好"), role: .cancel) {}
            }
        } message: { prompt in
            Text(prompt.message)
        }
    }

    private var updateBinding: Binding<Bool> {
        Binding(
            get: { updater.prompt != nil },
            set: { if !$0 { updater.prompt = nil } }
        )
    }

    @ViewBuilder
    private var detailContent: some View {
        if models.models.isEmpty {
            noModelsGuide
        } else if let conversation = store.selectedConversation {
            ChatDetail(store: store, listVM: listVM, chatVM: chatVM, imageVM: imageVM,
                       generation: chatVM.generation(for: conversation.id))
                // 按会话重建详情视图：切换会话时一次性重置其内部 UI 状态（如"展开较早消息"），
                // 避免先用旧状态渲染出全量消息（Markdown 全量渲染导致白屏/卡顿）
                .id(conversation.id)
        } else {
            emptyState
        }
    }

    private var missingTitle: String {
        listVM.pendingMissingKind == .image ? L("请先添加图片模型") : L("请先添加对话模型")
    }

    private var missingBinding: Binding<Bool> {
        Binding(
            get: { listVM.pendingMissingKind != nil },
            set: { if !$0 { listVM.pendingMissingKind = nil } }
        )
    }

    private func openSettings() {
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    private var noModelsGuide: some View {
        VStack(spacing: 16) {
            Image(systemName: "rectangle.stack.badge.plus")
                .font(.system(size: 44))
                .foregroundStyle(.tertiary)
            VStack(spacing: 8) {
                Text(L("还没有配置任何模型"))
                    .font(AppTheme.Typography.welcomeTitle)
                Text(L("前往设置添加服务商与模型后即可开始对话"))
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            Button(L("打开设置")) { openSettings() }
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.Colors.messageBackground)
    }

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 64, height: 64)
                .opacity(0.6)
            Text(L("选择或新建一个对话开始聊天"))
                .font(AppTheme.Typography.body)
                .foregroundStyle(AppTheme.Colors.secondaryText)

            Button {
                listVM.newConversation(kind: .chat)
            } label: {
                Label(L("新建对话"), systemImage: "square.and.pencil")
            }
            .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.Colors.messageBackground)
        .navigationTitle("Verba")
    }
}

/// 详情区：消息列表 + 模型切换 + 输入栏
struct ChatDetail: View {
    @ObservedObject var store: ConversationStore
    @ObservedObject var listVM: ConversationListViewModel
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject var imageVM: ImageViewModel
    /// 本会话的输入态与生成态
    @ObservedObject var generation: ConversationGeneration
    /// 工具执行的二次确认
    @ObservedObject private var toolConfirmation = ToolConfirmation.shared
    /// 工具执行的轻提示（如"文件已保存"）
    @ObservedObject private var toolNotice = ToolNotice.shared
    /// 技能仓库（输入栏手动选择技能）
    @ObservedObject private var skillStore = SkillStore.shared
    /// 工作区设置（最近工作区等）
    @ObservedObject private var workspaceStore = WorkspaceStore.shared
    /// 运行会话（底部运行面板）
    @ObservedObject private var runStore = RunSessionStore.shared
    /// 整理进知识库（后台任务）
    @ObservedObject private var ingestStore = KnowledgeIngestStore.shared

    @State private var contentWidth: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0
    @State private var isPinnedToBottom = true
    @State private var isFocused = false
    @State private var hoveredQuestion: String?
    /// 较早消息分组是否已展开（消息轮次过多时默认折叠）
    @State private var isHistoryExpanded = false
    /// 变化即请求滚动容器贴底（首次进入 / 切换会话 /「回到底部」）
    @State private var scrollToBottomTrigger = 0
    /// 是否已离底部足够远（决定「回到底部」按钮是否浮出）
    @State private var isScrolledFromBottom = false
    /// 正在编辑的用户消息（非 nil 打开编辑弹窗）
    @State private var editingUserMessage: Message?
    /// 请求跳转到的消息 id（一次性）
    @State private var scrollTargetID: UUID?
    /// 要查看的运行为（运行详情）
    @State private var traceTarget: TraceTarget?
    /// 是否显示工作区设置浮层
    @State private var showingWorkspaceSettings = false

    private struct TraceTarget: Identifiable {
        let id: UUID
    }

    /// 可见消息数超过该值时折叠较早的部分
    private static let historyFoldThreshold = 10
    /// 折叠后始终保留展示的最近消息数
    private static let historyRecentCount = 8

    var body: some View {
        VStack(spacing: 0) {
            if !generation.todos.isEmpty {
                todoCard
            }
            messageArea
            if let error = errorMessage {
                errorBanner(error)
            }
            modelSwitcherRow
            inputBar
            Text(L("内容由AI生成，仅供参考"))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 8)
        }
        .background(AppTheme.Colors.messageBackground)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if runStore.session != nil {
                RunPanelView()
            }
        }
        .navigationTitle(store.selectedConversation?.title ?? L("新对话"))
        .confirmationDialog(
            L("文件内容较长，选择保留方式"),
            isPresented: truncationBinding,
            titleVisibility: .visible
        ) {
            Button(L("取开头")) { generation.resolveTruncation(.head) }
            Button(L("取末尾")) { generation.resolveTruncation(.tail) }
            Button(L("开头+末尾")) { generation.resolveTruncation(.both) }
            Button(L("取消"), role: .cancel) { generation.cancelTruncation() }
        } message: {
            if let pending = generation.pendingTruncation {
                Text(String(format: L("《%@》共 %d 字，超出上限 20000 字。"), pending.fileName, pending.totalChars))
            }
        }
        .alert(L("提示"), isPresented: attachmentNoticeBinding) {
            Button(L("好"), role: .cancel) { generation.attachmentNotice = nil }
        } message: {
            Text(generation.attachmentNotice ?? "")
        }
        .sheet(isPresented: toolConfirmBinding) {
            if let request = toolConfirmation.pending {
                ToolConfirmSheet(
                    request: request,
                    onDecision: { toolConfirmation.respond($0) },
                    onAllowAllSession: { toolConfirmation.allowAllForSession() }
                )
            }
        }
        .sheet(item: $editingUserMessage) { message in
            UserMessageEditSheet(original: message.content) { newText in
                chatVM.editAndResend(userMessageID: message.id, newText: newText)
                resendFeedback("已编辑并追加到末尾")
            }
        }
        .sheet(item: $traceTarget) { target in
            RunTraceView(runID: target.id)
        }
        .sheet(isPresented: $showingWorkspaceSettings) {
            WorkspaceSettingsSheet(path: conversation?.workspacePath ?? "")
        }
        .onAppear {
            // 新建/空会话默认聚焦输入框
            if messages.isEmpty { isFocused = true }
        }
    }

    private var toolConfirmBinding: Binding<Bool> {
        Binding(
            get: { toolConfirmation.pending != nil },
            set: { if !$0 { toolConfirmation.respond(.deny) } }
        )
    }

    private var truncationBinding: Binding<Bool> {
        Binding(
            get: { generation.pendingTruncation != nil },
            set: { if !$0 { generation.cancelTruncation() } }
        )
    }

    private var attachmentNoticeBinding: Binding<Bool> {
        Binding(
            get: { generation.attachmentNotice != nil },
            set: { if !$0 { generation.attachmentNotice = nil } }
        )
    }

    // MARK: - 会话状态

    private var conversation: Conversation? {
        store.selectedConversation
    }

    private var kind: ConversationKind {
        conversation?.kind ?? .chat
    }

    private var inputText: Binding<String> {
        kind == .image ? $imageVM.inputText : $generation.inputText
    }

    private var isGenerating: Bool {
        kind == .image ? imageVM.isGenerating : generation.isGenerating
    }

    private var errorMessage: String? {
        kind == .image ? imageVM.errorMessage : generation.errorMessage
    }

    private var modelValid: Bool {
        guard let conversation else { return false }
        return listVM.isModelValid(for: conversation)
    }

    private var messages: [Message] {
        store.selectedConversation?.messages ?? []
    }

    /// 实际渲染的消息：过滤掉工具中间态（tool 消息与无正文的调用工具助手消息）。
    /// 生成期间额外保留最后一条助手消息，避免"调用工具但暂无正文"的中间态被隐藏
    /// 导致整行反复挂载/卸载而闪烁。
    private var visibleMessages: [Message] {
        let lastID = messages.last?.id
        return messages.filter { message in
            if MessageRow.shouldRender(message) { return true }
            return isGenerating && message.role == .assistant && message.id == lastID
        }
    }

    /// 气泡最大宽度：消息区宽度的 80%
    private var maxBubbleWidth: CGFloat {
        let available = contentWidth - AppTheme.Spacing.messageAreaPadding * 2
        return max(120, available * AppTheme.Sizes.bubbleMaxWidthRatio)
    }

    // MARK: - 消息区

    private var messageArea: some View {
        ScrollViewReader { proxy in
        ScrollView {
            if messages.isEmpty {
                welcomeState
                    .frame(maxWidth: .infinity, minHeight: viewportHeight)
            } else {
                // 观察者放在非懒的 VStack 里：若放进 LazyVStack，滚远后会被懒加载回收而失去观测。
                // 自动跟随由观察者直接设置 NSScrollView 偏移完成（无 proxy.scrollTo）。
                VStack(spacing: 0) {
                    ScrollObserver(isPinnedToBottom: $isPinnedToBottom,
                                   isScrolledFromBottom: $isScrolledFromBottom,
                                   scrollToBottomTrigger: scrollToBottomTrigger)
                        .frame(width: 0, height: 0)

                    messageStack()
                }
            }
        }
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear { updateViewport(geometry.size) }
                    .onChange(of: geometry.size) { newSize in updateViewport(newSize) }
            }
        )
        .overlay(alignment: .bottomTrailing) {
            if isScrolledFromBottom && !messages.isEmpty {
                backToBottomButton()
            }
        }
        .onAppear {
            isPinnedToBottom = true
            isScrolledFromBottom = false
            scrollToBottomTrigger += 1
        }
        .overlay(alignment: .topTrailing) {
            ZStack {
                if let notice = toolNotice.notice {
                    noticeBanner(notice)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(AppTheme.AnimatedTokens.quick, value: toolNotice.notice)
        }
        .overlay(alignment: .topTrailing) {
            KnowledgeIngestHUD()
                .padding(.top, 6)
                .padding(.trailing, AppTheme.Spacing.messageAreaPadding)
                .animation(AppTheme.AnimatedTokens.quick, value: ingestStore.phase)
        }
        .onChange(of: scrollTargetID) { target in
            guard let target else { return }
            // 跳转是一次性定位：先停止自动跟随，再瞬时滚动（无动画）
            isPinnedToBottom = false
            DispatchQueue.main.async {
                proxy.scrollTo(target, anchor: .top)
            }
            scrollTargetID = nil
        }
        }
    }

    /// 顶部轻提示条：紧凑胶囊，如"已保存 …"，带「打开文件夹」与关闭
    private func noticeBanner(_ notice: ToolNotice.Notice) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: AppTheme.Typography.smallSize))
                .foregroundStyle(AppTheme.Colors.assistantAccent)
            Text(notice.message)
                .font(AppTheme.Typography.small)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 240, alignment: .leading)
            if let folder = notice.folderURL {
                Button(L("打开文件夹")) { NSWorkspace.shared.open(folder) }
                    .buttonStyle(.borderless)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.assistantAccent)
            }
            Button {
                toolNotice.dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        .padding(.horizontal, AppTheme.Spacing.bubbleHorizontal)
        .padding(.vertical, 6)
        .background(AppTheme.Colors.floatingBackground)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
        .shadow(color: AppTheme.Colors.floatingShadow, radius: 5, y: 1)
        .fixedSize()
        .padding(.top, 10)
        .padding(.trailing, AppTheme.Spacing.messageAreaPadding)
    }

    /// 较早消息是否处于折叠状态
    private var isHistoryFolded: Bool {
        visibleMessages.count > Self.historyFoldThreshold && !isHistoryExpanded
    }

    /// 实际渲染的消息：折叠时只保留最近若干条
    private var displayedMessages: [Message] {
        isHistoryFolded ? Array(visibleMessages.suffix(Self.historyRecentCount)) : visibleMessages
    }

    /// 被折叠隐藏的消息条数
    private var hiddenMessageCount: Int {
        visibleMessages.count - displayedMessages.count
    }

    /// 顶部折叠条：点击展开/收起较早消息
    private var historyFoldRow: some View {
        Button {
            withAnimation(AppTheme.AnimatedTokens.quick) {
                isHistoryExpanded.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isHistoryExpanded ? "chevron.up" : "chevron.down")
                Text(isHistoryExpanded ? L("收起较早消息") : String(format: L("已折叠 %d 条较早消息"), hiddenMessageCount))
                Spacer(minLength: 0)
            }
            .font(AppTheme.Typography.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(AppTheme.Colors.separator)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.control))
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
    }

    /// 相邻消息间距：角色切换时额外增加
    private func gap(before index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        let previous = displayedMessages[index - 1].role
        let current = displayedMessages[index].role
        if previous != current {
            return AppTheme.Spacing.messageGap + AppTheme.Spacing.roleSwitchGap
        }
        return AppTheme.Spacing.messageGap
    }

    private func isStreaming(_ message: Message) -> Bool {
        if kind == .image {
            return imageVM.isGenerating && message.id == messages.last?.id
        }
        // 按"哪条消息在流式"判断，天然区分会话，且不随 token 变化
        return generation.generatingMessageID == message.id
    }

    /// 图片重命名/另存默认名：取该助手消息往前最近的用户消息文本前 20 字
    private func prompt(for message: Message, at index: Int) -> String? {
        guard kind == .image, message.role == .assistant else { return nil }
        for i in stride(from: index - 1, through: 0, by: -1) {
            if displayedMessages[i].role == .user {
                let text = displayedMessages[i].content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    return String(text.prefix(20))
                }
            }
        }
        return nil
    }

    // MARK: - 编辑 / 重新回答 / 跳转

    /// 重新回答某条用户消息：原文追加到末尾并生成
    private func retryUserMessage(_ message: Message) {
        chatVM.retry(fromUser: message.id)
        resendFeedback("已重新回答，问题已追加到末尾")
    }

    /// 追加操作后的反馈：贴底 + 轻提示
    private func resendFeedback(_ text: String) {
        isPinnedToBottom = true
        isScrolledFromBottom = false
        ToolNotice.shared.show(message: text)
    }

    /// 跳转到指定消息（一次性）
    private func jumpToMessage(_ id: UUID) {
        scrollTargetID = id
    }

    /// 消息栈：链接映射只算一次（O(n)），行内 O(1) 查，避免 O(n²)
    private func messageStack() -> some View {
        let linkMap = buildLinkMap()
        return LazyVStack(alignment: .leading, spacing: 0) {
            foldRowIfNeeded
            ForEach(Array(displayedMessages.enumerated()), id: \.element.id) { index, message in
                messageRow(message, index: index, linkMap: linkMap)
            }
            statusRowIfNeeded
        }
        .padding(.vertical, AppTheme.Spacing.messageAreaPadding)
    }

    @ViewBuilder
    private var foldRowIfNeeded: some View {
        if visibleMessages.count > Self.historyFoldThreshold {
            historyFoldRow
                .padding(.horizontal, AppTheme.Spacing.messageAreaPadding)
                .padding(.bottom, AppTheme.Spacing.messageGap)
        }
    }

    @ViewBuilder
    private var statusRowIfNeeded: some View {
        if let status = generation.toolStatus {
            toolStatusRow(status)
                .padding(.top, AppTheme.Spacing.messageGap)
                .padding(.horizontal, AppTheme.Spacing.messageAreaPadding)
        }
    }

    private func messageRow(_ message: Message, index: Int, linkMap: [UUID: MessageLink]) -> some View {
        MessageRow(
            message: message,
            isStreaming: isStreaming(message),
            maxBubbleWidth: maxBubbleWidth,
            isImage: kind == .image,
            maxImageHeight: viewportHeight * AppTheme.Sizes.imageMaxHeightRatio,
            imagePrompt: prompt(for: message, at: index),
            onRetryImage: {
                guard let id = conversation?.id else { return }
                imageVM.retry(assistantID: message.id, in: id)
            },
            onDeleteImage: {
                guard let id = conversation?.id else { return }
                imageVM.deleteImage(assistantID: message.id, in: id)
            },
            onEditUser: (kind == .chat && message.role == .user) ? {
                editingUserMessage = message
            } : nil,
            onRetryUser: (kind == .chat && message.role == .user) ? {
                retryUserMessage(message)
            } : nil,
            onJumpTo: { id in jumpToMessage(id) },
            link: linkMap[message.id],
            canShowTrace: message.traceRunID != nil,
            onShowTrace: {
                if let run = message.traceRunID { traceTarget = TraceTarget(id: run) }
            },
            isResponding: isGenerating,
            streamingStore: isStreaming(message) ? generation.streaming : nil,
            elapsedStart: isStreaming(message) ? generation.turnStart : nil,
            isLastMessage: index == displayedMessages.count - 1
        )
        .equatable()
        .padding(.top, gap(before: index))
        .padding(.horizontal, AppTheme.Spacing.messageAreaPadding)
        .id(message.id)
    }

    /// 构建「消息 id → 关联标注」映射（来源 / 被派生），O(n) 计算一次
    private func buildLinkMap() -> [UUID: MessageLink] {
        guard kind == .chat else { return [:] }
        let all = messages
        var map: [UUID: MessageLink] = [:]
        for m in all {
            guard let from = m.derivedFromMessageID, let derivation = m.derivation else { continue }
            var selfLink = map[m.id] ?? MessageLink()
            selfLink.derivedFrom = from
            selfLink.derivedLabel = String(format: L("%@自上方消息"), derivation.displayName)
            map[m.id] = selfLink

            var parentLink = map[from] ?? MessageLink()
            parentLink.derivedChild = m.id
            parentLink.childLabel = String(format: L("已被%@"), derivation.displayName)
            map[from] = parentLink
        }
        return map
    }

    private func updateViewport(_ size: CGSize) {
        contentWidth = size.width
        viewportHeight = size.height
    }

    /// 脱底时浮出的「回到底部」按钮：通知观察者直接滚到底部
    private func backToBottomButton() -> some View {
        Button {
            isPinnedToBottom = true
            isScrolledFromBottom = false
            scrollToBottomTrigger += 1
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.down")
                    .font(.system(size: AppTheme.Sizes.backToBottomIcon, weight: .semibold))
                Text(L("回到底部"))
                    .font(AppTheme.Typography.small)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, AppTheme.Spacing.bubbleHorizontal)
            .padding(.vertical, 6)
            .background(AppTheme.Colors.floatingBackground)
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(AppTheme.Colors.separator, lineWidth: 1)
            )
            .shadow(color: AppTheme.Colors.floatingShadow, radius: 4, y: 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(L("回到底部"))
        .padding(.trailing, AppTheme.Spacing.messageAreaPadding)
        .padding(.bottom, AppTheme.Spacing.bubbleVertical)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }

    // MARK: - 空状态

    private var welcomeState: some View {
        VStack(spacing: 24) {
            VStack(spacing: 12) {
                if kind == .image {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 44))
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                } else {
                    Image("Logo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 72, height: 72)
                }
                Text(kind == .image ? L("描述你想生成的图片") : L("问我任何问题"))
                    .font(AppTheme.Typography.welcomeTitle)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 8) {
                ForEach(sampleItems, id: \.self) { item in
                    Button {
                        inputText.wrappedValue = L(item)
                        isFocused = true
                    } label: {
                        Text(L(item))
                            .font(AppTheme.Typography.body)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(hoveredQuestion == item ? AppTheme.Colors.selectionFill : AppTheme.Colors.separator)
                            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.sidebarRow))
                            .overlay(
                                RoundedRectangle(cornerRadius: AppTheme.Radius.sidebarRow)
                                    .strokeBorder(
                                        hoveredQuestion == item ? AppTheme.Colors.assistantAccent : .clear,
                                        lineWidth: 1
                                    )
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredQuestion = hovering ? item : (hoveredQuestion == item ? nil : hoveredQuestion)
                    }
                }
            }
            .frame(maxWidth: 420)
            .animation(AppTheme.AnimatedTokens.quick, value: hoveredQuestion)
        }
        .padding(AppTheme.Spacing.messageAreaPadding)
    }

    private var sampleItems: [String] {
        kind == .image ? sampleImagePrompts : sampleQuestions
    }

    private var sampleImagePrompts: [String] {
        [
            "赛博朋克风格的城市夜景",
            "一只戴墨镜的柴犬，扁平插画风",
            "水彩风格的山间湖泊，晨雾",
            "极简风格的日出海面，渐变天空"
        ]
    }

    private var sampleQuestions: [String] {
        [
            "用一句话解释什么是量子纠缠",
            "帮我写一封请假邮件",
            "SwiftUI 中 @State 和 @Binding 有什么区别？",
            "给我三个周末放松的建议"
        ]
    }

    // MARK: - 错误提示

    private func errorBanner(_ message: String) -> some View {
        Text(message)
            .font(AppTheme.Typography.body)
            .foregroundStyle(AppTheme.Colors.danger)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AppTheme.Spacing.messageAreaPadding)
            .padding(.bottom, 4)
    }

    // MARK: - 模型切换

    @ViewBuilder
    private var modelSwitcherRow: some View {
        if let conversation {
            HStack(spacing: 8) {
                ModelSwitcher(conversation: conversation, listVM: listVM)
                Spacer(minLength: 0)
                if RAGStore.shared.isEnabled, !conversation.messages.isEmpty {
                    Button {
                        KnowledgeIngestStore.shared.start(conversationID: conversation.id)
                    } label: {
                        Image(systemName: "books.vertical")
                            .font(.system(size: 13))
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isGenerating || ingestStore.isRunning)
                    .help(L("把本会话整理进知识库"))
                }
                AgentPicker(conversation: conversation, listVM: listVM, chatVM: chatVM)
            }
            .padding(.horizontal, AppTheme.Spacing.messageAreaPadding)
            .padding(.bottom, 4)
        }
    }

    /// 智能体当前任务计划（由 todo_write 维护）
    private var todoCard: some View {
        let done = generation.todos.filter { $0.status == .completed }.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "checklist")
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.assistantAccent)
                Text(L("任务计划"))
                    .font(AppTheme.Typography.small)
                Text("\(done)/\(generation.todos.count)")
                    .font(AppTheme.Typography.small)
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer(minLength: 0)
                Button {
                    chatVM.clearTodos(in: conversation?.id ?? UUID())
                } label: {
                    Image(systemName: "xmark")
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("清除计划"))
            }
            ForEach(generation.todos) { todo in
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: todo.status.systemImage)
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(todo.status == .completed ? AppTheme.Colors.secondaryText : AppTheme.Colors.assistantAccent)
                    Text(todo.content)
                        .font(AppTheme.Typography.body)
                        .strikethrough(todo.status == .completed)
                        .foregroundStyle(todo.status == .completed ? AppTheme.Colors.secondaryText : Color.primary)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, AppTheme.Spacing.messageAreaPadding)
        .padding(.vertical, 10)
        .background(AppTheme.Colors.sidebarBackground)
        .overlay(alignment: .bottom) { Divider() }
    }

    // MARK: - 工具状态

    /// 工具进行中的临时行：渲染在消息区底部（助手回复将出现的位置），
    /// 结束后消失。样式对齐助手消息（左侧强调竖线），带加载指示。
    private func toolStatusRow(_ status: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(AppTheme.Colors.assistantAccent)
                .frame(width: 2)

            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
                Text(status)
                    .font(AppTheme.Typography.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - 输入栏

    private var inputBar: some View {
        InputBar(
            text: inputText,
            isFocused: $isFocused,
            isGenerating: isGenerating,
            canSend: canSend,
            sendHelp: modelValid ? L("发送") : L("请选择一个可用模型"),
            placeholder: kind == .image
                ? L("描述你想生成的图片")
                : L("输入消息，Enter 发送，Shift+Enter 换行"),
            showSearchToggle: kind == .chat,
            showFileButton: kind == .chat,
            isSearchEnabled: chatVM.searchEnabled,
            showKnowledgeToggle: kind == .chat && RAGStore.shared.isEnabled,
            isKnowledgeEnabled: conversation?.knowledgeEnabled ?? false,
            showSkillButton: kind == .chat && skillStore.isEnabled && !skillStore.enabledSkills.isEmpty,
            selectedSkillID: generation.forcedSkillID,
            workspaceName: kind == .chat ? conversation?.workspacePath.map { WorkspacePath.displayName($0) } : nil,
            isProcessingAttachment: generation.isProcessingAttachment,
            onToggleSearch: { chatVM.toggleSearchEnabled() },
            onToggleKnowledge: toggleKnowledge,
            onPickWorkspace: pickWorkspace,
            onClearWorkspace: clearWorkspace,
            onWorkspaceSettings: { showingWorkspaceSettings = true },
            onSelectSkill: { generation.forcedSkillID = $0 },
            onPickFile: pickFile,
            onPasteImage: kind == .chat ? { generation.ingestImage($0) } : nil,
            onPasteFile: kind == .chat ? { generation.ingestFile($0) } : nil,
            onSubmit: send,
            onCancel: { chatVM.cancelGeneration(in: conversation?.id ?? UUID()) }
        )
    }

    /// 打开面板选择文本文件
    private func pickFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            generation.ingestFile(url)
        }
    }

    /// 选择/更换当前会话的工作区文件夹
    private func pickWorkspace() {
        guard let id = conversation?.id else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = L("选择")
        panel.message = L("选择要作为工作区的文件夹")
        if panel.runModal() == .OK, let url = panel.url {
            let path = url.standardizedFileURL.path
            store.setWorkspace(id: id, path: path)
            workspaceStore.remember(path)
        }
    }

    /// 清除当前会话的工作区绑定
    private func clearWorkspace() {
        guard let id = conversation?.id else { return }
        store.setWorkspace(id: id, path: nil)
    }

    /// 切换当前会话的知识库自动检索
    private func toggleKnowledge() {
        guard let id = conversation?.id else { return }
        store.setKnowledgeEnabled(id: id, !(conversation?.knowledgeEnabled ?? false))
    }

    private var canSend: Bool {
        !inputText.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && modelValid
    }

    private func send() {
        // 恢复跟随：新消息追加后由"内容增长自动贴底"在布局完成后滚到底，
        // 不再强制触发一次可能越界的滚动（避免弹性/越界露白）
        isPinnedToBottom = true
        isScrolledFromBottom = false
        if kind == .image {
            imageVM.send()
        } else {
            chatVM.send()
        }
    }
}

// MARK: - 模型切换控件

private struct ModelSwitcher: View {
    let conversation: Conversation
    @ObservedObject var listVM: ConversationListViewModel

    @State private var hovered = false

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(available) { model in
                    Button {
                        listVM.switchModel(model.id, in: conversation.id)
                    } label: {
                        Text("\(model.displayName) · \(providerName(model))")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    if conversation.kind == .image {
                        Image(systemName: "moon.stars")
                            .font(.system(size: 10))
                    }
                    Text(label)
                        .font(AppTheme.Typography.small)
                }
                .foregroundStyle(isValid ? Color.primary : AppTheme.Colors.danger)
                .padding(.horizontal, 8)
                .frame(height: AppTheme.Sizes.modelSwitcherHeight)
                .background(hovered ? AppTheme.Colors.hoverColor : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.control))
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { hovered = $0 }
            .help(L("切换模型"))

            Spacer(minLength: 0)
        }
    }

    private var available: [ModelConfig] {
        listVM.models.models(for: conversation.kind == .image ? .image : .chat)
    }

    private var currentModel: ModelConfig? {
        listVM.model(for: conversation)
    }

    private var isValid: Bool {
        listVM.isModelValid(for: conversation)
    }

    private var label: String {
        guard isValid else { return L("⚠️ 模型已失效") }
        let name = currentModel?.displayName ?? ""
        guard let provider = currentProviderName, !provider.isEmpty else { return name }
        return "\(name) · \(provider)"
    }

    private var currentProviderName: String? {
        guard let model = currentModel else { return nil }
        return listVM.provider(for: model)?.name
    }

    private func providerName(_ model: ModelConfig) -> String {
        listVM.provider(for: model)?.name ?? ""
    }
}

// MARK: - 智能体切换控件

private struct AgentPicker: View {
    let conversation: Conversation
    @ObservedObject var listVM: ConversationListViewModel
    @ObservedObject var chatVM: ChatViewModel
    @ObservedObject private var store = AgentStore.shared
    @Environment(\.openWindow) private var openWindow

    @State private var hovered = false

    private var current: AgentConfig? {
        conversation.agentID.flatMap { store.agent(for: $0) }
    }

    var body: some View {
        Menu {
            Button {
                select(nil)
            } label: {
                Label(L("无（普通对话）"), systemImage: current == nil ? "checkmark" : "circle")
            }
            Divider()
            ForEach(store.allAgents) { agent in
                Button {
                    select(agent.id)
                } label: {
                    Label(agent.name, systemImage: agent.id == conversation.agentID ? "checkmark" : agent.symbol)
                }
            }
            Divider()
            Button {
                openWindow(id: "manager", value: "agents")
            } label: {
                Label(L("管理智能体…"), systemImage: "gearshape")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: current?.symbol ?? "person.crop.circle")
                    .font(.system(size: 10))
                Text(L(current?.name ?? "普通对话"))
                    .font(AppTheme.Typography.small)
                    .lineLimit(1)
            }
            .foregroundStyle(current != nil ? AppTheme.Colors.userBubble : AppTheme.Colors.secondaryText)
            .padding(.horizontal, 8)
            .frame(height: AppTheme.Sizes.modelSwitcherHeight)
            .background(hovered ? AppTheme.Colors.hoverColor : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.control))
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovered = $0 }
        .help(current == nil ? L("选择一个智能体（可选）") : String(format: L("当前智能体：%@"), current!.name))
    }

    private func select(_ id: UUID?) {
        let modelID = chatVM.applyAgent(id, in: conversation.id)
        if let modelID {
            listVM.switchModel(modelID, in: conversation.id)
        }
    }
}

// MARK: - 输入栏

private struct InputBar: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    let isGenerating: Bool
    let canSend: Bool
    let sendHelp: String
    let placeholder: String
    let showSearchToggle: Bool
    let showFileButton: Bool
    let isSearchEnabled: Bool
    let showKnowledgeToggle: Bool
    let isKnowledgeEnabled: Bool
    let showSkillButton: Bool
    let selectedSkillID: String?
    /// 当前会话工作区显示名；nil = 未选择
    let workspaceName: String?
    let isProcessingAttachment: Bool
    let onToggleSearch: () -> Void
    let onToggleKnowledge: () -> Void
    let onPickWorkspace: () -> Void
    let onClearWorkspace: () -> Void
    let onWorkspaceSettings: () -> Void
    let onSelectSkill: (String?) -> Void
    let onPickFile: () -> Void
    let onPasteImage: ((Data) -> Void)?
    let onPasteFile: ((URL) -> Void)?
    let onSubmit: () -> Void
    let onCancel: () -> Void

    @ObservedObject private var skillStore = SkillStore.shared

    /// 输入法组合中（marked text 未上屏）；此时隐藏占位符避免与组合文字重叠
    @State private var isComposing = false

    /// 文本区高度（用户拖拽调整后持久化），0 表示尚未设置
    @AppStorage("input.textHeight") private var storedTextHeight: Double = 0
    /// 拖拽过程中的临时高度（避免每帧写 UserDefaults 造成卡死）
    @State private var draggingHeight: CGFloat?

    private static let textMin = AppTheme.Sizes.inputTextMinHeight
    private static let textMax = AppTheme.Sizes.inputTextMaxHeight

    /// 文本区实际高度，限制在 [最小, 最大]
    private var textAreaHeight: CGFloat {
        if let draggingHeight { return draggingHeight }
        let base = storedTextHeight == 0 ? Self.textMin : CGFloat(storedTextHeight)
        return min(max(base, Self.textMin), Self.textMax)
    }

    var body: some View {
        VStack(spacing: 0) {
            if isProcessingAttachment {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                    Text(L("正在处理附件…"))
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, AppTheme.Spacing.inputBarPadding)
                .transition(.opacity)
            }

            inputField
                .padding(AppTheme.Spacing.inputBarPadding)
                .animation(AppTheme.AnimatedTokens.quick, value: isGenerating)
                .animation(AppTheme.AnimatedTokens.quick, value: canSend)
        }
        .animation(AppTheme.AnimatedTokens.quick, value: isProcessingAttachment)
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
            handleDrop(providers)
        }
    }

    /// 输入框上边缘的拖拽区：交给原生 AppKit 处理（避免与内嵌 NSTextView 的手势冲突）
    private var topEdgeDragArea: some View {
        InputResizeHandle(
            onDrag: { delta in
                let current = draggingHeight ?? textAreaHeight
                draggingHeight = min(max(current + delta, Self.textMin), Self.textMax)
            },
            onEnd: {
                if let draggingHeight { storedTextHeight = Double(draggingHeight) }
                draggingHeight = nil
            }
        )
        .frame(height: AppTheme.Sizes.inputResizeHandleHeight)
        .frame(maxWidth: .infinity)
    }

    private var skillMenu: some View {
        Menu {
            Button(L("不使用技能")) { onSelectSkill(nil) }
            Divider()
            ForEach(skillStore.enabledSkills) { skill in
                Button(skill.name) { onSelectSkill(skill.id) }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 15))
                if let name = selectedSkillName {
                    Text(name)
                        .font(AppTheme.Typography.small)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(selectedSkillID != nil ? AppTheme.Colors.userBubble : AppTheme.Colors.secondaryText)
            .opacity(selectedSkillID != nil ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(selectedSkillName.map { String(format: L("已选技能：%@，点击更换"), $0) } ?? L("选择一个技能用于本条消息"))
    }

    private var selectedSkillName: String? {
        guard let id = selectedSkillID else { return nil }
        return skillStore.skill(id: id)?.name
    }

    private var searchToggle: some View {
        Button {
            onToggleSearch()
        } label: {
            Image(systemName: "globe")
                .font(.system(size: 15))
                .foregroundStyle(isSearchEnabled ? AppTheme.Colors.userBubble : AppTheme.Colors.secondaryText)
                .opacity(isSearchEnabled ? 1 : 0.55)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isSearchEnabled ? L("已开启联网搜索，点击关闭") : L("开启联网搜索"))
    }

    /// 本地知识库开关：点亮=每条消息自动检索；熄灭=由模型按需调用工具
    private var knowledgeToggle: some View {
        Button {
            onToggleKnowledge()
        } label: {
            Image(systemName: "books.vertical")
                .font(.system(size: 15))
                .foregroundStyle(isKnowledgeEnabled ? AppTheme.Colors.userBubble : AppTheme.Colors.secondaryText)
                .opacity(isKnowledgeEnabled ? 1 : 0.55)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isKnowledgeEnabled ? L("本会话已开启知识库自动检索，点击关闭") : L("对本次会话开启知识库自动检索"))
    }

    private var fileButton: some View {
        Button {
            onPickFile()
        } label: {
            Image(systemName: "paperclip")
                .font(.system(size: 15))
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("选择文本文件"))
    }

    /// 工作区芯片：显示当前会话绑定的文件夹，点击可选择/更换/清除
    private var workspaceChip: some View {
        Menu {
            Button(L("选择工作区…")) { onPickWorkspace() }
            if workspaceName != nil {
                Divider()
                Button(L("工作区设置…")) { onWorkspaceSettings() }
                Button(L("更换工作区…")) { onPickWorkspace() }
                Button(L("清除工作区")) { onClearWorkspace() }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "folder")
                    .font(.system(size: 15))
                if let workspaceName {
                    Text(workspaceName)
                        .font(AppTheme.Typography.small)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(workspaceName != nil ? AppTheme.Colors.userBubble : AppTheme.Colors.secondaryText)
            .opacity(workspaceName != nil ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(workspaceName.map { String(format: L("工作区：%@，点击管理"), $0) } ?? L("选择工作区（文件夹）"))
    }

    private var inputField: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                IMETextView(text: $text,
                            isFocused: $isFocused,
                            isComposing: $isComposing,
                            onSubmit: onSubmit,
                            isProcessing: isProcessingAttachment,
                            onPasteImage: onPasteImage,
                            onPasteFile: onPasteFile)
                    .frame(height: textAreaHeight)

                if text.isEmpty && !isComposing {
                    Text(placeholder)
                        .font(AppTheme.Typography.body)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .padding(.leading, 5)
                        .padding(.top, 6)
                        .allowsHitTesting(false)
                }
            }

            HStack(spacing: 16) {
                if showSkillButton {
                    skillMenu
                }
                if showSearchToggle {
                    searchToggle
                }
                if showKnowledgeToggle {
                    knowledgeToggle
                }
                if showFileButton {
                    fileButton
                }
                workspaceChip
                Spacer(minLength: 0)
                sendButton
            }
        }
        .padding(AppTheme.Spacing.inputPadding)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.Radius.input)
                .strokeBorder(
                    isFocused ? AppTheme.Colors.inputFocus : AppTheme.Colors.separator,
                    lineWidth: 1
                )
        )
        .overlay(alignment: .top) { topEdgeDragArea }
        .animation(AppTheme.AnimatedTokens.quick, value: isFocused)
    }

    /// 拖拽分流：文件优先，其次图片（仅对话会话启用；处理中忽略）
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard showFileButton, !isProcessingAttachment, let provider = providers.first else { return false }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier), let onPasteFile {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let value = item as? URL {
                    url = value
                } else {
                    url = nil
                }
                if let url {
                    DispatchQueue.main.async { onPasteFile(url) }
                }
            }
            return true
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier), let onPasteImage {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                if let data {
                    DispatchQueue.main.async { onPasteImage(data) }
                }
            }
            return true
        }
        return false
    }

    @ViewBuilder
    private var sendButton: some View {
        if isGenerating {
            Button {
                onCancel()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: AppTheme.Sizes.sendButton, height: AppTheme.Sizes.sendButton)
                    .background(AppTheme.Colors.danger)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help(L("停止生成"))
        } else {
            Button {
                onSubmit()
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: AppTheme.Sizes.sendButton, height: AppTheme.Sizes.sendButton)
                    .background(AppTheme.Colors.userBubble)
                    .clipShape(Circle())
                    .opacity(canSend ? 1 : 0.3)
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .help(sendHelp)
        }
    }
}

/// 输入框上边缘的拖拽手柄：原生 AppKit 处理鼠标事件，避免与内嵌 NSTextView 手势冲突。
private struct InputResizeHandle: NSViewRepresentable {
    /// 拖动回调，参数为本次的垂直位移（向上为正）
    let onDrag: (CGFloat) -> Void
    let onEnd: () -> Void

    func makeNSView(context: Context) -> HandleView {
        let view = HandleView()
        view.onDrag = onDrag
        view.onEnd = onEnd
        return view
    }

    func updateNSView(_ nsView: HandleView, context: Context) {
        nsView.onDrag = onDrag
        nsView.onEnd = onEnd
    }

    final class HandleView: NSView {
        var onDrag: ((CGFloat) -> Void)?
        var onEnd: (() -> Void)?
        private var lastY: CGFloat = 0

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeUpDown)
        }

        override func mouseDown(with event: NSEvent) {
            lastY = event.locationInWindow.y
        }

        override func mouseDragged(with event: NSEvent) {
            let y = event.locationInWindow.y
            let delta = y - lastY
            lastY = y
            // 异步派发，避免在 AppKit 鼠标跟踪循环内触发 SwiftUI 重排导致卡死
            DispatchQueue.main.async { [weak self] in
                self?.onDrag?(delta)
            }
        }

        override func mouseUp(with event: NSEvent) {
            DispatchQueue.main.async { [weak self] in
                self?.onEnd?()
            }
        }
    }
}

/// 基于 NSTextView 的输入框：Enter 发送、Shift+Enter 换行，并对中文输入法做基础规避
struct IMETextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    @Binding var isComposing: Bool
    var onSubmit: () -> Void
    /// 附件处理中（如 OCR）；为 true 时禁止输入
    var isProcessing: Bool = false
    /// 粘贴到图片时的回调（传位图数据）
    var onPasteImage: ((Data) -> Void)? = nil
    /// 粘贴到文件时的回调（传文件 URL）
    var onPasteFile: ((URL) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = IMEComposingTextView()
        textView.delegate = context.coordinator
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        // 输入法组合态变化时回传，驱动占位符显隐
        textView.onComposingChanged = { [weak coordinator = context.coordinator] composing in
            guard let coordinator else { return }
            if coordinator.parent.isComposing != composing {
                coordinator.parent.isComposing = composing
            }
        }
        // 粘贴分流：文件优先，其次图片，均未命中则走原生粘贴
        textView.onPaste = { [weak coordinator = context.coordinator] pasteboard in
            coordinator?.handlePaste(pasteboard) ?? false
        }

        // 兜底：用本地按键监听捕获 ⌘V，避免依赖菜单/响应链导致的拦截失效
        context.coordinator.textView = textView
        context.coordinator.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak coordinator = context.coordinator] event in
            coordinator?.handleKeyDown(event) ?? event
        }

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = textView

        textView.isRichText = false
        textView.font = .systemFont(ofSize: AppTheme.Typography.baseSize)
        textView.drawsBackground = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 4, height: 6)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        // 附件处理中禁止输入
        textView.isEditable = !isProcessing
        // 需要聚焦时把输入框设为第一响应者（未进窗口时由 viewDidMoveToWindow 补）
        (textView as? IMEComposingTextView)?.wantsFocus = isFocused
        if isFocused, let window = textView.window, window.firstResponder !== textView {
            DispatchQueue.main.async { [weak textView] in
                guard let textView, let window = textView.window, window.firstResponder !== textView else { return }
                window.makeFirstResponder(textView)
            }
        }
        // 输入法组合中绝不改写文本，否则会抹掉未上屏的组合字符（首字母丢失）
        if textView.hasMarkedText() { return }
        if textView.string != text {
            textView.string = text
        }
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        if let monitor = coordinator.keyMonitor {
            NSEvent.removeMonitor(monitor)
        }
        coordinator.keyMonitor = nil
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: IMETextView
        weak var textView: IMEComposingTextView?
        var keyMonitor: Any?

        init(_ parent: IMETextView) {
            self.parent = parent
        }

        /// 本地按键兜底：仅在本输入框获得焦点时拦截 ⌘V
        func handleKeyDown(_ event: NSEvent) -> NSEvent? {
            guard event.modifierFlags.contains(.command),
                  event.charactersIgnoringModifiers?.lowercased() == "v",
                  let textView,
                  event.window?.firstResponder === textView else {
                return event
            }
            if handlePaste(NSPasteboard.general) { return nil }
            return event
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            // 以实际组合态为准同步，确保提交上屏或删空后能复位（占位符恢复显示）
            let composing = textView.hasMarkedText()
            if parent.isComposing != composing {
                parent.isComposing = composing
            }
        }

        func textDidBeginEditing(_ notification: Notification) {
            parent.isFocused = true
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.isFocused = false
            if parent.isComposing { parent.isComposing = false }
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                // 输入法组合中，回车用于选词，不触发发送
                if textView.hasMarkedText() {
                    return false
                }
                // Shift+Enter 换行
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                    return true
                }
                parent.onSubmit()
                return true
            }
            return false
        }

        /// 粘贴分流：文件优先，其次图片；命中则回调并返回 true，否则交还原生粘贴
        func handlePaste(_ pasteboard: NSPasteboard) -> Bool {
            // 处理中忽略再次粘贴
            if parent.isProcessing { return true }
            // 1) 文件（含从 Finder 复制的图片文件，交由上层按类型分流）
            let options: [NSPasteboard.ReadingOptionKey: Any] = [
                .urlReadingFileURLsOnly: true
            ]
            if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
               let first = urls.first {
                guard let onFile = parent.onPasteFile else { return false }
                onFile(first)
                return true
            }
            // 2) 图片（截图/复制的图片）：按常见图片类型读取位图数据
            if let onImage = parent.onPasteImage, let data = Self.imageData(from: pasteboard) {
                onImage(data)
                return true
            }
            return false
        }

        /// 从剪贴板读取位图数据，兼容截图等常见（含 Apple 私有）图片类型
        private static func imageData(from pasteboard: NSPasteboard) -> Data? {
            // 常见公共类型
            if let data = pasteboard.data(forType: .tiff) { return data }
            if let data = pasteboard.data(forType: .png) { return data }
            // 逐一尝试所有类型名含图片标识的项（覆盖 Apple 私有 pasteboard 类型）
            for type in pasteboard.types ?? [] {
                let name = type.rawValue.lowercased()
                guard name.contains("tiff") || name.contains("png")
                    || name.contains("jpeg") || name.contains("jpg")
                    || name.contains("image") || name.contains("gif") else { continue }
                if let data = pasteboard.data(forType: type) { return data }
            }
            // 回退：交给 NSImage 解析
            if let image = NSImage(pasteboard: pasteboard), let data = image.tiffRepresentation {
                return data
            }
            return nil
        }
    }
}

/// 感知输入法组合（marked text）状态的 NSTextView：组合开始/结束时回调，并支持粘贴分流
final class IMEComposingTextView: NSTextView {
    var onComposingChanged: ((Bool) -> Void)?
    /// 粘贴回调；返回 true 表示已处理，交还原生粘贴则返回 false
    var onPaste: ((NSPasteboard) -> Bool)?
    /// 是否需要自动聚焦（视图进入窗口时补一次）
    var wantsFocus = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard wantsFocus, let window, window.firstResponder !== self else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, window.firstResponder !== self else { return }
            window.makeFirstResponder(self)
        }
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onComposingChanged?(hasMarkedText())
    }

    override func unmarkText() {
        super.unmarkText()
        onComposingChanged?(false)
    }

    override func paste(_ sender: Any?) {
        if let onPaste, onPaste(NSPasteboard.general) { return }
        super.paste(sender)
    }
}

// MARK: - 工具审批确认（含 diff 预览）

private struct ToolConfirmSheet: View {
    let request: ToolConfirmation.Request
    let onDecision: (ToolConfirmation.Decision) -> Void
    let onAllowAllSession: () -> Void

    @State private var rememberAllSession = false

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.messageGap) {
            Text(request.title)
                .font(.headline)

            if !request.message.isEmpty {
                Text(request.message)
                    .font(AppTheme.Typography.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let diff = request.diff {
                ScrollView {
                    DiffTextView(text: diff)
                }
                .frame(maxHeight: 320)
                .padding(8)
                .background(AppTheme.Colors.codeBlockBackground)
                .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.codeCornerRadius))
                .overlay(
                    RoundedRectangle(cornerRadius: AppTheme.Radius.codeCornerRadius)
                        .strokeBorder(AppTheme.Colors.separator, lineWidth: 1)
                )
            }

            Toggle(L("本会话允许所有工具操作"), isOn: $rememberAllSession)
                .font(AppTheme.Typography.small)

            HStack(spacing: 8) {
                Button(L("取消"), role: .cancel) { onDecision(.deny) }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if request.toolName != nil {
                    Button(L("本会话始终允许")) { onDecision(.allowSession) }
                    Button(L("始终允许")) { onDecision(.allowAlways) }
                }
                Button(request.confirmTitle) {
                    if rememberAllSession {
                        onAllowAllSession()
                    } else {
                        onDecision(.allowOnce)
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 620)
        .interactiveDismissDisabled(true)
    }
}
