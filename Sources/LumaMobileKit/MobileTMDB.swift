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

    /// 超时压到 8 秒：国内直连 TMDB 经常很慢，详情页不能为它等 20 秒。
    private static var enricher: TMDBEnricher { TMDBEnricher(apiKey: key, timeout: 8) }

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
        guard isConfigured else { return nil }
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
        await MetaCache.store(meta.map(MetaCache.Entry.hit) ?? .miss, key: cacheKey)
        return meta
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

    package static func releaseDate(title: String, isTV: Bool?) async -> Date? {
        await enricher.releaseDate(title: title, isTV: isTV)
    }

    package static func backdrop(title: String) async -> String? {
        await enricher.backdrop(title: title)
    }
}
#endif