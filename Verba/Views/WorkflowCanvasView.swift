import SwiftUI
import WebKit

/// 画布控制器：持有 WKWebView，负责与 JS 双向通信（加载图 / 运行状态 / 选择）。
@MainActor
final class WorkflowCanvasController: NSObject, ObservableObject, WKScriptMessageHandler {
    @Published private(set) var isReady = false

    let webView: WKWebView
    private let schemeHandler = FileSchemeHandler()

    /// 画布返回的事件回调
    var onGraphChanged: ((WorkflowGraph.CanvasPayload) -> Void)?
    var onNodeSelected: ((String) -> Void)?
    var onRunRequested: (() -> Void)?

    override init() {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        // 自定义 scheme：所有资源同源，避免 file:// 跨源屏蔽脚本错误/拦截模块（handler 需强引用）
        config.setURLSchemeHandler(schemeHandler, forURLScheme: "verba-file")
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.configuration.userContentController.add(self, name: "verba")
        if #available(macOS 13.3, *) { webView.isInspectable = true }
    }

    func load() {
        guard let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "WorkflowCanvas") else {
            VerbaLog.tools.error("未找到 WorkflowCanvas/index.html（构建阶段 Copy WorkflowCanvas 是否执行？）")
            return
        }
        // 注意：bundle 路径可能含非 ASCII（知言.app），必须用 URLComponents 构造（URL(string:) 会返回 nil）
        var comps = URLComponents()
        comps.scheme = "verba-file"
        comps.path = url.path
        guard let schemeURL = comps.url else { return }
        webView.load(URLRequest(url: schemeURL))
    }

    // MARK: - Swift → JS

    func sendGraph(_ graph: WorkflowGraph) {
        send("load.graph", graph.canvasPayload())
    }

    func sendStatus(_ nodeID: String, _ status: GraphRunStatus) {
        send("run.status", ["nodeId": nodeID, "status": status.rawValue])
    }

    func sendRunReset() {
        send("run.reset", [String: String]())
    }

    func sendRunDone(ok: Bool) {
        send("run.done", ["ok": ok])
    }

    func selectNode(_ id: String) {
        send("select.node", ["nodeId": id])
    }

    private func send(_ type: String, _ payload: Encodable) {
        let payloadObject = (try? JSONEncoder().encode(payload))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [:]
        let body: [String: Any] = ["type": type, "payload": payloadObject]
        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let json = String(data: data, encoding: .utf8) else { return }
        let literal = Self.jsStringLiteral(json)
        webView.evaluateJavaScript("window.__verba_apply && window.__verba_apply(\(literal));", completionHandler: nil)
    }

    private static func jsStringLiteral(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s]),
           let arr = String(data: data, encoding: .utf8) {
            // 形如 ["..."] → 取出其中的字符串字面量
            return String(arr.dropFirst().dropLast())
        }
        return "\"\""
    }

    // MARK: - JS → Swift

    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        let payload = body["payload"] as? [String: Any] ?? [:]
        Task { @MainActor in
            switch type {
            case "canvas.ready":
                self.isReady = true
            case "graph.changed":
                self.handleGraphChanged(payload)
            case "node.selected":
                if let id = payload["nodeId"] as? String { self.onNodeSelected?(id) }
            case "run.requested":
                self.onRunRequested?()
            case "js.error":
                VerbaLog.tools.error("画布脚本错误：\((payload["message"] as? String) ?? "?")")
            default:
                break
            }
        }
    }

    private func handleGraphChanged(_ payload: [String: Any]) {
        // 画布回传的几何数据（不含 config）→ 解析为 CanvasPayload
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let p = try? JSONDecoder().decode(WorkflowGraph.CanvasPayload.self, from: data) else { return }
        onGraphChanged?(p)
    }
}

/// SwiftUI 包装：把画布所在 WKWebView 放进视图
struct WorkflowCanvasView: NSViewRepresentable {
    let controller: WorkflowCanvasController

    func makeNSView(context: Context) -> WKWebView {
        controller.load()
        return controller.webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

/// P0 演示/验证视图：加载内置图 → 画布渲染 → 运行 → 状态回传着色。
/// （P1 会替换为正式的工作流分区画布，本视图届时移除。）
struct WorkflowCanvasDemoView: View {
    @StateObject private var controller = WorkflowCanvasController()
    @StateObject private var runner = GraphRunner()
    @State private var graph: WorkflowGraph = GraphStore.builtin.first ?? WorkflowGraph(name: L("空工作流"))
    @State private var didLoad = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .foregroundStyle(AppTheme.Colors.assistantAccent)
                Text(graph.name).font(.headline)
                Text("P0 预览").font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                if runner.isRunning {
                    Button(L("停止")) { runner.cancel() }
                } else {
                    Button(L("运行")) { run() }.buttonStyle(.borderedProminent)
                }
            }
            .padding(12)
            Divider()
            WorkflowCanvasView(controller: controller)
            if !runner.finalOutput.isEmpty {
                Divider()
                ScrollView {
                    Text(runner.finalOutput).font(AppTheme.Typography.small).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }
                .frame(height: 140)
            }
        }
        .background(AppTheme.Colors.messageBackground)
        .onChange(of: controller.isReady) { ready in
            if ready, !didLoad { didLoad = true; controller.sendGraph(graph) }
        }
        .onChange(of: runner.isRunning) { running in
            if !running { controller.sendRunDone(ok: runner.errorMessage == nil) }
        }
    }

    private func run() {
        controller.sendRunReset()
        runner.start(graph, inputs: [:]) { id, status in
            controller.sendStatus(id, status)
        }
    }
}
