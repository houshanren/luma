#if os(iOS)
import Foundation
import LumaDomain

/// 频道健康：连续起播失败 3 次的台自动从频道墙里隐藏，避免反复点开一条坏线路。
/// 键优先用 `tvg-id`，没有就按台名归一，换源 / 重建清单后同一条记录仍然对得上。
package final class MobileTVChannelHealth {
    package static let shared = MobileTVChannelHealth()

    /// 一条记录：展示名 + 连续失败次数 + 最近更新时间（超上限时先丢旧的）。
    private struct Entry: Codable {
        var name: String
        var failures: Int
        var updatedAt: Date
    }

    /// 连续失败到这个次数就隐藏。
    private let hideThreshold = 3
    private let storageKey = "luma.tv.mobile.channelHealth.v1"
    /// 最多记住多少条：几千个频道里只留最近出过问题的，别把 UserDefaults 撑大。
    private let maxEntries = 1200

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    /// 台名归一结果缓存：频道墙每次重绘都会把整张表问一遍，不缓存会重复做 Unicode 过滤。
    private static let keyCache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 4000
        return cache
    }()

    private init() {
        restoreFromDisk()
    }

    // MARK: - 键

    /// 归一化键：优先 `tvg-id`；没有就把台名去空格、标点后小写。
    /// 台名也归一不出来（纯标点）时退回频道 id，至少同一次会话里是稳定的。
    package static func key(for channel: TVChannel) -> String {
        let tvg = channel.tvgID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !tvg.isEmpty { return "tvg:" + tvg.lowercased() }
        let raw = channel.name as NSString
        if let cached = keyCache.object(forKey: raw) { return cached as String }
        let stripped = channel.name.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0)
                && !CharacterSet.punctuationCharacters.contains($0)
        }
        let name = String(String.UnicodeScalarView(stripped)).lowercased()
        guard !name.isEmpty else { return "id:" + channel.id }
        let value = "name:" + name
        keyCache.setObject(value as NSString, forKey: raw)
        return value
    }

    // MARK: - 记录

    /// 起播失败：连续失败 +1。
    /// `offline` 表示设备本身没网，不能算到这个台头上，直接忽略这一次。
    package func recordFailure(channel: TVChannel, offline: Bool = false) {
        guard !offline else { return }
        let channelKey = Self.key(for: channel)
        lock.lock()
        defer { lock.unlock() }
        var entry = entries[channelKey] ?? Entry(name: channel.name, failures: 0, updatedAt: Date())
        entry.name = channel.name
        entry.failures += 1
        entry.updatedAt = Date()
        entries[channelKey] = entry
        persistLocked()
    }

    /// 起播成功：连续失败清零（记录直接删掉，省得占着 1200 条的额度）。
    package func recordSuccess(channel: TVChannel) {
        let channelKey = Self.key(for: channel)
        lock.lock()
        defer { lock.unlock() }
        guard entries.removeValue(forKey: channelKey) != nil else { return }
        persistLocked()
    }

    // MARK: - 查询与恢复

    /// 这个台是否已经被隐藏。
    package func isHidden(channel: TVChannel) -> Bool {
        isHidden(key: Self.key(for: channel))
    }

    /// 已隐藏的频道，按失败次数从多到少。
    /// 每项用 U+001F（单元分隔符）拼成「key / 展示名 / 失败次数」：
    /// 台名里不会出现这个字符，界面按它拆开就能拿到恢复用的键。
    package func hiddenChannels() -> [String] {
        lock.lock()
        let hidden = entries
            .filter { $0.value.failures >= hideThreshold }
            .sorted { lhs, rhs in
                if lhs.value.failures != rhs.value.failures {
                    return lhs.value.failures > rhs.value.failures
                }
                return lhs.value.updatedAt > rhs.value.updatedAt
            }
        lock.unlock()
        return hidden.map { "\($0.key)\u{1F}\($0.value.name)\u{1F}\($0.value.failures)" }
    }

    /// 恢复一个台：删掉失败记录，下一次刷新列表它就回来了。
    package func restore(key: String) {
        lock.lock()
        defer { lock.unlock() }
        guard entries.removeValue(forKey: key) != nil else { return }
        persistLocked()
    }

    /// 全部恢复：只清已隐藏的台，失败次数还没到阈值的记录保留。
    package func restoreAll() {
        lock.lock()
        defer { lock.unlock() }
        let keys = entries.filter { $0.value.failures >= hideThreshold }.map { $0.key }
        guard !keys.isEmpty else { return }
        for key in keys { entries.removeValue(forKey: key) }
        persistLocked()
    }

    private func isHidden(key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return (entries[key]?.failures ?? 0) >= hideThreshold
    }

    // MARK: - 落盘

    /// 调用方需已持有 `lock`。
    private func persistLocked() {
        if entries.count > maxEntries {
            // 超出上限时按最近更新时间留新的：陈旧记录先丢。
            let survivors = entries.sorted { $0.value.updatedAt > $1.value.updatedAt }.prefix(maxEntries)
            entries = Dictionary(uniqueKeysWithValues: survivors.map { ($0.key, $0.value) })
        }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }

    private func restoreFromDisk() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        entries = decoded
    }
}
#endif