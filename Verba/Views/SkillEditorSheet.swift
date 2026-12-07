import SwiftUI
import AppKit

/// 技能编辑弹窗：新建 / 编辑用户技能；内置技能只读，可复制为自定义或导出。
struct SkillEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = SkillStore.shared

    /// nil 表示新建
    let existing: Skill?

    @State private var draft: SkillDraft
    @State private var errorMessage: String?
    @State private var pendingDelete = false

    init(existing: Skill?, draft: SkillDraft) {
        self.existing = existing
        self._draft = State(initialValue: draft)
    }

    private var editable: Bool {
        existing == nil || existing?.source == .user
    }

    /// 当前技能的最新快照（资源列表可能因增删变化）
    private var currentSkill: Skill? {
        guard let existing else { return nil }
        return store.skill(id: existing.id) ?? existing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            form
            Divider()
            footer
        }
        .frame(width: 560, height: 560)
        .alert(L("操作失败"), isPresented: errorBinding) {
            Button(L("好"), role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .confirmationDialog(L("删除技能？"), isPresented: $pendingDelete, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) { performDelete() }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("将删除该技能目录及其资源文件，无法撤销。"))
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "wand.and.stars")
            Text(existing == nil ? L("新建技能") : (currentSkill?.isBuiltin == true ? L("查看内置技能") : L("编辑技能")))
                .font(.headline)
            Spacer()
            if let skill = currentSkill, skill.isBuiltin {
                Text(L("内置只读"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
        }
        .padding(14)
    }

    // MARK: - 表单

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                field("名称") {
                    TextField(L("技能名称"), text: $draft.name)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!editable)
                }
                field("何时使用（描述）") {
                    TextField(L("一句话说明何时该用这个技能"), text: $draft.description)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!editable)
                }
                field("限定工具（可选，逗号分隔；只收窄不授予）") {
                    TextField(L("如 web_search, read_file；留空则不限制"), text: $draft.tools)
                        .textFieldStyle(.roundedBorder)
                        .disabled(!editable)
                }
                field("指令正文（Markdown）") {
                    TextEditor(text: $draft.instructions)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(minHeight: 200)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(AppTheme.Colors.separator, lineWidth: 1)
                        )
                        .disabled(!editable)
                }
                resourcesSection
            }
            .padding(14)
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L(title))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }

    @ViewBuilder
    private var resourcesSection: some View {
        if let skill = currentSkill {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(L("资源文件"))
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                    Spacer()
                    if skill.source == .user {
                        Button(L("添加文件…")) { addResource(to: skill) }
                            .buttonStyle(.link)
                    }
                }
                if skill.resources.isEmpty {
                    Text(L("（无）"))
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                } else {
                    ForEach(skill.resources, id: \.self) { name in
                        HStack {
                            Image(systemName: "doc")
                                .foregroundStyle(AppTheme.Colors.secondaryText)
                            Text(name)
                                .font(AppTheme.Typography.body)
                            Spacer()
                            if skill.source == .user {
                                Button {
                                    try? SkillWriter.removeResource(from: skill, name: name)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(AppTheme.Colors.danger)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 底部按钮

    private var footer: some View {
        HStack {
            if editable {
                Button(L("取消")) { dismiss() }
            } else {
                Button(L("关闭")) { dismiss() }
            }
            Spacer()
            if let skill = currentSkill, skill.source == .user {
                Button(role: .destructive) {
                    pendingDelete = true
                } label: {
                    Text(L("删除"))
                }
            }
            if let skill = currentSkill, skill.isBuiltin {
                Button(L("导出…")) { export(skill) }
                Button(L("复制为自定义")) { duplicate(skill) }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(L("保存")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
    }

    // MARK: - 动作

    private func save() {
        let tools = parseTools(draft.tools)
        do {
            if let existing, existing.source == .user {
                try SkillWriter.update(existing,
                                       name: draft.name,
                                       description: draft.description,
                                       instructions: draft.instructions,
                                       tools: tools)
            } else {
                try SkillWriter.create(name: draft.name,
                                       description: draft.description,
                                       instructions: draft.instructions,
                                       tools: tools)
            }
            dismiss()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func parseTools(_ text: String) -> [String]? {
        let items = text.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return items.isEmpty ? nil : items
    }

    private func duplicate(_ skill: Skill) {
        do {
            try SkillWriter.duplicateAsUser(skill)
            dismiss()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func performDelete() {
        guard let existing else { return }
        do {
            try SkillWriter.delete(existing)
            dismiss()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func addResource(to skill: Skill) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            try? SkillWriter.addResource(to: skill, from: url)
        }
    }

    private func export(_ skill: Skill) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = L("导出到此目录")
        guard panel.runModal() == .OK, let dir = panel.url else { return }
        do {
            try SkillWriter.export(skill, toDirectory: dir)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
}
