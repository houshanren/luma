import Foundation

// MARK: - 内容浏览契约（筛选 / 频道 / 榜单）
//
// 影院左侧的筛选、右侧的频道、后面的榜单，三件事其实是同一套东西：
// 「用户给出条件 → 命中若干站点的分类或搜索结果 → 跨源归一 → 按统一口径排序」。
//
// 这套口径只在契约里定义一次：
// - Mac / iOS / iPad 复用 `LumaSourceKit/CatalogBrowseEngine` 的同一份 Swift 实现；
// - Android / Windows 不重写规则，直接调用主机的 `/v1/catalog/*`；
// - 客户端不认识的新值一律按「other / 空」处理，新增字段只加不改。
//
// 这里只放 DTO 与枚举，不放站点解析细节，也不放任何主机路径与凭据。

// @wire
public enum CatalogBrowseSort: String, Codable, Hashable {
    /// 站点顺序 / 更新时间倒序：适合「最新」。
    case latest
    /// 与筛选条件的贴合程度优先：分类命中比关键词命中的排前面。
    case relevance
    /// 多站覆盖优先：跨源都能找到的片子排前面，榜单用它。
    case coverage
}

/// 一次筛选请求。空字符串表示「不限」，不是「筛空集合」。
// @wire
public struct CatalogFilterQuery: Codable, Hashable {
    /// 地区：内地 / 中国香港 / 韩国 …
    public var region: String
    /// 类型：悬疑 / 古装 / 爱情 …
    public var genre: String
    /// 年份：`2024` / `即将上线` / 空。
    public var year: String
    /// 必看 / 资费：豆瓣高分 / 独播 …
    public var badge: String
    /// 只在这些源里找；空数组表示全部已接入的源。
    public var sourceIDs: [String]
    public var sort: CatalogBrowseSort
    /// 每个源最多取多少条，避免一次把整站拉下来。
    public var limit: Int

    public init(region: String = "",
                genre: String = "",
                year: String = "",
                badge: String = "",
                sourceIDs: [String] = [],
                sort: CatalogBrowseSort = .relevance,
                limit: Int = 24) {
        self.region = region
        self.genre = genre
        self.year = year
        self.badge = badge
        self.sourceIDs = sourceIDs
        self.sort = sort
        self.limit = limit
    }
}

/// 便利判断放在 extension：契约生成器只认 struct 顶层的存储属性，
/// 把计算属性写进声明体里会被当成字段。
public extension CatalogFilterQuery {
    /// 有没有真实条件：全空就是「不过滤」，界面不该发请求。
    var isEmpty: Bool {
        region.isEmpty && genre.isEmpty && year.isEmpty && badge.isEmpty
    }

    /// 参与匹配的条件词，顺序固定，便于跨端复现同一批结果。
    var terms: [String] {
        [genre, region, year, badge].filter { !$0.isEmpty }
    }
}

/// 一个筛选条件在某个源里命中了什么，用来解释「为什么这条结果会出现」。
// @wire
public struct CatalogFilterHit: Codable, Hashable {
    /// 命中的条件词，例如「悬疑」。
    public var term: String
    public var sourceID: String
    public var sourceName: String
    /// 命中的分类标题；走关键词搜索时为空。
    public var categoryTitle: String
    /// `category` / `search`：前者是站点真分类，后者是搜索兜底。
    public var kind: String
    /// 0–100：二级分类精确命中 > 一级分类 > 搜索。
    public var score: Int

    public init(term: String,
                sourceID: String,
                sourceName: String,
                categoryTitle: String,
                kind: String,
                score: Int) {
        self.term = term
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.categoryTitle = categoryTitle
        self.kind = kind
        self.score = score
    }
}

/// 跨源归一后的一条内容。榜单与筛选共用，避免两套条目模型各自漂移。
// @wire
public struct CatalogBrowseItem: Codable, Hashable, Identifiable {
    /// 归一后的稳定 id：`标题键|年份`，同一部片在不同源里得到同一个 id。
    public var id: String
    /// 实际播放用的源 id：多源命中时取「排序分最高」的那个源。
    public var sourceID: String
    public var sourceName: String
    /// 条目在原站点里的 id。
    public var itemID: String
    public var title: String
    public var coverURL: String
    public var remark: String
    public var categoryID: String
    public var updatedAtEpoch: Int
    /// 多站覆盖数：1 表示只有一个源有。
    public var coverage: Int
    /// 0–100 的匹配 / 热度分，口径见 `CatalogBrowseEngine`。
    public var score: Int

    public init(id: String,
                sourceID: String,
                sourceName: String,
                itemID: String,
                title: String,
                coverURL: String,
                remark: String,
                categoryID: String,
                updatedAtEpoch: Int,
                coverage: Int,
                score: Int) {
        self.id = id
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.itemID = itemID
        self.title = title
        self.coverURL = coverURL
        self.remark = remark
        self.categoryID = categoryID
        self.updatedAtEpoch = updatedAtEpoch
        self.coverage = coverage
        self.score = score
    }
}

/// 一次筛选 / 榜单的完整结果。`hits` 让界面能说清「这个条件落在哪些站点的哪个分类」。
// @wire
public struct CatalogBrowseResult: Codable, Hashable {
    public var query: CatalogFilterQuery
    public var items: [CatalogBrowseItem]
    public var hits: [CatalogFilterHit]
    /// 去重前的原始条数，界面用「N 条 → 合并后 M 部」解释归一。
    public var rawCount: Int
    /// 参与检索的源数。
    public var sourceCount: Int
    public var generatedAtEpoch: Int

    public init(query: CatalogFilterQuery,
                items: [CatalogBrowseItem],
                hits: [CatalogFilterHit],
                rawCount: Int,
                sourceCount: Int,
                generatedAtEpoch: Int) {
        self.query = query
        self.items = items
        self.hits = hits
        self.rawCount = rawCount
        self.sourceCount = sourceCount
        self.generatedAtEpoch = generatedAtEpoch
    }
}

public extension CatalogBrowseResult {
    var dedupedCount: Int { max(0, rawCount - items.count) }
}

/// 一个频道：固定项、站点分类、特色频道、网盘入口都用同一种结构，客户端只按 `kind` 分组渲染。
// @wire
public struct CatalogChannel: Codable, Hashable, Identifiable {
    public var id: String
    public var title: String
    /// `fixed` / `category` / `special` / `cloud`。
    public var kind: String
    /// 固定项不能删，且永远排在前面。
    public var pinned: Bool
    /// 频道条上的首字或图标提示。
    public var symbol: String
    /// 这个频道背后聚到了几个源；0 表示当前没有内容，界面置灰。
    public var sourceCount: Int
    /// 给频道补内容时可以用的关键词（特色频道 / 站点分类）。
    public var keywords: [String]

    public init(id: String,
                title: String,
                kind: String,
                pinned: Bool,
                symbol: String,
                sourceCount: Int,
                keywords: [String]) {
        self.id = id
        self.title = title
        self.kind = kind
        self.pinned = pinned
        self.symbol = symbol
        self.sourceCount = sourceCount
        self.keywords = keywords
    }
}

/// 一张榜单：`channelID` + `period` 是唯一键，同一频道同一周期只有一张。
// @wire
public struct CatalogRankBoard: Codable, Hashable, Identifiable {
    public var id: String
    public var title: String
    /// 口径说明，直接展示给用户，例如「按多站覆盖 + 更新新鲜度」。
    public var subtitle: String
    public var channelID: String
    public var items: [CatalogBrowseItem]
    public var generatedAtEpoch: Int

    public init(id: String,
                title: String,
                subtitle: String,
                channelID: String,
                items: [CatalogBrowseItem],
                generatedAtEpoch: Int) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.channelID = channelID
        self.items = items
        self.generatedAtEpoch = generatedAtEpoch
    }
}

/// 地区 / 类型 / 必看这些条件词的多端同义表。
///
/// 数据只在主机侧维护一份，Android / Windows 启动时拉 `/v1/catalog/taxonomy`；
/// Swift 三端直接用 `CatalogTaxonomy.default`，不需要联网。
// @wire
public struct CatalogTaxonomyTerm: Codable, Hashable, Identifiable {
    public var id: String
    public var title: String
    /// 站点里的其他写法：`中国香港` 也要命中 `香港` / `港台`。
    public var keywords: [String]

    public init(id: String, title: String, keywords: [String]) {
        self.id = id
        self.title = title
        self.keywords = keywords
    }
}

// @wire
public struct CatalogTaxonomyAlias: Codable, Hashable {
    public var from: String
    public var to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }
}

// @wire
public struct CatalogTaxonomy: Codable, Hashable {
    public var regions: [CatalogTaxonomyTerm]
    public var genres: [CatalogTaxonomyTerm]
    public var badges: [CatalogTaxonomyTerm]
    /// 别名归一：`港剧` → `中国香港`，`科幻片` → `科幻`。
    public var aliases: [CatalogTaxonomyAlias]
    public var generatedAtEpoch: Int

    public init(regions: [CatalogTaxonomyTerm],
                genres: [CatalogTaxonomyTerm],
                badges: [CatalogTaxonomyTerm],
                aliases: [CatalogTaxonomyAlias],
                generatedAtEpoch: Int) {
        self.regions = regions
        self.genres = genres
        self.badges = badges
        self.aliases = aliases
        self.generatedAtEpoch = generatedAtEpoch
    }
}