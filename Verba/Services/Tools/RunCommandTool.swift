import Foundation

/// 内置工具：在工作区内执行任意 shell 命令（逐次确认，输出实时进入运行面板）。
struct RunCommandTool: BuiltinTool {
    let name = "run_command"
    var displayName: String { L("运行命令") }
    let defaultsKey = "tools.run_command"
    let enabledByDefault = true
    var defaultPolicy: ToolPolicy { .ask }

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            在当前工作区根目录下执行一条 shell 命令，并返回其输出（会请你确认）。
            适合运行构建、测试、脚本等。命令在工作区目录下运行。
            """, """
            Run a shell command in the current workspace root and return its output (you will be asked to confirm).
            Use it to run builds, tests, scripts, etc. The command runs in the workspace directory.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "command": .object([
                        "type": .string("string"),
                        "description": .string("要执行的完整 shell 命令")
                    ]),
                    "timeout": .object([
                        "type": .string("integer"),
                        "description": .string("可选，超时秒数（默认 300）")
                    ])
                ]),
                "required": .array([.string("command")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        L("运行命令需要在已选择工作区的会话中进行。")
    }

    func confirmationDetail(arguments: String, context: ToolContext) async -> String? {
        guard let root = context.workspaceRoot,
              let command = ToolArguments.string(arguments, "command") else { return nil }
        return String(format: L("工作目录：%@\n\n命令：\n%@"), root.path, command)
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        guard context.allowShell else { return L("运行命令未启用（可在「设置 → 工作区」开启）。") }
        let root: URL
        do { root = try context.requireRoot() }
        catch { return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        guard let command = ToolArguments.string(arguments, "command") else {
            return L("运行失败：command 为空")
        }
        let timeout = ToolArguments.int(arguments, "timeout").map { TimeInterval(max($0, 1)) } ?? WorkspaceShell.defaultTimeout

        await report(toolText("正在运行命令…", "Running command…"))
        let result = await WorkspaceShell.execute(command: command,
                                                  directory: root,
                                                  displayDirectory: root.path,
                                                  timeout: timeout)
        await report(nil)
        return result
    }
}
