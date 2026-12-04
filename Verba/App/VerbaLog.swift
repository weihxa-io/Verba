import Foundation
import os

/// 统一日志入口（macOS 统一日志系统）。
/// 使用：
///   VerbaLog.search.notice("…")
///   VerbaLog.keychain.error("… \(msg, privacy: .public)")
/// 查看：
///   Console.app 过滤 subsystem == "com.verba.verba"
///   或 `log stream --predicate 'subsystem == "com.verba.verba"' --level debug`
enum VerbaLog {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.verba.verba"

    /// 通用
    static let general = Logger(subsystem: subsystem, category: "general")
    /// 联网搜索
    static let search = Logger(subsystem: subsystem, category: "search")
    /// 内置本地搜索运行时（starry）
    static let starry = Logger(subsystem: subsystem, category: "starry")
    /// 钥匙串
    static let keychain = Logger(subsystem: subsystem, category: "keychain")
    /// 对话摘要
    static let summary = Logger(subsystem: subsystem, category: "summary")
    /// 内置工具调用
    static let tools = Logger(subsystem: subsystem, category: "tools")
    /// 会话与生成生命周期
    static let chat = Logger(subsystem: subsystem, category: "chat")
}
