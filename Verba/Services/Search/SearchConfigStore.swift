import Foundation

/// 搜索服务商类型
enum SearchProviderKind: String, Codable, CaseIterable, Identifiable {
    case none
    case bundled
    case firecrawl
    case duckduckgo
    case tavily
    case searxng
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return L("不启用")
        case .bundled: return L("内置搜索（本地）")
        case .firecrawl: return "Firecrawl"
        case .duckduckgo: return "DuckDuckGo"
        case .tavily: return "Tavily"
        case .searxng: return L("SearXNG（自建）")
        case .custom: return L("自定义接口")
        }
    }
}

/// 搜索触发方式
enum SearchTriggerMode: String, Codable, CaseIterable, Identifiable {
    /// 自动：支持工具的模型按需搜索，不支持工具的模型每题预检索
    case auto
    /// 每题必搜：所有问题都先联网检索再回答
    case always

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return L("自动（需要时搜索）")
        case .always: return L("每题必搜")
        }
    }
}

/// 联网搜索配置，全局单例
@MainActor
final class SearchConfigStore: ObservableObject {
    static let shared = SearchConfigStore()

    private let defaults: UserDefaults
    private let providerKindKey = "search.providerKind"
    private let searxngBaseURLKey = "search.searxngBaseURL"
    private let customURLTemplateKey = "search.customURLTemplate"
    private let resultCountKey = "search.resultCount"
    /// 全局结果条数范围
    static let resultCountRange = 1...20
    private let tavilyKeychainAccount = "search.tavily.apiKey"
    private let firecrawlKeychainAccount = "search.firecrawl.apiKey"
    private let triggerModeKey = "search.triggerMode"

    @Published var providerKind: SearchProviderKind {
        didSet { defaults.set(providerKind.rawValue, forKey: providerKindKey) }
    }

    @Published var triggerMode: SearchTriggerMode {
        didSet { defaults.set(triggerMode.rawValue, forKey: triggerModeKey) }
    }

    @Published var searxngBaseURL: String {
        didSet { defaults.set(searxngBaseURL, forKey: searxngBaseURLKey) }
    }

    @Published var customURLTemplate: String {
        didSet { defaults.set(customURLTemplate, forKey: customURLTemplateKey) }
    }

    /// 每次搜索返回的结果条数（全局，所有引擎通用）
    @Published var resultCount: Int {
        didSet { defaults.set(resultCount, forKey: resultCountKey) }
    }

    @Published var tavilyAPIKey: String {
        didSet { persistTavilyKey() }
    }

    @Published var firecrawlAPIKey: String {
        didSet { persistFirecrawlKey() }
    }

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        let effectiveKind = defaults.string(forKey: providerKindKey)
        // 默认不启用联网搜索；如需开启在设置里选择服务商
        self.providerKind = effectiveKind.flatMap(SearchProviderKind.init(rawValue:)) ?? .none

        let effectiveMode = defaults.string(forKey: triggerModeKey)
        self.triggerMode = effectiveMode.flatMap(SearchTriggerMode.init(rawValue:)) ?? .auto

        self.searxngBaseURL = defaults.string(forKey: searxngBaseURLKey) ?? ""
        self.customURLTemplate = defaults.string(forKey: customURLTemplateKey) ?? ""
        let storedCount = defaults.object(forKey: resultCountKey) as? Int
        self.resultCount = min(max(storedCount ?? 5, 1), 20)

        self.tavilyAPIKey = KeychainStore.read(account: tavilyKeychainAccount) ?? ""
        self.firecrawlAPIKey = KeychainStore.read(account: firecrawlKeychainAccount) ?? ""
    }

    /// 根据当前配置构造搜索服务，未配置时抛出明确错误
    func current() throws -> any SearchService {
        VerbaLog.search.notice("选择搜索服务商=\(self.providerKind.rawValue, privacy: .public)")
        switch providerKind {
        case .bundled:
            return StarrySearchService()
        case .firecrawl:
            let key = firecrawlAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                throw SearchError.missingConfig("请先填写 Firecrawl API Key")
            }
            return FirecrawlSearchService(apiKey: key)
        case .none:
            throw SearchError.missingConfig("未启用联网搜索")
        case .duckduckgo:
            return DuckDuckGoSearchService()
        case .tavily:
            let key = tavilyAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else {
                throw SearchError.missingConfig("请先填写 Tavily API Key")
            }
            return TavilySearchService(apiKey: key)
        case .searxng:
            let base = searxngBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !base.isEmpty else {
                throw SearchError.missingConfig("请先填写 SearXNG 实例地址")
            }
            return SearXNGSearchService(baseURL: base)
        case .custom:
            let template = customURLTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !template.isEmpty else {
                throw SearchError.missingConfig("请先填写自定义搜索地址")
            }
            return CustomSearchService(template: template)
        }
    }

    private func persistTavilyKey() {
        persist(tavilyAPIKey, account: tavilyKeychainAccount)
    }

    private func persistFirecrawlKey() {
        persist(firecrawlAPIKey, account: firecrawlKeychainAccount)
    }

    private func persist(_ value: String, account: String) {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty {
            KeychainStore.delete(account: account)
        } else {
            try? KeychainStore.save(key, account: account)
        }
    }
}
