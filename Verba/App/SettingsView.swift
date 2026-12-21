import SwiftUI
import AppKit

/// 设置页：服务商 + 模型两级配置，并保留系统提示词与生成参数
struct SettingsView: View {
    @EnvironmentObject private var models: ModelsStore
    @ObservedObject private var searchConfig: SearchConfigStore
    @ObservedObject private var skillStore = SkillStore.shared
    @ObservedObject private var workspaceStore = WorkspaceStore.shared
    @ObservedObject private var appLanguage = AppLanguage.shared
    @Environment(\.openWindow) private var openWindow

    @State private var testQuery = "hello world"
    @State private var testResults: [SearchResult] = []
    @State private var testError: String?
    @State private var isTesting = false
    @State private var showingAllResults = false

    @AppStorage(WebContentLoader.enabledDefaultsKey) private var fetchBodyEnabled = false

    @State private var editingProvider: Provider?
    @State private var showingAddProvider = false
    @State private var pendingDeleteProvider: Provider?

    @State private var editingModel: ModelConfig?
    @State private var showingAddModel = false
    @State private var pendingDeleteModel: ModelConfig?

    @State private var hoveredProviderID: UUID?
    @State private var hoveredModelID: UUID?
    @State private var maxConcurrent: Int = GraphRunController.shared.maxConcurrent
    @State private var followRunning: Bool = (UserDefaults.standard.object(forKey: "workflow.followRunning") as? Bool) ?? true
    @State private var notificationsEnabled: Bool = NotificationService.shared.isEnabled
    @State private var fontCount: Int = FontStore.count()
    @State private var confirmClearFonts = false

    @MainActor
    init() {
        _searchConfig = ObservedObject(wrappedValue: SearchConfigStore.shared)
    }

    var body: some View {
        Form {
            languageSection
            searchSection
            builtinToolsSection
            skillsSection
            workspaceSection
            workflowSection
            notificationSection
            fontsSection
            providerSection
            modelSection
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .padding()
        .onAppear { fontCount = FontStore.count() }
        .confirmationDialog(L("清空已下载的字体？"), isPresented: $confirmClearFonts, titleVisibility: .visible) {
            Button(L("清空"), role: .destructive) { FontStore.clear(); fontCount = 0 }
            Button(L("取消"), role: .cancel) {}
        }
        .sheet(isPresented: $showingAddProvider) {
            ProviderEditorSheet(existing: nil) { name, baseURL, apiKey in
                models.addProvider(name: name, baseURL: baseURL, apiKey: apiKey)
            }
        }
        .sheet(item: $editingProvider) { provider in
            ProviderEditorSheet(existing: provider) { name, baseURL, apiKey in
                var updated = provider
                updated.name = name
                updated.baseURL = baseURL
                models.updateProvider(updated, newKey: apiKey.isEmpty ? nil : apiKey)
            }
        }
        .sheet(isPresented: $showingAddModel) {
            ModelEditorSheet(existing: nil, providers: models.providers) { model in
                models.addModel(model)
            }
        }
        .sheet(item: $editingModel) { model in
            ModelEditorSheet(existing: model, providers: models.providers) { updated in
                models.updateModel(updated)
            }
        }
        .confirmationDialog(
            L("删除服务商？"),
            isPresented: deleteProviderBinding,
            titleVisibility: .visible
        ) {
            Button(L("删除"), role: .destructive) {
                if let provider = pendingDeleteProvider {
                    models.removeProvider(provider.id)
                }
                pendingDeleteProvider = nil
            }
            Button(L("取消"), role: .cancel) { pendingDeleteProvider = nil }
        } message: {
            Text(L("将同时删除该服务商下的所有模型，并影响正在使用它们的会话。此操作无法撤销。"))
        }
        .confirmationDialog(
            L("删除模型？"),
            isPresented: deleteModelBinding,
            titleVisibility: .visible
        ) {
            Button(L("删除"), role: .destructive) {
                if let model = pendingDeleteModel {
                    models.removeModel(model.id)
                }
                pendingDeleteModel = nil
            }
            Button(L("取消"), role: .cancel) { pendingDeleteModel = nil }
        } message: {
            Text(L("将影响正在使用该模型的会话。此操作无法撤销。"))
        }
    }

    // MARK: - 语言

    private var languageSection: some View {
        Section(L("语言")) {
            Picker(L("显示语言"), selection: $appLanguage.selection) {
                Text(L("跟随系统")).tag("system")
                Text(L("中文")).tag("zh-Hans")
                Text("English").tag("en")
            }
            note(L("可跟随系统，或固定为中文/英文。界面即时切换；菜单栏与应用名在下次启动生效。"))
        }
    }

    // MARK: - 联网搜索

    private var searchSection: some View {
        Section(L("联网搜索")) {
            Picker(L("搜索服务商"), selection: $searchConfig.providerKind) {
                ForEach(SearchProviderKind.allCases) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }

            switch searchConfig.providerKind {
            case .none:
                EmptyView()
            case .bundled:
                note("内置本地搜索，免配置。")
            case .firecrawl:
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        SecureField(L("填写 Firecrawl API Key"), text: $searchConfig.firecrawlAPIKey)
                            .textFieldStyle(.roundedBorder)
                        Button(L("获取 Key")) {
                            if let url = URL(string: "https://firecrawl.dev") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    note("返回结构化结果，需 API Key。")
                }
            case .duckduckgo:
                note("免配置；部分地区需代理，超时可改用 Bing 或配置系统代理。")
            case .tavily:
                HStack {
                    SecureField(L("填写 Tavily API Key"), text: $searchConfig.tavilyAPIKey)
                        .textFieldStyle(.roundedBorder)
                    Button(L("获取 Key")) {
                        if let url = URL(string: "https://tavily.com") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            case .searxng:
                VStack(alignment: .leading, spacing: 4) {
                    TextField(L("自建实例地址（需开启 JSON 输出）"), text: $searchConfig.searxngBaseURL)
                        .textFieldStyle(.roundedBorder)
                    note("需实例开启 JSON 输出（settings.yml 的 search.formats 含 json）。")
                }
            case .custom:
                VStack(alignment: .leading, spacing: 4) {
                    TextField(L("自定义搜索地址（含 {query}、{count}）"), text: $searchConfig.customURLTemplate)
                        .textFieldStyle(.roundedBorder)
                    note("用 {query}/{count} 占位；接口返回 {\"results\":[{\"title\",\"url\",\"content\"}]} JSON。例：http://127.0.0.1:53102/search?q={query}&limit={count}")
                }
            }

            Stepper(value: $searchConfig.resultCount, in: SearchConfigStore.resultCountRange) {
                HStack {
                    Text(L("结果条数"))
                    Spacer()
                    Text("\(searchConfig.resultCount)")
                        .monospacedDigit()
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
            }
            note("每次搜索返回给模型的条数，所有引擎通用。")

            Picker(L("搜索触发方式"), selection: $searchConfig.triggerMode) {
                ForEach(SearchTriggerMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            note("自动：模型按需搜索；每题必搜：每题先联网检索再汇总。")

            // 内置引擎（starry）已返回正文，隐藏该项避免重复抓取
            if searchConfig.providerKind != .bundled {
                Toggle(L("对搜索结果做正文抓取（更慢，但能拿到页面具体内容）"), isOn: $fetchBodyEnabled)
            }

            searchTestArea
        }
    }

    /// 统一的小号说明文字
    private func note(_ text: String) -> some View {
        Text(L(text))
            .font(AppTheme.Typography.small)
            .foregroundStyle(AppTheme.Colors.secondaryText)
    }

    @ViewBuilder
    private var searchTestArea: some View {
        Divider()

        HStack {
            TextField(L("测试关键词"), text: $testQuery)
                .textFieldStyle(.roundedBorder)
            Button {
                runTestSearch()
            } label: {
                Text(L("测试"))
                    .contentShape(Rectangle())
            }
            .disabled(isTesting || searchConfig.providerKind == .none || testQuery.trimmingCharacters(in: .whitespaces).isEmpty)
        }

        if isTesting {
            HStack(spacing: AppTheme.Spacing.bubbleHorizontal) {
                ProgressView()
                    .controlSize(.small)
                Text(L("搜索中…"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            }
        } else if let testError {
            Text(testError)
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.danger)
        } else if !testResults.isEmpty {
            let visible = showingAllResults ? testResults : Array(testResults.prefix(5))
            ForEach(visible) { result in
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.title)
                        .font(.body)
                        .lineLimit(1)
                    Text(result.url)
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(String(result.snippet.prefix(100)))
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if testResults.count > 5 {
                Button {
                    showingAllResults.toggle()
                } label: {
                    Text(showingAllResults ? "收起" : "显示全部 \(testResults.count) 条")
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
        }
    }

    private func runTestSearch() {
        testError = nil
        testResults = []
        showingAllResults = false
        isTesting = true

        Task {
            do {
                let service = try SearchConfigStore.shared.current()
                let results = try await service.search(
                    query: testQuery.trimmingCharacters(in: .whitespaces),
                    count: searchConfig.resultCount
                )
                testResults = results
            } catch {
                testError = error.localizedDescription
            }
            isTesting = false
        }
    }

    // MARK: - 内置工具

    private var builtinToolsSection: some View {
        Section(L("工具")) {
            Button(L("打开工具管理…")) { openWindow(id: "manager", value: "tools") }
            note("内置 / 自定义 / MCP 工具的开关与审批策略都在「工具管理」里配置。")
        }
    }

    // MARK: - 技能

    private var skillsSection: some View {
        Section(L("技能")) {
            Toggle(L("启用智能体技能"), isOn: $skillStore.isEnabled)
            if skillStore.isEnabled {
                if skillStore.skills.isEmpty {
                    Text(L("暂无技能"))
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                } else {
                    ForEach(skillStore.skills) { skill in
                        Toggle(skill.name, isOn: skillEnabledBinding(for: skill))
                    }
                }
                Button(L("打开技能目录")) { openSkillsFolder() }
                Toggle(L("允许运行技能脚本（逐次仍需确认）"), isOn: $skillStore.allowScripts)
                note("技能是可复用的指令包（SKILL.md）。支持工具调用的模型可自动调用；其他模型可在输入栏手动选择。")
            }
        }
    }

    private func skillEnabledBinding(for skill: Skill) -> Binding<Bool> {
        Binding(
            get: { skillStore.isOn(skill) },
            set: { skillStore.setOn($0, for: skill) }
        )
    }

    private func openSkillsFolder() {
        let dir = SkillStore.userDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    // MARK: - 工作区

    private var workspaceSection: some View {
        Section(L("工作区")) {
            Toggle(L("允许文件写入（逐次仍需确认）"), isOn: $workspaceStore.allowWrite)
            Toggle(L("允许运行命令（逐次仍需确认）"), isOn: $workspaceStore.allowShell)
            note(L("工作区按对话单独选择：在输入栏点击文件夹图标绑定项目或资料目录。文件工具只能访问该目录内的内容。"))
            HStack {
                Text(L("切换计划/工作模式快捷键"))
                Spacer()
                ShortcutRecorderView()
            }
            note(L("仅在绑定了工作区的对话中生效。计划模式只给方案、不执行改动。"))
            if !workspaceStore.recentPaths.isEmpty {
                note(L("最近使用的工作区"))
                ForEach(workspaceStore.recentPaths, id: \.self) { path in
                    HStack(spacing: 8) {
                        Text(WorkspacePath.displayName(path))
                        Text(path)
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    // MARK: - 服务商

    private var workflowSection: some View {
        Section(L("工作流")) {
            Stepper(value: $maxConcurrent, in: 1...20) {
                HStack {
                    Text(L("最大并行运行数"))
                    Spacer()
                    Text("\(maxConcurrent)").monospacedDigit()
                        .foregroundStyle(AppTheme.Colors.secondaryText)
                }
            }
            .onChange(of: maxConcurrent) { GraphRunController.shared.maxConcurrent = $0 }
            Toggle(L("运行视图跟随当前节点（自动居中）"), isOn: $followRunning)
                .onChange(of: followRunning) { UserDefaults.standard.set($0, forKey: "workflow.followRunning") }
        }
    }

    private var notificationSection: some View {
        Section(L("通知")) {
            Toggle(L("工作流完成 / 失败 / 需要确认时通知"), isOn: $notificationsEnabled)
                .onChange(of: notificationsEnabled) { NotificationService.shared.isEnabled = $0 }
            Button(L("打开系统通知设置…")) { openNotificationSettings() }
            Text(L("前台只用应用内提示；最小化或切到后台时才发系统通知。"))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)
        }
    }

    private var fontsSection: some View {
        Section(L("字体")) {
            HStack {
                Text(String(format: L("已下载 %d 个字体"), fontCount))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                Spacer()
                Button(L("清空已下载字体")) { confirmClearFonts = true }
                    .disabled(fontCount == 0)
            }
            note(L("对话中模型需要萌体/儿童体等时，会按需从公网下载并保存到本地；渲染 HTML/PDF 时内联，离线可用。下载失败会自动回退到系统字体。"))
        }
    }

    private func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            NSWorkspace.shared.open(url)
        }
    }

    private var providerSection: some View {
        Section(L("服务商")) {
            if models.providers.isEmpty {
                Text(L("还没有配置任何服务商"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            } else {
                ForEach(models.providers) { provider in
                    providerRow(provider)
                }
            }
            Button {
                showingAddProvider = true
            } label: {
                Label(L("添加服务商"), systemImage: "plus")
            }
        }
    }

    private func providerRow(_ provider: Provider) -> some View {
        HStack(spacing: AppTheme.Spacing.bubbleHorizontal) {
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.name)
                Text(provider.baseURL)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if hoveredProviderID == provider.id {
                Button {
                    editingProvider = provider
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                .help(L("编辑"))
                Button {
                    pendingDeleteProvider = provider
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(AppTheme.Colors.danger)
                .help(L("删除"))
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredProviderID = hovering ? provider.id : (hoveredProviderID == provider.id ? nil : hoveredProviderID)
        }
    }

    // MARK: - 模型

    private var modelSection: some View {
        Section(L("模型")) {
            if models.models.isEmpty {
                Text(L("还没有配置任何模型"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            } else {
                ForEach(models.providers) { provider in
                    let providerModels = models.models(for: provider.id)
                    if !providerModels.isEmpty {
                        Text(provider.name)
                            .font(AppTheme.Typography.small)
                            .foregroundStyle(AppTheme.Colors.secondaryText)
                        ForEach(providerModels) { model in
                            modelRow(model)
                        }
                    }
                }
            }
            Picker(L("摘要模型"), selection: summaryModelSelection) {
                Text(L("无（跟随会话模型）")).tag(UUID?.none)
                ForEach(models.models(for: .chat)) { model in
                    Text(model.displayName).tag(UUID?.some(model.id))
                }
            }
            .disabled(models.models(for: .chat).isEmpty)
            Text(L("用于压缩较早对话（滚动摘要）的模型。不选则使用当前会话模型。"))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)

            Picker(L("默认图片模型"), selection: imageModelSelection) {
                Text(L("无（不启用图片生成）")).tag(UUID?.none)
                ForEach(models.models(for: .image)) { model in
                    Text(model.displayName).tag(UUID?.some(model.id))
                }
            }
            Text(L("对话中由模型按需调用图片生成工具时使用的模型。未选择则不启用图片生成。"))
                .font(AppTheme.Typography.small)
                .foregroundStyle(AppTheme.Colors.secondaryText)

            Button {
                showingAddModel = true
            } label: {
                Label(L("添加模型"), systemImage: "plus")
            }
        }
    }

    private var summaryModelSelection: Binding<UUID?> {
        Binding(
            get: { models.summaryModelID },
            set: { models.setSummaryModel($0) }
        )
    }

    private var imageModelSelection: Binding<UUID?> {
        Binding(
            get: { models.imageModelID },
            set: { models.setImageModel($0) }
        )
    }

    private func modelRow(_ model: ModelConfig) -> some View {
        HStack(spacing: AppTheme.Spacing.bubbleHorizontal) {
            kindBadge(model.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.displayName)
                Text(model.modelID)
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            if hoveredModelID == model.id {
                Button {
                    editingModel = model
                } label: {
                    Image(systemName: "pencil")
                }
                .buttonStyle(.borderless)
                .help(L("编辑"))
                Button {
                    pendingDeleteModel = model
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(AppTheme.Colors.danger)
                .help(L("删除"))
            }
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredModelID = hovering ? model.id : (hoveredModelID == model.id ? nil : hoveredModelID)
        }
    }

    private func kindBadge(_ kind: ModelKind) -> some View {
        let text: String
        let color: Color
        switch kind {
        case .chat: text = L("对话"); color = AppTheme.Colors.kindChat
        case .image: text = L("图片"); color = AppTheme.Colors.kindImage
        case .embedding: text = L("向量"); color = AppTheme.Colors.kindEmbedding
        }
        return Text(text)
            .font(AppTheme.Typography.small)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .foregroundStyle(color)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.Radius.control))
    }

    // MARK: - 二次确认 binding

    private var deleteProviderBinding: Binding<Bool> {
        Binding(
            get: { pendingDeleteProvider != nil },
            set: { if !$0 { pendingDeleteProvider = nil } }
        )
    }

    private var deleteModelBinding: Binding<Bool> {
        Binding(
            get: { pendingDeleteModel != nil },
            set: { if !$0 { pendingDeleteModel = nil } }
        )
    }
}

// MARK: - 服务商编辑表单

private struct ProviderEditorSheet: View {
    let existing: Provider?
    let onSave: (String, String, String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var baseURL: String = ""
    @State private var apiKey: String = ""
    @State private var showKey = false

    /// 校验 baseURL 是否为合法 URL（仅要求 scheme + host）
    private var isBaseURLValid: Bool {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme, !scheme.isEmpty,
              let host = components.host, !host.isEmpty else { return false }
        return true
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && isBaseURLValid
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.messageGap) {
            Text(existing == nil ? L("添加服务商") : L("编辑服务商"))
                .font(.headline)

            Form {
                TextField(L("名称"), text: $name)
                    .textFieldStyle(.roundedBorder)
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Base URL", text: $baseURL)
                        .textFieldStyle(.roundedBorder)
                    Text(L("只填根地址，如 https://api.openai.com，不要带 /v1/chat/completions"))
                        .font(AppTheme.Typography.small)
                        .foregroundStyle(isBaseURLValid || baseURL.isEmpty ? AppTheme.Colors.secondaryText : AppTheme.Colors.danger)
                }
                HStack {
                    if showKey {
                        TextField("API Key", text: $apiKey)
                            .textFieldStyle(.roundedBorder)
                    } else {
                        SecureField("API Key", text: $apiKey)
                            .textFieldStyle(.roundedBorder)
                    }
                    Button {
                        showKey.toggle()
                    } label: {
                        Image(systemName: showKey ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(showKey ? "隐藏" : "显示")
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("保存")) {
                    onSave(
                        name.trimmingCharacters(in: .whitespacesAndNewlines),
                        baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                        apiKey
                    )
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding()
        .frame(width: 420)
        .onAppear {
            if let existing {
                name = existing.name
                baseURL = existing.baseURL
                apiKey = KeychainStore.read(account: existing.keychainAccount) ?? ""
            }
        }
    }
}

// MARK: - 模型编辑表单

private struct ModelEditorSheet: View {
    let existing: ModelConfig?
    let providers: [Provider]
    let onSave: (ModelConfig) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var displayName: String = ""
    @State private var providerID: UUID?
    @State private var modelID: String = ""
    @State private var kind: ModelKind = .chat
    @State private var supportsTools: Bool = true
    @State private var supportsVision: Bool = false
    @State private var imageSize: String = "1024x1024"

    // 每模型生成参数（仅对话模型显示）
    @State private var systemPrompt: String = ""
    @State private var temperatureText: String = ""
    @State private var topPText: String = ""
    @State private var maxTokensText: String = ""
    @State private var maxContextCharactersText: String = "8000"

    private var canSave: Bool {
        !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && providerID != nil
    }

    private static let imageSizes = ["1024x1024", "1792x1024", "1024x1792", "512x512"]

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.messageGap) {
            Text(existing == nil ? L("添加模型") : L("编辑模型"))
                .font(.headline)

            if providers.isEmpty {
                Text(L("请先添加服务商"))
                    .font(AppTheme.Typography.small)
                    .foregroundStyle(AppTheme.Colors.secondaryText)
            } else {
                Form {
                    TextField(L("显示名称"), text: $displayName)
                        .textFieldStyle(.roundedBorder)
                    Picker(L("服务商"), selection: $providerID) {
                        ForEach(providers) { provider in
                            Text(provider.name).tag(Optional(provider.id))
                        }
                    }
                    TextField(L("模型 ID"), text: $modelID)
                        .textFieldStyle(.roundedBorder)
                    Picker(L("类型"), selection: $kind) {
                        Text(L("对话")).tag(ModelKind.chat)
                        Text(L("图片")).tag(ModelKind.image)
                        Text(L("向量")).tag(ModelKind.embedding)
                    }
                    .pickerStyle(.segmented)
                    Toggle(L("支持工具调用"), isOn: $supportsTools)

                    if kind == .chat {
                        Toggle(L("支持图片输入（多模态）"), isOn: $supportsVision)
                        Section(L("生成参数")) {
                            TextField("Temperature", text: $temperatureText, prompt: Text(L("留空使用服务端默认")))
                                .textFieldStyle(.roundedBorder)
                            TextField("Top P", text: $topPText, prompt: Text(L("留空使用服务端默认")))
                                .textFieldStyle(.roundedBorder)
                            TextField("Max Tokens", text: $maxTokensText, prompt: Text(L("留空使用服务端默认")))
                                .textFieldStyle(.roundedBorder)
                            TextField(L("最大上下文字符数"), text: $maxContextCharactersText)
                                .textFieldStyle(.roundedBorder)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("系统提示词"))
                                    .font(AppTheme.Typography.small)
                                    .foregroundStyle(AppTheme.Colors.secondaryText)
                                TextEditor(text: $systemPrompt)
                                    .frame(minHeight: 60)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6)
                                            .stroke(Color.secondary.opacity(0.3))
                                    )
                            }
                        }
                    }
                    if kind == .image {
                        Picker(L("默认尺寸"), selection: $imageSize) {
                            ForEach(Self.imageSizes, id: \.self) { s in
                                Text(s).tag(s)
                            }
                        }
                    }
                }
                .formStyle(.grouped)
            }

            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("保存")) {
                    if let providerID {
                        onSave(buildModel(providerID: providerID))
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding()
        .frame(width: 460)
        .onAppear { loadInitialValues() }
    }

    /// 组装保存用的模型配置：编辑沿用原 id/创建时间，新增自动生成
    private func buildModel(providerID: UUID) -> ModelConfig {
        var model = existing ?? ModelConfig(displayName: "", providerID: providerID, modelID: "", kind: kind)
        model.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        model.providerID = providerID
        model.modelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        model.kind = kind
        model.supportsTools = supportsTools
        model.supportsVision = supportsVision
        model.imageSize = kind == .image ? imageSize : nil
        model.systemPrompt = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        model.temperature = trimmed(temperatureText).flatMap(Double.init)
        model.topP = trimmed(topPText).flatMap(Double.init)
        model.maxTokens = trimmed(maxTokensText).flatMap(Int.init)
        model.maxContextCharacters = max(Int(trimmed(maxContextCharactersText) ?? "") ?? 8000, 1)
        model.settingsInitialized = true
        return model
    }

    @MainActor
    private func loadInitialValues() {
        if let existing {
            displayName = existing.displayName
            providerID = existing.providerID
            modelID = existing.modelID
            kind = existing.kind
            supportsTools = existing.supportsTools
            supportsVision = existing.supportsVision
            imageSize = existing.imageSize ?? "1024x1024"
            systemPrompt = existing.systemPrompt
            temperatureText = existing.temperature.map { String($0) } ?? ""
            topPText = existing.topP.map { String($0) } ?? ""
            maxTokensText = existing.maxTokens.map { String($0) } ?? ""
            maxContextCharactersText = String(existing.maxContextCharacters)
        } else {
            providerID = providers.first?.id
            // 新模型预填当前全局设置，保证与旧模型迁移口径一致
            let seed = AppSettings.shared
            systemPrompt = seed.systemPrompt
            temperatureText = seed.temperature.map { String($0) } ?? ""
            topPText = seed.topP.map { String($0) } ?? ""
            maxTokensText = seed.maxTokens.map { String($0) } ?? ""
            maxContextCharactersText = String(seed.maxContextCharacters)
        }
    }

    /// 去空白；空串返回 nil（表示交给服务端默认）
    private func trimmed(_ text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
}
