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
    /// 是否支持图片输入（多模态/视觉）
    var supportsVision: Bool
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

    // MARK: - 图片模型参数
    /// 默认生成尺寸，如 "1024x1024"；nil 表示用内置默认
    var imageSize: String?

    init(id: UUID = UUID(),
         displayName: String,
         providerID: UUID,
         modelID: String,
         kind: ModelKind,
         supportsTools: Bool = true,
         supportsVision: Bool = false,
         createdAt: Date = Date(),
         systemPrompt: String = "",
         temperature: Double? = nil,
         topP: Double? = nil,
         maxTokens: Int? = nil,
         maxContextCharacters: Int = 8000,
         settingsInitialized: Bool = false,
         imageSize: String? = nil) {
        self.id = id
        self.displayName = displayName
        self.providerID = providerID
        self.modelID = modelID
        self.kind = kind
        self.supportsTools = supportsTools
        self.supportsVision = supportsVision
        self.createdAt = createdAt
        self.systemPrompt = systemPrompt
        self.temperature = temperature
        self.topP = topP
        self.maxTokens = maxTokens
        self.maxContextCharacters = maxContextCharacters
        self.settingsInitialized = settingsInitialized
        self.imageSize = imageSize
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, providerID, modelID, kind, supportsTools, supportsVision, createdAt
        case systemPrompt, temperature, topP, maxTokens, maxContextCharacters, settingsInitialized
        case imageSize
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        providerID = try c.decodeIfPresent(UUID.self, forKey: .providerID) ?? UUID()
        modelID = try c.decodeIfPresent(String.self, forKey: .modelID) ?? ""
        kind = try c.decodeIfPresent(ModelKind.self, forKey: .kind) ?? .chat
        supportsTools = try c.decodeIfPresent(Bool.self, forKey: .supportsTools) ?? true
        supportsVision = try c.decodeIfPresent(Bool.self, forKey: .supportsVision) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? ""
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature)
        topP = try c.decodeIfPresent(Double.self, forKey: .topP)
        maxTokens = try c.decodeIfPresent(Int.self, forKey: .maxTokens)
        maxContextCharacters = try c.decodeIfPresent(Int.self, forKey: .maxContextCharacters) ?? 8000
        settingsInitialized = try c.decodeIfPresent(Bool.self, forKey: .settingsInitialized) ?? false
        imageSize = try c.decodeIfPresent(String.self, forKey: .imageSize)
    }
}
