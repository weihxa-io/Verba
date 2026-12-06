import Foundation

/// 一个「技能」：由 SKILL.md（frontmatter 的 name/description + 正文指令）描述，
/// 目录内可附带资源文件（渐进式披露：先看目录，命中后载入指令，再按需读取资源）。
struct Skill: Identifiable, Equatable, Hashable, Sendable {
    enum Source: String, Hashable, Sendable {
        /// 随 App 分发的内置技能（只读）
        case builtin
        /// 用户技能目录中的技能
        case user
    }

    /// 唯一标识：技能目录名
    let id: String
    /// 展示名（frontmatter.name，缺省用目录名）
    let name: String
    /// 何时使用（frontmatter.description）
    let description: String
    /// 正文指令（Markdown）
    let instructions: String
    /// 技能目录
    let directory: URL
    /// 目录内的附加资源文件名（相对目录，不含 SKILL.md）
    let resources: [String]
    /// 可选：技能声明只使用这些工具（只收窄，不能授予）；nil 表示不限制
    let declaredTools: [String]?
    let source: Source

    var isBuiltin: Bool { source == .builtin }
}
