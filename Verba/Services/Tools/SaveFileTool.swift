import Foundation

/// 内置工具：把文本保存到「知言输出」目录（同名自动加序号，不覆盖）
struct SaveFileTool: BuiltinTool {
    let name = "save_file"
    var displayName: String { L("保存到文件") }
    let defaultsKey = "tools.save_file"
    let enabledByDefault = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            把一段结果**导出为一个文件**（不需要工作区）。当用户要求"导出""把结果保存为文件""整理成文档""另存为 PDF/Word/Excel/PPT"时调用。
            文件固定保存到用户的「知言输出」目录（不覆盖：重名自动加序号）；只需指定 filename（不含路径，可含扩展名）或 format。
            内容应是你已经组织好的最终文本，而不是原始搜索结果。
            按扩展名生成对应文档：md/txt/csv 为纯文本；xlsx（每行一条记录，制表符或逗号分列）、docx（每行一段）、pptx（空行分页）、pdf（纯文本排版）为真正的对应文件；用户要 PDF/Word/Excel/PPT 就用对应扩展名。
            用途区分：**导出结果成文件**用本工具；**改工作区/项目里的文件**请用 write_file/edit_file。
            """, """
            Export a piece of content as a file (no workspace needed). Call it when the user asks to "export",
            "save the result to a file", "put it into a document", or "save as PDF/Word/Excel/PPT".
            Files are saved to the user's "知言输出" folder (no overwrite: duplicate names get an index); set filename (no path, extension allowed) or format only.
            Content should be your final organized text, not raw search results.
            By extension it generates a real document: md/txt/csv are plain text; xlsx (one row per line; columns split by tab or comma), docx (one paragraph per line), pptx (blank line starts a new slide), pdf (plain text layout) produce a real file; use the matching extension for PDF/Word/Excel/PPT.
            Scope: to export content as a file use this; to edit files in the workspace/project use write_file/edit_file.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "content": .object([
                        "type": .string("string"),
                        "description": .string("要保存的完整文本内容")
                    ]),
                    "filename": .object([
                        "type": .string("string"),
                        "description": .string("文件名（可选，不含路径），如 今日新闻.md")
                    ]),
                    "format": .object([
                        "type": .string("string"),
                        "description": .string("可选，文件扩展名（如 md/txt/json/csv/py…）。若 filename 已带扩展名，则以 filename 为准")
                    ])
                ]),
                "required": .array([.string("content")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        await execute(arguments: arguments, report: report, runID: nil)
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        await execute(arguments: arguments, report: report, runID: context.runID)
    }

    private func execute(arguments: String,
                         report: @MainActor @Sendable (String?) -> Void,
                         runID: UUID?) async -> String {
        guard let content = ToolArguments.string(arguments, "content") else {
            return "保存失败：内容为空"
        }

        await report(toolText("正在保存到文件…", "Saving to file…"))
        let format = ToolArguments.string(arguments, "format")

        var result: String
        do {
            let directory = try Self.outputDirectory()
            let url = try Self.uniqueFile(in: directory,
                                          baseName: ToolArguments.string(arguments, "filename"),
                                          format: format)
            try DocumentTextWriter.write(content, to: url)
            VerbaLog.tools.notice("已保存文件：\(url.path, privacy: .public) (\(content.count, privacy: .public) 字)")
            result = String(format: L("已保存到：%@"), url.path)
            await ToolNotice.shared.showSaved(url, batchID: runID)
            await ArtifactStore.shared.record(url, runID: runID, kind: .saved)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            VerbaLog.tools.error("保存文件失败：\(message, privacy: .public)")
            result = String(format: L("保存失败：%@"), message)
        }
        await report(nil)
        return result
    }

    // MARK: - 路径

    /// 「知言输出」目录（~/Documents/知言输出），不存在则创建
    static func outputDirectory() throws -> URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        let dir = base.appendingPathComponent("知言输出", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 在目录内生成不冲突的文件名（同名自动加序号）。
    /// 扩展名优先级：filename 自带 > format 参数 > md。
    private static func uniqueFile(in directory: URL, baseName: String?, format: String?) throws -> URL {
        let cleaned = sanitize(baseName)
        let base: String
        let ext: String
        if cleaned.isEmpty {
            base = "知言输出-\(timestamp())"
            ext = normalizedFormat(format)
        } else {
            let ns = cleaned as NSString
            let pathExt = ns.pathExtension
            if pathExt.isEmpty {
                base = cleaned
                ext = normalizedFormat(format)
            } else {
                ext = pathExt
                base = ns.deletingPathExtension
            }
        }
        let finalBase = base.isEmpty ? "知言输出-\(timestamp())" : base
        var candidate = directory.appendingPathComponent("\(finalBase).\(ext)")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(finalBase) \(index).\(ext)")
            index += 1
        }
        return candidate
    }

    /// 归一化扩展名：仅保留字母数字，默认 md
    private static func normalizedFormat(_ format: String?) -> String {
        guard let format else { return "md" }
        let cleaned = format.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
            .filter { $0.isLetter || $0.isNumber }
        return cleaned.isEmpty ? "md" : cleaned
    }

    /// 去掉路径分隔符/控制字符并限长；保留扩展名
    private static func sanitize(_ name: String?) -> String {
        guard let name, !name.isEmpty else { return "" }
        var cleaned = name
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t").union(.controlCharacters)
        cleaned = cleaned.components(separatedBy: invalid).joined()
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        if cleaned.count > 100 { cleaned = String(cleaned.prefix(100)) }
        return cleaned
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}
