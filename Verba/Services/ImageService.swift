import Foundation

enum ImageError: LocalizedError {
    case invalidURL
    case missingAPIKey
    case invalidResponse
    case emptyData
    case decodeFailed
    case downloadFailed(Int)
    case httpError(Int, String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L("请求地址无效，请在设置中检查 Base URL")
        case .missingAPIKey:
            return L("未配置 API Key，请在设置中填写并保存")
        case .invalidResponse:
            return L("接口返回格式不支持")
        case .emptyData:
            return L("接口未返回图片数据")
        case .decodeFailed:
            return L("图片数据解析失败")
        case .downloadFailed(let code):
            return String(format: L("图片下载失败（HTTP %d）"), code)
        case .httpError(let code, let body):
            return Self.message(for: code, body: body)
        case .timeout:
            return L("生成超时，图片可能较大，请稍后重试")
        }
    }

    /// 按 HTTP 状态码给出面向用户的中文提示
    private static func message(for code: Int, body: String) -> String {
        switch code {
        case 401, 403:
            return L("API Key 无效或权限不足")
        case 404:
            return L("模型不存在或未开通")
        case 429:
            return L("请求过于频繁，请稍后再试")
        case 500...599:
            return L("服务端错误，请稍后重试")
        default:
            let detail = body.isEmpty ? "" : "：\(body)"
            return String(format: L("服务器返回错误（HTTP %d）%@"), code, detail)
        }
    }
}

struct ImageService {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 300
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()

    /// 下载图片用的会话，超时更短
    private static let downloadSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 30
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()

    private struct RequestBody: Encodable {
        let model: String
        let prompt: String
        let n: Int
        let size: String
    }

    private struct Response: Decodable {
        struct Item: Decodable {
            let b64_json: String?
            let url: String?
        }
        /// 服务商返回的用量（可能缺失；自建/按张计费的接口一般没有）
        struct Usage: Decodable {
            let prompt_tokens: Int?
            let completion_tokens: Int?
            let input_tokens: Int?
            let output_tokens: Int?
            let total_tokens: Int?
        }
        let data: [Item]
        let usage: Usage?
    }

    /// 生成图片，返回 PNG 数据（不落盘）
    static func generate(prompt: String,
                         model: ModelConfig,
                         provider: Provider,
                         apiKey: String,
                         size: String = "1024x1024") async throws -> Data {
        guard !apiKey.isEmpty else { throw ImageError.missingAPIKey }

        let base = provider.baseURL.hasSuffix("/") ? String(provider.baseURL.dropLast()) : provider.baseURL
        guard let url = URL(string: base + "/v1/images/generations") else {
            throw ImageError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

        let payload = RequestBody(model: model.modelID, prompt: prompt, n: 1, size: size)
        request.httpBody = try JSONEncoder().encode(payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError where error.code == .timedOut {
            throw ImageError.timeout
        }

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw ImageError.httpError(http.statusCode, String(body.prefix(500)))
        }

        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
            throw ImageError.invalidResponse
        }
        guard let item = decoded.data.first else {
            throw ImageError.emptyData
        }

        // 用量：服务端返回 usage 才记录（拿不到就忽略）
        if let u = decoded.usage {
            let rawP = u.prompt_tokens ?? u.input_tokens ?? 0
            let c = u.completion_tokens ?? u.output_tokens ?? 0
            // 只有 total 时按 total 记
            let p = (rawP > 0 || c > 0) ? rawP : (u.total_tokens ?? 0)
            if p > 0 || c > 0 {
                await MainActor.run {
                    UsageStore.shared.record(providerID: provider.id,
                                             providerName: provider.name,
                                             modelConfigID: model.id,
                                             modelName: model.displayName,
                                             promptTokens: p,
                                             completionTokens: c,
                                             estimated: false)
                }
            }
        }

        // 优先 b64_json，其次 url
        if let b64 = item.b64_json {
            guard let imageData = Data(base64Encoded: b64) else {
                throw ImageError.decodeFailed
            }
            return imageData
        }
        if let urlString = item.url, let imageURL = URL(string: urlString) {
            return try await download(from: imageURL)
        }
        throw ImageError.invalidResponse
    }

    /// 从远端 URL 拉取图片数据
    private static func download(from url: URL) async throws -> Data {
        do {
            let (data, response) = try await downloadSession.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw ImageError.downloadFailed(http.statusCode)
            }
            return data
        } catch let error as URLError where error.code == .timedOut {
            throw ImageError.timeout
        }
    }
}
