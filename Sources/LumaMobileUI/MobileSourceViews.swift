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
    var seen = Set<UUID>()
    let all = MobileSourceStore.shared.cinemaSources
        + MobileSourceStore.shared.sources(for: .catalogResource)
    return all.filter { $0.isEnabled && seen.insert($0.id).inserted }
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
                                        onOpenPerson: { path.append(.person($0)) })
            case .cloudAccount(let account):
                MobileCloudBrowseView(account: account)
            case .person(let name):
                MobilePersonPage(name: name, path: $path)
            case .aggregate(let title):
                MobileTitleAggregatePage(title: title, path: $path)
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
                    store.remove(sourceID: source.id, scope: scope)
                    toast.show("已删除 \(source.name)")
                }
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 49)
            }

        case .playlist(let playlist):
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
                    store.remove(sourceID: playlist.id, scope: .television)
                    toast.show("已删除 \(playlist.name)")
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
    let source: CatalogSource
    let item: CatalogItem
    /// 点主演头像：推进同一个导航栈里的演员页。
    var onOpenPerson: ((String) -> Void)?
    /// 右侧详情栏：iPad 影院把详情收进 36% 宽的一列，这里强制走紧凑布局。
    var railLayout: Bool = false

    @Environment(\.phoneTheme) private var theme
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

    private var shown: CatalogDetail? { detail }

    var body: some View {
        Group {
            if sizeClass == .regular && !railLayout {
                wideBody
            } else {
                compactBody
            }
        }
        .background(theme.bg)
        // 标题在头图里已经有了，导航栏不再重复一遍；返回按钮留在左上角。
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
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
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // 大图做背景，标题直接落在图上：不再「海报 + 白卡」两层叠。
                heroBackdrop

                VStack(alignment: .leading, spacing: 0) {
                    titleBlock
                    if let detail {
                        ratingRow(detail)
                        synopsisRow
                        actionRow(detail)
                        if !castMembers(detail).isEmpty {
                            heroCast(castMembers(detail))
                                .padding(.top, 10)
                        }
                        sourceRow
                        episodeSection(detail)
                        basicInfoBlock(detail)
                        if !detail.tags.isEmpty { tagsBlock(detail) }
                        if !detail.articleImages.isEmpty { galleryBlock(detail) }
                    } else if let errorText {
                        errorBlock(errorText)
                            .padding(.top, 6)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            PhoneDetailSectionsSkeleton()
                            // 6 秒还没回来：先告诉用户在等站点，而不是让骨架一直转。
                            if slowHint {
                                Text("站点响应有点慢，还在解析…")
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.text4)
                            }
                        }
                        .padding(.top, 16)
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
                // 标题压在渐变上：头图下缘已经渐到页面底色，文字仍然清楚。
                .padding(.top, -44)
                .padding(.bottom, 28)
            }
        }
    }

    // MARK: - 沉浸头图

    /// 横版剧照铺满，下缘渐到页面底色；没有剧照时用海报裁切。
    private var heroBackdrop: some View {
        CatalogWideBackdrop(source: source,
                            urlString: detail?.articleImages.first ?? item.coverURL,
                            blur: 0)
            .frame(maxWidth: .infinity)
            .frame(height: 236)
            .overlay {
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.42), location: 0),
                    .init(color: .black.opacity(0.22), location: 0.34),
                    .init(color: theme.bg.opacity(0.72), location: 0.74),
                    .init(color: theme.bg, location: 1)
                ], startPoint: .top, endPoint: .bottom)
            }
            .clipped()
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title)
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(theme.text)
                .lineLimit(2)
                .minimumScaleFactor(0.82)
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
                if let detail, !metaLine(detail).isEmpty {
                    Text(metaLine(detail))
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text3)
                        .lineLimit(1)
                }
            }
        }
    }

    /// 评分与来源压在同一行：分数、人数、源名，一眼看到「能不能播、在哪播」。
    private func ratingRow(_ detail: CatalogDetail) -> some View {
        HStack(alignment: .center, spacing: 10) {
            ratingStrip(detail)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 8.5))
                Text(source.name)
                    .lineLimit(1)
            }
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(theme.text3)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(theme.surface2, in: Capsule())
        }
        .padding(.top, 9)
    }

    @ViewBuilder
    private var synopsisRow: some View {
        if !synopsisText.0.isEmpty {
            Text(synopsisText.0)
                .font(.system(size: 12))
                .foregroundStyle(theme.text2)
                .lineSpacing(3)
                .lineLimit(expanded ? nil : 2)
                .padding(.top, 9)
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.18)) { expanded.toggle() }
                }
        }
    }

    /// 播放入口放在简介下面：第一屏就能播，不用滚到底部找按钮。
    @ViewBuilder
    private func actionRow(_ detail: CatalogDetail) -> some View {
        HStack(spacing: 8) {
            if !detail.episodes.isEmpty {
                Button {
                    resume(detail)
                } label: {
                    HStack(spacing: 7) {
                        if loadingEpisode != nil {
                            ProgressView().controlSize(.mini).tint(theme.bg)
                            Text("正在解析…")
                        } else {
                            Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                            Text(primaryActionTitle).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.bg)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(theme.accent.opacity(loadingEpisode == nil ? 1 : 0.75),
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(loadingEpisode != nil)
            } else if let first = detail.articleImages.first {
                Button {
                    openViewer(detail.articleImages, from: first)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "photo").font(.system(size: 11, weight: .bold))
                        Text("看大图")
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.bg)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            ShareLink(item: item.title) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.text2)
                    .frame(width: 44, height: 44)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
        .padding(.top, 11)
    }

    private var primaryActionTitle: String {
        guard let progress, progress.seconds > 0 else { return "播放" }
        return "继续第 \(progress.episode) 集 · \(MobilePlayerModel.clock(progress.seconds))"
    }

    /// 源名只在详情页出现一次；点开源站管理才看得到列表。
    private var sourceRow: some View {
        HStack(spacing: 7) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 9))
                .foregroundStyle(theme.accent)
            Text("来源 · \(source.name)")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.text2)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text("线路自动选最快")
                .font(.system(size: 10))
                .foregroundStyle(theme.text4)
        }
        .padding(.horizontal, 11)
        .frame(height: 38)
        .background(theme.surface2, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.top, 10)
    }

    /// 选集：短剧 / 剧集用数字网格，一眼看到更新到第几集；合集仍用列表。
    @ViewBuilder
    private func episodeSection(_ detail: CatalogDetail) -> some View {
        if !detail.episodes.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(detail.isCollection ? "合集" : "选集")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(theme.text)
                    if let progress, progress.seconds > 0 {
                        Text("看到第 \(progress.episode) 集")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(theme.accent)
                    }
                    Spacer(minLength: 0)
                    Text("共 \(detail.episodes.count) \(detail.isCollection ? "条" : "集")")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                }
                if detail.isCollection {
                    episodeBlock(detail)
                } else {
                    episodeGrid(detail)
                }
            }
            .padding(.top, 16)
        }
    }

    private func episodeGrid(_ detail: CatalogDetail) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 8),
                  spacing: 5) {
            ForEach(detail.episodes) { episode in
                let current = progress?.episode == episode.index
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
                }
                .buttonStyle(.plain)
                .disabled(loadingEpisode != nil)
            }
        }
    }

    /// 基本信息：站点 facts 全量铺开，放在选集之后，不占首屏。
    @ViewBuilder
    private func basicInfoBlock(_ detail: CatalogDetail) -> some View {
        let facts = remainingFacts(detail)
        if !facts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("基本信息")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                    GridItem(.flexible(), spacing: 12)],
                          alignment: .leading, spacing: 7) {
                    ForEach(facts) { fact in
                        HStack(alignment: .top, spacing: 5) {
                            Text(fact.label)
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.text4)
                                .frame(width: 40, alignment: .leading)
                            Text(fact.value)
                                .font(.system(size: 11))
                                .foregroundStyle(theme.text2)
                                .lineLimit(2)
                        }
                    }
                }
            }
            .padding(.top, 16)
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(detail.isCollection ? "合集" : "剧集")
                    .font(.system(size: 11, weight: .bold))
                    .kerning(1)
                    .foregroundStyle(theme.text4)
                Text("\(detail.episodes.count) \(detail.isCollection ? "条" : "集")")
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
                ForEach(detail.episodes) { episode in
                    wideEpisodeCard(detail, episode)
                }
            }
        }
    }

    private func wideEpisodeCard(_ detail: CatalogDetail, _ episode: CatalogEpisode) -> some View {
        let current = progress?.episode == episode.index
        let info = tmdb?.episodes[episode.index]
        return Button { play(episode) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    episodeStill(episode, info: info)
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

    /// 主演：头图里一排带头像的小卡片，点谁就进谁的作品页。
    private func heroCast(_ names: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("主演")
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.text4)
                ForEach(Array(names.prefix(8)), id: \.self) { name in
                    Button {
                        onOpenPerson?(name)
                    } label: {
                        HStack(spacing: 4) {
                            MobilePersonAvatar(name: name, size: 20)
                            Text(name)
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.text3)
                                .lineLimit(1)
                        }
                        .padding(.trailing, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: 24)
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
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && $0.count <= 16 }
            for name in pieces where !names.contains(name) {
                names.append(name)
            }
        }
        return Array(names.prefix(16))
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

    /// 剧集：每条一张横卡——左边剧照压着「第 N 集」，右边剧名与一句剧情。
    /// 剧照与单集简介来自 TMDB 的 season 接口；没配 Key 或没匹配到时退回站点的单集封面。
    private func episodeBlock(_ detail: CatalogDetail) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(detail.isCollection ? "合集" : "剧集")
                    .font(.system(size: 11, weight: .bold))
                    .kerning(1)
                    .foregroundStyle(theme.text4)
                Spacer()
                if let progress, progress.seconds > 0 {
                    Text(detail.isCollection ? "看到第 \(progress.episode) 条" : "看到第 \(progress.episode) 集")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.accent)
                }
                Text("\(detail.episodes.count) \(detail.isCollection ? "条" : "集")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
            }

            LazyVStack(spacing: 8) {
                ForEach(detail.episodes) { episode in
                    episodeRow(detail, episode)
                }
            }
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private func episodeRow(_ detail: CatalogDetail, _ episode: CatalogEpisode) -> some View {
        let current = progress?.episode == episode.index
        let info = tmdb?.episodes[episode.index]
        Button {
            play(episode)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                ZStack(alignment: .bottomLeading) {
                    episodeStill(episode, info: info)
                        .frame(width: 108)
                    Text(detail.isCollection ? "第 \(episode.index) 条" : "第 \(episode.index) 集")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.56),
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(5)
                    if loadingEpisode == episode.index {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(.black.opacity(0.45))
                        ProgressView().controlSize(.small).tint(.white)
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(info?.name ?? episode.name ?? "第 \(episode.index) 集")
                        .font(.system(size: 12, weight: current ? .semibold : .medium))
                        .foregroundStyle(current ? theme.accent : theme.text)
                        .lineLimit(1)
                    if loadingEpisode == episode.index {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini).tint(theme.accent)
                            Text("正在解析播放地址…")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.text3)
                        }
                    } else if let overview = info?.overview, !overview.isEmpty {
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
                .padding(.top, 1)

                Spacer(minLength: 0)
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

    /// 单集剧照：TMDB 优先，其次站点单集封面；
    /// 都没有时用作品海报压暗 + 集数，不再是白白一块灰。
    @ViewBuilder
    private func episodeStill(_ episode: CatalogEpisode, info: MobileTMDB.Episode?) -> some View {
        if let url = info?.stillURL, !url.isEmpty {
            RemoteArtwork(urlString: url, aspect: 16.0 / 9.0)
        } else if !episode.coverURL.isEmpty {
            CatalogArtwork(source: source, urlString: episode.coverURL, aspect: 16.0 / 9.0)
        } else {
            ZStack {
                CatalogArtwork(source: source, urlString: item.coverURL, aspect: 16.0 / 9.0)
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
        Task {
            do {
                let stream = try await MobileCatalogClient.stream(source, episode: episode)
                #if DEBUG
                NSLog("[LumaSource] 播放 %@ hls=%@ headers=%@", stream.url.absoluteString,
                      stream.isHLS ? "1" : "0", stream.headers.keys.sorted().joined(separator: ","))
                #endif
                player.play(MobilePlaybackTarget(title: item.title,
                                                subtitle: episode.name ?? episode.title,
                                                url: stream.url.absoluteString,
                                                headers: stream.headers,
                                                trustSelfSigned: source.allowsInsecureTLS == true,
                                                progressSourceID: source.id,
                                                progressItemID: item.id,
                                                progressEpisode: episode.index,
                                                progressCoverURL: item.coverURL,
                                                episodeInfo: episodeInfo(for: episode)),
                            queue: makeQueue(from: episode))
            } catch {
                toast.show("取不到播放地址：\(error.localizedDescription)")
            }
            loadingEpisode = nil
        }
    }

    /// 当前详情页的剧集队列：播放器点上一集 / 下一集时按需解析地址。
    private func makeQueue(from episode: CatalogEpisode) -> MobilePlaybackQueue {
        let episodes = detail?.episodes ?? []
        let index = episodes.firstIndex { $0.index == episode.index } ?? 0
        let source = self.source
        let item = self.item
        return MobilePlaybackQueue(index: index,
                                   count: episodes.count,
                                   titles: episodes.map(\.title)) { targetIndex in
            guard targetIndex >= 0, targetIndex < episodes.count else { return nil }
            let next = episodes[targetIndex]
            guard let stream = try? await MobileCatalogClient.stream(source, episode: next) else {
                return nil
            }
            return MobilePlaybackTarget(title: item.title,
                                        subtitle: next.name ?? next.title,
                                        url: stream.url.absoluteString,
                                        headers: stream.headers,
                                        trustSelfSigned: source.allowsInsecureTLS == true,
                                        progressSourceID: source.id,
                                        progressItemID: item.id,
                                        progressEpisode: next.index,
                                        progressCoverURL: item.coverURL,
                                        episodeInfo: episodeInfo(for: next))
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
            // 站点详情先上屏；TMDB 的评分 / 剧照另起一次请求，慢或超时都不挡页面。
            isLoading = false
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

    /// TMDB 补全：失败静默（详情页照常用站点数据），结果在 Kit 里有缓存，重复进入不再请求。
    private func loadTMDBAdditions(for result: CatalogDetail) async {
        guard tmdb == nil else { return }
        let meta = await MobileTMDB.enrich(title: item.title,
                                           year: releaseYear(from: result),
                                           // 单集条目（电影）走电影库，多集才查剧集分季。
                                           isTV: !result.isCollection && result.episodes.count > 1,
                                           episodeCount: result.episodes.count)
        guard !Task.isCancelled else { return }
        tmdb = meta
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
            player.play(MobilePlaybackTarget(title: channel.name,
                                            subtitle: channel.group,
                                            url: channel.url,
                                            headers: channel.headers,
                                            guide: MobilePlaybackGuide(channelName: channel.name,
                                                                       tv: channel.tv,
                                                                       epgURLString: MobileEPG.epgURL(for: playlist))))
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