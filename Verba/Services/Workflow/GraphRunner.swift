import Foundation

/// 图执行状态
enum GraphRunStatus: String {
    case pending, running, done, failed, skipped
}

/// 图式工作流运行器（P0：拓扑调度 + 并行；节点集 start/llm/agent/tool/transform/ifElse/end）。
@MainActor
final class GraphRunner: ObservableObject {
    @Published private(set) var nodeStatus: [String: GraphRunStatus] = [:]
    /// 子流程体节点状态（body 节点 id → 状态），供运行视图下钻/嵌套显示
    @Published private(set) var subStatus: [String: GraphRunStatus] = [:]
    @Published private(set) var isRunning = false
    @Published var finalOutput = ""
    @Published var errorMessage: String?

    let runID = UUID()
    /// 产物归集的运行 id（默认 = runID；子流程体沿用父运行的 id，使产物并入父运行）
    var artifactRunID: UUID?
    /// 每次节点状态切换的即时回调（画布着色用；比读取字典 diff 更可靠）
    var onNodeStatus: ((String, GraphRunStatus) -> Void)?
    private var task: Task<Void, Never>?
    private var branchDecision: [String: String] = [:]
    private(set) var wasCancelled = false
    private(set) var nodeOutputs: [String: String] = [:]

    /// 启动执行。onStatus 在节点状态变化时回调（供画布着色）。
    func start(_ graph: WorkflowGraph, inputs: [String: String],
               onStatus: @escaping (String, GraphRunStatus) -> Void) {
        guard !isRunning else { return }
        errorMessage = nil
        finalOutput = ""
        wasCancelled = false
        nodeOutputs = [:]
        subStatus = [:]
        nodeStatus = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, GraphRunStatus.pending) })
        isRunning = true
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.execute(graph, inputs: inputs, onStatus: onStatus)
            } catch is CancellationError {
                // 取消：保留已生成
            } catch {
                self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            self.isRunning = false
            self.task = nil
            self.finish(graph: graph, inputs: inputs)
        }
    }

    private func finish(graph: WorkflowGraph, inputs: [String: String]) {
        var steps: [WorkflowRunRecord.StepRecord] = graph.nodes.map { n in
            WorkflowRunRecord.StepRecord(
                title: n.title.isEmpty ? n.type.displayName : n.title,
                status: nodeStatus[n.id]?.rawValue ?? "pending",
                output: nodeOutputs[n.id], depth: 0, kind: n.type.rawValue)
        }
        // 迭代子流程体：嵌套步骤（parent = 迭代节点 id）
        for n in graph.nodes {
            guard let sub = graph.subgraphs[n.id], !sub.nodes.isEmpty else { continue }
            for b in sub.nodes {
                steps.append(WorkflowRunRecord.StepRecord(
                    title: b.title.isEmpty ? b.type.displayName : b.title,
                    status: subStatus[b.id]?.rawValue ?? "pending",
                    output: nil, depth: 1, kind: b.type.rawValue, parent: n.id))
            }
        }
        let status = wasCancelled ? "cancelled" : (errorMessage == nil ? "done" : "error")
        WorkflowRunStore.shared.recordGraph(id: runID, graphID: graph.id, name: graph.name, inputs: inputs,
                                            steps: steps, finalOutput: finalOutput, status: status,
                                            artifacts: ArtifactStore.shared.artifacts(for: runID),
                                            graph: graph)
        if wasCancelled { ArtifactStore.shared.discard(runID) }
        if !wasCancelled {
            NotificationService.shared.notifyWorkflowFinished(name: graph.name, runID: runID,
                                                             failed: errorMessage != nil, preview: finalOutput)
        }
    }

    /// 内联运行（供 run_workflow 工具 / 触发等）：直接执行并返回最终输出，不写历史、不发通知。
    func runInline(_ graph: WorkflowGraph, inputs: [String: String]) async -> String {
        errorMessage = nil; finalOutput = ""; wasCancelled = false; nodeOutputs = [:]
        subStatus = [:]
        nodeStatus = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, GraphRunStatus.pending) })
        isRunning = true
        do { try await execute(graph, inputs: inputs, onStatus: { _, _ in }) }
        catch is CancellationError {}
        catch { errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        isRunning = false
        return finalOutput
    }

    func cancel() {
        wasCancelled = true
        task?.cancel()
        task = nil
        isRunning = false
        if let c = approvalContinuation { approvalContinuation = nil; c.resume(returning: false) }
        pendingApproval = nil
    }

    // MARK: - 调度

    private func setStatus(_ id: String, _ status: GraphRunStatus,
                           _ onStatus: @escaping (String, GraphRunStatus) -> Void) {
        nodeStatus[id] = status
        onStatus(id, status)
        onNodeStatus?(id, status)
    }

    /// 子流程体节点状态：写入 subStatus 并即时转发（供画布下钻实时着色）
    private func forwardSubStatus(_ id: String, _ status: GraphRunStatus) {
        subStatus[id] = status
        onNodeStatus?(id, status)
    }

    private func recordNodeOutput(_ id: String, _ out: String) {
        nodeOutputs[id] = out
    }

    private func execute(_ graph: WorkflowGraph, inputs: [String: String],
                         onStatus: @escaping (String, GraphRunStatus) -> Void,
                         seedVars: [String: String] = [:]) async throws {
        guard !graph.nodes.isEmpty else { throw WorkflowError.noSteps }
        if graph.hasCycle { throw WorkflowError.graphCycle }

        let incoming: [String: [GraphEdge]] = Dictionary(grouping: graph.edges, by: { $0.target })
        var done = Set<String>()
        var values: [String: String] = [:]   // nodeId → 输出
        var vars: [String: String] = seedVars // 变量池（种子 + input + outputVar）

        // 输入：以 {key: value} 注入，并支持 {{input.key}} 与 {{key}}
        for (k, v) in inputs { vars[k] = v; vars["input.\(k)"] = v }
        if let first = graph.inputs.first { vars["input"] = inputs[first.key] ?? inputs["input"] ?? "" }

        // 运行期固化时间上下文（run 内不变）：供 {{date}} 等模板变量使用
        let runStart = Date()
        vars["date"] = Self.timeText("yyyy-MM-dd", from: runStart)
        vars["weekday"] = Self.timeText("EEEE", from: runStart)
        vars["time"] = Self.timeText("HH:mm", from: runStart)
        vars["datetime"] = Self.timeText("yyyy-MM-dd EEEE HH:mm", from: runStart)
        vars["now"] = Self.timeText("yyyy-MM-dd EEEE HH:mm:ss", from: runStart)

        var remaining = graph.nodes.count
        var guardCounter = 0
        var deadEdges = Set<String>()
        branchDecision = [:]

        while done.count < graph.nodes.count {
            try Task.checkCancellation()
            guardCounter += 1
            if guardCounter > graph.nodes.count * 8 { throw WorkflowError.graphStuck }

            var toRun: [GraphNode] = []
            var newlyDone: [String] = []
            for node in graph.nodes where !done.contains(node.id) {
                let inc = incoming[node.id] ?? []
                let alive = inc.filter { !deadEdges.contains($0.id) }
                if inc.isEmpty {
                    toRun.append(node)
                } else if alive.isEmpty {
                    setStatus(node.id, .skipped, onStatus)     // 入边全被剪除（未走的分支）
                    newlyDone.append(node.id)
                } else if alive.allSatisfy({ done.contains($0.source) }) {
                    if alive.contains(where: { nodeStatus[$0.source] == .failed }) {
                        setStatus(node.id, .skipped, onStatus)
                        newlyDone.append(node.id)
                    } else {
                        toRun.append(node)
                    }
                }
            }
            for id in newlyDone { done.insert(id); remaining -= 1 }
            if toRun.isEmpty { if newlyDone.isEmpty { break }; continue }

            // 并行执行就绪节点
            let varsForWave = vars
            let valuesForWave = values
            try await withThrowingTaskGroup(of: (String, Result<String, Error>).self) { group in
                for node in toRun {
                    setStatus(node.id, .running, onStatus)
                    let preds = (incoming[node.id] ?? []).compactMap { valuesForWave[$0.source] }
                    group.addTask { [weak self] in
                        guard let self else { return (node.id, .success("")) }
                        do {
                            let out = try await self.runNode(node, graph: graph, vars: varsForWave,
                                                             inputs: inputs, predecessors: preds)
                            return (node.id, .success(out))
                        } catch {
                            return (node.id, .failure(error))
                        }
                    }
                }
                for try await (id, result) in group {
                    done.insert(id)
                    remaining -= 1
                    switch result {
                    case .success(let out):
                        values[id] = out
                        if let n = graph.node(id) {
                            if n.type == .ifElse {
                                let taken = branchDecision[id] ?? "true"
                                self.recordNodeOutput(id, taken == "true" ? L("是") : L("否"))
                                for e in graph.edges where e.source == id {
                                    if let b = e.branch, !b.isEmpty, b != taken { deadEdges.insert(e.id) }
                                }
                            } else {
                                self.recordNodeOutput(id, out)
                            }
                            if !n.outputVar.isEmpty { vars[n.outputVar] = out }
                        }
                        vars["__prev"] = out
                        setStatus(id, .done, onStatus)
                        finalOutput = out.isEmpty ? finalOutput : out
                    case .failure(let error):
                        setStatus(id, .failed, onStatus)
                        throw error
                    }
                }
            }
        }
    }

    // MARK: - 单节点执行

    private func runNode(_ node: GraphNode, graph: WorkflowGraph, vars: [String: String],
                         inputs: [String: String],
                         predecessors: [String]) async throws -> String {
        // 逐项执行：优先跑「子流程体」（多步）；否则退回对本节点动作逐项执行
        if node.iterates, !node.config.itemsExpression.isEmpty,
           [WorkflowNodeType.llm, .agent, .tool, .knowledge, .transform].contains(node.type) {
            // 拆分：**有换行只按换行**（提示词可能含英文逗号，按逗号会拆错页）；无换行才按逗号
            let rendered = render(node.config.itemsExpression, vars: vars)
            let items: [String]
            if rendered.contains("\n") {
                items = rendered.split(whereSeparator: { $0 == "\n" })
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            } else {
                items = rendered.split(whereSeparator: { $0 == "," })
                    .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            let itemVar = node.config.itemVar.isEmpty ? "item" : node.config.itemVar
            let limit = BuiltinToolRegistry.parallelLimit

            func runItem(_ index: Int, _ item: String) async throws -> String {
                try Task.checkCancellation()
                let t0 = Date()
                VerbaLog.tools.notice("迭代 #\(index + 1, privacy: .public)/\(items.count, privacy: .public) 开始")
                defer {
                    VerbaLog.tools.notice("迭代 #\(index + 1, privacy: .public)/\(items.count, privacy: .public) 完成 耗时=\(String(format: "%.2f", Date().timeIntervalSince(t0)), privacy: .public)s")
                }
                var v = vars
                v[itemVar] = item
                v["index"] = String(index + 1)
                if let sub = graph.subgraphs[node.id], !sub.nodes.isEmpty {
                    let bodyGraph = WorkflowGraph(id: graph.id, name: graph.name, inputs: graph.inputs,
                                                  modelConfigID: graph.modelConfigID, workspacePath: graph.workspacePath,
                                                  nodes: sub.nodes, edges: sub.edges, subgraphs: graph.subgraphs)
                    let runner = GraphRunner()
                    runner.artifactRunID = self.artifactRunID ?? self.runID
                    runner.onNodeStatus = { [weak self] id, st in self?.forwardSubStatus(id, st) }
                    try await runner.execute(bodyGraph, inputs: inputs, onStatus: { _, _ in }, seedVars: v)
                    return runner.finalOutput
                } else {
                    return try await self.coreAction(node, graph: graph, vars: v, inputs: inputs, predecessors: predecessors)
                }
            }

            var outs = [String](repeating: "", count: items.count)
            let batchStart = Date()
            if node.config.parallelIteration, items.count > 1, limit > 1 {
                // 并发迭代（分块限流，保持结果顺序）
                VerbaLog.tools.notice("迭代 并发开始 项数=\(items.count, privacy: .public) 并发上限=\(limit, privacy: .public)")
                for start in stride(from: 0, to: items.count, by: limit) {
                    let chunk = Array(start..<min(start + limit, items.count))
                    try await withThrowingTaskGroup(of: (Int, String).self) { group in
                        for i in chunk {
                            let item = items[i]
                            group.addTask { (i, try await runItem(i, item)) }
                        }
                        for try await (i, s) in group { outs[i] = s }
                    }
                }
            } else {
                for (i, item) in items.enumerated() { outs[i] = try await runItem(i, item) }
            }
            VerbaLog.tools.notice("迭代 批量完成 项数=\(items.count, privacy: .public) 总耗时=\(String(format: "%.2f", Date().timeIntervalSince(batchStart)), privacy: .public)s")
            // 拼接：每项加序号前缀（顺序=列表顺序，供下游显式对应页序）
            return outs.enumerated()
                .map { "\u{3010}第\($0.offset + 1)项\u{3011}\($0.element)" }
                .joined(separator: "\n\n")
        }
        return try await coreAction(node, graph: graph, vars: vars, inputs: inputs, predecessors: predecessors)
    }

    private func coreAction(_ node: GraphNode, graph: WorkflowGraph, vars: [String: String],
                            inputs: [String: String], predecessors: [String]) async throws -> String {
        switch node.type {
        case .start, .end:
            return ""
        case .transform:
            let tpl = node.config.template.isEmpty ? node.config.prompt : node.config.template
            return render(tpl, vars: vars)
        case .aggregator:
            return predecessors.filter { !$0.isEmpty }.joined(separator: "\n\n")
        case .tool:
            return try await runTool(node, vars: vars)
        case .knowledge:
            let query = render(node.config.prompt.isEmpty ? (vars["__prev"] ?? firstInput(inputs)) : node.config.prompt, vars: vars)
            return await runBuiltin("search_knowledge", args: ["query": query])
        case .approval:
            let msg = node.config.message.isEmpty ? L("继续执行？") : render(node.config.message, vars: vars)
            let ok = await requestApproval(msg)
            if !ok { throw CancellationError() }
            return ""
        case .llm:
            let (baseURL, key, model, config, provider) = try resolveModel(node, graph: graph)
            let raw = node.config.prompt.isEmpty ? (vars["__prev"] ?? firstInput(inputs)) : node.config.prompt
            // 首条 user 消息末尾附加时间标记（节点开始时刻固化；单发请求无缓存顾虑）
            let prompt = render(raw, vars: vars) + "\n\n" + Self.timeMarker()
            let messages: [Message] = [Message(role: .user, content: prompt.isEmpty ? firstInput(inputs) : prompt)]
            return try await streamComplete(baseURL: baseURL, key: key, model: model, messages: messages, tools: nil,
                                            nodeID: node.id, config: config, provider: provider)
        case .agent:
            let (baseURL, key, model, config, provider) = try resolveModel(node, graph: graph)
            let raw = node.config.prompt.isEmpty ? (vars["__prev"] ?? firstInput(inputs)) : node.config.prompt
            // 首条 user 消息末尾附加时间标记（**节点开始时刻固化**；多轮循环内字节不变 → 轮间前缀命中不受影响）
            let prompt = render(raw, vars: vars) + "\n\n" + Self.timeMarker()
            return try await runAgent(node, graph: graph, baseURL: baseURL, key: key, model: model,
                                      config: config, provider: provider,
                                      prompt: prompt.isEmpty ? firstInput(inputs) : prompt)
        case .ifElse:
            branchDecision[node.id] = evalCondition(node.config.condition, vars: vars) ? "true" : "false"
            return ""
        }
    }

    /// 条件求值：支持 且/或 组合（`and`/`and`中文“且”、“or”/“或”），原子为 contains / == / != / 真值
    private func evalCondition(_ condition: String, vars: [String: String]) -> Bool {
        let rendered = render(condition, vars: vars)
        let orParts = Self.splitTop(rendered, [" or ", "或"])
        if orParts.count > 1 { return orParts.contains { evalAnd($0) } }
        return evalAnd(rendered)
    }

    private func evalAnd(_ text: String) -> Bool {
        let parts = Self.splitTop(text, [" and ", "且"])
        if parts.count > 1 { return parts.allSatisfy { evalAtom($0) } }
        return evalAtom(text)
    }

    private static func splitTop(_ text: String, _ seps: [String]) -> [String] {
        var parts = [text]
        for sep in seps { parts = parts.flatMap { $0.components(separatedBy: sep) } }
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func evalAtom(_ text: String) -> Bool {
        let rendered = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = rendered.range(of: " contains ") {
            let l = String(rendered[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let r = String(rendered[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return l.localizedCaseInsensitiveContains(r)
        }
        if let range = rendered.range(of: "==") {
            let l = String(rendered[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let r = String(rendered[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return l == r
        }
        if let range = rendered.range(of: "!=") {
            let l = String(rendered[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let r = String(rendered[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return l != r
        }
        let low = rendered.lowercased()
        return !(rendered.isEmpty || low == "false" || low == "0" || low == "no" || low == "否")
    }

    private func toolContext() -> ToolContext {
        ToolContext(workspaceRoot: nil, runID: artifactRunID ?? runID,
                    allowWrite: WorkspaceStore.shared.allowWrite, allowShell: WorkspaceStore.shared.allowShell)
    }

    private func runTool(_ node: GraphNode, vars: [String: String]) async throws -> String {
        let name = node.config.toolName
        guard !name.isEmpty else { return "" }
        let args = renderArguments(node.config.toolArguments, vars: vars)
        let call = ToolCall(id: UUID().uuidString, name: name, arguments: args)
        return await ToolInvoker.execute(call, context: toolContext(), report: { _ in }, contextLimit: 8000)
    }

    /// JSON 感知的参数渲染：模板是合法 JSON 时，先解析、对每个字符串值 render（多行/引号作为值），
    /// 再重新序列化（自动正确转义），避免把多行文本直接塞进 JSON 字符串导致解析失败。
    private func renderArguments(_ template: String, vars: [String: String]) -> String {
        guard let data = template.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else {
            return render(template, vars: vars)
        }
        let mapped = Self.mapStrings(obj) { render($0, vars: vars) }
        guard let out = try? JSONSerialization.data(withJSONObject: mapped),
              let s = String(data: out, encoding: .utf8) else {
            return render(template, vars: vars)
        }
        return s
    }

    private static func mapStrings(_ value: Any, _ f: (String) -> String) -> Any {
        if let s = value as? String { return f(s) }
        if let arr = value as? [Any] { return arr.map { mapStrings($0, f) } }
        if let dict = value as? [String: Any] { return dict.mapValues { mapStrings($0, f) } }
        return value
    }

    private func runBuiltin(_ name: String, args: [String: String]) async -> String {
        let json = (try? JSONSerialization.data(withJSONObject: args)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let call = ToolCall(id: UUID().uuidString, name: name, arguments: json)
        return await ToolInvoker.execute(call, context: toolContext(), report: { _ in }, contextLimit: 8000)
    }

    // MARK: 人工确认

    @Published var pendingApproval: String?
    private var approvalContinuation: CheckedContinuation<Bool, Never>?

    func respondApproval(_ ok: Bool) {
        guard let c = approvalContinuation else { return }
        approvalContinuation = nil
        pendingApproval = nil
        c.resume(returning: ok)
    }

    private func requestApproval(_ message: String) async -> Bool {
        await withCheckedContinuation { c in
            approvalContinuation = c
            pendingApproval = message
        }
    }

    private func workspaceURL(_ node: GraphNode, graph: WorkflowGraph?) -> URL? { nil }

    private func runAgent(_ node: GraphNode, graph: WorkflowGraph, baseURL: String, key: String, model: String,
                          config: ModelConfig, provider: Provider, prompt: String) async throws -> String {
        let webSearchOn = UserDefaults.standard.object(forKey: "search.enabled") as? Bool ?? false
        var tools = BuiltinToolRegistry.activeDefinitions(webSearchEnabled: webSearchOn)
        // 节点限定的工具（只收窄，不能授予）
        if let ids = node.toolIDs, !ids.isEmpty {
            let allowed = Set(ids)
            tools = tools.filter { allowed.contains($0.function.name) }
        }
        // 技能：开放技能读取工具（受总开关约束）；节点可用 skillIDs 收窄
        let skillRestrict = node.skillIDs.map(Set.init)
        if SkillStore.shared.isEnabled {
            tools.append(LoadSkillTool().definition)
            tools.append(ReadSkillResourceTool().definition)
            if SkillStore.shared.allowScripts { tools.append(RunSkillScriptTool().definition) }
        }
        let ctx = ToolContext(workspaceRoot: nil, runID: runID,
                              allowWrite: WorkspaceStore.shared.allowWrite, allowShell: WorkspaceStore.shared.allowShell)

        var messages: [Message] = []
        var sysParts: [String] = []
        if let catalog = SkillStore.shared.catalogText(restrictTo: skillRestrict) { sysParts.append(catalog) }
        if !sysParts.isEmpty {
            messages.append(Message(role: .system, content: sysParts.joined(separator: "\n\n")))
        }
        messages.append(Message(role: .user, content: prompt))

        var acc = ""
        for _ in 0..<6 {
            try Task.checkCancellation()
            var content = ""
            var calls: [ToolCall] = []
            var roundP = 0
            var roundC = 0
            var roundHit: Int?
            var hasUsage = false
            for try await event in LLMService.streamChat(baseURL: baseURL, apiKey: key, model: model,
                                                         messages: messages, temperature: 0.7, maxTokens: nil,
                                                         topP: nil, tools: tools.isEmpty ? nil : tools) {
                try Task.checkCancellation()
                switch event {
                case .content(let t): content += t; appendReport(node.id, t)
                case .toolCall(let c): calls.append(c)
                case .usage(let p, let c, _, let hit): roundP = p; roundC = c; roundHit = hit; hasUsage = true
                default: break
                }
            }
            recordLLMUsage(messages: messages, generated: content, config: config, provider: provider,
                           promptTokens: hasUsage ? roundP : nil, completionTokens: hasUsage ? roundC : nil,
                           cacheHitTokens: hasUsage ? roundHit : nil)
            if calls.isEmpty { acc = content; break }
            messages.append(Message(role: .assistant, content: content, toolCalls: calls))
            for c in calls {
                let result = await ToolInvoker.execute(c, context: ctx, report: { _ in }, contextLimit: 8000)
                messages.append(Message(role: .tool, content: result, toolCallID: c.id, name: c.name))
            }
            acc = content.isEmpty ? acc : content
        }
        return acc
    }

    private func appendReport(_ nodeID: String, _ text: String) {
        // P0：直接透传（P1 做节流合并）
        _ = (nodeID, text)
    }

    private func streamComplete(baseURL: String, key: String, model: String, messages: [Message],
                                tools: [ToolDefinition]?, nodeID: String,
                                config: ModelConfig, provider: Provider) async throws -> String {
        var chunks: [String] = []
        var p = 0
        var c = 0
        var hit: Int?
        var hasUsage = false
        for try await event in LLMService.streamChat(baseURL: baseURL, apiKey: key, model: model,
                                                     messages: messages, temperature: 0.7, maxTokens: nil,
                                                     topP: nil, tools: tools) {
            try Task.checkCancellation()
            switch event {
            case .content(let t): chunks.append(t); appendReport(nodeID, t)
            case .usage(let pt, let ct, _, let ch): p = pt; c = ct; hit = ch; hasUsage = true
            default: break
            }
        }
        let generated = chunks.joined()
        recordLLMUsage(messages: messages, generated: generated, config: config, provider: provider,
                       promptTokens: hasUsage ? p : nil, completionTokens: hasUsage ? c : nil,
                       cacheHitTokens: hasUsage ? hit : nil)
        return generated
    }

    /// 记录一次工作流 LLM 轮次用量：服务端返回 usage 记真实值；缺失则用估算值（顺带打印缓存命中）
    private func recordLLMUsage(messages: [Message], generated: String,
                                config: ModelConfig, provider: Provider,
                                promptTokens: Int?, completionTokens: Int?,
                                cacheHitTokens: Int? = nil) {
        if let cacheHitTokens {
            VerbaLog.tools.notice("模型调用 缓存命中=\(cacheHitTokens, privacy: .public) 未命中=\(max(promptTokens ?? 0, 0) - cacheHitTokens, privacy: .public) 模型=\(config.modelID, privacy: .public)")
        }
        if let promptTokens, let completionTokens, promptTokens > 0 || completionTokens > 0 {
            UsageStore.shared.record(providerID: provider.id,
                                     providerName: provider.name,
                                     modelConfigID: config.id,
                                     modelName: config.displayName,
                                     promptTokens: promptTokens,
                                     completionTokens: completionTokens,
                                     estimated: false)
        } else {
            UsageStore.shared.record(providerID: provider.id,
                                     providerName: provider.name,
                                     modelConfigID: config.id,
                                     modelName: config.displayName,
                                     promptTokens: TokenEstimator.estimate(messages),
                                     completionTokens: TokenEstimator.estimate(generated),
                                     estimated: true)
        }
    }

    // MARK: - 模型 / 变量

    /// 按格式生成时间文本（本地化星期；界面语言切换会一次性重建缓存，可接受）
    private static func timeText(_ format: String, from date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = AppLanguage.shared.resolvedLocale
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    /// 节点级时间标记（执行开始时刻固化）
    private static func timeMarker(_ date: Date = Date()) -> String {
        String(format: L("[当前时间：%@]"), timeText("yyyy-MM-dd EEEE HH:mm", from: date))
    }

    private func resolveModel(_ node: GraphNode, graph: WorkflowGraph) throws -> (baseURL: String, key: String, model: String,
                                                                                 config: ModelConfig, provider: Provider) {
        let modelID = node.config.modelConfigID ?? graph.modelConfigID
            ?? ModelsStore.shared.models.first(where: { $0.kind == .chat })?.id
        guard let modelID, let model = ModelsStore.shared.model(for: modelID),
              let provider = ModelsStore.shared.provider(for: model.providerID) else {
            throw WorkflowError.noModel
        }
        let key = ModelsStore.shared.getKey(for: provider) ?? ""
        guard !key.isEmpty else { throw WorkflowError.noKey }
        return (ModelsStore.chatEndpoint(for: provider), key, model.modelID, model, provider)
    }

    private static let varRegex = try? NSRegularExpression(pattern: "\\{\\{\\s*([A-Za-z0-9_.\\-]+)\\s*\\}\\}")

    private func render(_ template: String, vars: [String: String]) -> String {
        guard let regex = Self.varRegex else { return template }
        let ns = template as NSString
        var result = template
        for m in regex.matches(in: template, range: NSRange(location: 0, length: ns.length)).reversed() where m.numberOfRanges > 1 {
            let token = ns.substring(with: m.range(at: 1))
            result = result.replacingOccurrences(of: ns.substring(with: m.range), with: vars[token] ?? "")
        }
        return result
    }

    private func firstInput(_ inputs: [String: String]) -> String {
        inputs["input"] ?? inputs.values.first ?? ""
    }
}
