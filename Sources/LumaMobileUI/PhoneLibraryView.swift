#if os(iOS)
import SwiftUI
import LumaMobileKit
import LumaDomain
import LumaRemoteClient

enum LibrarySegment: String, CaseIterable { case photos, albums, search
    var label: String {
        switch self { case .photos: return "照片"; case .albums: return "相簿"; case .search: return "搜索" }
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
    @AppStorage(SettingsKeys.mobileLibraryColumns) private var gridColumns = 3
    @AppStorage(SettingsKeys.mobileLibraryVideoBadge) private var videoBadge = true
    @AppStorage(SettingsKeys.mobileLibrarySyncedBadge) private var syncedBadge = true
    @State private var searchText = ""
    /// 搜过的关键词落盘：下次进搜索页还看得见。
    @State private var searchHistory = MobileSearchHistory.shared
    @State private var searchScope: SearchScope = .all
    /// 主机相簿目录：数量与封面由主机下发，和 iPad 同一份。
    @State private var catalog = HostLibraryCatalog.shared
    @State private var hostAlbumTarget: HostAlbumNode?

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

    var body: some View {
        VStack(spacing: 0) {
            topBar
            content
                // 照片 / 相簿 / 搜索之间淡入淡出，和分段控件的下划线同步。
                .animation(.easeOut(duration: 0.2), value: segment)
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
            await vision.indexIfNeeded(library: local)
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

    // MARK: - 头部

    /// 顶部只留一行：分段 + 右侧动作。原来那块「图库 / 相簿 + 副标题」占两行高度，
    /// 内容和底部栏之间也就多出一截空档，这里整块收掉。
    private var topBar: some View {
        HStack(spacing: 8) {
            PhoneSegmented(items: LibrarySegment.allCases, label: { $0.label }, selection: $segment)

            if segment == .photos {
                if selecting {
                    Button(allSelected ? "取消全选" : "全选") { toggleSelectAll() }
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text2)
                        .fixedSize()
                    Button("完成") {
                        withAnimation(.easeOut(duration: 0.18)) {
                            selecting = false
                            selection.removeAll()
                        }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .fixedSize()
                } else {
                    Button("选择") {
                        withAnimation(.easeOut(duration: 0.18)) { selecting = true }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .fixedSize()
                }
            }

            // AI 收进「⋯」：顶部只留 选择 + 更多，和官方图库一样干净。
            PhoneCircleButton(systemImage: "ellipsis") { activeSheet = .menu }
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 2)
        .padding(.bottom, 6)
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
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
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
                    let summary = vision.summary(kind, library: local)
                    Button {
                        visionKind = kind
                    } label: {
                        railCard(kind: kind, summary: summary)
                    }
                    .buttonStyle(.plain)
                }
                Button { activeSheet = .menu } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "ellipsis").font(.system(size: 15))
                        Text("更多").font(.system(size: 10))
                    }
                    .foregroundStyle(theme.text3)
                    .frame(width: 66, height: 66)
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(theme.line2, style: StrokeStyle(lineWidth: 0.5, dash: [4, 3]))
                    }
                }
                .buttonStyle(.plain)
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

    /// 本机相册 + 主机镜像合并后的时间线：两边按拍摄时间混排。
    /// 已经回传、且主机这一页能看到同一条的，以主机为准，避免同一张出现两次。
    private var entries: [MobileLibraryEntry] {
        let host = model.assets.map(MobileLibraryEntry.host)
        let hostIDs = Set(model.assets.map(\.id))
        let localItems = local.assets.compactMap { asset -> MobileLibraryEntry? in
            if let hostID = upload.hostID(forLocalID: asset.id), hostIDs.contains(hostID) {
                return nil
            }
            return .local(asset)
        }
        return (host + localItems).sorted { $0.capturedAt > $1.capturedAt }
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

    private var grouped: [(title: String, items: [MobileLibraryEntry])] {
        var order: [String] = []
        var buckets: [String: [MobileLibraryEntry]] = [:]
        for entry in entries {
            let label = groupLabel(entry.capturedAt)
            if buckets[label] == nil { order.append(label) }
            buckets[label, default: []].append(entry)
        }
        return order.map { ($0, buckets[$0] ?? []) }
    }

    private func groupLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        switch scope {
        case .year:
            return "\(calendar.component(.year, from: date))年"
        case .month:
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "yyyy年 M 月"
            return f.string(from: date)
        case .day, .all:
            if calendar.isDateInToday(date) { return "今天" }
            if calendar.isDateInYesterday(date) { return "昨天" }
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "M月d日 EEEE"
            return f.string(from: date)
        }
    }

    @ViewBuilder
    private var photoGroups: some View {
        ForEach(Array(grouped.enumerated()), id: \.offset) { _, group in
            Section {
                grid(for: group.items)
                    .padding(.bottom, 16)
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
        .background(theme.bg)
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
        case .list:
            LazyVStack(spacing: 0) {
                ForEach(items) { entry in
                    listRow(entry)
                        .onTapGesture { tapTile(entry, in: items) }
                        .onAppear { loadMoreIfNeeded(entry) }
                }
            }
        }
    }

    private func loadMoreIfNeeded(_ entry: MobileLibraryEntry) {
        guard entry.id == entries.last?.id else { return }
        // 两边各自还有下一页：到底了一起续上。
        Task { await model.loadMore() }
        local.loadMore()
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

    /// 缩略图本体：本机与主机各走各的取图通道。
    @ViewBuilder
    private func thumb(_ entry: MobileLibraryEntry) -> some View {
        if let host = entry.hostAsset, let image = model.thumbnails[host.id] {
            Image(uiImage: image).resizable().scaledToFill()
        } else if let localAsset = entry.localAsset {
            MobileLocalThumb(asset: localAsset, pixel: 400)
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
            if model.stage == .ready && !catalog.albums.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 5) {
                        Text("主机相簿")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(theme.text)
                        Text("\(catalog.albums.filter { !$0.isFolder }.count)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(theme.text4)
                        Spacer()
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                        GridItem(.flexible(), spacing: 12)], spacing: 14) {
                        ForEach(catalog.albums) { album in
                            Button { hostAlbumTarget = album } label: {
                                hostAlbumCard(album)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 8)
                .padding(.bottom, 6)
            }
            if local.access == .denied {
                PhoneEmptyState(icon: "rectangle.stack", title: "本机相册没打开",
                                message: "允许访问本机照片后，这里会列出系统智能相簿和你自己建的相簿。",
                                actionTitle: "去设置") {
                    local.openSettings()
                }
                .padding(.top, 40)
            } else if local.isLoadingAlbums && local.albums.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                          spacing: 16) {
                    ForEach(0..<6, id: \.self) { _ in
                        PhoneSkeleton(corner: 12)
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 12)
            } else if local.albums.isEmpty && catalog.albums.isEmpty {
                PhoneEmptyState(icon: "rectangle.stack", title: "本机还没有相簿",
                                message: "系统会自动整理「最近项目 / 视频 / 截屏」等相簿，你自己建的也会出现在这里。")
                    .padding(.top, 40)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                                    GridItem(.flexible(), spacing: 12)],
                          spacing: 16) {
                    ForEach(local.albums) { album in
                        Button {
                            albumTarget = album
                        } label: {
                            albumCard(album)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
        }
        // 授权状态变化后重跑：第一次进来可能还在系统授权弹窗里，
        // 用户点了「允许」之后要能自动把相簿读出来，而不是停在空态。
        .task(id: local.access) {
            local.loadAlbumsIfNeeded()
            await catalog.loadAlbums(client: model.client)
        }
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