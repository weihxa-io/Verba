import SwiftUI

/// 护栏管理窗口：输入/输出规则；工具审批策略在设置页逐工具配置。
struct GuardrailView: View {
    @ObservedObject private var store = GuardrailStore.shared
    @State private var editing: EditorMode?

    private struct EditorMode: Identifiable {
        let id = UUID()
        let existing: GuardrailRule?
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
        .frame(minWidth: 520, minHeight: 440)
        .sheet(item: $editing) { mode in
            GuardrailEditorSheet(existing: mode.existing)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Toggle(L("启用护栏"), isOn: $store.isEnabled)
                .toggleStyle(.switch)
            Spacer()
            Button {
                editing = EditorMode(existing: nil)
            } label: {
                Label(L("添加规则"), systemImage: "plus")
            }
        }
        .padding(12)
    }

    @ViewBuilder
    private var content: some View {
        if store.rules.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "shield")
                    .font(.system(size: 28))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Text(L("还没有护栏规则"))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Text(L("规则可对输入/输出做关键词或正则检查，命中后拦截或提示。"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(store.rules) { rule in
                    HStack(spacing: 10) {
                        Circle()
                            .fill(rule.enabled ? AppTheme.Colors.assistantAccent : AppTheme.Colors.secondaryText)
                            .frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name.isEmpty ? rule.pattern : rule.name)
                                .font(AppTheme.Typography.body)
                            Text("\(rule.scope.displayName) · \(rule.action.displayName) · \(rule.isRegex ? "正则" : "关键词")")
                                .font(AppTheme.Typography.small)
                                .foregroundStyle(AppTheme.Colors.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = EditorMode(existing: rule) }
                }
            }
        }
    }
}

/// 护栏规则编辑弹窗
private struct GuardrailEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = GuardrailStore.shared

    let existing: GuardrailRule?

    @State private var name: String
    @State private var pattern: String
    @State private var isRegex: Bool
    @State private var scope: GuardrailScope
    @State private var action: GuardrailAction
    @State private var enabled: Bool
    @State private var pendingDelete = false

    init(existing: GuardrailRule?) {
        self.existing = existing
        let rule = existing ?? GuardrailRule()
        _name = State(initialValue: rule.name)
        _pattern = State(initialValue: rule.pattern)
        _isRegex = State(initialValue: rule.isRegex)
        _scope = State(initialValue: rule.scope)
        _action = State(initialValue: rule.action)
        _enabled = State(initialValue: rule.enabled)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "shield")
                Text(existing == nil ? L("添加护栏规则") : L("编辑护栏规则")).font(.headline)
                Spacer()
            }
            .padding(14)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    field("名称") {
                        TextField(L("如 禁止泄露密钥"), text: $name).textFieldStyle(.roundedBorder)
                    }
                    field("匹配内容（关键词或正则）") {
                        TextField(L("如 password | APIKEY\\s*="), text: $pattern).textFieldStyle(.roundedBorder)
                    }
                    Toggle(L("按正则匹配（否则按关键词包含）"), isOn: $isRegex)
                    field("作用范围") {
                        Picker("", selection: $scope) {
                            ForEach(GuardrailScope.allCases) { Text($0.displayName).tag($0) }
                        }.labelsHidden()
                    }
                    field("命中动作") {
                        Picker("", selection: $action) {
                            ForEach(GuardrailAction.allCases) { Text($0.displayName).tag($0) }
                        }.labelsHidden()
                    }
                    Toggle(L("启用"), isOn: $enabled)
                }
                .padding(14)
            }
            Divider()

            HStack {
                Button(L("取消")) { dismiss() }
                Spacer()
                if existing != nil {
                    Button(role: .destructive) { pendingDelete = true } label: { Text(L("删除")) }
                }
                Button(L("保存")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(pattern.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 520, height: 460)
        .confirmationDialog(L("删除该规则？"), isPresented: $pendingDelete, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) {
                if let existing { store.remove(existing.id) }
                dismiss()
            }
            Button(L("取消"), role: .cancel) {}
        }
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L(title)).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }

    private func save() {
        let rule = GuardrailRule(id: existing?.id ?? UUID(),
                                 name: name.trimmingCharacters(in: .whitespaces),
                                 pattern: pattern.trimmingCharacters(in: .whitespaces),
                                 isRegex: isRegex,
                                 scope: scope,
                                 action: action,
                                 enabled: enabled)
        if existing == nil { store.add(rule) } else { store.update(rule) }
        dismiss()
    }
}
