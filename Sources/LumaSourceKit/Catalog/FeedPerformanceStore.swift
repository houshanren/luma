import Foundation
import LumaDomain

/// 本机表现表的共享实现：iPhone / iPad / Mac 用同一份口径、同一份落盘格式。
///
/// 只累计「曝光 / 开播 / 完播 / 划过 / 观看比例」这几个数，不参与打分；
/// 系数由 `CatalogFeedEngine.Performance.coefficient` 决定，排序仍走 `CatalogFeedEngine.rank`。
/// 放在 `LumaSourceKit` 而不是手机壳里，是因为 Mac 与 iPad 也要吃同一份：
/// 谁家界面先做出信息流，接上这一个 store 就够了。
@MainActor
package final class FeedPerformanceStore {
    package static let shared = FeedPerformanceStore()

    /// 与手机端早期版本沿用同一个键：升级后已有的表现数据不会丢。
    private static let key = "luma.feed.performance.v1"
    /// 表的上限：只留曝光最多的 400 部，避免无限增生拖慢启动。
    private static let limit = 400

    private let defaults: UserDefaults
    private var entries: [String: CatalogFeedEngine.Performance]

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([String: CatalogFeedEngine.Performance].self,
                                                   from: data) {
            entries = decoded
        } else {
            entries = [:]
        }
    }

    /// 排序时直接塞进 `CatalogFeedEngine.Context.performance`。
    package var all: [String: CatalogFeedEngine.Performance] { entries }

    /// 一部剧进了片单：曝光 +1。
    package func noteImpression(dramaKey: String) {
        bump(dramaKey) { $0.impressions += 1 }
    }

    /// 开播 / 本段播完 / 快速划走：只记次数。
    package func noteSignal(_ kind: FeedSignalKind, dramaKey: String) {
        switch kind {
        case .start: bump(dramaKey) { $0.starts += 1 }
        case .finish: bump(dramaKey) { $0.finishes += 1 }
        case .skip: bump(dramaKey) { $0.skips += 1 }
        default: break
        }
    }

    /// 这一段看了多大比例：`span` 是段长，`watched` 是实际看了多少秒。
    package func noteWatch(dramaKey: String, watched: Double, span: Double) {
        guard span > 0.5, watched > 0 else { return }
        bump(dramaKey) { $0.watchRatioSum += min(1, watched / span) }
    }

    private func bump(_ key: String, _ change: (inout CatalogFeedEngine.Performance) -> Void) {
        var entry = entries[key] ?? .init()
        change(&entry)
        entries[key] = entry
        persist()
    }

    private func persist() {
        if entries.count > Self.limit {
            entries = Dictionary(uniqueKeysWithValues:
                entries.sorted { $0.value.impressions > $1.value.impressions }
                    .prefix(Self.limit)
                    .map { ($0.key, $0.value) })
        }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.key)
    }
}