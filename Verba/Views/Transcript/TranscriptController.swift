import WebKit

/// 会话 WebView 的驱动：把 `[Message]` 差异化为 JS 调用，并处理流式。
@MainActor
final class TranscriptController: ObservableObject {
    static let shared = TranscriptController()
    private init() {}

    private weak var webView: WKWebView?
    private var lastSnapshot: [UUID: String] = [:]
    private var sentBlocks: [UUID: Int] = [:]
    /// 当前实际显示的会话；nil = 尚未加载（页面就绪但未 load）
    private var loadedConversationID: UUID?

    /// 页面就绪闸门：未就绪时 eval 入队，`markReady` 后按序冲刷（避免首轮/切会话丢渲染）
    private var isReady = false
    private var pendingJS: [String] = []

    /// 进行中的流式渲染状态，按会话存放：切走时缓存，切回时重放；各会话互不影响。
    private struct StreamState {
        let id: UUID
        let start: Date
        var blocks: [String]
        var tail: String
    }
    private var streamStates: [UUID: StreamState] = [:]

    /// 当前会话使用的智能体名（用于在助手消息头标注；nil = 普通对话）
    private var agentName: String?

    func setAgentName(_ name: String?) { agentName = name }

    func attach(_ webView: WKWebView) {
        self.webView = webView
        isReady = false
        pendingJS.removeAll()
        // 新页面尚未 load 前不渲染任何流式，避免切换窗口期把别的会话内容灌进来
        loadedConversationID = nil
        refreshTheme()
    }

    /// 页面（重新）就绪：冲刷排队中的 JS
    func markReady() {
        guard !isReady else { return }
        isReady = true
        let queue = pendingJS
        pendingJS.removeAll()
        for js in queue { webView?.evaluateJavaScript(js, completionHandler: nil) }
    }

    /// WebContent 进程回收后：暂停 eval、清快照，等待重载后由 onReady→load 重建
    func prepareForReload() {
        isReady = false
        pendingJS.removeAll()
        lastSnapshot = [:]
    }

    // MARK: - 整段 / 增量

    func load(messages: [Message], conversationID: UUID) {
        loadedConversationID = conversationID
        lastSnapshot = [:]
        let links = TranscriptHTML.linkMap(messages)
        var snapshot: [UUID: String] = [:]
        var htmlParts: [String] = []
        for message in messages where message.status != .generating {
            if let html = TranscriptHTML.article(message, links: links, agentName: agentName) {
                htmlParts.append(html)
                snapshot[message.id] = fingerprint(message)
            }
        }
        lastSnapshot = snapshot
        let joined = htmlParts.joined(separator: "\n")
        eval("window.verba.setAll(\(jsString(joined)));")
        // 该会话仍在流式中：历史消息渲染完后重放流式气泡
        if streamStates[conversationID] != nil { replayStream(conversationID: conversationID) }
    }

    func apply(messages: [Message], conversationID: UUID) {
        guard loadedConversationID == conversationID else {
            load(messages: messages, conversationID: conversationID)
            return
        }
        let links = TranscriptHTML.linkMap(messages)
        var seen = Set<UUID>()
        for message in messages where message.status != .generating {
            guard let html = TranscriptHTML.article(message, links: links, agentName: agentName) else { continue }
            seen.insert(message.id)
            let fp = fingerprint(message)
            if lastSnapshot[message.id] != fp {
                eval("window.verba.upsert('\(message.id.uuidString)', \(jsString(html)));")
                lastSnapshot[message.id] = fp
            }
        }
        for id in lastSnapshot.keys where !seen.contains(id) {
            eval("window.verba.remove('\(id.uuidString)');")
            lastSnapshot[id] = nil
        }
        // 顺序校正：确保 DOM 中可见消息顺序与 messages 一致（流式文章保持在末尾）
        let ordered = messages.filter { $0.status != .generating }.map { jsString($0.id.uuidString) }
        eval("window.verba.order([\(ordered.joined(separator: ","))]);")
    }

    // MARK: - 流式

    func streamBegin(id: UUID, conversationID: UUID, start: Date) {
        streamStates[conversationID] = StreamState(id: id, start: start, blocks: [], tail: "")
        sentBlocks[id] = 0
        if conversationID == loadedConversationID {
            emitStreamBegin(id: id, start: start)
        }
    }

    /// 分区渲染：只发送“新增的已完成块”（Markdown HTML）+ 当前尾部文本。
    /// 始终更新缓存；仅当该会话正在显示时才渲染。
    func streamUpdate(id: UUID, blocks: [String], tail: String) {
        guard let key = streamKey(forMessage: id), var state = streamStates[key] else { return }
        state.blocks = blocks
        state.tail = tail
        streamStates[key] = state
        guard key == loadedConversationID else { return }

        let sent = sentBlocks[id] ?? 0
        if blocks.count > sent {
            for block in blocks[sent...] {
                emitStreamBlock(id: id, block: block)
            }
            sentBlocks[id] = blocks.count
        }
        eval("window.verba.streamTail('\(id.uuidString)', \(jsString(tail)));")
    }

    func streamFinalize(id: UUID, message: Message) {
        let key = streamKey(forMessage: id)
        // 仅当该会话正在显示时才定稿；否则切回时由 load 用已提交消息渲染
        if let key, key == loadedConversationID {
            let links = TranscriptHTML.linkMap([message])
            if let html = TranscriptHTML.article(message, links: links, agentName: agentName) {
                eval("window.verba.streamFinalize('\(id.uuidString)', \(jsString(html)));")
                lastSnapshot[id] = fingerprint(message)
            }
        }
        if let key { streamStates[key] = nil }
        sentBlocks[id] = nil
    }

    // MARK: - 流式重建

    private func emitStreamBegin(id: UUID, start: Date) {
        let head = TranscriptHTML.streamingHead(start: start, agentName: agentName)
        eval("window.verba.streamBegin('\(id.uuidString)', \(jsString(head)), true);")
    }

    private func emitStreamBlock(id: UUID, block: String) {
        let html = "<div class=\"md-block\">\(MarkdownHTML.html(block))</div>"
        eval("window.verba.streamBlock('\(id.uuidString)', \(jsString(html)));")
    }

    /// 页面重载/切回后按缓存状态重建流式气泡（历史消息先由 load 渲染）
    private func replayStream(conversationID: UUID) {
        guard let s = streamStates[conversationID] else { return }
        sentBlocks[s.id] = 0
        emitStreamBegin(id: s.id, start: s.start)
        for block in s.blocks { emitStreamBlock(id: s.id, block: block) }
        sentBlocks[s.id] = s.blocks.count
        eval("window.verba.streamTail('\(s.id.uuidString)', \(jsString(s.tail)));")
    }

    /// 按流式消息 id 反查所属会话
    private func streamKey(forMessage id: UUID) -> UUID? {
        streamStates.first(where: { $0.value.id == id })?.key
    }

    // MARK: - 状态 / 滚动 / 主题

    func setStatus(_ text: String?) {
        eval("window.verba.setStatus(\(text.map(jsString) ?? "null"));")
    }

    func scrollToBottom() { eval("window.verba.scrollToBottom();") }
    func setPinned(_ value: Bool) { eval("window.verba.setPinned(\(value ? "true" : "false"));") }

    func refreshTheme() { eval("window.verba.setVars(\(jsString(TranscriptCSS.varsCSS())));") }

    func setStrings() {
        let obj = "{toBottom: \(jsString(L("回到底部"))), copied: \(jsString(L("已复制")))}"
        eval("window.verba.setStrings(\(obj));")
    }

    // MARK: - 辅助

    private func eval(_ js: String) {
        guard isReady else { pendingJS.append(js); return }
        webView?.evaluateJavaScript(js, completionHandler: nil)
    }

    private func jsString(_ s: String) -> String {
        guard let data = try? JSONEncoder().encode(s), let str = String(data: data, encoding: .utf8) else { return "\"\"" }
        return str
    }

    private func fingerprint(_ message: Message) -> String {
        var parts: [String] = []
        parts.append(message.content)
        parts.append(message.status?.rawValue ?? "")
        parts.append(message.toolDetail ?? "")
        parts.append("\(message.toolCalls?.count ?? 0)")
        parts.append(message.reasoning ?? "")
        parts.append("\(message.reasoningTokens ?? -1)")
        parts.append("\(message.duration ?? -1)")
        parts.append("\(message.knowledgeSources?.count ?? 0)")
        parts.append("\(message.knowledgeImages?.count ?? 0)")
        parts.append(message.name ?? "")
        return parts.joined(separator: "\u{1}")
    }
}
