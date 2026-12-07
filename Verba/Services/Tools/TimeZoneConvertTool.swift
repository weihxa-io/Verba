import Foundation

/// 内置工具：时区换算。支持 IANA 标识（如 Asia/Shanghai）与 UTC/GMT 偏移（如 UTC+8、GMT-5、UTC+05:30）。
struct TimeZoneConvertTool: BuiltinTool {
    let name = "timezone_convert"
    var displayName: String { L("时区换算") }
    let defaultsKey = "tools.timezone_convert"
    let enabledByDefault = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("当需要把某个时间从一个时区换算到另一个时区时调用。时区用 IANA 标识（如 Asia/Shanghai、America/New_York）或 UTC 偏移（如 UTC+8、UTC-5、UTC+05:30）。time 省略时使用当前时间。",
                                 "Call this tool to convert a time from one time zone to another. Use IANA identifiers (e.g., Asia/Shanghai, America/New_York) or UTC offsets (e.g., UTC+8, UTC-5, UTC+05:30). Omit time to use the current time."),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "time": .object([
                        "type": .string("string"),
                        "description": .string("源时间，格式 yyyy-MM-dd HH:mm，例如 2026-11-29 14:30；省略则用当前时间")
                    ]),
                    "fromTZ": .object([
                        "type": .string("string"),
                        "description": .string("源时区，如 Asia/Shanghai 或 UTC+8")
                    ]),
                    "toTZ": .object([
                        "type": .string("string"),
                        "description": .string("目标时区，如 America/New_York 或 UTC-5")
                    ])
                ]),
                "required": .array([.string("fromTZ"), .string("toTZ")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        guard let fromRaw = ToolArguments.string(arguments, "fromTZ"),
              let toRaw = ToolArguments.string(arguments, "toTZ") else {
            return toolText("时区换算失败：缺少时区参数", "Time conversion failed: missing time zone")
        }
        guard let fromTZ = Self.timeZone(from: fromRaw) else {
            return String(format: toolText("时区换算失败：无法识别源时区 %@", "Time conversion failed: unrecognized source zone %@"), fromRaw)
        }
        guard let toTZ = Self.timeZone(from: toRaw) else {
            return String(format: toolText("时区换算失败：无法识别目标时区 %@", "Time conversion failed: unrecognized target zone %@"), toRaw)
        }

        let sourceDate: Date
        if let timeText = ToolArguments.string(arguments, "time") {
            guard let parsed = Self.parse(timeText, in: fromTZ) else {
                return toolText("时区换算失败：时间格式应为 yyyy-MM-dd HH:mm，例如 2026-11-29 14:30", "Time conversion failed: use yyyy-MM-dd HH:mm, e.g. 2026-11-29 14:30")
            }
            sourceDate = parsed
        } else {
            sourceDate = Date()
        }

        let fromText = Self.format(sourceDate, in: fromTZ)
        let toText = Self.format(sourceDate, in: toTZ)
        let fromLabel = fromTZ.identifier
        let toLabel = toTZ.identifier
        return String(format: toolText("时区换算：%@（%@）= %@（%@）", "Time conversion: %@ (%@) = %@ (%@)"), fromText, fromLabel, toText, toLabel)
    }

    /// 解析时区：优先 IANA 标识，其次 UTC/GMT 偏移
    static func timeZone(from raw: String) -> TimeZone? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if let tz = TimeZone(identifier: trimmed) {
            return tz
        }
        if let seconds = parseOffsetSeconds(trimmed) {
            return TimeZone(secondsFromGMT: seconds)
        }
        return nil
    }

    /// 解析 UTC+8 / GMT-5 / UTC+05:30 形式的固定偏移
    static func parseOffsetSeconds(_ raw: String) -> Int? {
        let upper = raw.uppercased()
        guard upper.hasPrefix("UTC") || upper.hasPrefix("GMT") else { return nil }
        let rest = String(upper.dropFirst(3))
        if rest.isEmpty { return 0 }
        guard let sign = rest.first, sign == "+" || sign == "-" else { return nil }
        let body = rest.dropFirst()
        let parts = body.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        guard let hourPart = parts.first, let hour = Int(hourPart) else { return nil }
        var minutes = 0
        if parts.count > 1, let minute = Int(parts[1]) {
            minutes = minute
        }
        let total = hour * 3600 + minutes * 60
        return sign == "-" ? -total : total
    }

    /// 解析 yyyy-MM-dd HH:mm
    private static func parse(_ text: String, in timeZone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)
    }

    /// 按指定时区格式化输出
    private static func format(_ date: Date, in timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm EEEE"
        return formatter.string(from: date)
    }
}
