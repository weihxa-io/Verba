import Foundation
import CFNetwork

/// 汇率获取错误
enum ExchangeRateError: LocalizedError {
    case invalidCode(String)
    case httpStatus(Int)
    case failure

    var errorDescription: String? {
        switch self {
        case .invalidCode(let code):
            return String(format: L("无法识别的货币代码：%@"), code)
        case .httpStatus(let code):
            return String(format: L("汇率接口请求失败（HTTP %d）"), code)
        case .failure:
            return L("汇率接口返回异常")
        }
    }
}

/// 免费无密钥汇率客户端（open.er-api.com，每日更新）。
/// 结果按基准货币内存缓存 1 小时，减少请求。
actor ExchangeRateClient {
    static let shared = ExchangeRateClient()

    private struct CachedRates {
        let rates: [String: Double]
        let fetchedAt: Date
    }

    private var cache: [String: CachedRates] = [:]
    private let cacheTTL: TimeInterval = 3600

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        // macOS 的 URLSession 默认不读系统代理，需显式注入
        if let proxy = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any] {
            configuration.connectionProxyDictionary = proxy
        }
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration)
    }()

    /// 将 amount 从 from 货币换算为 to 货币
    func convert(amount: Double, from: String, to: String) async throws -> Double {
        let base = from.uppercased()
        let target = to.uppercased()
        let rates = try await rates(for: base)
        guard let rate = rates[target] else {
            throw ExchangeRateError.invalidCode(target)
        }
        return amount * rate
    }

    /// 取以 base 为基准的汇率表（1 base = rates[X] X）
    private func rates(for base: String) async throws -> [String: Double] {
        if let cached = cache[base], Date().timeIntervalSince(cached.fetchedAt) < cacheTTL {
            return cached.rates
        }

        guard let url = URL(string: "https://open.er-api.com/v6/latest/\(base)") else {
            throw ExchangeRateError.invalidCode(base)
        }
        let (data, response) = try await Self.session.data(from: url)
        guard let http = response as? HTTPURLResponse else {
            throw ExchangeRateError.failure
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ExchangeRateError.httpStatus(http.statusCode)
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["result"] as? String) == "success",
              let rates = root["rates"] as? [String: Double] else {
            throw ExchangeRateError.failure
        }

        cache[base] = CachedRates(rates: rates, fetchedAt: Date())
        return rates
    }
}
