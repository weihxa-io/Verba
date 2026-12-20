import Foundation

@MainActor
final class ConversationStore: ObservableObject {
    /// 全局共享实例：技能管理页等需要读取会话内容
    static let shared = ConversationStore()

    @Published private(set) var conversations: [Conversation] = []
    @Published var selectedID: UUID?

    init() {
        load()
    }

    var selectedConversation: Conversation? {
        guard let id = selectedID else { return nil }
        return conversations.first { $0.id == id }
    }

    func messages(in id: UUID) -> [Message] {
        conversations.first { $0.id == id }?.messages ?? []
    }

    func conversation(id: UUID) -> Conversation? {
        conversations.first { $0.id == id }
    }

    // MARK: - 会话级更新

    private func persistConversation(at index: Int) {
        guard conversations.indices.contains(index) else { return }
        VerbaDB.shared.upsertConversation(conversations[index])
    }

    /// 写回滚动摘要与其截止消息
    func setSummary(id: UUID, summary: String?, cutoffMessageID: UUID?) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].summary = summary
        conversations[index].summaryCutoffMessageID = cutoffMessageID
        persistConversation(at: index)
    }

    /// 切换某会话的智能体模式（已弃用，保留兼容）
    func setAgentMode(id: UUID, _ on: Bool) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].agentMode = on
        persistConversation(at: index)
    }

    /// 设置某会话使用的智能体（nil = 普通对话）
    func setAgentID(id: UUID, _ agentID: UUID?) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].agentID = agentID
        persistConversation(at: index)
    }

    /// 设置某会话绑定的工作区根目录（nil = 清除；清除时工作区模式重置为「工作」）
    func setWorkspace(id: UUID, path: String?) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].workspacePath = path
        if path == nil { conversations[index].workspaceMode = nil }
        persistConversation(at: index)
    }

    /// 设置某会话的工作区模式（仅绑定工作区时有意义）
    func setWorkspaceMode(id: UUID, _ mode: WorkspaceMode) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].workspaceMode = mode
        persistConversation(at: index)
    }

    /// 设置某会话是否自动检索本地知识库
    func setKnowledgeEnabled(id: UUID, _ enabled: Bool) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].knowledgeEnabled = enabled
        persistConversation(at: index)
    }

    /// 摘要截止消息若已不存在（删消息/重新生成后），清空摘要以自愈
    func reconcileSummary(id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        if let cutoff = conversations[index].summaryCutoffMessageID,
           !conversations[index].messages.contains(where: { $0.id == cutoff }) {
            conversations[index].summary = nil
            conversations[index].summaryCutoffMessageID = nil
            persistConversation(at: index)
        }
    }

    @discardableResult
    func create(modelConfigID: UUID) -> UUID {
        let conversation = Conversation(title: L("新对话"), modelConfigID: modelConfigID)
        conversations.insert(conversation, at: 0)
        selectedID = conversation.id
        VerbaDB.shared.upsertConversation(conversation)
        return conversation.id
    }

    /// 切换会话使用的模型配置
    func setModelConfig(id: UUID, modelConfigID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].modelConfigID = modelConfigID
        persistConversation(at: index)
    }

    func delete(id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations.remove(at: index)
        VerbaDB.shared.deleteConversation(id: id)
        if selectedID == id {
            selectedID = conversations.first?.id
        }
    }

    /// 删除全部会话
    func deleteAll() {
        conversations.removeAll()
        selectedID = nil
        VerbaDB.shared.deleteAllConversations()
    }

    func rename(id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].title = trimmed
        conversations[index].updatedAt = Date()
        sortInMemory()
        if let sortedIndex = conversations.firstIndex(where: { $0.id == id }) {
            persistConversation(at: sortedIndex)
        }
    }

    /// 追加消息；若首条用户消息到达且标题仍为默认值，则用其生成标题
    func appendMessages(_ messages: [Message], to id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        let startOrd = conversations[index].messages.count
        conversations[index].messages.append(contentsOf: messages)
        conversations[index].updatedAt = Date()

        let defaultTitle = conversations[index].title == "新对话" || conversations[index].title == L("新对话")
        if defaultTitle,
           let firstUser = conversations[index].messages.first(where: { $0.role == .user }) {
            let prefix = String(firstUser.content.prefix(20))
            if !prefix.isEmpty { conversations[index].title = prefix }
        }

        for (offset, message) in messages.enumerated() {
            VerbaDB.shared.upsertMessage(message, conversationID: id, ord: startOrd + offset)
        }
        persistConversation(at: index)
    }

    /// 流式更新单条消息内容，不重排列表以免抖动
    func updateMessage(id messageID: UUID, content: String, in conversationID: UUID) {
        guard let ci = conversations.firstIndex(where: { $0.id == conversationID }),
              let mi = conversations[ci].messages.firstIndex(where: { $0.id == messageID }) else { return }
        conversations[ci].messages[mi].content = content
        conversations[ci].updatedAt = Date()
        VerbaDB.shared.updateMessageContent(id: messageID, content: content, status: conversations[ci].messages[mi].status)
        persistConversation(at: ci)
    }

    /// 更新消息的任意字段
    func updateMessage(id messageID: UUID, in conversationID: UUID, transform: (inout Message) -> Void) {
        guard let ci = conversations.firstIndex(where: { $0.id == conversationID }),
              let mi = conversations[ci].messages.firstIndex(where: { $0.id == messageID }) else { return }
        transform(&conversations[ci].messages[mi])
        conversations[ci].updatedAt = Date()
        VerbaDB.shared.upsertMessage(conversations[ci].messages[mi], conversationID: conversationID, ord: mi)
        persistConversation(at: ci)
    }

    /// 删除指定消息
    func removeMessage(id messageID: UUID, in conversationID: UUID) {
        guard let ci = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[ci].messages.removeAll { $0.id == messageID }
        VerbaDB.shared.deleteMessage(id: messageID)
    }

    /// 立即落盘（退出前调用）：WAL 已持久化，这里仅确保无未提交事务
    func flush() {}

    // MARK: - 排序

    private func sortInMemory() {
        conversations.sort { $0.updatedAt > $1.updatedAt }
    }

    // MARK: - 持久化 / 迁移

    private static func legacyJSONURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("conversations.json")
    }

    private func load() {
        if VerbaDB.shared.hasConversations() {
            conversations = VerbaDB.shared.loadConversations().map(Self.cleaned)
            selectedID = conversations.first?.id
            return
        }
        migrateLegacyJSONIfNeeded()
    }

    private func migrateLegacyJSONIfNeeded() {
        let url = Self.legacyJSONURL()
        guard let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = (try? decoder.decode([Conversation].self, from: data)) ?? []
        conversations = decoded.map(Self.cleaned).sorted { $0.updatedAt > $1.updatedAt }
        for conversation in conversations {
            VerbaDB.shared.upsertConversation(conversation)
            for (ord, message) in conversation.messages.enumerated() {
                VerbaDB.shared.upsertMessage(message, conversationID: conversation.id, ord: ord)
            }
        }
        selectedID = conversations.first?.id
        try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("bak"))
        VerbaLog.general.notice("会话数据已从 conversations.json 迁移到 SQLite")
    }

    /// 载入时自愈：生成中→失败；去除尾部空助手消息
    private static func cleaned(_ conversation: Conversation) -> Conversation {
        var cleaned = conversation
        for i in cleaned.messages.indices where cleaned.messages[i].status == .generating {
            cleaned.messages[i].status = .failed
            if cleaned.messages[i].content.isEmpty {
                cleaned.messages[i].content = "⚠️ 生成中断"
            }
        }
        while let last = cleaned.messages.last, last.role == .assistant, last.content.isEmpty {
            cleaned.messages.removeLast()
        }
        return cleaned
    }
}
