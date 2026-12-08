import Foundation

/// 护栏命中结果
struct GuardrailHit {
    let ruleName: String
    let action: GuardrailAction
}

/// 护栏与工具审批策略仓库：输入/输出规则 + 每工具「自动/询问/禁止」。
@MainActor
final class GuardrailStore: ObservableObject {
    static let shared = GuardrailStore()

    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }
    @Published private(set) var rules: [GuardrailRule] = []

    private static let enabledKey = "guardrails.enabled"
    private static let policyKey = "guardrails.toolPolicies"
    private var saveTask: Task<Void, Never>?

    private init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? false
        load()
    }

    // MARK: - 规则检查

    /// 检查文本是否命中某条启用规则；返回首个命中
    func check(_ text: String, scope: GuardrailScope) -> GuardrailHit? {
        guard isEnabled, !text.isEmpty else { return nil }
        for rule in rules where rule.enabled && rule.scope.includes(scope) && !rule.pattern.isEmpty {
            if matches(rule, text) {
                return GuardrailHit(ruleName: rule.name.isEmpty ? rule.pattern : rule.name, action: rule.action)
            }
        }
        return nil
    }

    private func matches(_ rule: GuardrailRule, _ text: String) -> Bool {
        if rule.isRegex {
            guard let regex = try? NSRegularExpression(pattern: rule.pattern) else { return false }
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            return regex.firstMatch(in: text, range: range) != nil
        }
        return text.localizedCaseInsensitiveContains(rule.pattern)
    }

    // MARK: - 工具策略

    func policy(for toolName: String) -> ToolPolicy {
        let dict = UserDefaults.standard.dictionary(forKey: Self.policyKey) as? [String: String] ?? [:]
        if let raw = dict[toolName], let policy = ToolPolicy(rawValue: raw) {
            return policy
        }
        // 回退到工具自带的默认策略（如写入/命令类默认「询问」）
        return BuiltinToolRegistry.tool(named: toolName)?.defaultPolicy ?? .auto
    }

    func setPolicy(_ policy: ToolPolicy, for toolName: String) {
        var dict = UserDefaults.standard.dictionary(forKey: Self.policyKey) as? [String: String] ?? [:]
        if policy == .auto {
            dict.removeValue(forKey: toolName)
        } else {
            dict[toolName] = policy.rawValue
        }
        UserDefaults.standard.set(dict, forKey: Self.policyKey)
        objectWillChange.send()
    }

    // MARK: - 规则增删改

    func add(_ rule: GuardrailRule) { rules.append(rule); sortAndSave() }
    func update(_ rule: GuardrailRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[index] = rule
        sortAndSave()
    }
    func remove(_ id: UUID) { rules.removeAll { $0.id == id }; sortAndSave() }

    // MARK: - 持久化

    private static func fileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("guardrails.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL()),
              let decoded = try? JSONDecoder().decode([GuardrailRule].self, from: data) else { return }
        rules = decoded
    }

    private func sortAndSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            guard let data = try? encoder.encode(rules) else { return }
            let url = Self.fileURL()
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}
