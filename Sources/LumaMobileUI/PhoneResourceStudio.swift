#if os(iOS)
import SwiftUI
import UIKit
import LumaDomain
import LumaMobileKit

// MARK: - 站别 / 分桶 / 形状
//
// 这一层只做「怎么看」，不碰解析：站别决定卡片形状，分类按 id 命名空间分桶，
// 站点形状（目录 / 索引 / 标签 / 热词 / 单层）决定进站后第一屏长什么样。

enum ResourceStudioSegment: String, CaseIterable, Identifiable {
    case comprehensive = "综合"
    case video = "视频"
    case gallery = "图集"

    var id: String { rawValue }

    var siteCategory: CatalogSiteCategory {
        switch self {
        case .comprehensive: return .comprehensive
        case .video: return .video
        case .gallery: return .gallery
        }
    }

    var symbol: String {
        switch self {
        case .comprehensive: return "square.stack.3d.up"
        case .video: return "play.rectangle"
        case .gallery: return "photo.on.rectangle.angled"
        }
    }

    /// 视频站用 16:9，图集站用 3:4；综合站按条目自己的类型走。
    var fallbackAspect: Double {
        switch self {
        case .video: return 16.0 / 9.0
        case .gallery: return 3.0 / 4.0
        case .comprehensive: return 2.0 / 3.0
        }
    }
}

/// 资源页的频道：按在线影院的栏目条组织。
/// 首页是跨站混合流，推荐按站铺导轨，黄果 / 图集落到具体站点，
/// 厂商 / 精选集取自各站的分类树，其余是跨站关键词频道（先找分类，命中不了再全文搜）。
enum ResourceChannel: String, CaseIterable, Identifiable {
    case home = "首页"
    case live = "直播流"
    case recommend = "推荐"
    case huangguo = "黄果"
    case gallery = "图集"
    case studio = "厂商"
    case actress = "女优"
    case fukuri = "福利姬"
    case picks = "精选集"
    case tanhua = "探花"
    case contest = "每日大赛"
    case gossip = "今日吃瓜"
    case aiStar = "明星AI"

    var id: String { rawValue }

    /// 跨站关键词；`nil` 表示这个频道不走关键词。
    /// 吃瓜 / 明星AI 用更短的口径，才能同时命中「今日吃瓜 / 吃瓜爆料」「AI短剧 / 明星AI」这类分类名。
    var keyword: String? {
        switch self {
        case .fukuri: return "福利姬"
        case .tanhua: return "探花"
        case .contest: return "每日大赛"
        case .gossip: return "吃瓜"
        case .aiStar: return "AI"
        default: return nil
        }
    }

    /// 频道空态用的图标。
    var symbol: String {
        switch self {
        case .home: return "house"
        case .recommend: return "sparkles"
        case .live: return "dot.radiowaves.left.and.right"
        case .huangguo: return "play.tv"
        case .gallery: return "photo.on.rectangle.angled"
        case .studio: return "building.2"
        case .actress: return "person.crop.circle"
        case .fukuri: return "person.2"
        case .picks: return "square.stack.3d.up"
        case .tanhua: return "camera.macro"
        case .contest: return "trophy"
        case .gossip: return "bubble.left.and.bubble.right"
        case .aiStar: return "wand.and.stars"
        }
    }
}

/// 厂商 / 精选集频道的一块磁贴：标题 + 覆盖了几个站。
struct ResourceChannelTile: Identifiable, Hashable {
    let title: String
    let siteCount: Int
    let detail: String

    var id: String { title }
}

/// 首页 / 推荐 / 关键词频道的内容范围：图集与影视混排时可按需只看一类。
enum ResourceKindFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case gallery = "图集"
    case video = "影视"

    var id: String { rawValue }
}

enum ResourceBucket: String, CaseIterable, Identifiable {
    case topic = "题材"
    case person = "人物"
    case studio = "厂商"
    case attribute = "属性"
    case nav = "栏目"

    var id: String { rawValue }

    var tint: Color {
        switch self {
        case .topic: return MobileTokens.Color.goldDeep
        case .person: return MobileTokens.Color.accent
        case .studio: return Color(red: 0.62, green: 0.40, blue: 0.20)
        case .attribute: return MobileTokens.Color.ok
        case .nav: return MobileTokens.Color.text4
        }
    }

    /// 分类 id 自带语义，优先看 id，其次才看中文名。
    static func of(_ category: CatalogCategory) -> ResourceBucket {
        let id = category.id.lowercased()
        let title = category.title

        if id.hasPrefix("search") || id.hasPrefix("sort") || id.hasPrefix("rank") || id.contains("/rank") {
            return .nav
        }
        if id.hasPrefix("model") || id.hasPrefix("entities") || id.hasPrefix("models") {
            return .person
        }
        if id.hasPrefix("studio") {
            return .studio
        }
        if id.hasPrefix("tag") || id.hasPrefix("t/") || id.hasPrefix("tags") {
            return .attribute
        }

        let navWords = ["最新", "首頁", "首页", "专题", "主題", "主題系列", "排行", "榜", "标签", "標籤",
                        "热门", "熱門", "全部", "目录", "目錄", "精选", "精選", "分类", "分類",
                        "推荐", "推薦", "搜索", "搜尋", "归档", "歸檔", "投稿", "论坛", "論壇"]
        if navWords.contains(where: { title.contains($0) }) { return .nav }

        let personWords = ["人物", "模特", "创作者", "創作者", "出镜", "出鏡", "秀人", "角色"]
        if personWords.contains(where: { title.contains($0) }) { return .person }

        let studioWords = ["片商", "厂商", "廠商", "制作", "製作", "发布", "發佈", "出品"]
        if studioWords.contains(where: { title.contains($0) }) { return .studio }

        let attributeWords = ["黑丝", "黑絲", "白丝", "丝袜", "絲襪", "大尺度", "无圣光", "無聖光",
                              "服饰", "服飾", "身材", "玩法", "系列", "合集"]
        if attributeWords.contains(where: { title.contains($0) }) { return .attribute }

        return .topic
    }
}

enum ResourceSiteShape {
    case empty, flat, directory, index, tagWall, hotSearch

    var label: String {
        switch self {
        case .empty: return "无分类"
        case .flat: return "单层"
        case .directory: return "目录"
        case .index: return "索引"
        case .tagWall: return "标签"
        case .hotSearch: return "热词"
        }
    }

    var tint: Color {
        switch self {
        case .empty: return MobileTokens.Color.text4
        case .flat: return MobileTokens.Color.text3
        case .directory: return MobileTokens.Color.goldDeep
        case .index: return MobileTokens.Color.accent
        case .tagWall: return MobileTokens.Color.ok
        case .hotSearch: return Color(red: 0.63, green: 0.36, blue: 0.54)
        }
    }

    static func detect(_ categories: [CatalogCategory]) -> ResourceSiteShape {
        if categories.isEmpty { return .empty }
        if categories.contains(where: { $0.isTagWall == true }) { return .tagWall }
        if categories.contains(where: { $0.id.lowercased().hasPrefix("search") }) { return .hotSearch }
        if categories.contains(where: { ($0.children?.count ?? 0) > 30 }) { return .index }
        if categories.contains(where: { !($0.children ?? []).isEmpty }) { return .directory }
        return .flat
    }
}

// MARK: - 综合流的一条

struct ResourceFeedEntry: Identifiable, Hashable {
    let source: CatalogSource
    let item: CatalogItem

    var id: String { "\(source.id.uuidString)|\(item.id)" }

    /// 图集 / 视频按条目自己的类型走，站点类型兜底。
    var isGallery: Bool { item.isGallery(in: source) }
}

// MARK: - 通用小件

private struct ResourceChip: View {
    let text: String
    var selected = false
    var tint: Color = MobileTokens.Color.text2
    var action: () -> Void

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? theme.bg : tint)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background {
                    Capsule().fill(selected ? theme.text : theme.surface2)
                }
                .overlay {
                    if !selected { Capsule().stroke(theme.line, lineWidth: 0.5) }
                }
        }
        .buttonStyle(.plain)
    }
}

private struct ResourceShapeBadge: View {
    let shape: ResourceSiteShape

    var body: some View {
        Text(shape.label)
            .font(.system(size: 8, weight: .semibold))
            .foregroundStyle(shape.tint)
            .padding(.horizontal, 4)
            .padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 3).fill(shape.tint.opacity(0.1)))
    }
}

private struct ResourceSectionHeader: View {
    let title: String
    var detail: String? = nil
    var trailing: String? = nil
    var onTrailing: (() -> Void)? = nil

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(theme.text)
            if let detail {
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
            }
            Spacer(minLength: 0)
            if let trailing {
                Button {
                    onTrailing?()
                } label: {
                    Text(trailing)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// 资源首页的一条横向海报轨：标题 + 一排海报，末尾可带「全部」。
private struct ResourcePosterRail: View {
    let title: String
    var detail: String?
    let entries: [ResourceFeedEntry]
    var onOpen: (ResourceFeedEntry) -> Void
    var onMore: (() -> Void)?

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ResourceSectionHeader(title: title,
                                  detail: detail,
                                  trailing: onMore == nil ? nil : "全部 ›") {
                onMore?()
            }
            .padding(.horizontal, PhoneSpacing.page)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(entries) { entry in
                        Button { onOpen(entry) } label: {
                            MobilePosterCard(source: entry.source,
                                             item: entry.item,
                                             width: 112)
                        }
                        .buttonStyle(PhonePressStyle())
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
        }
    }
}

// MARK: - iPhone 资源首页（13 屏主结构）

struct PhoneResourceStudioView: View {
    var onAskAI: () -> Void = {}

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneChromeModel.self) private var chrome
    @State private var store = MobileSourceStore.shared

    @State private var path: [MobileSourceRoute] = []
    /// 顶部栏目：只记本次会话，切页签或重开 App 都回到首页。
    @State private var channel: ResourceChannel = .home
    /// 自建栏目：为空表示当前是系统栏目；有值表示按这个词跨站汇总。
    @State private var customChannel: String?
    /// 我的栏目：`|` 分隔的栏目键（系统栏目用中文名，自建栏目用 `kw:关键词`）。
    @AppStorage("luma.resource.channelList") private var channelListRaw = ""
    @AppStorage(SettingsKeys.mobileResourceSource) private var selectedIDRaw = ""

    @State private var showSearch = false
    @State private var showTagWall = false
    @State private var showPersonIndex = false
    @State private var homeSite: CatalogSource?
    @State private var galleryEntry: ResourceFeedEntry?

    /// 左侧筛选抽屉 / 右侧栏目面板。
    @State private var showFilterDrawer = false
    @State private var showChannelManager = false
    @State private var drawerIn = false
    @State private var channelsIn = false
    /// 自建栏目的输入框。
    @State private var newChannelText = ""
    /// 内容范围：首页、推荐与关键词频道共用。
    @AppStorage("luma.resource.kind") private var kindRaw = ResourceKindFilter.all.rawValue
    /// 关键词频道的来源过滤：nil 表示全部站。
    @State private var keywordSourceFilter: UUID?

    /// 推荐频道：一轨一个站点，按首页第一页铺。
    @State private var recommendRails: [CinemaRail] = []
    @State private var recommendLoading = false

    /// 关键词频道：按频道词缓存结果，切回来不重拉。
    @State private var keywordFeeds: [String: [ResourceFeedEntry]] = [:]
    @State private var keywordLoading: Set<String> = []
    @State private var keywordPages: [String: Int] = [:]
    @State private var keywordHasMore: [String: Bool] = [:]
    @State private var keywordPaging: Set<String> = []

    /// 聚合探索：从左侧筛选点一个分类 / 标签 / 人物 / 厂商，跨站汇总成一页。
    @State private var exploreTerm: String?
    @State private var exploreFeeds: [String: [ResourceFeedEntry]] = [:]
    @State private var exploreLoading: Set<String> = []
    @State private var explorePages: [String: Int] = [:]
    @State private var exploreHasMore: [String: Bool] = [:]
    @State private var explorePaging: Set<String> = []
    /// 聚合结果只看哪些站：空集合表示全部。
    @State private var exploreSourceIDs: Set<UUID> = []
    /// 全站聚合的筛选面：一级、二级、标签、人物、厂商、地区。
    @State private var taxonomy: ResourceAggregateTaxonomy?
    @State private var taxonomyLoading = false
    /// 左侧筛选项搜索：分类 / 频道 / 标签多了以后按词找。
    @State private var taxonomyQuery = ""
    /// 右侧栏目面板里的聚合分类默认只露前几条，这里可一次展开全部。
    @State private var showAllTaxonomy = false

    /// 厂商频道：跨站分类树里的厂商 / 片商，点进去再跨站搜这家。
    @State private var studioTiles: [ResourceChannelTile] = []
    @State private var studiosLoading = false
    @State private var studioSelection: String?
    @State private var studioItems: [ResourceFeedEntry] = []
    @State private var studioItemsLoading = false
    @State private var studioPage = 1
    @State private var studioHasMore = false
    @State private var studioPaging = false
    /// 厂商落地页的「厂商新作」：取前几家厂商的分类首屏，磁贴页不再只有名字。
    @State private var studioPreview: [ResourceFeedEntry] = []
    @State private var studioPreviewLoading = false

    /// 精选集频道：跨站分类树里的精选 / 专题 / 合集，点进去汇总同类目。
    @State private var pickTiles: [ResourceChannelTile] = []
    @State private var picksLoading = false
    @State private var pickSelection: String?
    @State private var pickItems: [ResourceFeedEntry] = []
    @State private var pickItemsLoading = false
    @State private var pickPage = 1
    @State private var pickHasMore = false
    @State private var pickPaging = false
    /// 精选集落地页的片单预览，同样取前几个片单的首屏。
    @State private var pickPreview: [ResourceFeedEntry] = []
    @State private var pickPreviewLoading = false

    /// 精选集的口径：只收站点分类里真的会出片单的词。
    private static let pickKeywords = ["精选", "专题", "合集", "片单", "专栏"]

    /// 站点分类树：按站点 id 缓存，切回来不重拉。
    @State private var categories: [UUID: [CatalogCategory]] = [:]
    @State private var loadingCategoryIDs: Set<UUID> = []

    @State private var feed: [ResourceFeedEntry] = []
    @State private var feedLoading = false
    @State private var feedPage = 1
    @State private var feedHasMore = false
    @State private var feedPaging = false

    /// 视频 / 图集段的站内分类选择。
    @State private var categoryID = ""

    /// 筛选：桶 + 地区。
    @State private var bucketFilter: ResourceBucket?
    @State private var regionFilter: String?

    private var sources: [CatalogSource] {
        store.sources(for: .catalogResource).filter(\.isEnabled)
    }

    /// 图集频道：图集站 + 综合站（综合站里也有套图），默认把「爱妹子」排在最前。
    private var gallerySites: [CatalogSource] {
        let sites = sources.filter { source in
            source.kind.siteCategory == .gallery || source.kind.isComprehensiveSite
        }
        return sites.sorted { lhs, rhs in
            let left = galleryRank(lhs)
            let right = galleryRank(rhs)
            return left == right ? lhs.name < rhs.name : left < right
        }
    }

    private func galleryRank(_ source: CatalogSource) -> Int {
        if source.kind == .knit || source.name.contains("爱妹子") { return 0 }
        if source.kind.siteCategory == .gallery { return 1 }
        return 2
    }

    private var huangguoSites: [CatalogSource] {
        sources.filter { $0.kind == .huangguo }
    }

    /// 需要在页面内浏览站点的频道：只剩图集；黄果有自己的完整模块。
    private var channelSites: [CatalogSource] {
        guard customChannel == nil, exploreTerm == nil, channel == .gallery else { return [] }
        return gallerySites
    }

    private var selectedSite: CatalogSource? {
        if let id = UUID(uuidString: selectedIDRaw),
           let hit = channelSites.first(where: { $0.id == id }) {
            return hit
        }
        return channelSites.first
    }

    private var selectedCategory: CatalogCategory? {
        guard !categoryID.isEmpty,
              let site = selectedSite,
              let list = categories[site.id] else { return nil }
        return MobileCatalogClient.flatten(list).first { $0.id == categoryID }
    }

    private var visibleCategories: [CatalogCategory] {
        guard let site = selectedSite, let list = categories[site.id] else { return [] }
        var result = list.filter { ResourceBucket.of($0) != .nav }
        if let bucketFilter {
            result = result.filter { ResourceBucket.of($0) == bucketFilter }
        }
        if let regionFilter {
            result = result.filter { $0.title.contains(regionFilter) }
        }
        return result
    }

    // MARK: - 栏目

    private static let customPrefix = "kw:"
    private static let explorePrefix = "ex:"

    private var kindFilter: ResourceKindFilter {
        ResourceKindFilter(rawValue: kindRaw) ?? .all
    }

    /// 默认栏目：系统栏目的声明顺序。
    private var defaultChannelKeys: [String] {
        ResourceChannel.allCases.map(\.rawValue)
    }

    /// 我的栏目键：没配置过就是全部系统栏目。
    private var savedChannelKeys: [String] {
        let parts = channelListRaw
            .split(separator: "|")
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { key in
                ResourceChannel(rawValue: key) != nil
                    || (key.hasPrefix(Self.customPrefix) && key.count > Self.customPrefix.count)
                    || (key.hasPrefix(Self.explorePrefix) && key.count > Self.explorePrefix.count)
            }
        return parts.isEmpty ? defaultChannelKeys : parts
    }

    /// 顶部栏目条的当前键：聚合探索 / 自建栏目 / 系统栏目共用一个选中态。
    private var activeChannelKey: String {
        if let exploreTerm { return Self.explorePrefix + exploreTerm }
        return customChannel.map { Self.customPrefix + $0 } ?? channel.rawValue
    }

    private var channelEntries: [(key: String, title: String)] {
        savedChannelKeys.compactMap { key in
            if let system = ResourceChannel(rawValue: key) {
                return (key, system.rawValue)
            }
            if key.hasPrefix(Self.customPrefix) {
                let word = String(key.dropFirst(Self.customPrefix.count))
                return word.isEmpty ? nil : (key, word)
            }
            if key.hasPrefix(Self.explorePrefix) {
                let word = String(key.dropFirst(Self.explorePrefix.count))
                return word.isEmpty ? nil : (key, word)
            }
            return nil
        }
    }

    /// 还没加进栏目条的系统栏目。
    private var addableChannelEntries: [(key: String, title: String)] {
        let saved = Set(savedChannelKeys)
        return ResourceChannel.allCases
            .filter { !saved.contains($0.rawValue) }
            .map { ($0.rawValue, $0.rawValue) }
    }

    /// 当前频道实际生效的关键词：自建栏目优先，其次是系统栏目的关键词。
    private var activeKeyword: String? {
        customChannel ?? channel.keyword
    }

    /// 内容加载键：聚合探索优先，其次是自建栏目 / 系统栏目。
    private var activeContentKey: String {
        if let exploreTerm { return "explore:" + exploreTerm }
        return activeChannelKey
    }

    private func send(_ term: String) {
        let word = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        exploreTerm = word
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task { await loadTaxonomy() }
    }

    private func loadTaxonomy(force: Bool = false) async {
        if !force, taxonomy != nil { return }
        guard !taxonomyLoading else { return }
        taxonomyLoading = true
        defer { taxonomyLoading = false }
        taxonomy = await ResourceAggregateLoader.load(sources: sources, limit: 10)
    }

    private func saveChannels(_ keys: [String]) {
        channelListRaw = keys.joined(separator: "|")
    }

    private func selectChannel(key: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        exploreTerm = nil
        if key.hasPrefix(Self.explorePrefix) {
            let word = String(key.dropFirst(Self.explorePrefix.count))
            guard !word.isEmpty else { return }
            customChannel = nil
            exploreTerm = word
        } else if key.hasPrefix(Self.customPrefix) {
            customChannel = String(key.dropFirst(Self.customPrefix.count))
        } else if let system = ResourceChannel(rawValue: key) {
            customChannel = nil
            channel = system
        }
    }

    /// 把聚合分类 / 标签收进栏目条：下次直接在顶部点开，不必再进左侧筛选。
    private func addExploreChannel(_ term: String) {
        let word = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        let key = Self.explorePrefix + word
        if !savedChannelKeys.contains(key) {
            saveChannels(savedChannelKeys + [key])
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func addCustomChannel() {
        let word = newChannelText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        let key = Self.customPrefix + word
        if !savedChannelKeys.contains(key) {
            saveChannels(savedChannelKeys + [key])
        }
        newChannelText = ""
        exploreTerm = nil
        customChannel = word
        closeChannels()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// 内容范围：图集 / 影视可按条目类型筛，全部原样返回。
    private func filterByKind(_ entries: [ResourceFeedEntry]) -> [ResourceFeedEntry] {
        switch kindFilter {
        case .all: return entries
        case .gallery: return entries.filter(\.isGallery)
        case .video: return entries.filter { !$0.isGallery }
        }
    }

    /// 直播流是整屏竖滑：像影院首页一样把顶栏压成白字、底栏转深。
    private var isLiveChannel: Bool {
        customChannel == nil && exploreTerm == nil && channel == .live
    }

    /// 只有停在直播流这一屏时才收深色 chrome；推进详情页就交还给主题。
    private var liveChrome: Bool { isLiveChannel && path.isEmpty }

    private func syncChrome() {
        chrome.lightStatusBar = liveChrome
        chrome.darkTabBar = liveChrome
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if sources.isEmpty {
                    emptyState
                } else if isLiveChannel {
                    // 直播流按影院首页处理：画面铺到状态栏后面，顶栏浮在上面。
                    ZStack(alignment: .top) {
                        content
                            .ignoresSafeArea(edges: .top)
                        topBar
                    }
                } else {
                    topBar
                    content
                }
            }
            .background(theme.bg)
            .navigationBarHidden(true)
            .navigationDestination(for: MobileSourceRoute.self) { route in
                switch route {
                case .catalog(let source):
                    MobileCatalogBrowseView(source: source, path: $path)
                case .detail(let source, let item):
                    MobileCatalogDetailView(source: source, item: item,
                                            onOpenPerson: { path.append(.person($0)) },
                                            scope: .resource)
                case .cloudAccount(let account):
                    MobileCloudBrowseView(account: account)
                case .resourceSites:
                    MobileResourceSiteLibraryPage(path: $path)
                case .person(let name):
                    ResourcePersonWorksPage(name: name, path: $path)
                case .aggregate(let title):
                    MobileTitleAggregatePage(title: title, path: $path, scope: .resource)
                case .resourceLatest:
                    MobileResourceLatestPage(path: $path)
                case .television, .cinemaSources, .tvSources:
                    EmptyView()
                }
            }
        }
        .fullScreenCover(isPresented: $showFilterDrawer) {
            filterCover
                .presentationBackground(.clear)
        }
        .fullScreenCover(isPresented: $showChannelManager) {
            channelCover
                .presentationBackground(.clear)
        }
        .sheet(item: $homeSite) { site in
            ResourceSiteHomeSheet(source: site,
                                  path: $path,
                                  categories: categories[site.id] ?? [],
                                  onPersonIndex: {
                                      homeSite = nil
                                      showPersonIndex = true
                                  },
                                  onStudio: { name in
                                      homeSite = nil
                                      customChannel = nil
                                      channel = .studio
                                      studioSelection = name
                                      Task { await loadStudioItems(name) }
                                  })
                .environment(\.phoneTheme, theme)
        }
        .sheet(isPresented: $showTagWall) {
            ResourceTagWallPage()
                .environment(\.phoneTheme, theme)
        }
        .sheet(isPresented: $showPersonIndex) {
            ResourcePersonIndexPage()
                .environment(\.phoneTheme, theme)
        }
        .fullScreenCover(item: $galleryEntry) { entry in
            ResourceGalleryViewer(source: entry.source, item: entry.item)
        }
        .fullScreenCover(isPresented: $showSearch) {
            MobileGlobalSearchView(sources: sources,
                                   scopes: [MobileSearchScope(title: "全部站点", sources: sources)],
                                   scope: .resource)
                .environment(\.phoneTheme, theme)
        }
        .task(id: activeContentKey) { await loadChannel() }
        .task { await loadTaxonomy() }
        .onChange(of: liveChrome) { _, _ in syncChrome() }
        .onAppear {
            syncChrome()
            #if DEBUG
            // 截图与验收用：SIMCTL_CHILD_LUMA_DEV_RESOURCE_CHANNEL=图集 直接落在指定频道。
            if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_RESOURCE_CHANNEL"],
               let hit = ResourceChannel(rawValue: raw) {
                channel = hit
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_RESOURCE_CUSTOM=黑丝 直接打开一个自建栏目。
            if let word = ProcessInfo.processInfo.environment["LUMA_DEV_RESOURCE_CUSTOM"], !word.isEmpty {
                customChannel = word
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_RESOURCE_DRAWER=filter / channels 直接展开抽屉。
            switch ProcessInfo.processInfo.environment["LUMA_DEV_RESOURCE_DRAWER"] {
            case "filter": showFilterDrawer = true
            case "channels": showChannelManager = true
            default: break
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_RESOURCE_EXPLORE=短剧 直接进入聚合结果。
            if let term = ProcessInfo.processInfo.environment["LUMA_DEV_RESOURCE_EXPLORE"], !term.isEmpty {
                exploreTerm = term
                Task { await loadTaxonomy() }
            }
            #endif
        }
        .onDisappear {
            chrome.lightStatusBar = false
            chrome.darkTabBar = false
        }
        .onChange(of: selectedIDRaw) { _, _ in
            categoryID = ""
            Task { await loadCategories(for: selectedSite) }
        }
    }

    // MARK: 顶部

    /// 与影院同一套顶部：左「筛选」、中间我的栏目、右「搜索 + 全部栏目」。
    private var topBar: some View {
        PhoneCinemaTopBar(channels: channelEntries,
                          activeKey: activeChannelKey,
                          onImage: isLiveChannel,
                          onMenu: {
                              UIImpactFeedbackGenerator(style: .light).impactOccurred()
                              openFilter()
                          },
                          onSelectChannel: { key in
                              guard key != activeChannelKey else { return }
                              withAnimation(.easeOut(duration: 0.2)) { selectChannel(key: key) }
                          },
                          onSearch: { showSearch = true },
                          onMore: {
                              UIImpactFeedbackGenerator(style: .light).impactOccurred()
                              openChannels()
                          })
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ResourceChip(text: "筛选", selected: hasActiveFilter, tint: theme.text2) {
                    openFilter()
                }
                if channelSites.count > 1, let site = selectedSite {
                    ResourceChip(text: site.name, selected: true,
                                 tint: MobileSourcePalette.color(for: site)) {
                        openFilter()
                    }
                }
                if let bucketFilter {
                    ResourceChip(text: "\(bucketFilter.rawValue) ✕", selected: true, tint: bucketFilter.tint) {
                        withAnimation(.easeOut(duration: 0.18)) { self.bucketFilter = nil }
                    }
                }
                if let regionFilter {
                    ResourceChip(text: "\(regionFilter) ✕", selected: true) {
                        withAnimation(.easeOut(duration: 0.18)) { self.regionFilter = nil }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .padding(.bottom, 8)
    }

    private var hasActiveFilter: Bool {
        (channelSites.isEmpty && kindFilter != .all) || bucketFilter != nil || regionFilter != nil
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        if let term = exploreTerm {
            exploreContent(term)
        } else if customChannel != nil {
            keywordChannelContent
        } else {
            switch channel {
            case .home:
                homeContent
            case .recommend:
                recommendContent
            case .live:
                PhoneResourceLiveFeedView(sources: sources, path: $path)
            case .huangguo:
                PhoneHuangguoChannelView(sources: huangguoSites,
                                         selectedSourceID: $selectedIDRaw,
                                         path: $path)
            case .gallery:
                PhoneGalleryChannelView(sites: gallerySites,
                                        selectedSourceID: $selectedIDRaw,
                                        bucket: bucketFilter,
                                        region: regionFilter,
                                        path: $path) { entry in
                    galleryEntry = entry
                }
            case .actress:
                PhoneActressChannelView(sources: sources, path: $path)
            case .studio:
                studioChannelContent
            case .picks:
                picksChannelContent
            case .fukuri, .tanhua, .contest, .gossip, .aiStar:
                keywordChannelContent
            }
        }
    }

    // MARK: 首页：在线影院式首屏

    private var homeFeed: [ResourceFeedEntry] { filterByKind(feed) }

    private var homeContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if feedLoading && feed.isEmpty {
                    PhoneLoadingHint(title: "正在汇总各站…", subtitle: "取每个站的第一页")
                        .padding(.horizontal, PhoneSpacing.page)
                    PhonePosterSkeletonGrid(rows: 2, columns: 2)
                        .padding(.horizontal, PhoneSpacing.page)
                } else if feed.isEmpty {
                    PhoneEmptyState(icon: "antenna.radiowaves.left.and.right.slash",
                                    title: "暂时没有新内容",
                                    message: "站点没有回应，或这一批都是空页。",
                                    actionTitle: "重新整理") {
                        Task { await loadFeed(force: true) }
                    }
                    .padding(.top, 20)
                } else if homeFeed.isEmpty {
                    PhoneEmptyState(icon: channel.symbol,
                                    title: "这个范围没有内容",
                                    message: "各站这一批里没有\(kindFilter.rawValue)，换成全部看看。",
                                    actionTitle: "看全部") {
                        kindRaw = ResourceKindFilter.all.rawValue
                    }
                    .padding(.top, 20)
                } else {
                    homeHero(homeFeed[0])
                    if !homeGalleryEntries.isEmpty {
                        ResourcePosterRail(title: "图集精选",
                                           detail: "\(homeGalleryEntries.count) 条",
                                           entries: homeGalleryEntries,
                                           onOpen: { open($0) },
                                           onMore: { selectChannel(key: ResourceChannel.gallery.rawValue) })
                    }
                    if !homeVideoEntries.isEmpty {
                        ResourcePosterRail(title: "影视热播",
                                           detail: "\(homeVideoEntries.count) 条",
                                           entries: homeVideoEntries,
                                           onOpen: { open($0) },
                                           onMore: { selectChannel(key: ResourceChannel.recommend.rawValue) })
                    }
                    if !homeTaxonomyItems.isEmpty {
                        homeTaxonomyRail
                    }
                    if !homeGridEntries.isEmpty {
                        homeGrid
                    }
                    MobilePagingFooter(isLoading: feedPaging,
                                       hasMore: feedHasMore,
                                       doneText: "各站第一页都在这了",
                                       autoTrigger: false) {
                        loadMoreFeed()
                    }
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 28)
        }
        .mobileAutoPaging(isEnabled: feedHasMore && !feedPaging) { loadMoreFeed() }
        .refreshable { await loadFeed(force: true) }
    }

    /// 首屏分区不重样：头图 1 条，图集 / 影视各一条轨，网格只放剩下的。
    private var homeGalleryEntries: [ResourceFeedEntry] {
        guard kindFilter != .video else { return [] }
        return Array(homeFeed.dropFirst().filter(\.isGallery).prefix(10))
    }

    private var homeVideoEntries: [ResourceFeedEntry] {
        guard kindFilter != .gallery else { return [] }
        return Array(homeFeed.dropFirst().filter { !$0.isGallery }.prefix(10))
    }

    private var homeGridEntries: [ResourceFeedEntry] {
        var shown = Set<String>()
        if let first = homeFeed.first { shown.insert(first.id) }
        homeGalleryEntries.forEach { shown.insert($0.id) }
        homeVideoEntries.forEach { shown.insert($0.id) }
        return Array(homeFeed.filter { !shown.contains($0.id) })
    }

    /// 首页的分类速览：一级分类、热门标签、厂商混排；点一下直接跨站汇总。
    private var homeTaxonomyItems: [ResourceAggregateTaxonomy.Item] {
        guard let taxonomy else { return [] }
        var seen = Set<String>()
        return (taxonomy.level1.prefix(6)
                + taxonomy.tags.prefix(10)
                + taxonomy.studios.prefix(4))
            .filter { seen.insert($0.title).inserted }
    }

    private var homeTaxonomyRail: some View {
        VStack(alignment: .leading, spacing: 8) {
            ResourceSectionHeader(title: "分类速览",
                                  detail: "\(homeTaxonomyItems.count) 个词 · 来自各站分类")
                .padding(.horizontal, PhoneSpacing.page)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(homeTaxonomyItems) { item in
                        ResourceChip(text: "\(item.title) \(item.siteCount)") {
                            send(item.title)
                        }
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
        }
    }

    private func homeHero(_ entry: ResourceFeedEntry) -> some View {
        Button { open(entry) } label: {
            ZStack(alignment: .bottomLeading) {
                CatalogWideBackdrop(source: entry.source,
                                    urlString: entry.item.coverURL,
                                    blur: 0)
                LinearGradient(colors: [.clear, .black.opacity(0.12), .black.opacity(0.80)],
                               startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(entry.source.name)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(.black.opacity(0.42), in: Capsule())
                        Text(entry.isGallery ? "图集" : "影视")
                            .font(.system(size: 9))
                            .foregroundStyle(.white.opacity(0.9))
                        if let text = freshText(entry.item) {
                            Text(text)
                                .font(.system(size: 9))
                                .foregroundStyle(.white.opacity(0.72))
                        }
                    }
                    Text(entry.item.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let badge = entry.item.episodeBadge {
                        Text(badge)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.82))
                            .lineLimit(1)
                    }
                }
                .padding(14)
            }
            .frame(height: 196)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .buttonStyle(PhonePressStyle())
    }

    private var homeGrid: some View {
        VStack(alignment: .leading, spacing: 9) {
            ResourceSectionHeader(title: "更多更新",
                                  detail: "\(homeFeed.count) 条 · \(sources.count) 个站点",
                                  trailing: "全部 ›") {
                path.append(.resourceLatest)
            }
            .padding(.horizontal, PhoneSpacing.page)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2),
                      spacing: 14) {
                ForEach(homeGridEntries) { entry in
                    Button { open(entry) } label: {
                        MobilePosterCard(source: entry.source, item: entry.item)
                    }
                    .buttonStyle(PhonePressStyle())
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    private func freshText(_ item: CatalogItem) -> String? {
        guard let date = item.publishedAt else { return nil }
        let hours = Date().timeIntervalSince(date) / 3_600
        if hours < 1 { return "刚刚" }
        if hours < 24 { return "\(Int(hours)) 小时前" }
        let days = Int(hours / 24)
        if days <= 7 { return "\(days) 天前" }
        return nil
    }

    // MARK: 推荐：按站巡览

    /// 推荐导轨按内容范围过滤：轨里一条都不剩时整条收起。
    private var recommendShownRails: [CinemaRail] {
        guard kindFilter != .all else { return recommendRails }
        return recommendRails.compactMap { rail in
            var copy = rail
            copy.items = rail.items.filter { item in
                item.isGallery(in: rail.source) == (kindFilter == .gallery)
            }
            if copy.items.isEmpty && copy.error == nil { return nil }
            return copy
        }
    }

    private var recommendContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if recommendShownRails.isEmpty && recommendLoading {
                    CinemaRailSkeleton()
                } else if recommendShownRails.isEmpty {
                    PhoneEmptyState(icon: "antenna.radiowaves.left.and.right.slash",
                                    title: recommendRails.isEmpty ? "站点暂时没有回应" : "这个范围没有内容",
                                    message: recommendRails.isEmpty
                                        ? "稍后重新整理一次，或去「全部站点」检查连接。"
                                        : "各站这一批里没有\(kindFilter.rawValue)，换成全部看看。",
                                    actionTitle: recommendRails.isEmpty ? "重新整理" : "看全部") {
                        if recommendRails.isEmpty {
                            Task { await loadRecommendRails(force: true) }
                        } else {
                            kindRaw = ResourceKindFilter.all.rawValue
                        }
                    }
                    .padding(.top, 24)
                } else {
                    ForEach(recommendShownRails) { rail in
                        CinemaRailSection(rail: rail,
                                          isLoading: recommendLoading,
                                          onOpenSource: { path.append(.catalog(rail.source)) },
                                          onOpenItem: { item in
                                              open(ResourceFeedEntry(source: rail.source, item: item))
                                          },
                                          onLoadMore: { loadMoreRecommend(rail) })
                    }
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 28)
        }
        .refreshable { await loadRecommendRails(force: true) }
    }

    // MARK: 站点频道（图集 / 黄果）

    @ViewBuilder
    private var siteChannelContent: some View {
        if let site = selectedSite {
            VStack(spacing: 0) {
                siteChannelHeader(site)
                if !visibleCategories.isEmpty {
                    categoryRail(site)
                }
                MobileCatalogGrid(source: site,
                                  category: selectedCategory,
                                  keyword: "",
                                  path: $path,
                                  onOpen: { item in
                                      open(ResourceFeedEntry(source: site, item: item))
                                  })
                    .id("\(channel.rawValue)|\(site.id.uuidString)|\(categoryID)")
            }
        } else {
            channelEmptyState
        }
    }

    private func siteChannelHeader(_ site: CatalogSource) -> some View {
        VStack(spacing: 6) {
            if channelSites.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(channelSites) { source in
                            PhoneChip(text: source.name,
                                      selected: source.id == site.id,
                                      dot: MobileSourcePalette.color(for: source)) {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.easeOut(duration: 0.18)) {
                                    selectedIDRaw = source.id.uuidString
                                    categoryID = ""
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                }
            }

            HStack(spacing: 8) {
                Text(site.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                ResourceShapeBadge(shape: ResourceSiteShape.detect(categories[site.id] ?? []))
                Spacer(minLength: 0)
                Button {
                    homeSite = site
                } label: {
                    Text("分类 ›")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(Capsule().fill(theme.surface2))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .padding(.bottom, 6)
    }

    private var channelEmptyState: some View {
        PhoneEmptyState(icon: "photo.on.rectangle.angled",
                        title: "还没有图集站",
                        message: "去「全部站点」启用一个，或导入新的资源站配置。",
                        actionTitle: "管理站点") {
            path.append(.resourceSites)
        }
        .padding(.top, 30)
    }

    private func categoryRail(_ site: CatalogSource) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ResourceChip(text: "全部", selected: categoryID.isEmpty) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.easeOut(duration: 0.18)) { categoryID = "" }
                }
                ForEach(visibleCategories.prefix(16)) { category in
                    ResourceChip(text: category.title,
                                 selected: categoryID == category.id) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeOut(duration: 0.18)) {
                            categoryID = categoryID == category.id ? "" : category.id
                        }
                    }
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .padding(.bottom, 6)
    }

    // MARK: 聚合探索（左侧筛选 / 聚合栏目）

    @ViewBuilder
    private func exploreContent(_ term: String) -> some View {
        let entries = exploreShownEntries(term)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                exploreHeader(term, entries: entries)
                if exploreSourceChips(term).count > 1 {
                    exploreSourceRail(term)
                }
                if !relatedTerms(term).isEmpty {
                    relatedRail(term)
                }
                if exploreLoading.contains(term) && entries.isEmpty {
                    PhonePosterSkeletonGrid(rows: 3, columns: 2)
                        .padding(.horizontal, PhoneSpacing.page)
                } else if entries.isEmpty {
                    PhoneEmptyState(icon: "square.stack.3d.up",
                                    title: "「\(term)」暂时没有汇总到内容",
                                    message: "各站的分类与搜索都没有命中，换个词或稍后再试。",
                                    actionTitle: "重新汇总") {
                        Task { await loadExplore(term, force: true) }
                    }
                    .padding(.top, 16)
                } else {
                    posterGrid(entries)
                    MobilePagingFooter(isLoading: explorePaging.contains(term),
                                       hasMore: exploreHasMore[term] ?? false,
                                       doneText: "已汇总全部 \(entries.count) 条",
                                       autoTrigger: false) {
                        loadMoreExplore()
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .refreshable { await loadExplore(term, force: true) }
        .mobileAutoPaging(isEnabled: (exploreHasMore[term] ?? false)
                            && !explorePaging.contains(term)
                            && !exploreLoading.contains(term)) {
            loadMoreExplore()
        }
    }

    private func exploreShownEntries(_ term: String) -> [ResourceFeedEntry] {
        var list = filterByKind(exploreFeeds[term] ?? [])
        if !exploreSourceIDs.isEmpty {
            list = list.filter { exploreSourceIDs.contains($0.source.id) }
        }
        return list
    }

    /// 当前聚合词在各站有多少条：来源筛选只列真的出了结果的站。
    private func exploreSourceChips(_ term: String) -> [(id: UUID, name: String, count: Int)] {
        var names: [UUID: String] = [:]
        var counts: [UUID: Int] = [:]
        var order: [UUID] = []
        for entry in filterByKind(exploreFeeds[term] ?? []) {
            let id = entry.source.id
            if names[id] == nil {
                order.append(id)
                names[id] = entry.source.name
            }
            counts[id, default: 0] += 1
        }
        return order.map { (id: $0, name: names[$0] ?? "", count: counts[$0] ?? 0) }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }

    private func exploreSourceRail(_ term: String) -> some View {
        let chips = exploreSourceChips(term)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ResourceFilterChip(text: "全部站", selected: exploreSourceIDs.isEmpty) {
                    exploreSourceIDs = []
                }
                ForEach(chips, id: \.id) { chip in
                    ResourceFilterChip(text: "\(chip.name) \(chip.count)",
                                       selected: exploreSourceIDs.contains(chip.id)) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if exploreSourceIDs.contains(chip.id) {
                            exploreSourceIDs.remove(chip.id)
                        } else {
                            exploreSourceIDs.insert(chip.id)
                        }
                    }
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    private func exploreHeader(_ term: String, entries: [ResourceFeedEntry]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(term)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(theme.text)
                .lineLimit(1)
            Text(exploreLoading.contains(term)
                 ? "正在跨站汇总…"
                 : "\(entries.count) 条 · \(Set(entries.map(\.source.id)).count) 个站")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text4)
            Spacer(minLength: 0)
            Button {
                addExploreChannel(term)
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                    Text("收进栏目").font(.system(size: 10.5))
                }
                .foregroundStyle(MobileTokens.Color.goldDeep)
            }
            .buttonStyle(.plain)
            Button {
                withAnimation(.easeOut(duration: 0.18)) { exploreTerm = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.text3)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(theme.surface2))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    /// 同一个词在别的站还有哪些相关分类 / 标签：点一下换到那个词继续汇总。
    private func relatedTerms(_ term: String) -> [ResourceAggregateTaxonomy.Item] {
        Array((taxonomy?.related(to: term) ?? []).prefix(10))
    }

    private func relatedRail(_ term: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("相关")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                ForEach(relatedTerms(term)) { item in
                    ResourceChip(text: "\(item.title) \(item.siteCount)", selected: false) {
                        send(item.title)
                    }
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    // MARK: 跨站关键词频道（含自建栏目）

    @ViewBuilder
    private var keywordChannelContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                channelTitleRow
                if !relatedTerms(currentKeyword).isEmpty {
                    relatedRail(currentKeyword)
                }
                if !keywordSourceChips.isEmpty {
                    keywordSourceRail
                }
                if currentKeywordLoading && currentKeywordEntries.isEmpty {
                    PhonePosterSkeletonGrid(rows: 3, columns: 2)
                        .padding(.horizontal, PhoneSpacing.page)
                } else if currentKeywordEntries.isEmpty {
                    PhoneEmptyState(icon: customChannel == nil ? channel.symbol : "magnifyingglass",
                                    title: "「\(currentKeyword)」暂时没有结果",
                                    message: "站点分类与全文搜索都没有命中，换个栏目或稍后再试。",
                                    actionTitle: "重新整理") {
                        Task { await loadKeyword(currentKeyword, force: true) }
                    }
                    .padding(.top, 16)
                } else if keywordFilteredEntries.isEmpty {
                    PhoneEmptyState(icon: "line.3.horizontal.decrease",
                                    title: "这个范围没有内容",
                                    message: "「\(currentKeyword)」的结果里没有\(kindFilter.rawValue)，换成全部看看。",
                                    actionTitle: "看全部") {
                        kindRaw = ResourceKindFilter.all.rawValue
                        keywordSourceFilter = nil
                    }
                    .padding(.top, 16)
                } else {
                    posterGrid(keywordFilteredEntries)
                    MobilePagingFooter(isLoading: keywordPaging.contains(currentKeyword),
                                       hasMore: keywordHasMore[currentKeyword] ?? false,
                                       doneText: "已汇总全部 \(keywordFilteredEntries.count) 条",
                                       autoTrigger: false) {
                        loadMoreKeyword()
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .refreshable {
            keywordSourceFilter = nil
            await loadKeyword(currentKeyword, force: true)
        }
        .mobileAutoPaging(isEnabled: (keywordHasMore[currentKeyword] ?? false)
                            && !keywordPaging.contains(currentKeyword)
                            && !currentKeywordLoading) {
            loadMoreKeyword()
        }
    }

    private var currentKeyword: String { activeKeyword ?? "" }

    private var currentKeywordEntries: [ResourceFeedEntry] { keywordFeeds[currentKeyword] ?? [] }

    private var currentKeywordLoading: Bool { keywordLoading.contains(currentKeyword) }

    /// 先按内容范围筛，再按来源筛：两级筛选都不改变已经拉回来的数据。
    private var keywordFilteredEntries: [ResourceFeedEntry] {
        let base = filterByKind(currentKeywordEntries)
        guard let id = keywordSourceFilter else { return base }
        return base.filter { $0.source.id == id }
    }

    private var keywordSourceChips: [(id: UUID, name: String, count: Int)] {
        var order: [UUID] = []
        var names: [UUID: String] = [:]
        var counts: [UUID: Int] = [:]
        for entry in filterByKind(currentKeywordEntries) {
            let id = entry.source.id
            if names[id] == nil {
                order.append(id)
                names[id] = entry.source.name
            }
            counts[id, default: 0] += 1
        }
        return order.map { (id: $0, name: names[$0] ?? "", count: counts[$0] ?? 0) }
    }

    private var keywordSourceRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ResourceChip(text: "全部站", selected: keywordSourceFilter == nil) {
                    keywordSourceFilter = nil
                }
                ForEach(keywordSourceChips, id: \.id) { chip in
                    ResourceChip(text: "\(chip.name) \(chip.count)",
                                 selected: keywordSourceFilter == chip.id,
                                 tint: theme.text2) {
                        keywordSourceFilter = keywordSourceFilter == chip.id ? nil : chip.id
                    }
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    private var channelTitleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(customChannel ?? channel.rawValue)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(theme.text)
            Text(currentKeywordLoading
                 ? "正在汇总各站…"
                 : "\(keywordFilteredEntries.count) 条 · \(Set(keywordFilteredEntries.map(\.source.id)).count) 个站")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text4)
            Spacer(minLength: 0)
            if customChannel != nil {
                Text("自建")
                    .font(.system(size: 9))
                    .foregroundStyle(MobileTokens.Color.goldDeep)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(Capsule().fill(MobileTokens.Color.goldDeep.opacity(0.12)))
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private func posterGrid(_ entries: [ResourceFeedEntry]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2),
                  spacing: 14) {
            ForEach(entries) { entry in
                Button { open(entry) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        MobilePosterCard(source: entry.source, item: entry.item, showsTitle: false)
                        Text(entry.item.title)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(entry.source.name)
                            .font(.system(size: 9.5))
                            .foregroundStyle(theme.text4)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(PhonePressStyle())
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    // MARK: 厂商 / 精选集

    private var studioShownItems: [ResourceFeedEntry] { filterByKind(studioItems) }
    private var pickShownItems: [ResourceFeedEntry] { filterByKind(pickItems) }

    @ViewBuilder
    private var studioChannelContent: some View {
        if let name = studioSelection {
            channelDetailPage(title: name,
                              detail: studioItemsDetail,
                              entries: studioShownItems,
                              loading: studioItemsLoading,
                              icon: "building.2",
                              isPaging: studioPaging,
                              hasMore: studioHasMore,
                              onLoadMore: { loadMoreStudio() }) {
                studioSelection = nil
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    channelTilesHeader(title: "厂商",
                                       detail: studiosLoading
                                           ? "正在读取各站分类…"
                                           : "\(studioTiles.count) 家 · 来自站点分类")
                    if !studioPreview.isEmpty {
                        ResourcePosterRail(title: "厂商新作",
                                           detail: "跨站最新",
                                           entries: studioPreview,
                                           onOpen: { open($0) })
                    } else if studioPreviewLoading {
                        CinemaRailSkeleton()
                    }
                    if studiosLoading && studioTiles.isEmpty {
                        PhonePosterSkeletonGrid(rows: 2, columns: 2)
                            .padding(.horizontal, PhoneSpacing.page)
                    } else if studioTiles.isEmpty {
                        PhoneEmptyState(icon: "building.2",
                                        title: "暂时没有厂商分类",
                                        message: "当前站点没有厂商 / 片商栏目。",
                                        actionTitle: "重新整理") {
                            Task { await loadStudioTiles(force: true) }
                        }
                        .padding(.top, 16)
                    } else {
                        channelTileGrid(studioTiles) { tile in
                            studioSelection = tile.title
                            Task { await loadStudioItems(tile.title) }
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .refreshable { await loadStudioTiles(force: true) }
        }
    }

    private var studioItemsDetail: String {
        studioItemsLoading
            ? "正在跨站搜索…"
            : "\(studioShownItems.count) 条 · \(Set(studioShownItems.map(\.source.id)).count) 个站"
    }

    @ViewBuilder
    private var picksChannelContent: some View {
        if let title = pickSelection {
            channelDetailPage(title: title,
                              detail: pickItemsLoading
                                  ? "正在汇总同类目…"
                                  : "\(pickShownItems.count) 条 · \(Set(pickShownItems.map(\.source.id)).count) 个站",
                              entries: pickShownItems,
                              loading: pickItemsLoading,
                              icon: "square.stack.3d.up",
                              isPaging: pickPaging,
                              hasMore: pickHasMore,
                              onLoadMore: { loadMorePick() }) {
                pickSelection = nil
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    channelTilesHeader(title: "精选集",
                                       detail: picksLoading
                                           ? "正在读取各站分类…"
                                           : "\(pickTiles.count) 个片单 · 来自站点分类")
                    if !pickPreview.isEmpty {
                        ResourcePosterRail(title: "精选内容",
                                           detail: "跨站最新",
                                           entries: pickPreview,
                                           onOpen: { open($0) })
                    } else if pickPreviewLoading {
                        CinemaRailSkeleton()
                    }
                    if picksLoading && pickTiles.isEmpty {
                        PhonePosterSkeletonGrid(rows: 2, columns: 2)
                            .padding(.horizontal, PhoneSpacing.page)
                    } else if pickTiles.isEmpty {
                        PhoneEmptyState(icon: "square.stack.3d.up",
                                        title: "暂时没有精选分类",
                                        message: "当前站点没有精选 / 专题 / 合集栏目。",
                                        actionTitle: "重新整理") {
                            Task { await loadPickTiles(force: true) }
                        }
                        .padding(.top, 16)
                    } else {
                        channelTileGrid(pickTiles) { tile in
                            pickSelection = tile.title
                            Task { await loadPickItems(tile.title) }
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .refreshable { await loadPickTiles(force: true) }
        }
    }

    private func channelTilesHeader(title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(theme.text)
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text4)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private func channelTileGrid(_ tiles: [ResourceChannelTile],
                                 onTap: @escaping (ResourceChannelTile) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                  spacing: 10) {
            ForEach(tiles) { tile in
                Button { onTap(tile) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tile.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.text)
                            .lineLimit(1)
                        Text(tile.detail)
                            .font(.system(size: 9.5))
                            .foregroundStyle(theme.text4)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 11)
                    .frame(height: 64)
                    .background {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(colors: [MobileTokens.Color.goldDeep.opacity(0.16),
                                                          theme.surface2],
                                                 startPoint: .topLeading,
                                                 endPoint: .bottomTrailing))
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(theme.line, lineWidth: 0.5)
                    }
                }
                .buttonStyle(PhonePressStyle())
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    /// 频道内的二级页：标题 + 返回，内容仍是海报墙，不再叠一层弹窗。
    private func channelDetailPage(title: String,
                                   detail: String?,
                                   entries: [ResourceFeedEntry],
                                   loading: Bool,
                                   icon: String,
                                   isPaging: Bool = false,
                                   hasMore: Bool = false,
                                   onLoadMore: (() -> Void)? = nil,
                                   onBack: @escaping () -> Void) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text(channel.rawValue)
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(theme.text2)
                    .frame(height: 30)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, PhoneSpacing.page)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                    Text(title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    if let detail {
                        Text(detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, PhoneSpacing.page)

                if loading && entries.isEmpty {
                    PhonePosterSkeletonGrid(rows: 3, columns: 2)
                        .padding(.horizontal, PhoneSpacing.page)
                } else if entries.isEmpty {
                    PhoneEmptyState(icon: icon,
                                    title: "暂时没有内容",
                                    message: "站点没有返回「\(title)」的结果。")
                        .padding(.top, 16)
                } else {
                    posterGrid(entries)
                    if let onLoadMore {
                        MobilePagingFooter(isLoading: isPaging,
                                           hasMore: hasMore,
                                           doneText: "已汇总全部 \(entries.count) 条",
                                           autoTrigger: false) {
                            onLoadMore()
                        }
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .mobileAutoPaging(isEnabled: hasMore && !isPaging && !loading) {
            onLoadMore?()
        }
    }

    /// 打开一条：图集进看图页，视频进详情页。
    private func open(_ entry: ResourceFeedEntry) {
        if entry.isGallery {
            galleryEntry = entry
        } else {
            path.append(.detail(entry.source, entry.item))
        }
    }

    private var emptyState: some View {
        PhoneEmptyState(icon: "link.badge.plus",
                        title: "还没有资源站",
                        message: "在 mac 的「网络资源」页导出配置，把 json 导进来就能开始。",
                        actionTitle: "导入 / 管理站点") {
            path.append(.resourceSites)
        }
    }

    // MARK: 左侧筛选（无蒙版，整块盖在底栏之上）

    private var filterCover: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                filterPanel
                    .frame(width: min(352, geo.size.width - 34))
                    .offset(x: drawerIn ? 0 : -420)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.001))
            .ignoresSafeArea()
            .onTapGesture { closeFilter() }
            .simultaneousGesture(
                DragGesture(minimumDistance: 18)
                    .onEnded { value in
                        guard value.translation.width < -60,
                              abs(value.translation.width) > abs(value.translation.height),
                              value.startLocation.x < 26 || value.startLocation.y < 100 else { return }
                        closeFilter()
                    }
            )
            .onAppear {
                drawerIn = false
                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { drawerIn = true }
            }
            .task { await loadTaxonomy() }
            .onDisappear { drawerIn = false }
        }
    }

    private var filterPanel: some View {
        VStack(spacing: 0) {
            panelHeader(title: "筛选", subtitle: "改完即生效，不用再点确认") { closeFilter() }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if channelSites.isEmpty {
                        filterSection("内容范围") {
                            chipCloud(ResourceKindFilter.allCases.map(\.rawValue),
                                      selected: kindFilter.rawValue) { raw in
                                kindRaw = raw
                            }
                        }
                    }

                    if let taxonomy {
                        if !taxonomy.level1.isEmpty {
                            filterSection("一级分类 · \(taxonomy.level1.count)") {
                                exploreChipGrid(taxonomy.level1)
                            }
                        }
                        if !taxonomy.level2.isEmpty {
                            filterSection("二级频道 · \(taxonomy.level2.count)") {
                                exploreChipGrid(taxonomy.level2)
                            }
                        }
                        if !taxonomy.tags.isEmpty {
                            filterSection("热门标签 · \(taxonomy.tags.count)") {
                                exploreChipGrid(taxonomy.tags)
                            }
                        }
                        if !taxonomy.persons.isEmpty {
                            filterSection("女优 · \(taxonomy.persons.count)") {
                                exploreChipGrid(taxonomy.persons)
                            }
                        }
                        if !taxonomy.studios.isEmpty {
                            filterSection("厂商 · \(taxonomy.studios.count)") {
                                exploreChipGrid(taxonomy.studios)
                            }
                        }
                    } else {
                        filterSection("全站聚合") {
                            Text(taxonomyLoading ? "正在汇总各站的一级 / 二级 / 标签…" : "还没有可聚合的分类")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.text4)
                        }
                    }

                    if !channelSites.isEmpty {
                        filterSection("分类桶") {
                            chipCloud(["全部"] + ResourceBucket.allCases
                                .filter { $0 != .nav }
                                .map(\.rawValue),
                                      selected: bucketFilter?.rawValue ?? "全部") { raw in
                                bucketFilter = raw == "全部" ? nil : ResourceBucket(rawValue: raw)
                            }
                        }
                        if !regions.isEmpty {
                            filterSection("地区") {
                                chipCloud(["全部"] + regions,
                                          selected: regionFilter ?? "全部") { raw in
                                    regionFilter = raw == "全部" ? nil : raw
                                }
                            }
                        }
                        filterSection("当前站点") {
                            VStack(spacing: 0) {
                                ForEach(channelSites) { site in
                                    filterSiteRow(site)
                                }
                            }
                            .background(RoundedRectangle(cornerRadius: 12).fill(theme.surface2))
                        }
                    }

                    filterSection("全部站点") {
                        VStack(spacing: 10) {
                            ForEach(CatalogSiteCategory.displayOrder, id: \.self) { kind in
                                let group = sources.filter { $0.kind.siteCategory == kind }
                                if !group.isEmpty {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text("\(kind.title) · \(group.count)")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(theme.text4)
                                        VStack(spacing: 0) {
                                            ForEach(group) { site in
                                                filterSiteRow(site)
                                            }
                                        }
                                        .background(RoundedRectangle(cornerRadius: 12).fill(theme.surface2))
                                    }
                                }
                            }
                        }
                    }

                    filterSection("快捷入口") {
                        HStack(spacing: 8) {
                            quickEntry("标签墙", icon: "tag") {
                                closeFilter()
                                showTagWall = true
                            }
                            quickEntry("女优", icon: "person.2") {
                                closeFilter()
                                selectChannel(key: ResourceChannel.actress.rawValue)
                            }
                        }
                        HStack(spacing: 8) {
                            quickEntry("全站最新", icon: "clock.arrow.circlepath") {
                                closeFilter()
                                path.append(.resourceLatest)
                            }
                            quickEntry("站点管理", icon: "slider.horizontal.3") {
                                closeFilter()
                                path.append(.resourceSites)
                            }
                        }
                    }

                    Button { resetFilters() } label: {
                        Text("重置条件")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.text2)
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(RoundedRectangle(cornerRadius: 12).fill(theme.surface2))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0,
                                   bottomTrailingRadius: 24, topTrailingRadius: 24)
                .fill(theme.bg)
                .shadow(color: .black.opacity(0.16), radius: 24, x: 10, y: 0)
        )
        .ignoresSafeArea(edges: .vertical)
    }

    private func filterSection<Content: View>(_ title: String,
                                              @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.text)
            content()
        }
    }

    private func chipCloud(_ options: [String],
                           selected: String,
                           onPick: @escaping (String) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 6)],
                  alignment: .leading, spacing: 6) {
            ForEach(options, id: \.self) { option in
                ResourceChip(text: option, selected: option == selected) {
                    onPick(option)
                }
            }
        }
    }

    /// 聚合筛选的一枚选项：带「几个站有它」，点一下直接在资源域里跨站汇总。
    private func exploreChipGrid(_ items: [ResourceAggregateTaxonomy.Item]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)],
                  alignment: .leading, spacing: 6) {
            ForEach(items) { item in
                ResourceChip(text: "\(item.title) \(item.siteCount)") {
                    closeFilter()
                    send(item.title)
                }
            }
        }
    }

    private func filterSiteRow(_ site: CatalogSource) -> some View {
        let isOn = !channelSites.isEmpty && selectedSite?.id == site.id
        return Button { pick(site) } label: {
            HStack(spacing: 9) {
                Text(String(site.name.prefix(1)))
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(isOn ? theme.bg : theme.text2)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(isOn ? theme.text : theme.bg))
                VStack(alignment: .leading, spacing: 1) {
                    Text(site.name)
                        .font(.system(size: 12.5))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    Text(subtitle(for: site, kind: site.kind.siteCategory))
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func quickEntry(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 11))
                Text(title).font(.system(size: 11.5))
                Spacer(minLength: 0)
            }
            .foregroundStyle(theme.text2)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10).fill(theme.surface2))
        }
        .buttonStyle(.plain)
    }

    private func pick(_ site: CatalogSource) {
        guard site.isEnabled else { return }
        closeFilter()
        selectedIDRaw = site.id.uuidString
        if site.kind == .huangguo {
            selectChannel(key: ResourceChannel.huangguo.rawValue)
        } else if site.kind.siteCategory == .gallery {
            selectChannel(key: ResourceChannel.gallery.rawValue)
        } else {
            path.append(.catalog(site))
        }
    }

    private func resetFilters() {
        kindRaw = ResourceKindFilter.all.rawValue
        bucketFilter = nil
        regionFilter = nil
        keywordSourceFilter = nil
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    // MARK: 右侧栏目（从右边滑入，与左侧呼应）

    private var channelCover: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                channelPanel
                    .frame(width: min(384, geo.size.width - 26))
                    .offset(x: channelsIn ? 0 : 420)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .background(Color.black.opacity(0.001))
            .ignoresSafeArea()
            .onTapGesture { closeChannels() }
            .simultaneousGesture(
                DragGesture(minimumDistance: 18)
                    .onEnded { value in
                        guard value.translation.width > 60,
                              abs(value.translation.width) > abs(value.translation.height),
                              value.startLocation.x > geo.size.width - 26
                                || value.startLocation.y < 100 else { return }
                        closeChannels()
                    }
            )
            .onAppear {
                channelsIn = false
                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { channelsIn = true }
            }
            .task { await loadTaxonomy() }
            .onDisappear { channelsIn = false }
        }
    }

    private var channelPanel: some View {
        VStack(spacing: 0) {
            panelHeader(title: "全部栏目", subtitle: "点名字切换，✕ 移除，＋ 加入") { closeChannels() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    panelSectionLabel("我的栏目", detail: "\(channelEntries.count) 个 · 顺序即展示顺序")
                    LazyVGrid(columns: channelColumns, spacing: 8) {
                        ForEach(channelEntries, id: \.key) { entry in
                            ZStack(alignment: .topTrailing) {
                                Button {
                                    selectChannel(key: entry.key)
                                    closeChannels()
                                } label: {
                                    channelTile(entry.title, selected: activeChannelKey == entry.key)
                                }
                                .buttonStyle(.plain)

                                if entry.key != ResourceChannel.home.rawValue {
                                    Button {
                                        removeChannel(entry.key)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 7, weight: .bold))
                                            .foregroundStyle(theme.text4)
                                            .frame(width: 15, height: 15)
                                            .background(Circle().fill(theme.bg))
                                    }
                                    .buttonStyle(.plain)
                                    .padding(3)
                                }
                            }
                        }
                    }

                    if !addableChannelEntries.isEmpty {
                        panelSectionLabel("系统栏目", detail: "点＋加进上面的栏目条")
                        LazyVGrid(columns: channelColumns, spacing: 8) {
                            ForEach(addableChannelEntries, id: \.key) { entry in
                                Button {
                                    addChannel(entry.key)
                                } label: {
                                    channelTile(entry.title, dashed: true)
                                        .overlay(alignment: .bottomTrailing) {
                                            Image(systemName: "plus")
                                                .font(.system(size: 8, weight: .bold))
                                                .foregroundStyle(theme.text4)
                                                .padding(5)
                                        }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if let taxonomy {
                        if !taxonomy.level1.isEmpty {
                            taxonomyChannelSection("一级分类",
                                                   items: showAllTaxonomy
                                                       ? taxonomy.level1
                                                       : Array(taxonomy.level1.prefix(8)))
                        }
                        if !taxonomy.level2.isEmpty {
                            taxonomyChannelSection("二级频道",
                                                   items: showAllTaxonomy
                                                       ? taxonomy.level2
                                                       : Array(taxonomy.level2.prefix(10)))
                        }
                        if !taxonomy.tags.isEmpty {
                            taxonomyChannelSection("热门标签",
                                                   items: showAllTaxonomy
                                                       ? taxonomy.tags
                                                       : Array(taxonomy.tags.prefix(10)))
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("一级 / 二级 / 标签共 \(taxonomy.level1.count + taxonomy.level2.count + taxonomy.tags.count) 项")
                                .font(.system(size: 9.5))
                                .foregroundStyle(theme.text4)
                            Spacer(minLength: 0)
                            Button {
                                withAnimation(.easeOut(duration: 0.18)) { showAllTaxonomy.toggle() }
                            } label: {
                                Text(showAllTaxonomy ? "收起" : "展开全部")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(MobileTokens.Color.goldDeep)
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        panelSectionLabel("聚合分类", detail: taxonomyLoading ? "正在汇总各站…" : "暂无")
                    }

                    panelSectionLabel("自建栏目", detail: "输入关键词，跨站汇总成一个栏目")
                    HStack(spacing: 8) {
                        TextField("如：黑丝 / 4K / 写真", text: $newChannelText)
                            .font(.system(size: 12.5))
                            .foregroundStyle(theme.text)
                            .submitLabel(.done)
                            .onSubmit { addCustomChannel() }
                            .padding(.horizontal, 10)
                            .frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 10).fill(theme.surface2))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.line, lineWidth: 0.5))
                        Button { addCustomChannel() } label: {
                            Text("添加")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(theme.bg)
                                .padding(.horizontal, 14)
                                .frame(height: 38)
                                .background(Capsule().fill(theme.text))
                        }
                        .buttonStyle(.plain)
                        .disabled(newChannelText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .opacity(newChannelText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 24, bottomLeadingRadius: 24,
                                   bottomTrailingRadius: 0, topTrailingRadius: 0)
                .fill(theme.bg)
                .shadow(color: .black.opacity(0.16), radius: 24, x: -10, y: 0)
        )
        .ignoresSafeArea(edges: .vertical)
    }

    private var channelColumns: [GridItem] {
        [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]
    }

    private func panelHeader(title: String,
                             subtitle: String,
                             onClose: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(theme.text)
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.text4)
            }
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.text3)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(theme.surface2))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 18)
        .padding(.top, 58)
        .padding(.bottom, 12)
    }

    private func panelSectionLabel(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(theme.text)
            Text(detail)
                .font(.system(size: 9.5))
                .foregroundStyle(theme.text4)
            Spacer(minLength: 0)
        }
    }

    /// 把聚合出来的一级 / 二级 / 标签直接收进栏目条：收过一次的显示对勾。
    private func taxonomyChannelSection(_ title: String,
                                        items: [ResourceAggregateTaxonomy.Item]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            panelSectionLabel(title, detail: "点一下收进栏目条")
            LazyVGrid(columns: channelColumns, spacing: 8) {
                ForEach(items) { item in
                    let key = Self.explorePrefix + item.title
                    let added = savedChannelKeys.contains(key)
                    Button {
                        if added {
                            removeChannel(key)
                        } else {
                            addExploreChannel(item.title)
                        }
                    } label: {
                        channelTile(item.title, selected: added, dashed: !added)
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: added ? "checkmark" : "plus")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(added ? theme.bg : theme.text4)
                                    .padding(5)
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func channelTile(_ title: String, selected: Bool = false, dashed: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? theme.bg : theme.text)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 10).fill(selected ? theme.text : theme.surface2))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(theme.line,
                              style: StrokeStyle(lineWidth: 0.5,
                                                 dash: dashed ? [4, 3] : []))
        }
    }

    private func addChannel(_ key: String) {
        guard !savedChannelKeys.contains(key) else { return }
        saveChannels(savedChannelKeys + [key])
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func removeChannel(_ key: String) {
        var keys = savedChannelKeys
        keys.removeAll { $0 == key }
        if keys.isEmpty { keys = [ResourceChannel.home.rawValue] }
        saveChannels(keys)
        if activeChannelKey == key {
            customChannel = nil
            channel = .home
        }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private func openFilter() {
        drawerIn = false
        showFilterDrawer = true
    }

    private func closeFilter() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.92)) { drawerIn = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { showFilterDrawer = false }
    }

    private func openChannels() {
        channelsIn = false
        showChannelManager = true
    }

    private func closeChannels() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.92)) { channelsIn = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { showChannelManager = false }
    }

    private func subtitle(for site: CatalogSource, kind: CatalogSiteCategory) -> String {
        let count = categories[site.id]?.count
        let ratio = String(format: "%.2f", site.posterRatio)
        if let count, count > 0 {
            return "\(kind.title) · \(count) 个分类 · 比例 \(ratio)"
        }
        return "\(kind.title) · 比例 \(ratio)"
    }

    // MARK: 地区

    /// 只把站点分类里真实出现过的地区词拿出来，不硬编码。
    private var regions: [String] {
        guard let site = selectedSite, let list = categories[site.id] else { return [] }
        let words = ["日本", "国产", "國產", "欧美", "歐美", "韩国", "韓國", "台湾", "台灣", "香港", "大陆", "大陸"]
        var seen = Set<String>()
        var result: [String] = []
        for node in MobileCatalogClient.flatten(list) {
            for word in words where node.title.contains(word) {
                let normalized = word
                    .replacingOccurrences(of: "國產", with: "国产")
                    .replacingOccurrences(of: "歐美", with: "欧美")
                    .replacingOccurrences(of: "韓國", with: "韩国")
                    .replacingOccurrences(of: "台灣", with: "台湾")
                    .replacingOccurrences(of: "大陸", with: "大陆")
                if seen.insert(normalized).inserted { result.append(normalized) }
            }
        }
        return result
    }

    // MARK: 数据

    private func loadCategories(for site: CatalogSource?) async {
        guard let site else { return }
        if categories[site.id] != nil { return }
        if loadingCategoryIDs.contains(site.id) { return }
        loadingCategoryIDs.insert(site.id)
        defer { loadingCategoryIDs.remove(site.id) }

        if let cached = await MobileCatalogClient.cachedCategories(site), !cached.isEmpty {
            categories[site.id] = cached
        }
        if let live = try? await MobileCatalogClient.categories(site), !live.isEmpty {
            categories[site.id] = live
        }
    }

    private func loadFeed(force: Bool = false) async {
        if feedLoading { return }
        if !force && !feed.isEmpty { return }
        feedLoading = true
        defer { feedLoading = false }

        let targets = Array(sources.prefix(8))
        var collected: [ResourceFeedEntry] = []
        var anyMore = false

        await withTaskGroup(of: (CatalogSource, [CatalogItem], Bool)?.self) { group in
            for source in targets {
                group.addTask {
                    guard let page = try? await MobileCatalogClient.home(source, page: 1),
                          !page.items.isEmpty else { return nil }
                    return (source, Array(page.items.prefix(6)), page.hasMore)
                }
            }
            for await result in group {
                guard let (source, items, more) = result else { continue }
                anyMore = anyMore || more
                collected.append(contentsOf: items.map { ResourceFeedEntry(source: source, item: $0) })
            }
        }

        guard !Task.isCancelled else { return }
        feed = merged(collected)
        feedPage = 1
        feedHasMore = anyMore && !feed.isEmpty
    }

    private func loadMoreFeed() {
        guard feedHasMore, !feedPaging, !feedLoading else { return }
        feedPaging = true
        Task {
            defer { feedPaging = false }
            let next = feedPage + 1
            var collected: [ResourceFeedEntry] = []
            var anyMore = false
            await withTaskGroup(of: (CatalogSource, [CatalogItem], Bool)?.self) { group in
                for source in sources.prefix(8) {
                    group.addTask {
                        guard let page = try? await MobileCatalogClient.home(source, page: next),
                              !page.items.isEmpty else { return nil }
                        return (source, Array(page.items.prefix(6)), page.hasMore)
                    }
                }
                for await result in group {
                    guard let (source, items, more) = result else { continue }
                    anyMore = anyMore || more
                    collected.append(contentsOf: items.map { ResourceFeedEntry(source: source, item: $0) })
                }
            }
            guard !Task.isCancelled else { return }
            let known = Set(feed.map(\.id))
            let fresh = merged(collected).filter { !known.contains($0.id) }
            feed.append(contentsOf: fresh)
            feedPage = next
            feedHasMore = anyMore && !fresh.isEmpty
        }
    }

    // MARK: 频道数据

    private func loadChannel() async {
        keywordSourceFilter = nil
        // 关键词 / 自建栏目一进来就把聚合索引热起来：相关词与「收进栏目」都要用。
        if customChannel != nil || channel.keyword != nil {
            Task { await loadTaxonomy() }
        }
        if let term = exploreTerm {
            await loadExplore(term)
            return
        }
        if let keyword = customChannel {
            await loadKeyword(keyword)
            return
        }
        switch channel {
        case .home:
            await loadFeed()
        case .recommend:
            await loadRecommendRails()
        case .gallery:
            categoryID = ""
            await loadCategories(for: selectedSite)
        case .huangguo, .actress, .live:
            // 这几个模块自带数据加载，资源页只负责切栏目。
            break
        case .studio:
            await loadStudioTiles()
        case .picks:
            await loadPickTiles()
        case .fukuri, .tanhua, .contest, .gossip, .aiStar:
            guard let keyword = channel.keyword else { return }
            await loadKeyword(keyword)
        }
    }

    private func loadRecommendRails(force: Bool = false) async {
        let targets = Array(sources.prefix(8))
        guard !targets.isEmpty else {
            recommendRails = []
            recommendLoading = false
            return
        }
        if !force, !recommendRails.isEmpty { return }
        recommendLoading = recommendRails.isEmpty

        // 缓存先铺：切到推荐第一帧就有内容，再逐条等网络替换。
        var cached: [UUID: CinemaRail] = [:]
        for source in targets {
            if let page = await MobileCatalogClient.cachedHome(source, page: 1), !page.items.isEmpty {
                cached[source.id] = CinemaRail(source: source,
                                               items: page.items,
                                               page: page.page,
                                               hasMore: page.hasMore)
            }
        }
        if recommendRails.isEmpty, !cached.isEmpty {
            recommendRails = targets.compactMap { cached[$0.id] }
        }

        let loaded = await withTaskGroup(of: CinemaRail.self) { group -> [CinemaRail] in
            for source in targets {
                group.addTask {
                    do {
                        let page = try await MobileCatalogClient.home(source, page: 1)
                        return CinemaRail(source: source,
                                          items: page.items,
                                          page: page.page,
                                          hasMore: page.hasMore)
                    } catch {
                        return CinemaRail(source: source, error: error.localizedDescription)
                    }
                }
            }
            var result: [CinemaRail] = []
            for await rail in group { result.append(rail) }
            return result
        }
        guard !Task.isCancelled else { return }
        var byID = Dictionary(uniqueKeysWithValues: loaded.map { ($0.source.id, $0) })
        recommendRails = targets.map { source in
            byID.removeValue(forKey: source.id) ?? CinemaRail(source: source)
        }
        recommendLoading = false
    }

    private func loadMoreRecommend(_ rail: CinemaRail) {
        guard rail.hasMore else { return }
        let source = rail.source
        let nextPage = rail.page + 1
        Task {
            guard let page = try? await MobileCatalogClient.home(source, page: nextPage),
                  let index = recommendRails.firstIndex(where: { $0.source.id == source.id })
            else { return }
            let known = Set(recommendRails[index].items.map(\.id))
            let fresh = page.items.filter { !known.contains($0.id) }
            recommendRails[index].items.append(contentsOf: fresh)
            recommendRails[index].page = page.page
            recommendRails[index].hasMore = page.hasMore && !fresh.isEmpty
        }
    }

    private func loadKeyword(_ keyword: String, force: Bool = false) async {
        guard !keyword.isEmpty else { return }
        if !force, keywordFeeds[keyword] != nil { return }
        guard !keywordLoading.contains(keyword) else { return }
        keywordLoading.insert(keyword)
        defer { keywordLoading.remove(keyword) }

        let result = await explorePage(keyword, page: 1)
        guard !Task.isCancelled else { return }
        keywordFeeds[keyword] = result.entries
        keywordPages[keyword] = 1
        keywordHasMore[keyword] = result.hasMore
    }

    /// 关键词频道续页：第 1 页吃分类，后面按全文搜索逐站翻。
    private func loadMoreKeyword() {
        let keyword = currentKeyword
        guard !keyword.isEmpty,
              keywordHasMore[keyword] == true,
              !keywordPaging.contains(keyword),
              !keywordLoading.contains(keyword) else { return }
        keywordPaging.insert(keyword)
        Task {
            defer { keywordPaging.remove(keyword) }
            let next = (keywordPages[keyword] ?? 1) + 1
            let result = await explorePage(keyword, page: next)
            guard currentKeyword == keyword else { return }
            let known = Set((keywordFeeds[keyword] ?? []).map(\.id))
            let fresh = result.entries.filter { !known.contains($0.id) }
            keywordFeeds[keyword] = merged((keywordFeeds[keyword] ?? []) + fresh)
            keywordPages[keyword] = next
            keywordHasMore[keyword] = result.hasMore && !fresh.isEmpty
        }
    }

    // MARK: 聚合探索数据

    private func loadExplore(_ term: String, force: Bool = false) async {
        guard !term.isEmpty else { return }
        if !force, exploreFeeds[term] != nil { return }
        guard !exploreLoading.contains(term) else { return }
        exploreLoading.insert(term)
        defer { exploreLoading.remove(term) }

        let result = await explorePage(term, page: 1)
        guard !Task.isCancelled else { return }
        exploreFeeds[term] = result.entries
        explorePages[term] = 1
        exploreHasMore[term] = result.hasMore
    }

    private func loadMoreExplore() {
        guard let term = exploreTerm,
              exploreHasMore[term] == true,
              !explorePaging.contains(term),
              !exploreLoading.contains(term) else { return }
        explorePaging.insert(term)
        Task {
            defer { explorePaging.remove(term) }
            let next = (explorePages[term] ?? 1) + 1
            let result = await explorePage(term, page: next)
            guard exploreTerm == term else { return }
            let known = Set((exploreFeeds[term] ?? []).map(\.id))
            let fresh = result.entries.filter { !known.contains($0.id) }
            exploreFeeds[term] = merged((exploreFeeds[term] ?? []) + fresh)
            explorePages[term] = next
            exploreHasMore[term] = result.hasMore && !fresh.isEmpty
        }
    }

    /// 一页聚合：分类命中时直接翻这个分类的对应页，没命中才退回全文搜索。
    /// 这样厂商 / 合集这种「站里真有分类」的栏目可以一路翻下去，不会第 2 页就变成搜索。
    private func explorePage(_ term: String,
                             page: Int) async -> (entries: [ResourceFeedEntry], hasMore: Bool) {
        var collected: [ResourceFeedEntry] = []
        var anyMore = false
        await withTaskGroup(of: (CatalogSource, [CatalogItem], Bool)?.self) { group in
            for source in sources.prefix(10) {
                group.addTask {
                    if let hit = await Self.categoryPage(for: source, keyword: term, page: page),
                       !hit.items.isEmpty {
                        return (source, hit.items, hit.hasMore)
                    }
                    guard let result = try? await MobileCatalogClient.search(source,
                                                                             keyword: term,
                                                                             page: page) else {
                        return nil
                    }
                    return (source, Array(result.items.prefix(12)), result.hasMore)
                }
            }
            for await item in group {
                guard let (source, items, more) = item else { continue }
                anyMore = anyMore || more
                collected.append(contentsOf: items.map { ResourceFeedEntry(source: source, item: $0) })
            }
        }
        return (merged(collected), anyMore)
    }

    /// 分类命中：同名 / 相关的分类排前面，取前两条分类的这一页。
    nonisolated private static func categoryPage(for source: CatalogSource,
                                                 keyword: String,
                                                 page: Int) async -> (items: [CatalogItem], hasMore: Bool)? {
        let list: [CatalogCategory]?
        if let cached = await MobileCatalogClient.cachedCategories(source), !cached.isEmpty {
            list = cached
        } else if let live = try? await MobileCatalogClient.categories(source), !live.isEmpty {
            list = live
        } else {
            list = nil
        }
        guard let list else { return nil }

        let keys = ResourceTaxonomy.matchKeys(for: keyword)
        let matches = MobileCatalogClient.flatten(list)
            .filter { node in
                let normalized = ResourceTaxonomy.normalizedTag(node.title)
                return keys.contains { normalized.contains($0) }
            }
            .sorted { lhs, rhs in
                let left = ResourceTaxonomy.normalizedTag(lhs.title)
                let right = ResourceTaxonomy.normalizedTag(rhs.title)
                let leftExact = keys.contains(left)
                let rightExact = keys.contains(right)
                if leftExact != rightExact { return leftExact }
                return (lhs.children ?? []).count > (rhs.children ?? []).count
            }
        guard !matches.isEmpty else { return nil }

        var items: [CatalogItem] = []
        var hasMore = false
        for category in matches.prefix(2) {
            guard let result = try? await MobileCatalogClient.category(source,
                                                                        category: category,
                                                                        sort: .latest,
                                                                        page: page),
                  !result.items.isEmpty else { continue }
            items.append(contentsOf: result.items.prefix(12))
            hasMore = hasMore || result.hasMore
        }
        guard !items.isEmpty else { return nil }
        return (items, hasMore)
    }

    private func loadStudioTiles(force: Bool = false) async {
        if !force, !studioTiles.isEmpty { return }
        studiosLoading = true
        defer { studiosLoading = false }

        let tree = await ResourceTaxonomyLoader.categories(for: sources, limit: 10)
        for (id, list) in tree { categories[id] = list }

        var sites: [String: Set<UUID>] = [:]
        var refs: [String: [(UUID, CatalogCategory)]] = [:]
        for (sourceID, list) in tree {
            for node in MobileCatalogClient.flatten(list) where Self.isStudioCategory(node) {
                let children = node.children ?? []
                if children.isEmpty {
                    guard !Self.isGenericStudioTitle(node.title) else { continue }
                    sites[node.title, default: []].insert(sourceID)
                    refs[node.title, default: []].append((sourceID, node))
                } else {
                    // 「热门厂商 / 全部厂商」这类是分组，真正要点的是里面的片商。
                    for child in children {
                        sites[child.title, default: []].insert(sourceID)
                        refs[child.title, default: []].append((sourceID, child))
                    }
                }
            }
        }
        studioTiles = sites.map { title, ids in
            ResourceChannelTile(title: title,
                                siteCount: ids.count,
                                detail: "\(ids.count) 个站有收录")
        }
        .sorted { $0.siteCount == $1.siteCount ? $0.title < $1.title : $0.siteCount > $1.siteCount }

        studioPreviewLoading = studioPreview.isEmpty
        studioPreview = await previewEntries(refs: refs,
                                             titles: studioTiles.prefix(4).map(\.title))
        studioPreviewLoading = false
    }

    /// 落地页预览：取前几个栏目各自站点的分类首屏，拼成一条真实内容轨。
    /// 每个栏目只打一个站，落地页最多 4 个请求，不会把整站分类都拉一遍。
    private func previewEntries(refs: [String: [(UUID, CatalogCategory)]],
                                titles: [String],
                                perCategory: Int = 4,
                                limit: Int = 16) async -> [ResourceFeedEntry] {
        let byID = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0) })
        var picked: [(CatalogSource, CatalogCategory)] = []
        for title in titles {
            guard let candidates = refs[title],
                  let hit = candidates.first(where: { byID[$0.0] != nil }),
                  let source = byID[hit.0] else { continue }
            picked.append((source, hit.1))
            if picked.count >= 4 { break }
        }
        guard !picked.isEmpty else { return [] }

        var collected: [ResourceFeedEntry] = []
        await withTaskGroup(of: (CatalogSource, [CatalogItem])?.self) { group in
            for (source, category) in picked {
                group.addTask {
                    guard let page = try? await MobileCatalogClient.category(source,
                                                                             category: category,
                                                                             sort: .latest,
                                                                             page: 1),
                          !page.items.isEmpty else { return nil }
                    return (source, Array(page.items.prefix(perCategory)))
                }
            }
            for await item in group {
                guard let (source, items) = item else { continue }
                collected.append(contentsOf: items.map { ResourceFeedEntry(source: source, item: $0) })
            }
        }
        return Array(merged(collected).prefix(limit))
    }

    /// 站点分类里的「厂商 / 片商 / 工作室」栏目。
    nonisolated private static func isStudioCategory(_ node: CatalogCategory) -> Bool {
        let id = node.id.lowercased()
        if id.hasPrefix("studio") || id.hasPrefix("maker") { return true }
        let words = ["厂商", "廠商", "片商", "工作室", "制作商", "製作商", "出品方"]
        return words.contains { node.title.contains($0) }
    }

    /// 分组标题本身不是片商，单独点进去搜不到内容。
    nonisolated private static func isGenericStudioTitle(_ title: String) -> Bool {
        let key = ResourceTaxonomy.normalizedTag(title)
        return ["全部", "热门", "最新", "更多", "厂商", "片商", "工作室",
                "全部厂商", "热门厂商", "厂商列表"].contains(key)
    }

    private func loadStudioItems(_ name: String) async {
        studioItemsLoading = true
        studioItems = []
        studioPage = 1
        studioHasMore = false
        defer { studioItemsLoading = false }
        let result = await explorePage(name, page: 1)
        studioItems = result.entries
        studioPage = 1
        studioHasMore = result.hasMore
    }

    private func loadMoreStudio() {
        guard let name = studioSelection,
              studioHasMore, !studioPaging, !studioItemsLoading else { return }
        studioPaging = true
        Task {
            defer { studioPaging = false }
            let next = studioPage + 1
            let result = await explorePage(name, page: next)
            guard studioSelection == name else { return }
            let known = Set(studioItems.map(\.id))
            let fresh = result.entries.filter { !known.contains($0.id) }
            studioItems = merged(studioItems + fresh)
            studioPage = next
            studioHasMore = result.hasMore && !fresh.isEmpty
        }
    }

    private func loadPickTiles(force: Bool = false) async {
        if !force, !pickTiles.isEmpty { return }
        picksLoading = true
        defer { picksLoading = false }

        let tree = await ResourceTaxonomyLoader.categories(for: sources, limit: 10)
        for (id, list) in tree { categories[id] = list }

        struct Stat {
            var sites: Set<UUID> = []
            var children = 0
        }
        var stats: [String: Stat] = [:]
        var refs: [String: [(UUID, CatalogCategory)]] = [:]
        for (sourceID, list) in tree {
            for node in MobileCatalogClient.flatten(list) {
                let key = ResourceTaxonomy.normalizedTag(node.title)
                guard Self.pickKeywords.contains(where: { key.contains($0) }),
                      !["全部", "首页", "推荐", "最新"].contains(key) else { continue }
                var stat = stats[node.title] ?? Stat()
                stat.sites.insert(sourceID)
                stat.children = max(stat.children, (node.children ?? []).count)
                stats[node.title] = stat
                refs[node.title, default: []].append((sourceID, node))
            }
        }
        pickTiles = stats.map { title, stat in
            ResourceChannelTile(title: title,
                                siteCount: stat.sites.count,
                                detail: "\(stat.sites.count) 个站 · \(stat.children) 个子分类")
        }
        .sorted { $0.siteCount == $1.siteCount ? $0.title < $1.title : $0.siteCount > $1.siteCount }

        // 落地页先铺一条真实内容：前几个片单各取一个站的分类首屏。
        pickPreviewLoading = pickPreview.isEmpty
        pickPreview = await previewEntries(refs: refs,
                                           titles: pickTiles.prefix(4).map(\.title))
        pickPreviewLoading = false
    }

    private func loadPickItems(_ title: String) async {
        pickItemsLoading = true
        pickItems = []
        pickPage = 1
        pickHasMore = false
        defer { pickItemsLoading = false }
        let result = await explorePage(title, page: 1)
        pickItems = result.entries
        pickPage = 1
        pickHasMore = result.hasMore
    }

    private func loadMorePick() {
        guard let title = pickSelection,
              pickHasMore, !pickPaging, !pickItemsLoading else { return }
        pickPaging = true
        Task {
            defer { pickPaging = false }
            let next = pickPage + 1
            let result = await explorePage(title, page: next)
            guard pickSelection == title else { return }
            let known = Set(pickItems.map(\.id))
            let fresh = result.entries.filter { !known.contains($0.id) }
            pickItems = merged(pickItems + fresh)
            pickPage = next
            pickHasMore = result.hasMore && !fresh.isEmpty
        }
    }

    private func searchEntries(keyword: String, perSource: Int) async -> [ResourceFeedEntry] {
        var collected: [ResourceFeedEntry] = []
        await withTaskGroup(of: (CatalogSource, [CatalogItem])?.self) { group in
            for source in sources.prefix(8) {
                group.addTask {
                    guard let page = try? await MobileCatalogClient.search(source, keyword: keyword, page: 1),
                          !page.items.isEmpty else { return nil }
                    return (source, Array(page.items.prefix(perSource)))
                }
            }
            for await result in group {
                guard let (source, list) = result else { continue }
                collected.append(contentsOf: list.map { ResourceFeedEntry(source: source, item: $0) })
            }
        }
        return merged(collected)
    }

    /// 同名去重（保留顺序里的第一条）+ 时间倒序。
    private func merged(_ collected: [ResourceFeedEntry]) -> [ResourceFeedEntry] {
        var seen = Set<String>()
        return collected
            .filter { seen.insert(MobileHotKey.normalize($0.item.title)).inserted }
            .sorted { ($0.item.publishedAt ?? .distantPast) > ($1.item.publishedAt ?? .distantPast) }
    }
}

// MARK: - 站点分类面板

struct ResourceSiteHomeSheet: View {
    let source: CatalogSource
    @Binding var path: [MobileSourceRoute]
    let categories: [CatalogCategory]
    var onPersonIndex: () -> Void = {}
    var onStudio: (String) -> Void = { _ in }

    @Environment(\.phoneTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var sheetPath: [MobileSourceRoute] = []
    @State private var bucket: ResourceBucket?
    @State private var query = ""

    private var shape: ResourceSiteShape { ResourceSiteShape.detect(categories) }

    private var contentCategories: [CatalogCategory] {
        categories.filter { ResourceBucket.of($0) != .nav }
    }

    private var shownCategories: [CatalogCategory] {
        var list = contentCategories
        if let bucket {
            list = list.filter { ResourceBucket.of($0) == bucket }
        }
        let key = query.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty {
            list = list.filter { $0.title.localizedCaseInsensitiveContains(key) }
        }
        return list
    }

    private var usesIndexList: Bool { shownCategories.count > 12 }

    private var groupedCategories: [(String, [CatalogCategory])] {
        Dictionary(grouping: shownCategories) { ResourceTaxonomy.initial($0.title) }
            .map { ($0.key, $0.value.sorted { $0.title < $1.title }) }
            .sorted { $0.0 < $1.0 }
    }

    private var tagNodes: [CatalogCategory] {
        categories.flatMap { node -> [CatalogCategory] in
            if ResourceBucket.of(node) == .attribute {
                return [node] + (node.children ?? [])
            }
            return (node.children ?? []).filter { ResourceBucket.of($0) == .attribute }
        }
    }

    var body: some View {
        NavigationStack(path: $sheetPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    siteCard
                    controlRow
                    if shape == .index {
                        indexBanner
                    }
                    tiles
                    if !tagNodes.isEmpty {
                        tagWall
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(theme.bg)
            .navigationTitle(source.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                }
            }
            .navigationDestination(for: MobileSourceRoute.self) { route in
                switch route {
                case .catalog(let item):
                    MobileCatalogBrowseView(source: item, path: $sheetPath)
                case .detail(let site, let item):
                    MobileCatalogDetailView(source: site, item: item,
                                            onOpenPerson: { sheetPath.append(.person($0)) },
                                            scope: .resource)
                case .person(let name):
                    ResourcePersonWorksPage(name: name, path: $sheetPath)
                case .aggregate(let title):
                    MobileTitleAggregatePage(title: title, path: $sheetPath, scope: .resource)
                default:
                    EmptyView()
                }
            }
        }
    }

    private var siteCard: some View {
        HStack(spacing: 10) {
            Text(String(source.name.prefix(1)))
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(theme.bg)
                .frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 11).fill(theme.text))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(source.name)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(theme.text)
                    ResourceShapeBadge(shape: shape)
                }
                Text("\(source.kind.siteCategory.title) · \(categories.count) 个一级 · 比例 \(String(format: "%.2f", source.posterRatio))")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
            }
            Spacer(minLength: 0)
            Button {
                sheetPath.append(.catalog(source))
            } label: {
                Text("全部内容")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.bg)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Capsule().fill(theme.text))
            }
            .buttonStyle(.plain)
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 14).fill(theme.surface2))
    }

    private var controlRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text4)
                TextField("搜这个站的分类", text: $query)
                    .font(.system(size: 12))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Capsule().fill(theme.surface2))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ResourceChip(text: "全部", selected: bucket == nil) {
                        withAnimation(.easeOut(duration: 0.18)) { bucket = nil }
                    }
                    ForEach(ResourceBucket.allCases.filter { $0 != .nav }, id: \.self) { item in
                        if contentCategories.contains(where: { ResourceBucket.of($0) == item }) {
                            ResourceChip(text: item.rawValue,
                                         selected: bucket == item,
                                         tint: item.tint) {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    bucket = bucket == item ? nil : item
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var indexBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "list.bullet.indent")
                .font(.system(size: 12))
                .foregroundStyle(MobileTokens.Color.accent)
            Text("这个站有分类超过 30 项，用搜索或列表找更快。")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text3)
            Spacer(minLength: 0)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(MobileTokens.Color.accentSoft))
    }

    @ViewBuilder
    private var tiles: some View {
        VStack(alignment: .leading, spacing: 8) {
            ResourceSectionHeader(title: "一级分类",
                                  detail: "\(shownCategories.count) 个")
            if usesIndexList {
                VStack(spacing: 0) {
                    ForEach(groupedCategories, id: \.0) { pair in
                        Text(pair.0)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(theme.text3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                            .padding(.bottom, 4)
                        ForEach(pair.1) { category in
                            Button {
                                open(category)
                            } label: {
                                HStack(spacing: 8) {
                                    Text(category.title)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(theme.text)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    let count = (category.children ?? []).count
                                    if count > 0 {
                                        Text("\(count)")
                                            .font(.system(size: 10))
                                            .foregroundStyle(theme.text4)
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(theme.text4)
                                }
                                .frame(height: 40)
                                .overlay(alignment: .bottom) {
                                    Rectangle().fill(theme.line).frame(height: 0.5)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                          spacing: 8) {
                    ForEach(shownCategories) { category in
                        Button {
                            open(category)
                        } label: {
                            ResourceTile(category: category,
                                         bucket: ResourceBucket.of(category),
                                         shape: shape)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func open(_ category: CatalogCategory) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let bucket = ResourceBucket.of(category)
        let childCount = (category.children ?? []).count
        if bucket == .person, childCount > 20 {
            onPersonIndex()
            return
        }
        if bucket == .studio {
            onStudio(category.title)
            return
        }
        sheetPath.append(.catalog(source))
    }

    private var tagWall: some View {
        VStack(alignment: .leading, spacing: 8) {
            ResourceSectionHeader(title: "标签墙", detail: "\(tagNodes.count) 个")
            FlowChips(items: tagNodes.map(\.title)) { _ in
                sheetPath.append(.catalog(source))
            }
        }
    }
}

// MARK: - 分类磁贴

private struct ResourceTile: View {
    let category: CatalogCategory
    let bucket: ResourceBucket
    let shape: ResourceSiteShape

    @Environment(\.phoneTheme) private var theme

    private var childCount: Int { (category.children ?? []).count }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(gradient: Gradient(colors: [bucket.tint.opacity(0.30), bucket.tint.opacity(0.10)]),
                           startPoint: .topLeading,
                           endPoint: .bottomTrailing)

            VStack(alignment: .leading, spacing: 2) {
                Text(category.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 9))
                    .foregroundStyle(theme.text3)
                    .lineLimit(1)
            }
            .padding(9)
        }
        .frame(height: 72)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .topTrailing) {
            Text(bucket.rawValue)
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(bucket.tint)
                .padding(.horizontal, 4)
                .padding(.vertical, 1.5)
                .background(RoundedRectangle(cornerRadius: 3).fill(theme.bg.opacity(0.75)))
                .padding(6)
        }
    }

    private var subtitle: String {
        if childCount > 0 {
            return "\(childCount) 个子分类"
        }
        return "\(bucket.rawValue) · 直接进列表"
    }
}

// MARK: - iPad 三栏

struct PadResourceStudioView: View {
    @Environment(\.phoneTheme) private var theme
    @State private var store = MobileSourceStore.shared

    @State private var path: [MobileSourceRoute] = []
    @State private var segment: ResourceStudioSegment = .comprehensive
    @State private var siteID: UUID?
    @State private var categories: [CatalogCategory] = []
    @State private var loading = false
    @State private var bucket: ResourceBucket?
    @State private var selectedCategory: CatalogCategory?
    @State private var openCategory: CatalogCategory?
    @State private var query = ""

    private var sources: [CatalogSource] {
        store.sources(for: .catalogResource).filter(\.isEnabled)
    }

    private var sites: [CatalogSource] {
        sources.filter { $0.kind.siteCategory == segment.siteCategory }
    }

    private var site: CatalogSource? {
        if let siteID, let hit = sites.first(where: { $0.id == siteID }) { return hit }
        return sites.first
    }

    private var shape: ResourceSiteShape { ResourceSiteShape.detect(categories) }

    private var shownCategories: [CatalogCategory] {
        var list = categories.filter { ResourceBucket.of($0) != .nav }
        if let bucket { list = list.filter { ResourceBucket.of($0) == bucket } }
        let key = query.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty { list = list.filter { $0.title.localizedCaseInsensitiveContains(key) } }
        return list
    }

    var body: some View {
        NavigationStack(path: $path) {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 218)
                Divider()
                content
                Divider()
                rightRail
                    .frame(width: 292)
            }
            .background(theme.bg)
            .navigationDestination(for: MobileSourceRoute.self) { route in
                switch route {
                case .catalog(let source):
                    MobileCatalogBrowseView(source: source, path: $path)
                case .detail(let source, let item):
                    MobileCatalogDetailView(source: source, item: item,
                                            onOpenPerson: { path.append(.person($0)) },
                                            scope: .resource)
                case .person(let name):
                    ResourcePersonWorksPage(name: name, path: $path)
                case .aggregate(let title):
                    MobileTitleAggregatePage(title: title, path: $path, scope: .resource)
                case .resourceSites:
                    MobileResourceSiteLibraryPage(path: $path)
                case .resourceLatest:
                    MobileResourceLatestPage(path: $path)
                default:
                    EmptyView()
                }
            }
        }
        .task(id: site?.id) { await load() }
        .sheet(item: $openCategory) { category in
            if let site {
                ResourceCategoryGridSheet(source: site, category: category)
                    .environment(\.phoneTheme, theme)
            }
        }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                Text("资源")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 12)
                    .padding(.top, 14)
                    .padding(.bottom, 8)

                ForEach(CatalogSiteCategory.displayOrder, id: \.self) { kind in
                    let group = sources.filter { $0.kind.siteCategory == kind }
                    if !group.isEmpty {
                        Text(kind.title)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.text4)
                            .padding(.horizontal, 12)
                            .padding(.top, 10)
                            .padding(.bottom, 3)
                        ForEach(group) { item in
                            Button {
                                siteID = item.id
                                segment = ResourceStudioSegment.allCases.first { $0.siteCategory == kind } ?? segment
                                selectedCategory = nil
                            } label: {
                                HStack(spacing: 7) {
                                    Circle()
                                        .fill(site?.id == item.id ? MobileTokens.Color.goldDeep : theme.line2)
                                        .frame(width: 5, height: 5)
                                    Text(item.name)
                                        .font(.system(size: 12, weight: site?.id == item.id ? .semibold : .regular))
                                        .foregroundStyle(theme.text)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .background {
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill(site?.id == item.id ? MobileTokens.Color.gold.opacity(0.14) : .clear)
                                        .padding(.horizontal, 6)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.bottom, 16)
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(site?.name ?? segment.rawValue)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(theme.text)
                    ResourceShapeBadge(shape: shape)
                    Spacer(minLength: 0)
                    Text("\(categories.count) 个一级 · 比例 \(String(format: "%.2f", site?.posterRatio ?? 0))")
                        .font(.system(size: 10))
                        .foregroundStyle(theme.text4)
                }

                HStack(spacing: 6) {
                    ResourceChip(text: "全部", selected: bucket == nil) {
                        withAnimation(.easeOut(duration: 0.18)) { bucket = nil }
                    }
                    ForEach(ResourceBucket.allCases.filter { $0 != .nav }, id: \.self) { item in
                        ResourceChip(text: item.rawValue, selected: bucket == item, tint: item.tint) {
                            withAnimation(.easeOut(duration: 0.18)) {
                                bucket = bucket == item ? nil : item
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10))
                            .foregroundStyle(theme.text4)
                        TextField("搜分类", text: $query)
                            .font(.system(size: 11))
                            .textFieldStyle(.plain)
                            .frame(width: 90)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(Capsule().fill(theme.surface2))
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                          spacing: 10) {
                    ForEach(shownCategories) { category in
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) { selectedCategory = category }
                            if (category.children ?? []).isEmpty { openCategory = category }
                        } label: {
                            ResourceTile(category: category,
                                         bucket: ResourceBucket.of(category),
                                         shape: shape)
                            .overlay {
                                if selectedCategory?.id == category.id {
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(MobileTokens.Color.goldDeep, lineWidth: 2)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                if loading {
                    PhoneLoadingHint(title: "正在取分类…", subtitle: site?.name ?? "")
                        .padding(.top, 6)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
        }
    }

    private var rightRail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let selectedCategory {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(selectedCategory.title)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(theme.text)
                        Text("\(selectedCategory.children?.count ?? 0) 个二级")
                            .font(.system(size: 10))
                            .foregroundStyle(theme.text4)
                        Spacer(minLength: 0)
                    }
                    if let children = selectedCategory.children, !children.isEmpty {
                        FlowChips(items: children.map(\.title)) { _ in
                            if let site { path.append(.catalog(site)) }
                        }
                    } else {
                        Text("这个分类没有二级，点下面直接进列表。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text3)
                    }
                    Button {
                        openCategory = selectedCategory
                    } label: {
                        HStack {
                            Text("进入「\(selectedCategory.title)」")
                                .font(.system(size: 12, weight: .semibold))
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .foregroundStyle(theme.bg)
                        .padding(.horizontal, 11)
                        .frame(height: 38)
                        .background(RoundedRectangle(cornerRadius: 10).fill(theme.text))
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("选一个一级分类")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.text)
                    Text("中间是归一后的一级分类；选中后这里列出它的二级，再进列表。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !categories.isEmpty {
                    Divider().padding(.vertical, 2)
                    Text("站点形状")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.text2)
                    ForEach(ResourceBucket.allCases.filter { $0 != .nav }, id: \.self) { item in
                        let count = categories.filter { ResourceBucket.of($0) == item }.count
                        if count > 0 {
                            HStack {
                                Circle().fill(item.tint).frame(width: 6, height: 6)
                                Text(item.rawValue)
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.text3)
                                Spacer(minLength: 0)
                                Text("\(count)")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(theme.text2)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
        }
        .background(theme.bg)
    }

    private func load() async {
        guard let site else {
            categories = []
            return
        }
        if loading { return }
        loading = true
        defer { loading = false }
        if let cached = await MobileCatalogClient.cachedCategories(site), !cached.isEmpty {
            categories = cached
        }
        if let live = try? await MobileCatalogClient.categories(site), !live.isEmpty {
            categories = live
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
#endif

/// 厂商页的入参：只带一个名字，页面自己跨站搜。
struct ResourceStudioTarget: Identifiable {
    let name: String
    var id: String { name }
}
