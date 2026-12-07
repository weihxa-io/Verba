import AppKit
import Foundation

enum ImageStoreError: LocalizedError {
    case saveFailed

    var errorDescription: String? {
        switch self {
        case .saveFailed:
            return L("图片保存失败")
        }
    }
}

struct ImageStore {
    static let shared = ImageStore()

    private let directory: URL

    /// 解码后的 NSImage 内存缓存，按文件名索引；内存压力下自动回收
    private let cache = NSCache<NSString, NSImage>()

    init() {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        directory = base.appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("images", isDirectory: true)
    }

    /// 确保 images 目录存在
    private func ensureDirectory() throws {
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true)
        }
    }

    /// 保存图片数据，返回文件名
    @discardableResult
    func save(_ data: Data, for messageID: UUID) throws -> String {
        try ensureDirectory()
        let fileName = messageID.uuidString + ".png"
        let url = directory.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            throw ImageStoreError.saveFailed
        }
        cache.removeObject(forKey: fileName as NSString)
        return fileName
    }

    /// 按文件名返回磁盘路径
    func url(for fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    /// 按文件名读取图片数据
    func load(named fileName: String) -> Data? {
        try? Data(contentsOf: url(for: fileName))
    }

    /// 按文件名返回解码后的图片，命中内存缓存则不重复解码
    func image(named fileName: String) -> NSImage? {
        if let cached = cache.object(forKey: fileName as NSString) {
            return cached
        }
        guard let data = load(named: fileName), let image = NSImage(data: data) else {
            return nil
        }
        cache.setObject(image, forKey: fileName as NSString)
        return image
    }

    /// 删除图片文件
    func delete(named fileName: String) {
        let url = directory.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: url)
        cache.removeObject(forKey: fileName as NSString)
    }

    /// 计算图片尺寸
    func size(of data: Data) -> CGSize? {
        guard let image = NSImage(data: data) else { return nil }
        return image.size
    }
}
