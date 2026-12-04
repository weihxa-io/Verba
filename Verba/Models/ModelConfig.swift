import Foundation

/// 模型配置：指向某服务商下的一个具体模型，供会话引用
struct ModelConfig: Identifiable, Codable, Hashable {
    let id: UUID
    var displayName: String
    var providerID: UUID
    /// 传给接口的模型标识，如 "gpt-4o"
    var modelID: String
    var kind: ModelKind
    /// 是否支持工具调用
    var supportsTools: Bool
    var createdAt: Date

    // MARK: - 每模型生成参数（仅对话模型使用）
    /// 系统提示词
    var systemPrompt: String
    /// 采样温度，nil 表示交给服务端默认
    var temperature: Double?
    /// 核采样，nil 表示交给服务端默认
    var topP: Double?
    /// 单次输出上限，nil 表示交给服务端默认
    var maxTokens: Int?
    /// 历史上下文按字符数裁剪的预算
    var maxContextCharacters: Int
    /// 是否已完成一次性迁移（旧模型首次加载时从全局设置继承并置 true）
    var settingsInitialized: Bool

    init(id: UUID = UUID(),
         displayName: String,
         providerID: UUID,
         modelID: String,
         kind: ModelKind,
         supportsTools: Bool = true,
         createdAt: Date = Date(),
         systemPrompt: String = "",
         temperature: Double? = nil,
         topP: Double? = nil,
         maxTokens: Int? = nil,
         maxContextCharacters: Int = 8000,
         settingsInitialized: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.providerID = providerID
        self.modelID = modelID
        self.kind = kind
        self.supportsTools = supportsTools
        self.createdAt = createdAt
        self.systemPrompt = systemPrompt
        self.temperature = temperature
        self.topP = topP
        self.maxTokens = maxTokens
        self.maxContextCharacters = maxContextCharacters
        self.settingsInitialized = settingsInitialized
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, providerID, modelID, kind, supportsTools, createdAt
        case systemPrompt, temperature, topP, maxTokens, maxContextCharacters, settingsInitialized
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        providerID = try c.decodeIfPresent(UUID.self, forKey: .providerID) ?? UUID()
        modelID = try c.decodeIfPresent(String.self, forKey: .modelID) ?? ""
        kind = try c.decodeIfPresent(ModelKind.self, forKey: .kind) ?? .chat
        supportsTools = try c.decodeIfPresent(Bool.self, forKey: .supportsTools) ?? true
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? ""
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature)
        topP = try c.decodeIfPresent(Double.self, forKey: .topP)
        maxTokens = try c.decodeIfPresent(Int.self, forKey: .maxTokens)
        maxContextCharacters = try c.decodeIfPresent(Int.self, forKey: .maxContextCharacters) ?? 8000
        settingsInitialized = try c.decodeIfPresent(Bool.self, forKey: .settingsInitialized) ?? false
    }
}
