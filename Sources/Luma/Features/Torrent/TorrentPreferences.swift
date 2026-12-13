import Foundation
import LumaHostCore
import Observation

/// 磁力设置：排序偏好、中字权重、并发下载上限、自定义搜索源。
///
/// 全部落在 UserDefaults（自定义源由 `TorrentSourceStorage` 统一存取，主机侧也读同一份）。
@MainActor
@Observable
final class TorrentPreferences {
    static let shared = TorrentPreferences()

    private enum Key {
        static let preference = "luma.torrent.sortPreference"
        static let chineseSubFirst = "luma.torrent.chineseSubFirst"
        static let maxConcurrent = "luma.torrent.maxConcurrent"
        static let cacheLimitGB = "luma.torrent.cacheLimitGB"
        static let idleCleanupDays = "luma.torrent.idleCleanupDays"
        static let pauseOthersWhilePlaying = "luma.torrent.pauseOthersWhilePlaying"
        static let purgeFinishedOnClose = "luma.torrent.purgeFinishedOnClose"
    }

    var preference: TorrentSortPreference {
        didSet { UserDefaults.standard.set(preference.rawValue, forKey: Key.preference) }
    }

    /// 中字优先：同分时带中文字幕的排在前面（默认开）。
    var chineseSubFirst: Bool {
        didSet { UserDefaults.standard.set(chineseSubFirst, forKey: Key.chineseSubFirst) }
    }

    /// 同时下载上限：0 = 不限。只约束「下载中但没在播放」的任务。
    var maxConcurrent: Int {
        didSet {
            let clamped = min(max(maxConcurrent, 0), 5)
            if clamped != maxConcurrent {
                maxConcurrent = clamped
                return
            }
            UserDefaults.standard.set(maxConcurrent, forKey: Key.maxConcurrent)
        }
    }

    var customSources: [TorrentSourceConfig] {
        didSet { TorrentSourceStorage.save(customSources) }
    }

    /// 下载目录上限（GB）。0 = 不限制，默认 20GB。
    var cacheLimitGB: Int {
        didSet {
            let clamped = min(max(cacheLimitGB, 0), 500)
            if clamped != cacheLimitGB {
                cacheLimitGB = clamped
                return
            }
            UserDefaults.standard.set(cacheLimitGB, forKey: Key.cacheLimitGB)
        }
    }

    /// 闲置清理天数。0 = 永不清理，默认 7 天。
    var idleCleanupDays: Int {
        didSet {
            let clamped = min(max(idleCleanupDays, 0), 365)
            if clamped != idleCleanupDays {
                idleCleanupDays = clamped
                return
            }
            UserDefaults.standard.set(idleCleanupDays, forKey: Key.idleCleanupDays)
        }
    }

    /// 播放磁力时暂停其它下载：保证正在看的那条独占带宽（默认开）。
    var pauseOthersWhilePlaying: Bool {
        didSet { UserDefaults.standard.set(pauseOthersWhilePlaying,
                                           forKey: Key.pauseOthersWhilePlaying) }
    }

    /// 离开播放页时清理已完成的磁力任务（默认关：多数人想留一会儿再删）。
    var purgeFinishedOnClose: Bool {
        didSet { UserDefaults.standard.set(purgeFinishedOnClose,
                                           forKey: Key.purgeFinishedOnClose) }
    }

    /// 全局限速（MB/s，0 = 不限）：写入后立刻作用到正在跑的引擎。
    var globalLimitMBps: Int {
        didSet {
            let clamped = min(max(globalLimitMBps, 0), 200)
            if clamped != globalLimitMBps {
                globalLimitMBps = clamped
                return
            }
            UserDefaults.standard.set(globalLimitMBps, forKey: TorrentSpeedSettings.key)
            if let engine = HostTorrentEngine.currentlyRunning {
                TorrentSpeedSettings.apply(to: engine)
            }
        }
    }

    private init() {
        let defaults = UserDefaults.standard
        preference = TorrentSortPreference(rawValue: defaults.string(forKey: Key.preference) ?? "") ?? .quality
        chineseSubFirst = defaults.object(forKey: Key.chineseSubFirst) as? Bool ?? true
        maxConcurrent = defaults.object(forKey: Key.maxConcurrent) as? Int ?? 0
        customSources = TorrentSourceStorage.load()
        cacheLimitGB = defaults.object(forKey: Key.cacheLimitGB) as? Int ?? 20
        idleCleanupDays = defaults.object(forKey: Key.idleCleanupDays) as? Int ?? 7
        pauseOthersWhilePlaying =
            defaults.object(forKey: Key.pauseOthersWhilePlaying) as? Bool ?? true
        purgeFinishedOnClose =
            defaults.object(forKey: Key.purgeFinishedOnClose) as? Bool ?? false
        globalLimitMBps = TorrentSpeedSettings.limitMBps
    }
}

/// 全局限速：0 表示不限；预设按 MB/s 展示，引擎侧换算成字节/秒。
enum TorrentSpeedSettings {
    static let key = "luma.torrent.globalLimitMBps"
    static let presets = [0, 5, 10, 20]

    static var limitMBps: Int {
        let value = UserDefaults.standard.object(forKey: key) as? Int ?? 0
        return min(max(value, 0), 200)
    }

    static var downloadBytesPerSecond: Int64? {
        limitMBps > 0 ? Int64(limitMBps) * 1_000_000 : nil
    }

    static func title(_ mbps: Int) -> String {
        mbps == 0 ? "不限速" : "\(mbps) MB/s"
    }

    /// 引擎重启后限速会被 rqbit 重置：每次拉起引擎都要重新下发一次。
    static func apply(to engine: HostTorrentEngine) {
        try? engine.setSpeedLimit(downloadBytesPerSecond: downloadBytesPerSecond)
    }
}

/// 非主线程也能读的缓存策略（`TorrentCache.prune` 在后台队列上跑）。
enum TorrentCacheSettings {
    /// 下载目录上限；0 = 不限。
    static var limitBytes: Int64 {
        let gb = UserDefaults.standard.object(forKey: "luma.torrent.cacheLimitGB") as? Int ?? 20
        return Int64(max(0, gb)) * 1024 * 1024 * 1024
    }

    /// 闲置清理期限；`0 天` = 永不清理。
    static var idleLimit: TimeInterval {
        let days = UserDefaults.standard.object(forKey: "luma.torrent.idleCleanupDays") as? Int ?? 7
        return days <= 0 ? .greatestFiniteMagnitude : TimeInterval(days) * 86400
    }
}

// MARK: - 界面文案

extension TorrentSortPreference {
    var title: String {
        switch self {
        case .quality: return "画质优先"
        case .speed: return "速度优先"
        case .size: return "体积优先"
        }
    }
}

extension TorrentMediaKind {
    var title: String {
        switch self {
        case .movie: return "电影"
        case .series: return "剧集"
        case .other: return "其他"
        }
    }
}

extension TorrentResolution {
    var title: String {
        switch self {
        case .uhd4k: return "4K"
        case .hd1080: return "1080p"
        case .hd720: return "720p"
        case .other: return "其他"
        }
    }
}

extension TorrentCodec {
    var title: String {
        switch self {
        case .h264: return "H.264"
        case .h265: return "H.265"
        case .av1: return "AV1"
        case .other: return "其他"
        }
    }
}

extension TorrentAudioLanguage {
    var title: String {
        switch self {
        case .chineseSub: return "中字"
        case .mandarin: return "国语"
        case .original: return "原声"
        }
    }
}

extension TorrentSizeBand {
    var title: String {
        switch self {
        case .small: return "<1G"
        case .medium: return "1–5G"
        case .large: return "5–20G"
        case .huge: return ">20G"
        }
    }
}

extension TorrentSeedFloor {
    var title: String {
        "≥\(rawValue)"
    }
}