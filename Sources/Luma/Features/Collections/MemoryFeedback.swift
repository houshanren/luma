import Foundation
import Observation

/// 回忆推荐反馈：记住哪些回忆已经看过、哪些被手动隐藏。
///
/// 规则只有两条：
/// - 手动「不再显示」的永远不再推荐；
/// - 最近两天打开过的暂时不推荐，避免同一条回忆连续两天占版面。
///
/// 状态按图库隔离，存在 UserDefaults（只是推荐偏好，不进图库元数据）。
@MainActor
@Observable
final class MemoryFeedbackStore {
    static let shared = MemoryFeedbackStore()

    private struct Entry: Codable {
        var seenAt: Date?
        var hidden: Bool
    }

    private(set) var seen: [String: Date] = [:]
    private(set) var hidden: Set<String> = []
    private var loadedKey: String?

    /// 「已看过」的冷却窗口：两天内不再重复推荐。
    private let cooldown: TimeInterval = 2 * 86_400

    private var storageKey: String {
        "memory.feedback." + (LibraryPaths.containerLibraryURL?.path ?? "default")
    }

    var hasHidden: Bool { !hidden.isEmpty }

    /// 图库切换后重新加载；由页面 `.task` 调用，避免在视图求值过程中改状态。
    func refreshIfNeeded() {
        let key = storageKey
        guard key != loadedKey else { return }
        loadedKey = key
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else {
            seen = [:]
            hidden = []
            return
        }
        seen = decoded.compactMapValues(\.seenAt)
        hidden = Set(decoded.filter { $0.value.hidden }.map(\.key))
    }

    func shouldRecommend(_ id: String, now: Date = Date()) -> Bool {
        if hidden.contains(id) { return false }
        guard let seenAt = seen[id] else { return true }
        return now.timeIntervalSince(seenAt) > cooldown
    }

    func markSeen(_ id: String) {
        seen[id] = Date()
        persist()
    }

    func hide(_ id: String) {
        hidden.insert(id)
        persist()
    }

    func restoreAllHidden() {
        hidden.removeAll()
        persist()
    }

    private func persist() {
        guard let key = loadedKey else { return }
        var entries: [String: Entry] = [:]
        for (id, date) in seen { entries[id] = Entry(seenAt: date, hidden: hidden.contains(id)) }
        for id in hidden where entries[id] == nil { entries[id] = Entry(seenAt: nil, hidden: true) }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}