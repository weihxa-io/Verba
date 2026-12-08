import Foundation

/// 内置工具：查看工作区 Git 差异（只读）
struct GitDiffTool: BuiltinTool {
    let name = "git_diff"
    var displayName: String { L("Git 差异") }
    let defaultsKey = "tools.git_diff"
    let enabledByDefault = true

    private static let outputLimit = 12000

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            查看当前工作区的 Git 差异（未提交的改动）。可传 staged=true 查看已暂存的改动，或 path 限定某个文件。
            仅在工作区是 Git 仓库时可用。
            """, """
            Show the Git diff of the current workspace (uncommitted changes). Pass staged=true for staged changes, or path
            to limit to a single file. Only available when the workspace is a Git repository.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "staged": .object([
                        "type": .string("boolean"),
                        "description": .string("可选，true 表示查看已暂存的改动（--staged）")
                    ]),
                    "path": .object([
                        "type": .string("string"),
                        "description": .string("可选，相对工作区根目录的路径，限定单个文件")
                    ])
                ])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        L("Git 差异需要在已选择工作区的会话中进行。")
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        guard let root = context.workspaceRoot else {
            return L("Git 差异需要在已选择工作区的会话中进行。")
        }
        guard WorkspacePath.isGitRepo(root) else {
            return L("当前工作区不是 Git 仓库。")
        }
        var args = ["git", "diff", "--no-color"]
        if ToolArguments.bool(arguments, "staged") { args.append("--staged") }
        if let rawPath = ToolArguments.string(arguments, "path") {
            let url: URL
            do { url = try WorkspacePath.resolve(rawPath, root: root) }
            catch { return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
            args.append("--")
            args.append(WorkspacePath.relative(url, root: root))
        }
        let result = await ProcessRunner.run(executable: URL(fileURLWithPath: "/usr/bin/env"),
                                             arguments: args,
                                             workingDirectory: root,
                                             timeout: 30,
                                             onOutput: { _ in })
        guard result.exitCode == 0 else {
            return String(format: L("git 执行失败：%@"), result.output)
        }
        let out = result.output
        if out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L("没有差异。")
        }
        let capped = out.count > Self.outputLimit ? String(out.prefix(Self.outputLimit)) + L("\n…（差异过长，已截断）") : out
        return L("Git 差异：\n\n") + capped
    }
}
