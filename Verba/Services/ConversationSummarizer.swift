import Foundation

/// 滚动摘要：把较早的对话滚动压缩成一段持续更新的摘要，避免上下文无限增长。
/// 保留最近一部分原文，把更早的按"轮次组"移入摘要；摘要随历史增量更新。
@MainActor
final class ConversationSummarizer {
    static let shared = ConversationSummarizer()

    /// 保留原文所占模型上下文的比例
    private static let recentRatio = 0.5
    /// 摘要上限所占模型上下文的比例
    private static let summaryRatio = 0.15

    /// 保证会话摘要已覆盖到合适位置；需要时调用模型压缩旧对话。
    /// 失败静默（该轮退回滑动窗口裁剪），不抛错。
    func ensureSummary(store: ConversationStore, conversationID: UUID, model: ModelConfig) async {
        guard let conversation = store.conversation(id: conversationID) else { return }

        let budget = max(model.maxContextCharacters, 2000)
        let recentBudget = Int(Double(budget) * Self.recentRatio)
        let summaryCap = max(500, Int(Double(budget) * Self.summaryRatio))

        let postCutoff = Self.messages(after: conversation.summaryCutoffMessageID,
                                       in: conversation.messages)
        let verbatimChars = postCutoff.reduce(0) { $0 + $1.content.count }
        guard verbatimChars > recentBudget else { return }

        // 找到切分点：保留最近原文 ≤ recentBudget，其余（更早）移入待摘要；按轮次对齐
        let toSummarize = Self.prefixForSummary(postCutoff, keepCharBudget: recentBudget)
        guard !toSummarize.isEmpty else { return }

        // 解析摘要模型（无则回退到会话模型）
        guard let context = resolveSummaryContext(fallback: model) else { return }

        VerbaLog.summary.notice("触发压缩 会话=\(conversationID.uuidString, privacy: .public) 待摘要=\(toSummarize.count) 条 上限=\(summaryCap) 字")

        // 待摘要文本（只取 user/assistant 有正文的消息）
        var transcript = Self.renderTranscript(toSummarize)
        // 控制喂给摘要模型的输入长度，避免超过其上下文
        let transcriptCap = max(2000, Int(Double(min(budget, context.model.maxContextCharacters)) * 0.7))
        if transcript.count > transcriptCap {
            transcript = "…" + String(transcript.suffix(transcriptCap))
        }

        let prompt = Self.summaryPrompt(existing: conversation.summary ?? "", transcript: transcript, cap: summaryCap)
        let requestMessages: [Message] = [
            Message(role: .system, content: toolText("你是对话摘要器。只输出摘要正文，不要任何前缀、解释或代码围栏。",
                                                     "You are a conversation summarizer. Output only the summary body, with no prefix, explanation, or code fences.")),
            Message(role: .user, content: prompt)
        ]

        do {
            let result = try await LLMService.complete(
                baseURL: ModelsStore.chatEndpoint(for: context.provider),
                apiKey: context.apiKey,
                model: context.model.modelID,
                messages: requestMessages,
                temperature: 0.2,
                maxTokens: max(256, summaryCap / 2)
            )
            let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let newSummary = String(trimmed.prefix(summaryCap))
            store.setSummary(id: conversationID,
                             summary: newSummary,
                             cutoffMessageID: toSummarize.last?.id)
            VerbaLog.summary.notice("摘要已更新 会话=\(conversationID.uuidString, privacy: .public) 长度=\(newSummary.count) 字")
        } catch {
            VerbaLog.summary.error("摘要失败：\(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - 模型解析

    /// 优先使用配置的摘要模型；否则用会话模型。均需有效的 provider 与 Key。
    private func resolveSummaryContext(fallback: ModelConfig) -> (model: ModelConfig, provider: Provider, apiKey: String)? {
        let store = ModelsStore.shared
        if let id = store.summaryModelID,
           let model = store.model(for: id), model.kind == .chat,
           let provider = store.provider(for: model.providerID),
           let key = store.getKey(for: provider), !key.isEmpty {
            return (model, provider, key)
        }
        if let provider = store.provider(for: fallback.providerID),
           let key = store.getKey(for: provider), !key.isEmpty {
            return (fallback, provider, key)
        }
        return nil
    }

    // MARK: - 切分与文本

    static func messages(after cutoff: UUID?, in messages: [Message]) -> [Message] {
        guard let cutoff, let index = messages.firstIndex(where: { $0.id == cutoff }) else {
            return messages
        }
        return Array(messages[(index + 1)...])
    }

    /// 从新到旧累计保留 ≤ keepCharBudget 的原文；再把切分点前移到"用户消息"处，保证轮次组完整。
    private static func prefixForSummary(_ messages: [Message], keepCharBudget: Int) -> [Message] {
        var keepCount = 0
        var used = 0
        for message in messages.reversed() {
            let cost = message.content.count
            if keepCount > 0 && used + cost > keepCharBudget { break }
            used += cost
            keepCount += 1
        }
        var splitIndex = messages.count - keepCount
        // 对齐到用户消息起点，避免拆散一问一答
        while splitIndex < messages.count && messages[splitIndex].role != .user {
            splitIndex += 1
        }
        guard splitIndex > 0 else { return [] }
        return Array(messages[0..<splitIndex])
    }

    private static func renderTranscript(_ messages: [Message]) -> String {
        messages.compactMap { message -> String? in
            // 图片以占位符进入摘要：保留"此处生成过图片"的事实，但不回传图片本身
            let text = ChatViewModel.strippedForContext(message.content)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            switch message.role {
            case .user: return String(format: toolText("用户：%@", "User: %@"), text)
            case .assistant: return String(format: toolText("助手：%@", "Assistant: %@"), text)
            default: return nil
            }
        }
        .joined(separator: "\n\n")
    }

    private static func summaryPrompt(existing: String, transcript: String, cap: Int) -> String {
        var parts: [String] = []
        if existing.isEmpty {
            parts.append(toolText("请将以下对话压缩为简洁摘要，供后续回答时参考。",
                                  "Compress the following conversation into a concise summary for later reference."))
        } else {
            parts.append(toolText("以下是此前的对话摘要，请结合新增对话，输出更新后的摘要。",
                                  "Below is the previous summary; combine it with the new conversation and output an updated summary."))
            parts.append(String(format: toolText("【已有摘要】\n%@", "[Existing summary]\n%@"), existing))
        }
        parts.append(String(format: toolText("【新增对话】\n%@", "[New conversation]\n%@"), transcript))
        parts.append(toolText("""
        要求：
        - 保留用户的目标与偏好、关键事实与结论、未决事项与约束、重要上下文
        - 忽略寒暄与无信息量的内容，可合并重复话题
        - 用简洁的语言，不超过 \(cap) 字
        - 只输出摘要正文
        """, """
        Requirements:
        - Keep the user's goals and preferences, key facts and conclusions, open items and constraints, and important context
        - Ignore pleasantries and low-information content; merge repeated topics
        - Be concise, at most \(cap) characters
        - Output only the summary body
        """))
        return parts.joined(separator: "\n\n")
    }
}
