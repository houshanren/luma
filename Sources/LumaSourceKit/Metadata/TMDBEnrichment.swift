import Foundation

/// 移动端详情页要的那一小撮 TMDB 字段：评分 / 简介 / 分集 / 演员 / 作品 / 周榜。
///
/// 和 mac 的 `CinemaDetails` 系列不是一套：那套是给主机刮削入库用的宽结构（分级、合集、
/// 制片公司……）。两套都建在同一个 `TMDBAPI` 上——请求、鉴权、标题归一化只有一份，
/// 这里只定义「哪些字段、叫什么名」，谁用谁自己挑。

package struct TMDBEpisode: Hashable, Sendable {
    package var number: Int
    package var name: String?
    package var overview: String?
    package var stillURL: String?
    package var runtime: Int?

    package init(number: Int,
                 name: String? = nil,
                 overview: String? = nil,
                 stillURL: String? = nil,
                 runtime: Int? = nil) {
        self.number = number
        self.name = name
        self.overview = overview
        self.stillURL = stillURL
        self.runtime = runtime
    }
}

/// 演员：头像是 TMDB 的 profile，点进去看资料与全部作品。
package struct TMDBPerson: Hashable, Sendable {
    package var id: Int
    package var name: String
    package var profileURL: String?
    /// 身份：演员 / 导演 / 编剧……用在人物页的一行小字里。
    package var knownFor: String?
    package var biography: String?
    package var birthday: String?
    package var placeOfBirth: String?

    package init(id: Int,
                 name: String,
                 profileURL: String? = nil,
                 knownFor: String? = nil,
                 biography: String? = nil,
                 birthday: String? = nil,
                 placeOfBirth: String? = nil) {
        self.id = id
        self.name = name
        self.profileURL = profileURL
        self.knownFor = knownFor
        self.biography = biography
        self.birthday = birthday
        self.placeOfBirth = placeOfBirth
    }
}

/// 演员作品：影视统一一张海报 + 年份 + 角色。
package struct TMDBPersonCredit: Identifiable, Hashable, Sendable {
    package var id: String
    package var title: String
    package var year: Int?
    package var posterURL: String?
    package var character: String?
    package var isTV: Bool

    package init(id: String,
                 title: String,
                 year: Int? = nil,
                 posterURL: String? = nil,
                 character: String? = nil,
                 isTV: Bool) {
        self.id = id
        self.title = title
        self.year = year
        self.posterURL = posterURL
        self.character = character
        self.isTV = isTV
    }
}

/// 一部片子的补全结果：详情页拿到它就不再显示站点自带的那点信息。
package struct TMDBMeta: Sendable {
    package var rating: Double?
    package var voteCount: Int?
    package var overview: String?
    package var genres: [String]
    package var year: Int?
    package var episodes: [Int: TMDBEpisode]

    package init(rating: Double? = nil,
                 voteCount: Int? = nil,
                 overview: String? = nil,
                 genres: [String] = [],
                 year: Int? = nil,
                 episodes: [Int: TMDBEpisode] = [:]) {
        self.rating = rating
        self.voteCount = voteCount
        self.overview = overview
        self.genres = genres
        self.year = year
        self.episodes = episodes
    }
}

/// 一次补全的三种结果：命中、确实没有、这次没连上。
/// 调用方据此决定要不要把「没有」写进缓存——超时 / 断网不能当成「TMDB 没有这部片」。
package enum TMDBMetaResult: Sendable {
    case meta(TMDBMeta)
    case notFound
    case failed
}

package enum TMDBTrendKind: String, Sendable {
    case movie
    case tv
}

/// 一条热播榜条目：电影与剧集共用。
package struct TMDBTrendItem: Sendable {
    package var title: String
    package var isTV: Bool
    package var year: Int?
    package var rating: Double?
    package var popularity: Double
    package var posterURL: String?

    package init(title: String,
                 isTV: Bool,
                 year: Int? = nil,
                 rating: Double? = nil,
                 popularity: Double = 0,
                 posterURL: String? = nil) {
        self.title = title
        self.isTV = isTV
        self.year = year
        self.rating = rating
        self.popularity = popularity
        self.posterURL = posterURL
    }
}

/// TMDB 的窄接口集合：只实现详情页真正用到的几条路径。
/// 没配 Key 时所有方法返回 nil / 空数组，页面退回站点自带数据。
package struct TMDBEnricher {
    package var api: TMDBAPI

    package init(apiKey: String, timeout: TimeInterval = 8) {
        api = TMDBAPI(apiKey: apiKey, timeout: timeout)
    }

    package var isConfigured: Bool { api.isConfigured }

    // MARK: - 详情

    /// 一次把详情页要的东西配齐：没匹配到就返回 `notFound`，网络失败返回 `failed`。
    package func meta(title: String,
                      year: Int?,
                      isTV: Bool,
                      episodeCount: Int) async -> TMDBMetaResult {
        guard isConfigured else { return .notFound }
        let query = TMDBAPI.cleanedTitle(title)
        guard !query.isEmpty else { return .notFound }

        let resolved = await resolveHit(query: query, isTV: isTV, year: year)
        if resolved.failed { return .failed }
        guard let match = resolved.hit,
              let id = (match["id"] as? NSNumber)?.intValue else { return .notFound }

        // 电影不需要分季：搜索结果里已经有评分 / 人数 / 简介 / 上映日期，
        // 少打一次详情请求，详情页能快一截。
        if !isTV {
            var meta = TMDBMeta(
                rating: (match["vote_average"] as? NSNumber)?.doubleValue,
                voteCount: (match["vote_count"] as? NSNumber)?.intValue,
                overview: Self.nonEmpty(match["overview"] as? String),
                year: TMDBAPI.year(from: match["release_date"] as? String)
            )
            if meta.rating == 0 { meta.rating = nil }
            if meta.voteCount == 0 { meta.voteCount = nil }
            return .meta(meta)
        }

        guard let object = await details(id: id, isTV: true) else { return .failed }

        var meta = TMDBMeta(
            rating: (object["vote_average"] as? NSNumber)?.doubleValue,
            voteCount: (object["vote_count"] as? NSNumber)?.intValue,
            overview: Self.nonEmpty(object["overview"] as? String),
            genres: (object["genres"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? [],
            year: TMDBAPI.year(from: object["first_air_date"] as? String)
        )
        if meta.rating == 0 { meta.rating = nil }
        if meta.voteCount == 0 { meta.voteCount = nil }

        if episodeCount > 0 {
            let season = Self.seasonNumber(in: object, episodeCount: episodeCount)
            if let season, let episodes = await seasonEpisodes(id: id, season: season) {
                meta.episodes = episodes
            }
        }
        return .meta(meta)
    }

    /// 单部作品的上映 / 首播日期：列表按「上映日期」排序时按需补。
    package func releaseDate(title: String, isTV: Bool?) async -> Date? {
        guard isConfigured else { return nil }
        let query = TMDBAPI.cleanedTitle(title)
        guard !query.isEmpty else { return nil }
        for tv in isTV.map({ [$0] }) ?? [false, true] {
            guard let match = await searchHit(query: query, year: nil, isTV: tv),
                  let id = match["id"] as? Int,
                  let object = await details(id: id, isTV: tv) else { continue }
            if let date = Self.parseDate(object[tv ? "first_air_date" : "release_date"] as? String) {
                return date
            }
        }
        return nil
    }

    /// 给首页轮播找一张横向剧照：站点封面几乎都是 2:3 竖版，
    /// 有 TMDB 匹配就能拿到 16:9 的 backdrop，轮播卡才是电影感的大图而不是糊底。
    package func backdrop(title: String) async -> String? {
        guard isConfigured else { return nil }
        let query = TMDBAPI.cleanedTitle(title)
        guard !query.isEmpty else { return nil }
        // 电影 / 剧集都试一次：只按电影找会漏掉剧集的横图。
        for isTV in [false, true] {
            guard let hit = await resolveHit(query: query, isTV: isTV, year: nil).hit,
                  let url = api.imageURL(path: hit["backdrop_path"] as? String, size: "w780")
            else { continue }
            return url
        }
        return nil
    }

    /// 一部片的全部横向背景图：详情页头图轮播用。
    /// 站点通常只给竖版封面，横图只能从这里补；`/images` 一次能给好几张，
    /// 按「中文优先 + 清晰度」排，铺进轮播才是电影感，而不是一张糊掉的封面。
    package func backdrops(title: String,
                           isTV: Bool,
                           year: Int?,
                           limit: Int = 6) async -> [String] {
        guard isConfigured else { return [] }
        let query = TMDBAPI.cleanedTitle(title)
        guard !query.isEmpty else { return [] }
        // 和 `meta` 共用同一次搜索：同一部片不会为了评分和横图各搜一次。
        guard let hit = await resolveHit(query: query, isTV: isTV, year: year).hit,
              let id = (hit["id"] as? NSNumber)?.intValue else { return [] }

        // 搜索命中的那张先占一位：`/images` 慢或为空时也不至于没有横图。
        let hitURL = api.imageURL(path: hit["backdrop_path"] as? String, size: "w780")
        let type = isTV ? "tv" : "movie"
        guard let images = await api.object(path: "/\(type)/\(id)/images",
                                            items: [URLQueryItem(name: "include_image_language",
                                                                 value: "zh,en,null")]),
              let list = images["backdrops"] as? [[String: Any]] else {
            return hitURL.map { [$0] } ?? []
        }

        var ranked: [(Double, String)] = []
        for item in list {
            guard let path = item["file_path"] as? String, !path.isEmpty else { continue }
            let width = (item["width"] as? NSNumber)?.doubleValue ?? 0
            let height = (item["height"] as? NSNumber)?.doubleValue ?? 0
            // 只要够横的：竖图铺满头图会被裁掉大半。
            guard height > 0, width / height >= 1.5,
                  let url = api.imageURL(path: path, size: "w780") else { continue }
            var score = (item["vote_average"] as? NSNumber)?.doubleValue ?? 0
            switch (item["iso_639_1"] as? String) ?? "" {
            case "zh": score += 6
            case "en": score += 2
            default: break
            }
            ranked.append((score, url))
        }
        ranked.sort { $0.0 > $1.0 }

        var seen = Set<String>()
        let merged = ((hitURL.map { [$0] } ?? []) + ranked.map(\.1))
            .filter { seen.insert($0).inserted }
        return Array(merged.prefix(limit))
    }

    // MARK: - 人物

    /// 按姓名找演员：先精确同名，再退到最热的一位。
    package func person(named name: String) async -> TMDBPerson? {
        guard isConfigured else { return nil }
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return nil }
        guard let object = await api.object(path: "/search/person", items: [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "language", value: api.language),
            URLQueryItem(name: "include_adult", value: "false")
        ]), let results = object["results"] as? [[String: Any]], !results.isEmpty else { return nil }

        let target = TMDBAPI.normalizedTitle(query)
        let hit = results.first { item in
            guard let display = item["name"] as? String else { return false }
            return TMDBAPI.normalizedTitle(display) == target
        } ?? results.first
        guard let hit, let id = (hit["id"] as? NSNumber)?.intValue else { return nil }

        // 搜索结果里没有简介 / 生日 / 出生地，再补一次人物详情：人物页一屏就能铺满。
        let detail = await api.object(path: "/person/\(id)", items: [
            URLQueryItem(name: "language", value: api.language)
        ])
        return Self.person(from: hit, detail: detail, fallbackName: query, api: api)
    }

    /// 全部作品：电影 + 剧集，按年份从新到旧，海报缺失的排在后面。
    package func credits(personID: Int) async -> [TMDBPersonCredit] {
        guard isConfigured else { return [] }
        guard let object = await api.object(path: "/person/\(personID)/combined_credits", items: [
            URLQueryItem(name: "language", value: api.language)
        ]), let cast = object["cast"] as? [[String: Any]] else { return [] }
        return Self.creditList(from: cast, api: api)
    }

    // MARK: - 热播榜

    /// TMDB 周榜：`/trending/movie/week`、`/trending/tv/week`。
    /// 一次请求 20 条，调用方自己缓存；没配 Key 时返回空，不打扰页面。
    package func trending(kind: TMDBTrendKind, window: String = "week") async -> [TMDBTrendItem] {
        guard isConfigured else { return [] }
        guard let object = await api.object(path: "/trending/\(kind.rawValue)/\(window)", items: [
            URLQueryItem(name: "language", value: api.language)
        ]), let results = object["results"] as? [[String: Any]] else { return [] }
        return Self.trendItems(from: results, kind: kind, api: api)
    }

    /// 高分榜：`/discover` 按评分降序，投票数设下限，避免 9.9 分的冷门片霸榜。
    package func topRated(kind: TMDBTrendKind, minVotes: Int = 500) async -> [TMDBTrendItem] {
        guard isConfigured else { return [] }
        guard let object = await api.object(path: "/discover/\(kind.rawValue)", items: [
            URLQueryItem(name: "language", value: api.language),
            URLQueryItem(name: "sort_by", value: "vote_average.desc"),
            URLQueryItem(name: "vote_count.gte", value: String(minVotes)),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "page", value: "1")
        ]), let results = object["results"] as? [[String: Any]] else { return [] }
        return Self.trendItems(from: results, kind: kind, api: api)
    }

    // MARK: - 请求

    private enum LookupOutcome {
        case hit([String: Any])
        case empty
        case failed
    }

    /// 搜索命中的那一条：同一部片只搜一次。`meta` 要评分、`backdrops` 要横图，
/// 两边都从这份缓存拿，少一次请求也保证选中的是同一个条目。
    private func resolveHit(query: String,
                            isTV: Bool,
                            year: Int?) async -> (hit: [String: Any]?, failed: Bool) {
        let key = "\(isTV ? "tv" : "mv")|\(year ?? 0)|\(TMDBAPI.normalizedTitle(query))"
        if let cached = Self.HitCache.lookup(key) {
            return (cached, false)
        }
        var outcome = await searchOutcome(query: query, year: year, isTV: isTV)
        // 站点年份常和 TMDB 首映年差一年（刚上线的新片尤其明显）：
        // 带年份 0 条时放开年份再搜一次，别因为一个年份把整部片判成没有。
        if case .failed = outcome, year != nil {
            outcome = await searchOutcome(query: query, year: nil, isTV: isTV)
        }
        switch outcome {
        case .hit(let hit):
            Self.HitCache.store(hit, key: key)
            return (hit, false)
        case .empty:
            Self.HitCache.store(nil, key: key)
            return (nil, false)
        case .failed:
            // 超时 / 断网不能写成「查过没有」：否则这一部片整个会话都再也补不上了。
            return (nil, true)
        }
    }

    /// 搜索命中缓存：键是类型 + 年份 + 归一化片名，10 分钟过期。
    ///
    /// 详情页的「评分」与「横图」是两条并发任务，会同时查同一部片：
    /// 这里必须带锁，裸 `static var` 字典并发写会直接段错误（EXC_BAD_ACCESS）。
    private enum HitCache {
        static let ttl: TimeInterval = 600
        private static let lock = NSLock()
        private static var entries: [String: (at: Date, hit: [String: Any]?)] = [:]

        /// 外层 nil = 没缓存；内层 nil = 查过但没有命中。
        static func lookup(_ key: String) -> [String: Any]?? {
            lock.lock()
            defer { lock.unlock() }
            guard let entry = entries[key],
                  Date().timeIntervalSince(entry.at) < ttl else { return nil }
            return .some(entry.hit)
        }

        static func store(_ hit: [String: Any]?, key: String) {
            lock.lock()
            defer { lock.unlock() }
            entries[key] = (Date(), hit)
        }
    }

    private func searchOutcome(query: String, year: Int?, isTV: Bool) async -> LookupOutcome {
        var items = [URLQueryItem(name: "query", value: query),
                     URLQueryItem(name: "language", value: api.language),
                     URLQueryItem(name: "include_adult", value: "false")]
        if let year {
            items.append(URLQueryItem(name: isTV ? "first_air_date_year" : "year", value: String(year)))
        }
        do {
            let object = try await api.request(path: isTV ? "/search/tv" : "/search/movie",
                                               items: items)
            guard let results = object["results"] as? [[String: Any]] else { return .failed }
            // 打分规则（精确同名 > 包含 > 年份接近，同分取更热）在 `TMDBAPI.bestMatch`。
            guard let match = TMDBAPI.bestMatch(in: results, query: query, isTV: isTV, year: year)
            else { return .empty }
            return .hit(match)
        } catch {
            #if DEBUG
            NSLog("[LumaTMDB] /search 请求失败：%@", String(describing: error))
            #endif
            return .failed
        }
    }

    /// 只要结果、不关心失败类型的调用方（上映日期 / 横图）。
    private func searchHit(query: String, year: Int?, isTV: Bool) async -> [String: Any]? {
        if case .hit(let hit) = await searchOutcome(query: query, year: year, isTV: isTV) {
            return hit
        }
        return nil
    }

    private func details(id: Int, isTV: Bool) async -> [String: Any]? {
        try? await api.request(path: isTV ? "/tv/\(id)" : "/movie/\(id)",
                               items: [URLQueryItem(name: "language", value: api.language)])
    }

    private func seasonEpisodes(id: Int, season: Int) async -> [Int: TMDBEpisode]? {
        guard let object = await api.object(path: "/tv/\(id)/season/\(season)",
                                            items: [URLQueryItem(name: "language", value: api.language)]),
              let list = object["episodes"] as? [[String: Any]] else { return nil }
        let result = Self.episodes(from: list, api: api)
        return result.isEmpty ? nil : result
    }

    // MARK: - 纯映射
    //
    // 请求之外的部分都是纯函数：给一份 JSON 对象就能断言字段摆得对不对。

    /// 多季剧集：优先挑集数和站点一致的那一季；否则挑「装得下这些集」里最接近的一季
    /// （站点常常比 TMDB 少几集，还在更新）；再不行从第一季开始。
    package static func seasonNumber(in object: [String: Any], episodeCount: Int) -> Int? {
        guard let seasons = object["seasons"] as? [[String: Any]] else { return 1 }
        let regular = seasons.compactMap { item -> (number: Int, count: Int)? in
            guard let number = (item["season_number"] as? NSNumber)?.intValue, number > 0 else { return nil }
            return (number, (item["episode_count"] as? NSNumber)?.intValue ?? 0)
        }
        guard !regular.isEmpty else { return 1 }
        if let exact = regular.first(where: { $0.count == episodeCount }) { return exact.number }
        if let fits = regular.filter({ $0.count > episodeCount }).min(by: { $0.count < $1.count }) {
            return fits.number
        }
        return regular.min { $0.number < $1.number }?.number ?? 1
    }

    /// season 接口的 `episodes` 数组 → 按集号索引的单集表。
    package static func episodes(from items: [[String: Any]], api: TMDBAPI) -> [Int: TMDBEpisode] {
        var result: [Int: TMDBEpisode] = [:]
        for item in items {
            guard let number = (item["episode_number"] as? NSNumber)?.intValue else { continue }
            result[number] = TMDBEpisode(
                number: number,
                name: nonEmpty(item["name"] as? String),
                overview: nonEmpty(item["overview"] as? String),
                stillURL: api.imageURL(path: item["still_path"] as? String, size: "w300"),
                runtime: (item["runtime"] as? NSNumber)?.intValue
            )
        }
        return result
    }

    /// 搜索命中的一条 + 可选的人物详情 → 人物页要的资料。
    package static func person(from hit: [String: Any],
                               detail: [String: Any]?,
                               fallbackName: String,
                               api: TMDBAPI) -> TMDBPerson? {
        guard let id = (hit["id"] as? NSNumber)?.intValue else { return nil }
        var person = TMDBPerson(
            id: id,
            name: (hit["name"] as? String) ?? fallbackName,
            profileURL: api.imageURL(path: hit["profile_path"] as? String, size: "w300"),
            knownFor: departmentLabel(hit["known_for_department"] as? String)
        )
        if let detail {
            person.biography = nonEmpty(detail["biography"] as? String)
            person.birthday = nonEmpty(detail["birthday"] as? String)
            person.placeOfBirth = nonEmpty(detail["place_of_birth"] as? String)
            if let department = detail["known_for_department"] as? String {
                person.knownFor = departmentLabel(department)
            }
        }
        return person
    }

    /// `combined_credits.cast` → 去重、按年份从新到旧的作片列表。
    package static func creditList(from cast: [[String: Any]], api: TMDBAPI) -> [TMDBPersonCredit] {
        var seen = Set<String>()
        var list: [TMDBPersonCredit] = []
        for item in cast {
            let isTV = (item["media_type"] as? String) == "tv"
            guard let title = (item["name"] as? String) ?? (item["title"] as? String),
                  !title.isEmpty,
                  let rawID = (item["id"] as? NSNumber)?.intValue else { continue }
            let key = "\(isTV ? "tv" : "movie")-\(rawID)"
            guard seen.insert(key).inserted else { continue }
            let date = (item["first_air_date"] as? String) ?? (item["release_date"] as? String)
            list.append(TMDBPersonCredit(
                id: key,
                title: title,
                year: TMDBAPI.year(from: date),
                posterURL: api.imageURL(path: item["poster_path"] as? String, size: "w342"),
                character: (item["character"] as? String)?.trimmingCharacters(in: .whitespaces),
                isTV: isTV
            ))
        }
        return list.sorted { left, right in
            if (left.posterURL == nil) != (right.posterURL == nil) { return left.posterURL != nil }
            return (left.year ?? 0) > (right.year ?? 0)
        }
    }

    /// 榜单 `results` → 条目：电影用 `title`，剧集用 `name`。
    package static func trendItems(from results: [[String: Any]],
                                   kind: TMDBTrendKind,
                                   api: TMDBAPI) -> [TMDBTrendItem] {
        results.compactMap { item -> TMDBTrendItem? in
            let title = (item["title"] as? String) ?? (item["name"] as? String)
            guard let title, !title.isEmpty else { return nil }
            let date = (item["release_date"] as? String) ?? (item["first_air_date"] as? String)
            let score = (item["vote_average"] as? NSNumber)?.doubleValue ?? 0
            return TMDBTrendItem(
                title: title,
                isTV: kind == .tv,
                year: TMDBAPI.year(from: date),
                rating: score > 0 ? score : nil,
                popularity: (item["popularity"] as? NSNumber)?.doubleValue ?? 0,
                posterURL: api.imageURL(path: item["poster_path"] as? String, size: "w300")
            )
        }
    }

    /// TMDB 的部门英文名 → 中文身份；没见过的原样返回。
    package static func departmentLabel(_ raw: String?) -> String? {
        switch raw {
        case "Acting": return "演员"
        case "Directing": return "导演"
        case "Writing": return "编剧"
        case "Production": return "制片"
        case "Sound": return "配音"
        case "Camera": return "摄影"
        case "Art": return "美术"
        case "Editing": return "剪辑"
        case .some(let other): return other.isEmpty ? nil : other
        case nil: return nil
        }
    }

    package static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    package static func parseDate(_ raw: String?) -> Date? {
        guard let raw, raw.count >= 10 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: String(raw.prefix(10)))
    }
}