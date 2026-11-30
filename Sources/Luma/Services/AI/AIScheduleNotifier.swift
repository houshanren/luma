import Foundation
import UserNotifications

/// 定时任务提醒：后台跑完给一条系统通知，用户不必一直盯着助手面板。
/// 通知只在自动触发（到点 / 补跑）后发；手动「立即运行」不发，用户本来就在看。
@MainActor
final class AIScheduleNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AIScheduleNotifier()

    /// 没有 App Bundle（例如命令行直接跑可执行文件）时系统通知不可用。
    private let isAvailable = Bundle.main.bundleIdentifier != nil
    private var center: UNUserNotificationCenter?

    private override init() {
        super.init()
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        self.center = center
    }

    /// 跑完一条定时任务后提醒一次；正文只带结果摘要，不带任务原文。
    func notify(taskTitle: String, failed: Bool, summary: String) async {
        guard let center else { return }
        guard await ensureAuthorization(center) else { return }

        let content = UNMutableNotificationContent()
        content.title = failed ? "定时任务失败：\(taskTitle)" : "定时任务完成：\(taskTitle)"
        content.body = summary.isEmpty ? "结果已写回对话。" : summary
        content.sound = .default

        let request = UNNotificationRequest(identifier: "luma.ai.schedule.\(UUID().uuidString)",
                                            content: content,
                                            trigger: nil)
        try? await center.add(request)
    }

    private func ensureAuthorization(_ center: UNUserNotificationCenter) async -> Bool {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        case .denied:
            return false
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        @unknown default:
            return false
        }
    }

    /// 前台也显示横幅，避免用户正在用拾光时错过补跑结果。
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
