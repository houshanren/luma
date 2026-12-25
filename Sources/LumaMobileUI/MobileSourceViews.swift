#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import LumaDomain
import LumaMobileKit
import LumaSourceKit

// MARK: - 路由

enum MobileSourceRoute: Hashable {
    case catalog(CatalogSource)
    case television(TVPlaylist)
    case detail(CatalogSource, CatalogItem)
    case cloudAccount(MobileCloudAccount)
    case cinemaSources
    case tvSources
    /// 资源页的站点收口页：按综合 / 图集 / 影视分节的全部站点。
    case resourceSites
    /// 演员页：和详情页一样推进导航栈，可返回。
    case person(String)
    /// 作品聚合页：带着片名直接进「这部片分别在哪些源里」，可返回。
    case aggregate(String)
    /// 资源页的「全站最新」：所有资源站混成一条按时间倒序的流。
    case resourceLatest
}

/// 聚合搜索用的站点集合：影院 + 资源站，同一站点只留一份。
@MainActor
func mobileAggregateSearchSources() -> [CatalogSource] {
    mobileSources(for: .all)
}

/// 在线影院与在线资源彻底隔离：详情页的「来源」只能在自己的域里找，
/// 不跨到另一条产品线去。`.all` 只留给站点管理类页面。
enum MobileCatalogScope: Equatable {
    case all, cinema, resource
}

@MainActor
func mobileSources(for scope: MobileCatalogScope) -> [CatalogSource] {
    let store = MobileSourceStore.shared
    let all: [CatalogSource]
    switch scope {
    case .all:
        all = store.cinemaSources + store.sources(for: .catalogResource)
    case .cinema:
        all = store.cinemaSources
    case .resource:
        all = store.sources(for: .catalogResource)
    }
    var seen = Set<UUID>()
    return all.filter { $0.isEnabled && seen.insert($0.id).inserted }
}

/// 从源本身判断它属于哪个域：详情页换源、演员页与作品聚合页都靠它收口，
/// 不需要每个入口各写一遍。
@MainActor
func mobileScope(for source: CatalogSource) -> MobileCatalogScope {
    source.kind.domain == .networkCinema ? .cinema : .resource
}

// MARK: - 源清单（资源 / 影院 / 电视共用）

/// 「把 mac 的源带到 iPhone」说明，三处共用同一份步骤。
struct MobileSourceGuideSheet: View {
    var onImport: () -> Void
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        PhoneSheet(title: "把 mac 的源带到 iPhone",
                   subtitle: "两端用同一份 luma.sources 格式、同一套解析器，导入后各端自己连站点。") {
            PhoneSheetRow(icon: "1.circle", title: "在 mac 上导出",
                          subtitle: "网络资源 / 网络影院 / 网络电视 三个页面各有「导出配置」") {}
                .allowsHitTesting(false)
            PhoneSheetRow(icon: "2.circle", title: "传到 iPhone",
                          subtitle: "AirDrop 到「文件」，或存进「我的 iPhone › 拾光」") {}
                .allowsHitTesting(false)
            PhoneSheetRow(icon: "3.circle", title: "在拾光里导入",
                          subtitle: "点「导入源 › 从文件导入 JSON」，可一次多选") {}
                .allowsHitTesting(false)
            PhoneSheetRow(icon: "info.circle", title: "解析逻辑只写一份",
                          subtitle: "站点改版时改 LumaSourceKit，mac / iPhone / iPad 同时生效") {}
                .allowsHitTesting(false)
            PrimaryButton(title: "选文件导入", action: onImport)
        }
        .environment(\.phoneTheme, theme)
    }
}

struct MobileSourceLibraryView: View {
    let scope: SourceTransferScope
    /// 作为「我的」里的导航页使用时跳过自带的导航栈与标题栏。
    var embedded = false

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @State private var store = MobileSourceStore.shared
    @State private var showImporter = false
    @State private var showGuide = false
    @State private var showAddMenu = false
    @State private var path: [MobileSourceRoute] = []
    /// 左滑展开的删除块：同一时刻只留一行。
    @State private var swipe = PhoneSwipeCoordinator()

    var body: some View {
        Group {
            if embedded {
                pageBody
            } else {
                NavigationStack(path: $path) {
                    pageBody
                        .navigationBarHidden(true)
                }
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json],
                      allowsMultipleSelection: true) { result in
            handleImport(result)
        }
        .sheet(isPresented: $showGuide) { guideSheet }
        .confirmationDialog("添加 \(scope.title) 源",
                            isPresented: $showAddMenu,
                            titleVisibility: .visible) {
            Button("从文件导入 JSON") { showImporter = true }
            Button("导入后放哪里？") { showGuide = true }
        }
        .task {
            #if DEBUG
            // 截图与冒烟用：SIMCTL_CHILD_LUMA_DEV_OPEN_SOURCE=量子资源
            if let name = ProcessInfo.processInfo.environment["LUMA_DEV_OPEN_SOURCE"],
               path.isEmpty {
                if scope == .television,
                   let playlist = store.television.first(where: { $0.name.contains(name) }) {
                    path.append(.television(playlist))
                } else if let source = store.sources(for: scope).first(where: { $0.name.contains(name) }) {
                    path.append(.catalog(source))
                }
            }
            #endif
        }
    }

    private var pageBody: some View {
        VStack(spacing: 0) {
            toolbar
            if items.isEmpty {
                emptyState
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(items) { row in
                            sourceRow(row)
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
            }
        }
        .background(theme.bg)
        .navigationDestination(for: MobileSourceRoute.self) { route in
            switch route {
            case .catalog(let source):
                MobileCatalogBrowseView(source: source, path: $path)
            case .television(let playlist):
                MobileTVChannelsView(playlist: playlist)
            case .detail(let source, let item):
                MobileCatalogDetailView(source: source, item: item,
                                        onOpenPerson: { path.append(.person($0)) },
                                        scope: scope == .catalogResource ? .resource : .cinema)
            case .cloudAccount(let account):
                MobileCloudBrowseView(account: account)
            case .person(let name):
                if scope == .catalogResource {
                    ResourcePersonWorksPage(name: name, path: $path)
                } else {
                    MobilePersonPage(name: name, path: $path)
                }
            case .aggregate(let title):
                MobileTitleAggregatePage(title: title, path: $path,
                                         scope: scope == .catalogResource ? .resource : .cinema)
            case .resourceLatest:
                MobileResourceLatestPage(path: $path)
            case .cinemaSources, .tvSources, .resourceSites:
                EmptyView()
            }
        }
    }

    // MARK: - 数据

    private enum Row: Identifiable {
        case catalog(CatalogSource)
        case playlist(TVPlaylist)

        var id: String {
            switch self {
            case .catalog(let source): return source.id.uuidString
            case .playlist(let playlist): return playlist.id.uuidString
            }
        }
    }

    private var items: [Row] {
        switch scope {
        case .television: return store.television.map { .playlist($0) }
        default: return store.sources(for: scope).map { .catalog($0) }
        }
    }

    // MARK: - 顶部

    private var toolbar: some View {
        HStack(spacing: 8) {
            Text(items.isEmpty ? "还没有源" : "\(items.count) 个源")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text3)
            Spacer()
            Button { showGuide = true } label: {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(theme.text2)
                    .frame(width: 30, height: 30)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            Button { showAddMenu = true } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus").font(.system(size: 11.5, weight: .semibold))
                    Text("导入源").font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(theme.accent)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.bottom, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            PhoneEmptyState(icon: scope.symbol,
                            title: "还没有添加\(scope.title)源",
                            message: emptyMessage,
                            actionTitle: "导入 JSON 配置") {
                showImporter = true
            }
            Button { showGuide = true } label: {
                Text("看看怎么把 mac 上的源带过来")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.accent)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 20)
        }
        .padding(.top, 26)
    }

    private var emptyMessage: String {
        switch scope {
        case .catalogResource:
            return "在 mac 上「网络资源」页导出配置，把 json 放进「文件 › 我的 iPhone › 拾光」，或直接选文件导入。"
        case .networkCinema:
            return "在 mac 上「网络影院」页导出配置后导入。iOS 用同一套解析器直接连站点。"
        case .television:
            return "在 mac 上「网络电视」页导出配置；内嵌播放列表的源导入后不用再联网拉列表。"
        }
    }

    // MARK: - 行

    @ViewBuilder
    private func sourceRow(_ row: Row) -> some View {
        switch row {
        case .catalog(let source):
            PhoneSwipeDelete(id: source.id.uuidString, coordinator: swipe) {
                Task { toast.show(await store.remove(sourceID: source.id, scope: scope)) }
            } content: {
                Button {
                    open(source)
                } label: {
                    HStack(spacing: 11) {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(theme.surface2)
                            .frame(width: 38, height: 38)
                            .overlay(Image(systemName: icon(for: source.kind))
                                .font(.system(size: 15))
                                .foregroundStyle(theme.text2))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text(source.name)
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(theme.text)
                                    .lineLimit(1)
                                if !source.isEnabled {
                                    Text("已停用")
                                        .font(.system(size: 9))
                                        .foregroundStyle(theme.text4)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(theme.surface3, in: Capsule())
                                }
                            }
                            Text("\(source.kind.title) · \(source.host)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.text4)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Text(source.cookieState.needsAttention ? "需登录" : "直连")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(source.cookieState.needsAttention ? theme.warn : theme.ok)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(theme.surface2, in: Capsule())
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.text4)
                    }
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(source.isEnabled ? "停用" : "启用") {
                        store.setEnabled(!source.isEnabled, sourceID: source.id, scope: scope)
                        toast.show(source.isEnabled ? "已停用 \(source.name)" : "已启用 \(source.name)")
                    }
                    Button("删除", role: .destructive) {
                        Task { toast.show(await store.remove(sourceID: source.id, scope: scope)) }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 49)
            }

        case .playlist(let playlist):
            PhoneSwipeDelete(id: playlist.id.uuidString, coordinator: swipe) {
                Task { toast.show(await store.remove(sourceID: playlist.id, scope: .television)) }
            } content: {
                Button {
                    path.append(.television(playlist))
                } label: {
                    HStack(spacing: 11) {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(theme.surface2)
                            .frame(width: 38, height: 38)
                            .overlay(Image(systemName: "tv")
                                .font(.system(size: 15))
                                .foregroundStyle(theme.text2))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(playlist.name)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(theme.text)
                                .lineLimit(1)
                            Text("\(playlist.region.title) · \(playlist.inlinePlaylist?.isEmpty == false ? "内嵌列表" : playlist.urlString)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.text4)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(theme.text4)
                    }
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("删除", role: .destructive) {
                        Task { toast.show(await store.remove(sourceID: playlist.id, scope: .television)) }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 49)
            }
        }
    }

    // MARK: - 动作

    private func open(_ source: CatalogSource) {
        guard source.isEnabled else {
            toast.show("这条源已停用，长按可以启用")
            return
        }
        path.append(.catalog(source))
    }

    private func icon(for kind: CatalogProviderKind) -> String {
        switch kind {
        case .maccms: return "film.stack"
        case .fofo, .ikanpp, .iyf: return "film"
        case .huangguo: return "play.tv"
        default: return kind.isGallerySite ? "photo.on.rectangle.angled" : "globe"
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

    // MARK: - 说明

    private var guideSheet: some View {
        MobileSourceGuideSheet {
            showGuide = false
            showImporter = true
        }
    }
}

// MARK: - 站点浏览

struct MobileCatalogBrowseView: View {
    let source: CatalogSource
    @Binding var path: [MobileSourceRoute]

    @Environment(\.phoneTheme) private var theme
    @State private var categories: [CatalogCategory] = []
    /// 分类选择按源分别记住：下次打开同一个源仍停在上次的分类。
    @AppStorage private var groupRaw: String
    @AppStorage private var categoryRaw: String
    private var selectedGroup: CatalogCategory? {
        get { categories.first { $0.id == groupRaw } }
        nonmutating set { groupRaw = newValue?.id ?? "" }
    }
    private var selectedCategory: CatalogCategory? {
        get {
            guard !categoryRaw.isEmpty else { return nil }
            for group in categories {
                if group.id == categoryRaw { return group }
                if let child = group.children?.first(where: { $0.id == categoryRaw }) { return child }
            }
            return nil
        }
        nonmutating set { categoryRaw = newValue?.id ?? "" }
    }
    @State private var keyword = MobileCatalogBrowseView.initialKeyword
    @State private var searchText = MobileCatalogBrowseView.initialKeyword

    private static var initialKeyword: String {
        #if DEBUG
        return ProcessInfo.processInfo.environment["LUMA_DEV_SEARCH"] ?? ""
        #else
        return ""
        #endif
    }

    init(source: CatalogSource, path: Binding<[MobileSourceRoute]>) {
        self.source = source
        self._path = path
        _groupRaw = AppStorage(wrappedValue: "", SettingsKeys.mobileCatalogGroup(source.id.uuidString))
        _categoryRaw = AppStorage(wrappedValue: "", SettingsKeys.mobileCatalogCategory(source.id.uuidString))
        // 导入时存下的分类骨架先铺上：记忆的分类第一次渲染就能对上，不必先闪一下「全部」。
        _categories = State(initialValue: source.categories)
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            categoryRail
            MobileCatalogGrid(source: source,
                              category: selectedCategory,
                              keyword: keyword,
                              path: $path,
                              onRefresh: { await loadCategories() })
        }
        .background(theme.bg)
        .navigationTitle(source.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(theme.bg, for: .navigationBar)
        .task { await loadCategories() }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text4)
                TextField("搜索 \(source.name)", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .submitLabel(.search)
                    .onSubmit { keyword = searchText }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        keyword = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.text4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(theme.surface2, in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var categoryRail: some View {
        if !categories.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    PhoneChip(text: "全部",
                              selected: selectedCategory == nil && keyword.isEmpty) {
                        selectedGroup = nil
                        selectedCategory = nil
                    }
                    ForEach(categories) { category in
                        PhoneChip(text: category.title, selected: selectedGroup?.id == category.id) {
                            selectedGroup = category
                            selectedCategory = category.children?.first ?? category
                        }
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
            .padding(.bottom, 4)

            if let children = selectedGroup?.children, !children.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(children) { child in
                            PhoneChip(text: child.title, selected: selectedCategory?.id == child.id) {
                                selectedCategory = child
                            }
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                }
                .padding(.bottom, 4)
            }
        }
    }

    // MARK: - 加载

    private func loadCategories() async {
        // 先用上次缓存的分类树 / 导入时保存的骨架渲染，网络回来后再替换，避免白屏。
        if categories.isEmpty {
            if let cached = await MobileCatalogClient.cachedCategories(source), !cached.isEmpty {
                categories = cached
            } else {
                categories = source.categories
            }
        }
        do {
            let live = try await MobileCatalogClient.categories(source)
            if !live.isEmpty { categories = live }
        } catch {
            // 分类拉不到不影响用缓存 / 骨架浏览。
        }
    }

    }

// MARK: - 海报墙（站点内）

/// 站点内的海报墙：分类 / 关键词取数、分页、下拉刷新都在这里。
/// 顶部搜索与分类导航由调用方负责——影院里是整页浏览的搜索框，
/// 资源页则把它提到站点之上的上下文轨。
struct MobileCatalogGrid: View {
    let source: CatalogSource
    let category: CatalogCategory?
    let keyword: String
    @Binding var path: [MobileSourceRoute]
    /// 下拉刷新时的额外动作（例如重新拉分类树）。
    var onRefresh: (() async -> Void)? = nil
    /// 自定义点开行为：资源页用它把图集导向看图页，其余仍走详情。
    var onOpen: ((CatalogItem) -> Void)? = nil

    @Environment(\.phoneTheme) private var theme
    @State private var items: [CatalogItem] = []
    @State private var page = 1
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var errorText: String?
    /// 续页失败的时间：短时间内不再重试，避免触底后又立刻发请求。
    @State private var pagingFailedAt: Date?
    /// 手上的续页任务：同一时间只允许一个，滚动回调连发也不会把页码推快。
    @State private var pagingTask: Task<Void, Never>?
    /// 首屏是否已经跑过一次：没跑过先给骨架，跑过且为空才是真的没有。
    @State private var didLoad = false
    /// 网格排序与密度：记在本机，下次进站还是同一套。
    @AppStorage(SettingsKeys.mobileCatalogSort) private var sortRaw = CatalogSort.latest.rawValue
    @AppStorage(SettingsKeys.mobileCatalogColumns) private var columnCount = 2

    private var sort: CatalogSort { CatalogSort(rawValue: sortRaw) ?? .latest }

    private var columns: [GridItem] {
        // 资源站标题普遍长：默认两列把标题和角标都让出空间；
        // 图集站竖图多，切成三列能在同一屏看到更多。
        Array(repeating: GridItem(.flexible(), spacing: 12), count: columnCount)
    }

    private var key: String {
        "\(category?.id ?? "home")|\(keyword)|\(sortRaw)"
    }

    var body: some View {
        content
            .task(id: key) { await reload() }
    }

    @ViewBuilder
    private var content: some View {
        if items.isEmpty && (isLoading || !didLoad) {
            // 第一次进来：铺和正式卡片同尺寸的骨架，先给出结构再填内容。
            ScrollView {
                PhoneLoadingHint(title: "正在拾光…",
                                 subtitle: "正在连接 \(source.name)")
                    .padding(.top, 8)
                PhonePosterSkeletonGrid(rows: 3, columns: columnCount)
                    .padding(.horizontal, PhoneSpacing.page)
            }
            .padding(.bottom, 24)
        } else if items.isEmpty, let errorText {
            VStack(spacing: 10) {
                PhoneEmptyState(icon: "wifi.exclamationmark",
                                title: "这条源暂时没回应",
                                message: errorText,
                                actionTitle: "再试一次") {
                    Task { await reload() }
                }
                Spacer()
            }
            .padding(.top, 30)
        } else if items.isEmpty {
            VStack {
                PhoneEmptyState(icon: "rectangle.stack",
                                title: keyword.isEmpty ? "这个分类还没有内容" : "没有搜到「\(keyword)」",
                                message: "换个分类或关键词试试。")
                    .padding(.top, 30)
                Spacer()
            }
        } else {
            ScrollView {
                gridToolbar
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(items) { item in
                        Button {
                            if let onOpen {
                                onOpen(item)
                            } else {
                                path.append(.detail(source, item))
                            }
                        } label: {
                            MobilePosterCard(source: source, item: item)
                        }
                        .buttonStyle(PhonePressStyle())
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 6)

                MobilePagingFooter(isLoading: isLoading,
                                   hasMore: hasMore,
                                   doneText: "已加载全部 \(items.count) 条",
                                   autoTrigger: false) {
                    loadMore()
                }
            }
            // 离底部不足一屏就续页：和 mac 的自动翻页一致，没有手动按钮。
            .mobileAutoPaging(isEnabled: hasMore && !isLoading) { loadMore() }
            .refreshable {
                await onRefresh?()
                await reload()
            }
            .padding(.bottom, 24)
        }
    }

    // MARK: - 加载

    /// 网格头部：条目数 + 排序切换 + 列数切换。都是本机偏好，进站一次设好就行。
    private var gridToolbar: some View {
        HStack(spacing: 8) {
            Text("\(items.count) 条")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text4)
            Spacer(minLength: 0)
            if category != nil {
                ForEach([CatalogSort.latest, CatalogSort.hot], id: \.self) { option in
                    Button {
                        guard sort != option else { return }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeOut(duration: 0.18)) { sortRaw = option.rawValue }
                    } label: {
                        Text(option == .latest ? "最新" : "最热")
                            .font(.system(size: 11, weight: sort == option ? .semibold : .regular))
                            .foregroundStyle(sort == option ? theme.text : theme.text3)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background {
                                Capsule().fill(sort == option ? theme.surface2 : .clear)
                            }
                            .overlay {
                                if sort == option { Capsule().stroke(theme.line, lineWidth: 0.5) }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.easeOut(duration: 0.18)) { columnCount = columnCount == 2 ? 3 : 2 }
            } label: {
                Image(systemName: columnCount == 2 ? "square.grid.3x3" : "square.grid.2x2")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.text2)
                    .frame(width: 28, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(columnCount == 2 ? "切成三列" : "切成两列")
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 2)
        .padding(.bottom, 2)
    }

    private func reload() async {
        pagingTask?.cancel()
        pagingTask = nil
        pagingFailedAt = nil
        page = 1
        hasMore = false
        // 刷新时保留上一屏：先让内容留在原地，网络回来再整体替换，
        // 避免「上半有、下半没有」的断裂感。
        // 缓存先出：切分类 / 从详情返回时立刻有内容，再等网络换新。
        if keyword.isEmpty {
            let cached: CatalogPage?
            if let category {
                cached = await MobileCatalogClient.cachedCategory(source, category: category,
                                                             sort: sort, page: 1)
            } else {
                cached = await MobileCatalogClient.cachedHome(source, page: 1)
            }
            if let cached, !cached.items.isEmpty {
                items = cached.items
                hasMore = cached.hasMore
            }
        }
        await fetch()
    }

    private func loadMore() {
        guard !isLoading, hasMore, pagingTask == nil else { return }
        // 刚失败过就先停 2 秒，用户继续往下滑还能再试。
        if let pagingFailedAt, Date().timeIntervalSince(pagingFailedAt) < 2 { return }
        page += 1
        pagingTask = Task {
            await fetch()
            pagingTask = nil
        }
    }

    private func fetch() async {
        guard !isLoading else { return }
        isLoading = true
        defer {
            isLoading = false
            didLoad = true
        }
        do {
            let result: CatalogPage
            if !keyword.isEmpty {
                result = try await MobileCatalogClient.search(source, keyword: keyword, page: page)
            } else if let category {
                result = try await MobileCatalogClient.category(source, category: category,
                                                            sort: sort, page: page)
            } else {
                result = try await MobileCatalogClient.home(source, page: page)
            }
            // 分类 / 关键词已经换了：这次结果作废，别把旧数据拼进来。
            guard !Task.isCancelled else { return }
            errorText = nil
            var more = result.hasMore
            if page == 1 {
                items = result.items
            } else {
                let known = Set(items.map(\.id))
                let fresh = result.items.filter { !known.contains($0.id) }
                items.append(contentsOf: fresh)
                // 整页都是重复：站点把上一页原样又给了一遍，视为到底，避免无限续页。
                if fresh.isEmpty { more = false }
            }
            hasMore = more
            #if DEBUG
            // 截图与冒烟用：SIMCTL_CHILD_LUMA_DEV_OPEN_ITEM=片名
            if page == 1, let target = ProcessInfo.processInfo.environment["LUMA_DEV_OPEN_ITEM"],
               let matched = result.items.first(where: { $0.title.contains(target) }) {
                path.append(.detail(source, matched))
            } else if page == 1,
                      ProcessInfo.processInfo.environment["LUMA_DEV_OPEN_FIRST"] == "1",
                      let first = result.items.first {
                path.append(.detail(source, first))
            }
            #endif
        } catch {
            if page > 1 {
                // 续页失败：退回落脚的那一页，列表继续留在屏幕上，滑到底还能再试。
                page = max(1, page - 1)
                pagingFailedAt = Date()
            } else {
                errorText = error.localizedDescription
            }
        }
    }
}

// MARK: - 详情

/// 大屏详情背景：铺满容器、裁切居中、再虚化。
/// 不能直接用 `CatalogArtwork`——它按海报比例自适应，放在宽背景里会留白。
struct CatalogWideBackdrop: View {
    let source: CatalogSource
    let urlString: String
    /// 详情页大背景要虚化压字；列表卡片上用 0，图要清楚。
    var blur: CGFloat = 30

    @State private var image: UIImage?

    var body: some View {
        // 底色占位、图只做 overlay：`scaledToFill` 的图不参与尺寸计算，
        // 外层给多高就多高，压在底部的标题不会被撑出可视区。
        Color.black
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: blur, opaque: blur > 0)
                }
            }
            .clipped()
            .task(id: urlString) {
                image = await MobileArtworkCache.shared.image(for: source, urlString: urlString)
            }
    }
}

struct MobileCatalogDetailView: View {
    /// 入口站点与条目。换源后以 `source` / `item` 这两个计算属性为准。
    private let originSource: CatalogSource
    private let originItem: CatalogItem
    /// 点主演头像：推进同一个导航栈里的演员页。
    var onOpenPerson: ((String) -> Void)?
    /// 右侧详情栏：iPad 影院把详情收进 36% 宽的一列，这里强制走紧凑布局。
    var railLayout: Bool = false
    /// 「来源」切换只在同一个域里找：影院页不串资源站，资源页不串影院源。
    var scope: MobileCatalogScope = .all

    init(source: CatalogSource,
         item: CatalogItem,
         onOpenPerson: ((String) -> Void)? = nil,
         railLayout: Bool = false,
         scope: MobileCatalogScope = .all) {
        self.originSource = source
        self.originItem = item
        self.onOpenPerson = onOpenPerson
        self.railLayout = railLayout
        self.scope = scope
    }

    /// 在同一页里换源：面板里挑一个站点，整页就地刷新，不额外压一层详情页。
    private struct SourceSwitch {
        var source: CatalogSource
        var item: CatalogItem
    }

    @State private var switched: SourceSwitch?

    private var source: CatalogSource { switched?.source ?? originSource }
    private var item: CatalogItem { switched?.item ?? originItem }

    @Environment(\.phoneTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    /// iPad 的常规宽度走大屏档案布局：全宽背景 + 左海报右资料 + 剧集网格。
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(PhoneToast.self) private var toast
    @Environment(MobilePlaybackCenter.self) private var player
    @State private var detail: CatalogDetail?
    /// TMDB 补全（评分 / 评分人数 / 单集剧照与简介）：钥匙串没配 Key 时为空。
    @State private var tmdb: MobileTMDB.Meta?
    @State private var isLoading = false
    @State private var loadingEpisode: Int?
    /// 详情等太久时给一句提示，避免骨架看起来像卡死。
    @State private var slowHint = false
    @State private var viewerImages: [String] = []
    @State private var viewerIndex = 0
    @State private var showViewer = false
    @State private var expanded = false
    @State private var progress: CatalogProgress?

    // MARK: 穿透式头图与模块化信息

    /// 状态栏高度：头图要压到屏幕最上沿，返回键得自己躲开灵动岛。
    @State private var safeTop: CGFloat = 0
    /// 头图轮播停在哪一张（多图才有意义）。
    @State private var heroIndex = 0
    /// TMDB 补的横版背景图：站点只给竖版封面时，头图靠它才不是一张放大糊掉的图。
    @State private var backdropImages: [String] = []
    /// 豆瓣评分：只在真的匹配到条目时才显示。
    @State private var doubanScore: Double?
    /// 豆瓣评分对应的片名键：换片才清，换源不清。
    @State private var doubanKey = ""
    /// 已匹配过的多源结果缓存：同一部片换源回来、再次打开都不重搜。
    @MainActor private static var sourceCache: [String: (at: Date, options: [SourceOption])] = [:]
    private static let sourceCacheTTL: TimeInterval = 15 * 60
    /// 横版背景图缓存：同一部片换源不重新问 TMDB。
    @MainActor private static var backdropCache: [String: (at: Date, images: [String])] = [:]
    private static let backdropCacheTTL: TimeInterval = 6 * 3_600
    /// 评分类 / 来源面板这类弹层，统一收在一个枚举里，同一时间只开一个。
    @State private var sheet: DetailSheet?
    /// 聚合到的其它源：谁有这部片、各有多少集、实测延迟。
    @State private var sourceOptions: [SourceOption] = []
    @State private var sourcesLoading = false
    /// 这一轮要问几个源、已经问完几个：源多时让「正在找同片」有进度感。
    @State private var sourcesTarget = 0
    @State private var sourcesScanned = 0
    /// 换源时 +1：上一轮聚合回来的结果不该落到新来源的页面上。
    @State private var sourceToken = UUID()
    /// 剧集：倒序 / 分段 / 一屏先铺多少条。
    @State private var episodeDescending = false
    @State private var episodeGroupKey = "all"
    @State private var episodeLimit = 60
    /// 分段只在详情到手时算一次：上千集的站点标题逐条跑正则，不能每帧都来一遍。
    @State private var episodeSegments: [EpisodeGroup] = []
    /// 从其它源补到尾部的集：集号 → 那一集与它自己的站点。
    @State private var foreignEpisodes: [Int: ForeignEpisode] = [:]
    @State private var jumpText = ""
    /// 滚动到某一集：交给 ScrollViewReader 执行，避免自己持着 proxy。
    @State private var jumpTarget: Int?
    /// 左缘右滑返回的跟手位移。
    @State private var backDrag: CGFloat = 0
    /// 防连击：系统自带的下滑返回如果同时响应，也只会退一页。
    @State private var lastPopAt = Date.distantPast
    /// 这一屏的来源列表对应的片名键：同一部片就沿用已匹配的结果。
    @State private var sourcesTitleKey = ""

    private enum DetailSheet: String, Identifiable {
        case jump
        var id: String { rawValue }
    }

    /// 聚合到的一个站点：同一部片在它那里叫什么、有多少集、点一次要走多久。
    private struct SourceOption: Identifiable {
        var source: CatalogSource
        var item: CatalogItem
        var episodes: Int?
        /// 该站的完整剧集表：补集时直接从这里接，不用再请求一次。
        var episodeList: [CatalogEpisode] = []
        /// 实测毫秒：只作参考，也用来决定下一次先打哪个源。
        var latency: Int?
        var id: UUID { source.id }
    }

    /// 从别的源补到当前列表尾部的一集：播放与进度都要落在它自己的源上。
    private struct ForeignEpisode {
        var episode: CatalogEpisode
        var option: SourceOption
    }

    /// 剧集的一段：季 / 年份 / 集数区间，作为顶部那颗 tab。
    private struct EpisodeGroup: Identifiable {
        var id: String
        var title: String
        var episodes: [CatalogEpisode]
    }

    private var shown: CatalogDetail? { detail }

    var body: some View {
        Group {
            if sizeClass == .regular && !railLayout {
                wideBody
                    // 标题在头图里已经有了，导航栏不再重复一遍；返回按钮留在左上角。
                    .navigationTitle("")
                    .navigationBarTitleDisplayMode(.inline)
            } else {
                compactBody
            }
        }
        .background(theme.bg)
        .sheet(item: $sheet) { which in
            switch which {
            case .jump: jumpSheet
            }
        }
        .task(id: item.id) { await loadDetail() }
        // `.task` 在 push 动画或页面被临时移除时可能被取消，回到页面时补一次，
        // 避免出现「点了没反应、再点一次才出内容」。
        .onAppear {
            guard detail == nil, errorText == nil else { return }
            Task { await loadDetail() }
        }
        // 播放器关掉后重读一次：刚起播的条目已经写进足迹，详情页的「继续看」要跟上。
        .onChange(of: player.target?.id) { _, targetID in
            guard targetID == nil else { return }
            progress = MobileProgressStore.shared.progress(sourceID: source.id, itemID: item.id)
        }
        .fullScreenCover(isPresented: $showViewer) {
            MobileGalleryViewer(source: source, images: viewerImages, index: viewerIndex)
        }
    }

    private var compactBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    heroCarousel

                    VStack(alignment: .leading, spacing: 0) {
                        if let detail {
                            factChipRow(detail)
                            ratingLine(detail)
                            synopsisRow
                            actionRow(detail)
                            castRail(detail)
                            sourceRail(detail)
                            episodeSection(detail)
                            if !detail.tags.isEmpty { tagsBlock(detail) }
                            if !detail.articleImages.isEmpty { galleryBlock(detail) }
                        } else if let errorText {
                            errorBlock(errorText)
                                .padding(.top, 14)
                        } else {
                            loadingStage
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                    .padding(.top, 16)
                    .padding(.bottom, 40)
                }
                // 左缘往右拖：整页跟着手走，松手过了阈值就返回。
                .offset(x: backDrag)
            }
            // 头图从状态栏铺下来：内容整体上移，返回键用 safeTop 自己躲开灵动岛。
            .ignoresSafeArea(edges: .top)
            .scrollIndicators(.hidden)
            .overlay(alignment: .topLeading) {
                // 侧栏自带关闭按钮，别再叠一颗返回键。
                if !railLayout { floatingBack }
            }
            .background(alignment: .leading) {
                // 右滑时从左边露出一条深色，像把这一页推开。
                if !railLayout, backDrag > 0.5 {
                    Color(red: 0.09, green: 0.08, blue: 0.07)
                        .ignoresSafeArea()
                        .opacity(min(1, backDrag / 220))
                        .allowsHitTesting(false)
                }
            }
            .simultaneousGesture(backSwipe, including: railLayout ? .subviews : .all)
            .toolbar(.hidden, for: .navigationBar)
            .task { readSafeTop() }
            .onChange(of: jumpTarget) { _, target in
                guard let target else { return }
                withAnimation(.easeInOut(duration: 0.34)) {
                    proxy.scrollTo("ep-\(target)", anchor: .center)
                }
                jumpTarget = nil
            }
        }
    }

    /// 左缘右滑返回：系统导航栏被收掉后，这一步得自己接住。
    private var backSwipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard value.startLocation.x < 30,
                      value.translation.width > 0,
                      value.translation.width > abs(value.translation.height) else { return }
                backDrag = min(value.translation.width, 320)
            }
            .onEnded { value in
                let dx = value.translation.width
                let fast = dx > 90 || (dx > 40 && value.predictedEndTranslation.width > 220)
                if value.startLocation.x < 30, fast, dx > abs(value.translation.height) {
                    backDrag = 0
                    guard Date().timeIntervalSince(lastPopAt) > 0.45 else { return }
                    lastPopAt = Date()
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { backDrag = 0 }
                }
            }
    }

    /// 加载态：不用一块灰骨架占满屏，先给一句话和一个会呼吸的徽记。
    private var loadingStage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(theme.accent)
                Text("正在聚合这一部")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.text2)
            }
            Text("解析站点详情 · 匹配剧集 · 找同片的其它来源")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text4)
            PhoneDetailSectionsSkeleton()
            if slowHint {
                Text("站点响应有点慢，还在解析…")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text4)
            }
        }
    }

    /// 悬浮返回键：头图在上面，系统的导航栏收掉，返回用这一颗半透明圆钮。
    private var floatingBack: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.text)
                .frame(width: 38, height: 38)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(theme.line, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .padding(.leading, PhoneSpacing.page)
        .padding(.top, safeTop + 6)
        .accessibilityLabel("返回")
    }

    private func readSafeTop() {
        guard safeTop == 0 else { return }
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        if let inset = window?.safeAreaInsets.top, inset > 0 { safeTop = inset }
    }

    // MARK: - 沉浸头图

    /// 头图高度：图上沿压进状态栏，标题落在下缘的渐隐里。
    /// iPad 侧栏没有状态栏这一层，别再白留一截。
    private var heroHeight: CGFloat { prefersPortraitHero ? 372 + (railLayout ? 0 : safeTop)
                                                         : 292 + (railLayout ? 0 : safeTop) }

    /// 竖屏内容（短剧 / 图集 / 竖拍视频）直接用竖版海报，不先铺一条横幅再转。
    private var prefersPortraitHero: Bool {
        source.kind == .huangguo
            || source.kind.isGallerySite
            || item.isGallery(in: source)
    }

    /// 头图轮播的图源：站点剧照在前，TMDB 的横版背景图补在后面。
    /// 站点常常只给竖版封面，所以横图单独从 TMDB 拉一批（见 `loadBackdrops`）。
    private var heroImages: [String] {
        var list: [String] = []
        if let detail { list += detail.articleImages }
        list += backdropImages
        var seen = Set<String>()
        return Array(list.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(8))
    }

    /// 一张横图都没有时（站点没剧照、TMDB 也没匹配到）就走「渐变 + 海报卡」，
    /// 不再拿竖版封面放大虚化——那只会糊成一片。
    private var heroIsPlaceholder: Bool { heroImages.isEmpty }

    /// 全幅头图：多图时自动轮播 + 右下角页码点，底部渐隐到页面底色，
    /// 标题直接压在渐隐上——信息不再「海报 + 白卡」两层叠。
    @ViewBuilder
    private var heroCarousel: some View {
        if prefersPortraitHero {
            portraitHero
        } else {
            landscapeHero
        }
    }

    /// 竖屏头图：一张完整的竖版海报放在中间，背后只用纯色渐层，不铺横幅大图。
    private var portraitHero: some View {
        ZStack(alignment: .bottomLeading) {
            heroBlankCanvas
            VStack(spacing: 0) {
                if !item.coverURL.isEmpty {
                    CatalogArtwork(source: source, urlString: item.coverURL,
                                   aspect: max(0.6, source.posterRatio))
                        .frame(height: 246)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(.white.opacity(0.16), lineWidth: 0.5)
                        }
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, safeTop + 26)
            .padding(.bottom, 86)

            LinearGradient(stops: [
                .init(color: .black.opacity(0.10), location: 0),
                .init(color: theme.bg.opacity(0.30), location: 0.58),
                .init(color: theme.bg.opacity(0.86), location: 0.80),
                .init(color: theme.bg, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)

            heroTitleRow
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.bottom, 4)
        }
        .frame(height: heroHeight)
        .clipped()
    }

    private var landscapeHero: some View {
        let images = heroImages
        return ZStack(alignment: .bottomLeading) {
            Group {
                if images.isEmpty {
                    heroBlankCanvas
                } else if images.count == 1 {
                    CatalogWideBackdrop(source: source, urlString: images[0], blur: 0)
                } else {
                    TabView(selection: $heroIndex) {
                        ForEach(Array(images.enumerated()), id: \.offset) { pair in
                            CatalogWideBackdrop(source: source, urlString: pair.element, blur: 0)
                                .tag(pair.offset)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    // 自动轮播：换图或手指接管会取消上一次等待，不会越转越快。
                    .task(id: "\(heroIndex)-\(images.count)") {
                        guard images.count > 1 else { return }
                        try? await Task.sleep(for: .seconds(5))
                        guard !Task.isCancelled else { return }
                        withAnimation(.easeInOut(duration: 0.55)) {
                            heroIndex = (heroIndex + 1) % images.count
                        }
                    }
                }
            }
            .frame(height: heroHeight)

            LinearGradient(stops: [
                .init(color: .black.opacity(images.isEmpty ? 0.18 : 0.46), location: 0),
                .init(color: .black.opacity(images.isEmpty ? 0.08 : 0.20), location: 0.28),
                .init(color: theme.bg.opacity(0.42), location: 0.56),
                .init(color: theme.bg.opacity(0.88), location: 0.76),
                .init(color: theme.bg, location: 1)
            ], startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)

            if heroIsPlaceholder, !item.coverURL.isEmpty {
                heroPosterCard
            }

            heroTitleRow
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.bottom, 4)
        }
        .frame(height: heroHeight)
        .clipped()
        .animation(.easeOut(duration: 0.28), value: heroIsPlaceholder)
        .animation(.easeOut(duration: 0.28), value: images.count)
    }

    /// 没有横图时的底：一层深色渐变 + 右上角一抹品牌光，不做任何模糊。
    private var heroBlankCanvas: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.14, blue: 0.11),
                                    Color(red: 0.06, green: 0.06, blue: 0.07)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [theme.accent.opacity(0.30), .clear],
                           center: .topTrailing, startRadius: 8, endRadius: 320)
        }
    }

    /// 没有横图时补一张清楚的海报：竖版原样摆放，比放大虚化有信息量。
    private var heroPosterCard: some View {
        HStack {
            Spacer(minLength: 0)
            CatalogArtwork(source: source, urlString: item.coverURL,
                           aspect: source.posterRatio)
                .frame(width: 92)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(.white.opacity(0.18), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.42), radius: 16, y: 8)
        }
        .padding(.trailing, 20)
        .padding(.bottom, 104)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    private var heroTitleRow: some View {
        HStack(alignment: .bottom, spacing: 10) {
            VStack(alignment: .leading, spacing: 7) {
                Text(item.title)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(theme.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.78)
                HStack(spacing: 6) {
                    if let badge = item.episodeBadge {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(theme.accentSoft, in: Capsule())
                            .fixedSize()
                    }
                }
            }
            Spacer(minLength: 0)
            if heroImages.count > 1 {
                heroDots
            }
        }
    }

    /// 多图时的小页码：当前那张拉长成小金条，其余是灰点。
    private var heroDots: some View {
        HStack(spacing: 4) {
            ForEach(0..<heroImages.count, id: \.self) { index in
                Capsule()
                    .fill(index == heroIndex ? theme.accent : theme.text4.opacity(0.55))
                    .frame(width: index == heroIndex ? 14 : 5, height: 5)
                    .animation(.easeOut(duration: 0.22), value: heroIndex)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(.black.opacity(0.28), in: Capsule())
    }

    /// 头部信息只留这一行 chips：类型 / 年份 / 地区 / 状态 打头，其余资料接在后面，
/// 一条事实只出现一次——所以页尾不再单开「基本信息」。
    @ViewBuilder
    private func factChipRow(_ detail: CatalogDetail) -> some View {
        let facts = mergedFacts(detail)
        if !facts.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(facts, id: \.label) { row in
                        HStack(spacing: 4) {
                            Text(row.label)
                                .font(.system(size: 9.5))
                                .foregroundStyle(theme.text4)
                            Text(row.value)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.text2)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(theme.surface2, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
        }
    }

    /// 合并后的事实：先放「一眼要看到」的四件，再接站点给的其余字段。
    /// 已被角标说过的集数 / 状态不再重复，演职与评分各自有专门的位置。
    private func mergedFacts(_ detail: CatalogDetail) -> [(label: String, value: String)] {
        var rows: [(label: String, value: String)] = []
        let badge = item.episodeBadge
        let badgeHasCount = badge?.rangeOfCharacter(from: .decimalDigits) != nil

        // 1) 四件关键事实（角标已经写清状态时就不再占一格）。
        for pair in quickFactMatches(detail) {
            if pair.title == "状态", badge != nil { continue }
            rows.append((label: pair.title, value: pair.value))
        }

        // 2) 站点缺的，用 TMDB 最佳匹配补上：类型、年份。
        if !rows.contains(where: { $0.label == "类型" }),
           let genres = tmdb?.genres, !genres.isEmpty {
            rows.append((label: "类型", value: genres.prefix(2).joined(separator: " / ")))
        }
        if !rows.contains(where: { $0.label.contains("年份") || $0.label.contains("年代") }),
           let year = tmdb?.year {
            rows.append((label: "年份", value: "\(year)"))
        }

        // 3) 站点的其余字段：去掉已用的、演职的、评分的，以及和角标重复的集数。
        let used = Set(rows.map(\.label))
        let consumed = Set(quickFactMatches(detail).map(\.fact.id))
        var rest = remainingFacts(detail)
            .filter { !consumed.contains($0.id) && !$0.label.contains("评分") }
            .map { (label: $0.label, value: $0.value) }
            .filter { !used.contains($0.label) }

        if badgeHasCount {
            rest = rest.filter { !($0.label.contains("集") || $0.label.contains("状态") || $0.label.contains("更新")) }
        }
        rows += rest

        // 3) 角标没写集数时，把「共几集」补上（含从别的源补来的集）。
        if badge == nil, !detail.episodes.isEmpty {
            let count = allEpisodes(detail).count
            rows.append((label: "集数",
                         value: detail.isCollection ? "\(count) 条" : "\(count) 集"))
        }

        var seen = Set<String>()
        return rows.filter { seen.insert($0.label).inserted }
    }

    /// 主评分一个大圆环：豆瓣 > TMDB > 站点，右侧一行小字把另外几家并排写完。
    @ViewBuilder
    private func ratingLine(_ detail: CatalogDetail) -> some View {
        let douban = doubanScore
        let tmdbScore = tmdb?.rating
        let site = siteScore(detail)
        let primary: (label: String, score: Double, note: String)? = {
            if let douban, douban > 0 { return ("豆瓣评分", douban, "满分 10 分") }
            if let tmdbScore, tmdbScore > 0 {
                return ("TMDB 评分", tmdbScore, ratingNote(detail, isTMDB: true))
            }
            if let site, site > 0 { return ("站点评分", site, "满分 10 分") }
            return nil
        }()

        if let primary {
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(theme.line2, lineWidth: 2.6)
                    Circle()
                        .trim(from: 0, to: min(1, max(0, primary.score / 10)))
                        .stroke(LinearGradient(colors: [theme.accent, theme.accent.opacity(0.62)],
                                               startPoint: .top, endPoint: .bottom),
                                style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(String(format: "%.1f", primary.score))
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(theme.text)
                        .monospacedDigit()
                }
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text(primary.label)
                        .font(.system(size: 9.5, weight: .medium))
                        .kerning(0.4)
                        .foregroundStyle(theme.text4)
                    Text(primary.note)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text2)
                }
                Spacer(minLength: 6)
                let others = otherScores(detail, primary: primary.label)
                if !others.isEmpty {
                    Text(others.joined(separator: " · "))
                        .font(.system(size: 10))
                        .foregroundStyle(theme.text3)
                        .lineLimit(1)
                }
            }
            .padding(.top, 12)
        }
    }

    private func ratingNote(_ detail: CatalogDetail, isTMDB: Bool) -> String {
        if isTMDB, let count = tmdb?.voteCount, count > 0 {
            return "\(count.formatted()) 人评分"
        }
        return "满分 10 分"
    }

    /// 副评分一行：除了主评分之外还有哪几家给过分。
    private func otherScores(_ detail: CatalogDetail, primary: String) -> [String] {
        var parts: [String] = []
        if !primary.contains("豆瓣"), let douban = doubanScore, douban > 0 {
            parts.append("豆瓣 " + String(format: "%.1f", douban))
        }
        if !primary.contains("TMDB"), let score = tmdb?.rating, score > 0 {
            parts.append("TMDB " + String(format: "%.1f", score))
        }
        if !primary.contains("站点"), let site = siteScore(detail) {
            parts.append("站点 " + String(format: "%.1f", site))
        }
        return parts
    }

    /// 头图下方那一排只放四件事：类型、年份、地区、状态。
    /// 顺手把命中的原始事实一起带出去，后面的资料网格据此去重。
    private func quickFactMatches(_ detail: CatalogDetail) -> [(title: String, value: String, fact: CatalogDetailFact)] {
        let wanted = ["类型", "年份", "地区", "状态"]
        var result: [(title: String, value: String, fact: CatalogDetailFact)] = []
        for label in wanted {
            let aliases: [String] = {
                switch label {
                case "年份": return ["年份", "年代", "上映", "首播"]
                case "地区": return ["地区", "国家"]
                case "状态": return ["状态", "更新", "备注"]
                default: return [label]
                }
            }()
            if let fact = detail.facts.first(where: { candidate in
                aliases.contains { candidate.label.contains($0) } && !candidate.value.isEmpty
            }) {
                var value = fact.value
                if value.count > 12 { value = String(value.prefix(12)) + "…" }
                result.append((title: label, value: value, fact: fact))
            }
        }
        return result
    }

    @ViewBuilder
    private var synopsisRow: some View {
        if !synopsisText.0.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text(synopsisText.0)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.text2)
                    .lineSpacing(3.5)
                    .lineLimit(expanded ? nil : 3)
                if synopsisText.1 {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 3) {
                            Text(expanded ? "收起" : "展开简介")
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 12)
        }
    }

    /// 播放入口放在简介下面：第一屏就能播，不用滚到底部找按钮。
    /// 有续看记录时按钮本身就是一张「继续看」卡：第几集、看到第几分几秒都在上面。
    @ViewBuilder
    private func actionRow(_ detail: CatalogDetail) -> some View {
        HStack(spacing: 8) {
            if !detail.episodes.isEmpty {
                Button {
                    resume(detail)
                } label: {
                    HStack(spacing: 9) {
                        ZStack {
                            Circle().fill(theme.bg.opacity(0.18))
                            if loadingEpisode != nil {
                                ProgressView().controlSize(.mini).tint(theme.bg)
                            } else {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(theme.bg)
                            }
                        }
                        .frame(width: 26, height: 26)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(loadingEpisode != nil ? "正在解析…" : playActionTitle)
                                .font(.system(size: 14, weight: .semibold))
                            if let subtitle = playActionSubtitle {
                                Text(subtitle)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(theme.bg.opacity(0.72))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(theme.bg)
                    .padding(.horizontal, 12)
                    .frame(height: 52)
                    .background(
                        LinearGradient(colors: [theme.accent, theme.accent.opacity(0.84)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                    .shadow(color: theme.accent.opacity(0.28), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
                .disabled(loadingEpisode != nil)
            } else if let first = detail.articleImages.first {
                Button {
                    openViewer(detail.articleImages, from: first)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "photo").font(.system(size: 12, weight: .bold))
                        Text("看大图")
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.bg)
                    .padding(.horizontal, 14)
                    .frame(height: 52)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            ShareLink(item: item.title) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.text2)
                    .frame(width: 52, height: 52)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
        }
        .padding(.top, 13)
    }

    private var playActionTitle: String {
        guard let progress, progress.seconds > 0 else { return "播放" }
        return "继续看"
    }

    /// 续看的副行：第几集 + 看到哪一秒；没有记录就不显示。
    private var playActionSubtitle: String? {
        guard let progress, progress.seconds > 0 else { return nil }
        return "第 \(progress.episode) \(detail?.isCollection == true ? "条" : "集") · \(MobilePlayerModel.clock(progress.seconds))"
    }

    /// 来源：像演员表一样横着铺开一排站点卡。
    /// 卡片上写清集数与实测延迟，「最全」给集数最多的、「最快」给延迟最低的；
    /// 当前源不会自己跳走，想换点一下就行。
    @ViewBuilder
    private func sourceRail(_ detail: CatalogDetail) -> some View {
        let options = dedupedSourceOptions(detail)
        let richest = richestOption(options)
        let fastest = fastestOption(options)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 5) {
                Text("来源")
                    .font(.system(size: 11, weight: .bold))
                    .kerning(1)
                    .foregroundStyle(theme.text4)
                Text(sourcesLoading ? "正在找同片… \(sourcesScanned)/\(sourcesTarget)" : "\(options.count) 个站点")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
                if let richest, richest.source.id != source.id {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        switchTo(richest)
                    } label: {
                        HStack(spacing: 3) {
                            Text("用最全的 \(richest.source.name)")
                            Image(systemName: "arrow.right")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.accent)
                        .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("当前已是最全")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(options) { option in
                        sourceCard(option,
                                   isCurrent: option.source.id == source.id,
                                   isRichest: option.source.id == richest?.source.id,
                                   isFastest: option.source.id == fastest?.source.id)
                    }
                    if sourcesLoading {
                        searchingSourceCard
                    }
                }
                .padding(.vertical, 1)
                .padding(.horizontal, 1)
            }
        }
        .padding(.top, 18)
    }

    /// 同一站点可能在源清单里存在两份（影院一份、资源一份），按站名合并。
    /// 留下当前源，否则留集数多的那条——列表里不该出现两个一模一样的名字。
    private func dedupedSourceOptions(_ detail: CatalogDetail) -> [SourceOption] {
        var list = sourceOptions
        if list.isEmpty {
            list = [SourceOption(source: source,
                                 item: item,
                                 episodes: detail.episodes.isEmpty ? nil : detail.episodes.count,
                                 latency: nil)]
        }
        var seenIDs = Set<UUID>()
        var nameSlots: [String: Int] = [:]
        var result: [SourceOption] = []
        for option in list {
            guard seenIDs.insert(option.source.id).inserted else { continue }
            let name = option.source.name.trimmingCharacters(in: .whitespaces)
            if let slot = nameSlots[name] {
                let existing = result[slot]
                if existing.source.id != source.id,
                   (option.episodes ?? 0) > (existing.episodes ?? 0) {
                    result[slot] = option
                }
                continue
            }
            nameSlots[name] = result.count
            result.append(option)
        }
        return result
    }

    private func sourceCard(_ option: SourceOption,
                            isCurrent: Bool,
                            isRichest: Bool,
                            isFastest: Bool) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            switchTo(option)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(option.source.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isCurrent ? theme.accent : theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if isCurrent {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.accent)
                    }
                }
                Text(sourceOptionNote(option))
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.text4)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    if isRichest { sourceTag("最全", color: theme.accent) }
                    if isFastest { sourceTag("最快", color: theme.ok) }
                }
                .frame(height: 13, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(width: 138, height: 66, alignment: .leading)
            .background(isCurrent ? theme.accentSoft : theme.surface,
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(isCurrent ? theme.accent.opacity(0.45) : theme.line,
                            lineWidth: isCurrent ? 1 : 0.5)
            }
        }
        .buttonStyle(.plain)
    }

    private func sourceTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(color.opacity(0.13), in: Capsule())
    }

    /// 还在别处找源时的那张占位卡：三点呼吸，告诉他不是卡死了。
    private var searchingSourceCard: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini).tint(theme.text4)
            Text("找同片中")
                .font(.system(size: 10))
                .foregroundStyle(theme.text4)
        }
        .padding(.horizontal, 12)
        .frame(width: 116, height: 66)
        .background(theme.surface2, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    /// 最全的源：集数最多的那批里优先当前源，其次延迟最低。
    /// 集数一样就不劝人换站——换了也不多一集。
    private func richestOption(_ options: [SourceOption]) -> SourceOption? {
        guard !options.isEmpty else { return nil }
        let top = options.map { $0.episodes ?? 0 }.max() ?? 0
        let candidates = options.filter { ($0.episodes ?? 0) == top }
        if let current = candidates.first(where: { $0.source.id == source.id }) { return current }
        return candidates.min { ($0.latency ?? .max) < ($1.latency ?? .max) }
    }

    /// 最快的源：只认实测到延迟的那几个，没测过的（当前源）不参与比。
    private func fastestOption(_ options: [SourceOption]) -> SourceOption? {
        let measured = options.filter { $0.latency != nil }
        guard measured.count > 1 else { return nil }
        return measured.min { ($0.latency ?? .max) < ($1.latency ?? .max) }
    }

    private func sourceOptionNote(_ option: SourceOption) -> String {
        var parts: [String] = []
        if let episodes = option.episodes, episodes > 0 {
            parts.append("\(episodes) 集")
        } else if option.episodes == 0 {
            parts.append("暂无剧集")
        } else {
            parts.append("集数待解析")
        }
        if let latency = option.latency {
            parts.append(latency < 1000 ? "\(latency) ms" : String(format: "%.1f s", Double(latency) / 1000))
        }
        return parts.joined(separator: " · ")
    }

    /// 换源：清掉旧的详情，交给 `.task(id: item.id)` 重新拉；整页不重新压栈。
    /// 已匹配到的来源、背景图、评分都留着——同一部片，不用从头再问一遍。
    private func switchTo(_ option: SourceOption) {
        sheet = nil
        guard option.source.id != source.id else { return }
        detail = nil
        tmdb = nil
        errorText = nil
        sourceToken = UUID()
        episodeSegments = []
        episodeLimit = 60
        heroIndex = 0
        expanded = false
        episodeGroupKey = "all"
        episodeDescending = false
        switched = SourceSwitch(source: option.source, item: option.item)
        progress = MobileProgressStore.shared.progress(sourceID: option.source.id,
                                                       itemID: option.item.id)
    }

    /// 剧集：一行标题 + 分段 tab + 定位 + 列表。
    /// 有分集标题的走大行卡（缩略图 + 集名 + 两行简介），只有集号的走集号网格。
    @ViewBuilder
    private func episodeSection(_ detail: CatalogDetail) -> some View {
        if !detail.episodes.isEmpty {
            let groups = episodeSegments
            let total = allEpisodes(detail)
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(detail.isCollection ? "合集" : "剧集")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(theme.text)
                    Text(detail.isCollection ? "共 \(total.count) 条" : "共 \(total.count) 集")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                    if let progress,
                       total.contains(where: { $0.index == progress.episode }) {
                        Text("看到第 \(progress.episode) \(detail.isCollection ? "条" : "集")")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.accent)
                    }
                    if !foreignEpisodes.isEmpty {
                        Text("补 \(foreignEpisodes.count) 集")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(theme.ok)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(theme.ok.opacity(0.12), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    sortToggle
                }

                HStack(spacing: 8) {
                    if groups.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                groupTab("all", title: "全部")
                                ForEach(groups) { group in
                                    groupTab(group.id, title: group.title)
                                }
                            }
                        }
                    } else {
                        Spacer(minLength: 0)
                    }
                    locateChip(detail)
                }

                let listed = groups.first(where: { $0.id == episodeGroupKey })?.episodes ?? total
                let shown = visibleEpisodes(detail, groups: groups)
                if usesRowCards(detail) {
                    LazyVStack(spacing: 9) {
                        ForEach(shown) { episode in
                            episodeRowCard(detail, episode)
                                .id("ep-\(episode.index)")
                        }
                    }
                } else {
                    episodeGrid(detail, shown: shown)
                }

                if listed.count > shown.count {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { episodeLimit += 120 }
                    } label: {
                        Text("继续显示剩下的 \(listed.count - shown.count) 集")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.accent)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(theme.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 18)
        }
    }

    /// 正序 / 倒序：追更的人想看最新一集，不必翻到底。
    private var sortToggle: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.2)) { episodeDescending.toggle() }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: episodeDescending ? "arrow.down" : "arrow.up")
                    .font(.system(size: 8.5, weight: .bold))
                Text(episodeDescending ? "最新在前" : "从第 1 集")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(theme.text2)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(theme.surface2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func groupTab(_ key: String, title: String) -> some View {
        let active = episodeGroupKey == key
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.easeOut(duration: 0.18)) {
                episodeGroupKey = key
                episodeLimit = 60
            }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? theme.bg : theme.text2)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(active ? theme.accent : theme.surface2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 「定位」：有续看记录就滚到那一集，没有就弹一个输集号的框。
    private func locateChip(_ detail: CatalogDetail) -> some View {
        let target = progress.flatMap { progress in
            allEpisodes(detail).contains(where: { $0.index == progress.episode }) ? progress.episode : nil
        }
        return Button {
            if let target {
                jump(to: target, in: detail)
            } else {
                jumpText = ""
                sheet = .jump
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "location.fill").font(.system(size: 8.5))
                Text(target.map { "定位到 \($0) 集" } ?? "跳集")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(theme.accentSoft, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func episodeGrid(_ detail: CatalogDetail, shown: [CatalogEpisode]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 8),
                  spacing: 5) {
            ForEach(shown) { episode in
                let current = progress?.episode == episode.index
                let foreign = foreignEpisodes[episode.index] != nil
                Button {
                    play(episode)
                } label: {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(current ? theme.accent : theme.surface2)
                        if loadingEpisode == episode.index {
                            ProgressView().controlSize(.mini).tint(theme.bg)
                        } else {
                            Text("\(episode.index)")
                                .font(.system(size: 11.5, weight: current ? .bold : .medium))
                                .foregroundStyle(current ? theme.bg : theme.text2)
                                .monospacedDigit()
                        }
                    }
                    .frame(height: 34)
                    // 补来的集右上角点一颗小绿点：一看就知道不是这一家的。
                    .overlay(alignment: .topTrailing) {
                        if foreign {
                            Circle()
                                .fill(theme.ok)
                                .frame(width: 4, height: 4)
                                .padding(3)
                        }
                    }
                }
                .buttonStyle(.plain)
                .disabled(loadingEpisode != nil)
                .id("ep-\(episode.index)")
            }
        }
    }

    /// 大行卡：左边剧照压着集号，右边集名 + 两行剧情——一张卡就说清「这集讲什么」。
    private func episodeRowCard(_ detail: CatalogDetail, _ episode: CatalogEpisode) -> some View {
        let current = progress?.episode == episode.index
        let foreign = foreignEpisodes[episode.index]
        let info = tmdb?.episodes[episode.index]
        let name = (info?.name ?? episode.name ?? "").trimmingCharacters(in: .whitespaces)
        let blurb = (info?.overview ?? episode.duration ?? "").trimmingCharacters(in: .whitespaces)
        return Button {
            play(episode)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                ZStack(alignment: .bottomLeading) {
                    episodeStill(episode, info: info, source: foreign?.option.source ?? source)
                        .frame(width: 116)
                    Text(detail.isCollection ? "第 \(episode.index) 条" : "第 \(episode.index) 集")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.58),
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(5)
                    if current {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(theme.accent, lineWidth: 1.5)
                    }
                    if loadingEpisode == episode.index {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.black.opacity(0.45))
                        ProgressView().controlSize(.small).tint(.white)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(name.isEmpty
                         ? (detail.isCollection ? "第 \(episode.index) 条" : "第 \(episode.index) 集")
                         : name)
                        .font(.system(size: 12.5, weight: current ? .semibold : .medium))
                        .foregroundStyle(current ? theme.accent : theme.text)
                        .lineLimit(1)
                    if loadingEpisode == episode.index {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini).tint(theme.accent)
                            Text("正在解析播放地址…")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.text3)
                        }
                    } else if !blurb.isEmpty {
                        Text(blurb)
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text3)
                            .lineSpacing(1.5)
                            .lineLimit(2)
                    } else if let progress, current, progress.seconds > 0 {
                        Text("上次看到 \(MobilePlayerModel.clock(progress.seconds))")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.accent)
                    }
                }
                .padding(.top, 1)
                Spacer(minLength: 0)
                if let foreign {
                    Text(foreign.option.source.name)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(theme.text4)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(theme.surface2, in: Capsule())
                        .padding(.top, 1)
                }
            }
            .padding(7)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(current ? theme.accent.opacity(0.45) : theme.line,
                            lineWidth: current ? 1 : 0.5)
            }
            .opacity(loadingEpisode == nil || loadingEpisode == episode.index ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        // 正在解析某一集时，其它集不再响应，避免连点发出多次解析。
        .disabled(loadingEpisode != nil)
    }

    // MARK: 剧集分组

    /// 当前屏的完整剧集表：当前源的在前，别的源补来的接在尾部。
    private func allEpisodes(_ detail: CatalogDetail) -> [CatalogEpisode] {
        guard !foreignEpisodes.isEmpty else { return detail.episodes }
        var list = detail.episodes
        list += foreignEpisodes.values.map(\.episode).sorted { $0.index < $1.index }
        return list
    }

    /// 重新算一遍「从别的源补哪几集」。
    ///
    /// 只在编号对得上时才补，一条错的集比少一集更难查：
    /// - 那个源必须**包含当前源的全部集号**（说明两边编号是同一套）；
    /// - 多出来的必须都在当前最大集之后（只补尾部，绝不插在中间）；
    /// - 补的数量不超过当前列表的三分之一（23 → 26 可以，23 → 100 不合并）。
    private func refreshEpisodePlan() {
        guard let detail, !detail.episodes.isEmpty else {
            foreignEpisodes = [:]
            return
        }
        let base = detail.episodes
        let baseIndices = Set(base.map(\.index))
        guard let baseMax = baseIndices.max(), base.count >= 2 else {
            foreignEpisodes = [:]
            episodeSegments = episodeGroups(base)
            return
        }
        let allowance = max(5, base.count / 3)
        var plan: [Int: ForeignEpisode] = [:]
        for option in sourceOptions {
            guard option.source.id != source.id, !option.episodeList.isEmpty else { continue }
            let otherIndices = Set(option.episodeList.map(\.index))
            guard otherIndices.isSuperset(of: baseIndices) else { continue }
            let extras = option.episodeList.filter {
                !baseIndices.contains($0.index) && $0.index > baseMax
            }
            guard !extras.isEmpty, extras.count <= allowance else { continue }
            for episode in extras where plan[episode.index] == nil {
                plan[episode.index] = ForeignEpisode(episode: episode, option: option)
            }
        }
        foreignEpisodes = plan
        episodeSegments = episodeGroups(allEpisodes(detail))
    }

    /// 分段规则：能分出季就按季，其次按年份，最后把长剧切成 50 集一段。
    private func episodeGroups(_ episodes: [CatalogEpisode]) -> [EpisodeGroup] {
        guard episodes.count > 12 else { return [] }
        if let seasons = bucket(episodes, marker: Self.seasonMarker), seasons.count > 1 {
            return seasons.map { EpisodeGroup(id: "season-\($0.key)", title: $0.key, episodes: $0.value) }
        }
        if let years = bucket(episodes, marker: Self.yearMarker), years.count > 1 {
            return years
                .sorted { $0.key > $1.key }
                .map { EpisodeGroup(id: "year-\($0.key)", title: $0.key, episodes: $0.value) }
        }
        guard episodes.count > 60 else { return [] }
        var result: [EpisodeGroup] = []
        var start = 0
        while start < episodes.count {
            let slice = Array(episodes[start..<min(start + 50, episodes.count)])
            guard let first = slice.first?.index, let last = slice.last?.index else { break }
            result.append(EpisodeGroup(id: "range-\(first)", title: "\(first)–\(last)", episodes: slice))
            start += 50
        }
        return result
    }

    /// 按单集标题里的标记分桶；归不进去的（花絮 / 预告）另起一档「其它」。
    private func bucket(_ episodes: [CatalogEpisode],
                        marker: (String) -> String?) -> [(key: String, value: [CatalogEpisode])]? {
        var order: [String] = []
        var buckets: [String: [CatalogEpisode]] = [:]
        for episode in episodes {
            guard let key = marker(episode.name ?? "") else { continue }
            if buckets[key] == nil { order.append(key) }
            buckets[key, default: []].append(episode)
        }
        guard order.count > 1 else { return nil }
        let rest = episodes.filter { marker($0.name ?? "") == nil }
        if !rest.isEmpty {
            order.append("其它")
            buckets["其它"] = rest
        }
        return order.compactMap { key in buckets[key].map { (key: key, value: $0) } }
    }

    private static func seasonMarker(_ name: String) -> String? {
        guard !name.isEmpty else { return nil }
        let patterns = [#"第[0-9一二三四五六七八九十百]+季"#,
                        #"(?i)season\s*[0-9]{1,2}"#,
                        #"(?i)\bS[0-9]{1,2}\b"#]
        for pattern in patterns {
            if let range = name.range(of: pattern, options: .regularExpression) {
                return String(name[range]).uppercased()
            }
        }
        return nil
    }

    private static func yearMarker(_ name: String) -> String? {
        guard let range = name.range(of: #"(19|20)[0-9]{2}"#, options: .regularExpression)
        else { return nil }
        return String(name[range])
    }

    private func visibleEpisodes(_ detail: CatalogDetail, groups: [EpisodeGroup]) -> [CatalogEpisode] {
        var list = groups.first(where: { $0.id == episodeGroupKey })?.episodes ?? allEpisodes(detail)
        if episodeDescending { list.reverse() }
        if list.count > episodeLimit { list = Array(list.prefix(episodeLimit)) }
        return list
    }

    private func usesRowCards(_ detail: CatalogDetail) -> Bool {
        if detail.isCollection { return true }
        guard !detail.episodes.isEmpty else { return false }
        let named = detail.episodes.filter {
            !($0.name ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        }.count
        return named * 3 >= detail.episodes.count
    }

    // MARK: 跳集

    private var jumpSheet: some View {
        PhoneSheet(title: "跳到第几集",
                   subtitle: detail.map { "共 \(allEpisodes($0).count) 集，输入集号直接定位。" } ?? "") {
            VStack(alignment: .leading, spacing: 12) {
                TextField("集号", text: $jumpText)
                    .keyboardType(.numberPad)
                    .font(.system(size: 22, weight: .semibold).monospacedDigit())
                    .foregroundStyle(theme.text)
                    .padding(.horizontal, 14)
                    .frame(height: 56)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                HStack(spacing: 8) {
                    if let first = detail?.episodes.first {
                        quickJump("第 \(first.index) 集", first.index)
                    }
                    if let progress, detail?.episodes.contains(where: { $0.index == progress.episode }) == true {
                        quickJump("继续 \(progress.episode)", progress.episode)
                    }
                    if let last = detail?.episodes.last {
                        quickJump("最新 \(last.index)", last.index)
                    }
                }
                PrimaryButton(title: "定位") {
                    if let index = Int(jumpText.trimmingCharacters(in: .whitespaces)),
                       let detail {
                        jump(to: index, in: detail)
                    }
                }
            }
        }
    }

    private func quickJump(_ title: String, _ index: Int) -> some View {
        Button {
            if let detail { jump(to: index, in: detail) }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.text2)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(theme.surface2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// 定位：先切到包含它的分段、把条数放宽，再让 ScrollViewReader 滚过去。
    private func jump(to index: Int, in detail: CatalogDetail) {
        let total = allEpisodes(detail)
        guard total.contains(where: { $0.index == index }) else { return }
        sheet = nil
        if let group = episodeSegments.first(where: {
            $0.episodes.contains(where: { $0.index == index })
        }) {
            episodeGroupKey = group.id
            if let offset = group.episodes.firstIndex(where: { $0.index == index }) {
                // 倒序时目标从尾部数起：先把条数放宽到它实际出现的位置。
                let position = episodeDescending ? group.episodes.count - 1 - offset : offset
                episodeLimit = max(60, position + 20)
            }
        } else {
            episodeLimit = max(episodeLimit, total.count)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(140))
            jumpTarget = index
        }
    }

    // MARK: - iPad 大屏档案

    /// 大屏布局按 Mac 影院详情的信息层级重排：
    /// 全宽背景 → 左海报右资料 → 剧集网格 → 剧照。
    private var wideBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                wideHero
                VStack(alignment: .leading, spacing: 28) {
                    wideDossier
                    if let detail {
                        if !detail.episodes.isEmpty { wideEpisodeBlock(detail) }
                        if !detail.tags.isEmpty { tagsBlock(detail) }
                        if !detail.articleImages.isEmpty { wideGallery(detail) }
                    } else if let errorText {
                        errorBlock(errorText)
                    } else {
                        PhoneDetailSectionsSkeleton()
                        if slowHint {
                            Text("站点响应有点慢，还在解析…")
                                .font(.system(size: 11))
                                .foregroundStyle(theme.text4)
                        }
                    }
                }
                .padding(.horizontal, 34)
                .padding(.top, 26)
                .padding(.bottom, 46)
            }
        }
    }

    /// 背景图：优先用站点的剧照，没有就放大封面并虚化，压深色渐变让白字始终能读。
    private var wideHero: some View {
        CatalogWideBackdrop(source: source,
                            urlString: detail?.articleImages.first ?? item.coverURL)
            .frame(maxWidth: .infinity)
            // 先定高再加 overlay：否则 overlay 会按 0 高度排版，内容被裁到画面上方。
            .frame(height: 310)
            .overlay {
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.18), location: 0),
                    .init(color: .black.opacity(0.42), location: 0.5),
                    .init(color: .black.opacity(0.84), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                wideHeroContent
            }
            .clipped()
    }

    private var wideHeroContent: some View {
        VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(item.title)
                        .font(.system(size: 31, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if let badge = item.episodeBadge {
                        Text(badge)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.white.opacity(0.18), in: Capsule())
                    }
                }
                if let detail, !remainingFacts(detail).isEmpty {
                    Text(metaLine(detail))
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
                HStack(spacing: 12) {
                    if let detail, !detail.episodes.isEmpty {
                        Button { resume(detail) } label: {
                            HStack(spacing: 6) {
                                if loadingEpisode != nil {
                                    ProgressView().controlSize(.mini).tint(.black)
                                    Text("正在解析…")
                                } else {
                                    Image(systemName: "play.fill")
                                    Text((progress?.seconds ?? 0) > 0 ? "继续看" : "播放")
                                }
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.black.opacity(0.86))
                            .padding(.horizontal, 16)
                            .frame(height: 36)
                            .background(.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(loadingEpisode != nil)
                    } else if let detail, let first = detail.articleImages.first {
                        Button { openViewer(detail.articleImages, from: first) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "photo")
                                Text("看大图")
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.black.opacity(0.86))
                            .padding(.horizontal, 16)
                            .frame(height: 36)
                            .background(.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    if let score = tmdb?.rating ?? siteScore(detail ?? emptyDetail) {
                        HStack(spacing: 5) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 10))
                            Text(String(format: "%.1f", score))
                                .font(.system(size: 12.5, weight: .bold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(.white.opacity(0.14), in: Capsule())
                    }
                    if let progress, progress.seconds > 0 {
                        Text("\(episodeLabel(progress.episode)) · \(MobilePlayerModel.clock(progress.seconds))")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
            }
            .padding(.horizontal, 34)
            .padding(.bottom, 28)
            .zIndex(2)
    }

    /// 档案卡：左海报、右资料。资料列沿用手机端已有的 facts / 评分 / 简介 / 主演，
    /// 只是换成大屏尺度和更宽的简介行数。
    private var wideDossier: some View {
        HStack(alignment: .top, spacing: 28) {
            CatalogArtwork(source: source, urlString: item.coverURL, aspect: source.posterRatio)
                .frame(width: 212)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.line, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.22), radius: 18, y: 8)

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text(detail?.isCollection == true ? "合集档案" : "影片档案")
                        .font(.system(size: 10, weight: .semibold))
                        .kerning(2)
                        .foregroundStyle(theme.text4)
                    if let detail {
                        Text(metaLine(detail))
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.text3)
                            .lineLimit(1)
                    }
                    Spacer()
                }

                if let detail {
                    ratingStrip(detail)
                    factChips(detail)
                }

                if !synopsisText.0.isEmpty {
                    Text(synopsisText.0)
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text2)
                        .lineSpacing(4)
                        .lineLimit(expanded ? nil : 4)
                        .onTapGesture {
                            withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
                        }
                }

                if let detail, !castMembers(detail).isEmpty {
                    wideCast(castMembers(detail))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(22)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(theme.line, lineWidth: 0.5))
    }

    /// 主演：大屏用 34pt 头像 + 名字，一行能放更多，点进人物页。
    private func wideCast(_ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("主演")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.text4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(Array(names.prefix(12)), id: \.self) { name in
                        Button { onOpenPerson?(name) } label: {
                            VStack(spacing: 5) {
                                MobilePersonAvatar(name: name, size: 34)
                                Text(name)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(theme.text3)
                                    .lineLimit(1)
                                    .frame(maxWidth: 74)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// 大屏剧集：16:9 卡片铺网格，4–6 列随宽度自适应。
    private func wideEpisodeBlock(_ detail: CatalogDetail) -> some View {
        let episodes = allEpisodes(detail)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(detail.isCollection ? "合集" : "剧集")
                    .font(.system(size: 11, weight: .bold))
                    .kerning(1)
                    .foregroundStyle(theme.text4)
                Text("\(episodes.count) \(detail.isCollection ? "条" : "集")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer()
                if let progress, progress.seconds > 0 {
                    Text(detail.isCollection ? "看到第 \(progress.episode) 条" : "看到第 \(progress.episode) 集")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.accent)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 208, maximum: 300), spacing: 16)],
                      alignment: .leading, spacing: 18) {
                ForEach(episodes) { episode in
                    wideEpisodeCard(detail, episode)
                }
            }
        }
    }

    private func wideEpisodeCard(_ detail: CatalogDetail, _ episode: CatalogEpisode) -> some View {
        let current = progress?.episode == episode.index
        let info = tmdb?.episodes[episode.index]
        let owner = foreignEpisodes[episode.index]?.option.source
        return Button { play(episode) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    episodeStill(episode, info: info, source: owner)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    Text(detail.isCollection ? "第 \(episode.index) 条" : "第 \(episode.index) 集")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.58),
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(6)
                    if loadingEpisode == episode.index {
                        RoundedRectangle(cornerRadius: 9)
                            .fill(.black.opacity(0.45))
                        ProgressView().controlSize(.small).tint(.white)
                    }
                    if current {
                        RoundedRectangle(cornerRadius: 9)
                            .stroke(theme.accent, lineWidth: 2)
                    }
                }
                Text(info?.name ?? episode.name ?? "第 \(episode.index) 集")
                    .font(.system(size: 12, weight: current ? .semibold : .medium))
                    .foregroundStyle(current ? theme.accent : theme.text)
                    .lineLimit(1)
                if let overview = info?.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text3)
                        .lineSpacing(1.5)
                        .lineLimit(2)
                } else if let duration = episode.duration, !duration.isEmpty {
                    Text(duration)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                }
            }
            .opacity(loadingEpisode == nil || loadingEpisode == episode.index ? 1 : 0.55)
        }
        .buttonStyle(.plain)
        .disabled(loadingEpisode != nil)
    }

    private func wideGallery(_ detail: CatalogDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("剧照", trailing: "\(detail.articleImages.count) 张")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4),
                      spacing: 10) {
                ForEach(detail.articleImages, id: \.self) { url in
                    Button { openViewer(detail.articleImages, from: url) } label: {
                        CatalogArtwork(source: source, urlString: url, aspect: 16.0 / 9.0)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// 档案/头图共用的一行元信息：年份 · 时长 · 地区。
    private func metaLine(_ detail: CatalogDetail) -> String {
        var parts: [String] = []
        for label in ["年份", "片长", "地区", "状态"] {
            if let fact = detail.facts.first(where: { $0.label.contains(label) }),
               !fact.value.isEmpty {
                parts.append(fact.value)
            }
        }
        if parts.isEmpty, let year = tmdb?.year { parts.append("\(year)") }
        return parts.joined(separator: " · ")
    }

    /// 评分兜底需要一个空 detail 占位：没拿到详情时只可能走 TMDB 评分。
    private var emptyDetail: CatalogDetail {
        CatalogDetail(item: item, episodes: [], blocks: [], facts: [], tags: [],
                      isCollection: false, collectionTotal: 0)
    }

    @State private var errorText: String?

    /// 演职人员：一行大头像横滑，名字在头像下面，点到谁就进谁的作品页。
    @ViewBuilder
    private func castRail(_ detail: CatalogDetail) -> some View {
        let names = castMembers(detail)
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Text("演职人员")
                        .font(.system(size: 11, weight: .bold))
                        .kerning(1)
                        .foregroundStyle(theme.text4)
                    Text("\(names.count) 人")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                    Spacer(minLength: 0)
                    if onOpenPerson != nil {
                        Text("点头像看作品")
                            .font(.system(size: 9.5))
                            .foregroundStyle(theme.text4)
                    }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(names, id: \.self) { name in
                            Button {
                                onOpenPerson?(name)
                            } label: {
                                VStack(spacing: 6) {
                                    MobilePersonAvatar(name: name, size: 52)
                                    Text(name)
                                        .font(.system(size: 11))
                                        .foregroundStyle(theme.text2)
                                        .lineLimit(1)
                                        .frame(width: 64)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(onOpenPerson == nil)
                        }
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 1)
                }
            }
            .padding(.top, 18)
        }
    }

    /// 头图信息带：站点 facts（类型 / 年份 / 地区 / 状态 / 语言…）压成一排小胶囊，
    /// 不再在页面底部单独开一块「信息」网格。
    private func factChips(_ detail: CatalogDetail) -> some View {
        let facts = remainingFacts(detail).filter { !$0.label.contains("评分") }
        return Group {
            if !facts.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 5)],
                          alignment: .leading, spacing: 5) {
                    ForEach(facts) { fact in
                        HStack(spacing: 3) {
                            Text(fact.label)
                                .font(.system(size: 9))
                                .foregroundStyle(theme.text4)
                            Text(fact.value)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(theme.text2)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(theme.surface2, in: Capsule())
                    }
                }
            }
        }
    }

    /// 评分：一圈按 10 分走的进度环 + 分数，右侧写清来源与评分人数。
    @ViewBuilder
    private func ratingStrip(_ detail: CatalogDetail) -> some View {
        let score = tmdb?.rating ?? siteScore(detail)
        if let score, score > 0 {
            HStack(spacing: 9) {
                ZStack {
                    Circle().stroke(theme.line2, lineWidth: 2.2)
                    Circle()
                        .trim(from: 0, to: min(1, max(0, score / 10)))
                        .stroke(LinearGradient(colors: [theme.accent, theme.accent.opacity(0.65)],
                                               startPoint: .top, endPoint: .bottom),
                                style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(String(format: "%.1f", score))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(theme.text)
                        .monospacedDigit()
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 1) {
                    Text(tmdb?.rating != nil ? "TMDB 评分" : "站点评分")
                        .font(.system(size: 9, weight: .medium))
                        .kerning(0.4)
                        .foregroundStyle(theme.text4)
                    if let count = tmdb?.voteCount, count > 0 {
                        Text("\(count.formatted()) 人评分")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.text2)
                    } else {
                        Text("满分 10 分")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text3)
                    }
                }
            }
            .padding(.top, 1)
        }
    }

    /// 站点自带的评分（facts 里的「评分」或封面角标），作为 TMDB 缺失时的兜底。
    private func siteScore(_ detail: CatalogDetail) -> Double? {
        if let fact = detail.facts.first(where: { $0.label.contains("评分") }) {
            let digits = fact.value.filter { $0.isNumber || $0 == "." }
            if let value = Double(digits), value > 0 { return min(value, 10) }
        }
        if let text = MobilePosterBadge.rating(detail.item.remark) {
            let digits = text.filter { $0.isNumber || $0 == "." }
            if let value = Double(digits), value > 0 { return min(value, 10) }
        }
        return nil
    }

    // MARK: - 简介

    private var synopsisText: (String, Bool) {
        guard let detail else { return ("", false) }
        var paragraphs = detail.blocks.filter { $0.kind == .paragraph }.map(\.text)
        if paragraphs.isEmpty, let overview = tmdb?.overview { paragraphs = [overview] }
        let text = paragraphs.joined(separator: "\n")
        return (text, paragraphs.count > 1 || text.count > 72)
    }

    @ViewBuilder
    private func synopsisBlock(_ detail: CatalogDetail) -> some View {
        let (text, canExpand) = synopsisText
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.text2)
                    .lineSpacing(3)
                    .lineLimit(expanded ? nil : 3)
                if canExpand {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
                    } label: {
                        HStack(spacing: 3) {
                            Text(expanded ? "收起" : "展开简介")
                                .font(.system(size: 11.5, weight: .medium))
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8.5, weight: .bold))
                        }
                        .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.line, lineWidth: 0.5))
        }
    }

    // MARK: - 演员表

    /// 主演 / 导演 / 配音这些字段拆成人名，做成可横滑的主创列表。
    private func castMembers(_ detail: CatalogDetail) -> [String] {
        var names: [String] = []
        for fact in detail.facts where ["主演", "演员", "导演", "编剧", "配音", "主持"]
            .contains(where: { fact.label.contains($0) }) {
            let pieces = fact.value
                .components(separatedBy: CharacterSet(charactersIn: "/、,，·|;；"))
                .flatMap { piece -> [String] in
                    let name = piece.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return [] }
                    // 纯中文的「成毅 林更新 姜珮瑶」再按空格拆开；
                    // 带拉丁字母的（Tom Hanks）保留整体，别把英文名拆散。
                    if name.contains(" "), name.allSatisfy({ $0 == " " || !$0.isASCII }) {
                        return name.split(separator: " ").map(String.init)
                    }
                    return [name]
                }
                .filter { !$0.isEmpty && $0.count <= 16 }
            for name in pieces where !names.contains(name) {
                names.append(name)
            }
        }
        return Array(names.prefix(24))
    }

    private func castBlock(_ detail: CatalogDetail) -> some View {
        let names = castMembers(detail)
        return VStack(alignment: .leading, spacing: 8) {
            sectionTitle("演职人员", trailing: "\(names.count) 人")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(names, id: \.self) { name in
                        VStack(spacing: 5) {
                            ZStack {
                                Circle()
                                    .fill(LinearGradient(colors: [theme.accentSoft, theme.surface2],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                Text(String(name.prefix(1)))
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(theme.accent)
                            }
                            .frame(width: 48, height: 48)
                            .overlay(Circle().stroke(theme.line, lineWidth: 0.5))
                            Text(name)
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.text3)
                                .lineLimit(1)
                                .frame(width: 56)
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
        }
    }

    // MARK: - 信息 / 标签 / 剧照

    private func remainingFacts(_ detail: CatalogDetail) -> [CatalogDetailFact] {
        let used = ["主演", "演员", "导演", "编剧", "配音", "主持"]
        return detail.facts.filter { fact in !used.contains(where: { fact.label.contains($0) }) }
    }

    private func sectionTitle(_ title: String, trailing: String? = nil) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .kerning(1)
                .foregroundStyle(theme.text4)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
            }
        }
    }

    private func tagsBlock(_ detail: CatalogDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("标签")
            FlowChips(items: detail.tags) { tag in
                toast.show("标签 · \(tag)")
            }
        }
    }

    private func galleryBlock(_ detail: CatalogDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("剧照", trailing: "\(detail.articleImages.count) 张")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                      spacing: 8) {
                ForEach(detail.articleImages, id: \.self) { url in
                    Button {
                        openViewer(detail.articleImages, from: url)
                    } label: {
                        CatalogArtwork(source: source, urlString: url, aspect: 3.0 / 4.0)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// 单集剧照：TMDB 优先，其次站点单集封面；
    /// 都没有时用作品海报压暗 + 集数，不再是白白一块灰。
    /// 从别的源补来的集，封面和兜底海报都要走它自己的源。
    @ViewBuilder
    private func episodeStill(_ episode: CatalogEpisode,
                              info: MobileTMDB.Episode?,
                              source: CatalogSource? = nil) -> some View {
        let owner = source ?? self.source
        if let url = info?.stillURL, !url.isEmpty {
            RemoteArtwork(urlString: url, aspect: 16.0 / 9.0)
        } else if !episode.coverURL.isEmpty {
            CatalogArtwork(source: owner, urlString: episode.coverURL, aspect: 16.0 / 9.0)
        } else {
            ZStack {
                CatalogArtwork(source: owner, urlString: item.coverURL, aspect: 16.0 / 9.0)
                Color.black.opacity(0.48)
                Text("\(episode.index)")
                    .font(.system(size: 22, weight: .bold, design: .serif))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func errorBlock(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("读取失败")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.danger)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text3)
            Button("重试") { Task { await loadDetail(force: true) } }
                .font(.system(size: 12))
                .foregroundStyle(theme.accent)
                .buttonStyle(.plain)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.surface2, in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - 动作

    private func openViewer(_ images: [String], from url: String) {
        viewerImages = images
        viewerIndex = max(0, images.firstIndex(of: url) ?? 0)
        showViewer = true
    }

    /// 站点 facts 里的「年份 / 年代」，交给 TMDB 搜索时用来排除同名重制。
    private func releaseYear(from detail: CatalogDetail) -> Int? {
        guard let fact = detail.facts.first(where: {
            $0.label.contains("年份") || $0.label.contains("年代") || $0.label.contains("上映")
        }) else { return nil }
        return Int(String(fact.value.prefix(4)))
    }

    /// 电影还是剧集：集数优先，其次站点分类；都没线索才按电影处理。
    /// fofo / ikanpp 的线路解析经常拿不到分集，只看集数会把剧集送进电影库，TMDB 必然 0 命中。
    private func isSeries(_ detail: CatalogDetail) -> Bool {
        if detail.isCollection { return false }
        if detail.episodes.count > 1 { return true }
        let raw = [item.categoryID ?? "", detail.item.categoryID ?? ""]
            .joined(separator: " ")
            .lowercased()
        guard !raw.isEmpty else { return false }
        let markers = ["tv", "series", "dianshiju", "zongyi", "dongman",
                       "anime", "variety", "documentary", "short",
                       "剧", "动漫", "综艺", "纪录"]
        return markers.contains { raw.contains($0) }
    }

    private func episodeLabel(_ index: Int) -> String {
        "第 \(index + 1) 集"
    }

    /// 有续看记录就接着那一集，否则从第一集开始。
    private func resume(_ detail: CatalogDetail) {
        if let progress,
           let episode = detail.episodes.first(where: { $0.index == progress.episode }) {
            play(episode)
        } else if let first = detail.episodes.first {
            play(first)
        }
    }

    private func play(_ episode: CatalogEpisode) {
        // 一次只解析一条：连点不会发出多次请求，也不会让播放器抢同一个位置。
        guard loadingEpisode == nil else { return }
        loadingEpisode = episode.index
        // 补来的集只在自己那个源上能播：地址、封面、进度都落在它自己身上。
        let owner = foreignEpisodes[episode.index]?.option
        let playSource = owner?.source ?? source
        let playItem = owner?.item ?? item
        Task {
            do {
                let stream = try await MobileCatalogClient.stream(playSource, episode: episode)
                #if DEBUG
                NSLog("[LumaSource] 播放 %@ hls=%@ headers=%@", stream.url.absoluteString,
                      stream.isHLS ? "1" : "0", stream.headers.keys.sorted().joined(separator: ","))
                #endif
                player.play(MobilePlaybackTarget(title: item.title,
                                                subtitle: episode.name ?? episode.title,
                                                url: stream.url.absoluteString,
                                                headers: stream.headers,
                                                trustSelfSigned: playSource.allowsInsecureTLS == true,
                                                progressSourceID: playSource.id,
                                                progressItemID: playItem.id,
                                                progressEpisode: episode.index,
                                                progressCoverURL: playItem.coverURL,
                                                episodeInfo: episodeInfo(for: episode),
                                                prefersPortrait: playSource.kind == .huangguo),
                            queue: makeQueue(from: episode))
            } catch {
                toast.show("取不到播放地址：\(error.localizedDescription)")
            }
            loadingEpisode = nil
        }
    }

    /// 当前详情页的剧集队列：播放器点上一集 / 下一集时按需解析地址。
    /// 补来的集要回到它自己的源去解析。
    private func makeQueue(from episode: CatalogEpisode) -> MobilePlaybackQueue {
        let episodes = detail.map { allEpisodes($0) } ?? []
        let index = episodes.firstIndex { $0.index == episode.index } ?? 0
        let pageTitle = item.title
        let fallbackSource = source
        let fallbackItem = item
        let foreign = foreignEpisodes
        return MobilePlaybackQueue(index: index,
                                   count: episodes.count,
                                   titles: episodes.map(\.title)) { targetIndex in
            guard targetIndex >= 0, targetIndex < episodes.count else { return nil }
            let next = episodes[targetIndex]
            let owner = foreign[next.index]?.option
            let playSource = owner?.source ?? fallbackSource
            let playItem = owner?.item ?? fallbackItem
            guard let stream = try? await MobileCatalogClient.stream(playSource, episode: next) else {
                return nil
            }
            return MobilePlaybackTarget(title: pageTitle,
                                        subtitle: next.name ?? next.title,
                                        url: stream.url.absoluteString,
                                        headers: stream.headers,
                                        trustSelfSigned: playSource.allowsInsecureTLS == true,
                                        progressSourceID: playSource.id,
                                        progressItemID: playItem.id,
                                        progressEpisode: next.index,
                                        progressCoverURL: playItem.coverURL,
                                        episodeInfo: episodeInfo(for: next),
                                        prefersPortrait: playSource.kind == .huangguo)
        }
    }

    /// 把详情页已经拿到的刮削信息压成播放器需要的快照：播放中不再发请求。
    private func episodeInfo(for episode: CatalogEpisode) -> MobileEpisodeInfo? {
        guard let detail else { return nil }
        let synopsis = detail.blocks
            .filter { $0.kind == .paragraph }
            .prefix(4)
            .map(\.text)
            .joined(separator: "\n")
        let facts = remainingFacts(detail)
            .prefix(4)
            .map { MobileEpisodeFact(label: $0.label, value: $0.value) }
        return MobileEpisodeInfo(itemTitle: detail.item.title,
                                 episodeLabel: episode.name ?? episode.title,
                                 coverURL: episode.coverURL.isEmpty
                                     ? detail.item.coverURL : episode.coverURL,
                                 rating: MobilePosterBadge.rating(detail.item.remark),
                                 duration: episode.duration,
                                 synopsis: synopsis.isEmpty ? nil : synopsis,
                                 facts: Array(facts),
                                 cast: Array(castMembers(detail).prefix(10)),
                                 tags: Array(detail.tags.prefix(8)))
    }

    private func loadDetail(force: Bool = false) async {
        guard force || detail == nil else { return }
        guard !isLoading else { return }
        isLoading = true
        slowHint = false
        progress = MobileProgressStore.shared.progress(sourceID: source.id, itemID: item.id)
        // 站点解析要抓 HTML，部分站点还要再补一次详情页：6 秒给提示，20 秒收掉骨架换「重试」。
        // 注意这里不取消请求：万一它随后回来了，结果照样上屏，用户不必再点一次。
        let work = Task { try await MobileCatalogClient.detail(source, item: item) }
        let watchdog = Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            slowHint = true
            try? await Task.sleep(nanoseconds: 14_000_000_000)
            guard !Task.isCancelled, isLoading else { return }
            isLoading = false
            errorText = "站点响应太慢（超过 20 秒），可以重试；后台返回后会直接显示。"
        }
        do {
            let result = try await work.value
            watchdog.cancel()
            guard !Task.isCancelled else {
                isLoading = false
                scheduleRetry()
                return
            }
            slowHint = false
            detail = result
            errorText = nil
            episodeSegments = episodeGroups(result.episodes)
            // 站点详情先上屏；TMDB 的评分 / 剧照另起一次请求，慢或超时都不挡页面。
            isLoading = false
            // 聚合页的「还有哪些源有」单独跑，别按住首屏。
            Task { await loadOtherSources(for: result) }
            // 站点没给横图才去 TMDB 要：有剧照就不必多打两个请求。
            if result.articleImages.isEmpty {
                Task { await loadBackdrops(for: result) }
            }
            // 豆瓣评分单独补：榜单缓存里有就零请求，没有才带 Cookie 问一次。
            Task { await loadDoubanRating(for: result) }
            await loadTMDBAdditions(for: result)
            #if DEBUG
            // 截图与冒烟用：SIMCTL_CHILD_LUMA_DEV_PLAY_FIRST=1
            if ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_FIRST"] == "1",
               let first = result.episodes.first {
                play(first)
            }
            #endif
        } catch {
            watchdog.cancel()
            isLoading = false
            guard !Task.isCancelled else {
                scheduleRetry()
                return
            }
            #if DEBUG
            NSLog("[LumaDetail] %@ · %@ 详情失败：%@",
                  source.name, item.title, String(describing: error))
            #endif
            errorText = error.localizedDescription
        }
    }

    /// 页面被 push 动画打断时 `.task` 会直接取消。这里补一次延迟重试：
    /// 只重试「还没拿到详情」的情况，避免用户看到骨架后要再点一次。
    private func scheduleRetry() {
        Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard detail == nil, errorText == nil else { return }
            await loadDetail()
        }
    }

    // MARK: 横版背景图

    /// 站点只给竖版封面时，去 TMDB 要这部片的横版背景图，喂给头图轮播。
    /// 换源 / 换片后旧结果一律丢弃，别把上一部片的图铺到这一部上。
    private func loadBackdrops(for result: CatalogDetail) async {
        // 资源页与影院完全隔离：资源详情不问 TMDB 的横版背景。
        if scope == .resource {
            backdropImages = []
            return
        }
        // 竖屏内容不铺横幅：不为它去问 TMDB 的横版背景图。
        if prefersPortraitHero {
            backdropImages = []
            return
        }
        let key = MobileHotKey.normalize(result.item.title)
        // 同一部片换源回来：直接用上次的横图，不再问一次 TMDB。
        if let cached = Self.backdropCache[key],
           Date().timeIntervalSince(cached.at) < Self.backdropCacheTTL,
           !cached.images.isEmpty {
            backdropImages = cached.images
            return
        }
        backdropImages = []
        guard MobileTMDB.isConfigured else { return }
        let targetID = item.id
        let isTV = isSeries(result)
        let images = await MobileTMDB.backdrops(title: result.item.title,
                                                isTV: isTV,
                                                year: releaseYear(from: result))
        guard !Task.isCancelled, item.id == targetID else { return }
        backdropImages = images
        if !images.isEmpty { Self.backdropCache[key] = (Date(), images) }
        // 图换了一批，轮播从头开始，别停在上一次的页码上。
        heroIndex = 0
    }

    /// 豆瓣评分：先看榜单缓存里有没有同名条目（零请求），没有再按 Cookie 去问一次。
    private func loadDoubanRating(for result: CatalogDetail) async {
        // 豆瓣是影院侧的补全，资源详情不参与。
        guard scope != .resource else { return }
        let key = MobileHotKey.normalize(result.item.title)
        if doubanKey != key {
            doubanKey = key
            doubanScore = nil
        }
        guard doubanScore == nil else { return }
        await MobileHotStore.shared.loadIfNeeded()
        let pool = MobileHotStore.shared.douban + MobileHotStore.shared.doubanTop
        if let hit = pool.first(where: { MobileHotKey.normalize($0.title) == key }),
           let score = Double(hit.badge ?? ""), score > 0 {
            doubanScore = score
            return
        }
        let isTV = isSeries(result)
        let score = await MobileDouban.rating(title: result.item.title,
                                              isTV: isTV,
                                              year: releaseYear(from: result))
        guard !Task.isCancelled else { return }
        if let score, score > 0 { doubanScore = score }
    }

    // MARK: 聚合来源

    /// 去别的站点找同一部片：谁有、多少集、点一次多慢。
    /// 同一部片只搜一次：结果按片名键留在缓存里，换源回来、再次打开都直接用。
    private func loadOtherSources(for detail: CatalogDetail) async {
        let key = MobileHotKey.normalize(detail.item.title)
        if sourcesTitleKey != key {
            sourcesTitleKey = key
            sourceOptions = []
        }
        // 这一屏已经匹配过：保留，不再重搜。
        if !sourceOptions.isEmpty {
            ensureCurrentSourceOption(detail)
            return
        }
        if let cached = Self.sourceCache[key],
           Date().timeIntervalSince(cached.at) < Self.sourceCacheTTL {
            sourceOptions = cached.options
            ensureCurrentSourceOption(detail)
            return
        }
        guard !sourcesLoading else { return }
        sourcesLoading = true
        let token = sourceToken
        defer { sourcesLoading = false }

        var options: [SourceOption] = [
            SourceOption(source: source, item: item,
                         episodes: detail.episodes.isEmpty ? nil : detail.episodes.count,
                         episodeList: detail.episodes,
                         latency: nil)
        ]
        sourceOptions = options
        let currentID = source.id
        let title = item.title
        // 别的源最多问几个：手机上影院源上限 10 个，留一格给当前源，
        // 这样 10 个源都能被这条「来源」轨覆盖到。
        // 排序：实测快的先打；没量过的按原始顺序（影院源在前、资源源在后）。
        let candidates = mobileSources(for: scope)
            .filter { $0.id != currentID && MobileCatalogClient.isSupported($0) }
            .enumerated()
            .sorted { left, right in
                let lhs = Self.latencyMemory[left.element.id]
                let rhs = Self.latencyMemory[right.element.id]
                switch (lhs, rhs) {
                case let (lhs?, rhs?): return lhs == rhs ? left.offset < right.offset : lhs < rhs
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return left.offset < right.offset
                }
            }
            .prefix(Self.maxForeignSources)
            .map(\.element)
        sourcesTarget = candidates.count
        sourcesScanned = 0

        // 第一段：先把搜索跑完，谁的片名对上了就先出一张卡（集数待解析）。
        // 一批 4 个：源多的站点（10 个源）也能在一两轮里问完，慢站不至于把整条轨拖住。
        var hits: [(source: CatalogSource, item: CatalogItem, latency: Int)] = []
        for batch in Self.chunks(candidates, size: 4) {
            await withTaskGroup(of: (source: CatalogSource, item: CatalogItem, latency: Int)?.self) { group in
                for candidate in batch {
                    group.addTask {
                        let clock = Date()
                        guard let page = try? await MobileCatalogClient.search(candidate,
                                                                               keyword: title,
                                                                               page: 1),
                              let hit = Self.match(page.items, title: title) else { return nil }
                        return (candidate, hit, Int(Date().timeIntervalSince(clock) * 1000))
                    }
                }
                for await result in group {
                    guard !Task.isCancelled, token == sourceToken else {
                        group.cancelAll()
                        return
                    }
                    // 没命中也算问过：进度条走的是「问完了几个源」。
                    sourcesScanned += 1
                    guard let result else { continue }
                    hits.append(result)
                    Self.latencyMemory[result.source.id] = result.latency
                    options.append(SourceOption(source: result.source,
                                                item: result.item,
                                                episodes: nil,
                                                latency: result.latency))
                    // 不按集数重排：按「最快优先」的顺序稳定下来，卡片不来回跳。
                    sourceOptions = options
                }
            }
        }

        // 第二段：逐个补集数（也把完整剧集表留下，补集直接用）。
        for batch in Self.chunks(hits, size: 3) {
            await withTaskGroup(of: (UUID, [CatalogEpisode])?.self) { group in
                for hit in batch {
                    group.addTask {
                        guard let found = try? await MobileCatalogClient.detail(hit.source,
                                                                                item: hit.item)
                        else { return nil }
                        return (hit.source.id, found.episodes)
                    }
                }
                for await result in group {
                    guard !Task.isCancelled, token == sourceToken else {
                        group.cancelAll()
                        return
                    }
                    guard let (id, episodes) = result,
                          let index = options.firstIndex(where: { $0.source.id == id }) else { continue }
                    options[index].episodes = episodes.count
                    options[index].episodeList = episodes
                    sourceOptions = options
                    refreshEpisodePlan()
                }
            }
        }
        guard !Task.isCancelled, token == sourceToken else { return }
        refreshEpisodePlan()
        // 结果留在缓存里：换源回来 / 过一会再进，都不再搜一遍。
        Self.sourceCache[sourcesTitleKey] = (Date(), sourceOptions)
    }

    /// 上一次各站点的实测延迟：下次先打快的，首张卡出得更早。
    @MainActor private static var latencyMemory: [UUID: Int] = [:]

    /// 同片聚合最多再问几个源（不含当前源）：影院源上限 10 个，这里留一格给当前源。
    private static let maxForeignSources = 9

    /// 把数组切成每批 `size` 个：并发上限就靠它。
    private static func chunks<T>(_ items: [T], size: Int) -> [[T]] {
        guard size > 0 else { return [items] }
        return stride(from: 0, to: items.count, by: size).map {
            Array(items[$0..<min($0 + size, items.count)])
        }
    }

    /// 换源后当前站点可能不在已有列表里（比如缓存里没有它）：补一张，选中态才对。
    private func ensureCurrentSourceOption(_ detail: CatalogDetail) {
        guard !sourceOptions.contains(where: { $0.source.id == source.id }) else { return }
        sourceOptions.insert(SourceOption(source: source,
                                          item: item,
                                          episodes: detail.episodes.isEmpty ? nil : detail.episodes.count,
                                          episodeList: detail.episodes,
                                          latency: nil),
                             at: 0)
        refreshEpisodePlan()
    }

    /// 站点搜索是模糊匹配，这里只认片名对得上的那一条（去掉季 / 年份 / 标点再比）。
    private static func match(_ items: [CatalogItem], title: String) -> CatalogItem? {
        let target = normalTitle(title)
        guard !target.isEmpty else { return items.first }
        if let exact = items.first(where: { normalTitle($0.title) == target }) { return exact }
        return items.first { candidate in
            let name = normalTitle(candidate.title)
            guard name.count > 2, target.count > 2 else { return false }
            return name.contains(target) || target.contains(name)
        }
    }

    private static func normalTitle(_ text: String) -> String {
        var result = text.lowercased()
        for pattern in [#"第[0-9一二三四五六七八九十百]+季"#, #"(?i)season\s*[0-9]{1,2}"#,
                        #"(19|20)[0-9]{2}"#, #"[\s《》「」【】\[\]（）()·・:：\-—_.,，!！?？]"#] {
            result = result.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return result
    }

    /// TMDB 补全：失败静默（详情页照常用站点数据），结果在 Kit 里有缓存，重复进入不再请求。
    private func loadTMDBAdditions(for result: CatalogDetail) async {
        // 资源页不碰 TMDB：评分、演员、单集资料都只按站点自己的数据展示。
        guard scope != .resource else { return }
        guard tmdb == nil else { return }
        let year = releaseYear(from: result)
        let series = isSeries(result)
        let meta = await MobileTMDB.enrich(title: item.title,
                                           year: year,
                                           // 集数拿不到时按站点分类判断，别把剧集送进电影库。
                                           isTV: series,
                                           episodeCount: result.episodes.count)
        guard !Task.isCancelled else { return }
        if let meta {
            tmdb = meta
            return
        }
        // 第一次超时 / 断网（国内直连 TMDB 经常抖）：等一会静默再试一次，
        // 别让一次抖动把整页的评分和单集资料都清零。
        try? await Task.sleep(for: .milliseconds(1_500))
        guard !Task.isCancelled, tmdb == nil else { return }
        tmdb = await MobileTMDB.enrich(title: item.title,
                                       year: year,
                                       isTV: series,
                                       episodeCount: result.episodes.count)
    }
}

// MARK: - 图集大图

struct MobileGalleryViewer: View {
    let source: CatalogSource
    let images: [String]
    @State var index: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .top) {
            // 图站正文配图也用同一套看图手势：左右翻、双击 / 捏合缩放、下滑退出。
            MobilePhotoPager(count: images.count, index: $index) {
                dismiss()
            } page: { offset in
                CatalogImagePage(source: source, urlString: images[offset])
            }

            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(.black.opacity(0.45), in: Circle())
                }
                .buttonStyle(.plain)
                Spacer()
                Text("\(index + 1) / \(images.count)")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.2), value: index)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
    }
}

/// 图站里的一页：图到了淡入，还没到就铺一层深色底，尺寸与正式图一致，不跳版。
private struct CatalogImagePage: View {
    let source: CatalogSource
    let urlString: String

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .transition(.opacity)
            } else {
                ProgressView().controlSize(.large).tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.2), value: image != nil)
        .task(id: urlString) {
            image = await MobileArtworkCache.shared.image(for: source, urlString: urlString)
        }
    }
}

// MARK: - 电视频道

struct MobileTVChannelsView: View {
    let playlist: TVPlaylist

    @Environment(\.phoneTheme) private var theme
    @Environment(MobilePlaybackCenter.self) private var player
    @State private var channels: [MobileChannel] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var keyword = ""
    /// 频道列表分批铺开，滑到底自动续（和 mac 的频道列表一致）。
    @State private var visibleCount = 80

    private var grouped: [MobileChannelGroup] {
        let filtered = keyword.isEmpty
            ? channels
            : channels.filter { $0.name.localizedCaseInsensitiveContains(keyword) }
        return MobileIPTVClient.grouped(Array(filtered.prefix(visibleCount)))
    }

    private var totalFiltered: Int {
        keyword.isEmpty
            ? channels.count
            : channels.filter { $0.name.localizedCaseInsensitiveContains(keyword) }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            content
        }
        .background(theme.bg)
        .navigationTitle(playlist.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(theme.text4)
            TextField("搜频道", text: $keyword)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(theme.surface2, in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && channels.isEmpty {
            VStack {
                ProgressView().tint(theme.text2).padding(.top, 60)
                Spacer()
            }
        } else if let errorText {
            VStack(spacing: 10) {
                PhoneEmptyState(icon: "tv.slash", title: "拉不到频道", message: errorText,
                                actionTitle: "重试") {
                    Task { await load() }
                }
                Spacer()
            }
            .padding(.top, 30)
        } else if channels.isEmpty {
            VStack(spacing: 10) {
                PhoneEmptyState(icon: "tv", title: "这个源里没有频道",
                                message: "检查 M3U 内容，或换一个直播源。")
                Spacer()
            }
            .padding(.top, 30)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(grouped) { group in
                        Section {
                            ForEach(group.channels) { channel in
                                channelRow(channel)
                            }
                        } header: {
                            Text(group.name)
                                .font(.system(size: 11, weight: .bold))
                                .kerning(1)
                                .foregroundStyle(theme.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, PhoneSpacing.page)
                                .padding(.vertical, 7)
                                .background(theme.bg)
                        }
                    }
                }

                if visibleCount < totalFiltered {
                    MobilePagingFooter(isLoading: false, hasMore: true, doneText: "", autoTrigger: false) {
                        visibleCount += 80
                    }
                }
            }
            .mobileAutoPaging(isEnabled: visibleCount < totalFiltered) {
                visibleCount += 80
            }
            .onChange(of: keyword) { _, _ in visibleCount = 80 }
            .padding(.bottom, 24)
        }
    }

    private func channelRow(_ channel: MobileChannel) -> some View {
        Button {
            MobileProgressStore.shared.recordVisit(sourceID: channel.tv.playlistID,
                                                   itemID: channel.id,
                                                   title: channel.name,
                                                   coverURL: channel.logo ?? "")
            player.play(.tvLive(channel: channel,
                                wall: channels,
                                playlists: [playlist],
                                epgURLString: MobileEPG.epgURL(for: playlist)))
        } label: {
            HStack(spacing: 10) {
                ChannelMark(channel: channel, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(channel.name)
                        .font(.system(size: 13.5))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    if !channel.subtitle.isEmpty {
                        Text(channel.subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(theme.text4)
                    }
                }
                Spacer()
                Image(systemName: "play.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(theme.text4)
            }
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 54)
        }
    }

    private func load() async {
        guard channels.isEmpty, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            channels = MobileIPTVClient.sorted(try await MobileIPTVClient.channels(for: playlist))
            #if DEBUG
            // 截图与冒烟用：SIMCTL_CHILD_LUMA_DEV_PLAY_FIRST=1
            if ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_FIRST"] == "1",
               let first = channels.first {
                player.play(MobilePlaybackTarget(title: first.name,
                                                subtitle: first.group,
                                                url: first.url,
                                                headers: first.headers))
            }
            #endif
        } catch {
            errorText = error.localizedDescription
        }
    }
}
#endif