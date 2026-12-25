#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

/// 黄果短剧频道。
///
/// 三层筛选全部来自站点真实结构：主导航分类 → 频道页 tab → 首页热门标签；
/// 首屏不是普通海报墙，而是一条「直播流」：正在热播的大卡 + 连续热播条，
/// 让短剧列表看起来像一间一直开着的直播间。
struct PhoneHuangguoChannelView: View {
    let sources: [CatalogSource]
    @Binding var selectedSourceID: String
    @Binding var path: [MobileSourceRoute]

    @Environment(\.phoneTheme) private var theme

    @State private var categories: [CatalogCategory] = []
    @State private var hotTags: [CatalogCategory] = []
    @State private var resumeItems: [CatalogProgress] = []
    @State private var rankItems: [CatalogItem] = []
    @State private var originalItems: [CatalogItem] = []

    @State private var navID = ""
    @State private var subID: String?
    @State private var tagID: String?
    @State private var showAllTags = false

    @State private var loading = true
    @State private var failed = false

    /// 内容网格自己翻页：整页只有一个滚动容器，避免嵌套 ScrollView。
    @State private var gridItems: [CatalogItem] = []
    @State private var gridPage = 1
    @State private var gridHasMore = false
    @State private var gridLoading = false
    @State private var gridError: String?

    private static let fallbackCategories: [CatalogCategory] = [
        CatalogCategory(id: "original", title: "黄果原创"),
        CatalogCategory(id: "ai-duanju", title: "短剧"),
        CatalogCategory(id: "ai-manju", title: "漫剧"),
        CatalogCategory(id: "ranks/hot", title: "排行榜", isRank: true)
    ]

    private var source: CatalogSource? {
        if let id = UUID(uuidString: selectedSourceID),
           let hit = sources.first(where: { $0.id == id }) {
            return hit
        }
        return sources.first
    }

    private var selectedNav: CatalogCategory? {
        categories.first { $0.id == navID } ?? categories.first
    }

    private var subCategories: [CatalogCategory] { selectedNav?.children ?? [] }

    private var activeCategory: CatalogCategory? {
        if let tagID, let tag = hotTags.first(where: { $0.id == tagID }) { return tag }
        if let subID, let sub = subCategories.first(where: { $0.id == subID }) { return sub }
        return selectedNav
    }

    private var filterKey: String {
        "\(source?.id.uuidString ?? "none")|\(activeCategory?.id ?? "none")"
    }

    private var activeTitle: String {
        if let tagID, let tag = hotTags.first(where: { $0.id == tagID }) { return "#\(tag.title)" }
        if let subID, let sub = subCategories.first(where: { $0.id == subID }) { return sub.title }
        return selectedNav?.title ?? "全部"
    }

    private var hasFilterSelection: Bool {
        tagID != nil || subID != nil || (selectedNav != nil && navID != categories.first?.id)
    }

    private var rankNavID: String? {
        categories.first { $0.isRank == true || $0.id.hasPrefix("ranks/") }?.id
    }

    var body: some View {
        Group {
            if let source {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        header(source)
                        if !resumeItems.isEmpty {
                            resumeRail(source)
                        }
                        filterPanel
                        if !rankItems.isEmpty {
                            posterRail("热播榜", detail: "站内排名", items: rankItems,
                                       targetID: rankNavID, source: source, numbered: true)
                        }
                        if !originalItems.isEmpty {
                            posterRail("原创精选", detail: "黄果原创", items: originalItems,
                                       targetID: "original", source: source)
                        }
                        gridSection(source)
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                }
                .mobileAutoPaging(isEnabled: gridHasMore && !gridLoading) {
                    loadMoreGrid()
                }
                .refreshable { await load(force: true) }
            } else {
                PhoneEmptyState(icon: "play.tv",
                                title: "还没有接入黄果",
                                message: "去「全部站点」启用一个黄果源，再回到这里。",
                                actionTitle: "管理站点") {
                    path.append(.resourceSites)
                }
                .padding(.top, 30)
            }
        }
        .task(id: source?.id) { await load() }
        .task(id: filterKey) { await loadGrid(reset: true) }
    }

    // MARK: - 顶部

    private func header(_ source: CatalogSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("黄果短剧")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(theme.text)
                Text(loading ? "正在接入…" : "短剧库 · \(hotTags.count) 个标签")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
                Text("\(categories.count) 个分类")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
            }
            .padding(.horizontal, PhoneSpacing.page)

            if sources.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(sources) { item in
                            PhoneChip(text: item.name,
                                      selected: item.id == source.id,
                                      dot: MobileSourcePalette.color(for: item)) {
                                selectedSourceID = item.id.uuidString
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                }
            }
        }
    }

    /// 继续追：本机续看记录里属于黄果的条目，带第几集与进度条。
    private func resumeRail(_ source: CatalogSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("继续追")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(theme.text)
                Text("上次看到这里")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PhoneSpacing.page)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(resumeItems, id: \.key) { progress in
                        Button {
                            let item = CatalogItem(id: progress.itemID,
                                                   title: progress.title,
                                                   coverURL: progress.coverURL,
                                                   remark: "",
                                                   categoryID: nil)
                            open(item, source: source)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                ZStack(alignment: .bottom) {
                                    CatalogArtwork(source: source,
                                                   urlString: progress.coverURL,
                                                   aspect: 3.0 / 4.0)
                                        .frame(width: 104, height: 138)
                                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    LinearGradient(colors: [.clear, .black.opacity(0.30), .black.opacity(0.78)],
                                                   startPoint: .top, endPoint: .bottom)
                                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    if progress.duration > 0 {
                                        GeometryReader { geo in
                                            Capsule()
                                                .fill(MobileTokens.Color.gold)
                                                .frame(width: max(4, geo.size.width * progress.fraction),
                                                       height: 3)
                                                .frame(maxHeight: .infinity, alignment: .bottom)
                                        }
                                    }
                                    Text(progress.episode > 0 ? "第 \(progress.episode) 集" : "继续看")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .frame(height: 16)
                                        .background(.black.opacity(0.55), in: Capsule())
                                        .padding(6)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(width: 104, height: 138)
                                Text(progress.title)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(theme.text)
                                    .lineLimit(2)
                                    .frame(width: 104, alignment: .leading)
                            }
                        }
                        .buttonStyle(PhonePressStyle())
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
        }
    }

    // MARK: - 完整筛选

    private var filterPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("筛选")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(theme.text)
                Text(selectedSummary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if hasFilterSelection {
                    Button {
                        tagID = nil
                        subID = nil
                        navID = categories.first?.id ?? ""
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Text("重置")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(MobileTokens.Color.goldDeep)
                    }
                    .buttonStyle(.plain)
                }
            }

            chipSection("分类", options: categories.map { ($0.id, $0.title) }, selected: selectedNav?.id) { id in
                guard let hit = categories.first(where: { $0.id == id }) else { return }
                navID = hit.id
                subID = nil
                tagID = nil
            }

            if subCategories.count > 1 {
                let subOptions: [(String, String)] = [("", "全部")]
                    + subCategories.map { ($0.id, $0.title) }
                chipSection("频道", options: subOptions, selected: subID ?? "") { id in
                    subID = id.isEmpty ? nil : id
                    tagID = nil
                }
            }

            if !hotTags.isEmpty {
                tagSection
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(theme.surface))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(theme.line, lineWidth: 0.5)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private var selectedSummary: String {
        var parts: [String] = []
        if let nav = selectedNav { parts.append(nav.title) }
        if let subID, let sub = subCategories.first(where: { $0.id == subID }) { parts.append(sub.title) }
        if let tagID, let tag = hotTags.first(where: { $0.id == tagID }) { parts.append("#\(tag.title)") }
        return parts.isEmpty ? "全部分类" : parts.joined(separator: " · ")
    }

    private func chipSection(_ title: String,
                             options: [(id: String, title: String)],
                             selected: String?,
                             onPick: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.text2)
                Text("\(options.count)")
                    .font(.system(size: 9))
                    .foregroundStyle(theme.text4)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(options, id: \.id) { option in
                        ResourceFilterChip(text: option.title, selected: selected == option.id) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onPick(option.id)
                        }
                    }
                }
            }
        }
    }

    private var tagSection: some View {
        let visible = showAllTags ? hotTags : Array(hotTags.prefix(16))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("热门标签")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.text2)
                Text("\(hotTags.count)")
                    .font(.system(size: 9))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
                if hotTags.count > 16 {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { showAllTags.toggle() }
                    } label: {
                        Text(showAllTags ? "收起" : "展开全部")
                            .font(.system(size: 10))
                            .foregroundStyle(MobileTokens.Color.goldDeep)
                    }
                    .buttonStyle(.plain)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 6)],
                      alignment: .leading, spacing: 6) {
                ForEach(visible) { tag in
                    ResourceFilterChip(text: tag.title, selected: tagID == tag.id) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        tagID = tagID == tag.id ? nil : tag.id
                    }
                }
            }
        }
    }

    // MARK: - 导轨

    private func posterRail(_ title: String,
                            detail: String,
                            items: [CatalogItem],
                            targetID: String?,
                            source: CatalogSource,
                            numbered: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(theme.text)
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
                if let targetID {
                    Button {
                        guard let hit = categories.first(where: { $0.id == targetID }) else { return }
                        navID = hit.id
                        subID = nil
                        tagID = nil
                    } label: {
                        HStack(spacing: 2) {
                            Text("全部")
                            Image(systemName: "chevron.right").font(.system(size: 8.5, weight: .semibold))
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        Button { open(item, source: source) } label: {
                            MobilePosterCard(source: source, item: item, width: 112)
                                .overlay(alignment: .topLeading) {
                                    if numbered, index < 9 {
                                        Text("\(index + 1)")
                                            .font(.system(size: 10, weight: .black))
                                            .foregroundStyle(.white)
                                            .frame(width: 20, height: 20)
                                            .background(
                                                Circle().fill(index < 3
                                                              ? MobileTokens.Color.goldDeep
                                                              : Color.black.opacity(0.45))
                                            )
                                            .overlay(Circle().stroke(.white.opacity(0.2), lineWidth: 0.5))
                                            .padding(6)
                                    }
                                }
                        }
                        .buttonStyle(PhonePressStyle())
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
        }
    }

    // MARK: - 内容网格

    private func gridSection(_ source: CatalogSource) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("全部短剧")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(theme.text)
                Text(activeTitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
                if gridLoading && !gridItems.isEmpty {
                    ProgressView().controlSize(.mini).tint(theme.text3)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)

            if gridItems.isEmpty && (gridLoading || loading) {
                PhonePosterSkeletonGrid(rows: 3, columns: 2)
                    .padding(.horizontal, PhoneSpacing.page)
            } else if gridItems.isEmpty, let gridError {
                PhoneEmptyState(icon: "wifi.exclamationmark",
                                title: "这条分类没回应",
                                message: gridError,
                                actionTitle: "再试一次") {
                    Task { await loadGrid(reset: true) }
                }
                .padding(.top, 12)
            } else if gridItems.isEmpty {
                PhoneEmptyState(icon: "rectangle.stack",
                                title: "这个筛选还没有内容",
                                message: "换一个分类或标签看看。")
                    .padding(.top, 12)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                    GridItem(.flexible(), spacing: 12)],
                          spacing: 14) {
                    ForEach(gridItems) { item in
                        Button { open(item, source: source) } label: {
                            MobilePosterCard(source: source, item: item)
                        }
                        .buttonStyle(PhonePressStyle())
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)

                MobilePagingFooter(isLoading: gridLoading,
                                   hasMore: gridHasMore,
                                   doneText: gridItems.isEmpty ? "" : "已加载全部 \(gridItems.count) 部",
                                   autoTrigger: false) {
                    loadMoreGrid()
                }
            }
        }
    }

    // MARK: - 数据

    private func open(_ item: CatalogItem, source: CatalogSource) {
        path.append(.detail(source, item))
    }

    private func load(force: Bool = false) async {
        guard let source else { return }
        // 续看是本机记录，每次进来都重新读一次，看完一集回来就能对上。
        resumeItems = Array(MobileProgressStore.shared.recent(limit: 40)
            .filter { $0.sourceID == source.id }
            .prefix(8))
        if !force, !categories.isEmpty { return }
        if force || categories.isEmpty { loading = true }
        failed = false
        defer { loading = false }

        if let cached = await MobileCatalogClient.cachedCategories(source), !cached.isEmpty, categories.isEmpty {
            apply(categories: cached)
        }
        if let live = try? await MobileCatalogClient.categories(source), !live.isEmpty {
            apply(categories: live)
        } else if categories.isEmpty {
            apply(categories: Self.fallbackCategories)
            failed = true
        }

        async let tags = try? MobileCatalogClient.tags(source)
        if let tagList = await tags, !tagList.isEmpty {
            hotTags = tagList
        }

        await loadRails(source)
    }

    private func apply(categories fresh: [CatalogCategory]) {
        categories = fresh
        if navID.isEmpty || !fresh.contains(where: { $0.id == navID }) {
            navID = fresh.first?.id ?? ""
            subID = nil
            tagID = nil
        }
    }

    private func loadRails(_ source: CatalogSource) async {
        var targets: [CatalogCategory] = []
        if let original = categories.first(where: { $0.id == "original" }) {
            targets.append(original)
        }
        if let rank = categories.first(where: { $0.isRank == true || $0.id.hasPrefix("ranks/") }) {
            targets.append(rank)
        }
        guard !targets.isEmpty else { return }

        await withTaskGroup(of: (String, [CatalogItem]).self) { group in
            for category in targets {
                group.addTask {
                    let page = try? await MobileCatalogClient.category(source,
                                                                      category: category,
                                                                      sort: .hot,
                                                                      page: 1)
                    return (category.id, Array((page?.items ?? []).prefix(12)))
                }
            }
            for await (id, items) in group {
                if id == "original" {
                    originalItems = items
                } else {
                    rankItems = items
                }
            }
        }
    }

    private func loadGrid(reset: Bool) async {
        guard let source, let category = activeCategory else { return }
        if reset {
            gridPage = 1
            gridHasMore = false
            gridError = nil
            gridLoading = true
            gridItems = []
        } else {
            guard gridHasMore, !gridLoading else { return }
            gridLoading = true
        }
        defer { gridLoading = false }

        let page = reset ? 1 : gridPage + 1
        do {
            let result = try await MobileCatalogClient.category(source,
                                                                category: category,
                                                                sort: .latest,
                                                                page: page)
            guard activeCategory?.id == category.id else { return }
            if reset {
                gridItems = result.items
            } else {
                let known = Set(gridItems.map(\.id))
                gridItems.append(contentsOf: result.items.filter { !known.contains($0.id) })
            }
            gridPage = result.page
            gridHasMore = result.hasMore
        } catch {
            guard activeCategory?.id == category.id else { return }
            if reset { gridItems = [] }
            gridError = error.localizedDescription
        }
    }

    private func loadMoreGrid() {
        Task { await loadGrid(reset: false) }
    }
}

/// 直播红点：外圈缓慢扩散，提示「这一条一直在播」。
struct HgLiveDot: View {
    @State private var pulsing = false

    var body: some View {
        Circle()
            .fill(Color(red: 0.92, green: 0.24, blue: 0.25))
            .frame(width: 6, height: 6)
            .overlay {
                Circle()
                    .stroke(Color(red: 0.92, green: 0.24, blue: 0.25).opacity(0.55), lineWidth: 1)
                    .scaleEffect(pulsing ? 2.4 : 1)
                    .opacity(pulsing ? 0 : 1)
            }
            .onAppear {
                withAnimation(.easeOut(duration: 1.6).repeatForever(autoreverses: false)) {
                    pulsing = true
                }
            }
    }
}

/// 资源频道筛选用的胶囊：比通用胶囊略小，方便一行放下更多选项。
struct ResourceFilterChip: View {
    let text: String
    var selected = false
    var action: () -> Void

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? theme.bg : theme.text2)
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(Capsule().fill(selected ? theme.text : theme.surface2))
                .overlay {
                    if !selected { Capsule().stroke(theme.line, lineWidth: 0.5) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
#endif