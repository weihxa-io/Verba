import Foundation

/// 工作区模式：仅当会话绑定工作区时生效。
/// - `plan`：计划模式——只调研与规划，不执行写入/产出类操作。
/// - `work`：工作模式——正常执行（需确认的操作仍会停下确认）。
enum WorkspaceMode: String, Codable, CaseIterable, Identifiable {
    case plan
    case work

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .plan: return L("计划")
        case .work: return L("工作")
        }
    }

    var symbol: String {
        switch self {
        case .plan: return "list.bullet.clipboard"
        case .work: return "hammer"
        }
    }
}
