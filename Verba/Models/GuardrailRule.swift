import Foundation

/// 护栏作用范围
enum GuardrailScope: String, Codable, CaseIterable, Identifiable {
    case input
    case output
    case both

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .input: return L("输入")
        case .output: return L("输出")
        case .both: return L("输入+输出")
        }
    }

    func includes(_ scope: GuardrailScope) -> Bool {
        self == .both || self == scope
    }
}

/// 命中护栏后的动作
enum GuardrailAction: String, Codable, CaseIterable, Identifiable {
    case block
    case warn

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .block: return L("拦截")
        case .warn: return L("提示")
        }
    }
}

/// 一条护栏规则（关键词或正则）
struct GuardrailRule: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var pattern: String
    var isRegex: Bool
    var scope: GuardrailScope
    var action: GuardrailAction
    var enabled: Bool

    init(id: UUID = UUID(),
         name: String = "",
         pattern: String = "",
         isRegex: Bool = false,
         scope: GuardrailScope = .both,
         action: GuardrailAction = .warn,
         enabled: Bool = true) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.isRegex = isRegex
        self.scope = scope
        self.action = action
        self.enabled = enabled
    }
}

/// 工具审批策略（人在环）
enum ToolPolicy: String, Codable, CaseIterable, Identifiable {
    case auto
    case ask
    case deny

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return L("自动")
        case .ask: return L("询问")
        case .deny: return L("禁止")
        }
    }
}
