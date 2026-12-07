import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// 智能体管理窗口：查看/新建/编辑/删除/导入/导出智能体，以及从会话生成。
struct AgentManagerView: View {
    @ObservedObject private var store = AgentStore.shared

    @State private var search = ""
    @State private var editorMode: EditorMode?
    @State private var showingGenerate = false
    @State private var errorMessage: String?

    private struct EditorMode: Identifiable {
        let id = UUID()
        let existing: AgentConfig?
        var draft: AgentDraft? = nil
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
        .frame(minWidth: 520, minHeight: 480)
        .sheet(item: $editorMode) { mode in
            AgentEditorSheet(existing: mode.existing, draft: mode.draft)
        }
        .sheet(isPresented: $showingGenerate) {
            AgentGenerateSheet { draft in
                showingGenerate = false
                editorMode = EditorMode(existing: nil, draft: draft)
            }
        }
        .alert(L("操作失败"), isPresented: errorBinding) {
            Button(L("好"), role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            TextField(L("搜索智能体"), text: $search)
                .textFieldStyle(.roundedBorder)
                .frame(width: 160)
            Spacer()
            Button {
                editorMode = EditorMode(existing: nil)
            } label: {
                Label(L("新建"), systemImage: "plus")
            }
            Button {
                showingGenerate = true
            } label: {
                Label(L("从会话生成"), systemImage: "sparkles")
            }
            Button {
                importAgent()
            } label: {
                Label(L("导入"), systemImage: "square.and.arrow.down")
            }
        }
        .padding(12)
    }

    @ViewBuilder
    private var content: some View {
        if store.allAgents.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "person.2")
                    .font(.system(size: 28))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Text(L("还没有智能体"))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                if !userAgents.isEmpty {
                    Section(L("自定义")) { ForEach(userAgents) { row($0) } }
                }
                if !builtinAgents.isEmpty {
                    Section(L("内置")) { ForEach(builtinAgents) { row($0) } }
                }
            }
        }
    }

    private var userAgents: [AgentConfig] { filtered(store.allAgents.filter { !$0.isBuiltin }) }
    private var builtinAgents: [AgentConfig] { filtered(store.allAgents.filter { $0.isBuiltin }) }

    private func filtered(_ agents: [AgentConfig]) -> [AgentConfig] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return agents }
        return agents.filter { $0.name.lowercased().contains(query) || $0.systemPrompt.lowercased().contains(query) }
    }

    private func row(_ agent: AgentConfig) -> some View {
        HStack(spacing: 10) {
            Image(systemName: agent.symbol)
                .foregroundStyle(AppTheme.Colors.secondaryText)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(agent.name).font(AppTheme.Typography.body)
                HStack(spacing: 6) {
                    if agent.planning { badge("规划") }
                    if agent.delegation { badge("委派") }
                    if let modelID = agent.modelConfigID, let model = ModelsStore.shared.model(for: modelID) {
                        badge(model.displayName)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            editorMode = EditorMode(existing: agent)
        }
    }

    private func badge(_ text: String) -> some View {
        Text(L(text))
            .font(AppTheme.Typography.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(AppTheme.Colors.hoverColor)
            .clipShape(Capsule())
    }

    private func importAgent() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let agent = try store.importAgent(from: url)
            editorMode = EditorMode(existing: agent)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }
}
