import Foundation

/// Markdown 块级解析（自绘，无第三方）
enum MarkdownBlock {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet([String])
    case ordered([String])
    case quote(String)
    case code(language: String?, content: String)
    case table(header: [String], rows: [[String]])
    case rule

    static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []

        func flushParagraph() {
            guard !paragraph.isEmpty else { return }
            let joined = paragraph.joined(separator: "\n")
            if !joined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append(.paragraph(joined))
            }
            paragraph.removeAll()
        }

        let lines = text.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                flushParagraph()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var buffer: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    buffer.append(lines[i]); i += 1
                }
                if i < lines.count { i += 1 }
                blocks.append(.code(language: lang.isEmpty ? nil : lang, content: buffer.joined(separator: "\n")))
                continue
            }
            if trimmed.isEmpty { flushParagraph(); i += 1; continue }
            if let h = headingLevel(trimmed) {
                flushParagraph(); blocks.append(.heading(level: h.level, text: h.text)); i += 1; continue
            }
            if isRule(trimmed) { flushParagraph(); blocks.append(.rule); i += 1; continue }
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]),
               trimmed.hasPrefix("|") || lines[i + 1].contains("|") {
                flushParagraph()
                let header = parseCells(line)
                var rows: [[String]] = []
                var j = i + 2
                while j < lines.count {
                    let candidate = lines[j]
                    if candidate.trimmingCharacters(in: .whitespaces).isEmpty || !candidate.contains("|") { break }
                    rows.append(parseCells(candidate)); j += 1
                }
                blocks.append(.table(header: header, rows: rows)); i = j; continue
            }
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var buffer: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var content = String(t.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    buffer.append(content); i += 1
                }
                blocks.append(.quote(buffer.joined(separator: "\n"))); continue
            }
            if let item = bulletItem(trimmed) {
                flushParagraph()
                var items = [item]; i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let next = bulletItem(t) { items.append(next); i += 1 }
                    else if t.isEmpty { break }
                    else if lines[i].hasPrefix(" ") || lines[i].hasPrefix("\t") { items[items.count - 1] += " " + t; i += 1 }
                    else { break }
                }
                blocks.append(.bullet(items)); continue
            }
            if let item = orderedItem(trimmed) {
                flushParagraph()
                var items = [item]; i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let next = orderedItem(t) { items.append(next); i += 1 }
                    else if t.isEmpty { break }
                    else if lines[i].hasPrefix(" ") || lines[i].hasPrefix("\t") { items[items.count - 1] += " " + t; i += 1 }
                    else { break }
                }
                blocks.append(.ordered(items)); continue
            }
            paragraph.append(trimmed); i += 1
        }
        flushParagraph()
        return blocks
    }

    static func headingLevel(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        for ch in line { if ch == "#" { level += 1 } else { break } }
        guard (1...6).contains(level) else { return nil }
        let rest = line.dropFirst(level)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        return (level, String(rest).trimmingCharacters(in: .whitespaces))
    }
    static func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let first = compact.first else { return false }
        guard first == "-" || first == "*" || first == "_" else { return false }
        return compact.allSatisfy { $0 == first }
    }
    static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") else { return false }
        return trimmed.allSatisfy { "|-: ".contains($0) }
    }
    static func parseCells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        return s.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
    static func bulletItem(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
    static func orderedItem(_ line: String) -> String? {
        var digits = ""
        var index = line.startIndex
        while index < line.endIndex, line[index].isNumber { digits.append(line[index]); index = line.index(after: index) }
        guard !digits.isEmpty, index < line.endIndex, line[index] == "." else { return nil }
        index = line.index(after: index)
        guard index < line.endIndex, line[index] == " " else { return nil }
        return String(line[line.index(after: index)...]).trimmingCharacters(in: .whitespaces)
    }
}

/// Markdown → HTML
enum MarkdownHTML {
    static func html(_ text: String) -> String {
        let blocks = MarkdownBlock.parse(text)
        return blocks.map(render).joined()
    }

    private static func render(_ block: MarkdownBlock) -> String {
        switch block {
        case .heading(let level, let content):
            let tag = "h\(min(max(level, 1), 4))"
            return "<\(tag)>\(inline(content))</\(tag)>"
        case .paragraph(let content):
            let body = inline(content).replacingOccurrences(of: "\n", with: "<br>")
            return "<p>\(body)</p>"
        case .bullet(let items):
            return "<ul>" + items.map { "<li>\(inline($0))</li>" }.joined() + "</ul>"
        case .ordered(let items):
            return "<ol>" + items.map { "<li>\(inline($0))</li>" }.joined() + "</ol>"
        case .quote(let content):
            return "<blockquote>" + inline(content).replacingOccurrences(of: "\n", with: "<br>") + "</blockquote>"
        case .code(let language, let content):
            let lang = escape(language ?? L("代码"))
            let body = escape(content)
            let copySVG = "<svg viewBox=\"0 0 16 16\"><rect x=\"5.5\" y=\"5.5\" width=\"7\" height=\"7\" rx=\"1.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.3\"/><path d=\"M10.5 5.5V4A1.5 1.5 0 0 0 9 2.5H4A1.5 1.5 0 0 0 2.5 4v5A1.5 1.5 0 0 0 4 10.5h1.5\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"1.3\"/></svg>"
            return """
            <div class="code"><div class="code-head"><span>\(lang)</span><span class="spacer"></span>\
            <button data-act="copy" data-copy="\(attr(content))">\(copySVG)<span class="lbl">\(L("复制"))</span></button></div>\
            <pre><code>\(body)</code></pre></div>
            """
        case .table(let header, let rows):
            let head = "<tr>" + header.map { "<th>\(inline($0))</th>" }.joined() + "</tr>"
            let body = rows.map { r in "<tr>" + r.map { "<td>\(inline($0))</td>" }.joined() + "</tr>" }.joined()
            return "<table><thead>\(head)</thead><tbody>\(body)</tbody></table>"
        case .rule:
            return "<hr>"
        }
    }

    /// 行内：code / bold / italic / strike / link
    static func inline(_ text: String) -> String {
        // 按反引号切分，隔离行内代码
        var out = ""
        let parts = text.components(separatedBy: "`")
        for (index, part) in parts.enumerated() {
            if index % 2 == 1 {
                out += "<code class=\"inline\">\(escape(part))</code>"
            } else {
                out += inlineNoCode(part)
            }
        }
        return out
    }

    private static func inlineNoCode(_ text: String) -> String {
        var s = escape(text)
        s = replaceImages(s)
        s = replace(s, pattern: "\\*\\*([^*]+)\\*\\*", template: "<strong>$1</strong>")
        s = replace(s, pattern: "__([^_]+)__", template: "<strong>$1</strong>")
        s = replace(s, pattern: "~~([^~]+)~~", template: "<del>$1</del>")
        s = replace(s, pattern: "(?<![*\\w])\\*([^*]+)\\*(?!\\w)", template: "<em>$1</em>")
        s = replace(s, pattern: "\\[([^\\]]+)\\]\\(([^)]+)\\)", template: "<a href=\"$2\">$1</a>")
        return s
    }

    /// 把 `![alt](url)` 渲染为内联图片；本地路径转为 verba-file:// 供 WKWebView 加载
    private static func replaceImages(_ s: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "!\\[([^\\]]*)\\]\\(([^)]+)\\)") else { return s }
        let source = s as NSString
        let matches = re.matches(in: s, range: NSRange(location: 0, length: source.length))
        guard !matches.isEmpty else { return s }
        var result = s
        for m in matches.reversed() {
            let alt = source.substring(with: m.range(at: 1))
            let raw = source.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            let src = imageSrc(raw)
            let img = "<img class=\"mdimg\" src=\"\(attr(src))\" alt=\"\(attr(alt))\">"
            if let r = Range(m.range, in: result) {
                result.replaceSubrange(r, with: img)
            }
        }
        return result
    }

    /// 图片地址归一化：网络地址与 verba-file:// 原样，其余按本地路径加 scheme
    static func imageSrc(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("verba-file://") {
            return raw
        }
        let encoded = raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
        return "verba-file://" + encoded
    }

    private static func replace(_ s: String, pattern: String, template: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        return re.stringByReplacingMatches(in: s, range: range, withTemplate: template)
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// 属性值转义（用于 data-copy 等）
    static func attr(_ text: String) -> String {
        escape(text).replacingOccurrences(of: "\"", with: "&quot;")
    }
}
