import SwiftUI

/// Markdown 块级解析结果（原生渲染，不依赖 MarkdownUI）
enum MarkdownBlock {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet([String])
    case ordered([String])
    case quote(String)
    case code(language: String?, content: String)
    case table(header: [String], rows: [[String]])
    case rule

    /// 逐行解析常见 Markdown 语法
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

            // 围栏代码块
            if trimmed.hasPrefix("```") {
                flushParagraph()
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var buffer: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    buffer.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 } // 跳过结束围栏
                blocks.append(.code(language: lang.isEmpty ? nil : lang,
                                    content: buffer.joined(separator: "\n")))
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            if let heading = headingLevel(trimmed) {
                flushParagraph()
                blocks.append(.heading(level: heading.level, text: heading.text))
                i += 1
                continue
            }

            if isRule(trimmed) {
                flushParagraph()
                blocks.append(.rule)
                i += 1
                continue
            }

            // 表格：当前行含 |，下一行是分隔行
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]),
               trimmed.hasPrefix("|") || lines[i + 1].contains("|") {
                flushParagraph()
                let header = parseCells(line)
                var rows: [[String]] = []
                var j = i + 2
                while j < lines.count {
                    let candidate = lines[j]
                    if candidate.trimmingCharacters(in: .whitespaces).isEmpty || !candidate.contains("|") { break }
                    rows.append(parseCells(candidate))
                    j += 1
                }
                blocks.append(.table(header: header, rows: rows))
                i = j
                continue
            }

            // 引用块
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var buffer: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var content = String(t.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    buffer.append(content)
                    i += 1
                }
                blocks.append(.quote(buffer.joined(separator: "\n")))
                continue
            }

            // 无序列表
            if let item = bulletItem(trimmed) {
                flushParagraph()
                var items = [item]
                i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let next = bulletItem(t) { items.append(next); i += 1 }
                    else if t.isEmpty { break }
                    else if lines[i].hasPrefix(" ") || lines[i].hasPrefix("\t") {
                        items[items.count - 1] += " " + t; i += 1
                    } else { break }
                }
                blocks.append(.bullet(items))
                continue
            }

            // 有序列表
            if let item = orderedItem(trimmed) {
                flushParagraph()
                var items = [item]
                i += 1
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let next = orderedItem(t) { items.append(next); i += 1 }
                    else if t.isEmpty { break }
                    else if lines[i].hasPrefix(" ") || lines[i].hasPrefix("\t") {
                        items[items.count - 1] += " " + t; i += 1
                    } else { break }
                }
                blocks.append(.ordered(items))
                continue
            }

            paragraph.append(trimmed)
            i += 1
        }
        flushParagraph()
        return blocks
    }

    // MARK: - 解析辅助

    private static func headingLevel(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        for ch in line {
            if ch == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level) else { return nil }
        let rest = line.dropFirst(level)
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        return (level, String(rest).trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ line: String) -> Bool {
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

    private static func bulletItem(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return String(line.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private static func orderedItem(_ line: String) -> String? {
        var digits = ""
        var index = line.startIndex
        while index < line.endIndex, line[index].isNumber {
            digits.append(line[index])
            index = line.index(after: index)
        }
        guard !digits.isEmpty, index < line.endIndex, line[index] == "." else { return nil }
        index = line.index(after: index)
        guard index < line.endIndex, line[index] == " " else { return nil }
        return String(line[line.index(after: index)...]).trimmingCharacters(in: .whitespaces)
    }
}

/// 原生 Markdown 渲染：块级用 SwiftUI 基本视图，行内用 AttributedString。
/// 相比 MarkdownUI 更轻，滚动时不卡顿。Equatable 以便在流式分块中跳过未变块的重渲染。
struct MarkdownText: View, Equatable {
    let text: String

    static func == (lhs: MarkdownText, rhs: MarkdownText) -> Bool {
        lhs.text == rhs.text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.markdownBlockGap) {
            ForEach(Array(MarkdownCache.blocks(for: text).enumerated()), id: \.offset) { _, block in
                render(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func render(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let content):
            Text(Self.styledInline(content))
                .font(Self.headingFont(level))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, level <= 3 ? AppTheme.Spacing.markdownHeadingTop : 4)
        case .paragraph(let content):
            Text(Self.styledInline(content))
                .font(AppTheme.Typography.body)
                .lineSpacing(AppTheme.Typography.lineSpacing)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        case .bullet(let items):
            list(items, ordered: false)
        case .ordered(let items):
            list(items, ordered: true)
        case .quote(let content):
            HStack(alignment: .top, spacing: 8) {
                Rectangle()
                    .fill(AppTheme.Colors.assistantAccent)
                    .frame(width: 2)
                Text(Self.styledInline(content))
                    .font(AppTheme.Typography.quote)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineSpacing(AppTheme.Typography.lineSpacing)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let language, let content):
            CodeBlockView(language: language, code: content)
        case .table(let header, let rows):
            MarkdownTableView(header: header, rows: rows)
        case .rule:
            Rectangle()
                .fill(AppTheme.Colors.separator)
                .frame(height: 1)
                .frame(maxWidth: .infinity)
        }
    }

    private func list(_ items: [String], ordered: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(ordered ? "\(index + 1)." : "•")
                        .font(AppTheme.Typography.body)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .frame(minWidth: ordered ? 18 : 10, alignment: .trailing)
                    Text(Self.styledInline(item))
                        .font(AppTheme.Typography.body)
                        .lineSpacing(AppTheme.Typography.lineSpacing)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return AppTheme.Typography.heading1
        case 2: return AppTheme.Typography.heading2
        case 3: return AppTheme.Typography.heading3
        default: return AppTheme.Typography.heading4
        }
    }

    /// 行内 Markdown：粗体/斜体/行内代码/链接等（带缓存）
    static func styledInline(_ string: String) -> AttributedString {
        MarkdownCache.inline(string)
    }

    /// 实际构造行内属性串（供缓存调用）
    static func makeInline(_ string: String) -> AttributedString {
        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace
        var attributed = (try? AttributedString(markdown: wrapLongTokens(string), options: options))
            ?? AttributedString(string)
        for run in attributed.runs where run.inlinePresentationIntent?.contains(.code) == true {
            attributed[run.range].font = AppTheme.Typography.inlineCode
        }
        return attributed
    }

    /// 为超长且不可断行的片段插入零宽空格，避免 `Text` 无法换行而被右侧裁切。
    /// 跳过行内代码与链接目标（`](...)`），以免破坏其语义。
    static func wrapLongTokens(_ string: String, maxRun: Int = 30) -> String {
        guard string.count > maxRun else { return string }
        var output = ""
        var run = ""
        var inCode = false
        var linkParenDepth = 0

        func flushRun() {
            guard !run.isEmpty else { return }
            if run.count > maxRun && !inCode && linkParenDepth == 0 {
                var chunk = ""
                var counter = 0
                for ch in run {
                    if counter == maxRun {
                        chunk.append("\u{200B}")
                        counter = 0
                    }
                    chunk.append(ch)
                    counter += 1
                }
                output += chunk
            } else {
                output += run
            }
            run = ""
        }

        for ch in string {
            if ch == "`" {
                flushRun()
                inCode.toggle()
                output.append(ch)
                continue
            }
            if inCode {
                output.append(ch)
                continue
            }
            if ch == "(" && output.hasSuffix("]") {
                flushRun()
                linkParenDepth += 1
                output.append(ch)
                continue
            }
            if ch == ")" && linkParenDepth > 0 {
                flushRun()
                linkParenDepth -= 1
                output.append(ch)
                continue
            }
            if ch == " " || ch == "\n" || ch == "\t" {
                flushRun()
                output.append(ch)
            } else {
                run.append(ch)
            }
        }
        flushRun()
        return output
    }
}

/// 自绘 Markdown 表格：等宽列、单元格自动换行、宽度随容器变化
struct MarkdownTableView: View {
    let header: [String]
    let rows: [[String]]

    private var columnCount: Int {
        max(header.count, rows.map(\.count).max() ?? 0, 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            row(header, isHeader: true)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, cells in
                Rectangle()
                    .fill(AppTheme.Colors.separator)
                    .frame(height: 1)
                row(cells, isHeader: false)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Radius.codeCornerRadius)
                .strokeBorder(AppTheme.Colors.separator, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.codeCornerRadius))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ cells: [String], isHeader: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(0..<columnCount, id: \.self) { column in
                cell(cells.indices.contains(column) ? cells[column] : "",
                     isHeader: isHeader,
                     column: column)
            }
        }
        .background(isHeader ? AppTheme.Colors.codeBlockBackground : Color.clear)
    }

    private func cell(_ text: String, isHeader: Bool, column: Int) -> some View {
        Text(MarkdownText.styledInline(text))
            .font(AppTheme.Typography.small)
            .fontWeight(isHeader ? .semibold : .regular)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .overlay(alignment: .leading) {
                if column > 0 {
                    Rectangle()
                        .fill(AppTheme.Colors.separator)
                        .frame(width: 1)
                }
            }
    }
}
