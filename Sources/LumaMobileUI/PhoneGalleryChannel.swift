#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

/// 图集频道：图集站 + 综合站（综合站里也有套图，只留图集条目）。
/// 默认把「爱妹子」排在第一位；分类、筛选、翻页都在这一页里完成。
struct PhoneGalleryChannelView: View {
    let sites: [CatalogSource]
    @Binding var selectedSourceID: String
    let bucket: ResourceBucket?
    let region: String?
    @Binding var path: [MobileSourceRoute]
    var onOpenGallery: (ResourceFeedEntry) -> Void

    @Environment(\.phoneTheme) private var theme

    @State private var categories: [CatalogCategory] = []
    @State private var categoryID = ""
    @State private var items: [CatalogItem] = []
    @State private var page = 1
    @State private var hasMore = false
    @State private var loading = false
    @State private var paging = false
    @State private var errorText: String?

    private var site: CatalogSource? {
        if let id = UUID(uuidString: selectedSourceID),
           let hit = sites.first(where: { $0.id == id }) {
            return hit
        }
        return sites.first
    }

    private var shownCategories: [CatalogCategory] {
        var list = categories.filter { ResourceBucket.of($0) != .nav }
        if let bucket { list = list.filter { ResourceBucket.of($0) == bucket } }
        if let region { list = list.filter { $0.title.contains(region) } }
        return list
    }

    private var selectedCategory: CatalogCategory? {
        guard !categoryID.isEmpty else { return nil }
        return MobileCatalogClient.flatten(categories).first { $0.id == categoryID }
    }

    private var gridKey: String {
        "\(site?.id.uuidString ?? "none")|\(categoryID)"
    }

    var body: some View {
        Group {
            if let site {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        header(site)
                        if sites.count > 1 {
                            siteRail(site)
                        }
                        if !shownCategories.isEmpty {
                            categoryRail
                        }
                        gridContent(site)
                    }
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                }
                .refreshable { await reload() }
                .mobileAutoPaging(isEnabled: hasMore && !paging) { loadMore() }
            } else {
                PhoneEmptyState(icon: "photo.on.rectangle.angled",
                                title: "还没有可看图集的站点",
                                message: "去「全部站点」启用一个图集站或综合站。",
                                actionTitle: "管理站点") {
                    path.append(.resourceSites)
                }
                .padding(.top, 30)
            }
        }
        .task(id: site?.id) { await loadCategories() }
        .task(id: gridKey) { await reload() }
        // 截图与验收用：SIMCTL_CHILD_LUMA_DEV_GALLERY_FIRST=1 直接打开第一套图。
        .task(id: items.count) {
            #if DEBUG
            guard ProcessInfo.processInfo.environment["LUMA_DEV_GALLERY_FIRST"] == "1",
                  let site, let first = items.first else { return }
            onOpenGallery(ResourceFeedEntry(source: site, item: first))
            #endif
        }
    }

    // MARK: - 顶部

    private func header(_ site: CatalogSource) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("图集")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(theme.text)
            Text(loading && items.isEmpty ? "正在取图…" : "\(items.count) 套 · \(site.name)")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text4)
            if site.kind.isComprehensiveSite {
                Text("综合站 · 只留图集")
                    .font(.system(size: 9))
                    .foregroundStyle(MobileTokens.Color.goldDeep)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(Capsule().fill(MobileTokens.Color.goldDeep.opacity(0.12)))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private func siteRail(_ site: CatalogSource) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(sites) { candidate in
                    PhoneChip(text: candidate.name,
                              selected: candidate.id == site.id,
                              dot: MobileSourcePalette.color(for: candidate)) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        selectedSourceID = candidate.id.uuidString
                        categoryID = ""
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    private var categoryRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ResourceFilterChip(text: "全部", selected: categoryID.isEmpty) {
                    categoryID = ""
                }
                ForEach(shownCategories) { category in
                    ResourceFilterChip(text: category.title, selected: categoryID == category.id) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        categoryID = categoryID == category.id ? "" : category.id
                    }
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    // MARK: - 网格

    @ViewBuilder
    private func gridContent(_ site: CatalogSource) -> some View {
        if loading && items.isEmpty {
            PhonePosterSkeletonGrid(rows: 3, columns: 2)
                .padding(.horizontal, PhoneSpacing.page)
        } else if items.isEmpty, let errorText {
            PhoneEmptyState(icon: "wifi.exclamationmark",
                            title: "这一页没取到",
                            message: errorText,
                            actionTitle: "再试一次") {
                Task { await reload() }
            }
            .padding(.top, 12)
        } else if items.isEmpty {
            PhoneEmptyState(icon: "photo.on.rectangle.angled",
                            title: "这个分类还没有套图",
                            message: "换一个分类，或切到别的站点看看。")
                .padding(.top, 12)
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                GridItem(.flexible(), spacing: 12)],
                      spacing: 14) {
                ForEach(items) { item in
                    Button {
                        onOpenGallery(ResourceFeedEntry(source: site, item: item))
                    } label: {
                        MobilePosterCard(source: site, item: item)
                    }
                    .buttonStyle(PhonePressStyle())
                }
            }
            .padding(.horizontal, PhoneSpacing.page)

            MobilePagingFooter(isLoading: paging,
                               hasMore: hasMore,
                               doneText: "已加载全部 \(items.count) 套",
                               autoTrigger: false) {
                loadMore()
            }
        }
    }

    // MARK: - 数据

    private func loadCategories() async {
        guard let site else { return }
        categoryID = ""
        if let cached = await MobileCatalogClient.cachedCategories(site), !cached.isEmpty {
            categories = cached
        }
        if let live = try? await MobileCatalogClient.categories(site), !live.isEmpty {
            categories = live
        }
    }

    private func reload() async {
        guard let site else { return }
        loading = true
        errorText = nil
        defer { loading = false }

        let page = 1
        do {
            let result = try await fetch(site, page: page)
            items = result.items
            self.page = result.page
            hasMore = result.hasMore
        } catch {
            items = []
            hasMore = false
            errorText = error.localizedDescription
        }
    }

    private func loadMore() {
        guard let site, hasMore, !paging, !loading else { return }
        paging = true
        Task {
            defer { paging = false }
            let next = page + 1
            guard let result = try? await fetch(site, page: next) else { return }
            let known = Set(items.map(\.id))
            let fresh = result.items.filter { !known.contains($0.id) }
            items.append(contentsOf: fresh)
            page = result.page
            hasMore = result.hasMore && !fresh.isEmpty
        }
    }

    /// 无论图集站还是综合站，都只留「条目自己是图集」的内容。
    /// 综合站首页是视频与套图混排：这一页筛空了就顺手往后翻，最多多翻 3 页，
    /// 避免第一屏明明有套图却显示「这个分类还没有套图」。
    private func fetch(_ site: CatalogSource, page: Int) async throws -> CatalogPage {
        var current = page
        var result = try await rawPage(site, page: current)
        for _ in 0..<3 {
            result.items = result.items.filter { $0.isGallery(in: site) }
            if !result.items.isEmpty || !result.hasMore { return result }
            current += 1
            result = try await rawPage(site, page: current)
        }
        result.items = result.items.filter { $0.isGallery(in: site) }
        return result
    }

    private func rawPage(_ site: CatalogSource, page: Int) async throws -> CatalogPage {
        if let category = selectedCategory {
            return try await MobileCatalogClient.category(site,
                                                          category: category,
                                                          sort: .latest,
                                                          page: page)
        }
        return try await MobileCatalogClient.home(site, page: page)
    }
}
#endif