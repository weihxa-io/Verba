import Foundation

/// 工作区路径错误
enum WorkspaceError: LocalizedError {
    case noWorkspace
    case outsideRoot(String)
    case notFound(String)
    case notDirectory(String)
    case isDirectory(String)

    var errorDescription: String? {
        switch self {
        case .noWorkspace:
            return L("尚未选择工作区。请先在输入栏选择要操作的文件夹。")
        case .outsideRoot(let path):
            return String(format: L("路径超出工作区范围：%@"), path)
        case .notFound(let path):
            return String(format: L("文件或目录不存在：%@"), path)
        case .notDirectory(let path):
            return String(format: L("不是一个目录：%@"), path)
        case .isDirectory(let path):
            return String(format: L("这是一个目录而非文件：%@"), path)
        }
    }
}

/// 工作区路径工具：所有文件操作都必须经此解析，强制限制在工作区根目录内。
enum WorkspacePath {
    /// 展开 `~` 并解析为绝对标准路径
    static func expand(_ path: String, root: URL?) -> URL {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let expanded = (trimmed as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") {
            return URL(fileURLWithPath: expanded).standardizedFileURL
        }
        let base = root ?? URL(fileURLWithPath: NSHomeDirectory())
        return base.appendingPathComponent(expanded).standardizedFileURL
    }

    /// 解析路径并断言其位于根目录内（解析符号链接后再比较，防止越权）
    static func resolve(_ path: String, root: URL) throws -> URL {
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let candidate = expand(path, root: root).resolvingSymlinksInPath()
        guard isInside(candidate, root: resolvedRoot) else {
            throw WorkspaceError.outsideRoot(path)
        }
        return candidate
    }

    /// target 是否等于 root 或位于 root 之下
    static func isInside(_ target: URL, root: URL) -> Bool {
        if target.path == root.path { return true }
        return target.path.hasPrefix(root.path.hasSuffix("/") ? root.path : root.path + "/")
    }

    /// 相对工作区的展示路径；不在其内则返回绝对路径
    static func relative(_ url: URL, root: URL) -> String {
        let r = root.standardizedFileURL.resolvingSymlinksInPath()
        let t = url.standardizedFileURL.resolvingSymlinksInPath()
        guard isInside(t, root: r) else { return t.path }
        if t.path == r.path { return "." }
        return String(t.path.dropFirst(r.path.count + 1))
    }

    /// 是否为 Git 仓库（存在 .git 目录或文件）
    static func isGitRepo(_ root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path)
    }

    /// 目录名（用于展示）
    static func displayName(_ path: String) -> String {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let last = url.lastPathComponent
        return last.isEmpty ? url.path : last
    }
}
