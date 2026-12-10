import SwiftUI
import AppKit

/// 消息关联标注：本消息派生自某条消息，或本条消息被某条新消息派生
struct MessageLink: Equatable {
    /// 本消息派生自的消息 id（新追加的编辑/重问消息）
    var derivedFrom: UUID?
    /// 本消息的来源标注文案（如「重新回答自上方消息」）
    var derivedLabel: String?
    /// 派生自本消息的新消息 id（原消息）
    var derivedChild: UUID?
    /// 本消息的“被派生”标注文案（如「已被重新回答」）
    var childLabel: String?
}

/// 单条消息。用户消息右对齐带气泡，助手消息左对齐无气泡 + 左侧强调竖线
struct MessageRow: View, Equatable {
    let message: Message
    var isStreaming: Bool = false
    /// 气泡最大宽度（由消息区按容器宽度计算后传入）
    var maxBubbleWidth: CGFloat = .infinity
    /// 是否为图片会话（助手消息展示为图片而非文本）
    var isImage: Bool = false
    /// 图片最大高度（由消息区按窗口高度比例计算后传入）
    var maxImageHeight: CGFloat = .infinity
    /// 生成该图片的提示词（用于「另存为…」默认文件名）
    var imagePrompt: String? = nil
    /// 图片生成失败时的重试回调
    var onRetryImage: (() -> Void)? = nil
    /// 删除图片回调
    var onDeleteImage: (() -> Void)? = nil
    /// 编辑用户消息回调
    var onEditUser: (() -> Void)? = nil
    /// 重新回答用户消息回调
    var onRetryUser: (() -> Void)? = nil
    /// 跳转到指定消息（关联标注点击）
    var onJumpTo: ((UUID) -> Void)? = nil
    /// 关联标注信息
    var link: MessageLink? = nil
    /// 是否存在可查看的运行详情
    var canShowTrace: Bool = false
    /// 打开运行详情回调
    var onShowTrace: (() -> Void)? = nil
    /// 当前是否正在生成，用于禁用编辑/重新回答入口
    var isResponding: Bool = false
    /// 流式输出容器（仅正在输出的那一行非 nil；由子视图订阅，隔离高频更新）
    var streamingStore: StreamingStore? = nil
    /// 本轮开始时刻（非 nil 且处于流式时，展示实时跳动耗时）
    var elapsedStart: Date? = nil
    /// 是否为当前列表最后一条消息（最后一条默认不折叠超长内容）
    var isLastMessage: Bool = false

    /// 复制反馈：复制后短暂显示对勾
    @State private var copied = false
    /// 整行悬停状态：用于浮现复制按钮
    @State private var isHovering = false
    /// 超长用户消息是否已展开
    @State private var isExpanded = false
    /// 工具卡片是否展开
    @State private var toolExpanded = false
    /// 工具卡片头部悬停
    @State private var toolHeaderHovering = false
    /// 超长助手正文是否已展开
    @State private var longExpanded = false
    /// 思考过程是否展开
    @State private var reasoningExpanded = false


    /// 用户消息超过该字符数则默认折叠
    private static let userCollapseCharLimit = 500
    /// 折叠时保留的预览字符数
    private static let userPreviewLength = 300

    /// 仅比较展示相关内容，忽略行为闭包；配合 .equatable() 跳过未变行的重渲染
    static func == (lhs: MessageRow, rhs: MessageRow) -> Bool {
        lhs.message == rhs.message
            && lhs.isStreaming == rhs.isStreaming
            && lhs.maxBubbleWidth == rhs.maxBubbleWidth
            && lhs.isImage == rhs.isImage
            && lhs.maxImageHeight == rhs.maxImageHeight
            && lhs.imagePrompt == rhs.imagePrompt
            && lhs.streamingStore === rhs.streamingStore
            && lhs.elapsedStart == rhs.elapsedStart
            && lhs.link == rhs.link
            && lhs.canShowTrace == rhs.canShowTrace
            && lhs.isResponding == rhs.isResponding
            && lhs.isLastMessage == rhs.isLastMessage
    }

    private var isUser: Bool { message.role == .user }
    private var isTool: Bool { message.role == .tool }

    /// 用户消息是否超长需要折叠
    private var isLongUser: Bool {
        isUser && message.content.count > Self.userCollapseCharLimit
    }

    /// 折叠时展示的预览文本
    private var collapsedUserText: String {
        String(message.content.prefix(Self.userPreviewLength)) + "……"
    }

    /// 是否展示本轮耗时：生成中（有起始时刻）或已完成（有记录耗时）
    private var showsDuration: Bool {
        !isImage && ((isStreaming && elapsedStart != nil) || message.duration != nil)
    }

    /// 是否需要渲染到消息区。
    /// 工具中间态（tool 消息，以及"决定调用工具但尚无正文"的助手消息）不展示，
    /// 避免把原始搜索结果或空白气泡当成助手回答。数据层保留这些消息，仅渲染层过滤。
    static func shouldRender(_ message: Message) -> Bool {
        switch message.role {
        case .tool:
            // 内联展示改动/命令类卡片 + 读取/搜索类一行提示；其余隐藏避免刷屏
            return ToolPresentation.isShown(message.name)
        case .assistant:
            let hasContent = !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasReasoning = !(message.reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            // 有正文或思考过程照常显示；否则带 toolCalls 属于中间态，隐藏
            return hasContent || hasReasoning || (message.toolCalls?.isEmpty ?? true)
        default:
            return true
        }
    }

    var body: some View {
        if isUser {
            userRow
        } else if isTool {
            toolRow
        } else {
            assistantRow
        }
    }

    // MARK: - 工具卡片（改动 / 命令 / 读取）

    private var toolRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(isToolAction ? AppTheme.Colors.assistantAccent : AppTheme.Colors.separator)
                .frame(width: 2)

            VStack(alignment: .leading, spacing: 4) {
                Button {
                    withAnimation(AppTheme.AnimatedTokens.quick) { toolExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: toolExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                        Image(systemName: ToolPresentation.icon(message.name))
                            .font(.system(size: 11))
                            .foregroundStyle(isToolAction ? AppTheme.Colors.assistantAccent : AppTheme.Colors.secondaryText)
                        Text(ToolPresentation.displayName(message.name))
                            .font(AppTheme.Typography.small)
                            .fontWeight(.medium)
                        Text(toolSummary)
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                        Text(toolToggleHint)
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.assistantAccent)
                            .opacity(toolHeaderHovering ? 1 : 0.75)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(toolHeaderHovering ? AppTheme.Colors.hoverColor : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.control))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { toolHeaderHovering = $0 }
                .help(toolExpanded ? L("收起") : L("展开查看"))

                if toolExpanded {
                    toolDetailView
                        .padding(8)
                        .background(AppTheme.Colors.codeBlockBackground)
                        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.codeCornerRadius))
                        .overlay(
                            RoundedRectangle(cornerRadius: AppTheme.Radius.codeCornerRadius)
                                .strokeBorder(AppTheme.Colors.separator, lineWidth: 1)
                        )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var isToolAction: Bool { ToolPresentation.isAction(message.name) }

    /// 展开/收起按钮文案
    private var toolToggleHint: String {
        if toolExpanded { return L("收起") }
        return isToolAction ? L("查看改动") : L("查看详情")
    }

    /// 折叠时的一行摘要：取详情/结果的首个非空行
    private var toolSummary: String {
        let source = (message.toolDetail?.isEmpty == false ? message.toolDetail : message.content) ?? ""
        let line = source.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? source
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 80 ? String(trimmed.prefix(80)) + "…" : trimmed
    }

    @ViewBuilder
    private var toolDetailView: some View {
        let text = (message.toolDetail?.isEmpty == false ? message.toolDetail : message.content) ?? ""
        if DiffTextView.isDiffLike(text) {
            ScrollView(.vertical) {
                DiffTextView(text: text)
            }
            .frame(maxHeight: 360)
        } else {
            Text(text)
                .font(.system(size: AppTheme.Typography.codeFontSize, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 复制

    /// 悬停时浮现的复制按钮：点击把该条消息原文写入剪贴板并短暂显示对勾
    private var copyButton: some View {
        Button {
            copy()
        } label: {
            Label(L(copied ? "已复制" : "复制"), systemImage: copied ? "checkmark" : "doc.on.doc")
                .labelStyle(.iconOnly)
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .contentShape(Rectangle())
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .help(L("复制"))
    }

    /// 悬停时浮现的「运行详情」按钮
    private var traceButton: some View {
        Button {
            onShowTrace?()
        } label: {
            Image(systemName: "clock.arrow.circlepath")
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .contentShape(Rectangle())
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .help(L("运行详情"))
    }

    /// 写入剪贴板并触发短暂「已复制」反馈
    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(message.content, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }

    // MARK: - 用户消息

    private var userRow: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                Text(isLongUser && !isExpanded ? collapsedUserText : message.content)
                    .font(AppTheme.Typography.body)
                    .lineSpacing(AppTheme.Typography.lineSpacing)
                    .foregroundStyle(AppTheme.Colors.userBubbleText)
                    .textSelection(.enabled)
                    .padding(.horizontal, AppTheme.Spacing.bubbleHorizontal)
                    .padding(.vertical, AppTheme.Spacing.bubbleVertical)
                    .background(AppTheme.Colors.userBubble)
                    .clipShape(BubbleShape(tightCorner: .bottomTrailing))
                    .frame(maxWidth: maxBubbleWidth, alignment: .trailing)

                if isLongUser {
                    Button(L(isExpanded ? "收起" : "展开")) {
                        isExpanded.toggle()
                    }
                    .buttonStyle(.borderless)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .contentShape(Rectangle())
                }

                // 关联标注：来源 / 被派生
                if let link {
                    if let label = link.derivedLabel, let from = link.derivedFrom {
                        linkButton(text: label, systemImage: "arrow.turn.up.left") { onJumpTo?(from) }
                    }
                    if let child = link.derivedChild, let label = link.childLabel {
                        linkButton(text: label, systemImage: "arrow.turn.down.right") { onJumpTo?(child) }
                    }
                }

                // 悬停操作条：**常驻占位**（仅切换透明度），避免悬停布局重排导致按钮点不到；右对齐贴近气泡
                HStack(spacing: 10) {
                    retryButton
                    editButton
                    copyButton
                }
                .frame(height: 16)
                .opacity(isHovering || copied ? 1 : 0)
                .allowsHitTesting(isHovering || copied)
            }
        }
        .contextMenu {
            Button(L("复制")) { copy() }
            Button(L("编辑并重发")) { onEditUser?() }
                .disabled(onEditUser == nil)
            Button(L("重新回答")) { onRetryUser?() }
                .disabled(onRetryUser == nil)
        }
        .onHover { isHovering = $0 }
    }

    /// 用户消息悬停「重新回答」按钮（结构与助手「复制」按钮保持一致，确保可点）
    private var retryButton: some View {
        Button {
            onRetryUser?()
        } label: {
            Label(L("重新回答"), systemImage: "arrow.clockwise")
                .labelStyle(.iconOnly)
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .contentShape(Rectangle())
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .help(L("重新回答"))
    }

    /// 用户消息悬停「编辑」按钮（结构与助手「复制」按钮保持一致，确保可点）
    private var editButton: some View {
        Button {
            onEditUser?()
        } label: {
            Label(L("编辑并重发"), systemImage: "pencil")
                .labelStyle(.iconOnly)
                .font(.caption)
        }
        .buttonStyle(.borderless)
        .contentShape(Rectangle())
        .foregroundStyle(AppTheme.Colors.secondaryText)
        .help(L("编辑并重发"))
    }

    /// 关联标注按钮（可点击跳转）
    private func linkButton(text: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 9))
                Text(text)
                    .font(AppTheme.Typography.small)
            }
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("跳转"))
    }

    // MARK: - 助手消息

    private var assistantRow: some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(AppTheme.Colors.assistantAccent)
                .frame(width: 2)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Image("Logo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 14, height: 14)
                        Text("Verba")
                            .font(AppTheme.Typography.small)
                        Text("·")
                            .font(AppTheme.Typography.small)
                        Text(message.createdAt, style: .time)
                            .font(AppTheme.Typography.small)
                        if showsDuration {
                            Text("·")
                                .font(AppTheme.Typography.small)
                            DurationLabel(start: elapsedStart,
                                          fixed: message.duration,
                                          isActive: isStreaming)
                                .font(AppTheme.Typography.small)
                        }
                    }
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .opacity(0.5)

                    if !isImage && (isHovering || copied) {
                        HStack(spacing: 8) {
                            if canShowTrace {
                                traceButton
                            }
                            copyButton
                        }
                    }
                }

                if isImage {
                    MessageImageView(
                        message: message,
                        maxWidth: maxBubbleWidth,
                        maxImageHeight: maxImageHeight,
                        imagePrompt: imagePrompt,
                        onRetry: onRetryImage,
                        onDelete: onDeleteImage
                    )
                } else {
                    content
                }
            }
            // 约束助手内容宽度到可用空间，避免长文本/表格超出后被右侧裁切
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contextMenu {
            if !isImage {
                Button(L("复制")) { copy() }
            }
        }
        .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private var content: some View {
        if isStreaming, let store = streamingStore {
            // 仅此子视图订阅流式容器：逐帧只重绘该行；已完成块按版本号跳过重排
            StreamingMessageBody(store: store, messageID: message.id)
        } else {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.markdownBlockGap) {
                if let sources = message.knowledgeSources, !sources.isEmpty {
                    knowledgeRow(sources, scores: message.knowledgeScores)
                }
                if hasReasoning {
                    reasoningView(message.reasoning!)
                }
                if message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if !hasReasoning {
                        Text("…")
                            .font(AppTheme.Typography.body)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                    }
                } else if shouldFoldLong {
                    // 超长历史消息：默认折叠为预览
                    VStack(alignment: .leading, spacing: AppTheme.Spacing.markdownBlockGap) {
                        MarkdownText(text: longPreview)
                            .equatable()
                        longToggleButton(count: message.content.count)
                    }
                } else {
                    // 原生 Markdown 渲染（轻量，滚动不卡顿）；Equatable：文本未变则跳过重解析
                    MarkdownText(text: message.content)
                        .equatable()
                    // 仅对"可折叠"的消息（超长且非最后一条）在展开态显示「收起」
                    if isLongMessage && !isLastMessage {
                        longToggleButton(count: message.content.count)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hasReasoning: Bool {
        guard let reasoning = message.reasoning else { return false }
        return !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - 超长消息折叠

    private static let longMessageCharLimit = 6000
    private static let longMessageLineLimit = 200
    private static let longPreviewLength = 3000

    private var isLongMessage: Bool {
        message.content.count > Self.longMessageCharLimit
            || message.content.components(separatedBy: "\n").count > Self.longMessageLineLimit
    }

    /// 是否默认折叠：超长 + 非最后一条 + 未手动展开
    private var shouldFoldLong: Bool {
        isLongMessage && !isLastMessage && !longExpanded
    }

    private var longPreview: String {
        let text = message.content
        guard text.count > Self.longPreviewLength else { return text }
        let cut = String(text.prefix(Self.longPreviewLength))
        let boundary = cut.lastIndex(of: "\n").map { cut[..<$0] } ?? cut[...]
        return String(boundary) + "\n\n……"
    }

    private func longToggleButton(count: Int) -> some View {
        Button {
            withAnimation(AppTheme.AnimatedTokens.quick) { longExpanded.toggle() }
        } label: {
            Text(longExpanded ? L("收起") : String(format: L("展开全文（共 %d 字）"), count))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.assistantAccent)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 「思考过程」标签；若服务端提供推理 token 数则一并显示
    private var reasoningLabel: String {
        if let tokens = message.reasoningTokens {
            return String(format: L("思考过程 · %d tokens"), tokens)
        }
        return L("思考过程")
    }

    /// 推理模型的「思考过程」：默认折叠
    private func reasoningView(_ reasoning: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(AppTheme.AnimatedTokens.quick) { reasoningExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain")
                        .font(.system(size: 11))
                    Text(reasoningLabel)
                        .font(AppTheme.Typography.small)
                    Image(systemName: reasoningExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(reasoningExpanded ? L("收起") : L("展开查看"))

            if reasoningExpanded {
                Text(reasoning)
                    .font(.system(size: AppTheme.Typography.codeFontSize, design: .monospaced))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .background(AppTheme.Colors.codeBlockBackground)
                    .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.codeCornerRadius))
            }
        }
    }

    /// 本地知识库命中提示：文件名可点击在访达中定位；悬停显示匹配度；命中文件中的图片以缩略图展示
    private func knowledgeRow(_ sources: [String], scores: [Float]?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "books.vertical").font(.system(size: 11))
                Text(String(format: L("知识库命中 · %d 篇"), sources.count))
                    .font(AppTheme.Typography.small)
            }
            ForEach(Array(sources.enumerated()), id: \.offset) { index, path in
                let isNote = path.hasPrefix("note://")
                let storedNames = message.knowledgeSourceNames
                let name = (storedNames != nil && index < storedNames!.count)
                    ? storedNames![index]
                    : (isNote ? L("笔记") : URL(fileURLWithPath: path).lastPathComponent)
                Button {
                    if !isNote { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isNote ? "note.text" : "doc.text").font(.system(size: 10))
                        Text(name)
                            .font(AppTheme.Typography.small)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(AppTheme.Colors.assistantAccent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isNote)
                .padding(.leading, 16)
                .help(isNote ? name : knowledgeTooltip(index: index, scores: scores))
            }
            if let images = message.knowledgeImages, !images.isEmpty {
                KnowledgeImagesView(images: images)
                    .padding(.leading, 16)
                    .padding(.top, 2)
            }
        }
        .foregroundStyle(AppTheme.Colors.secondaryText)
    }

    private func knowledgeTooltip(index: Int, scores: [Float]?) -> String {
        if let scores, index < scores.count {
            return String(format: L("匹配度 %.2f · 在访达中显示"), scores[index])
        }
        return L("在访达中显示")
    }

}

/// 订阅流式输出容器并渲染：已完成块（按版本号跳过重排）+ 进行中尾部纯文本 + 光标。
/// 关键：每帧只有"尾部"重绘；已完成块仅在新块完成时重排一次，避免整段 O(N) 每帧重排。
private struct StreamingMessageBody: View {
    @ObservedObject var store: StreamingStore
    let messageID: UUID

    var body: some View {
        if store.messageID != messageID || (store.blocks.isEmpty && store.tail.isEmpty) {
            TypingIndicator()
        } else {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.markdownBlockGap) {
                StreamingCommittedBlocks(blocks: store.blocks, version: store.blocksVersion)
                    .equatable()
                HStack(alignment: .bottom, spacing: 2) {
                    Text(store.tail)
                        .font(AppTheme.Typography.body)
                        .lineSpacing(AppTheme.Typography.lineSpacing)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    StreamingCursor()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 已完成块渲染：仅比较版本号（O(1)），版本不变时 SwiftUI 直接跳过其 body。
private struct StreamingCommittedBlocks: View, Equatable {
    let blocks: [String]
    let version: Int

    static func == (lhs: StreamingCommittedBlocks, rhs: StreamingCommittedBlocks) -> Bool {
        lhs.version == rhs.version
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.markdownBlockGap) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                MarkdownText(text: block)
                    .equatable()
            }
        }
    }
}

/// 回答耗时标签：生成中按秒刷新并带数字滚动动画，结束后显示静态值
private struct DurationLabel: View {
    /// 本轮起始时刻（生成中用于实时计算）
    let start: Date?
    /// 已记录的固定耗时（生成结束后使用）
    let fixed: TimeInterval?
    /// 是否处于生成中
    let isActive: Bool

    var body: some View {
        if isActive, let start {
            TimelineView(.periodic(from: .now, by: AppTheme.AnimatedTokens.durationTick)) { context in
                label(seconds: context.date.timeIntervalSince(start))
            }
        } else if let fixed {
            label(seconds: fixed)
        }
    }

    private func label(seconds: TimeInterval) -> some View {
        let text = Self.format(seconds)
        return HStack(spacing: 3) {
            Text(L("用时"))
            Text(text)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(AppTheme.AnimatedTokens.standard, value: text)
        }
    }

    /// 统一格式：始终以秒计、保留一位小数，如 `83.4s`
    static func format(_ seconds: TimeInterval) -> String {
        String(format: "%.1fs", max(0, seconds))
    }
}

/// 等待回复占位符：三点循环缩放
struct TypingIndicator: View {
    @State private var active = 0
    @State private var task: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(AppTheme.Colors.secondaryText)
                    .frame(width: 6, height: 6)
                    .opacity(active == index ? 1 : 0.35)
                    .scaleEffect(active == index ? 1 : 0.75)
                    .animation(AppTheme.AnimatedTokens.quick, value: active)
            }
        }
        .frame(height: 18)
        .onAppear { start() }
        .onDisappear { task?.cancel() }
    }

    private func start() {
        task = Task { @MainActor in
            let step = AppTheme.AnimatedTokens.typingCycle / 3
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(step * 1_000_000_000))
                active = (active + 1) % 3
            }
        }
    }
}

/// 消息气泡形状：三个角为常规圆角，一个角收窄
struct BubbleShape: Shape {
    let tightCorner: Corner

    enum Corner {
        case bottomTrailing, bottomLeading
    }

    func path(in rect: CGRect) -> Path {
        let r = AppTheme.Radius.bubble
        let t = AppTheme.Radius.bubbleTight

        let topLeft = r
        let topRight = r
        let bottomLeft = tightCorner == .bottomLeading ? t : r
        let bottomRight = tightCorner == .bottomTrailing ? t : r

        var path = Path()
        path.move(to: CGPoint(x: rect.minX + topLeft, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - topRight, y: rect.minY))
        path.addArc(
            center: CGPoint(x: rect.maxX - topRight, y: rect.minY + topRight),
            radius: topRight, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottomRight))
        path.addArc(
            center: CGPoint(x: rect.maxX - bottomRight, y: rect.maxY - bottomRight),
            radius: bottomRight, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX + bottomLeft, y: rect.maxY))
        path.addArc(
            center: CGPoint(x: rect.minX + bottomLeft, y: rect.maxY - bottomLeft),
            radius: bottomLeft, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + topLeft))
        path.addArc(
            center: CGPoint(x: rect.minX + topLeft, y: rect.minY + topLeft),
            radius: topLeft, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

/// 流式生成光标：2x14pt 闪烁圆角矩形
struct StreamingCursor: View {
    @State private var on = false

    var body: some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(AppTheme.Colors.assistantAccent)
            .frame(width: 2, height: 14)
            .opacity(on ? 1 : 0.2)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) {
                    on = true
                }
            }
    }
}

/// 代码块样式：等宽字体 + 深一档背景 + 顶部语言标签与「复制」按钮 + 横向滚动
struct CodeBlockView: View {
    let language: String?
    let code: String
    var showCursor: Bool = false

    @State private var copied = false
    @State private var expanded = false

    private static let collapsedLineLimit = 40

    private var lines: [String] { code.components(separatedBy: "\n") }
    private var isLong: Bool { lines.count > Self.collapsedLineLimit }
    private var displayedCode: String {
        (isLong && !expanded) ? lines.prefix(Self.collapsedLineLimit).joined(separator: "\n") : code
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(language ?? L("代码"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer(minLength: 0)
                if isLong {
                    Button {
                        withAnimation(AppTheme.AnimatedTokens.quick) { expanded.toggle() }
                    } label: {
                        Text(expanded ? L("收起") : String(format: L("显示全部（共 %d 行）"), lines.count))
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.assistantAccent)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
                Button {
                    copy()
                } label: {
                    Label(L(copied ? "已复制" : "复制"), systemImage: copied ? "checkmark" : "doc.on.doc")
                        .labelStyle(.iconOnly)
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .help(L("复制代码"))
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            .padding(.bottom, 6)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 2) {
                    Text(displayedCode)
                        .font(.system(size: AppTheme.Typography.codeFontSize, design: .monospaced))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: true, vertical: true)
                    if showCursor {
                        StreamingCursor()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.Colors.codeBlockBackground)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.codeCornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Radius.codeCornerRadius)
                .strokeBorder(AppTheme.Colors.separator, lineWidth: 1)
        )
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(code, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            copied = false
        }
    }
}
