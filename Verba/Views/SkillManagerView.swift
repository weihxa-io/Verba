import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 技能管理窗口：查看/新建/编辑/删除/导入/导出技能，以及从会话生成。
struct SkillManagerView: View {
    @ObservedObject private var store = SkillStore.shared

    @State private var search = ""
    @State private var editorMode: EditorMode?
    @State private var showingGenerate = false
    @State private var showingImportURL = false
    @State private var importURLText = ""
    @State private var isImporting = false
    @State private var errorMessage: String?

    private struct EditorMode: Identifiable {
        let id = UUID()
        let existing: Skill?
        let draft: SkillDraft
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
        .frame(minWidth: 480, minHeight: 460)
        .sheet(item: $editorMode) { mode in
            SkillEditorSheet(existing: mode.existing, draft: mode.draft)
        }
        .sheet(isPresented: $showingGenerate) {
            SkillGenerateSheet { draft in
                editorMode = EditorMode(existing: nil, draft: draft)
            }
        }
        .sheet(isPresented: $showingImportURL) { importURLSheet }
        .alert(L("操作失败"), isPresented: errorBinding) {
            Button(L("好"), role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - 顶部工具栏

    private var toolbar: some View {
        HStack(spacing: 10) {
            TextField(L("搜索技能"), text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 160)

            Spacer()

            Toggle(L("启用"), isOn: $store.isEnabled)
                .toggleStyle(.switch)
                .help(L("关闭后不向模型注入技能目录，也不提供技能工具"))

            Toggle(L("脚本"), isOn: $store.allowScripts)
                .toggleStyle(.switch)
                .help(L("允许模型运行技能脚本（逐次仍需确认）"))

            Button {
                editorMode = EditorMode(existing: nil, draft: SkillDraft())
            } label: {
                Label(L("新建"), systemImage: "plus")
            }

            Button {
                showingGenerate = true
            } label: {
                Label(L("从会话生成"), systemImage: "sparkles")
            }

            Menu {
                Button(L("从 SKILL.md 导入…")) { importMarkdown() }
                Button(L("从文件夹导入…")) { importFolder() }
                Button(L("从链接导入…（SKILL.md / Git 仓库）")) { showingImportURL = true }
            } label: {
                Label(L("导入"), systemImage: "square.and.arrow.down")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Button {
                store.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help(L("重新扫描技能目录"))

            Button {
                openSkillsFolder()
            } label: {
                Image(systemName: "folder")
            }
            .help(L("打开技能目录"))
        }
        .padding(12)
    }

    // MARK: - 列表

    @ViewBuilder
    private var content: some View {
        if store.skills.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 28))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Text(L("还没有技能"))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Text(L("点「新建」手工创建，或「从会话生成」沉淀一个技能。"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                if !userSkills.isEmpty {
                    Section(L("自定义")) {
                        ForEach(userSkills) { row($0) }
                    }
                }
                if !builtinSkills.isEmpty {
                    Section(L("内置")) {
                        ForEach(builtinSkills) { row($0) }
                    }
                }
            }
        }
    }

    private var userSkills: [Skill] { filtered(store.skills.filter { $0.source == .user }) }
    private var builtinSkills: [Skill] { filtered(store.skills.filter { $0.source == .builtin }) }

    private func filtered(_ skills: [Skill]) -> [Skill] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return skills }
        return skills.filter {
            $0.name.lowercased().contains(query)
                || $0.description.lowercased().contains(query)
                || $0.id.lowercased().contains(query)
        }
    }

    private func row(_ skill: Skill) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(skill.name)
                    .font(AppTheme.Typography.body)
                if !skill.description.isEmpty {
                    Text(skill.description)
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                editorMode = EditorMode(existing: skill, draft: SkillDraft(skill: skill))
            }

            Toggle("", isOn: enabledBinding(for: skill))
                .labelsHidden()
                .help(skill.source == .builtin ? L("内置技能") : L("自定义技能"))
        }
        .padding(.vertical, 2)
    }

    private func enabledBinding(for skill: Skill) -> Binding<Bool> {
        Binding(
            get: { store.isOn(skill) },
            set: { store.setOn($0, for: skill) }
        )
    }

    // MARK: - 动作

    private func importMarkdown() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let skill = try SkillWriter.importSkillMarkdown(from: url)
            editorMode = EditorMode(existing: skill, draft: SkillDraft(skill: skill))
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func importFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("导入该技能文件夹")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let skill = try SkillWriter.importFolder(from: url)
            editorMode = EditorMode(existing: skill, draft: SkillDraft(skill: skill))
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private var importURLSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("从链接导入技能")).font(.headline)
            Text(L("填入一个 SKILL.md 的直链，或一个 Git 仓库地址（会浅克隆并查找其中的 SKILL.md）。"))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
            TextField("https://…", text: $importURLText)
                .textFieldStyle(.roundedBorder)
            if isImporting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(L("正在导入…")).font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
            }
            HStack {
                Spacer()
                Button(L("取消")) { showingImportURL = false }
                    .keyboardShortcut(.cancelAction)
                Button(L("导入")) { startImportURL() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(importURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isImporting)
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private func startImportURL() {
        let raw = importURLText
        isImporting = true
        Task {
            do {
                let skill = try await SkillWriter.importFromURL(raw)
                await MainActor.run {
                    isImporting = false
                    showingImportURL = false
                    importURLText = ""
                    editorMode = EditorMode(existing: skill, draft: SkillDraft(skill: skill))
                }
            } catch {
                await MainActor.run {
                    isImporting = false
                    errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }

    private func openSkillsFolder() {
        let dir = SkillStore.userDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
}
