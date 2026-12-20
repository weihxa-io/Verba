import Foundation

/// 内置工具：在当前工作区内的文本文件中检索关键字或正则
struct SearchTextTool: BuiltinTool {
    let name = "search_text"
    var displayName: String { L("搜索文本") }
    let defaultsKey = "tools.search_text"
    let enabledByDefault = true

    private static let maxResults = 200
    private static let maxFileBytes = 2 * 1024 * 1024
    /// 跳过的目录名
    private static let skipDirs: Set<String> = [
        ".git", ".svn", ".hg", "node_modules", "build", "Build", "DerivedData",
        ".build", "Pods", ".venv", "venv", "__pycache__", "dist", ".next", "target", ".idea"
    ]

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            在当前工作区的文本文件里检索关键字或正则表达式，返回「相对路径:行号: 内容」。
            适合快速定位某个符号/字符串出现在哪些文件。默认忽略大小写；可用 regex=true 指定正则。
            可传 path 限制到某个子目录，或用 extensions 限定扩展名（逗号分隔、不含点，如 swift,md）。
            """, """
            Search text files in the current workspace for a keyword or regular expression; returns "relativePath:line: text".
            Useful to locate where a symbol/string appears. Case-insensitive by default; pass regex=true for regex.
            Use path to limit to a subfolder, or extensions to restrict file types (comma-separated, no dot, e.g. swift,md).
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "query": .object([
                        "type": .string("string"),
                        "description": .string("要检索的关键字或正则")
                    ]),
                    "path": .object([
                        "type": .string("string"),
                        "description": .string("相对工作区根目录的子目录，省略为整个工作区")
                    ]),
                    "extensions": .object([
                        "type": .string("string"),
                        "description": .string("可选，限定扩展名，逗号分隔不含点，如 swift,md")
                    ]),
                    "regex": .object([
                        "type": .string("boolean"),
                        "description": .string("可选，true 表示把 query 当作正则")
                    ]),
                    "case_sensitive": .object([
                        "type": .string("boolean"),
                        "description": .string("可选，是否区分大小写（默认否）")
                    ])
                ]),
                "required": .array([.string("query")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        L("搜索文本需要在已选择工作区的会话中进行。")
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        guard let query = ToolArguments.string(arguments, "query") else {
            return L("搜索失败：query 为空")
        }
        let root: URL
        do {
            root = try context.requireRoot()
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        let rawPath = ToolArguments.string(arguments, "path") ?? "."
        let start: URL
        do {
            start = try WorkspacePath.resolve(rawPath, root: root)
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: start.path, isDirectory: &isDir), isDir.boolValue else {
            return String(format: L("目录不存在：%@"), rawPath)
        }

        let useRegex = ToolArguments.bool(arguments, "regex")
        let caseSensitive = ToolArguments.bool(arguments, "case_sensitive")
        let extFilter: Set<String>? = ToolArguments.string(arguments, "extensions").map { raw in
            Set(raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) }.filter { !$0.isEmpty })
        }

        await report(toolText("正在搜索…", "Searching…"))

        let result = await Task.detached(priority: .userInitiated) { () -> (hits: [String], truncated: Bool, files: Int) in
            Self.search(query: query,
                        start: start,
                        root: root,
                        useRegex: useRegex,
                        caseSensitive: caseSensitive,
                        extFilter: extFilter)
        }.value

        await report(nil)
        VerbaLog.tools.notice("搜索文本 query=\(query, privacy: .public) 命中=\(result.hits.count, privacy: .public)")
        if result.hits.isEmpty {
            return String(format: L("在工作区中未找到匹配「%@」的内容（已扫描 %d 个文件）。"), query, result.files)
        }
        let header = String(format: L("在 %1$@ 中找到 %2$d 处匹配%3$@："),
                            WorkspacePath.relative(start, root: root),
                            result.hits.count,
                            result.truncated ? L("（结果过多，已截断）") : "")
        return header + "\n" + result.hits.joined(separator: "\n")
    }

    private static func search(query: String,
                               start: URL,
                               root: URL,
                               useRegex: Bool,
                               caseSensitive: Bool,
                               extFilter: Set<String>?) -> (hits: [String], truncated: Bool, files: Int) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: start,
                                             includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
            return ([], false, 0)
        }

        let regex: NSRegularExpression? = useRegex
            ? try? NSRegularExpression(pattern: query, options: caseSensitive ? [] : [.caseInsensitive])
            : nil
        let needle = caseSensitive ? query : query.lowercased()

        var hits: [String] = []
        var scannedFiles = 0
        var truncated = false

        for case let url as URL in enumerator {
            if truncated { break }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            if values?.isDirectory == true {
                if skipDirs.contains(url.lastPathComponent) { enumerator.skipDescendants() }
                continue
            }
            if let extFilter {
                if !extFilter.contains(url.pathExtension.lowercased()) { continue }
            } else {
                guard FileContentLoader.isSupported(url) else { continue }
            }

            if let size = values?.fileSize, size > maxFileBytes { continue }
            guard let data = try? Data(contentsOf: url) else { continue }
            if data.isEmpty { continue }
            // 简单二进制探测：前 8KB 含 NUL 视为二进制
            if data.prefix(8192).contains(0) { continue }
            guard let text = String(data: data, encoding: .utf8) else { continue }
            scannedFiles += 1

            let rel = WorkspacePath.relative(url, root: root)
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            for (index, lineSub) in lines.enumerated() {
                let line = String(lineSub)
                let matched: Bool
                if let regex {
                    let range = NSRange(line.startIndex..<line.endIndex, in: line)
                    matched = regex.firstMatch(in: line, options: [], range: range) != nil
                } else if caseSensitive {
                    matched = line.contains(needle)
                } else {
                    matched = line.lowercased().contains(needle)
                }
                if matched {
                    let snippet = line.count > 200 ? String(line.prefix(200)) + "…" : line
                    hits.append("\(rel):\(index + 1): \(snippet)")
                    if hits.count >= maxResults {
                        truncated = true
                        break
                    }
                }
            }
        }
        return (hits, truncated, scannedFiles)
    }
}
