import Foundation

/// 内置工具：载入某个技能的完整指令（渐进式披露第二层）。
/// 未注册进 BuiltinToolRegistry；仅在技能总开关开启且模型支持工具时，由 ChatViewModel 动态注入并分发。
struct LoadSkillTool: BuiltinTool {
    let name = "load_skill"
    var displayName: String { L("载入技能") }
    let defaultsKey = "tools.load_skill"
    let enabledByDefault = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            载入某个技能的完整指令。当用户请求与「可用技能」列表中的某个技能匹配时，传入其 id 调用。
            载入后请严格按返回的指令行事；同一技能不要重复载入。
            """, """
            Load a skill's full instructions. When the user's request matches one of the "available skills", call it with
            that skill's id. After loading, follow the returned instructions strictly; do not load the same skill twice.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "id": .object([
                        "type": .string("string"),
                        "description": .string("技能 id（见可用技能列表）")
                    ])
                ]),
                "required": .array([.string("id")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        await MainActor.run {
            let store = SkillStore.shared
            guard store.isEnabled else { return L("技能功能未启用。") }
            guard let id = ToolArguments.string(arguments, "id") else {
                return L("载入技能失败：缺少 id")
            }
            guard let skill = store.skill(id: id) else {
                return String(format: L("未找到技能：%@。请从「可用技能」列表中选择正确的 id。"), id)
            }
            guard store.isOn(skill) else {
                return String(format: L("技能《%@》已停用。"), skill.name)
            }
            var text = String(format: L("技能《%@》的完整指令如下，请严格遵循：\n\n%@"), skill.name, skill.instructions)
            if !skill.resources.isEmpty {
                text += L("\n\n该技能附带以下资源文件，需要时可用 read_skill_resource 按 id+文件名读取：\n")
                text += skill.resources.map { "- \($0)" }.joined(separator: "\n")
            }
            return text
        }
    }
}
