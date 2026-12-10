import Foundation

/// 后台「整理进知识库」：把当前会话交给模型整理成一篇结构化笔记，再存入本地知识库。
/// 全局单例，独立于会话与视图生命周期（切换会话不中断）；进度由浮窗展示。
@MainActor
final class KnowledgeIngestStore: ObservableObject {
    static let shared = KnowledgeIngestStore()

    enum Phase: Equatable {
        case idle
        case organizing
        case saving
        case done(String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle

    private var task: Task<Void, Never>?

    var isRunning: Bool {
        switch phase {
        case .organizing, .saving: return true
        default: return false
        }
    }

    private init() {}

    func start(conversationID: UUID, store: ConversationStore = .shared) {
        guard !isRunning else { return }
        guard let conversation = store.conversation(id: conversationID) else { return }
        guard RAGStore.shared.isEnabled, !RAGStore.shared.embeddingModels.isEmpty else {
            fail(L("知识库未启用或未配置向量模型（可在「本地知识库」中设置）。"))
            return
        }
        guard let context = resolveContext(conversation: conversation) else {
            fail(L("未找到可用的对话模型或 API Key。"))
            return
        }

        let transcript = Self.transcript(for: conversation, limit: context.model.maxContextCharacters)
        phase = .organizing
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let note = try await Self.organize(transcript: transcript, context: context)
                if Task.isCancelled { return }
                guard !note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    self.fail(L("整理结果为空。"))
                    return
                }
                self.phase = .saving
                let ok = await RAGStore.shared.saveNote(title: note.title, content: note.body)
                if Task.isCancelled { return }
                if ok {
                    self.phase = .done(note.title)
                    ToolNotice.shared.show(message: String(format: L("已保存到知识库：%@"), note.title))
                    self.resetSoon()
                } else {
                    self.fail(L("保存到知识库失败。"))
                }
            } catch {
                if Task.isCancelled { return }
                self.fail((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        phase = .idle
    }

    // MARK: - 辅助

    private func fail(_ message: String) {
        phase = .failed(message)
        resetSoon()
    }

    private func resetSoon() {
        task = nil
        let snapshot = phase
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, self.phase == snapshot else { return }
            self.phase = .idle
        }
    }

    /// 摘要模型优先，回退会话模型（含 provider 与 Key 校验）
    private func resolveContext(conversation: Conversation) -> (model: ModelConfig, provider: Provider, apiKey: String)? {
        let store = ModelsStore.shared
        if let id = store.summaryModelID,
           let model = store.model(for: id), model.kind == .chat,
           let provider = store.provider(for: model.providerID),
           let key = store.getKey(for: provider), !key.isEmpty {
            return (model, provider, key)
        }
        if let model = store.model(for: conversation.modelConfigID), model.kind == .chat,
           let provider = store.provider(for: model.providerID),
           let key = store.getKey(for: provider), !key.isEmpty {
            return (model, provider, key)
        }
        return nil
    }

    // MARK: - 文本 / 调用

    private static func transcript(for conversation: Conversation, limit: Int) -> String {
        let rendered = conversation.messages.compactMap { message -> String? in
            let text = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            switch message.role {
            case .user: return String(format: toolText("用户：%@", "User: %@"), text)
            case .assistant: return String(format: toolText("助手：%@", "Assistant: %@"), text)
            default: return nil
            }
        }
        .joined(separator: "\n\n")

        let cap = max(2000, Int(Double(limit) * 0.7))
        return rendered.count > cap ? "…" + String(rendered.suffix(cap)) : rendered
    }

    private static func organize(transcript: String,
                                 context: (model: ModelConfig, provider: Provider, apiKey: String)) async throws -> (title: String, body: String) {
        let system = toolText("""
        你是知识整理助手。请把用户提供的对话整理成一篇结构化的 Markdown 笔记：
        - 第一行用 `# 标题` 作为笔记标题
        - 之后用分节正文（如背景、关键步骤、结论、必要的代码或命令）
        - 只输出这篇笔记本身，不要任何额外说明或代码围栏
        """, """
        You are a knowledge organizer. Turn the provided conversation into a structured Markdown note:
        - The first line is `# Title`
        - Then sectioned body (background, key steps, conclusions, necessary code/commands)
        - Output only the note itself, with no extra explanation or code fences
        """)
        let user = String(format: toolText("请整理以下对话：\n\n%@", "Organize the following conversation:\n\n%@"), transcript)
        let text = try await LLMService.complete(
            baseURL: ModelsStore.chatEndpoint(for: context.provider),
            apiKey: context.apiKey,
            model: context.model.modelID,
            messages: [Message(role: .system, content: system),
                       Message(role: .user, content: user)],
            temperature: 0.3
        )
        return parse(text)
    }

    private static func parse(_ text: String) -> (title: String, body: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var lines = trimmed.components(separatedBy: "\n")
        guard let first = lines.first else { return (L("会话整理"), "") }
        if first.hasPrefix("#") {
            let title = first.replacingOccurrences(of: "#", with: "").trimmingCharacters(in: .whitespaces)
            lines.removeFirst()
            let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return (title.isEmpty ? L("会话整理") : title, body)
        }
        return (String(first.prefix(40)), trimmed)
    }
}
