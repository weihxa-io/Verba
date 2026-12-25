import Foundation

enum LLMServiceError: LocalizedError {
    case invalidURL
    case missingAPIKey
    case httpStatus(Int, String)
    case streamError(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L("请求地址无效，请在设置中检查 Base URL")
        case .missingAPIKey:
            return L("未配置 API Key，请在设置中填写并保存")
        case .httpStatus(let code, let body):
            let detail = body.isEmpty ? "" : "：\(body)"
            return String(format: L("服务器返回错误（HTTP %d）%@"), code, detail)
        case .streamError(let message):
            return String(format: L("模型返回错误：%@"), message)
        }
    }
}

struct LLMService {
    /// 流式事件：文本增量、推理内容增量、一次完整的工具调用、token 用量，或流结束标记
    enum StreamEvent {
        case content(String)
        /// 推理模型返回的思考内容（reasoning_content / reasoning）
        case reasoning(String)
        case toolCall(ToolCall)
        case usage(promptTokens: Int, completionTokens: Int, reasoningTokens: Int?, cacheHitTokens: Int?)
        /// 流结束：携带服务端的 finish_reason（如 stop / length / tool_calls）
        case finished(reason: String?)
    }

    /// 模型支持工具时注入的应用层规范，约束模型如何组织工具结果。
    /// 与用户在设置中填写的 systemPrompt 拼接为同一条 system message。
    static var toolUsageInstruction: String {
        AppLanguage.shared.isEnglish ? toolUsageInstructionEN : toolUsageInstructionZH
    }

    private static let toolUsageInstructionZH = """
    你可以在需要时调用提供的工具来获取信息或完成计算：
    - 工具返回的结果仅作为参考资料，你必须用自己的话组织回答，不要直接复制粘贴工具结果的标题、URL 或原始内容
    - 引用网页信息时可以用 [1] [2] 这样的上标标注来源，但必须融入自然句子中
    - 如果工具结果与问题无关或为空，如实告知用户，不要编造
    - 如果结果中存在明显矛盾，指出矛盾而不是选择性引用
    - 只在确实需要时调用工具；无关的闲聊、常识问答直接回答即可
    - 联网搜索要克制：同一问题最多搜索 1–2 次，拿到结果后应直接作答，不要反复检索或更换措辞重复搜索；已有信息足够时不要再调用工具
    """

    private static let toolUsageInstructionEN = """
    You may call the provided tools when needed to obtain information or perform calculations:
    - Tool results are reference material only. Always answer in your own words; do not paste tool titles, URLs, or raw content directly.
    - When citing web sources you may mark them with superscripts like [1] [2], but they must be woven into natural sentences.
    - If a tool result is irrelevant or empty, tell the user honestly; do not fabricate.
    - If results clearly contradict each other, point out the contradiction instead of selectively quoting.
    - Only call tools when truly necessary; answer casual chat and common-knowledge questions directly.
    - Be restrained with web search: search the same question at most 1–2 times, then answer with what you have; do not repeatedly search or rephrase. Stop calling tools once you have enough information.
    """

    /// 智能体模式下的额外规范：按需委派子代理。
    static var agentInstruction: String {
        AppLanguage.shared.isEnglish ? agentInstructionEN : agentInstructionZH
    }

    private static let agentInstructionZH = """
    你现在处于「智能体模式」，可以更主动地拆解并完成复杂任务：
    - 需要多步检索、多来源调研，或相对独立的子任务时，用 delegate 委派给子代理，再综合其结果。
    - 始终以解决用户的最终目标为准；完成后再给出面向用户的完整回答（不要把内部过程或工具原始输出直接当作回答）。
    - 简单问题（闲聊、常识、一句话可答）直接回答，无需委派。
    """

    private static let agentInstructionEN = """
    You are now in "agent mode" and may proactively break down and complete complex tasks:
    - For multi-step retrieval, multi-source research, or relatively independent subtasks, delegate to a sub-agent using delegate, then synthesize its results.
    - Always aim to solve the user's ultimate goal; when done, give a complete user-facing answer (do not treat internal steps or raw tool output as the answer).
    - Answer simple questions (chit-chat, common knowledge, one-liners) directly—no delegation needed.
    """

    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 600
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()

    private struct RequestToolCall: Encodable {
        struct Function: Encodable {
            let name: String
            let arguments: String
        }
        let id: String
        let type: String
        let function: Function
    }

    private struct RequestMessage: Encodable {
        let role: String
        let content: String
        // 为 nil 时由 Encodable 自动省略
        let tool_calls: [RequestToolCall]?
        let tool_call_id: String?
        let name: String?
    }

    private struct ChatRequest: Encodable {
        let model: String
        let messages: [RequestMessage]
        let stream: Bool
        // 为 nil 时由 Encodable 自动省略，交给服务端默认
        let temperature: Double?
        let max_tokens: Int?
        let top_p: Double?
        let tools: [ToolDefinition]?
        // 请求服务端在流末尾返回 usage（部分服务商不支持，会去掉后重试）
        let stream_options: StreamOptions?
    }

    private struct StreamOptions: Encodable {
        let include_usage: Bool
    }

    private struct StreamChunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                struct ToolCallDelta: Decodable {
                    struct Function: Decodable {
                        let name: String?
                        let arguments: String?
                    }
                    let index: Int
                    let id: String?
                    let function: Function?
                }
                let content: String?
                /// 推理模型的思考内容（不同服务商字段名不同，均已兼容）
                let reasoning_content: String?
                let reasoning: String?
                let thinking: String?
                let tool_calls: [ToolCallDelta]?
            }
            let delta: Delta
            let finish_reason: String?
        }
        struct Usage: Decodable {
            struct CompletionDetails: Decodable { let reasoning_tokens: Int? }
            /// OpenAI 风格：prompt_tokens_details.cached_tokens
            struct PromptDetails: Decodable { let cached_tokens: Int? }
            /// DeepSeek 风格：命中/未命中分开返回
            let prompt_cache_hit_tokens: Int?
            let prompt_cache_miss_tokens: Int?
            let prompt_tokens: Int?
            let prompt_tokens_details: PromptDetails?
            let completion_tokens: Int?
            let total_tokens: Int?
            let completion_tokens_details: CompletionDetails?
        }
        struct APIError: Decodable {
            let message: String?
            let type: String?
        }
        let choices: [Choice]
        let usage: Usage?
        /// 部分服务商以 200 + error 对象的形式在流内返回错误
        let error: APIError?
    }

    /// 发起流式对话请求，逐段产出 delta 文本或工具调用。
    static func streamChat(baseURL: String,
                           apiKey: String,
                           model: String,
                           messages: [Message],
                           temperature: Double?,
                           maxTokens: Int?,
                           topP: Double?,
                           tools: [ToolDefinition]? = nil) -> AsyncThrowingStream<StreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let url = URL(string: baseURL) else { throw LLMServiceError.invalidURL }
                    guard !apiKey.isEmpty else { throw LLMServiceError.missingAPIKey }

                    func makeRequest(includeUsage: Bool) throws -> URLRequest {
                        var request = URLRequest(url: url)
                        request.httpMethod = "POST"
                        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                        let payload = ChatRequest(
                            model: model,
                            messages: messages.map { requestMessage(from: $0) },
                            stream: true,
                            temperature: temperature,
                            max_tokens: maxTokens,
                            top_p: topP,
                            tools: tools,
                            stream_options: includeUsage ? StreamOptions(include_usage: true) : nil
                        )
                        request.httpBody = try JSONEncoder().encode(payload)
                        return request
                    }

                    var (bytes, response) = try await session.bytes(for: try makeRequest(includeUsage: true))

                    // 个别服务商不支持 stream_options：400 且提到该字段时去掉重试一次
                    if let http = response as? HTTPURLResponse, http.statusCode == 400 {
                        var body = ""
                        for try await line in bytes.lines { body += line }
                        if body.contains("stream_options") || body.contains("include_usage") {
                            (bytes, response) = try await session.bytes(for: try makeRequest(includeUsage: false))
                        } else {
                            throw LLMServiceError.httpStatus(http.statusCode, String(body.prefix(500)))
                        }
                    }

                    // HTTP 非 2xx：读取响应体作为错误信息
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var body = ""
                        for try await line in bytes.lines {
                            body += line
                        }
                        throw LLMServiceError.httpStatus(http.statusCode, String(body.prefix(500)))
                    }

                    // 按 index 累积工具调用，流结束后一次性产出
                    var toolAccumulators: [Int: (id: String, name: String, arguments: String)] = [:]
                    var sawDone = false
                    var sawReasoning = false
                    var lastFinishReason: String?

                    // 逐行解析 SSE
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if data.isEmpty { continue }
                        if data == "[DONE]" { sawDone = true; break }
                        guard let chunkData = data.data(using: .utf8) else { continue }
                        guard let chunk = try? JSONDecoder().decode(StreamChunk.self, from: chunkData) else { continue }
                        // 流内错误对象（部分服务商 200 + error 返回）
                        if let error = chunk.error {
                            throw LLMServiceError.streamError(error.message ?? error.type ?? L("未知错误"))
                        }
                        // usage 可能随空 choices 的末块到达，需在 delta 判空之前处理
                        if let usage = chunk.usage,
                           usage.prompt_tokens != nil || usage.completion_tokens != nil {
                            // 缓存命中：DeepSeek 专用字段优先，其次 OpenAI 的 prompt_tokens_details.cached_tokens
                            let cacheHit = usage.prompt_cache_hit_tokens
                                ?? usage.prompt_tokens_details?.cached_tokens
                            continuation.yield(.usage(promptTokens: usage.prompt_tokens ?? 0,
                                                      completionTokens: usage.completion_tokens ?? 0,
                                                      reasoningTokens: usage.completion_tokens_details?.reasoning_tokens,
                                                      cacheHitTokens: cacheHit))
                        }
                        if let choice = chunk.choices.first {
                            if let reason = choice.finish_reason { lastFinishReason = reason }
                        }
                        guard let delta = chunk.choices.first?.delta else { continue }
                        if let content = delta.content, !content.isEmpty {
                            continuation.yield(.content(content))
                        }
                        // 兼容 reasoning_content / reasoning / thinking 三种字段名
                        let reasoningText = delta.reasoning_content ?? delta.reasoning ?? delta.thinking
                        if let reasoning = reasoningText, !reasoning.isEmpty {
                            sawReasoning = true
                            continuation.yield(.reasoning(reasoning))
                        }
                        for call in delta.tool_calls ?? [] {
                            var acc = toolAccumulators[call.index] ?? (id: "", name: "", arguments: "")
                            if let id = call.id { acc.id = id }
                            if let name = call.function?.name { acc.name += name }
                            if let args = call.function?.arguments { acc.arguments += args }
                            toolAccumulators[call.index] = acc
                        }
                    }

                    for index in toolAccumulators.keys.sorted() {
                        if let acc = toolAccumulators[index] {
                            continuation.yield(.toolCall(ToolCall(id: acc.id, name: acc.name, arguments: acc.arguments)))
                        }
                    }
                    VerbaLog.chat.notice("流结束 finish=\(lastFinishReason ?? "无", privacy: .public) DONE=\(sawDone, privacy: .public) 有推理=\(sawReasoning, privacy: .public) 工具=\(toolAccumulators.count, privacy: .public)")
                    continuation.yield(.finished(reason: lastFinishReason))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// 非流式对话补全：一次性返回助手文本（用于滚动摘要等内部调用）
    static func complete(baseURL: String,
                         apiKey: String,
                         model: String,
                         messages: [Message],
                         temperature: Double? = nil,
                         maxTokens: Int? = nil,
                         topP: Double? = nil) async throws -> String {
        guard let url = URL(string: baseURL) else { throw LLMServiceError.invalidURL }
        guard !apiKey.isEmpty else { throw LLMServiceError.missingAPIKey }

        struct NonStreamRequest: Encodable {
            let model: String
            let messages: [RequestMessage]
            let stream: Bool
            let temperature: Double?
            let max_tokens: Int?
            let top_p: Double?
        }
        struct NonStreamResponse: Decodable {
            struct Choice: Decodable {
                struct MessageContent: Decodable { let content: String? }
                let message: MessageContent
            }
            let choices: [Choice]
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(NonStreamRequest(
            model: model,
            messages: messages.map { requestMessage(from: $0) },
            stream: false,
            temperature: temperature,
            max_tokens: maxTokens,
            top_p: topP
        ))

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LLMServiceError.httpStatus(0, "无效的服务器响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(decoding: data, as: UTF8.self)
            throw LLMServiceError.httpStatus(http.statusCode, String(body.prefix(500)))
        }

        let decoded: NonStreamResponse
        do {
            decoded = try JSONDecoder().decode(NonStreamResponse.self, from: data)
        } catch {
            throw LLMServiceError.httpStatus(0, "响应解析失败")
        }
        return decoded.choices.first?.message.content ?? ""
    }

    /// 将内部 Message 转换为请求结构，携带工具调用相关字段
    private static func requestMessage(from message: Message) -> RequestMessage {
        let calls = message.toolCalls?.map {
            RequestToolCall(id: $0.id, type: "function", function: .init(name: $0.name, arguments: $0.arguments))
        }
        return RequestMessage(role: message.role.rawValue,
                              content: message.content,
                              tool_calls: calls,
                              tool_call_id: message.toolCallID,
                              name: message.name)
    }
}
