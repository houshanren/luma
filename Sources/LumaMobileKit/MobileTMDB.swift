#if os(iOS)
import Foundation
import LumaSourceKit

/// 手机端的 TMDB 补全：只负责「用哪把 Key、结果缓存多久」。
///
/// 请求、字段映射与 DTO 都在 `LumaSourceKit/TMDBEnrichment`——那是两端共用的定义，
/// 这里不再留第二份。名字保持 `MobileTMDB.Xxx` 只是为了让界面层不用改调用点。
package enum MobileTMDB {
    package typealias Episode = TMDBEpisode
    package typealias Person = TMDBPerson
    package typealias Credit = TMDBPersonCredit
    package typealias Meta = TMDBMeta
    package typealias TrendKind = TMDBTrendKind
    package typealias TrendItem = TMDBTrendItem

    package static var isConfigured: Bool { enricher.isConfigured }

    private static var key: String {
        MobileScrapeConfig.tmdbKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 超时放宽到 12 秒：国内连 TMDB 常常 8 秒还不够，一次没连上就判「没有」太伤。
    private static var enricher: TMDBEnricher { TMDBEnricher(apiKey: key, timeout: 12) }

    /// 同一部片只查一次 TMDB：详情页反复进出不该重复请求。
    /// 失败也记一笔（`miss`），避免每次进来都重新等超时。
    @MainActor
    private enum MetaCache {
        enum Entry {
            case hit(Meta)
            case miss
        }

        private static var entries: [String: Entry] = [:]

        static func entry(_ key: String) -> Entry? { entries[key] }

        static func store(_ entry: Entry, key: String) {
            // 只做进程内去重，不加容量上限：条目数就是用户点开过的片子数。
            entries[key] = entry
        }
    }

    package static func enrich(title: String,
                               year: Int?,
                               isTV: Bool,
                               episodeCount: Int) async -> Meta? {
        guard isConfigured else {
            #if DEBUG
            NSLog("[LumaTMDB] 未配置 Key：%@", title)
            #endif
            return nil
        }
        let query = TMDBAPI.cleanedTitle(title)
        guard !query.isEmpty else { return nil }

        let cacheKey = "\(isTV ? "tv" : "movie")|\(year ?? 0)|\(TMDBAPI.normalizedTitle(query))"
        switch await MetaCache.entry(cacheKey) {
        case .hit(let cached):
            return cached
        case .miss:
            return nil
        case nil:
            break
        }

        let meta = await enricher.meta(title: query, year: year, isTV: isTV, episodeCount: episodeCount)
        switch meta {
        case .meta(let value):
            #if DEBUG
            NSLog("[LumaTMDB] %@ isTV=%d year=%d → hit rating=%@ eps=%d",
                  title, isTV ? 1 : 0, year ?? 0,
                  value.rating.map { String($0) } ?? "nil", value.episodes.count)
            #endif
            await MetaCache.store(.hit(value), key: cacheKey)
            return value
        case .notFound:
            #if DEBUG
            NSLog("[LumaTMDB] %@ isTV=%d year=%d → 没有条目", title, isTV ? 1 : 0, year ?? 0)
            #endif
            await MetaCache.store(.miss, key: cacheKey)
            return nil
        case .failed:
            // 超时 / 断网 / 被取消：这次不写缓存，下次进详情页还能再试一次。
            #if DEBUG
            NSLog("[LumaTMDB] %@ → 这次没连上，不缓存", title)
            #endif
            return nil
        }
    }

    package static func person(named name: String) async -> Person? {
        await enricher.person(named: name)
    }

    package static func credits(personID: Int) async -> [Credit] {
        await enricher.credits(personID: personID)
    }

    package static func trending(kind: TrendKind, window: String = "week") async -> [TrendItem] {
        await enricher.trending(kind: kind, window: window)
    }

    /// 首页轮播用：TMDB 只在 2 秒内回得来才用，慢或不通就当它不存在，
    /// 不能为一张海外榜单把首屏按住。
    package static func trendingFast(kind: TrendKind, window: String = "week") async -> [TrendItem] {
        await TMDBEnricher(apiKey: key, timeout: 2).trending(kind: kind, window: window)
    }

    /// 高分榜：按评分降序、投票数设下限。和热播榜一样有超时兜底。
    package static func topRated(kind: TrendKind, minVotes: Int = 500) async -> [TrendItem] {
        await enricher.topRated(kind: kind, minVotes: minVotes)
    }

    package static func releaseDate(title: String, isTV: Bool?) async -> Date? {
        await enricher.releaseDate(title: title, isTV: isTV)
    }

    package static func backdrop(title: String) async -> String? {
        await enricher.backdrop(title: title)
    }

    /// 详情页头图轮播：一部片的全部横版背景图（站点只给竖版封面时尤其要紧）。
    package static func backdrops(title: String, isTV: Bool, year: Int?) async -> [String] {
        await enricher.backdrops(title: title, isTV: isTV, year: year)
    }
}
#endif