import SwiftUI
import AppKit

/// 工作流分区 · 第三栏：图编辑器 / 运行器
/// 顶栏（名称+标签+保存/运行/停止+设置）+ 画布 + 右检查器 + 底部输出。
struct WorkflowGraphDetail: View {
    let graphID: String?

    @ObservedObject private var store = GraphStore.shared
    @State private var graph: WorkflowGraph?
    @State private var selectedNodeID: String?
    /// 子流程编辑栈：空=顶层；非空末位=正在编辑其子流程的迭代节点 id
    @State private var scopeStack: [String] = []
    @ObservedObject private var controller = WorkflowCanvasController.shared
    @Environment(\.openWindow) private var openWindow

    @State private var showInputs = false
    @State private var showSettings = false
    @State private var runInputs: [String: String] = [:]

    @ObservedObject private var models = ModelsStore.shared
    @ObservedObject private var appLanguage = AppLanguage.shared
    @ObservedObject private var editCoordinator = WorkflowEditCoordinator.shared
    @ObservedObject private var runController = GraphRunController.shared

    var body: some View {
        content
            .overlay { if graph == nil { placeholder } }
            .task(id: graphID) { loadGraph() }
            .onChange(of: controller.isReady) { ready in
                if ready {
                    pushScope()
                    controller.sendStrings(WorkflowCanvasController.strings())
                }
            }
            .onChange(of: appLanguage.resolvedCode) { _ in
                controller.sendStrings(WorkflowCanvasController.strings())
            }
    }

    // MARK: 内容

    private var content: some View {
        VStack(spacing: 0) {
            topBar
            if !scopeStack.isEmpty { Divider(); breadcrumb }
            Divider()
            HStack(spacing: 0) {
                WorkflowCanvasView(controller: controller)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if selectedNodeID != nil, nodeBinding(selectedNodeID!) != nil {
                    Divider()
                    WorkflowNodeInspector(
                        node: nodeBinding(selectedNodeID!)!,
                        inputs: inputsBinding,
                        availableVariables: availableVariables(for: selectedNodeID!),
                        inputKeys: (graph?.inputs ?? []).map { $0.key },
                        badge: badges()[selectedNodeID!],
                        canEnterSub: canEnterSub(selectedNodeID!),
                        inSub: scopeStack.last == selectedNodeID,
                        onEnterSub: { enterSub(selectedNodeID!) },
                        onExitSub: { exitSub() },
                        moveTargets: (graph?.nodes ?? []).filter { $0.iterates && $0.id != selectedNodeID }
                            .map { (id: $0.id, title: $0.title.isEmpty ? $0.type.displayName : $0.title) },
                        onMoveInto: { moveNodeInto(selectedNodeID!, targetID: $0) },
                        onMoveOut: { moveNodeOut() },
                        onChanged: { node in
                            controller.nodeUpdate(node.id, title: node.title, type: node.type)
                            WorkflowEditCoordinator.shared.setDirty(true)
                            pushBadges()
                        }
                    )
                    .frame(width: 320)
                }
            }
        }
        .background(AppTheme.Colors.messageBackground)
        .sheet(isPresented: $showInputs) { inputsSheet }
        .sheet(isPresented: $showSettings) { settingsSheet }
    }

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            Button { exitToRoot() } label: { Label(graph?.name ?? L("工作流"), systemImage: "chevron.left") }
                .buttonStyle(.borderless)
            ForEach(Array(scopeStack.enumerated()), id: \.offset) { idx, id in
                Text("›").foregroundStyle(AppTheme.Colors.secondaryText)
                Button { exitTo(depth: idx + 1) } label: {
                    Text(scopeTitle(id)).font(AppTheme.Typography.small)
                }
                .buttonStyle(.borderless)
                .disabled(idx == scopeStack.count - 1)
            }
            Spacer()
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(AppTheme.Colors.codeBackground)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if let graph {
                Text(graph.name).font(.headline)
                tagPill(graph)
                if editCoordinator.dirty {
                    Text(L("未保存")).font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.danger)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(AppTheme.Colors.danger.opacity(0.12)).clipShape(Capsule())
                }
            }
            Spacer(minLength: 8)
            Menu {
                ForEach([WorkflowNodeType.llm, .agent, .tool, .knowledge, .transform, .aggregator, .ifElse, .approval]) { t in
                    Button(t.displayName) { addGraphNode(t) }
                }
            } label: {
                Label(L("添加节点"), systemImage: "plus")
            }.menuStyle(.borderlessButton).fixedSize()
            Button { controller.autoLayout() } label: { Label(L("自动布局"), systemImage: "square.grid.3x3") }
            Button { save() } label: { Label(L("保存"), systemImage: "square.and.arrow.down") }
            Button { prepareRun() } label: { Label(L("运行"), systemImage: "play.fill") }
                .buttonStyle(.borderedProminent)
            Button { if let id = graphID { openWindow(id: "workflow-history", value: id) } } label: {
                Image(systemName: "clock.arrow.circlepath")
            }.buttonStyle(.borderless).help(L("运行历史"))
            Button { openWindow(id: "workflow-help") } label: { Image(systemName: "questionmark.circle") }
                .buttonStyle(.borderless).help(L("填写帮助"))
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
        scopeStack = []
        let g = graphID.flatMap { store.graph(for: $0) }
        graph = g
        runInputs = [:]
        if let g {
            for input in g.inputs where runInputs[input.key] == nil { runInputs[input.key] = input.defaultValue }
        }
        controller.onGraphChanged = { payload in
            guard var cur = self.graph else { return }
            if self.scopeStack.isEmpty {
                cur.applyCanvas(payload)
            } else if let s = self.scopeStack.last, var sub = cur.subgraphs[s] {
                sub.applyCanvas(payload)
                cur.subgraphs[s] = sub
            }
            self.graph = cur
            WorkflowEditCoordinator.shared.setDirty(true)
            self.pushBadges()
        }
        controller.onNodeSelected = { id in self.selectedNodeID = id }
        controller.onNodeEnter = { id in self.enterSub(id) }
        controller.onNodeMove = { id, target in self.moveNodeInto(id, targetID: target) }
        controller.onNodeAddRequest = { type, pos in self.addGraphNode(type, at: pos) }
        WorkflowEditCoordinator.shared.configure(save: { self.save() }, discard: { self.loadGraph() })
        WorkflowEditCoordinator.shared.setDirty(false)
        if controller.isReady { pushScope() }
    }

    // MARK: 作用域（子流程）

    private func scopedNodes() -> [GraphNode] {
        if let s = scopeStack.last, let sub = graph?.subgraphs[s] { return sub.nodes }
        return graph?.nodes ?? []
    }
    private func scopedGraph() -> WorkflowGraph? {
        guard let g = graph else { return nil }
        if scopeStack.isEmpty { return g }
        guard let s = scopeStack.last, let sub = g.subgraphs[s] else { return g }
        return WorkflowGraph(id: g.id, name: g.name, inputs: g.inputs, modelConfigID: g.modelConfigID,
                             workspacePath: g.workspacePath, nodes: sub.nodes, edges: sub.edges, subgraphs: g.subgraphs)
    }
    private func pushScope() {
        controller.setReadonly(false)
        controller.sendStrings(WorkflowCanvasController.strings())
        if let sg = scopedGraph() { controller.sendGraph(sg); pushBadges() }
    }
    private func scopeTitle(_ id: String) -> String { graph?.node(id)?.title ?? id }
    private func canEnterSub(_ id: String) -> Bool { graph?.node(id)?.iterates == true }
    private func enterSub(_ id: String) {
        guard let n = graph?.node(id), n.iterates else { return }
        if graph?.subgraphs[id] == nil { graph?.subgraphs[id] = SubGraph() }
        scopeStack.append(id)
        selectedNodeID = nil
        WorkflowEditCoordinator.shared.setDirty(true)
        pushScope()
    }
    private func exitSub() { if !scopeStack.isEmpty { scopeStack.removeLast(); selectedNodeID = nil; pushScope() } }
    private func exitToRoot() { scopeStack.removeAll(); selectedNodeID = nil; pushScope() }
    private func exitTo(depth: Int) {
        while scopeStack.count > depth { scopeStack.removeLast() }
        selectedNodeID = nil; pushScope()
    }

    /// 把顶层节点移入某个迭代节点的子流程
    private func moveNodeInto(_ nodeID: String, targetID: String) {
        guard scopeStack.isEmpty, var g = graph,
              let idx = g.nodes.firstIndex(where: { $0.id == nodeID }),
              g.node(targetID)?.iterates == true else { return }
        var node = g.nodes.remove(at: idx)
        g.edges.removeAll { $0.source == nodeID || $0.target == nodeID }
        var sub = g.subgraphs[targetID] ?? SubGraph()
        node.position = GraphPoint(x: 0, y: (sub.nodes.map { $0.position.y }.max() ?? 0) + 170)
        sub.nodes.append(node)
        g.subgraphs[targetID] = sub
        graph = g
        selectedNodeID = nil
        WorkflowEditCoordinator.shared.setDirty(true)
        pushScope()
    }

    /// 把子流程内的节点移出到顶层
    private func moveNodeOut() {
        guard let scope = scopeStack.last, let nodeID = selectedNodeID,
              var g = graph, var sub = g.subgraphs[scope],
              let idx = sub.nodes.firstIndex(where: { $0.id == nodeID }) else { return }
        var node = sub.nodes.remove(at: idx)
        sub.edges.removeAll { $0.source == nodeID || $0.target == nodeID }
        g.subgraphs[scope] = sub
        node.position = GraphPoint(x: 0, y: (g.nodes.map { $0.position.y }.max() ?? 0) + 170)
        g.nodes.append(node)
        graph = g
        selectedNodeID = nil
        WorkflowEditCoordinator.shared.setDirty(true)
        pushScope()
    }

    private func availableVariables(for nodeID: String) -> [String] {
        guard let g = scopedGraph() else { return [] }
        var vars: [String] = []
        for i in g.inputs where !i.key.isEmpty { vars.append("input.\(i.key)") }
        var seen = Set<String>()
        var stack = g.edges.filter { $0.target == nodeID }.map { $0.source }
        while let s = stack.popLast() {
            if seen.insert(s).inserted {
                stack.append(contentsOf: g.edges.filter { $0.target == s }.map { $0.source })
            }
        }
        for id in seen { if let n = g.node(id), !n.outputVar.isEmpty { vars.append(n.outputVar) } }
        if let n = g.node(nodeID), n.iterates {
            vars.append(n.config.itemVar.isEmpty ? "item" : n.config.itemVar); vars.append("index")
        }
        // 作用域内：迭代体的 item/index 可用
        if let scopeID = scopeStack.last, let iter = graph?.node(scopeID), iter.iterates {
            vars.append(iter.config.itemVar.isEmpty ? "item" : iter.config.itemVar); vars.append("index")
        }
        return vars
    }

    private func badges() -> [String: GraphValidator.Badge] {
        guard let g = graph else { return [:] }
        return GraphValidator.badges(for: g)
    }

    private func pushBadges() {
        guard let sg = scopedGraph() else { return }
        let map = GraphValidator.badges(for: sg)
        for n in sg.nodes {
            let b = map[n.id]
            controller.nodeBadge(n.id, level: b?.level.rawValue ?? "", message: b?.message ?? "")
        }
    }

    private func nodeBinding(_ id: String) -> Binding<GraphNode>? {
        let nodes = scopedNodes()
        guard let idx = nodes.firstIndex(where: { $0.id == id }) else { return nil }
        let fallback = nodes[idx]
        return Binding(
            get: { let cur = self.scopedNodes(); return idx < cur.count ? cur[idx] : fallback },
            set: { self.setScopedNode(idx, $0) }
        )
    }

    private func setScopedNode(_ idx: Int, _ v: GraphNode) {
        if scopeStack.isEmpty {
            if graph != nil, idx < graph!.nodes.count { graph!.nodes[idx] = v }
        } else if let s = scopeStack.last, var sub = graph?.subgraphs[s], idx < sub.nodes.count {
            sub.nodes[idx] = v; graph?.subgraphs[s] = sub
        }
        WorkflowEditCoordinator.shared.setDirty(true)
    }

    private var inputsBinding: Binding<[WorkflowInput]> {
        Binding(get: { self.graph?.inputs ?? [] },
                set: { self.graph?.inputs = $0; WorkflowEditCoordinator.shared.setDirty(true) })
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
            scopeStack = []
        } else {
            store.update(g)
        }
        WorkflowEditCoordinator.shared.setDirty(false)
    }

    private func addGraphNode(_ type: WorkflowNodeType, at position: GraphPoint? = nil) {
        guard graph != nil else { return }
        let pos = position ?? GraphPoint(x: 0, y: (scopedNodes().map { $0.position.y }.max() ?? 0) + 170)
        let node = GraphNode(id: "n-\(UUID().uuidString)", type: type,
                             title: type.displayName, position: pos)
        if scopeStack.isEmpty {
            graph?.nodes.append(node)
        } else if let s = scopeStack.last {
            graph?.subgraphs[s]?.nodes.append(node)
        }
        selectedNodeID = node.id
        WorkflowEditCoordinator.shared.setDirty(true)
        controller.nodeAdd(node)
    }

    // MARK: 运行

    private func prepareRun() {        guard let g = graph else { return }
        if g.inputs.isEmpty {
            startRun()
        } else {
            showInputs = true
        }
    }

    private func startRun() {
        guard let g = graph else { return }
        let id = GraphRunController.shared.start(g, inputs: runInputs)
        // 自动切到运行视图：就地显示进度/节点染色/跟随居中
        AppNavigation.shared.route(toRunID: id)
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
                    TextField("", text: Binding(get: { graph?.name ?? "" }, set: { graph?.name = $0; WorkflowEditCoordinator.shared.setDirty(true) }))
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("描述")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    TextField("", text: Binding(get: { graph?.description ?? "" }, set: { graph?.description = $0; WorkflowEditCoordinator.shared.setDirty(true) }))
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("默认模型")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    Picker("", selection: Binding(get: { graph?.modelConfigID }, set: { graph?.modelConfigID = $0; WorkflowEditCoordinator.shared.setDirty(true) })) {
                        Text(L("自动（第一个对话模型）")).tag(UUID?.none)
                        ForEach(models.models.filter { $0.kind == .chat }) { m in
                            Text(m.displayName).tag(UUID?.some(m.id))
                        }
                    }.labelsHidden()
                }
                Divider()
                triggerEditor
            }
            HStack {
                Spacer()
                Button(L("完成")) { showSettings = false }.buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    // MARK: 触发器

    private var triggerBinding: Binding<WorkflowTrigger> {
        Binding(
            get: { self.graph?.trigger ?? WorkflowTrigger() },
            set: { t in
                self.graph?.trigger = (t.mode == .off ? nil : t)
                WorkflowEditCoordinator.shared.setDirty(true)
            }
        )
    }

    private var triggerEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("触发器（应用运行期自动执行）")).font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            Picker("", selection: triggerBinding.mode) {
                ForEach(WorkflowTriggerMode.allCases) { Text($0.displayName).tag($0) }
            }.labelsHidden()

            switch triggerBinding.wrappedValue.mode {
            case .off:
                EmptyView()
            case .interval:
                HStack(alignment: .center, spacing: 8) {
                    TextField("", value: triggerBinding.intervalMinutes, formatter: NumberFormatter())
                        .textFieldStyle(.roundedBorder).frame(width: 64)
                        .onChange(of: triggerBinding.wrappedValue.intervalMinutes) { v in
                            if v < 1 { triggerBinding.wrappedValue.intervalMinutes = 1 }
                            if v > 1440 { triggerBinding.wrappedValue.intervalMinutes = 1440 }
                        }
                    Text(L("分钟")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                    Text(humanMinutes(triggerBinding.wrappedValue.intervalMinutes))
                        .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                }
            case .daily:
                HStack(spacing: 10) {
                    Picker("", selection: triggerBinding.dailyHour) {
                        ForEach(0...23, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                    }.labelsHidden().frame(width: 76)
                    Text(":").font(.headline)
                    Picker("", selection: triggerBinding.dailyMinute) {
                        ForEach(0...59, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
                    }.labelsHidden().frame(width: 76)
                }
            case .watch:
                HStack(spacing: 6) {
                    TextField(L("监视目录"), text: triggerBinding.watchPath).textFieldStyle(.roundedBorder)
                    Button(L("选择…")) { pickWatch() }
                }
                if !pathInputs.isEmpty {
                    HStack(spacing: 6) {
                        Text(L("把最新文件路径写入")).font(AppTheme.Typography.small)
                        Picker("", selection: triggerBinding.inputKey) {
                            Text(L("关闭")).tag("")
                            ForEach(pathInputs) { i in
                                Text(i.label.isEmpty ? i.key : "\(i.label)（\(i.key)）").tag(i.key)
                            }
                        }.labelsHidden().frame(maxWidth: 220)
                    }
                    Text(L("仅可写入「文件/目录路径」类型的输入，不会覆盖其它输入"))
                        .font(.system(size: 11)).foregroundStyle(AppTheme.Colors.secondaryText)
                }
                HStack(spacing: 6) {
                    Text(L("稳定后触发：等待")).font(AppTheme.Typography.small)
                    TextField("", value: triggerBinding.stableWaitSeconds, formatter: NumberFormatter())
                        .textFieldStyle(.roundedBorder).frame(width: 48)
                        .onChange(of: triggerBinding.wrappedValue.stableWaitSeconds) { v in
                            if v < 0 { triggerBinding.wrappedValue.stableWaitSeconds = 0 }
                            if v > 10 { triggerBinding.wrappedValue.stableWaitSeconds = 10 }
                        }
                    Text(L("秒（0 = 立即；避免读到写一半的文件）")).font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
            }

            if triggerBinding.wrappedValue.mode != .off, !(graph?.inputs ?? []).isEmpty {
                Text(L("本次触发的输入")).font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText).padding(.top, 4)
                ForEach(graph?.inputs ?? []) { input in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(input.label.isEmpty ? input.key : input.label)
                            .font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                        triggerInputField(input)
                    }
                }
            }

            if triggerBinding.wrappedValue.mode != .off {
                Text(L("多个任务的执行时间建议区分开；不要在同一时间并发多个任务，可能会带来性能问题。"))
                    .font(.system(size: 11)).foregroundStyle(AppTheme.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 2)
            }
        }
    }

    private var pathInputs: [WorkflowInput] {
        (graph?.inputs ?? []).filter { $0.type == .filePath || $0.type == .dirPath }
    }

    @ViewBuilder
    private func triggerInputField(_ input: WorkflowInput) -> some View {
        let b = inputValueBinding(input.key)
        switch input.type {
        case .longText:
            TextEditor(text: b).font(AppTheme.Typography.body).frame(height: 64)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator))
        case .filePath, .dirPath:
            HStack(spacing: 6) {
                TextField("", text: b).textFieldStyle(.roundedBorder)
                Button(L("选择…")) { pickInto(b, dir: input.type == .dirPath) }
            }
        case .select:
            Picker("", selection: b) { ForEach(input.options, id: \.self) { Text($0).tag($0) } }.labelsHidden()
        case .text:
            TextField("", text: b).textFieldStyle(.roundedBorder)
        }
    }

    private func inputValueBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { triggerBinding.wrappedValue.inputValues[key] ?? "" },
            set: { v in var t = triggerBinding.wrappedValue; t.inputValues[key] = v; triggerBinding.wrappedValue = t }
        )
    }

    private func humanMinutes(_ m: Int) -> String {
        if m < 60 { return String(format: L("%d 分钟"), m) }
        let h = m / 60, mm = m % 60
        return mm == 0 ? String(format: L("%d 小时"), h) : String(format: L("%d 小时 %d 分钟"), h, mm)
    }

    private func pickInto(_ binding: Binding<String>, dir: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = dir
        panel.canChooseFiles = !dir
        if panel.runModal() == .OK, let url = panel.url { binding.wrappedValue = url.path }
    }

    private func pickWatch() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url {
            var t = triggerBinding.wrappedValue; t.watchPath = url.path; triggerBinding.wrappedValue = t
        }
    }
}


