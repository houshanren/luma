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

    var aspect: Double {
        isGallery ? 3.0 / 4.0 : 16.0 / 9.0
    }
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

// MARK: - iPhone 资源首页（13 屏主结构）

struct PhoneResourceStudioView: View {
    var onAskAI: () -> Void = {}

    @Environment(\.phoneTheme) private var theme
    @State private var store = MobileSourceStore.shared

    @State private var path: [MobileSourceRoute] = []
    @State private var segment: ResourceStudioSegment = .comprehensive
    @AppStorage(SettingsKeys.mobileResourceSource) private var selectedIDRaw = ""

    @State private var showSwitcher = false
    @State private var showFilter = false
    @State private var showSearch = false
    @State private var showTagWall = false
    @State private var showPersonIndex = false
    @State private var homeSite: CatalogSource?
    @State private var studioTarget: ResourceStudioTarget?
    @State private var galleryEntry: ResourceFeedEntry?

    /// 站点分类树：按站点 id 缓存，切回来不重拉。
    @State private var categories: [UUID: [CatalogCategory]] = [:]
    @State private var loadingCategoryIDs: Set<UUID> = []

    @State private var feed: [ResourceFeedEntry] = []
    @State private var feedLoading = false
    @State private var feedFailed = false
    @State private var feedToken = UUID()

    /// 视频 / 图集段的站内分类选择。
    @State private var categoryID = ""

    /// 筛选：桶 + 地区。
    @State private var bucketFilter: ResourceBucket?
    @State private var regionFilter: String?

    private var sources: [CatalogSource] {
        store.sources(for: .catalogResource).filter(\.isEnabled)
    }

    private var sites: [CatalogSource] {
        sources.filter { $0.kind.siteCategory == segment.siteCategory }
    }

    private var selectedSite: CatalogSource? {
        if let id = UUID(uuidString: selectedIDRaw),
           let hit = sites.first(where: { $0.id == id }) {
            return hit
        }
        return sites.first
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

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if sources.isEmpty {
                    emptyState
                } else {
                    header
                    segmentBar
                    filterRow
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
                                            onOpenPerson: { path.append(.person($0)) })
                case .cloudAccount(let account):
                    MobileCloudBrowseView(account: account)
                case .resourceSites:
                    MobileResourceSiteLibraryPage(path: $path)
                case .person(let name):
                    MobilePersonPage(name: name, path: $path)
                case .aggregate(let title):
                    MobileTitleAggregatePage(title: title, path: $path)
                case .resourceLatest:
                    MobileResourceLatestPage(path: $path)
                case .television, .cinemaSources, .tvSources:
                    EmptyView()
                }
            }
        }
        .sheet(isPresented: $showSwitcher) { switcherSheet }
        .sheet(isPresented: $showFilter) { filterSheet }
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
                                      studioTarget = ResourceStudioTarget(name: name)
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
        .sheet(item: $studioTarget) { target in
            ResourceStudioPage(name: target.name)
                .environment(\.phoneTheme, theme)
        }
        .fullScreenCover(item: $galleryEntry) { entry in
            ResourceGalleryViewer(source: entry.source, item: entry.item)
        }
        .fullScreenCover(isPresented: $showSearch) {
            MobileGlobalSearchView(sources: sources,
                                   scopes: [MobileSearchScope(title: "全部站点", sources: sources)])
                .environment(\.phoneTheme, theme)
        }
        .task(id: segment) {
            categoryID = ""
            if segment == .comprehensive { await loadFeed() }
            await loadCategories(for: selectedSite)
        }
        .onChange(of: selectedIDRaw) { _, _ in
            categoryID = ""
            Task { await loadCategories(for: selectedSite) }
        }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(spacing: 10) {
            Text("资源")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(theme.text)

            Button {
                showSearch = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                    Text("标题 / 分类 / 站点")
                        .font(.system(size: 12))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.text4)
                .padding(.horizontal, 11)
                .frame(height: 32)
                .background(Capsule().fill(theme.surface2))
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showTagWall = true
            } label: {
                Image(systemName: "tag")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.text2)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(theme.surface2))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("标签墙")

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showSwitcher = true
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.text2)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(theme.surface2))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换站点")
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var segmentBar: some View {
        HStack(spacing: 6) {
            ForEach(ResourceStudioSegment.allCases) { item in
                let count = sources.filter { $0.kind.siteCategory == item.siteCategory }.count
                Button {
                    guard item != segment else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.easeOut(duration: 0.2)) { segment = item }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 11, weight: .medium))
                        Text(item.rawValue)
                            .font(.system(size: 12.5, weight: item == segment ? .semibold : .regular))
                        if count > 0 {
                            Text("\(count)")
                                .font(.system(size: 9))
                                .opacity(item == segment ? 0.6 : 0.8)
                        }
                    }
                    .foregroundStyle(item == segment ? theme.bg : theme.text2)
                    .frame(maxWidth: .infinity)
                    .frame(height: 34)
                    .background {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(item == segment ? theme.text : theme.surface2)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.bottom, 8)
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ResourceChip(text: "站点", selected: false) {
                    showSwitcher = true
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
                Button {
                    showFilter = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 10, weight: .medium))
                        Text("筛选")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(theme.text2)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(theme.bg))
                    .overlay(Capsule().stroke(theme.line2, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .padding(.bottom, 8)
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        switch segment {
        case .comprehensive:
            feedContent
        case .video, .gallery:
            siteGridContent
        }
    }

    private var feedContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("本周新增")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(theme.text)
                    Text("\(feed.count) 条 · \(sources.count) 个站点")
                        .font(.system(size: 10))
                        .foregroundStyle(theme.text4)
                    Spacer(minLength: 0)
                    Button {
                        path.append(.resourceLatest)
                    } label: {
                        Text("全部 ›")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(MobileTokens.Color.goldDeep)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 6)
                .padding(.bottom, 4)

                if feedLoading && feed.isEmpty {
                    PhoneLoadingHint(title: "正在汇总各站…", subtitle: "取每个站的第一页")
                        .padding(.horizontal, PhoneSpacing.page)
                        .padding(.top, 10)
                } else if feed.isEmpty {
                    PhoneEmptyState(icon: "antenna.radiowaves.left.and.right.slash",
                                    title: "暂时没有新内容",
                                    message: "站点没有回应，或这一批都是空页。",
                                    actionTitle: "重新整理") {
                        Task { await loadFeed(force: true) }
                    }
                    .padding(.top, 20)
                } else {
                    ForEach(feed.prefix(30)) { entry in
                        Button {
                            if entry.isGallery {
                                galleryEntry = entry
                            } else {
                                path.append(.detail(entry.source, entry.item))
                            }
                        } label: {
                            ResourceFeedRow(entry: entry)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, PhoneSpacing.page)
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .refreshable { await loadFeed(force: true) }
    }

    @ViewBuilder
    private var siteGridContent: some View {
        if let site = selectedSite {
            VStack(spacing: 0) {
                siteHeader(site)
                if !visibleCategories.isEmpty {
                    categoryRail(site)
                }
                MobileCatalogGrid(source: site,
                                  category: selectedCategory,
                                  keyword: "",
                                  path: $path,
                                  onOpen: { item in
                                      if item.isGallery(in: site) {
                                          galleryEntry = ResourceFeedEntry(source: site, item: item)
                                      } else {
                                          path.append(.detail(site, item))
                                      }
                                  })
                    .id("\(site.id.uuidString)|\(categoryID)")
            }
        } else {
            PhoneEmptyState(icon: "tray",
                            title: "没有可用的\(segment.rawValue)站",
                            message: "去「全部站点」里启用一个，或切到别的站别。",
                            actionTitle: "管理站点") {
                path.append(.resourceSites)
            }
        }
    }

    private func siteHeader(_ site: CatalogSource) -> some View {
        let shape = ResourceSiteShape.detect(categories[site.id] ?? [])
        return HStack(spacing: 8) {
            Text(site.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.text)
                .lineLimit(1)
            ResourceShapeBadge(shape: shape)
            Spacer(minLength: 0)
            Button {
                showSwitcher = true
            } label: {
                Text("切换站")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(theme.text2)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(Capsule().fill(theme.surface2))
            }
            .buttonStyle(.plain)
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
        .padding(.bottom, 6)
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

    private var emptyState: some View {
        PhoneEmptyState(icon: "link.badge.plus",
                        title: "还没有资源站",
                        message: "在 mac 的「网络资源」页导出配置，把 json 导进来就能开始。",
                        actionTitle: "导入 / 管理站点") {
            path.append(.resourceSites)
        }
    }

    // MARK: 站点切换

    private var switcherSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(CatalogSiteCategory.displayOrder, id: \.self) { kind in
                        let group = sources.filter { $0.kind.siteCategory == kind }
                        if !group.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Text(kind.title)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(theme.text)
                                    Text("\(group.count) 个")
                                        .font(.system(size: 10))
                                        .foregroundStyle(theme.text4)
                                    Spacer(minLength: 0)
                                }
                                VStack(spacing: 0) {
                                    ForEach(group) { site in
                                        switcherRow(site, kind: kind)
                                    }
                                }
                                .background(RoundedRectangle(cornerRadius: 12).fill(theme.surface2))
                            }
                        }
                    }

                    Button {
                        showSwitcher = false
                        path.append(.resourceSites)
                    } label: {
                        HStack {
                            Image(systemName: "slider.horizontal.3")
                            Text("管理全部站点")
                            Spacer(minLength: 0)
                            Text("\(sources.count)")
                                .foregroundStyle(theme.text4)
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text2)
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(RoundedRectangle(cornerRadius: 12).fill(theme.surface2))
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
            .background(theme.bg)
            .navigationTitle("切换站点")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                // 站点形状要看完分类树才知道；进面板时补一批，徽标和比例才有意义。
                let tree = await ResourceTaxonomyLoader.categories(for: sources, limit: 10)
                for (id, list) in tree where categories[id] == nil {
                    categories[id] = list
                }
            }
        }
        .presentationDetents([.large])
    }

    private func switcherRow(_ site: CatalogSource, kind: CatalogSiteCategory) -> some View {
        let isOn = selectedSite?.id == site.id && segment.siteCategory == kind
        let shape = ResourceSiteShape.detect(categories[site.id] ?? [])
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            selectedIDRaw = site.id.uuidString
            segment = ResourceStudioSegment.allCases.first { $0.siteCategory == kind } ?? segment
            showSwitcher = false
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        } label: {
            HStack(spacing: 9) {
                Text(String(site.name.prefix(1)))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isOn ? theme.bg : theme.text2)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(isOn ? theme.text : theme.bg))
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(site.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(theme.text)
                            .lineLimit(1)
                        if categories[site.id] != nil {
                            ResourceShapeBadge(shape: shape)
                        }
                    }
                    Text(subtitle(for: site, kind: kind))
                        .font(.system(size: 10))
                        .foregroundStyle(theme.text4)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if isOn {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func subtitle(for site: CatalogSource, kind: CatalogSiteCategory) -> String {
        let count = categories[site.id]?.count
        let ratio = String(format: "%.2f", site.posterRatio)
        if let count, count > 0 {
            return "\(kind.title) · \(count) 个分类 · 比例 \(ratio)"
        }
        return "\(kind.title) · 比例 \(ratio)"
    }

    // MARK: 筛选

    private var filterSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("站别")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.text)
                        HStack(spacing: 6) {
                            ForEach(ResourceStudioSegment.allCases) { item in
                                ResourceChip(text: item.rawValue, selected: segment == item) {
                                    withAnimation(.easeOut(duration: 0.18)) { segment = item }
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("分类桶")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.text)
                        HStack(spacing: 6) {
                            ResourceChip(text: "全部", selected: bucketFilter == nil) {
                                withAnimation(.easeOut(duration: 0.18)) { bucketFilter = nil }
                            }
                            ForEach(ResourceBucket.allCases.filter { $0 != .nav }, id: \.self) { bucket in
                                ResourceChip(text: bucket.rawValue,
                                             selected: bucketFilter == bucket,
                                             tint: bucket.tint) {
                                    withAnimation(.easeOut(duration: 0.18)) {
                                        bucketFilter = bucketFilter == bucket ? nil : bucket
                                    }
                                }
                            }
                        }
                    }

                    if !regions.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("地区（来自站点分类）")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(theme.text)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 6)],
                                      alignment: .leading, spacing: 6) {
                                ForEach(regions, id: \.self) { region in
                                    ResourceChip(text: region, selected: regionFilter == region) {
                                        withAnimation(.easeOut(duration: 0.18)) {
                                            regionFilter = regionFilter == region ? nil : region
                                        }
                                    }
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("当前站点")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.text)
                        ForEach(sites) { site in
                            Button {
                                selectedIDRaw = site.id.uuidString
                            } label: {
                                HStack(spacing: 8) {
                                    Text(site.name)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(theme.text)
                                    Spacer(minLength: 0)
                                    if selectedSite?.id == site.id {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(MobileTokens.Color.goldDeep)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .frame(height: 38)
                                .background(RoundedRectangle(cornerRadius: 9).fill(theme.surface2))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .background(theme.bg)
            .navigationTitle("筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showFilter = false }
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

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
        feedFailed = false
        defer { feedLoading = false }

        let targets = Array(sources.prefix(8))
        var collected: [ResourceFeedEntry] = []

        await withTaskGroup(of: (CatalogSource, [CatalogItem])?.self) { group in
            for source in targets {
                group.addTask {
                    guard let page = try? await MobileCatalogClient.home(source, page: 1),
                          !page.items.isEmpty else { return nil }
                    return (source, Array(page.items.prefix(4)))
                }
            }
            for await result in group {
                guard let (source, items) = result else { continue }
                collected.append(contentsOf: items.map { ResourceFeedEntry(source: source, item: $0) })
            }
        }

        guard !Task.isCancelled else { return }
        feed = collected.sorted {
            ($0.item.publishedAt ?? .distantPast) > ($1.item.publishedAt ?? .distantPast)
        }
        feedFailed = feed.isEmpty
        _ = feedToken
    }
}

// MARK: - 综合流卡片

private struct ResourceFeedRow: View {
    let entry: ResourceFeedEntry

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            CatalogArtwork(source: entry.source,
                           urlString: entry.item.coverURL,
                           aspect: entry.aspect)
                .frame(width: entry.isGallery ? 56 : 124,
                       height: entry.isGallery ? 72 : 70)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .overlay(alignment: .bottomTrailing) {
                    if !entry.isGallery, let badge = entry.item.episodeBadge {
                        Text(badge)
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(.black.opacity(0.55)))
                            .padding(4)
                    }
                }

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 5) {
                    Text(entry.source.name)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(theme.text3)
                    if let remark = entry.item.episodeBadge, !entry.isGallery {
                        Text("·").foregroundStyle(theme.text4)
                        Text(remark)
                            .font(.system(size: 10))
                            .foregroundStyle(theme.text4)
                            .lineLimit(1)
                    }
                }

                if let date = entry.item.publishedAt {
                    Text(Self.relative(date))
                        .font(.system(size: 10))
                        .foregroundStyle(theme.text4)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.line)
                .frame(height: 0.5)
        }
    }

    private static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter
    }()

    private static func relative(_ date: Date) -> String {
        formatter.localizedString(for: date, relativeTo: Date())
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
                                            onOpenPerson: { sheetPath.append(.person($0)) })
                case .person(let name):
                    MobilePersonPage(name: name, path: $sheetPath)
                case .aggregate(let title):
                    MobileTitleAggregatePage(title: title, path: $sheetPath)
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
                                            onOpenPerson: { path.append(.person($0)) })
                case .person(let name):
                    MobilePersonPage(name: name, path: $path)
                case .aggregate(let title):
                    MobileTitleAggregatePage(title: title, path: $path)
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
