import Foundation

/// 技能仓库：扫描内置与用户技能目录，维护总开关与单技能启用状态，
/// 并提供注入 system 所需的「技能目录」文本。
@MainActor
final class SkillStore: ObservableObject {
    static let shared = SkillStore()

    @Published private(set) var skills: [Skill] = []

    /// 总开关：关闭后不注入目录、不提供技能工具
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }

    /// 是否允许运行技能附带的可执行脚本（默认关，逐次仍需确认）
    @Published var allowScripts: Bool {
        didSet { UserDefaults.standard.set(allowScripts, forKey: Self.allowScriptsKey) }
    }

    private static let enabledKey = "skills.enabled"
    private static let disabledIDsKey = "skills.disabledIDs"
    private static let allowScriptsKey = "skills.allowScripts"

    private var disabledIDs: Set<String>

    private init() {
        isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        allowScripts = UserDefaults.standard.object(forKey: Self.allowScriptsKey) as? Bool ?? false
        disabledIDs = Set(UserDefaults.standard.stringArray(forKey: Self.disabledIDsKey) ?? [])
        reload()
    }

    /// 用户技能目录：~/Library/Application Support/<bundleID>/skills
    static var userDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("skills", isDirectory: true)
    }

    /// 内置技能目录（App 包内 Resources/Skills）
    private static var builtinDirectory: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("Skills", isDirectory: true)
    }

    /// 重新扫描两个目录（同名时用户技能优先）
    func reload() {
        var byID: [String: Skill] = [:]
        if let builtin = Self.builtinDirectory {
            for skill in scan(builtin, source: .builtin) { byID[skill.id] = skill }
        }
        for skill in scan(Self.userDirectory, source: .user) { byID[skill.id] = skill }
        skills = byID.values.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        let ids = skills.map(\.id).joined(separator: ", ")
        VerbaLog.general.notice("载入技能 \(self.skills.count, privacy: .public) 个: \(ids, privacy: .public)")
    }

    private func scan(_ directory: URL, source: Skill.Source) -> [Skill] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var result: [Skill] = []
        for entry in entries {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir, let skill = loadSkill(at: entry, source: source) else { continue }
            result.append(skill)
        }
        return result
    }

    private func loadSkill(at directory: URL, source: Skill.Source) -> Skill? {
        let fm = FileManager.default
        // 按当前语言选择指令文件（英文优先 SKILL.en.md，缺省回退 SKILL.md）
        var skillFile = directory.appendingPathComponent(AppLanguage.shared.isEnglish ? "SKILL.en.md" : "SKILL.md")
        if !fm.fileExists(atPath: skillFile.path) {
            skillFile = directory.appendingPathComponent("SKILL.md")
        }
        guard let text = try? String(contentsOf: skillFile, encoding: .utf8) else { return nil }

        let parsed = SkillFrontmatter.parse(text)
        let id = directory.lastPathComponent
        let name = (parsed.name?.isEmpty == false ? parsed.name! : id)
        let description = parsed.description ?? ""

        var resources: [String] = []
        if let entries = try? fm.contentsOfDirectory(at: directory,
                                                     includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles]) {
            resources = entries.map { $0.lastPathComponent }
                .filter { $0 != "SKILL.md" && $0 != "SKILL.en.md" && $0 != ".DS_Store" }
                .sorted()
        }

        return Skill(id: id,
                     name: name,
                     description: description,
                     instructions: parsed.body,
                     directory: directory,
                     resources: resources,
                     declaredTools: (parsed.tools?.isEmpty == false ? parsed.tools : nil),
                     source: source)
    }

    // MARK: - 启用状态

    func isOn(_ skill: Skill) -> Bool {
        !disabledIDs.contains(skill.id)
    }

    func setOn(_ on: Bool, for skill: Skill) {
        if on {
            disabledIDs.remove(skill.id)
        } else {
            disabledIDs.insert(skill.id)
        }
        UserDefaults.standard.set(Array(disabledIDs), forKey: Self.disabledIDsKey)
        objectWillChange.send()
    }

    var enabledSkills: [Skill] {
        skills.filter { isOn($0) }
    }

    /// 启用技能，可按白名单子集收窄（nil = 不限制）
    func enabledSkills(restrictTo allowed: Set<String>?) -> [Skill] {
        enabledSkills.filter { allowed == nil || allowed!.contains($0.id) }
    }

    func skill(id: String) -> Skill? {
        skills.first { $0.id == id }
    }

    /// 注入 system 的「可用技能」目录；总开关关闭或无启用技能时返回 nil。
    /// restrictTo 非 nil 时仅列出其中的技能（智能体技能子集）。
    func catalogText(restrictTo allowed: Set<String>? = nil) -> String? {
        guard isEnabled else { return nil }
        let list = enabledSkills(restrictTo: allowed)
        guard !list.isEmpty else { return nil }
        var lines = [toolText("可用技能（当任务匹配时，用 load_skill 工具按 id 载入其完整指令后再执行；不要凭空假设技能内容）：",
                              "Available skills (when a task matches, load a skill's full instructions with load_skill by id before proceeding; do not assume their content):")]
        for skill in list {
            let desc = skill.description.isEmpty ? skill.name : skill.description
            lines.append("- \(skill.id)：\(desc)")
        }
        return lines.joined(separator: "\n")
    }
}
