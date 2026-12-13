import SwiftUI

/// 顶层导航状态：当前分区 + 待打开的工作流/运行（供输入栏、快捷键、系统通知统一切换分区）。
@MainActor
final class AppNavigation: ObservableObject {
    static let shared = AppNavigation()

    @Published var section: AppSection {
        didSet { UserDefaults.standard.set(section.rawValue, forKey: Self.sectionKey) }
    }
    /// 待打开并预选的工作流（切到工作流分区后由侧栏消费）
    @Published var pendingWorkflowID: UUID?
    /// 运行预填输入
    @Published var pendingPresetInput: [String: String] = [:]
    /// 待打开的运行（通知点击时用）
    @Published var pendingRunID: UUID?

    private static let sectionKey = "nav.section"

    private init() {
        section = AppSection(rawValue: UserDefaults.standard.string(forKey: Self.sectionKey) ?? "") ?? .chat
    }

    /// 打开工作流分区并预选某个工作流（可带预填输入）
    func openWorkflow(id: UUID? = nil, preset: [String: String] = [:]) {
        pendingWorkflowID = id
        pendingPresetInput = preset
        section = .workflow
    }

    /// 打开工作流分区并定位到某个运行（系统通知点击）
    func route(toRunID id: UUID) {
        pendingRunID = id
        section = .workflow
    }
}
