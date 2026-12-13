import Foundation

/// 主窗口的顶层分区（最左侧竖条切换）
enum AppSection: String, CaseIterable, Identifiable {
    case chat
    case workflow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chat: return L("对话")
        case .workflow: return L("工作流")
        }
    }

    var symbol: String {
        switch self {
        case .chat: return "bubble.left.and.bubble.right"
        case .workflow: return "point.3.connected.trianglepath.dotted"
        }
    }
}
