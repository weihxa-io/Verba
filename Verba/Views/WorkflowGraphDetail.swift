import SwiftUI

/// 工作流分区 · 第三栏：图编辑器 / 运行器
/// 顶栏（名称+标签+保存/运行/停止+设置）+ 画布 + 右检查器 + 底部输出。
struct WorkflowGraphDetail: View {
    let graphID: String?

    @ObservedObject private var store = GraphStore.shared
    @State private var graph: WorkflowGraph?
    @State private var selectedNodeID: String?
    @StateObject private var controller = WorkflowCanvasController()
    @State private var runnerTick = 0
    @Environment(\.openWindow) private var openWindow

    private var runner: GraphRunner { GraphRunCenter.shared.runner(for: graphID ?? "_") }

    @State private var didLoad = false
    @State private var showInputs = false
    @State private var showSettings = false
    @State private var runInputs: [String: String] = [:]

    @ObservedObject private var models = ModelsStore.shared
    @ObservedObject private var appLanguage = AppLanguage.shared

    var body: some View {
        Group {
            if graph != nil {
                content
            } else {
                placeholder
            }
        }
        .onAppear(perform: loadGraph)
        .onChange(of: graphID) { _ in loadGraph() }
        .onChange(of: controller.isReady) { ready in
            if ready, !didLoad { didLoad = true; pushGraph() }
            if ready { controller.sendStrings(canvasStrings()) }
        }
        .onChange(of: appLanguage.resolvedCode) { _ in
            controller.sendStrings(canvasStrings())
        }
        .onChange(of: runner.isRunning) { running in
            if !running { controller.sendRunDone(ok: runner.errorMessage == nil) }
        }
        .onReceive(runner.objectWillChange) { _ in runnerTick &+= 1 }
    }

    private func canvasStrings() -> [String: String] {
        var m: [String: String] = ["palette.add": L("添加节点"), "branch.yes": L("是"), "branch.no": L("否")]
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
                        onChanged: { node in
                            controller.nodeUpdate(node.id, title: node.title, type: node.type)
                            markDirty()
                        }
                    )
                    .frame(width: 320)
                }
            }
            if !runner.finalOutput.isEmpty || runner.errorMessage != nil || runner.isRunning {
                Divider()
                outputBar
            }
        }
        .background(AppTheme.Colors.messageBackground)
        .sheet(isPresented: $showInputs) { inputsSheet }
        .sheet(isPresented: $showSettings) { settingsSheet }
        .confirmationDialog(runner.pendingApproval ?? "", isPresented: approvalBinding, titleVisibility: .visible) {
            Button(L("继续")) { runner.respondApproval(true) }
            Button(L("取消"), role: .cancel) { runner.respondApproval(false) }
        }
    }

    private var approvalBinding: Binding<Bool> {
        Binding(get: { runner.pendingApproval != nil }, set: { _ in })
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if let graph {
                Text(graph.name).font(.headline)
                tagPill(graph)
            }
            Spacer(minLength: 8)
            Button { save() } label: { Label(L("保存"), systemImage: "square.and.arrow.down") }
            if runner.isRunning {
                Button { runner.cancel() } label: { Label(L("停止"), systemImage: "stop.fill") }
                    .buttonStyle(.bordered).tint(AppTheme.Colors.danger)
            } else {
                Button { prepareRun() } label: { Label(L("运行"), systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
            }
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

    private var outputBar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                if runner.isRunning {
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text(L("运行中…")).font(AppTheme.Typography.small) }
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
        didLoad = false
        selectedNodeID = nil
        graph = graphID.flatMap { store.graph(for: $0) }
        runInputs = [:]
        if let g = graph {
            for input in g.inputs where runInputs[input.key] == nil { runInputs[input.key] = input.defaultValue }
        }
        controller.onGraphChanged = { payload in
            guard var g = self.graph else { return }
            g.applyCanvas(payload)
            self.graph = g
            self.markDirty()
        }
        controller.onNodeSelected = { id in
            self.selectedNodeID = id
        }
        if controller.isReady { didLoad = true; pushGraph() }
    }

    private func pushGraph() {
        if let g = graph { controller.sendGraph(g) }
    }

    private func markDirty() {}

    private func nodeBinding(_ id: String) -> Binding<GraphNode>? {
        guard let g = graph, let idx = g.nodes.firstIndex(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.graph?.nodes[idx] ?? g.nodes[idx] },
            set: { self.graph?.nodes[idx] = $0 }
        )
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
                Divider()
                inputsEditor
            }
            HStack {
                Spacer()
                Button(L("完成")) { showSettings = false }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    private var inputsEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("输入参数")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Button { graph?.inputs.append(WorkflowInput()) } label: { Label(L("添加参数"), systemImage: "plus") }
                    .buttonStyle(.borderless)
            }
            if let inputs = graph?.inputs {
                ForEach(inputs.indices, id: \.self) { i in
                    HStack(spacing: 6) {
                        TextField(L("键"), text: Binding(get: { graph!.inputs[i].key }, set: { graph?.inputs[i].key = $0 }))
                            .textFieldStyle(.roundedBorder).frame(width: 110)
                        TextField(L("标签"), text: Binding(get: { graph!.inputs[i].label }, set: { graph?.inputs[i].label = $0 }))
                            .textFieldStyle(.roundedBorder).frame(width: 130)
                        Picker("", selection: Binding(get: { graph!.inputs[i].type }, set: { graph?.inputs[i].type = $0 })) {
                            ForEach(WorkflowInputType.allCases) { Text($0.displayName).tag($0) }
                        }.labelsHidden().frame(width: 110)
                        Toggle(L("必填"), isOn: Binding(get: { graph!.inputs[i].required }, set: { graph?.inputs[i].required = $0 }))
                        Button(role: .destructive) { graph?.inputs.remove(at: i) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
    }
}
