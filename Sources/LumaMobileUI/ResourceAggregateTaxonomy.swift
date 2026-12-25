#if os(iOS)
import Foundation
import LumaDomain
import LumaMobileKit

/// 全站聚合的筛选面：一级分类、二级频道、热门标签、人物、厂商。
/// 每个词都带「多少个站有它」，用来做左侧筛选与右侧栏目建议。
struct ResourceAggregateTaxonomy {
    struct Item: Identifiable, Hashable {
        let title: String
        let siteCount: Int
        var id: String { title }
    }

    var level1: [Item] = []
    var level2: [Item] = []
    var tags: [Item] = []
    var persons: [Item] = []
    var studios: [Item] = []
    var regions: [Item] = []

    var isEmpty: Bool {
        level1.isEmpty && level2.isEmpty && tags.isEmpty && persons.isEmpty
            && studios.isEmpty && regions.isEmpty
    }

    /// 所有维度去重后的合集：筛选项搜索用。
    var allItems: [Item] {
        var seen = Set<String>()
        return (level1 + level2 + tags + persons + studios + regions)
            .filter { seen.insert($0.title).inserted }
    }

    /// 与某个词相关的聚合项：关键词频道用它提示「站里还有这些分类 / 标签」。
    func related(to keyword: String) -> [Item] {
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return [] }
        let keys = ResourceTaxonomy.matchKeys(for: key)
        var seen = Set<String>()
        var result: [Item] = []
        for item in level1 + level2 + tags + persons + studios {
            let normalized = ResourceTaxonomy.normalizedTag(item.title)
            let hit = item.title.localizedCaseInsensitiveContains(key)
                || keys.contains { normalized.contains($0) }
            guard hit, seen.insert(item.title).inserted else { continue }
            result.append(item)
        }
        return Array(result.prefix(12))
    }
}

@MainActor
enum ResourceAggregateLoader {
    /// 读前 `limit` 个资源站的分类树，抽出五个维度的聚合项。
    static func load(sources: [CatalogSource], limit: Int = 10) async -> ResourceAggregateTaxonomy {
        let tree = await ResourceTaxonomyLoader.categories(for: sources, limit: limit)
        var taxonomy = ResourceAggregateTaxonomy()

        var level1: [String: Set<UUID>] = [:]
        var level2: [String: Set<UUID>] = [:]
        var studios: [String: Set<UUID>] = [:]
        var regions: [String: Set<UUID>] = [:]

        for (siteID, list) in tree {
            for node in list where ResourceBucket.of(node) != .nav {
                add(node.title, siteID, to: &level1)
                for child in node.children ?? [] where ResourceBucket.of(child) != .nav {
                    add(child.title, siteID, to: &level2)
                }
                if isStudio(node) {
                    let children = node.children ?? []
                    if children.isEmpty {
                        if !isGenericStudio(node.title) {
                            add(node.title, siteID, to: &studios)
                        }
                    } else {
                        for child in children where !isGenericStudio(child.title) {
                            add(child.title, siteID, to: &studios)
                        }
                    }
                }
            }
            // 地区：分类 / 频道 / 标签里出现过的地区词，跨站计数。
            for item in MobileCatalogClient.flatten(list) {
                for word in regionWords where item.title.contains(word) {
                    let normalized = regionAliases[word] ?? word
                    regions[normalized, default: []].insert(siteID)
                }
            }
        }

        taxonomy.level1 = sorted(level1)
        taxonomy.level2 = sorted(level2)
        taxonomy.studios = sorted(studios)
        taxonomy.regions = sorted(regions)
        taxonomy.tags = ResourceTaxonomyLoader.tagStats(from: tree)
            .prefix(40)
            .map { ResourceAggregateTaxonomy.Item(title: $0.title, siteCount: $0.siteCount) }
        taxonomy.persons = ResourceTaxonomyLoader.personEntries(from: tree)
            .prefix(40)
            .map { ResourceAggregateTaxonomy.Item(title: $0.name, siteCount: $0.siteCount) }
        return taxonomy
    }

    private static func add(_ title: String, _ siteID: UUID, to map: inout [String: Set<UUID>]) {
        let key = ResourceTaxonomy.normalizedTag(title)
        guard key.count > 1, !genericWords.contains(key) else { return }
        map[key, default: []].insert(siteID)
    }

    private static func sorted(_ map: [String: Set<UUID>]) -> [ResourceAggregateTaxonomy.Item] {
        map.map { ResourceAggregateTaxonomy.Item(title: $0.key, siteCount: $0.value.count) }
            .sorted { $0.siteCount == $1.siteCount ? $0.title < $1.title : $0.siteCount > $1.siteCount }
            .prefix(40)
            .map { $0 }
    }

    private static func isStudio(_ node: CatalogCategory) -> Bool {
        let id = node.id.lowercased()
        if id.hasPrefix("studio") || id.hasPrefix("maker") { return true }
        let words = ["厂商", "廠商", "片商", "工作室", "制作商", "製作商", "出品方"]
        return words.contains { node.title.contains($0) }
    }

    private static func isGenericStudio(_ title: String) -> Bool {
        genericWords.contains(ResourceTaxonomy.normalizedTag(title))
    }

    private static let genericWords: Set<String> = [
        "全部", "热门", "最新", "更多", "厂商", "片商", "工作室",
        "全部厂商", "热门厂商", "厂商列表", "首页", "推荐", "排行", "分类", "标签"
    ]

    private static let regionWords = ["日本", "国产", "國產", "欧美", "歐美", "韩国", "韓國",
                                      "台湾", "台灣", "香港", "大陆", "大陸", "港台"]

    private static let regionAliases: [String: String] = [
        "國產": "国产", "歐美": "欧美", "韓國": "韩国", "台灣": "台湾",
        "大陸": "大陆", "港台": "港台"
    ]
}
#endif