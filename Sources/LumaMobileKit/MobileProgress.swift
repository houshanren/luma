#if os(iOS)
import Foundation
import LumaDomain

/// 本机续看记录：按「源 + 条目」记住看到第几集、第几秒。
/// 只在本机保存，不走主机；播放地址短时效，绝不落盘。
package final class MobileProgressStore: @unchecked Sendable {
    package static let shared = MobileProgressStore()

    private let fileURL: URL?
    private var cache: [String: CatalogProgress] = [:]

    private init() {
        let manager = FileManager.default
        let directory = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("progress.json")
        fileURL = url
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: CatalogProgress].self, from: data) {
            cache = decoded
        }
    }

    package func progress(sourceID: UUID, itemID: String) -> CatalogProgress? {
        cache[CatalogProgress.key(sourceID: sourceID, itemID: itemID)]
    }

    /// 最近看的条目：综合页的「继续观看」与「我的」里的足迹都用它。
    package func recent(limit: Int = 12) -> [CatalogProgress] {
        cache.values
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(limit)
            .map { $0 }
    }

    package func save(sourceID: UUID, itemID: String, episode: Int, seconds: Double, duration: Double,
              title: String, coverURL: String) {
        // 看完了：没有可续的位置，但足迹要留着，下次在「观看足迹」里还能找回。
        if PlaybackProgressPolicy.isFinished(seconds: seconds, duration: duration) {
            recordVisit(sourceID: sourceID, itemID: itemID, episode: episode,
                        title: title, coverURL: coverURL, reset: true)
            return
        }
        // 刚起播（不到续播阈值）也留一条足迹：用户点开过就该出现在历史里，
        // 但不写具体位置，续看仍从片头 / 这一集开头走。
        // 阈值与 Mac 共用 `PlaybackProgressPolicy`，两端不再各写一套。
        let hasPosition = PlaybackProgressPolicy.hasPosition(seconds)
        // 起播前几秒还没量到真实位置时，别把之前看到的位置冲掉。
        let key = CatalogProgress.key(sourceID: sourceID, itemID: itemID)
        if !hasPosition, let existing = cache[key],
           PlaybackProgressPolicy.sameEpisode(existing.episode, episode),
           PlaybackProgressPolicy.hasPosition(existing.seconds) {
            return
        }
        let progress = CatalogProgress(sourceID: sourceID,
                                       itemID: itemID,
                                       episode: episode,
                                       seconds: hasPosition ? seconds : 0,
                                       duration: hasPosition ? duration : 0,
                                       title: title,
                                       coverURL: coverURL,
                                       updatedAt: Date())
        cache[progress.key] = progress
        flush()
    }

    package func remove(sourceID: UUID, itemID: String) {
        guard cache.removeValue(forKey: CatalogProgress.key(sourceID: sourceID, itemID: itemID)) != nil else {
            return
        }
        flush()
    }

    /// 清空全部续看与足迹：「观看足迹」里点清空走这里，
    /// 首页的「继续观看」读的是同一份记录，会一起消失。
    package func clearAll() {
        guard !cache.isEmpty else { return }
        cache.removeAll()
        flush()
    }

    /// 直播频道没有「看到第几秒」，只留一条足迹：哪个源的哪个频道、最后一次什么时候看。
    /// 影视条目起播时也先记一条（`episode` 是最后打开的那一集），
    /// 这样点开过就立刻出现在「观看足迹」里，不用等看到续播阈值。
    package func recordVisit(sourceID: UUID, itemID: String, episode: Int = 0,
                            title: String, coverURL: String, reset: Bool = false) {
        let key = CatalogProgress.key(sourceID: sourceID, itemID: itemID)
        // 同一集重开：保留已有进度，只把时间刷新到最新；
        // 换集或「已看完」才把续看位置归零。
        let previous = reset ? nil : cache[key]
        let keep = PlaybackProgressPolicy.sameEpisode(previous?.episode, episode)
        let progress = CatalogProgress(sourceID: sourceID,
                                       itemID: itemID,
                                       episode: episode,
                                       seconds: keep ? (previous?.seconds ?? 0) : 0,
                                       duration: keep ? (previous?.duration ?? 0) : 0,
                                       title: title,
                                       coverURL: coverURL,
                                       updatedAt: Date())
        cache[progress.key] = progress
        flush()
    }

    private func flush() {
        guard let fileURL, let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
#endif