import Foundation
import SwiftUI
import AppKit

@MainActor
final class ChatViewModel: ObservableObject {
    /// 联网搜索开关（全局，跨会话共享）
    @Published var searchEnabled: Bool {
        didSet { UserDefaults.standard.set(searchEnabled, forKey: Self.searchEnabledKey) }
    }
    /// 正在生成中的会话集合（驱动侧边栏指示）
    @Published private(set) var generatingConversationIDs: Set<UUID> = []

    let store: ConversationStore
    private let models: ModelsStore

    /// 每个会话的输入态与生成态（懒创建）
    private var generations: [UUID: ConversationGeneration] = [:]

    /// 单次生成内联网搜索/网页抓取的调用上限，避免模型反复检索耗尽轮数
    private static let maxSearchesPerTurn = 2
    private static let maxFetchesPerTurn = 2

    /// 单次生成内的工具调用预算（跨轮次累计）
    private final class ToolBudget {
        var searchCount = 0
        var fetchCount = 0
        var searchedQueries = Set<String>()
    }

    private static let searchEnabledKey = "search.enabled"

    init(store: ConversationStore, models: ModelsStore = .shared) {
        self.store = store
        self.models = models
        // 初始化赋值不触发 didSet，不会重复写入
        self.searchEnabled = UserDefaults.standard.object(forKey: Self.searchEnabledKey) as? Bool ?? false
    }

    // MARK: - 按会话状态

    /// 取某会话的输入/生成态（不存在则创建）
    func generation(for id: UUID) -> ConversationGeneration {
        if let existing = generations[id] { return existing }
        let created = ConversationGeneration()
        generations[id] = created
        return created
    }

    /// 停止某会话的生成
    func cancelGeneration(in id: UUID) {
        VerbaLog.chat.notice("取消生成 会话=\(id.uuidString, privacy: .public)")
        generation(for: id).cancelTask()
        generatingConversationIDs.remove(id)
    }

    /// 移除某会话的状态（删会话时）
    func removeGeneration(in id: UUID) {
        generations[id]?.cancelTask()
        generations[id] = nil
        generatingConversationIDs.remove(id)
    }

    // MARK: - 发送 / 重新生成

    /// 发送当前会话输入框内容
    func send() {
        guard let conversation = store.selectedConversation else { return }
        let generation = generation(for: conversation.id)
        let text = generation.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        generation.inputText = ""
        startGeneration(text: text,
                        appendUserMessage: true,
                        conversationID: conversation.id,
                        generation: generation)
    }

    /// 重新生成：删除该助手消息及其后所有消息，用其之前最近一条用户提问重新回答。
    func regenerate(fromAssistant assistantID: UUID) {
        guard let conversation = store.selectedConversation else { return }
        let generation = generation(for: conversation.id)
        guard !generation.isGenerating else { return }

        let all = store.messages(in: conversation.id)
        guard let assistantIndex = all.firstIndex(where: { $0.id == assistantID }),
              let userIndex = all[..<assistantIndex].lastIndex(where: { $0.role == .user }) else { return }
        let text = all[userIndex].content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        for message in all[assistantIndex...] {
            store.removeMessage(id: message.id, in: conversation.id)
        }
        store.reconcileSummary(id: conversation.id)
        startGeneration(text: text,
                        appendUserMessage: false,
                        conversationID: conversation.id,
                        generation: generation)
    }

    /// 发送核心：解析模型、判定模式，执行工具循环 / 预检索 / 普通对话。
    private func startGeneration(text: String,
                                 appendUserMessage: Bool,
                                 conversationID: UUID,
                                 generation: ConversationGeneration) {
        guard !generation.isGenerating,
              let conversation = store.conversation(id: conversationID) else { return }

        // 解析会话绑定的模型与服务商；失效则给出提示
        guard let model = models.model(for: conversation.modelConfigID),
              model.kind == .chat,
              let provider = models.provider(for: model.providerID) else {
            generation.errorMessage = "当前模型已失效，请在下方切换一个可用模型"
            return
        }
        let baseURL = ModelsStore.chatEndpoint(for: provider)

        // 每题必搜：所有模型都预检索；此时从工具集移除 web_search，避免重复搜索
        let alwaysSearch = searchEnabled && SearchConfigStore.shared.triggerMode == .always
        let toolDefs = BuiltinToolRegistry.activeDefinitions(webSearchEnabled: searchEnabled && !alwaysSearch)
        let useTools = model.supportsTools && !toolDefs.isEmpty
        let preRetrieval = searchEnabled && (alwaysSearch || !model.supportsTools)

        let mode: String
        if alwaysSearch {
            mode = useTools ? "强制预检索+工具" : "强制预检索"
        } else if useTools {
            mode = "工具循环"
        } else if preRetrieval {
            mode = "预检索"
        } else {
            mode = "普通对话"
        }
        VerbaLog.chat.notice("开始生成 会话=\(conversationID.uuidString, privacy: .public) 模型=\(model.modelID, privacy: .public) 模式=\(mode, privacy: .public) tools=\(model.supportsTools, privacy: .public)")

        let tools: [ToolDefinition]? = useTools ? toolDefs : nil
        let includeToolInstruction = useTools
        generation.errorMessage = nil

        if appendUserMessage {
            let userMessage = Message(role: .user, content: text)
            store.appendMessages([userMessage], to: conversationID)
        }

        let start = Date()
        generation.turnStart = start
        generation.isGenerating = true
        generatingConversationIDs.insert(conversationID)
        generation.task = Task { [weak self] in
            guard let self else { return }
            // 读取 API Key 放到主线程之外：Keychain 访问在 ad-hoc 签名下可能弹窗/阻塞
            let apiKey = await self.apiKey(for: provider)
            var extraSystemContext: String?
            if preRetrieval {
                extraSystemContext = await self.performPreRetrieval(query: text,
                                                                    contextLimit: model.maxContextCharacters,
                                                                    generation: generation)
            }
            await self.runToolLoop(conversationID: conversationID,
                                   baseURL: baseURL,
                                   apiKey: apiKey,
                                   model: model,
                                   provider: provider,
                                   tools: tools,
                                   includeToolInstruction: includeToolInstruction,
                                   extraSystemContext: extraSystemContext,
                                   generation: generation)
            let elapsed = Date().timeIntervalSince(start)
            VerbaLog.chat.notice("生成结束 会话=\(conversationID.uuidString, privacy: .public) 耗时=\(String(format: "%.1f", elapsed), privacy: .public)s 取消=\(Task.isCancelled, privacy: .public)")
            if let last = self.store.messages(in: conversationID).last(where: { $0.role == .assistant }) {
                self.store.updateMessage(id: last.id, in: conversationID) { $0.duration = elapsed }
            }
            generation.isGenerating = false
            generation.turnStart = nil
            generation.toolStatus = nil
            generation.generatingMessageID = nil
            generation.task = nil
            self.generatingConversationIDs.remove(conversationID)
        }
    }

    /// 服务商/Key 变更后清空 API Key 缓存
    func clearKeyCache() {
        apiKeyCache.removeAll()
    }

    /// 读取服务商 API Key：命中缓存直接返回，否则在后台线程访问 Keychain，避免阻塞主线程。
    private var apiKeyCache: [UUID: String] = [:]
    private func apiKey(for provider: Provider) async -> String {
        if let cached = apiKeyCache[provider.id] { return cached }
        let key = await Self.readKeychain(account: provider.keychainAccount)
        apiKeyCache[provider.id] = key
        return key
    }

    private static func readKeychain(account: String) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: KeychainStore.read(account: account) ?? "")
            }
        }
    }

    /// 预检索：用用户问题作 query 检索一次，格式化后作为 system 附加上下文。
    private func performPreRetrieval(query: String,
                                     contextLimit: Int,
                                     generation: ConversationGeneration) async -> String {
        let header = "以下是用户问题相关的实时搜索结果，请基于这些信息回答。如果结果不足以回答，如实告知用户。不要编造数据。"
        generation.toolStatus = "正在联网搜索：\(query)"
        defer { generation.toolStatus = nil }
        do {
            let service = try SearchConfigStore.shared.current()
            let count = SearchConfigStore.shared.resultCount
            let results = try await service.search(query: query, count: count)
            VerbaLog.search.notice("预检索 query=\(query, privacy: .public) 结果=\(results.count, privacy: .public) 条")
            guard !results.isEmpty else {
                return header + "\n\n未找到结果"
            }
            let formatted = await SearchWebTool.formatResults(results, contextLimit: contextLimit)
            return header + "\n\n" + formatted
        } catch {
            VerbaLog.search.error("预检索失败 query=\(query, privacy: .public) 错误=\(error.localizedDescription, privacy: .public)")
            return header + "\n\n搜索服务不可用"
        }
    }

    /// 多轮工具调用循环：每轮发起请求，若产生工具调用则执行并继续下一轮。
    /// 流式刷新间隔随文本长度自适应增大，长回复时减少刷新次数、降低主线程布局压力。
    private static func flushInterval(forLength length: Int) -> TimeInterval {
        min(max(0.05 + Double(length) / 100_000, 0.05), 0.3)
    }

    private func runToolLoop(conversationID: UUID,
                             baseURL: String,
                             apiKey: String,
                             model: ModelConfig,
                             provider: Provider,
                             tools: [ToolDefinition]?,
                             includeToolInstruction: Bool,
                             extraSystemContext: String? = nil,
                             generation: ConversationGeneration) async {
        let maxLoops = BuiltinToolRegistry.maxLoops
        let budget = ToolBudget()
        await ConversationSummarizer.shared.ensureSummary(store: store,
                                                          conversationID: conversationID,
                                                          model: model)
        for _ in 0..<maxLoops {
            if Task.isCancelled { return }

            let conversation = store.conversation(id: conversationID)
            let cutoff = conversation?.summaryCutoffMessageID
            let summary = conversation?.summary
            let history = ConversationSummarizer.messages(after: cutoff, in: store.messages(in: conversationID))
                .filter { !($0.role == .assistant && $0.content.isEmpty && ($0.toolCalls?.isEmpty ?? true)) }
            let payload = buildPayload(from: history,
                                       summary: summary,
                                       model: model,
                                       includeToolInstruction: includeToolInstruction,
                                       extraSystemContext: extraSystemContext)

            let placeholder = Message(role: .assistant, content: "", status: .generating)
            store.appendMessages([placeholder], to: conversationID)
            let assistantID = placeholder.id
            generation.streaming.begin(messageID: assistantID)
            generation.generatingMessageID = assistantID

            var generated = ""
            var generatedLength = 0
            var pendingDelta = ""
            var calls: [ToolCall] = []
            var lastFlush = Date()
            var roundPromptTokens = 0
            var roundCompletionTokens = 0
            var hasRealUsage = false
            func flush() {
                generation.streaming.append(pendingDelta)
                pendingDelta = ""
            }
            func commit() {
                store.updateMessage(id: assistantID, content: generated, in: conversationID)
                if !pendingDelta.isEmpty {
                    generation.streaming.append(pendingDelta)
                    pendingDelta = ""
                }
                generation.streaming.finish(messageID: assistantID)
                if generation.generatingMessageID == assistantID {
                    generation.generatingMessageID = nil
                }
            }
            func recordUsage() {
                if hasRealUsage {
                    UsageStore.shared.record(providerID: provider.id,
                                             providerName: provider.name,
                                             modelConfigID: model.id,
                                             modelName: model.displayName,
                                             promptTokens: roundPromptTokens,
                                             completionTokens: roundCompletionTokens,
                                             estimated: false)
                } else {
                    UsageStore.shared.record(providerID: provider.id,
                                             providerName: provider.name,
                                             modelConfigID: model.id,
                                             modelName: model.displayName,
                                             promptTokens: TokenEstimator.estimate(payload),
                                             completionTokens: TokenEstimator.estimate(generated),
                                             estimated: true)
                }
            }
            do {
                for try await event in LLMService.streamChat(baseURL: baseURL,
                                                             apiKey: apiKey,
                                                             model: model.modelID,
                                                             messages: payload,
                                                             temperature: model.temperature,
                                                             maxTokens: model.maxTokens,
                                                             topP: model.topP,
                                                             tools: tools) {
                    try Task.checkCancellation()
                    switch event {
                    case .content(let token):
                        generated += token
                        generatedLength += token.count
                        pendingDelta += token
                        let now = Date()
                        if now.timeIntervalSince(lastFlush) >= Self.flushInterval(forLength: generatedLength) {
                            flush()
                            lastFlush = now
                        }
                    case .toolCall(let call):
                        calls.append(call)
                    case .usage(let prompt, let completion):
                        roundPromptTokens = prompt
                        roundCompletionTokens = completion
                        hasRealUsage = true
                    }
                }
            } catch is CancellationError {
                commit()
                recordUsage()
                store.updateMessage(id: assistantID, in: conversationID) {
                    $0.status = $0.content.isEmpty ? .failed : .done
                }
                return
            } catch {
                commit()
                recordUsage()
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                VerbaLog.chat.error("生成出错 会话=\(conversationID.uuidString, privacy: .public) 错误=\(message, privacy: .public)")
                generation.errorMessage = message
                store.updateMessage(id: assistantID, in: conversationID) { $0.status = .failed }
                return
            }

            commit()
            recordUsage()

            if calls.isEmpty {
                store.updateMessage(id: assistantID, in: conversationID) {
                    if $0.content.isEmpty { $0.content = "（无内容返回）" }
                    $0.status = .done
                }
                return
            }

            store.updateMessage(id: assistantID, in: conversationID) {
                $0.toolCalls = calls
                $0.status = .done
            }
            for call in calls {
                let result = await executeTool(call,
                                               budget: budget,
                                               contextLimit: model.maxContextCharacters,
                                               generation: generation)
                let toolMessage = Message(role: .tool,
                                          content: result,
                                          toolCallID: call.id,
                                          name: call.name)
                store.appendMessages([toolMessage], to: conversationID)
            }
        }

        if let last = store.messages(in: conversationID).last(where: { $0.role == .assistant }) {
            store.updateMessage(id: last.id, in: conversationID) {
                if $0.content.isEmpty {
                    $0.content = "[提示：已达到工具调用上限]"
                } else {
                    $0.content += "\n\n[提示：已达到工具调用上限]"
                }
                $0.status = .done
            }
        }
    }

    /// 执行单个工具调用，交由内置工具注册表分发（失败不抛出，转为可读文本）。
    private func executeTool(_ call: ToolCall,
                             budget: ToolBudget,
                             contextLimit: Int,
                             generation: ConversationGeneration) async -> String {
        guard let tool = BuiltinToolRegistry.tool(named: call.name) else {
            return "未知工具：\(call.name)"
        }
        guard BuiltinToolRegistry.isEnabled(tool) else {
            return "工具 \(tool.displayName) 已停用，未执行。"
        }
        if tool.gatedBySearchToggle && !searchEnabled {
            return "联网搜索已关闭，未执行搜索。"
        }

        switch call.name {
        case SearchWebTool().name:
            let query = (ToolArguments.string(call.arguments, "query") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty, budget.searchedQueries.contains(query) {
                return "查询「\(query)」本轮已搜索过，请基于已有结果直接作答，不要重复搜索。"
            }
            if budget.searchCount >= Self.maxSearchesPerTurn {
                return "本轮联网搜索次数已达上限，请基于已有结果直接作答。"
            }
            budget.searchCount += 1
            if !query.isEmpty { budget.searchedQueries.insert(query) }
        case WebFetchTool().name:
            if budget.fetchCount >= Self.maxFetchesPerTurn {
                return "本轮网页抓取次数已达上限，请基于已有信息直接作答。"
            }
            budget.fetchCount += 1
        default:
            break
        }

        let start = Date()
        let result = await BuiltinToolRegistry.execute(
            call,
            report: { [weak generation] query in generation?.toolStatus = query },
            contextLimit: contextLimit
        )
        VerbaLog.tools.notice("工具=\(call.name, privacy: .public) 耗时=\(String(format: "%.2f", Date().timeIntervalSince(start)), privacy: .public)s 结果=\(result.count, privacy: .public) 字")
        return result
    }

    /// 切换联网搜索开关；未配置搜索服务商时拒绝开启并提示
    func toggleSearchEnabled() {
        if !searchEnabled && SearchConfigStore.shared.providerKind == .none {
            if let id = store.selectedID { generation(for: id).errorMessage = "请先配置搜索服务商" }
            return
        }
        searchEnabled.toggle()
    }

    /// 生成运行时日期时间上下文；对全模型生效，避免模型声称无法获取当前时间
    private static func currentTimeContext() -> String {
        let now = Date()
        let timeZone = TimeZone.current

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "zh_CN")
        dateFormatter.timeZone = timeZone
        dateFormatter.dateFormat = "yyyy-MM-dd EEEE HH:mm"
        let stamp = dateFormatter.string(from: now)

        let offset = timeZone.secondsFromGMT(for: now)
        let sign = offset >= 0 ? "+" : "-"
        let hours = abs(offset) / 3600
        let minutes = abs(offset) % 3600 / 60
        let offsetText = minutes == 0
            ? "UTC\(sign)\(hours)"
            : String(format: "UTC%@%02d:%02d", sign, hours, minutes)

        return "当前时间：\(stamp)（\(timeZone.identifier)，\(offsetText)）。回答涉及日期或时间的问题时，请直接使用该时间，不要声称无法获取当前时间。"
    }

    /// 组装请求消息：system（含时间/提示词/工具规范/预检索/摘要）+ 按预算裁剪的历史。
    private func buildPayload(from history: [Message],
                              summary: String?,
                              model: ModelConfig,
                              includeToolInstruction: Bool,
                              extraSystemContext: String? = nil) -> [Message] {
        var systemParts: [String] = [Self.currentTimeContext()]
        let systemPrompt = model.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !systemPrompt.isEmpty {
            systemParts.append(systemPrompt)
        }
        if includeToolInstruction {
            systemParts.append(LLMService.toolUsageInstruction)
        }
        if let extra = extraSystemContext, !extra.isEmpty {
            systemParts.append(extra)
        }
        if let summary, !summary.isEmpty {
            systemParts.append("此前对话摘要：\n\(summary)")
        }

        let budget = model.maxContextCharacters
        let systemLen = systemParts.joined(separator: "\n\n").count
        let historyBudget = max(1000, budget - systemLen)
        let perMessageCap = max(2000, historyBudget / 2)

        let capped = history.map { Self.capped($0, limit: perMessageCap) }
        let (kept, dropped) = Self.trim(capped, budget: historyBudget)
        if (summary?.isEmpty ?? true), dropped {
            systemParts.append("[较早对话已省略]")
        }

        var messages: [Message] = []
        let systemContent = systemParts.joined(separator: "\n\n")
        if !systemContent.isEmpty {
            messages.append(Message(role: .system, content: systemContent))
        }
        messages.append(contentsOf: kept)
        return messages
    }

    private static func capped(_ message: Message, limit: Int) -> Message {
        guard message.content.count > limit else { return message }
        var copy = message
        copy.content = String(message.content.prefix(limit)) + "…"
        return copy
    }

    private static func trim(_ messages: [Message], budget: Int) -> (kept: [Message], dropped: Bool) {
        var kept: [Message] = []
        var used = 0
        var dropped = false
        for message in messages.reversed() {
            let cost = message.content.count
            if !kept.isEmpty && used + cost > budget {
                dropped = true
                break
            }
            kept.append(message)
            used += cost
        }
        return (Array(kept.reversed()), dropped)
    }
}
