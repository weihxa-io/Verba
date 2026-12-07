import Foundation
import CFNetwork

/// 单条搜索结果
struct SearchResult: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let url: String
    let snippet: String

    init(title: String, url: String, snippet: String) {
        // id 优先由 url 派生，url 为空时由外部保证唯一
        self.id = url.isEmpty ? UUID().uuidString : url
        self.title = title
        self.url = url
        self.snippet = snippet
    }
}

/// 搜索错误统一类型
enum SearchError: LocalizedError {
    case invalidURL
    case httpError(Int, String)
    case parseFailed
    case emptyResults
    case missingConfig(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L("搜索地址无效")
        case .httpError(let code, let body):
            if code == 0 {
                return body
            }
            if body.isEmpty {
                return String(format: L("搜索请求失败（HTTP %d）"), code)
            }
            return String(format: L("搜索请求失败（HTTP %d）：%@"), code, body)
        case .parseFailed:
            return L("搜索结果解析失败，页面结构可能已变化")
        case .emptyResults:
            return L("没有找到相关结果")
        case .missingConfig(let message):
            return message
        }
    }
}

/// 搜索服务统一接口，实现需为无状态值类型
protocol SearchService: Sendable {
    func search(query: String, count: Int) async throws -> [SearchResult]
}

// MARK: - 共享工具

/// 三家实现共享的 URLSession（15 秒超时，已注入系统代理）
private enum SearchHTTP {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        // macOS 的 URLSession 默认不读系统代理，需显式注入，否则用户开启 Clash / Surge 等后仍会直连境外端点
        if let proxy = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] {
            configuration.connectionProxyDictionary = proxy
        }
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration)
    }()

    /// 把网络层错误统一包装成 SearchError
    static func wrap(_ error: Error) -> Error {
        if let searchError = error as? SearchError {
            return searchError
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return SearchError.httpError(0, "请求超时，请检查网络连接")
            case .notConnectedToInternet, .networkConnectionLost:
                return SearchError.httpError(0, "网络不可用，请检查连接")
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return SearchError.httpError(0, "无法连接服务器，请检查网络或地址")
            default:
                return SearchError.httpError(0, String(format: L("网络错误：%@"), urlError.localizedDescription))
            }
        }
        return SearchError.httpError(0, String(format: L("网络错误：%@"), error.localizedDescription))
    }

    /// 校验 HTTP 状态码，非 2xx 抛 httpError
    static func validate(_ response: URLResponse, body: String) throws {
        guard let http = response as? HTTPURLResponse else {
            throw SearchError.httpError(0, "无效的服务器响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw SearchError.httpError(http.statusCode, body)
        }
    }
}

// MARK: - DuckDuckGo

/// 默认零配置搜索：抓取 DuckDuckGo 公开的 lite 页面
struct DuckDuckGoSearchService: SearchService {
    private static let endpoint = URL(string: "https://lite.duckduckgo.com/lite/")!

    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    func search(query: String, count: Int) async throws -> [SearchResult] {
        // 唯一允许的节流：每次请求前延迟 0.2s，降低被限流概率
        try? await Task.sleep(nanoseconds: 200_000_000)

        guard var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false) else {
            throw SearchError.invalidURL
        }
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components.url else {
            throw SearchError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        // 不带 UA 大概率被返回 403
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await SearchHTTP.session.data(for: request)
        } catch {
            throw SearchHTTP.wrap(error)
        }

        let html = String(decoding: data, as: UTF8.self)
        try SearchHTTP.validate(response, body: html)

        let links = Self.extractResultLinks(from: html)
        if links.isEmpty {
            throw SearchError.emptyResults
        }
        let snippets = Self.extractSnippets(from: html)

        let results = links.prefix(count).enumerated().map { index, link -> SearchResult in
            let snippet = index < snippets.count ? snippets[index] : ""
            return SearchResult(title: link.title, url: link.url, snippet: snippet)
        }
        return results
    }

    // MARK: 解析

    private struct RawLink {
        let url: String
        let title: String
    }

    /// 定位 `class='result-link'` 的 <a> 标签，提取 href 与文本
    private static func extractResultLinks(from html: String) -> [RawLink] {
        let pattern = "<a\\b[^>]*class=['\"]result-link['\"][^>]*>(.*?)</a>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        let matches = regex.matches(in: html, options: [], range: range)

        var links: [RawLink] = []
        for match in matches {
            guard let fullRange = Range(match.range, in: html) else { continue }
            let fullTag = String(html[fullRange])

            guard let href = firstMatch(pattern: "href=['\"]([^'\"]+)['\"]", in: fullTag) else { continue }
            var normalizedHref = decodeEntities(href)
            // DuckDuckGo 返回协议相对地址（//...），补全 scheme
            if normalizedHref.hasPrefix("//") {
                normalizedHref = "https:" + normalizedHref
            }

            let inner: String
            if match.numberOfRanges > 1, let innerRange = Range(match.range(at: 1), in: html) {
                inner = String(html[innerRange])
            } else {
                continue
            }
            let title = stripTags(inner)
            guard !normalizedHref.isEmpty else { continue }
            links.append(RawLink(url: normalizedHref, title: title))
        }
        return links
    }

    /// 定位 `class='result-snippet'` 的单元格，提取纯文本
    private static func extractSnippets(from html: String) -> [String] {
        let pattern = "<td\\b[^>]*class=['\"]result-snippet['\"][^>]*>(.*?)</td>"
        return allMatches(pattern: pattern, in: html).map { stripTags($0) }
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1,
              let captured = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[captured])
    }

    private static func allMatches(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, options: [], range: range).compactMap { match in
            guard match.numberOfRanges > 1, let captured = Range(match.range(at: 1), in: text) else {
                return nil
            }
            return String(text[captured])
        }
    }

    /// 去掉 HTML 标签并解码常见实体
    private static func stripTags(_ html: String) -> String {
        let withoutTags = html.replacingOccurrences(
            of: "<[^>]+>",
            with: "",
            options: .regularExpression
        )
        return decodeEntities(withoutTags).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ text: String) -> String {
        var result = text
        let entities: [(String, String)] = [
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&apos;", "'"),
            ("&nbsp;", " ")
        ]
        for (entity, replacement) in entities {
            result = result.replacingOccurrences(of: entity, with: replacement)
        }
        return result
    }
}

// MARK: - Tavily

/// Tavily 搜索 API，Key 通过请求体传递
struct TavilySearchService: SearchService {
    private static let endpoint = URL(string: "https://api.tavily.com/search")!

    let apiKey: String

    func search(query: String, count: Int) async throws -> [SearchResult] {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "api_key": apiKey,
            "query": query,
            "max_results": count
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await SearchHTTP.session.data(for: request)
        } catch {
            throw SearchHTTP.wrap(error)
        }

        let text = String(decoding: data, as: UTF8.self)
        try SearchHTTP.validate(response, body: text)

        struct Response: Decodable {
            struct Item: Decodable {
                let title: String
                let url: String
                let content: String
            }
            let results: [Item]
        }

        let decoded: Response
        do {
            decoded = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw SearchError.parseFailed
        }

        return decoded.results.map { item in
            SearchResult(title: item.title, url: item.url, snippet: item.content)
        }
    }
}

// MARK: - Firecrawl

/// Firecrawl 搜索，返回结构化 JSON，比抓 HTML 稳定
struct FirecrawlSearchService: SearchService {
    private static let endpoint = URL(string: "https://api.firecrawl.dev/v2/search")!

    let apiKey: String

    func search(query: String, count: Int) async throws -> [SearchResult] {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let body: [String: Any] = [
            "query": query,
            "limit": count
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await SearchHTTP.session.data(for: request)
        } catch {
            throw SearchHTTP.wrap(error)
        }

        let text = String(decoding: data, as: UTF8.self)
        try SearchHTTP.validate(response, body: text)

        struct Response: Decodable {
            struct DataField: Decodable {
                struct Item: Decodable {
                    let title: String?
                    let url: String?
                    let description: String?
                }
                let web: [Item]?
            }
            let success: Bool?
            let data: DataField?
        }

        let decoded: Response
        do {
            decoded = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw SearchError.parseFailed
        }

        let items = decoded.data?.web ?? []
        let results = items.compactMap { item -> SearchResult? in
            guard let url = item.url, !url.isEmpty else { return nil }
            return SearchResult(
                title: item.title ?? url,
                url: url,
                snippet: item.description ?? ""
            )
        }
        if results.isEmpty {
            throw SearchError.emptyResults
        }
        return results
    }
}

// MARK: - SearXNG

/// 用户自建的 SearXNG 实例，要求实例开启 JSON 输出
struct SearXNGSearchService: SearchService {
    let baseURL: String

    func search(query: String, count: Int) async throws -> [SearchResult] {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmedBase) else {
            throw SearchError.invalidURL
        }
        let path = components.path.hasSuffix("/") ? "\(components.path)search" : "\(components.path)/search"
        components.path = path
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components.url else {
            throw SearchError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await SearchHTTP.session.data(for: request)
        } catch {
            throw SearchHTTP.wrap(error)
        }

        let text = String(decoding: data, as: UTF8.self)
        try SearchHTTP.validate(response, body: text)

        // SearXNG 的 JSON 输出是对象 {"results": [...]}，而非裸数组
        struct Response: Decodable {
            struct Item: Decodable {
                let title: String?
                let url: String?
                let content: String?
            }
            let results: [Item]?
        }

        let decoded: Response
        do {
            decoded = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            // 返回 HTML 等非 JSON，通常是实例未开启 JSON 输出
            throw SearchError.missingConfig("该实例未开启 JSON 格式输出")
        }

        let items = decoded.results ?? []
        if items.isEmpty {
            throw SearchError.emptyResults
        }

        return items.compactMap { item in
            guard let url = item.url, !url.isEmpty else { return nil }
            return SearchResult(title: item.title ?? url, url: url, snippet: item.content ?? "")
        }
    }
}

// MARK: - 自定义接口

/// 自定义搜索接口：用户提供 URL 模板（含 `{query}` / `{count}` 占位符），
/// 期望返回 SearXNG 风格的 JSON `{"results":[{"title","url","content"}]}`（容错裸数组等）。
struct CustomSearchService: SearchService {
    let template: String

    func search(query: String, count: Int) async throws -> [SearchResult] {
        let url = try buildURL(query: query, count: count)

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await SearchHTTP.session.data(for: request)
        } catch {
            throw SearchHTTP.wrap(error)
        }

        let text = String(decoding: data, as: UTF8.self)
        try SearchHTTP.validate(response, body: text)

        return try Self.parse(data)
    }

    /// 用模板拼 URL：含 `{query}` 时做字符串替换，否则回退为追加 `q`/`limit` 查询项。
    private func buildURL(query: String, count: Int) throws -> URL {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("{query}") {
            var queryAllowed = CharacterSet.urlQueryAllowed
            queryAllowed.subtract(CharacterSet(charactersIn: "&=+?#"))
            let encoded = query.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? query
            let filled = trimmed
                .replacingOccurrences(of: "{query}", with: encoded)
                .replacingOccurrences(of: "{count}", with: "\(count)")
            guard let url = URL(string: filled) else { throw SearchError.invalidURL }
            return url
        }

        guard var components = URLComponents(string: trimmed) else { throw SearchError.invalidURL }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: "q", value: query))
        items.append(URLQueryItem(name: "limit", value: "\(count)"))
        components.queryItems = items
        guard let url = components.url else { throw SearchError.invalidURL }
        return url
    }

    /// 容错解析：支持 `{"results":[...]}`、裸数组、`{"data":[...]}`，字段支持多种别名。
    private static func parse(_ data: Data) throws -> [SearchResult] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw SearchError.parseFailed
        }
        let items: [[String: Any]]
        if let object = root as? [String: Any], let array = object["results"] as? [[String: Any]] {
            items = array
        } else if let array = root as? [[String: Any]] {
            items = array
        } else if let object = root as? [String: Any], let array = object["data"] as? [[String: Any]] {
            items = array
        } else {
            throw SearchError.parseFailed
        }

        let results = items.compactMap { item -> SearchResult? in
            guard let url = item["url"] as? String, !url.isEmpty else { return nil }
            let title = (item["title"] as? String) ?? url
            let snippet = (item["content"] as? String)
                ?? (item["description"] as? String)
                ?? (item["snippet"] as? String)
                ?? (item["body"] as? String)
                ?? ""
            return SearchResult(title: title, url: url, snippet: snippet)
        }
        if results.isEmpty {
            throw SearchError.emptyResults
        }
        return results
    }
}

