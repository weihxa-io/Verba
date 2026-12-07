import SwiftUI

/// MCP 服务器管理窗口
struct MCPManagerView: View {
    @ObservedObject private var manager = MCPManager.shared

    @State private var editing: EditorMode?
    @State private var isRefreshing = false
    @State private var expanded: Set<UUID> = []

    private struct EditorMode: Identifiable {
        let id = UUID()
        let existing: MCPServerConfig?
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            content
        }
        .frame(minWidth: 520, minHeight: 460)
        .sheet(item: $editing) { mode in
            MCPEditorSheet(existing: mode.existing) {
                Task { await manager.refresh() }
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Toggle(L("启用 MCP"), isOn: $manager.isEnabled)
                .toggleStyle(.switch)
            Spacer()
            Button {
                editing = EditorMode(existing: nil)
            } label: {
                Label(L("添加服务器"), systemImage: "plus")
            }
            Button {
                isRefreshing = true
                Task { await manager.refresh(); isRefreshing = false }
            } label: {
                if isRefreshing { ProgressView().controlSize(.small) } else { Label(L("刷新"), systemImage: "arrow.clockwise") }
            }
            .disabled(!manager.isEnabled)
        }
        .padding(12)
    }

    @ViewBuilder
    private var content: some View {
        if manager.servers.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "server.rack")
                    .font(.system(size: 28))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Text(L("还没有 MCP 服务器"))
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Text(L("可添加本地命令（stdio）或 HTTP 接口形式的 MCP 服务器，把它的工具接入模型。"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(manager.servers) { server in
                    serverRow(server)
                }
            }
        }
    }

    private func serverRow(_ server: MCPServerConfig) -> some View {
        let tools = manager.tools.filter { $0.serverID == server.id }
        return DisclosureGroup(isExpanded: expansionBinding(server.id)) {
            if tools.isEmpty {
                Text(manager.statuses[server.id] ?? L("未连接"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            } else {
                ForEach(tools, id: \.exposedName) { tool in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "wrench.and.screwdriver")
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tool.toolName)
                                .font(AppTheme.Typography.body)
                                .textSelection(.enabled)
                            if !tool.toolDescription.isEmpty {
                                Text(tool.toolDescription)
                                    .font(AppTheme.Typography.small)
                                    .foregroundStyle(AppTheme.Colors.secondaryText)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                }
            }
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(server.enabled ? AppTheme.Colors.assistantAccent : AppTheme.Colors.secondaryText)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.name.isEmpty ? defaultLabel(server) : server.name)
                        .font(AppTheme.Typography.body)
                    Text("\(server.transport.displayName) · \(manager.statuses[server.id] ?? L("未连接"))")
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                Spacer(minLength: 0)
                Button(L("编辑")) { editing = EditorMode(existing: server) }
                    .buttonStyle(.borderless)
            }
            .contentShape(Rectangle())
            .onTapGesture { editing = EditorMode(existing: server) }
        }
    }

    private func defaultLabel(_ server: MCPServerConfig) -> String {
        server.transport == .http ? server.url : server.command
    }

    private func expansionBinding(_ id: UUID) -> Binding<Bool> {
        Binding(
            get: { expanded.contains(id) },
            set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } }
        )
    }
}

/// MCP 服务器编辑弹窗
private struct MCPEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var manager = MCPManager.shared

    let existing: MCPServerConfig?
    let onSaved: () -> Void

    @State private var name = ""
    @State private var transport: MCPTransport = .stdio
    @State private var command = ""
    @State private var argsText = ""
    @State private var envText = ""
    @State private var url = ""
    @State private var headersText = ""
    @State private var enabled = true
    @State private var pendingDelete = false

    init(existing: MCPServerConfig?, onSaved: @escaping () -> Void) {
        self.existing = existing
        self.onSaved = onSaved
        if let e = existing {
            _name = State(initialValue: e.name)
            _transport = State(initialValue: e.transport)
            _command = State(initialValue: e.command)
            _argsText = State(initialValue: e.args.joined(separator: "\n"))
            _envText = State(initialValue: e.env.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "\n"))
            _url = State(initialValue: e.url)
            _headersText = State(initialValue: e.headers.map { "\($0.key): \($0.value)" }.sorted().joined(separator: "\n"))
            _enabled = State(initialValue: e.enabled)
        }
    }

    private var canSave: Bool {
        switch transport {
        case .stdio: return !command.trimmingCharacters(in: .whitespaces).isEmpty
        case .http: return !url.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "server.rack")
                Text(existing == nil ? L("添加 MCP 服务器") : L("编辑 MCP 服务器")).font(.headline)
                Spacer()
            }
            .padding(14)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    field("名称") {
                        TextField(L("如 filesystem / remote"), text: $name).textFieldStyle(.roundedBorder)
                    }
                    field("接入形式") {
                        Picker("", selection: $transport) {
                            ForEach(MCPTransport.allCases) { Text($0.displayName).tag($0) }
                        }.labelsHidden()
                    }

                    if transport == .stdio {
                        field("命令") {
                            TextField(L("如 npx / uvx / python3 / /path/to/server"), text: $command).textFieldStyle(.roundedBorder)
                        }
                        field("参数（每行一个）") {
                            monoEditor($argsText, height: 80)
                        }
                        field("环境变量（每行 KEY=VALUE）") {
                            monoEditor($envText, height: 60)
                        }
                    } else {
                        field("URL（Streamable HTTP 端点）") {
                            TextField("https://example.com/mcp", text: $url).textFieldStyle(.roundedBorder)
                        }
                        field("请求头 Headers（每行 Key: Value，如 Authorization: Bearer xxx）") {
                            monoEditor($headersText, height: 70)
                        }
                    }

                    Toggle(L("启用"), isOn: $enabled)
                    Text(L("安全提示：MCP 服务器是可执行的外部程序或外部接口，请只添加可信来源。"))
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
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
                    .disabled(!canSave)
            }
            .padding(14)
        }
        .frame(width: 560, height: 560)
        .confirmationDialog(L("删除该 MCP 服务器？"), isPresented: $pendingDelete, titleVisibility: .visible) {
            Button(L("删除"), role: .destructive) {
                if let existing { manager.remove(existing.id) }
                onSaved()
                dismiss()
            }
            Button(L("取消"), role: .cancel) {}
        }
    }

    private func monoEditor(_ text: Binding<String>, height: CGFloat) -> some View {
        TextEditor(text: text)
            .font(.system(size: 12, design: .monospaced))
            .frame(height: height)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(AppTheme.Colors.separator, lineWidth: 1))
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L(title)).font(AppTheme.Typography.small).foregroundStyle(AppTheme.Colors.secondaryText)
            content()
        }
    }

    private func save() {
        let args = argsText.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var env: [String: String] = [:]
        for line in envText.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 { env[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1] }
        }
        var headers: [String: String] = [:]
        for line in headersText.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 { headers[parts[0].trimmingCharacters(in: .whitespaces)] = parts[1].trimmingCharacters(in: .whitespaces) }
        }
        let config = MCPServerConfig(id: existing?.id ?? UUID(),
                                     name: name.trimmingCharacters(in: .whitespaces),
                                     transport: transport,
                                     command: command.trimmingCharacters(in: .whitespaces),
                                     args: args,
                                     env: env,
                                     url: url.trimmingCharacters(in: .whitespaces),
                                     headers: headers,
                                     enabled: enabled)
        if existing == nil { manager.add(config) } else { manager.update(config) }
        onSaved()
        dismiss()
    }
}
