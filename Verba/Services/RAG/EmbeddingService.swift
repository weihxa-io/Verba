import Foundation

enum EmbeddingError: LocalizedError {
    case http(Int, String)
    case empty
    case decoding

    var errorDescription: String? {
        switch self {
        case .http(let code, let body):
            return String(format: L("向量接口错误（HTTP %d）%@"), code, body.isEmpty ? "" : "：\(body)")
        case .empty: return L("向量接口未返回数据")
        case .decoding: return L("向量接口响应解析失败")
        }
    }
}

/// OpenAI 兼容的向量嵌入调用（/v1/embeddings）
enum EmbeddingService {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        return URLSession(configuration: config)
    }()

    private struct Request: Encodable {
        let model: String
        let input: [String]
    }

    private struct Response: Decodable {
        struct Item: Decodable {
            let embedding: [Float]
            let index: Int
        }
        let data: [Item]
    }

    /// 批量嵌入；返回与输入等长、按 index 排序的向量数组
    static func embed(_ texts: [String], baseURL: String, apiKey: String, model: String) async throws -> [[Float]] {
        guard !texts.isEmpty else { return [] }
        guard let url = URL(string: baseURL) else { throw EmbeddingError.http(0, "地址无效") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(Request(model: model, input: texts))

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw EmbeddingError.decoding }
        guard (200..<300).contains(http.statusCode) else {
            throw EmbeddingError.http(http.statusCode, String(decoding: data, as: UTF8.self).prefix(300).description)
        }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else { throw EmbeddingError.decoding }
        guard !decoded.data.isEmpty else { throw EmbeddingError.empty }
        return decoded.data.sorted { $0.index < $1.index }.map { $0.embedding }
    }
}
