import Foundation

/// 一次生成的运行轨迹（可观测时间线）。内存保留最近若干次，完成后持久化到 verba.sqlite，用于「运行详情」查看。
struct RunTrace: Identifiable, Codable, Sendable {
    let id: UUID
    let conversationID: UUID
    let startedAt: Date
    var finishedAt: Date?
    var events: [TraceEvent]

    /// 累计 token（各事件之和）
    var totalTokens: Int {
        events.compactMap(\.tokens).reduce(0, +)
    }

    var isRunning: Bool { finishedAt == nil }
}

/// 轨迹中的单个事件
struct TraceEvent: Identifiable, Codable, Sendable {
    enum Kind: String, Codable {
        case runStart
        case modelRequest
        case modelResponse
        case toolCall
        case toolResult
        case todo
        case handoff
        case guardrail
        case subAgent
        case error
        case runEnd

        var systemImage: String {
            switch self {
            case .runStart: return "play.circle"
            case .modelRequest: return "arrow.up.circle"
            case .modelResponse: return "arrow.down.circle"
            case .toolCall: return "wrench.and.screwdriver"
            case .toolResult: return "checkmark.circle"
            case .todo: return "checklist"
            case .handoff: return "arrow.left.arrow.right.circle"
            case .guardrail: return "shield"
            case .subAgent: return "person.2.circle"
            case .error: return "exclamationmark.triangle"
            case .runEnd: return "flag.checkered"
            }
        }
    }

    enum Status: String, Codable, Sendable {
        case running
        case done
        case failed
    }

    let id: UUID
    let at: Date
    let kind: Kind
    let title: String
    let detail: String?
    let status: Status
    let durationMs: Int?
    let tokens: Int?

    init(kind: Kind,
         title: String,
         detail: String? = nil,
         status: Status = .done,
         durationMs: Int? = nil,
         tokens: Int? = nil,
         at: Date = Date()) {
        self.id = UUID()
        self.at = at
        self.kind = kind
        self.title = title
        self.detail = detail
        self.status = status
        self.durationMs = durationMs
        self.tokens = tokens
    }
}
