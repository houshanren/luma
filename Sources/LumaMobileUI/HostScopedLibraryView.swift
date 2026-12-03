#if os(iOS)
import SwiftUI
import Observation
import LumaDomain
import LumaRemoteClient
import LumaMobileKit

/// 主机侧栏分类计数：与 Mac 的侧栏同源，进入图库时拉一次，切换分类直接用。
@Observable
@MainActor
final class HostLibraryCatalog {
    static let shared = HostLibraryCatalog()

    private(set) var counts: [String: Int] = [:]
    private(set) var wechatMonths: [HostMonthCount] = []
    /// 主机下发的分类目录：分组、顺序、标题、图标、计数都以它为准。
    private(set) var groups: [HostCategoryGroup] = []
    private(set) var scenes: [HostCategoryItem] = []
    private(set) var loadedAt: Date?
    private(set) var isLoading = false

    private var hostKey = ""

    func load(client: HostClient?, force: Bool = false) async {
        guard let client else { return }
        let key = client.endpoint.baseURL.absoluteString
        if !force, hostKey == key, let loadedAt,
           Date().timeIntervalSince(loadedAt) < 300 { return }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        async let countsValue = client.libraryCounts()
        async let catalogValue = client.libraryCategories()
        let fetchedCounts = try? await countsValue
        let fetchedCatalog = try? await catalogValue
        if let value = fetchedCounts {
            counts = value.counts
            wechatMonths = value.wechatMonths
        }
        if let value = fetchedCatalog {
            groups = value.groups
            scenes = value.scenes
        }
        loadedAt = Date()
        hostKey = key
    }

    /// 主机目录解析成侧栏结构。相簿页单独拉一次（数量 + 封面），缓存 5 分钟。
    private(set) var albums: [HostAlbumNode] = []
    private(set) var albumsLoadedAt: Date?
    private var albumsKey = ""

    func loadAlbums(client: HostClient?, force: Bool = false) async {
        guard let client else { return }
        let key = client.endpoint.baseURL.absoluteString
        if !force, albumsKey == key, let albumsLoadedAt,
           Date().timeIntervalSince(albumsLoadedAt) < 300 { return }
        if let value = try? await client.libraryAlbums() {
            albums = value.nodes
            albumsKey = key
            albumsLoadedAt = Date()
        }
    }

    func count(_ scope: String?) -> Int? {
        guard let scope else { return nil }
        return counts[scope]
    }
}

/// 分类页的一行：标题、图标、计数由主机目录给；旧主机时退回本地清单。
struct HostCategoryRow: Identifiable {
    let section: PadSection
    let title: String
    let icon: String
    let scope: String?
    let count: Int?

    /// 场景等子项共用同一个 `section`，id 用 scope 保证唯一。
    var id: String { scope ?? section.id }
}

struct HostCategoryGroupRows: Identifiable {
    let id: String
    let title: String
    let rows: [HostCategoryRow]
}

extension HostLibraryCatalog {
    /// 主机目录 → 可渲染分组。旧主机没有 `/v1/library/categories` 时用本地兜底，
    /// 并把计数已知为 0 的项隐藏（主机目录里已经由主机过滤过一遍）。
    func sidebarGroups() -> [HostCategoryGroupRows] {
        if !groups.isEmpty {
            return groups.compactMap { group in
                let rows = group.items.compactMap { item -> HostCategoryRow? in
                    guard let section = PadSection(rawValue: item.id) else { return nil }
                    return HostCategoryRow(section: section, title: item.title, icon: item.icon,
                                           scope: item.scope ?? section.scopeKey, count: item.count)
                }
                return rows.isEmpty ? nil
                    : HostCategoryGroupRows(id: group.id, title: group.title, rows: rows)
            }
        }
        return PadPrimary.library.secondaryGroups.compactMap { group in
            let rows = group.items.compactMap { section -> HostCategoryRow? in
                let known = count(section.scopeKey)
                if let known, known <= 0 { return nil }
                return HostCategoryRow(section: section, title: section.title, icon: section.icon,
                                       scope: section.scopeKey, count: known)
            }
            return rows.isEmpty ? nil
                : HostCategoryGroupRows(id: group.title, title: group.title, rows: rows)
        }
    }

    /// 场景目录：优先用主机下发的场景清单，旧主机退回共享词表 + 本地计数。
    func sceneRows() -> [HostCategoryRow] {
        if !scenes.isEmpty {
            return scenes.compactMap { item -> HostCategoryRow? in
                guard let scope = item.scope else { return nil }
                return HostCategoryRow(section: .scenes, title: item.title, icon: item.icon,
                                       scope: scope, count: item.count)
            }
        }
        guard groups.isEmpty else { return [] }
        return SceneCatalog.categories.compactMap { category -> HostCategoryRow? in
            let known = count("scene:\(category.id)")
            guard let known, known > 0 else { return nil }
            return HostCategoryRow(section: .scenes, title: category.title, icon: category.icon,
                                   scope: "scene:\(category.id)", count: known)
        }
    }
}

/// 通用分类网格：媒体类型、更多项目、智能分类、本地存储都走这里。
/// 分页仍在主机侧执行，客户端只负责铺卡片与续页。
/// iPad 点开用右侧查看器，iPhone 用整组翻页（`onOpenList`）。
struct HostScopedLibraryView: View {
    let model: MobileHostModel
    let scopeKey: String
    var month: String?
    let title: String
    let search: String
    let onOpen: (HostAssetSummary) -> Void
    /// 手机端要能左右翻：给出整组与起点；不传就按单张打开。
    var onOpenList: (([HostAssetSummary], Int) -> Void)?

    @Environment(\.phoneTheme) private var theme
    @State private var items: [HostAssetSummary] = []
    @State private var total = 0
    @State private var isLoading = false
    @State private var loadFailed: String?
    @State private var monthPick: String?
    @State private var catalog = HostLibraryCatalog.shared

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 210), spacing: 10)]

    /// 微信按月：和 Mac 侧栏「聊天图片 · 按月」同一份列表。
    private var months: [HostMonthCount] {
        guard scopeKey.hasPrefix("wechat") else { return [] }
        return catalog.wechatMonths
    }

    private var visibleItems: [HostAssetSummary] {
        guard !search.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if !months.isEmpty { monthRail }
                if model.stage != .ready && items.isEmpty {
                    notice(model.stage == .unpaired ? "还没有连接主机" : model.statusText,
                           detail: "连接 Mac 后，这一分类会自动出现。")
                        .padding(.top, 50)
                } else if visibleItems.isEmpty && isLoading {
                    ProgressView().controlSize(.large)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                } else if visibleItems.isEmpty {
                    notice(search.isEmpty ? "这一分类还没有内容" : "没有匹配的条目",
                           detail: search.isEmpty
                               ? "在 Mac 上整理图库后，这里会同步过来。"
                               : "换个关键词试试。")
                        .padding(.top, 50)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, asset in
                            Button { open(asset, at: index) } label: {
                                card(asset)
                            }
                            .buttonStyle(.plain)
                            .onAppear {
                                if asset.id == visibleItems.last?.id { loadMore() }
                            }
                        }
                    }
                }
                if let loadFailed, !items.isEmpty {
                    Text(loadFailed)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.danger)
                        .padding(.top, 6)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 50)
        }
        .background(theme.bg)
        .task(id: "\(scopeKey)|\(monthPick ?? "")|\(model.stage)") {
            await reload()
        }
        .task {
            // 月份列表可能还没到（先进分类后连上主机），补一次。
            if months.isEmpty { await catalog.load(client: model.client) }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.text)
            Text(total > items.count ? "\(items.count)/\(total) 项" : "\(total) 项")
                .font(.system(size: 11))
                .foregroundStyle(theme.text4)
            if !search.isEmpty {
                Text("筛选「\(search)」")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(theme.accentSoft, in: Capsule())
            }
            Spacer()
            if isLoading && !items.isEmpty { ProgressView().controlSize(.mini) }
        }
    }

    private var monthRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                monthChip(nil, label: "全部")
                ForEach(months) { item in
                    monthChip(item.month, label: "\(item.month) · \(item.count)")
                }
            }
        }
    }

    private func monthChip(_ value: String?, label: String) -> some View {
        let active = monthPick == value
        return Button {
            withAnimation(.easeOut(duration: 0.16)) { monthPick = value }
        } label: {
            Text(label)
                .font(.system(size: 11, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? theme.accent : theme.text2)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(active ? theme.accentSoft : theme.surface2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func card(_ asset: HostAssetSummary) -> some View {
        ZStack(alignment: .bottomTrailing) {
            // 正方形由外层定：缩略图只负责铺满并裁切，比例交给网格。
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    HostScopeThumb(client: model.client, asset: asset)
                }
                .clipped()
            if asset.isVideo {
                Text(timecode(asset.durationMs))
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(7)
            }
            if asset.isEdited == true {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(.black.opacity(0.45), in: Circle())
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .stroke(MobileTokens.Color.line, lineWidth: 0.5)
        }
    }

    private func open(_ asset: HostAssetSummary, at index: Int) {
        if let onOpenList {
            onOpenList(visibleItems, index)
        } else {
            onOpen(asset)
        }
    }

    private func notice(_ title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 32))
                .foregroundStyle(theme.text4)
            Text(title).font(.system(size: 13.5, weight: .semibold))
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
    }

    private func reload() async {
        guard let client = model.client, model.stage == .ready else {
            items = []
            total = 0
            return
        }
        isLoading = true
        loadFailed = nil
        defer { isLoading = false }
        do {
            let page = try await client.query(offset: 0, limit: 120,
                                              scope: scopeKey, month: monthPick)
            items = page.items
            total = page.total
        } catch {
            loadFailed = error.localizedDescription
        }
    }

    private func loadMore() {
        guard let client = model.client, items.count < total, !isLoading else { return }
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                let page = try await client.query(offset: items.count, limit: 120,
                                                  scope: scopeKey, month: monthPick)
                let existing = Set(items.map(\.id))
                items.append(contentsOf: page.items.filter { !existing.contains($0.id) })
                total = page.total
            } catch {
                loadFailed = error.localizedDescription
            }
        }
    }

    private func timecode(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct HostScopeThumb: View {
    let client: HostClient?
    let asset: HostAssetSummary

    @State private var image: Image?
    @State private var failed = false

    var body: some View {
        // 用 GeometryReader 把尺寸钉死：竖屏截图等比铺满后按格子裁掉，不会把卡片撑大。
        GeometryReader { geo in
            ZStack {
                MobileTokens.Color.surface2
                if let image {
                    image.resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else if failed {
                    Image(systemName: asset.isVideo ? "film" : "photo")
                        .font(.system(size: 20))
                        .foregroundStyle(MobileTokens.Color.text4)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .task(id: asset.id) {
            guard image == nil, let client else { failed = true; return }
            if let data = try? await client.thumbnail(id: asset.id, pixel: 360),
               let decoded = MobileImage.decode(data) {
                image = decoded
            } else {
                failed = true
            }
        }
    }
}
#endif