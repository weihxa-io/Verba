import Foundation
import UniformTypeIdentifiers

/// 读取文件内容为文本；支持纯文本/代码等文本类文件，以及 PDF / Word / Excel / PPT 等文档（提取文本）。
enum FileContentLoader {
    /// 支持的扩展名（小写，不含点）
    private static let supportedExtensions: Set<String> = [
        "txt", "text", "md", "markdown", "json", "json5", "csv", "tsv",
        "xml", "yaml", "yml", "toml", "ini", "conf", "log", "env",
        "swift", "kt", "java", "py", "rb", "go", "rs", "c", "h", "cpp", "hpp", "cc",
        "m", "mm", "js", "ts", "tsx", "jsx", "php", "sh", "bash", "zsh", "fish",
        "html", "htm", "css", "scss", "sass", "less", "sql", "graphql", "vue", "svelte"
    ]

    /// 文本类单文件体积上限（读完再截断，先拦超大文件避免卡顿）
    static let maxFileBytes = 20 * 1024 * 1024
    /// 文档类（PDF/Office）体积上限
    static let maxDocumentBytes = 50 * 1024 * 1024

    enum LoadError: LocalizedError {
        case unsupported
        case tooLarge
        case empty
        case unreadable

        var errorDescription: String? {
            switch self {
            case .unsupported: return L("暂不支持该文件类型（支持文本类与 PDF / Word / Excel / PPT 文档）")
            case .tooLarge: return L("文件过大，无法读取")
            case .empty: return L("文件内容为空")
            case .unreadable: return L("无法读取文件内容")
            }
        }
    }

    /// 是否为支持的文件类型（文本类或文档类）
    static func isSupported(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return supportedExtensions.contains(ext) || DocumentTextExtractor.isDocument(url)
    }

    /// 是否为图片类型（走 OCR 而非文本读取）
    static func isImage(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image)
    }

    /// 读取文本内容；失败抛出可读错误
    static func loadText(from url: URL) throws -> String {
        guard isSupported(url) else { throw LoadError.unsupported }
        let isDoc = DocumentTextExtractor.isDocument(url)

        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            let limit = isDoc ? maxDocumentBytes : maxFileBytes
            if let size = values.fileSize, size > limit { throw LoadError.tooLarge }
        } catch let error as LoadError {
            throw error
        } catch {
            throw LoadError.unreadable
        }

        let text: String
        if isDoc {
            text = try DocumentTextExtractor.extract(from: url)
        } else {
            let data: Data
            do { data = try Data(contentsOf: url) }
            catch { throw LoadError.unreadable }
            text = decode(data)
        }

        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LoadError.empty
        }
        return text
    }

    /// 解码：UTF-8 优先，失败回退 GB18030，再退 Latin-1 兜底
    private static func decode(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) { return text }
        let gb18030 = String.Encoding(
            rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
        )
        if let text = String(data: data, encoding: gb18030) { return text }
        return String(decoding: data, as: UTF8.self)
    }
}
