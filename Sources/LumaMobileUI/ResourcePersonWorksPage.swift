#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

/// 资源域的人物作品页：从资源详情里的演员名点进来，只在资源站里找这个人的作品。
/// 和影院的 `MobilePersonPage` 完全分开——不查 TMDB、不串影院源、不出现跨域聚合。
struct ResourcePersonWorksPage: View {
    let name: String
    @Binding var path: [MobileSourceRoute]

    @Environment(\.phoneTheme) private var theme
    @State private var store = MobileSourceStore.shared
    @State private var entries: [ResourceFeedEntry] = []
    @State private var loading = true
    @State private var page = 1
    @State private var hasMore = false
    @State private var paging = false

    private var sources: [CatalogSource] {
        store.sources(for: .catalogResource).filter(\.isEnabled)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                header
                if loading && entries.isEmpty {
                    PhonePosterSkeletonGrid(rows: 3, columns: 2)
                        .padding(.horizontal, PhoneSpacing.page)
                } else if entries.isEmpty {
                    PhoneEmptyState(icon: "person.crop.circle.badge.questionmark",
                                    title: "资源站里没有她的作品",
                                    message: "已接入的 \(sources.count) 个资源站都没有返回「\(name)」。",
                                    actionTitle: "重新整理") {
                        Task { await load() }
                    }
                    .padding(.top, 16)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                        GridItem(.flexible(), spacing: 12)],
                              spacing: 14) {
                        ForEach(entries) { entry in
                            Button {
                                path.append(.detail(entry.source, entry.item))
                            } label: {
                                ResourcePosterCell(entry: entry)
                            }
                            .buttonStyle(PhonePressStyle())
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page)

                    MobilePagingFooter(isLoading: paging,
                                       hasMore: hasMore,
                                       doneText: "已加载全部 \(entries.count) 条",
                                       autoTrigger: false) {
                        loadMore()
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .mobileAutoPaging(isEnabled: hasMore && !paging && !loading) {
            loadMore()
        }
        .refreshable { await load() }
        .background(theme.bg)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(LinearGradient(colors: [MobileTokens.Color.gold,
                                                      MobileTokens.Color.goldDeep],
                                             startPoint: .topLeading,
                                             endPoint: .bottomTrailing))
                Text(String(name.prefix(1)))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 56, height: 56)

            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(theme.text)
                Text(loading
                     ? "正在资源站里找…"
                     : "\(entries.count) 条 · \(Set(entries.map(\.source.id)).count) 个资源站")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private func load() async {
        loading = true
        page = 1
        hasMore = false
        defer { loading = false }

        let result = await fetch(page: 1)
        entries = result.entries
        hasMore = result.hasMore
    }

    private func loadMore() {
        guard hasMore, !paging, !loading else { return }
        paging = true
        Task {
            defer { paging = false }
            let next = page + 1
            let result = await fetch(page: next)
            let known = Set(entries.map(\.id))
            let fresh = result.entries.filter { !known.contains($0.id) }
            entries = merged(entries + fresh)
            page = next
            hasMore = result.hasMore && !fresh.isEmpty
        }
    }

    private func fetch(page: Int) async -> (entries: [ResourceFeedEntry], hasMore: Bool) {
        var collected: [ResourceFeedEntry] = []
        var anyMore = false
        await withTaskGroup(of: (CatalogSource, [CatalogItem], Bool)?.self) { group in
            for source in sources.prefix(10) {
                group.addTask {
                    guard let result = try? await MobileCatalogClient.search(source,
                                                                             keyword: name,
                                                                             page: page),
                          !result.items.isEmpty else { return nil }
                    return (source, Array(result.items.prefix(16)), result.hasMore)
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

    /// 同名去重（保留更新的那条）+ 时间倒序。
    private func merged(_ collected: [ResourceFeedEntry]) -> [ResourceFeedEntry] {
        var seen = Set<String>()
        return collected
            .filter { seen.insert(MobileHotKey.normalize($0.item.title)).inserted }
            .sorted { ($0.item.publishedAt ?? .distantPast) > ($1.item.publishedAt ?? .distantPast) }
    }
}
#endif