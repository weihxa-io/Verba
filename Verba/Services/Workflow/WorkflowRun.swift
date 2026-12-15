import Foundation

enum WorkflowError: LocalizedError {
    case noModel
    case noKey
    case noSteps
    case toolMissing(String)
    case graphCycle
    case graphStuck

    var errorDescription: String? {
        switch self {
        case .noModel: return L("没有可用模型：请在工作流里指定默认模型，或先配置一个对话模型。")
        case .noKey: return L("所选模型的服务商未配置 API Key。")
        case .noSteps: return L("该工作流没有启用的步骤。")
        case .toolMissing(let name): return String(format: L("未找到工具：%@"), name)
        case .graphCycle: return L("工作流图存在环，无法执行。")
        case .graphStuck: return L("工作流图无法推进（可能存在不可达或死锁的节点）。")
        }
    }
}

/// 一次工作流运行：按步骤（扁平 + 逻辑子树）执行，暴露进度、流式输出与最终产物。
@MainActor
final class WorkflowRun: ObservableObject {
    enum StepStatus {
        case pending
        case running
        case done
        case failed
        case waitingApproval
        case skipped
    }

    struct StepState: Identifiable {
        let id: UUID
        let title: String
        let depth: Int
        var status: StepStatus
        var output: String?
    }

    struct ApprovalPrompt: Identifiable {
        let id = UUID()
        let message: String
    }

    @Published var steps: [StepState] = []
    @Published var isRunning = false
    @Published var finalOutput = ""
    @Published var errorMessage: String?
    @Published var pendingApproval: ApprovalPrompt?

    /// 本次运行标识（同次运行的多次保存合并为一条通知）
    let runID = UUID()

    /// 是否被用户终止（终止不保留产物、历史只记基本信息）
    private(set) var wasCancelled = false

    private var task: Task<Void, Never>?
    private var approvalContinuation: CheckedContinuation<Bool, Never>?

    // MARK: - 流式输出合并（把"每 token 发布"降频到 ~16 次/秒，避免主线程卡顿）

    private var pendingChunks: [UUID: [String]] = [:]
    private var flushScheduled = false

    private func scheduleFlush() {
        guard !flushScheduled else { return }
        flushScheduled = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000)
            self?.flushPending()
        }
    }

    /// 把缓冲的输出一次性写回 steps（每次调用最多触发一次重渲染）
    private func flushPending() {
        flushScheduled = false
        guard !pendingChunks.isEmpty else { return }
        let pending = pendingChunks
        pendingChunks = [:]
        var any = false
        for (id, chunks) in pending {
            guard let i = steps.firstIndex(where: { $0.id == id }) else { continue }
            steps[i].output = (steps[i].output ?? "") + chunks.joined()
            any = true
        }
        _ = any
    }

    func start(_ workflow: Workflow, inputs: [String: String]) {
        guard !isRunning else { return }
        errorMessage = nil
        finalOutput = ""
        steps = Self.flattenStates(workflow.steps)
        guard !workflow.rootSteps.isEmpty else { errorMessage = WorkflowError.noSteps.errorDescription; return }
        isRunning = true
        task = Task { [weak self] in
            guard let self else { return }
            let ctx = Ctx(inputs: inputs, workspace: Self.workspaceURL(workflow), runID: runID)
            do {
                let out = try await self.runSteps(workflow.rootSteps, workflow: workflow, ctx: ctx)
                self.finalOutput = out
            } catch is CancellationError {
                self.finalOutput = ""
            } catch {
                self.errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            self.flushPending()
            self.isRunning = false
            self.pendingApproval = nil
            self.task = nil
            if self.wasCancelled {
                WorkflowRunStore.shared.recordCancelled(workflow: workflow, inputs: inputs, steps: self.steps)
            } else {
                WorkflowRunStore.shared.record(workflow: workflow, inputs: inputs, steps: self.steps,
                                               finalOutput: self.finalOutput, error: self.errorMessage,
                                               artifacts: ArtifactStore.shared.artifacts(for: runID))
            }
        }
    }

    func cancel() {
        wasCancelled = true
        task?.cancel()
        task = nil
        isRunning = false
        if let c = approvalContinuation { approvalContinuation = nil; c.resume(returning: false) }
        pendingApproval = nil
        // 终止运行不保留任何产物
        ArtifactStore.shared.discard(runID)
    }

    func respondApproval(_ allowed: Bool) {
        guard let c = approvalContinuation else { return }
        approvalContinuation = nil
        pendingApproval = nil
        c.resume(returning: allowed)
    }

    func runInline(_ workflow: Workflow, inputs: [String: String],
                   report: @escaping @MainActor @Sendable (String?) -> Void = { _ in }) async -> String {
        let ctx = Ctx(inputs: inputs, workspace: Self.workspaceURL(workflow), runID: runID, report: report)
        ctx.inlineApproval = true
        do {
            let out = try await runSteps(workflow.rootSteps, workflow: workflow, ctx: ctx)
            await report(nil)
            WorkflowRunStore.shared.record(workflow: workflow, inputs: inputs, steps: Self.flattenStates(workflow.steps),
                                           finalOutput: out, error: nil,
                                           artifacts: ArtifactStore.shared.artifacts(for: runID))
            return out.isEmpty ? L("(空)") : out
        } catch {
            await report(nil)
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            WorkflowRunStore.shared.record(workflow: workflow, inputs: inputs, steps: Self.flattenStates(workflow.steps),
                                           finalOutput: "", error: message,
                                           artifacts: ArtifactStore.shared.artifacts(for: runID))
            return String(format: L("工作流失败：%@"), message)
        }
    }

    // MARK: - 运行期上下文

    private final class Ctx {
        var vars: [String: String] = [:]
        let input: [String: String]
        let workspace: URL?
        let runID: UUID?
        let report: @MainActor @Sendable (String?) -> Void
        var inlineApproval = false
        private var counter = 0
        init(inputs: [String: String], workspace: URL?, runID: UUID?, report: @escaping @MainActor @Sendable (String?) -> Void = { _ in }) {
            self.input = inputs
            self.workspace = workspace
            self.runID = runID
            self.report = report
        }
        func nextVar() -> String { counter += 1; return "step\(counter)" }
    }

    // MARK: - 递归执行（对"逻辑子树"递归，但子树由扁平数组现取）

    private func runSteps(_ steps: [WorkflowStep], workflow: Workflow, ctx: Ctx) async throws -> String {
        var last = ""
        for i in 0..<steps.count {
            try Task.checkCancellation()
            let step = steps[i]
            if !step.enabled { setStatus(step.id, .skipped); continue }
            let out = try await runStep(step, workflow: workflow, ctx: ctx)
            last = out
            ctx.vars["__prev"] = out
        }
        return last
    }

    private func runStep(_ step: WorkflowStep, workflow: Workflow, ctx: Ctx) async throws -> String {
        setStatus(step.id, .running)
        let varName = step.outputVar.isEmpty ? ctx.nextVar() : step.outputVar
        do {
            let out: String
            switch step.kind {
            case .llm:
                out = try await runLLM(step, workflow: workflow, ctx: ctx)
            case .agent:
                out = try await runAgent(step, workflow: workflow, ctx: ctx)
            case .tool:
                out = try await runTool(step, ctx: ctx)
            case .transform:
                let tpl = step.config.template.isEmpty ? step.config.prompt : step.config.template
                out = render(tpl, ctx: ctx)
            case .approval:
                let msg = step.config.message.isEmpty ? L("继续执行？") : render(step.config.message, ctx: ctx)
                let ok = await askApproval(msg, ctx: ctx)
                if !ok {
                    setStatus(step.id, .skipped)
                    ctx.vars[varName] = ctx.vars["__prev"] ?? ""
                    throw CancellationError()
                }
                out = ctx.vars["__prev"] ?? ""
            case .loop:
                out = try await runLoop(step, workflow: workflow, ctx: ctx)
            case .branch:
                out = try await runBranch(step, workflow: workflow, ctx: ctx)
            }
            ctx.vars[varName] = out
            setOutput(step.id, out)
            setStatus(step.id, .done)
            return out
        } catch is CancellationError {
            setStatus(step.id, .skipped)
            throw CancellationError()
        } catch {
            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            setOutput(step.id, message)
            setStatus(step.id, .failed)
            throw error
        }
    }

    private func runLLM(_ step: WorkflowStep, workflow: Workflow, ctx: Ctx) async throws -> String {
        let (baseURL, key, model) = try resolveModel(step: step, workflow: workflow)
        let raw = step.config.prompt.isEmpty ? (ctx.vars["__prev"] ?? firstInput(ctx)) : step.config.prompt
        let prompt = render(raw, ctx: ctx)
        var messages: [Message] = []
        messages.append(Message(role: .user, content: prompt.isEmpty ? firstInput(ctx) : prompt))
        return try await streamComplete(baseURL: baseURL, key: key, model: model, messages: messages,
                                        tools: nil, stepID: step.id, ctx: ctx)
    }

    private func runAgent(_ step: WorkflowStep, workflow: Workflow, ctx: Ctx) async throws -> String {
        let agent = step.config.agentID.flatMap { AgentStore.shared.agent(for: $0) }
        let (baseURL, key, model) = try resolveModel(step: step, agent: agent, workflow: workflow)
        let raw = step.config.prompt.isEmpty ? (ctx.vars["__prev"] ?? firstInput(ctx)) : step.config.prompt
        let prompt = render(raw, ctx: ctx)

        // 工具/技能收窄：本步 > 绑定智能体 > 不限制
        let toolScope = step.toolIDs ?? agent?.toolIDs
        let skillScope = step.skillIDs ?? agent?.skillIDs
        let skillsOn = SkillStore.shared.isEnabled
        let webSearchOn = UserDefaults.standard.object(forKey: "search.enabled") as? Bool ?? false
        let skillInfra: Set<String> = [LoadSkillTool().name, ReadSkillResourceTool().name, RunSkillScriptTool().name]

        func buildTools(restrict: Set<String>?) -> [ToolDefinition]? {
            var defs: [ToolDefinition]
            if let scope = toolScope {
                defs = BuiltinToolRegistry.activeDefinitions(webSearchEnabled: webSearchOn)
                    .filter { scope.contains($0.function.name) }
            } else {
                defs = BuiltinToolRegistry.activeDefinitions(webSearchEnabled: webSearchOn)
                defs.append(contentsOf: CustomToolStore.shared.toolDefinitions)
                defs.append(contentsOf: MCPManager.shared.toolDefinitions)
            }
            if skillsOn {
                defs.append(LoadSkillTool().definition)
                defs.append(ReadSkillResourceTool().definition)
                if SkillStore.shared.allowScripts { defs.append(RunSkillScriptTool().definition) }
            }
            if let restrict {
                defs = defs.filter { restrict.contains($0.function.name) || skillInfra.contains($0.function.name) }
            }
            return defs.isEmpty ? nil : defs
        }

        let toolContext = ToolContext(workspaceRoot: ctx.workspace, runID: ctx.runID,
                                      allowWrite: WorkspaceStore.shared.allowWrite,
                                      allowShell: WorkspaceStore.shared.allowShell)

        var messages: [Message] = []
        var system = ""
        if let agent, !agent.systemPrompt.isEmpty { system += agent.systemPrompt }
        if buildTools(restrict: nil) != nil {
            system += (system.isEmpty ? "" : "\n\n") + LLMService.toolUsageInstruction
        }
        if skillsOn, let catalog = SkillStore.shared.catalogText(restrictTo: skillScope.map(Set.init)) {
            system += (system.isEmpty ? "" : "\n\n") + catalog
        }
        if !system.isEmpty { messages.append(Message(role: .system, content: system)) }
        messages.append(Message(role: .user, content: prompt.isEmpty ? firstInput(ctx) : prompt))

        var acc = ""
        var restrict: Set<String>?
        for _ in 0..<6 {
            try Task.checkCancellation()
            var contentChunks: [String] = []
            var calls: [ToolCall] = []
            for try await event in LLMService.streamChat(baseURL: baseURL, apiKey: key, model: model,
                                                         messages: messages, temperature: 0.7, maxTokens: nil,
                                                         topP: nil, tools: buildTools(restrict: restrict)) {
                try Task.checkCancellation()
                switch event {
                case .content(let t): contentChunks.append(t); appendOutput(step.id, t)
                case .toolCall(let c): calls.append(c)
                default: break
                }
            }
            let content = contentChunks.joined()
            if calls.isEmpty { acc = content; break }
            messages.append(Message(role: .assistant, content: content, toolCalls: calls))
            for c in calls {
                let result = await ToolInvoker.execute(c, context: toolContext, report: { _ in }, contextLimit: 8000)
                messages.append(Message(role: .tool, content: result, toolCallID: c.id, name: c.name))
                // 载入技能后按其 tools: 声明收窄后续工具
                if c.name == LoadSkillTool().name,
                   let id = ToolArguments.string(c.arguments, "id"),
                   let sk = SkillStore.shared.skill(id: id),
                   let declared = sk.declaredTools, !declared.isEmpty {
                    restrict = Set(declared)
                }
            }
            acc = content.isEmpty ? acc : content
        }
        return acc
    }

    private func runTool(_ step: WorkflowStep, ctx: Ctx) async throws -> String {
        guard BuiltinToolRegistry.tool(named: step.config.toolName) != nil else {
            throw WorkflowError.toolMissing(step.config.toolName)
        }
        let args = render(step.config.toolArguments, ctx: ctx)
        let toolContext = ToolContext(workspaceRoot: ctx.workspace,
                                      allowWrite: WorkspaceStore.shared.allowWrite,
                                      allowShell: WorkspaceStore.shared.allowShell)
        let call = ToolCall(id: UUID().uuidString, name: step.config.toolName, arguments: args)
        return await BuiltinToolRegistry.execute(call, report: { _ in }, contextLimit: 8000, context: toolContext)
    }

    private func runLoop(_ step: WorkflowStep, workflow: Workflow, ctx: Ctx) async throws -> String {
        let raw = render(step.config.itemsExpression, ctx: ctx)
        let items = raw.split(whereSeparator: { $0 == "\n" || $0 == "," }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let body = workflow.children(of: step.id, branch: 0)
        var last = ""
        let itemVar = step.config.itemVar.isEmpty ? "item" : step.config.itemVar
        let savedItem = ctx.vars[itemVar]
        let savedIndex = ctx.vars["index"]
        for i in 0..<items.count {
            try Task.checkCancellation()
            ctx.vars[itemVar] = items[i]
            ctx.vars["index"] = String(i + 1)
            last = try await runSteps(body, workflow: workflow, ctx: ctx)
        }
        ctx.vars[itemVar] = savedItem
        ctx.vars["index"] = savedIndex
        return last
    }

    private func runBranch(_ step: WorkflowStep, workflow: Workflow, ctx: Ctx) async throws -> String {
        let result = evalCondition(step.config.condition, ctx: ctx)
        let body = workflow.children(of: step.id, branch: result ? 0 : 1)
        return try await runSteps(body, workflow: workflow, ctx: ctx)
    }

    private func resolveModel(step: WorkflowStep, agent: AgentConfig? = nil, workflow: Workflow) throws -> (String, String, String) {
        let modelID = step.config.modelConfigID ?? agent?.modelConfigID ?? workflow.modelConfigID
            ?? ModelsStore.shared.models.first(where: { $0.kind == .chat })?.id
        guard let modelID, let model = ModelsStore.shared.model(for: modelID),
              let provider = ModelsStore.shared.provider(for: model.providerID) else {
            throw WorkflowError.noModel
        }
        let key = ModelsStore.shared.getKey(for: provider) ?? ""
        guard !key.isEmpty else { throw WorkflowError.noKey }
        return (ModelsStore.chatEndpoint(for: provider), key, model.modelID)
    }

    private func askApproval(_ message: String, ctx: Ctx) async -> Bool {
        if ctx.inlineApproval {
            return await ToolConfirmation.shared.request(title: L("工作流确认"), message: message, confirmTitle: L("继续"))
        }
        return await withCheckedContinuation { continuation in
            approvalContinuation = continuation
            pendingApproval = ApprovalPrompt(message: message)
            setAnyWaiting()
        }
    }

    private func setAnyWaiting() {
        for i in steps.indices where steps[i].status == .running { steps[i].status = .waitingApproval }
    }

    private func streamComplete(baseURL: String, key: String, model: String, messages: [Message],
                                tools: [ToolDefinition]?, stepID: UUID, ctx: Ctx) async throws -> String {
        var chunks: [String] = []
        for try await event in LLMService.streamChat(baseURL: baseURL, apiKey: key, model: model,
                                                     messages: messages, temperature: 0.7, maxTokens: nil,
                                                     topP: nil, tools: tools) {
            try Task.checkCancellation()
            switch event {
            case .content(let t): chunks.append(t); appendOutput(stepID, t)
            default: break   // 推理内容不计入输出
            }
        }
        return chunks.joined()
    }

    // MARK: - 占位符 / 变量

    private static let varRegex = try? NSRegularExpression(pattern: "\\{\\{\\s*([A-Za-z0-9_.\\-]+)\\s*\\}\\}")

    private func render(_ template: String, ctx: Ctx) -> String {
        guard let regex = Self.varRegex else { return template }
        let ns = template as NSString
        var result = template
        let matches = regex.matches(in: template, range: NSRange(location: 0, length: ns.length))
        for m in matches.reversed() where m.numberOfRanges > 1 {
            let token = ns.substring(with: m.range(at: 1))
            result = result.replacingOccurrences(of: ns.substring(with: m.range), with: resolveToken(token, ctx: ctx))
        }
        return result
    }

    private func resolveToken(_ token: String, ctx: Ctx) -> String {
        if token == "input" { return firstInput(ctx) }
        if token.hasPrefix("input.") { return ctx.input[String(token.dropFirst(6))] ?? "" }
        if token == "prev" { return ctx.vars["__prev"] ?? "" }
        if token == "home" { return NSHomeDirectory() }
        if token == "workspace" { return ctx.workspace?.path ?? "" }
        if token == "index" { return ctx.vars["index"] ?? "" }
        return ctx.vars[token] ?? ""
    }

    private func firstInput(_ ctx: Ctx) -> String {
        if let v = ctx.input["input"] { return v }
        return ctx.input.values.first ?? ""
    }

    private func evalCondition(_ condition: String, ctx: Ctx) -> Bool {
        let rendered = render(condition, ctx: ctx).trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = rendered.range(of: " contains ") {
            let left = String(rendered[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(rendered[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return left.localizedCaseInsensitiveContains(right)
        }
        if let range = rendered.range(of: "==") {
            let left = String(rendered[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(rendered[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return left == right
        }
        if let range = rendered.range(of: "!=") {
            let left = String(rendered[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let right = String(rendered[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return left != right
        }
        let low = rendered.lowercased()
        return !(rendered.isEmpty || low == "false" || low == "0" || low == "no" || low == "否")
    }

    // MARK: - 状态维护

    private func setStatus(_ id: UUID, _ status: StepStatus) {
        flushPending()
        guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[i].status = status
    }

    private func setOutput(_ id: UUID, _ output: String) {
        flushPending()
        guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[i].output = output
    }

    private func appendOutput(_ id: UUID, _ text: String) {
        pendingChunks[id, default: []].append(text)
        scheduleFlush()
    }

    // MARK: - 辅助

    private static func workspaceURL(_ workflow: Workflow) -> URL? {
        guard let p = workflow.workspacePath?.trimmingCharacters(in: .whitespaces), !p.isEmpty else { return nil }
        return URL(fileURLWithPath: (p as NSString).expandingTildeInPath).standardizedFileURL
    }

    private static func flattenStates(_ steps: [WorkflowStep]) -> [StepState] {
        var byID: [UUID: WorkflowStep] = [:]
        for i in 0..<steps.count { byID[steps[i].id] = steps[i] }
        func depth(_ s: WorkflowStep) -> Int {
            var d = 0
            var cur = s
            while let pid = cur.parentID, let p = byID[pid], d < 32 { d += 1; cur = p }
            return d
        }
        var out: [StepState] = []
        for i in 0..<steps.count {
            let s = steps[i]
            out.append(StepState(id: s.id, title: s.title.isEmpty ? s.kind.displayName : s.title,
                                 depth: depth(s), status: .pending, output: nil))
        }
        return out
    }
}
