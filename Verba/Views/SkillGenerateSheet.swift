import SwiftUI

/// 从某个会话生成技能：把会话内容交给模型，蒸馏成 SKILL.md（名称/描述/指令）。
struct SkillGenerateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var conversations = ConversationStore.shared
    @ObservedObject private var models = ModelsStore.shared

    /// 生成结果回调（交给管理页打开编辑器继续编辑）
    let onGenerated: (SkillDraft) -> Void

    @State private var conversationID: UUID?
    @State private var modelID: UUID?
    @State private var focus: String = ""
    @State private var isGenerating = false
    @State private var errorMessage: String?

    private var chatModels: [ModelConfig] {
        models.models.filter { $0.kind == .chat }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "sparkles")
                Text(L("从会话生成技能")).font(.headline)
                Spacer()
            }
            .padding(14)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if conversations.conversations.isEmpty {
                        Text(L("还没有可用的会话。先去发起一段对话，再回来生成技能。"))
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
                                Text("\(model.displayName)").tag(UUID?.some(model.id))
                            }
                        }
                        .labelsHidden()
                    }
                    labeled("侧重点（可选）") {
                        TextField(L("例如：把这段对话里的写作风格沉淀为技能"), text: $focus)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                .padding(14)
            }
            Divider()

            HStack {
                Button(L("取消")) { dismiss() }
                Spacer()
                if isGenerating {
                    ProgressView().controlSize(.small)
                }
                Button(L("生成")) { generate() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canGenerate)
            }
            .padding(14)
        }
        .frame(width: 520, height: 380)
        .alert(L("生成失败"), isPresented: errorBinding) {
            Button(L("好"), role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L(title))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }

    private var canGenerate: Bool {
        !isGenerating && conversationID != nil && modelID != nil
    }

    private func generate() {
        guard let conversationID,
              let modelID,
              let model = models.model(for: modelID),
              let provider = models.provider(for: model.providerID) else { return }
        let key = models.getKey(for: provider) ?? ""
        guard !key.isEmpty else {
            errorMessage = L("该模型的服务商未配置 API Key")
            return
        }
        let transcript = Self.transcript(for: conversationID)
        guard !transcript.isEmpty else {
            errorMessage = L("该会话没有可用于生成的内容")
            return
        }

        isGenerating = true
        let baseURL = ModelsStore.chatEndpoint(for: provider)
        let focusText = focus.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                let output = try await LLMService.complete(
                    baseURL: baseURL,
                    apiKey: key,
                    model: model.modelID,
                    messages: Self.prompt(transcript: transcript, focus: focusText),
                    temperature: 0.3,
                    maxTokens: 1600
                )
                isGenerating = false
                let draft = Self.parse(output)
                guard !draft.name.isEmpty || !draft.instructions.isEmpty else {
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

    private static func prompt(transcript: String, focus: String) -> [Message] {
        let system = """
        你是「技能」提取器。请从给定的对话中，提炼出一个可复用的技能，输出为 SKILL.md 格式：
        第一段是 YAML frontmatter（用 --- 包裹），包含两行：name（简短技能名）与 description（一句话说明何时使用）；
        之后是正文，用 Markdown 写清楚该技能应遵循的步骤、方法与注意事项，面向未来的模型执行，不要复述具体对话内容。

        只输出 SKILL.md 文本本身，不要任何额外说明或代码围栏。若对话中不足以形成通用技能，就提炼其中最可复用的方法。
        """
        let user = focus.isEmpty
            ? "对话内容如下：\n\n\(transcript)"
            : "侧重点：\(focus)\n\n对话内容如下：\n\n\(transcript)"
        return [
            Message(role: .system, content: system),
            Message(role: .user, content: user)
        ]
    }

    private static func parse(_ output: String) -> SkillDraft {
        var text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            // 去掉可能的代码围栏
            text = text.replacingOccurrences(of: "```markdown", with: "")
            text = text.replacingOccurrences(of: "```md", with: "")
            text = text.replacingOccurrences(of: "```", with: "")
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let parsed = SkillFrontmatter.parse(text)
        return SkillDraft(name: parsed.name ?? L("未命名技能"),
                          description: parsed.description ?? "",
                          instructions: parsed.body.isEmpty ? text : parsed.body)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
}
