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

    /// 编辑某条用户消息：把编辑后的文本作为新消息追加到末尾并生成（不改动历史）
    func editAndResend(userMessageID: UUID, newText: String) {
        guard let conversation = store.selectedConversation,
              store.messages(in: conversation.id).contains(where: { $0.id == userMessageID && $0.role == .user }) else { return }
        sendDerived(text: newText, derivedFrom: userMessageID, kind: .edit)
    }

    /// 重新回答某条用户消息：把其原文作为新消息追加到末尾并生成（不改动历史）
    func retry(fromUser userMessageID: UUID) {
        guard let conversation = store.selectedConversation,
              let message = store.messages(in: conversation.id)
                .first(where: { $0.id == userMessageID && $0.role == .user }) else { return }
        sendDerived(text: message.content, derivedFrom: userMessageID, kind: .reask)
    }

    /// 在末尾追加一条带来源标注的用户消息并生成
    private func sendDerived(text: String, derivedFrom: UUID, kind: DerivationKind) {
        guard let conversation = store.selectedConversation else { return }
        let generation = generation(for: conversation.id)
        guard !generation.isGenerating else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let userMessage = Message(role: .user,
                                  content: trimmed,
                                  derivedFromMessageID: derivedFrom,
                                  derivation: kind)
        store.appendMessages([userMessage], to: conversation.id)
        startGeneration(text: trimmed,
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

        // 输入护栏
        if let hit = GuardrailStore.shared.check(text, scope: .input) {
            if hit.action == .block {
                generation.errorMessage = String(format: L("已拦截：输入触发护栏「%@」"), hit.ruleName)
                return
            }
            ToolNotice.shared.show(message: String(format: L("输入触发护栏：%@"), hit.ruleName))
        }

        // 解析会话绑定的模型与服务商；失效则给出提示
        guard let model = models.model(for: conversation.modelConfigID),
              model.kind == .chat,
              let provider = models.provider(for: model.providerID) else {
            generation.errorMessage = L("当前模型已失效，请在下方切换一个可用模型")
            return
        }
        let baseURL = ModelsStore.chatEndpoint(for: provider)

        // 解析会话使用的智能体（可为 nil）
        let agent = conversation.agentID.flatMap { AgentStore.shared.agent(for: $0) }

        // 每题必搜：所有模型都预检索；此时从工具集移除 web_search，避免重复搜索
        let alwaysSearch = searchEnabled && SearchConfigStore.shared.triggerMode == .always
        // 基础工具集（全局 + 技能工具 + MCP）；智能体的工具收窄/规划委派/交接在工具循环里按「当前智能体」每轮计算
        var baseDefs = BuiltinToolRegistry.activeDefinitions(webSearchEnabled: searchEnabled && !alwaysSearch)
        if SkillStore.shared.isEnabled {
            baseDefs.append(LoadSkillTool().definition)
            baseDefs.append(ReadSkillResourceTool().definition)
            if SkillStore.shared.allowScripts {
                baseDefs.append(RunSkillScriptTool().definition)
            }
        }
        baseDefs.append(contentsOf: MCPManager.shared.toolDefinitions)
        baseDefs.append(contentsOf: CustomToolStore.shared.toolDefinitions)
        // 工作区相关：未选工作区时移除需要工作区的工具；非 Git 仓库时移除 git 工具
        let workspaceRoot = WorkspaceStore.shared.rootURL(for: conversation)
        if workspaceRoot == nil {
            let workspaceTools: Set<String> = [
                ListDirTool().name, SearchTextTool().name, EditFileTool().name, WriteFileTool().name,
                DeleteFileTool().name, RunCommandTool().name, RunTaskTool().name,
                GitStatusTool().name, GitDiffTool().name
            ]
            baseDefs.removeAll { workspaceTools.contains($0.function.name) }
        } else if let root = workspaceRoot, !WorkspacePath.isGitRepo(root) {
            let gitToolNames: Set<String> = [GitStatusTool().name, GitDiffTool().name]
            baseDefs.removeAll { gitToolNames.contains($0.function.name) }
        }
        let useTools = model.supportsTools && (!baseDefs.isEmpty || agent != nil)
        let preRetrieval = searchEnabled && (alwaysSearch || !model.supportsTools)

        // 手动选中的技能一次性生效；随后清除，避免影响后续消息
        let forcedSkillID = generation.forcedSkillID
        generation.forcedSkillID = nil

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

        let tools: [ToolDefinition]? = useTools ? baseDefs : nil
        let includeToolInstruction = useTools
        generation.errorMessage = nil

        // 运行轨迹（可观测时间线）
        let runID = TraceStore.shared.beginRun(conversationID: conversationID)
        generation.traceRunID = runID
        TraceStore.shared.record(runID, TraceEvent(
            kind: .runStart,
            title: toolText("开始生成", "Start"),
            detail: String(format: toolText("模型 %@ · 模式 %@", "Model %@ · Mode %@"), model.modelID, mode)
                + (agent.map { String(format: toolText(" · 智能体 %@", " · Agent %@"), $0.name) } ?? "")
        ))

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
            let tKey = Date()
            // 读取 API Key 放到主线程之外：Keychain 访问在 ad-hoc 签名下可能弹窗/阻塞
            let apiKey = await self.apiKey(for: provider)
            let tPre = Date()
            var contexts: [String] = []
            if let root = workspaceRoot {
                contexts.append(String(format: toolText("当前工作区根目录：%@。文件相关操作请使用相对路径。",
                                                        "Current workspace root: %@. Use relative paths for file operations."), root.path))
            }
            // 是否自动检索知识库：本会话开关（缺省关）；熄灭时由模型按需调用 search_knowledge
            var ragHits: [RAGStore.RAGHit] = []
            generation.usedKnowledgeSearch = false
            RAGStore.shared.resetLastHits()
            if conversation.knowledgeEnabled ?? false {
                let result = await RAGStore.shared.retrieve(for: text)
                ragHits = result.hits
                if let rag = result.context { contexts.append(rag) }
            }
            if preRetrieval {
                let search = await self.performPreRetrieval(query: text,
                                                            contextLimit: model.maxContextCharacters,
                                                            generation: generation)
                contexts.append(search)
            }
            let extraSystemContext: String? = contexts.isEmpty ? nil : contexts.joined(separator: "\n\n")
            VerbaLog.chat.notice("准备阶段 读Key=\(String(format: "%.2f", tPre.timeIntervalSince(tKey)), privacy: .public)s 预检索/RAG=\(String(format: "%.2f", Date().timeIntervalSince(tPre)), privacy: .public)s")
            await self.runToolLoop(conversationID: conversationID,
                                   baseURL: baseURL,
                                   apiKey: apiKey,
                                   model: model,
                                   provider: provider,
                                   tools: tools,
                                   includeToolInstruction: includeToolInstruction,
                                   extraSystemContext: extraSystemContext,
                                   forcedSkillID: forcedSkillID,
                                   initialAgent: agent,
                                   generation: generation)
            let elapsed = Date().timeIntervalSince(start)
            VerbaLog.chat.notice("生成结束 会话=\(conversationID.uuidString, privacy: .public) 耗时=\(String(format: "%.1f", elapsed), privacy: .public)s 取消=\(Task.isCancelled, privacy: .public)")
            // 命中来源：自动检索优先；否则若本轮模型调用了 search_knowledge，用其命中
            let hits = !ragHits.isEmpty ? ragHits
                     : (generation.usedKnowledgeSearch ? RAGStore.shared.lastHits : [])
            if let last = self.store.messages(in: conversationID).last(where: { $0.role == .assistant }) {
                self.store.updateMessage(id: last.id, in: conversationID) {
                    $0.duration = elapsed
                    $0.traceRunID = runID
                    if !hits.isEmpty {
                        $0.knowledgeSources = hits.map(\.path)
                        $0.knowledgeScores = hits.map(\.score)
                        $0.knowledgeSourceNames = hits.map(\.name)
                        var images: [String] = []
                        var seen = Set<String>()
                        for hit in hits {
                            for image in hit.images where seen.insert(image).inserted { images.append(image) }
                        }
                        $0.knowledgeImages = images.isEmpty ? nil : images
                    }
                }
                // 输出护栏
                if let hit = GuardrailStore.shared.check(last.content, scope: .output) {
                    TraceStore.shared.record(runID, TraceEvent(
                        kind: .guardrail, title: toolText("输出触发护栏", "Output triggered guardrail"), detail: hit.ruleName,
                        status: hit.action == .block ? .failed : .done))
                    if hit.action == .warn {
                        ToolNotice.shared.show(message: String(format: L("输出触发护栏：%@"), hit.ruleName))
                    }
                }
            }
            TraceStore.shared.record(runID, TraceEvent(
                kind: .runEnd,
                title: Task.isCancelled ? toolText("已取消", "Canceled") : toolText("完成", "Done"),
                detail: String(format: toolText("总耗时 %.1fs", "Total %.1fs"), elapsed),
                status: Task.isCancelled ? .failed : .done,
                durationMs: Int(elapsed * 1000)
            ))
            TraceStore.shared.finish(runID)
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
        let header = toolText("以下是用户问题相关的实时搜索结果，请基于这些信息回答。如果结果不足以回答，如实告知用户。不要编造数据。",
                              "Below are real-time search results relevant to the user's question. Answer based on them. If they are insufficient, tell the user honestly; do not fabricate data.")
        generation.toolStatus = String(format: toolText("正在联网搜索：%@", "Searching the web: %@"), query)
        defer { generation.toolStatus = nil }
        do {
            let service = try SearchConfigStore.shared.current()
            let count = SearchConfigStore.shared.resultCount
            let results = try await service.search(query: query, count: count)
            VerbaLog.search.notice("预检索 query=\(query, privacy: .public) 结果=\(results.count, privacy: .public) 条")
            guard !results.isEmpty else {
                return header + L("\n\n未找到结果")
            }
            let formatted = await SearchWebTool.formatResults(results, contextLimit: contextLimit)
            return header + "\n\n" + formatted
        } catch {
            VerbaLog.search.error("预检索失败 query=\(query, privacy: .public) 错误=\(error.localizedDescription, privacy: .public)")
            return header + L("\n\n搜索服务不可用")
        }
    }

    /// 多轮工具调用循环：每轮发起请求，若产生工具调用则执行并继续下一轮。
    /// 流式刷新间隔随文本长度自适应增大，长回复时减少刷新次数、降低主线程布局压力。
    private static func flushInterval(forLength length: Int) -> TimeInterval {
        min(max(0.1 + Double(length) / 100_000, 0.1), 0.3)
    }

    private func runToolLoop(conversationID: UUID,
                             baseURL: String,
                             apiKey: String,
                             model: ModelConfig,
                             provider: Provider,
                             tools: [ToolDefinition]?,
                             includeToolInstruction: Bool,
                             extraSystemContext: String? = nil,
                             forcedSkillID: String? = nil,
                             initialAgent: AgentConfig? = nil,
                             generation: ConversationGeneration) async {
        let maxLoops = BuiltinToolRegistry.maxLoops
        let budget = ToolBudget()
        // 工作区上下文：按当前会话绑定的工作区根目录 + 全局开关构建
        let toolContext = ToolContext(
            workspaceRoot: WorkspaceStore.shared.rootURL(for: store.conversation(id: conversationID)),
            allowWrite: WorkspaceStore.shared.allowWrite,
            allowShell: WorkspaceStore.shared.allowShell
        )
        let forcedSkill = forcedSkillID.flatMap { SkillStore.shared.skill(id: $0) }
        // 工具收窄范围：强制技能或已载入技能的 tools: 声明（只收不授）
        var activeScope: Set<String>? = forcedSkill?.declaredTools.map(Set.init)
        // 运行期「当前智能体」（可被 handoff 交接改变）
        let agentState = AgentRunState(initialAgent)
        await ConversationSummarizer.shared.ensureSummary(store: store,
                                                          conversationID: conversationID,
                                                          model: model)
        for round in 0..<maxLoops {
            if Task.isCancelled { return }

            let currentAgent = agentState.agent
            let agentToolScope: Set<String>? = currentAgent?.toolIDs.map(Set.init)
            let planning = currentAgent?.planning ?? false
            let delegation = currentAgent?.delegation ?? false
            let skillCatalog = includeToolInstruction
                ? SkillStore.shared.catalogText(restrictTo: currentAgent?.skillIDs.map(Set.init))
                : nil
            let handoffCatalog = Self.handoffCatalog(currentAgent)

            let buildStart = Date()
            let conversation = store.conversation(id: conversationID)
            let cutoff = conversation?.summaryCutoffMessageID
            let summary = conversation?.summary
            let history = ConversationSummarizer.messages(after: cutoff, in: store.messages(in: conversationID))
                .filter { !($0.role == .assistant && $0.content.isEmpty && ($0.toolCalls?.isEmpty ?? true)) }
            let payload = buildPayload(from: history,
                                       summary: summary,
                                       model: model,
                                       includeToolInstruction: includeToolInstruction,
                                       extraSystemContext: extraSystemContext,
                                       skillCatalog: skillCatalog,
                                       forcedSkill: forcedSkill,
                                       includeAgent: planning || delegation,
                                       agentSystemPrompt: currentAgent?.systemPrompt,
                                       overrideModelPrompt: currentAgent?.overrideModelPrompt ?? false,
                                       handoffCatalog: handoffCatalog)
            let payloadMs = Int(Date().timeIntervalSince(buildStart) * 1000)
            let payloadChars = payload.reduce(0) { $0 + $1.content.count }

            let placeholder = Message(role: .assistant, content: "", status: .generating)
            store.appendMessages([placeholder], to: conversationID)
            let assistantID = placeholder.id
            generation.streaming.begin(messageID: assistantID)
            generation.generatingMessageID = assistantID
            TranscriptController.shared.streamBegin(id: assistantID, conversationID: conversationID, start: Date())

            var generated = ""
            var generatedReasoning = ""
            var generatedLength = 0
            var pendingDelta = ""
            var calls: [ToolCall] = []
            var lastFlush = Date()
            var roundPromptTokens = 0
            var roundCompletionTokens = 0
            var roundReasoningTokens: Int?
            var hasRealUsage = false
            var firstTokenAt: Date?
            var finishReason: String?
            func flush() {
                generation.streaming.append(pendingDelta)
                TranscriptController.shared.streamUpdate(id: assistantID,
                                                         blocks: generation.streaming.blocks,
                                                         tail: generation.streaming.tail)
                pendingDelta = ""
            }
            func commit() {
                store.updateMessage(id: assistantID, content: generated, in: conversationID)
                if !generatedReasoning.isEmpty {
                    store.updateMessage(id: assistantID, in: conversationID) {
                        $0.reasoning = generatedReasoning
                        $0.reasoningTokens = roundReasoningTokens
                    }
                }
                if !pendingDelta.isEmpty {
                    generation.streaming.append(pendingDelta)
                    TranscriptController.shared.streamUpdate(id: assistantID,
                                                             blocks: generation.streaming.blocks,
                                                             tail: generation.streaming.tail)
                    pendingDelta = ""
                }
                generation.streaming.finish(messageID: assistantID)
                if generation.generatingMessageID == assistantID {
                    generation.generatingMessageID = nil
                }
                if let message = store.messages(in: conversationID).first(where: { $0.id == assistantID }) {
                    TranscriptController.shared.streamFinalize(id: assistantID, message: message)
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
            var roundDefs = tools ?? []
            if let agentToolScope {
                let infra: Set<String> = [LoadSkillTool().name, ReadSkillResourceTool().name]
                roundDefs = roundDefs.filter { agentToolScope.contains($0.function.name) || infra.contains($0.function.name) }
            }
            if planning { roundDefs.append(AgentTools.todoWriteDefinition) }
            if delegation {
                roundDefs.append(AgentTools.delegateDefinition)
                if AgentStore.shared.allAgents.count > 1 { roundDefs.append(AgentTools.handoffDefinition) }
            }
            let roundTools = (tools == nil) ? nil : Self.scopedTools(roundDefs, scope: activeScope)
            let roundStart = Date()
            TraceStore.shared.record(generation.traceRunID, TraceEvent(
                kind: .modelRequest,
                title: String(format: toolText("第 %d 轮请求", "Round %d request"), round + 1),
                detail: String(format: toolText("%d 条消息 · %d 个工具", "%d messages · %d tools"), payload.count, roundTools?.count ?? 0),
                status: .running
            ))
            do {
                for try await event in LLMService.streamChat(baseURL: baseURL,
                                                             apiKey: apiKey,
                                                             model: model.modelID,
                                                             messages: payload,
                                                             temperature: model.temperature,
                                                             maxTokens: model.maxTokens,
                                                             topP: model.topP,
                                                             tools: roundTools) {
                    try Task.checkCancellation()
                    switch event {
                    case .content(let token):
                        if firstTokenAt == nil { firstTokenAt = Date() }
                        if generation.toolStatus != nil { generation.toolStatus = nil }
                        generated += token
                        generatedLength += token.count
                        pendingDelta += token
                        let now = Date()
                        if now.timeIntervalSince(lastFlush) >= Self.flushInterval(forLength: generatedLength) {
                            flush()
                            lastFlush = now
                        }
                    case .reasoning(let text):
                        generatedReasoning += text
                        if generation.toolStatus == nil {
                            generation.toolStatus = toolText("思考中…", "Thinking…")
                        }
                    case .toolCall(let call):
                        calls.append(call)
                    case .usage(let prompt, let completion, let reasoningTokens):
                        roundPromptTokens = prompt
                        roundCompletionTokens = completion
                        if let reasoningTokens { roundReasoningTokens = reasoningTokens }
                        hasRealUsage = true
                    case .finished(let reason):
                        finishReason = reason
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
                TraceStore.shared.record(generation.traceRunID, TraceEvent(kind: .error, title: toolText("生成出错", "Generation error"), detail: message, status: .failed))
                generation.errorMessage = message
                store.updateMessage(id: assistantID, in: conversationID) { $0.status = .failed }
                return
            }

            TraceStore.shared.record(generation.traceRunID, TraceEvent(
                kind: .modelResponse,
                title: toolText("模型返回", "Model response"),
                detail: (!generated.isEmpty ? String(format: toolText("%d 字", "%d chars"), generated.count)
                         : (calls.isEmpty ? toolText("空", "Empty")
                            : String(format: toolText("请求调用 %d 个工具", "Requests %d tools"), calls.count))),
                status: .done,
                durationMs: Int(Date().timeIntervalSince(roundStart) * 1000),
                tokens: hasRealUsage ? (roundPromptTokens + roundCompletionTokens) : nil
            ))
            let firstTokenText = firstTokenAt.map { String(format: "%.2f", $0.timeIntervalSince(roundStart)) } ?? "-"
            VerbaLog.chat.notice("第 \(round + 1) 轮 构建=\(payloadMs)ms 消息=\(payload.count) 字数=\(payloadChars) 工具=\(roundTools?.count ?? 0) 首字=\(firstTokenText)s 总=\(String(format: "%.2f", Date().timeIntervalSince(roundStart)))s tokens=\(hasRealUsage ? roundPromptTokens + roundCompletionTokens : 0) 正文=\(generated.count) 推理=\(generatedReasoning.count) finish=\(finishReason ?? "无")")
            commit()
            recordUsage()

            if calls.isEmpty {
                store.updateMessage(id: assistantID, in: conversationID) {
                    if $0.content.isEmpty {
                        if generatedReasoning.isEmpty {
                            $0.content = finishReason == "length"
                                ? L("（模型达到输出上限，未返回正文。可提高 Max Tokens 后重试。）")
                                : L("（模型未返回内容：可能被服务端中断或被安全策略拦截。）")
                        }
                        // 有推理内容时不填占位：由「思考过程」区块展示
                    } else if finishReason == "length" {
                        $0.content += L("\n\n（输出达到上限被截断，可提高 Max Tokens。）")
                    }
                    $0.reasoning = generatedReasoning.isEmpty ? nil : generatedReasoning
                    $0.reasoningTokens = generatedReasoning.isEmpty ? nil : roundReasoningTokens
                    $0.status = .done
                }
                return
            }

            store.updateMessage(id: assistantID, in: conversationID) {
                $0.toolCalls = calls
                $0.status = .done
            }
            for call in calls {
                if call.name == SearchKnowledgeTool().name { generation.usedKnowledgeSearch = true }
                // 执行前计算展示详情（改动 diff / 命令），用于审批弹窗与会话内联展示
                let detail = await ToolPresentation.detail(for: call, context: toolContext)
                let result = await executeTool(call,
                                               budget: budget,
                                               contextLimit: model.maxContextCharacters,
                                               toolContext: toolContext,
                                               detail: detail,
                                               baseURL: baseURL,
                                               apiKey: apiKey,
                                               model: model,
                                               provider: provider,
                                               agentState: agentState,
                                               generation: generation)
                let toolMessage = Message(role: .tool,
                                          content: result,
                                          toolCallID: call.id,
                                          name: call.name,
                                          toolDetail: detail)
                store.appendMessages([toolMessage], to: conversationID)
            }
            // 载入技能后按其 tools: 声明收窄后续可用工具
            for call in calls where call.name == LoadSkillTool().name {
                if let id = ToolArguments.string(call.arguments, "id"),
                   let loaded = SkillStore.shared.skill(id: id),
                   let declared = loaded.declaredTools, !declared.isEmpty {
                    activeScope = Set(declared)
                }
            }
        }

        if let last = store.messages(in: conversationID).last(where: { $0.role == .assistant }) {
            store.updateMessage(id: last.id, in: conversationID) {
                if $0.content.isEmpty {
                    $0.content = L("[提示：已达到工具调用上限]")
                } else {
                    $0.content += L("\n\n[提示：已达到工具调用上限]")
                }
                $0.status = .done
            }
        }
    }

    /// 执行单个工具调用，交由内置工具注册表分发（失败不抛出，转为可读文本）。
    private func executeTool(_ call: ToolCall,
                             budget: ToolBudget,
                             contextLimit: Int,
                             toolContext: ToolContext,
                             detail: String?,
                             baseURL: String,
                             apiKey: String,
                             model: ModelConfig,
                             provider: Provider,
                             agentState: AgentRunState,
                             generation: ConversationGeneration) async -> String {
        let traceRunID = generation.traceRunID

        // 工具审批策略（人在环）
        let policy = GuardrailStore.shared.policy(for: call.name)
        if policy == .deny {
            return String(format: L("工具 %@ 已被策略禁止。"), call.name)
        }
        if policy == .ask, !ToolConfirmation.shared.isApproved(call.name) {
            let argsHint = call.arguments.count > 200 ? String(call.arguments.prefix(200)) + "…" : call.arguments
            let base = String(format: L("模型请求调用工具：%@\n\n参数：%@"), call.name, argsHint.isEmpty ? L("（无）") : argsHint)
            let allowed = await ToolConfirmation.shared.request(
                title: L("工具审批"),
                message: detail == nil ? base : String(format: L("模型请求调用工具：%@"), call.name),
                confirmTitle: L("允许"),
                diff: detail,
                toolName: call.name
            )
            guard allowed else { return String(format: L("已拒绝执行 %@。"), call.name) }
        }

        // MCP 工具：转发给外部 MCP 服务器
        if MCPManager.shared.isMCPTool(call.name) {
            let start = Date()
            TraceStore.shared.record(traceRunID, TraceEvent(kind: .toolCall, title: call.name, status: .running))
            let result = await MCPManager.shared.callTool(exposedName: call.name, argumentsJSON: call.arguments)
            TraceStore.shared.record(traceRunID, TraceEvent(
                kind: .toolResult, title: toolText("MCP 返回", "MCP result"), detail: String(format: toolText("%d 字", "%d chars"), result.count), status: .done,
                durationMs: Int(Date().timeIntervalSince(start) * 1000)))
            return result
        }

        // 自定义工具（HTTP / 本地命令）
        if CustomToolStore.shared.isCustomTool(call.name) {
            let start = Date()
            TraceStore.shared.record(traceRunID, TraceEvent(kind: .toolCall, title: call.name, status: .running))
            let result = await CustomToolStore.shared.callTool(exposedName: call.name, argumentsJSON: call.arguments, context: toolContext)
            TraceStore.shared.record(traceRunID, TraceEvent(
                kind: .toolResult, title: toolText("自定义工具返回", "Custom tool result"), detail: String(format: toolText("%d 字", "%d chars"), result.count), status: .done,
                durationMs: Int(Date().timeIntervalSince(start) * 1000)))
            return result
        }

        // 智能体工具：规划（todo_write）与子代理（delegate），单独分发
        if call.name == AgentTools.todoWriteName {
            let todos = AgentTools.parseTodos(call.arguments)
            generation.todos = todos
            let done = todos.filter { $0.status == .completed }.count
            TraceStore.shared.record(traceRunID, TraceEvent(
                kind: .todo, title: toolText("更新任务计划", "Update task plan"),
                detail: String(format: toolText("完成 %d/%d", "Done %d/%d"), done, todos.count)))
            let list = todos.map { "\($0.status == .completed ? "[x]" : "[ ]") \($0.content)" }.joined(separator: "\n")
            return String(format: L("已更新待办（%d/%d）：\n%@"), done, todos.count, list)
        }
        if call.name == AgentTools.delegateName {
            guard let task = ToolArguments.string(call.arguments, "task") else {
                return L("委派失败：缺少 task")
            }
            let subTools = BuiltinToolRegistry.activeDefinitions(webSearchEnabled: searchEnabled)
            await MainActor.run { generation.toolStatus = toolText("子代理处理中…", "Sub-agent working…") }
            let subStart = Date()
            TraceStore.shared.record(traceRunID, TraceEvent(
                kind: .subAgent, title: toolText("委派子代理", "Delegate to sub-agent"), detail: String(task.prefix(80)), status: .running))
            let result = await SubAgentRunner.run(task: task,
                                                  baseURL: baseURL,
                                                  apiKey: apiKey,
                                                  model: model,
                                                  provider: provider,
                                                  tools: subTools,
                                                  report: { [weak generation] status in generation?.toolStatus = status })
            await MainActor.run { generation.toolStatus = nil }
            TraceStore.shared.record(traceRunID, TraceEvent(
                kind: .subAgent, title: toolText("子代理返回", "Sub-agent result"), detail: String(format: toolText("%d 字", "%d chars"), result.count), status: .done,
                durationMs: Int(Date().timeIntervalSince(subStart) * 1000)))
            VerbaLog.tools.notice("子代理完成 任务长度=\(task.count, privacy: .public) 结果=\(result.count, privacy: .public) 字")
            return String(format: L("子代理的结论：\n\n%@"), result)
        }
        if call.name == AgentTools.handoffName {
            guard let target = ToolArguments.string(call.arguments, "agent") else {
                return L("交接失败：缺少 agent")
            }
            let all = AgentStore.shared.allAgents
            guard let next = all.first(where: { $0.id.uuidString == target || $0.name == target })
                    ?? all.first(where: { $0.name.contains(target) }) else {
                return String(format: L("未找到智能体：%@。可交接：%@"), target, all.map(\.name).joined(separator: "、"))
            }
            agentState.agent = next
            let reason = ToolArguments.string(call.arguments, "reason") ?? ""
            TraceStore.shared.record(traceRunID, TraceEvent(
                kind: .handoff, title: String(format: toolText("交接给 %@", "Handoff to %@"), next.name), detail: reason.isEmpty ? nil : reason))
            VerbaLog.chat.notice("交接智能体 → \(next.name, privacy: .public)")
            return String(format: L("已交接给智能体《%@》。请按新角色继续处理，不必重复已完成的工作。"), next.name)
        }

        // 运行技能脚本（默认关，逐次确认）
        if call.name == RunSkillScriptTool().name {
            let store = SkillStore.shared
            guard store.isEnabled, store.allowScripts else {
                return L("技能脚本未启用（可在「技能」设置中开启）。")
            }
            guard let id = ToolArguments.string(call.arguments, "id"),
                  let file = ToolArguments.string(call.arguments, "file"),
                  let skill = store.skill(id: id) else {
                return L("运行脚本失败：参数不完整或技能不存在。")
            }
            let args = ToolArguments.string(call.arguments, "args") ?? ""
            if !ToolConfirmation.shared.isApproved(call.name) {
                let allowed = await ToolConfirmation.shared.request(
                    title: L("运行技能脚本"),
                    message: String(format: L("即将运行技能《%@》中的脚本：\n\n%@ %@\n\n该脚本会在本机执行，可能访问你的文件或网络。请确认来源可信后再运行。"), skill.name, file, args),
                    confirmTitle: L("运行"),
                    toolName: call.name
                )
                guard allowed else { return L("已取消运行脚本。") }
            }
            let scriptStart = Date()
            TraceStore.shared.record(traceRunID, TraceEvent(
                kind: .toolCall, title: toolText("运行技能脚本", "Run skill script"), detail: "\(skill.name) / \(file)", status: .running))
            do {
                let output = try await SkillScriptRunner.run(skill: skill, file: file, args: args)
                VerbaLog.tools.notice("运行技能脚本 skill=\(id, privacy: .public) file=\(file, privacy: .public)")
                TraceStore.shared.record(traceRunID, TraceEvent(
                    kind: .toolResult, title: toolText("脚本输出", "Script output"), detail: String(format: toolText("%d 字", "%d chars"), output.count), status: .done,
                    durationMs: Int(Date().timeIntervalSince(scriptStart) * 1000)))
                return output
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                TraceStore.shared.record(traceRunID, TraceEvent(
                    kind: .error, title: toolText("脚本运行失败", "Script failed"), detail: message, status: .failed))
                return String(format: L("运行脚本失败：%@"), message)
            }
        }

        // 技能工具：动态注入，不在内置工具表内，单独分发
        if call.name == LoadSkillTool().name || call.name == ReadSkillResourceTool().name {
            guard SkillStore.shared.isEnabled else { return L("技能功能未启用。") }
            let skillTool: BuiltinTool = call.name == LoadSkillTool().name ? LoadSkillTool() : ReadSkillResourceTool()
            let start = Date()
            TraceStore.shared.record(traceRunID, TraceEvent(kind: .toolCall, title: String(format: toolText("技能工具 %@", "Skill tool %@"), call.name), status: .running))
            let result = await skillTool.execute(arguments: call.arguments,
                                                 report: { [weak generation] status in generation?.toolStatus = status },
                                                 contextLimit: contextLimit)
            VerbaLog.tools.notice("技能工具=\(call.name, privacy: .public) 耗时=\(String(format: "%.2f", Date().timeIntervalSince(start)), privacy: .public)s 结果=\(result.count, privacy: .public) 字")
            TraceStore.shared.record(traceRunID, TraceEvent(
                kind: .toolResult, title: toolText("技能工具返回", "Skill tool result"), detail: String(format: toolText("%d 字", "%d chars"), result.count), status: .done,
                durationMs: Int(Date().timeIntervalSince(start) * 1000)))
            return result
        }

        guard let tool = BuiltinToolRegistry.tool(named: call.name) else {
            return String(format: L("未知工具：%@"), call.name)
        }
        guard BuiltinToolRegistry.isEnabled(tool) else {
            return String(format: L("工具 %@ 已停用，未执行。"), tool.displayName)
        }
        if tool.gatedBySearchToggle && !searchEnabled {
            return L("联网搜索已关闭，未执行搜索。")
        }

        switch call.name {
        case SearchWebTool().name:
            let query = (ToolArguments.string(call.arguments, "query") ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !query.isEmpty, budget.searchedQueries.contains(query) {
                return String(format: L("查询「%@」本轮已搜索过，请基于已有结果直接作答，不要重复搜索。"), query)
            }
            if budget.searchCount >= Self.maxSearchesPerTurn {
                return L("本轮联网搜索次数已达上限，请基于已有结果直接作答。")
            }
            budget.searchCount += 1
            if !query.isEmpty { budget.searchedQueries.insert(query) }
        case WebFetchTool().name:
            if budget.fetchCount >= Self.maxFetchesPerTurn {
                return L("本轮网页抓取次数已达上限，请基于已有信息直接作答。")
            }
            budget.fetchCount += 1
        default:
            break
        }

        let start = Date()
        let argsHint = call.arguments.count > 120 ? String(call.arguments.prefix(120)) + "…" : call.arguments
        TraceStore.shared.record(traceRunID, TraceEvent(
            kind: .toolCall, title: String(format: toolText("调用 %@", "Call %@"), call.name), detail: argsHint.isEmpty ? nil : argsHint, status: .running))
        let result = await BuiltinToolRegistry.execute(
            call,
            report: { [weak generation] query in generation?.toolStatus = query },
            contextLimit: contextLimit,
            context: toolContext
        )
        VerbaLog.tools.notice("工具=\(call.name, privacy: .public) 耗时=\(String(format: "%.2f", Date().timeIntervalSince(start)), privacy: .public)s 结果=\(result.count, privacy: .public) 字")
        TraceStore.shared.record(traceRunID, TraceEvent(
            kind: .toolResult, title: String(format: toolText("%@ 返回", "%@ result"), call.name), detail: String(format: toolText("%d 字", "%d chars"), result.count), status: .done,
            durationMs: Int(Date().timeIntervalSince(start) * 1000)))
        return result
    }

    /// 切换联网搜索开关；未配置搜索服务商时拒绝开启并提示
    func toggleSearchEnabled() {
        if !searchEnabled && SearchConfigStore.shared.providerKind == .none {
            if let id = store.selectedID { generation(for: id).errorMessage = L("请先配置搜索服务商") }
            return
        }
        searchEnabled.toggle()
    }

    /// 为某会话选择智能体（nil = 普通对话）；返回该智能体绑定的模型（供切换）
    @discardableResult
    func applyAgent(_ agentID: UUID?, in conversationID: UUID) -> UUID? {
        store.setAgentID(id: conversationID, agentID)
        guard let agentID, let agent = AgentStore.shared.agent(for: agentID) else { return nil }
        return agent.modelConfigID
    }

    /// 清空某会话的待办计划
    func clearTodos(in id: UUID) {
        generation(for: id).todos = []
    }

    /// 生成运行时日期时间上下文；对全模型生效，避免模型声称无法获取当前时间
    private static func currentTimeContext() -> String {
        let now = Date()
        let timeZone = TimeZone.current

        let dateFormatter = DateFormatter()
        dateFormatter.locale = AppLanguage.shared.resolvedLocale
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

        let template = L("当前时间：%@（%@，%@）。回答涉及日期或时间的问题时，请直接使用该时间，不要声称无法获取当前时间。")
        return String(format: template, stamp, timeZone.identifier, offsetText)
    }

    /// 可交接智能体列表（排除当前智能体）；不可用则返回 nil
    private static func handoffCatalog(_ current: AgentConfig?) -> String? {
        let all = AgentStore.shared.allAgents
        guard all.count > 1 else { return nil }
        let others = all.filter { $0.id != current?.id }
        guard !others.isEmpty else { return nil }
        var lines = [toolText("可交接的智能体（当对方专长更匹配时，用 handoff 交接并传入其名称）：",
                              "Agents available for handoff (call handoff with the name when another agent fits better):")]
        for agent in others {
            let prompt = agent.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            let preview = prompt.isEmpty ? agent.name : String(prompt.prefix(60))
            lines.append("- \(agent.name)：\(preview)")
        }
        return lines.joined(separator: "\n")
    }

    /// 按技能声明的工具集收窄可用工具（只收窄；技能基础工具始终保留）。
    private static func scopedTools(_ tools: [ToolDefinition]?, scope: Set<String>?) -> [ToolDefinition]? {
        guard let tools, let scope else { return tools }
        let keep: Set<String> = [LoadSkillTool().name, ReadSkillResourceTool().name]
        return tools.filter { scope.contains($0.function.name) || keep.contains($0.function.name) }
    }

    /// 组装请求消息：system（含时间/提示词/工具规范/预检索/摘要）+ 按预算裁剪的历史。
    private func buildPayload(from history: [Message],
                              summary: String?,
                              model: ModelConfig,
                              includeToolInstruction: Bool,
                              extraSystemContext: String? = nil,
                              skillCatalog: String? = nil,
                              forcedSkill: Skill? = nil,
                              includeAgent: Bool = false,
                              agentSystemPrompt: String? = nil,
                              overrideModelPrompt: Bool = false,
                              handoffCatalog: String? = nil) -> [Message] {
        var systemParts: [String] = [Self.currentTimeContext()]
        // 输出语言：按当前界面语言要求模型作答
        systemParts.append(L("请始终使用中文回答，除非用户明确要求其他语言。"))
        let modelPrompt = model.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let agentPrompt = (agentSystemPrompt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if overrideModelPrompt {
            if !agentPrompt.isEmpty { systemParts.append(agentPrompt) }
        } else {
            if !modelPrompt.isEmpty { systemParts.append(modelPrompt) }
            if !agentPrompt.isEmpty { systemParts.append(agentPrompt) }
        }
        if includeToolInstruction {
            systemParts.append(LLMService.toolUsageInstruction)
        }
        if includeAgent {
            systemParts.append(LLMService.agentInstruction)
        }
        if let forcedSkill {
            systemParts.append("【已选技能：\(forcedSkill.name)】请严格遵循以下指令：\n\n\(forcedSkill.instructions)")
        }
        if let skillCatalog, !skillCatalog.isEmpty {
            systemParts.append(skillCatalog)
        }
        if let handoffCatalog, !handoffCatalog.isEmpty {
            systemParts.append(handoffCatalog)
        }
        if let extra = extraSystemContext, !extra.isEmpty {
            systemParts.append(extra)
        }
        if let summary, !summary.isEmpty {
            systemParts.append(String(format: L("此前对话摘要：\n%@"), summary))
        }

        let budget = model.maxContextCharacters
        let systemLen = systemParts.joined(separator: "\n\n").count
        let historyBudget = max(1000, budget - systemLen)
        let perMessageCap = max(2000, historyBudget / 2)

        let capped = history.map { Self.capped($0, limit: perMessageCap) }
        let (kept, dropped) = Self.trim(capped, budget: historyBudget)
        if (summary?.isEmpty ?? true), dropped {
            systemParts.append(L("[较早对话已省略]"))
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

/// 运行期的「当前智能体」盒：handoff 交接时在此改变，供后续轮次读取。
private final class AgentRunState {
    var agent: AgentConfig?
    init(_ agent: AgentConfig?) { self.agent = agent }
}
