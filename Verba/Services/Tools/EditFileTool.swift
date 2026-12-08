import Foundation

/// 内置工具：对工作区内文件做“锚定替换”（old_string → new_string）。
/// 默认要求 old_string 唯一匹配（除非 replace_all）。修改前会向你展示 diff 确认。
struct EditFileTool: BuiltinTool {
    let name = "edit_file"
    var displayName: String { L("编辑文件") }
    let defaultsKey = "tools.edit_file"
    let enabledByDefault = true
    var defaultPolicy: ToolPolicy { .ask }

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            对工作区内的文本文件做精确替换：把 old_string 替换为 new_string。
            old_string 必须与文件内容逐字符匹配；默认要求它在文件中只出现一次，否则请提供更多上下文或设置 replace_all=true。
            路径相对工作区根目录。若文件不存在请改用 write_file。
            """, """
            Make a precise edit to a text file in the workspace: replace old_string with new_string.
            old_string must match the file content exactly; by default it must occur exactly once, otherwise provide more
            context or set replace_all=true. Path is relative to the workspace root. Use write_file to create a new file.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "path": .object([
                        "type": .string("string"),
                        "description": .string("相对工作区根目录的文件路径")
                    ]),
                    "old_string": .object([
                        "type": .string("string"),
                        "description": .string("要被替换的原文（需精确匹配）")
                    ]),
                    "new_string": .object([
                        "type": .string("string"),
                        "description": .string("替换后的新内容")
                    ]),
                    "replace_all": .object([
                        "type": .string("boolean"),
                        "description": .string("可选，true 表示替换全部匹配")
                    ])
                ]),
                "required": .array([.string("path"), .string("old_string"), .string("new_string")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        L("编辑文件需要在已选择工作区的会话中进行。")
    }

    func confirmationDetail(arguments: String, context: ToolContext) async -> String? {
        if case .ok(_, let rel, let oldText, let newText) = plan(arguments: arguments, context: context) {
            return String(format: L("文件：%@\n\n%@"), rel, TextDiff.unified(old: oldText, new: newText))
        }
        return nil
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        guard context.allowWrite else { return L("文件写入未启用（可在「设置 → 工作区」开启）。") }
        switch plan(arguments: arguments, context: context) {
        case .error(let message):
            return message
        case .ok(let url, let rel, let oldText, let newText):
            await report(toolText("正在写入…", "Writing…"))
            do {
                try newText.write(to: url, atomically: true, encoding: .utf8)
                let s = TextDiff.summary(old: oldText, new: newText)
                VerbaLog.tools.notice("编辑文件：\(url.path, privacy: .public) +\(s.added)/-\(s.removed)")
                return String(format: L("已修改《%@》（+%d / -%d 行）。"), rel, s.added, s.removed)
            } catch {
                return String(format: L("写入失败：%@"), error.localizedDescription)
            }
        }
    }

    // MARK: - 规划（读写共用）

    private enum Plan {
        case error(String)
        case ok(path: URL, rel: String, old: String, new: String)
    }

    private func plan(arguments: String, context: ToolContext) -> Plan {
        let root: URL
        do { root = try context.requireRoot() }
        catch { return .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }

        guard let rawPath = ToolArguments.string(arguments, "path") else {
            return .error(L("编辑失败：路径为空"))
        }
        guard let oldString = ToolArguments.string(arguments, "old_string") else {
            return .error(L("编辑失败：old_string 为空。如需覆盖整个文件请用 write_file。"))
        }
        let newString = ToolArguments.string(arguments, "new_string") ?? ""

        let url: URL
        do { url = try WorkspacePath.resolve(rawPath, root: root) }
        catch { return .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }

        guard FileManager.default.fileExists(atPath: url.path) else {
            return .error(String(format: L("文件不存在：%@。如需新建请用 write_file。"), rawPath))
        }
        guard let oldText = try? String(contentsOf: url, encoding: .utf8) else {
            return .error(String(format: L("无法读取文件（可能不是 UTF-8 文本）：%@"), rawPath))
        }

        let occurrences = oldText.components(separatedBy: oldString).count - 1
        guard occurrences > 0 else {
            return .error(L("编辑失败：old_string 在文件中未找到，请检查内容是否与文件完全一致。"))
        }
        let replaceAll = ToolArguments.bool(arguments, "replace_all")
        if occurrences > 1 && !replaceAll {
            return .error(String(format: L("编辑失败：old_string 匹配到 %d 处，请提供更多上下文，或设置 replace_all=true。"), occurrences))
        }
        let newText = oldText.replacingOccurrences(of: oldString, with: newString)
        return .ok(path: url, rel: WorkspacePath.relative(url, root: root), old: oldText, new: newText)
    }
}
