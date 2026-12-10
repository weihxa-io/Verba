import Foundation

/// `Message` → 会话 HTML（供 WKWebView 渲染）
enum TranscriptHTML {
    static func transcriptHTML(_ messages: [Message]) -> String {
        messages.compactMap(article).joined(separator: "\n")
    }

    /// 单条消息 → `<article>`
    static func article(_ message: Message) -> String? {
        switch message.role {
        case .user:
            return userArticle(message)
        case .assistant:
            let hasContent = !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasReasoning = !(message.reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasKnowledge = !(message.knowledgeSources?.isEmpty ?? true)
            // 中间态（决定调用工具但尚无正文/推理）不渲染
            if !hasContent && !hasReasoning && !hasKnowledge && !(message.toolCalls?.isEmpty ?? true) {
                return nil
            }
            return assistantArticle(message)
        case .tool:
            guard ToolPresentation.isShown(message.name) else { return nil }
            return toolArticle(message)
        case .system:
            return nil
        }
    }

    // MARK: - 用户

    private static func userArticle(_ message: Message) -> String {
        let head = """
        <div class="head user-head"><span class="spacer"></span><div class="toolbar">\
        <button data-act="copy" data-copy="\(MarkdownHTML.attr(message.content))" title="复制">复制</button>\
        <button data-act="edit" data-id="\(message.id.uuidString)" title="编辑">编辑</button>\
        <button data-act="retry" data-id="\(message.id.uuidString)" title="重新回答">重答</button>\
        </div></div>
        """
        let bubble = "<div class=\"bubble\">\(MarkdownHTML.escape(message.content))</div>"
        return "<article class=\"msg user\" data-id=\"\(message.id.uuidString)\">\(head)\(bubble)</article>"
    }

    // MARK: - 助手

    private static func assistantArticle(_ message: Message) -> String {
        var toolbar = "<button data-act=\"copy\" data-copy=\"\(MarkdownHTML.attr(message.content))\" title=\"复制\">复制</button>"
        if message.traceRunID != nil {
            toolbar += "<button data-act=\"trace\" data-id=\"\(message.id.uuidString)\" title=\"运行详情\">运行详情</button>"
        }
        var head = "<div class=\"head\">Verba"
        head += " · <time>\(timeString(message.createdAt))</time>"
        if let duration = message.duration {
            head += " · 用时 \(String(format: "%.1f", duration))s"
        }
        head += "<span class=\"spacer\"></span><div class=\"toolbar\">\(toolbar)</div></div>"

        var body = ""
        body += reasoningHTML(message)
        body += knowledgeHTML(message)
        if !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body += "<div class=\"body\">\(MarkdownHTML.html(message.content))</div>"
        }
        return "<article class=\"msg assistant\" data-id=\"\(message.id.uuidString)\">\(head)\(body)</article>"
    }

    /// 流式占位消息（生成开始时的头 + 占位/光标容器）
    static func streamingHead(start: Date) -> String {
        """
        <div class="head">Verba · <time>\(timeString(start))</time> · 用时 <span data-elapsed-start="\(Int(start.timeIntervalSince1970 * 1000))">0.0s</span><span class="spacer"></span></div>
        """
    }

    // MARK: - 工具卡片

    private static func toolArticle(_ message: Message) -> String {
        let title = ToolPresentation.displayName(message.name)
        let icon = icon(for: message.name)
        let detail = message.toolDetail ?? message.content
        let summary = summaryLine(detail)
        let detailHTML = diffLike(detail) ? colorized(detail) : MarkdownHTML.escape(detail)
        let head = """
        <div class="head">\(icon) \(MarkdownHTML.escape(title)) · \(MarkdownHTML.escape(summary))<span class="spacer"></span></div>
        """
        let card = """
        <details class="toolcard"><summary>\(icon) \(MarkdownHTML.escape(title))<span class="spacer"></span>\(MarkdownHTML.escape(summary))</summary>\
        <pre class="tool-detail">\(detailHTML)</pre></details>
        """
        return "<article class=\"msg tool\" data-id=\"\(message.id.uuidString)\">\(head)\(card)</article>"
    }

    // MARK: - 思考过程

    private static func reasoningHTML(_ message: Message) -> String {
        guard let reasoning = message.reasoning,
              !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        var label = "思考过程"
        if let tokens = message.reasoningTokens { label += " · \(tokens) tokens" }
        return "<details class=\"reasoning\"><summary>🧠 \(L(label))</summary><div class=\"reason-text\">\(MarkdownHTML.escape(reasoning))</div></details>"
    }

    // MARK: - 知识库命中

    private static func knowledgeHTML(_ message: Message) -> String {
        guard let sources = message.knowledgeSources, !sources.isEmpty else { return "" }
        let names = message.knowledgeSourceNames
        var html = "<div class=\"kb\"><div class=\"kb-title\">📚 \(String(format: L("知识库命中 · %d 篇"), sources.count))</div>"
        for (index, path) in sources.enumerated() {
            let isNote = path.hasPrefix("note://")
            let name = (names != nil && index < names!.count) ? names![index] : URL(fileURLWithPath: path).lastPathComponent
            if isNote {
                html += "<span class=\"kb-file note\">\(MarkdownHTML.escape(name))</span>"
            } else {
                html += "<span class=\"kb-file\" data-act=\"reveal\" data-path=\"\(MarkdownHTML.attr(path))\">\(MarkdownHTML.escape(name))</span>"
            }
        }
        if let images = message.knowledgeImages, !images.isEmpty {
            html += "<div class=\"kb-grid\">"
            for ref in images {
                html += "<img class=\"kb-img\" src=\"\(src(for: ref))\" alt=\"\">"
            }
            html += "</div>"
        }
        html += "</div>"
        return html
    }

    // MARK: - 辅助

    private static func src(for ref: String) -> String {
        if ref.lowercased().hasPrefix("http://") || ref.lowercased().hasPrefix("https://") { return ref }
        let encoded = ref.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ref
        return "verba-file://" + encoded
    }

    private static func icon(for name: String?) -> String {
        switch name {
        case "edit_file", "write_file": return "✏️"
        case "delete_file": return "🗑️"
        case "run_command", "run_task": return "▸"
        case "git_status", "git_diff": return "⎇"
        case "save_to_knowledge": return "📚"
        default: return "🔧"
        }
    }

    private static func summaryLine(_ text: String) -> String {
        let line = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? text
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.count > 80 ? String(trimmed.prefix(80)) + "…" : trimmed
    }

    private static func diffLike(_ text: String) -> Bool {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("+ ") || line.hasPrefix("- ") || line.hasPrefix("@@") { return true }
        }
        return false
    }

    private static func colorized(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let s = String(line)
            if s.hasPrefix("+ ") { return "<span class=\"diff-add\">\(MarkdownHTML.escape(s))</span>" }
            if s.hasPrefix("- ") { return "<span class=\"diff-del\">\(MarkdownHTML.escape(s))</span>" }
            if s.hasPrefix("@@") { return "<span class=\"diff-ctx\">\(MarkdownHTML.escape(s))</span>" }
            return MarkdownHTML.escape(s)
        }.joined(separator: "\n")
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    static func timeString(_ date: Date) -> String { timeFormatter.string(from: date) }
}
