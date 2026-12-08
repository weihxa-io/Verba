import Foundation

/// 内置工具：列出工作区内某目录的内容（不递归）
struct ListDirTool: BuiltinTool {
    let name = "list_dir"
    var displayName: String { L("列出目录") }
    let defaultsKey = "tools.list_dir"
    let enabledByDefault = true

    private static let maxEntries = 300

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            列出当前工作区内某个目录下的文件与子目录（不递归）。路径相对于工作区根目录，省略则列出根目录。
            仅用于查看工作区内的内容；不要臆造路径。
            """, """
            List files and subfolders of a directory inside the current workspace (non-recursive). The path is relative to
            the workspace root; omit it to list the root. Only use it to inspect the workspace; do not invent paths.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "path": .object([
                        "type": .string("string"),
                        "description": .string("相对工作区根目录的路径，省略则列出根目录")
                    ])
                ])
            ])
        )
    }

    /// 无上下文时不可用（应经带上下文入口调用）
    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        L("列出目录需要在已选择工作区的会话中进行。")
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        let root: URL
        do {
            root = try context.requireRoot()
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        let rawPath = ToolArguments.string(arguments, "path") ?? "."
        let dir: URL
        do {
            dir = try WorkspacePath.resolve(rawPath, root: root)
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir) else {
            return String(format: L("目录不存在：%@"), rawPath)
        }
        guard isDir.boolValue else {
            return String(format: L("不是一个目录：%@"), rawPath)
        }

        let entries = await Task.detached(priority: .userInitiated) {
            (try? fm.contentsOfDirectory(at: dir,
                                         includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                         options: [.skipsHiddenFiles])) ?? []
        }.value

        guard !entries.isEmpty else {
            return String(format: L("目录为空：%@"), WorkspacePath.relative(dir, root: root))
        }

        let sorted = entries.sorted { a, b in
            let ad = (try? a.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let bd = (try? b.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if ad != bd { return ad }
            return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
        }

        var lines: [String] = []
        var dirCount = 0
        var fileCount = 0
        for entry in sorted.prefix(Self.maxEntries) {
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
            let isDirectory = values?.isDirectory ?? false
            if isDirectory {
                dirCount += 1
                lines.append("📁 \(entry.lastPathComponent)/")
            } else {
                fileCount += 1
                let size = values?.fileSize ?? 0
                lines.append("📄 \(entry.lastPathComponent)  (\(Self.formatBytes(size)))")
            }
        }
        if sorted.count > Self.maxEntries {
            lines.append(L("…（条目过多，已截断）"))
        }

        let rel = WorkspacePath.relative(dir, root: root)
        let header = String(format: L("目录 %@（%d 个子目录，%d 个文件）："), rel, dirCount, fileCount)
        return header + "\n" + lines.joined(separator: "\n")
    }

    private static func formatBytes(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
    }
}
