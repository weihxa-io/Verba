import Foundation

/// 服务商：一个 OpenAI 兼容接口端点。API Key 不明文存储，仅存于 Keychain
struct Provider: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var baseURL: String
    /// Keychain 中对应 API Key 的 account，形如 "provider.<uuid>"
    var keychainAccount: String
    var createdAt: Date

    init(id: UUID = UUID(),
         name: String,
         baseURL: String,
         keychainAccount: String? = nil,
         createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.keychainAccount = keychainAccount ?? "provider.\(id.uuidString)"
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, baseURL, keychainAccount, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        keychainAccount = try c.decodeIfPresent(String.self, forKey: .keychainAccount) ?? "provider.\(id.uuidString)"
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
}
