import Foundation

/// 内置工具：查看工作区 Git 状态（只读）
struct GitStatusTool: BuiltinTool {
    let name = "git_status"
    var displayName: String { L("Git 状态") }
    let defaultsKey = "tools.git_status"
    let enabledByDefault = true

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            查看当前工作区的 Git 状态：当前分支与已修改/新增/删除的文件列表。
            仅在工作区是 Git 仓库时可用。
            """, """
            Show the Git status of the current workspace: current branch and the list of modified/added/deleted files.
            Only available when the workspace is a Git repository.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([:])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        L("Git 状态需要在已选择工作区的会话中进行。")
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        guard let root = context.workspaceRoot else {
            return L("Git 状态需要在已选择工作区的会话中进行。")
        }
        guard WorkspacePath.isGitRepo(root) else {
            return L("当前工作区不是 Git 仓库。")
        }
        let result = await ProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/env"),
                                             arguments: ["git", "status", "--porcelain=v1", "-b"],
                                             workingDirectory: root,
                                             timeout: 30,
                                             onOutput: { _ in })
        guard result.exitCode == 0 else {
            return String(format: L("git 执行失败：%@"), result.output)
        }
        let out = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return out.isEmpty ? L("工作区干净（无改动）。") : L("Git 状态：\n\n") + out
    }
}
