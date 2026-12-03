import Foundation
import LumaContentCore

/// 聚合影院「每个存储」一行的计数：书架汇总行与控制台统计共用。
struct CinemaMountBucket: Identifiable {
    let id: UUID
    let name: String
    let matched: Int
    let movies: Int
    let series: Int
    let unmatched: Int
}

/// 聚合影院：把各网盘的刮削索引合并成一份只读视图。
/// 各网盘的索引与持久化方式完全不变，聚合只是 Store 层的一次合并 + 缓存。
extension LibraryStore {
    /// 读取某个作用域的条目索引：聚合作用域在这里合并，其余直接取各自索引。
    /// 读路径统一走它，写路径仍按条目真实所属网盘落盘。
    func cinemaEntryIndex(for scope: CinemaScope) -> [UUID: CinemaEntry] {
        guard scope.isAggregate else { return cinemaIndexes[scope] ?? [:] }
        let signature = cinemaAggregateIndexSignature
        if let cached = cinemaAggregateIndexCache, cached.signature == signature {
            return cached.index
        }
        var merged: [UUID: CinemaEntry] = [:]
        for mount in cloudMounts {
            // 逐盘取：顺带套用各盘自己的「已忽略」清单。
            for (id, entry) in cinemaEntries(for: .mount(mount.id)) {
                merged[id] = entry
            }
        }
        cinemaAggregateIndexCache = (merged, signature)
        return merged
    }

    /// 聚合索引的失效签名：任一盘刮削写回都会让 cinemaDataRevision 自增。
    var cinemaAggregateIndexSignature: String {
        let mounts = cloudMounts.map(\.id.uuidString).joined(separator: ",")
        return "\(cinemaDataRevision)|\(mounts)"
    }

    /// 条目真实所属作用域：聚合视图里的条目始终写回它自己的网盘。
    func cinemaHomeScope(for entry: CinemaEntry) -> CinemaScope {
        entry.file.cloudMountID.map { .mount($0) } ?? .local
    }

    /// 每个网盘的识别计数（供聚合书架的「每个存储」汇总行使用）。
    /// 与聚合索引共用同一个失效签名，body 里读的是缓存，不逐盘重算。
    func cinemaMountBuckets() -> [CinemaMountBucket] {
        let signature = cinemaAggregateIndexSignature
        if let cached = cinemaMountBucketCache, cached.signature == signature {
            return cached.buckets
        }
        var result: [CinemaMountBucket] = []
        for mount in cloudMounts {
            let entries = Array(cinemaEntries(for: .mount(mount.id)).values)
            let matched = entries.filter { $0.matched }
            result.append(CinemaMountBucket(
                id: mount.id,
                name: mount.name,
                matched: matched.count,
                movies: matched.filter { $0.kind == .movie }.count,
                series: Set(matched.filter { $0.kind == .tv }.map { seriesKey($0) }).count,
                unmatched: entries.count - matched.count
            ))
        }
        cinemaMountBucketCache = (result, signature)
        return result
    }

    // MARK: - 内容维度计数

    /// 聚合影院的内容维度计数：侧边栏二级（形态 / 观看 / 年代 / 类型 / 评分 / 片长 / 画质 / 规格 / 地区）取这里。
    ///
    /// 只统计内容本身，不按网盘分组；剧集按「一部剧」计一次，不按集数累加。
    /// 与聚合索引共用同一个失效签名，侧边栏滚动时读缓存，不逐帧重算。
    func cinemaFacetCounts() -> CinemaFacetCounts {
        let signature = cinemaAggregateIndexSignature
        if let cached = cinemaFacetCache, cached.signature == signature {
            return cached.counts
        }
        var counts = CinemaFacetCounts()
        var movies: [CinemaEntry] = []
        var seriesGroups: [String: [CinemaEntry]] = [:]
        for entry in cinemaEntryIndex(for: .allMounts).values {
            guard entry.matched else {
                counts.unmatched += 1
                continue
            }
            switch entry.kind {
            case .movie:
                movies.append(entry)
            case .tv:
                seriesGroups[seriesKey(entry), default: []].append(entry)
            }
        }
        counts.movies = movies.count
        counts.series = seriesGroups.count

        var yearCounts: [Int: Int] = [:]
        var genreCounts: [String: Int] = [:]
        var countryCounts: [String: Int] = [:]
        func accumulate(_ entry: CinemaEntry, watch: CinemaWatchFilter) {
            counts.watch[watch, default: 0] += 1
            if let year = entry.year { yearCounts[year, default: 0] += 1 }
            for genre in entry.genres ?? [] { genreCounts[genre, default: 0] += 1 }
            for country in entry.countries ?? [] { countryCounts[country, default: 0] += 1 }
            for bucket in CinemaRatingFilter.allCases where bucket.matches(entry.rating) {
                counts.ratings[bucket, default: 0] += 1
            }
            for bucket in CinemaRuntimeFilter.allCases where bucket.matches(entry.runtime) {
                counts.runtimes[bucket, default: 0] += 1
            }
            for bucket in CinemaResolutionFilter.allCases where bucket.matches(entry.file) {
                counts.resolutions[bucket, default: 0] += 1
            }
            for bucket in CinemaSpecFilter.allCases where bucket.matches(entry.file) {
                counts.specs[bucket, default: 0] += 1
            }
        }
        for entry in movies {
            accumulate(entry, watch: cinemaWatchState(for: entry))
        }
        for episodes in seriesGroups.values {
            guard let representative = episodes.min(by: {
                ($0.season ?? 0, $0.episode ?? 0) < ($1.season ?? 0, $1.episode ?? 0)
            }) else { continue }
            let states = episodes.map { cinemaWatchState(for: $0) }
            let watch: CinemaWatchFilter
            if states.allSatisfy({ $0 == .finished }) {
                watch = .finished
            } else if states.contains(where: { $0 != .unwatched }) {
                watch = .inProgress
            } else {
                watch = .unwatched
            }
            accumulate(representative, watch: watch)
        }
        counts.years = yearCounts.sorted { $0.key > $1.key }
            .map { CinemaFacetBucket(name: String($0.key), count: $0.value) }
        counts.genres = genreCounts.sorted { $0.value > $1.value }
            .map { CinemaFacetBucket(name: $0.key, count: $0.value) }
        counts.countries = countryCounts.sorted { $0.value > $1.value }
            .map { CinemaFacetBucket(name: $0.key, count: $0.value) }
        cinemaFacetCache = (counts, signature)
        return counts
    }
}

/// 聚合影院的一个维度取值（年代 / 类型 / 地区）与它的数量。
struct CinemaFacetBucket: Identifiable, Hashable {
    let name: String
    let count: Int

    var id: String { name }
}

/// 聚合影院的二级分类计数：与来源无关，只看内容本身。
struct CinemaFacetCounts {
    var movies = 0
    var series = 0
    var unmatched = 0
    var watch: [CinemaWatchFilter: Int] = [:]
    var years: [CinemaFacetBucket] = []
    var genres: [CinemaFacetBucket] = []
    var countries: [CinemaFacetBucket] = []
    var ratings: [CinemaRatingFilter: Int] = [:]
    var runtimes: [CinemaRuntimeFilter: Int] = [:]
    var resolutions: [CinemaResolutionFilter: Int] = [:]
    var specs: [CinemaSpecFilter: Int] = [:]

    var total: Int { movies + series }
}