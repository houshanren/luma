#if os(iOS)
import SwiftUI
import UIKit
import LumaMobileKit
import LumaDomain
import LumaRemoteClient

enum LibrarySegment: String, CaseIterable { case photos, albums, search
    var label: String {
        switch self { case .photos: return "图库"; case .albums: return "精选集"; case .search: return "搜索" }
    }
    /// 折叠标题旁的小图标：切换视图时跟原生图库一样一眼能认出来。
    var symbol: String {
        switch self {
        case .photos: return "photo.on.rectangle"
        case .albums: return "rectangle.stack"
        case .search: return "magnifyingglass"
        }
    }
}

enum TimeScope: String, CaseIterable { case year, month, day, all
    var label: String {
        switch self {
        case .year: return "年"
        case .month: return "月"
        case .day: return "日"
        case .all: return "所有照片"
        }
    }
}

/// 图库的来源范围：本机相册、主机镜像，或者两边合并。
/// 图库与精选集共用同一个值，切过去之后两边看到的是同一份来源。
enum LibrarySourceScope: String, CaseIterable {
    case all, local, host

    var label: String {
        switch self {
        case .all: return "全部"
        case .local: return "本机"
        case .host: return "主机"
        }
    }
}

/// 只保留两种：贴边方图网格、紧凑列表。等比 / 瀑布在手机上只会显得乱。
enum GridLayout: String, CaseIterable {
    case grid, list
    var label: String {
        switch self {
        case .grid: return "网格"
        case .list: return "列表"
        }
    }
    var next: GridLayout { self == .grid ? .list : .grid }
    var icon: String { self == .list ? "square.grid.2x2" : "list.bullet" }
}

enum SearchScope: String, CaseIterable { case all, photos, people, places, films, channels
    var label: String {
        switch self {
        case .all: return "全部"; case .photos: return "照片"; case .people: return "人物"
        case .places: return "地点"; case .films: return "影片"; case .channels: return "频道"
        }
    }
}

/// iPhone 图库页：照片 / 相簿 / 搜索三段，照片内再分时间档与布局。
struct PhoneLibraryView: View {
    let model: MobileHostModel
    @Binding var segment: LibrarySegment
    @Binding var showPairing: Bool
    var onAskAI: () -> Void

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @Environment(MobilePlaybackCenter.self) private var playback

    @State private var scope: TimeScope = .all
    /// 来源范围：默认两边都看，可切成只看本机 / 只看主机。
    @State private var sourceScope: LibrarySourceScope = .all
    @State private var layout: GridLayout = .grid
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var favorites: Set<String> = []
    @State private var viewerTarget: ViewerTarget?
    @State private var localViewer: LocalViewerTarget?
    @State private var albumTarget: MobileLocalAlbum?
    /// 本机相册：和主机镜像合并到同一条时间线上。
    @State private var local = MobileLocalLibrary.shared
    /// 相册回传队列：顶部卡片与回传面板共用同一份状态。
    @State private var upload = MobileUploadQueue.shared
    @State private var showUpload = false
    @State private var activeSheet: LibrarySheet?
    @State private var pendingSheet: LibrarySheet?
    @State private var memoryTarget: MobileMemory?
    @State private var memories: [MobileMemory] = []
    /// 本机视觉索引：人物 / 场景 / 地点 / 关键词都在手机上算。
    @State private var vision = MobileVisionIndex.shared
    @State private var visionKind: MobileVisionKind?
    /// 分类摘要的低频缓存：索引在后台跑时，界面不跟着每张照片重算。
    @State private var visionSummaries: [MobileVisionKind: MobileVisionSummary] = [:]
    @AppStorage(SettingsKeys.mobileLibraryColumns) private var gridColumns = 3
    @AppStorage(SettingsKeys.mobileLibraryVideoBadge) private var videoBadge = true
    @AppStorage(SettingsKeys.mobileLibrarySyncedBadge) private var syncedBadge = true
    @State private var searchText = ""
    /// 搜过的关键词落盘：下次进搜索页还看得见。
    @State private var searchHistory = MobileSearchHistory.shared(for: .library)
    @State private var searchScope: SearchScope = .all
    /// 主机相簿目录：数量与封面由主机下发，和 iPad 同一份。
    @State private var catalog = HostLibraryCatalog.shared
    @State private var hostAlbumTarget: HostAlbumNode?
    /// 精选集二级页的导航栈：分类 / 最近删除 / 体检都从这里进，能系统返回。
    @State private var route: [LibraryRoute] = []
    /// 顶栏折叠：滚过标题高度后收成一行小标题，照片从状态栏下面穿过去。
    /// 只在跨过阈值时改一次布尔值：滚动过程中不再逐像素刷新整个页面。
    /// 合并后的时间线与日期分组缓存：2000+ 张时不能在每次刷新里重排。
    @State private var cachedEntries: [MobileLibraryEntry] = []
    @State private var cachedGroups: [(title: String, items: [MobileLibraryEntry])] = []
    /// 正在续页：最后一张反复出现时不再连环请求。
    @State private var isLoadingMore = false
    /// 状态栏高度：内容要顶到屏顶，标题要压在状态栏下面，两边都靠它对齐。
    @State private var safeTop: CGFloat = 47
    /// 首次进图库时只自动滚到最新一次，之后用户停在哪就是哪。
    @State private var didJumpToLatest = false
    /// 三个视图之间跟手横滑：拖动时内容跟着手指走，松手换页后再从另一侧滑回来。
    @State private var pageDrag: CGFloat = 0
    @State private var isSlidingSegment = false

    private let hotWords = ["云海", "城市夜景", "人像", "猫", "咖啡", "海边", "公路", "秋天"]

    /// 图库里的二级页：菜单 → 最近删除 / 体检 / 设置。
    private enum LibrarySheet: String, Identifiable {
        case menu
        case categories
        case recent
        case health
        case settings

        var id: String { rawValue }
    }

    /// 从精选集 push 进去的二级页：统一走导航栈，不再各弹各的 sheet。
    private enum LibraryRoute: Hashable {
        case categories
        case recent
        case health
        case vision(MobileVisionKind)
    }

    private var libraryRoot: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                theme.bg.ignoresSafeArea()

                content
                    .ignoresSafeArea(edges: .top)
                    // 图库 / 精选集 / 搜索走跟手横滑：切页不再硬切。
                    .offset(x: pageDrag)

                topBar
                    .padding(.top, safeTop + 6)
                    .opacity(playback.target == nil ? 1 : 0)
            }
            .task {
                // GeometryReader 在父级已经消费安全区时拿到的是 0，
                // 直接读窗口的真实状态栏高度，标题才不会压到灵动岛上。
                let window = UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows)
                    .first { $0.isKeyWindow }
                let inset = window?.safeAreaInsets.top ?? proxy.safeAreaInsets.top
                if inset > 0, abs(inset - safeTop) > 0.5 { safeTop = inset }
                #if DEBUG
                // 录像用：SIMCTL_CHILD_LUMA_DEV_LIBRARY_SWIPE=1 延迟一秒自动滑到下一段。
                if ProcessInfo.processInfo.environment["LUMA_DEV_LIBRARY_SWIPE"] == "1",
                   let index = LibrarySegment.allCases.firstIndex(of: segment),
                   LibrarySegment.allCases.indices.contains(index + 1) {
                    let target = LibrarySegment.allCases[index + 1]
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1200))
                        slideToSegment(target)
                    }
                }
                #endif
            }
            // 数据或分组粒度变化才重排：条数 / 回传状态 / 本机总数 / 年·月·日任一变化才重建缓存。
            .task(id: "\(entriesSignature)|\(scope.rawValue)|\(sourceScope.rawValue)|\(upload.completed)") {
                rebuildLibraryCache()
            }
        }
    }

    var body: some View {
        // 图库 / 精选集 / 搜索是三个入口，不是分段控件；
        // 分类、最近删除、体检这些从精选集 push 进去，系统返回手势可用。
        NavigationStack(path: $route) {
            libraryRoot
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: LibraryRoute.self) { route in
                    libraryDestination(route)
                }
        }
        .background(theme.bg)
        .sheet(item: $activeSheet, onDismiss: presentPendingSheet) { sheet in
            switch sheet {
            case .menu: libraryMenu
            case .categories:
                NavigationStack { PhoneCategoryView(model: model) }
                    .environment(\.phoneTheme, theme)
            case .recent: PhoneRecentlyDeletedView()
            case .health: PhoneHealthView()
            case .settings: PhoneLibrarySettingsView(hostTotal: model.total)
            }
        }
        .sheet(item: $memoryTarget) { memory in
            PhoneMemoryView(memory: memory)
        }
        .sheet(item: $visionKind) { kind in
            PhoneVisionView(kind: kind)
        }
        .sheet(isPresented: $showUpload) { PhoneUploadSheet(model: model) }
        .sheet(item: $hostAlbumTarget) { album in
            NavigationStack {
                HostScopedLibraryView(model: model,
                                      scopeKey: album.id,
                                      title: album.name,
                                      search: "",
                                      onOpen: { _ in },
                                      onOpenList: { assets, index in
                                          viewerTarget = ViewerTarget(assets: assets, index: index)
                                      })
                    .navigationTitle(album.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { hostAlbumTarget = nil }
                        }
                    }
            }
        }
        .fullScreenCover(item: $viewerTarget) { target in
            PhoneViewer(assets: target.assets,
                        startIndex: target.index,
                        favorites: $favorites,
                        model: model,
                        toast: toast)
        }
        .fullScreenCover(item: $localViewer) { target in
            PhoneLocalViewer(assets: target.assets, startIndex: target.index)
        }
        .fullScreenCover(item: $albumTarget) { album in
            PhoneAlbumView(album: album)
        }
        .task {
            // 首次进图库时问一次相册权限；已经授权过就直接读。
            await local.prepare()
            // 权限与首批缩略图就绪后再更新一次小组件，避免冷启动时图库还是空的。
            MobileWidgetFeedScheduler.refresh(model: model, after: 12)
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_PHONE_CATEGORIES=1 直接打开「全部分类」
            if ProcessInfo.processInfo.environment["LUMA_DEV_PHONE_CATEGORIES"] == "1",
               activeSheet == nil {
                try? await Task.sleep(for: .milliseconds(600))
                activeSheet = .categories
            }
            #endif
            // 打开图库时扫一遍待回传，并按设置自动续传。
            // 这一步会遍历全库元数据：放到首屏出来之后再做，不和第一帧抢主线程。
            try? await Task.sleep(for: .seconds(2))
            upload.scan()
            await upload.autoStart(model: model)
        }
        // 回忆导轨：全库元数据扫一次，按往年今天 / 去年这个月 / 收藏生成。
        .task(id: local.total) {
            #if DEBUG
            NSLog("[Luma] 回忆任务 本机 %d 项 / 访问 %@",
                  local.total, String(describing: local.access))
            #endif
            guard local.access.canRead else { memories = []; return }
            // 同样让首屏先稳定：几千张时同步读元数据会顶住主线程。
            try? await Task.sleep(for: .seconds(1))
            memories = MobileMemoryBuilder.build(from: local.archiveSnapshots())
            #if DEBUG
            NSLog("[Luma] 回忆 %d 条 / 本机 %d 项 / 访问 %@",
                  memories.count, local.total, String(describing: local.access))
            #endif
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_MEMORY=1 直接打开第一条回忆。
            if ProcessInfo.processInfo.environment["LUMA_DEV_MEMORY"] == "1",
               memoryTarget == nil,
               let first = memories.first {
                try? await Task.sleep(for: .milliseconds(600))
                memoryTarget = first
            }
            #endif
        }
        // 本机识别：照片进来后排队跑一遍，结果落盘，下次只补新照片。
        .task(id: local.total) {
            guard local.access.canRead else { return }
            // 视觉识别最重：等首屏渲染与首次滚动稳定后再开始，避免进图库就掉帧。
            try? await Task.sleep(for: .seconds(2.5))
            await vision.indexIfNeeded(library: local)
        }
        // 分类摘要低频刷新：索引过程中每两秒收一次，界面不再跟着 analyzedCount 每张重算。
        .task(id: local.total) {
            guard local.access.canRead else { return }
            while !Task.isCancelled {
                refreshVisionSummaries()
                if !vision.isIndexing { break }
                try? await Task.sleep(for: .seconds(2))
            }
        }
        // 主机从离线变在线（刚配对成功 / 网络回来了）时补一次自动续传。
        .onChange(of: model.isOnline) { _, online in
            guard online else { return }
            upload.scan()
            Task { await upload.autoStart(model: model) }
        }
        #if DEBUG
        // 截图与冒烟入口，统一收在这里，避免 body 过长拖慢类型检查。
        // SIMCTL_CHILD_LUMA_DEV_LIBRARY_PAGE=recent / health / settings
        // SIMCTL_CHILD_LUMA_DEV_OPEN_LOCAL=1 / LUMA_DEV_OPEN_LOCAL_VIDEO=1 / LUMA_DEV_TRASH_FIRST=1
        .task(id: local.assets.count) {
            let env = ProcessInfo.processInfo.environment
            if let raw = env["LUMA_DEV_LIBRARY_PAGE"] {
                try? await Task.sleep(for: .seconds(1))
                switch raw {
                case "recent": activeSheet = .recent
                case "health": activeSheet = .health
                case "settings": activeSheet = .settings
                default: activeSheet = .menu
                }
                return
            }
            if env["LUMA_DEV_TRASH_FIRST"] == "1", local.trash.isEmpty,
               let first = local.assets.first {
                _ = await local.deleteLocal([first])
                try? await Task.sleep(for: .milliseconds(400))
                activeSheet = .recent
                return
            }
            if let raw = env["LUMA_DEV_VISION"], let kind = MobileVisionKind(rawValue: raw) {
                try? await Task.sleep(for: .seconds(3))
                visionKind = kind
                return
            }
            if let raw = env["LUMA_DEV_LAYOUT"], let value = GridLayout(rawValue: raw) {
                layout = value
            }
            if let raw = env["LUMA_DEV_SCOPE"], let value = TimeScope(rawValue: raw) {
                scope = value
            }
            guard localViewer == nil else { return }
            if env["LUMA_DEV_OPEN_LOCAL"] == "1", !local.assets.isEmpty {
                localViewer = LocalViewerTarget(assets: local.assets, index: 0)
            } else if env["LUMA_DEV_OPEN_LOCAL_VIDEO"] == "1",
                      let index = local.assets.firstIndex(where: { $0.isVideo }) {
                localViewer = LocalViewerTarget(assets: local.assets, index: index)
            }
        }
        // 截图与冒烟：SIMCTL_CHILD_LUMA_DEV_OPEN_HOST=1 直接打开第一张主机大图。
        .task(id: model.assets.count) {
            guard ProcessInfo.processInfo.environment["LUMA_DEV_OPEN_HOST"] == "1",
                  viewerTarget == nil,
                  !model.assets.isEmpty else { return }
            viewerTarget = ViewerTarget(assets: model.assets, index: 0)
        }
        // 冒烟：SIMCTL_CHILD_LUMA_DEV_PLAY_HOST_VIDEO=1 直接播主机上的第一段视频。
        // 首帧时主机条目可能来自缓存、客户端还没建好，这里给几秒重试窗口。
        .task(id: model.assets.count) {
            guard ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_HOST_VIDEO"] == "1",
                  playback.target == nil else { return }
            for _ in 0..<24 {
                if let asset = model.assets.first(where: { $0.isVideo }),
                   let client = model.client {
                    do {
                        let ticket = try await client.playbackTicket(id: asset.id)
                        let absolute = URL(string: ticket.url, relativeTo: client.endpoint.baseURL)?.absoluteString
                            ?? ticket.url
                        var headers: [String: String] = [:]
                        if let token = client.token, !token.isEmpty {
                            headers["Authorization"] = "Bearer \(token)"
                        }
                        playback.play(MobilePlaybackTarget(title: asset.name,
                                                           subtitle: "主机视频测试",
                                                           url: absolute,
                                                           headers: headers,
                                                           containerExtension: ticket.containerPathExtension,
                                                           danmakuAssetID: asset.id))
                        return
                    } catch {
                        NSLog("[Luma] 主机视频票据失败 \(error)")
                    }
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        #endif
    }

    // MARK: - 二级页

    /// 菜单本身也是 sheet：先关菜单，等它退场后再开目标页，避免两个 sheet 打架。
    private func openSheet(_ sheet: LibrarySheet) {
        pendingSheet = sheet
        activeSheet = nil
    }

    private func presentPendingSheet() {
        guard let pending = pendingSheet else { return }
        pendingSheet = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.32) {
            activeSheet = pending
        }
    }

    // MARK: - 二级页

    /// 精选集里的入口：push 进导航栈，左上角有返回，不再是弹窗。
    @ViewBuilder
    private func libraryDestination(_ route: LibraryRoute) -> some View {
        Group {
            switch route {
            case .categories: PhoneCategoryView(model: model)
            case .recent: PhoneRecentlyDeletedView()
            case .health: PhoneHealthView()
            case .vision(let kind): PhoneVisionView(kind: kind)
            }
        }
        .navigationTitle(routeTitle(route))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func routeTitle(_ route: LibraryRoute) -> String {
        switch route {
        case .categories: return "全部分类"
        case .recent: return "最近删除"
        case .health: return "图库体检"
        case .vision(let kind): return kind.title
        }
    }

    // MARK: - 头部

    /// 顶栏：只在右边留一组入口，左边完全让给照片；不铺整条背景。
    /// 「选择」与三个视图入口收进同一枚胶囊，选中项实心，其余透明。
    private var topBar: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                if segment == .photos {
                    if selecting {
                        Button(allSelected ? "取消全选" : "全选") { toggleSelectAll() }
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(theme.text2)
                            .padding(.horizontal, 7)
                            .frame(height: 30)
                        Button("完成") {
                            withAnimation(.easeOut(duration: 0.18)) {
                                selecting = false
                                selection.removeAll()
                            }
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 7)
                        .frame(height: 30)
                    } else {
                        Button("选择") {
                            withAnimation(.easeOut(duration: 0.18)) { selecting = true }
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.text2)
                        .padding(.horizontal, 9)
                        .frame(height: 30)
                    }
                }
                ForEach(LibrarySegment.allCases, id: \.self) { item in
                    libraryEntryButton(item)
                }
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .background {
                if #available(iOS 26.0, *) {
                    Capsule()
                        .fill(.clear)
                        .glassEffect(.regular, in: Capsule())
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
            .overlay {
                Capsule().strokeBorder(theme.line2.opacity(0.45), lineWidth: 0.5)
            }
        }
        .padding(.horizontal, 14)
        // 顶栏的选中实心圆跟着分段走：换页时和内容一起过渡。
        .animation(.easeOut(duration: 0.2), value: segment)
    }

    /// 顶栏右侧的入口：三个图标常驻，当前页实心圆底，点一下切过去。
    private func libraryEntryButton(_ item: LibrarySegment) -> some View {
        let active = segment == item
        return Button {
            guard segment != item else { return }
            slideToSegment(item)
        } label: {
            Image(systemName: item.symbol)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(active ? theme.bg : theme.text3)
                .frame(width: 30, height: 30)
                .background(Circle().fill(active ? theme.accent : Color.clear))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.label)
    }

    // MARK: - 分段横滑

    /// 跟手换视图：拖动时内容跟着手指走，松手过了阈值就滑出去、换内容、再从另一侧滑回来。
    /// 只挂在纵向列表上（照片网格 / 相簿网格 / 搜索结果），横向导轨仍归它们自己。
    private var segmentSwipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !isSlidingSegment else { return }
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height) * 1.2 else { return }
                // 到头了还往里拖：给一点阻尼，明确告诉用户没有下一页。
                pageDrag = stepTarget(dx < 0 ? 1 : -1) == nil ? dx * 0.28 : dx
            }
            .onEnded { value in
                guard !isSlidingSegment else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                guard abs(dx) > 64, abs(dx) > abs(dy) * 1.3,
                      let target = stepTarget(dx < 0 ? 1 : -1) else { return snapBack() }
                slideToSegment(target)
            }
    }

    /// 往这个方向还有没有下一段：没有就不换页，只回弹。
    private func stepTarget(_ delta: Int) -> LibrarySegment? {
        let all = LibrarySegment.allCases
        guard let index = all.firstIndex(of: segment) else { return nil }
        let next = index + delta
        return all.indices.contains(next) ? all[next] : nil
    }

    private func snapBack() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) { pageDrag = 0 }
    }

    /// 换视图的三步：旧页滑出去 → 换内容（不带动画，直接放到另一侧）→ 滑回原位。
    /// 新内容在滑入的这段时间里铺开，滑到位时已经是可用的页面。
    private func slideToSegment(_ target: LibrarySegment) {
        guard target != segment, !isSlidingSegment else { return }
        let all = LibrarySegment.allCases
        let from = all.firstIndex(of: segment) ?? 0
        let to = all.firstIndex(of: target) ?? from
        let direction: CGFloat = to > from ? 1 : -1
        let width = UIScreen.main.bounds.width
        isSlidingSegment = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.16)) { pageDrag = -direction * width }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(170))
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                pageDrag = direction * width
                segment = target
            }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.9)) { pageDrag = 0 }
            isSlidingSegment = false
        }
    }

    private var librarySubtitle: String {
        switch segment {
        case .photos:
            return "\(entries.count) 个项目"
        case .albums:
            return "本机 \(local.albums.count) · 主机 \(catalog.albums.filter { !$0.isFolder }.count) 个相簿"
        case .search:
            // 搜索页自己已经有搜索框，这里不再重复「照片、人物、地点」。
            return "全库搜索"
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch segment {
        case .photos: photosContent
        case .albums: albumsContent
        case .search: searchContent
        }
    }

    private var photosContent: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    // 顶栏浮在内容上：留出它的高度，照片从这一层下面开始，滚起来再穿到状态栏下。
                    Color.clear.frame(height: safeTop + 58)
                    if local.access.canRead && (upload.pendingCount > 0 || upload.isRunning) {
                        uploadStrip
                            .padding(.top, 2)
                    }
                    if showsNotice {
                        // 空态只留一张卡：年 / 月、布局、聚合位在没内容时都只是噪音。
                        notice.padding(.top, 18)
                    } else {
                        toolsRow
                        if !entries.isEmpty { aggregationRail }
                        if local.access == .limited { localAccessBanner }
                        if entries.isEmpty {
                            librarySkeleton
                        } else {
                            photoGroups
                        }
                    }
                }
                // 底部栏已在布局里占位，这里只留一点收尾空白。
                .padding(.bottom, 24)
            }
            // 顶栏换成右侧胶囊后不再需要滚动监听：滚起来不触发任何状态更新。
            // 默认停在最新：第一次进图库直接滚到最后一天，拍得最近的在最下面。
            .onAppear { jumpToLatest(proxy) }
            .onChange(of: entries.count) { _, _ in jumpToLatest(proxy) }
        }
        // 双指缩放切列数：放大回 3 列，捏合到 5 列（官方图库也是靠捏合换密度）。
        .simultaneousGesture(
            MagnifyGesture(minimumScaleDelta: 0.12)
                .onEnded { value in
                    let target = value.magnification > 1 ? 3 : 5
                    guard target != gridColumns else { return }
                    withAnimation(.easeOut(duration: 0.2)) { gridColumns = target }
                    toast.show("网格 · \(target) 列")
                }
        )
        // 主机端刚放进来的照片、或本机刚拍的照片：下拉都重新读一次。
        .refreshable {
            local.reload()
            await model.refresh()
        }
    }

    /// 只自动跳一次：之后用户停在哪就留在哪，不会每次刷新都被拽回底部。
    /// 用几次短重试代替 `defaultScrollAnchor`：锚点会在第一帧就要求布局到末尾，
    /// 几千张时那一帧就是明显卡顿；这里等首帧过去再定位，落点更便宜。
    private func jumpToLatest(_ proxy: ScrollViewProxy) {
        guard !didJumpToLatest, !cachedGroups.isEmpty else { return }
        didJumpToLatest = true
        let last = cachedGroups.count - 1
        for delay in [0.03, 0.14, 0.32] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                proxy.scrollTo(last, anchor: .bottom)
            }
        }
    }

    /// 重新收一次分类摘要：只在 task 里调用，body 不直接碰 vision 的计算。
    private func refreshVisionSummaries() {
        var next: [MobileVisionKind: MobileVisionSummary] = [:]
        for kind in MobileVisionKind.allCases {
            next[kind] = vision.summary(kind, library: local)
        }
        visionSummaries = next
    }

    /// 重新扫描：本机重读相册，主机重新索引；不弹窗，跑完只给一条提示。
    private func rescanLibrary() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        local.reload()
        Task {
            await model.refresh()
            await MainActor.run { toast.show("已重新扫描 · 本机与主机") }
        }
    }

    /// 回传提示收成一条胶囊：没有待传内容时完全不占位置。
    private var uploadStrip: some View {
        Button { showUpload = true } label: {
            HStack(spacing: 7) {
                Image(systemName: upload.isRunning ? "arrow.up.circle.fill" : "icloud.and.arrow.up")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.accent)
                Text(uploadSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.text2)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(upload.isRunning ? "\(upload.completed)/\(upload.total)" : "去回传")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.accent)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(theme.accentSoft, in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.bottom, 8)
    }

    private var uploadSubtitle: String {
        if upload.isRunning {
            return "正在回传 · \(upload.currentName)"
        }
        if upload.pendingCount > 0 {
            return "\(upload.pendingCount) 张待回传 · 已同步 \(upload.syncedCount) 张"
        }
        return "全部已回传 · 共 \(upload.syncedCount) 张"
    }

    /// 只授权了部分照片时，给一条能直接去补选的提示。
    private var localAccessBanner: some View {
        Button { local.openSettings() } label: {
            HStack(spacing: 6) {
                Image(systemName: "photo.badge.checkmark")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("本机只授权了部分照片，点这里去补选")
                    .font(.system(size: 10.5))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 9))
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.bottom, 10)
        }
        .buttonStyle(.plain)
    }

    private var toolsRow: some View {
        HStack(spacing: 14) {
            // 时间粒度：官方图库只有文字，靠字重与金色短线区分选中。
            ForEach(TimeScope.allCases, id: \.self) { item in
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { scope = item }
                } label: {
                    VStack(spacing: 3) {
                        Text(item.label)
                            .font(.system(size: 12.5, weight: scope == item ? .semibold : .regular))
                            .foregroundStyle(scope == item ? theme.text : theme.text3)
                        Capsule()
                            .fill(scope == item ? theme.accent : .clear)
                            .frame(width: scope == item ? 14 : 0, height: 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 6)

            sourceSwitch

            if layout == .grid {
                Button {
                    cycleColumns()
                } label: {
                    Image(systemName: gridColumns >= 5 ? "square.grid.3x3.fill" : "square.grid.2x2")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text2)
                        .frame(width: 30, height: 30)
                        .background(theme.surface2, in: RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
            }

            Button {
                layout = layout.next
                toast.show("布局 · \(layout.label)")
            } label: {
                Image(systemName: layout.icon)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.text2)
                    .frame(width: 30, height: 30)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    /// 来源切换：全部 / 本机 / 主机。图库与精选集共用，切换后两边同时生效。
    private var sourceSwitch: some View {
        HStack(spacing: 0) {
            ForEach(LibrarySourceScope.allCases, id: \.self) { item in
                let active = sourceScope == item
                Button {
                    guard !active else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.easeOut(duration: 0.18)) { sourceScope = item }
                } label: {
                    Text(item.label)
                        .font(.system(size: 11, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? theme.bg : theme.text3)
                        .frame(width: 34, height: 24)
                        .background {
                            if active { Capsule().fill(theme.accent) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(theme.surface2))
        .accessibilityLabel("来源 · \(sourceScope.label)")
    }

    /// 3 → 4 → 5 循环，和「图库设置 › 网格列数」共用同一个值。
    private func cycleColumns() {
        let next = gridColumns >= 5 ? 3 : gridColumns + 1
        withAnimation(.easeOut(duration: 0.2)) { gridColumns = next }
    }

    private var aggregationRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // 真回忆：往年今天 / 去年这个月 / 收藏 / 一年的影像。
                ForEach(memories) { memory in
                    Button {
                        memoryTarget = memory
                    } label: {
                        memoryCard(memory)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(MobileVisionKind.allCases) { kind in
                    if let summary = visionSummaries[kind] {
                        Button {
                            visionKind = kind
                        } label: {
                            railCard(kind: kind, summary: summary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .padding(.bottom, 12)
    }

    private func memoryCard(_ memory: MobileMemory) -> some View {
        ZStack(alignment: .bottomLeading) {
            theme.surface3
            if let cover = memory.cover {
                MobileLocalThumb(asset: cover, pixel: 360)
                    .frame(width: 116, height: 72)
                    .clipped()
            }
            LinearGradient(colors: [.clear, Color(red: 0.031, green: 0.039, blue: 0.055).opacity(0.78)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(memory.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(memory.subtitle)
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.74))
                    .lineLimit(1)
            }
            .padding(.leading, 9)
            .padding(.bottom, 6)
            .padding(.trailing, 6)
        }
        .frame(width: 116, height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// 人物 / 场景 / 地点 / 关键词：本机识别跑出来的分组，点开进聚合页。
    private func railCard(kind: MobileVisionKind, summary: MobileVisionSummary) -> some View {
        ZStack(alignment: .bottomLeading) {
            theme.surface3
            if let cover = summary.cover {
                MobileLocalThumb(asset: cover, pixel: 320)
                    .frame(width: 104, height: 66)
                    .clipped()
            }
            LinearGradient(colors: [.clear, Color(red: 0.031, green: 0.039, blue: 0.055).opacity(0.72)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text(summary.count > 0 ? "\(summary.count) 张" : "—")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.74))
            }
            .padding(.leading, 9)
            .padding(.bottom, 6)
        }
        .frame(width: 104, height: 66)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// 合并后的时间线（升序）：只读缓存，数据不变就不重排。
    /// 以前这里是计算属性，滚动时每次 body 刷新都会对 2000+ 张重新排序 + 分组，直接拖慢滑动。
    private var entries: [MobileLibraryEntry] { cachedEntries }

    /// 缓存刷新的触发键：条数 / 本机总数 / 回传状态任一变化才重建。
    private var entriesSignature: String {
        "\(model.assets.count)|\(local.assets.count)|\(local.total)|\(local.namesVersion)|\(upload.pendingCount)|\(upload.completed)"
    }

    /// 主线程重建一次缓存：按来源筛选、排序、按日期分组。
    private func rebuildLibraryCache() {
        let showHost = sourceScope != .local
        let showLocal = sourceScope != .host
        let host = showHost ? model.assets.map(MobileLibraryEntry.host) : []
        let hostIDs = showHost ? Set(model.assets.map(\.id)) : []
        let localItems = !showLocal ? [] : local.assets.compactMap { asset -> MobileLibraryEntry? in
            // 只看本机时不剔除已回传的照片：本机视图要完整。
            if showHost, let hostID = upload.hostID(forLocalID: asset.id), hostIDs.contains(hostID) {
                return nil
            }
            return .local(asset)
        }
        let merged = (host + localItems).sorted { $0.capturedAt < $1.capturedAt }

        var order: [String] = []
        var buckets: [String: [MobileLibraryEntry]] = [:]
        buckets.reserveCapacity(64)
        for entry in merged {
            let label = groupLabel(entry.capturedAt)
            if buckets[label] == nil { order.append(label) }
            buckets[label, default: []].append(entry)
        }
        cachedEntries = merged
        cachedGroups = order.map { ($0, buckets[$0] ?? []) }
    }

    private var showsNotice: Bool {
        if !entries.isEmpty { return false }
        if model.isLoading || local.isLoading { return false }
        return true
    }

    @ViewBuilder
    private var notice: some View {
        if local.access == .denied {
            // 相册被关掉时先说这一条：主机再正常，手机上也看不到本机的照片。
            PhoneEmptyState(icon: "photo.on.rectangle.angled", title: "本机相册没打开",
                            message: "允许访问本机照片后，这里会和 Mac 图库合并显示，点开就能看大图。",
                            actionTitle: "去设置") {
                local.openSettings()
            }
        } else {
            switch model.stage {
            case .unpaired:
                PhoneEmptyState(icon: "wifi.router", title: "还没有照片",
                                message: "本机相册还是空的，也还没连 Mac。连上后两边的照片会按时间排在一起。",
                                actionTitle: "连接主机") { showPairing = true }
            case .failed(let message):
                PhoneEmptyState(icon: "bolt.horizontal.circle", title: "这台 Mac 没回应",
                                message: HostErrorMapper.text(message)
                                    + "\n地址：\(model.host?.endpoint.displayAddress ?? "还没有配对地址")",
                                actionTitle: "重新连接") {
                    Task { await model.refresh() }
                }
            case .pairing:
                PhoneLoadingCard(title: "正在连接主机",
                                 message: "在 Mac 上点「允许」就好，不用输入任何东西。")
            case .ready:
                PhoneEmptyState(icon: "photo.on.rectangle.angled", title: "图库还是空的",
                                message: "已经连上 \(model.host?.hostName ?? "Mac")，但两边都没读到照片。"
                                    + "下拉刷新，或点下面按钮再读一次。",
                                actionTitle: "重新读取") {
                    local.reload()
                    Task { await model.refresh() }
                }
            }
        }
    }

    // MARK: - 分组与网格

    private var gridSpacing: CGFloat { 2 }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: gridSpacing),
              count: max(2, min(gridColumns, 6)))
    }

    /// 缩略图骨架：与正式网格同列数、同间距，加载完不会跳一下。
    private var librarySkeleton: some View {
        LazyVGrid(columns: columns, spacing: gridSpacing) {
            ForEach(0..<18, id: \.self) { _ in
                Rectangle()
                    .fill(theme.surface2)
                    .aspectRatio(1, contentMode: .fit)
            }
        }
        .padding(.horizontal, gridSpacing)
        .padding(.top, 2)
    }

    /// 日期分组：只读缓存，不再每次刷新重算。
    private var grouped: [(title: String, items: [MobileLibraryEntry])] { cachedGroups }

    /// 日期格式器只建一次：`groupLabel` 以前每张照片都 new 一个 DateFormatter，
    /// 2000 张就是 2000 次格式器初始化，分组阶段能占掉大半时间。
    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年 M 月"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()

    private func groupLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        switch scope {
        case .year:
            return "\(calendar.component(.year, from: date))年"
        case .month:
            return Self.monthFormatter.string(from: date)
        case .day, .all:
            if calendar.isDateInToday(date) { return "今天" }
            if calendar.isDateInYesterday(date) { return "昨天" }
            return Self.dayFormatter.string(from: date)
        }
    }

    @ViewBuilder
    private var photoGroups: some View {
        ForEach(Array(grouped.enumerated()), id: \.offset) { index, group in
            Section {
                grid(for: group.items)
                    .padding(.bottom, 16)
                    // 定位锚点必须挂在真实布局的网格上：Section 本身不是可滚动子视图，
                    // 挂在 Section 上的 id 找不到，滚到底会失效。
                    .id(index)
            } header: {
                dayHeader(group.title, count: group.items.count)
            }
        }
    }

    /// 吸顶日期头：只有文字，滚过去时贴住顶部，和官方图库一个意思。
    private func dayHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: scope == .year ? 20 : 13.5,
                              weight: scope == .year ? .bold : .semibold))
                .foregroundStyle(theme.text)
            if scope != .year {
                Text("\(count) 项")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text4)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 12)
        .padding(.bottom, 6)
        // 吸顶日期头用薄材质：照片从后面穿过去时还能透一点，不像一块实心遮罩。
        .background(.ultraThinMaterial)
    }

    @ViewBuilder
    private func grid(for items: [MobileLibraryEntry]) -> some View {
        switch layout {
        case .grid:
            LazyVGrid(columns: columns, spacing: gridSpacing) {
                ForEach(items) { entry in
                    tile(entry)
                        .onTapGesture { tapTile(entry, in: items) }
                        .onAppear { loadMoreIfNeeded(entry) }
                }
            }
            .padding(.horizontal, gridSpacing)
            // 照片主体上左右滑：图库 ⇄ 精选集 ⇄ 搜索。
            .simultaneousGesture(segmentSwipe)
        case .list:
            LazyVStack(spacing: 0) {
                ForEach(items) { entry in
                    listRow(entry)
                        .onTapGesture { tapTile(entry, in: items) }
                        .onAppear { loadMoreIfNeeded(entry) }
                }
            }
            .simultaneousGesture(segmentSwipe)
        }
    }

    private func loadMoreIfNeeded(_ entry: MobileLibraryEntry) {
        guard entry.id == entries.last?.id, !isLoadingMore else { return }
        isLoadingMore = true
        Task {
            await model.loadMore()
            local.loadMore()
            // 给续页留一点时间：最后一张反复出现时不会连环请求。
            try? await Task.sleep(for: .milliseconds(700))
            isLoadingMore = false
        }
    }

    /// 单格缩略图：外层用 Color.clear 撑成正方形，图片自己铺满再裁切。
    /// 直接用 ZStack + aspectRatio 时，还没出图的格子会被邻格带高，网格就歪了。
    private func tile(_ entry: MobileLibraryEntry) -> some View {
        let selected = selection.contains(entry.id)
        return Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                thumb(entry)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    if entry.isVideo && videoBadge {
                        Text(timecode(entry.durationMs))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color(red: 0.031, green: 0.039, blue: 0.055).opacity(0.46),
                                        in: RoundedRectangle(cornerRadius: 5))
                            .padding(6)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .overlay(alignment: .bottomTrailing) {
                if favorites.contains(entry.id) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 2)
                        .padding(6)
                }
            }
            .overlay(alignment: .bottomLeading) {
                // 已回到主机的本机照片：角上留一个云勾，与「还没回传」区分开。
                if let localAsset = entry.localAsset, syncedBadge,
                   upload.syncedIDs.contains(localAsset.id) {
                    Image(systemName: "checkmark.icloud.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45), radius: 2)
                        .padding(6)
                }
            }
            .overlay(alignment: .topTrailing) {
                if selecting {
                    selectionCircle(selected).padding(6)
                }
            }
            .overlay {
                if selected {
                    Color.black.opacity(0.16)
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(theme.accent, lineWidth: 2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: selected ? 6 : 2))
            .animation(.easeOut(duration: 0.18), value: selected)
    }

    /// 网格缩略图的目标像素：按列数与屏幕倍率算，3 列约 440，5 列约 264。
    /// 之前按 2.2 倍算，3 列只取到 320 左右，Retina 上就会发糊。
    private var thumbPixel: CGFloat {
        let width = UIScreen.main.bounds.width
        let count = CGFloat(max(2, min(gridColumns, 6)))
        return min(640, max(240, width / count * UIScreen.main.scale))
    }

    /// 缩略图本体：本机与主机各走各的取图通道。
    @ViewBuilder
    private func thumb(_ entry: MobileLibraryEntry) -> some View {
        if let host = entry.hostAsset, let image = model.thumbnails[host.id] {
            Image(uiImage: image).resizable().scaledToFill()
        } else if let localAsset = entry.localAsset {
            MobileLocalThumb(asset: localAsset, pixel: thumbPixel)
        } else {
            theme.surface2
        }
    }

    private func selectionCircle(_ selected: Bool) -> some View {
        ZStack {
            Circle()
                .fill(selected ? theme.accent : Color(red: 0.031, green: 0.039, blue: 0.055).opacity(0.26))
            Circle().strokeBorder(.white, lineWidth: 1.6)
            if selected {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
            }
        }
        .frame(width: 21, height: 21)
    }

    private func listRow(_ entry: MobileLibraryEntry) -> some View {
        HStack(spacing: 11) {
            ZStack {
                theme.surface2
                if let host = entry.hostAsset {
                    if let image = model.thumbnails[host.id] {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: 44, height: 44).clipped()
                    }
                } else if let localAsset = entry.localAsset {
                    MobileLocalThumb(asset: localAsset, pixel: 140)
                        .frame(width: 44, height: 44).clipped()
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayName)
                    .font(.system(size: 13))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text(listSubtitle(entry))
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
            }
            Spacer(minLength: 8)
            if entry.isVideo {
                Text(timecode(entry.durationMs))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.text3)
            } else if entry.pixelWidth > 0 {
                Text("\(entry.pixelWidth)×\(entry.pixelHeight)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.text4)
            }
            if selection.contains(entry.id) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(theme.accent)
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 55 + PhoneSpacing.page)
        }
    }

    private func listSubtitle(_ entry: MobileLibraryEntry) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: entry.capturedAt)
    }

    private func tapTile(_ entry: MobileLibraryEntry, in items: [MobileLibraryEntry]) {
        if selecting {
            if selection.contains(entry.id) { selection.remove(entry.id) }
            else { selection.insert(entry.id) }
            return
        }
        switch entry {
        case .host(let asset):
            // 主机条目在主机子集里翻页；本机条目走本机查看器，两边各用各的取图通道。
            let hostItems = items.compactMap(\.hostAsset)
            guard let index = hostItems.firstIndex(where: { $0.id == asset.id }) else { return }
            viewerTarget = ViewerTarget(assets: hostItems, index: index)
        case .local(let asset):
            let localItems = items.compactMap(\.localAsset)
            guard let index = localItems.firstIndex(where: { $0.id == asset.id }) else { return }
            localViewer = LocalViewerTarget(assets: localItems, index: index)
        }
    }

    private func timecode(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    // MARK: - 多选

    private var allSelected: Bool {
        !entries.isEmpty && selection.count == entries.count
    }

    private func toggleSelectAll() {
        withAnimation(.easeOut(duration: 0.16)) {
            if allSelected {
                selection.removeAll()
            } else {
                selection = Set(entries.map(\.id))
            }
        }
    }

    // MARK: - 相簿

    private var albumsContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: safeTop + 58)

                // 精选集顶部也放一枚来源切换：本机相簿、主机分类可以只看一边。
                HStack(spacing: 8) {
                    sourceSwitch
                    Text(sourceHint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.bottom, 4)

                if sourceScope != .host, !memories.isEmpty {
                    collectionSection("回忆", detail: "\(memories.count) 段") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(memories) { memory in
                                    Button { memoryTarget = memory } label: {
                                        memoryPosterCard(memory)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, PhoneSpacing.page)
                        }
                    }
                }

                if !recentDays.isEmpty {
                    collectionSection("最近的日子", detail: nil) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(recentDays, id: \.0) { day in
                                    Button {
                                        slideToSegment(.photos)
                                    } label: {
                                        recentDayCard(day.0, items: day.1)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, PhoneSpacing.page)
                        }
                    }
                }

                // 分类全部平铺：人物 / 场景 / 地点都是封面卡，不再藏在列表行里。
                if sourceScope != .host {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                        GridItem(.flexible(), spacing: 10)],
                              spacing: 16) {
                        ForEach(MobileVisionKind.allCases) { kind in
                            if let summary = visionSummaries[kind] {
                                Button {
                                    route.append(.vision(kind))
                                } label: {
                                    categoryTile(title: kind.title,
                                                 count: summary.count,
                                                 cover: summary.cover,
                                                 symbol: kind.symbol)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Button {
                            route.append(.recent)
                        } label: {
                            categoryTile(title: "最近删除", count: 0, cover: nil, symbol: "trash")
                        }
                        .buttonStyle(.plain)
                        Button {
                            route.append(.health)
                        } label: {
                            categoryTile(title: "图库体检", count: 0, cover: nil, symbol: "heart.text.square")
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                    .padding(.top, 14)
                    // 分类磁贴上也认左右滑。
                    .simultaneousGesture(segmentSwipe)
                }

                // 重新扫描是动作，不是分类：做成一条窄按钮。
                Button {
                    rescanLibrary()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                        Text("重新扫描图库")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(theme.accent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 11).fill(theme.accentSoft))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 12)

                // 主机分类：主机下发什么就按组平铺什么（媒体类型 / 更多项目 / 场景…），
                // 点进去直接用同一套主机分页网格，不再藏二级菜单。
                if sourceScope != .local {
                    ForEach(hostCategoryGroups) { group in
                        hostCategorySection(group)
                    }
                    if !hostSceneRows.isEmpty {
                        hostSceneSection
                    }
                }

                // 本机与主机分开两组：哪边的相簿、有没有回传，一眼能看清。
                if sourceScope != .host, !local.albums.isEmpty {
                    collectionSection("本机相簿", detail: "\(local.albums.count) 本") {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                            GridItem(.flexible(), spacing: 12)],
                                  spacing: 16) {
                            ForEach(local.albums) { album in
                                Button { albumTarget = album } label: {
                                    albumCard(album)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, PhoneSpacing.page)
                        .simultaneousGesture(segmentSwipe)
                    }
                }

                if sourceScope != .local, !catalog.albums.isEmpty {
                    collectionSection("主机相簿", detail: "\(hostAlbumCount) 本 · \(model.host?.hostName ?? "Mac")") {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                            GridItem(.flexible(), spacing: 12)],
                                  spacing: 16) {
                            ForEach(catalog.albums) { album in
                                Button { hostAlbumTarget = album } label: {
                                    hostAlbumCard(album)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, PhoneSpacing.page)
                        .simultaneousGesture(segmentSwipe)
                    }
                }

                if local.access == .denied {
                    PhoneEmptyState(icon: "rectangle.stack", title: "本机相册没打开",
                                    message: "允许访问本机照片后，这里会列出系统智能相簿和你自己建的相簿。",
                                    actionTitle: "去设置") {
                        local.openSettings()
                    }
                    .padding(.top, 24)
                } else if local.albums.isEmpty && catalog.albums.isEmpty && memories.isEmpty {
                    PhoneEmptyState(icon: "rectangle.stack", title: "精选集还是空的",
                                    message: "照片进来后，回忆、最近的日子、本机与主机相簿会在这里分组出现。")
                        .padding(.top, 24)
                }

                if upload.pendingCount > 0 || upload.isRunning {
                    uploadStrip
                        .padding(.horizontal, PhoneSpacing.page)
                        .padding(.top, 20)
                }
            }
            .padding(.bottom, 32)
        }
        // 授权状态变化后重跑：第一次进来可能还在系统授权弹窗里，
        // 用户点了「允许」之后要能自动把相簿读出来，而不是停在空态。
        .task(id: local.access) {
            local.loadAlbumsIfNeeded()
            await catalog.load(client: model.client)
            await catalog.loadAlbums(client: model.client)
        }
    }

    /// 顶部那行的小字：告诉用户现在看到的是哪一边、各有多少张。
    private var sourceHint: String {
        switch sourceScope {
        case .all:
            return "本机 \(local.assets.count) · 主机 \(model.total)"
        case .local:
            return "\(local.assets.count) 张 · 只在本机"
        case .host:
            return "\(model.total) 张 · 来自 \(model.host?.hostName ?? "主机")"
        }
    }

    /// 主机分类分组：去掉上面已经有的入口，剩下的按主机给的顺序平铺。
    private var hostCategoryGroups: [HostCategoryGroupRows] {
        catalog.sidebarGroups().compactMap { group in
            let rows = group.rows.filter { row in
                switch row.section {
                case .allPhotos, .albums, .collections, .memories, .recent, .health,
                     .librarySettings, .people, .places, .keywords, .scenes:
                    return false
                default:
                    return row.scope != nil
                }
            }
            return rows.isEmpty
                ? nil
                : HostCategoryGroupRows(id: group.id, title: group.title, rows: rows)
        }
    }

    private var hostSceneRows: [HostCategoryRow] { catalog.sceneRows() }

    private func hostCategorySection(_ group: HostCategoryGroupRows) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(group.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.text3)
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 20)
            hostCategoryCard(group.rows)
        }
    }

    private var hostSceneSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("场景")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.text3)
                Text("主机识别 · \(hostSceneRows.count) 类")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.top, 20)
            hostCategoryCard(hostSceneRows)
        }
    }

    private func hostCategoryCard(_ rows: [HostCategoryRow]) -> some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                hostCategoryLink(row)
                if row.id != rows.last?.id {
                    Rectangle()
                        .fill(theme.line)
                        .frame(height: 0.5)
                        .padding(.leading, 52)
                }
            }
        }
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14).stroke(theme.line, lineWidth: 0.5)
        }
        .padding(.horizontal, PhoneSpacing.page)
        // 主机分类卡片上也能左右滑。
        .simultaneousGesture(segmentSwipe)
    }

    @ViewBuilder
    private func hostCategoryLink(_ row: HostCategoryRow) -> some View {
        if let scope = row.scope {
            NavigationLink {
                HostScopedLibraryView(model: model,
                                      scopeKey: scope,
                                      title: row.title,
                                      search: "",
                                      onOpen: { _ in },
                                      onOpenList: { assets, index in
                                          viewerTarget = ViewerTarget(assets: assets, index: index)
                                      })
                .navigationTitle(row.title)
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                hostCategoryLabel(row)
            }
            .buttonStyle(.plain)
        } else {
            hostCategoryLabel(row)
        }
    }

    private func hostCategoryLabel(_ row: HostCategoryRow) -> some View {
        HStack(spacing: 11) {
            Image(systemName: row.icon)
                .font(.system(size: 13.5))
                .foregroundStyle(theme.accent)
                .frame(width: 24, height: 24)
            Text(row.title)
                .font(.system(size: 14))
                .foregroundStyle(theme.text)
            Spacer(minLength: 6)
            if let count = row.count {
                Text("\(count)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(theme.text4)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(theme.text4)
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .contentShape(Rectangle())
    }

    /// 精选集里的分类卡：封面 + 名称 + 数量，直接平铺，不藏在行里。
    private func categoryTile(title: String,
                              count: Int,
                              cover: MobileLocalAsset?,
                              symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    ZStack {
                        theme.surface3
                        if let cover {
                            MobileLocalThumb(asset: cover, pixel: 400)
                        } else {
                            Image(systemName: symbol)
                                .font(.system(size: 26, weight: .light))
                                .foregroundStyle(theme.text4)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12).stroke(theme.line, lineWidth: 0.5)
                }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
                Spacer(minLength: 0)
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.text4)
                }
            }
            .padding(.horizontal, 2)
        }
    }

    /// 精选集里的一行入口：图标 + 标题 + 说明 + 右侧箭头，和系统相册一致。
    private func collectionRow(icon: String,
                               title: String,
                               subtitle: String,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.text2)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(theme.text)
                    Text(subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.text4)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(theme.surface2))
            }
            .padding(.horizontal, PhoneSpacing.page)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.line)
                .frame(height: 0.5)
                .padding(.leading, PhoneSpacing.page + 36)
        }
    }

    private func collectionSection<Content: View>(_ title: String,
                                                  detail: String?,
                                                  @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(theme.text)
                if let detail {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, PhoneSpacing.page)
            content()
        }
        .padding(.top, 18)
    }

    private var hostAlbumCount: Int {
        catalog.albums.filter { !$0.isFolder }.count
    }

    /// 最近几天：从最新往回取六段，点一下回到图库。
    private var recentDays: [(String, [MobileLibraryEntry])] {
        Array(grouped.suffix(6).reversed())
    }

    private func memoryPosterCard(_ memory: MobileMemory) -> some View {
        ZStack(alignment: .bottomLeading) {
            if let cover = memory.cover {
                MobileLocalThumb(asset: cover, pixel: 320)
                    .frame(width: 132, height: 168)
                    .clipped()
            } else {
                theme.surface3.frame(width: 132, height: 168)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.66)],
                           startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(memory.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(memory.subtitle)
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.76))
                    .lineLimit(1)
            }
            .padding(9)
        }
        .frame(width: 132, height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func recentDayCard(_ title: String, items: [MobileLibraryEntry]) -> some View {
        ZStack(alignment: .bottomLeading) {
            if let first = items.first {
                thumb(first)
                    .frame(width: 116, height: 148)
                    .clipped()
            } else {
                theme.surface3.frame(width: 116, height: 148)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.62)],
                           startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(items.count) 项")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.74))
            }
            .padding(8)
        }
        .frame(width: 116, height: 148)
        .clipShape(RoundedRectangle(cornerRadius: 13))
    }

    /// 主机相簿卡片：封面 + 名称 + 数量。
    private func hostAlbumCard(_ album: HostAlbumNode) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    HostAlbumThumb(client: model.client, coverID: album.coverID,
                                   isFolder: album.isFolder)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12).stroke(theme.line, lineWidth: 0.5)
                }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(album.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(album.count)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.text4)
            }
        }
    }

    private func albumCard(_ album: MobileLocalAlbum) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            AlbumMosaic(album: album)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12).stroke(theme.line, lineWidth: 0.5)
                }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(album.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("\(album.count)")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: - 搜索

    private var searchContent: some View {
        VStack(spacing: 0) {
            // 搜索页不折叠标题，这里直接让出状态栏 + 顶栏的高度。
            Color.clear.frame(height: safeTop + 58)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15)).foregroundStyle(theme.text3)
                TextField("照片、人物、地点、相簿", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { searchHistory.record(searchText) }
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(theme.text4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(theme.surface2, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.bottom, 12)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(SearchScope.allCases, id: \.self) { item in
                        PhoneChip(text: item.label, selected: searchScope == item) {
                            searchScope = item
                        }
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
            .padding(.bottom, 12)

            ScrollView {
                if searchText.isEmpty {
                    recentSearches
                } else if searchResults.isEmpty {
                    PhoneEmptyState(icon: "magnifyingglass", title: "没有匹配",
                                    message: "换个关键词，或切换搜索范围。")
                        .padding(.top, 30)
                } else {
                    searchResultGrid
                }
            }
            // 搜索结果区上左右滑：搜索 ⇄ 图库 / 精选集。
            .simultaneousGesture(segmentSwipe)
        }
    }

    private var recentSearches: some View {
        VStack(alignment: .leading, spacing: 14) {
            if searchHistory.words.isEmpty {
                Text("试试这些").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.text4)
                FlowChips(items: hotWords) { word in
                    searchText = word
                    searchHistory.record(word)
                }
            } else {
                RecentSearchChips(words: searchHistory.words,
                                  onPick: { word in
                                      searchText = word
                                      searchHistory.record(word)
                                  },
                                  onDelete: { searchHistory.remove($0) },
                                  onClear: { searchHistory.clear() })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 8)
    }

    private var searchResults: [MobileLibraryEntry] {
        let keyword = searchText.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return [] }
        guard searchScope == .all || searchScope == .photos else { return [] }
        return entries.filter { $0.displayName.localizedCaseInsensitiveContains(keyword) }
    }

    private var searchResultGrid: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("搜索「\(searchText)」").font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.text2)
                Text("\(searchResults.count) 项").font(.system(size: 11)).foregroundStyle(theme.text4)
                Spacer()
            }
            .padding(.horizontal, PhoneSpacing.page)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                ForEach(searchResults.prefix(60)) { entry in
                    tile(entry)
                        .onTapGesture {
                            // 点开了搜索结果，说明这次关键词有用，记进最近搜索。
                            searchHistory.record(searchText)
                            tapTile(entry, in: searchResults)
                        }
                }
            }
            .padding(.horizontal, 3)
            .padding(.bottom, 24)
        }
    }

    // MARK: - 图库菜单

    private var libraryMenu: some View {
        PhoneSheet(title: "图库", subtitle: "本机相册 + 主机镜像 · 合并显示") {
            if model.isOnline {
                PhoneSheetRow(icon: "sparkles", title: "问 AI", subtitle: "基于当前图库回答 · 跑在主机上") {
                    activeSheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { onAskAI() }
                }
            }
            PhoneSheetRow(icon: "square.grid.2x2",
                          title: "全部分类",
                          subtitle: "截屏、值得重看、重复项目、微信与场景",
                          value: "\(model.total) 项") {
                openSheet(.categories)
            }
            PhoneSheetRow(icon: "trash",
                          title: "最近删除",
                          subtitle: "30 天内可恢复",
                          value: "\(local.trashCount) 项") {
                openSheet(.recent)
            }
            PhoneSheetRow(icon: "checkmark.seal",
                          title: "图库体检",
                          subtitle: "重复、缺日期地点、截图与大视频",
                          value: "本机") {
                openSheet(.health)
            }
            PhoneSheetRow(icon: "lock.shield", title: "保险库", subtitle: "Face ID 隐藏相册（待接入）", value: "—") {
                toast.show("保险库还在规划")
            }
            PhoneSheetRow(icon: "arrow.triangle.2.circlepath", title: "重新扫描图库", subtitle: "让主机重新索引一次") {
                Task { await model.refresh() }
                toast.show("正在重新扫描 · \(model.total) 项")
            }
            PhoneSheetRow(icon: "gearshape", title: "图库设置", subtitle: "网格、角标与本机信息") {
                openSheet(.settings)
            }
            PhoneSheetRow(icon: "wifi.router", title: "连接 Mac", subtitle: "当前：\(model.host?.hostName ?? "未配对")") {
                showPairing = true
            }
        }
    }
}

/// 主机相簿 / 文件夹的封面：取一张缩略图，取不到就留底色或文件夹图标。
private struct HostAlbumThumb: View {
    let client: HostClient?
    let coverID: String?
    let isFolder: Bool

    @State private var image: Image?

    var body: some View {
        ZStack {
            MobileTokens.Color.surface2
            if let image {
                GeometryReader { geo in
                    image.resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            } else {
                Image(systemName: isFolder ? "folder" : "rectangle.stack")
                    .font(.system(size: 20))
                    .foregroundStyle(MobileTokens.Color.text4)
            }
        }
        .task(id: coverID) {
            guard let coverID, let client else { return }
            if let data = try? await client.thumbnail(id: coverID, pixel: 320),
               let decoded = MobileImage.decode(data) {
                image = decoded
            }
        }
    }
}

/// 相簿封面：2×2 拼图，不足四张时留底色。
private struct AlbumMosaic: View {
    let album: MobileLocalAlbum
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        GeometryReader { geo in
            let gap: CGFloat = 1
            let cell = max((geo.size.width - gap) / 2, 1)
            ZStack {
                theme.surface3
                HStack(spacing: gap) {
                    VStack(spacing: gap) {
                        tile(0, size: cell)
                        tile(2, size: cell)
                    }
                    VStack(spacing: gap) {
                        tile(1, size: cell)
                        tile(3, size: cell)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func tile(_ index: Int, size: CGFloat) -> some View {
        if album.preview.indices.contains(index) {
            MobileLocalThumb(asset: album.preview[index], pixel: 260)
                .frame(width: size, height: size)
                .clipped()
        } else {
            theme.surface2.frame(width: size, height: size)
        }
    }
}

/// 每条结果的照片网格复用：搜索里没有分组头。
private struct ViewerTarget: Identifiable {
    let id = UUID()
    let assets: [HostAssetSummary]
    let index: Int
}

/// 本机相册的查看器入口：只带本机条目，翻页时不需要向主机取图。
private struct LocalViewerTarget: Identifiable {
    let id = UUID()
    let assets: [MobileLocalAsset]
    let index: Int
}
#endif