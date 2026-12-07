import Foundation
import Security

enum KeychainStore {
    private static let service = "com.verba.verba"

    static func save(_ value: String, account: String) throws {
        guard let data = value.data(using: .utf8) else { throw KeychainError.invalidData }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        SecItemDelete(baseQuery as CFDictionary)

        var attributes = baseQuery
        attributes[kSecValueData as String] = data
        // 允许任意应用访问该项，避免 ad-hoc 签名每次构建后 ACL 失效导致读不到
        var access: SecAccess?
        if SecAccessCreate(service as CFString, nil, &access) == errSecSuccess, let access {
            attributes[kSecAttrAccess as String] = access
        }

        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status != errSecSuccess {
            VerbaLog.keychain.error("保存 Key 失败 account=\(account, privacy: .public) status=\(String(status), privacy: .public)")
        }
        guard status == errSecSuccess else { throw KeychainError.unhandled(status) }
    }

    static func read(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil // 未配置属正常情况，不记日志
        }
        if status != errSecSuccess {
            VerbaLog.keychain.error("读取 Key 失败 account=\(account, privacy: .public) status=\(String(status), privacy: .public)")
            return nil
        }
        guard let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum KeychainError: LocalizedError {
    case invalidData
    case unhandled(OSStatus)

    var errorDescription: String? {
        switch self {
        case .invalidData:
            return L("无法编码 API Key 数据")
        case .unhandled(let status):
            return String(format: L("Keychain 操作失败（状态码 %d）"), Int(status))
        }
    }
}
