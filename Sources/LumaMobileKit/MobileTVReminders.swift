#if os(iOS)
import Foundation
import Observation
import UserNotifications
import LumaDomain

/// 一条预约：节目开播前的本地提醒，列表里够展示就不必再回查节目单。
package struct MobileTVScheduledReminder: Codable, Hashable, Identifiable {
    package var programID: String
    package var title: String
    package var channelName: String
    package var channelID: String
    package var start: Date
    package var end: Date
    /// 到点时源不支持回看也能看直播，所以只记「可不可以回看」用于文案。
    package var catchUpAvailable: Bool

    package var id: String { programID }
}

/// 追剧：同一档节目（归一化标题）未来几天的播出自动排提醒。
package struct MobileTVSubscription: Codable, Hashable, Identifiable {
    package var key: String
    package var title: String
    package var createdAt: Date
    package var id: String { key }
}

/// 节目引用：从节目单里摘出来交给提醒中心，避免把 EPG 整个搬来搬去。
package struct MobileTVProgramRef: Hashable {
    package var programID: String
    package var title: String
    package var channelID: String
    package var channelName: String
    package var start: Date
    package var end: Date
    package var catchUpAvailable: Bool

    package init(programID: String, title: String, channelID: String, channelName: String,
                 start: Date, end: Date, catchUpAvailable: Bool) {
        self.programID = programID
        self.title = title
        self.channelID = channelID
        self.channelName = channelName
        self.start = start
        self.end = end
        self.catchUpAvailable = catchUpAvailable
    }
}

/// 电视预约 / 追剧 / 赛事关注的本地中心：与 mac 的 `TVReminderCenter` 一套逻辑。
///
/// 只做本地通知，不需要主机在线；主机在线时从哪里拉的节目单都一样。
@MainActor
@Observable
package final class MobileTVReminders {
    package static let shared = MobileTVReminders()

    package private(set) var scheduled: [MobileTVScheduledReminder] = []
    package private(set) var subscriptions: [MobileTVSubscription] = []
    package private(set) var sportFollows: [String] = []

    private let scheduledKey = "luma.tv.mobile.reminders.v1"
    private let subscriptionsKey = "luma.tv.mobile.subscriptions.v1"
    private let followsKey = "luma.tv.mobile.sportFollows.v1"

    private init() {
        restore()
    }

    // MARK: - 查询

    package func isReminded(programID: String) -> Bool {
        scheduled.contains { $0.programID == programID && $0.start > Date() }
    }

    package func isSubscribed(title: String) -> Bool {
        subscriptions.contains { $0.key == Self.programKey(title) }
    }

    package func isFollowingSport(_ keyword: String) -> Bool {
        sportFollows.contains(keyword)
    }

    package var upcoming: [MobileTVScheduledReminder] {
        scheduled.filter { $0.start > Date().addingTimeInterval(-60) }
            .sorted { $0.start < $1.start }
    }

    // MARK: - 预约

    /// 返回提示文案，界面直接 toast。开播时间已过就不排。
    package func toggleReminder(_ ref: MobileTVProgramRef) async -> String {
        if isReminded(programID: ref.programID) {
            cancel(programID: ref.programID)
            return "已取消预约《\(ref.title)》"
        }
        guard ref.start > Date().addingTimeInterval(1) else {
            return "这档节目已经在播或已结束"
        }
        guard await ensureAuthorization() else {
            return "无法预约：请在系统设置里允许拾光发送通知"
        }
        guard await schedule(ref) else {
            return "预约失败，稍后再试"
        }
        return "已预约《\(ref.title)》· \(Self.clock(ref.start))"
    }

    package func cancel(programID: String) {
        scheduled.removeAll { $0.programID == programID }
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [Self.identifier(programID)])
        persist()
    }

    private func schedule(_ ref: MobileTVProgramRef) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = "《\(ref.title)》即将开始"
        content.body = "\(ref.channelName) · \(Self.clock(ref.start))"
        content.sound = .default
        let interval = max(1, ref.start.timeIntervalSinceNow)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(identifier: Self.identifier(ref.programID),
                                            content: content,
                                            trigger: trigger)
        do {
            try await UNUserNotificationCenter.current().add(request)
        } catch {
            return false
        }
        scheduled.removeAll { $0.programID == ref.programID }
        scheduled.append(MobileTVScheduledReminder(programID: ref.programID,
                                                   title: ref.title,
                                                   channelName: ref.channelName,
                                                   channelID: ref.channelID,
                                                   start: ref.start,
                                                   end: ref.end,
                                                   catchUpAvailable: ref.catchUpAvailable))
        persist()
        return true
    }

    // MARK: - 追剧

    /// 追 / 取消追一档节目；追的时候顺手把未来 7 天最多 3 场排上提醒。
    package func toggleSubscription(title: String, upcoming refs: [MobileTVProgramRef]) async -> String {
        let key = Self.programKey(title)
        if let index = subscriptions.firstIndex(where: { $0.key == key }) {
            let removed = subscriptions.remove(at: index)
            cancelReminders(matching: removed.key)
            persist()
            return "已取消追《\(removed.title)》"
        }
        guard !key.isEmpty else { return "这档节目名太短，追不了" }
        subscriptions.append(MobileTVSubscription(key: key, title: title, createdAt: Date()))
        persist()
        var queued = 0
        for ref in refs.sorted(by: { $0.start < $1.start }) {
            guard queued < 3 else { break }
            guard ref.start > Date(), Self.programKey(ref.title) == key else { continue }
            guard !isReminded(programID: ref.programID) else { continue }
            if await ensureAuthorization(), await schedule(ref) { queued += 1 }
        }
        return queued > 0 ? "已加入追剧 · 排好 \(queued) 场提醒" : "已加入追剧：之后有同名播出会自动提醒"
    }

    package func removeSubscription(_ subscription: MobileTVSubscription) {
        subscriptions.removeAll { $0.key == subscription.key }
        cancelReminders(matching: subscription.key)
        persist()
    }

    private func cancelReminders(matching key: String) {
        let hits = scheduled.filter { Self.programKey($0.title) == key }
        for hit in hits { cancel(programID: hit.programID) }
    }

    // MARK: - 赛事关注

    package func toggleSportFollow(_ keyword: String) -> String {
        let word = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard word.count >= 2 else { return "关注词太短，换一个球队或联赛名试试" }
        if let index = sportFollows.firstIndex(of: word) {
            sportFollows.remove(at: index)
            persist()
            return "已取消关注「\(word)」"
        }
        sportFollows.append(word)
        persist()
        return "已关注「\(word)」"
    }

    package func removeSportFollow(_ keyword: String) {
        sportFollows.removeAll { $0 == keyword }
        persist()
    }

    /// 给关注词命中的未来赛事批量排提醒。
    package func remindFollowedSports(in refs: [MobileTVProgramRef]) async -> String {
        guard !sportFollows.isEmpty else { return "先关注一个球队或联赛" }
        let hits = refs.filter { ref in
            sportFollows.contains { ref.title.localizedCaseInsensitiveContains($0) }
        }
        guard !hits.isEmpty else { return "关注赛事暂时没有排期" }
        guard await ensureAuthorization() else {
            return "无法预约：请在系统设置里允许拾光发送通知"
        }
        var queued = 0
        for ref in hits where ref.start > Date() && !isReminded(programID: ref.programID) {
            if await schedule(ref) { queued += 1 }
        }
        return queued > 0 ? "已为 \(queued) 场关注赛事排好提醒" : "关注赛事都已经排好提醒"
    }

    // MARK: - 通知权限

    private func ensureAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        @unknown default:
            return false
        }
    }

    // MARK: - 工具

    /// 同名归一化：与 mac 一套口径，去掉重播 / 首播与「第 N 集」。
    package static func programKey(_ title: String) -> String {
        var text = title.lowercased()
        for token in ["（重播）", "(重播)", "重播", "（首播）", "(首播)", "首播"] {
            text = text.replacingOccurrences(of: token, with: "")
        }
        if let range = text.range(of: "第[0-9一二三四五六七八九十百]+[集期回季轮]",
                                  options: .regularExpression) {
            text.removeSubrange(range)
        }
        return text.filter { $0.isLetter || $0.isNumber }
    }

    package static func identifier(_ programID: String) -> String {
        "luma.tv.reminder.\(programID)"
    }

    package static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    // MARK: - 持久化

    private func restore() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = UserDefaults.standard.data(forKey: scheduledKey),
           let list = try? decoder.decode([MobileTVScheduledReminder].self, from: data) {
            scheduled = list.filter { $0.start > Date().addingTimeInterval(-3600) }
        }
        if let data = UserDefaults.standard.data(forKey: subscriptionsKey),
           let list = try? decoder.decode([MobileTVSubscription].self, from: data) {
            subscriptions = list
        }
        if let data = UserDefaults.standard.data(forKey: followsKey),
           let list = try? decoder.decode([String].self, from: data) {
            sportFollows = list
        }
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(scheduled) {
            UserDefaults.standard.set(data, forKey: scheduledKey)
        }
        if let data = try? encoder.encode(subscriptions) {
            UserDefaults.standard.set(data, forKey: subscriptionsKey)
        }
        if let data = try? encoder.encode(sportFollows) {
            UserDefaults.standard.set(data, forKey: followsKey)
        }
    }
}
#endif