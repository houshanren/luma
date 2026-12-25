#if os(iOS)
import SwiftUI
import UIKit
import LumaDomain
import LumaMobileKit

/// 资源页：顶部两级选择器。
/// 第一级是站点分组（全部 / 综合 / 图集 / 影视），第二级是「上下文轨」——
/// 没进站点时放站点胶囊，进了站点就换成该站点的分类；站点与分类不会同时占两行。
/// 候选唯一的层会自动折叠，最少只留一行身份行（站名 + 搜索）。
struct PhoneResourceView: View {
    var onAskAI: () -> Void

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @State private var store = MobileSourceStore.shared

    /// 上次看的站点 / 分组：下次进来直接还是它。
    @AppStorage(SettingsKeys.mobileResourceSource) private var selectedIDRaw = ""
    @AppStorage(SettingsKeys.mobileResourceGroup) private var groupRaw = ""
    @State private var path: [MobileSourceRoute] = []
    /// 是否已经进入某个站点：决定第二轨是站点胶囊还是分类。
    @State private var inSite = false
    @State private var didResolveEntry = false

    /// 当前站点的分类树与选择（与整页浏览共用同一份 AppStorage 键）。
    @State private var categories: [CatalogCategory] = []
    @State private var drillParent: CatalogCategory?
    @State private var categoryID = ""

    @State private var showSearch = false

    /// 分组视图的聚合导轨：每个站点一轨。
    @State private var rails: [CinemaRail] = []
    /// 首帧先按「读取中」铺骨架，避免分组视图闪一下空态。
    @State private var railsLoading = true
    @State private var railToken = UUID()
    @State private var pagingSources: Set<UUID> = []
    /// 首屏「最新更新」的范围：全部 / 只图集 / 只影视。
    @State private var streamFilter: StreamFilter = .all

    private enum StreamFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case gallery = "图集"
        case video = "影视"

        var id: String { rawValue }
    }

    // MARK: - 派生状态

    private var allSources: [CatalogSource] { store.sources(for: .catalogResource) }
    private var enabledSources: [CatalogSource] { allSources.filter(\.isEnabled) }

    /// 当前有站点的分组：只有一个分组时，分组轨整条折叠。
    private var availableKinds: [CatalogSiteCategory] {
        let present = Set(enabledSources.map { $0.kind.siteCategory })
        return CatalogSiteCategory.displayOrder.filter { present.contains($0) }
    }

    private var showsGroupRail: Bool { availableKinds.count > 1 }

    private var storedSite: CatalogSource? {
        guard let id = UUID(uuidString: selectedIDRaw) else { return nil }
        return enabledSources.first { $0.id == id }
    }

    /// 「全部」用 `all` 显式表示；空值表示跟随上次站点的分组。
    private var selectedGroup: CatalogSiteCategory? {
        guard showsGroupRail else { return nil }
        if groupRaw == "all" { return nil }
        if let kind = CatalogSiteCategory(rawValue: groupRaw), availableKinds.contains(kind) {
            return kind
        }
        return storedSite?.kind.siteCategory
    }

    private var groupSites: [CatalogSource] {
        guard let selectedGroup else { return enabledSources }
        return enabledSources.filter { $0.kind.siteCategory == selectedGroup }
    }

    private var showsSiteRail: Bool { groupSites.count > 1 }

    /// 只有一条站点轨时，站点本身就是第一层，第二轨直接给分类，
    /// 否则首屏会把站点同时铺在第一轨和胶囊轨上。
    private var siteMode: Bool {
        inSite || !showsGroupRail || !showsSiteRail
    }

    private var selected: CatalogSource? {
        if let hit = storedSite, groupSites.contains(where: { $0.id == hit.id }) { return hit }
        return groupSites.first
    }

    // MARK: - 分类链

    /// 唯一的一级分类自动进入；用户手动点进去的父级也走这里。
    private var activeParent: CatalogCategory? {
        if let drillParent, !(drillParent.children ?? []).isEmpty { return drillParent }
        if categories.count == 1,
           let only = categories.first,
           !(only.children ?? []).isEmpty {
            return only
        }
        return nil
    }

    private var railCategories: [CatalogCategory] {
        activeParent?.children ?? categories
    }

    /// 候选不超过一个时，分类轨整条折叠。
    private var showsCategoryRail: Bool {
        guard !categories.isEmpty else { return false }
        if activeParent != nil { return (activeParent?.children?.count ?? 0) > 1 }
        return categories.count > 1
    }

    private var selectedCategory: CatalogCategory? {
        guard !categoryID.isEmpty else { return nil }
        return MobileCatalogClient.flatten(categories).first { $0.id == categoryID }
    }

    private var searchSources: [CatalogSource] { enabledSources }

    /// 搜索范围：全部站点 / 本组 / 本站，按当前所在层级给。
    private var searchScopes: [MobileSearchScope] {
        var list: [MobileSearchScope] = []
        func add(_ title: String, _ sources: [CatalogSource]) {
            guard !sources.isEmpty else { return }
            let scope = MobileSearchScope(title: title, sources: sources)
            guard !list.contains(where: { $0.key == scope.key }) else { return }
            list.append(scope)
        }
        add("全部站点", enabledSources)
        if let group = selectedGroup {
            add("本组 · \(groupTitle(group))", groupSites)
        }
        if siteMode, let selected {
            add("本站 · \(selected.name)", [selected])
        }
        return list
    }

    private var railsKey: String {
        let ids = groupSites.map { "\($0.id.uuidString)\($0.isEnabled ? "1" : "0")" }.joined(separator: ",")
        return "\(selectedGroup?.rawValue ?? "all")|\(ids)|\(inSite)"
    }

    // MARK: - 页面

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if enabledSources.isEmpty {
                    emptyState
                } else {
                    firstRail
                    secondRail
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
        .fullScreenCover(isPresented: $showSearch) {
            MobileGlobalSearchView(sources: searchSources, scopes: searchScopes, scope: .resource)
                .environment(\.phoneTheme, theme)
        }
        .onAppear { resolveEntryIfNeeded() }
        .onChange(of: groupRaw) { old, new in
            guard didResolveEntry, old != new else { return }
            // 从站点库选站也会写分组：这时的变化不该把人踢回站点列表。
            if let site = storedSite, site.kind.siteCategory.rawValue == new { return }
            withAnimation(.easeOut(duration: 0.18)) { inSite = false }
        }
        .onChange(of: selectedIDRaw) { _, new in
            guard didResolveEntry,
                  let id = UUID(uuidString: new),
                  enabledSources.contains(where: { $0.id == id }) else { return }
            withAnimation(.easeOut(duration: 0.18)) { inSite = true }
        }
        .task(id: selected?.id) { await loadCategories() }
        .task(id: railsKey) { await loadRails() }
        #if DEBUG
        .task { await seedDevTrailIfNeeded() }
        #endif
    }

    #if DEBUG
    /// 截图用：`SIMCTL_CHILD_LUMA_DEV_TRAIL_RESOURCE=1` 造一条资源足迹。
    /// 主机源是后同步进来的，这里等一小会儿再取第一条目。
    private func seedDevTrailIfNeeded() async {
        guard ProcessInfo.processInfo.environment["LUMA_DEV_TRAIL_RESOURCE"] == "1" else { return }
        // 优先挑影视型站点，图集站的首条往往是成人内容，截图与验收都不合适。
        let safeKinds: Set<CatalogProviderKind> = [.maccms, .fofo, .ikanpp, .iyf, .huangguo]
        var source: CatalogSource?
        for _ in 0..<10 {
            let enabled = store.sources(for: .catalogResource).filter(\.isEnabled)
            if let hit = enabled.first(where: { safeKinds.contains($0.kind) }) {
                source = hit
                break
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        guard let source,
              let page = try? await MobileCatalogClient.home(source, page: 1),
              let item = page.items.first else { return }
        MobileProgressStore.shared.save(sourceID: source.id,
                                        itemID: item.id,
                                        episode: 0,
                                        seconds: 1_260,
                                        duration: 5_400,
                                        title: item.title,
                                        coverURL: item.coverURL)
    }
    #endif

    // MARK: - 第一轨：分组 / 站点大轨 / 身份行

    @ViewBuilder
    private var firstRail: some View {
        if showsGroupRail {
            groupRail
        } else if showsSiteRail {
            siteBigRail
        } else {
            identityRow
        }
    }

    private var groupRail: some View {
        // 选中项按解析后的分组算：`groupRaw` 为空时跟随上次站点，不能只看原始值。
        let activeID = selectedGroup?.rawValue ?? "all"
        return MediaBigTabRail(tabs: [.init(id: "all", title: "全部")]
                                + availableKinds.map { .init(id: $0.rawValue, title: groupTitle($0)) },
                               selectedID: activeID,
                               onSelect: { raw in
                                   guard let kind = CatalogSiteCategory(rawValue: raw) else {
                                       selectGroup(nil)
                                       return
                                   }
                                   selectGroup(kind)
                               },
                               onSearch: { showSearch = true })
            .padding(.top, 4)
            .padding(.bottom, 4)
    }

    /// 只有一个分组时，站点轨升为大轨并接管搜索位。
    private var siteBigRail: some View {
        // `selectedIDRaw` 为空时会回落到第一个站点，高亮要跟解析后的站点一致。
        let activeID = selected?.id.uuidString ?? selectedIDRaw
        return MediaBigTabRail(tabs: groupSites.map { .init(id: $0.id.uuidString, title: $0.name) },
                        selectedID: activeID,
                        onSelect: { raw in
                            guard let source = groupSites.first(where: { $0.id.uuidString == raw })
                            else { return }
                            enter(source)
                        },
                        onSearch: { showSearch = true },
                        footerTitle: "全部站点 ›",
                        onFooter: { path.append(.resourceSites) })
            .padding(.top, 4)
            .padding(.bottom, 4)
    }

    /// 分组与站点都唯一：只留身份行，站名就是进站点库的出口。
    private var identityRow: some View {
        HStack(spacing: 8) {
            Button { path.append(.resourceSites) } label: {
                HStack(spacing: 6) {
                    Text(selected?.name ?? "资源站")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    if let parent = activeParent {
                        Text(parent.title)
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text3)
                    } else if let kind = selected?.kind.siteCategory {
                        Text(groupTitle(kind))
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.text4)
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 6)
            searchButton
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    // MARK: - 第二轨：站点胶囊 / 站点分类

    @ViewBuilder
    private var secondRail: some View {
        if siteMode {
            categoryRail
        } else {
            siteChipsRail
        }
    }

    /// 近 7 天各站更新条数：站点胶囊上的「N 新」，就是资源页的活跃度信号。
    /// 数字全部来自已经拉回来的首页导轨，不额外请求。
    private var siteActivity: [UUID: Int] {
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        var map: [UUID: Int] = [:]
        for rail in rails {
            let count = rail.items.prefix(20)
                .filter { ($0.publishedAt ?? .distantPast) > weekAgo }
                .count
            if count > 0 { map[rail.source.id] = count }
        }
        return map
    }

    private var siteChipsRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(groupSites) { source in
                    PhoneChip(text: source.name,
                              selected: selected?.id == source.id,
                              dot: MobileSourcePalette.color(for: source),
                              tag: siteActivity[source.id].map { "\($0) 新" }) {
                        enter(source)
                    }
                    .contextMenu {
                        Button(source.isEnabled ? "停用" : "启用") {
                            store.setEnabled(!source.isEnabled,
                                             sourceID: source.id,
                                             scope: .catalogResource)
                            toast.show(source.isEnabled ? "已停用 \(source.name)" : "已启用 \(source.name)")
                        }
                        Button("删除", role: .destructive) {
                            Task {
                                let message = await store.remove(sourceID: source.id, scope: .catalogResource)
                                if selectedIDRaw == source.id.uuidString { selectedIDRaw = "" }
                                toast.show(message)
                            }
                        }
                    }
                }

                Button { path.append(.resourceSites) } label: {
                    Text("全部站点 ›")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 4)
                        .frame(height: 30)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private var categoryRail: some View {
        if showsCategoryRail, let site = selected {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    railLeadChip(site: site)

                    if activeParent == nil {
                        PhoneChip(text: "全部", selected: categoryID.isEmpty) {
                            choose(nil)
                        }
                    }

                    ForEach(railCategories) { category in
                        let hasChildren = !(category.children ?? []).isEmpty
                        PhoneChip(text: hasChildren ? "\(category.title) ›" : category.title,
                                  selected: categoryID == category.id) {
                            if hasChildren {
                                withAnimation(.easeOut(duration: 0.18)) {
                                    drillParent = category
                                    choose(category.children?.first)
                                }
                            } else {
                                choose(category)
                            }
                        }
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
            .padding(.bottom, 4)
        }
    }

    /// 分类轨最左端的回退 / 身份入口。
    /// 一级被折叠时补一个不可点的父级名，避免「一期 / 二期」失去上下文。
    @ViewBuilder
    private func railLeadChip(site: CatalogSource) -> some View {
        let canGoBack = drillParent != nil && categories.count > 1
        if canGoBack, let parent = drillParent {
            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    drillParent = nil
                    choose(nil)
                }
            } label: {
                Text("‹ \(parent.title)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .frame(height: 30)
            }
            .buttonStyle(.plain)
        } else if showsGroupRail, showsSiteRail {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { inSite = false }
            } label: {
                Text("‹ 站点")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .padding(.trailing, 10)
                    .frame(height: 30)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(theme.line).frame(width: 0.5, height: 16)
                    }
            }
            .buttonStyle(.plain)
        } else if showsGroupRail, !showsSiteRail {
            // 分组轨之下只剩一个站点：用站名补身份，同时作为站点库入口。
            Button { path.append(.resourceSites) } label: {
                HStack(spacing: 4) {
                    Text(site.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.text2)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(theme.text4)
                }
                .padding(.trailing, 10)
                .frame(height: 30)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(theme.line).frame(width: 0.5, height: 16)
                }
            }
            .buttonStyle(.plain)
        }

        if let parent = activeParent, !canGoBack {
            Text(parent.title)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text4)
                .padding(.trailing, 10)
                .frame(height: 30)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(theme.line).frame(width: 0.5, height: 16)
                }
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if siteMode, let site = selected {
            MobileCatalogGrid(source: site,
                              category: selectedCategory,
                              keyword: "",
                              path: $path)
                .id(site.id)
                .simultaneousGesture(railSwipe)
        } else {
            railsContent
                .simultaneousGesture(railSwipe)
        }
    }

    private var railsContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if rails.isEmpty && railsLoading {
                    CinemaRailSkeleton()
                } else if rails.isEmpty {
                    PhoneEmptyState(icon: "antenna.radiowaves.left.and.right.slash",
                                    title: "站点暂时没有回应",
                                    message: "稍后重新整理一次，或去「全部站点」检查连接。",
                                    actionTitle: "重新整理") {
                        Task { await loadRails() }
                    }
                    .padding(.top, 24)
                } else {
                    latestStreamSection
                    ForEach(dedupedRails) { rail in
                        CinemaRailSection(rail: rail,
                                          isLoading: railsLoading,
                                          onOpenSource: { enter(rail.source) },
                                          onOpenItem: { item in
                                              path.append(.detail(rail.source, item))
                                          },
                                          onLoadMore: { loadMore(rail) })
                    }
                }

                if groupSites.count > 6 {
                    Text("仅展示前 6 个站点 · 其余在「全部站点」里切换")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 4)
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .refreshable { await loadRails() }
    }

    // MARK: - 全站最新

    /// 全站最新：把各站首页混成一条按更新时间倒序的流。
    /// 不报时间的站点用「轮转」补在后面，避免一整段都来自同一个站。
    /// 先取够 40 条，再按「全部 / 图集 / 影视」筛出首屏那 10 条 —— 切范围不会一下变空。
    private var latestEntries: [(source: CatalogSource, item: CatalogItem)] {
        buildLatest(limit: 40)
    }

    private var latestStream: [(source: CatalogSource, item: CatalogItem)] {
        Array(latestEntries.lazy.filter { entry in
            switch streamFilter {
            case .all: return true
            case .gallery: return entry.source.kind.isGallerySite
            case .video: return !entry.source.kind.isGallerySite
            }
        }.prefix(10))
    }

    /// 两种站点都有时才给范围切换，只有一种就懒得占一行。
    private var showsStreamFilter: Bool {
        Set(enabledSources.map { $0.kind.isGallerySite }).count > 1
    }

    /// 今天上新的条数：首屏给一个「这个页还活着」的信号。
    private var todayFreshCount: Int {
        let calendar = Calendar.current
        let now = calendar.dateComponents([.year, .month, .day], from: Date())
        return latestEntries.filter { entry in
            guard let date = entry.item.publishedAt else { return false }
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return parts.year == now.year && parts.month == now.month && parts.day == now.day
        }.count
    }

    private func buildLatest(limit: Int) -> [(source: CatalogSource, item: CatalogItem)] {
        struct Entry {
            var source: CatalogSource
            var item: CatalogItem
            var key: String
        }

        var dated: [Entry] = []
        var buckets: [[Entry]] = []
        for rail in rails {
            var rest: [Entry] = []
            for item in rail.items.prefix(20) {
                let entry = Entry(source: rail.source,
                                  item: item,
                                  key: MobileHotKey.normalize(item.title))
                if item.publishedAt != nil {
                    dated.append(entry)
                } else {
                    rest.append(entry)
                }
            }
            if !rest.isEmpty { buckets.append(rest) }
        }
        dated.sort { ($0.item.publishedAt ?? .distantPast) > ($1.item.publishedAt ?? .distantPast) }

        var seen = Set<String>()
        var list: [(source: CatalogSource, item: CatalogItem)] = []
        func take(_ entry: Entry) -> Bool {
            guard seen.insert(entry.key).inserted else { return false }
            list.append((entry.source, entry.item))
            return list.count >= limit
        }

        for entry in dated {
            if take(entry) { return list }
        }
        var index = 0
        while list.count < limit {
            var advanced = false
            for bucket in buckets where index < bucket.count {
                advanced = true
                if take(bucket[index]) { return list }
            }
            if !advanced { break }
            index += 1
        }
        return list
    }

    /// 下面各站导轨去掉「全站最新」里已经出现过的条目，首屏不重样。
    private var dedupedRails: [CinemaRail] {
        let shown = Set(latestStream.map { MobileHotKey.normalize($0.item.title) })
        return rails.map { rail in
            var copy = rail
            copy.items = rail.items.filter { !shown.contains(MobileHotKey.normalize($0.title)) }
            return copy
        }
    }

    private var latestStreamSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("最新更新")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text(todayFreshCount > 0
                     ? "今天 \(todayFreshCount) 条 · \(latestStream.count) 条在列"
                     : "\(latestStream.count) 条 · 全部站点")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
                Button {
                    path.append(.resourceLatest)
                } label: {
                    HStack(spacing: 2) {
                        Text("全部")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, PhoneSpacing.page)

            if showsStreamFilter {
                // 图集与影视混在一条流里时，给一个范围切换。
                HStack(spacing: 6) {
                    ForEach(StreamFilter.allCases) { item in
                        let active = streamFilter == item
                        Button {
                            guard !active else { return }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeOut(duration: 0.18)) { streamFilter = item }
                        } label: {
                            Text(item.rawValue)
                                .font(.system(size: 11, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? theme.text : theme.text3)
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background {
                                    Capsule().fill(active ? theme.surface2 : .clear)
                                }
                                .overlay {
                                    if active { Capsule().stroke(theme.line, lineWidth: 0.5) }
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, PhoneSpacing.page)
            }

            if latestStream.isEmpty {
                Text(streamFilter == .all ? "各站暂时没有新的更新。" : "这个范围里暂时没有更新，换个范围看看。")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text4)
                    .padding(.horizontal, PhoneSpacing.page)
                    .padding(.vertical, 6)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2),
                          spacing: 14) {
                ForEach(Array(latestStream.enumerated()), id: \.offset) { _, entry in
                    Button {
                        path.append(.detail(entry.source, entry.item))
                    } label: {
                        MobilePosterCard(source: entry.source, item: entry.item)
                            .overlay(alignment: .topTrailing) {
                                if let text = freshText(entry.item) {
                                    Text(text)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .frame(height: 18)
                                        .background(.black.opacity(0.55), in: Capsule())
                                        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 0.5))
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

    /// 「刚刚 / 3 小时前 / 2 天前」：只在近期更新时显示。
    private func freshText(_ item: CatalogItem) -> String? {
        guard let date = item.publishedAt else { return nil }
        let hours = Date().timeIntervalSince(date) / 3_600
        if hours < 1 { return "刚刚" }
        if hours < 24 { return "\(Int(hours)) 小时前" }
        let days = Int(hours / 24)
        if days <= 7 { return "\(days) 天前" }
        return nil
    }

    // MARK: - 搜索

    private var searchButton: some View {
        Button { showSearch = true } label: {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.text2)
                .frame(width: 34, height: 34)
                .background(theme.surface2, in: Circle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 手势

    /// 只在正文区域接管明显的横向手势：导轨本身还要横向滚动，从它们身上起手一律放行。
    private var railSwipe: some Gesture {
        DragGesture(minimumDistance: 32)
            .onEnded { value in
                guard value.startLocation.y > 200,
                      abs(value.translation.width) > 90,
                      abs(value.translation.height) < 45 else { return }
                let delta = value.translation.width < 0 ? 1 : -1
                if siteMode, showsSiteRail {
                    stepSite(delta)
                } else if !siteMode, showsGroupRail {
                    stepGroup(delta)
                }
            }
    }

    private func stepSite(_ delta: Int) {
        let list = groupSites
        guard list.count > 1 else { return }
        let current = list.firstIndex { $0.id == selected?.id } ?? 0
        let next = min(max(current + delta, 0), list.count - 1)
        guard next != current else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        selectedIDRaw = list[next].id.uuidString
    }

    private func stepGroup(_ delta: Int) {
        let options: [CatalogSiteCategory?] = [nil] + availableKinds
        guard options.count > 1 else { return }
        let current = options.firstIndex { $0 == selectedGroup } ?? 0
        let next = min(max(current + delta, 0), options.count - 1)
        guard next != current else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        groupRaw = options[next]?.rawValue ?? "all"
    }

    // MARK: - 进入 / 选择

    private func enter(_ source: CatalogSource) {
        guard source.isEnabled else {
            toast.show("这条源已停用，长按可以启用")
            return
        }
        withAnimation(.easeOut(duration: 0.18)) {
            selectedIDRaw = source.id.uuidString
            inSite = true
        }
    }

    /// 点分组：换组回到站点列表；再点当前分组，相当于从站点内退出。
    private func selectGroup(_ kind: CatalogSiteCategory?) {
        withAnimation(.easeOut(duration: 0.18)) {
            if inSite, selectedGroup == kind { inSite = false }
            groupRaw = kind?.rawValue ?? "all"
        }
    }

    private func choose(_ category: CatalogCategory?) {
        categoryID = category?.id ?? ""
        persistCategory()
    }

    private func persistCategory() {
        guard let site = selected else { return }
        let defaults = UserDefaults.standard
        defaults.set(categoryID, forKey: SettingsKeys.mobileCatalogCategory(site.id.uuidString))
        defaults.set(drillParent?.id ?? "", forKey: SettingsKeys.mobileCatalogGroup(site.id.uuidString))
    }

    // MARK: - 入口状态

    /// 恢复上次看的站点；只有一个站点的分组直接进入站点。
    private func resolveEntryIfNeeded() {
        guard !didResolveEntry else { return }
        let list = groupSites
        guard !list.isEmpty else { didResolveEntry = true; return }
        if let hit = storedSite, list.contains(where: { $0.id == hit.id }) {
            inSite = true
        } else {
            selectedIDRaw = list.first?.id.uuidString ?? ""
            inSite = !showsSiteRail
        }
        #if DEBUG
        // 截图用：SIMCTL_CHILD_LUMA_DEV_RESOURCE_GROUP=图集 / RAILS=1 / SITES=1
        let env = ProcessInfo.processInfo.environment
        if let raw = env["LUMA_DEV_RESOURCE_GROUP"], !raw.isEmpty {
            groupRaw = raw == "全部"
                ? "all"
                : (CatalogSiteCategory.allCases.first { groupTitle($0) == raw }?.rawValue ?? raw)
        }
        if env["LUMA_DEV_RESOURCE_RAILS"] == "1" { inSite = false }
        if env["LUMA_DEV_RESOURCE_LATEST"] == "1", path.isEmpty {
            path.append(.resourceLatest)
        }
        if env["LUMA_DEV_RESOURCE_SITES"] == "1", path.isEmpty {
            path.append(.resourceSites)
        }
        #endif
        didResolveEntry = true
    }

    // MARK: - 分类加载

    private func loadCategories() async {
        guard let site = selected else {
            categories = []
            categoryID = ""
            drillParent = nil
            return
        }
        let defaults = UserDefaults.standard
        categoryID = defaults.string(forKey: SettingsKeys.mobileCatalogCategory(site.id.uuidString)) ?? ""
        let storedParent = defaults.string(forKey: SettingsKeys.mobileCatalogGroup(site.id.uuidString)) ?? ""
        drillParent = nil

        categories = site.categories
        if let cached = await MobileCatalogClient.cachedCategories(site), !cached.isEmpty {
            categories = cached
        }
        applyStoredParent(storedParent)
        normalizeCategorySelection()

        if let live = try? await MobileCatalogClient.categories(site), !live.isEmpty {
            categories = live
            applyStoredParent(storedParent)
            normalizeCategorySelection()
        }
    }

    private func applyStoredParent(_ raw: String) {
        guard !raw.isEmpty,
              let parent = categories.first(where: { $0.id == raw }),
              !(parent.children ?? []).isEmpty else { return }
        drillParent = parent
    }

    /// 选择已失效时回落到「全部」；唯一的一级 / 二级自动选中。
    private func normalizeCategorySelection() {
        if !categoryID.isEmpty {
            if let hit = MobileCatalogClient.flatten(categories).first(where: { $0.id == categoryID }) {
                let isTop = categories.contains { $0.id == hit.id }
                if !isTop, drillParent == nil {
                    drillParent = categories.first { parent in
                        (parent.children ?? []).contains { $0.id == hit.id }
                    }
                }
                return
            }
            categoryID = ""
        }

        if let drillParent, let first = drillParent.children?.first {
            choose(first)
            return
        }
        if categories.count == 1,
           let only = categories.first,
           !(only.children ?? []).isEmpty,
           let first = only.children?.first {
            drillParent = only
            choose(first)
            return
        }
        if categories.count == 1,
           let only = categories.first,
           (only.children ?? []).isEmpty,
           !only.isGroupCategory {
            choose(only)
        }
    }

    // MARK: - 聚合导轨

    private func loadRails() async {
        guard !siteMode else {
            railsLoading = false
            return
        }
        let targets = Array(groupSites.prefix(6))
        guard !targets.isEmpty else {
            rails = []
            return
        }
        let token = UUID()
        railToken = token
        railsLoading = rails.isEmpty

        // 先用缓存把导轨铺出来，再逐条等网络替换。
        var cachedRails: [CinemaRail?] = []
        for source in targets {
            let page = await MobileCatalogClient.cachedHome(source, page: 1)
            cachedRails.append(page.map {
                CinemaRail(source: source, items: $0.items, page: $0.page, hasMore: $0.hasMore)
            })
        }
        if railToken == token, cachedRails.contains(where: { $0 != nil }) {
            rails = targets.enumerated().map { index, source in
                cachedRails[index] ?? CinemaRail(source: source, items: [])
            }
        } else if rails.map(\.id) != targets.map(\.id.uuidString) {
            rails = targets.map { CinemaRail(source: $0, items: []) }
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
                        return CinemaRail(source: source, items: [], error: error.localizedDescription)
                    }
                }
            }
            var result: [CinemaRail] = []
            for await rail in group { result.append(rail) }
            return result
        }

        guard railToken == token else { return }
        var byID = Dictionary(uniqueKeysWithValues: loaded.map { ($0.source.id, $0) })
        rails = targets.map { source in
            byID.removeValue(forKey: source.id) ?? CinemaRail(source: source, items: [])
        }
        railsLoading = false
    }

    private func loadMore(_ rail: CinemaRail) {
        let source = rail.source
        guard rail.hasMore, !pagingSources.contains(source.id) else { return }
        pagingSources.insert(source.id)
        let nextPage = rail.page + 1
        Task {
            defer { pagingSources.remove(source.id) }
            guard let page = try? await MobileCatalogClient.home(source, page: nextPage) else { return }
            guard let index = rails.firstIndex(where: { $0.source.id == source.id }) else { return }
            let known = Set(rails[index].items.map(\.id))
            let fresh = page.items.filter { !known.contains($0.id) }
            rails[index].items.append(contentsOf: fresh)
            rails[index].page = page.page
            rails[index].hasMore = page.hasMore && !fresh.isEmpty
        }
    }

    // MARK: - 空态

    private var emptyState: some View {
        let hasDisabled = !allSources.isEmpty
        return VStack(spacing: 10) {
            PhoneEmptyState(icon: "play.rectangle.on.rectangle",
                            title: hasDisabled ? "站点都已停用" : "还没有资源站",
                            message: hasDisabled
                                ? "去「全部站点」里启用一个，或再导入新的配置。"
                                : "在 mac 上「网络资源」页导出配置，把 json 放进「文件 › 我的 iPhone › 拾光」，再到这里导入。",
                            actionTitle: hasDisabled ? "管理站点" : "去接入站点") {
                path.append(.resourceSites)
            }
            Spacer(minLength: 20)
        }
        .padding(.top, 26)
    }

    // MARK: - 文案

    private func groupTitle(_ kind: CatalogSiteCategory) -> String {
        switch kind {
        case .comprehensive: return "综合"
        case .gallery: return "图集"
        case .video: return "影视"
        }
    }
}

// MARK: - 全站最新

/// 资源页「最新更新」的完整版：所有已启用的资源站混成一条按时间倒序的流。
/// 今天 / 昨天 / 本周 / 更早 分桶，图集与影视可筛，同一个标题只出现一次。
struct MobileResourceLatestPage: View {
    @Binding var path: [MobileSourceRoute]

    @Environment(\.phoneTheme) private var theme
    @State private var store = MobileSourceStore.shared
    @State private var entries: [Entry] = []
    @State private var isLoading = true
    @State private var isPaging = false
    @State private var page = 1
    @State private var hasMore = false
    @State private var filter: KindFilter = .all

    struct Entry: Identifiable {
        var source: CatalogSource
        var item: CatalogItem
        var id: String { source.id.uuidString + "|" + item.id }
    }

    private enum KindFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case gallery = "图集"
        case video = "影视"

        var id: String { rawValue }
    }

    private var sources: [CatalogSource] {
        store.sources(for: .catalogResource).filter(\.isEnabled)
    }

    private var filtered: [Entry] {
        switch filter {
        case .all: return entries
        case .gallery: return entries.filter { $0.source.kind.isGallerySite }
        case .video: return entries.filter { !$0.source.kind.isGallerySite }
        }
    }

    /// 时间分桶：今天 / 昨天 / 本周 / 更早，没有时间的单独放最后。
    private var buckets: [(title: String, items: [Entry])] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        var groups: [String: [Entry]] = [:]
        var order: [String] = []
        for entry in filtered {
            let title = bucketTitle(entry.item, today: today, calendar: calendar)
            if groups[title] == nil { order.append(title) }
            groups[title, default: []].append(entry)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                filterBar
                if isLoading && entries.isEmpty {
                    PhonePosterSkeletonGrid(rows: 3, columns: 2)
                        .padding(.horizontal, PhoneSpacing.page)
                } else if filtered.isEmpty {
                    PhoneEmptyState(icon: "clock.badge.exclamationmark",
                                    title: "还没有可展示的更新",
                                    message: sources.isEmpty
                                        ? "先在「全部站点」里启用一个资源站。"
                                        : "这些站点暂时没有报来更新。")
                        .padding(.top, 20)
                } else {
                    ForEach(buckets, id: \.title) { bucket in
                        section(bucket.title, bucket.items)
                    }
                    MobilePagingFooter(isLoading: isPaging,
                                       hasMore: hasMore,
                                       doneText: "已经到最早的一条",
                                       autoTrigger: false) {
                        Task { await loadMore() }
                    }
                }
            }
            .padding(.top, 6)
            .padding(.bottom, 28)
        }
        .background(theme.bg)
        .navigationTitle("全站最新")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadFirst() }
        .refreshable { await loadFirst() }
    }

    // MARK: - 筛选

    private var filterBar: some View {
        HStack(spacing: 8) {
            Text(isLoading ? "正在汇总各站…" : "\(filtered.count) 条 · \(sources.count) 个站点")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text4)
            Spacer(minLength: 0)
            ForEach(KindFilter.allCases) { item in
                Button {
                    guard filter != item else { return }
                    withAnimation(.easeOut(duration: 0.18)) { filter = item }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 11, weight: filter == item ? .semibold : .regular))
                        .foregroundStyle(filter == item ? theme.text : theme.text3)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background {
                            Capsule().fill(filter == item ? theme.surface2 : .clear)
                        }
                        .overlay {
                            if filter == item { Capsule().stroke(theme.line, lineWidth: 0.5) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    // MARK: - 分组

    private func section(_ title: String, _ items: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text("\(items.count) 条")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PhoneSpacing.page)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2),
                      spacing: 14) {
                ForEach(items) { entry in
                    Button {
                        path.append(.detail(entry.source, entry.item))
                    } label: {
                        MobilePosterCard(source: entry.source, item: entry.item)
                            .overlay(alignment: .topTrailing) {
                                if let text = freshText(entry.item) {
                                    Text(text)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .frame(height: 18)
                                        .background(.black.opacity(0.55), in: Capsule())
                                        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: 0.5))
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

    private func bucketTitle(_ item: CatalogItem, today: Date, calendar: Calendar) -> String {
        guard let date = item.publishedAt else { return "未标注时间" }
        let days = calendar.dateComponents([.day],
                                           from: calendar.startOfDay(for: date),
                                           to: today).day ?? 99
        switch days {
        case ...0: return "今天"
        case 1: return "昨天"
        case 2...6: return "本周"
        default: return "更早"
        }
    }

    private func freshText(_ item: CatalogItem) -> String? {
        guard let date = item.publishedAt else { return nil }
        let hours = Date().timeIntervalSince(date) / 3_600
        if hours < 1 { return "刚刚" }
        if hours < 24 { return "\(Int(hours)) 小时前" }
        return nil
    }

    // MARK: - 加载

    private func loadFirst() async {
        isLoading = entries.isEmpty
        let targets = sources
        guard !targets.isEmpty else {
            entries = []
            hasMore = false
            isLoading = false
            return
        }
        var collected: [Entry] = []
        var anyMore = false
        await withTaskGroup(of: (CatalogSource, CatalogPage?).self) { group in
            for source in targets {
                group.addTask {
                    (source, try? await MobileCatalogClient.home(source, page: 1))
                }
            }
            for await (source, result) in group {
                guard let result else { continue }
                if result.hasMore { anyMore = true }
                collected.append(contentsOf: result.items.map { Entry(source: source, item: $0) })
            }
        }
        page = 1
        hasMore = anyMore && !collected.isEmpty
        apply(collected, reset: true)
        isLoading = false
    }

    private func loadMore() async {
        guard hasMore, !isPaging else { return }
        isPaging = true
        defer { isPaging = false }
        let next = page + 1
        let targets = sources
        var collected: [Entry] = []
        var anyMore = false
        await withTaskGroup(of: (CatalogSource, CatalogPage?).self) { group in
            for source in targets {
                group.addTask {
                    (source, try? await MobileCatalogClient.home(source, page: next))
                }
            }
            for await (source, result) in group {
                guard let result else { continue }
                if result.hasMore { anyMore = true }
                collected.append(contentsOf: result.items.map { Entry(source: source, item: $0) })
            }
        }
        page = next
        hasMore = anyMore && !collected.isEmpty
        apply(collected, reset: false)
    }

    /// 时间倒序 + 同名去重（保留更新的那条）。
    private func apply(_ fresh: [Entry], reset: Bool) {
        let base = reset ? [] : entries
        let merged = (base + fresh).enumerated().sorted { lhs, rhs in
            let left = lhs.element.item.publishedAt
            let right = rhs.element.item.publishedAt
            if left == nil, right == nil { return lhs.offset < rhs.offset }
            if left == nil { return false }
            if right == nil { return true }
            return left! > right!
        }.map(\.element)

        var seen = Set<String>()
        var list: [Entry] = []
        for entry in merged {
            let key = MobileHotKey.normalize(entry.item.title)
            guard seen.insert(key).inserted else { continue }
            list.append(entry)
        }
        entries = list
    }
}
#endif