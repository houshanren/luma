#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

/// 搜索范围：全局 / 当前分组 / 当前站点。
/// 资源页会一次传三个范围，影院与其它入口不传，就只剩「全局」。
struct MobileSearchScope: Identifiable, Hashable {
    let title: String
    let sources: [CatalogSource]

    var id: String { title }

    /// 用来源集合去重：本站与全局只有一条源时不再重复给两个范围。
    var key: String {
        sources.map(\.id.uuidString).sorted().joined(separator: ",")
    }
}

/// 全库搜索：一个输入框同时搜所有已接入的站点，结果按源分组、边到边出。
///
/// 影院与资源两个页签共用同一个搜索页：输入即搜（350ms 防抖），
/// 哪个源先回来先显示哪一组，不用等最慢的站；点海报直接进详情，详情页里照常选集播放。
struct MobileGlobalSearchView: View {
    let sources: [CatalogSource]
    /// 可切换的搜索范围；为空时只搜 `sources`。
    var scopes: [MobileSearchScope] = []
    /// 从别的入口带过来的关键词（截图与「搜这个词」入口用）。
    var initialKeyword = ""
    /// 这条搜索属于哪个域：资源搜索不会再点进影院演员页或跨域聚合。
    var scope: MobileCatalogScope = .all

    @Environment(\.dismiss) private var dismiss
    @Environment(\.phoneTheme) private var theme
    @State private var keyword = ""
    @State private var scopeID = ""
    @State private var localPath: [MobileSourceRoute] = []
    @State private var sections: [Section] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?
    /// 搜过的关键词按域落盘：影院与资源各一份，互不串词。
    private var history: MobileSearchHistory {
        MobileSearchHistory.shared(for: scope == .resource ? .resource : .cinema)
    }
    @FocusState private var focused: Bool

    private struct Section: Identifiable {
        var source: CatalogSource
        var items: [CatalogItem] = []
        var error: String?
        var id: String { source.id.uuidString }
    }

    private let suggestions = ["悬疑", "短剧", "犯罪", "爱情", "纪录片", "动漫", "2026"]

    private var activeScope: MobileSearchScope? {
        scopes.first { $0.id == scopeID } ?? scopes.first
    }

    private var activeSources: [CatalogSource] { activeScope?.sources ?? sources }

    private var enabledSources: [CatalogSource] {
        activeSources.filter(\.isEnabled).prefix(10).map { $0 }
    }

    var body: some View {
        NavigationStack(path: $localPath) {
            page
                .navigationBarHidden(true)
                .navigationDestination(for: MobileSourceRoute.self) { route in
                    destination(for: route)
                }
        }
        .onAppear {
            if keyword.isEmpty, !initialKeyword.isEmpty {
                keyword = initialKeyword
                // 从「搜这个词」进来的，本身就是一次明确的搜索，直接记进最近搜索。
                history.record(initialKeyword)
            }
            if scopeID.isEmpty { scopeID = scopes.first?.id ?? "" }
            focused = true
        }
        .onDisappear { searchTask?.cancel() }
    }

    private var page: some View {
        VStack(spacing: 0) {
            searchBar
            scopeRail
            content
        }
        .background(theme.bg)
    }

    @ViewBuilder
    private func destination(for route: MobileSourceRoute) -> some View {
        switch route {
        case .detail(let source, let item):
            MobileCatalogDetailView(source: source, item: item,
                                    onOpenPerson: { localPath.append(.person($0)) },
                                    scope: scope)
        case .catalog(let source):
            MobileCatalogBrowseView(source: source, path: $localPath)
        case .person(let name):
            if scope == .resource {
                ResourcePersonWorksPage(name: name, path: $localPath)
            } else {
                MobilePersonPage(name: name, path: $localPath)
            }
        case .aggregate(let title):
            MobileTitleAggregatePage(title: title, path: $localPath,
                                     scope: scope == .resource ? .resource : .cinema)
        case .resourceLatest:
            MobileResourceLatestPage(path: $localPath)
        case .cloudAccount, .cinemaSources, .television, .tvSources, .resourceSites:
            EmptyView()
        }
    }

    // MARK: - 搜索框

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.text4)
                TextField("搜片名、演员或标签", text: $keyword)
                    .font(.system(size: 14))
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .focused($focused)
                    .submitLabel(.search)
                    .onChange(of: keyword) { _, _ in scheduleSearch() }
                    .onSubmit { recordKeyword() }
                if !keyword.isEmpty {
                    Button {
                        keyword = ""
                        sections = []
                        searchTask?.cancel()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(theme.text4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(theme.surface2, in: RoundedRectangle(cornerRadius: 12))

            Button("取消") { dismiss() }
                .font(.system(size: 14))
                .foregroundStyle(theme.accent)
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    // MARK: - 搜索范围

    /// 全局 / 本组 / 本站：只有能切换时才出现，切换后清空结果并重搜。
    @ViewBuilder
    private var scopeRail: some View {
        if scopes.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(scopes) { scope in
                        let active = activeScope?.id == scope.id
                        SearchScopeCapsule(title: scope.title, selected: active) {
                            guard !active else { return }
                            scopeID = scope.id
                            sections = []
                            if !keyword.trimmingCharacters(in: .whitespaces).isEmpty {
                                scheduleSearch()
                            }
                        }
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
            .padding(.bottom, 10)
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        if keyword.trimmingCharacters(in: .whitespaces).isEmpty {
            ScrollView { suggestionView }
        } else if sections.isEmpty && isSearching {
            VStack(spacing: 10) {
                ProgressView().tint(theme.text2)
                Text("正在 \(enabledSources.count) 个源里找…")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.text4)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
            Spacer()
        } else if sections.isEmpty {
            PhoneEmptyState(icon: "magnifyingglass",
                            title: "没有搜到",
                            message: "换个关键词，或试试更短的片名。")
                .padding(.top, 26)
            Spacer()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(sections) { section in
                        if !section.items.isEmpty {
                            resultSection(section)
                        }
                    }
                    if isSearching {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("还在搜剩下的源…")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.text4)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 30)
            }
        }
    }

    private func resultSection(_ section: Section) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(MobileSourcePalette.color(for: section.source))
                    .frame(width: 6, height: 6)
                Text(section.source.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text("\(section.items.count) 条")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer()
                Button {
                    recordKeyword()
                    localPath.append(.catalog(section.source))
                } label: {
                    Text("进站内搜")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, PhoneSpacing.page)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3),
                      spacing: 14) {
                ForEach(section.items) { item in
                    Button {
                        recordKeyword()
                        localPath.append(.detail(section.source, item))
                    } label: {
                        MobilePosterCard(source: section.source, item: item)
                    }
                    .buttonStyle(PhonePressStyle())
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    /// 还没输入时的入口：先是最近搜过的词，再放几颗热度词。
    private var suggestionView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(activeScope?.title ?? "全库搜索")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(theme.text)
                Text(scopes.count > 1
                     ? "在 \(enabledSources.count) 个站点里找，谁先回来先看谁。"
                     : "同时搜 \(enabledSources.count) 个已接入的源，谁先回来先看谁。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.text4)
            }
            .padding(.horizontal, PhoneSpacing.page)

            if !history.words.isEmpty {
                RecentSearchChips(words: history.words,
                                  onPick: { word in
                                      keyword = word
                                      history.record(word)
                                  },
                                  onDelete: { history.remove($0) },
                                  onClear: { history.clear() })
                    .padding(.horizontal, PhoneSpacing.page)
            }

            Text("猜你想搜")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.text4)
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(suggestions, id: \.self) { word in
                        Button {
                            keyword = word
                            history.record(word)
                        } label: {
                            Text(word)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(theme.text2)
                                .padding(.horizontal, 13)
                                .frame(height: 32)
                                .background(theme.surface2, in: Capsule())
                                .overlay(Capsule().stroke(theme.line, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }

            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 9.5))
                Text("也可以直接问 AI：帮我找一部 90 分钟内的悬疑片")
                    .font(.system(size: 10.5))
                Spacer()
            }
            .foregroundStyle(theme.text4)
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.top, 2)
            .padding(.bottom, 26)

            Spacer()
        }
        .padding(.top, 6)
    }

    // MARK: - 搜索

    /// 把当前关键词记进最近搜索：只在明确搜过（回车、点词、点结果）时记，
    /// 输入过程中的半截词不落盘。
    private func recordKeyword() {
        history.record(keyword)
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let query = keyword.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            sections = []
            isSearching = false
            return
        }
        isSearching = true
        let targets = enabledSources
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            await runSearch(query, targets: targets)
        }
    }

    private func runSearch(_ query: String, targets: [CatalogSource]) async {
        var results = targets.map { Section(source: $0) }
        await withTaskGroup(of: (Int, [CatalogItem]?, String?).self) { group in
            for (index, source) in targets.enumerated() {
                group.addTask {
                    do {
                        let page = try await MobileCatalogClient.search(source,
                                                                        keyword: query,
                                                                        page: 1)
                        return (index, page.items, nil)
                    } catch {
                        return (index, nil, error.localizedDescription)
                    }
                }
            }
            for await result in group {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                results[result.0].items = result.1 ?? []
                results[result.0].error = result.2
                // 哪个源先回来先显示哪一组。
                sections = results.filter { !$0.items.isEmpty }
            }
        }
        guard !Task.isCancelled else { return }
        // 全部回来后按源顺序稳定排列，避免结果跳动。
        let order = targets.map(\.id)
        sections = results
            .filter { !$0.items.isEmpty }
            .sorted { (order.firstIndex(of: $0.source.id) ?? 0) < (order.firstIndex(of: $1.source.id) ?? 0) }
        isSearching = false
    }
}

// MARK: - 作品聚合页

/// 从演员页点一部作品进来：不是打开搜索框，而是把「这部片在哪些源里有」
/// 直接铺成一条可返回的页面。顶部一句话说清聚合结果，下面按源分组出海报，
/// 点海报进详情，点「去这个源」进那个站点自己翻。
struct MobileTitleAggregatePage: View {
    let title: String
    @Binding var path: [MobileSourceRoute]
    /// 只在同一个域里聚合：资源页不会再拉影院源，影院页也不会拉资源站。
    var scope: MobileCatalogScope = .cinema

    @Environment(\.phoneTheme) private var theme
    @State private var sections: [Section] = []
    @State private var isSearching = true
    @State private var scrollTarget: String?

    private struct Section: Identifiable {
        var source: CatalogSource
        var items: [CatalogItem] = []
        var id: String { source.id.uuidString }
    }

    private var sources: [CatalogSource] { mobileSources(for: scope) }
    private var totalCount: Int { sections.reduce(0) { $0 + $1.items.count } }
    private var missingCount: Int { max(0, sources.count - sections.count) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    if isSearching && sections.isEmpty {
                        loadingBlock
                    } else if sections.isEmpty {
                        PhoneEmptyState(icon: "rectangle.stack.badge.magnifyingglass",
                                        title: "没有找到这部片",
                                        message: sources.isEmpty
                                            ? "还没有接入可搜索的影院或资源源。"
                                            : "已接入的 \(sources.count) 个源都没有同名条目，换个片名再试试。")
                            .padding(.top, 18)
                    } else {
                        ForEach(sections) { section in
                            sourceSection(section)
                                .id(section.id)
                        }
                        footer
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
            .onChange(of: scrollTarget) { _, target in
                guard let target else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(target, anchor: .top)
                }
            }
        }
        .background(theme.bg)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    // MARK: - 头部

    private var header: some View {
        VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text("跨源聚合")
                        .font(.system(size: 10, weight: .bold))
                        .kerning(1)
                }
                .foregroundStyle(theme.accent)

                Text(title)
                    .font(.system(size: 23, weight: .bold))
                    .foregroundStyle(theme.text)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    if isSearching {
                        ProgressView().controlSize(.mini).tint(theme.text3)
                        Text("正在 \(sources.count) 个源里并行查找…")
                    } else if sections.isEmpty {
                        Text("\(sources.count) 个源都没有结果")
                    } else {
                        Text("\(sections.count) 个源 · 共 \(totalCount) 条")
                    }
                }
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text3)
            }

            if !sections.isEmpty { sourceChips }
        }
    }

    /// 结果分布：每个源一颗胶囊带条数，点一下直接滚到那一组。
    private var sourceChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(sections) { section in
                    Button {
                        scrollTarget = section.id
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(MobileSourcePalette.color(for: section.source))
                                .frame(width: 5, height: 5)
                            Text(section.source.name)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(theme.text2)
                            Text("\(section.items.count)")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(theme.text4)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(theme.surface2, in: Capsule())
                        .overlay(Capsule().stroke(theme.line, lineWidth: 0.5))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PhonePressStyle())
                }
            }
        }
    }

    // MARK: - 分组

    private func sourceSection(_ section: Section) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Circle()
                    .fill(MobileSourcePalette.color(for: section.source))
                    .frame(width: 6, height: 6)
                Text(section.source.name)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text("\(section.items.count) 条")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer()
                Button {
                    path.append(.catalog(section.source))
                } label: {
                    HStack(spacing: 2) {
                        Text("去这个源")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(theme.accent)
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3),
                      alignment: .leading, spacing: 14) {
                ForEach(section.items) { item in
                    Button {
                        path.append(.detail(section.source, item))
                    } label: {
                        MobilePosterCard(source: section.source, item: item)
                    }
                    .buttonStyle(PhonePressStyle())
                }
            }
        }
    }

    // MARK: - 状态

    private var loadingBlock: some View {
        VStack(spacing: 10) {
            ProgressView().tint(theme.text3)
            Text("在 \(sources.count) 个源里找「\(title)」…")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text4)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 52)
    }

    @ViewBuilder
    private var footer: some View {
        if isSearching {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("还有源在返回…")
            }
            .font(.system(size: 10.5))
            .foregroundStyle(theme.text4)
            .frame(maxWidth: .infinity)
        } else if missingCount > 0 {
            Text("另外 \(missingCount) 个源没有这部片")
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text4)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: - 请求

    private func load() async {
        let targets = sources
        guard !targets.isEmpty else {
            isSearching = false
            return
        }
        isSearching = true
        var results = targets.map { Section(source: $0) }
        await withTaskGroup(of: (Int, [CatalogItem]?).self) { group in
            for (index, source) in targets.enumerated() {
                group.addTask {
                    let page = try? await MobileCatalogClient.search(source,
                                                                     keyword: title,
                                                                     page: 1)
                    return (index, page?.items)
                }
            }
            for await (index, items) in group {
                guard !Task.isCancelled else {
                    group.cancelAll()
                    return
                }
                results[index].items = Self.ranked(items ?? [], query: title)
                // 哪个源先回来先显示哪一组，不用等最慢的站。
                sections = results.filter { !$0.items.isEmpty }
            }
        }
        guard !Task.isCancelled else { return }
        // 全部回来后按源顺序稳定排列，避免结果跳动。
        let order = targets.map(\.id)
        sections = results
            .filter { !$0.items.isEmpty }
            .sorted { (order.firstIndex(of: $0.source.id) ?? 0) < (order.firstIndex(of: $1.source.id) ?? 0) }
        isSearching = false
    }

    /// 站点搜索常常是模糊匹配（「海边来信」会带出「海边渔民」），
    /// 片名里含关键词的排前面，其余保留站点原顺序。
    private static func ranked(_ items: [CatalogItem], query: String) -> [CatalogItem] {
        let target = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return items }
        let hit = items.filter { $0.title.lowercased().contains(target) }
        let rest = items.filter { !$0.title.lowercased().contains(target) }
        return hit + rest
    }
}
#endif