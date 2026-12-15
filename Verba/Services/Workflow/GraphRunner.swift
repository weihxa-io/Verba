import Foundation

/// 图执行状态
enum GraphRunStatus: String {
    case pending, running, done, failed, skipped
}

/// 图式工作流运行器（P0：拓扑调度 + 并行；节点集 start/llm/agent/tool/transform/ifElse/end）。
@MainActor
final class GraphRunner: ObservableObject {
    @Published private(set) var nodeStatus: [String: GraphRunStatus] = [:]
    @Published private(set) var isRunning = false
    @Published var finalOutput = ""
    @Published var errorMessage: String?

    let runID = UUID()
    private var task: Task<Void, Never>?

    /// 启动执行。onStatus 在节点状态变化时回调（供画布着色）。
    func start(_ graph: WorkflowGraph, inputs: [String: String],
               onStatus: @escaping (String, GraphRunStatus) -> Void) {
        guard !isRunning else { return }
        errorMessage = nil
        finalOutput = ""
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
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        isRunning = false
    }

    // MARK: - 调度

    private func setStatus(_ id: String, _ status: GraphRunStatus,
                           _ onStatus: @escaping (String, GraphRunStatus) -> Void) {
        nodeStatus[id] = status
        onStatus(id, status)
    }

    private func execute(_ graph: WorkflowGraph, inputs: [String: String],
                         onStatus: @escaping (String, GraphRunStatus) -> Void) async throws {
        guard !graph.nodes.isEmpty else { throw WorkflowError.noSteps }
        if graph.hasCycle { throw WorkflowError.graphCycle }

        let incoming: [String: [GraphEdge]] = Dictionary(grouping: graph.edges, by: { $0.target })
        var done = Set<String>()
        var values: [String: String] = [:]   // nodeId → 输出
        var vars: [String: String] = [:]     // 变量池（input + outputVar）

        // 输入：以 {key: value} 注入，并支持 {{input.key}} 与 {{key}}
        for (k, v) in inputs { vars[k] = v; vars["input.\(k)"] = v }
        if let first = graph.inputs.first { vars["input"] = inputs[first.key] ?? inputs["input"] ?? "" }

        var remaining = graph.nodes.count
        var guardCounter = 0
        while done.count < graph.nodes.count {
            try Task.checkCancellation()
            guardCounter += 1
            if guardCounter > graph.nodes.count * 4 { throw WorkflowError.graphStuck }

            // 就绪：所有入边源已完成（或跳过/失败）
            let ready = graph.nodes.filter { node in
                !done.contains(node.id) &&
                (incoming[node.id] ?? []).allSatisfy { done.contains($0.source) }
            }
            if ready.isEmpty { break }

            // 上游有失败/跳过 → 本节点跳过
            var toRun: [GraphNode] = []
            for node in ready {
                let bad = (incoming[node.id] ?? []).contains { e in
                    let s = nodeStatus[e.source]
                    return s == .failed || s == .skipped
                }
                if bad {
                    setStatus(node.id, .skipped, onStatus)
                    done.insert(node.id)
                    remaining -= 1
                } else {
                    toRun.append(node)
                }
            }
            if toRun.isEmpty { continue }

            // 并行执行就绪节点
            let varsForWave = vars
            try await withThrowingTaskGroup(of: (String, Result<String, Error>).self) { group in
                for node in toRun {
                    setStatus(node.id, .running, onStatus)
                    group.addTask { [weak self] in
                        guard let self else { return (node.id, .success("")) }
                        do {
                            let out = try await self.runNode(node, graph: graph, vars: varsForWave, inputs: inputs)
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
                        if let n = graph.node(id), !n.outputVar.isEmpty { vars[n.outputVar] = out }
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
                         inputs: [String: String]) async throws -> String {
        switch node.type {
        case .start, .end:
            return ""
        case .transform:
            let tpl = node.config.template.isEmpty ? node.config.prompt : node.config.template
            return render(tpl, vars: vars)
        case .tool:
            return try await runTool(node, vars: vars)
        case .llm:
            let (baseURL, key, model) = try resolveModel(node, graph: graph)
            let raw = node.config.prompt.isEmpty ? (vars["__prev"] ?? firstInput(inputs)) : node.config.prompt
            let prompt = render(raw, vars: vars)
            var messages: [Message] = [Message(role: .user, content: prompt.isEmpty ? firstInput(inputs) : prompt)]
            return try await streamComplete(baseURL: baseURL, key: key, model: model, messages: messages, tools: nil, nodeID: node.id)
        case .agent:
            let (baseURL, key, model) = try resolveModel(node, graph: graph)
            let raw = node.config.prompt.isEmpty ? (vars["__prev"] ?? firstInput(inputs)) : node.config.prompt
            let prompt = render(raw, vars: vars)
            return try await runAgent(node, graph: graph, baseURL: baseURL, key: key, model: model,
                                      prompt: prompt.isEmpty ? firstInput(inputs) : prompt)
        case .ifElse:
            // P0：直通（分支语义在 P1+ 落地）
            return ""
        }
    }

    private func runTool(_ node: GraphNode, vars: [String: String]) async throws -> String {
        guard BuiltinToolRegistry.tool(named: node.config.toolName) != nil else {
            throw WorkflowError.toolMissing(node.config.toolName)
        }
        let args = render(node.config.toolArguments, vars: vars)
        let ctx = ToolContext(workspaceRoot: workspaceURL(node, graph: nil), runID: runID,
                              allowWrite: WorkspaceStore.shared.allowWrite, allowShell: WorkspaceStore.shared.allowShell)
        let call = ToolCall(id: UUID().uuidString, name: node.config.toolName, arguments: args)
        return await BuiltinToolRegistry.execute(call, report: { _ in }, contextLimit: 8000, context: ctx)
    }

    private func workspaceURL(_ node: GraphNode, graph: WorkflowGraph?) -> URL? { nil }

    private func runAgent(_ node: GraphNode, graph: WorkflowGraph, baseURL: String, key: String, model: String,
                          prompt: String) async throws -> String {
        let webSearchOn = UserDefaults.standard.object(forKey: "search.enabled") as? Bool ?? false
        let tools = BuiltinToolRegistry.activeDefinitions(webSearchEnabled: webSearchOn)
        let ctx = ToolContext(workspaceRoot: nil, runID: runID,
                              allowWrite: WorkspaceStore.shared.allowWrite, allowShell: WorkspaceStore.shared.allowShell)

        var messages: [Message] = []
        var system = ""
        if !system.isEmpty { messages.append(Message(role: .system, content: system)) }
        messages.append(Message(role: .user, content: prompt))

        var acc = ""
        for _ in 0..<6 {
            try Task.checkCancellation()
            var content = ""
            var calls: [ToolCall] = []
            for try await event in LLMService.streamChat(baseURL: baseURL, apiKey: key, model: model,
                                                         messages: messages, temperature: 0.7, maxTokens: nil,
                                                         topP: nil, tools: tools.isEmpty ? nil : tools) {
                try Task.checkCancellation()
                switch event {
                case .content(let t): content += t; appendReport(node.id, t)
                case .toolCall(let c): calls.append(c)
                default: break
                }
            }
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
                                tools: [ToolDefinition]?, nodeID: String) async throws -> String {
        var chunks: [String] = []
        for try await event in LLMService.streamChat(baseURL: baseURL, apiKey: key, model: model,
                                                     messages: messages, temperature: 0.7, maxTokens: nil,
                                                     topP: nil, tools: tools) {
            try Task.checkCancellation()
            switch event {
            case .content(let t): chunks.append(t); appendReport(nodeID, t)
            default: break
            }
        }
        return chunks.joined()
    }

    // MARK: - 模型 / 变量

    private func resolveModel(_ node: GraphNode, graph: WorkflowGraph) throws -> (String, String, String) {
        let modelID = node.config.modelConfigID ?? graph.modelConfigID
            ?? ModelsStore.shared.models.first(where: { $0.kind == .chat })?.id
        guard let modelID, let model = ModelsStore.shared.model(for: modelID),
              let provider = ModelsStore.shared.provider(for: model.providerID) else {
            throw WorkflowError.noModel
        }
        let key = ModelsStore.shared.getKey(for: provider) ?? ""
        guard !key.isEmpty else { throw WorkflowError.noKey }
        return (ModelsStore.chatEndpoint(for: provider), key, model.modelID)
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
