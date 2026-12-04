import SwiftUI

@main
struct VerbaApp: App {
    @Environment(\.openWindow) private var openWindow

    @MainActor
    init() {
        // 启动即触发搜索配置的一次性迁移（懒加载单例需被首次访问）
        _ = SearchConfigStore.shared
        // 触发内置搜索服务初始化：清理旧版日志文件并注册退出清理
        _ = StarryService.shared
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        VerbaLog.general.notice("知言启动 版本=\(version, privacy: .public)(\(build, privacy: .public))")
    }

    var body: some Scene {
        WindowGroup {
            ChatView()
                .environmentObject(ModelsStore.shared)
                .task {
                    // 启动检查更新（24h 节流，失败静默）
                    await UpdateChecker.shared.checkOnLaunchIfNeeded()
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 900, height: 620)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button("关于知言") {
                    openWindow(id: "about")
                }
                Button("检查更新…") {
                    Task { await UpdateChecker.shared.checkManually() }
                }
            }
            CommandGroup(replacing: .help) {
                Button("导出诊断日志…") {
                    LogExporter.export()
                }
                Button("打开日志文件夹") {
                    LogExporter.openLogsFolder()
                }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(ModelsStore.shared)
        }

        Window("用量统计", id: "usage") {
            UsageStatsView()
        }
        .defaultSize(width: 780, height: 620)

        Window("关于知言", id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 340, height: 520)
    }
}
