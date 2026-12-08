import Foundation

/// 在工作区内执行命令，输出实时进入运行面板；供 run_command / run_task / 自定义 shell 共用。
enum WorkspaceShell {
    /// 默认超时（秒）
    static let defaultTimeout: TimeInterval = 300
    /// 返回给模型的输出上限
    private static let modelOutputLimit = 8000

    /// 执行 shell 命令（经 `/bin/zsh -lc`），返回可读结果文本。
    @MainActor
    static func execute(command: String,
                        directory: URL,
                        displayDirectory: String,
                        timeout: TimeInterval = defaultTimeout) async -> String {
        await run(executable: URL(fileURLWithPath: "/bin/zsh"),
                  arguments: ["-lc", command],
                  directory: directory,
                  displayDirectory: displayDirectory,
                  displayCommand: command,
                  timeout: timeout)
    }

    /// 执行任意可执行文件并流式显示（自定义 shell 工具复用）。
    @MainActor
    static func run(executable: URL,
                    arguments: [String],
                    directory: URL?,
                    displayDirectory: String,
                    displayCommand: String,
                    timeout: TimeInterval = defaultTimeout) async -> String {
        let store = RunSessionStore.shared
        let id = store.begin(command: displayCommand, directory: displayDirectory)

        let handle = CancelHandle()
        store.setCancelHandler { handle.task?.cancel() }

        let environment = ProcessInfo.processInfo.environment
        let task = Task {
            await ProcessRunner.run(executable: executable,
                                    arguments: arguments,
                                    workingDirectory: directory,
                                    environment: environment,
                                    timeout: timeout,
                                    onOutput: { text in
                                        store.append(text, id: id)
                                    })
        }
        handle.task = task
        let result = await task.value

        let cancelled = result.cancelled || result.timedOut
        store.finish(id: id, exitCode: result.exitCode, cancelled: cancelled)

        let status: String
        if result.cancelled {
            status = L("已取消")
        } else if result.timedOut {
            status = L("已超时")
        } else {
            status = String(format: L("退出码 %d"), result.exitCode)
        }
        let output = result.output
        let capped = output.count > modelOutputLimit
            ? L("…（输出较长，仅显示末尾）\n") + String(output.suffix(modelOutputLimit))
            : output
        VerbaLog.tools.notice("运行命令 状态=\(status, privacy: .public) 输出=\(output.count, privacy: .public) 字")
        return capped.isEmpty
            ? String(format: L("命令已执行（%@，无输出）。"), status)
            : String(format: L("命令已执行（%@）：\n\n%@"), status, capped)
    }

    @MainActor
    private final class CancelHandle {
        var task: Task<ProcessRunner.Result, Never>?
    }
}
