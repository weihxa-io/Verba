import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import WebKit

/// 把一段 HTML 渲染成 A4 分页 PDF。
/// 关键：**按 96dpi 渲染**（视口 = A4 的 CSS 像素），`createPDF` 得"长单页"，再按 A4 高度
/// 在**内容块边界**处切分并等比缩放到 A4（避免 mm/pt/100vh 设计被放大 1.333 倍而切断）。
@MainActor
enum HTMLRenderer {
    enum RenderError: LocalizedError {
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .failed(let m): return String(format: L("PDF 渲染失败：%@"), m)
            }
        }
    }

    /// A4（竖版，72dpi 点）
    nonisolated static let a4 = NSSize(width: 595.28, height: 841.89)
    /// A4 横版（点）
    nonisolated static var a4Landscape: NSSize { NSSize(width: 841.89, height: 595.28) }
    /// A4 的 CSS 像素尺寸（96dpi）：210mm×297mm
    nonisolated static var a4CSS: NSSize { NSSize(width: 794, height: 1123) }

    /// 点 → CSS 像素（96/72）。本项目管线里 createPDF 输出 1 CSS px = 1 pt，故 pt 需 ×96/72 得 CSS px。
    nonisolated static func cssSize(forPt pt: NSSize) -> NSSize {
        NSSize(width: pt.width * 96.0 / 72.0, height: pt.height * 96.0 / 72.0)
    }

    nonisolated private static func mmPt(_ w: Double, _ h: Double) -> NSSize {
        NSSize(width: w * 72.0 / 25.4, height: h * 72.0 / 25.4)
    }

    /// 解析纸张名称（返回点）：A4/A3/A5/Letter/Legal/Tabloid，或 "宽x高"(mm)；含 landscape/横向 则横置。
    nonisolated static func paperSize(named raw: String) -> NSSize? {
        var s = raw.lowercased().trimmingCharacters(in: .whitespaces)
        let landscape = s.contains("landscape") || s.contains("横向") || s.contains("横版")
        for token in ["landscape", "portrait", "横向", "纵向", "横版", "竖版"] {
            s = s.replacingOccurrences(of: token, with: "")
        }
        s = s.trimmingCharacters(in: .whitespaces)
        var base: NSSize?
        switch s.replacingOccurrences(of: " ", with: "") {
        case "a3": base = mmPt(297, 420)
        case "a4", "": base = a4
        case "a5": base = mmPt(148, 210)
        case "letter": base = NSSize(width: 612, height: 792)
        case "legal": base = NSSize(width: 612, height: 1008)
        case "tabloid": base = NSSize(width: 792, height: 1224)
        default:
            let norm = s.replacingOccurrences(of: "mm", with: "").replacingOccurrences(of: " ", with: "x")
            let parts = norm.split(separator: "x").compactMap { Double($0) }
            if parts.count == 2, parts[0] > 0, parts[1] > 0 { base = mmPt(parts[0], parts[1]) }
        }
        guard var size = base else { return nil }
        if landscape { size = NSSize(width: size.height, height: size.width) }
        return size
    }

    /// 从 HTML 的 @page 规则解析纸张（如 `@page{size:A4 landscape}`）
    nonisolated static func paperFromHTML(_ html: String) -> NSSize? {
        guard let re = try? NSRegularExpression(pattern: "@page[^\\{]*\\{[^}]*?size\\s*:\\s*([^;}]+)",
                                                options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return nil }
        let ns = html as NSString
        guard let m = re.firstMatch(in: html, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return paperSize(named: ns.substring(with: m.range(at: 1)))
    }

    /// 渲染 HTML → 分页 PDF（纸张/方向由文档自身的 @page 或内容宽度决定），写入 url
    static func pdf(from html: String, to url: URL) async throws {
        let paper = await resolvePaper(html: html)

        // 分页式且含 .page 页块 → 逐页渲染再合并（无任何对齐/切片计算，最稳）
        let lower = html.lowercased()
        if Self.isPaginated(html) && (lower.contains("class=\"page") || lower.contains("class='page")) {
            try await Self.pdfBySnapshots(html: html, paper: paper, to: url)
            return
        }

        let css = Self.cssSize(forPt: paper)
        let paginated = Self.isPaginated(html)
        let renderHTML = paginated ? Self.injectRenderNormalizer(html) : html
        let measured = await measure(html: renderHTML, cssWidth: css.width)
        let targetH = max(measured.height, css.height)
        let webView = try await renderWebView(html: renderHTML, cssWidth: css.width, targetHeight: targetH)

        let blocksCss: [[Double]]
        let edgesCss: [Double]
        if paginated {
            let ph = Double(css.height)
            var intervals: [[Double]] = []
            var y = 0.0
            while y < targetH - 1 {
                intervals.append([y, min(y + ph, Double(targetH))])
                y += ph
            }
            blocksCss = intervals
            edgesCss = []
            VerbaLog.tools.notice("PDF 渲染(分页式切片) 纸张=\(Int(paper.width), privacy: .public)x\(Int(paper.height), privacy: .public)pt 页数=\(intervals.count, privacy: .public)")
        } else {
            blocksCss = await measureBlocks(webView)
            edgesCss = blocksCss.isEmpty ? await measureEdges(webView) : []
            VerbaLog.tools.notice("PDF 渲染(内容流) 纸张=\(Int(paper.width), privacy: .public)x\(Int(paper.height), privacy: .public)pt 块数=\(blocksCss.count, privacy: .public)")
        }

        let data = try await createPDFData(webView)
        try Self.paginate(data, blocksCss: blocksCss, edgesCss: edgesCss, paper: paper, to: url)
    }
    /// 逐页**截图**渲染：一次只显示一个 `.page`，用 `takeSnapshot`（会绘制 `<img>`）逐页取图，
    /// 直接把每页位图绘入多页 PDF。彻底绕开 createPDF 不绘制 `<img>` 的问题。
    private static func pdfBySnapshots(html: String, paper: NSSize, to url: URL) async throws {
        let css = Self.cssSize(forPt: paper)
        let renderHTML = Self.injectPageRenderStyles(html)

        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: css.width, height: css.height))
        // 挂到离屏窗口：takeSnapshot 需要视图在窗口层级中才能真正渲染
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: css.width, height: css.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.setFrameOrigin(NSPoint(x: -40000, y: -40000))
        window.contentView = webView
        window.orderBack(nil)

        let loader = Loader()
        try await loader.load(webView, html: renderHTML)
        await awaitImages(webView)

        let count = await pageCount(webView)
        VerbaLog.tools.notice("PDF 逐页截图 页数=\(count, privacy: .public) 纸张=\(Int(paper.width), privacy: .public)x\(Int(paper.height), privacy: .public)pt")

        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out as CFMutableData) else { throw RenderError.failed(L("无法创建 PDF")) }
        var mediaBox = CGRect(x: 0, y: 0, width: paper.width, height: paper.height)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { throw RenderError.failed(L("无法创建 PDF")) }

        for k in 0..<max(count, 1) {
            await evalVoid(webView, """
            var ps = document.querySelectorAll('.page');
            for (var i=0;i<ps.length;i++){ ps[i].classList.toggle('verba-page-active', i === \(k)); }
            """)
            try? await Task.sleep(nanoseconds: 150_000_000)
            if let cg = try? await snapshot(webView, pixelWidth: paper.width * 2) {
                ctx.beginPDFPage(nil)
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: paper.width, height: paper.height))
                ctx.endPDFPage()
            } else {
                ctx.beginPDFPage(nil)
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
        window.orderOut(nil); window.close()
        try out.write(to: url)
    }

    /// 对当前视图截图（会绘制 `<img>`），返回 CGImage；pixelWidth 控制清晰度（约 2x 纸宽）。
    private static func snapshot(_ webView: WKWebView, pixelWidth: CGFloat) async throws -> CGImage {
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(origin: .zero, size: webView.bounds.size)
        config.snapshotWidth = NSNumber(value: Double(pixelWidth))
        let image: NSImage = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<NSImage, Error>) in
            webView.takeSnapshot(with: config) { image, error in
                if let error { cont.resume(throwing: error) }
                else if let image { cont.resume(returning: image) }
                else { cont.resume(throwing: RenderError.failed("takeSnapshot 返回空")) }
            }
        }
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            throw RenderError.failed("无法获取截图位图")
        }
        return cg
    }

    private static func pageCount(_ webView: WKWebView) async -> Int {
        guard let r = try? await webView.evaluateJavaScript("(function(){return document.querySelectorAll('.page').length;})()") else { return 0 }
        if let n = r as? NSNumber { return n.intValue }
        if let d = r as? Double { return Int(d) }
        if let i = r as? Int { return i }
        return 0
    }

    /// 渲染专用：只显示 `.verba-page-active` 的那一页
    private static func injectPageRenderStyles(_ html: String) -> String {
        let css = """
        html,body{margin:0!important;padding:0!important;gap:0!important;display:block!important;\
        align-items:initial!important;background:#fff!important}\
        .book{margin:0!important;padding:0!important;gap:0!important;display:block!important}\
        .page{margin:0!important;border-radius:0!important;box-shadow:none!important;display:none!important}\
        .page.verba-page-active{display:block!important}
        """
        return Self.injectStyle(html, css: css)
    }

    /// 渲染 HTML → 图片（PNG/JPG）：把整段内容渲成一张图（适合海报/封面）
    static func image(from html: String, to url: URL, ext: String) async throws {
        let paper = await resolvePaper(html: html)
        let css = Self.cssSize(forPt: paper)
        let renderHTML = Self.isPaginated(html) ? Self.injectRenderNormalizer(html) : html
        let measured = await measure(html: renderHTML, cssWidth: css.width)
        let webView = try await renderWebView(html: renderHTML, cssWidth: css.width,
                                              targetHeight: max(measured.height, css.height))
        let data = try await createPDFData(webView)
        try Self.rasterize(data, ext: ext, to: url)
    }

    /// 是否为“已分页式”排版（每个 .page 恰好一页）
    private static func isPaginated(_ html: String) -> Bool {
        let l = html.lowercased()
        if l.contains("break-after:page") || l.contains("break-after: page")
            || l.contains("page-break-after") { return true }
        return l.contains("@page") && (l.contains("class=\"page") || l.contains("class='page"))
    }

    /// 渲染专用归一化（只进离屏渲染，不改用户保存的 HTML）：去掉 body 间距/居中、页块外边距，
    /// 让各 .page 从顶部严格平铺，从而可按固定页高精确切片。
    private static func injectRenderNormalizer(_ html: String) -> String {
        let css = """
        html,body{margin:0!important;padding:0!important;gap:0!important;display:block!important;\
        align-items:initial!important;background:#fff!important}\
        .book{margin:0!important;padding:0!important;gap:0!important;display:block!important}\
        .page{margin:0!important;border-radius:0!important;box-shadow:none!important}
        """
        return Self.injectStyle(html, css: css)
    }

    private static func injectStyle(_ html: String, css: String) -> String {
        let style = "<style>\(css)</style>"
        if html.range(of: "</head>", options: .caseInsensitive) != nil {
            return html.replacingOccurrences(of: "</head>", with: style + "</head>", options: .caseInsensitive)
        }
        if html.range(of: "<body", options: .caseInsensitive) != nil {
            return html.replacingOccurrences(of: "<body", with: style + "<body", options: .caseInsensitive)
        }
        return style + html
    }

    /// 确定纸张：优先文档 @page；否则用内容宽度推断（>950px 视为横版）；都无则 A4 竖版。
    private static func resolvePaper(html: String) async -> NSSize {
        if let declared = Self.paperFromHTML(html) { return declared }
        let s = await measure(html: html, cssWidth: a4CSS.width)
        return s.width > 950 ? a4Landscape : a4
    }

    /// 在指定 CSS 宽度下量内容尺寸（CSS 像素）
    private static func measure(html: String, cssWidth: CGFloat) async -> (width: Double, height: Double) {
        let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: cssWidth, height: a4CSS.height))
        let loader = Loader()
        do { try await loader.load(wv, html: html) } catch { return (Double(cssWidth), Double(a4CSS.height)) }
        let js = "(function(){return [document.documentElement.scrollWidth, document.documentElement.scrollHeight];})()"
        guard let r = try? await wv.evaluateJavaScript(js) else { return (Double(cssWidth), Double(a4CSS.height)) }
        if let a = r as? [NSNumber], a.count == 2 { return (a[0].doubleValue, a[1].doubleValue) }
        if let a = r as? [Double], a.count == 2 { return (a[0], a[1]) }
        return (Double(cssWidth), Double(a4CSS.height))
    }

    /// 建用于截图的离屏 WebView：**创建时就设定最终尺寸**（加载后绝不改 frame——会触发 WebKit 崩溃），
    /// 并预解码图片、滚一遍，确保离屏内容（含 CSS 背景图）都被绘制。
    private static func renderWebView(html: String, cssWidth: CGFloat, targetHeight: CGFloat) async throws -> WKWebView {
        let render = WKWebView(frame: NSRect(x: 0, y: 0, width: cssWidth, height: targetHeight))
        let loader = Loader()
        try await loader.load(render, html: html)
        await convertImagesToBackground(render)
        await awaitImages(render)
        await evalVoid(render, "window.scrollTo(0, document.documentElement.scrollHeight); window.scrollTo(0, 0);")
        try? await Task.sleep(nanoseconds: 500_000_000)
        return render
    }

    /// 截图前等待图片就绪（**await 解码**，带超时）：等 `<img>` 解码 + 等各元素 **CSS 背景图 data URI**
    /// （含刚由 `<img>` 转换来的背景）解码。离屏里个别 Promise 可能不触发 → 超时即继续。
    private static func awaitImages(_ webView: WKWebView) async {
        let js = """
        try { await document.fonts.ready; } catch (e) {}
        var urls = [];
        var all = document.querySelectorAll('*');
        for (var i=0;i<all.length;i++){
          var bi = getComputedStyle(all[i]).backgroundImage || '';
          var m = bi.match(/url\\((['"]?)(.*?)\\1\\)/);
          if (m && m[2].indexOf('data:') === 0) urls.push(m[2]);
        }
        await Promise.all(urls.map(function(u){ return new Promise(function(res){ var im=new Image(); im.onload=im.onerror=function(){res();}; im.src=u; }); }));
        await Promise.all(Array.from(document.images).map(function(im){ return im.decode ? im.decode().catch(function(){}) : Promise.resolve(); }));
        return true;
        """
        await withTimeout(seconds: 5) {
            _ = try? await webView.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
        }
    }

    /// 限时执行；超时即放弃（放弃后继续，不阻塞）
    private static func withTimeout(seconds: Double, _ op: @escaping () async -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await op() }
            group.addTask { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }
            await group.next()
            group.cancelAll()
        }
    }

    /// 渲染专用：把“有尺寸的 `<img>`”改写为 CSS 背景图。
    /// 原因：离屏 `WKWebView.createPDF` **不绘制 `<img>`**（即便等了 decode），但**会绘制 CSS 背景图**。
    private static func convertImagesToBackground(_ webView: WKWebView) async {
        await evalVoid(webView, """
        var imgs = document.images;
        for (var i=0;i<imgs.length;i++){
          var im = imgs[i];
          var src = im.getAttribute('src') || '';
          if (!src) continue;
          var cs = getComputedStyle(im);
          var w = parseFloat(cs.width), h = parseFloat(cs.height);
          if (!(w > 20 && h > 20)) continue;
          var fit = (cs.objectFit || 'cover');
          var pos = (cs.objectPosition || 'center');
          im.removeAttribute('src');
          im.removeAttribute('srcset');
          im.style.backgroundImage = 'url("' + src + '")';
          im.style.backgroundSize = (fit === 'contain' ? 'contain' : (fit === 'fill' ? '100% 100%' : 'cover'));
          im.style.backgroundPosition = pos;
          im.style.backgroundRepeat = 'no-repeat';
        }
        """)
    }

    /// 执行“无返回值”脚本：包成返回 `true` 的 IIFE。
    /// 注意：`await webView.evaluateJavaScript(_:)` 的 async 变体返回 **非可选 `Any`**，脚本若返回 `undefined` 会内部 `result!` 崩溃。
    private static func evalVoid(_ webView: WKWebView, _ js: String) async {
        _ = try? await webView.evaluateJavaScript("(function(){ \(js) return true; })()")
    }

    private static func createPDFData(_ webView: WKWebView) async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            webView.createPDF(configuration: WKPDFConfiguration()) { result in
                switch result {
                case .success(let d): cont.resume(returning: d)
                case .failure(let e): cont.resume(throwing: e)
                }
            }
        }
    }

    /// 量出"页面级区块"（顶层块）边界：从 body 起，遇到"多于一个子块"就返回这些子块。
    private static func measureBlocks(_ webView: WKWebView) async -> [[Double]] {
        let js = """
        (function(){
          var node=document.body;
          for(var d=0; d<6; d++){
            var kids=[].filter.call(node.children, function(el){ return el.getBoundingClientRect().height>4; });
            if(kids.length>1){
              return kids.map(function(el){ var r=el.getBoundingClientRect(); return [Math.round(r.top+window.scrollY), Math.round(r.bottom+window.scrollY)]; });
            }
            if(kids.length===1){ node=kids[0]; continue; }
            return [];
          }
          return [];
        })()
        """
        let result = try? await webView.evaluateJavaScript(js)
        if let arr = result as? [[Double]] { return arr }
        if let arr = result as? [[NSNumber]] { return arr.map { $0.map { $0.doubleValue } } }
        return []
    }

    private static func measureEdges(_ webView: WKWebView) async -> [Double] {
        let js = """
        (function(){
          var edges=[]; var all=document.body.getElementsByTagName('*');
          for(var i=0;i<all.length;i++){
            var r=all[i].getBoundingClientRect();
            if(r.height>4 && r.width>4){ edges.push(Math.round(r.bottom + window.scrollY)); }
          }
          edges.push(document.documentElement.scrollHeight);
          edges.sort(function(a,b){return a-b;});
          return edges;
        })()
        """
        let result = try? await webView.evaluateJavaScript(js)
        if let arr = result as? [Double] { return arr }
        if let arr = result as? [NSNumber] { return arr.map { $0.doubleValue } }
        return []
    }

    /// 分页：优先按"页面级区块"装箱（超高块缩小塞进一页）；无区块时退化为按元素边界装箱。
    nonisolated static func paginate(_ data: Data, blocksCss: [[Double]], edgesCss: [Double],
                                     paper: NSSize, to url: URL) throws {
        guard let provider = CGDataProvider(data: data as CFData),
              let src = CGPDFDocument(provider), let page = src.page(at: 1) else {
            throw RenderError.failed(L("无法读取中间 PDF"))
        }
        let W = page.getBoxRect(.mediaBox).width
        let H = page.getBoxRect(.mediaBox).height
        guard W > 0, H > 0 else { throw RenderError.failed(L("页面尺寸无效")) }

        // CSS 像素 ≈ 源页 pt（视口按 96dpi A4 设置）
        let toPt: CGFloat = 1
        let baseScale = paper.width / W
        let pageH = paper.height / baseScale
        let tol: CGFloat = 5

        var pages: [(top: CGFloat, bottom: CGFloat)] = []

        // 单页内容（如海报/封面）：整段高度接近一页 → 直接一页，等比缩放不裁切、不拆分
        if H <= pageH * 1.2 {
            pages = [(0, H)]
        } else if !blocksCss.isEmpty {
            let blocks = blocksCss
                .map { (CGFloat($0[0]) * toPt, CGFloat($0[1]) * toPt) }
                .filter { $0.1 > $0.0 }
                .sorted { $0.0 < $1.0 }
            var pageTop: CGFloat = 0
            var pageBottom: CGFloat = 0
            func closePage() { if pageBottom > pageTop + 1 { pages.append((pageTop, pageBottom)) } }
            var i = 0
            while i < blocks.count {
                let (bt, bb) = blocks[i]
                let h = bb - bt
                if h > pageH + tol {
                    // 超高块：单独一页（缩小）
                    closePage()
                    pages.append((bt, bb))
                    pageTop = bb; pageBottom = bb
                    i += 1
                    continue
                }
                if pageBottom <= pageTop {
                    pageBottom = bb           // 开始新页（含前导空隙）
                    i += 1
                    continue
                }
                if bb - pageTop <= pageH + tol {
                    pageBottom = bb           // 并入当前页
                    i += 1
                } else {
                    closePage()               // 当前页到此为止，从该块起新页
                    pageTop = bt; pageBottom = bb
                    i += 1
                }
            }
            closePage()
        }

        if pages.isEmpty {
            // 退化：按元素边界装箱
            let t = (edgesCss.last.map { H / CGFloat($0) }) ?? 1
            var edges = Set<CGFloat>([0, H])
            for e in edgesCss { let y = CGFloat(e) * t; if y > 0 && y < H - 1 { edges.insert(y) } }
            let sorted = edges.sorted()
            var cur: CGFloat = 0
            while cur < H - 1 {
                let limit = cur + pageH
                if let e = sorted.last(where: { $0 > cur + 2 && $0 <= limit + tol }) {
                    pages.append((cur, e)); cur = e
                } else if let next = sorted.first(where: { $0 > limit }) {
                    pages.append((cur, next)); cur = next
                } else {
                    pages.append((cur, H)); cur = H
                }
            }
        }
        if pages.isEmpty { pages = [(0, min(H, pageH))] }

        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out as CFMutableData) else {
            throw RenderError.failed(L("无法创建 PDF"))
        }
        var mediaBox = CGRect(x: 0, y: 0, width: paper.width, height: paper.height)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw RenderError.failed(L("无法创建 PDF"))
        }
        for p in pages {
            let h = p.bottom - p.top
            let scale = min(baseScale, paper.height / max(h, 1))
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: paper.width, height: paper.height))
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: 0, y: paper.height / scale - (H - p.top))
            ctx.drawPDFPage(page)
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
        try out.write(to: url)
    }

    /// 把"长单页"PDF 光栅化成 PNG/JPG（整段内容一张图）
    nonisolated static func rasterize(_ data: Data, ext: String, to url: URL) throws {
        guard let provider = CGDataProvider(data: data as CFData),
              let doc = CGPDFDocument(provider), let page = doc.page(at: 1) else {
            throw RenderError.failed(L("无法读取中间 PDF"))
        }
        let box = page.getBoxRect(.mediaBox)
        let targetW: CGFloat = 1240
        let scale = targetW / max(box.width, 1)
        let w = max(1, Int(box.width * scale))
        let h = max(1, Int(box.height * scale))
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw RenderError.failed(L("无法创建图像"))
        }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.drawPDFPage(page)
        guard let img = ctx.makeImage() else { throw RenderError.failed(L("无法创建图像")) }

        let uti: UTType = (ext == "jpg" || ext == "jpeg") ? .jpeg : .png
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, uti.identifier as CFString, 1, nil) else {
            throw RenderError.failed(L("无法写入图像"))
        }
        let opts: [CFString: Any] = uti == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.9] : [:]
        CGImageDestinationAddImage(dest, img, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw RenderError.failed(L("无法写入图像")) }
    }

    /// 等待 WKWebView 加载完成的辅助（带超时）。非隔离：委托回调在主线程。
    private final class Loader: NSObject, WKNavigationDelegate {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Void, Error>?

        func load(_ webView: WKWebView, html: String) async throws {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                lock.lock(); continuation = cont; lock.unlock()
                DispatchQueue.main.async {
                    webView.navigationDelegate = self
                    webView.loadHTMLString(html, baseURL: nil)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                    self?.finish(.failure(RenderError.failed("load timeout")))
                }
            }
        }

        private func finish(_ result: Result<Void, Error>) {
            lock.lock(); let c = continuation; continuation = nil; lock.unlock()
            c?.resume(with: result)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    }
}
