import Foundation

/// 内置工具：按语义动作（构建/测试/运行/静态检查）执行工作区的对应命令。
/// 命令来自工作区配置或项目探测；执行前展示确切命令并确认。
struct RunTaskTool: BuiltinTool {
    let name = "run_task"
    var displayName: String { L("构建 / 测试 / 运行") }
    let defaultsKey = "tools.run_task"
    let enabledByDefault = true
    var defaultPolicy: ToolPolicy { .ask }

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            在工作区执行一个语义化动作：build（构建）、test（测试）、run（运行）、lint（静态检查）。
            命令依据工作区项目类型自动探测（也可在工作区设置中自定义）。会请你确认并显示将执行的确切命令。
            """, """
            Run a semantic action in the workspace: build, test, run, or lint. The command is auto-detected from the project
            type (or customized in workspace settings). You will be asked to confirm, and the exact command is shown.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "action": .object([
                        "type": .string("string"),
                        "enum": .array([.string("build"), .string("test"), .string("run"), .string("lint")]),
                        "description": .string("要执行的动作")
                    ]),
                    "timeout": .object([
                        "type": .string("integer"),
                        "description": .string("可选，超时秒数（默认 300）")
                    ])
                ]),
                "required": .array([.string("action")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        L("运行任务需要在已选择工作区的会话中进行。")
    }

    func confirmationDetail(arguments: String, context: ToolContext) async -> String? {
        guard let root = context.workspaceRoot, let action = parseAction(arguments) else { return nil }
        let config = await WorkspaceStore.shared.commandConfig(for: root.path)
        guard let command = config.command(for: action) else { return nil }
        let type = config.detectedType.isEmpty ? L("未知") : config.detectedType
        return String(format: L("项目类型：%@\n动作：%@\n工作目录：%@\n\n命令：\n%@"),
                      type, action.displayName, root.path, command)
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        guard context.allowShell else { return L("运行命令未启用（可在「设置 → 工作区」开启）。") }
        let root: URL
        do { root = try context.requireRoot() }
        catch { return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        guard let action = parseAction(arguments) else {
            return L("运行失败：action 必须是 build / test / run / lint 之一。")
        }
        let config = await WorkspaceStore.shared.commandConfig(for: root.path)
        guard let command = config.command(for: action) else {
            return String(format: L("未配置「%@」命令，也未探测到项目类型。请在「工作区设置」中填写命令。"), action.displayName)
        }
        let timeout = ToolArguments.int(arguments, "timeout").map { TimeInterval(max($0, 1)) } ?? WorkspaceShell.defaultTimeout

        await report(String(format: toolText("正在%@…", "Running %@…"), action.displayName))
        let result = await WorkspaceShell.execute(command: command,
                                                  directory: root,
                                                  displayDirectory: root.path,
                                                  timeout: timeout)
        await report(nil)
        return result
    }

    private func parseAction(_ arguments: String) -> ProjectAction? {
        guard let raw = ToolArguments.string(arguments, "action") else { return nil }
        return ProjectAction(rawValue: raw.lowercased())
    }
}
