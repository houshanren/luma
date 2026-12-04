#if os(iOS)
import Foundation
import LumaDomain

// MARK: - 频道

/// 影院里的常规频道。每个频道共用一套骨架（焦点 + 小结 + 分块 + 全部），
/// 差异只体现在配方：分几块、每块什么口径、竖屏还是横屏。
package enum MobileChannelKind: String, CaseIterable, Hashable {
    case drama = "电视剧"
    case movie = "电影"
    case variety = "综艺"
    case documentary = "纪录片"
    case shortPlay = "短剧"
    case anime = "动漫"
    case kids = "少儿"
    case sports = "体育"
    case concert = "演唱会"
    /// 站点新加、还没专属配方的分类：一律按这套通用骨架铺，保证加进来就有内容。
    case generic = ""

    package var title: String { rawValue }

    /// 站点的分类名不统一：同一档可能有好几个叫法，能对上就按这一档排。
    /// 采集站常见的带前缀写法（体育赛事 / 爽文短剧 / 儿童儿歌 / 动画片）靠下面的包含匹配兜住。
    package var aliases: [String] {
        switch self {
        case .drama: return ["电视剧", "连续剧", "剧集"]
        case .movie: return ["电影"]
        case .variety: return ["综艺"]
        case .anime: return ["动漫", "动画", "番剧"]
        case .kids: return ["少儿", "儿童", "亲子", "儿歌"]
        case .sports: return ["体育", "体院", "赛事", "足球", "篮球", "NBA"]
        case .concert: return ["演唱会", "音乐现场", "演出", "晚会"]
        case .documentary: return ["纪录片", "记录片", "纪实"]
        case .shortPlay: return ["短剧", "微短剧", "漫剧", "爽剧"]
        case .generic: return []
        }
    }

    /// 先认精确名，再认包含：站点分类常带后缀（`体育赛事`、`爽文短剧`、`儿童儿歌`），
    /// 精确匹配接不住就永远落到通用骨架，短剧的竖屏双列、体育的横版大图都白配了。
    package static func match(_ category: String) -> MobileChannelKind? {
        let name = category.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let exact = allCases.first(where: { $0.aliases.contains(name) }) {
            return exact
        }
        return allCases.first { kind in
            kind != .generic && kind.aliases.contains { name.contains($0) }
        }
    }
}

/// 近 7 天里某一天更新了几部。
package struct MobileChannelHeatDay: Identifiable, Hashable {
    package var day: Date
    package var count: Int

    package var id: Date { day }
}

/// 一块内容的排布方式。
package enum MobileChannelBlockStyle: String, Hashable {
    /// 3 列竖版海报（默认）。
    case grid3
    /// 2 列横版大剧照：影院感，一屏 6 部。
    case grid2Wide
    /// 单列大图：纪录片那种慢下来的看法。
    case immersive
    /// 竖屏双列：短剧专用。
    case shortGrid
}

package struct MobileChannelBlock: Identifiable, Hashable {
    package var id: String
    package var title: String
    package var subtitle: String
    package var style: MobileChannelBlockStyle
    package var cards: [MobileCinemaCard]

    package init(id: String,
                 title: String,
                 subtitle: String,
                 style: MobileChannelBlockStyle,
                 cards: [MobileCinemaCard]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.style = style
        self.cards = cards
    }
}

package struct MobileChannelHome {
    /// 横版焦点带：3–4 张，只在这里出现的片不再进下面的块。
    package var focus: [MobileCinemaCard]
    /// 一句话现状：近 7 天更新几部、连载几部、完结几部。
    package var summary: String
    /// 近 7 天更新热力：从今天往前数 7 天。
    package var heat: [MobileChannelHeatDay]
    package var blocks: [MobileChannelBlock]
    /// 这一档一共多少部（去重后）。
    package var total: Int

    package init(focus: [MobileCinemaCard] = [],
                 summary: String = "",
                 heat: [MobileChannelHeatDay] = [],
                 blocks: [MobileChannelBlock] = [],
                 total: Int = 0) {
        self.focus = focus
        self.summary = summary
        self.heat = heat
        self.blocks = blocks
        self.total = total
    }
}

// MARK: - 播出状态

/// 从站点备注里读出来的连载状态。读不出来就是 `unknown`，界面不显示，绝不猜。
package enum MobileAirState: Equatable {
    case ongoing(episode: Int?)
    case ended(total: Int?)
    case unknown

    package var isEnded: Bool {
        if case .ended = self { return true }
        return false
    }

    package var isOngoing: Bool {
        if case .ongoing = self { return true }
        return false
    }
}

// MARK: - 编排

/// 把已经跨源聚合好的卡片编排成「频道首页」。
///
/// 和 `MobileCinemaHomeBuilder` 一样是纯计算：不发请求、不碰 UI，
/// 切频道、切日期、回来重算都不会再等网络。
package enum MobileChannelHomeBuilder {
    /// - Parameters:
    ///   - cards: 当前频道已经聚合好的卡片（同一部片只出现一次）。
    ///   - doubanTop: 豆瓣高分榜，用来和已加载的条目做标题归一匹配。
    ///   - performance: 剧键 → 本机表现系数（0.55–1.4），没有就按 1 算。
    ///   - heatDay: 点中近 7 天里的某一天时，只留那天更新的片。
    package static func build(kind: MobileChannelKind,
                              cards: [MobileCinemaCard],
                              doubanTop: [MobileHotItem] = [],
                              performance: [String: Double] = [:],
                              heatDay: Date? = nil,
                              now: Date = Date(),
                              calendar: Calendar = .current,
                              focusLimit: Int = 4,
                              blockLimit: Int = 9,
                              blockMinimum: Int = 3) -> MobileChannelHome {
        let recipe = Recipe.of(kind)
        let all = cards.filter { !$0.title.isEmpty }
        let heatDays = heat(days: all, now: now, calendar: calendar)
        guard !all.isEmpty else {
            return MobileChannelHome(heat: heatDays)
        }

        let scoped = heatDay.map { day in
            all.filter { card in
                guard let date = card.item?.publishedAt else { return false }
                return calendar.isDate(date, inSameDayAs: day)
            }
        } ?? all

        let scored = scoped.sorted { rank($0, $1, performance) }

        var used = Set<String>()
        let focus = pick(scored,
                         limit: focusLimit,
                         minimum: 0,
                         used: &used) { recipe.focusAccepts($0) }

        var blocks: [MobileChannelBlock] = []
        func add(_ id: String,
                 _ title: String,
                 _ subtitle: String,
                 _ style: MobileChannelBlockStyle,
                 _ pool: [MobileCinemaCard]) {
            let picked = pick(pool, limit: blockLimit, minimum: blockMinimum, used: &used) { _ in true }
            guard !picked.isEmpty else { return }
            blocks.append(MobileChannelBlock(id: id,
                                             title: title,
                                             subtitle: subtitle,
                                             style: style,
                                             cards: picked))
        }

        switch kind {
        case .drama:
            add("drama.ongoing", "正在连载", "更新得最勤的在前", recipe.style,
                scored.filter { airState($0).isOngoing })
            add("drama.ended", "已完结", "可以一口气看完", recipe.style,
                scored.filter { airState($0).isEnded })
            add("drama.douban", "豆瓣高分", "站内能播的优先", recipe.style,
                doubanCards(doubanTop, in: scored))

        case .shortPlay:
            add("short.ended", "完结 · 一口气看完", "不用等更新", recipe.style,
                scored.filter { airState($0).isEnded })
            add("short.ongoing", "连载中", "还在更，先追这些", recipe.style,
                scored.filter { airState($0).isOngoing })
            add("short.all", "全部短剧", "\(scoped.count) 部", recipe.style, scored)

        case .movie:
            add("movie.douban", "豆瓣高分", "站内能播的优先", recipe.style,
                doubanCards(doubanTop, in: scored))
            add("movie.all", "全部电影", "按更新与口碑排", recipe.style, scored)

        case .variety:
            add("variety.episodes", "追更中", "更新到第几期都在这", recipe.style,
                scored.filter { airState($0).isOngoing })
            add("variety.all", "全部综艺", "按更新与口碑排", recipe.style, scored)

        case .documentary:
            add("doc.all", "慢慢看", "自然 · 历史 · 美食 · 人文", recipe.style, scored)

        case .anime:
            add("anime.ongoing", "新番连载", "更新得最勤的在前", recipe.style,
                scored.filter { airState($0).isOngoing })
            add("anime.ended", "已完结", "补番不用等", recipe.style,
                scored.filter { airState($0).isEnded })
            // 采集站极少有独立的「少儿」分类，小朋友看的都混在动画里：按片名认，不靠分类猜。
            add("anime.kids", "少儿向", "奥特曼 · 佩奇 · 汪汪队", recipe.style,
                scored.filter { isKidsFacing($0) })
            add("anime.douban", "豆瓣高分", "站内能播的优先", recipe.style,
                doubanCards(doubanTop, in: scored))

        case .kids:
            add("kids.latest", "最近更新", "近 7 天上的新片", recipe.style,
                scored.filter { isRecent($0, now: now) })
            add("kids.all", "全部少儿", "\(scoped.count) 部", recipe.style, scored)

        case .sports:
            add("sports.latest", "最近更新", "刚结束的排前面", recipe.style,
                scored.filter { isRecent($0, now: now) })
            add("sports.all", "全部体育", "\(scoped.count) 部", recipe.style, scored)

        case .concert:
            add("concert.all", "全部演唱会", "现场为大图让路", recipe.style, scored)

        case .generic:
            add("generic.latest", "最近更新", "近 7 天上的新片", recipe.style,
                scored.filter { isRecent($0, now: now) })
            add("generic.all", "全部", "\(scoped.count) 部", recipe.style, scored)
        }

        return MobileChannelHome(focus: focus,
                                 summary: summary(kind: kind, scoped: scoped, heat: heatDays),
                                 heat: heatDays,
                                 blocks: blocks,
                                 total: scoped.count)
    }

    // MARK: 选片

    /// 跨源重合 → 有封面 → 更新更近 → 口碑更高。
    private static func rank(_ lhs: MobileCinemaCard,
                             _ rhs: MobileCinemaCard,
                             _ performance: [String: Double]) -> Bool {
        let leftScore = score(lhs, performance)
        let rightScore = score(rhs, performance)
        if leftScore != rightScore { return leftScore > rightScore }
        let leftDate = lhs.item?.publishedAt ?? .distantPast
        let rightDate = rhs.item?.publishedAt ?? .distantPast
        if leftDate != rightDate { return leftDate > rightDate }
        return lhs.title < rhs.title
    }

    private static func score(_ card: MobileCinemaCard, _ performance: [String: Double]) -> Double {
        var value = Double(max(1, card.sourceCount)) * 30
        if card.isPlayable { value += 12 }
        if !card.posterURL.isEmpty { value += 6 }
        if let rating = Double(card.rating ?? "") { value += rating }
        value *= performance[MobileHotKey.normalize(card.title)] ?? 1
        return value
    }

    private static func pick(_ pool: [MobileCinemaCard],
                             limit: Int,
                             minimum: Int,
                             used: inout Set<String>,
                             accept: (MobileCinemaCard) -> Bool) -> [MobileCinemaCard] {
        var first: [MobileCinemaCard] = []
        var fallback: [MobileCinemaCard] = []
        var seen = Set<String>()
        for card in pool where accept(card) && seen.insert(card.id).inserted {
            if used.contains(card.id) {
                fallback.append(card)
            } else {
                first.append(card)
                if first.count >= limit { break }
            }
        }
        var result = first
        if result.count < minimum {
            for card in fallback where result.count < limit {
                guard !result.contains(where: { $0.id == card.id }) else { continue }
                result.append(card)
            }
        }
        used.formUnion(result.map(\.id))
        return result
    }

    /// 豆瓣高分榜按片名归一匹配：只在「当前频道已加载」的片里挑，不越界。
    private static func doubanCards(_ top: [MobileHotItem],
                                    in cards: [MobileCinemaCard]) -> [MobileCinemaCard] {
        guard !top.isEmpty else { return [] }
        var byKey: [String: MobileCinemaCard] = [:]
        for card in cards where byKey[MobileHotKey.normalize(card.title)] == nil {
            byKey[MobileHotKey.normalize(card.title)] = card
        }
        var result: [MobileCinemaCard] = []
        for item in top {
            guard let card = byKey[MobileHotKey.normalize(item.title)] else { continue }
            guard !result.contains(where: { $0.id == card.id }) else { continue }
            result.append(card)
        }
        return result
    }

    // MARK: 近 7 天

    private static func heat(days cards: [MobileCinemaCard],
                             now: Date,
                             calendar: Calendar) -> [MobileChannelHeatDay] {
        let today = calendar.startOfDay(for: now)
        guard let first = calendar.date(byAdding: .day, value: -6, to: today) else { return [] }
        var buckets: [Date: Int] = [:]
        for offset in 0..<7 {
            if let day = calendar.date(byAdding: .day, value: offset, to: first) {
                buckets[day] = 0
            }
        }
        for card in cards {
            guard let date = card.item?.publishedAt else { continue }
            let day = calendar.startOfDay(for: date)
            guard buckets[day] != nil else { continue }
            buckets[day, default: 0] += 1
        }
        return (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: first) else { return nil }
            return MobileChannelHeatDay(day: day, count: buckets[day] ?? 0)
        }
    }

    private static func summary(kind: MobileChannelKind,
                                scoped: [MobileCinemaCard],
                                heat: [MobileChannelHeatDay]) -> String {
        let week = heat.reduce(0) { $0 + $1.count }
        let ongoing = scoped.filter { airState($0).isOngoing }.count
        let ended = scoped.filter { airState($0).isEnded }.count
        switch kind {
        case .drama, .anime:
            // 连载 / 完结是读备注读出来的：读不出来就不写这一句，别摆一个 0 给人看。
            var bits = ["近 7 天更新 \(week) 部"]
            if ongoing > 0 { bits.append("连载 \(ongoing)") }
            if ended > 0 { bits.append("完结 \(ended)") }
            return bits.joined(separator: " · ")
        case .shortPlay:
            return "\(scoped.count) 部 · 完结 \(ended) 部"
        case .variety:
            var bits = ["近 7 天更新 \(week) 期"]
            if ongoing > 0 { bits.append("追更中 \(ongoing) 档") }
            return bits.joined(separator: " · ")
        case .documentary:
            return "\(scoped.count) 部 · 慢慢看"
        case .movie:
            return "\(scoped.count) 部 · 近 7 天新增 \(week)"
        case .kids:
            return "\(scoped.count) 部 · 大图点着方便"
        case .sports:
            var bits = ["近 7 天更新 \(week) 部"]
            if ongoing > 0 { bits.append("追更 \(ongoing)") }
            return bits.joined(separator: " · ")
        case .concert:
            return "\(scoped.count) 场 · 现场优先"
        case .generic:
            return "\(scoped.count) 部 · 近 7 天新增 \(week)"
        }
    }

    // MARK: 备注解析

    /// 「已完结 全 24 集」「更新至第 12 集」「更新至 6 期」这类备注。
    /// 只会读出字面能证明的东西：读不到期数就只给状态，不补数字。
    package static func airState(_ card: MobileCinemaCard) -> MobileAirState {
        airState(remark: card.item?.remark ?? card.status ?? "")
    }

    package static func airState(remark: String) -> MobileAirState {
        let text = remark.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .unknown }
        let isEnded = text.contains("完结") || text.contains("全集")
        if isEnded {
            return .ended(total: number(in: text, pattern: "全\\s*\\d+\\s*[集期]"))
        }
        if let episode = number(in: text, pattern: "更新至\\s*第?\\s*\\d+\\s*[集期]") {
            return .ongoing(episode: episode)
        }
        if let episode = number(in: text, pattern: "第\\s*\\d+\\s*[集期]") {
            return .ongoing(episode: episode)
        }
        if text.contains("连载") || text.contains("更新中") {
            return .ongoing(episode: nil)
        }
        return .unknown
    }

    private static func number(in text: String, pattern: String) -> Int? {
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return Int(text[range].filter(\.isNumber))
    }

    /// 近 7 天更新过的：只认 `publishedAt`，拿不到日期就不算新。
    private static func isRecent(_ card: MobileCinemaCard, now: Date) -> Bool {
        guard let date = card.item?.publishedAt, date <= now else { return false }
        return now.timeIntervalSince(date) <= 7 * 86_400
    }

    /// 少儿向片名里会出现的固定 IP / 童谣词。只认片名，不猜分类，也不按简介推断。
    private static let kidsKeywords = [
        "奥特曼", "小猪佩奇", "佩奇", "汪汪队", "熊出没", "超级飞侠", "宝宝巴士",
        "儿歌", "童谣", "巧虎", "猪猪侠", "喜羊羊", "小马宝莉", "萌鸡小队",
        "布鲁可", "巴啦啦", "爱探险的朵拉", "托马斯", "海底小纵队", "迷你特工队",
        "贝乐虎", "碰碰狐", "大耳朵图图", "舒克和贝塔", "葫芦娃", "大头儿子"
    ]

    private static func isKidsFacing(_ card: MobileCinemaCard) -> Bool {
        let title = card.title
        guard !title.isEmpty else { return false }
        return kidsKeywords.contains { title.contains($0) }
    }

    // MARK: 配方

    /// 每个频道只差这一份配方：排布方式、焦点口径。
    private struct Recipe {
        var style: MobileChannelBlockStyle
        var focusAccepts: (MobileCinemaCard) -> Bool

        static let playable = { (card: MobileCinemaCard) in
            card.isPlayable && !card.posterURL.isEmpty
        }

        static func of(_ kind: MobileChannelKind) -> Recipe {
            switch kind {
            case .drama:
                return Recipe(style: .grid3, focusAccepts: playable)
            case .shortPlay:
                return Recipe(style: .shortGrid, focusAccepts: { $0.isPlayable && !$0.posterURL.isEmpty })
            case .movie:
                return Recipe(style: .grid2Wide, focusAccepts: playable)
            case .variety:
                return Recipe(style: .grid3, focusAccepts: playable)
            case .documentary:
                return Recipe(style: .immersive, focusAccepts: playable)
            case .anime:
                return Recipe(style: .grid3, focusAccepts: playable)
            case .kids:
                return Recipe(style: .grid2Wide, focusAccepts: playable)
            case .sports:
                return Recipe(style: .grid2Wide, focusAccepts: playable)
            case .concert:
                return Recipe(style: .immersive, focusAccepts: playable)
            case .generic:
                return Recipe(style: .grid3, focusAccepts: playable)
            }
        }
    }
}
#endif
