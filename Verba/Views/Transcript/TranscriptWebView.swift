import SwiftUI
import WebKit

/// 承载整段会话的 WebView。
struct TranscriptWebView: NSViewRepresentable {
    @ObservedObject var controller: TranscriptController

    var onEdit: (UUID) -> Void = { _ in }
    var onRetry: (UUID) -> Void = { _ in }
    var onTrace: (UUID) -> Void = { _ in }
    var onReveal: (String) -> Void = { _ in }
    var onOpenURL: (String) -> Void = { _ in }
    var onOpenImage: ([String], Int) -> Void = { _, _ in }
    var onSaveImage: (String) -> Void = { _ in }
    var onReady: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(FileSchemeHandler(), forURLScheme: "verba-file")
        config.userContentController.add(context.coordinator, name: "bridge")
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear
        webView.allowsMagnification = false
        for case let scroll as NSScrollView in webView.subviews { scroll.drawsBackground = false }

        if let index = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Transcript") {
            webView.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
        }
        DispatchQueue.main.async { controller.attach(webView) }
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastAppearance != NSApp.effectiveAppearance {
            context.coordinator.lastAppearance = NSApp.effectiveAppearance
            controller.refreshTheme()
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: TranscriptWebView
        var lastAppearance: NSAppearance?
        var didSignalReady = false

        init(_ parent: TranscriptWebView) {
            self.parent = parent
            self.lastAppearance = NSApp.effectiveAppearance
        }

        /// 页面就绪只触发一次 onReady（由 JS 的 ready 或 didFinish 兜底触发）
        func signalReadyIfNeeded() {
            guard !didSignalReady else { return }
            didSignalReady = true
            parent.onReady()
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "ready":
                Self.diag("ready")
                Task { @MainActor in
                    parent.controller.markReady()
                    signalReadyIfNeeded()
                }
            case "rendered", "error":
                Self.diag("\(type): \(body["count"] ?? body["message"] ?? "")")
            case "edit":
                if let id = uuid(body["id"]) { parent.onEdit(id) }
            case "retry":
                if let id = uuid(body["id"]) { parent.onRetry(id) }
            case "trace":
                if let id = uuid(body["id"]) { parent.onTrace(id) }
            case "reveal":
                if let path = body["path"] as? String { parent.onReveal(path) }
            case "openURL":
                if let url = body["url"] as? String { parent.onOpenURL(url) }
            case "openImage":
                if let images = body["images"] as? [String] {
                    let index = (body["index"] as? Int) ?? 0
                    parent.onOpenImage(images, index)
                }
            case "saveImage":
                if let ref = body["ref"] as? String, !ref.isEmpty { parent.onSaveImage(ref) }
            default:
                break
            }
        }

        private func uuid(_ value: Any?) -> UUID? {
            (value as? String).flatMap(UUID.init(uuidString:))
        }

        static func diag(_ line: String) {
            VerbaLog.general.notice("Transcript \(line, privacy: .public)")
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                parent.controller.markReady()
                signalReadyIfNeeded()
            }
        }

        // WebContent 进程被系统回收：重载页面，就绪后由 onReady→load→replayStream 恢复
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            Self.diag("webContentProcessDidTerminate")
            Task { @MainActor in
                parent.controller.prepareForReload()
                didSignalReady = false
                if let index = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Transcript") {
                    webView.loadFileURL(index, allowingReadAccessTo: index.deletingLastPathComponent())
                }
            }
        }

        // 链接用系统浏览器打开
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               url.scheme == "http" || url.scheme == "https" {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}
