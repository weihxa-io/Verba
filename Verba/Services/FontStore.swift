import Foundation

/// 已下载字体的存放目录：`~/Library/Application Support/<bundleID>/fonts/`
enum FontStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("fonts", isDirectory: true)
    }

    @discardableResult
    static func ensureDirectory() throws -> URL {
        let dir = directory
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// 已下载字体数量
    static func count() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path).count) ?? 0
    }

    /// 查找已下载的同名（slug）字体文件（不限扩展名）；命中即可复用，无需再次下载。
    static func existingFile(slug: String) -> URL? {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return nil }
        return items.first { $0.deletingPathExtension().lastPathComponent == slug }
    }

    /// 清空已下载字体
    static func clear() {
        try? FileManager.default.removeItem(at: directory)
    }
}
