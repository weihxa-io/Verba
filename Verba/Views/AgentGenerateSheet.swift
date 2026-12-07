import SwiftUI

/// 从某个会话生成智能体：让模型产出名称/图标/系统提示词/建议工具与技能。
struct AgentGenerateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var conversations = ConversationStore.shared
    @ObservedObject private var models = ModelsStore.shared
    @ObservedObject private var skillStore = SkillStore.shared

    let onGenerated: (AgentDraft) -> Void

    @State private var conversationID: UUID?
    @State private var modelID: UUID?
    @State private var focus: String = ""
    @State private var isGenerating = false
    @State private var errorMessage: String?

    private var chatModels: [ModelConfig] { models.models.filter { $0.kind == .chat } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "person.badge.plus")
                Text(L("从会话生成智能体")).font(.headline)
                Spacer()
            }
            .padding(14)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if conversations.conversations.isEmpty {
                        Text(L("还没有可用的会话。先发起一段对话，再回来生成智能体。"))
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                    } else {
                        labeled("选择会话") {
                            Picker("", selection: $conversationID) {
                                Text(L("请选择")).tag(UUID?.none)
                                ForEach(conversations.conversations) { conversation in
                                    Text(conversation.title).tag(UUID?.some(conversation.id))
                                }
                            }
                            .labelsHidden()
                        }
                    }
                    labeled("使用模型") {
                        Picker("", selection: $modelID) {
                            Text(L("请选择")).tag(UUID?.none)
                            ForEach(chatModels) { model in
                                Text(model.displayName).tag(UUID?.some(model.id))
                            }
                        }
                        .labelsHidden()
                    }
                    labeled("侧重点（可选）") {
                        TextField(L("例如：把这段对话的角色与方法沉淀成智能体"), text: $focus)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                .padding(14)
            }
            Divider()

            HStack {
                Button(L("取消")) { dismiss() }
                Spacer()
                if isGenerating { ProgressView().controlSize(.small) }
                Button(L("生成")) { generate() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canGenerate)
            }
            .padding(14)
        }
        .frame(width: 520, height: 400)
        .alert(L("生成失败"), isPresented: errorBinding) {
            Button(L("好"), role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L(title)).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }

    private var canGenerate: Bool { !isGenerating && conversationID != nil && modelID != nil }

    private func generate() {
        guard let conversationID,
              let modelID,
              let model = models.model(for: modelID),
              let provider = models.provider(for: model.providerID) else { return }
        let key = models.getKey(for: provider) ?? ""
        guard !key.isEmpty else { errorMessage = L("该模型的服务商未配置 API Key"); return }
        let transcript = Self.transcript(for: conversationID)
        guard !transcript.isEmpty else { errorMessage = L("该会话没有可用于生成的内容"); return }

        isGenerating = true
        let baseURL = ModelsStore.chatEndpoint(for: provider)
        let focusText = focus.trimmingCharacters(in: .whitespacesAndNewlines)
        let toolHints = BuiltinToolRegistry.all.map(\.name)
        let skillHints = skillStore.skills.map(\.id)
        Task {
            do {
                let output = try await LLMService.complete(
                    baseURL: baseURL,
                    apiKey: key,
                    model: model.modelID,
                    messages: Self.prompt(transcript: transcript, focus: focusText, tools: toolHints, skills: skillHints),
                    temperature: 0.3,
                    maxTokens: 1200
                )
                isGenerating = false
                let draft = Self.parse(output, validTools: Set(toolHints), validSkills: Set(skillHints))
                guard !draft.name.isEmpty || !draft.systemPrompt.isEmpty else {
                    errorMessage = L("模型未返回有效内容，请重试或换一个模型")
                    return
                }
                onGenerated(draft)
                dismiss()
            } catch {
                isGenerating = false
                errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    // MARK: - 组装

    private static func transcript(for id: UUID) -> String {
        let messages = ConversationStore.shared.messages(in: id)
            .filter { $0.role == .user || $0.role == .assistant }
            .filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let text = messages.map { message -> String in
            let role = message.role == .user ? L("用户") : L("助手")
            let content = message.content.count > 2000 ? String(message.content.prefix(2000)) + "…" : message.content
            return "\(role)：\(content)"
        }.joined(separator: "\n\n")
        return text.count > 12000 ? "…" + String(text.suffix(12000)) : text
    }

    private static func prompt(transcript: String, focus: String, tools: [String], skills: [String]) -> [Message] {
        let system = """
        你是「智能体」配置器。请从给定对话中提炼出一个可复用的智能体，并以 JSON 输出，字段：
        - name：简短中文名称
        - symbol：一个 SF Symbol 名称（如 magnifyingglass.circle、lightbulb、chevron.left.forwardslash.chevron.right）
        - systemPrompt：面向该智能体的系统提示词（中文，说明其角色、风格与工作方式）
        - tools：建议启用的工具名数组（只能从这些里选：\(tools.joined(separator: ", "))；不需要工具则空数组）
        - skills：建议绑定的技能 id 数组（只能从这些里选：\(skills.joined(separator: ", "))；不需要则空数组）
        - planning：布尔，是否需要先规划任务
        - delegation：布尔，是否需要委派子代理
        只输出 JSON 对象本身，不要解释、不要代码围栏。
        """
        let user = focus.isEmpty
            ? "对话内容如下：\n\n\(transcript)"
            : "侧重点：\(focus)\n\n对话内容如下：\n\n\(transcript)"
        return [
            Message(role: .system, content: system),
            Message(role: .user, content: user)
        ]
    }

    private static func parse(_ output: String, validTools: Set<String>, validSkills: Set<String>) -> AgentDraft {
        var text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            text = text.replacingOccurrences(of: "```json", with: "")
            text = text.replacingOccurrences(of: "```", with: "")
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var draft = AgentDraft()
        if let data = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            draft.name = (object["name"] as? String) ?? ""
            if let symbol = object["symbol"] as? String, !symbol.isEmpty { draft.symbol = symbol }
            draft.systemPrompt = (object["systemPrompt"] as? String) ?? ""
            if let tools = object["tools"] as? [String] {
                let valid = tools.filter { validTools.contains($0) }
                if !valid.isEmpty { draft.limitTools = true; draft.toolIDs = Set(valid) }
            }
            if let skills = object["skills"] as? [String] {
                let valid = skills.filter { validSkills.contains($0) }
                if !valid.isEmpty { draft.limitSkills = true; draft.skillIDs = Set(valid) }
            }
            draft.planning = (object["planning"] as? Bool) ?? false
            draft.delegation = (object["delegation"] as? Bool) ?? false
        } else {
            // 解析失败：整段作为提示词
            draft.name = L("从会话生成")
            draft.systemPrompt = text
        }
        if draft.name.isEmpty { draft.name = L("从会话生成") }
        return draft
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
}
