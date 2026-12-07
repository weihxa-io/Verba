import Foundation

enum SkillScriptError: LocalizedError {
    case notFound(String)
    case unsupported(String)
    case launchFailed(String)

    var errorDescription: String? {
        switch self {
        case .notFound(let file): return String(format: L("技能中没有该脚本：%@"), file)
        case .unsupported(let ext): return String(format: L("不支持的脚本类型：%@"), ext)
        case .launchFailed(let detail): return String(format: L("脚本启动失败：%@"), detail)
        }
    }
}

/// 在技能目录内运行脚本（App 非沙盒，脚本可访问本机资源）。
/// 仅在用户显式开启并逐次确认后调用。
enum SkillScriptRunner {
    private static let timeout: TimeInterval = 30
    private static let outputLimit = 60_000

    /// 异步执行，避免阻塞主线程
    static func run(skill: Skill, file: String, args: String) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            try runSync(skill: skill, file: file, args: args)
        }.value
    }

    private static func runSync(skill: Skill, file: String, args: String) throws -> String {
        guard skill.resources.contains(file), !file.contains("/"), !file.contains("..") else {
            throw SkillScriptError.notFound(file)
        }
        let scriptURL = skill.directory.appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: scriptURL.path) else {
            throw SkillScriptError.notFound(file)
        }

        let process = Process()
        process.currentDirectoryURL = skill.directory
        let argList = args.split(separator: " ").map(String.init)
        let env = URL(fileURLWithPath: "/usr/bin/env")
        let ext = scriptURL.pathExtension.lowercased()

        switch ext {
        case "sh", "bash":
            process.executableURL = env
            process.arguments = ["bash", scriptURL.path] + argList
        case "zsh":
            process.executableURL = env
            process.arguments = ["zsh", scriptURL.path] + argList
        case "py":
            process.executableURL = env
            process.arguments = ["python3", scriptURL.path] + argList
        case "js", "mjs", "cjs":
            process.executableURL = env
            process.arguments = ["node", scriptURL.path] + argList
        case "rb":
            process.executableURL = env
            process.arguments = ["ruby", scriptURL.path] + argList
        default:
            if FileManager.default.isExecutableFile(atPath: scriptURL.path) {
                process.executableURL = scriptURL
                process.arguments = argList
            } else {
                throw SkillScriptError.unsupported(ext.isEmpty ? "无扩展名且不可执行" : ".\(ext)")
            }
        }

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            throw SkillScriptError.launchFailed(error.localizedDescription)
        }

        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()

        let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let clipped = output.count > outputLimit
            ? String(output.prefix(outputLimit)) + L("\n…（输出已截断）")
            : output
        let status = process.terminationStatus
        if clipped.isEmpty {
            return String(format: L("脚本执行完成（退出码 %d，无输出）"), status)
        }
        return String(format: L("脚本输出（退出码 %d）：\n\n%@"), status, clipped)
    }
}
