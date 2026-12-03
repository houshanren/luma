#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

/// 影院页：网盘与在线影院的合集。
/// 顶部只保留「综合 / 电影 / 电视剧 …」一条分类轨，默认综合；
/// 综合按源分导轨（谁接入得多，谁就自然排前面），分类则按源分组的海报墙。
struct PhoneCinemaView: View {
    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @State private var store = MobileSourceStore.shared
    @State private var cloud = MobileCloudStore.shared

    @State private var path: [MobileSourceRoute] = []
    /// 顶部分类与来源记忆在本机：下次进来就是你上次停的那一屏。
    @AppStorage(SettingsKeys.mobileCinemaCategory) private var categoryRaw = PhoneCinemaView.allTitle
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
    /// 正在续页的源：同一条源同一时间只发一次，滑到底不会重复请求。
    @State private var pagingSources: Set<UUID> = []
    /// 分类墙的排序：默认「最新更新」，可切成按 TMDB 上映日期。
    @AppStorage(SettingsKeys.mobileCinemaSort) private var sortRaw = "latest"
    @State private var isEnriching = false
    @State private var releaseDates = MobileReleaseDates.shared
    /// 推荐页二级筛选；切走不记忆，回到推荐页先看综合。
    @State private var feed: CinemaFeed = .recommend
    /// 续看：只在推荐页出现，取本机最近 6 条，导轨里找不到的会跳过。
    @State private var resumeItems: [CatalogProgress] = []
    /// 短剧题材；切走不记忆，回到短剧先看「全部」。
    @State private var shortTopic: ShortTopic = .all
    /// 热播榜口径与另两档榜单缓存。
    @State private var hotBoard: HotBoard = .network
    @State private var doubanHot: [MobileHotItem] = []
    @State private var tmdbHot: [MobileHotItem] = []

    /// 推荐页的二级筛选：推荐 / 正在热播 / 新片上线 / 高分口碑。
    /// 只影响内容排序，不记忆：切走再回来回到「推荐」。
    private enum CinemaFeed: String, CaseIterable, Identifiable {
        case recommend
        case hot
        case fresh
        case top

        var id: String { rawValue }

        var title: String {
            switch self {
            case .recommend: return "推荐"
            case .hot: return "正在热播"
            case .fresh: return "新片上线"
            case .top: return "高分口碑"
            }
        }
    }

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

    /// 热播榜的三档口径：全网（本地算分）/ 豆瓣 / TMDB。
    private enum HotBoard: String, CaseIterable, Identifiable {
        case network = "全网"
        case douban = "豆瓣"
        case tmdb = "TMDB"

        var id: String { rawValue }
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

    /// 综合页：跨源导轨，不分站点分类。
    static let allTitle = "综合"
    /// 短剧固定排在综合后面：它是影院里最常翻的一档，不能因为源没报就消失。
    static let shortPlayTitle = "短剧"

    /// 默认频道：首页 + 我们固定聚合的几档。站点自带分类会接在后面。
    static let defaultChannels = ["首页", "短剧", "电视剧", "电影", "综艺", "动漫", "纪录片"]
    /// 频道面板里可以补充的频道。
    static let extraChannels = ["少儿", "体育", "知识", "音乐", "资讯", "游戏", "AI短剧", "纪录片", "人文", "生活"]
    /// 特色频道：点了直接用这个词搜全站。
    static let specialChannels: [(String, String)] = [
        ("4K 专区", "4K"), ("系列片", "系列"), ("演员合集", "合集"),
        ("获奖片单", "获奖"), ("冷门佳片", "冷门"), ("AI 短剧", "AI")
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

    /// 一级分类轨：推荐（综合） → 短剧 → 固定的六个大类 → 站点自带的其他分类。
    /// 固定项先排：站点没报分类时，顶栏也不会只剩「推荐」一项。
    private var categoryOptions: [String] {
        var list: [String] = []
        for title in savedChannels {
            let raw = internalCategory(title)
            if !list.contains(raw) { list.append(raw) }
        }
        if list.isEmpty { list = [Self.allTitle] }
        for title in categoryTitles {
            guard title != "推荐" else { continue }
            let covered = list.contains { $0 == title || (title.count > 1 && title.contains($0)) }
            if !covered { list.append(title) }
        }
        return list
    }

    /// 我的频道（展示名）：没存过就用默认那一组。
    private var savedChannels: [String] {
        let parts = channelListRaw
            .split(separator: "|")
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? Self.defaultChannels : parts
    }

    private func internalCategory(_ title: String) -> String {
        title == "首页" ? Self.allTitle : title
    }

    private func saveChannels(_ list: [String]) {
        channelListRaw = list.joined(separator: "|")
    }

    /// 「综合」对外叫「推荐」：内部值不变，老的本地记忆照样能对上。
    private func railTitle(_ raw: String) -> String {
        raw == Self.allTitle ? "首页" : raw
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
            VStack(spacing: 0) {
                cinemaTopBar
                    .padding(.top, 6)
                // 频道条：首页 + 短剧 / 电视剧 / 电影…，末尾「⋯」打开频道面板。
                categoryRail
                    .padding(.top, 8)
                // 推荐页：二级筛选（正在热播 / 新片上线 / 高分口碑）代替来源轨；
                // 分类页：来源仍然有用（按源分组的海报墙）。
                if isAllCategory {
                    feedRail
                } else if isShortCategory {
                    shortTopicRail
                } else {
                    sourceRail
                }
                content
                    // 综合 / 电影 / 短剧…切换时淡入淡出，不再是硬切。
                    .animation(.easeOut(duration: 0.2), value: category)
                    .animation(.easeOut(duration: 0.2), value: feed)
            }
            .background(theme.bg)
            .navigationBarHidden(true)
            .navigationDestination(for: MobileSourceRoute.self) { route in
                switch route {
                case .catalog(let source):
                    MobileCatalogBrowseView(source: source, path: $path)
                case .detail(let source, let item):
                    MobileCatalogDetailView(source: source, item: item,
                                            onOpenPerson: { path.append(.person($0)) })
                case .cloudAccount(let account):
                    MobileCloudBrowseView(account: account)
                case .cinemaSources:
                    CinemaSourcesPage(path: $path)
                case .person(let name):
                    MobilePersonPage(name: name, path: $path)
                case .aggregate(let title):
                    MobileTitleAggregatePage(title: title, path: $path)
                case .resourceLatest:
                    MobileResourceLatestPage(path: $path)
                case .television, .tvSources, .resourceSites:
                    EmptyView()
                }
            }
        }
        .overlay {
            if showFilterDrawer {
                filterDrawer
                    .transition(.move(edge: .leading).combined(with: .opacity))
                    .zIndex(2)
            }
        }
        .animation(.easeOut(duration: 0.22), value: showFilterDrawer)
        .sheet(isPresented: $showChannelManager) {
            channelManager
                .environment(\.phoneTheme, theme)
                .presentationDetents([.large])
        }
        .fullScreenCover(isPresented: $showSearch) {
            MobileGlobalSearchView(sources: enabledSources,
                                   scopes: searchScopes,
                                   initialKeyword: searchSeed)
                .environment(\.phoneTheme, theme)
        }
        // 分类轨跟着源走：源增减时补拉一次站点分类，不必每次切分类都请求。
        .task(id: sourcesKey) { await refreshCategoryTitles() }
        .task(id: feed) {
            guard feed == .hot else { return }
            await MobileHotStore.shared.loadIfNeeded()
            doubanHot = MobileHotStore.shared.douban
            tmdbHot = MobileHotStore.shared.tmdb
        }
        .task(id: reloadKey) {
            await reload()
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_PROGRESS=1 造两条续看记录
            seedDevProgressIfNeeded()
            openDevCinemaItemIfNeeded()
            openDevPersonIfNeeded()
            openDevAggregateIfNeeded()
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
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_FEED=hot 直接落在热播榜。
            if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_FEED"],
               let hit = CinemaFeed(rawValue: raw) {
                feed = hit
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_CATEGORY=电影
            if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_CATEGORY"], !raw.isEmpty {
                category = raw
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_SOURCE=1 先选中第一个来源，再看搜索范围胶囊
            if ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_SOURCE"] == "1",
               let first = enabledSources.first {
                sourceFilter = first.id
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_CINEMA_SEARCH=悬疑 直接开全库搜索
            if let query = ProcessInfo.processInfo.environment["LUMA_DEV_CINEMA_SEARCH"],
               !query.isEmpty {
                searchSeed = query == "1" ? "" : query
                showSearch = true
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
        for rail in rails + sections {
            if let item = rail.items.first(where: { $0.title.contains(wanted) }) {
                path.append(.detail(rail.source, item))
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

    /// 顶栏：左抽屉 + 搜索 + 筛选 + 频道面板。参考主流长视频 App 的顶栏骨架。
    private var cinemaTopBar: some View {
        HStack(spacing: 9) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.easeOut(duration: 0.22)) { showFilterDrawer = true }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.text)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开筛选")

            HStack(spacing: 0) {
                Button {
                    showSearch = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12, weight: .medium))
                        Text("搜片名 · 演员 · 分类")
                            .font(.system(size: 12))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(theme.text4)
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Rectangle()
                    .fill(theme.line2)
                    .frame(width: 0.5, height: 14)

                Button {
                    withAnimation(.easeOut(duration: 0.22)) { showFilterDrawer = true }
                } label: {
                    Text("筛选")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.text2)
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                }
                .buttonStyle(.plain)
            }
            .background(Capsule().fill(theme.surface2))

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showChannelManager = true
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.text2)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(theme.surface2))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("全部频道")
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.bottom, 2)
    }

    /// 频道条：首页 + 短剧 / 电视剧 / 电影…，末尾「⋯」打开频道面板。
    private var categoryRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 18) {
                ForEach(categoryOptions, id: \.self) { raw in
                    Button {
                        guard category != raw else { return }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeOut(duration: 0.2)) { category = raw }
                    } label: {
                        VStack(spacing: 4) {
                            Text(railTitle(raw))
                                .font(.system(size: 16, weight: category == raw ? .bold : .regular))
                                .foregroundStyle(category == raw ? theme.text : theme.text3)
                            Capsule()
                                .fill(category == raw ? theme.text : .clear)
                                .frame(width: 16, height: 2)
                        }
                        .fixedSize()
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    showChannelManager = true
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.text3)
                        .frame(width: 26, height: 26)
                        .padding(.bottom, 6)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .padding(.bottom, 2)
    }

    // MARK: - 左侧筛选抽屉

    private var filterDrawer: some View {
        ZStack(alignment: .leading) {
            Color.black.opacity(0.34)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.22)) { showFilterDrawer = false }
                }

            VStack(spacing: 0) {
                HStack {
                    Text("筛选")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(theme.text)
                    Spacer(minLength: 0)
                    Button {
                        withAnimation(.easeOut(duration: 0.22)) { showFilterDrawer = false }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.text3)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(theme.surface2))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 58)
                .padding(.bottom, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        drawerRow("频道",
                                  options: categoryOptions.map { railTitle($0) },
                                  selected: railTitle(category)) { picked in
                            category = internalCategory(picked)
                        }

                        drawerHint("地区 / 类型 / 年份：点一下就用这个词搜全站")

                        drawerRow("地区",
                                  options: ["内地", "中国香港", "中国台湾", "韩国", "美国", "日本", "泰国", "英国"],
                                  selected: drawerRegion) { picked in
                            drawerRegion = picked
                            searchFor(picked)
                        }

                        drawerRow("类型",
                                  options: ["青春", "古装", "爱情", "都市", "喜剧", "战争", "悬疑", "犯罪", "科幻", "家庭", "动作", "历史"],
                                  selected: drawerGenre) { picked in
                            drawerGenre = picked
                            searchFor(picked)
                        }

                        drawerRow("年份",
                                  options: ["即将上线", "2026", "2025", "2024", "2023", "2022"],
                                  selected: drawerYear) { picked in
                            drawerYear = picked
                            searchFor(picked)
                        }

                        drawerRow("必看",
                                  options: ["豆瓣高分", "热度破万", "新片上线", "独播", "自制"],
                                  selected: drawerMust ?? "") { picked in
                            drawerMust = picked
                            searchFor(picked)
                        }

                        drawerRow("排序",
                                  options: ["最新更新", "按上映"],
                                  selected: sortMode.title) { picked in
                            sortRaw = picked == "按上映" ? CinemaSortMode.release.rawValue : CinemaSortMode.latest.rawValue
                        }

                        drawerRow("来源",
                                  options: ["全部来源"] + enabledSources.map(\.name),
                                  selected: sourceName) { picked in
                            if picked == "全部来源" {
                                sourceFilter = nil
                            } else if let hit = enabledSources.first(where: { $0.name == picked }) {
                                sourceFilter = hit.id
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 26)
                }

                HStack(spacing: 10) {
                    Button {
                        drawerRegion = "全部"
                        drawerGenre = "全部"
                        drawerYear = "全部"
                        drawerMust = nil
                        sortRaw = CinemaSortMode.latest.rawValue
                        sourceFilter = nil
                    } label: {
                        Text("重置")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.text2)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(RoundedRectangle(cornerRadius: 10).fill(theme.surface2))
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeOut(duration: 0.22)) { showFilterDrawer = false }
                    } label: {
                        Text("完成")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.bg)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .background(RoundedRectangle(cornerRadius: 10).fill(theme.text))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                // 底部要让开悬浮 tab 栏，按钮才不被压住。
                .padding(.bottom, 104)
            }
            .frame(width: 322)
            .frame(maxHeight: .infinity)
            .background(theme.bg)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 0,
                                              bottomLeadingRadius: 0,
                                              bottomTrailingRadius: 20,
                                              topTrailingRadius: 20))
            .ignoresSafeArea(edges: .vertical)
        }
    }

    private var sourceName: String {
        guard let id = sourceFilter,
              let hit = enabledSources.first(where: { $0.id == id }) else { return "全部来源" }
        return hit.name
    }

    private func searchFor(_ word: String) {
        searchSeed = word
        withAnimation(.easeOut(duration: 0.22)) { showFilterDrawer = false }
        showSearch = true
    }

    private func drawerRow(_ title: String,
                           options: [String],
                           selected: String,
                           onPick: @escaping (String) -> Void) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.text4)
                .frame(width: 30, alignment: .leading)
                .padding(.top, 6)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(options, id: \.self) { option in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onPick(option)
                        } label: {
                            Text(option)
                                .font(.system(size: 12, weight: selected == option ? .semibold : .regular))
                                .foregroundStyle(selected == option ? theme.bg : theme.text2)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background {
                                    Capsule().fill(selected == option ? theme.text : theme.surface2)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func drawerHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5))
            .foregroundStyle(theme.text4)
    }

    // MARK: - 右侧频道面板

    private var channelManager: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("我的频道")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(theme.text)
                        Spacer(minLength: 0)
                        Text("点 ✕ 移除")
                            .font(.system(size: 9.5))
                            .foregroundStyle(theme.text4)
                    }

                    LazyVGrid(columns: channelColumns, spacing: 8) {
                        ForEach(savedChannels, id: \.self) { name in
                            Button {
                                category = internalCategory(name)
                                showChannelManager = false
                            } label: {
                                channelTile(name)
                                    .overlay(alignment: .topTrailing) {
                                        if savedChannels.count > 2 {
                                            Button {
                                                var list = savedChannels
                                                list.removeAll { $0 == name }
                                                saveChannels(list)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 7, weight: .bold))
                                                    .foregroundStyle(theme.text4)
                                                    .frame(width: 15, height: 15)
                                                    .background(Circle().fill(theme.bg))
                                            }
                                            .buttonStyle(.plain)
                                            .offset(x: 3, y: -3)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }

                        RoundedRectangle(cornerRadius: 9)
                            .stroke(theme.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .frame(height: 44)
                            .overlay {
                                Text("从下方添加")
                                    .font(.system(size: 9))
                                    .foregroundStyle(theme.text4)
                            }
                    }

                    Text("精选频道")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(theme.text)

                    LazyVGrid(columns: channelColumns, spacing: 8) {
                        ForEach(addableChannels, id: \.self) { name in
                            Button {
                                saveChannels(savedChannels + [name])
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

                    Text("特色频道")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(theme.text)

                    LazyVGrid(columns: channelColumns, spacing: 8) {
                        ForEach(Self.specialChannels, id: \.0) { name, keyword in
                            Button {
                                showChannelManager = false
                                searchSeed = keyword
                                showSearch = true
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

                    Text("特色频道点了直接用这个词搜全站；精选频道会加进上面的频道条。")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                }
                .padding(16)
            }
            .background(theme.bg)
            .navigationTitle("全部频道")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showChannelManager = false }
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                }
            }
        }
    }

    private var channelColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
    }

    private var addableChannels: [String] {
        var list = Self.defaultChannels + Self.extraChannels + categoryTitles
        var seen = Set<String>()
        return list.filter { name in
            guard !savedChannels.contains(name) else { return false }
            return seen.insert(name).inserted
        }
    }

    private func channelTile(_ name: String, dashed: Bool = false) -> some View {
        Text(name)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(theme.text)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background {
                RoundedRectangle(cornerRadius: 9)
                    .fill(dashed ? .clear : theme.surface2)
            }
            .overlay {
                if dashed {
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(theme.line2, lineWidth: 0.5)
                }
            }
    }

    /// 推荐页二级筛选：细胶囊，和分类轨区分层级。
    private var feedRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(CinemaFeed.allCases) { item in
                    PhoneChip(text: item.title, selected: feed == item) {
                        guard feed != item else { return }
                        withAnimation(.easeOut(duration: 0.2)) { feed = item }
                    }
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .padding(.bottom, 6)
    }

    /// 第二级：来源。比分类小一号，网盘也并进这一行，不再单独占一块大卡片。
    @ViewBuilder
    private var sourceRail: some View {
        if enabledSources.count > 1 || sourceFilter != nil || !cloud.accounts.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    PhoneChip(text: "全部来源", selected: sourceFilter == nil) {
                        withAnimation(.easeOut(duration: 0.18)) { sourceFilter = nil }
                    }
                    ForEach(enabledSources) { source in
                        PhoneChip(text: source.name,
                                  selected: sourceFilter == source.id,
                                  dot: MobileSourcePalette.color(for: source),
                                  tag: store.isHostSource(source.id) ? "主机" : nil) {
                            withAnimation(.easeOut(duration: 0.18)) { sourceFilter = source.id }
                        }
                    }
                    // 网盘跟来源同一行：同一件事（内容从哪来），不再单独成块。
                    ForEach(cloud.accounts) { account in
                        Button {
                            path.append(.cloudAccount(account))
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "externaldrive.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(theme.text3)
                                Text(account.name)
                                    .font(.system(size: 12))
                                    .foregroundStyle(theme.text2)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 11)
                            .frame(height: 32)
                            .background(theme.surface2, in: Capsule())
                            .overlay(Capsule().stroke(theme.line, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
            .padding(.bottom, 6)
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if isShortCategory {
            shortDramaContent
        } else if isAllCategory {
            railsContent
        } else {
            categoryContent
        }
    }

    private var visibleRails: [CinemaRail] {
        guard let sourceFilter else { return rails }
        return rails.filter { $0.source.id == sourceFilter }
    }

    /// 轮播候选：默认直接取全网热播的最前面几条，热度最高的先出。
    /// 首页还没回来时退回各源导轨的前几条，保证首屏不会空着。
    private var heroEntries: [PhoneHeroCarousel.Entry] {
        var list: [PhoneHeroCarousel.Entry] = []
        var seen = Set<String>()
        for hot in hotNetworkItems where !hot.posterURL.isEmpty {
            guard let source = hot.source, let item = hot.item,
                  seen.insert(MobileHotKey.normalize(item.title)).inserted else { continue }
            list.append(PhoneHeroCarousel.Entry(source: source, item: item))
            if list.count >= 6 { break }
        }
        if !list.isEmpty { return list }

        for rail in visibleRails {
            for item in rail.items where !item.coverURL.isEmpty {
                guard seen.insert(MobileHotKey.normalize(item.title)).inserted else { continue }
                list.append(PhoneHeroCarousel.Entry(source: rail.source, item: item))
                if list.count >= 6 { return list }
            }
        }
        return list
    }

    private var visibleSections: [CinemaRail] {
        guard let sourceFilter else { return sections }
        return sections.filter { $0.source.id == sourceFilter }
    }

    /// 全网热播：各源首页回来后在本地算分，不额外发一次请求。
    private var hotNetworkItems: [MobileHotItem] {
        MobileHotItem.network(rails: visibleRails, limit: 18)
    }

    /// 热播轨要把轮播里已经露过脸的片名去掉，同一屏不重复；
    /// 去掉后名次重新从 1 排，不然会出现「第一条是第 7 名」。
    private var hotRailItems: [MobileHotItem] {
        let heroKeys = Set(heroEntries.map { MobileHotKey.normalize($0.item.title) })
        var list = hotNetworkItems.filter { !heroKeys.contains(MobileHotKey.normalize($0.title)) }
        for index in list.indices {
            list[index].rank = index + 1
            list[index].badge = "\(index + 1)"
        }
        return list
    }

    /// 页面级去重：轮播 / 热播已经出现过的片名，下面的源导轨不再重复。
    /// 各源之间不做互相去重 —— 每条导轨代表的是这个源自己现在有什么。
    private var dedupedRails: [CinemaRail] {
        var shown = Set(heroEntries.map { MobileHotKey.normalize($0.item.title) })
        shown.formUnion(hotRailItems.map { MobileHotKey.normalize($0.title) })
        return visibleRails.map { rail in
            var copy = rail
            copy.items = rail.items.filter { !shown.contains(MobileHotKey.normalize($0.title)) }
            return copy
        }
        .filter { !$0.items.isEmpty || $0.error != nil }
    }

    private var railsContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if feed == .recommend {
                    recommendContent
                } else {
                    feedContent
                }
            }
            .padding(.top, 2)
            .padding(.bottom, 24)
        }
        .refreshable { await reload() }
    }

    // MARK: 推荐首页

    @ViewBuilder
    private var recommendContent: some View {
        if let hero = heroEntries.first {
            feedHeroCard(hero)
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 2)
            heroCaption(hero)
                .padding(.horizontal, PhoneSpacing.page)
        }

        quickEntries
            .padding(.top, 2)

        if !resumeRows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                sectionHeader(title: "继续观看",
                              detail: "跨设备同步",
                              actionTitle: nil,
                              action: {})
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(resumeRows.prefix(6).enumerated()), id: \.offset) { row in
                            resumeCard(row.element.0, source: row.element.1, item: row.element.2)
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                }
            }
        }

        if !hotRailItems.isEmpty {
            editorialCard(Array(hotRailItems.prefix(3)))
                .padding(.horizontal, PhoneSpacing.page)
        }

        if !hotRailItems.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(title: "正在热播",
                              detail: "按全网热度",
                              actionTitle: "完整榜单",
                              action: { feed = .hot })
                hotGrid
            }
        }

        if !enabledSources.isEmpty {
            if visibleRails.isEmpty {
                if isLoading { CinemaRailSkeleton() } else { emptyRailsState }
            } else {
                ForEach(dedupedRails) { rail in
                    CinemaRailSection(rail: rail,
                                      isLoading: isLoading,
                                      onOpenSource: { path.append(.catalog(rail.source)) },
                                      onOpenItem: { item in
                                          path.append(.detail(rail.source, item))
                                      },
                                      onLoadMore: { loadMore(rail) })
                }
            }
        } else if isLoading {
            CinemaRailSkeleton()
        } else {
            emptyState
        }
    }

    /// 首屏大卡：一张图讲完「是什么、几个源能播、值不值得点」。
    private func feedHeroCard(_ entry: PhoneHeroCarousel.Entry) -> some View {
        let count = heroSourceCount(entry)
        let rating = MobilePosterBadge.rating(entry.item.remark)
        return Button {
            path.append(.detail(entry.source, entry.item))
        } label: {
            // 先定高再叠字：`scaledToFill` 的图会把 ZStack 撑到原始比例，
            // 底部对齐的标题就会被裁到可视区外。
            CatalogWideBackdrop(source: entry.source, urlString: entry.item.coverURL, blur: 0)
                .frame(maxWidth: .infinity)
                .frame(height: 232)
                .overlay {
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.10), location: 0),
                        .init(color: .black.opacity(0.18), location: 0.40),
                        .init(color: .black.opacity(0.78), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 5) {
                            heroTag("\(count) 源可播")
                            heroTag("跨源合并")
                            Spacer()
                            if let rating {
                                Text("豆瓣 \(rating)")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.9))
                            }
                        }
                        Spacer(minLength: 30)
                        Text(entry.item.title)
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text(entry.item.episodeBadge ?? entry.source.name)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                        HStack(spacing: 8) {
                            HStack(spacing: 5) {
                                Image(systemName: "play.fill").font(.system(size: 10, weight: .bold))
                                Text("播放")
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
                        .padding(.top, 2)
                    }
                    .padding(16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PhonePressStyle())
    }

    private func heroTag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.black.opacity(0.4), in: Capsule())
    }

    /// 大卡下面那行聚合说明：只有真实统计，不写「热度 9821」这种算不出来的数。
    private func heroCaption(_ entry: PhoneHeroCarousel.Entry) -> some View {
        let key = MobileHotKey.normalize(entry.item.title)
        let sources = visibleRails.filter { rail in
            rail.items.contains { MobileHotKey.normalize($0.title) == key }
        }
        let fresh = sources.filter { rail in
            rail.items.contains {
                MobileHotKey.normalize($0.title) == key
                    && ($0.publishedAt.map { Calendar.current.isDateInToday($0) } ?? false)
            }
        }.count
        var parts = ["全网 \(max(1, sources.count)) 个源合并"]
        if let rating = MobilePosterBadge.rating(entry.item.remark) {
            parts.append("豆瓣 \(rating)")
        }
        if fresh > 0 {
            parts.append("今天有 \(fresh) 个源更新了这部")
        }
        return Text(parts.joined(separator: " · "))
            .font(.system(size: 10.5))
            .foregroundStyle(theme.text4)
            .lineLimit(2)
    }

    private func heroSourceCount(_ entry: PhoneHeroCarousel.Entry) -> Int {
        let key = MobileHotKey.normalize(entry.item.title)
        let count = visibleRails.filter { rail in
            rail.items.contains { MobileHotKey.normalize($0.title) == key }
        }.count
        return max(1, count)
    }

    /// 四个快捷入口：都落在已有筛选上，不做空壳。
    private var quickEntries: some View {
        HStack(spacing: 0) {
            quickEntry("排行榜", icon: "chart.bar.fill", tint: Color(red: 0.78, green: 0.55, blue: 0.24)) {
                feed = .hot
            }
            quickEntry("全部电影", icon: "film.fill", tint: Color(red: 0.29, green: 0.47, blue: 0.78)) {
                category = "电影"
            }
            quickEntry("今日上新", icon: "sparkles", tint: Color(red: 0.75, green: 0.35, blue: 0.35)) {
                feed = .fresh
            }
            quickEntry("高分口碑", icon: "star.fill", tint: Color(red: 0.33, green: 0.55, blue: 0.42)) {
                feed = .top
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private func quickEntry(_ title: String, icon: String, tint: Color,
                            action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { action() }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text3)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PhonePressStyle())
    }

    /// 五列小海报：热播榜在首屏就能看到前十，不用横向滑。
    private var hotGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5),
                  spacing: 12) {
            ForEach(Array(hotRailItems.prefix(10))) { entry in
                if let source = entry.source, let item = entry.item {
                    Button {
                        path.append(.detail(source, item))
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            ZStack(alignment: .topLeading) {
                                CatalogArtwork(source: source, urlString: item.coverURL)
                                if let badge = entry.badge {
                                    Text(badge)
                                        .font(.system(size: 8, weight: .heavy))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 3)
                                        .padding(.vertical, 1.5)
                                        .background(.black.opacity(0.55),
                                                    in: RoundedRectangle(cornerRadius: 3))
                                        .padding(4)
                                }
                            }
                            Text(item.title)
                                .font(.system(size: 9.5))
                                .foregroundStyle(theme.text)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(PhonePressStyle())
                }
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    /// 编辑手记：用跨源合并结果自动成稿，写清挑片口径，不冒充分人工撰写。
    private func editorialCard(_ picks: [MobileHotItem]) -> some View {
        let total = visibleRails.reduce(0) { $0 + $1.items.count }
        return VStack(alignment: .leading, spacing: 9) {
            Text("CURATED · 本周")
                .font(.system(size: 8.5, weight: .semibold))
                .kerning(1.4)
                .foregroundStyle(theme.accent)
            Text("本周 \(max(1, visibleRails.count)) 个源更新了 \(total) 部，先看这 3 部")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(theme.text)
                .lineLimit(2)
            Text("按「几个源同时推荐 + 站点评分」挑，不做人工打分。")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text3)
            HStack(spacing: 8) {
                ForEach(picks) { entry in
                    if let source = entry.source, let item = entry.item {
                        VStack(alignment: .leading, spacing: 3) {
                            CatalogArtwork(source: source, urlString: item.coverURL)
                                .frame(width: 66)
                            Text(item.title)
                                .font(.system(size: 9))
                                .foregroundStyle(theme.text2)
                                .lineLimit(1)
                                .frame(width: 66, alignment: .leading)
                        }
                    }
                }
            }
            .padding(.top, 2)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [theme.accentSoft, theme.surface],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(theme.accent.opacity(0.22), lineWidth: 0.5)
        }
    }

    // MARK: - 推荐页二级筛选

    /// 继续观看：只认导轨里还能找到的条目，找不到的（源被删/换页）不硬造卡片。
    private var resumeRows: [(CatalogProgress, CatalogSource, CatalogItem)] {
        resumeItems.compactMap { progress in
            guard let rail = rails.first(where: { $0.source.id == progress.sourceID }),
                  let item = rail.items.first(where: { $0.id == progress.itemID }) else {
                return nil
            }
            return (progress, rail.source, item)
        }
    }

    private func resumeCard(_ progress: CatalogProgress,
                            source: CatalogSource,
                            item: CatalogItem) -> some View {
        Button {
            path.append(.detail(source, item))
        } label: {
            CatalogWideBackdrop(source: source, urlString: item.coverURL)
                .frame(width: 208, height: 84)
                .overlay {
                    LinearGradient(colors: [.black.opacity(0.06), .black.opacity(0.76)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("第 \(progress.episode) 集 · \(MobilePlayerModel.clock(progress.seconds))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.24))
                                Capsule().fill(.white.opacity(0.92))
                                    .frame(width: max(3, geo.size.width * resumeRatio(progress)))
                            }
                        }
                        .frame(height: 2.5)
                    }
                    .padding(10)
                }
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(PhonePressStyle())
    }

    private func resumeRatio(_ progress: CatalogProgress) -> CGFloat {
        guard progress.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, progress.seconds / progress.duration)))
    }

    /// 正在热播 / 新片上线 / 高分口碑：都用首屏已经拉回来的导轨数据重排，
    /// 不额外发请求；热门排序只认跨源合并后的结果。
    private var feedEntries: [(CatalogSource, CatalogItem)] {
        let merged: [(CatalogSource, CatalogItem)] = rails.flatMap { rail in
            rail.items.map { (rail.source, $0) }
        }
        switch feed {
        case .recommend:
            return []
        case .hot:
            return MobileHotItem.network(rails: rails).compactMap { entry in
                guard let source = entry.source, let item = entry.item else { return nil }
                return (source, item)
            }
        case .fresh:
            var seen = Set<String>()
            return merged
                .sorted { ($0.1.publishedAt ?? .distantPast) > ($1.1.publishedAt ?? .distantPast) }
                .filter { seen.insert(MobileHotKey.normalize($0.1.title)).inserted }
        case .top:
            func score(_ item: CatalogItem) -> Double {
                Double(MobilePosterBadge.rating(item.remark) ?? "") ?? 0
            }
            var seen = Set<String>()
            return merged
                .filter { score($0.1) >= 8 }
                .sorted { score($0.1) > score($1.1) }
                .filter { seen.insert(MobileHotKey.normalize($0.1.title)).inserted }
        }
    }

    @ViewBuilder
    private var feedContent: some View {
        if feed == .hot {
            hotBoardContent
        } else {
            let entries = feedEntries
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(feed.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text("\(entries.count) 部")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer()
            }
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.top, 4)

            if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 26))
                        .foregroundStyle(theme.text4)
                    Text(isLoading ? "正在整理…" : "暂时没有符合的片子")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.text2)
                    Text("换个筛选看看，或下拉刷新。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.text3)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 56)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                          spacing: 14) {
                    ForEach(Array(entries.enumerated()), id: \.offset) { row in
                        Button {
                            path.append(.detail(row.element.0, row.element.1))
                        } label: {
                            MobilePosterCard(source: row.element.0, item: row.element.1)
                        }
                        .buttonStyle(PhonePressStyle())
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
        }
    }

    // MARK: 热播榜

    private var hotBoardItems: [MobileHotItem] {
        switch hotBoard {
        case .network: return hotNetworkItems
        case .douban: return doubanHot
        case .tmdb: return tmdbHot
        }
    }

    @ViewBuilder
    private var hotBoardContent: some View {
        HStack(spacing: 6) {
            ForEach(HotBoard.allCases) { board in
                PhoneChip(text: board.rawValue, selected: hotBoard == board) {
                    guard hotBoard != board else { return }
                    withAnimation(.easeOut(duration: 0.2)) { hotBoard = board }
                }
            }
            Spacer()
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 4)

        let items = hotBoardItems
        if items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "chart.bar")
                    .font(.system(size: 26))
                    .foregroundStyle(theme.text4)
                Text(hotBoard == .network ? "正在统计全网热度…" : "这一档还没有接上")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text2)
                Text(hotBoard == .network
                     ? "等源首页回来，会自动算分。"
                     : "在「我的 › 刮削与资料」里配置后再看。")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text3)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 50)
        } else {
            if let first = items.first {
                hotRankHero(first, rank: 1)
                    .padding(.horizontal, PhoneSpacing.page)
            }
            if items.count > 1 {
                HStack(spacing: 10) {
                    ForEach(Array(items.dropFirst().prefix(2).enumerated()), id: \.offset) { row in
                        hotRankCard(row.element, rank: row.offset + 2)
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
            VStack(spacing: 0) {
                ForEach(Array(items.dropFirst(3).prefix(7).enumerated()), id: \.offset) { row in
                    hotRankRow(row.element, rank: row.offset + 4)
                }
            }
            Text("热度 = 多源覆盖 × 30 + 源内名次 + 上新新鲜度 + 评分加权，归一到 10000。没有播放量，就不写播放量。")
                .font(.system(size: 9.5))
                .foregroundStyle(theme.text4)
                .lineSpacing(2)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.surface2, in: RoundedRectangle(cornerRadius: 9))
                .padding(.horizontal, PhoneSpacing.page)
        }
    }

    private func hotRankHero(_ entry: MobileHotItem, rank: Int) -> some View {
        Button {
            openHot(entry)
        } label: {
            hotArtwork(entry)
                .frame(maxWidth: .infinity)
                .frame(height: 196)
                .overlay {
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.05), location: 0),
                        .init(color: .black.opacity(0.55), location: 0.60),
                        .init(color: .black.opacity(0.85), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(format: "%02d", rank))
                            .font(.system(size: 34, weight: .heavy, design: .serif))
                            .foregroundStyle(.white.opacity(0.92))
                        Text(entry.title)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        Text(entry.subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                    }
                    .padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PhonePressStyle())
    }

    private func hotRankCard(_ entry: MobileHotItem, rank: Int) -> some View {
        Button {
            openHot(entry)
        } label: {
            ZStack(alignment: .bottomLeading) {
                hotPoster(entry)
                    .frame(maxWidth: .infinity)
                LinearGradient(colors: [.black.opacity(0.02), .black.opacity(0.84)],
                               startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "%02d", rank))
                        .font(.system(size: 20, weight: .heavy, design: .serif))
                        .foregroundStyle(.white.opacity(0.92))
                    Text(entry.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(entry.subtitle)
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
                .padding(10)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PhonePressStyle())
    }

    private func hotRankRow(_ entry: MobileHotItem, rank: Int) -> some View {
        Button {
            openHot(entry)
        } label: {
            HStack(spacing: 10) {
                Text(String(format: "%02d", rank))
                    .font(.system(size: 14, weight: .bold, design: .serif))
                    .foregroundStyle(theme.text4)
                    .frame(width: 22, alignment: .leading)
                hotPoster(entry)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    Text(entry.subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                // 全网档没有播放量，右侧不重复写名次；豆瓣 / TMDB 档才显示分数。
                if hotBoard != .network, let badge = entry.badge {
                    Text(badge)
                        .font(.system(size: 11, weight: .bold, design: .serif))
                        .foregroundStyle(theme.accent)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func hotArtwork(_ entry: MobileHotItem) -> some View {
        if let source = entry.source, let item = entry.item {
            CatalogWideBackdrop(source: source, urlString: item.coverURL, blur: 0)
        } else {
            RemoteArtwork(urlString: entry.posterURL, aspect: 16.0 / 9.0)
        }
    }

    @ViewBuilder
    private func hotPoster(_ entry: MobileHotItem) -> some View {
        if let source = entry.source, let item = entry.item {
            CatalogArtwork(source: source, urlString: item.coverURL)
        } else {
            RemoteArtwork(urlString: entry.posterURL, aspect: 2.0 / 3.0)
        }
    }

    private func openHot(_ entry: MobileHotItem) {
        if let source = entry.source, let item = entry.item {
            path.append(.detail(source, item))
        } else {
            path.append(.aggregate(entry.title))
        }
    }

    // MARK: - 续看

    // 续看已收进「我的 › 观看足迹」：首页不再铺一条重复的大卡。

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
                                path.append(.detail(row.element.0, row.element.1))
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
        .refreshable { await reload() }
    }

    private func shortDramaHero(_ source: CatalogSource, item: CatalogItem) -> some View {
        Button {
            path.append(.detail(source, item))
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
                                            path.append(.detail(section.source, item))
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
                    }
                    if enabledSources.count > 6 {
                        Text("仅展示前 6 个源 · 其余在「影院源」里切换")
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
        // 分类墙里左右滑直接换分类（综合页有横向导轨，不抢手势）。
        .simultaneousGesture(categorySwipe)
        .refreshable { await reload() }
        .task(id: enrichKey) { await enrichReleaseDates() }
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

    private var categorySwipe: some Gesture {
        DragGesture(minimumDistance: 28)
            .onEnded { value in
                guard abs(value.translation.width) > 70,
                      abs(value.translation.height) < 60 else { return }
                stepCategory(value.translation.width < 0 ? 1 : -1)
            }
    }

    private func stepCategory(_ delta: Int) {
        let all = categoryOptions
        guard let index = all.firstIndex(of: category) else { return }
        let next = min(max(index + delta, 0), all.count - 1)
        guard next != index else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.2)) { category = all[next] }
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
            Task { await reload() }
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

    private func sectionHeader(title: String, detail: String?, actionTitle: String?,
                               action: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.text)
            if let detail {
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
            }
            Spacer()
            if let actionTitle {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    // MARK: - 加载

    private func reload() async {
        let token = UUID()
        loadToken = token
        isLoading = rails.isEmpty && sections.isEmpty
        defer { if loadToken == token { isLoading = false } }

        // 1. 先用上次的目录缓存把导轨铺出来：切页回来立刻有内容，再等网络换新。
        await prefillFromCache(token: token)

        // 2. 网络结果逐条替换：哪个源先回来先更新哪条，不等全部。
        if isAllCategory {
            await loadRails(token: token)
        } else {
            await loadCategory(token: token)
        }
        resumeItems = MobileProgressStore.shared.recent(limit: 6)
    }

    /// 站点自带的分类：把每个已接入源的一级分类并成一条轨。
    /// 分类清单变了就不再重排（否则点一下分类整条轨都在跳）。
    private func refreshCategoryTitles() async {
        var seen = Set<String>()
        var list: [String] = []
        for source in Array(enabledSources.prefix(6)) {
            var categories: [CatalogCategory] = []
            if let live = try? await MobileCatalogClient.categories(source) {
                categories = live
            }
            if categories.isEmpty, let cached = await MobileCatalogClient.cachedCategories(source) {
                categories = cached
            }
            for top in categories where seen.insert(top.title).inserted {
                list.append(top.title)
            }
        }
        guard !Task.isCancelled else { return }
        if list != categoryTitles { categoryTitles = list }
        // 源被删 / 分类被站点改名后，当前分类可能已经不存在（综合与短剧永远保留）。
        if !isAllCategory, !categoryOptions.contains(category) { category = Self.allTitle }
    }

    private func prefillFromCache(token: UUID) async {
        let targets = Array(enabledSources.prefix(6))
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
        let targets = Array(enabledSources.prefix(6))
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
        let targets = Array(enabledSources.prefix(6))
        guard !targets.isEmpty else {
            sections = []
            return
        }
        let wanted = category
        // 短剧的兜底关键词提前取出来：闭包不捕获整个 View。
        let shortKeyword = isShortCategory ? shortTopic.keyword : nil
        await withTaskGroup(of: CinemaRail.self) { group in
            for source in targets {
                group.addTask {
                    do {
                        let categories = try await MobileCatalogClient.categories(source)
                        if let match = Self.findCategory(categories, title: wanted) {
                            let page = try await MobileCatalogClient.category(source,
                                                                             category: match,
                                                                             page: 1)
                            return CinemaRail(source: source,
                                              items: page.items,
                                              error: nil,
                                              page: page.page,
                                              hasMore: page.hasMore,
                                              category: match)
                        }
                        // 站点没有「短剧」分类：用题材关键词跨源搜一次，单页返回。
                        if let shortKeyword {
                            let page = try await MobileCatalogClient.search(source,
                                                                            keyword: shortKeyword,
                                                                            page: 1)
                            return CinemaRail(source: source,
                                              items: page.items,
                                              error: nil,
                                              page: page.page,
                                              hasMore: false,
                                              category: nil)
                        }
                        return CinemaRail(source: source, items: [])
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
        let isCategory = rail.category != nil
        let category = rail.category
        let nextPage = rail.page + 1
        Task {
            defer { pagingSources.remove(source.id) }
            do {
                let page: CatalogPage
                if let category {
                    page = try await MobileCatalogClient.category(source, category: category, page: nextPage)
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

    private nonisolated static func findCategory(_ categories: [CatalogCategory],
                                     title: String) -> CatalogCategory? {
        let flat = MobileCatalogClient.flatten(categories)
        if let exact = flat.first(where: { $0.title == title }) { return exact }
        // 站点分类名常带后缀（「电影片」「电视剧」「连续剧」），退一步做包含匹配。
        return flat.first { candidate in
            candidate.title.contains(title) || title.contains(candidate.title)
        }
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
                                    store.remove(sourceID: source.id, scope: .networkCinema)
                                    toast.show("已删除 \(source.name)")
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
#endif