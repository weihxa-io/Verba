import Foundation

/// 版本更新检查：查询 GitHub Releases，仅提示新版本（不下载、不自动更新）。
@MainActor
final class UpdateChecker: ObservableObject {
    /// 提示内容：发现新版 / 已是最新 / 检查失败
    enum Prompt: Identifiable {
        case available(ReleaseInfo)
        case upToDate(String)
        case failed(String)

        var id: String {
            switch self {
            case .available(let release): return "available-\(release.tagName)"
            case .upToDate: return "upToDate"
            case .failed: return "failed"
            }
        }

        var title: String {
            switch self {
            case .available(let release): return String(format: L("发现新版本 %@"), release.displayVersion)
            case .upToDate: return L("已是最新版本")
            case .failed: return L("检查更新失败")
            }
        }

        var message: String {
            switch self {
            case .available(let release):
                let note = (release.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let summary = note.isEmpty ? L("有新版本可用，是否前往下载？") : String(note.prefix(300))
                return summary
            case .upToDate(let version):
                return String(format: L("当前版本 %@ 已是最新。"), version)
            case .failed(let reason):
                return reason
            }
        }
    }

    static let shared = UpdateChecker()

    @Published var prompt: Prompt?

    private let owner = "weihxa-io"
    private let repo = "Verba"

    private static let lastCheckKey = "update.lastCheckAt"
    private static let skippedTagKey = "update.skippedTag"
    private static let throttle: TimeInterval = 24 * 60 * 60

    private init() {}

    /// 启动时检查：24h 节流、跳过已忽略版本、失败静默
    func checkOnLaunchIfNeeded() async {
        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: Self.lastCheckKey) as? Date,
           Date().timeIntervalSince(last) < Self.throttle {
            VerbaLog.general.debug("跳过启动更新检查（24h 内已检查）")
            return
        }
        defaults.set(Date(), forKey: Self.lastCheckKey)

        guard let release = await fetchLatest(), isNewer(release) else { return }
        if defaults.string(forKey: Self.skippedTagKey) == release.tagName {
            VerbaLog.general.debug("已忽略版本 \(release.tagName, privacy: .public)")
            return
        }
        VerbaLog.general.notice("发现新版本 \(release.displayVersion, privacy: .public)")
        prompt = .available(release)
    }

    /// 手动检查：不受节流与忽略限制，总是给出回执
    func checkManually() async {
        UserDefaults.standard.set(Date(), forKey: Self.lastCheckKey)
        guard let release = await fetchLatest() else {
            prompt = .failed("无法获取版本信息，请检查网络后重试。")
            return
        }
        if isNewer(release) {
            VerbaLog.general.notice("发现新版本 \(release.displayVersion, privacy: .public)（手动检查）")
            prompt = .available(release)
        } else {
            prompt = .upToDate(currentVersion)
        }
    }

    /// 忽略某版本，之后启动不再提示
    func skip(_ release: ReleaseInfo) {
        UserDefaults.standard.set(release.tagName, forKey: Self.skippedTagKey)
        VerbaLog.general.notice("已忽略版本 \(release.tagName, privacy: .public)")
    }

    // MARK: - 网络

    private func fetchLatest() async -> ReleaseInfo? {
        guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/releases/latest") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("知言/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 15

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            guard http.statusCode == 200 else {
                // 404：尚无 Release；403：匿名接口限流；均按"无更新"处理
                VerbaLog.general.debug("更新检查返回 HTTP \(http.statusCode, privacy: .public)")
                return nil
            }
            return try JSONDecoder().decode(ReleaseInfo.self, from: data)
        } catch {
            VerbaLog.general.error("更新检查失败：\(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    // MARK: - 版本比较

    private var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    private func isNewer(_ release: ReleaseInfo) -> Bool {
        Self.compare(release.displayVersion, currentVersion) > 0
    }

    /// 语义化版本比较：>0 表示 a 比 b 新
    static func compare(_ a: String, _ b: String) -> Int {
        let lhs = components(a)
        let rhs = components(b)
        for i in 0..<3 where lhs[i] != rhs[i] {
            return lhs[i] - rhs[i]
        }
        return 0
    }

    /// 取前 3 段数字，缺失补 0，忽略后缀（如 -beta）
    private static func components(_ version: String) -> [Int] {
        var parts = version.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        while parts.count < 3 { parts.append(0) }
        return Array(parts.prefix(3))
    }
}
