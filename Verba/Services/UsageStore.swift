import Foundation

/// 统计维度
enum UsageDimension: String, CaseIterable, Identifiable {
    case total
    case provider
    case model

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .total: return L("总计")
        case .provider: return L("按服务商")
        case .model: return L("按模型")
        }
    }
}

/// 统计时间范围
enum UsageRange: String, CaseIterable, Identifiable {
    case d7
    case d30
    case d90
    case all

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .d7: return L("近 7 天")
        case .d30: return L("近 30 天")
        case .d90: return L("近 90 天")
        case .all: return L("全部")
        }
    }

    /// 覆盖天数；nil 表示全部
    var days: Int? {
        switch self {
        case .d7: return 7
        case .d30: return 30
        case .d90: return 90
        case .all: return nil
        }
    }
}

/// 图表数据点：某天某个系列（总计/服务商/模型）的 token 总量
struct UsageDailyPoint: Identifiable {
    let day: Date
    let series: String
    let total: Int
    var id: String { "\(day.timeIntervalSince1970)-\(series)" }
}

/// 用量统计仓库：全局单例，JSON 持久化
@MainActor
final class UsageStore: ObservableObject {
    static let shared = UsageStore()

    @Published private(set) var records: [UsageRecord] = []

    private var saveTask: Task<Void, Never>?
    private let calendar = Calendar.current

    private init() {
        load()
    }

    // MARK: - 写入

    /// 记录一次请求的用量；按 (天 + 服务商 + 模型) 聚合累加
    func record(providerID: UUID,
                providerName: String,
                modelConfigID: UUID,
                modelName: String,
                promptTokens: Int,
                completionTokens: Int,
                estimated: Bool) {
        guard promptTokens > 0 || completionTokens > 0 else { return }
        let day = calendar.startOfDay(for: Date())
        if let index = records.firstIndex(where: {
            calendar.isDate($0.day, inSameDayAs: day)
                && $0.providerID == providerID
                && $0.modelConfigID == modelConfigID
        }) {
            records[index].promptTokens += promptTokens
            records[index].completionTokens += completionTokens
            records[index].estimated = records[index].estimated || estimated
            // 刷新名称快照
            records[index].providerName = providerName
            records[index].modelName = modelName
        } else {
            records.append(UsageRecord(day: day,
                                       providerID: providerID,
                                       providerName: providerName,
                                       modelConfigID: modelConfigID,
                                       modelName: modelName,
                                       promptTokens: promptTokens,
                                       completionTokens: completionTokens,
                                       estimated: estimated))
        }
        scheduleSave()
    }

    // MARK: - 查询

    /// 今日总 token
    func totalToday() -> Int {
        let today = calendar.startOfDay(for: Date())
        return records
            .filter { calendar.isDate($0.day, inSameDayAs: today) }
            .reduce(0) { $0 + $1.totalTokens }
    }

    /// 指定范围的总 token
    func total(in range: UsageRange) -> Int {
        let start = rangeStart(range)
        return records
            .filter { start == nil || $0.day >= start! }
            .reduce(0) { $0 + $1.totalTokens }
    }

    /// 指定范围内是否存在估算数据
    func hasEstimated(in range: UsageRange) -> Bool {
        let start = rangeStart(range)
        return records.contains { ($0.day >= (start ?? .distantPast)) && $0.estimated }
    }

    /// 生成图表数据：范围内每一天 × 每个系列（缺失补 0）
    func dailyPoints(range: UsageRange, dimension: UsageDimension) -> [UsageDailyPoint] {
        let start = rangeStart(range) ?? earliestDay() ?? calendar.startOfDay(for: Date())
        let filtered = records.filter { $0.day >= start }
        let days = dayList(from: start)

        let seriesNames: [String]
        switch dimension {
        case .total:
            seriesNames = [L("总计")]
        case .provider:
            seriesNames = Array(Set(filtered.map(\.providerName))).sorted()
        case .model:
            seriesNames = Array(Set(filtered.map(\.modelName))).sorted()
        }

        var points: [UsageDailyPoint] = []
        for day in days {
            for name in seriesNames {
                let total = filtered
                    .filter { calendar.isDate($0.day, inSameDayAs: day) && seriesName(of: $0, dimension: dimension) == name }
                    .reduce(0) { $0 + $1.totalTokens }
                points.append(UsageDailyPoint(day: day, series: name, total: total))
            }
        }
        return points
    }

    /// Top 系列排行（按 token 降序）
    func topSeries(range: UsageRange, dimension: UsageDimension, limit: Int) -> [(name: String, total: Int)] {
        let start = rangeStart(range)
        let filtered = records.filter { start == nil || $0.day >= start! }
        var sums: [String: Int] = [:]
        for record in filtered {
            let name = seriesName(of: record, dimension: dimension)
            sums[name, default: 0] += record.totalTokens
        }
        return sums
            .map { (name: $0.key, total: $0.value) }
            .sorted { $0.total > $1.total }
            .prefix(limit)
            .map { $0 }
    }

    var isEmpty: Bool { records.isEmpty }

    // MARK: - 内部

    private func seriesName(of record: UsageRecord, dimension: UsageDimension) -> String {
        switch dimension {
        case .total: return L("总计")
        case .provider: return record.providerName
        case .model: return record.modelName
        }
    }

    private func rangeStart(_ range: UsageRange) -> Date? {
        guard let days = range.days else { return nil }
        let today = calendar.startOfDay(for: Date())
        return calendar.date(byAdding: .day, value: -(days - 1), to: today)
    }

    private func earliestDay() -> Date? {
        records.map(\.day).min()
    }

    private func dayList(from start: Date) -> [Date] {
        let today = calendar.startOfDay(for: Date())
        var days: [Date] = []
        var current = start
        while current <= today {
            days.append(current)
            guard let next = calendar.date(byAdding: .day, value: 1, to: current) else { break }
            current = next
        }
        return days
    }

    // MARK: - 持久化

    private static func fileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("usage.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL()) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        records = (try? decoder.decode([UsageRecord].self, from: data)) ?? []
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
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        let url = Self.fileURL()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
