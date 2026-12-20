import Foundation

/// `Message` → 会话 HTML（供 WKWebView 渲染）
enum TranscriptHTML {
    /// 消息关联：来源 / 被派生
    struct LinkInfo {
        var derivedFrom: UUID?
        var fromLabel: String?
        var derivedChild: UUID?
        var childLabel: String?
    }

    static func linkMap(_ messages: [Message]) -> [UUID: LinkInfo] {
        var map: [UUID: LinkInfo] = [:]
        for m in messages {
            guard let from = m.derivedFromMessageID, let d = m.derivation else { continue }
            var selfInfo = map[m.id] ?? LinkInfo()
            selfInfo.derivedFrom = from
            selfInfo.fromLabel = String(format: L("%@自上方消息"), d.displayName)
            map[m.id] = selfInfo

            var parentInfo = map[from] ?? LinkInfo()
            parentInfo.derivedChild = m.id
            parentInfo.childLabel = String(format: L("已被%@"), d.displayName)
            map[from] = parentInfo
        }
        return map
    }

    static func transcriptHTML(_ messages: [Message]) -> String {
        let links = linkMap(messages)
        return messages.compactMap { article($0, links: links) }.joined(separator: "\n")
    }

    static func article(_ message: Message, links: [UUID: LinkInfo], agentName: String? = nil) -> String? {
        let link = links[message.id]
        switch message.role {
        case .user:
            return userArticle(message, link: link)
        case .assistant:
            let hasContent = !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasReasoning = !(message.reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasKnowledge = !(message.knowledgeSources?.isEmpty ?? true)
            if !hasContent && !hasReasoning && !hasKnowledge && !(message.toolCalls?.isEmpty ?? true) {
                return nil
            }
            return assistantArticle(message, link: link, agentName: agentName)
        case .tool:
            guard ToolPresentation.isShown(message.name) else { return nil }
            return toolArticle(message)
        case .system:
            return nil
        }
    }

    // MARK: - 用户

    private static func userArticle(_ message: Message, link: LinkInfo?) -> String {
        let id = message.id.uuidString
        var actions = ico("copy", act: "copy", extra: "data-copy=\"\(MarkdownHTML.attr(message.content))\"", label: L("复制"))
        actions += ico("edit", act: "edit", extra: "data-id=\"\(id)\"", label: L("编辑"))
        actions += ico("retry", act: "retry", extra: "data-id=\"\(id)\"", label: L("重答"))
        var html = "<article class=\"msg user\" data-id=\"\(id)\">"
        html += "<div class=\"bubble\">\(MarkdownHTML.escape(message.content))</div>"
        html += "<div class=\"footer\"><div class=\"toolbar\">\(actions)</div>\(derivedHTML(link))</div>"
        html += "</article>"
        return html
    }

    // MARK: - 助手

    private static func assistantArticle(_ message: Message, link: LinkInfo?, agentName: String?) -> String {
        let id = message.id.uuidString
        var toolbar = ico("copy", act: "copy", extra: "data-copy=\"\(MarkdownHTML.attr(message.content))\"", label: L("复制"))
        if message.traceRunID != nil {
            toolbar += ico("trace", act: "trace", extra: "data-id=\"\(id)\"", label: L("运行详情"))
        }
        var head = "<div class=\"head\"><img class=\"logo\" src=\"logo.png\" alt=\"\">"
        head += "<span class=\"brand\">\(MarkdownHTML.escape(toolText("知言", "Verba")))</span>"
        if let agentName, !agentName.isEmpty {
            head += " · <span class=\"agent\">\(MarkdownHTML.escape(agentName))</span>"
        }
        head += " · <time>\(timeString(message.createdAt))</time>"
        if let duration = message.duration {
            head += " · \(L("用时")) \(String(format: "%.1f", duration))s"
        }
        head += "<div class=\"toolbar\">\(toolbar)</div></div>"

        var body = ""
        body += reasoningHTML(message)
        body += knowledgeHTML(message)
        if !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body += "<div class=\"body\">\(MarkdownHTML.html(message.content))</div>"
        }
        let derived = derivedHTML(link)
        let footer = derived.isEmpty ? "" : "<div class=\"footer\">\(derived)</div>"
        return "<article class=\"msg assistant\" data-id=\"\(id)\">\(head)\(body)\(footer)</article>"
    }

    static func streamingHead(start: Date, agentName: String? = nil) -> String {
        let agent = (agentName?.isEmpty == false) ? " · <span class=\"agent\">\(MarkdownHTML.escape(agentName!))</span>" : ""
        return """
        <div class="head"><img class="logo" src="logo.png" alt=""><span class="brand">\(MarkdownHTML.escape(toolText("知言", "Verba")))</span>\(agent) · <time>\(timeString(start))</time> · \(L("用时")) <span data-elapsed-start="\(Int(start.timeIntervalSince1970 * 1000))">0.0s</span></div>
        """
    }

    // MARK: - 工具卡片

    private static func toolArticle(_ message: Message) -> String {
        let title = ToolPresentation.displayName(message.name)
        let detail = message.toolDetail ?? message.content

        // 图片生成：解析出所有图片，渲染成网格（与知识库命中图一致的展示 + 点击轮播）
        let refs = imageRefs(in: detail)
        if message.name == "generate_image", !refs.isEmpty {
            var grid = "<div class=\"kb\"><div class=\"kb-grid\">"
            for ref in refs {
                grid += "<img class=\"kb-img\" src=\"\(src(for: ref))\" data-ref=\"\(MarkdownHTML.attr(ref))\" alt=\"\">"
            }
            grid += "</div></div>"
            let summary = refs.count > 1 ? String(format: L("已生成 %d 张图片"), refs.count) : L("已生成 1 张图片")
            let card = """
            <details class="toolcard" open><summary>\(MarkdownHTML.escape(title))<span class="spacer"></span>\(MarkdownHTML.escape(summary))</summary>\
            \(grid)</details>
            """
            return "<article class=\"msg tool\" data-id=\"\(message.id.uuidString)\">\(card)</article>"
        }

        let summary = summaryLine(detail)
        let bodyHTML = "<pre class=\"tool-detail\">\(diffLike(detail) ? colorized(detail) : MarkdownHTML.escape(detail))</pre>"
        let card = """
        <details class="toolcard"><summary>\(MarkdownHTML.escape(title))<span class="spacer"></span>\(MarkdownHTML.escape(summary))</summary>\
        \(bodyHTML)</details>
        """
        return "<article class=\"msg tool\" data-id=\"\(message.id.uuidString)\">\(card)</article>"
    }

    /// 从 markdown 内容中解析出所有图片引用（本地绝对路径或 http 地址）
    private static func imageRefs(in content: String) -> [String] {
        guard content.contains("!["),
              let re = try? NSRegularExpression(pattern: "!\\[[^\\]]*\\]\\(([^)]+)\\)") else { return [] }
        let ns = content as NSString
        return re.matches(in: content, range: NSRange(location: 0, length: ns.length)).map { m in
            var raw = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if raw.hasPrefix("verba-file://") {
                raw = String(raw.dropFirst("verba-file://".count))
                raw = raw.removingPercentEncoding ?? raw
            }
            return raw
        }
    }

    // MARK: - 思考过程

    private static func reasoningHTML(_ message: Message) -> String {
        guard let reasoning = message.reasoning,
              !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        var label = L("思考过程")
        if let tokens = message.reasoningTokens { label += " · \(tokens) tokens" }
        return "<details class=\"reasoning\"><summary>\(label)</summary><div class=\"reason-text\">\(MarkdownHTML.escape(reasoning))</div></details>"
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
                html += "<img class=\"kb-img\" src=\"\(src(for: ref))\" data-ref=\"\(MarkdownHTML.attr(ref))\" alt=\"\">"
            }
            html += "</div>"
        }
        html += "</div>"
        return html
    }

    // MARK: - 关联标注

    private static func derivedHTML(_ link: LinkInfo?) -> String {
        guard let link else { return "" }
        var html = ""
        if let from = link.derivedFrom, let label = link.fromLabel {
            html += "<button class=\"derived\" data-jump=\"\(from.uuidString)\">\(svg("up"))\(MarkdownHTML.escape(label))</button>"
        }
        if let child = link.derivedChild, let label = link.childLabel {
            html += "<button class=\"derived\" data-jump=\"\(child.uuidString)\">\(MarkdownHTML.escape(label))\(svg("down"))</button>"
        }
        return html
    }

    // MARK: - 辅助

    private static func src(for ref: String) -> String {
        if ref.lowercased().hasPrefix("http://") || ref.lowercased().hasPrefix("https://") { return ref }
        let encoded = ref.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ref
        return "verba-file://" + encoded
    }

    private static func ico(_ name: String, act: String, extra: String, label: String) -> String {
        "<button class=\"ico\" data-act=\"\(act)\" \(extra)>\(svg(name))<span class=\"lbl\">\(MarkdownHTML.escape(label))</span></button>"
    }

    private static func svg(_ name: String) -> String {
        switch name {
        case "copy":
            return "<svg viewBox=\"0 0 16 16\"><rect x=\"5.5\" y=\"5.5\" width=\"7\" height=\"7\" rx=\"1.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.3\"/><path d=\"M10.5 5.5V4A1.5 1.5 0 0 0 9 2.5H4A1.5 1.5 0 0 0 2.5 4v5A1.5 1.5 0 0 0 4 10.5h1.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.3\"/></svg>"
        case "retry":
            return "<svg viewBox=\"0 0 16 16\"><path d=\"M13 8a5 5 0 1 1-1.6-3.7\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"round\"/><path d=\"M13.2 2.6V6h-3.4\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.5\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/></svg>"
        case "edit":
            return "<svg viewBox=\"0 0 16 16\"><path d=\"M11.4 2.6l2 2L6 12l-3 1 1-3z\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.3\" stroke-linejoin=\"round\"/></svg>"
        case "trace":
            return "<svg viewBox=\"0 0 16 16\"><circle cx=\"8\" cy=\"8\" r=\"6\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.3\"/><path d=\"M8 4.5V8l2.5 1.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.3\" stroke-linecap=\"round\"/></svg>"
        case "up":
            return "<svg viewBox=\"0 0 16 16\"><path d=\"M8 12V5M4.5 8.5L8 5l3.5 3.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.6\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/></svg>"
        case "down":
            return "<svg viewBox=\"0 0 16 16\"><path d=\"M8 4v7M4.5 7.5L8 11l3.5-3.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.6\" stroke-linecap=\"round\" stroke-linejoin=\"round\"/></svg>"
        default:
            return ""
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
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()

    static func timeString(_ date: Date) -> String { timeFormatter.string(from: date) }
}
