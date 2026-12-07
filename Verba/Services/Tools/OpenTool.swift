import Foundation
import AppKit

/// 内置工具：用系统默认程序打开网址或本地文件
struct OpenTool: BuiltinTool {
    let name = "open"
    var displayName: String { L("打开链接或文件") }
    let defaultsKey = "tools.open"
    let enabledByDefault = false

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            用系统默认程序打开一个网址或本地文件（如打开网页、打开已保存的文件）。
            当用户要求"打开""在浏览器里看""把这个文件打开"时调用。
            """, """
            Open a URL or local file with the system's default app (e.g., open a web page, open a saved file).
            Call it when the user asks to "open", "view in the browser", or "open this file".
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "target": .object([
                        "type": .string("string"),
                        "description": .string("网址（http/https）或本地文件路径，支持 ~ 开头")
                    ])
                ]),
                "required": .array([.string("target")])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        guard let target = ToolArguments.string(arguments, "target") else {
            return "打开失败：目标为空"
        }

        let url: URL
        let lower = target.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let webURL = URL(string: target) else { return "打开失败：网址无效" }
            url = webURL
        } else {
            let path = (target as NSString).expandingTildeInPath
            guard FileManager.default.fileExists(atPath: path) else {
                return "打开失败：文件不存在（\(path)）"
            }
            url = URL(fileURLWithPath: path)
        }

        await report(toolText("正在打开…", "Opening…"))
        let opened = await MainActor.run { NSWorkspace.shared.open(url) }
        await report(nil)
        VerbaLog.tools.notice("打开目标=\(target, privacy: .public) 成功=\(opened, privacy: .public)")
        return opened ? "已打开：\(target)" : "打开失败：系统无法打开该目标"
    }
}
