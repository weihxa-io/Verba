import Foundation

/// 文件内容超长时的截断方式
enum PasteTruncationMode: String, CaseIterable, Identifiable {
    /// 保留开头
    case head
    /// 保留末尾
    case tail
    /// 开头 + 末尾，中间省略
    case both

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .head: return L("取开头")
        case .tail: return L("取末尾")
        case .both: return L("开头+末尾")
        }
    }

    /// 按给定上限截断文本；返回截断后的文本（`both` 会在中间插入省略标记）
    func apply(to text: String, limit: Int) -> String {
        guard limit > 0, text.count > limit else { return text }
        switch self {
        case .head:
            return String(text.prefix(limit))
        case .tail:
            return String(text.suffix(limit))
        case .both:
            let half = limit / 2
            let head = String(text.prefix(half))
            let tail = String(text.suffix(half))
            let omitted = text.count - half * 2
            return head + String(format: L("\n\n……（此处省略 %d 字）……\n\n"), omitted) + tail
        }
    }
}
