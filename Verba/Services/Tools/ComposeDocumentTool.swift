import Foundation

/// 内置工具：把模型写好的 HTML 渲染成自包含文档（HTML / PDF），并把引用的生成图片内联为 base64。
/// 版式由模型决定（依赖大模型能力），本工具只负责：解析图片、内联、可选出 PDF、落盘。
struct ComposeDocumentTool: BuiltinTool {
    let name = "compose_document"
    var displayName: String { L("渲染文档") }
    let defaultsKey = "tools.compose_document"
    let enabledByDefault = true

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "bmp", "tiff", "heic"]

    var definition: ToolDefinition {
        ToolDefinition(
            name: name,
            description: toolText("""
            把一段 HTML 渲染为**自包含文件**（图片内联为 base64，离线可看）。**输出格式由 `filename` 扩展名决定**：`.html` 原样保存；`.pdf` 按 A4 分页渲染；`.png` / `.jpg` 把整段内容渲成一张图片。
            图片引用方式：`<img src="{{img:文件名}}">`，或直接写裸文件名 / `verba-file://…`（含 CSS 里的 `url(...)` 也会自动内联）。文件名见之前 generate_image 的「图片文件」清单。
            另可选：`pages`（[{title,text,image}]）或 `images`+`texts` 做简易排版（未给 `html` 时用）。
            **输出格式、版式与文件名由你根据用户需求自行决定。**
            """, """
            Render a piece of HTML into a **self-contained file** (images inlined as base64, works offline). **The output format is decided by the `filename` extension**: `.html` saved as-is; `.pdf` rendered as A4 pages; `.png` / `.jpg` render the whole content as a single image.
            Reference images as `<img src="{{img:filename}}">`, or a bare filename / `verba-file://…` (CSS `url(...)` is also inlined automatically). Filenames come from the previous generate_image "[Image files]" list.
            Optionally pass `pages` ([{title,text,image}]) or `images`+`texts` for a simple layout (used when `html` is omitted).
            **You decide the output format, layout and filename based on the user's request.**
            """),
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "html": .object([
                        "type": .string("string"),
                        "description": .string("完整 HTML（含 <style>）；图片用 <img src=\"{{img:文件名}}\"> 引用。这是主要用法")
                    ]),
                    "pages": .object([
                        "type": .string("array"),
                        "description": .string("可选兜底：[{\"title\":\"…\",\"text\":\"…\",\"image\":\"<文件名或路径>\"}]"),
                        "items": .object(["type": .string("object")])
                    ]),
                    "images": .object([
                        "type": .string("array"),
                        "description": .string("可选兜底：图片文件名/路径数组，与 texts 平行"),
                        "items": .object(["type": .string("string")])
                    ]),
                    "texts": .object([
                        "type": .string("array"),
                        "description": .string("可选兜底：与 images 平行的文字数组"),
                        "items": .object(["type": .string("string")])
                    ]),
                    "title": .object([
                        "type": .string("string"),
                        "description": .string("文档标题（可选，用于兜底排版）")
                    ]),
                    "filename": .object([
                        "type": .string("string"),
                        "description": .string("文件名（含扩展名：.html / .pdf / .png / .jpg）")
                    ])
                ]),
                "required": .array([.string("filename")])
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
        let obj = ToolArguments.object(arguments)
        let filename = ToolArguments.string(arguments, "filename") ?? "文档.html"
        let docTitle = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let ext = (filename as NSString).pathExtension.lowercased()

        // 组装 HTML：优先用模型写的 html；否则用 pages/images 兜底
        let rawHTML = ToolArguments.string(arguments, "html").map(Self.extractHTML)
        var baseHTML: String
        if let rawHTML, rawHTML.contains("<") {
            baseHTML = rawHTML
        } else {
            let fallback = await MainActor.run { self.fallbackHTML(obj: obj, title: docTitle, runID: context.runID) }
            guard let fallback else {
                return toolText("合成失败：没有可渲染的内容（请提供 html，或提供 pages/images）。",
                                "Compose failed: nothing to render (provide `html`, or `pages`/`images`).")
            }
            baseHTML = fallback
        }

        let (inlined, missing) = await Self.inlineImages(baseHTML)
        let styled = Self.injectPrintStyles(inlined)

        await report(toolText("正在生成文档…", "Rendering document…"))
        do {
            let directory = try SaveFileTool.outputDirectory()
            let url = try Self.uniqueFile(in: directory, filename: filename)
            if ext == "pdf" {
                try await HTMLRenderer.pdf(from: styled, to: url)
            } else if ext == "png" || ext == "jpg" || ext == "jpeg" {
                try await HTMLRenderer.image(from: styled, to: url, ext: ext)
            } else {
                try styled.write(to: url, atomically: true, encoding: .utf8)
            }
            await ToolNotice.shared.showSaved(url, batchID: context.runID)
            await ArtifactStore.shared.record(url, runID: context.runID, kind: .created)
            await report(nil)
            var msg = String(format: L("已生成文档：%@"), url.path)
            if !missing.isEmpty {
                msg += "\n" + String(format: toolText("（注意：以下图片未能嵌入，路径可能不正确：%@）",
                                                      "(Note: these images could not be embedded, path may be wrong: %@)"),
                                     missing.joined(separator: ", "))
            }
            return msg
        } catch {
            await report(nil)
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return String(format: toolText("合成失败：%@", "Compose failed: %@"), message)
        }
    }

    // MARK: - 图片内联

    /// 注入打印保真样式（背景/颜色不被优化掉；不影响设计）。
    /// 对**分页式排版**（含 .page / page-break / break-after:page）额外注入打印中和样式：
    /// 打印时去掉 body 的 gap/padding/居中，使各页精确铺满纸张、不切图（屏幕显示不受影响）。
    static func injectPrintStyles(_ html: String) -> String {
        var css = "*{-webkit-print-color-adjust:exact;print-color-adjust:exact;}"
        let lower = html.lowercased()
        let paginated = lower.contains("class=\"page")
            || lower.contains("class='page")
            || lower.contains("page-break")
            || lower.contains("break-after:page")
            || lower.contains("break-after: page")
            || lower.contains("break-inside")
        if paginated {
            css += """
            @media print{html,body{margin:0!important;padding:0!important;background:#fff!important;\
            display:block!important;gap:0!important;align-items:initial!important}\
            .page{margin:0!important;border-radius:0!important;box-shadow:none!important;\
            break-inside:avoid;page-break-inside:avoid}}
            """
            if !lower.contains("@page") { css += "@page{margin:0}" }
        }
        let style = "<style>\(css)</style>"
        if html.range(of: "</head>", options: .caseInsensitive) != nil {
            return html.replacingOccurrences(of: "</head>", with: style + "</head>",
                                             options: .caseInsensitive)
        }
        if html.range(of: "<body", options: .caseInsensitive) != nil {
            return html.replacingOccurrences(of: "<body", with: style + "<body",
                                             options: .caseInsensitive)
        }
        return style + html
    }

    /// 防御性清洗 `html` 参数：模型有时会带说明文字/Markdown 代码围栏。
    /// 优先取 ```html … ``` 围栏内容；否则从 `<!DOCTYPE`/`<html` 截到 `</html>`；都没有才原样返回。
    static func extractHTML(_ raw: String) -> String {
        // ① Markdown 围栏（```html / ```HTML / ```），取最长的一块
        if let re = try? NSRegularExpression(pattern: "```[a-zA-Z]*\\s*\\n(.*?)\\n?```",
                                             options: [.dotMatchesLineSeparators]) {
            let ns = raw as NSString
            let matches = re.matches(in: raw, range: NSRange(location: 0, length: ns.length))
            if let best = matches.map({ ns.substring(with: $0.range(at: 1)) }).max(by: { $0.count < $1.count }),
               best.contains("<") {
                return best.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        // ② 无围栏但有前言/后记：从 <!DOCTYPE 或 <html 截到 </html>
        let lower = raw.lowercased()
        if let startRange = lower.range(of: "<!doctype") ?? lower.range(of: "<html") {
            let start = lower.distance(from: lower.startIndex, to: startRange.lowerBound)
            var slice = String(raw[raw.index(raw.startIndex, offsetBy: start)...])
            if let endRange = slice.lowercased().range(of: "</html>") {
                slice = String(slice[..<endRange.upperBound])
            }
            return slice.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw
    }

    /// 把 HTML 中的图片引用解析为本地文件并替换成 base64 data URI。返回（新 HTML，未找到的引用）
    static func inlineImages(_ html: String) async -> (String, [String]) {
        var result = html
        var missing: [String] = []

        // ① {{img:文件名}} 占位
        if let re = try? NSRegularExpression(pattern: "\\{\\{\\s*img:\\s*([^}]+?)\\s*\\}\\}") {
            let ns = html as NSString
            let matches = re.matches(in: html, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                let ref = ns.substring(with: m.range(at: 1))
                let replacement = dataURI(for: ref) ?? ""
                if replacement.isEmpty { missing.append(displayName(ref)) }
                if let r = Range(m.range, in: result) { result.replaceSubrange(r, with: replacement) }
            }
        }

        // ② <img src="..."> 里的裸文件名 / verba-file:// / 本地路径
        if let re = try? NSRegularExpression(pattern: "<img\\b[^>]*?\\bsrc\\s*=\\s*([\"'])(.*?)\\1",
                                             options: [.caseInsensitive]) {
            let ns = result as NSString
            let matches = re.matches(in: result, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                let src = ns.substring(with: m.range(at: 2))
                let low = src.lowercased()
                if low.hasPrefix("data:") || low.hasPrefix("http://") || low.hasPrefix("https://") { continue }
                guard let uri = dataURI(for: src) else { missing.append(displayName(src)); continue }
                if let r = Range(m.range(at: 2), in: result) { result.replaceSubrange(r, with: uri) }
            }
        }
        // ③ CSS url(...) 里的图片（background-image 等）
        if let re = try? NSRegularExpression(pattern: "url\\(\\s*(['\"]?)([^)'\"]+)\\1\\s*\\)",
                                             options: [.caseInsensitive]) {
            let ns = result as NSString
            let matches = re.matches(in: result, range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                let src = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
                let low = src.lowercased()
                if low.hasPrefix("data:") || low.hasPrefix("http://") || low.hasPrefix("https://")
                    || low.hasPrefix("#") || low.hasPrefix("var(") { continue }
                guard let uri = dataURI(for: src) else { continue }   // 解析失败则原样保留
                if let r = Range(m.range(at: 2), in: result) { result.replaceSubrange(r, with: uri) }
            }
        }
        return (result, missing)
    }

    private static func dataURI(for ref: String) -> String? {
        guard let path = resolve(ref), let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return "data:\(mimeType(path));base64,\(data.base64EncodedString())"
    }

    private static func mimeType(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "gif": return "image/gif"
        case "bmp": return "image/bmp"
        case "tiff": return "image/tiff"
        case "heic": return "image/heic"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        case "otf": return "font/otf"
        default: return "image/png"
        }
    }

    // MARK: - 兜底排版（模型未提供 html 时的最简 HTML）

    @MainActor
    private func fallbackHTML(obj: [String: Any], title: String, runID: UUID?) -> String? {
        struct Page { var title: String; var text: String; var ref: String? }
        var pages: [Page] = []
        if let raw = obj["pages"] as? [[String: Any]] {
            for p in raw {
                pages.append(Page(title: (p["title"] as? String) ?? "",
                                  text: (p["text"] as? String) ?? "",
                                  ref: Self.extractRefs(p["image"]).first))
            }
        } else {
            var refs = Self.extractRefs(obj["images"])
            let texts = Self.extractTexts(obj["texts"])
            if refs.isEmpty, texts.isEmpty { refs = Self.currentRunImages(runID: runID) }
            for (i, ref) in refs.enumerated() {
                pages.append(Page(title: "", text: texts.indices.contains(i) ? texts[i] : "", ref: ref))
            }
        }
        guard !pages.isEmpty else { return nil }
        let head = title.isEmpty ? L("文档") : title
        var body = "<section class=\"cover\"><h1>\(escape(head))</h1></section>"
        for p in pages {
            body += "<section class=\"page\">"
            if !p.title.isEmpty { body += "<h2>\(escape(p.title))</h2>" }
            if let ref = p.ref { body += "<img src=\"{{img:\(ref)}}\" alt=\"\">" }
            if !p.text.isEmpty { body += "<p>" + escape(p.text).replacingOccurrences(of: "\n", with: "<br>") + "</p>" }
            body += "</section>"
        }
        return """
        <!doctype html><html lang="zh"><head><meta charset="utf-8">\
        <title>\(escape(head))</title><style>@page{size:A4;margin:14mm}\
        body{margin:0;color:#1f2430;font-family:-apple-system,"PingFang SC",sans-serif;line-height:1.8}\
        .cover{height:250mm;display:flex;align-items:center;justify-content:center;text-align:center}\
        .cover h1{font-size:44px;letter-spacing:2px;color:#2b3a67}\
        .page{margin:0 0 12mm;page-break-inside:avoid}\
        .page h2{margin:0 0 10px;font-size:24px;color:#2b3a67}\
        .page img{display:block;max-width:100%;max-height:150mm;width:auto;height:auto;margin:0 auto 10px;border-radius:12px}\
        .page p{margin:8px 0 0;font-size:16px}\
        </style></head><body>\(body)</body></html>
        """
    }

    private func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: - 工具

    /// 本次运行已生成的图片（按生成顺序）
    @MainActor
    static func currentRunImages(runID: UUID?) -> [String] {
        guard let runID else { return [] }
        return ArtifactStore.shared.artifacts(for: runID)
            .map { $0.path }
            .filter { imageExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
    }

    /// 解析图片引用到真实存在的本地路径；解析失败返回 nil
    static func resolve(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let s = normalize(raw)
        guard !s.isEmpty else { return nil }
        let fm = FileManager.default
        if s.hasPrefix("/") { return fm.fileExists(atPath: s) ? s : nil }
        let base = (s as NSString).lastPathComponent
        let inImages = ImageStore.shared.url(for: base).path
        if fm.fileExists(atPath: inImages) { return inImages }
        if let out = try? SaveFileTool.outputDirectory() {
            let candidate = out.appendingPathComponent(base).path
            if fm.fileExists(atPath: candidate) { return candidate }
        }
        return nil
    }

    static func extractRefs(_ value: Any?) -> [String] {
        guard let value else { return [] }
        if let arr = value as? [String] { return arr.flatMap { markdownRefs($0) } }
        if let s = value as? String { return markdownRefs(s) }
        return []
    }

    private static func markdownRefs(_ raw: String) -> [String] {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        if let re = try? NSRegularExpression(pattern: "!\\[[^\\]]*\\]\\(([^)]+)\\)") {
            let ns = text as NSString
            let found = re.matches(in: text, range: NSRange(location: 0, length: ns.length))
                .map { normalize(ns.substring(with: $0.range(at: 1))) }
                .filter { !$0.isEmpty }
            if !found.isEmpty { return found }
        }
        let lines = text.split(separator: "\n").map { normalize(String($0)) }.filter { !$0.isEmpty }
        return lines.isEmpty ? [normalize(text)].filter { !$0.isEmpty } : lines
    }

    static func extractTexts(_ value: Any?) -> [String] {
        guard let value else { return [] }
        if let arr = value as? [String] { return arr }
        if let s = value as? String {
            return s.components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return []
    }

    static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("!["),
           let re = try? NSRegularExpression(pattern: "!\\[[^\\]]*\\]\\(([^)]+)\\)"),
           let m = re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) {
            s = (s as NSString).substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        }
        if s.hasPrefix("verba-file://") {
            s = String(s.dropFirst("verba-file://".count))
            s = s.removingPercentEncoding ?? s
        }
        if let r = s.range(of: "^\\s*\\d+[.)]\\s+", options: .regularExpression) {
            s = String(s[r.upperBound...])
        } else if s.hasPrefix("- ") || s.hasPrefix("* ") {
            s = String(s.dropFirst(2))
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'`,）)。"))
        return s
    }

    private static func displayName(_ ref: String) -> String {
        let n = (normalize(ref) as NSString).lastPathComponent
        return n.isEmpty ? ref : n
    }

    private static func uniqueFile(in directory: URL, filename: String) throws -> URL {
        let ns = (filename as NSString)
        var base = ns.deletingPathExtension.trimmingCharacters(in: .whitespaces)
        var ext = ns.pathExtension
        if base.isEmpty { base = "文档" }
        if ext.isEmpty { ext = "html" }
        var candidate = directory.appendingPathComponent("\(base).\(ext)")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base) \(index).\(ext)")
            index += 1
        }
        return candidate
    }
}
