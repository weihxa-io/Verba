import SwiftUI

/// 自定义工具管理窗口
struct CustomToolManagerView: View {
    @ObservedObject private var store = CustomToolStore.shared
    @ObservedObject private var secrets = CustomSecretStore.shared
    @State private var editing: EditorMode?

    private struct EditorMode: Identifiable {
        let id = UUID()
        let existing: CustomTool?
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            secretsSection
            Divider()
            content
        }
        .frame(minWidth: 600, minHeight: 560)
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

    private var secretsSection: some View {
        SecretsSection()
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

/// 密钥管理区（全局命名密钥，值存钥匙串）
private struct SecretsSection: View {
    @ObservedObject private var secrets = CustomSecretStore.shared
    @State private var expanded = false
    @State private var newName = ""
    @State private var newValue = ""

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("在工具模板里用 {{secret:名称}} 引用，可注入 Header / URL / 请求体 / 命令参数。值存于系统钥匙串，不写入配置文件。"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)

                ForEach(secrets.names, id: \.self) { name in
                    SecretRow(name: name)
                }

                HStack(spacing: 8) {
                    TextField(L("名称"), text: $newName).textFieldStyle(.roundedBorder).frame(width: 160)
                    SecureField(L("值"), text: $newValue).textFieldStyle(.roundedBorder)
                    Button(L("添加")) {
                        if secrets.set(newValue, for: newName) { newName = ""; newValue = "" }
                    }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(.top, 6)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "key")
                Text(L("密钥")).font(AppTheme.Typography.body)
                Text("\(secrets.names.count)")
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
            .contentShape(Rectangle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

private struct SecretRow: View {
    let name: String
    @State private var value = ""
    @State private var loaded = false

    var body: some View {
        HStack(spacing: 8) {
            Text(name)
                .font(AppTheme.Typography.small)
                .frame(width: 160, alignment: .leading)
                .textSelection(.enabled)
            SecureField(L("值"), text: $value).textFieldStyle(.roundedBorder).onSubmit(save)
            Button(L("保存")) { save() }.disabled(value.isEmpty)
            Button(role: .destructive) { CustomSecretStore.shared.remove(name) } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
        }
        .onAppear {
            if !loaded { value = CustomSecretStore.shared.value(for: name) ?? ""; loaded = true }
        }
    }

    @MainActor private func save() { CustomSecretStore.shared.set(value, for: name) }
}

private struct HeaderRow: Identifiable {
    let id = UUID()
    var key: String = ""
    var value: String = ""
}

/// 自定义工具编辑弹窗
private struct CustomToolEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = CustomToolStore.shared
    @ObservedObject private var secrets = CustomSecretStore.shared

    let existing: CustomTool?

    @State private var name = ""
    @State private var description = ""
    @State private var kind: CustomToolKind = .http
    @State private var schema = "{\n  \"type\": \"object\",\n  \"properties\": {}\n}"
    @State private var enabled = true
    @State private var method = "GET"
    @State private var urlTemplate = ""
    @State private var headerRows: [HeaderRow] = []
    @State private var bodyTemplate = ""
    @State private var responsePath = ""
    @State private var responseLimit = 8000
    @State private var command = ""
    @State private var argsText = ""
    @State private var workingDirMode: CustomWorkingDirMode = .followWorkspace
    @State private var fixedWorkingDir = ""
    @State private var useShell = false
    @State private var timeout = 60
    @State private var pendingDelete = false

    @State private var isTesting = false
    @State private var testResult: String?
    @State private var testArgs: [String: String] = [:]

    private var testParamNames: [String] { CustomToolStore.schemaParamNames(schema) }
    private var sampleArgs: [String: String] { CustomToolStore.sampleArgs(schema) }

    /// 测试用参数：优先用户输入，其次 schema 样例/参数名
    private func resolvedTestArgs() -> [String: Any] {
        var out: [String: Any] = [:]
        for name in testParamNames {
            out[name] = testArgs[name] ?? sampleArgs[name] ?? name
        }
        return out
    }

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
            _headerRows = State(initialValue: t.headers.map { HeaderRow(key: $0.key, value: $0.value) }.sorted { $0.key < $1.key })
            _bodyTemplate = State(initialValue: t.bodyTemplate)
            _responsePath = State(initialValue: t.responsePath)
            _responseLimit = State(initialValue: t.responseLimit)
            _command = State(initialValue: t.command)
            _argsText = State(initialValue: t.argsTemplate.joined(separator: "\n"))
            _workingDirMode = State(initialValue: t.workingDirMode)
            _fixedWorkingDir = State(initialValue: t.fixedWorkingDir)
            _useShell = State(initialValue: t.useShell)
            _timeout = State(initialValue: t.timeout)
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
                            .frame(height: 100)
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
                    }

                    if kind == .http {
                        httpFields
                    } else {
                        shellFields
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
        .frame(width: 620, height: 680)
        .confirmationDialog(L("删除该自定义工具？"), isPresented: $pendingDelete, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) {
                if let existing { store.remove(existing.id) }
                dismiss()
            }
            Button(L("取消"), role: .cancel) {}
        }
    }

    // MARK: - HTTP

    @ViewBuilder
    private var httpFields: some View {
        field("方法") {
            Picker("", selection: $method) {
                ForEach(["GET", "POST", "PUT", "PATCH", "DELETE"], id: \.self) { Text($0).tag($0) }
            }.labelsHidden()
        }
        field("URL 模板（用 {参数名} 占位）") {
            TextField("https://api.example.com/weather?city={city}", text: $urlTemplate).textFieldStyle(.roundedBorder)
        }
        field("Headers（可引用 {{secret:名称}}）") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach($headerRows) { $row in
                    HStack(spacing: 6) {
                        TextField(L("Key"), text: $row.key).textFieldStyle(.roundedBorder).frame(width: 150)
                        TextField(L("Value"), text: $row.value).textFieldStyle(.roundedBorder)
                        Menu {
                            if secrets.names.isEmpty {
                                Text(L("（还没有密钥）"))
                            } else {
                                ForEach(secrets.names, id: \.self) { n in
                                    Button(n) { row.value += "{{secret:\(n)}}" }
                                }
                            }
                        } label: { Image(systemName: "key") }
                        .menuStyle(.borderlessButton).fixedSize()
                        Button(role: .destructive) {
                            headerRows.removeAll { $0.id == row.id }
                        } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                    }
                }
                Button { headerRows.append(HeaderRow()) } label: { Label(L("添加 Header"), systemImage: "plus") }
                    .buttonStyle(.borderless)
            }
        }
        field("请求体模板（可选，POST 用；{参数名} 占位）") {
            TextEditor(text: $bodyTemplate)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 70)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
        }
        field("响应提取路径（可选；如 data.items[0].title，留空=原始响应）") {
            TextField("data.items[0].title", text: $responsePath).textFieldStyle(.roundedBorder)
        }
        field("响应长度上限（字符）") {
            TextField("8000", value: $responseLimit, format: .number).textFieldStyle(.roundedBorder).frame(width: 120)
        }
        if !testParamNames.isEmpty {
            field("测试参数（按 JSON Schema 自动生成，可修改后再测试）") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(testParamNames, id: \.self) { name in
                        HStack(spacing: 6) {
                            Text(name)
                                .font(.system(size: 12, design: .monospaced))
                                .frame(width: 130, alignment: .leading)
                            TextField(name, text: Binding(
                                get: { testArgs[name] ?? sampleArgs[name] ?? name },
                                set: { testArgs[name] = $0 }
                            ))
                            .textFieldStyle(.roundedBorder)
                        }
                    }
                }
            }
        }
        HStack {
            Button {
                isTesting = true
                testResult = nil
                Task {
                    testResult = await CustomToolStore.shared.testHTTP(buildTool(), args: resolvedTestArgs())
                    isTesting = false
                }
            } label: {
                if isTesting { ProgressView().controlSize(.small) } else { Label(L("测试请求"), systemImage: "play") }
            }
            .disabled(isTesting || urlTemplate.trimmingCharacters(in: .whitespaces).isEmpty)
            Spacer()
        }
        if let testResult {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("测试结果")).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
                ScrollView {
                    Text(testResult)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 140)
                .padding(6)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
            }
        }
    }

    // MARK: - Shell

    @ViewBuilder
    private var shellFields: some View {
        field("命令（可执行文件或 PATH 中的命令）") {
            TextField(L("/usr/bin/date 或 whoami"), text: $command).textFieldStyle(.roundedBorder)
        }
        field("参数（每行一个，可用 {参数名} / {{secret:名称}} / {{workspace}} / {{cwd}} / {{home}}）") {
            TextEditor(text: $argsText)
                .font(.system(size: 12, design: .monospaced))
                .frame(height: 80)
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
        }
        field("工作目录") {
            Picker("", selection: $workingDirMode) {
                ForEach(CustomWorkingDirMode.allCases) { Text($0.displayName).tag($0) }
            }.labelsHidden()
        }
        if workingDirMode == .fixed {
            field("固定目录（支持 ~）") {
                TextField("~/Documents", text: $fixedWorkingDir).textFieldStyle(.roundedBorder)
            }
        }
        field("超时（秒）") {
            TextField("60", value: $timeout, format: .number).textFieldStyle(.roundedBorder).frame(width: 120)
        }
        Toggle(L("用 shell 执行（/bin/bash -lc，支持管道与重定向）"), isOn: $useShell)
        Text(L("安全提示：本地命令会在你的电脑上执行，仅在信任时开启；每次运行仍会二次确认。"))
            .font(AppTheme.Typography.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
    }

    // MARK: - 辅助

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L(title)).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }

    private func buildTool() -> CustomTool {
        var headers: [String: String] = [:]
        for row in headerRows {
            let key = row.key.trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { headers[key] = row.value }
        }
        let args = argsText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return CustomTool(id: existing?.id ?? UUID(),
                          name: name.trimmingCharacters(in: .whitespaces),
                          description: description,
                          kind: kind,
                          parametersSchema: schema,
                          enabled: enabled,
                          method: method,
                          urlTemplate: urlTemplate,
                          headers: headers,
                          bodyTemplate: bodyTemplate,
                          responsePath: responsePath,
                          responseLimit: responseLimit,
                          command: command,
                          argsTemplate: args,
                          workingDirMode: workingDirMode,
                          fixedWorkingDir: fixedWorkingDir,
                          useShell: useShell,
                          timeout: timeout)
    }

    private func save() {
        let tool = buildTool()
        if existing == nil { store.add(tool) } else { store.update(tool) }
        dismiss()
    }
}
