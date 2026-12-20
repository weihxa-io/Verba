import SwiftUI

@main
struct VerbaApp: App {
    @Environment(\.openWindow) private var openWindow
    @StateObject private var appLanguage = AppLanguage.shared
    @AppStorage(WorkspaceModeShortcut.disabledKey) private var modeShortcutDisabled = false
    @AppStorage(WorkspaceModeShortcut.keyKey) private var modeShortcutKey = WorkspaceModeShortcut.defaultKey
    @AppStorage(WorkspaceModeShortcut.modsKey) private var modeShortcutMods = WorkspaceModeShortcut.defaultModsRaw

    @MainActor
    init() {
        // 启动即触发搜索配置的一次性迁移（懒加载单例需被首次访问）
        _ = SearchConfigStore.shared
        // 触发内置搜索服务初始化：清理旧版日志文件并注册退出清理
        _ = StarryService.shared
        // 注册系统通知代理（工作流完成/失败/需确认）
        NotificationService.shared.configure()
        // 知识库自动扫描：延迟到窗口就绪后再在后台执行，避免占用启动关键期
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            RAGStore.shared.autoScanIfNeeded()
        }

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        VerbaLog.general.notice("知言启动 版本=\(version, privacy: .public)(\(build, privacy: .public))")
    }

    var body: some Scene {
        WindowGroup {
            ChatView()
                .environmentObject(ModelsStore.shared)
                .environment(\.locale, appLanguage.resolvedLocale)
                .task {
                    // 启动检查更新（24h 节流，失败静默）
                    await UpdateChecker.shared.checkOnLaunchIfNeeded()
                }
                .task {
                    // 连接已启用的 MCP 服务器（若开启）
                    await MCPManager.shared.refresh()
                }
                .task {
                    // 装载工作流触发器（定时 / 目录变化）
                    WorkflowTriggerService.shared.reload()
                }
                .task {
                    // 空闲时预加载工作流画布页面（首次进入即就绪，避免切换滞后）
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    WorkflowCanvasController.shared.load()
                }
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 980, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .newItem) {
                Button(L("运行工作流…")) {
                    AppNavigation.shared.openWorkflow()
                    NSApp.activate(ignoringOtherApps: true)
                }
                .keyboardShortcut("w", modifiers: [.command, .option])
            }
            CommandGroup(replacing: .appInfo) {
                Button(L("关于 Verba")) {
                    openWindow(id: "about")
                }
                Button(L("检查更新…")) {
                    Task { await UpdateChecker.shared.checkManually() }
                }
                Divider()
                Button(L("工具管理…")) { openWindow(id: "manager", value: "tools") }
                Button(L("技能管理…")) { openWindow(id: "manager", value: "skills") }
                Button(L("智能体管理…")) { openWindow(id: "manager", value: "agents") }
                Button(L("MCP 服务器…")) { openWindow(id: "manager", value: "mcp") }
                Button(L("自定义工具…")) { openWindow(id: "manager", value: "customtools") }
                Button(L("护栏…")) { openWindow(id: "manager", value: "guardrails") }
                Button(L("工作流…")) {
                    AppNavigation.shared.openWorkflow()
                    NSApp.activate(ignoringOtherApps: true)
                }
                Button(L("本地知识库…")) { openWindow(id: "manager", value: "rag") }
            }
            CommandGroup(replacing: .help) {
                Button(L("导出诊断日志…")) {
                    LogExporter.export()
                }
                Button(L("打开日志文件夹")) {
                    LogExporter.openLogsFolder()
                }
            }
            CommandMenu(L("对话")) {
                if modeShortcutDisabled {
                    Button(L("切换计划/工作模式")) {
                        NotificationCenter.default.post(name: .toggleWorkspaceMode, object: nil)
                    }
                } else {
                    Button(L("切换计划/工作模式")) {
                        NotificationCenter.default.post(name: .toggleWorkspaceMode, object: nil)
                    }
                    .keyboardShortcut(KeyEquivalent(modeShortcutKey.first ?? "p"),
                                      modifiers: EventModifiers(rawValue: max(0, modeShortcutMods)))
                }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(ModelsStore.shared)
                .environment(\.locale, appLanguage.resolvedLocale)
        }

        Window(L("用量统计"), id: "usage") {
            UsageStatsView()
                .environment(\.locale, appLanguage.resolvedLocale)
        }
        .defaultSize(width: 780, height: 620)

        Window(L("图片查看"), id: "imageViewer") {
            ImageViewerWindow()
                .environment(\.locale, appLanguage.resolvedLocale)
        }
        .defaultSize(width: 720, height: 560)

        Window(L("关于 Verba"), id: "about") {
            AboutView()
                .environment(\.locale, appLanguage.resolvedLocale)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 340, height: 520)

        WindowGroup(L("管理"), id: "manager", for: String.self) { $tab in
            ManagerWindow(tab: tab)
                .environment(\.locale, appLanguage.resolvedLocale)
        }
        .defaultSize(width: 820, height: 640)

        WindowGroup(L("运行历史"), id: "workflow-history", for: String.self) { $graphID in
            WorkflowHistoryWindow(graphID: graphID ?? "")
                .environment(\.locale, appLanguage.resolvedLocale)
        }
        .defaultSize(width: 820, height: 560)

        Window(L("工作流填写帮助"), id: "workflow-help") {
            WorkflowHelpView()
                .environment(\.locale, appLanguage.resolvedLocale)
        }
        .defaultSize(width: 620, height: 620)
    }
}
