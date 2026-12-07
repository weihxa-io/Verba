import SwiftUI

/// 自定义工具管理窗口
struct CustomToolManagerView: View {
    @ObservedObject private var store = CustomToolStore.shared
    @State private var editing: EditorMode?

    private struct EditorMode: Identifiable {
        let id = UUID()
        let existing: CustomTool?
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
        .frame(minWidth: 560, minHeight: 480)
        .sheet(item: $editing) { mode in
            CustomToolEditorSheet(existing: mode.existing)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Text(L("自定义工具")).font(.headline)
            Toggle("HTTP", isOn: $store.isEnabled).toggleStyle(.switch).help(L("HTTP 请求类工具总开关"))
            Toggle(L("本地命令"), isOn: $store.allowShell).toggleStyle(.switch).help(L("本地命令类工具总开关（危险，默认关）"))
            Spacer()
            Button { editing = EditorMode(existing: nil) } label: { Label(L("新建"), systemImage: "plus") }
        }
        .padding(12)
    }

    @ViewBuilder
    private var content: some View {
        if store.tools.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "hammer")
                    .font(.system(size: 28))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Text(L("还没有自定义工具")).foregroundStyle(AppTheme.Colors.secondaryText)
                Text(L("可创建「HTTP 请求」或「本地命令」工具，模型即可按需调用。"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(store.tools) { tool in
                    HStack(spacing: 10) {
                        Image(systemName: tool.kind == .http ? "network" : "terminal")
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tool.name.isEmpty ? tool.exposedName : tool.name).font(AppTheme.Typography.body)
                            Text("\(tool.kind.displayName) · \(tool.exposedName)")
                                .font(AppTheme.Typography.small)
                                .foregroundStyle(AppTheme.Colors.secondaryText)
                        }
                        Spacer(minLength: 0)
                        Toggle("", isOn: enabledBinding(for: tool)).labelsHidden()
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = EditorMode(existing: tool) }
                }
            }
        }
    }

    private func enabledBinding(for tool: CustomTool) -> Binding<Bool> {
        Binding(
            get: { tool.enabled },
            set: { var copy = tool; copy.enabled = $0; store.update(copy) }
        )
    }
}

/// 自定义工具编辑弹窗
private struct CustomToolEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = CustomToolStore.shared

    let existing: CustomTool?

    @State private var name = ""
    @State private var description = ""
    @State private var kind: CustomToolKind = .http
    @State private var schema = "{\n  \"type\": \"object\",\n  \"properties\": {}\n}"
    @State private var enabled = true
    @State private var method = "GET"
    @State private var urlTemplate = ""
    @State private var headersText = ""
    @State private var bodyTemplate = ""
    @State private var command = ""
    @State private var argsText = ""
    @State private var pendingDelete = false

    init(existing: CustomTool?) {
        self.existing = existing
        if let t = existing {
            _name = State(initialValue: t.name)
            _description = State(initialValue: t.description)
            _kind = State(initialValue: t.kind)
            _schema = State(initialValue: t.parametersSchema)
            _enabled = State(initialValue: t.enabled)
            _method = State(initialValue: t.method)
            _urlTemplate = State(initialValue: t.urlTemplate)
            _headersText = State(initialValue: t.headers.map { "\($0.key): \($0.value)" }.sorted().joined(separator: "\n"))
            _bodyTemplate = State(initialValue: t.bodyTemplate)
            _command = State(initialValue: t.command)
            _argsText = State(initialValue: t.argsTemplate.joined(separator: "\n"))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "hammer")
                Text(existing == nil ? L("新建自定义工具") : L("编辑自定义工具")).font(.headline)
                Spacer()
            }
            .padding(14)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    field("名称（模型可见，建议英文/数字/下划线）") {
                        TextField(L("如 get_weather"), text: $name).textFieldStyle(.roundedBorder)
                    }
                    field("描述（何时使用）") {
                        TextField(L("如 查询指定城市的实时天气"), text: $description).textFieldStyle(.roundedBorder)
                    }
                    field("类型") {
                        Picker("", selection: $kind) {
                            ForEach(CustomToolKind.allCases) { Text($0.displayName).tag($0) }
                        }.labelsHidden()
                    }
                    field("参数 JSON Schema") {
                        TextEditor(text: $schema)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(height: 120)
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
                    }

                    if kind == .http {
                        field("方法") {
                            Picker("", selection: $method) {
                                ForEach(["GET", "POST", "PUT", "PATCH", "DELETE"], id: \.self) { Text($0).tag($0) }
                            }.labelsHidden()
                        }
                        field("URL 模板（用 {参数名} 占位）") {
                            TextField("https://api.example.com/weather?city={city}", text: $urlTemplate).textFieldStyle(.roundedBorder)
                        }
                        field("Headers（每行 Key: Value）") {
                            TextEditor(text: $headersText)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(height: 60)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
                        }
                        field("请求体模板（可选，POST 用；{参数名} 占位）") {
                            TextEditor(text: $bodyTemplate)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(height: 70)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
                        }
                    } else {
                        field("命令（可执行文件或 PATH 中的命令）") {
                            TextField(L("/usr/bin/date 或 whoami"), text: $command).textFieldStyle(.roundedBorder)
                        }
                        field("参数（每行一个，可用 {参数名} 占位）") {
                            TextEditor(text: $argsText)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(height: 70)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
                        }
                        Text(L("安全提示：本地命令会在你的电脑上执行，仅在信任时开启；每次运行仍会二次确认。"))
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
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
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(14)
        }
        .frame(width: 580, height: 620)
        .confirmationDialog(L("删除该自定义工具？"), isPresented: $pendingDelete, titleVisibility: .visible) {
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
        var headers: [String: String] = [:]
        for line in headersText.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                headers[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        let args = argsText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let tool = CustomTool(id: existing?.id ?? UUID(),
                              name: name.trimmingCharacters(in: .whitespaces),
                              description: description,
                              kind: kind,
                              parametersSchema: schema,
                              enabled: enabled,
                              method: method,
                              urlTemplate: urlTemplate,
                              headers: headers,
                              bodyTemplate: bodyTemplate,
                              command: command,
                              argsTemplate: args)
        if existing == nil { store.add(tool) } else { store.update(tool) }
        dismiss()
    }
}
