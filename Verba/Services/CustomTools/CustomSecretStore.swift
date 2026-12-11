import Foundation

/// 自定义工具的全局命名密钥：名称列表存 kv，值存系统钥匙串（不进自定义工具 JSON）。
/// 工具模板里用 `{{secret:名称}}` 引用。
@MainActor
final class CustomSecretStore: ObservableObject {
    static let shared = CustomSecretStore()

    /// 已定义的密钥名称（按键名排序）
    @Published private(set) var names: [String] = []

    private static let accountPrefix = "customtool.secret."
    private static let storeKey = "customtoolsecrets"

    private init() { load() }

    // MARK: - 读取

    func value(for name: String) -> String? {
        KeychainStore.read(account: Self.accountPrefix + name)
    }

    func has(_ name: String) -> Bool {
        !(value(for: name) ?? "").isEmpty
    }

    // MARK: - 写入

    @discardableResult
    func set(_ value: String, for name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return false }
        do {
            try KeychainStore.save(value, account: Self.accountPrefix + n)
        } catch {
            return false
        }
        if !names.contains(n) {
            names.append(n)
            names.sort()
            save()
        }
        return true
    }

    func remove(_ name: String) {
        KeychainStore.delete(account: Self.accountPrefix + name)
        names.removeAll { $0 == name }
        save()
    }

    /// 重命名（保留值）
    func rename(_ from: String, to: String) {
        let n = to.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != from else { return }
        guard let existing = value(for: from) else { return }
        remove(from)
        set(existing, for: n)
    }

    // MARK: - 持久化（名称列表）

    private func load() {
        if let data = VerbaDB.shared.data(for: Self.storeKey),
           let list = try? JSONDecoder().decode([String].self, from: data) {
            names = list.sorted()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(names) {
            VerbaDB.shared.setData(data, for: Self.storeKey)
        }
    }
}
