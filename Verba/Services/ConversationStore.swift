import Foundation

@MainActor
final class ConversationStore: ObservableObject {
    /// 全局共享实例：技能管理页等需要读取会话内容
    static let shared = ConversationStore()

    @Published private(set) var conversations: [Conversation] = []
    @Published var selectedID: UUID?

    private var saveTask: Task<Void, Never>?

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

    /// 写回滚动摘要与其截止消息
    func setSummary(id: UUID, summary: String?, cutoffMessageID: UUID?) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].summary = summary
        conversations[index].summaryCutoffMessageID = cutoffMessageID
        scheduleSave()
    }

    /// 切换某会话的智能体模式（已弃用，保留兼容）
    func setAgentMode(id: UUID, _ on: Bool) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].agentMode = on
        scheduleSave()
    }

    /// 设置某会话使用的智能体（nil = 普通对话）
    func setAgentID(id: UUID, _ agentID: UUID?) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].agentID = agentID
        scheduleSave()
    }

    /// 设置某会话绑定的工作区根目录（nil = 清除）
    func setWorkspace(id: UUID, path: String?) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].workspacePath = path
        scheduleSave()
    }

    /// 摘要截止消息若已不存在（删消息/重新生成后），清空摘要以自愈
    func reconcileSummary(id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        if let cutoff = conversations[index].summaryCutoffMessageID,
           !conversations[index].messages.contains(where: { $0.id == cutoff }) {
            conversations[index].summary = nil
            conversations[index].summaryCutoffMessageID = nil
            scheduleSave()
        }
    }

    @discardableResult
    func create(kind: ConversationKind, modelConfigID: UUID) -> UUID {
        let conversation = Conversation(title: L("新对话"), kind: kind, modelConfigID: modelConfigID)
        conversations.insert(conversation, at: 0)
        selectedID = conversation.id
        scheduleSave()
        return conversation.id
    }

    /// 切换会话使用的模型配置
    func setModelConfig(id: UUID, modelConfigID: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].modelConfigID = modelConfigID
        scheduleSave()
    }

    func delete(id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations.remove(at: index)
        if selectedID == id {
            selectedID = conversations.first?.id
        }
        scheduleSave()
    }

    /// 删除全部会话
    func deleteAll() {
        conversations.removeAll()
        selectedID = nil
        scheduleSave()
    }

    func rename(id: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].title = trimmed
        conversations[index].updatedAt = Date()
        sortAndSave()
    }

    /// 追加消息；若首条用户消息到达且标题仍为默认值，则用其生成标题
    func appendMessages(_ messages: [Message], to id: UUID) {
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[index].messages.append(contentsOf: messages)
        conversations[index].updatedAt = Date()

        let defaultTitle = conversations[index].title == "新对话" || conversations[index].title == L("新对话")
        if defaultTitle,
           let firstUser = conversations[index].messages.first(where: { $0.role == .user }) {
            let prefix = String(firstUser.content.prefix(20))
            if !prefix.isEmpty {
                conversations[index].title = prefix
            }
        }
        sortAndSave()
    }

    /// 流式更新单条消息内容，不重排列表以免抖动
    func updateMessage(id messageID: UUID, content: String, in conversationID: UUID) {
        guard let ci = conversations.firstIndex(where: { $0.id == conversationID }),
              let mi = conversations[ci].messages.firstIndex(where: { $0.id == messageID }) else { return }
        conversations[ci].messages[mi].content = content
        conversations[ci].updatedAt = Date()
        scheduleSave()
    }

    /// 更新消息的任意字段
    func updateMessage(id messageID: UUID, in conversationID: UUID, transform: (inout Message) -> Void) {
        guard let ci = conversations.firstIndex(where: { $0.id == conversationID }),
              let mi = conversations[ci].messages.firstIndex(where: { $0.id == messageID }) else { return }
        transform(&conversations[ci].messages[mi])
        conversations[ci].updatedAt = Date()
        scheduleSave()
    }

    /// 删除指定消息
    func removeMessage(id messageID: UUID, in conversationID: UUID) {
        guard let ci = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[ci].messages.removeAll { $0.id == messageID }
        scheduleSave()
    }

    /// 立即落盘，忽略防抖（退出前调用）
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        saveNow()
    }

    // MARK: - 持久化

    private static func fileURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let bundleID = Bundle.main.bundleIdentifier ?? "com.verba.verba"
        return base
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("conversations.json")
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL()) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([Conversation].self, from: data) else {
            VerbaLog.general.error("会话解码失败，已忽略本地数据")
            return
        }

        conversations = decoded.map { conversation in
            var cleaned = conversation
            // 上次退出时仍在生成的消息统一标记为失败，避免界面卡在生成中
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
        }.sorted { $0.updatedAt > $1.updatedAt }

        selectedID = conversations.first?.id
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            saveNow()
        }
    }

    private func sortAndSave() {
        conversations.sort { $0.updatedAt > $1.updatedAt }
        scheduleSave()
    }

    private func saveNow() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(conversations) else {
            VerbaLog.general.error("会话编码失败")
            return
        }

        let url = Self.fileURL()
        let dir = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            VerbaLog.general.error("会话保存失败：\(error.localizedDescription, privacy: .public)")
        }
    }
}
