import Foundation

/// 内置工具：读取文本文件内容。
/// - 路径相对于工作区根目录时：在工作区内读取（无需确认）。
/// - 绝对路径（工作区之外）：读取前二次确认（隐私：内容将发送给模型）。
struct ReadFileTool: BuiltinTool {
    let name = "read_file"
    var displayName: String { L("读取文件") }
    let defaultsKey = "tools.read_file"
    let enabledByDefault = false

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            读取文本文件的内容。优先使用相对工作区根目录的路径；也接受绝对路径（如 ~/…，此时会先请你确认）。
            可用 offset（起始行，1 起）与 limit（读取行数）只读取文件的一部分，适合大文件。
            仅支持文本类文件（txt/md/json/csv/代码等）；不要臆造路径。
            """, """
            Read the contents of a text file. Prefer a path relative to the workspace root; an absolute path (e.g. ~/…) is
            also accepted (you will be asked to confirm). Use offset (1-based start line) and limit (line count) to read only
            part of a large file. Only text-type files are supported (txt/md/json/csv/code, etc.); do not invent paths.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "path": .object([
                        "type": .string("string"),
                        "description": .string("文件路径：相对工作区根目录，或绝对路径（支持 ~ 开头）")
                    ]),
                    "offset": .object([
                        "type": .string("integer"),
                        "description": .string("可选，起始行号（从 1 开始）")
                    ]),
                    "limit": .object([
                        "type": .string("integer"),
                        "description": .string("可选，读取的最大行数")
                    ])
                ]),
                "required": .array([.string("path")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        await execute(arguments: arguments, report: report, contextLimit: 8000, context: .none)
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        guard let rawPath = ToolArguments.string(arguments, "path") else {
            return L("读取失败：路径为空")
        }
        let expanded = (rawPath as NSString).expandingTildeInPath
        let isAbsolute = expanded.hasPrefix("/")

        let url: URL
        var insideWorkspace = false
        if let root = context.workspaceRoot {
            if isAbsolute {
                let candidate = URL(fileURLWithPath: expanded).standardizedFileURL.resolvingSymlinksInPath()
                let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
                if WorkspacePath.isInside(candidate, root: resolvedRoot) {
                    url = candidate
                    insideWorkspace = true
                } else {
                    url = candidate
                }
            } else {
                do {
                    url = try WorkspacePath.resolve(rawPath, root: root)
                    insideWorkspace = true
                } catch {
                    return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        } else {
            guard isAbsolute else {
                return L("读取失败：未选择工作区时请提供绝对路径。")
            }
            url = URL(fileURLWithPath: expanded).standardizedFileURL
        }

        guard FileManager.default.fileExists(atPath: url.path) else {
            return String(format: L("读取失败：文件不存在（%@）"), url.path)
        }

        // 工作区之外的文件读取前二次确认（隐私：内容将发送给模型）；已授权则跳过
        if !insideWorkspace, !(await ToolConfirmation.shared.isApproved(name)) {
            let allowed = await ToolConfirmation.shared.request(
                title: L("读取文件"),
                message: String(format: L("将读取以下文件并把内容发送给模型：\n%@"), url.path),
                confirmTitle: L("读取"),
                toolName: name
            )
            guard allowed else {
                VerbaLog.tools.notice("读取文件被取消：\(url.path, privacy: .public)")
                return L("已取消读取。")
            }
        }

        await report(toolText("正在读取文件…", "Reading file…"))
        let result: String
        do {
            let fullText = try FileContentLoader.loadText(from: url)
            let totalLines = fullText.components(separatedBy: "\n").count
            var text = Self.slice(fullText, offset: ToolArguments.int(arguments, "offset"),
                                  limit: ToolArguments.int(arguments, "limit"))
            // 大安全上限：绝大多数文件可完整读取，仅极端超大文件才截断
            let budget = 200_000
            if text.count > budget {
                text = String(text.prefix(budget))
                    + String(format: L("\n\n…（文件较长，已截断；全文共 %d 行。可用 offset/limit 继续读取。）"), totalLines)
            }
            VerbaLog.tools.notice("已读取文件：\(url.path, privacy: .public) (\(text.count, privacy: .public) 字)")
            result = String(format: L("文件《%@》的内容：\n\n%@"), url.lastPathComponent, text)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            VerbaLog.tools.error("读取文件失败：\(url.path, privacy: .public) 错误=\(message, privacy: .public)")
            result = String(format: L("读取失败：%@"), message)
        }
        await report(nil)
        return result
    }

    /// 按行号区间切片：offset（1 起）+ limit
    private static func slice(_ text: String, offset: Int?, limit: Int?) -> String {
        guard offset != nil || limit != nil else { return text }
        let lines = text.components(separatedBy: "\n")
        let start = max((offset ?? 1) - 1, 0)
        guard start < lines.count else { return L("（起始行超出文件范围）") }
        let end = limit.map { min(start + max($0, 0), lines.count) } ?? lines.count
        return lines[start..<end].joined(separator: "\n")
    }
}
