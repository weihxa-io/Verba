import Foundation

/// 运行外部进程并**实时**读取输出（stdout+stderr 合并）；支持超时与取消终止。
/// 供 run_command / run_task 与自定义 shell 工具共用。
enum ProcessRunner {
    struct Result {
        let exitCode: Int32
        let output: String
        let cancelled: Bool
        let timedOut: Bool
    }

    static func run(executable: URL,
                    arguments: [String],
                    workingDirectory: URL?,
                    environment: [String: String]? = nil,
                    timeout: TimeInterval,
                    outputLimit: Int = 400_000,
                    onOutput: @escaping @MainActor @Sendable (String) -> Void) async -> Result {
        let box = Box(executable: executable,
                      arguments: arguments,
                      workingDirectory: workingDirectory,
                      environment: environment,
                      timeout: timeout,
                      outputLimit: outputLimit,
                      onOutput: onOutput)
        return await box.start()
    }

    private final class Box: @unchecked Sendable {
        let process = Process()
        let pipe = Pipe()
        let lock = NSLock()
        var buffer = ""
        var cancelled = false
        var timedOut = false
        var finished = false
        let timeout: TimeInterval
        let outputLimit: Int
        let onOutput: @MainActor @Sendable (String) -> Void

        init(executable: URL,
             arguments: [String],
             workingDirectory: URL?,
             environment: [String: String]?,
             timeout: TimeInterval,
             outputLimit: Int,
             onOutput: @escaping @MainActor @Sendable (String) -> Void) {
            process.executableURL = executable
            process.arguments = arguments
            if let workingDirectory { process.currentDirectoryURL = workingDirectory }
            if let environment { process.environment = environment }
            process.standardOutput = pipe
            process.standardError = pipe
            self.timeout = timeout
            self.outputLimit = outputLimit
            self.onOutput = onOutput
        }

        func append(_ text: String) {
            guard !text.isEmpty else { return }
            lock.lock()
            buffer += text
            if buffer.count > outputLimit { buffer = String(buffer.suffix(outputLimit)) }
            lock.unlock()
            Task { @MainActor in onOutput(text) }
        }

        func start() async -> Result {
            let result: Result = await withTaskCancellationHandler {
                await withCheckedContinuation { (cont: CheckedContinuation<Result, Never>) in
                    pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                        let data = handle.availableData
                        guard !data.isEmpty, let self else { return }
                        self.append(String(decoding: data, as: UTF8.self))
                    }
                    process.terminationHandler = { [weak self] p in
                        guard let self else { return }
                        self.pipe.fileHandleForReading.readabilityHandler = nil
                        // 读取管道中剩余输出
                        let remaining = self.pipe.fileHandleForReading.readDataToEndOfFile()
                        if !remaining.isEmpty { self.append(String(decoding: remaining, as: UTF8.self)) }

                        self.lock.lock()
                        if self.finished { self.lock.unlock(); return }
                        self.finished = true
                        let out = self.buffer
                        let cancelled = self.cancelled
                        let timedOut = self.timedOut
                        self.lock.unlock()
                        cont.resume(returning: Result(exitCode: p.terminationStatus, output: out, cancelled: cancelled, timedOut: timedOut))
                    }
                    do {
                        try process.run()
                    } catch {
                        self.pipe.fileHandleForReading.readabilityHandler = nil
                        self.lock.lock(); self.finished = true; self.lock.unlock()
                        cont.resume(returning: Result(exitCode: -1,
                                                      output: String(format: L("命令启动失败：%@"), error.localizedDescription),
                                                      cancelled: false, timedOut: false))
                        return
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                        guard let self else { return }
                        self.lock.lock()
                        let running = self.process.isRunning && !self.finished
                        if running { self.timedOut = true }
                        self.lock.unlock()
                        if running { self.process.terminate() }
                    }
                }
            } onCancel: { [weak self] in
                guard let self else { return }
                self.lock.lock(); self.cancelled = true; self.lock.unlock()
                if self.process.isRunning { self.process.terminate() }
            }
            return result
        }
    }
}
