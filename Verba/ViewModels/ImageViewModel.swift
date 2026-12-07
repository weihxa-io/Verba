import Foundation

/// 图片会话视图模型：调用图片生成接口，落盘并在消息上更新结果
@MainActor
final class ImageViewModel: ObservableObject {
    @Published var inputText: String = ""
    @Published var isGenerating: Bool = false
    @Published var errorMessage: String?

    let store: ConversationStore
    private let models: ModelsStore

    private var generateTask: Task<Void, Never>?
    private var generatingConversationID: UUID?

    init(store: ConversationStore, models: ModelsStore = .shared) {
        self.store = store
        self.models = models
    }

    func send() {
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating, let conversation = store.selectedConversation else { return }

        guard let model = models.model(for: conversation.modelConfigID),
              model.kind == .image else {
            errorMessage = L("当前模型已失效，请在下方切换一个可用模型")
            return
        }

        errorMessage = nil
        inputText = ""

        let userMessage = Message(role: .user, content: text)
        let assistantMessage = Message(role: .assistant, content: "", status: .generating)
        store.appendMessages([userMessage, assistantMessage], to: conversation.id)

        startGeneration(prompt: text,
                        assistantID: assistantMessage.id,
                        conversationID: conversation.id,
                        model: model)
    }

    /// 重新生成失败的消息，从该助手消息往前寻找用户提示词
    func retry(assistantID: UUID, in conversationID: UUID) {
        guard !isGenerating else { return }
        guard let conversation = store.conversations.first(where: { $0.id == conversationID }),
              let model = models.model(for: conversation.modelConfigID),
              model.kind == .image else {
            errorMessage = L("当前模型已失效，请在下方切换一个可用模型")
            return
        }
        guard let mi = conversation.messages.firstIndex(where: { $0.id == assistantID }),
              let user = conversation.messages[..<mi].last(where: { $0.role == .user }) else { return }

        errorMessage = nil
        store.updateMessage(id: assistantID, in: conversationID) { message in
            message.content = ""
            message.imageLocalPath = nil
            message.imageWidth = nil
            message.imageHeight = nil
            message.status = .generating
        }

        startGeneration(prompt: user.content,
                        assistantID: assistantID,
                        conversationID: conversationID,
                        model: model)
    }

    /// 取消当前生成（用于会话被删除等场景）
    func cancel() {
        generateTask?.cancel()
        generateTask = nil
        isGenerating = false
        generatingConversationID = nil
    }

    /// 删除已生成的图片：移除磁盘文件并清空消息中的图片信息，保留文本上下文
    func deleteImage(assistantID: UUID, in conversationID: UUID) {
        guard let conversation = store.conversations.first(where: { $0.id == conversationID }),
              let message = conversation.messages.first(where: { $0.id == assistantID }),
              let fileName = message.imageLocalPath else { return }

        ImageStore.shared.delete(named: fileName)
        store.updateMessage(id: assistantID, in: conversationID) { message in
            message.imageLocalPath = nil
            message.imageWidth = nil
            message.imageHeight = nil
            message.status = .done
            message.content = "图片已删除"
        }
    }

    private func startGeneration(prompt: String,
                                 assistantID: UUID,
                                 conversationID: UUID,
                                 model: ModelConfig) {
        guard let provider = models.provider(for: model.providerID) else {
            errorMessage = L("当前模型已失效，请在下方切换一个可用模型")
            return
        }
        let apiKey = models.getKey(for: provider) ?? ""

        isGenerating = true
        generatingConversationID = conversationID

        generateTask = Task { [weak self] in
            do {
                let data = try await ImageService.generate(prompt: prompt,
                                                           model: model,
                                                           provider: provider,
                                                           apiKey: apiKey)
                guard !Task.isCancelled else { return }
                self?.finishSuccess(data: data, assistantID: assistantID, conversationID: conversationID)
            } catch is CancellationError {
                // 用户取消，不报错、不写盘
            } catch {
                guard !Task.isCancelled else { return }
                self?.finishFailure(error: error, assistantID: assistantID, conversationID: conversationID)
            }
            self?.endGeneration(for: conversationID)
        }
    }

    private func finishSuccess(data: Data, assistantID: UUID, conversationID: UUID) {
        // 会话已被删除则丢弃结果，避免产生孤儿文件
        guard store.conversations.contains(where: { $0.id == conversationID }) else { return }

        let fileName: String
        do {
            fileName = try ImageStore.shared.save(data, for: assistantID)
        } catch {
            finishFailure(error: error, assistantID: assistantID, conversationID: conversationID)
            return
        }

        let size = ImageStore.shared.size(of: data)
        store.updateMessage(id: assistantID, in: conversationID) { message in
            message.imageLocalPath = fileName
            message.imageWidth = size.map { Int($0.width) }
            message.imageHeight = size.map { Int($0.height) }
            message.content = ""
            message.status = .done
        }
    }

    private func finishFailure(error: Error, assistantID: UUID, conversationID: UUID) {
        guard store.conversations.contains(where: { $0.id == conversationID }) else { return }
        store.updateMessage(id: assistantID, in: conversationID) { message in
            message.content = "⚠️ " + error.localizedDescription
            message.status = .failed
        }
    }

    private func endGeneration(for conversationID: UUID) {
        guard generatingConversationID == conversationID else { return }
        isGenerating = false
        generatingConversationID = nil
        generateTask = nil
    }
}
