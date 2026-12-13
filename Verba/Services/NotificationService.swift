import Foundation
import AppKit
import UserNotifications

/// 系统通知：工作流完成/失败/需要确认时提示。
/// 前台（App 处于活动状态）只用 App 内轻提示、不弹系统通知；后台/最小化才弹系统通知。
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    private var didRequest = false

    private override init() { super.init() }

    /// 注册为通知代理（在 App 启动时调用一次）
    func configure() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// 总开关：关闭则不发送系统通知
    var isEnabled: Bool {
        get { (UserDefaults.standard.object(forKey: "notifications.enabled") as? Bool) ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "notifications.enabled") }
    }

    /// 首次运行工作流时请求一次授权
    func requestAuthorizationIfNeeded() async {
        guard !didRequest else { return }
        didRequest = true
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// 当前授权状态（用于设置页展示）
    func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    func notifyWorkflowFinished(name: String, runID: UUID, failed: Bool, preview: String) {
        let title = failed ? String(format: L("工作流《%@》失败"), name) : String(format: L("工作流《%@》已完成"), name)
        notify(title: title, body: Self.preview(preview), runID: runID)
    }

    func notifyWorkflowNeedsApproval(name: String, runID: UUID, message: String) {
        notify(title: String(format: L("工作流《%@》需要确认"), name), body: message, runID: runID)
    }

    // MARK: - 内部

    private static func preview(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 80 ? String(trimmed.prefix(80)) + "…" : trimmed
    }

    private func notify(title: String, body: String, runID: UUID) {
        guard isEnabled else { return }
        if Thread.isMainThread, NSApp.isActive {
            // 前台：用 App 内轻提示，不弹系统通知
            Task { @MainActor in ToolNotice.shared.show(message: title) }
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        if !body.isEmpty { content.body = body }
        content.sound = .default
        content.userInfo = ["runID": runID.uuidString]
        let request = UNNotificationRequest(identifier: runID.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        // 前台不展示系统横幅（前面已用 App 内提示）
        if await MainActor.run(body: { NSApp.isActive }) { return [] }
        return [.banner, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        guard let raw = response.notification.request.content.userInfo["runID"] as? String,
              let runID = UUID(uuidString: raw) else { return }
        await MainActor.run {
            NSApp.activate(ignoringOtherApps: true)
            AppNavigation.shared.route(toRunID: runID)
        }
    }
}
