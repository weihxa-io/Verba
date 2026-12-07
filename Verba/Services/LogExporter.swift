import Foundation
import AppKit

/// 诊断日志导出：读取统一日志系统（subsystem = bundle id）中最近 24 小时记录，
/// 落盘到 ~/Library/Logs/知言/ 并在访达中显示，方便用户查看/附给开发者。
enum LogExporter {
    /// 日志目录：~/Library/Logs/知言
    static var logsDirectory: URL {
        let base = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent("知言", isDirectory: true)
    }

    /// 导出最近 24 小时日志到文件，完成后在访达中显示
    static func export() {
        let dir = logsDirectory
        let subsystem = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        let stamp = Self.timestamp()

        DispatchQueue.global(qos: .userInitiated).async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let outputURL = dir.appendingPathComponent("知言-\(stamp).log")

            var content = header(stamp: stamp, subsystem: subsystem)
            content += collectLogContents(subsystem: subsystem) ?? L("（未能读取系统日志，请查看实时日志）\n")

            do {
                try content.write(to: outputURL, atomically: true, encoding: .utf8)
            } catch {
                VerbaLog.general.error("导出日志失败：\(error.localizedDescription, privacy: .public)")
                return
            }
            VerbaLog.general.notice("已导出诊断日志：\(outputURL.path, privacy: .public)")
            DispatchQueue.main.async {
                NSWorkspace.shared.activateFileViewerSelecting([outputURL])
            }
        }
    }

    /// 打开日志文件夹
    static func openLogsFolder() {
        let dir = logsDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    // MARK: - 内部

    /// 运行 `/usr/bin/log show` 读取指定 subsystem 的日志；失败返回 nil
    private static func collectLogContents(subsystem: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = [
            "show",
            "--last", "24h",
            "--predicate", "subsystem == \"\(subsystem)\"",
            "--info", "--debug",
            "--style", "compact"
        ]

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private static func header(stamp: String, subsystem: String) -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        return """
        \(L("Verba 诊断日志"))
        \(L("导出时间："))\(stamp)
        \(L("版本："))\(version)(\(build))
        \(L("系统："))\(osVersion)
        subsystem: \(subsystem)

        ----------------------------------------

        """
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}
