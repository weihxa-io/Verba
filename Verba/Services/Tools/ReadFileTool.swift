import Foundation

/// 内置工具：读取用户指定的文本文件内容（读取前需二次确认）
struct ReadFileTool: BuiltinTool {
    let name = "read_file"
    let displayName = "读取文件"
    let defaultsKey = "tools.read_file"
    let enabledByDefault = false

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: """
            读取本地文本文件的内容。仅当用户提供了明确的文件路径、或你已确知路径时才调用。
            不要臆造路径。仅支持文本类文件（txt/md/json/csv/代码等）。
            """,
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "path": .object([
                        "type": .string("string"),
                        "description": .string("文件的绝对路径，支持 ~ 开头")
                    ])
                ]),
                "required": .array([.string("path")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        await execute(arguments: arguments, report: report, contextLimit: 8000)
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int) async -> String {
        guard let rawPath = ToolArguments.string(arguments, "path") else {
            return "读取失败：路径为空"
        }
        let path = (rawPath as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: path)

        guard FileManager.default.fileExists(atPath: url.path) else {
            return "读取失败：文件不存在（\(url.path)）"
        }

        // 读取前二次确认（隐私：内容将发送给模型）
        let allowed = await ToolConfirmation.shared.request(
            title: "读取文件",
            message: "将读取以下文件并把内容发送给模型：\n\(url.path)",
            confirmTitle: "读取"
        )
        guard allowed else {
            VerbaLog.tools.notice("读取文件被取消：\(url.path, privacy: .public)")
            return "已取消读取。"
        }

        await report("正在读取文件…")
        let result: String
        do {
            var text = try FileContentLoader.loadText(from: url)
            let budget = min(max(Int(Double(contextLimit) * 0.6), 4000), 60000)
            if text.count > budget {
                text = String(text.prefix(budget)) + "\n\n…（文件较长，已截断）"
            }
            VerbaLog.tools.notice("已读取文件：\(url.path, privacy: .public) (\(text.count, privacy: .public) 字)")
            result = "文件《\(url.lastPathComponent)》的内容：\n\n\(text)"
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            VerbaLog.tools.error("读取文件失败：\(url.path, privacy: .public) 错误=\(message, privacy: .public)")
            result = "读取失败：\(message)"
        }
        await report(nil)
        return result
    }
}
