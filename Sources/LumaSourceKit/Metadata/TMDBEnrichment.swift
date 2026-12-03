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

    /// 一次把详情页要的东西配齐：没匹配到就返回 nil，不打断页面。
    package func meta(title: String,
                      year: Int?,
                      isTV: Bool,
                      episodeCount: Int) async -> TMDBMeta? {
        guard isConfigured else { return nil }
        let query = TMDBAPI.cleanedTitle(title)
        guard !query.isEmpty else { return nil }

        guard let match = await search(query: query, year: year, isTV: isTV),
              let id = match["id"] as? Int else { return nil }
        guard let object = await details(id: id, isTV: isTV) else { return nil }

        var meta = TMDBMeta(
            rating: (object["vote_average"] as? NSNumber)?.doubleValue,
            voteCount: (object["vote_count"] as? NSNumber)?.intValue,
            overview: Self.nonEmpty(object["overview"] as? String),
            genres: (object["genres"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? [],
            year: TMDBAPI.year(from: object[isTV ? "first_air_date" : "release_date"] as? String)
        )
        if meta.rating == 0 { meta.rating = nil }
        if meta.voteCount == 0 { meta.voteCount = nil }

        if isTV, episodeCount > 0 {
            let season = Self.seasonNumber(in: object, episodeCount: episodeCount)
            if let season, let episodes = await seasonEpisodes(id: id, season: season) {
                meta.episodes = episodes
            }
        }
        return meta
    }

    /// 单部作品的上映 / 首播日期：列表按「上映日期」排序时按需补。
    package func releaseDate(title: String, isTV: Bool?) async -> Date? {
        guard isConfigured else { return nil }
        let query = TMDBAPI.cleanedTitle(title)
        guard !query.isEmpty else { return nil }
        for tv in isTV.map({ [$0] }) ?? [false, true] {
            guard let match = await search(query: query, year: nil, isTV: tv),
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
        guard let object = await api.object(path: "/search/multi", items: [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "language", value: api.language),
            URLQueryItem(name: "include_adult", value: "false")
        ]), let results = object["results"] as? [[String: Any]] else { return nil }

        // multi 搜索里混着人物条目，先只留影视，再要求带 backdrop。
        let media = results.filter { item in
            guard let type = item["media_type"] as? String else { return false }
            return type == "movie" || type == "tv"
        }
        guard let hit = TMDBAPI.bestMatch(in: media, query: query, isTV: false, year: nil,
                                          requirePath: "backdrop_path") else { return nil }
        return api.imageURL(path: hit["backdrop_path"] as? String, size: "w780")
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

    // MARK: - 请求

    private func search(query: String, year: Int?, isTV: Bool) async -> [String: Any]? {
        var items = [URLQueryItem(name: "query", value: query),
                     URLQueryItem(name: "language", value: api.language),
                     URLQueryItem(name: "include_adult", value: "false")]
        if let year {
            items.append(URLQueryItem(name: isTV ? "first_air_date_year" : "year", value: String(year)))
        }
        guard let object = await api.object(path: isTV ? "/search/tv" : "/search/movie", items: items),
              let results = object["results"] as? [[String: Any]],
              !results.isEmpty else { return nil }
        // 打分规则（精确同名 > 包含 > 年份接近，同分取更热）在 `TMDBAPI.bestMatch`。
        return TMDBAPI.bestMatch(in: results, query: query, isTV: isTV, year: year)
    }

    private func details(id: Int, isTV: Bool) async -> [String: Any]? {
        await api.object(path: isTV ? "/tv/\(id)" : "/movie/\(id)",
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

    /// 多季剧集：优先挑集数和站点一致的那一季，否则从第一季开始。
    package static func seasonNumber(in object: [String: Any], episodeCount: Int) -> Int? {
        guard let seasons = object["seasons"] as? [[String: Any]] else { return 1 }
        let regular = seasons.compactMap { item -> (Int, Int)? in
            guard let number = (item["season_number"] as? NSNumber)?.intValue, number > 0 else { return nil }
            return (number, (item["episode_count"] as? NSNumber)?.intValue ?? 0)
        }
        if let hit = regular.first(where: { $0.1 == episodeCount }) { return hit.0 }
        return regular.min { $0.0 < $1.0 }?.0 ?? 1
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