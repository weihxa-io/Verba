import Foundation
import PDFKit
import CoreServices

/// 文档文本提取（无第三方库）：PDF / Word / Excel / PPT 等。
/// 仅供 `FileContentLoader` 调用；仅读，不写。
enum DocumentTextExtractor {
    /// 以文档方式处理的扩展名（小写，不含点）
    static let documentExtensions: Set<String> = [
        "pdf", "doc", "docx", "rtf", "odt", "wordml",
        "xlsx", "pptx", "xls", "ppt",
        "pages", "numbers", "keynote"
    ]

    static func isDocument(_ url: URL) -> Bool {
        documentExtensions.contains(url.pathExtension.lowercased())
    }

    enum ExtractError: LocalizedError {
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .failed(let m): return String(format: L("文档提取失败：%@"), m)
            }
        }
    }

    /// 提取文本；失败抛出可读错误
    static func extract(from url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        let text: String
        switch ext {
        case "pdf":
            text = try extractPDF(url)
        case "doc", "docx", "rtf", "odt", "wordml":
            text = try extractViaTextutil(url)
        case "xlsx":
            text = try extractXLSX(url)
        case "pptx":
            text = try extractPPTX(url)
        default:
            text = spotlightText(url) ?? ""
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FileContentLoader.LoadError.empty
        }
        return text
    }

    // MARK: - PDF

    private static func extractPDF(_ url: URL) throws -> String {
        guard let doc = PDFDocument(url: url) else {
            throw ExtractError.failed(L("无法解析 PDF"))
        }
        var out = ""
        for i in 0..<doc.pageCount {
            if let page = doc.page(at: i), let s = page.string, !s.isEmpty {
                out += s
                out += "\n"
            }
        }
        return out
    }

    // MARK: - Word（textutil）

    private static func extractViaTextutil(_ url: URL) throws -> String {
        let data = try runProcess("/usr/bin/textutil", ["-convert", "txt", "-stdout", "--", url.path])
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Excel（xlsx = zip + XML）

    private static func extractXLSX(_ url: URL) throws -> String {
        let sharedData = (try? unzipEntry(url, "xl/sharedStrings.xml")) ?? Data()
        let shared = parseSharedStrings(sharedData)
        var out = ""
        var n = 1
        while n <= 100 {
            guard let sheet = try? unzipEntry(url, "xl/worksheets/sheet\(n).xml"), !sheet.isEmpty else { break }
            out += parseSheet(sheet, sharedStrings: shared)
            out += "\n"
            n += 1
        }
        if out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // 非标准结构：兜底 Spotlight
            out = spotlightText(url) ?? ""
        }
        return out
    }

    private static func parseSharedStrings(_ data: Data) -> [String] {
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        return matches(#"<t[^>]*>(.*?)</t>"#, in: text).map(xmlUnescape)
    }

    private static func parseSheet(_ data: Data, sharedStrings: [String]) -> String {
        guard let xml = String(data: data, encoding: .utf8) else { return "" }
        var lines: [String] = []
        for row in matches(#"<row[^>]*>(.*?)</row>"#, in: xml) {
            var cells: [String] = []
            for cell in matches(#"(<c\b[^>]*?(?:/>|>.*?</c>))"#, in: row) {
                cells.append(cellValue(cell, sharedStrings: sharedStrings))
            }
            lines.append(cells.joined(separator: "\t"))
        }
        return lines.joined(separator: "\n")
    }

    private static func cellValue(_ cell: String, sharedStrings: [String]) -> String {
        let isShared = cell.range(of: #"t="s""#, options: .regularExpression) != nil ||
                       cell.range(of: #"t='s'"#, options: .regularExpression) != nil
        if let t = matches(#"<t[^>]*>(.*?)</t>"#, in: cell).first {
            return xmlUnescape(t)
        }
        if let v = matches(#"<v[^>]*>(.*?)</v>"#, in: cell).first {
            let raw = xmlUnescape(v).trimmingCharacters(in: .whitespaces)
            if isShared, let idx = Int(raw), sharedStrings.indices.contains(idx) {
                return sharedStrings[idx]
            }
            return raw
        }
        return ""
    }

    // MARK: - PPT（pptx = zip + XML）

    private static func extractPPTX(_ url: URL) throws -> String {
        var out = ""
        var n = 1
        while n <= 500 {
            guard let slide = try? unzipEntry(url, "ppt/slides/slide\(n).xml"), !slide.isEmpty else { break }
            if let xml = String(data: slide, encoding: .utf8) {
                let texts = matches(#"<a:t>(.*?)</a:t>"#, in: xml).map(xmlUnescape)
                if !texts.isEmpty { out += texts.joined(separator: " ") + "\n" }
            }
            n += 1
        }
        if out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            out = spotlightText(url) ?? ""
        }
        return out
    }

    // MARK: - Spotlight 兜底（xls/ppt/pages/numbers/keynote 等）

    private static func spotlightText(_ url: URL) -> String? {
        guard let item = MDItemCreate(nil, url.path as CFString) else { return nil }
        guard let value = MDItemCopyAttribute(item, kMDItemTextContent as CFString) else { return nil }
        return value as? String
    }

    // MARK: - 工具

    private static func runProcess(_ launchPath: String, _ args: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = args
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw ExtractError.failed(error.localizedDescription)
        }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return data
    }

    private static func unzipEntry(_ url: URL, _ entry: String) throws -> Data {
        try runProcess("/usr/bin/unzip", ["-p", url.path, entry])
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            m.numberOfRanges > 1 ? ns.substring(with: m.range(at: 1)) : nil
        }
    }

    private static func xmlUnescape(_ s: String) -> String {
        s.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
