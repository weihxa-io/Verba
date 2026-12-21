import Foundation

/// 内置工具：按需从公网下载字体（儿童体/萌体等）到本地字体目录，返回可直接用于 HTML 的
/// `@font-face` 片段（渲染 HTML/PDF 时会被 base64 内联，离线可用）。
/// 下载走多个 CDN 镜像逐个回退；全部失败时返回提示，要求回退到系统字体（不阻塞）。
struct FetchFontTool: BuiltinTool {
    let name = "fetch_font"
    var displayName: String { L("下载字体") }
    let defaultsKey = "tools.fetch_font"
    let enabledByDefault = true

    /// 默认不预审（改为在“确实需要下载时”由工具自行请求确认；已缓存则不打扰）
    var defaultPolicy: ToolPolicy { .auto }

    /// 常见 OFL 字体（fontsource 包内路径）。`id` 用于拼 `/files/<id>-chinese-simplified-400-normal.woff2`。
    private static let knownFonts: [(keys: [String], id: String, family: String)] = [
        (["站酷快乐体", "zcool kuaile", "zcool-kuaile"], "zcool-kuaile", "ZCOOL KuaiLe"),
        (["站酷庆科黄油体", "zcool qingke huangyou", "zcool-qingke-huangyou"], "zcool-qingke-huangyou", "ZCOOL QingKe HuangYou"),
        (["站酷小薇", "zcool xiaowei", "zcool-xiaowei"], "zcool-xiaowei", "ZCOOL XiaoWei"),
        (["马善政", "ma shan zheng", "ma-shan-zheng"], "ma-shan-zheng", "Ma Shan Zheng"),
        (["龙藏", "long cang", "long-cang"], "long-cang", "Long Cang"),
        (["刘建毛草", "liu jian mao cao", "liu-jian-mao-cao"], "liu-jian-mao-cao", "Liu Jian Mao Cao"),
        (["志莽行书", "zhi mang xing", "zhi-mang-xing"], "zhi-mang-xing", "Zhi Mang Xing"),
        (["思源黑体", "noto sans sc", "noto-sans-sc"], "noto-sans-sc", "Noto Sans SC"),
        (["思源宋体", "noto serif sc", "noto-serif-sc"], "noto-serif-sc", "Noto Serif SC")
    ]

    /// CDN 镜像（同一 jsDelivr npm 路径；按序回退）。首个为国内可达性较好的镜像。
    private static let mirrors = [
        "https://fastly.jsdelivr.net/npm/",
        "https://gcore.jsdelivr.net/npm/",
        "https://cdn.jsdmirror.com/npm/",
        "https://cdn.jsdelivr.net/npm/"
    ]

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            按需从公网下载一款字体（如儿童体/圆体），供随后编写 HTML 使用。
            传 `family`（内置了「站酷快乐体 / 站酷庆科黄油体 / 站酷小薇 / 马善政 / 龙藏 / 刘建毛草 / 志莽行书 / 思源黑体 / 思源宋体」等映射）或直接传字体文件 `url`（须为 https）。
            返回：字体族名 + 本地文件路径 + 可直接粘贴的 `@font-face` 片段。
            **把该字体放在 CSS 字体栈首位，并在末尾保留系统字体回退**；下载失败时请直接用系统圆体，不要卡住。
            """, """
            Download a font (e.g. a cute/kids rounded face) from the public internet for use in the HTML you write.
            Pass `family` (built-in mapping for "ZCOOL KuaiLe / ZCOOL QingKe HuangYou / ZCOOL XiaoWei / Ma Shan Zheng / Long Cang / Liu Jian Mao Cao / Zhi Mang Xing / Noto Sans SC / Noto Serif SC") or a direct font-file `url` (must be https).
            Returns the family name, the local file path, and a paste-ready `@font-face` snippet.
            **Put that family first in the CSS font stack and keep a system fallback at the end**; if the download fails, just use a system rounded stack — do not block.
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "family": .object([
                        "type": .string("string"),
                        "description": .string("字体名（走内置映射），如 站酷快乐体 / 思源黑体")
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

        var candidates: [URL]
        var cssFamily: String

        if let rawURL, let url = URL(string: rawURL), url.scheme?.lowercased() == "https" {
            cssFamily = url.deletingPathExtension().lastPathComponent
            candidates = Self.mirroredVariants(of: url)
        } else if let familyArg {
            let key = familyArg.lowercased().trimmingCharacters(in: .whitespaces)
            guard let hit = Self.knownFonts.first(where: { $0.keys.contains(where: { key == $0 || key.contains($0) || $0.contains(key) }) }) else {
                return toolText("未知字体「\(familyArg)」。请改用 `url` 直接给出 https 字体文件地址，或换用系统字体回退。",
                                "Unknown font \"\(familyArg)\". Pass a direct https font file via `url`, or use a system fallback.")
            }
            cssFamily = hit.family
            let path = "@fontsource/\(hit.id)/files/\(hit.id)-chinese-simplified-400-normal.woff2"
            candidates = Self.mirrors.compactMap { URL(string: $0 + path) }
        } else {
            return toolText("请提供 `family` 或 `url`。", "Provide `family` or `url`.")
        }

        guard !candidates.isEmpty else {
            return toolText("仅支持 https 字体地址。", "Only https font URLs are supported.")
        }

        // 本地已有则直接复用（不联网、不弹确认）
        let slug = Self.slug(cssFamily)
        if let cached = FontStore.existingFile(slug: slug) {
            return Self.readyMessage(family: cssFamily, path: cached.path, cached: true)
        }

        // 需要下载时才请求确认（已缓存则上面已返回；尊重「本会话/始终允许」；
        // 若用户把本工具策略设为「询问」，框架已先弹过一次，这里不再重复）
        let needConfirm: Bool = await MainActor.run {
            GuardrailStore.shared.policy(for: name) != .ask && !ToolConfirmation.shared.isApproved(name)
        }
        if needConfirm {
            let ok = await ToolConfirmation.shared.request(
                title: L("下载字体"),
                message: String(format: L("即将从网络下载字体「%@」。"), cssFamily),
                confirmTitle: L("下载"), toolName: name)
            if !ok { return L("已取消下载字体。") }
        }

        await report(String(format: toolText("正在下载字体：%@…", "Downloading font: %@…"), cssFamily))
        var lastError = ""
        for url in candidates {
            do {
                let data = try await Self.download(url)
                let dir = try FontStore.ensureDirectory()
                let ext = Self.fontExtension(url: url, data: data)
                let fileName = "\(slug).\(ext)"
                let fileURL = dir.appendingPathComponent(fileName)
                try data.write(to: fileURL, options: [.atomic])

                await report(nil)
                return Self.readyMessage(family: cssFamily, path: fileURL.path, cached: false)
            } catch {
                lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                continue
            }
        }

        await report(nil)
        return String(format: toolText("字体下载失败（已尝试多个镜像：%@）。请改用系统字体回退（如 \"PingFang SC\"、\"STYuanti\"、\"YouYuan\"），继续完成排版，不要卡住。",
                                       "Font download failed (tried multiple mirrors: %@). Use a system font fallback (e.g. \"PingFang SC\", \"STYuanti\", \"YouYuan\") and continue; do not block."), lastError)
    }

    private static func readyMessage(family: String, path: String, cached: Bool) -> String {
        let head = cached
            ? toolText("字体已就绪（本地已有，无需下载）：\(family)", "Font ready (already local, no download needed): \(family)")
            : toolText("字体已就绪：\(family)", "Font ready: \(family)")
        return """
        \(head)
        本地文件：\(path)
        在 <style> 中使用（渲染 HTML/PDF 时会 base64 内联，离线可用）：
        @font-face{ font-family:"\(family)"; src:url("\(path)"); font-display:swap; }
        把 "\(family)" 放在字体栈首位，末尾保留系统字体回退（如 "PingFang SC","STYuanti",sans-serif）。
        """
    }

    // MARK: - 下载 / 镜像

    private static func download(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "fetch_font", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        guard !data.isEmpty else {
            throw NSError(domain: "fetch_font", code: -1, userInfo: [NSLocalizedDescriptionKey: "空数据"])
        }
        return data
    }

    /// 若给的是 jsDelivr 链接，则同时生成其镜像变体（宿主替换），以便在 jsDelivr 被墙时仍可下载。
    private static func mirroredVariants(of url: URL) -> [URL] {
        let s = url.absoluteString
        if s.contains("cdn.jsdelivr.net/npm/") {
            let rest = s.components(separatedBy: "cdn.jsdelivr.net/npm/").last ?? ""
            var urls: [URL] = []
            for m in mirrors where !m.contains("cdn.jsdelivr.net") {
                if let u = URL(string: m + rest) { urls.append(u) }
            }
            urls.append(url)
            return urls
        }
        return [url]
    }

    private static func fontExtension(url: URL, data: Data) -> String {
        let ext = url.pathExtension.lowercased()
        if ["woff2", "woff", "ttf", "otf"].contains(ext) { return ext }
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
