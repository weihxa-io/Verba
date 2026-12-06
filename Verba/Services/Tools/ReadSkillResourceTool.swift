import Foundation

/// 内置工具：读取某技能附带的资源文件（渐进式披露第三层）。
/// 未注册进 BuiltinToolRegistry；仅在技能总开关开启且模型支持工具时，由 ChatViewModel 动态注入并分发。
struct ReadSkillResourceTool: BuiltinTool {
    let name = "read_skill_resource"
    let displayName = "读取技能资源"
    let defaultsKey = "tools.read_skill_resource"
    let enabledByDefault = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: """
            读取某个技能附带的资源文件内容。仅在已载入该技能、且确实需要其附带文件时调用。
            """,
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "id": .object([
                        "type": .string("string"),
                        "description": .string("技能 id")
                    ]),
                    "file": .object([
                        "type": .string("string"),
                        "description": .string("资源文件名（不含路径）")
                    ])
                ]),
                "required": .array([.string("id"), .string("file")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        await MainActor.run {
            let store = SkillStore.shared
            guard store.isEnabled else { return "技能功能未启用。" }
            guard let id = ToolArguments.string(arguments, "id"),
                  let file = ToolArguments.string(arguments, "file") else {
                return "读取技能资源失败：缺少参数"
            }
            guard let skill = store.skill(id: id) else { return "未找到技能：\(id)" }
            guard skill.resources.contains(file), !file.contains("/"), !file.contains("..") else {
                return "技能《\(skill.name)》没有该资源文件：\(file)"
            }
            let url = skill.directory.appendingPathComponent(file)
            guard let text = try? FileContentLoader.loadText(from: url) else {
                return "无法读取资源文件：\(file)"
            }
            let limit = 60_000
            let clipped = text.count > limit ? String(text.prefix(limit)) + "\n…（已截断）" : text
            return "技能《\(skill.name)》资源《\(file)》内容：\n\n\(clipped)"
        }
    }
}
