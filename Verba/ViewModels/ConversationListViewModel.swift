import Foundation

/// 列表级视图模型：负责会话的创建、模型切换、lastUsed 持久化与失效模型回收
@MainActor
final class ConversationListViewModel: ObservableObject {
    let store: ConversationStore
    let models: ModelsStore

    /// 新建会话缺少可用模型时置位，由视图弹出引导提示
    @Published var pendingMissingKind: ConversationKind?

    init(store: ConversationStore, models: ModelsStore = .shared) {
        self.store = store
        self.models = models
        reconcile()
    }

    // MARK: - 新建会话

    /// 新建会话；无可用模型时返回 false 并置位 pendingMissingKind
    @discardableResult
    func newConversation(kind: ConversationKind) -> Bool {
        guard let modelID = resolveModelID(for: kind) else {
            pendingMissingKind = kind
            return false
        }
        store.create(kind: kind, modelConfigID: modelID)
        return true
    }

    /// 优先 lastUsed，其次同 kind 第一个；均无返回 nil
    private func resolveModelID(for kind: ConversationKind) -> UUID? {
        let modelKind = kind.modelKind
        let available = models.models(for: modelKind)
        guard !available.isEmpty else { return nil }
        if let last = lastUsedModelID(for: modelKind),
           available.contains(where: { $0.id == last }) {
            return last
        }
        return available.first?.id
    }

    // MARK: - 模型切换

    func switchModel(_ modelID: UUID, in conversationID: UUID) {
        store.setModelConfig(id: conversationID, modelConfigID: modelID)
        if let model = models.model(for: modelID) {
            setLastUsed(modelID: modelID, for: model.kind)
        }
    }

    /// 会话当前模型是否仍有效（存在且类别匹配）
    func isModelValid(for conversation: Conversation) -> Bool {
        guard let model = models.model(for: conversation.modelConfigID) else { return false }
        return model.kind == conversation.kind.modelKind
    }

    func model(for conversation: Conversation) -> ModelConfig? {
        models.model(for: conversation.modelConfigID)
    }

    func provider(for model: ModelConfig) -> Provider? {
        models.provider(for: model.providerID)
    }

    // MARK: - lastUsed 持久化

    func lastUsedModelID(for kind: ModelKind) -> UUID? {
        guard let raw = UserDefaults.standard.string(forKey: Self.lastUsedKey(kind)) else { return nil }
        return UUID(uuidString: raw)
    }

    func setLastUsed(modelID: UUID, for kind: ModelKind) {
        UserDefaults.standard.set(modelID.uuidString, forKey: Self.lastUsedKey(kind))
    }

    private static func lastUsedKey(_ kind: ModelKind) -> String {
        "lastUsed.\(kind.rawValue).modelID"
    }

    // MARK: - 失效回收

    /// 模型增删后校准会话：模型失效时切换到同 kind 首个可用模型；无可用则保留原值但标记失效
    func reconcile() {
        for conversation in store.conversations {
            let modelKind = conversation.kind.modelKind
            if let current = models.model(for: conversation.modelConfigID),
               current.kind == modelKind {
                continue
            }
            if let fallback = models.models(for: modelKind).first {
                store.setModelConfig(id: conversation.id, modelConfigID: fallback.id)
            }
        }
    }
}

private extension ConversationKind {
    /// 会话类别对应的模型类别
    var modelKind: ModelKind {
        self == .image ? .image : .chat
    }
}
