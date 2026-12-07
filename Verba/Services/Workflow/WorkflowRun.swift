import Foundation

enum WorkflowError: LocalizedError {
    case noModel
    case noKey

    var errorDescription: String? {
        switch self {
        case .noModel: return L("没有可用模型：请在工作流里指定默认模型，或先配置一个对话模型。")
        case .noKey: return L("所选模型的服务商未配置 API Key。")
        }
    }
}

/// 一次工作流运行：按步骤顺序执行，暴露进度与最终输出。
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
        var status: StepStatus
        var output: String?
    }

    @Published var steps: [StepState] = []
    @Published var isRunning = false
    @Published var finalOutput = ""
    @Published var errorMessage: String?

    private var task: Task<Void, Never>?

    func start(_ workflow: Workflow, input: String) {
        guard !isRunning else { return }
        errorMessage = nil
        finalOutput = ""
        let active = workflow.steps.filter { $0.enabled }
        guard !active.isEmpty else { errorMessage = "该工作流没有启用的步骤。"; return }
        steps = active.map {
            StepState(id: $0.id, title: $0.title.isEmpty ? $0.kind.displayName : $0.title, status: .pending, output: nil)
        }
        isRunning = true
        task = Task { [weak self] in
            await self?.run(workflow: workflow, active: active, input: input)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        isRunning = false
    }

    private func setStatus(_ id: UUID, _ status: StepStatus, output: String? = nil) {
        guard let index = steps.firstIndex(where: { $0.id == id }) else { return }
        steps[index].status = status
        if let output { steps[index].output = output }
    }

    private func run(workflow: Workflow, active: [WorkflowStep], input: String) async {
        var prev = ""
        for step in active {
            if Task.isCancelled { break }
            setStatus(step.id, .running)
            switch step.kind {
            case .approval:
                setStatus(step.id, .waitingApproval)
                let allowed = await ToolConfirmation.shared.request(
                    title: "工作流确认",
                    message: "步骤：\(step.title)\n\n\(step.prompt.isEmpty ? "上一阶段输出已就绪，是否继续？" : step.prompt)",
                    confirmTitle: "继续"
                )
                if allowed {
                    setStatus(step.id, .done, output: prev)
                } else {
                    setStatus(step.id, .skipped)
                    finish(output: prev, error: nil)
                    return
                }
            case .llm:
                do {
                    let output = try await runLLMStep(step: step, workflow: workflow, input: input, prev: prev)
                    prev = output
                    setStatus(step.id, .done, output: output)
                } catch {
                    let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    setStatus(step.id, .failed, output: message)
                    finish(output: prev, error: message)
                    return
                }
            }
        }
        finish(output: prev, error: nil)
    }

    private func finish(output: String, error: String?) {
        finalOutput = output
        errorMessage = error
        isRunning = false
        task = nil
    }

    /// 供工具调用：同步跑完一个工作流并返回最终输出（不驱动 UI 进度）
    func runInline(_ workflow: Workflow, input: String,
                   report: @MainActor @Sendable (String?) -> Void = { _ in }) async -> String {
        let active = workflow.steps.filter { $0.enabled }
        guard !active.isEmpty else { return L("（该工作流没有启用的步骤）") }
        var prev = ""
        for step in active {
            if Task.isCancelled { break }
            switch step.kind {
            case .approval:
                let stepTitle = step.title.isEmpty ? L("人工确认") : step.title
                await report(String(format: L("等待确认：%@"), stepTitle))
                let allowed = await ToolConfirmation.shared.request(
                    title: L("工作流确认"),
                    message: String(format: L("工作流《%@》步骤：%@\n\n%@"), workflow.name, step.title,
                                    step.prompt.isEmpty ? L("上一阶段输出已就绪，是否继续？") : step.prompt),
                    confirmTitle: L("继续")
                )
                if !allowed { await report(nil); return prev.isEmpty ? L("（已取消）") : prev }
            case .llm:
                await report(String(format: L("工作流《%@》· %@"), workflow.name, step.title.isEmpty ? L("模型步骤") : step.title))
                do {
                    prev = try await runLLMStep(step: step, workflow: workflow, input: input, prev: prev)
                } catch {
                    let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    await report(nil)
                    return prev.isEmpty ? String(format: L("工作流失败：%@"), message) : String(format: L("%@\n\n（后续步骤失败：%@）"), prev, message)
                }
            }
        }
        await report(nil)
        return prev
    }

    private func runLLMStep(step: WorkflowStep, workflow: Workflow, input: String, prev: String) async throws -> String {
        let agent = step.agentID.flatMap { AgentStore.shared.agent(for: $0) }
        let modelID = agent?.modelConfigID
            ?? workflow.modelConfigID
            ?? ModelsStore.shared.models.first(where: { $0.kind == .chat })?.id
        guard let modelID, let model = ModelsStore.shared.model(for: modelID),
              let provider = ModelsStore.shared.provider(for: model.providerID) else {
            throw WorkflowError.noModel
        }
        let key = ModelsStore.shared.getKey(for: provider) ?? ""
        guard !key.isEmpty else { throw WorkflowError.noKey }

        let prompt = step.prompt
            .replacingOccurrences(of: "{{input}}", with: input)
            .replacingOccurrences(of: "{{prev}}", with: prev.isEmpty ? input : prev)

        var messages: [Message] = []
        if let agent, !agent.systemPrompt.isEmpty {
            messages.append(Message(role: .system, content: agent.systemPrompt))
        }
        messages.append(Message(role: .user, content: prompt.isEmpty ? (prev.isEmpty ? input : prev) : prompt))

        return try await LLMService.complete(baseURL: ModelsStore.chatEndpoint(for: provider),
                                             apiKey: key,
                                             model: model.modelID,
                                             messages: messages,
                                             temperature: 0.7,
                                             maxTokens: nil)
    }
}
