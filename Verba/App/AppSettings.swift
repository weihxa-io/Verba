import Foundation

/// 应用级设置：单例，持久化到 UserDefaults（整体编码为一段 JSON）
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var baseURL: String { didSet { save() } }
    @Published var model: String { didSet { save() } }
    @Published var systemPrompt: String { didSet { save() } }
    @Published var temperature: Double? { didSet { save() } }
    @Published var maxTokens: Int? { didSet { save() } }
    @Published var topP: Double? { didSet { save() } }
    @Published var maxContextCharacters: Int { didSet { save() } }

    private let defaults: UserDefaults
    private static let storageKey = "appSettings"

    // 阶段 1 遗留的 UserDefaults 键，仅用于首次迁移
    private static let legacyBaseURLKey = "baseURL"
    private static let legacyModelKey = "model"

    private struct Stored: Codable {
        var baseURL: String
        var model: String
        var systemPrompt: String
        var temperature: Double?
        var maxTokens: Int?
        var topP: Double?
        var maxContextCharacters: Int
    }

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let data = defaults.data(forKey: Self.storageKey),
           let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            baseURL = stored.baseURL
            model = stored.model
            systemPrompt = stored.systemPrompt
            temperature = stored.temperature
            maxTokens = stored.maxTokens
            topP = stored.topP
            maxContextCharacters = stored.maxContextCharacters
        } else {
            // 首次运行：优先沿用阶段 1 写入的旧键，避免用户已配置的地址/模型丢失
            baseURL = defaults.string(forKey: Self.legacyBaseURLKey)
                ?? "https://api.openai.com/v1/chat/completions"
            model = defaults.string(forKey: Self.legacyModelKey) ?? "gpt-4o-mini"
            systemPrompt = ""
            temperature = 0.7
            maxTokens = nil
            topP = 1.0
            maxContextCharacters = 8000
            save()
        }
    }

    private func save() {
        let stored = Stored(baseURL: baseURL,
                            model: model,
                            systemPrompt: systemPrompt,
                            temperature: temperature,
                            maxTokens: maxTokens,
                            topP: topP,
                            maxContextCharacters: maxContextCharacters)
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
