#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit
import LumaSourceKit

/// 影院页：网盘与在线影院的合集。
/// 顶部只保留「综合 / 电影 / 电视剧 …」一条分类轨，默认综合；
/// 综合按源分导轨（谁接入得多，谁就自然排前面），分类则按源分组的海报墙。
struct PhoneCinemaView: View {
    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @Environment(PhoneChromeModel.self) private var chrome
    @State private var store = MobileSourceStore.shared
    @State private var cloud = MobileCloudStore.shared

    @State private var path: [MobileSourceRoute] = []
    /// 顶部分类与来源记忆在本机：下次进来就是你上次停的那一屏。
    @AppStorage(SettingsKeys.mobileCinemaCategory) private var categoryRaw = PhoneCinemaView.feedKey
    @AppStorage(SettingsKeys.mobileCinemaSource) private var sourceFilterRaw = ""
    /// 站点自己报上来的分类：综合页永远是第一个，其余跟随已接入的源。
    @State private var categoryTitles: [String] = []
    @State private var rails: [CinemaRail] = []
    @State private var sections: [CinemaRail] = []
    @State private var isLoading = false
    @State private var loadToken = UUID()
    /// 跨源搜索：一个入口搜全部已接入的影院源。
    @State private var showSearch = false
    /// 打开搜索页时预填的词（截图与「搜这个词」入口用）。
    @State private var searchSeed = ""
    /// 左侧筛选抽屉与右侧频道面板。
    @State private var showFilterDrawer = false
    @State private var showChannelManager = false
    /// 我的频道：竖线分隔，顺序即展示顺序。
    @AppStorage("luma.cinema.channelList") private var channelListRaw = ""
    /// 抽屉里当前高亮的词（地区 / 类型 / 年份 / 必看）。
    @State private var drawerRegion = "全部"
    @State private var drawerGenre = "全部"
    @State private var drawerYear = "全部"
    @State private var drawerMust: String?
    /// 已接入源真实存在的分类（含二级）：筛选里只留能命中这些分类的词，
    /// 点了一定有结果，不会变成一次无意义的全文搜索。
    @State private var filterCategories: [CatalogCategory] = []
    /// 能真正命中的筛选项：换源时算一次，抽屉每帧渲染只读结果。
    /// 这几个词表以前在 body 里现算，一次要跑几千次分类打分，抽屉滑入动画会明显发卡。
    @State private var filterRegions: [String] = []
    @State private var filterGenres: [String] = []
    @State private var filterBadges: [String] = []
    /// 分类是否已经读过一遍：没读过时不能把「没选项」当成「站点不支持」。
    @State private var filterCategoriesLoaded = false
    /// 编排结果缓存：拖动时 body 每帧重跑，编排不能跟着每帧重算。
    @State private var boards = CinemaBoardCache()
    /// 每个频道最近一次真正联网拉首屏的时间：5 分钟内回来只展示，不再拉。
    @State private var channelSyncedAt: [String: Date] = [:]
    /// 每个频道最后一次停留的时间：远端预取按它排先后。
    @State private var lastChannelVisit: [String: Date] = [:]
    private static let channelFreshWindow: TimeInterval = 300
    /// 抽屉 / 频道面板的滑入动画。
    @State private var drawerIn = false
    @State private var channelsIn = false
    /// 横滑仲裁：手指横向拖动期间（含松手后的极短窗口）不认卡片点击。
    /// 没有这一层，手指刚开始横滑就会先被卡片当成一次点击，详情页抢在前面打开。
    @State private var swipeBlockUntil = Date.distantPast
    /// 跟手换页：拖动时整屏跟着手指位移，松手后再滑出 / 回弹。
    @State private var pageDrag: CGFloat = 0
    /// 正在滑入的邻频道：键是频道名，数据是预取好的首屏导轨。
    @State private var neighborKey: String?
    @State private var neighborRails: [CinemaRail] = []
    /// 每个频道首屏导轨的内存缓存：切过去第一帧就有内容，不再等网络。
    @State private var channelCache: [String: [CinemaRail]] = [:]
    /// 正在预取中的频道，避免同一条重复请求。
    @State private var channelLoading: Set<String> = []
    /// 调试录像：只自动滑一次。
    @State private var devSwiped = false
    /// 调试直达：首屏找不到目标片时，只按片名搜一次。
    @State private var devSearched = false
    /// 已应用的条件：只有点「完成」才从草稿拷过来，页面按它刷新。
    @State private var appliedRegion = "全部"
    @State private var appliedGenre = "全部"
    @State private var appliedYear = "全部"
    @State private var appliedMust: String?
    @State private var filterResults: [ResourceFeedEntry] = []
    /// 结果口径一行字：几个源、命中了几个分类、合并掉多少重复。
    @State private var filterStat = ""
    @State private var filterLoading = false
    /// 正在续页的源：同一条源同一时间只发一次，滑到底不会重复请求。
    @State private var pagingSources: Set<UUID> = []
    /// 分类墙的排序：默认「最新更新」，可切成按 TMDB 上映日期。
    @AppStorage(SettingsKeys.mobileCinemaSort) private var sortRaw = "latest"
    @State private var isEnriching = false
    @State private var releaseDates = MobileReleaseDates.shared
    /// 首页热播 / 豆瓣 / TMDB 的榜单缓存。
    @State private var hotStore = MobileHotStore.shared
    /// 本机搜索历史：热搜栏与猜你喜欢都要用。
    @State private var searchHistory = MobileSearchHistory.shared(for: .cinema)
    /// 续看：取本机最近 6 条，导轨里找不到的会跳过。
    @State private var resumeItems: [CatalogProgress] = []
    /// 当前轮播到哪一张；手指按住时暂停自动轮播。
    @State private var heroSelection: String?
    @State private var heroTouching = false
    /// 轮播是否已经滚出顶栏：滚出去以后顶栏交还给主题色（浅色 / 深色都跟系统）。
    @State private var heroScrolled = false
    /// 当前轮播封面的主色：页面用它铺一层同色氛围，轮播和下面是同一个色场。
    @State private var heroAmbient: Color?
    /// 首页排版：默认紧凑。
    @AppStorage(SettingsKeys.mobileCinemaDensity) private var densityRaw = "compact"
    /// 轮播卡异步抽到的视频帧；拿不到就继续用海报兜底。
    @State private var previewFrames: [String: [UIImage]] = [:]
    @State private var previewTick = 0
    /// 「换一换」的轮转次数，按栏目分别记。
    @State private var shuffleSeeds: [MobileCinemaRailKind: Int] = [:]
    /// 短剧题材；切走不记忆，回到短剧先看「全部」。
    @State private var shortTopic: ShortTopic = .all
    /// 频道页点中的「近 7 天」某一天：只留那天更新的片，点第二次清除。
    @State private var heatDay: Date?

    /// 短剧题材：站点没有「短剧」分类时，用这些词做跨源搜索兜底。
    private enum ShortTopic: String, CaseIterable, Identifiable {
        case all = "全部"
        case reverse = "逆袭"
        case sweet = "甜宠"
        case mystery = "悬疑"
        case costume = "古装"
        case war = "战神"
        case family = "家庭"

        var id: String { rawValue }
        /// 搜索用的词：全部时直接搜「短剧」。
        var keyword: String { self == .all ? "短剧" : rawValue }
    }

    private enum CinemaSortMode: String, CaseIterable, Identifiable {
        case latest
        case release

        var id: String { rawValue }
        var title: String {
            switch self {
            case .latest: return "最新更新"
            case .release: return "按上映"
            }
        }
    }

    private var sortMode: CinemaSortMode { CinemaSortMode(rawValue: sortRaw) ?? .latest }

    /// 推荐页（原来的综合首页）：跨源导轨，不分站点分类。
    static let allTitle = "综合"
    /// 短剧分类的内部键：频道条上不再单列，源自带「短剧」分类时仍然用它分栏。
    static let shortPlayTitle = "短剧"

    /// 首页信息流在频道条里的内部键：不是站点分类，也不是「推荐」。
    static let feedKey = "__feed"
    static let feedTitle = "首页"
    /// 统一顶栏的占位高度：按钮 36pt + 上下留白，内容从这里往下开始。
    static let chromeHeight: CGFloat = 46

    /// 固定频道：不能删，永远按这个顺序排在最前（首页由 feedKey 固定在最前）。
    static let pinnedChannels = ["推荐", "电视剧", "电影", "短剧", "综艺"]
    /// 频道面板里可以补充的频道。默认只展示上面这几档，其余等用户自己加。
    static let extraChannels = ["动漫", "纪录片", "少儿", "体育", "演唱会", "知识", "音乐", "资讯", "游戏", "AI短剧", "人文", "生活"]
    /// 特色频道：点了直接用这个词搜全站。
    static let specialChannels: [(String, String)] = [
        ("4K 专区", "4K"), ("系列片", "系列"), ("演员合集", "合集"),
        ("获奖片单", "获奖"), ("冷门佳片", "冷门")
    ]

    private var cinemaSources: [CatalogSource] {
        store.sources(for: .networkCinema)
    }

    /// 上次选的分类 / 来源；源被删掉时自动回落到「综合」。
    private var category: String {
        get { categoryRaw.isEmpty ? Self.allTitle : categoryRaw }
        nonmutating set { categoryRaw = newValue }
    }

    private var isAllCategory: Bool { category == Self.allTitle }
    /// 短剧单独一档：3:4 竖卡两列，和横屏剧区分开。
    private var isShortCategory: Bool { category == Self.shortPlayTitle }

    /// 一级分类轨：首页（全屏竖滑）→ 推荐（轮播 + 栏目）→ 我的频道。
    /// 站点自带分类不再自动接在后面：想看的在「全部频道」里加进来。
    private var categoryOptions: [String] {
        var list: [String] = [Self.feedKey, Self.allTitle]
        for title in savedChannels {
            let raw = internalCategory(title)
            if raw != Self.feedKey, !list.contains(raw) { list.append(raw) }
        }
        return list
    }

    /// 我的频道（展示名）：固定项永远在最前，其余按存下来的顺序。
    private var savedChannels: [String] {
        let parts = channelListRaw
            .split(separator: "|")
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let source = parts.isEmpty ? Self.pinnedChannels : parts
        var list = Self.pinnedChannels
        for name in source where !list.contains(name) {
            list.append(name)
        }
        return list
    }

    private func internalCategory(_ title: String) -> String {
        // 频道条上的「首页」是竖滑流；历史版本的「首页 / 综合」都算推荐页。
        if title == Self.feedTitle || title == "竖滑" { return Self.feedKey }
        return title == "推荐" || title == "综合" ? Self.allTitle : title
    }

    private func saveChannels(_ list: [String]) {
        channelListRaw = list.joined(separator: "|")
    }

    /// 频道条上的显示名：竖滑流叫「首页」，跨源导轨页叫「推荐」。
    private func railTitle(_ raw: String) -> String {
        if raw == Self.feedKey { return Self.feedTitle }
        return raw == Self.allTitle ? "推荐" : raw
    }

    /// 首页信息流：整页换成全屏竖滑，不再显示搜索栏与频道条。
    private var isFeedCategory: Bool { category == Self.feedKey }

    /// 首页、推荐、有轮播的频道页都把画面铺到状态栏后面：状态栏得用白字，否则浅色模式下黑压黑。
    /// 详情页是 push 上来的独立一页，按页面自己的浅底走，不跟着白字。
    private var wantsLightStatusBar: Bool {
        guard path.isEmpty, !hasAppliedFilters else { return false }
        if isFeedCategory { return true }
        return heroAtTop
    }

    /// 顶部现在是不是压在图 / 图占位上：滚出轮播以后交还给主题色，浅色深色都不会顶一条黑。
    private var heroAtTop: Bool {
        guard !heroScrolled else { return false }
        return isAllCategory ? homeShowsHero : channelShowsHero
    }

    /// 推荐页顶部有图（或正在加载的占位）。
    private var homeShowsHero: Bool {
        homeHeroExists || (isLoading && !enabledSources.isEmpty)
    }

    /// 分类页顶部有图（或正在加载的占位）。
    private var channelShowsHero: Bool {
        channelHeroExists || isLoading
    }

    /// 推荐页有没有轮播：没有时页面是浅底，状态栏不能转白。
    private var homeHeroExists: Bool {
        !boards.board(homeBoardKey) { homeBoard }.hero.isEmpty
    }

    /// 整屏压着视频的首页：底部胶囊也得转深色，不然浅色玻璃 + 灰字在暗画面上糊成一片。
    private var wantsDarkTabBar: Bool {
        path.isEmpty && isFeedCategory
    }

    /// 顶部状态栏与底部胶囊的颜色诉求一起交给根视图：只有它那一层改得动窗口样式。
    private func syncChrome() {
        chrome.lightStatusBar = wantsLightStatusBar
        chrome.darkTabBar = wantsDarkTabBar
    }

    /// 当前分类页顶部有没有整屏轮播：有才铺到状态栏后面。
    private var channelHeroExists: Bool {
        let kind = channelKind ?? .generic
        return !boards.board(channelBoardKey(kind)) { channelHome(kind) }.focus.isEmpty
    }

    /// 真实状态栏高度：内容要铺到屏幕顶端，空态又得让出这一截。
    /// GeometryReader 在安全区已被消费时读到的是 0，只能直接问窗口。
    static var topSafeInset: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }?.safeAreaInsets.top ?? 47
    }

    /// 封面主色：有源走源封面缓存，豆瓣 / TMDB 这类外链走通用取图。
    @MainActor
    static func ambientColor(for card: MobileCinemaCard?) async -> Color? {
        guard let card, !card.posterURL.isEmpty else { return nil }
        if let source = card.source {
            return await MobileArtworkCache.shared
                .averageColor(for: source, urlString: card.posterURL)
                .map(Color.init(uiColor:))
        }
        return await MobileArtworkCache.shared
            .averageColor(forURL: card.posterURL)
            .map(Color.init(uiColor:))
    }

    private var sourceFilter: UUID? {
        get {
            guard let id = UUID(uuidString: sourceFilterRaw),
                  cinemaSources.contains(where: { $0.id == id }) else { return nil }
            return id
        }
        nonmutating set { sourceFilterRaw = newValue?.uuidString ?? "" }
    }

    private var enabledSources: [CatalogSource] {
        cinemaSources.filter(\.isEnabled)
    }

    /// 搜索范围与资源页对齐：全部站点，以及在某个来源下进来时多一个「本站」。
    private var searchScopes: [MobileSearchScope] {
        var list: [MobileSearchScope] = []
        func add(_ title: String, _ sources: [CatalogSource]) {
            guard !sources.isEmpty else { return }
            let scope = MobileSearchScope(title: title, sources: sources)
            guard !list.contains(where: { $0.key == scope.key }) else { return }
            list.append(scope)
        }
        add("全部站点", enabledSources)
        if let id = sourceFilter,
           let site = enabledSources.first(where: { $0.id == id }) {
            add("本站 · \(site.name)", [site])
        }
        return list
    }

    private var sourcesKey: String {
        cinemaSources.map { "\($0.id.uuidString)\($0.isEnabled ? "1" : "0")" }.joined(separator: ",")
    }

    private var reloadKey: String {
        "\(category)|\(sourceFilter?.uuidString ?? "all")|\(sourcesKey)|\(cloud.accounts.count)|\(isShortCategory ? shortTopic.rawValue : "")"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                // 换频道时露出来的是隔壁频道本人：跟着手指一起走，不再有文字路标。
                if let neighborKey {
                    CinemaChannelPreview(category: neighborKey,
                                         channels: categoryOptions.map { ($0, railTitle($0)) },
                                         rails: neighborRails,
                                         home: previewHome,
                                         channelHome: previewChannelHome,
                                         channelKind: previewChannelKind,
                                         isAll: neighborKey == Self.allTitle,
                                         isFeed: neighborKey == Self.feedKey)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .offset(x: neighborOffset)
                        .allowsHitTesting(false)
                }

                ZStack {
                    if isFeedCategory {
                    // 首页：全屏竖滑，顶部完全穿透；搜索走影院已有的搜索页。
                    PhoneFeedView(channels: categoryOptions.map { ($0, railTitle($0)) },
                                  onSelectChannel: { raw in
                                      selectCategory(raw)
                                  },
                                  onOpenSearch: {
                                       searchSeed = ""
                                       showSearch = true
                                   },
                                   onOpenChannels: {
                                       showChannelManager = true
                                   })
                } else if hasAppliedFilters {
                    // 筛选态：顶栏浮在结果上，结果区独立滚。
                    ZStack(alignment: .top) {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: Self.chromeHeight)
                            filteredContent
                        }
                        cinemaTopBar()
                    }
                } else if isAllCategory {
                    // 推荐：顶栏浮在轮播图上，图从状态栏下沿一直铺到底。
                    ZStack(alignment: .top) {
                        cinemaHome
                        cinemaTopBar(onImage: heroAtTop)
                    }
                } else {
                    // 分类页：首屏大轮播铺到状态栏后面，顶栏压在图上；
                    // 没有轮播的频道按真实状态栏高度让位，不会先露一条白底再跳上去。
                    ZStack(alignment: .top) {
                        content
                        cinemaTopBar(onImage: heroAtTop)
                    }
                }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // 整屏压着视频 / 轮播图的页面：状态栏转白字；首页连底栏一起转深。
                .onAppear { syncChrome() }
                .onChange(of: wantsLightStatusBar) { _, _ in syncChrome() }
                .onChange(of: wantsDarkTabBar) { _, _ in syncChrome() }
                // 跟手换频道：整屏（含顶栏）跟着手指左右走，松手再滑出 / 回弹。
                .offset(x: pageDrag)
                .simultaneousGesture(channelSwipe)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(theme.bg)
            .navigationBarHidden(true)
            // 首页点「详情」：由这里接住，push 进同一个影院导航栈。
            .onReceive(NotificationCenter.default.publisher(for: .lumaFeedOpenDetail)) { note in
                guard let source = note.userInfo?["source"] as? CatalogSource,
                      let item = note.userInfo?["item"] as? CatalogItem else { return }
                path.append(.detail(source, item))
            }
            // 底部页签切换：离开影院时收掉 push 的详情页（免得切回来还停在详情），
            // 回到影院时固定落在首页。
            .onReceive(NotificationCenter.default.publisher(for: .lumaPhoneTabChanged)) { note in
                let from = note.userInfo?["from"] as? String
                let to = note.userInfo?["to"] as? String
                if from == PhoneTab.cinema.rawValue, to != PhoneTab.cinema.rawValue {
                    path.removeAll()
                }
                if to == PhoneTab.cinema.rawValue, category != Self.feedKey {
                    category = Self.feedKey
                }
            }
            .navigationDestination(for: MobileSourceRoute.self) { route in
                switch route {
                case .catalog(let source):
                    MobileCatalogBrowseView(source: source, path: $path)
                case .detail(let source, let item):
                    MobileCatalogDetailView(source: source, item: item,
                                            onOpenPerson: { path.append(.person($0)) },
                                            scope: .cinema)
                case .cloudAccount(let account):
                    MobileCloudBrowseView(account: account)
                case .cinemaSources:
                    CinemaSourcesPage(path: $path)
                case .person(let name):
                    MobilePersonPage(name: name, path: $path)
                case .aggregate(let title):
                    MobileTitleAggregatePage(title: title, path: $path, scope: .cinema)
                case .resourceLatest:
                    MobileResourceLatestPage(path: $path)
                case .television, .tvSources, .resourceSites:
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
        .fullScreenCover(isPresented: $showSearch) {
            MobileGlobalSearchView(sources: enabledSources,
                                   scopes: searchScopes,
                                   initialKeyword: searchSeed,
                                   scope: .cinema)
                .environment(\.phoneTheme, theme)
        }
        // 分类轨跟着源走：源增减时补拉一次站点分类，不必每次切分类都请求。
        .task(id: sourcesKey) {
            // 源有增减：手上的首屏不再算「刚拉过」，下次进频道重新拉。
            channelSyncedAt.removeAll()
            await refreshCategoryTitles()
            if hasAppliedFilters { await loadFiltered() }
        }
        // 豆瓣 / TMDB 榜单：先出缓存，网络回来再换；TMDB 只等 2 秒。
        .task {
            await MobileHotStore.shared.loadIfNeeded()
        }
        .task(id: reloadKey) {
            await reload()
            // 这一档的数据进了缓存，左右两档顺手预取：横滑时第一帧就是真实页面。
            rememberCurrentChannel()
            prefetchNeighbors()
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_PROGRESS=1 造两条续看记录
            seedDevProgressIfNeeded()
            openDevCinemaItemIfNeeded()
            openDevPersonIfNeeded()
            openDevAggregateIfNeeded()
            // 录像用：SIMCTL_CHILD_LUMA_DEV_CINEMA_SWIPE=1 延迟一秒自动左滑一档。
            if ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_SWIPE"] == "1", !devSwiped {
                devSwiped = true
                try? await Task.sleep(for: .seconds(1.2))
                slideToChannel(1)
            }
            #endif
        }
        #if DEBUG
        // 导轨是异步铺进来的：条数变化时再试一次，截图与冒烟才稳定。
        .onChange(of: rails.count) { _, _ in
            openDevCinemaItemIfNeeded()
            seedDevProgressIfNeeded()
        }
        .onChange(of: sections.count) { _, _ in seedDevProgressIfNeeded() }
        #endif
        .task {
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_SOURCES=1
            if ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_SOURCES"] == "1",
               path.isEmpty {
                path.append(.cinemaSources)
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_CATEGORY=电影
            if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_CATEGORY"], !raw.isEmpty {
                category = raw
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_SOURCE=1 先选中第一个来源；也可以直接写站点名。
            if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_SOURCE"], !raw.isEmpty {
                if raw == "1" {
                    sourceFilter = enabledSources.first?.id
                } else if let hit = enabledSources.first(where: { $0.name.contains(raw) }) {
                    sourceFilter = hit.id
                }
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_SEARCH=悬疑 直接开全库搜索
            if let query = ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_SEARCH"],
               !query.isEmpty {
                searchSeed = query == "1" ? "" : query
                showSearch = true
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_APPLY=悬疑 或 悬疑,2024 直接应用条件
            if let word = ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_APPLY"], !word.isEmpty {
                for token in word.split(separator: ",").map(String.init) where !token.isEmpty {
                    if token.range(of: #"^\d{4}$"#, options: .regularExpression) != nil {
                        drawerYear = token
                        appliedYear = token
                    } else {
                        drawerGenre = token
                        appliedGenre = token
                    }
                }
                Task { await loadFiltered() }
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_DRAWER=1 打开左侧筛选
            if ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_DRAWER"] == "1" {
                showFilterDrawer = true
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_CHANNELS=1 打开频道面板
            if ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_CHANNELS"] == "1" {
                showChannelManager = true
            }
            #endif
        }
    }

    #if DEBUG
    /// 截图用：给「观看足迹」造两条续看记录；导轨是异步铺进来的，条数变化时再补一次。
    private func seedDevProgressIfNeeded() {
        guard ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_PROGRESS"] == "1",
              MobileProgressStore.shared.recent(limit: 1).isEmpty else { return }
        let picks = (rails.map { ($0.source, $0.items) } + sections.map { ($0.source, $0.items) })
            .flatMap { source, items in items.prefix(2).map { (source, $0) } }
            .prefix(2)
        for (source, item) in picks {
            MobileProgressStore.shared.save(sourceID: source.id,
                                            itemID: item.id,
                                            episode: 3,
                                            seconds: 1_260,
                                            duration: 2_700,
                                            title: item.title,
                                            coverURL: item.coverURL)
        }
    }
    #endif

    // MARK: - 调试入口

    #if DEBUG
    /// 截图用：`SIMCTL_CHILD_LUMA_DEV_CINEMA_ITEM=片名` 直接打开详情。
    private func openDevCinemaItemIfNeeded() {
        guard path.isEmpty,
              let wanted = ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_ITEM"] else { return }
        // 综合页看导轨，选了分类后内容在 sections 里：两处都找一遍。
        // 截图指定了站点名时只在这条源里找，别被别的源先命中。
        let pinned = ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_SOURCE"] ?? ""
        let pool: [CatalogSource]
        if pinned.isEmpty || pinned == "1" {
            pool = enabledSources
        } else {
            pool = enabledSources.filter { $0.name.contains(pinned) }
        }
        let poolIDs = Set(pool.map(\.id))
        for rail in rails + sections where poolIDs.contains(rail.source.id) {
            if let item = rail.items.first(where: { $0.title.contains(wanted) }) {
                path.append(.detail(rail.source, item))
                return
            }
        }
        // 首屏没有这部片（比如排在站点第 5 页）时按片名搜一次，截图与冒烟不必手动翻页。
        guard !devSearched else { return }
        devSearched = true
        Task {
            for source in pool {
                guard let page = try? await MobileCatalogClient.search(source,
                                                                       keyword: wanted,
                                                                       page: 1),
                      let hit = page.items.first(where: { $0.title.contains(wanted) })
                else { continue }
                guard path.isEmpty else { return }
                path.append(.detail(source, hit))
                return
            }
        }
    }

    /// 截图用：`SIMCTL_CHILD_LUMA_DEV_PERSON=演员名` 直接打开演员页。
    private func openDevPersonIfNeeded() {
        guard path.isEmpty,
              let name = ProcessInfo.processInfo.environment["LUMA_DEV_PERSON"],
              !name.isEmpty else { return }
        path.append(.person(name))
    }

    /// 截图用：`SIMCTL_CHILD_LUMA_DEV_AGGREGATE=片名` 直接打开作品聚合页。
    private func openDevAggregateIfNeeded() {
        guard path.isEmpty,
              let title = ProcessInfo.processInfo.environment["LUMA_DEV_AGGREGATE"],
              !title.isEmpty else { return }
        path.append(.aggregate(title))
    }
    #endif

    // MARK: - 筛选

    /// 统一顶栏：左 `≡`、中间频道、右「搜索 + 竖向三点」，压在当前页内容上。
    /// 首页竖滑流用的是同一个组件，只是文字转白。
    private func cinemaTopBar(onImage: Bool = false) -> some View {
        PhoneCinemaTopBar(channels: categoryOptions.map { ($0, railTitle($0)) },
                          activeKey: category,
                          onImage: onImage,
                          onMenu: {
                              UIImpactFeedbackGenerator(style: .light).impactOccurred()
                              openFilter()
                          },
                          onSelectChannel: { raw in
                              selectCategory(raw)
                          },
                          onSearch: { showSearch = true },
                          onMore: {
                              UIImpactFeedbackGenerator(style: .light).impactOccurred()
                              openChannels()
                          })
    }

    // MARK: - 左侧筛选（无蒙版，整块盖在 tab 栏之上）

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
                        let dx = value.translation.width
                        let dy = value.translation.height
                        guard dx < -60, abs(dx) > abs(dy) else { return }
                        // 只有从面板左边缘或顶部标题区起手的左滑才关闭：
                        // 年份时间轴、来源卡片这些横向滚动不该顺手把面板带走。
                        guard value.startLocation.x < 26 || value.startLocation.y < 100 else { return }
                        closeFilter()
                    }
            )
            .onAppear {
                drawerIn = false
                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { drawerIn = true }
            }
            .task {
                // 刚启动就打开抽屉时分类可能还没回来：补拉一次，再对一遍旧条件。
                if !filterCategoriesLoaded { await refreshCategoryTitles() }
                sanitizeFilterSelection()
            }
            .onDisappear { drawerIn = false }
        }
    }

    private var filterPanel: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("筛选")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(theme.text)
                    Text("选好条件后点完成，页面按条件刷新")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                }
                Spacer(minLength: 0)
                Button {
                    closeFilter()
                } label: {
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

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    comboCard

                    // 只列站点真有分类的组：没词可选的整组不出现，序号跟着重排。
                    if regionOptions.count > 1 {
                        filterSection(sectionIndex("地区"), "地区") {
                            // 选项来自共享词表，且已跟已接入源的分类对过一遍。
                            chipCloud(regionOptions, selected: drawerRegion) { picked in
                                drawerRegion = picked
                            }
                        }
                    }

                    if genreOptions.count > 1 {
                        filterSection(sectionIndex("类型"), "类型") {
                            chipCloud(genreOptions, selected: drawerGenre) { picked in
                                drawerGenre = picked
                            }
                        }
                    }

                    if yearOptions.count > 1 {
                        filterSection(sectionIndex("年份"), "年份") {
                            yearTimeline
                        }
                    }

                    if badgeOptions.count > 1 {
                        filterSection(sectionIndex("必看 / 资费"), "必看 / 资费") {
                            chipCloud(badgeOptions, selected: drawerMust ?? "全部") { picked in
                                drawerMust = picked == "全部" ? nil : picked
                            }
                        }
                    }

                    filterSection(sectionIndex("来源"), "来源") {
                        sourceSection
                    }

                    filterSection(sectionIndex("排序"), "排序") {
                        chipCloud(["最新更新", "按上映"], selected: sortMode.title) { picked in
                            sortRaw = picked == "按上映" ? CinemaSortMode.release.rawValue : CinemaSortMode.latest.rawValue
                        }
                    }

                    if !filterCategoriesLoaded {
                        Text("正在读取各源的分类…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                    } else if regionOptions.count <= 1, genreOptions.count <= 1,
                              yearOptions.count <= 1, badgeOptions.count <= 1 {
                        Text("已接入的源没有提供地区 / 类型 / 年份对应的分类，这里只按来源和排序筛。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }

            HStack(spacing: 10) {
                Button {
                    resetFilters()
                } label: {
                    Text("重置")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.text2)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12).fill(theme.surface2))
                }
                .buttonStyle(.plain)

                Button {
                    applyFilters()
                } label: {
                    HStack(spacing: 6) {
                        Text("完成")
                        Text("· \(activeFilterCount)")
                            .foregroundStyle(theme.bg.opacity(0.55))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.bg)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 12).fill(theme.text))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 30)
        }
        .frame(maxHeight: .infinity)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0,
                                   bottomTrailingRadius: 24, topTrailingRadius: 24)
                .fill(theme.bg)
                .shadow(color: .black.opacity(0.16), radius: 24, x: 10, y: 0)
        )
        .ignoresSafeArea(edges: .vertical)
    }

    /// 顶部「当前组合」：把这次筛选的路径摊开，看得见它由哪几个词组成。
    private var comboCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Circle().fill(MobileTokens.Color.goldDeep).frame(width: 5, height: 5)
                Text("当前组合")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.text3)
                Spacer(minLength: 0)
                Text("\(activeFilterCount) 项")
                    .font(.system(size: 9))
                    .foregroundStyle(theme.text4)
            }
            if activeFilterCount == 0 && sourceFilter == nil {
                Text("还没选条件。选一项再点完成，页面会按条件刷新。")
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.text4)
            } else {
                HStack(spacing: 5) {
                    if drawerRegion != "全部" { comboTag(drawerRegion) }
                    if drawerGenre != "全部" { comboChevron; comboTag(drawerGenre) }
                    if drawerYear != "全部" { comboChevron; comboTag(drawerYear) }
                    if let drawerMust { comboChevron; comboTag(drawerMust) }
                    if sourceFilter != nil { comboChevron; comboTag(sourceName) }
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(LinearGradient(colors: [MobileTokens.Color.gold.opacity(0.13),
                                              MobileTokens.Color.gold.opacity(0.03)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
    }

    private var comboChevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(theme.text4)
    }

    private func comboTag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(theme.text)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(Capsule().fill(theme.bg.opacity(0.9)))
    }

    private func filterSection<Content: View>(_ index: String,
                                              _ title: String,
                                              @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 11) {
            VStack(spacing: 0) {
                Text(index)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(theme.bg)
                    .frame(width: 19, height: 19)
                    .background(Circle().fill(theme.text))
                Rectangle()
                    .fill(theme.line)
                    .frame(width: 1)
                    .frame(maxHeight: .infinity)
                    .padding(.top, 3)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.text)
                content()
            }
            .padding(.bottom, 2)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chipCloud(_ options: [String],
                           selected: String,
                           onPick: @escaping (String) -> Void) -> some View {
        // 固定列数：每一行的胶囊等宽、上下对齐，不再按文字长短自己排。
        let count = max(1, min(4, options.count))
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: count)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(options, id: \.self) { option in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onPick(option)
                } label: {
                    Text(option)
                        .font(.system(size: 11.5, weight: selected == option ? .semibold : .regular))
                        .foregroundStyle(selected == option ? theme.bg : theme.text2)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .frame(height: 28)
                        .frame(maxWidth: .infinity)
                        .background {
                            RoundedRectangle(cornerRadius: 7)
                                .fill(selected == option ? theme.text : theme.surface2)
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 年份时间轴：一条线从「即将上线」走到更早的年份，走过的一段点亮。
    /// 它是横向滚动的，所以面板关闭手势只认边缘与标题区，滑年份不会把面板带走。
    private var yearTimeline: some View {
        let options = yearOptions
        let selectedIndex = options.firstIndex(of: drawerYear) ?? 0
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(drawerYear == "全部" ? "全部年份" : drawerYear)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(drawerYear == "全部" ? theme.text2 : theme.text)
                Text(yearNote(drawerYear))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(drawerYear == "全部" ? theme.text4 : MobileTokens.Color.goldDeep)
                Spacer(minLength: 0)
                HStack(spacing: 2) {
                    Text("滑动")
                    Image(systemName: "chevron.right.2")
                }
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(theme.text4)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(options.indices, id: \.self) { index in
                        let year = options[index]
                        let on = drawerYear == year
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            withAnimation(.easeOut(duration: 0.18)) { drawerYear = year }
                        } label: {
                            VStack(spacing: 5) {
                                ZStack {
                                    // 左半段属于「和上一个点之间」，右半段属于「和下一个点之间」；
                                    // 选中的年份把来路点亮，一眼看出时间走到了哪。
                                    HStack(spacing: 0) {
                                        Rectangle()
                                            .fill(index <= selectedIndex ? MobileTokens.Color.gold : theme.line2)
                                            .frame(height: 1.5)
                                        Rectangle()
                                            .fill(index < selectedIndex ? MobileTokens.Color.gold : theme.line2)
                                            .frame(height: 1.5)
                                    }

                                    if year == "即将上线" {
                                        Circle()
                                            .strokeBorder(on ? MobileTokens.Color.goldDeep : theme.line2,
                                                          style: StrokeStyle(lineWidth: 1.5, dash: [2, 2]))
                                            .frame(width: 9, height: 9)
                                    } else {
                                        Circle()
                                            .fill(on ? MobileTokens.Color.goldDeep : theme.bg)
                                            .frame(width: on ? 9 : 6, height: on ? 9 : 6)
                                            .overlay {
                                                if !on {
                                                    Circle().strokeBorder(theme.line2, lineWidth: 1)
                                                }
                                            }
                                    }
                                }
                                .frame(height: 18)
                                .overlay {
                                    if on {
                                        Circle()
                                            .fill(MobileTokens.Color.gold.opacity(0.18))
                                            .frame(width: 21, height: 21)
                                            .allowsHitTesting(false)
                                    }
                                }

                                Text(year)
                                    .font(.system(size: 9.5, weight: on ? .semibold : .regular))
                                    .foregroundStyle(on ? theme.text : theme.text4)
                                    .fixedSize()
                            }
                            .frame(width: 58)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .overlay(alignment: .leading) {
                LinearGradient(colors: [theme.bg, theme.bg.opacity(0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 10)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .trailing) {
                LinearGradient(colors: [theme.bg.opacity(0), theme.bg],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 18)
                    .allowsHitTesting(false)
            }
        }
    }

    /// 年份轴：今年往前排九年。站点几乎不把年份做成分类，
    /// 所以这里不靠站点，按条目的上映年做客户端过滤。
    private var yearOptions: [String] {
        let current = Calendar.current.component(.year, from: Date())
        return ["全部"] + (0..<9).map { String(current - $0) }
    }

    // MARK: 真实可筛的条件

    /// 条件词是否真的能命中某个已接入源的分类（走引擎同一套别名展开与打分）。
    /// 命中不了就不出现在筛选里：那种词点下去只会变成一次无意义的全文搜索。
    /// 只在换源时算一次，结果放进 `filterRegions / filterGenres / filterBadges`。
    private static func filterOptions(for categories: [CatalogCategory])
        -> (regions: [String], genres: [String], badges: [String]) {
        guard !categories.isEmpty else { return ([], [], []) }
        let taxonomy = MobileCatalogClient.taxonomy
        func filterable(_ term: String) -> Bool {
            let expanded = CatalogBrowseEngine.expandedTerms(term, taxonomy: taxonomy)
            return categories.contains {
                CatalogBrowseEngine.score(category: $0, terms: expanded, isChild: false) > 0
            }
        }
        return (taxonomy.regions.map(\.title).filter(filterable),
                Array(taxonomy.genres.map(\.title).filter(filterable).prefix(16)),
                taxonomy.badges.map(\.title).filter(filterable))
    }

    private var regionOptions: [String] {
        ["全部"] + filterRegions
    }

    private var genreOptions: [String] {
        ["全部"] + filterGenres
    }

    private var badgeOptions: [String] {
        ["全部"] + filterBadges
    }

    /// 筛选项跟着源走：换了源之后，原来选中的词可能已经不存在了，直接落回「全部」。
    /// 分类还没拉回来时不动手，否则会把用户选好的条件误清掉。
    private func sanitizeFilterSelection() {
        guard !filterCategories.isEmpty else { return }
        if drawerRegion != "全部", !regionOptions.contains(drawerRegion) { drawerRegion = "全部" }
        if drawerGenre != "全部", !genreOptions.contains(drawerGenre) { drawerGenre = "全部" }
        if drawerYear != "全部", !yearOptions.contains(drawerYear) { drawerYear = "全部" }
        if let must = drawerMust, !badgeOptions.contains(must) { drawerMust = nil }
        if appliedRegion != "全部", !regionOptions.contains(appliedRegion) { appliedRegion = "全部" }
        if appliedGenre != "全部", !genreOptions.contains(appliedGenre) { appliedGenre = "全部" }
        if appliedYear != "全部", !yearOptions.contains(appliedYear) { appliedYear = "全部" }
        if let must = appliedMust, !badgeOptions.contains(must) { appliedMust = nil }
    }

    /// 当前情况下真正能点的几组条件（没词可选的整组不渲染，序号也不跳号）。
    private var filterSectionOrder: [String] {
        var list: [String] = []
        if regionOptions.count > 1 { list.append("地区") }
        if genreOptions.count > 1 { list.append("类型") }
        if yearOptions.count > 1 { list.append("年份") }
        if badgeOptions.count > 1 { list.append("必看 / 资费") }
        list.append("来源")
        list.append("排序")
        return list
    }

    private func sectionIndex(_ title: String) -> String {
        guard let index = filterSectionOrder.firstIndex(of: title) else { return "01" }
        return String(format: "%02d", index + 1)
    }

    /// 选中年份旁边的一句注解，让时间轴有年份感而不只是数字。
    private func yearNote(_ year: String) -> String {
        switch year {
        case "全部": return "不限时间"
        case "即将上线": return "还没上映"
        default:
            guard let value = Int(year) else { return "" }
            let gap = Calendar.current.component(.year, from: Date()) - value
            if gap <= 0 { return "今年" }
            if gap == 1 { return "去年" }
            return "\(gap) 年前"
        }
    }

    /// 来源做成小卡片：首字母 + 名字 + 选中勾，比一排字更容易扫。
    private var sourceCards: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                sourceCard(name: "全部来源", symbol: "全", selected: sourceFilter == nil) {
                    sourceFilter = nil
                }
                ForEach(enabledSources) { site in
                    sourceCard(name: site.name,
                               symbol: String(site.name.prefix(1)),
                               selected: sourceFilter == site.id) {
                        sourceFilter = site.id
                    }
                }
            }
        }
    }

    private func sourceCard(name: String,
                            symbol: String,
                            selected: Bool,
                            action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(symbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(selected ? theme.bg : theme.text2)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(selected ? theme.bg.opacity(0.18) : theme.surface2))
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(theme.bg.opacity(0.8))
                    }
                }
                Text(name)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(selected ? theme.bg : theme.text)
                    .lineLimit(1)
            }
            .padding(8)
            .frame(width: 92, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 9)
                    .fill(selected ? theme.text : theme.surface2)
            }
        }
        .buttonStyle(.plain)
    }

    private func openCloud(_ account: MobileCloudAccount) {
        closeFilter()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            path.append(.cloudAccount(account))
        }
    }

    /// 来源：在线影院和网盘分两组竖着排，卡片两列，抽屉再长也放得下。
    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                sourceFilter = nil
            } label: {
                HStack(spacing: 7) {
                    Text("全")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(sourceFilter == nil ? theme.bg : theme.text3)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(sourceFilter == nil ? theme.bg.opacity(0.2) : theme.bg))
                    Text("全部来源")
                        .font(.system(size: 11.5, weight: .medium))
                    Spacer(minLength: 0)
                    if sourceFilter == nil {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                    }
                }
                .foregroundStyle(sourceFilter == nil ? theme.bg : theme.text)
                .padding(.horizontal, 9)
                .frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 9).fill(sourceFilter == nil ? theme.text : theme.surface2))
            }
            .buttonStyle(.plain)

            sourceGroup(title: "在线影院", count: enabledSources.count) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6),
                                    GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(enabledSources) { site in
                        siteSourceCard(site)
                    }
                }
            }

            sourceGroup(title: "网盘", count: cloud.accounts.count) {
                if cloud.accounts.isEmpty {
                    Text("还没接网盘。到「我的 → 网盘」里加一个，再回来筛。")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6),
                                        GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(cloud.accounts) { account in
                            Button {
                                openCloud(account)
                            } label: {
                                HStack(spacing: 6) {
                                    Text("盘")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(theme.text2)
                                        .frame(width: 20, height: 20)
                                        .background(Circle().fill(theme.bg))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(account.name)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(theme.text)
                                            .lineLimit(1)
                                        Text(account.kindTitle)
                                            .font(.system(size: 8))
                                            .foregroundStyle(theme.text4)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 8, weight: .semibold))
                                        .foregroundStyle(theme.text4)
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 42)
                                .background(RoundedRectangle(cornerRadius: 9).fill(theme.surface2))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func sourceGroup<Content: View>(title: String,
                                            count: Int,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(theme.text4)
                Text("\(count)")
                    .font(.system(size: 8))
                    .foregroundStyle(theme.text4.opacity(0.8))
                Spacer(minLength: 0)
            }
            content()
        }
    }

    private func siteSourceCard(_ site: CatalogSource) -> some View {
        let on = sourceFilter == site.id
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            sourceFilter = site.id
        } label: {
            HStack(spacing: 6) {
                Text(String(site.name.prefix(1)))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(on ? theme.bg : theme.text2)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(on ? theme.bg.opacity(0.2) : theme.bg))
                Text(site.name)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(on ? theme.bg : theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if on {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 9).fill(on ? theme.text : theme.surface2))
        }
        .buttonStyle(.plain)
    }

    private var hasAppliedFilters: Bool {
        appliedRegion != "全部" || appliedGenre != "全部" || appliedYear != "全部" || appliedMust != nil
    }

    private var appliedTerms: [String] {
        var list: [String] = []
        if appliedGenre != "全部" { list.append(appliedGenre) }
        if appliedRegion != "全部" { list.append(appliedRegion) }
        if appliedYear != "全部" { list.append(appliedYear) }
        if let appliedMust { list.append(appliedMust) }
        return list
    }

    private var filteredContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("筛选结果")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(theme.text)
                    Text(filterLoading ? "正在刷新…" : "\(filterResults.count) 条")
                        .font(.system(size: 10))
                        .foregroundStyle(theme.text4)
                    Spacer(minLength: 0)
                    Button {
                        clearApplied()
                    } label: {
                        Text("清除")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(MobileTokens.Color.goldDeep)
                    }
                    .buttonStyle(.plain)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(appliedTerms, id: \.self) { term in
                            Text(term)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(MobileTokens.Color.goldDeep)
                                .padding(.horizontal, 7)
                                .frame(height: 22)
                                .background(Capsule().fill(MobileTokens.Color.gold.opacity(0.12)))
                        }
                    }
                }

                if !filterStat.isEmpty {
                    Text(filterStat)
                        .font(.system(size: 9))
                        .foregroundStyle(theme.text4)
                        .padding(.top, -3)
                }

                if filterLoading && filterResults.isEmpty {
                    PhoneLoadingHint(title: "正在按条件刷新…",
                                     subtitle: appliedTerms.joined(separator: " · "))
                        .padding(.top, 8)
                } else if filterResults.isEmpty {
                    PhoneEmptyState(icon: "line.3.horizontal.decrease.circle",
                                    title: "这组条件没有结果",
                                    message: appliedYear == "全部"
                                        ? "站点分类里没有对得上的词，换个条件或减少几项。"
                                        : "没查到上映年是 \(appliedYear) 的条目，换个年份或减少几项。",
                                    actionTitle: "清除条件") {
                        clearApplied()
                    }
                    .padding(.top, 8)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                        GridItem(.flexible(), spacing: 10)], spacing: 12) {
                        ForEach(filterResults.prefix(40)) { entry in
                            Button {
                                openDetail(entry.source, entry.item)
                            } label: {
                                ResourcePosterCell(entry: entry)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.top, 4)
            .padding(.bottom, 26)
        }
    }

    private func applyFilters() {
        appliedRegion = drawerRegion
        appliedGenre = drawerGenre
        appliedYear = drawerYear
        appliedMust = drawerMust
        closeFilter()
        Task { await loadFiltered() }
    }

    private func clearApplied() {
        appliedRegion = "全部"
        appliedGenre = "全部"
        appliedYear = "全部"
        appliedMust = nil
        drawerRegion = "全部"
        drawerGenre = "全部"
        drawerYear = "全部"
        drawerMust = nil
        filterResults = []
    }

    private func loadFiltered() async {
        guard hasAppliedFilters else { filterResults = []; filterStat = ""; return }
        filterLoading = true
        defer { filterLoading = false }

        // 年份不进引擎：站点几乎没有「年份分类」，塞给引擎只会变成搜 "2024"。
        // 它由下面按条目的上映年做客户端过滤。
        let year = appliedYear == "全部" ? nil : Int(appliedYear)
        let engineTerms = [appliedGenre, appliedRegion, appliedMust ?? ""]
            .filter { !$0.isEmpty && $0 != "全部" }

        guard !engineTerms.isEmpty || year != nil else {
            filterResults = []; filterStat = ""; return
        }

        var entries: [ResourceFeedEntry] = []
        var stat = ""

        if engineTerms.isEmpty {
            // 只筛年份：直接用当前频道已加载的条目，不再发一遍网络。
            var seen = Set<String>()
            entries = visibleSections.flatMap { rail in
                rail.items.compactMap { item -> ResourceFeedEntry? in
                    let key = MobileHotKey.normalize(item.title)
                    guard !key.isEmpty, seen.insert(key).inserted else { return nil }
                    return ResourceFeedEntry(source: rail.source, item: item)
                }
            }
            stat = "\(visibleSections.count) 个源 · 当前频道 \(entries.count) 部"
        } else {
            // 条件统一交给共享引擎：分类命中优先 → 关键词兜底 → 标题归一 → 跨源去重排序。
            // Mac 主机与 Android / Windows 用的是同一套口径，端上不再各写一份匹配规则。
            let query = CatalogFilterQuery(
                region: appliedRegion == "全部" ? "" : appliedRegion,
                genre: appliedGenre == "全部" ? "" : appliedGenre,
                year: "",
                badge: appliedMust ?? "",
                sourceIDs: sourceFilter.map { [$0.uuidString] } ?? [],
                sort: sortMode == .release ? .latest : .relevance,
                limit: 60
            )
            let sources = sourceFilter.flatMap { id in
                enabledSources.filter { $0.id == id }
            } ?? enabledSources
            let outcome = await MobileCatalogClient.browse(sources: sources, query: query)
            guard !Task.isCancelled else { return }

            entries = outcome.entries.map { ResourceFeedEntry(source: $0.source, item: $0.item) }
            let categoryKeys = Set(outcome.result.hits
                .filter { $0.kind == "category" }
                .map { "\($0.sourceID)|\($0.categoryTitle)" })
            stat = "\(outcome.result.sourceCount) 个源 · \(categoryKeys.count) 个分类（多条件取并集）· 合并前 \(outcome.result.rawCount) 条"
                + (outcome.result.items.count < outcome.result.rawCount
                   ? " → 展示 \(outcome.result.items.count) 部" : "")
        }

        if let year {
            // 没查过年份的先问 TMDB（一批 24 条，最多补三轮），查不到的再退回片名 / 备注里的年份。
            let pool = entries.map(\.item)
            for _ in 0..<3 { await MobileReleaseDates.shared.enrich(pool) }
            guard !Task.isCancelled else { return }
            let unknown = entries.filter { releaseYear($0.item) == nil }.count
            entries = entries.filter { releaseYear($0.item) == year }
            stat += " · 上映年 \(year) 保留 \(entries.count) 部"
            if unknown > 0 { stat += "（\(unknown) 部没查到上映年，已略过）" }
        }

        filterResults = entries
        filterStat = stat
    }

    /// 条目的上映年：优先 TMDB 补的日期，其次片名 / 备注里那个四位年份。
    private func releaseYear(_ item: CatalogItem) -> Int? {
        if let date = releaseDates.date(for: item.title) {
            return Calendar.current.component(.year, from: date)
        }
        return Self.year(in: item.title) ?? Self.year(in: item.remark)
    }

    private static func year(in text: String) -> Int? {
        guard let range = text.range(of: #"(?<!\d)(19|20)\d{2}(?!\d)"#,
                                     options: .regularExpression) else { return nil }
        return Int(text[range])
    }

    /// 抽屉「来源」当前值：没选就是全部来源。
    private var sourceName: String {
        guard let id = sourceFilter,
              let hit = enabledSources.first(where: { $0.id == id }) else { return "全部来源" }
        return hit.name
    }

    private var activeFilterCount: Int {
        var count = 0
        if drawerRegion != "全部" { count += 1 }
        if drawerGenre != "全部" { count += 1 }
        if drawerYear != "全部" { count += 1 }
        if drawerMust != nil { count += 1 }
        if sourceFilter != nil { count += 1 }
        return count
    }

    private func resetFilters() {
        drawerRegion = "全部"
        drawerGenre = "全部"
        drawerYear = "全部"
        drawerMust = nil
        sortRaw = CinemaSortMode.latest.rawValue
        sourceFilter = nil
        category = Self.allTitle
    }

    private func openFilter() {
        drawerIn = false
        showFilterDrawer = true
    }

    private func closeFilter() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.92)) { drawerIn = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            showFilterDrawer = false
        }
    }

    private func openChannels() {
        channelsIn = false
        showChannelManager = true
    }

    private func closeChannels() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.92)) { channelsIn = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            showChannelManager = false
        }
    }

    // MARK: - 右侧频道（从右边滑入，和左侧呼应）

    private var channelCover: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                channelPanel
                    .frame(width: min(384, geo.size.width - 26))
                    .offset(x: channelsIn ? 0 : 420)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            .onTapGesture { closeChannels() }
            .simultaneousGesture(
                DragGesture(minimumDistance: 18)
                    .onEnded { value in
                        let dx = value.translation.width
                        let dy = value.translation.height
                        guard dx > 60, abs(dx) > abs(dy) else { return }
                        // 和左侧同理：只认右边缘与标题区起手的右滑。
                        guard value.startLocation.x > geo.size.width - 26
                                || value.startLocation.y < 100 else { return }
                        closeChannels()
                    }
            )
            .onAppear {
                channelsIn = false
                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { channelsIn = true }
            }
            .onDisappear { channelsIn = false }
        }
    }

    private var channelPanel: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("全部频道")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(theme.text)
                    Text("点名字切换，✕ 移除，＋ 加入")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                }
                Spacer(minLength: 0)
                Button {
                    closeChannels()
                } label: {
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

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("我的频道")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(theme.text)
                        Text("\(savedChannels.count)")
                            .font(.system(size: 9))
                            .foregroundStyle(theme.text4)
                        Spacer(minLength: 0)
                        Text("顺序即展示顺序")
                            .font(.system(size: 9))
                            .foregroundStyle(theme.text4)
                    }

                    LazyVGrid(columns: channelColumns, spacing: 8) {
                        ForEach(savedChannels, id: \.self) { name in
                            Button {
                                category = internalCategory(name)
                                closeChannels()
                            } label: {
                                channelTile(name, selected: category == internalCategory(name))
                                    .overlay(alignment: .topTrailing) {
                                        if !Self.pinnedChannels.contains(name) {
                                            Button {
                                                var list = savedChannels
                                                list.removeAll { $0 == name }
                                                saveChannels(list)
                                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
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
                            .buttonStyle(.plain)
                        }
                    }

                    sectionLabel("精选频道", detail: "加进上面的频道条")
                    LazyVGrid(columns: channelColumns, spacing: 8) {
                        ForEach(addableChannels, id: \.self) { name in
                            Button {
                                saveChannels(savedChannels + [name])
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            } label: {
                                channelTile(name, dashed: true)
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

                    sectionLabel("特色频道", detail: "点了加入上面的频道条")
                    LazyVGrid(columns: channelColumns, spacing: 8) {
                        ForEach(Self.specialChannels, id: \.0) { name, _ in
                            Button {
                                if !savedChannels.contains(name) {
                                    saveChannels(savedChannels + [name])
                                }
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            } label: {
                                channelTile(name, dashed: true)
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
                sectionLabel("首页排版", detail: "默认紧凑")
                    HStack(spacing: 8) {
                        densityTile("紧凑", detail: "卡片几乎挨着", value: "compact")
                        densityTile("留白", detail: "多留一点缝", value: "roomy")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 20)
            }
        }
        .frame(maxHeight: .infinity)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 24, bottomLeadingRadius: 24,
                                   bottomTrailingRadius: 0, topTrailingRadius: 0)
                .fill(theme.bg)
                .shadow(color: .black.opacity(0.16), radius: 24, x: -10, y: 0)
        )
        .ignoresSafeArea(edges: .vertical)
    }

    private func sectionLabel(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(theme.text)
            Text(detail)
                .font(.system(size: 9))
                .foregroundStyle(theme.text4)
            Spacer(minLength: 0)
        }
    }

    /// 首页排版二选一：紧凑 / 留白。
    private func densityTile(_ title: String, detail: String, value: String) -> some View {
        let selected = densityRaw == value
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.18)) { densityRaw = value }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? MobileTokens.Color.goldDeep : theme.text2)
                Text(detail)
                    .font(.system(size: 9))
                    .foregroundStyle(theme.text4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? MobileTokens.Color.gold.opacity(0.14) : theme.surface2)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? MobileTokens.Color.goldDeep.opacity(0.6) : theme.line2,
                                  lineWidth: selected ? 1 : 0.5)
            }
        }
        .buttonStyle(.plain)
    }

    private var channelColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
    }

    private var addableChannels: [String] {
        let list = Self.pinnedChannels + Self.extraChannels + categoryTitles
        var seen = Set<String>()
        return list.filter { name in
            guard !savedChannels.contains(name) else { return false }
            // 站点分类已经被别的频道认领（电影片 → 电影、记录片 → 纪录片），不再重复列一项。
            if let canonical = Self.canonicalChannel(for: name),
               savedChannels.contains(canonical) { return false }
            return seen.insert(name).inserted
        }
    }

    private func channelTile(_ name: String, dashed: Bool = false, selected: Bool = false) -> some View {
        Text(name)
            .font(.system(size: 12, weight: selected ? .bold : .medium))
            .foregroundStyle(dashed ? theme.text3 : theme.text)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background {
                RoundedRectangle(cornerRadius: 9)
                    .fill(dashed ? theme.bg
                          : (selected ? MobileTokens.Color.gold.opacity(0.18) : theme.surface2))
            }
            .overlay {
                if dashed {
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(theme.line2, lineWidth: 0.5)
                } else if selected {
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(MobileTokens.Color.goldDeep.opacity(0.65), lineWidth: 1.2)
                }
            }
            .shadow(color: selected ? MobileTokens.Color.gold.opacity(0.18) : .clear,
                    radius: 6, y: 1)
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        channelPage(channelKind ?? .generic)
    }

    /// 有专属配方的档位；站点新加的分类走通用骨架，不会落回一片空白。
    private var channelKind: MobileChannelKind? {
        MobileChannelKind.match(category)
    }

    /// 频道首页：整屏大轮播 → 题材轨（短剧）→ 一句话现状 → 近 7 天 → 配方块 → 全部（按源）。
    private func channelPage(_ kind: MobileChannelKind) -> some View {
        // 编排是 O(n) 的归一 + 排序，而拖动时 body 每帧都会重跑：
        // 按「数据版本」缓存住，横滑期间一次都不再算。
        let home = boards.board(channelBoardKey(kind)) { channelHome(kind) }
        let tint = MobileChannelTint.color(for: kind)
        let hasHero = !home.focus.isEmpty
        let showsHeat = kind == .drama || kind == .shortPlay || kind == .variety
            || kind == .anime || kind == .sports
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: isCompact ? 14 : 20) {
                if hasHero {
                    // 和推荐页同一套整屏轮播：图铺到状态栏后面，标题 / 播放 / 详情压在图上。
                    heroCarousel(home.focus, previews: kind == .shortPlay)
                } else if isLoading {
                    // 首屏还在加载：先垫一块同高的深色，底部同样溶解，不露白条。
                    CinemaHeroPlaceholder(height: heroHeight)
                }
                if kind == .shortPlay { shortTopicRail }
                if !home.summary.isEmpty || heatDay != nil {
                    ChannelSummaryLine(text: home.summary,
                                       tint: tint,
                                       activeDay: heatDay) {
                        withAnimation(.easeOut(duration: 0.2)) { heatDay = nil }
                    }
                }
                if showsHeat, home.heat.contains(where: { $0.count > 0 }) {
                    ChannelHeatStrip(days: home.heat, tint: tint, selected: heatDay) { day in
                        withAnimation(.easeOut(duration: 0.2)) { heatDay = day }
                    }
                }
                ForEach(home.blocks) { block in
                    ChannelBlockSection(block: block,
                                        tint: tint,
                                        previewFrames: kind == .shortPlay ? previewFrames : [:],
                                        previewTick: previewTick,
                                        onOpen: open)
                }
                if home.blocks.isEmpty {
                    if isLoading {
                        PhonePosterSkeletonGrid(rows: 3)
                            .padding(.horizontal, PhoneSpacing.page)
                    } else {
                        emptyCategoryState
                    }
                }
                allSourcesSection
            }
            // 有轮播（或加载占位）时图从屏幕顶端开始；空频道按真实状态栏高度让位。
            .padding(.top, hasHero || isLoading ? 0 : Self.topSafeInset + Self.chromeHeight)
            .background(alignment: .top) {
                CinemaAmbientWash(tint: heroAmbient, height: heroHeight + 420)
            }
            .padding(.bottom, 24)
        }
        .ignoresSafeArea(edges: .top)
        .task(id: home.focus.first?.posterURL) {
            heroAmbient = await Self.ambientColor(for: home.focus.first)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in
            let scrolled = hasHero && y > heroHeight - (Self.topSafeInset + Self.chromeHeight)
            if scrolled != heroScrolled { heroScrolled = scrolled }
        }
        .defaultScrollAnchor(channelScrollAnchor)
        .refreshable { await reload(force: true) }
    }

    /// 当前频道的编排结果：全是本机计算，不发请求。
    private func channelHome(_ kind: MobileChannelKind) -> MobileChannelHome {
        MobileChannelHomeBuilder.build(kind: kind,
                                       cards: MobileCinemaHomeBuilder.aggregateCards(visibleSections),
                                       doubanTop: hotStore.doubanTop,
                                       performance: FeedPerformanceStore.shared.all
                                           .mapValues(\.coefficient),
                                       heatDay: heatDay,
                                       now: Date())
    }

    /// 截图用：`SIMCTL_CHILD_LUMA_DEV_CHANNEL_BOTTOM=1` 直接落到频道页最底部。
    private var channelScrollAnchor: UnitPoint? {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LUMA_DEV_CHANNEL_BOTTOM"] == "1" { return .bottom }
        #endif
        return nil
    }

    private var visibleRails: [CinemaRail] {
        guard let sourceFilter else { return rails }
        return rails.filter { $0.source.id == sourceFilter }
    }

    private var visibleSections: [CinemaRail] {
        guard let sourceFilter else { return sections }
        return sections.filter { $0.source.id == sourceFilter }
    }

    /// 首屏编排：轮播池 + 六个栏目，全部在本机算完，不发请求。
    private var homeBoard: MobileCinemaHome {
        MobileCinemaHomeBuilder.build(rails: visibleRails,
                                      douban: hotStore.douban,
                                      tmdb: hotStore.tmdb,
                                      doubanTop: hotStore.doubanTop,
                                      tmdbTop: hotStore.tmdbTop,
                                      watched: resumeItems,
                                      searchWords: searchHistory.words)
    }

    // MARK: 编排缓存的 key
    //
    // 只要「这批数据」没变，body 重跑多少次都该拿同一个结果。
    // key 只用条数与首尾 id，不碰标题、不做归一，算一遍是几个字符串拼接。

    private func railToken(_ rails: [CinemaRail]) -> String {
        rails.map { rail in
            "\(rail.source.id.uuidString)#\(rail.items.count)#\(rail.items.first?.id ?? "")#\(rail.items.last?.id ?? "")"
        }.joined(separator: "|")
    }

    private func channelBoardKey(_ kind: MobileChannelKind) -> String {
        "channel|\(kind.rawValue)|\(heatDay?.timeIntervalSince1970 ?? 0)"
            + "|\(railToken(visibleSections))"
            + "|\(hotStore.doubanTop.count)|\(FeedPerformanceStore.shared.all.count)"
    }

    private var homeBoardKey: String {
        "home|\(railToken(visibleRails))"
            + "|\(resumeItems.count)|\(searchHistory.words.count)"
            + "|\(hotStore.douban.count)|\(hotStore.tmdb.count)"
            + "|\(hotStore.doubanTop.count)|\(hotStore.tmdbTop.count)"
    }

    private var neighborBoardKey: String {
        "\(railToken(neighborRails))|\(resumeItems.count)|\(searchHistory.words.count)"
            + "|\(hotStore.douban.count)|\(hotStore.tmdb.count)"
            + "|\(hotStore.doubanTop.count)|\(hotStore.tmdbTop.count)"
    }

    private var heroHeight: CGFloat {
        #if DEBUG
        // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_HERO=80 把轮播压扁，一屏看全所有栏目。
        if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_HERO"],
           let value = Double(raw), value > 0 {
            return value
        }
        #endif
        return 320
    }

    // MARK: 首页

    /// 紧凑（默认）：卡片几乎挨着，只留一点点缝；留白档给喜欢呼吸感的人。
    private var isCompact: Bool { densityRaw != "roomy" }
    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: isCompact ? 3 : 10), count: 3)
    }
    /// 每个栏目 3 行 × 3 列 = 9 个。
    private var railRowSpacing: CGFloat { isCompact ? 4 : 12 }

    private var cinemaHome: some View {
        let home = boards.board(homeBoardKey) { homeBoard }
        let hasHero = !home.hero.isEmpty
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: isCompact ? 10 : 22) {
                if !hasHero {
                    if homeShowsHero {
                        // 首屏还在编排：先垫一块和轮播同高的深色，图回来直接换上，不露白条。
                        CinemaHeroPlaceholder(height: heroHeight)
                    } else {
                        // 没有轮播：按真实状态栏高度 + 顶栏高度让位，不从安全区里再排一次。
                        Color.clear.frame(height: Self.topSafeInset + 54)
                    }
                    if isLoading {
                        PhonePosterSkeletonGrid(rows: 3)
                            .padding(.horizontal, PhoneSpacing.page)
                    } else if enabledSources.isEmpty {
                        emptyState
                    } else {
                        emptyRailsState
                    }
                } else {
                    // 轮播图从屏幕顶端一直铺到底，顶栏直接压在图上。
                    heroCarousel(home.hero)
                    ForEach(home.sections) { section in
                        sectionRail(section)
                    }
                }
            }
            // 轮播主色从顶部慢慢化回页面底色：图、栏目、底色是同一个色场，没有横切线。
            .background(alignment: .top) {
                CinemaAmbientWash(tint: heroAmbient, height: heroHeight + 420)
            }
            .padding(.bottom, 28)
        }
        // 整页从屏幕顶端开始：有轮播时是图，没有时是让位后的留白，不会先露白条再跳。
        .ignoresSafeArea(edges: .top)
        .task(id: home.hero.first?.posterURL) {
            heroAmbient = await Self.ambientColor(for: home.hero.first)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in
            // 轮播滚出顶栏以后，顶栏和状态栏回到主题色；浅色深色都跟系统走。
            let scrolled = hasHero && y > heroHeight - (Self.topSafeInset + Self.chromeHeight)
            if scrolled != heroScrolled { heroScrolled = scrolled }
        }
        .refreshable { await reload(force: true) }
    }

    /// 跟手换频道：拖动时整屏跟着手指走；松手过阈值就顺着方向滑出去、再从另一侧滑进来。
    /// 首屏轮播本身要横滑翻页，只有它真的有多张时，轮播区那一段让给它。
    private var channelSwipe: some Gesture {
        // 起手只有 12pt：得赶在卡片的点击被抬起之前认出「这是横滑」。
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                noteSwipe(value)
                guard abs(value.translation.width) > abs(value.translation.height),
                      !heroOwnsDrag(value), !channelRailOwnsDrag(value) else { return }
                pageDrag = value.translation.width
                revealNeighbor(pageDrag < 0 ? 1 : -1)
            }
            .onEnded { value in
                swipeBlockUntil = Date().addingTimeInterval(0.12)
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > 64, abs(dx) > abs(dy) * 1.4, !heroOwnsDrag(value),
                      !channelRailOwnsDrag(value) else {
                    snapBack()
                    return
                }
                slideToChannel(dx < 0 ? 1 : -1)
            }
    }

    /// 换页动画时长：平时 0.34 秒，调试录像时可以放慢看清过程。
    private var swipeDuration: Double {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_SWIPE_SLOW"] == "1" { return 6.0 }
        #endif
        return 0.34
    }

    /// 邻页的横向落点：贴在当前页的右边或左边，跟同一个 `pageDrag` 一起走。
    private var neighborOffset: CGFloat {
        guard let neighborKey,
              let from = categoryOptions.firstIndex(of: category),
              let to = categoryOptions.firstIndex(of: neighborKey) else { return 0 }
        let side: CGFloat = to > from ? 1 : -1
        return side * UIScreen.main.bounds.width + pageDrag
    }

    /// 轮播有多张时，横滑先归轮播翻页。
    private func heroOwnsDrag(_ value: DragGesture.Value) -> Bool {
        isAllCategory && homeBoard.hero.count > 1 && value.startLocation.y < heroHeight
    }

    /// 频道页顶部的分类轨与横滑焦点带自己就要横滑：起手在那一带时不换频道。
    private func channelRailOwnsDrag(_ value: DragGesture.Value) -> Bool {
        channelKind != nil && value.startLocation.y < Self.chromeHeight + 274
    }

    /// 手指一动就把邻页立起来：缓存里有数据就直接铺真实内容，没有就先铺骨架再补。
    private func revealNeighbor(_ delta: Int) {
        let all = categoryOptions
        guard let index = all.firstIndex(of: category) else { return }
        let next = index + delta
        guard all.indices.contains(next) else {
            neighborKey = nil
            return
        }
        let key = all[next]
        if neighborKey != key {
            neighborKey = key
            neighborRails = channelCache[key] ?? []
        }
        guard channelCache[key] == nil, !channelLoading.contains(key) else { return }
        Task { await prefetchChannel(key) }
    }

    private func snapBack() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) { pageDrag = 0 }
        Task {
            try? await Task.sleep(for: .seconds(0.32))
            neighborKey = nil
            neighborRails = []
        }
    }

    // MARK: 邻频道预取

    /// 当前这一档的数据已经在手上了：存一份，回来时第一帧就是它。
    private func rememberCurrentChannel() {
        guard !isFeedCategory else { return }
        channelCache[category] = isAllCategory ? rails : sections
        lastChannelVisit[category] = Date()
    }

    /// 邻页的综合页编排：榜单 / 观看 / 搜索用和当前页同一份数据，滑进来看到的就是切过去的样子。
    private var previewHome: MobileCinemaHome {
        boards.board("preview|" + neighborBoardKey) {
            MobileCinemaHomeBuilder.build(rails: neighborRails,
                                          douban: hotStore.douban,
                                          tmdb: hotStore.tmdb,
                                          doubanTop: hotStore.doubanTop,
                                          tmdbTop: hotStore.tmdbTop,
                                          watched: resumeItems,
                                          searchWords: searchHistory.words)
        }
    }

    /// 邻页的分类页编排：和真实频道页同一套配方（焦点带 / 一句话现状 / 配方块）。
    private var previewChannelKind: MobileChannelKind {
        guard let neighborKey else { return .generic }
        return MobileChannelKind.match(neighborKey) ?? .generic
    }

    private var previewChannelHome: MobileChannelHome {
        let kind = previewChannelKind
        return boards.board("preview-channel|\(neighborKey ?? "")|" + neighborBoardKey) {
            MobileChannelHomeBuilder.build(kind: kind,
                                           cards: MobileCinemaHomeBuilder.aggregateCards(neighborRails),
                                           doubanTop: hotStore.doubanTop,
                                           performance: FeedPerformanceStore.shared.all
                                               .mapValues(\.coefficient),
                                           heatDay: nil,
                                           now: Date())
        }
    }

    /// 预取：先左右各一档（滑过去第一帧就是真页面），再按「上次看过 → 离得近」补远处的。
    /// 远处的不抢带宽：错开 0.6s 起步，一次只补一档。
    private func prefetchNeighbors() {
        let all = categoryOptions
        guard let index = all.firstIndex(of: category) else { return }
        var order: [(key: String, distance: Int)] = []
        for (offset, key) in all.enumerated()
        where key != category && key != Self.feedKey {
            order.append((key, abs(offset - index)))
        }
        order.sort { lhs, rhs in
            if (lhs.distance <= 1) != (rhs.distance <= 1) { return lhs.distance <= 1 }
            let left = lastChannelVisit[lhs.key] ?? .distantPast
            let right = lastChannelVisit[rhs.key] ?? .distantPast
            if left != right { return left > right }
            return lhs.distance < rhs.distance
        }
        for (rank, entry) in order.prefix(6).enumerated() {
            guard channelCache[entry.key] == nil, !channelLoading.contains(entry.key) else { continue }
            Task {
                if rank >= 2 { try? await Task.sleep(for: .milliseconds(rank * 600)) }
                await prefetchChannel(entry.key)
            }
        }
    }

    /// 取一档频道的首屏导轨：和 `loadRails` / `loadCategory` 同一套接口，只为预览，不逐条刷新。
    private func prefetchChannel(_ raw: String) async {
        guard !channelLoading.contains(raw), channelCache[raw] == nil else { return }
        channelLoading.insert(raw)
        defer { channelLoading.remove(raw) }
        let sources = Array(enabledSources.prefix(10))
        guard !sources.isEmpty else { return }
        let rails = await Self.channelRails(for: raw, sources: sources)
        guard !Task.isCancelled, !rails.isEmpty else { return }
        channelCache[raw] = rails
        // 预取到的这份就是刚拉的：切过去五分钟内不用再拉。
        channelSyncedAt[raw] = Date()
        #if DEBUG
        NSLog("[LumaCinema] 预取 %@ %d 条", raw, rails.reduce(0) { $0 + $1.items.count })
        #endif
        if neighborKey == raw { neighborRails = rails }
        await prewarmArtwork(rails)
    }

    /// 预取前两张导轨的封面：滑进来时图已经在了，不会先看到一排黑框。
    private func prewarmArtwork(_ rails: [CinemaRail]) async {
        for rail in rails.prefix(2) {
            for item in rail.items.prefix(9) where !item.coverURL.isEmpty {
                _ = await MobileArtworkCache.shared.image(for: rail.source, urlString: item.coverURL)
                if Task.isCancelled { return }
            }
        }
    }

    /// 一档频道的首屏导轨（综合走首页接口、特色频道走搜索、其余按站点分类）。
    private static func channelRails(for raw: String, sources: [CatalogSource]) async -> [CinemaRail] {
        if raw == allTitle {
            return await withTaskGroup(of: CinemaRail.self) { group in
                for source in sources {
                    group.addTask {
                        guard let page = try? await MobileCatalogClient.home(source, page: 1) else {
                            return CinemaRail(source: source, items: [])
                        }
                        return CinemaRail(source: source, items: page.items, error: nil,
                                          page: page.page, hasMore: page.hasMore)
                    }
                }
                var list: [CinemaRail] = []
                for await rail in group { list.append(rail) }
                return list
            }
        }
        if let special = specialChannels.first(where: { $0.0 == raw }) {
            let outcome = await MobileCatalogClient.browse(sources: sources,
                                                           query: CatalogFilterQuery(genre: special.1, limit: 60))
            let entries = outcome.entries.filter { literalHit($0.item, keyword: special.1) }
            let grouped = Dictionary(grouping: entries, by: { $0.source.id })
            return sources.compactMap { source in
                guard let list = grouped[source.id], !list.isEmpty else { return nil }
                return CinemaRail(source: source, items: list.prefix(30).map(\.item),
                                  error: nil, page: 1, hasMore: false)
            }
        }
        let shortKeyword = raw == shortPlayTitle ? ShortTopic.all.keyword : nil
        let keyword = shortKeyword ?? raw
        return await withTaskGroup(of: CinemaRail.self) { group in
            for source in sources {
                group.addTask {
                    let categories = (try? await MobileCatalogClient.categories(source)) ?? []
                    if let match = findCategory(categories, title: raw) {
                        let outcome = await categoryItems(source: source, match: match)
                        return CinemaRail(source: source, items: outcome.items, error: nil,
                                          page: outcome.page, hasMore: outcome.hasMore, category: match)
                    }
                    // 站点没有这一档（游戏 / 音乐 / 演唱会 …）：退回关键词搜索，续页沿用同一个词。
                    if let page = try? await MobileCatalogClient.search(source, keyword: keyword, page: 1) {
                        return CinemaRail(source: source,
                                          items: page.items.filter { literalHit($0, keyword: keyword) },
                                          error: nil,
                                          page: page.page,
                                          hasMore: page.hasMore,
                                          keyword: keyword)
                    }
                    return CinemaRail(source: source, items: [])
                }
            }
            var list: [CinemaRail] = []
            for await rail in group { list.append(rail) }
            return list
        }
    }

    /// 切过去的瞬间先把预取结果铺上：新页第一帧和滑进来的预览完全一致。
    private func seedChannel(_ raw: String, cached: [CinemaRail]) {
        if raw == Self.allTitle {
            rails = cached
        } else {
            sections = cached
        }
    }

    private func heroCarousel(_ cards: [MobileCinemaCard], previews: Bool = true) -> some View {
        let activeID = heroSelection ?? cards.first?.id
        return GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                        heroPage(card,
                                 width: width,
                                 index: index,
                                 total: cards.count,
                                 active: card.id == activeID,
                                 frames: card.id == activeID ? previewFrames[card.id] : nil)
                            .frame(width: width, height: heroHeight)
                            .id(card.id)
                            // 横滑时轻微让位：翻页不再像硬切，手跟到哪一张就亮到哪一张。
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content.opacity(phase.isIdentity ? 1 : 0.86)
                            }
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $heroSelection)
            .onScrollPhaseChange { _, phase in
                heroTouching = phase == .interacting
            }
        }
        .frame(height: heroHeight)
        // 先把这一组海报都读进缓存：轮到哪张都不会先闪一下黑底 / 占位图。
        .task(id: cards.map(\.posterURL).joined(separator: "|")) {
            for card in cards {
                guard !card.posterURL.isEmpty, !Task.isCancelled else { continue }
                if let source = card.source {
                    _ = await MobileArtworkCache.shared.image(for: source,
                                                              urlString: card.posterURL)
                } else {
                    _ = await MobileArtworkCache.shared.image(forURL: card.posterURL)
                }
            }
        }
        .task(id: activeID) {
            guard previews else { return }
            await loadPreview(cards, activeID)
            // 顺手把下一张的预览帧也准备好：自动轮播滑过去时直接是画面，不会再闪一下海报。
            guard let activeID,
                  let index = cards.firstIndex(where: { $0.id == activeID }),
                  cards.count > 1 else { return }
            await loadPreview(cards, cards[(index + 1) % cards.count].id)
        }
        .task(id: activeID.map { $0 + "\(previewFrames[$0]?.count ?? 0)" }) {
            // 只有拿到帧的卡片才走逐帧切换；拿不到就永远停在海报上。
            guard previews, previewFrames[activeID ?? ""] != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled else { return }
                previewTick &+= 1
            }
        }
        .task(id: cards.map(\.id).joined(separator: "|")) {
            guard cards.count > 1 else { return }
            // 6 秒换一张；手一碰就交还控制权，不再抢回来。
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6))
                guard !Task.isCancelled, !heroTouching else { return }
                let current = cards.firstIndex { $0.id == (heroSelection ?? cards[0].id) } ?? 0
                withAnimation(.easeInOut(duration: 0.62)) {
                    heroSelection = cards[(current + 1) % cards.count].id
                }
            }
        }
    }

    /// 只给当前这一张抽帧：一次详情 + 一次取流 + 六帧截图，失败就安静地留在海报上。
    private func loadPreview(_ cards: [MobileCinemaCard], _ activeID: String?) async {
        guard let id = activeID,
              let card = cards.first(where: { $0.id == id }),
              card.isPlayable,
              let source = card.source,
              let item = card.item,
              previewFrames[id] == nil else { return }
        let frames = await CinemaFramePreview.shared.frames(source: source, item: item)
        guard !frames.isEmpty, !Task.isCancelled else { return }
        previewFrames[id] = frames
    }

    private func heroPage(_ card: MobileCinemaCard,
                          width: CGFloat,
                          index: Int,
                          total: Int,
                          active: Bool,
                          frames: [UIImage]?) -> some View {
        Button {
            open(card)
        } label: {
            CinemaHeroCard(card: card,
                           width: width,
                           height: heroHeight,
                           index: index,
                           total: total,
                           active: active,
                           frames: frames,
                           tick: previewTick)
        }
        .buttonStyle(PhonePressStyle())
    }

/// 整屏轮播的一张：推荐页、频道页、邻频道预览共用同一份，
/// 滑进来看到什么，切过去就是什么。
struct CinemaHeroCard: View {
    let card: MobileCinemaCard
    let width: CGFloat
    let height: CGFloat
    let index: Int
    let total: Int
    let active: Bool
    let frames: [UIImage]?
    let tick: Int

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            // 图连同压暗一起做底部溶解：最后一段直接化进页面底色。
            // 只裁「图」这一层，标题 / 按钮 / 页码保持清晰。
            Group {
                CinemaArtwork(card: card)
                    .frame(width: width, height: height)
                if let frames, !frames.isEmpty {
                    Image(uiImage: frames[tick % frames.count])
                        .resizable()
                        .scaledToFill()
                        .frame(width: width, height: height)
                        .clipped()
                        .transition(.opacity)
                        .animation(.easeInOut(duration: 0.4), value: tick)
                }
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.12), location: 0),
                    .init(color: .black.opacity(0.10), location: 0.34),
                    .init(color: .black.opacity(0.62), location: 0.70),
                    .init(color: .black.opacity(0.94), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
            .mask(alignment: .bottom) {
                LinearGradient(stops: [
                    .init(color: .white, location: 0),
                    .init(color: .white, location: 0.72),
                    .init(color: .white.opacity(0.82), location: 0.90),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }

            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 34)
                HStack(spacing: 5) {
                    if card.isPlayable {
                        tag("\(max(1, card.sourceCount)) 源可播")
                        tag("跨源合并")
                    } else {
                        tag("待找源")
                    }
                    if let badge = card.badge { tag(badge) }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 10)

                Text(card.title)
                    .font(.system(size: 34, weight: .bold, design: .serif))
                    .tracking(1.2)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
                    .shadow(color: .black.opacity(0.45), radius: 10, y: 3)
                    .padding(.bottom, 8)

                // 一条极细的分隔线 + 全大写的元信息，把标题和按钮隔开。
                Rectangle()
                    .fill(Color.white.opacity(0.32))
                    .frame(width: 30, height: 1)
                    .padding(.bottom, 7)

                Text(meta)
                    .font(.system(size: 10.5, weight: .medium))
                    .tracking(0.9)
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
                    .padding(.bottom, 14)

                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: card.isPlayable ? "play.fill" : "magnifyingglass")
                            .font(.system(size: 10, weight: .bold))
                        Text(card.isPlayable ? "播放" : "找源")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.black.opacity(0.86))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(.white, in: Capsule())

                    Text("详情")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(.white.opacity(0.18), in: Capsule())
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
            // 文字整体再压低一档；底部溶解改成更晚开始，保证白字仍然压得住背景。
            .padding(.bottom, 34)
            .frame(width: width, alignment: .leading)

            if total > 1 {
                HStack(spacing: 4) {
                    ForEach(0..<total, id: \.self) { dot in
                        Capsule()
                            .fill(dot == index ? Color.white : Color.white.opacity(0.35))
                            .frame(width: dot == index ? 12 : 5, height: 5)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, PhoneSpacing.page)
                .padding(.bottom, 44)
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.2), value: active)
            }
        }
        .frame(width: width, height: height)
        .clipped()
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.black.opacity(0.4), in: Capsule())
    }

    /// 轮播标题下面那行：来源 / 更新进度，用「/」隔开，图片里每个字都能对得上。
    private var meta: String {
        var parts: [String] = []
        if let name = card.source?.name, !name.isEmpty { parts.append(name) }
        if !card.note.isEmpty, card.note != card.source?.name { parts.append(card.note) }
        if !card.isPlayable { parts.append("聚合找源") }
        return parts.joined(separator: " / ")
    }
}

    /// 三列三行：每栏 9 个，紧凑档卡片之间只留一线。
    private func sectionRail(_ section: MobileCinemaSection) -> some View {
        let cards = displayedCards(section)
        let canShuffle = section.kind == .exclusive || section.kind == .forYou
        return VStack(alignment: .leading, spacing: isCompact ? 6 : 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(section.kind.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(theme.text)
                Text(section.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
                if canShuffle {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeOut(duration: 0.22)) {
                            shuffleSeeds[section.kind, default: 0] += 1
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 9, weight: .semibold))
                            Text("换一换")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)

            LazyVGrid(columns: gridColumns, spacing: railRowSpacing) {
                ForEach(cards) { card in
                    Button {
                        open(card)
                    } label: {
                        CinemaPosterCard(card: card)
                    }
                    .buttonStyle(PhonePressStyle())
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    /// 「换一换」只做顺序轮转：不动内容，不重新请求，点一下就能看到新的一批。
    private func displayedCards(_ section: MobileCinemaSection) -> [MobileCinemaCard] {
        let seed = shuffleSeeds[section.kind] ?? 0
        guard seed > 0, section.cards.count > 1,
              section.kind == .exclusive || section.kind == .forYou else {
            return section.cards
        }
        let offset = (seed * 3) % section.cards.count
        return Array(section.cards[offset...]) + Array(section.cards[..<offset])
    }

    /// 能播的直接进详情；只有片名与海报的进跨源聚合页找源。
    private func open(_ card: MobileCinemaCard) {
        guard Date() >= swipeBlockUntil else { return }
        if let source = card.source, let item = card.item {
            path.append(.detail(source, item))
        } else {
            path.append(.aggregate(card.title))
        }
    }

    /// 横滑中：把这一段位移记成「正在滑动」，卡片点击统一在这里被吞掉。
    private func noteSwipe(_ value: DragGesture.Value) {
        let dx = abs(value.translation.width)
        let dy = abs(value.translation.height)
        guard dx > 8, dx > dy else { return }
        swipeBlockUntil = Date().addingTimeInterval(0.45)
    }

    /// 卡片点击的唯一出口：横滑中的那一下不生效。
    private func openDetail(_ source: CatalogSource, _ item: CatalogItem) {
        guard Date() >= swipeBlockUntil else { return }
        path.append(.detail(source, item))
    }

    // MARK: - 短剧题材

    /// 短剧题材轨：站点没分类时，这些词就是搜索关键词。
    private var shortTopicRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(ShortTopic.allCases) { topic in
                    PhoneChip(text: topic.rawValue, selected: shortTopic == topic) {
                        guard shortTopic != topic else { return }
                        withAnimation(.easeOut(duration: 0.2)) { shortTopic = topic }
                    }
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .padding(.bottom, 6)
    }

    private var shortDramaItems: [(CatalogSource, CatalogItem)] {
        var seen = Set<String>()
        return visibleSections
            .flatMap { section in section.items.map { (section.source, $0) } }
            .filter { seen.insert(MobileHotKey.normalize($0.1.title)).inserted }
    }

    @ViewBuilder
    private var shortDramaContent: some View {
        let items = shortDramaItems
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let hero = items.first {
                    shortDramaHero(hero.0, item: hero.1)
                        .padding(.horizontal, PhoneSpacing.page)
                        .padding(.top, 2)
                }
                if items.isEmpty {
                    if isLoading {
                        PhonePosterSkeletonGrid(rows: 2, columns: 2)
                            .padding(.horizontal, PhoneSpacing.page)
                    } else {
                        shortDramaEmpty
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("正在热播")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(theme.text)
                        Text("按站内顺序")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                        Spacer()
                    }
                    .padding(.horizontal, PhoneSpacing.page)

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                        GridItem(.flexible(), spacing: 10)],
                              spacing: 14) {
                        ForEach(Array(items.dropFirst().enumerated()), id: \.offset) { row in
                            Button {
                                openDetail(row.element.0, row.element.1)
                            } label: {
                                shortDramaCard(row.element.0, item: row.element.1)
                            }
                            .buttonStyle(PhonePressStyle())
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .refreshable { await reload(force: true) }
    }

    private func shortDramaHero(_ source: CatalogSource, item: CatalogItem) -> some View {
        Button {
            openDetail(source, item)
        } label: {
            CatalogWideBackdrop(source: source, urlString: item.coverURL, blur: 0)
                .frame(maxWidth: .infinity)
                .frame(height: 200)
                .overlay {
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.06), location: 0),
                        .init(color: .black.opacity(0.52), location: 0.62),
                        .init(color: .black.opacity(0.84), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("短剧热播")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.4), in: Capsule())
                        Spacer(minLength: 26)
                        Text(item.title)
                            .font(.system(size: 21, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        if let badge = item.episodeBadge {
                            Text(badge)
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(1)
                        }
                        Text("看全集")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.black.opacity(0.86))
                            .padding(.horizontal, 13)
                            .frame(height: 30)
                            .background(.white, in: Capsule())
                            .padding(.top, 2)
                    }
                    .padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(PhonePressStyle())
    }

    private var shortDramaEmpty: some View {
        VStack(spacing: 8) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 24))
                .foregroundStyle(theme.text4)
            Text("还没有搜到短剧")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.text2)
            Text("站点没有「短剧」分类时，会用「短剧 / 逆袭 / 甜宠」等关键词跨源搜一次。")
                .font(.system(size: 11))
                .foregroundStyle(theme.text3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 40)
    }

    /// 短剧：3:4 竖卡两列，封面下缘压「更新到第几集」，和横屏剧区分开。
    private func shortDramaCard(_ source: CatalogSource, item: CatalogItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                CatalogArtwork(source: source, urlString: item.coverURL, aspect: 3.0 / 4.0)
                LinearGradient(colors: [.clear, .black.opacity(0.5)],
                               startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
                if let badge = item.episodeBadge {
                    Text(badge)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.5), in: Capsule())
                        .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(item.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.text)
                .lineLimit(2)
            Text(source.name)
                .font(.system(size: 10))
                .foregroundStyle(theme.text4)
        }
    }

    private var categoryContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if sections.allSatisfy({ $0.items.isEmpty }) {
                    if isLoading {
                        // 分类还没回来：先铺骨架，别先喊「没有」。
                        VStack(alignment: .leading, spacing: 0) {
                            PhoneLoadingHint(title: "正在拾光…",
                                             subtitle: "正在按「\(category)」整理接入的源")
                                .padding(.top, 6)
                            PhonePosterSkeletonGrid(rows: 3)
                                .padding(.horizontal, PhoneSpacing.page)
                        }
                    } else {
                        emptyCategoryState
                    }
                } else {
                    sortBar
                        .padding(.bottom, 2)
                    ForEach(visibleSections) { section in
                        if !section.items.isEmpty {
                            sourceSectionBlock(section)
                        }
                    }
                    if enabledSources.count > 10 {
                        Text("仅展示前 10 个源 · 其余在「影院源」里切换")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 4)
                    }
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        // 左右滑换频道由页面顶层的 channelSwipe 统一接管。
        .refreshable { await reload(force: true) }
        .task(id: enrichKey) { await enrichReleaseDates() }
    }

    /// 一个源一段：源名 + 部数 + 「全部」，下面是海报墙与续页。
    /// 频道页把它收在最后当「全部」，分类墙也直接用它。
    @ViewBuilder
    private func sourceSectionBlock(_ section: CinemaRail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(section.source.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text("\(displayItems(section).count) 部")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer()
                Button {
                    path.append(.catalog(section.source))
                } label: {
                    Text("全部")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, PhoneSpacing.page)

            LazyVGrid(columns: isShortCategory
                          ? [GridItem(.flexible(), spacing: 10),
                             GridItem(.flexible(), spacing: 10)]
                          : Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                      spacing: 14) {
                ForEach(displayItems(section)) { item in
                    Button {
                        openDetail(section.source, item)
                    } label: {
                        if isShortCategory {
                            shortDramaCard(section.source, item: item)
                        } else {
                            MobilePosterCard(source: section.source, item: item)
                        }
                    }
                    .buttonStyle(PhonePressStyle())
                }
            }
            .padding(.horizontal, PhoneSpacing.page)

            if section.hasMore {
                MobilePagingFooter(isLoading: pagingSources.contains(section.source.id),
                                   hasMore: true,
                                   doneText: "") {
                    loadMore(section)
                }
            }
        }
    }

    /// 频道页最底部的「全部」：编排在上、全集在下，按源分组一格都不少。
    private var allSourcesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("全部")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(theme.text)
                Text("按源分组 · \(visibleSections.reduce(0) { $0 + $1.items.count }) 部")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PhoneSpacing.page)

            sortBar

            ForEach(visibleSections) { section in
                if !section.items.isEmpty {
                    sourceSectionBlock(section)
                }
            }

            if enabledSources.count > 10 {
                Text("仅展示前 10 个源 · 其余在「影院源」里切换")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
            }
        }
        .padding(.top, 8)
    }

    /// 排序条：一句话说明当前顺序，右边两枚切换。
    private var sortBar: some View {
        HStack(spacing: 6) {
            if isEnriching {
                ProgressView().controlSize(.mini).tint(theme.text4)
                Text("正在补 TMDB 上映日期…")
            } else {
                Text(sortMode == .latest ? "各源最新更新在上面" : "按上映日期从新到旧")
            }
            Spacer(minLength: 0)
            ForEach(CinemaSortMode.allCases) { mode in
                Button {
                    guard sortMode != mode else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.easeOut(duration: 0.18)) { sortRaw = mode.rawValue }
                } label: {
                    Text(mode.title)
                        .font(.system(size: 11, weight: sortMode == mode ? .semibold : .regular))
                        .foregroundStyle(sortMode == mode ? theme.text : theme.text3)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background {
                            Capsule().fill(sortMode == mode ? theme.surface2 : .clear)
                        }
                        .overlay {
                            if sortMode == mode { Capsule().stroke(theme.line, lineWidth: 0.5) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(theme.text4)
        .padding(.horizontal, PhoneSpacing.page)
    }

    /// 分类墙的展示顺序：默认跟随站点更新时间，切到「按上映」时用 TMDB 的日期重排。
    private func displayItems(_ section: CinemaRail) -> [CatalogItem] {
        guard sortMode == .release, MobileTMDB.isConfigured else { return section.items }
        return section.items.enumerated().sorted { lhs, rhs in
            let left = releaseDates.date(for: lhs.element.title)
            let right = releaseDates.date(for: rhs.element.title)
            if left == nil, right == nil { return lhs.offset < rhs.offset }
            if left == nil { return false }
            if right == nil { return true }
            return left! > right!
        }.map(\.element)
    }

    /// 切换排序 / 换分类 / 换一批数据时补一次上映日期；已经有记录的不会重复问。
    private var enrichKey: String {
        "\(sortRaw)|\(category)|\(visibleSections.map { $0.items.count }.reduce(0, +))"
    }

    private func enrichReleaseDates() async {
        guard sortMode == .release, MobileTMDB.isConfigured else { return }
        isEnriching = true
        await releaseDates.enrich(visibleSections.flatMap(\.items))
        isEnriching = false
    }

    /// 换频道：点 tab 与左右滑都走这里。
    private func selectCategory(_ raw: String) {
        guard raw != category else { return }
        let all = categoryOptions
        let from = all.firstIndex(of: category) ?? 0
        let to = all.firstIndex(of: raw) ?? from
        // 点隔了好几档的 tab 也一次滑到位，不能只挪一档。
        slideToChannel(to - from)
    }

    /// 整屏换页：先把当前这一屏顺着方向推出去，换内容，再从另一侧滑回原位。
    private func slideToChannel(_ delta: Int) {
        let all = categoryOptions
        guard let index = all.firstIndex(of: category) else { snapBack(); return }
        let next = min(max(index + delta, 0), all.count - 1)
        guard next != index else { snapBack(); return }
        let target = all[next]
        let width = UIScreen.main.bounds.width
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #if DEBUG
        NSLog("[LumaCinema] 换频道 %@ → %@ (%.2fs)", category, target, swipeDuration)
        #endif
        // 点 tab 时没有手指位移：先把邻页立起来，再和手指滑动走同一段动画。
        let cached = channelCache[target]
        if neighborKey != target {
            neighborKey = target
            neighborRails = cached ?? []
        }
        if cached == nil, !channelLoading.contains(target) {
            Task { await prefetchChannel(target) }
        }
        withAnimation(.spring(response: swipeDuration, dampingFraction: 0.92)) {
            pageDrag = delta > 0 ? -width : width
        }
        Task {
            try? await Task.sleep(for: .seconds(swipeDuration))
            // 邻页已经停在正中：这一刻把数据换成新频道，画面不跳。
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if hasAppliedFilters { clearApplied() }
                heroSelection = nil
                heroScrolled = false
                heroAmbient = nil
                if let cached { seedChannel(target, cached: cached) }
                category = target
                pageDrag = 0
                neighborKey = nil
                neighborRails = []
            }
            prefetchNeighbors()
        }
    }

    // MARK: - 空态与页脚

    private var emptyState: some View {
        // 和电视 / 图库共用同一张虚线空态卡，不再是影院自己一套。
        PhoneEmptyState(icon: "film.stack",
                        title: "影院还是空的",
                        message: "接入网盘，或导入 mac 上的影院源；海报、详情与播放都走本端直连。",
                        actionTitle: "接入影院源") {
            path.append(.cinemaSources)
        }
        .padding(.top, 24)
    }

    private var emptyRailsState: some View {
        PhoneEmptyState(icon: "antenna.radiowaves.left.and.right.slash",
                        title: sourceFilter != nil ? "这条源暂时没有回应" : "源里暂时没有可展示的内容",
                        message: "稍后可以重新整理一次，或去「影院源」里检查连接。",
                        actionTitle: "重新整理") {
            Task { await reload(force: true) }
        }
        .padding(.top, 14)
    }

    private var emptyCategoryState: some View {
        PhoneEmptyState(icon: "rectangle.stack",
                        title: "「\(category)」还没有内容",
                        message: categoryHint)
            .padding(.top, 24)
    }

    private var categoryHint: String {
        if enabledSources.isEmpty {
            return "先接入一个带「\(category)」分类的影院源。"
        }
        return "已接入的源没有对应分类，或该类目暂时为空。"
    }

    // MARK: - 加载

    private func reload(force: Bool = false) async {
        // 首页信息流自己取数据，不再为它拉频道导轨。
        guard !isFeedCategory else { return }
        let token = UUID()
        loadToken = token
        isLoading = rails.isEmpty && sections.isEmpty
        defer { if loadToken == token { isLoading = false } }

        // 刚拉过又刚切回来：直接用手上的这份，别为了「可能变了」再拉一遍。
        // 想强制换新就下拉刷新。
        let hasData = isAllCategory ? !rails.isEmpty : !sections.isEmpty
        if !force, hasData, let synced = channelSyncedAt[category],
           Date().timeIntervalSince(synced) < Self.channelFreshWindow {
            resumeItems = MobileProgressStore.shared.recent(limit: 6)
            return
        }

        // 1. 先用上次的目录缓存把导轨铺出来：切页回来立刻有内容，再等网络换新。
        await prefillFromCache(token: token)

        // 2. 网络结果逐条替换：哪个源先回来先更新哪条，不等全部。
        if isAllCategory {
            await loadRails(token: token)
        } else {
            await loadCategory(token: token)
        }
        guard loadToken == token, !Task.isCancelled else { return }
        channelSyncedAt[category] = Date()
        resumeItems = MobileProgressStore.shared.recent(limit: 6)
    }

    /// 站点自带的分类：把每个已接入源的一级分类并成一条轨。
    /// 分类清单变了就不再重排（否则点一下分类整条轨都在跳）。
    ///
    /// 十个源并发、缓存优先：以前是一个源一个源地等站点回话，弱网时抽屉里
    /// 那几组条件要等好几秒才出现；现在有缓存就立刻铺出来。
    private func refreshCategoryTitles() async {
        let targets = Array(enabledSources.prefix(10))
        guard !targets.isEmpty else {
            filterCategoriesLoaded = true
            return
        }
        let fetched = await withTaskGroup(of: (Int, [CatalogCategory]).self) { group in
            // 同时最多问 4 个站点：再多会和首页导轨抢带宽；缓存命中的基本是立刻回来。
            var iterator = targets.enumerated().makeIterator()
            for _ in 0..<min(4, targets.count) {
                guard let item = iterator.next() else { break }
                group.addTask { (item.offset, await Self.loadCategories(item.element)) }
            }
            var rows: [(Int, [CatalogCategory])] = []
            while let row = await group.next() {
                rows.append(row)
                guard let item = iterator.next() else { continue }
                group.addTask { (item.offset, await Self.loadCategories(item.element)) }
            }
            return rows.sorted { $0.0 < $1.0 }.map(\.1)
        }
        guard !Task.isCancelled else { return }

        var seen = Set<String>()
        var list: [String] = []
        var all: [CatalogCategory] = []
        for categories in fetched {
            for top in categories where seen.insert(top.title).inserted {
                list.append(top.title)
            }
            all.append(contentsOf: Self.flattened(categories))
        }
        if list != categoryTitles { categoryTitles = list }
        if all != filterCategories {
            filterCategories = all
            let options = Self.filterOptions(for: all)
            filterRegions = options.regions
            filterGenres = options.genres
            filterBadges = options.badges
        }
        filterCategoriesLoaded = true
        // 源被删 / 分类被站点改名后，当前分类可能已经不存在。
        if !categoryOptions.contains(category) { category = Self.feedKey }
    }

    private static func flattened(_ categories: [CatalogCategory]) -> [CatalogCategory] {
        categories.flatMap { [$0] + flattened($0.children ?? []) }
    }

    /// 一个源的分类：缓存优先，没缓存才问站点。
    private static func loadCategories(_ source: CatalogSource) async -> [CatalogCategory] {
        if let cached = await MobileCatalogClient.cachedCategories(source), !cached.isEmpty {
            return cached
        }
        return (try? await MobileCatalogClient.categories(source)) ?? []
    }

    private func prefillFromCache(token: UUID) async {
        let targets = Array(enabledSources.prefix(10))
        guard !targets.isEmpty else { return }
        if isAllCategory {
            guard rails.isEmpty || rails.map(\.id) != targets.map(\.id.uuidString) else { return }
            var cachedRails: [CinemaRail?] = []
            for source in targets {
                let page = await MobileCatalogClient.cachedHome(source, page: 1)
                cachedRails.append(page.map { CinemaRail(source: source,
                                                         items: $0.items,
                                                         page: $0.page,
                                                         hasMore: $0.hasMore) })
            }
            guard loadToken == token, cachedRails.contains(where: { $0 != nil }) else { return }
            rails = targets.enumerated().map { index, source in
                cachedRails[index] ?? CinemaRail(source: source, items: [])
            }
            return
        }
        let wanted = category
        var cachedSections: [CinemaRail?] = []
        for source in targets {
            guard let categories = await MobileCatalogClient.cachedCategories(source),
                  let match = Self.findCategory(categories, title: wanted),
                  let page = await MobileCatalogClient.cachedCategory(source, category: match, page: 1)
            else {
                cachedSections.append(nil)
                continue
            }
            cachedSections.append(CinemaRail(source: source,
                                             items: page.items,
                                             page: page.page,
                                             hasMore: page.hasMore,
                                             category: match))
        }
        guard loadToken == token, cachedSections.contains(where: { $0 != nil }) else { return }
        sections = targets.enumerated().compactMap { index, source in
            cachedSections[index] ?? (sections.first { $0.source.id == source.id })
        }
    }

    private func loadRails(token: UUID) async {
        let targets = Array(enabledSources.prefix(10))
        guard !targets.isEmpty else {
            rails = []
            return
        }
        // 先给每条源占位，网络回来再逐条替换，避免整页白屏。
        if rails.map(\.id) != targets.map(\.id.uuidString) {
            let cached = rails.filter { target in targets.contains { $0.id == target.source.id } }
            rails = targets.map { source in
                cached.first { $0.source.id == source.id } ?? CinemaRail(source: source, items: [])
            }
        }
        await withTaskGroup(of: CinemaRail.self) { group in
            for source in targets {
                group.addTask {
                    do {
                        let page = try await MobileCatalogClient.home(source, page: 1)
                        return CinemaRail(source: source,
                                          items: page.items,
                                          error: nil,
                                          page: page.page,
                                          hasMore: page.hasMore)
                    } catch {
                        return CinemaRail(source: source, items: [], error: error.localizedDescription)
                    }
                }
            }
            // 每回来一条就替换一条：只包含缓存占位的导轨不会被错误信息覆盖。
            for await rail in group {
                guard loadToken == token else {
                    group.cancelAll()
                    return
                }
                apply(rail)
            }
        }
    }

    /// 单条导轨的整体替换；缓存占位被网络结果替换时保留滚动位置。
    private func apply(_ rail: CinemaRail) {
        guard let index = rails.firstIndex(where: { $0.source.id == rail.source.id }) else {
            rails.append(rail)
            return
        }
        rails[index] = rail
    }

    private func loadCategory(token: UUID) async {
        let targets = Array(enabledSources.prefix(10))
        guard !targets.isEmpty else {
            sections = []
            return
        }
        let wanted = category
        // 特色频道（4K / 系列 / 合集 …）不是站点分类：交给共享引擎按关键词命中分类 + 搜索兜底，
        // 再按源拆回导轨。这样频道面板里补进来的每一项都有真实内容，而不是空页。
        if let special = Self.specialChannels.first(where: { $0.0 == wanted }) {
            let outcome = await MobileCatalogClient.browse(sources: targets,
                                                           query: CatalogFilterQuery(genre: special.1,
                                                                                     limit: 60))
            guard loadToken == token else { return }
            // 站点搜索是模糊的：搜「4K」会把「四天王 2」也算进来，这里只留字面命中的。
            let entries = outcome.entries.filter { Self.literalHit($0.item, keyword: special.1) }
            let grouped = Dictionary(grouping: entries, by: { $0.source.id })
            sections = targets.compactMap { source in
                guard let list = grouped[source.id], !list.isEmpty else { return nil }
                return CinemaRail(source: source,
                                  items: list.prefix(30).map(\.item),
                                  error: nil,
                                  page: 1,
                                  hasMore: false,
                                  category: nil)
            }
            return
        }
        // 短剧的兜底关键词提前取出来：闭包不捕获整个 View。
        let shortKeyword = isShortCategory ? shortTopic.keyword : nil
        let keyword = shortKeyword ?? wanted
        await withTaskGroup(of: CinemaRail.self) { group in
            for source in targets {
                group.addTask {
                    do {
                        let categories = try await MobileCatalogClient.categories(source)
                        if let match = Self.findCategory(categories, title: wanted) {
                            let outcome = await Self.categoryItems(source: source, match: match)
                            return CinemaRail(source: source,
                                              items: outcome.items,
                                              error: nil,
                                              page: outcome.page,
                                              hasMore: outcome.hasMore,
                                              category: match)
                        }
                        // 站点没有这一档：用关键词跨源搜一次，只留标题真的含这个词的。
                        let page = try await MobileCatalogClient.search(source,
                                                                        keyword: keyword,
                                                                        page: 1)
                        return CinemaRail(source: source,
                                          items: page.items.filter { Self.literalHit($0, keyword: keyword) },
                                          error: nil,
                                          page: page.page,
                                          hasMore: false,
                                          category: nil)
                    } catch {
                        return CinemaRail(source: source, items: [], error: error.localizedDescription)
                    }
                }
            }
            for await rail in group {
                guard loadToken == token else {
                    group.cancelAll()
                    return
                }
                applySection(rail)
            }
        }
    }

    private func applySection(_ rail: CinemaRail) {
        guard let index = sections.firstIndex(where: { $0.source.id == rail.source.id }) else {
            sections.append(rail)
            return
        }
        sections[index] = rail
    }

    /// 按源续页：接着该源下一页继续取，追加时按条目 id 去重；
    /// 整页都重复就停在这一页（避免站点回吐同一页时无限续页）。
    private func loadMore(_ rail: CinemaRail) {
        let source = rail.source
        guard rail.hasMore, !pagingSources.contains(source.id) else { return }
        pagingSources.insert(source.id)
        // 分类轨与关键词轨都落在频道页（sections），只有综合页的源轨走 rails。
        let isCategory = rail.category != nil || rail.keyword != nil
        let category = rail.category
        let keyword = rail.keyword
        let nextPage = rail.page + 1
        Task {
            defer { pagingSources.remove(source.id) }
            do {
                let page: CatalogPage
                if let category {
                    page = try await MobileCatalogClient.category(source, category: category, page: nextPage)
                } else if let keyword {
                    // 关键词轨续页：搜索接口本身会翻页（量子「演唱会」22 页），照旧只留字面命中的。
                    let found = try await MobileCatalogClient.search(source, keyword: keyword, page: nextPage)
                    page = CatalogPage(items: found.items.filter { Self.literalHit($0, keyword: keyword) },
                                       page: found.page,
                                       hasMore: found.hasMore)
                } else {
                    page = try await MobileCatalogClient.home(source, page: nextPage)
                }
                apply(page, to: source, isCategory: isCategory)
            } catch {
                // 续页失败就先停：滚动回调不会连发，用户再滑一次还能重试。
            }
        }
    }

    private func apply(_ page: CatalogPage, to source: CatalogSource, isCategory: Bool) {
        var list = isCategory ? sections : rails
        guard let index = list.firstIndex(where: { $0.source.id == source.id }) else { return }
        let known = Set(list[index].items.map(\.id))
        let fresh = page.items.filter { !known.contains($0.id) }
        list[index].items.append(contentsOf: fresh)
        list[index].page = page.page
        list[index].hasMore = page.hasMore && !fresh.isEmpty
        if isCategory { sections = list } else { rails = list }
    }

    /// 频道标准词 → 站点常见写法。
    /// 只收「换了词」的：电影→电影片、电视剧→连续剧、纪录片→记录片这类靠前缀 / 包含命不中的。
    private nonisolated static let channelAliases: [String: [String]] = [
        "电影": ["电影片"],
        "电视剧": ["连续剧", "国产剧", "剧集"],
        "纪录片": ["记录片", "纪实"],
        "动漫": ["动漫片", "动画片", "动画"],
        "综艺": ["综艺片"],
        "少儿": ["儿童", "亲子"],
        "体育": ["运动"]
    ]

    /// 频道词 → 站点分类。优先级：精确 > 别名 > 前缀 > 包含；
    /// 同分取更短的站点名，避免「电影解说」把「电影」抢走。
    private nonisolated static func findCategory(_ categories: [CatalogCategory],
                                                 title: String) -> CatalogCategory? {
        let flat = MobileCatalogClient.flatten(categories)
        let aliases = channelAliases[title] ?? []
        var best: (category: CatalogCategory, score: Int)?
        for candidate in flat {
            let score = matchScore(candidate.title, channel: title, aliases: aliases)
            guard score > 0 else { continue }
            if let current = best,
               score < current.score || (score == current.score && candidate.title.count >= current.category.title.count) {
                continue
            }
            best = (candidate, score)
        }
        return best?.category
    }

    private nonisolated static func matchScore(_ candidate: String,
                                               channel: String,
                                               aliases: [String]) -> Int {
        if candidate == channel { return 400 }
        if aliases.contains(candidate) { return 360 }
        for alias in aliases {
            if candidate.hasPrefix(alias) { return 300 - min(20, candidate.count - alias.count) }
            if alias.hasPrefix(candidate) { return 280 - min(20, alias.count - candidate.count) }
            if candidate.contains(alias) { return 220 }
        }
        return 0
    }

    /// 站点分类已经归到哪个频道：频道面板里不再重复列出（电影片→电影、记录片→纪录片）。
    private nonisolated static func canonicalChannel(for category: String) -> String? {
        for (channel, aliases) in channelAliases where aliases.contains(category) {
            return channel
        }
        return nil
    }

    /// 一级分类在多数苹果 CMS 站里只是壳：条目都挂在子分类下
    /// （实测电影片 t=1 只有 1 条，动作片 4,999 条）。命中一级分类且有子分类时，
    /// 把「父 + 前 4 个子分类」的第一页并起来，按更新时间取前 60 条。
    private nonisolated static func categoryItems(source: CatalogSource,
                                                  match: CatalogCategory) async -> (items: [CatalogItem],
                                                                                    page: Int,
                                                                                    hasMore: Bool) {
        let first = try? await MobileCatalogClient.category(source, category: match, page: 1)
        var items = first?.items ?? []
        let children = Array((match.children ?? []).prefix(4))
        guard !children.isEmpty else {
            return (items, first?.page ?? 1, first?.hasMore ?? false)
        }
        let extra = await withTaskGroup(of: [CatalogItem].self) { group in
            for child in children {
                group.addTask {
                    (try? await MobileCatalogClient.category(source, category: child, page: 1))?.items ?? []
                }
            }
            var all: [CatalogItem] = []
            for await part in group { all.append(contentsOf: part) }
            return all
        }
        items.append(contentsOf: extra)
        var seen = Set<String>()
        let merged = items
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.publishedAt ?? .distantPast) > ($1.publishedAt ?? .distantPast) }
        return (Array(merged.prefix(60)), 1, false)
    }

    /// 站点搜索是模糊的（搜「4K」会给「四天王 2」），只留标题 / 备注里真的出现这个词的。
    private nonisolated static func literalHit(_ item: CatalogItem, keyword: String) -> Bool {
        (item.title + " " + item.remark).localizedCaseInsensitiveContains(keyword)
    }
}

// MARK: - 导轨

struct CinemaRailSection: View {
    let rail: CinemaRail
    let isLoading: Bool
    var onOpenSource: () -> Void
    var onOpenItem: (CatalogItem) -> Void
    var onLoadMore: () -> Void

    @Environment(\.phoneTheme) private var theme

    private var statusText: String {
        if rail.error != nil { return "不可用" }
        if rail.items.isEmpty { return isLoading ? "读取中" : "暂无内容" }
        return "\(rail.items.count) 部"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(rail.source.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(statusText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer()
                if !rail.items.isEmpty {
                    Button(action: onOpenSource) {
                        HStack(spacing: 2) {
                            Text("全部").font(.system(size: 11.5))
                            Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .semibold))
                        }
                        .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)

            if let error = rail.error {
                Text(error)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                    .lineLimit(2)
                    .padding(.horizontal, PhoneSpacing.page)
            } else if rail.items.isEmpty {
                HStack(spacing: 10) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 11)
                            .fill(theme.surface2)
                            .frame(width: 112, height: 168)
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
                .opacity(0.7)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(rail.items) { item in
                            Button {
                                onOpenItem(item)
                            } label: {
                                MobilePosterCard(source: rail.source, item: item, width: 112)
                            }
                            .buttonStyle(PhonePressStyle())
                        }
                        // 轨道末尾的「继续加载」：滑到这里就自动续页，也能点。
                        if rail.hasMore {
                            Button(action: onLoadMore) {
                                VStack(spacing: 5) {
                                    Image(systemName: "arrow.down.circle")
                                        .font(.system(size: 18, weight: .regular))
                                    Text("继续加载")
                                        .font(.system(size: 10.5))
                                }
                                .foregroundStyle(theme.text3)
                                .frame(width: 84, height: 168)
                                .background(theme.surface2, in: RoundedRectangle(cornerRadius: 11))
                            }
                            .buttonStyle(.plain)
                            .onAppear {
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 250_000_000)
                                    onLoadMore()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                }
            }
        }
    }
}

private struct CinemaPoster: View {
    let source: CatalogSource
    let item: CatalogItem
    var width: CGFloat = 0

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            CatalogArtwork(source: source, urlString: item.coverURL, aspect: source.posterRatio)
                .frame(width: width == 0 ? nil : width)
            Text(item.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if let badge = item.episodeBadge {
                Text(badge)
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.text4)
                    .lineLimit(1)
            }
        }
        .frame(width: width == 0 ? nil : width, alignment: .leading)
    }
}

// MARK: - 源色板与角标

/// 每个源固定一种颜色：来源胶囊上的点、海报外框、投影都是同一色，和 mac 的卡片描边对齐。
enum MobileSourcePalette {
    static let colors: [Color] = [
        Color(red: 0.36, green: 0.62, blue: 1.0),
        Color(red: 0.72, green: 0.45, blue: 0.98),
        Color(red: 1.0, green: 0.52, blue: 0.56),
        Color(red: 0.36, green: 0.82, blue: 0.72),
        Color(red: 1.0, green: 0.70, blue: 0.36),
        Color(red: 0.55, green: 0.86, blue: 0.45),
        Color(red: 0.98, green: 0.58, blue: 0.86),
        Color(red: 0.45, green: 0.68, blue: 0.98)
    ]

    static func color(for source: CatalogSource) -> Color {
        color(forKey: source.id.uuidString + source.name)
    }

    static func color(forKey key: String) -> Color {
        // 用稳定哈希：每次启动颜色不能跳。
        var value = 5381
        for scalar in key.unicodeScalars {
            value = ((value << 5) &+ value) &+ Int(scalar.value)
        }
        return colors[abs(value) % colors.count]
    }
}

/// 编排结果的单次缓存：body 会随手指每帧重跑，而编排是 O(n) 的归一 + 排序，
/// 不缓存就会把横滑拖成幻灯片。只按 key 命中，不参与 SwiftUI 刷新。
final class CinemaBoardCache {
    private var store: [String: Any] = [:]

    func board<T>(_ key: String, build: () -> T) -> T {
        if let hit = store[key] as? T { return hit }
        let value = build()
        if store.count > 8 { store.removeAll(keepingCapacity: true) }
        store[key] = value
        return value
    }
}

/// 首页卡片封面：可播条目走源封面缓存；豆瓣 / TMDB 外链走带 Referer 的通用取图。
struct CinemaArtwork: View {
    let card: MobileCinemaCard
    @State private var image: UIImage?

    var body: some View {
        Color.black
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.3))
                }
            }
            .clipped()
            .task(id: card.posterURL) {
                guard !card.posterURL.isEmpty else { return }
                if let source = card.source {
                    image = await MobileArtworkCache.shared.image(for: source,
                                                                 urlString: card.posterURL)
                } else {
                    image = await MobileArtworkCache.shared.image(forURL: card.posterURL)
                }
            }
    }
}

/// 三列海报卡：左上名次 / N 源，右上评分，底部「上新 / 完结 / 更新至第 N 集」。
/// 外圈用一层极细的渐变描边 + 同色柔光，和 mac 海报卡同一套观感。
struct CinemaPosterCard: View {
    let card: MobileCinemaCard
    @Environment(\.phoneTheme) private var theme

    private var accent: Color {
        card.status == "上新" ? MobileTokens.Color.gold : MobileTokens.Color.goldDeep
    }

    /// 本地有播放记录时，右下角补一句「看至第 N 集」，和截图里的待看提示同构。
    private var progressText: String? {
        guard let source = card.source, let item = card.item,
              let progress = MobileProgressStore.shared.progress(sourceID: source.id,
                                                                 itemID: item.id) else { return nil }
        return progress.episode > 1 ? "看至第 \(progress.episode) 集" : "已看"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CinemaArtwork(card: card)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [accent.opacity(0.55),
                                                    Color.white.opacity(0.06),
                                                    accent.opacity(0.22)],
                                           startPoint: .topLeading,
                                           endPoint: .bottomTrailing),
                            lineWidth: 0.8
                        )
                }
                .overlay(alignment: .top) {
                    HStack(spacing: 4) {
                        if let badge = card.badge {
                            Text(badge)
                                .font(.system(size: 8, weight: .heavy))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1.5)
                                .background(.black.opacity(0.55),
                                            in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                        }
                        Spacer(minLength: 0)
                        if let rating = card.rating {
                            HStack(spacing: 2) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 6.5, weight: .bold))
                                Text(rating)
                                    .font(.system(size: 8.5, weight: .bold).monospacedDigit())
                            }
                            .foregroundStyle(Color(red: 1.0, green: 0.82, blue: 0.35))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .background(.black.opacity(0.5), in: Capsule())
                        }
                    }
                    .padding(5)
                }
                .overlay(alignment: .bottom) {
                    HStack(alignment: .bottom, spacing: 4) {
                        if let status = card.status {
                            Text(status)
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(status == "上新" ? .black.opacity(0.85) : .white)
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background {
                                    if status == "上新" {
                                        Capsule().fill(LinearGradient(colors: [MobileTokens.Color.gold,
                                                                              MobileTokens.Color.goldDeep],
                                                                     startPoint: .leading,
                                                                     endPoint: .trailing))
                                    } else {
                                        Capsule().fill(.black.opacity(0.55))
                                    }
                                }
                        }
                        Spacer(minLength: 0)
                        if let progressText {
                            Text(progressText)
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.5), in: Capsule())
                        }
                    }
                    .padding(5)
                }
                .shadow(color: accent.opacity(0.16), radius: 6, y: 3)

            Text(card.title)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 从站点 remark 里拆出 mac 那几种角标：评分、正片 / 已完结 / 更新至 N 集。
enum MobilePosterBadge {
    static func rating(_ remark: String) -> String? {
        guard let range = remark.range(of: #"\d+(?:\.\d+)?\s*分"#, options: .regularExpression) else {
            return nil
        }
        let matched = remark[range]
            .replacingOccurrences(of: "分", with: "")
            .trimmingCharacters(in: .whitespaces)
        return matched.isEmpty ? nil : matched
    }

    static func status(_ item: CatalogItem, source: CatalogSource) -> String? {
        let text = item.remark
        for token in ["已完结", "完结", "正片", "预告", "抢先版", "HD", "4K", "蓝光", "TS"] {
            if text.localizedCaseInsensitiveContains(token) {
                return token == "完结" ? "已完结" : token
            }
        }
        if let range = text.range(of: #"更新至[^·|,，\s]*"#, options: .regularExpression) {
            return String(text[range])
        }
        if let range = text.range(of: #"全\d+集"#, options: .regularExpression) {
            return String(text[range])
        }
        let head = text
            .components(separatedBy: CharacterSet(charactersIn: "·|,， "))
            .first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        if !head.isEmpty, head.count <= 8, rating(head) == nil {
            return head
        }
        return source.kind.isGallerySite ? "图集" : nil
    }
}

/// 海报卡：对齐 mac 的「未看 / 评分 / 状态」角标与彩色描边，
/// 按下会轻微缩小，点开前有反馈。
struct MobilePosterCard: View {
    let source: CatalogSource
    let item: CatalogItem
    var width: CGFloat?
    var showsTitle = true

    @Environment(\.phoneTheme) private var theme

    private var accent: Color { MobileSourcePalette.color(for: source) }
    private var progress: CatalogProgress? {
        MobileProgressStore.shared.progress(sourceID: source.id, itemID: item.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            poster
            if showsTitle {
                Text(item.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: width, alignment: .leading)
    }

    private var poster: some View {
        ZStack(alignment: .topLeading) {
            CatalogArtwork(source: source, urlString: item.coverURL, aspect: source.posterRatio)

            LinearGradient(colors: [.clear, .black.opacity(0.10), .black.opacity(0.62)],
                           startPoint: .center, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    watchPill
                    Spacer(minLength: 0)
                    if let rating = MobilePosterBadge.rating(item.remark) {
                        ratingPill(rating)
                    }
                }
                Spacer(minLength: 0)
                HStack {
                    if let status = MobilePosterBadge.status(item, source: source) {
                        Text(status)
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(accent.opacity(0.55), lineWidth: 1)
        }
        .shadow(color: accent.opacity(0.22), radius: 7, y: 3)
        .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
    }

    private var watchPill: some View {
        let position = progress?.seconds ?? 0
        let symbol = progress == nil ? "eye.slash" : (position > 0 ? "play.circle.fill" : "checkmark.circle.fill")
        let text = progress == nil ? "未看" : (position > 0 ? "看至 \(MobilePlayerModel.clock(position))" : "看过")
        return HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .bold))
            Text(text)
                .font(.system(size: 8.5, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 5)
        .padding(.vertical, 2.5)
        .background(.black.opacity(0.5), in: Capsule())
    }

    private func ratingPill(_ value: String) -> some View {
        HStack(spacing: 2) {
            Image(systemName: "star.fill")
                .font(.system(size: 7.5, weight: .bold))
            Text(value)
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
        }
        .foregroundStyle(Color(red: 1.0, green: 0.82, blue: 0.35))
        .padding(.horizontal, 5)
        .padding(.vertical, 2.5)
        .background(.black.opacity(0.5), in: Capsule())
    }
}

struct CinemaRailSkeleton: View {
    @Environment(\.phoneTheme) private var theme
    @State private var dim = false

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 11)
                    .fill(theme.surface2)
                    .frame(width: 112, height: 168)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PhoneSpacing.page)
        .opacity(dim ? 0.5 : 0.9)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                dim = true
            }
        }
    }
}

// MARK: - 影院源管理

/// 影院页右上的「源」：网盘账号 + 在线影院源，一个地方看全。
struct CinemaSourcesPage: View {
    @Binding var path: [MobileSourceRoute]

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @State private var store = MobileSourceStore.shared
    @State private var cloud = MobileCloudStore.shared
    @State private var showAddCloud = false
    @State private var showImporter = false
    @State private var showGuide = false
    /// 左滑展开的删除块：同一时刻只留一行。
    @State private var swipe = PhoneSwipeCoordinator()

    private var sources: [CatalogSource] { store.sources(for: .networkCinema) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section(title: "网盘", count: cloud.accounts.count) {
                    HStack(spacing: 8) {
                        Button("添加") { showAddCloud = true }
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.accent)
                        Button("导入") { showImporter = true }
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.text2)
                    }
                    .buttonStyle(.plain)
                } content: {
                    if cloud.accounts.isEmpty {
                        hintRow(icon: "externaldrive.badge.plus",
                                title: "还没有接入网盘",
                                subtitle: "支持 WebDAV：群晖、威联通、坚果云、Alist") {
                            showAddCloud = true
                        }
                    } else {
                        ForEach(cloud.accounts) { account in
                            row(icon: "externaldrive.fill",
                                iconTint: theme.accent,
                                title: account.name,
                                subtitle: "\(account.kindTitle) · \(account.baseURL)") {
                                path.append(.cloudAccount(account))
                            } menu: {
                                Button("删除", role: .destructive) {
                                    cloud.remove(account)
                                    toast.show("已删除 \(account.name)")
                                }
                            }
                        }
                    }
                }

                section(title: "在线影院", count: sources.count) {
                    Button("导入源") { showImporter = true }
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.accent)
                        .buttonStyle(.plain)
                } content: {
                    if sources.isEmpty {
                        hintRow(icon: "film.stack",
                                title: "还没有影院源",
                                subtitle: "从 mac 的「网络影院」导出配置后导入") {
                            showImporter = true
                        }
                    } else {
                        ForEach(sources) { source in
                            PhoneSwipeDelete(id: source.id.uuidString, coordinator: swipe) {
                                Task { toast.show(await store.remove(sourceID: source.id, scope: .networkCinema)) }
                            } content: {
                                row(icon: icon(for: source.kind),
                                    iconTint: theme.text2,
                                    title: source.name,
                                    subtitle: "\(source.kind.title) · \(source.host)",
                                    enabled: source.isEnabled) {
                                    guard source.isEnabled else {
                                        toast.show("这条源已停用，长按可启用")
                                        return
                                    }
                                    path.append(.catalog(source))
                                } menu: {
                                    Button(source.isEnabled ? "停用" : "启用") {
                                        store.setEnabled(!source.isEnabled,
                                                         sourceID: source.id,
                                                         scope: .networkCinema)
                                        toast.show(source.isEnabled ? "已停用" : "已启用")
                                    }
                                    Button("删除", role: .destructive) {
                                        Task { toast.show(await store.remove(sourceID: source.id, scope: .networkCinema)) }
                                    }
                                }
                            }
                        }
                    }
                }

                Button { showGuide = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "questionmark.circle").font(.system(size: 12))
                        Text("怎么把 mac 的源带过来").font(.system(size: 12))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(theme.text3)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, PhoneSpacing.page)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .background(theme.bg)
        .navigationTitle("影院源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(theme.bg, for: .navigationBar)
        .sheet(isPresented: $showAddCloud) {
            MobileCloudAddSheet { account, password in
                cloud.add(account, password: password)
                toast.show("已添加 \(account.name)")
            }
            .environment(\.phoneTheme, theme)
        }
        .sheet(isPresented: $showGuide) {
            MobileSourceGuideSheet {
                showGuide = false
                showImporter = true
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json],
                      allowsMultipleSelection: true) { result in
            handleImport(result)
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var messages: [String] = []
            for url in urls {
                do {
                    messages.append(try store.importFile(at: url))
                } catch {
                    messages.append(error.localizedDescription)
                }
            }
            toast.show(messages.joined(separator: " · "))
        case .failure(let error):
            toast.show("导入失败：\(error.localizedDescription)")
        }
    }

    private func icon(for kind: CatalogProviderKind) -> String {
        switch kind {
        case .maccms: return "film.stack"
        case .fofo, .ikanpp, .iyf: return "film"
        case .huangguo, .madou, .javgg: return "play.tv"
        default: return kind.isGallerySite ? "photo.on.rectangle.angled" : "globe"
        }
    }

    @ViewBuilder
    private func section<Actions: View, Content: View>(
        title: String,
        count: Int,
        @ViewBuilder actions: () -> Actions,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text("\(count)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer()
                actions()
            }
            .padding(.horizontal, PhoneSpacing.page)
            VStack(spacing: 0) { content() }
                .padding(.horizontal, 12)
                .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.line, lineWidth: 0.5))
                .padding(.horizontal, PhoneSpacing.page)
        }
    }

    @ViewBuilder
    private func row(icon: String,
                     iconTint: Color,
                     title: String,
                     subtitle: String,
                     enabled: Bool = true,
                     action: @escaping () -> Void,
                     @ViewBuilder menu: @escaping () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(theme.surface2)
                    .frame(width: 36, height: 36)
                    .overlay(Image(systemName: icon)
                        .font(.system(size: 14))
                        .foregroundStyle(iconTint))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(enabled ? theme.text : theme.text3)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if !enabled {
                    Text("已停用")
                        .font(.system(size: 9))
                        .foregroundStyle(theme.text4)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(theme.surface3, in: Capsule())
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.text4)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu(menuItems: menu)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 47)
        }
    }

    private func hintRow(icon: String, title: String, subtitle: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(theme.surface2)
                    .frame(width: 36, height: 36)
                    .overlay(Image(systemName: icon)
                        .font(.system(size: 14))
                        .foregroundStyle(theme.text3))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(theme.text2)
                    Text(subtitle).font(.system(size: 10.5)).foregroundStyle(theme.text4)
                }
                Spacer()
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.accent)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 通用按钮

struct PrimaryButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(theme.accent, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }
}

// MARK: - 轮播主色氛围

/// 首屏数据还没到时先顶住轮播那一块：底部同样溶解进页面，不留一条硬边。
struct CinemaHeroPlaceholder: View {
    let height: CGFloat

    var body: some View {
        LinearGradient(stops: [
            .init(color: .black, location: 0),
            .init(color: .black.opacity(0.94), location: 0.60),
            .init(color: .black.opacity(0.55), location: 0.82),
            .init(color: .black.opacity(0.12), location: 0.94),
            .init(color: .clear, location: 1)
        ], startPoint: .top, endPoint: .bottom)
        .frame(maxWidth: .infinity)
        .frame(height: height)
    }
}

/// 轮播封面主色铺下来的一层氛围：顶部最浓，往下慢慢化回页面底色。
/// 轮播图底部溶解到它上面，栏目再从它上面长出来，整屏是一个色场。
struct CinemaAmbientWash: View {
    let tint: Color?
    let height: CGFloat

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        Group {
            if let tint {
                LinearGradient(stops: [
                    .init(color: tint.opacity(theme.isDark ? 0.42 : 0.34), location: 0),
                    .init(color: tint.opacity(theme.isDark ? 0.24 : 0.18), location: 0.34),
                    .init(color: tint.opacity(0.08), location: 0.62),
                    .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .allowsHitTesting(false)
    }
}
#endif