import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension Notification.Name {
    /// 切换当前会话的「计划/工作」模式（由 App 菜单快捷键触发）
    static let toggleWorkspaceMode = Notification.Name("verba.toggleWorkspaceMode")
}

struct ChatView: View {
    @EnvironmentObject private var models: ModelsStore
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var appLanguage = AppLanguage.shared
    @ObservedObject private var nav = AppNavigation.shared
    /// 工作流分区状态：当前选中（工作流编辑 / 运行查看）
    @State private var wfSelection: WorkflowSelection?
    @ObservedObject private var editCoordinator = WorkflowEditCoordinator.shared
    @State private var pendingChange: PendingWorkflowChange?

    private enum PendingWorkflowChange { case selection(WorkflowSelection?); case section(AppSection) }

    private var unsavedBinding: Binding<Bool> {
        Binding(get: { pendingChange != nil }, set: { if !$0 { pendingChange = nil } })
    }

    @StateObject private var store: ConversationStore
    @StateObject private var listVM: ConversationListViewModel
    @StateObject private var chatVM: ChatViewModel
    @ObservedObject private var updater = UpdateChecker.shared
    @ObservedObject private var ingestStore = KnowledgeIngestStore.shared

    @MainActor
    init() {
        let store = ConversationStore.shared
        _store = StateObject(wrappedValue: store)
        _listVM = StateObject(wrappedValue: ConversationListViewModel(store: store))
        _chatVM = StateObject(wrappedValue: ChatViewModel(store: store))
    }

    var body: some View {
        NavigationSplitView {
            sidebarColumn
        } content: {
            contentColumn
        } detail: {
            detailColumn
        }
        .toolbar {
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
        .onAppear { consumePendingWorkflow() }
        .onChange(of: nav.pendingWorkflowID) { _ in consumePendingWorkflow() }
            .onChange(of: nav.pendingRunID) { _ in consumePendingWorkflow() }
        .overlay(alignment: .topTrailing) { ToolNoticeBanner() }
        .overlay(alignment: .topTrailing) {
            KnowledgeIngestHUD()
                .padding(.top, 6)
                .padding(.trailing, AppTheme.Spacing.messageAreaPadding)
                .animation(AppTheme.AnimatedTokens.quick, value: ingestStore.phase)
        }
        .background(WindowTitleSync(title: toolText("知言", "Verba")))
        .confirmationDialog(L("当前工作流有未保存的修改"), isPresented: unsavedBinding, titleVisibility: .visible) {
            Button(L("保存")) { resolvePending(.save) }
            Button(L("放弃修改"), role: .destructive) { resolvePending(.discard) }
            Button(L("取消"), role: .cancel) { resolvePending(.cancel) }
        }
    }

    /// 第一栏：分区菜单（对话 / 工作流）
    private var sidebarColumn: some View {
        List(selection: sectionBinding) {
            ForEach(AppSection.allCases) { section in
                Label(section.title, systemImage: section.symbol).tag(section)
            }
        }
        .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 220)
        .navigationTitle(toolText("知言", "Verba"))
    }

    private var sectionBinding: Binding<AppSection> {
        Binding(get: { nav.section }, set: { new in
            if editCoordinator.dirty, new != nav.section {
                pendingChange = .section(new)
            } else {
                nav.section = new
            }
        })
    }

    private var wfSelectionBinding: Binding<WorkflowSelection?> {
        Binding(get: { wfSelection }, set: { new in
            if editCoordinator.dirty, new != wfSelection {
                pendingChange = .selection(new)
            } else {
                wfSelection = new
            }
        })
    }

    private func resolvePending(_ action: UnsaveAction) {
        switch action {
        case .save: editCoordinator.save()
        case .discard: editCoordinator.discard()
        case .cancel: pendingChange = nil; return
        }
        if let change = pendingChange {
            switch change {
            case .selection(let s): wfSelection = s
            case .section(let sec): nav.section = sec
            }
        }
        pendingChange = nil
    }

    private enum UnsaveAction { case save, discard, cancel }

    /// 第二栏：当前分区的列表
    @ViewBuilder
    private var contentColumn: some View {
        Group {
            switch nav.section {
            case .chat:
                ConversationSidebar(store: store, listVM: listVM, chatVM: chatVM)
            case .workflow:
                WorkflowSidebar(selection: wfSelectionBinding,
                                onNew: { newGraph() },
                                onDuplicate: { duplicate($0) })
            }
        }
        .navigationTitle(toolText("知言", "Verba"))
    }

    /// 第三栏：当前分区详情
    @ViewBuilder
    private var detailColumn: some View {
        switch nav.section {
        case .chat:
            detailContent
        case .workflow:
            switch wfSelection {
            case .workflow(let id):
                WorkflowGraphDetail(graphID: id)
            case .run(let id):
                WorkflowRunView(runID: id)
            case nil:
                workflowPlaceholder
            }
        }
    }

    private var workflowPlaceholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 28)).foregroundStyle(AppTheme.Colors.secondaryText)
            Text(L("选择或新建一个工作流，或查看一次运行")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.Colors.messageBackground)
    }

    private func newGraph() {
        var g = WorkflowGraph(name: L("新建工作流"))
        g.nodes = [
            GraphNode(id: "start", type: .start, title: L("开始"), position: GraphPoint(x: 120, y: 0)),
            GraphNode(id: "end", type: .end, title: L("结束"), position: GraphPoint(x: 120, y: 200))
        ]
        g.edges = [GraphEdge(id: "e-start-end", source: "start", target: "end")]
        GraphStore.shared.add(g)
        wfSelection = .workflow(g.id)
    }

    private func duplicate(_ src: WorkflowGraph) {
        var copy = src
        copy.id = UUID().uuidString
        copy.name = src.name + L("（副本）")
        GraphStore.shared.add(copy)
        wfSelection = .workflow(copy.id)
    }

    private func consumePendingWorkflow() {
        if let wfID = nav.pendingWorkflowID {
            wfSelection = .workflow(wfID.uuidString)
            nav.pendingWorkflowID = nil
        }
        if let runID = nav.pendingRunID {
            wfSelection = .run(runID)
            nav.pendingRunID = nil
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
            ChatDetail(store: store, listVM: listVM, chatVM: chatVM,
                       generation: chatVM.generation(for: conversation.id))
                // 按会话重建详情视图：切换会话时一次性重置其内部 UI 状态（如"展开较早消息"），
                // 避免先用旧状态渲染出全量消息（Markdown 全量渲染导致白屏/卡顿）
                .id(conversation.id)
        } else {
            emptyState
        }
    }

    private var missingTitle: String {
        L("请先添加对话模型")
    }

    private var missingBinding: Binding<Bool> {
        Binding(
            get: { listVM.pendingMissingModel },
            set: { if !$0 { listVM.pendingMissingModel = false } }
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
                listVM.newConversation()
            } label: {
                Label(L("新建对话"), systemImage: "square.and.pencil")
            }
            .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.Colors.messageBackground)
        .navigationTitle(toolText("知言", "Verba"))
    }
}

/// 同步主窗口标题为当前语言下的应用名（窗口标题不随 SwiftUI 本地化自动切换）
private final class TitleSyncView: NSView {
    var title: String = "" { didSet { applyTitle() } }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); applyTitle() }
    private func applyTitle() {
        guard !title.isEmpty, let window else { return }
        if window.title != title { window.title = title }
    }
}

private struct WindowTitleSync: NSViewRepresentable {
    let title: String
    func makeNSView(context: Context) -> TitleSyncView {
        let view = TitleSyncView()
        view.title = title
        return view
    }
    func updateNSView(_ nsView: TitleSyncView, context: Context) {
        nsView.title = title
    }
}

/// 详情区：消息列表 + 模型切换 + 输入栏
struct ChatDetail: View {    @ObservedObject var store: ConversationStore
    @ObservedObject var listVM: ConversationListViewModel
    @ObservedObject var chatVM: ChatViewModel
    /// 本会话的输入态与生成态
    @ObservedObject var generation: ConversationGeneration
    /// 工具执行的二次确认
    @ObservedObject private var toolConfirmation = ToolConfirmation.shared
    /// 技能仓库（输入栏手动选择技能）
    @ObservedObject private var skillStore = SkillStore.shared
    /// 工作区设置（最近工作区等）
    @ObservedObject private var workspaceStore = WorkspaceStore.shared
    /// 运行会话（底部运行面板）
    @ObservedObject private var runStore = RunSessionStore.shared
    /// 整理进知识库（后台任务）
    @ObservedObject private var ingestStore = KnowledgeIngestStore.shared
    /// 智能体仓库（顶部智能体条）
    @ObservedObject private var agentStore = AgentStore.shared
    /// 会话 WebView 驱动
    private let transcript = TranscriptController.shared
    @ObservedObject private var appLanguage = AppLanguage.shared
    @Environment(\.openWindow) private var openWindow

    @State private var isFocused = false
    @State private var hoveredQuestion: String?
    /// 正在编辑的用户消息（非 nil 打开编辑弹窗）
    @State private var editingUserMessage: Message?
    /// 要查看的运行为（运行详情）
    @State private var traceTarget: TraceTarget?
    /// 是否显示工作区设置浮层
    @State private var showingWorkspaceSettings = false

    private struct TraceTarget: Identifiable {
        let id: UUID
    }

    var body: some View {
        VStack(spacing: 0) {
            if let agent = currentAgent {
                agentBar(agent)
            }
            messageArea
            if let error = errorMessage {
                errorBanner(error)
            }
            modelSwitcherRow
            if conversation?.isPlanMode == true {
                HStack(spacing: 6) {
                    Image(systemName: WorkspaceMode.plan.symbol).font(.system(size: 11))
                    Text(L("当前为计划模式：只给方案，需要执行请切换到工作模式"))
                        .font(AppTheme.Typography.small)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .padding(.horizontal, AppTheme.Spacing.messageAreaPadding)
                .padding(.bottom, 2)
            }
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
            // 切换/进入会话即聚焦输入框（.id(conversation.id) 保证每次切换都会触发）
            isFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleWorkspaceMode)) { _ in
            toggleWorkspaceMode()
        }
    }

    /// 快捷键：切换计划/工作模式（仅绑定工作区、且未在生成时生效）
    private func toggleWorkspaceMode() {
        guard !isGenerating else { return }
        guard let c = conversation, c.workspacePath != nil else { return }
        store.setWorkspaceMode(id: c.id, c.effectiveWorkspaceMode == .plan ? .work : .plan)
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

    private var inputText: Binding<String> {
        $generation.inputText
    }

    private var isGenerating: Bool {
        generation.isGenerating
    }

    private var errorMessage: String? {
        generation.errorMessage
    }

    private var modelValid: Bool {
        guard let conversation else { return false }
        return listVM.isModelValid(for: conversation)
    }

    private var messages: [Message] {
        store.selectedConversation?.messages ?? []
    }

    private var currentAgent: AgentConfig? {
        conversation?.agentID.flatMap { agentStore.agent(for: $0) }
    }

    /// 供消息头标注：选中了智能体才返回其名字（未解析到则给通用名）
    private var currentAgentName: String? {
        guard let id = conversation?.agentID else { return nil }
        return agentStore.agent(for: id)?.name ?? L("智能体")
    }

    /// 顶部常驻「智能体条」：一眼可见当前处于智能体模式
    private func agentBar(_ agent: AgentConfig) -> some View {
        HStack(spacing: 8) {
            Image(systemName: agent.symbol)
                .font(.system(size: AppTheme.Typography.smallSize))
                .foregroundStyle(AppTheme.Colors.userBubble)
            Text(L("智能体"))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            Text(agent.name)
                .font(AppTheme.Typography.small)
                .fontWeight(.medium)
            if agent.delegation { agentBadge(L("委派")) }
            Text(agentModelLabel(agent))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button(L("管理智能体…")) { openWindow(id: "manager", value: "agents") }
                .buttonStyle(.borderless)
                .font(AppTheme.Typography.small)
        }
        .padding(.horizontal, AppTheme.Spacing.messageAreaPadding)
        .padding(.vertical, 6)
        .background(AppTheme.Colors.sidebarBackground)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func agentBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: AppTheme.Typography.smallSize))
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(AppTheme.Colors.hoverColor)
            .foregroundStyle(AppTheme.Colors.assistantAccent)
            .clipShape(Capsule())
    }

    private func agentModelLabel(_ agent: AgentConfig) -> String {
        if let id = agent.modelConfigID, let model = ModelsStore.shared.model(for: id) {
            return "· \(model.displayName)"
        }
        return "· " + L("模型：跟随会话")
    }

    // MARK: - 消息区

    private var messageArea: some View {
        Group {
            if messages.isEmpty {
                welcomeState
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TranscriptWebView(
                    controller: transcript,
                    onEdit: { id in
                        if let m = messages.first(where: { $0.id == id }) { editingUserMessage = m }
                    },
                    onRetry: { id in
                        if let m = messages.first(where: { $0.id == id }) { retryUserMessage(m) }
                    },
                    onTrace: { id in
                        if let m = messages.first(where: { $0.id == id }), let run = m.traceRunID {
                            traceTarget = TraceTarget(id: run)
                        }
                    },
                    onReveal: { path in
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                    },
                    onOpenURL: { string in
                        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
                    },
                    onOpenImage: { images, index in
                        ImageViewerStore.shared.open(images, index: index)
                        openWindow(id: "imageViewer")
                    },
                    onSaveImage: { ref in
                        ImageExporter.saveWithPanel(ref)
                    },
                    onReady: {
                        transcript.refreshTheme()
                        transcript.setStrings()
                        transcript.setAgentName(currentAgentName)
                        guard let cid = conversation?.id else { return }
                        transcript.load(messages: messages, conversationID: cid)
                    }
                )
            }
        }
        .onChange(of: messages) { newValue in
            guard let cid = conversation?.id else { return }
            transcript.apply(messages: newValue, conversationID: cid)
        }
        .onReceive(generation.$toolStatus) { status in
            transcript.setStatus(status)
        }
        .onChange(of: appLanguage.resolvedCode) { _ in
            transcript.refreshTheme()
            transcript.setStrings()
            transcript.setAgentName(currentAgentName)
            guard let cid = conversation?.id else { return }
            transcript.load(messages: messages, conversationID: cid)
        }
        .onChange(of: conversation?.agentID) { _ in
            transcript.setAgentName(currentAgentName)
            guard let cid = conversation?.id else { return }
            transcript.load(messages: messages, conversationID: cid)
        }
    }

    // MARK: - 编辑 / 重新回答

    /// 重新回答某条用户消息：原文追加到末尾并生成
    private func retryUserMessage(_ message: Message) {
        chatVM.retry(fromUser: message.id)
        resendFeedback("已重新回答，问题已追加到末尾")
    }

    /// 追加操作后的反馈：贴底 + 轻提示
    private func resendFeedback(_ text: String) {
        transcript.scrollToBottom()
        ToolNotice.shared.show(message: text)
    }

    // MARK: - 空状态

    private var welcomeState: some View {
        VStack(spacing: 24) {
            VStack(spacing: 12) {
                Image("Logo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 72, height: 72)
                Text(L("问我任何问题"))
                    .font(AppTheme.Typography.welcomeTitle)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 8) {
                ForEach(sampleQuestions, id: \.self) { item in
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
                if conversation.workspacePath != nil {
                    WorkspaceModeSelector(mode: conversation.effectiveWorkspaceMode, isGenerating: isGenerating) { m in
                        store.setWorkspaceMode(id: conversation.id, m)
                    }
                    .help(L("计划：只给方案；工作：执行（需确认的仍会停下）"))
                }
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
            placeholder: L("输入消息，Enter 发送，Shift+Enter 换行"),
            showSearchToggle: true,
            showFileButton: true,
            isSearchEnabled: chatVM.searchEnabled,
            showKnowledgeToggle: RAGStore.shared.isEnabled,
            isKnowledgeEnabled: conversation?.knowledgeEnabled ?? false,
            showSkillButton: skillStore.isEnabled && !skillStore.enabledSkills.isEmpty,
            selectedSkillID: generation.forcedSkillID,
            workspaceName: conversation?.workspacePath.map { WorkspacePath.displayName($0) },
            isProcessingAttachment: generation.isProcessingAttachment,
            onToggleSearch: { chatVM.toggleSearchEnabled() },
            onToggleKnowledge: toggleKnowledge,
            onPickWorkspace: pickWorkspace,
            onClearWorkspace: clearWorkspace,
            onWorkspaceSettings: { showingWorkspaceSettings = true },
            onSelectSkill: { generation.forcedSkillID = $0 },
            onPickFile: pickFile,
            onPasteImage: { generation.ingestImage($0) },
            onPasteFile: { generation.ingestFile($0) },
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
        transcript.setPinned(true)
        chatVM.send()
    }
}

// MARK: - 计划 / 工作 模式切换控件（自绘分段）

private struct WorkspaceModeSelector: View {
    let mode: WorkspaceMode
    let isGenerating: Bool
    let onSelect: (WorkspaceMode) -> Void

    var body: some View {
        HStack(spacing: 2) {
            segment(.plan)
            segment(.work)
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(AppTheme.Colors.separator.opacity(0.6))
        )
        .opacity(isGenerating ? 0.5 : 1)
        .allowsHitTesting(!isGenerating)
        .animation(AppTheme.AnimatedTokens.quick, value: mode)
    }

    private func segment(_ m: WorkspaceMode) -> some View {
        let selected = mode == m
        return Button {
            if !selected { onSelect(m) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: m.symbol).font(.system(size: 11, weight: .semibold))
                Text(m.displayName).font(AppTheme.Typography.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .frame(minWidth: 46)
            .foregroundStyle(selected ? Color.white : AppTheme.Colors.secondaryText)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(selected ? AppTheme.Colors.assistantAccent : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
        listVM.models.models(for: .chat)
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
                    Text(diff)
                        .font(.system(size: AppTheme.Typography.codeFontSize, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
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


// MARK: - 顶部轻提示条（全窗口：对话 / 工作流 分区都可见）

/// 工具执行的轻提示：如"已保存 …"，带「在访达中显示 / 打开文件夹」与关闭。
/// 挂在主窗口根 overlay，避免只在对话分区显示。
struct ToolNoticeBanner: View {
    @ObservedObject private var toolNotice = ToolNotice.shared

    var body: some View {
        ZStack {
            if let notice = toolNotice.notice {
                banner(notice)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(AppTheme.AnimatedTokens.quick, value: toolNotice.notice)
    }

    private func banner(_ notice: ToolNotice.Notice) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: AppTheme.Typography.smallSize))
                .foregroundStyle(AppTheme.Colors.assistantAccent)
            Text(notice.message)
                .font(AppTheme.Typography.small)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 320, alignment: .leading)
            if !notice.fileURLs.isEmpty {
                Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting(notice.fileURLs) }
                    .buttonStyle(.borderless)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.assistantAccent)
                    .contentShape(Rectangle())
            } else if let folder = notice.folderURL {
                Button(L("打开文件夹")) { NSWorkspace.shared.open(folder) }
                    .buttonStyle(.borderless)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.assistantAccent)
                    .contentShape(Rectangle())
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
}
