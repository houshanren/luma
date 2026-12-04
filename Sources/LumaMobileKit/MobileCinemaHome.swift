#if os(iOS)
import Foundation
import LumaDomain

// MARK: - 首页栏目

/// 影院首页的栏目。顺序即展示顺序。
package enum MobileCinemaRailKind: String, CaseIterable, Identifiable {
    case multiSource
    case exclusive
    case forYou
    case hot
    case latest
    case rated
    case doubanTop
    case tmdbTop
    case trending

    package var id: String { rawValue }

    package var title: String {
        switch self {
        case .multiSource: return "多源精选"
        case .exclusive: return "专属推荐"
        case .forYou: return "猜你喜欢"
        case .hot: return "热播榜"
        case .latest: return "最新榜"
        case .rated: return "高分榜"
        case .doubanTop: return "豆瓣榜"
        case .tmdbTop: return "TMDB 高分"
        case .trending: return "热搜"
        }
    }
}

// MARK: - 一张卡

/// 首页统一卡片：既可以是「已经在某个源里能播的条目」，也可以是只有片名与海报的外部榜单条目。
/// 后者点开去跨源聚合页找片源，界面上标「待找源」。
package struct MobileCinemaCard: Identifiable, Hashable {
    package enum Kind: String, Hashable {
        case playable
        case external
    }

    package var id: String
    package var kind: Kind
    package var title: String
    package var posterURL: String
    /// 左上角小角标：名次 / 「N 源」。
    package var badge: String?
    /// 右上角：评分（站点 remark 或豆瓣 / TMDB 的分）。
    package var rating: String?
    /// 海报底部状态：上新 / 完结 / 更新至第 N 集。
    package var status: String?
    /// 标题下面那一行说明，只在轮播大卡上用。
    package var note: String
    package var source: CatalogSource?
    package var item: CatalogItem?
    package var sourceCount: Int

    package var isPlayable: Bool { kind == .playable }
    package var searchTitle: String { title }

    package init(id: String,
                 kind: Kind,
                 title: String,
                 posterURL: String,
                 badge: String? = nil,
                 rating: String? = nil,
                 status: String? = nil,
                 note: String = "",
                 source: CatalogSource? = nil,
                 item: CatalogItem? = nil,
                 sourceCount: Int = 1) {
        self.id = id
        self.kind = kind
        self.title = title
        self.posterURL = posterURL
        self.badge = badge
        self.rating = rating
        self.status = status
        self.note = note
        self.source = source
        self.item = item
        self.sourceCount = sourceCount
    }
}

package struct MobileCinemaSection: Identifiable, Hashable {
    package var kind: MobileCinemaRailKind
    package var subtitle: String
    package var cards: [MobileCinemaCard]

    package var id: String { kind.rawValue }

    package init(kind: MobileCinemaRailKind, subtitle: String, cards: [MobileCinemaCard]) {
        self.kind = kind
        self.subtitle = subtitle
        self.cards = cards
    }
}

package struct MobileCinemaHome {
    package var hero: [MobileCinemaCard]
    package var sections: [MobileCinemaSection]

    package init(hero: [MobileCinemaCard] = [], sections: [MobileCinemaSection] = []) {
        self.hero = hero
        self.sections = sections
    }
}

// MARK: - 编排

/// 把已经拉回来的导轨、豆瓣 / TMDB 榜单、本机观看与搜索记录编排成首屏。
///
/// 这里不发任何请求：所有数据都来自调用方，编排一次是纯计算，
/// 切换栏目、回来重算都不会再等网络。iPhone 先用，iPad / Mac 之后吃同一份结果。
package enum MobileCinemaHomeBuilder {
    package static func build(rails: [CinemaRail],
                              douban: [MobileHotItem],
                              tmdb: [MobileHotItem],
                              doubanTop: [MobileHotItem] = [],
                              tmdbTop: [MobileHotItem] = [],
                              watched: [CatalogProgress],
                              searchWords: [String],
                              heroLimit: Int = 8,
                              railLimit: Int = 9,
                              railMinimum: Int = 6) -> MobileCinemaHome {
        let all = aggregate(rails)
        guard !all.isEmpty else { return MobileCinemaHome() }

        let hero = buildHero(all: all, douban: douban, tmdb: tmdb, limit: heroLimit)
        let heroKeys = Set(hero.map(\.id))
        let sections = buildSections(all: all,
                                     douban: douban,
                                     doubanTop: doubanTop,
                                     tmdbTop: tmdbTop,
                                     watched: watched,
                                     searchWords: searchWords,
                                     heroKeys: heroKeys,
                                     limit: railLimit,
                                     minimum: railMinimum)
        return MobileCinemaHome(hero: hero, sections: sections)
    }

    /// 只做跨源聚合、不做首屏编排：频道页要把同一批卡片按自己的配方重排。
    package static func aggregateCards(_ rails: [CinemaRail]) -> [MobileCinemaCard] {
        aggregate(rails).map { entry in
            playableCard(entry, badge: entry.sources.count >= 2 ? "\(entry.sources.count) 源" : nil)
        }
    }

    // MARK: 跨源聚合

    private struct Aggregate {
        var item: CatalogItem
        var source: CatalogSource
        var sources: Set<UUID>
        var bestRank: Int
        var score: Double
        var newest: Date?
        /// 「源 id|站点分类 id」：同一个源内的分类口径才有可比性。
        var categoryKeys: Set<String>

        var key: String { MobileHotKey.normalize(item.title) }
        var rating: Double? { MobileCinemaHomeBuilder.rating(item.remark) }
    }

    private static func aggregate(_ rails: [CinemaRail]) -> [Aggregate] {
        var map: [String: Aggregate] = [:]
        for rail in rails {
            for (index, item) in rail.items.prefix(30).enumerated() {
                let key = MobileHotKey.normalize(item.title)
                guard key.count >= 2 else { continue }
                let rankBonus = Double(max(0, 12 - index))
                var categoryKey: String?
                if let raw = item.categoryID, !raw.isEmpty {
                    categoryKey = "\(rail.source.id.uuidString)|\(raw)"
                }
                if var existing = map[key] {
                    existing.sources.insert(rail.source.id)
                    existing.bestRank = min(existing.bestRank, index)
                    existing.score += rankBonus
                    // 代表条目优先用有封面的那条，点进详情才不会空图。
                    if existing.item.coverURL.isEmpty, !item.coverURL.isEmpty {
                        existing.item = item
                        existing.source = rail.source
                    }
                    if let date = item.publishedAt, date > (existing.newest ?? .distantPast) {
                        existing.newest = date
                    }
                    if let categoryKey { existing.categoryKeys.insert(categoryKey) }
                    map[key] = existing
                } else {
                    map[key] = Aggregate(item: item,
                                         source: rail.source,
                                         sources: [rail.source.id],
                                         bestRank: index,
                                         score: rankBonus,
                                         newest: item.publishedAt,
                                         categoryKeys: categoryKey.map { [$0] } ?? [])
                }
            }
        }

        let now = Date()
        for key in map.keys {
            guard var entry = map[key] else { continue }
            // 覆盖源数是最强的「全网热」信号，其次才是名次与新鲜度。
            entry.score += Double(entry.sources.count - 1) * 30
            if let date = entry.newest {
                let days = now.timeIntervalSince(date) / 86_400
                if days <= 1 { entry.score += 12 }
                else if days <= 3 { entry.score += 8 }
                else if days <= 7 { entry.score += 4 }
            }
            map[key] = entry
        }
        return map.values.sorted(by: rankOrder)
    }

    private static func rankOrder(_ lhs: Aggregate, _ rhs: Aggregate) -> Bool {
        if lhs.score != rhs.score { return lhs.score > rhs.score }
        let left = lhs.newest ?? .distantPast
        let right = rhs.newest ?? .distantPast
        if left != right { return left > right }
        return lhs.bestRank < rhs.bestRank
    }

    // MARK: 轮播

    /// 轮播取数顺序：多源重合 → 豆瓣 → TMDB → 站点最新，凑够 `limit` 即停。
    /// 多源重合排在最前：这一类点开就能播，是唯一「可验证的热」。
    private static func buildHero(all: [Aggregate],
                                  douban: [MobileHotItem],
                                  tmdb: [MobileHotItem],
                                  limit: Int) -> [MobileCinemaCard] {
        var cards: [MobileCinemaCard] = []
        var seen = Set<String>()

        func append(_ card: MobileCinemaCard) {
            guard cards.count < limit, seen.insert(card.id).inserted else { return }
            cards.append(card)
        }

        // 多源重合的片已经在角标里写了「N 源可播」，不再重复一个「N 源」。
        for entry in all where entry.sources.count >= 2 {
            append(playableCard(entry, badge: nil))
        }

        for item in douban where cards.count < limit {
            append(externalOrPlayable(item, all: all, note: "豆瓣热门"))
        }

        for item in tmdb where cards.count < limit {
            append(externalOrPlayable(item, all: all, note: "TMDB 周榜"))
        }

        for entry in all.sorted(by: { ($0.newest ?? .distantPast) > ($1.newest ?? .distantPast) }) {
            append(playableCard(entry, badge: nil))
        }

        for entry in all {
            append(playableCard(entry, badge: nil))
        }

        return cards
    }

    /// 豆瓣 / TMDB 的条目先跟已加载的源做标题归一匹配：
    /// 命中就是可播卡，没命中才补位成「待找源」。
    private static func externalOrPlayable(_ item: MobileHotItem,
                                           all: [Aggregate],
                                           note: String) -> MobileCinemaCard {
        let key = MobileHotKey.normalize(item.title)
        if let hit = all.first(where: { $0.key == key }) {
            return playableCard(hit, badge: nil)
        }
        return MobileCinemaCard(id: "external|\(item.id)",
                                kind: .external,
                                title: item.title,
                                posterURL: item.posterURL,
                                badge: nil,
                                rating: item.badge,
                                status: "待找源",
                                note: "\(note) · 待找源",
                                sourceCount: 0)
    }

    private static func playableCard(_ entry: Aggregate, badge: String?) -> MobileCinemaCard {
        MobileCinemaCard(id: "play|\(entry.key)",
                         kind: .playable,
                         title: entry.item.title,
                         posterURL: entry.item.coverURL,
                         badge: badge,
                         rating: entry.rating.map { String(format: "%.1f", $0) },
                         status: status(for: entry.item),
                         note: entry.item.episodeBadge ?? entry.source.name,
                         source: entry.source,
                         item: entry.item,
                         sourceCount: entry.sources.count)
    }

    // MARK: 栏目

    private static func buildSections(all: [Aggregate],
                                      douban: [MobileHotItem],
                                      doubanTop: [MobileHotItem],
                                      tmdbTop: [MobileHotItem],
                                      watched: [CatalogProgress],
                                      searchWords: [String],
                                      heroKeys: Set<String>,
                                      limit: Int,
                                      minimum: Int) -> [MobileCinemaSection] {
        // 轮播独占：同一部片不在首屏重复出现。
        var used = heroKeys
        var sections: [MobileCinemaSection] = []

        /// 先取全页没出现过的；不足 `minimum` 时才允许与前几栏重复，
        /// 保证每一栏都至少有 6 条，而不是露两行残缺卡或整栏消失。
        /// `numbered` 为真时，去重后再按展示顺序重排名次，不会出现「第一条是第 21 名」。
        func take(_ kind: MobileCinemaRailKind,
                  _ subtitle: String,
                  _ pool: [MobileCinemaCard],
                  numbered: Bool = false) {
            var picked: [MobileCinemaCard] = []
            var seen = Set<String>()
            for card in pool where !used.contains(card.id) && seen.insert(card.id).inserted {
                picked.append(card)
                if picked.count >= limit { break }
            }
            if picked.count < minimum {
                for card in pool where seen.insert(card.id).inserted {
                    picked.append(card)
                    if picked.count >= limit { break }
                }
            }
            guard picked.count >= minimum else { return }
            if numbered {
                for index in picked.indices { picked[index].badge = "\(index + 1)" }
            }
            used.formUnion(picked.map(\.id))
            sections.append(MobileCinemaSection(kind: kind, subtitle: subtitle, cards: picked))
        }

        // 热搜放最前：这一栏是「此刻大家在找什么」，比任何静态榜单都新。
        // 本机搜索词命中片名，再用豆瓣热门补位。
        var trendingPool: [MobileCinemaCard] = []
        var trendingSeen = Set<String>()
        for word in searchWords.prefix(10) {
            let key = MobileHotKey.normalize(word)
            guard key.count >= 2 else { continue }
            guard let hit = all.first(where: { $0.key.contains(key) || key.contains($0.key) }) else { continue }
            let card = playableCard(hit, badge: "搜过")
            if trendingSeen.insert(card.id).inserted { trendingPool.append(card) }
        }
        for item in douban {
            let card = externalOrPlayable(item, all: all, note: "豆瓣热门")
            if trendingSeen.insert(card.id).inserted { trendingPool.append(card) }
            if trendingPool.count >= limit { break }
        }
        take(.trending, "你在搜的 + 豆瓣热门", trendingPool)

        // 豆瓣榜紧跟在热搜下面：站内热度之后接一层外部口碑。
        take(.doubanTop, "豆瓣评分榜", cardList(doubanTop, all: all, note: "豆瓣榜"))

        // 多源精选：至少 2 个源同时出现。
        let multi = all.filter { $0.sources.count >= 2 }
        take(.multiSource, "几个源同时推", multi.map { playableCard($0, badge: "\($0.sources.count) 源") })

        // 专属推荐：多源重合 ∩ 你的口味；没有口味线索时就退到「多源 + 高分」。
        let taste = buildTaste(all: all, watched: watched, searchWords: searchWords)
        let exclusivePool = multi.isEmpty ? all : multi
        let exclusive = exclusivePool
            .sorted { taste.score($0) > taste.score($1) }
            .map { playableCard($0, badge: nil) }
        take(.exclusive, taste.hasSignal ? "多源里挑你会看的" : "多源里分最高的", exclusive)

        // 猜你喜欢：同源同分类 / 搜索词命中 / 同源 三个信号，命中已看过的降权但不隐藏。
        take(.forYou, taste.subtitle, taste.pool)

        // 热播榜：全网算分，7 天内更新优先；没有日期的不排除，只不吃新鲜度加分。
        let recentCutoff = Date().addingTimeInterval(-7 * 86_400)
        let hotPool = all.filter { entry in
            guard let date = entry.newest else { return true }
            return date >= recentCutoff
        }
        take(.hot, "按全网热度", hotPool.map { playableCard($0, badge: nil) }, numbered: true)

        // 最新榜：必须真有近 7 天的更新时间，站点没给日期的条目不参与。
        let latestPool = all
            .filter { ($0.newest ?? .distantPast) >= recentCutoff }
            .sorted { ($0.newest ?? .distantPast) > ($1.newest ?? .distantPast) }
        take(.latest, "近 7 天更新", latestPool.map { playableCard($0, badge: nil) })

        // 高分榜：站点 remark 里的评分 ≥ 8，不限时间。
        let ratedPool = all
            .filter { ($0.rating ?? 0) >= 8 }
            .sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }
        take(.rated, "站点评分 8 分以上", ratedPool.map { playableCard($0, badge: nil) })

        // TMDB 高分：外部榜单，本地能对上片源的就直接可播。
        take(.tmdbTop, "TMDB 评分榜", cardList(tmdbTop, all: all, note: "TMDB 高分"))

        return sections
    }

    private static func cardList(_ items: [MobileHotItem],
                                 all: [Aggregate],
                                 note: String) -> [MobileCinemaCard] {
        var seen = Set<String>()
        return items.compactMap { item in
            let card = externalOrPlayable(item, all: all, note: note)
            return seen.insert(card.id).inserted ? card : nil
        }
    }

    // MARK: 猜你喜欢

    private struct Taste {
        var subtitle: String
        var hasSignal: Bool
        var pool: [MobileCinemaCard]
        var score: (Aggregate) -> Double
    }

    /// 只用端上真实拿得到的数据：
    /// 1. 观看记录里的条目在同源同分类下的其他片（最强信号）；
    /// 2. 搜索词命中片名；
    /// 3. 与看过的片同源；
    /// 已看过的降 4 分，但不剔除。
    private static func buildTaste(all: [Aggregate],
                                   watched: [CatalogProgress],
                                   searchWords: [String]) -> Taste {
        var watchedKeys = Set<String>()
        var watchedSources = Set<UUID>()
        var watchedCategories = Set<String>()
        for progress in watched.prefix(12) {
            watchedKeys.insert(MobileHotKey.normalize(progress.title))
            watchedSources.insert(progress.sourceID)
            if let match = all.first(where: {
                $0.source.id == progress.sourceID && $0.item.id == progress.itemID
            }) {
                watchedCategories.formUnion(match.categoryKeys)
            }
        }

        let words = searchWords.prefix(8).map(MobileHotKey.normalize).filter { $0.count >= 2 }

        func preference(_ entry: Aggregate) -> Double {
            var score = 0.0
            if !watchedCategories.isEmpty && !watchedCategories.isDisjoint(with: entry.categoryKeys) {
                score += 6
            }
            for (index, word) in words.enumerated() where entry.key.contains(word) || word.contains(entry.key) {
                score += Double(8 - index) * 0.8
                break
            }
            if watchedSources.contains(entry.source.id) { score += 1.5 }
            if watchedKeys.contains(entry.key) { score -= 4 }
            // 兜底：没有任何线索时，靠热度与评分把这一栏填满。
            score += entry.score * 0.01 + (entry.rating ?? 0) * 0.05
            return score
        }

        let hasSignal = !watchedCategories.isEmpty || !watchedKeys.isEmpty || !words.isEmpty
        let pool = all
            .sorted { preference($0) > preference($1) }
            .map { playableCard($0, badge: nil) }
        return Taste(subtitle: hasSignal ? "按你看过的题材" : "高分新片先看",
                     hasSignal: hasSignal,
                     pool: pool,
                     score: preference)
    }

    // MARK: 小工具

    /// 海报底部的状态角标：上新 > 完结 > 更新进度。
    private static func status(for item: CatalogItem) -> String? {
        if let date = item.publishedAt,
           Date().timeIntervalSince(date) < 2 * 86_400 {
            return "上新"
        }
        let text = item.remark
        if text.contains("完结") || text.contains("全集") { return "完结" }
        if let range = text.range(of: #"更新至[^·|,，\s]*"#, options: .regularExpression) {
            return String(text[range])
        }
        if let range = text.range(of: #"全\s*\d+\s*集"#, options: .regularExpression) {
            return String(text[range])
        }
        if let range = text.range(of: #"第\s*\d+\s*期"#, options: .regularExpression) {
            return String(text[range])
        }
        return nil
    }

    /// 站点 remark 里的评分（「8.3 分」），拿不到就是 nil。
    private static func rating(_ remark: String) -> Double? {
        guard let range = remark.range(of: #"\d+(?:\.\d+)?\s*分"#,
                                       options: .regularExpression) else { return nil }
        let text = remark[range]
            .replacingOccurrences(of: "分", with: "")
            .trimmingCharacters(in: .whitespaces)
        return Double(text)
    }
}
#endif