import Foundation

/// 待办状态
enum TodoStatus: String {
    case pending
    case inProgress = "in_progress"
    case completed

    var displayName: String {
        switch self {
        case .pending: return L("待办")
        case .inProgress: return L("进行中")
        case .completed: return L("已完成")
        }
    }

    var systemImage: String {
        switch self {
        case .pending: return "circle"
        case .inProgress: return "circle.dotted"
        case .completed: return "checkmark.circle.fill"
        }
    }
}

/// 智能体计划中的一条待办（由模型通过 todo_write 工具维护，不持久化）
struct TodoItem: Identifiable, Equatable {
    let id = UUID()
    var content: String
    var status: TodoStatus
}
