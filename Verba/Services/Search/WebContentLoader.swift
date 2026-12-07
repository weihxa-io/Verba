import Foundation
import CFNetwork

/// 正文抓取错误
enum WebContentError: LocalizedError {
    case invalidURL
    case httpStatus(Int)
    case empty

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L("网页地址无效")
        case .httpStatus(let code):
            return String(format: L("正文抓取失败（HTTP %d）"), code)
        case .empty:
            return L("正文内容为空")
        }
    }
}

/// 通过 Firecrawl 抓取网页正文，返回 Markdown 文本。
/// 失败抛错，由调用方决定是否静默降级到 snippet。
struct WebContentLoader: Sendable {
    static let shared = WebContentLoader()

    /// UserDefaults 键：是否对搜索结果做正文抓取（默认关闭）
    static let enabledDefaultsKey = "search.fetchBody"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledDefaultsKey) as? Bool ?? false
    }

    private static let endpoint = "https://api.firecrawl.dev/v2/scrape"

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        // macOS 的 URLSession 默认不读系统代理，需显式注入，否则开启 Clash / Surge 后仍会直连境外端点
        if let proxy = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] {
            configuration.connectionProxyDictionary = proxy
        }
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration)
    }()

    /// 抓取单个 URL 的正文，成功返回截断到 limit 字符的文本
    func fetch(urlString: String, limit: Int) async throws -> String {
        guard !urlString.isEmpty,
              let target = URL(string: Self.endpoint) else {
            throw WebContentError.invalidURL
        }

        var request = URLRequest(url: target)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "url": urlString,
            "formats": ["markdown"]
        ])

        // 保留原始错误（如超时），便于日志诊断；调用方统一降级到 snippet
        let (data, response) = try await Self.session.data(for: request)

        guard let http = response as? HTTPURLResponse else {
            throw WebContentError.invalidURL
        }
        guard (200..<300).contains(http.statusCode) else {
            throw WebContentError.httpStatus(http.statusCode)
        }

        let markdown = Self.extractMarkdown(from: data)
        let text = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw WebContentError.empty
        }
        if text.count > limit {
            return String(text.prefix(limit))
        }
        return text
    }

    /// 从 Firecrawl 响应中取出 data.markdown
    private static func extractMarkdown(from data: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any],
              let markdown = payload["markdown"] as? String else {
            return ""
        }
        return markdown
    }
}
