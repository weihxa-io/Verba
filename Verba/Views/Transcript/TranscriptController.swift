import WebKit

/// 会话 WebView 的驱动：把 `[Message]` 差异化为 JS 调用，并处理流式。
@MainActor
final class TranscriptController: ObservableObject {
    static let shared = TranscriptController()
    private init() {}

    private weak var webView: WKWebView?
    private var lastSnapshot: [UUID: String] = [:]
    private var streamingID: UUID?
    private var loadedConversationID: UUID?

    func attach(_ webView: WKWebView) {
        self.webView = webView
        refreshTheme()
    }

    // MARK: - 整段 / 增量

    func load(messages: [Message], conversationID: UUID) {
        loadedConversationID = conversationID
        lastSnapshot = [:]
        streamingID = nil
        var snapshot: [UUID: String] = [:]
        var htmlParts: [String] = []
        for message in messages where message.status != .generating {
            if let html = TranscriptHTML.article(message) {
                htmlParts.append(html)
                snapshot[message.id] = fingerprint(message)
            }
        }
        lastSnapshot = snapshot
        let joined = htmlParts.joined(separator: "\n")
        eval("window.verba.setAll(\(jsString(joined)));")
    }

    func apply(messages: [Message], conversationID: UUID) {
        guard loadedConversationID == conversationID else {
            load(messages: messages, conversationID: conversationID)
            return
        }
        var seen = Set<UUID>()
        for message in messages where message.status != .generating {
            guard let html = TranscriptHTML.article(message) else { continue }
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
    }

    // MARK: - 流式

    func streamBegin(id: UUID, start: Date) {
        streamingID = id
        let head = TranscriptHTML.streamingHead(start: start)
        eval("window.verba.streamBegin('\(id.uuidString)', \(jsString(head)), false);")
    }

    func streamAppend(id: UUID, text: String) {
        guard streamingID == id, !text.isEmpty else { return }
        eval("window.verba.streamAppend('\(id.uuidString)', \(jsString(text)));")
    }

    func streamFinalize(id: UUID, message: Message) {
        if let html = TranscriptHTML.article(message) {
            eval("window.verba.streamFinalize('\(id.uuidString)', \(jsString(html)));")
            lastSnapshot[id] = fingerprint(message)
        }
        if streamingID == id { streamingID = nil }
    }

    // MARK: - 状态 / 滚动 / 主题

    func setStatus(_ text: String?) {
        eval("window.verba.setStatus(\(text.map(jsString) ?? "null"));")
    }

    func scrollToBottom() { eval("window.verba.scrollToBottom();") }
    func setPinned(_ value: Bool) { eval("window.verba.setPinned(\(value ? "true" : "false"));") }

    func refreshTheme() { eval("window.verba.setVars(\(jsString(TranscriptCSS.varsCSS())));") }

    // MARK: - 辅助

    private func eval(_ js: String) {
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
