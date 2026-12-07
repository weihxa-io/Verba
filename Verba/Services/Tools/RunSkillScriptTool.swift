import Foundation

/// 内置工具：运行技能目录内的脚本（默认关闭，逐次需确认）。
/// 实际执行由 ChatViewModel 分发（需要二次确认），此处只提供定义与占位执行。
struct RunSkillScriptTool: BuiltinTool {
    let name = "run_skill_script"
    var displayName: String { L("运行技能脚本") }
    let defaultsKey = "tools.run_skill_script"
    let enabledByDefault = false

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            运行某个技能目录内的脚本文件（如 .sh / .py / .js / .rb），并返回其输出。
            仅在已载入该技能、且确实需要执行其脚本时调用。file 必须是该技能附带资源中的文件名。
            """, """
            Run a script file inside a skill's directory (e.g., .sh / .py / .js / .rb) and return its output. Call it only
            after loading that skill and when you really need to run its script. file must be one of the skill's resource files.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "id": .object([
                        "type": .string("string"),
                        "description": .string("技能 id")
                    ]),
                    "file": .object([
                        "type": .string("string"),
                        "description": .string("脚本文件名（不含路径）")
                    ]),
                    "args": .object([
                        "type": .string("string"),
                        "description": .string("可选，传给脚本的参数（空格分隔）")
                    ])
                ]),
                "required": .array([.string("id"), .string("file")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        "运行技能脚本需经用户确认后由应用执行。"
    }
}
