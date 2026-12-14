import Foundation

/// 内置工具：整文件写入（创建或覆盖）。修改前展示 diff 确认。
struct WriteFileTool: BuiltinTool {
    let name = "write_file"
    var displayName: String { L("写入文件") }
    let defaultsKey = "tools.write_file"
    let enabledByDefault = true
    var defaultPolicy: ToolPolicy { .ask }

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            在工作区内创建/覆盖**项目文件**（需要一个已选择工作区的会话）。
            文件不存在则创建，存在则整体覆盖；路径相对工作区根目录；中间目录会自动创建。
            小幅修改已有文件优先用 edit_file。按扩展名可生成文档：.xlsx（每行一条记录，制表符或逗号分隔列）、.docx（每行一段）、.pptx（空行分页）、.pdf（纯文本）。
            用途区分：**改工作区/项目里的文件**用本工具或 edit_file；**想把一段结果导出一份文件**请用 save_file。
            """, """
            Create/overwrite a project file inside the workspace (needs a session with a selected workspace).
            Creates it if missing, otherwise overwrites it entirely; path is relative to the workspace root; intermediate folders are created automatically.
            For small edits to an existing file, prefer edit_file. Generates documents by extension: .xlsx (one row per line; columns split by tab or comma), .docx (one paragraph per line), .pptx (blank line starts a new slide), .pdf (plain text).
            Scope: to edit files in the workspace/project use this or edit_file; to export a piece of content as a file use save_file.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "path": .object([
                        "type": .string("string"),
                        "description": .string("相对工作区根目录的文件路径")
                    ]),
                    "content": .object([
                        "type": .string("string"),
                        "description": .string("要写入的完整内容")
                    ])
                ]),
                "required": .array([.string("path"), .string("content")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        L("写入文件需要在已选择工作区的会话中进行。")
    }

    func confirmationDetail(arguments: String, context: ToolContext) async -> String? {
        guard case .ok(let url, let rel, let oldText, let content) = plan(arguments: arguments, context: context) else {
            return nil
        }
        if FileManager.default.fileExists(atPath: url.path) {
            return String(format: L("覆盖文件：%@\n\n%@"), rel, TextDiff.unified(old: oldText, new: content))
        }
        let preview = content.count > 800 ? String(content.prefix(800)) + "…" : content
        return String(format: L("新建文件：%@\n\n%@"), rel, preview)
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        guard context.allowWrite else { return L("文件写入未启用（可在「设置 → 工作区」开启）。") }
        switch plan(arguments: arguments, context: context) {
        case .error(let message):
            return message
        case .ok(let url, let rel, let oldText, let content):
            await report(toolText("正在写入…", "Writing…"))
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try DocumentTextWriter.write(content, to: url)
                VerbaLog.tools.notice("写入文件：\(url.path, privacy: .public) (\(content.count, privacy: .public) 字)")
                await ToolNotice.shared.showSaved(url, batchID: context.runID)
                await ArtifactStore.shared.record(url, runID: context.runID, kind: oldText.isEmpty ? .created : .edited)
                if DocumentTextWriter.isGenerated(url) {
                    return String(format: L("已生成《%@》。"), rel)
                }
                let existed = !oldText.isEmpty
                let s = existed ? TextDiff.summary(old: oldText, new: content) : (added: content.components(separatedBy: "\n").count, removed: 0)
                return existed
                    ? String(format: L("已写入《%@》（+%d / -%d 行）。"), rel, s.added, s.removed)
                    : String(format: L("已创建《%@》。"), rel)
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                return String(format: L("写入失败：%@"), message)
            }
        }
    }

    private enum Plan {
        case error(String)
        case ok(path: URL, rel: String, old: String, content: String)
    }

    private func plan(arguments: String, context: ToolContext) -> Plan {
        let root: URL
        do { root = try context.requireRoot() }
        catch { return .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }

        guard let rawPath = ToolArguments.string(arguments, "path") else {
            return .error(L("写入失败：路径为空"))
        }
        guard let content = ToolArguments.string(arguments, "content") else {
            return .error(L("写入失败：content 为空"))
        }
        let url: URL
        do { url = try WorkspacePath.resolve(rawPath, root: root) }
        catch { return .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }

        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            return .error(String(format: L("这是一个目录而非文件：%@"), rawPath))
        }
        let oldText = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return .ok(path: url, rel: WorkspacePath.relative(url, root: root), old: oldText, content: content)
    }
}
