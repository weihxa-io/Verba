import Foundation

/// 子代理：用一个独立的消息列表 + 基础工具跑一个小型工具循环，返回结论文本。
/// 与主对话隔离：不读取会话历史、不写入会话消息；不提供 delegate 工具以避免递归。
@MainActor
enum SubAgentRunner {
    /// 子代理最多进行的模型往返轮数
    private static let maxLoops = 4
    /// 子代理单次运行内工具调用总数上限
    private static let maxToolCalls = 8

    private static var systemPrompt: String {
        AppLanguage.shared.isEnglish ? systemPromptEN : systemPromptZH
    }

    private static let systemPromptZH = """
    你是一个子代理，负责完成分配给它的子任务。请：
    - 必要时调用可用工具（联网搜索/网页抓取等）获取信息，不要凭空编造事实。
    - 面向完成子任务组织材料，忽略与子任务无关的内容。
    - 最终用简洁的中文给出结论性回答（可以是要点列表），不要复述你的过程。
    """

    private static let systemPromptEN = """
    You are a sub-agent responsible for completing the assigned subtask. Please:
    - Call available tools (web search / fetch, etc.) when needed to obtain information; do not fabricate facts.
    - Organize material toward completing the subtask; ignore unrelated content.
    - Finally give a concise, conclusive answer (a bullet list is fine); do not narrate your process.
    """

    /// 执行子代理任务；失败或取消也返回可读文本，绝不抛出。
    static func run(task: String,
                    baseURL: String,
                    apiKey: String,
                    model: ModelConfig,
                    provider: Provider,
                    tools: [ToolDefinition]?,
                    report: @MainActor @Sendable (String?) -> Void) async -> String {
        var messages: [Message] = [
            Message(role: .system, content: systemPrompt),
            Message(role: .user, content: task)
        ]
        var toolCallCount = 0

        for _ in 0..<maxLoops {
            if Task.isCancelled { return "（子代理已取消）" }

            var content = ""
            var calls: [ToolCall] = []
            do {
                for try await event in LLMService.streamChat(baseURL: baseURL,
                                                             apiKey: apiKey,
                                                             model: model.modelID,
                                                             messages: messages,
                                                             temperature: model.temperature,
                                                             maxTokens: model.maxTokens,
                                                             topP: model.topP,
                                                             tools: tools) {
                    try Task.checkCancellation()
                    switch event {
                    case .content(let token): content += token
                    case .toolCall(let call): calls.append(call)
                    case .reasoning, .usage, .finished: break
                    }
                }
            } catch is CancellationError {
                return "（子代理已取消）"
            } catch {
                let message = content.isEmpty
                    ? String(format: L("子代理出错：%@"), (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                    : content
                return message
            }

            if calls.isEmpty {
                return content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "（子代理未产出内容）"
                    : content
            }

            messages.append(Message(role: .assistant, content: content, toolCalls: calls))
            for call in calls {
                if Task.isCancelled { return "（子代理已取消）" }
                let result = await BuiltinToolRegistry.execute(
                    call,
                    report: { status in report(status.map { String(format: L("子代理：%@"), $0) }) },
                    contextLimit: model.maxContextCharacters,
                    context: .none
                )
                messages.append(Message(role: .tool, content: result, toolCallID: call.id, name: call.name))
                toolCallCount += 1
            }
            if toolCallCount >= maxToolCalls {
                return String(format: L("（子代理达到工具调用上限，基于现有信息作答）\n\n%@"), content)
            }
        }
        return "（子代理达到步数上限，未能完成）"
    }
}
