import Foundation
import LumaDomain

/// 首页信息流引擎：一屏一集的竖屏流，多源候选 → 归一 → 打分 → 分页。
///
/// 只有一份实现：
/// - Mac / iOS / iPad 直接链接本文件；
/// - Android / Windows 不重写规则，调用主机 `/v1/feed` 拿同一口径的结果；
/// - 站点差异只体现在调用方能不能报出候选，新增站点不需要改这里。
///
/// 五条口径写死在这里，界面只负责展示：
/// 1. **负反馈优先**：`notInterested` 命中过的剧整部丢掉，任何加分都救不回来；
/// 2. **标题归一**：同一部片在不同源里按「标题键 + 年份」合并，只留分数最高的那个源；
/// 3. **可解释打分**：base 30 + 多站覆盖 / 新鲜度 / 续看 / 本地行为 / 短剧，0–100 封顶；
/// 4. **分段播放**：短剧整集、长剧跳片头、预告花絮直接当一段播；
/// 5. **控制曝光**：同一部剧一页最多 `perDrama` 张卡，超出的顺延到下一页，不丢内容。
package enum CatalogFeedEngine {

    /// 一个候选：某个源里的条目，加上调用方知道的集数与形态。
    package struct Candidate {
        package var source: CatalogSource
        package var item: CatalogItem
        /// 站点报出的总集数；电影 / 未知时可以为 0，集号会按 1 处理。
        package var episodeCount: Int
        /// 竖屏短剧：决定用整集还是长剧片段，也参与打分。
        package var isShort: Bool

        package init(source: CatalogSource,
                     item: CatalogItem,
                     episodeCount: Int,
                     isShort: Bool) {
            self.source = source
            self.item = item
            self.episodeCount = episodeCount
            self.isShort = isShort
        }
    }

    /// 一次排序的上下文：本地行为、续看进度、片头长度与「现在」。
    package struct Context {
        /// 本地的反馈信号；只用来给同一部剧加分 / 降权，不需要云端画像。
        package var signals: [FeedSignal]
        /// 续看：key 是 `titleKey(_:)` 的返回值，value 是「下一集」的集号。
        package var continueWatching: [String: Int]
        /// 长剧默认跳过的片头秒数，界面传 75。
        package var introSkipSeconds: Double
        /// 微短剧的片头一般是 10 秒上下，默认从这一秒起播，别让人先看一遍台标。
        package var shortIntroSeconds: Double
        /// 本机表现表：剧键 → 曝光 / 开播 / 完播。空表时排序退化为纯静态分。
        package var performance: [String: Performance]
        /// 打分用的「现在」：由调用方注入，便于检查用例复现。
        package var now: Date

        package init(signals: [FeedSignal] = [],
                     continueWatching: [String: Int] = [:],
                     introSkipSeconds: Double = 75,
                     shortIntroSeconds: Double = 10,
                     performance: [String: Performance] = [:],
                     now: Date = Date()) {
            self.signals = signals
            self.continueWatching = continueWatching
            self.introSkipSeconds = introSkipSeconds
            self.shortIntroSeconds = shortIntroSeconds
            self.performance = performance
            self.now = now
        }
    }

    /// 一部剧在本机跑出来的真实表现，对应抖音的「小池试水」：
    /// 曝光不足时不动分数，跑够样本后完播率高就放大、低就压下去。
    /// 只统计本机，不上传，也不进 `/v1/feed` 的契约。
    package struct Performance: Codable, Hashable {
        /// 进入过片单的次数。
        package var impressions: Int
        /// 真正开始播的次数。
        package var starts: Int
        /// 播到这一段结尾的次数。
        package var finishes: Int
        /// 每次滑走时记下的「看了这一段的多大比例」，累计后求平均。
        package var watchRatioSum: Double
        /// 快速划走（不到一成）的次数。
        package var skips: Int

        package init(impressions: Int = 0,
                     starts: Int = 0,
                     finishes: Int = 0,
                     watchRatioSum: Double = 0,
                     skips: Int = 0) {
            self.impressions = impressions
            self.starts = starts
            self.finishes = finishes
            self.watchRatioSum = watchRatioSum
            self.skips = skips
        }

        /// 完播率：播完的次数 / 开播次数。
        package var finishRate: Double {
            Double(finishes) / Double(max(1, starts))
        }

        /// 平均观看比例：0–1，比完播率更细，60% 这种中间值也留得下来。
        package var averageWatchRatio: Double {
            min(1, watchRatioSum / Double(max(1, starts)))
        }

        /// 排序系数：0.55–1.4。样本不够一律 1 倍，新内容不会一上来就被判死。
        package var coefficient: Double {
            guard impressions >= 5, starts >= 2 else { return 1 }
            let value = 0.6 + 0.5 * averageWatchRatio + 0.3 * min(1, finishRate)
            return min(1.4, max(0.55, value))
        }
    }

    // MARK: - 归一

    /// 归一键：标题键 + 年份。不同源对同一部片的季数 / 画质写法不同，交给 `TitleNormalizer`。
    package static func titleKey(_ item: CatalogItem) -> String {
        let base = TitleNormalizer.matchKey(item.title)
        let year = extractedYear(item.title + " " + item.remark)
        return year.isEmpty ? base : base + "|" + year
    }

    // MARK: - 排序

    /// 把多源候选排成一条可直接播放的流。
    ///
    /// 规则按顺序执行，文档即口径：
    /// 1. **负反馈**：同一 `titleKey` 出现过 `.notInterested` → 整部剧丢掉；
    /// 2. **归一**：同一 `titleKey` 只留一个候选（分数最高的源，同分取更新的那条）；
    /// 3. **打分**（0–100，base 30）：
    ///    - 多站覆盖：`(coverage - 1) * 12`，最多 +24；coverage = 同标题命中的不同源数；
    ///    - 新鲜度：`publishedAt` 3 天内 +16、7 天内 +10、30 天内 +5、更早 +0，nil 不加分；
    ///    - 续看：`continueWatching[titleKey]` 有值 +26；
    ///    - 本地行为：`.favorite` +22、`.like` 每次 +12（单页上限 +24）、`.finish` +10（完播率 ≥80%，
    ///      否则 +6）、`.openDetail` +8、`.skip` 快划 -22 / 慢划 -8、`.impression` -4，`.start` 不计分；
    ///    - 竖屏短剧：`isShort` 再 +10（首页以短剧为主）；
    /// 4. **流量池系数**：本机表现（曝光 ≥5、开播 ≥2）按平均观看比例与完播率给 0.55–1.4 的乘数，
    ///    表现好才放量，划走得多的自然沉下去；样本不够时恒为 1，新内容照样有机会；
    /// 5. **集号**：续看有值用它，否则 1，clamp 到 `1...max(1, episodeCount)`；
    /// 6. **去重**：同一 `titleKey + 集号` 只留一张卡；
    /// 7. **分段**：短剧整集；长剧标题 / 备注含「预告」「花絮」给 60 秒预告；
    ///    其余长剧从 `introSkipSeconds` 起播 60 秒；
    /// 8. **顺序**：score 降序，同分短剧优先，再按更新时间降序。
    package static func rank(_ candidates: [Candidate],
                             context: Context,
                             limit: Int) -> [FeedItem] {
        guard !candidates.isEmpty else { return [] }

        // 信号只有 itemID + sourceID：先反查出它属于哪部剧，再按剧聚合。
        let lookup = signalLookup(candidates)
        let keys = Set(lookup.values)
        var signalsByKey: [String: [FeedSignal]] = [:]
        for signal in context.signals {
            guard let key = resolveTitleKey(signal, lookup: lookup, knownKeys: keys) else { continue }
            signalsByKey[key, default: []].append(signal)
        }

        // 多站覆盖：同标题命中的不同源数。
        var sourcesByKey: [String: Set<String>] = [:]
        for candidate in candidates {
            sourcesByKey[titleKey(candidate.item), default: []].insert(candidate.source.id.uuidString)
        }

        var bestByKey: [String: (candidate: Candidate, score: Int)] = [:]
        for candidate in candidates {
            let key = titleKey(candidate.item)
            let signals = signalsByKey[key] ?? []
            // 1) 负反馈：整部剧直接丢掉。
            if signals.contains(where: { $0.kind == .notInterested }) { continue }
            let coverage = sourcesByKey[key]?.count ?? 1
            let score = score(candidate: candidate,
                              coverage: coverage,
                              key: key,
                              signals: signals,
                              context: context)
            if var old = bestByKey[key] {
                if better(candidate: candidate, score: score, than: old.candidate, score: old.score) {
                    old = (candidate, score)
                }
                bestByKey[key] = old
            } else {
                bestByKey[key] = (candidate, score)
            }
        }

        // 2) 归一成一条剧一张卡；同一剧同一集号再去一次重（防御式，正常只会有一条）。
        var seenCards = Set<String>()
        var items: [FeedItem] = []
        for (key, entry) in bestByKey {
            let episode = episodeIndex(key: key, candidate: entry.candidate, context: context)
            let cardID = "\(key)|\(episode)"
            guard seenCards.insert(cardID).inserted else { continue }
            items.append(feedItem(key: key,
                                  episode: episode,
                                  candidate: entry.candidate,
                                  coverage: sourcesByKey[key]?.count ?? 1,
                                  score: entry.score,
                                  context: context))
        }

        // 3) 排序：分数 → 短剧优先 → 更新时间。
        items.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.isShort != rhs.isShort { return lhs.isShort }
            return lhs.updatedAtEpoch > rhs.updatedAtEpoch
        }
        if limit > 0 { items = Array(items.prefix(limit)) }
        return items
    }

    // MARK: - 分页

    /// 按输入顺序切一页：同一部剧一页最多 `perDrama` 张卡，超出的顺延到后面。
    ///
    /// `cursor` 是上一页返回的「已经消费到的位置」；空串或非法值从 0 开始。
    /// 顺延的条目仍然占着输入里的位置，所以下次带着返回的 cursor 继续即可，
    /// 不需要把整条流重新算一遍。
    package static func page(items: [FeedItem],
                             cursor: String,
                             limit: Int,
                             perDrama: Int = 2) -> FeedPage {
        let total = items.count
        let parsed = Int(cursor.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        var index = min(max(0, parsed), total)
        let cap = max(1, perDrama)

        var counts: [String: Int] = [:]
        var picked: [FeedItem] = []
        while index < total {
            if limit > 0 && picked.count >= limit { break }
            let item = items[index]
            let key = dramaKey(item.id)
            let used = counts[key, default: 0]
            if used < cap {
                counts[key] = used + 1
                picked.append(item)
            }
            index += 1
        }

        return FeedPage(items: picked,
                        cursor: String(index),
                        hasMore: index < total,
                        sourceCount: Set(picked.map(\.sourceID)).count,
                        generatedAtEpoch: Int(Date().timeIntervalSince1970))
    }

    // MARK: - 打分

    /// 单个候选的 0–100 分：base 30 + 各口径加分，最后夹紧。
    private static func score(candidate: Candidate,
                              coverage: Int,
                              key: String,
                              signals: [FeedSignal],
                              context: Context) -> Int {
        var value = 30

        // 多站覆盖：第二个源起每多一个源 +12，最多 +24。
        value += min(24, max(0, coverage - 1) * 12)

        // 新鲜度：越新越靠前，没有日期不加分也不扣分。
        value += freshnessBonus(candidate.item.publishedAt, now: context.now)

        // 续看：有下一集就优先推回来。
        if let next = context.continueWatching[key], next > 0 { value += 26 }

        // 本地行为：明确的偏好加权，划过与曝光降权。
        var likeCount = 0
        for signal in signals {
            // 完播率：这一段看完了多少。拿不到段长时就退回「有没有播完」。
            let ratio: Double? = {
                guard let duration = signal.clipDuration, duration > 0 else { return nil }
                return min(1, max(0, signal.watchedSeconds / duration))
            }()
            switch signal.kind {
            case .like: likeCount += 1
            // 收藏是强信号：份量高于点赞，和「转发 / 收藏 > 点赞」的口径一致。
            case .favorite: value += 22
            case .finish: value += (ratio ?? 1) >= 0.8 ? 10 : 6
            case .impression: value -= 4
            case .skip:
                // 3 秒内划走 / 完播率不到一成：比「看了一半再走」重得多。
                let quick = ratio.map { $0 < 0.1 } ?? (signal.watchedSeconds < 3)
                value -= quick ? 22 : 8
            case .openDetail: value += 8
            case .start, .notInterested: break
            }
        }
        // 本页上限 +24：反复点赞同一部剧不会无限抬高它。
        value += min(24, likeCount * 12)

        // 首页以竖屏短剧为主。
        if candidate.isShort { value += 10 }

        // 流量池系数：本机播放表现好的放大，划走得多的压下去；样本不够时是 1。
        let coefficient = context.performance[key]?.coefficient ?? 1
        value = Int((Double(value) * coefficient).rounded())

        return min(100, max(0, value))
    }

    /// 新鲜度加分：3 天内 +16、7 天内 +10、30 天内 +5，更早或没有日期 +0。
    private static func freshnessBonus(_ publishedAt: Date?, now: Date) -> Int {
        guard let publishedAt else { return 0 }
        let age = now.timeIntervalSince(publishedAt)
        if age <= 3 * 24 * 60 * 60 { return 16 }
        if age <= 7 * 24 * 60 * 60 { return 10 }
        if age <= 30 * 24 * 60 * 60 { return 5 }
        return 0
    }

    /// 同一部剧挑源：分数高的优先，同分取更新的一条，再按源 / 条目 id 兜底保证稳定。
    private static func better(candidate: Candidate,
                               score: Int,
                               than old: Candidate,
                               score oldScore: Int) -> Bool {
        if score != oldScore { return score > oldScore }
        let lhsDate = candidate.item.publishedAt ?? .distantPast
        let rhsDate = old.item.publishedAt ?? .distantPast
        if lhsDate != rhsDate { return lhsDate > rhsDate }
        let lhsID = candidate.source.id.uuidString + "|" + candidate.item.id
        let rhsID = old.source.id.uuidString + "|" + old.item.id
        return lhsID < rhsID
    }

    // MARK: - 卡片

    /// 集号：续看有值用它，否则 1；`episodeCount == 0`（电影 / 未知）时按 1 集算。
    private static func episodeIndex(key: String,
                                     candidate: Candidate,
                                     context: Context) -> Int {
        let desired = context.continueWatching[key] ?? 1
        let upper = max(1, candidate.episodeCount)
        return min(upper, max(1, desired))
    }

    private static func feedItem(key: String,
                                 episode: Int,
                                 candidate: Candidate,
                                 coverage: Int,
                                 score: Int,
                                 context: Context) -> FeedItem {
        let item = candidate.item
        return FeedItem(id: "\(key)|\(episode)",
                        sourceID: candidate.source.id.uuidString,
                        sourceName: candidate.source.name,
                        itemID: item.id,
                        title: item.title,
                        coverURL: item.coverURL,
                        episodeIndex: episode,
                        episodeTitle: "",
                        totalEpisodes: max(1, candidate.episodeCount),
                        remark: item.remark,
                        clip: clip(candidate: candidate, context: context),
                        isShort: candidate.isShort,
                        coverage: coverage,
                        score: min(100, max(0, score)),
                        updatedAtEpoch: Int(item.publishedAt?.timeIntervalSince1970 ?? 0))
    }

    /// 这一段播哪里：短剧整集、长剧预告 / 花絮、其余长剧跳过片头。
    private static func clip(candidate: Candidate, context: Context) -> FeedClip {
        if candidate.isShort {
            // 微短剧片头普遍 10 秒上下：从片头之后起播，整集仍然播到底。
            return FeedClip(startSeconds: max(0, context.shortIntroSeconds),
                            durationSeconds: 0,
                            reason: .fullEpisode)
        }
        let text = candidate.item.remark + " " + candidate.item.title
        if text.contains("预告") || text.contains("花絮") {
            return FeedClip(startSeconds: 0, durationSeconds: 60, reason: .trailer)
        }
        return FeedClip(startSeconds: context.introSkipSeconds,
                        durationSeconds: 60,
                        reason: .introSkip)
    }

    // MARK: - 内部

    /// 卡片 id → 剧键：`titleKey` 自己可能带 `|年份`，所以取最后一个 `|` 之前的部分。
    private static func dramaKey(_ id: String) -> String {
        guard let bar = id.lastIndex(of: "|") else { return id }
        return String(id[..<bar])
    }

    /// itemID / 「源 + 条目」两种写法都能反查回剧键。
    private static func signalLookup(_ candidates: [Candidate]) -> [String: String] {
        var lookup: [String: String] = [:]
        for candidate in candidates {
            let key = titleKey(candidate.item)
            lookup[candidate.source.id.uuidString + "|" + candidate.item.id] = key
            lookup[candidate.item.id] = key
        }
        return lookup
    }

    /// 信号归位：先按「源 + 条目」精确命中；信号里存的是卡片 id 时，再按剧键前缀命中。
    private static func resolveTitleKey(_ signal: FeedSignal,
                                        lookup: [String: String],
                                        knownKeys: Set<String>) -> String? {
        if let key = lookup[signal.sourceID + "|" + signal.itemID] { return key }
        if let key = lookup[signal.itemID] { return key }
        let key = dramaKey(signal.itemID)
        return knownKeys.contains(key) ? key : nil
    }

    private static func extractedYear(_ text: String) -> String {
        guard let range = text.range(of: #"(19|20)\d{2}"#, options: .regularExpression) else {
            return ""
        }
        return String(text[range])
    }
}