import Foundation

/// 全局模型配置仓库：管理服务商与模型，负责 JSON 持久化与 Keychain 读写
@MainActor
final class ModelsStore: ObservableObject {
    static let shared = ModelsStore()

    @Published private(set) var providers: [Provider] = []
    @Published private(set) var models: [ModelConfig] = []
    /// 指定的摘要模型（用于压缩旧对话）；nil 表示跟随会话模型
    @Published private(set) var summaryModelID: UUID?
    /// 默认图片生成模型；nil 表示未配置（不启用 generate_image 工具）
    @Published private(set) var imageModelID: UUID?

    private let summaryModelKey = "settings.summaryModelID"
    static let imageModelKey = "settings.imageModelID"
    private var saveTask: Task<Void, Never>?

    init() {
        loadProviders()
        loadModels()
        loadSummaryModel()
        loadImageModel()
    }

    // MARK: - 查询

    func provider(for id: UUID) -> Provider? {
        providers.first { $0.id == id }
    }

    func model(for id: UUID) -> ModelConfig? {
        models.first { $0.id == id }
    }

    func models(for kind: ModelKind) -> [ModelConfig] {
        models.filter { $0.kind == kind }
    }

    func models(for providerID: UUID) -> [ModelConfig] {
        models.filter { $0.providerID == providerID }
    }

    func getKey(for provider: Provider) -> String? {
        KeychainStore.read(account: provider.keychainAccount)
    }

    // MARK: - 摘要模型

    /// 设置摘要模型（全局唯一）；传 nil 表示跟随会话模型
    func setSummaryModel(_ id: UUID?) {
        summaryModelID = id
        if let id {
            UserDefaults.standard.set(id.uuidString, forKey: summaryModelKey)
        } else {
            UserDefaults.standard.removeObject(forKey: summaryModelKey)
        }
    }

    /// 加载并校验摘要模型：不存在或非对话类则清空
    private func loadSummaryModel() {
        guard let raw = UserDefaults.standard.string(forKey: summaryModelKey),
              let id = UUID(uuidString: raw),
              let model = model(for: id), model.kind == .chat else {
            summaryModelID = nil
            UserDefaults.standard.removeObject(forKey: summaryModelKey)
            return
        }
        summaryModelID = id
    }

    // MARK: - 默认图片模型

    /// 设置默认图片生成模型；传 nil 表示未配置
    func setImageModel(_ id: UUID?) {
        imageModelID = id
        if let id {
            UserDefaults.standard.set(id.uuidString, forKey: Self.imageModelKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.imageModelKey)
        }
    }

    /// 加载并校验图片模型：不存在或非图片类则清空
    private func loadImageModel() {
        guard let raw = UserDefaults.standard.string(forKey: Self.imageModelKey),
              let id = UUID(uuidString: raw),
              let model = model(for: id), model.kind == .image else {
            imageModelID = nil
            UserDefaults.standard.removeObject(forKey: Self.imageModelKey)
            return
        }
        imageModelID = id
    }

    // MARK: - 服务商

    @discardableResult
    func addProvider(name: String, baseURL: String, apiKey: String) -> Provider {
        let provider = Provider(name: name, baseURL: normalizeBaseURL(baseURL))
        if !apiKey.isEmpty {
            saveKey(apiKey, account: provider.keychainAccount)
        }
        providers.append(provider)
        scheduleSave()
        return provider
    }

    func updateProvider(_ provider: Provider, newKey: String?) {
        guard let index = providers.firstIndex(where: { $0.id == provider.id }) else { return }
        var updated = provider
        updated.baseURL = normalizeBaseURL(provider.baseURL)
        providers[index] = updated
        if let newKey, !newKey.isEmpty {
            saveKey(newKey, account: updated.keychainAccount)
        }
        scheduleSave()
    }

    private func saveKey(_ key: String, account: String) {
        do {
            try KeychainStore.save(key, account: account)
        } catch {
            VerbaLog.keychain.error("保存 Key 失败：\(error.localizedDescription, privacy: .public)")
        }
    }

    /// 删除服务商：连带删除其名下模型与 Keychain 中的 Key
    func removeProvider(_ id: UUID) {
        guard let provider = provider(for: id) else { return }
        providers.removeAll { $0.id == id }
        models.removeAll { $0.providerID == id }
        KeychainStore.delete(account: provider.keychainAccount)
        // 摘要模型若属于被删服务商，回退到"跟随会话模型"
        if let summaryID = summaryModelID, model(for: summaryID) == nil {
            setSummaryModel(nil)
        }
        if let imageID = imageModelID, model(for: imageID) == nil {
            setImageModel(nil)
        }
        scheduleSave()
    }

    // MARK: - 模型

    @discardableResult
    func addModel(_ model: ModelConfig) -> ModelConfig {
        models.append(model)
        scheduleSave()
        return model
    }

    func updateModel(_ model: ModelConfig) {
        guard let index = models.firstIndex(where: { $0.id == model.id }) else { return }
        models[index] = model
        scheduleSave()
    }

    func removeModel(_ id: UUID) {
        models.removeAll { $0.id == id }
        // 删除的是摘要模型则回退到"跟随会话模型"
        if summaryModelID == id {
            setSummaryModel(nil)
        }
        if imageModelID == id {
            setImageModel(nil)
        }
        scheduleSave()
    }

    // MARK: - 工具

    /// 由根地址拼接完整的对话补全 endpoint（兼容 OpenAI/DeepSeek/Ollama 等）
    static func chatEndpoint(for provider: Provider) -> String {
        provider.baseURL + "/v1/chat/completions"
    }

    /// 由根地址拼接向量嵌入 endpoint
    static func embeddingsEndpoint(for provider: Provider) -> String {
        provider.baseURL + "/v1/embeddings"
    }

    /// 由根地址拼接图片生成 endpoint
    static func imageEndpoint(for provider: Provider) -> String {
        provider.baseURL + "/v1/images/generations"
    }

    /// 去除首尾空白并删除末尾多余的 "/"
    private func normalizeBaseURL(_ url: String) -> String {
        var result = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    // MARK: - 持久化

    private static func directoryURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true)
    }

    private static func providersURL() -> URL {
        directoryURL().appendingPathComponent("providers.json")
    }

    private static func modelsURL() -> URL {
        directoryURL().appendingPathComponent("models.json")
    }

    private func loadProviders() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        providers = PersistKV.load(store: "providers", legacy: Self.providersURL(), as: [Provider].self, decoder: decoder) ?? []
    }

    private func loadModels() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var loaded = PersistKV.load(store: "models", legacy: Self.modelsURL(), as: [ModelConfig].self, decoder: decoder) ?? []

        // 一次性迁移：旧模型缺失每模型生成参数时，从当前全局设置继承并标记完成
        let seed = AppSettings.shared
        var migrated = false
        for i in loaded.indices where !loaded[i].settingsInitialized {
            loaded[i].systemPrompt = seed.systemPrompt
            loaded[i].temperature = seed.temperature
            loaded[i].topP = seed.topP
            loaded[i].maxTokens = seed.maxTokens
            loaded[i].maxContextCharacters = max(seed.maxContextCharacters, 1)
            loaded[i].settingsInitialized = true
            migrated = true
        }
        models = loaded
        if migrated { scheduleSave() }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    private func saveNow() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        PersistKV.save(providers, store: "providers", encoder: encoder)
        PersistKV.save(models, store: "models", encoder: encoder)
    }
}
