#if os(iOS)
import UIKit
import Observation
import LumaDomain
import LumaSourceKit

// MARK: - 热播条目

/// 热播轨里的一张卡。三种来源：
/// - `network`：本站各源首页聚合出来的，点开直接进详情；
/// - `tmdb` / `douban`：榜单里只有片名和海报，点开去聚合页找片源。
package struct MobileHotItem: Identifiable, Codable, Hashable {
    package enum Origin: String, Codable {
        case network
        case tmdb
        case douban
    }

    package var origin: Origin
    package var id: String
    package var title: String
    package var subtitle: String = ""
    package var posterURL: String = ""
    /// 左上角的小角标：全网是名次，TMDB / 豆瓣是评分。
    package var badge: String?
    package var isTV: Bool?
    /// 全网热播时才有：能直达的站点与条目。
    package var source: CatalogSource?
    package var item: CatalogItem?
    package var rank: Int = 0

    package var searchTitle: String { title }
}

// MARK: - 片名归一化

package enum MobileHotKey {
    /// 跨源合并同一部片：剪掉括号、季数、年份与画质/语言标记，只留主体。
    /// 正则与 mac 的 TMDB 补全共用 `TitleNormalizer`，两端不会再把同一部片归一成两个 key。
    package static func normalize(_ title: String) -> String {
        TitleNormalizer.matchKey(title)
    }
}

// MARK: - 全网热播（零额外请求）

extension MobileHotItem {
    /// 跨源聚合：同一部片出现在越多源的首页、排得越靠前、更新时间越近，热度越高。
    /// 数据全部来自已经拉回来的首页导轨，不额外发一次请求。
    package static func network(rails: [CinemaRail], limit: Int = 18) -> [MobileHotItem] {
        struct Candidate {
            var item: CatalogItem
            var source: CatalogSource
            var bestRank: Int
            var sources: Set<UUID>
            var score: Double
        }

        var map: [String: Candidate] = [:]
        for rail in rails {
            for (index, item) in rail.items.prefix(30).enumerated() {
                let key = MobileHotKey.normalize(item.title)
                guard key.count >= 2 else { continue }
                // 越靠前权重越高：首页前 12 位有效，后面的不再加分。
                let rankBonus = Double(max(0, 12 - index))
                if var existing = map[key] {
                    existing.sources.insert(rail.source.id)
                    existing.bestRank = min(existing.bestRank, index)
                    existing.score += rankBonus
                    // 代表条目优先用有名次的、有封面的那条。
                    if existing.item.coverURL.isEmpty, !item.coverURL.isEmpty {
                        existing.item = item
                        existing.source = rail.source
                    }
                    map[key] = existing
                } else {
                    map[key] = Candidate(item: item,
                                         source: rail.source,
                                         bestRank: index,
                                         sources: [rail.source.id],
                                         score: rankBonus)
                }
            }
        }

        let now = Date()
        let ranked = map.values.map { candidate -> (Candidate, Double) in
            var score = candidate.score
            // 覆盖源数是最强的「全网热」信号。
            score += Double(candidate.sources.count - 1) * 30
            if let date = candidate.item.publishedAt {
                let days = now.timeIntervalSince(date) / 86_400
                if days <= 1 { score += 12 }
                else if days <= 3 { score += 8 }
                else if days <= 7 { score += 4 }
            }
            return (candidate, score)
        }
        .sorted { $0.1 > $1.1 }
        .prefix(limit)

        return ranked.enumerated().map { index, pair in
            let candidate = pair.0
            return MobileHotItem(origin: .network,
                                 id: "hot|\(MobileHotKey.normalize(candidate.item.title))",
                                 title: candidate.item.title,
                                 subtitle: networkSubtitle(candidate.sources.count, item: candidate.item),
                                 posterURL: candidate.item.coverURL,
                                 badge: "\(index + 1)",
                                 isTV: nil,
                                 source: candidate.source,
                                 item: candidate.item,
                                 rank: index + 1)
        }
    }

    private static func networkSubtitle(_ sourceCount: Int, item: CatalogItem) -> String {
        var parts: [String] = []
        if sourceCount > 1 { parts.append("\(sourceCount) 个源在推") }
        if let fresh = freshness(item) { parts.append(fresh) }
        if parts.isEmpty { parts.append(item.remark) }
        return parts.joined(separator: " · ")
    }

    private static func freshness(_ item: CatalogItem) -> String? {
        guard let date = item.publishedAt else { return nil }
        let hours = Date().timeIntervalSince(date) / 3_600
        if hours < 1 { return "刚刚更新" }
        if hours < 24 { return "\(Int(hours)) 小时前更新" }
        let days = Int(hours / 24)
        if days <= 7 { return "\(days) 天前更新" }
        return nil
    }
}

// MARK: - 豆瓣热门

/// 豆瓣「热门」列表（非官方接口，和 mac 的 DoubanClient 是同一套思路）。
/// 只取片名 / 评分 / 海报 / 年份，点开去聚合页找片源；接口被拦就安静地隐藏这一档。
package enum MobileDouban {
    package static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"

    /// `type` 取 `movie` / `tv`；`tag=热门` 就是豆瓣自己的热播概念。
    package static func hot(isTV: Bool, limit: Int = 20) async -> [MobileHotItem] {
        await fetch(isTV: isTV, tag: "热门", sort: "recommend", limit: limit, subtitle: "豆瓣热门")
    }

    /// 豆瓣高分：同一套接口换 `tag=豆瓣高分` + 按评分排，用来做首页的高分榜。
    package static func topRated(isTV: Bool, limit: Int = 20) async -> [MobileHotItem] {
        await fetch(isTV: isTV, tag: "豆瓣高分", sort: "rank", limit: limit, subtitle: "豆瓣高分")
    }

    private static func fetch(isTV: Bool,
                              tag: String,
                              sort: String,
                              limit: Int,
                              subtitle: String) async -> [MobileHotItem] {
        guard var components = URLComponents(string: "https://movie.douban.com/j/search_subjects")
        else { return [] }
        components.queryItems = [
            URLQueryItem(name: "type", value: isTV ? "tv" : "movie"),
            URLQueryItem(name: "tag", value: tag),
            URLQueryItem(name: "sort", value: sort),
            URLQueryItem(name: "page_limit", value: String(limit)),
            URLQueryItem(name: "page_start", value: "0")
        ]
        guard let url = components.url else { return [] }

        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let cookie = MobileScrapeConfig.doubanCookie.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let subjects = object["subjects"] as? [[String: Any]] else { return [] }

        return subjects.enumerated().compactMap { index, subject -> MobileHotItem? in
            guard let id = (subject["id"] as? String) ?? (subject["id"] as? NSNumber)?.stringValue,
                  let title = (subject["title"] as? String), !title.isEmpty else { return nil }
            let rate = Double((subject["rate"] as? String) ?? "")
            let poster = posterURL(subject["cover"] as? String)
            return MobileHotItem(origin: .douban,
                                 id: "douban|\(id)",
                                 title: title,
                                 subtitle: subtitle,
                                 posterURL: poster ?? "",
                                 badge: rate.map { String(format: "%.1f", $0) },
                                 isTV: isTV,
                                 rank: index + 1)
        }
    }

    /// 按片名取豆瓣评分：先 `subject_suggest` 命中条目，再由 `subject_abstract` 带出 rate。
    /// 匿名就能查，Cookie 只用来提高成功率；失败一律当没有，同一部片半小时内只问一次。
    package static func rating(title: String, isTV: Bool, year: Int?) async -> Double? {
        let key = MobileHotKey.normalize(title)
        guard key.count >= 2 else { return nil }
        if let hit = ratingCache[key], Date().timeIntervalSince(hit.at) < 1_800 {
            return hit.score
        }
        let client = DoubanClient(apiBase: "https://movie.douban.com",
                                  cookie: MobileScrapeConfig.doubanCookie,
                                  timeout: 8)
        let hits = (try? await client.search(query: title, isTV: isTV, year: year)) ?? []
        let score = hits.compactMap(\.rating).first
        ratingCache[key] = (Date(), score)
        return score
    }

    /// 豆瓣评分缓存：标题键 → 时间 + 分数（nil 也记，免得每次进详情都白问一次）。
    private static var ratingCache: [String: (at: Date, score: Double?)] = [:]

    /// 豆瓣海报有防盗链，取图要带 movie.douban.com 的 Referer。
    @MainActor
    package static func image(_ urlString: String) async -> UIImage? {
        guard let url = URL(string: urlString) else { return nil }
        let key = urlString as NSString
        if let hit = imageCache.object(forKey: key) { return hit }
        if let running = inflight[urlString] { return await running.value }
        let task = Task<UIImage?, Never> {
            var request = URLRequest(url: url, timeoutInterval: 12)
            request.setValue("image/*,*/*", forHTTPHeaderField: "Accept")
            request.setValue("https://movie.douban.com/", forHTTPHeaderField: "Referer")
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: data) else { return nil }
            return image
        }
        inflight[urlString] = task
        let image = await task.value
        inflight[urlString] = nil
        if let image { imageCache.setObject(image, forKey: key) }
        return image
    }

    private static func posterURL(_ raw: String?) -> String? {
        guard var value = raw, !value.isEmpty else { return nil }
        value = value.replacingOccurrences(of: "/s_ratio_poster/", with: "/l_ratio_poster/")
        if value.hasPrefix("//") { value = "https:" + value }
        return value
    }

    private static let imageCache = NSCache<NSString, UIImage>()
    private static var inflight: [String: Task<UIImage?, Never>] = [:]
}

// MARK: - 榜单缓存

/// TMDB / 豆瓣热播榜：6 小时缓存，先出缓存再后台换新，没配 TMDB 就整档隐藏。
@MainActor
@Observable
package final class MobileHotStore {
    package static let shared = MobileHotStore()

    package private(set) var tmdb: [MobileHotItem] = []
    package private(set) var douban: [MobileHotItem] = []
    /// 高分榜：豆瓣 / TMDB 各一份，和热播榜一起缓存。
    package private(set) var doubanTop: [MobileHotItem] = []
    package private(set) var tmdbTop: [MobileHotItem] = []
    package private(set) var isLoadingTMDB = false
    package private(set) var isLoadingDouban = false
    /// 拉过一轮且确实为空：界面上把这一档收掉，不再留一个空壳。
    package private(set) var tmdbHidden = false
    package private(set) var doubanHidden = false
    package private(set) var tmdbTopHidden = false
    package private(set) var doubanTopHidden = false

    private var lastLoaded: Date?

    private struct Envelope: Codable {
        var savedAt: Date
        var items: [MobileHotItem]
    }

    private static let ttl: TimeInterval = 6 * 3_600

    package func loadIfNeeded(force: Bool = false) async {
        if !force, let lastLoaded, Date().timeIntervalSince(lastLoaded) < Self.ttl { return }
        lastLoaded = Date()
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.loadTMDB() }
            group.addTask { await self.loadDouban() }
            group.addTask { await self.loadDoubanTop() }
            group.addTask { await self.loadTMDBTop() }
        }
    }

    // MARK: TMDB

    private func loadTMDB() async {
        guard MobileTMDB.isConfigured else {
            tmdbHidden = true
            return
        }
        if tmdb.isEmpty, let cached = await Self.read("hot.tmdb") {
            tmdb = cached.items
            // 缓存新鲜就不再请求，省一次网络。
            if Date().timeIntervalSince(cached.savedAt) < Self.ttl { return }
        }
        isLoadingTMDB = tmdb.isEmpty
        defer { isLoadingTMDB = false }

        async let movies = MobileTMDB.trendingFast(kind: .movie)
        async let shows = MobileTMDB.trendingFast(kind: .tv)
        let (movieList, tvList) = await (movies, shows)
        let merged = (movieList + tvList)
            .sorted { $0.popularity > $1.popularity }
            .prefix(20)
            .enumerated()
            .map { index, item in
                MobileHotItem(origin: .tmdb,
                              id: "tmdb|\(MobileHotKey.normalize(item.title))",
                              title: item.title,
                              subtitle: item.isTV ? "剧集热播" : "电影热播",
                              posterURL: item.posterURL ?? "",
                              badge: item.rating.map { String(format: "%.1f", $0) },
                              isTV: item.isTV,
                              rank: index + 1)
            }
        guard !merged.isEmpty else {
            tmdbHidden = tmdb.isEmpty
            return
        }
        tmdb = merged
        tmdbHidden = false
        await Self.write(Envelope(savedAt: Date(), items: merged), key: "hot.tmdb")
    }

    // MARK: 豆瓣

    private func loadDouban() async {
        if douban.isEmpty, let cached = await Self.read("hot.douban") {
            douban = cached.items
            if Date().timeIntervalSince(cached.savedAt) < Self.ttl { return }
        }
        isLoadingDouban = douban.isEmpty
        defer { isLoadingDouban = false }

        async let movies = MobileDouban.hot(isTV: false)
        async let shows = MobileDouban.hot(isTV: true)
        let (movieList, tvList) = await (movies, shows)
        // 两条榜交替排：剧和影各占一半，不做人为的「谁更热」比较。
        var merged: [MobileHotItem] = []
        for index in 0..<max(movieList.count, tvList.count) {
            if index < movieList.count { merged.append(movieList[index]) }
            if index < tvList.count { merged.append(tvList[index]) }
            if merged.count >= 20 { break }
        }
        guard !merged.isEmpty else {
            doubanHidden = douban.isEmpty
            return
        }
        var ranked = merged
        for index in ranked.indices { ranked[index].rank = index + 1 }
        douban = ranked
        doubanHidden = false
        await Self.write(Envelope(savedAt: Date(), items: ranked), key: "hot.douban")
    }

    // MARK: 豆瓣高分

    private func loadDoubanTop() async {
        if doubanTop.isEmpty, let cached = await Self.read("hot.douban.top") {
            doubanTop = cached.items
            if Date().timeIntervalSince(cached.savedAt) < Self.ttl { return }
        }
        async let movies = MobileDouban.topRated(isTV: false)
        async let shows = MobileDouban.topRated(isTV: true)
        let (movieList, tvList) = await (movies, shows)
        var merged: [MobileHotItem] = []
        for index in 0..<max(movieList.count, tvList.count) {
            if index < movieList.count { merged.append(movieList[index]) }
            if index < tvList.count { merged.append(tvList[index]) }
            if merged.count >= 20 { break }
        }
        guard !merged.isEmpty else {
            doubanTopHidden = doubanTop.isEmpty
            return
        }
        var ranked = merged
        for index in ranked.indices { ranked[index].rank = index + 1 }
        doubanTop = ranked
        doubanTopHidden = false
        await Self.write(Envelope(savedAt: Date(), items: ranked), key: "hot.douban.top")
    }

    // MARK: TMDB 高分

    private func loadTMDBTop() async {
        guard MobileTMDB.isConfigured else {
            tmdbTopHidden = true
            return
        }
        if tmdbTop.isEmpty, let cached = await Self.read("hot.tmdb.top") {
            tmdbTop = cached.items
            if Date().timeIntervalSince(cached.savedAt) < Self.ttl { return }
        }
        async let movies = MobileTMDB.topRated(kind: .movie)
        async let shows = MobileTMDB.topRated(kind: .tv)
        let (movieList, tvList) = await (movies, shows)
        let merged = (movieList + tvList)
            .sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }
            .prefix(20)
            .enumerated()
            .map { index, item in
                MobileHotItem(origin: .tmdb,
                              id: "tmdb|\(MobileHotKey.normalize(item.title))",
                              title: item.title,
                              subtitle: "TMDB 高分",
                              posterURL: item.posterURL ?? "",
                              badge: item.rating.map { String(format: "%.1f", $0) },
                              isTV: item.isTV,
                              rank: index + 1)
            }
        guard !merged.isEmpty else {
            tmdbTopHidden = tmdbTop.isEmpty
            return
        }
        tmdbTop = merged
        tmdbTopHidden = false
        await Self.write(Envelope(savedAt: Date(), items: merged), key: "hot.tmdb.top")
    }

    // MARK: 缓存读写

    private static func read(_ key: String) async -> Envelope? {
        guard let data = await MobileCache.read(.catalog, key: key) else { return nil }
        return try? JSONDecoder().decode(Envelope.self, from: data)
    }

    private static func write(_ envelope: Envelope, key: String) async {
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        await MobileCache.write(.catalog, key: key, data: data)
    }
}

// MARK: - 上映日期（按需补全）

/// 上映 / 首播日期缓存：只在用户把列表切到「按上映」时，才对当前这几条按需问 TMDB。
/// 命中的记住日期，没命中的也记住一次，避免同一部片反复请求。
@MainActor
@Observable
package final class MobileReleaseDates {
    package static let shared = MobileReleaseDates()

    private(set) var dates: [String: TimeInterval] = [:]
    private static let storeKey = "luma.releaseDates.v1"
    /// 单次最多补这么多条：够铺满一屏外加一点缓冲，再多的等下次触发。
    private static let batchLimit = 24

    package init() {
        guard let data = UserDefaults.standard.data(forKey: Self.storeKey),
              let decoded = try? JSONDecoder().decode([String: TimeInterval].self, from: data)
        else { return }
        dates = decoded
    }

    package func date(for title: String) -> Date? {
        guard let stamp = dates[MobileHotKey.normalize(title)], stamp > 0 else { return nil }
        return Date(timeIntervalSince1970: stamp)
    }

    /// 用户切到「按上映」后调用：并行补这一批里还没有记录的条目。
    package func enrich(_ items: [CatalogItem]) async {
        guard MobileTMDB.isConfigured else { return }
        var seen = Set<String>()
        let pending = items.compactMap { item -> CatalogItem? in
            let key = MobileHotKey.normalize(item.title)
            guard !key.isEmpty, dates[key] == nil, seen.insert(key).inserted else { return nil }
            return item
        }.prefix(Self.batchLimit)
        guard !pending.isEmpty else { return }

        let list = Array(pending)
        for start in stride(from: 0, to: list.count, by: 4) {
            let chunk = Array(list[start..<min(start + 4, list.count)])
            await withTaskGroup(of: (String, Date?).self) { group in
                for item in chunk {
                    group.addTask {
                        (MobileHotKey.normalize(item.title),
                         await MobileTMDB.releaseDate(title: item.title, isTV: nil))
                    }
                }
                for await (key, date) in group {
                    // 没命中也记一笔 0，下次不再重复问。
                    dates[key] = date?.timeIntervalSince1970 ?? 0
                }
            }
        }
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(dates) else { return }
        UserDefaults.standard.set(data, forKey: Self.storeKey)
    }
}
#endif

