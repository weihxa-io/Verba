import Foundation

/// 用量记录：按「天 + 服务商 + 模型」聚合累加
struct UsageRecord: Identifiable, Codable, Equatable {
    let id: UUID
    /// 所在日期的零点
    var day: Date
    var providerID: UUID
    /// 名称快照，避免服务商改名/删除后无法展示
    var providerName: String
    var modelConfigID: UUID
    var modelName: String
    var promptTokens: Int
    var completionTokens: Int
    /// 是否包含估算值（服务端未返回 usage）
    var estimated: Bool

    init(id: UUID = UUID(),
         day: Date,
         providerID: UUID,
         providerName: String,
         modelConfigID: UUID,
         modelName: String,
         promptTokens: Int,
         completionTokens: Int,
         estimated: Bool) {
        self.id = id
        self.day = day
        self.providerID = providerID
        self.providerName = providerName
        self.modelConfigID = modelConfigID
        self.modelName = modelName
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.estimated = estimated
    }

    var totalTokens: Int { promptTokens + completionTokens }

    private enum CodingKeys: String, CodingKey {
        case id, day, providerID, providerName, modelConfigID, modelName
        case promptTokens, completionTokens, estimated
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        day = try c.decodeIfPresent(Date.self, forKey: .day) ?? Date()
        providerID = try c.decodeIfPresent(UUID.self, forKey: .providerID) ?? UUID()
        providerName = try c.decodeIfPresent(String.self, forKey: .providerName) ?? ""
        modelConfigID = try c.decodeIfPresent(UUID.self, forKey: .modelConfigID) ?? UUID()
        modelName = try c.decodeIfPresent(String.self, forKey: .modelName) ?? ""
        promptTokens = try c.decodeIfPresent(Int.self, forKey: .promptTokens) ?? 0
        completionTokens = try c.decodeIfPresent(Int.self, forKey: .completionTokens) ?? 0
        estimated = try c.decodeIfPresent(Bool.self, forKey: .estimated) ?? false
    }
}
