import Foundation
import LumaDomain

/// 内容浏览引擎：影院左侧筛选、右侧频道、后面的榜单共用这一套「命中 → 归一 → 排序」。
///
/// 只有一份实现：
/// - Mac / iOS / iPad 直接链接本文件；
/// - Android / Windows 不重写规则，调用主机 `/v1/catalog/*` 拿同一口径的结果；
/// - 站点差异只体现在「能不能报出分类树」，新增站点不需要改这里。
///
/// 三条口径写死在这里，界面只负责展示：
/// 1. **分类优先**：条件词先命中站点真实分类（二级比一级更精确），分类没结果才退回关键词搜索；
/// 2. **标题归一**：同一部片在不同源里按「标题键 + 年份」合并，保留最新、最全的那条；
/// 3. **可解释排序**：每条结果都带 coverage（几个源有）与 score（命中质量），榜单不再靠黑盒。
package enum CatalogBrowseEngine {

    /// 单个源的检索结果。多源并发后交给 `merge` 统一归一。
    package struct SourceResult {
        package var source: CatalogSource
        package var items: [CatalogItem]
        package var hits: [CatalogFilterHit]
        package var rawCount: Int

        package init(source: CatalogSource,
                     items: [CatalogItem],
                     hits: [CatalogFilterHit],
                     rawCount: Int) {
            self.source = source
            self.items = items
            self.hits = hits
            self.rawCount = rawCount
        }
    }

    // MARK: - 单源检索

    /// 在一个源里执行一次筛选。
    ///
    /// - Parameter categories: 该源已缓存的分类树；空数组时只能走搜索兜底。
    /// - Parameter provider: 站点适配器；调用方负责按 `source.kind` 取。
    package static func browse(source: CatalogSource,
                               provider: CatalogProvider,
                               query: CatalogFilterQuery,
                               taxonomy: CatalogTaxonomy = .default,
                               categories: [CatalogCategory]) async -> SourceResult {
        let terms = query.terms
        guard !terms.isEmpty else {
            return SourceResult(source: source, items: [], hits: [], rawCount: 0)
        }
        // 旧源缺少站点新增字段时先补齐，和点开分类页走的是同一条路。
        let live = CatalogProviders.enrich(source)

        // 1) 站点真实分类优先：每个条件词都可能命中多个分类，按命中质量挑。
        var bestByCategory: [String: (category: CatalogCategory, score: Int, term: String)] = [:]
        for term in terms {
            let expanded = expandedTerms(term, taxonomy: taxonomy)
            for node in flatten(categories) {
                let value = score(category: node.category, terms: expanded, isChild: node.isChild)
                guard value > 0 else { continue }
                if let old = bestByCategory[node.category.id], old.score >= value { continue }
                bestByCategory[node.category.id] = (node.category, value, term)
            }
        }
        let chosen = bestByCategory.values
            .sorted { $0.score > $1.score }
            .prefix(3)

        var hits: [CatalogFilterHit] = []
        var collected: [CatalogItem] = []
        var seen = Set<String>()

        for entry in chosen {
            guard let page = try? await provider.category(source: live,
                                                          category: entry.category,
                                                          sort: .latest,
                                                          page: 1) else { continue }
            hits.append(CatalogFilterHit(term: entry.term,
                                         sourceID: source.id.uuidString,
                                         sourceName: source.name,
                                         categoryTitle: entry.category.title,
                                         kind: "category",
                                         score: entry.score))
            for item in page.items.prefix(query.limit) where seen.insert(item.id).inserted {
                collected.append(item)
            }
        }

        // 2) 分类没命中时退回关键词搜索：用命中最强的条件，而不是把条件拼成一串。
        if collected.isEmpty, let key = terms.first {
            if let page = try? await provider.search(source: live, keyword: key, page: 1) {
                hits.append(CatalogFilterHit(term: key,
                                             sourceID: source.id.uuidString,
                                             sourceName: source.name,
                                             categoryTitle: "",
                                             kind: "search",
                                             score: 45))
                for item in page.items.prefix(query.limit) where seen.insert(item.id).inserted {
                    collected.append(item)
                }
            }
        }

        return SourceResult(source: source, items: collected, hits: hits, rawCount: collected.count)
    }

    // MARK: - 多源归一

    /// 合并结果 + 「归一 id → 原源条目」的配对：界面点开某条时还要用原站点条目去拉详情。
    package struct Merged {
        package var result: CatalogBrowseResult
        package var pairs: [String: (source: CatalogSource, item: CatalogItem)]

        package init(result: CatalogBrowseResult,
                     pairs: [String: (source: CatalogSource, item: CatalogItem)]) {
            self.result = result
            self.pairs = pairs
        }
    }

    /// 把多个源的结果合并成一份：标题归一 + 保留最新 + 按口径排序。
    package static func merge(_ results: [SourceResult],
                              query: CatalogFilterQuery) -> CatalogBrowseResult {
        mergeDetailed(results, query: query).result
    }

    /// 合并并保留配对。榜单 / 界面用这个，纯统计用 `merge`。
    package static func mergeDetailed(_ results: [SourceResult],
                                      query: CatalogFilterQuery) -> Merged {
        var buckets: [String: (item: CatalogItem, source: CatalogSource, coverage: Int, score: Int)] = [:]
        var rawCount = 0

        for result in results {
            let hitScore = result.hits.map(\.score).max() ?? 45
            for item in result.items {
                rawCount += 1
                let key = dedupeKey(item)
                let value = 55 + textBonus(item, query: query) + hitScore / 5
                if var old = buckets[key] {
                    old.coverage += 1
                    old.score = max(old.score, value)
                    if (item.publishedAt ?? .distantPast) > (old.item.publishedAt ?? .distantPast) {
                        old.item = item
                        old.source = result.source
                    }
                    buckets[key] = old
                } else {
                    buckets[key] = (item, result.source, 1, value)
                }
            }
        }

        var pairs: [String: (source: CatalogSource, item: CatalogItem)] = [:]
        let items = buckets.map { key, bucket -> CatalogBrowseItem in
            pairs[key] = (bucket.source, bucket.item)
            return CatalogBrowseItem(id: key,
                                     sourceID: bucket.source.id.uuidString,
                                     sourceName: bucket.source.name,
                                     itemID: bucket.item.id,
                                     title: bucket.item.title,
                                     coverURL: bucket.item.coverURL,
                                     remark: bucket.item.remark,
                                     categoryID: bucket.item.categoryID ?? "",
                                     updatedAtEpoch: Int(bucket.item.publishedAt?.timeIntervalSince1970 ?? 0),
                                     coverage: bucket.coverage,
                                     score: min(100, bucket.score))
        }

        var sorted: [CatalogBrowseItem]
        switch query.sort {
        case .latest:
            sorted = items.sorted { $0.updatedAtEpoch > $1.updatedAtEpoch }
        case .coverage:
            sorted = items.sorted { lhs, rhs in
                (lhs.coverage, lhs.score, lhs.updatedAtEpoch) > (rhs.coverage, rhs.score, rhs.updatedAtEpoch)
            }
        case .relevance:
            sorted = items.sorted { lhs, rhs in
                (lhs.score, lhs.coverage, lhs.updatedAtEpoch) > (rhs.score, rhs.coverage, rhs.updatedAtEpoch)
            }
        }
        if query.limit > 0 { sorted = Array(sorted.prefix(query.limit)) }

        let result = CatalogBrowseResult(query: query,
                                         items: sorted,
                                         hits: results.flatMap(\.hits),
                                         rawCount: rawCount,
                                         sourceCount: results.count,
                                         generatedAtEpoch: Int(Date().timeIntervalSince1970))
        return Merged(result: result, pairs: pairs)
    }

    // MARK: - 榜单

    /// 一张榜单 = 一次「多站覆盖优先」的合并。
    ///
    /// 口径直接写进 `subtitle` 展示给用户：先在多站都出现的靠前，同覆盖数看更新与命中质量。
    /// 不做点击 / 播放行为的隐式加权，避免榜单变成不可解释的黑盒。
    package static func rank(results: [SourceResult],
                             channelID: String,
                             title: String,
                             subtitle: String = "多站覆盖优先，同覆盖数看更新",
                             limit: Int = 20) -> CatalogRankBoard {
        let merged = merge(results,
                           query: CatalogFilterQuery(sort: .coverage, limit: limit))
        return CatalogRankBoard(id: "\(channelID)|coverage",
                                title: title,
                                subtitle: subtitle,
                                channelID: channelID,
                                items: merged.items,
                                generatedAtEpoch: merged.generatedAtEpoch)
    }

    // MARK: - 条件与分类

    /// 条件词展开：别名 + 同义词。
    ///
    /// `港剧` 既要去命中 `中国香港` 的分类，也要保留原词去搜；只做「追加」不做「替换」，
    /// 站点用了哪种写法都能命中。
    package static func expandedTerms(_ raw: String, taxonomy: CatalogTaxonomy) -> [String] {
        let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return [] }
        var out = [term]
        for alias in taxonomy.aliases where alias.from == term || term.contains(alias.from) {
            out.append(alias.to)
        }
        let catalog = taxonomy.regions + taxonomy.genres + taxonomy.badges
        for entry in catalog where entry.title == term || entry.keywords.contains(term) {
            out.append(entry.title)
            out.append(contentsOf: entry.keywords)
        }
        var seen = Set<String>()
        return out.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// 分类命中打分：0 表示不相关。
    ///
    /// 命中词越多分越高：站点若有「韩国悬疑」这种组合分类，会排在只命中「悬疑」的分类前面。
    package static func score(category: CatalogCategory,
                              terms: [String],
                              isChild: Bool) -> Int {
        var best = 0
        var matched = 0
        for term in terms {
            var hit = 0
            if category.title == term { hit = 100 }
            else if category.title.contains(term) || term.contains(category.title) { hit = 86 }
            else if category.id.localizedCaseInsensitiveContains(term) { hit = 74 }
            guard hit > 0 else { continue }
            matched += 1
            best = max(best, hit)
        }
        guard best > 0 else { return 0 }
        let bonus = (matched - 1) * 8 + (isChild ? 6 : 0)
        return min(100, best + bonus)
    }

    // MARK: - 内部

    /// 分类树展开成「节点 + 是否二级」：二级分类比一级更精确，打分时要用。
    private static func flatten(_ categories: [CatalogCategory]) -> [(category: CatalogCategory, isChild: Bool)] {
        var out: [(CatalogCategory, Bool)] = []
        for category in categories {
            out.append((category, false))
            for child in category.children ?? [] {
                out.append((child, true))
            }
        }
        return out
    }

    /// 条目级加分：站点很少在列表里写年份 / 地区，所以命中只加分、不命中不减分，
    /// 避免把「没写年份」的正常内容误杀。
    private static func textBonus(_ item: CatalogItem, query: CatalogFilterQuery) -> Int {
        let text = item.title + " " + item.remark
        var bonus = 0
        if let year = Int(query.year), text.contains(String(year)) { bonus += 8 }
        if !query.region.isEmpty, text.contains(query.region) { bonus += 5 }
        if !query.badge.isEmpty, text.contains(query.badge) { bonus += 5 }
        return bonus
    }

    /// 归一键：标题键 + 年份。不同源对同一部片的季数 / 画质写法不同，交给 `TitleNormalizer`。
    private static func dedupeKey(_ item: CatalogItem) -> String {
        let base = TitleNormalizer.matchKey(item.title)
        let year = extractedYear(item.title + " " + item.remark)
        return year.isEmpty ? base : base + "|" + year
    }

    private static func extractedYear(_ text: String) -> String {
        guard let range = text.range(of: #"(19|20)\d{2}"#, options: .regularExpression) else {
            return ""
        }
        return String(text[range])
    }
}