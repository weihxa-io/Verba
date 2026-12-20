import AppKit
import UniformTypeIdentifiers

/// 图片导出：把一个图片引用（本地路径或 http 地址）保存到磁盘。
enum ImageExporter {
    /// 读取图片数据：本地路径直接读文件，http(s) 走网络
    static func data(for ref: String) async -> Data? {
        if ref.lowercased().hasPrefix("http://") || ref.lowercased().hasPrefix("https://") {
            guard let url = URL(string: ref) else { return nil }
            return try? await URLSession.shared.data(from: url).0
        }
        return try? Data(contentsOf: URL(fileURLWithPath: ref))
    }

    /// 弹保存面板让用户选择位置
    @MainActor
    static func saveWithPanel(_ ref: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName(for: ref)
        panel.message = L("选择图片保存位置")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            guard let data = await data(for: ref) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    /// 直接保存一份到「知言输出」目录（返回落盘路径）
    @discardableResult
    static func saveToOutput(_ ref: String) async -> URL? {
        guard let data = await data(for: ref) else { return nil }
        let directory = (try? SaveFileTool.outputDirectory())
            ?? FileManager.default.homeDirectoryForCurrentUser
        var candidate = directory.appendingPathComponent(suggestedName(for: ref))
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            let base = candidate.deletingPathExtension().lastPathComponent
            let ext = candidate.pathExtension
            candidate = directory.appendingPathComponent("\(base) \(index).\(ext)")
            index += 1
        }
        do { try data.write(to: candidate, options: .atomic); return candidate }
        catch { return nil }
    }

    private static func suggestedName(for ref: String) -> String {
        if ref.lowercased().hasPrefix("http"), let name = URL(string: ref)?.lastPathComponent, !name.isEmpty {
            return name
        }
        let name = URL(fileURLWithPath: ref).lastPathComponent
        return name.isEmpty ? "image.png" : name
    }
}
