import SwiftUI
import WebKit

/// 画布控制器：持有 WKWebView，负责与 JS 双向通信（加载图 / 运行状态 / 选择）。
@MainActor
final class WorkflowCanvasController: NSObject, ObservableObject, WKScriptMessageHandler {
    /// 常驻单例：页面只创建/加载一次，跨分区与切换模板保持就绪
    static let shared = WorkflowCanvasController()

    @Published private(set) var isReady = false

    let webView: WKWebView
    private let schemeHandler = FileSchemeHandler()
    private var didLoadPage = false

    /// 画布返回的事件回调
    var onGraphChanged: ((WorkflowGraph.CanvasPayload) -> Void)?
    var onNodeSelected: ((String) -> Void)?
    var onRunRequested: (() -> Void)?
    /// 双击迭代节点进入子流程
    var onNodeEnter: ((String) -> Void)?
    /// 拖动节点到迭代节点上 → 移入其子流程 {nodeId, targetIterationId}
    var onNodeMove: ((String, String) -> Void)?
    /// 从调色板拖放/点击请求新增节点 {type, position}
    var onNodeAddRequest: ((WorkflowNodeType, GraphPoint) -> Void)?

    private override init() {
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
        guard !didLoadPage else { return }
        didLoadPage = true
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

    func sendGraph(_ graph: WorkflowGraph, readonly: Bool = false) {
        send("load.graph", graph.canvasPayload(readonly: readonly))
    }

    /// 让画布把某节点居中（运行视图「跟随运行」）
    func focusNode(_ id: String) {
        send("focus.node", ["nodeId": id])
    }

    /// 由 Swift 主导新增节点（保证 Swift 先有该节点，检查器即时出现）
    func nodeAdd(_ node: GraphNode) {
        sendObject("node.add", [
            "id": node.id,
            "type": node.type.rawValue,
            "title": node.title.isEmpty ? node.type.displayName : node.title,
            "position": ["x": node.position.x, "y": node.position.y]
        ])
    }

    /// 触发画布自动布局
    func autoLayout() {
        webView.evaluateJavaScript("window.__verba_autolayout && window.__verba_autolayout();", completionHandler: nil)
    }

    /// 设置某节点校验徽标（level 为空则清除）
    func nodeBadge(_ id: String, level: String, message: String) {
        sendObject("node.badge", ["nodeId": id, "level": level, "message": message])
    }

    /// 显式设置只读（运行视图用；与 load.graph 解耦，确保历史运行也不可编辑）
    func setReadonly(_ readonly: Bool) {
        sendObject("set.readonly", ["readonly": readonly])
    }

    /// 清空画布（无图可显示时用，避免残留上一次的图）
    func clearCanvas() {
        sendObject("clear", [:])
    }

    func sendStrings(_ map: [String: String]) {
        send("load.strings", map)
    }

    /// 画布文案（节点名 / 添加节点 / 是·否 / 输入）随语言
    static func strings() -> [String: String] {
        var m: [String: String] = ["palette.add": L("添加节点"), "palette.autolayout": L("自动布局"), "branch.yes": L("是"), "branch.no": L("否"), "inputs.prefix": L("输入"), "node.subflow": L("子流程"), "edge.delete": L("删除连线")]
        for t in WorkflowNodeType.allCases { m["node.\(t.rawValue)"] = t.displayName }
        return m
    }

    func sendStatus(_ nodeID: String, _ status: GraphRunStatus) {
        send("run.status", ["nodeId": nodeID, "status": status.rawValue])
    }

    /// 直接上报原始状态字符串（用于回放历史记录里保存的状态）
    func sendStatusRaw(_ nodeID: String, _ raw: String) {
        send("run.status", ["nodeId": nodeID, "status": raw])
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

    /// 更新某节点在画布上的标题/类型（检查器改名时用）
    func nodeUpdate(_ id: String, title: String?, type: WorkflowNodeType?) {
        var payload: [String: Any] = ["nodeId": id]
        if let title { payload["title"] = title }
        if let type { payload["type"] = type.rawValue }
        sendObject("node.update", payload)
    }

    private func send(_ type: String, _ payload: Encodable) {
        let payloadObject = (try? JSONEncoder().encode(payload))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [:]
        sendObject(type, payloadObject as? [String: Any] ?? [:])
    }

    private func sendObject(_ type: String, _ payload: [String: Any]) {
        let body: [String: Any] = ["type": type, "payload": payload]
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
            case "node.enter":
                if let id = payload["nodeId"] as? String { self.onNodeEnter?(id) }
            case "node.move":
                if let id = payload["nodeId"] as? String, let t = payload["target"] as? String { self.onNodeMove?(id, t) }
            case "node.addRequest":
                if let raw = payload["type"] as? String, let type = WorkflowNodeType(rawValue: raw),
                   let pos = payload["position"] as? [String: Any],
                   let x = (pos["x"] as? NSNumber)?.doubleValue,
                   let y = (pos["y"] as? NSNumber)?.doubleValue {
                    self.onNodeAddRequest?(type, GraphPoint(x: x, y: y))
                }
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

