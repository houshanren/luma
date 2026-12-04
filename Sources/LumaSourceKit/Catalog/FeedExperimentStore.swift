import Foundation
import LumaDomain

/// 一次分桶实验的累计表现：两套排序策略各记一份，跑够样本再看谁更好。
package struct FeedExperiment: Codable, Hashable {
    package var impressions: Int = 0
    package var starts: Int = 0
    package var finishes: Int = 0
    package var watchRatioSum: Double = 0

    package init() {}

    /// 完播率 = 播完 / 开播。
    package var completionRate: Double { Double(finishes) / Double(max(1, starts)) }

    /// 平均观看比例：比完播率细，60% 这种中间值也看得出来。
    package var averageWatchRatio: Double { min(1, watchRatioSum / Double(max(1, starts))) }

    /// 样本够不够下结论：开播满 30 次之前只记不判。
    package var isReady: Bool { starts >= 30 }
}

/// 分桶实验的账本：按批次轮流上「对照 / 探索」，各自累计，定冠军之前不偷偷改线上。
///
/// 只记账，不做自动切换；哪一桶赢了由人看日志决定，避免小样本把排序带偏。
@MainActor
package final class FeedExperimentStore {
    package static let shared = FeedExperimentStore()

    private static let key = "luma.feed.experiment.v1"

    private let defaults: UserDefaults
    private var entries: [String: FeedExperiment]

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let decoded = try? JSONDecoder().decode([String: FeedExperiment].self, from: data) {
            entries = decoded
        } else {
            entries = [:]
        }
    }

    package var all: [String: FeedExperiment] { entries }

    package func noteImpression(arm: String) {
        bump(arm) { $0.impressions += 1 }
    }

    package func noteSignal(_ kind: FeedSignalKind, arm: String) {
        switch kind {
        case .start: bump(arm) { $0.starts += 1 }
        case .finish: bump(arm) { $0.finishes += 1 }
        default: break
        }
    }

    package func noteWatch(arm: String, watched: Double, span: Double) {
        guard span > 0.5, watched > 0 else { return }
        bump(arm) { $0.watchRatioSum += min(1, watched / span) }
    }

    private func bump(_ arm: String, _ change: (inout FeedExperiment) -> Void) {
        var entry = entries[arm] ?? .init()
        change(&entry)
        entries[arm] = entry
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.key)
    }
}