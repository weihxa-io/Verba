import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 智能体编辑弹窗：新建 / 编辑用户智能体；内置智能体只读，可复制为自定义或导出。
struct AgentEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = AgentStore.shared
    @ObservedObject private var models = ModelsStore.shared
    @ObservedObject private var skillStore = SkillStore.shared

    /// nil 表示新建
    let existing: AgentConfig?

    @State private var draft: AgentDraft
    @State private var errorMessage: String?
    @State private var pendingDelete = false

    private static let symbolChoices = [
        "person.crop.circle", "person.2", "bubble.left.and.bubble.right", "text.bubble",
        "magnifyingglass.circle", "chevron.left.forwardslash.chevron.right", "lightbulb",
        "books.vertical", "chart.bar", "wrench.and.screwdriver", "brain.head.profile",
        "sparkles", "globe", "graduationcap", "doc.text", "wand.and.stars"
    ]

    init(existing: AgentConfig?, draft: AgentDraft? = nil) {
        self.existing = existing
        self._draft = State(initialValue: draft ?? existing.map(AgentDraft.init(agent:)) ?? AgentDraft())
    }

    private var editable: Bool { existing == nil || !(existing?.isBuiltin ?? false) }

    /// 预设图标 + 当前图标（可能来自生成，不在预设内）
    private var symbolOptions: [String] {
        var options = Self.symbolChoices
        if !options.contains(draft.symbol) { options.insert(draft.symbol, at: 0) }
        return options
    }
    private var current: AgentConfig? { existing }
    private var chatModels: [ModelConfig] { models.models.filter { $0.kind == .chat } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            form
            Divider()
            footer
        }
        .frame(width: 600, height: 620)
        .alert(L("操作失败"), isPresented: errorBinding) {
            Button(L("好"), role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .confirmationDialog(L("删除智能体？"), isPresented: $pendingDelete, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) { performDelete() }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("该操作无法撤销；引用它的会话将回退为普通对话。"))
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: draft.symbol)
            Text(existing == nil ? L("新建智能体") : (current?.isBuiltin == true ? L("查看内置智能体") : L("编辑智能体")))
                .font(.headline)
            Spacer()
            if current?.isBuiltin == true {
                Text(L("内置只读")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            }
        }
        .padding(14)
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                field("名称") {
                    TextField(L("智能体名称"), text: $draft.name)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!editable)
                }
                field("图标") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 8),
                              spacing: 8) {
                        ForEach(symbolOptions, id: \.self) { symbol in
                            Button {
                                draft.symbol = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .font(.system(size: 16))
                                    .frame(width: 34, height: 34)
                                    .background(draft.symbol == symbol
                                                ? AppTheme.Colors.selectionFill
                                                : AppTheme.Colors.hoverColor)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(!editable)
                            .help(symbol)
                        }
                    }
                }
                field("系统提示词") {
                    TextEditor(text: $draft.systemPrompt)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 140)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
                        .disabled(!editable)
                }
                field("绑定模型") {
                    Picker("", selection: $draft.modelConfigID) {
                        Text(L("跟随会话模型")).tag(UUID?.none)
                        ForEach(chatModels) { model in
                            Text(model.displayName).tag(UUID?.some(model.id))
                        }
                    }
                    .labelsHidden()
                    .disabled(!editable)
                }
                behaviorSection
                toolsSection
                skillsSection
            }
            .padding(14)
        }
    }

    private var behaviorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(L("规划（todo_write）：先列任务计划，进度显示在会话顶部"), isOn: $draft.planning)
                .disabled(!editable)
            Toggle(L("委派（delegate）：可把子任务交给子代理"), isOn: $draft.delegation)
                .disabled(!editable)
            Toggle(L("覆盖模型提示词（用上面提示词替换模型的 systemPrompt）"), isOn: $draft.overrideModelPrompt)
                .disabled(!editable)
        }
    }

    private var toolsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("限定工具（只收窄，不能授予；关闭则不限制）"), isOn: $draft.limitTools)
                .disabled(!editable)
            if draft.limitTools {
                ForEach(BuiltinToolRegistry.all, id: \.name) { tool in
                    Toggle(tool.displayName, isOn: binding(for: tool.name, in: $draft.toolIDs))
                        .disabled(!editable)
                }
            }
        }
    }

    private var skillsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("限定技能（关闭则不限制）"), isOn: $draft.limitSkills)
                .disabled(!editable)
            if draft.limitSkills {
                if skillStore.skills.isEmpty {
                    Text(L("（暂无技能）")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                } else {
                    ForEach(skillStore.skills) { skill in
                        Toggle(skill.name, isOn: binding(for: skill.id, in: $draft.skillIDs))
                            .disabled(!editable)
                    }
                }
            }
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L(title)).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }

    private func binding(for key: String, in set: Binding<Set<String>>) -> Binding<Bool> {
        Binding(
            get: { set.wrappedValue.contains(key) },
            set: { on in
                if on { set.wrappedValue.insert(key) } else { set.wrappedValue.remove(key) }
            }
        )
    }

    private var footer: some View {
        HStack {
            Button(editable ? "取消" : "关闭") { dismiss() }
            Spacer()
            if let current, !current.isBuiltin {
                Button(role: .destructive) { pendingDelete = true } label: { Text(L("删除")) }
            }
            if current?.isBuiltin == true {
                Button(L("导出…")) { export(current!) }
                Button(L("复制为自定义")) { duplicate(current!) }.keyboardShortcut(.defaultAction)
            } else {
                Button(L("保存")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
    }

    private func save() {
        do {
            if let existing, !existing.isBuiltin {
                store.update(draft.build(id: existing.id, isBuiltin: false))
            } else {
                store.add(draft.build())
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func duplicate(_ agent: AgentConfig) {
        store.duplicateAsUser(agent)
        dismiss()
    }

    private func performDelete() {
        guard let existing else { return }
        store.remove(existing.id)
        dismiss()
    }

    private func export(_ agent: AgentConfig) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(agent.name).json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.export(agent, to: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
}
