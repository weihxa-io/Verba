import Foundation

/// 技能编辑草稿（新建 / 编辑 / 从会话生成时的可编辑内容）
struct SkillDraft {
    var name: String = ""
    var description: String = ""
    var instructions: String = ""
    /// 限定工具，逗号分隔（可选；空则不限）
    var tools: String = ""

    /// 从已有技能初始化
    init(skill: Skill) {
        name = skill.name
        description = skill.description
        instructions = skill.instructions
        tools = (skill.declaredTools ?? []).joined(separator: ", ")
    }

    init(name: String = "", description: String = "", instructions: String = "", tools: String = "") {
        self.name = name
        self.description = description
        self.instructions = instructions
        self.tools = tools
    }
}
