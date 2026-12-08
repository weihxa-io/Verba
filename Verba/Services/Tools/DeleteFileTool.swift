import Foundation

/// 内置工具：删除工作区内的一个文件（破坏性，逐次确认）。
struct DeleteFileTool: BuiltinTool {
    let name = "delete_file"
    var displayName: String { L("删除文件") }
    let defaultsKey = "tools.delete_file"
    let enabledByDefault = true
    var defaultPolicy: ToolPolicy { .ask }

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            删除工作区内的一个文件（不可恢复）。仅用于用户明确要求删除时；不要删除目录。
            路径相对工作区根目录。
            """, """
            Delete a file in the workspace (irreversible). Use only when the user explicitly asks to delete; do not delete
            directories. Path is relative to the workspace root.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "path": .object([
                        "type": .string("string"),
                        "description": .string("相对工作区根目录的文件路径")
                    ])
                ]),
                "required": .array([.string("path")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        L("删除文件需要在已选择工作区的会话中进行。")
    }

    func confirmationDetail(arguments: String, context: ToolContext) async -> String? {
        guard case .ok(let url, let rel, let size) = plan(arguments: arguments, context: context) else {
            return nil
        }
        return String(format: L("将删除文件：%@（%@）\n此操作不可恢复。"), rel, size)
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        guard context.allowWrite else { return L("文件写入未启用（可在「设置 → 工作区」开启）。") }
        switch plan(arguments: arguments, context: context) {
        case .error(let message):
            return message
        case .ok(let url, let rel, _):
            do {
                try FileManager.default.removeItem(at: url)
                VerbaLog.tools.notice("删除文件：\(url.path, privacy: .public)")
                return String(format: L("已删除《%@》。"), rel)
            } catch {
                return String(format: L("删除失败：%@"), error.localizedDescription)
            }
        }
    }

    private enum Plan {
        case error(String)
        case ok(path: URL, rel: String, size: String)
    }

    private func plan(arguments: String, context: ToolContext) -> Plan {
        let root: URL
        do { root = try context.requireRoot() }
        catch { return .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }

        guard let rawPath = ToolArguments.string(arguments, "path") else {
            return .error(L("删除失败：路径为空"))
        }
        let url: URL
        do { url = try WorkspacePath.resolve(rawPath, root: root) }
        catch { return .error((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return .error(String(format: L("文件不存在：%@"), rawPath))
        }
        guard !isDir.boolValue else {
            return .error(String(format: L("这是一个目录，不能这样删除：%@"), rawPath))
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Self.formatBytes($0) } ?? "—"
        return .ok(path: url, rel: WorkspacePath.relative(url, root: root), size: size)
    }

    private static func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
    }
}
