import Foundation

/// 内置工具：按需从公网下载字体（儿童体/萌体等）到本地字体目录，返回可直接用于 HTML 的
/// `@font-face` 片段（渲染 HTML/PDF 时会被 base64 内联，离线可用）。
/// 下载失败时返回提示，要求回退到系统字体（不阻塞）。
struct FetchFontTool: BuiltinTool {
    let name = "fetch_font"
    var displayName: String { L("下载字体") }
    let defaultsKey = "tools.fetch_font"
    let enabledByDefault = true

    /// 逐次确认（下载行为有网络副作用）
    var defaultPolicy: ToolPolicy { .ask }

    /// 常见 OFL 字体（fontsource/jsDelivr，稳定路径）；名字命中即用其 URL。
    private static let knownFonts: [(keys: [String], url: String, family: String)] = [
        (["站酷快乐体", "zcool kuaile", "zcool-kuaile"],
         "https://cdn.jsdelivr.net/npm/@fontsource/zcool-kuaile/files/zcool-kuaile-chinese-simplified-400-normal.woff2",
         "ZCOOL KuaiLe"),
        (["站酷庆科黄油体", "zcool qingke huangyou", "zcool-qingke-huangyou"],
         "https://cdn.jsdelivr.net/npm/@fontsource/zcool-qingke-huangyou/files/zcool-qingke-huangyou-chinese-simplified-400-normal.woff2",
         "ZCOOL QingKe HuangYou"),
        (["霞鹜文楷", "lxgw wenkai", "lxgw-wenkai"],
         "https://cdn.jsdelivr.net/npm/@fontsource/lxgw-wenkai/files/lxgw-wenkai-chinese-simplified-400-normal.woff2",
         "LXGW WenKai"),
        (["马善政", "ma shan zheng", "ma-shan-zheng"],
         "https://cdn.jsdelivr.net/npm/@fontsource/ma-shan-zheng/files/ma-shan-zheng-chinese-simplified-400-normal.woff2",
         "Ma Shan Zheng"),
        (["龙藏", "long cang", "long-cang"],
         "https://cdn.jsdelivr.net/npm/@fontsource/long-cang/files/long-cang-chinese-simplified-400-normal.woff2",
         "Long Cang")
    ]

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            按需从公网下载一款字体（如儿童体/圆体），供随后编写 HTML 使用。
            传 `family`（内置了「站酷快乐体 / 站酷庆科黄油体 / 霞鹜文楷 / 马善政 / 龙藏」等映射）或直接传字体文件 `url`（须为 https）。
            返回：字体族名 + 本地文件路径 + 可直接粘贴的 `@font-face` 片段。
            **把该字体放在 CSS 字体栈首位，并在末尾保留系统字体回退**；下载失败时请直接用系统圆体，不要卡住。
            """, """
            Download a font (e.g. a cute/kids rounded face) from the public internet for use in the HTML you write.
            Pass `family` (built-in mapping for "ZCOOL KuaiLe / ZCOOL QingKe HuangYou / LXGW WenKai / Ma Shan Zheng / Long Cang") or a direct font-file `url` (must be https).
            Returns the family name, the local file path, and a paste-ready `@font-face` snippet.
            **Put that family first in the CSS font stack and keep a system fallback at the end**; if the download fails, just use a system rounded stack — do not block.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "family": .object([
                        "type": .string("string"),
                        "description": .string("字体名（走内置映射），如 站酷快乐体 / 霞鹜文楷")
                    ]),
                    "url": .object([
                        "type": .string("string"),
                        "description": .string("直接字体文件地址（https，.woff2/.ttf/.otf）")
                    ])
                ]),
                "required": .array([])
            ])
        )
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void) async -> String {
        await execute(arguments: arguments, report: report, contextLimit: 8000, context: .none)
    }

    func execute(arguments: String,
                 report: @MainActor @Sendable (String?) -> Void,
                 contextLimit: Int,
                 context: ToolContext) async -> String {
        let rawURL = ToolArguments.string(arguments, "url")
        let familyArg = ToolArguments.string(arguments, "family")

        var urlString: String?
        var cssFamily: String
        if let rawURL {
            urlString = rawURL
            cssFamily = URL(string: rawURL)?.deletingPathExtension().lastPathComponent ?? "Custom Font"
        } else if let familyArg {
            let key = familyArg.lowercased().trimmingCharacters(in: .whitespaces)
            if let hit = Self.knownFonts.first(where: { $0.keys.contains(where: { key == $0 || key.contains($0) || $0.contains(key) }) }) {
                urlString = hit.url
                cssFamily = hit.family
            } else {
                return toolText("未知字体「\(familyArg)」。请改用 `url` 直接给出 https 字体文件地址，或换用系统字体回退。",
                                "Unknown font \"\(familyArg)\". Pass a direct https font file via `url`, or use a system fallback.")
            }
        } else {
            return toolText("请提供 `family` 或 `url`。", "Provide `family` or `url`.")
        }

        guard let urlStr = urlString, let url = URL(string: urlStr), url.scheme == "https" else {
            return toolText("仅支持 https 字体地址。", "Only https font URLs are supported.")
        }

        await report(String(format: toolText("正在下载字体：%@…", "Downloading font: %@…"), cssFamily))
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw NSError(domain: "fetch_font", code: http.statusCode,
                              userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
            }
            guard !data.isEmpty else { throw NSError(domain: "fetch_font", code: -1,
                                                     userInfo: [NSLocalizedDescriptionKey: "空数据"]) }

            let dir = try FontStore.ensureDirectory()
            let ext = Self.fontExtension(url: url, data: data)
            let fileName = "\(Self.slug(cssFamily)).\(ext)"
            let fileURL = dir.appendingPathComponent(fileName)
            try data.write(to: fileURL, options: [.atomic])

            await report(nil)
            return toolText("""
            字体已就绪：\(cssFamily)
            本地文件：\(fileURL.path)
            在 <style> 中使用（渲染 HTML/PDF 时会 base64 内联，离线可用）：
            @font-face{ font-family:"\(cssFamily)"; src:url("\(fileURL.path)"); font-display:swap; }
            把 "\(cssFamily)" 放在字体栈首位，末尾保留系统字体回退（如 "PingFang SC","STYuanti",sans-serif）。
            """, """
            Font ready: \(cssFamily)
            Local file: \(fileURL.path)
            Use in <style> (inlined as base64 when rendered to HTML/PDF; works offline):
            @font-face{ font-family:"\(cssFamily)"; src:url("\(fileURL.path)"); font-display:swap; }
            Put "\(cssFamily)" first in the font stack and keep a system fallback (e.g. "PingFang SC","STYuanti",sans-serif).
            """)
        } catch {
            await report(nil)
            let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return String(format: toolText("字体下载失败（%@）。请改用系统字体回退（如 \"PingFang SC\"、\"STYuanti\"、\"YouYuan\"），继续完成排版，不要卡住。",
                                           "Font download failed (%@). Use a system font fallback (e.g. \"PingFang SC\", \"STYuanti\", \"YouYuan\") and continue; do not block."), msg)
        }
    }

    private static func fontExtension(url: URL, data: Data) -> String {
        let ext = url.pathExtension.lowercased()
        if ["woff2", "woff", "ttf", "otf"].contains(ext) { return ext }
        // 依据文件头判断
        if data.count >= 4 {
            let b = [UInt8](data.prefix(4))
            if b == [0x77, 0x4F, 0x46, 0x32] { return "woff2" }        // wOF2
            if b == [0x77, 0x4F, 0x46, 0x46] { return "woff" }         // wOFF
            if b == [0x4F, 0x54, 0x54, 0x4F] { return "otf" }          // OTTO
            if b[0] == 0x00 && b[1] == 0x01 { return "ttf" }           // 0x00010000
        }
        return "woff2"
    }

    private static func slug(_ name: String) -> String {
        let allowed = name.lowercased().map { ch -> Character in
            (ch.isLetter || ch.isNumber) ? ch : "-"
        }
        let s = String(allowed).replacingOccurrences(of: "--", with: "-")
        return s.isEmpty ? "font" : s
    }
}
