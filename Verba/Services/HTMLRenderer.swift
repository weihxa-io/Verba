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
    /// A4 的 CSS 像素尺寸（96dpi）：210mm×297mm
    nonisolated static var a4CSS: NSSize { NSSize(width: 794, height: 1123) }

    /// 渲染 HTML → A4 分页 PDF，写入 url
    static func pdf(from html: String, to url: URL) async throws {
        let webView = try await renderWebView(html: html)
        let blocksCss = await measureBlocks(webView)
        let edgesCss = blocksCss.isEmpty ? await measureEdges(webView) : []
        let data = try await createPDFData(webView)
        try Self.paginate(data, blocksCss: blocksCss, edgesCss: edgesCss, paper: a4, to: url)
    }

    /// 渲染 HTML → 图片（PNG/JPG）：把整段内容渲成一张图（适合海报/封面）
    static func image(from html: String, to url: URL, ext: String) async throws {
        let webView = try await renderWebView(html: html)
        let data = try await createPDFData(webView)
        try Self.rasterize(data, ext: ext, to: url)
    }

    /// 建用于截图的离屏 WebView：
    /// 先用“探针”视图量出内容高度，再**按最终尺寸创建**渲染视图（**绝不在加载后对 live 视图改 frame**——
    /// 对未挂窗口的离屏 WKWebView 运行时改 frame 会触发 WebKit 内部异常/崩溃；
    /// 且让整页内容都在视口内，WebKit 才会把离屏的 CSS 背景图也绘制出来）。
    private static func renderWebView(html: String) async throws -> WKWebView {
        let probe = WKWebView(frame: NSRect(x: 0, y: 0, width: a4CSS.width, height: a4CSS.height))
        let probeLoader = Loader()
        try await probeLoader.load(probe, html: html)
        let measured = await contentHeight(probe) ?? a4CSS.height
        let targetH = max(measured, a4CSS.height)

        let render = WKWebView(frame: NSRect(x: 0, y: 0, width: a4CSS.width, height: targetH))
        let renderLoader = Loader()
        try await renderLoader.load(render, html: html)
        await preloadImages(render)
        await evalVoid(render, "window.scrollTo(0, document.documentElement.scrollHeight); window.scrollTo(0, 0);")
        try? await Task.sleep(nanoseconds: 500_000_000)
        return render
    }

    /// 执行“无返回值”脚本：包成返回 `true` 的 IIFE。
    /// 注意：`await webView.evaluateJavaScript(_:)` 的 async 变体返回 **非可选 `Any`**，脚本若返回 `undefined` 会内部 `result!` 崩溃。
    private static func evalVoid(_ webView: WKWebView, _ js: String) async {
        _ = try? await webView.evaluateJavaScript("(function(){ \(js) return true; })()")
    }

    /// 预解码图片（`<img>` 与 CSS `background-image` 的 data URI）；不 await 页面 Promise（离屏可能不触发）
    private static func preloadImages(_ webView: WKWebView) async {
        _ = try? await webView.evaluateJavaScript(
            """
            (function(){
              var all = document.querySelectorAll('*');
              for (var i=0;i<all.length;i++){
                var bi = getComputedStyle(all[i]).backgroundImage || '';
                var m = bi.match(/url\\((['"]?)(.*?)\\1\\)/);
                if (m && m[2].indexOf('data:') === 0) { var im = new Image(); im.src = m[2]; }
              }
              return true;
            })()
            """)
    }

    /// 内容高度（CSS 像素）
    private static func contentHeight(_ webView: WKWebView) async -> CGFloat? {
        let js = "(function(){ return document.documentElement.scrollHeight; })()"
        guard let r = try? await webView.evaluateJavaScript(js) else { return nil }
        if let d = r as? Double { return CGFloat(d) }
        if let n = r as? NSNumber { return CGFloat(n.doubleValue) }
        return nil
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
