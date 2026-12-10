import Foundation

/// 冷配置的统一持久化：存于 `VerbaDB` 的 kv 表（键 → 编码后的 blob）。
/// 首次读取时若 kv 为空且旧 JSON 文件存在，则迁移入库并把旧文件改名为 `.bak`。
enum PersistKV {
    static func load<T: Decodable>(store: String, legacy: URL, as type: T.Type, decoder: JSONDecoder) -> T? {
        if let data = VerbaDB.shared.data(for: store), let value = try? decoder.decode(T.self, from: data) {
            return value
        }
        guard let legacyData = try? Data(contentsOf: legacy),
              let value = try? decoder.decode(T.self, from: legacyData) else { return nil }
        VerbaDB.shared.setData(legacyData, for: store)
        migrateAside(legacy)
        return value
    }

    static func save<T: Encodable>(_ value: T, store: String, encoder: JSONEncoder) {
        if let data = try? encoder.encode(value) {
            VerbaDB.shared.setData(data, for: store)
        }
    }

    private static func migrateAside(_ legacy: URL) {
        guard FileManager.default.fileExists(atPath: legacy.path) else { return }
        let backup = legacy.appendingPathExtension("bak")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.moveItem(at: legacy, to: backup)
    }
}
