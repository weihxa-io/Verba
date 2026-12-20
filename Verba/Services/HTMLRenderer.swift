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
        let webView = try await makeWebView(html: html)
        await prepareForCapture(webView)
        let blocksCss = await measureBlocks(webView)
        let edgesCss = blocksCss.isEmpty ? await measureEdges(webView) : []
        let data = try await createPDFData(webView)
        try Self.paginate(data, blocksCss: blocksCss, edgesCss: edgesCss, paper: a4, to: url)
    }

    /// 渲染 HTML → 图片（PNG/JPG）：把整段内容渲成一张图（适合海报/封面）
    static func image(from html: String, to url: URL, ext: String) async throws {
        let webView = try await makeWebView(html: html)
        await prepareForCapture(webView)
        let data = try await createPDFData(webView)
        try Self.rasterize(data, ext: ext, to: url)
    }

    /// 建离屏 WebView 并加载
    private static func makeWebView(html: String) async throws -> WKWebView {
        let viewport = a4CSS
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: viewport.width, height: viewport.height))
        let loader = Loader()
        try await loader.load(webView, html: html)
        return webView
    }

    /// 截图前准备：预解码图片（含 CSS 背景图）→ 把离屏 WebView 高度撑到整页内容高度 → 触发绘制。
    /// 关键：WebKit 在 createPDF 时对“视口外”的 CSS 背景图常不绘制；撑高 frame 后即全部在视口内。
    /// 注意：离屏 webview 中 `requestAnimationFrame`/部分 Promise 可能不触发，故一律不 await 页面侧 Promise。
    private static func prepareForCapture(_ webView: WKWebView) async {
        // 1) 预解码：<img> 与 CSS background-image 的 data URI（不 await，仅触发解码）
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

        // 2) 把 frame 宽度保持 A4 CSS 宽，高度撑到整页内容高度（让离屏内容进入“视口”）
        if let size = await contentSize(webView) {
            let h = max(size.height, a4CSS.height)
            webView.frame = NSRect(x: 0, y: 0, width: a4CSS.width, height: h)
        }
        // 3) 滚一遍 + 等一会儿，强制布局/绘制
        _ = try? await webView.evaluateJavaScript("window.scrollTo(0, document.documentElement.scrollHeight); window.scrollTo(0, 0);")
        try? await Task.sleep(nanoseconds: 400_000_000)
    }

    /// 内容尺寸（CSS 像素）
    private static func contentSize(_ webView: WKWebView) async -> (width: Double, height: Double)? {
        let js = "(function(){ return [document.documentElement.scrollWidth, document.documentElement.scrollHeight]; })()"
        guard let r = try? await webView.evaluateJavaScript(js) else { return nil }
        if let a = r as? [Double], a.count == 2 { return (a[0], a[1]) }
        if let a = r as? [NSNumber], a.count == 2 { return (a[0].doubleValue, a[1].doubleValue) }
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
