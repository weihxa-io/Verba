import SwiftUI

/// 工作流分区 · 第三栏：图编辑器 / 运行器
/// 顶栏（名称+标签+保存/运行/停止+设置）+ 画布 + 右检查器 + 底部输出。
struct WorkflowGraphDetail: View {
    let graphID: String?

    @ObservedObject private var store = GraphStore.shared
    @State private var graph: WorkflowGraph?
    @State private var selectedNodeID: String?
    @ObservedObject private var controller = WorkflowCanvasController.shared
    @Environment(\.openWindow) private var openWindow

    private var runner: GraphRunner { GraphRunCenter.shared.runner(for: graphID ?? "_") }

    @State private var showInputs = false
    @State private var showSettings = false
    @State private var runInputs: [String: String] = [:]

    @ObservedObject private var models = ModelsStore.shared
    @ObservedObject private var appLanguage = AppLanguage.shared

    var body: some View {
        content
            .overlay { if graph == nil { placeholder } }
            .task(id: graphID) { loadGraph() }
            .onChange(of: controller.isReady) { ready in
                if ready {
                    if let g = graph { controller.sendGraph(g) }
                    controller.sendStrings(canvasStrings())
                }
            }
            .onChange(of: appLanguage.resolvedCode) { _ in
                controller.sendStrings(canvasStrings())
            }
    }

    private func canvasStrings() -> [String: String] {
        var m: [String: String] = ["palette.add": L("添加节点"), "branch.yes": L("是"), "branch.no": L("否"), "inputs.prefix": L("输入")]
        for t in WorkflowNodeType.allCases { m["node.\(t.rawValue)"] = t.displayName }
        return m
    }

    // MARK: 内容

    private var content: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                WorkflowCanvasView(controller: controller)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if selectedNodeID != nil, nodeBinding(selectedNodeID!) != nil {
                    Divider()
                    WorkflowNodeInspector(
                        node: nodeBinding(selectedNodeID!)!,
                        inputs: inputsBinding,
                        onChanged: { node in
                            controller.nodeUpdate(node.id, title: node.title, type: node.type)
                        }
                    )
                    .frame(width: 320)
                }
            }
            RunOutputBar(runner: runner)
        }
        .background(AppTheme.Colors.messageBackground)
        .sheet(isPresented: $showInputs) { inputsSheet }
        .sheet(isPresented: $showSettings) { settingsSheet }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if let graph {
                Text(graph.name).font(.headline)
                tagPill(graph)
            }
            Spacer(minLength: 8)
            Button { save() } label: { Label(L("保存"), systemImage: "square.and.arrow.down") }
            RunStopControl(runner: runner, controller: controller, onRun: { prepareRun() })
            Button { if let id = graphID { openWindow(id: "workflow-history", value: id) } } label: {
                Image(systemName: "clock.arrow.circlepath")
            }.buttonStyle(.borderless).help(L("运行历史"))
            Button { showSettings = true } label: { Image(systemName: "gearshape") }
                .buttonStyle(.borderless).help(L("设置"))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func tagPill(_ g: WorkflowGraph) -> some View {
        Text(g.isBuiltinGraph ? L("内置") : L("我的工作流"))
            .font(AppTheme.Typography.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(AppTheme.Colors.codeBackground).clipShape(Capsule())
    }

    private var placeholder: some View {
        VStack(spacing: 8) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 28)).foregroundStyle(AppTheme.Colors.secondaryText)
            Text(L("选择或新建一个工作流")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 数据

    private func loadGraph() {
        selectedNodeID = nil
        let g = graphID.flatMap { store.graph(for: $0) }
        graph = g
        runInputs = [:]
        if let g {
            for input in g.inputs where runInputs[input.key] == nil { runInputs[input.key] = input.defaultValue }
        }
        controller.onGraphChanged = { payload in
            guard var cur = self.graph else { return }
            cur.applyCanvas(payload)
            self.graph = cur
        }
        controller.onNodeSelected = { id in
            self.selectedNodeID = id
        }
        // 直接推送选中的图（避免读取 @State 旧值导致"滞后一条"）
        if controller.isReady, let g { controller.sendGraph(g) }
    }

    private func nodeBinding(_ id: String) -> Binding<GraphNode>? {
        guard let g = graph, let idx = g.nodes.firstIndex(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.graph?.nodes[idx] ?? g.nodes[idx] },
            set: { self.graph?.nodes[idx] = $0 }
        )
    }

    private var inputsBinding: Binding<[WorkflowInput]> {
        Binding(get: { self.graph?.inputs ?? [] }, set: { self.graph?.inputs = $0 })
    }

    // MARK: 保存

    private func save() {
        guard let g = graph else { return }
        if g.isBuiltinGraph {
            var copy = g
            copy.id = UUID().uuidString
            copy.name = g.name + L("（副本）")
            store.add(copy)
            graph = copy
        } else {
            store.update(g)
        }
    }

    // MARK: 运行

    private func prepareRun() {
        guard let g = graph else { return }
        if g.inputs.isEmpty {
            startRun()
        } else {
            showInputs = true
        }
    }

    private func startRun() {
        guard let g = graph else { return }
        controller.sendRunReset()
        runner.start(g, inputs: runInputs) { id, status in
            controller.sendStatus(id, status)
        }
    }

    private var inputsSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("运行输入")).font(.headline)
            if let g = graph {
                ForEach(g.inputs) { input in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(input.label.isEmpty ? input.key : input.label)
                            .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                        if input.type == .longText {
                            TextEditor(text: binding(input.key))
                                .font(AppTheme.Typography.body).frame(height: 80)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator))
                        } else {
                            TextField("", text: binding(input.key)).textFieldStyle(.roundedBorder)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button(L("取消")) { showInputs = false }
                Button(L("运行")) { showInputs = false; startRun() }.buttonStyle(.borderedProminent).disabled(!canRun)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private var canRun: Bool {
        guard let g = graph else { return false }
        return g.inputs.allSatisfy { !$0.required || !(runInputs[$0.key] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    }

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { runInputs[key] ?? "" }, set: { runInputs[key] = $0 })
    }

    // MARK: 设置

    private var settingsSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("工作流设置")).font(.headline)
            if graph != nil {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("名称")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    TextField("", text: Binding(get: { graph?.name ?? "" }, set: { graph?.name = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("描述")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    TextField("", text: Binding(get: { graph?.description ?? "" }, set: { graph?.description = $0 }))
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("默认模型")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    Picker("", selection: Binding(get: { graph?.modelConfigID }, set: { graph?.modelConfigID = $0 })) {
                        Text(L("自动（第一个对话模型）")).tag(UUID?.none)
                        ForEach(models.models.filter { $0.kind == .chat }) { m in
                            Text(m.displayName).tag(UUID?.some(m.id))
                        }
                    }.labelsHidden()
                }
            }
            HStack {
                Spacer()
                Button(L("完成")) { showSettings = false }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}


/// 运行 / 停止按钮：观察 runner，随运行状态即时刷新；并承载人工确认弹窗。
private struct RunStopControl: View {
    @ObservedObject var runner: GraphRunner
    let controller: WorkflowCanvasController
    let onRun: () -> Void

    var body: some View {
        Group {
            if runner.isRunning {
                Button { runner.cancel() } label: { Label(L("停止"), systemImage: "stop.fill") }
                    .buttonStyle(.bordered).tint(AppTheme.Colors.danger)
            } else {
                Button { onRun() } label: { Label(L("运行"), systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
            }
        }
        .onChange(of: runner.isRunning) { running in
            if !running { controller.sendRunDone(ok: runner.errorMessage == nil) }
        }
        .confirmationDialog(runner.pendingApproval ?? "", isPresented: approvalBinding, titleVisibility: .visible) {
            Button(L("继续")) { runner.respondApproval(true) }
            Button(L("取消"), role: .cancel) { runner.respondApproval(false) }
        }
    }

    private var approvalBinding: Binding<Bool> {
        Binding(get: { runner.pendingApproval != nil }, set: { _ in })
    }
}

/// 底部运行输出：观察 runner 自动刷新；无内容时不占位。
private struct RunOutputBar: View {
    @ObservedObject var runner: GraphRunner

    var body: some View {
        if runner.isRunning || runner.errorMessage != nil || !runner.finalOutput.isEmpty {
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if runner.isRunning {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(L("运行中…")).font(AppTheme.Typography.small)
                        }
                    }
                    if let err = runner.errorMessage {
                        Text(err).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.danger)
                    }
                    if !runner.finalOutput.isEmpty {
                        Text(runner.finalOutput).font(AppTheme.Typography.small).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
            }
            .frame(height: 150)
            .background(AppTheme.Colors.codeBackground)
        }
    }
}
