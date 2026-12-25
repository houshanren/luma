#if os(iOS)
import SwiftUI
import LumaDomain
import LumaDesign
import LumaGrid
import LumaMobileKit
import LumaRemoteClient
import LumaSourceKit

/// iPad 端：左侧 218pt 导航栏 + 顶栏工具 + 内容区（图库四列 / 影院带 392pt 详情栏）。
///
/// 结构对齐 `docs/design/ui/luma-ipad-prototype`，与 iPhone 的底部 Tab 布局刻意不同：
/// 平板靠「侧栏 + 详情栏」承载层级，手机靠「Tab + 弹层」承载。
public struct PadRootView: View {
    @State private var model: MobileHostModel
    @State private var section: PadSection = .allPhotos
    @State private var search = ""
    @State private var scope: LibraryScope = .all
    @State private var listLayout = false
    /// 影院分类：和侧栏「影院分类」一一对应，切换时只换内容区，不换一级导航。
    @State private var cinemaCategory: PadCinemaCategory = .recommend
    @State private var viewing: PadViewerTarget?
    @State private var showMe = false
    /// 回传：和 iPhone 图库顶部是同一个面板。
    @State private var showUpload = false
    /// 助手光幕：和 iPhone 同一套 `PhoneAILayer`，只是入口从光球换成顶栏按钮。
    @State private var aiOpen = false
    @State private var aiSeed: String?

    /// 影院详情与播放都复用 iPhone 那一套环境：主题、Toast、全局播放器。
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SettingsKeys.mobileAppearance) private var appearanceRaw = PhoneAppearance.light.rawValue
    /// 夜览：和 iPhone 共用同一个键，压一层暖色。
    @AppStorage(SettingsKeys.mobileNight) private var nightMode = false
    @State private var toast = PhoneToast()
    @State private var playback = MobilePlaybackCenter()
    /// 侧栏分类计数：与 Mac 侧栏同一份口径。
    @State private var catalog = HostLibraryCatalog.shared

    private var theme: PhoneTheme {
        PhoneTheme.resolve(PhoneAppearance(rawValue: appearanceRaw) ?? .light, system: colorScheme)
    }

    /// 外观设置与 iPhone 共用同一个 `@AppStorage` 键：两端改一处，另一处也跟着变。
    private var appearanceBinding: Binding<PhoneAppearance> {
        Binding(get: { PhoneAppearance(rawValue: appearanceRaw) ?? .light },
                set: { appearanceRaw = $0.rawValue })
    }

    public init(model: MobileHostModel) {
        _model = State(initialValue: model)
        #if DEBUG
        // 截图用：SIMCTL_CHILD_LUMA_DEV_PAD_SECTION=cinema / networkCinema / memories / health …
        if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_PAD_SECTION"],
           let hit = PadSection(rawValue: raw) {
            _section = State(initialValue: hit)
        }
        // 旧钩子兼容：ORGANIZE=memories / recent / health / settings
        if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_PAD_ORGANIZE"] {
            let mapped: PadSection? = switch raw {
            case "memories": .memories
            case "recent": .recent
            case "health": .health
            case "settings": .librarySettings
            default: nil
            }
            if let mapped { _section = State(initialValue: mapped) }
        }
        // 截图用：SIMCTL_CHILD_LUMA_DEV_PAD_ME=1 直接打开「我的」设置
        if ProcessInfo.processInfo.environment["LUMA_DEV_PAD_ME"] == "1" {
            _showMe = State(initialValue: true)
        }
        // 截图用：SIMCTL_CHILD_LUMA_DEV_PAD_CINEMA=recommend / short / movie …
        if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_PAD_CINEMA"],
           let hit = PadCinemaCategory(rawValue: raw) {
            _cinemaCategory = State(initialValue: hit)
            _section = State(initialValue: .networkCinema)
        }
        // 截图用：SIMCTL_CHILD_LUMA_DEV_PAD_AI=1 直接展开助手光幕
        if ProcessInfo.processInfo.environment["LUMA_DEV_PAD_AI"] == "1" {
            _aiOpen = State(initialValue: true)
        }
        #endif
    }

    public var body: some View {
        GeometryReader { proxy in
            // 断点按「可用宽度」判定，不按设备 idiom：Stage Manager 窄窗也不会破版。
            let compactSidebar = proxy.size.width < 760
            HStack(spacing: 0) {
                sidebar(compact: compactSidebar)
                Rectangle().fill(MobileTokens.Color.line).frame(width: 0.5)
                VStack(spacing: 0) {
                    toolbar
                    Rectangle().fill(MobileTokens.Color.line).frame(height: 0.5)
                    mainArea
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // 「我的」不弹窗：设置贴着右侧滑出，内容区自然被挤到左边，
                // 和原型里的 mePanel 一致，也不打断正在看的页面。
                if showMe {
                    Rectangle().fill(MobileTokens.Color.line).frame(width: 0.5)
                    mePanel(width: proxy.size.width < 1000 ? 350 : 410)
                        .transition(.move(edge: .trailing))
                }
            }
            // 助手光幕盖在整个右半区之上：和 iPhone 一样，打开时知道自己从哪一页来。
            if aiOpen {
                PhoneAILayer(model: model, context: aiContext, seed: aiSeed) {
                    aiOpen = false
                }
                .transition(.opacity)
            }
            // 夜览：暖色压一层，降低晚上看片的刺激（与 iPhone 同一档强度）。
            if nightMode {
                Color(red: 1.0, green: 0.63, blue: 0.24)
                    .opacity(0.10)
                    .blendMode(.softLight)
                    .allowsHitTesting(false)
            }
            if let message = toast.message {
                PhoneToastView(message: message)
                    .padding(.bottom, 40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(MobileTokens.Color.bg)
        .environment(\.phoneTheme, theme)
        .environment(toast)
        .environment(playback)
        .animation(.easeOut(duration: 0.22), value: toast.message)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: aiOpen)
        .animation(.easeOut(duration: 0.24), value: showMe)
        // 播放器占单独一层窗口：和 iPhone 同一套呈现方式，横屏与画中画都能用。
        .onChange(of: playback.target?.id, initial: true) { _, _ in
            if playback.target != nil {
                PlayerWindowPresenter.shared.show(center: playback, client: model.client)
            }
        }
        .task {
            model.restore()
            MobileSourceStore.shared.importDocumentsIfNeeded()
            // 启动即预热电视：等用户点「电视」时，频道墙与节目单已经在后台备好。
            PadTVFeed.shared.prepare(playlists: MobileSourceStore.shared.television)
            // 分类计数：进入图库前就拿到，侧栏角标不闪烁。
            await catalog.load(client: model.client)
            // 主屏幕 / 锁屏小组件：iPad 与 iPhone 共用同一份快照。
            MobileWidgetFeedScheduler.start(model: model)
        }
        .onChange(of: model.stage) { _, stage in
            guard stage == .ready else { return }
            Task { await catalog.load(client: model.client, force: true) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            MobileWidgetFeedScheduler.refresh(model: model, after: 8)
        }
        .onChange(of: section) { _, _ in
            MobileWidgetFeedScheduler.refresh(model: model, after: 12)
        }
        // 主机版本对不上时给一句可读提示，与 iPhone 同一份文案（`HostCompatibility`）。
        .onChange(of: model.notice?.id) { _, _ in
            guard let text = model.notice?.text else { return }
            toast.show(text)
        }
        // 主机收起了某个能力：当前页落在一个已经消失的一级导航上时回到图库。
        .onChange(of: visiblePrimary) { _, items in
            guard !items.contains(primary) else { return }
            section = .allPhotos
        }
        .onOpenURL { url in
            handleWidgetURL(url)
        }
        .sheet(isPresented: $showUpload) {
            PhoneUploadSheet(model: model)
                .environment(\.phoneTheme, theme)
        }
        .fullScreenCover(item: $viewing) { target in
            PadAssetViewer(assets: target.assets, startIndex: target.index, client: model.client)
                // 全屏查看器是新的一层 host：主题、Toast、播放器都要再注入一次。
                .environment(\.phoneTheme, theme)
                .environment(toast)
                .environment(playback)
        }
    }

    /// 小组件点击：luma://gallery / cinema / tv / resource 落到对应的侧栏页。
    private func handleWidgetURL(_ url: URL) {
        guard url.scheme?.lowercased() == "luma" else { return }
        let target: PadSection
        switch (url.host ?? "").lowercased() {
        case "gallery", "library", "photos": target = .allPhotos
        case "cinema", "movie", "movies": target = .cinema
        case "tv", "live": target = .tv
        case "resource", "resources", "catalog": target = .networkResource
        default: return
        }
        section = target
    }

    /// 内容区外壳：资源 / 网络影院 / 直播源自带导航栈（站内二级页要 push），
    /// 其余页面共用外层这一层，用来承载「整理」四页与本机相簿详情。
    @ViewBuilder
    private var mainArea: some View {
        switch section {
        case .networkResource, .networkCinema, .tvSources:
            content
        default:
            // 其余页面共用一个导航栈：相簿详情从这里 push。
            NavigationStack {
                content
            }
        }
    }

    /// 助手光幕的上下文：看什么就聊什么，和 iPhone 的五个 Tab 一一对应。
    private var aiContext: PhoneTab {
        switch section {
        case .allPhotos, .videos, .albums, .people, .places, .scenes, .keywords, .favorites,
             .collections, .revisit, .duplicates, .ocr,
             .memories, .recent, .health, .librarySettings,
             .screenshots, .portraits, .edited, .recentViewed, .recentSaved, .hidden, .imports,
             .wechatAll, .wechatChatImages, .wechatChatVideos, .wechatMoments, .wechatFavorites,
             .wechatThumbs, .wechatCovers:
            return .library
        case .tv, .tvSources:
            return .tv
        case .cinema, .cloudCinema, .networkCinema:
            return .cinema
        case .networkResource, .skills:
            return .resource
        }
    }

    private func openAssistant(seed: String? = nil) {
        aiSeed = seed
        aiOpen = true
    }

    /// 单张打开：分类页之外的地方（收藏卡片、影院卡片）只拿到一个条目。
    private func showViewer(_ asset: HostAssetSummary) {
        viewing = PadViewerTarget(assets: [asset], index: 0)
    }

    /// 整组打开：网格里点哪张，查看器就从哪张开始左右翻。
    private func showViewer(_ assets: [HostAssetSummary], _ index: Int) {
        guard !assets.isEmpty else { return }
        viewing = PadViewerTarget(assets: assets, index: min(max(0, index), assets.count - 1))
    }

    /// 右侧设置面板：直接把 iPhone 的整套「我的」嵌进来，不另做一份。
    private func mePanel(width: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("我的")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.text)
                Spacer()
                Button {
                    withAnimation(.easeOut(duration: 0.24)) { showMe = false }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.text3)
                        .frame(width: 26, height: 26)
                        .background(theme.surface2, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .frame(height: 46)
            .background(theme.bg)
            Rectangle().fill(MobileTokens.Color.line).frame(height: 0.5)
            PhoneMeView(model: model, appearance: appearanceBinding, onOpenTV: { playlist in
                UserDefaults.standard.set(playlist.id.uuidString, forKey: SettingsKeys.mobileTVSource)
                section = .tv
                withAnimation(.easeOut(duration: 0.24)) { showMe = false }
            })
        }
        .frame(width: width)
        .background(theme.bg)
    }

    // MARK: - 侧栏

    /// 当前主功能区：由选中的二级项反推。
    private var primary: PadPrimary {
        PadPrimary.allCases.first { $0.sections.contains(section) } ?? .library
    }

    /// 主机关掉的能力连一级导航都不出现。没连上主机时 `hostEnables` 一律为 true，入口不变。
    private var visiblePrimary: [PadPrimary] {
        PadPrimary.allCases.filter { item in
            switch item {
            case .library: return model.hostEnables(.library)
            case .tv: return model.hostEnables(.television)
            case .cinema: return model.hostEnables(.cinema)
            case .resource: return model.hostEnables(.catalog)
            }
        }
    }

    private func sidebar(compact: Bool) -> some View {
        let groups = secondaryRows()
        return VStack(alignment: .leading, spacing: 0) {
            brand(compact: compact)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if !compact {
                            Text("浏览")
                                .font(.system(size: 11, weight: .semibold))
                                .kerning(1.4)
                                .foregroundStyle(MobileTokens.Color.text4)
                                .padding(.top, 8)
                                .padding(.bottom, 6)
                                .padding(.horizontal, 12)
                        }
                        ForEach(visiblePrimary) { item in
                            primaryRow(item, compact: compact)
                        }
                        // 二级切换：跟随当前功能区；窄窗收成图标，但入口不消失。
                        if !groups.isEmpty {
                            if compact {
                                Rectangle()
                                    .fill(MobileTokens.Color.line)
                                    .frame(height: 0.5)
                                    .padding(.vertical, 6)
                                ForEach(groups.flatMap(\.rows)) { row in
                                    secondaryRow(row, compact: true)
                                        .id(row.section.id)
                                }
                                if primary == .cinema {
                                    ForEach(PadCinemaCategory.allCases) { item in
                                        cinemaCategoryRow(item, compact: true)
                                    }
                                }
                            } else {
                                ForEach(groups) { group in
                                    Text(group.title)
                                        .font(.system(size: 11, weight: .semibold))
                                        .kerning(1.4)
                                        .foregroundStyle(MobileTokens.Color.text4)
                                        .padding(.top, 8)
                                        .padding(.bottom, 6)
                                        .padding(.horizontal, 12)
                                    ForEach(group.rows) { row in
                                        secondaryRow(row, compact: false)
                                            .id(row.section.id)
                                    }
                                }
                                // 影院：14 个分类全列，不再收进「全部」。
                                if primary == .cinema {
                                    Text("影院分类")
                                        .font(.system(size: 11, weight: .semibold))
                                        .kerning(1.4)
                                        .foregroundStyle(MobileTokens.Color.text4)
                                        .padding(.top, 8)
                                        .padding(.bottom, 6)
                                        .padding(.horizontal, 12)
                                    ForEach(PadCinemaCategory.allCases) { item in
                                        cinemaCategoryRow(item, compact: false)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, compact ? 6 : 10)
                }
                // 分组变长后（30 项），选中项可能在折叠区外：切换时把它滚进视野。
                .onChange(of: section) { _, value in
                    withAnimation(.easeOut(duration: 0.2)) {
                        proxy.scrollTo(value.id, anchor: .center)
                    }
                }
            }
            sideFooter(compact: compact)
        }
        .frame(width: compact ? 64 : 228)
        .background(MobileTokens.Color.bg)
    }

    private func brand(compact: Bool) -> some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8)
                .fill(LinearGradient(colors: [MobileTokens.Color.accent, Color(red: 0.48, green: 0.36, blue: 1)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 28, height: 28)
                .overlay(Image(systemName: "camera.aperture")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white))
            if !compact {
                VStack(alignment: .leading, spacing: 1) {
                    Text("拾光 Luma").font(.system(size: 13.5, weight: .semibold))
                    Text("iPad · 只读镜像").font(.system(size: 10).weight(.medium)).foregroundStyle(MobileTokens.Color.text4)
                }
            }
        }
        .padding(.horizontal, compact ? 19 : 17)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func primaryRow(_ item: PadPrimary, compact: Bool) -> some View {
        let active = primary == item
        return Button {
            withAnimation(.easeOut(duration: 0.18)) { showMe = false }
            if let first = item.sections.first { section = first }
            search = ""
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.icon)
                    .font(.system(size: 13.5, weight: .medium))
                    .frame(width: 18)
                if !compact {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    Spacer(minLength: 4)
                }
            }
            .foregroundStyle(active ? MobileTokens.Color.accent : MobileTokens.Color.text2)
            .padding(.horizontal, compact ? 6 : 10)
            .frame(height: 30)
            .frame(maxWidth: compact ? .infinity : nil, alignment: .leading)
            .background(active ? MobileTokens.Color.accentSoft : .clear,
                        in: RoundedRectangle(cornerRadius: 9))
            .overlay(alignment: .leading) {
                if active && !compact {
                    Capsule()
                        .fill(MobileTokens.Color.accent)
                        .frame(width: 2.5, height: 16)
                        .offset(x: 2.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 3)
    }

    /// 二级切换：跟当前功能区走，选中态用浅底 + 左侧圆点，和原型一致。
    /// 标题 / 图标 / 计数都取主机目录（旧主机时退回本地清单）。
    private func secondaryRow(_ row: HostCategoryRow, compact: Bool) -> some View {
        let item = row.section
        let active = section == item && !showMe
        return Button {
            withAnimation(.easeOut(duration: 0.16)) {
                section = item
                showMe = false
            }
            search = ""
        } label: {
            HStack(spacing: 9) {
                if compact {
                    Image(systemName: row.icon)
                        .font(.system(size: 13.5, weight: .regular))
                        .frame(width: 18)
                } else {
                    Circle()
                        .fill(active ? MobileTokens.Color.accent : .clear)
                        .frame(width: 4, height: 4)
                        .frame(width: 9)
                }
                if !compact {
                    Text(row.title)
                        .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    Spacer(minLength: 4)
                    if let count = row.count {
                        Text("\(count)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(active ? MobileTokens.Color.accent.opacity(0.7) : MobileTokens.Color.text4)
                    }
                }
            }
            .foregroundStyle(active ? MobileTokens.Color.accent : MobileTokens.Color.text2)
            .padding(.horizontal, compact ? 6 : 10)
            .frame(height: 25)
            .frame(maxWidth: compact ? .infinity : nil, alignment: .leading)
            .background(active ? MobileTokens.Color.accentSoft : .clear,
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 1)
    }

    /// 当前功能区的二级分组：图库用主机目录，其余功能区用本地结构。
    private func secondaryRows() -> [HostCategoryGroupRows] {
        if primary == .library { return catalog.sidebarGroups() }
        return primary.secondaryGroups.compactMap { group in
            let rows = group.items.map { item in
                HostCategoryRow(section: item, title: item.title, icon: item.icon,
                                scope: item.scopeKey, count: catalog.count(item.scopeKey))
            }
            return rows.isEmpty ? nil : HostCategoryGroupRows(id: group.title, title: group.title, rows: rows)
        }
    }

    /// 影院分类行：和二级项同样的视觉，选中态由 `cinemaCategory` 决定。
    private func cinemaCategoryRow(_ item: PadCinemaCategory, compact: Bool) -> some View {
        let active = section == .networkCinema && cinemaCategory == item && !showMe
        return Button {
            withAnimation(.easeOut(duration: 0.16)) {
                cinemaCategory = item
                section = .networkCinema
                showMe = false
            }
            search = ""
        } label: {
            HStack(spacing: 9) {
                if compact {
                    Image(systemName: item.icon)
                        .font(.system(size: 13.5, weight: .regular))
                        .frame(width: 18)
                } else {
                    Circle()
                        .fill(active ? MobileTokens.Color.accent : .clear)
                        .frame(width: 4, height: 4)
                        .frame(width: 9)
                }
                if !compact {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                    Spacer(minLength: 4)
                }
            }
            .foregroundStyle(active ? MobileTokens.Color.accent : MobileTokens.Color.text2)
            .padding(.horizontal, compact ? 6 : 10)
            .frame(height: 24)
            .frame(maxWidth: compact ? .infinity : nil, alignment: .leading)
            .background(active ? MobileTokens.Color.accentSoft : .clear,
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 1)
    }

    private func sideFooter(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(MobileTokens.Color.line).frame(height: 0.5)
                .padding(.bottom, 2)
            footerButton("arrow.up.circle", "相册回传", compact: compact, active: false) {
                showUpload = true
            }
            footerButton("gearshape", "设置", compact: compact, active: showMe) {
                withAnimation(.easeOut(duration: 0.24)) { showMe = true }
            }
            HStack(spacing: 7) {
                Circle()
                    .fill(model.isOnline ? MobileTokens.Color.ok : MobileTokens.Color.text3)
                    .frame(width: 6, height: 6)
                    .shadow(color: (model.isOnline ? MobileTokens.Color.ok : .clear).opacity(0.45), radius: 3)
                if !compact {
                     VStack(alignment: .leading, spacing: 1) {
                         Text(model.host?.hostName ?? "未连接主机")
                             .font(.system(size: 11.5, weight: .semibold))
                         Text(model.isOnline ? "已连接 · \(model.total) 项" : model.statusText)
                             .font(.system(size: 11))
                             .foregroundStyle(MobileTokens.Color.text3)
                             .lineLimit(1)
                     }
                 }
                Spacer(minLength: 4)
                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 26, height: 26)
                        .background(MobileTokens.Color.surface2, in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(MobileTokens.Color.text2)
                }
                .buttonStyle(.plain)
                .disabled(model.stage == .unpaired)
            }
            .padding(.horizontal, compact ? 4 : 8)
            .padding(.top, 6)
        }
        .padding(.horizontal, compact ? 6 : 10)
        .padding(.bottom, 10)
    }

    private func footerButton(_ icon: String, _ title: String, compact: Bool,
                              active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 18)
                if !compact {
                    Text(title).font(.system(size: 13, weight: active ? .semibold : .regular))
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(active ? MobileTokens.Color.accent : MobileTokens.Color.text3)
            .padding(.horizontal, compact ? 4 : 8)
            .frame(height: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 顶栏

    private var toolbar: some View {
        // 右侧设置面板展开时内容区会变窄：先试完整工具条，放不下就退成图标条，
        // 标题不再折行，也不会把五个按钮挤成一团。
        ViewThatFits(in: .horizontal) {
            fullToolbar
            compactToolbar
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 13)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(section.title)
                .font(.system(size: 21, weight: .bold))
                .lineLimit(1)
            Text(sectionSubtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(MobileTokens.Color.text3)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var fullToolbar: some View {
        HStack(spacing: 10) {
            titleBlock
            Spacer(minLength: 12)
            searchField
            toolButton(listLayout ? "square.grid.2x2" : "list.bullet", "布局", active: listLayout) {
                listLayout.toggle()
            }
            toolButton("moon", "夜览", active: nightMode) {
                nightMode.toggle()
            }
            toolButton("arrow.up.circle", "回传", active: false) {
                showUpload = true
            }
            toolButton("arrow.clockwise", "刷新", active: false) {
                Task { await model.refresh() }
            }
            .disabled(model.stage == .unpaired)
            Button { openAssistant() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles").font(.system(size: 11, weight: .medium))
                    Text("助手").font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 11)
                .frame(height: 30)
                .foregroundStyle(aiOpen ? MobileTokens.Color.accent : MobileTokens.Color.text2)
                .background(aiOpen ? MobileTokens.Color.accentSoft : MobileTokens.Color.surface2,
                            in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            avatar
        }
    }

    private var compactToolbar: some View {
        HStack(spacing: 7) {
            titleBlock
            Spacer(minLength: 8)
            iconTool(listLayout ? "square.grid.2x2" : "list.bullet", active: listLayout) {
                listLayout.toggle()
            }
            iconTool("moon", active: nightMode) { nightMode.toggle() }
            iconTool("arrow.up.circle", active: false) { showUpload = true }
            iconTool("arrow.clockwise", active: false) {
                Task { await model.refresh() }
            }
            .disabled(model.stage == .unpaired)
            iconTool("sparkles", active: aiOpen) { openAssistant() }
            avatar
        }
    }

    private func iconTool(_ icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 30, height: 30)
                .foregroundStyle(active ? MobileTokens.Color.accent : MobileTokens.Color.text2)
                .background(active ? MobileTokens.Color.accentSoft : MobileTokens.Color.surface2,
                            in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private var sectionSubtitle: String {
        switch section {
        case .allPhotos:
            return "\(model.total) 张照片 · \(model.info?.videoCount ?? 0) 段视频"
        case .videos:
            return "\(model.info?.videoCount ?? 0) 段视频 · 来自 \(model.info?.libraryName ?? "主机")"
        case .albums:
            return "本机「照片」App 的相簿 · 点开看整组"
        case .people:
            return "只看画面里有没有人，不认身份"
        case .places:
            return "按拍摄坐标分堆，地名由系统反查"
        case .scenes:
            return "主机识别出的 \(SceneCatalog.categories.count) 类场景 · 点进去选"
        case .keywords:
            return "从画面元素里取的高频词"
        case .favorites:
            return "主机与本机点过心的，聚在这一页"
        case .collections:
            return "收藏、值得重看、视频、截屏… 按主题打包"
        case .revisit:
            return "拍下很久、最近又没再看过的那些"
        case .duplicates:
            return "内容重复的成组照片 · 与 Mac 同一套判重规则"
        case .ocr:
            return "画面里识别出文字的条目"
        case .memories:
            return "往年今天、去年这个月与收藏，自动编排"
        case .recent:
            return "在拾光里删掉的本机照片 · 30 天内可去照片 App 恢复"
        case .health:
            return "相似成组、缺地点、截图分堆 · 只在本机算"
        case .librarySettings:
            return "列数、角标、上传与缓存 · 与 iPhone 同一套设置"
        case .screenshots:
            return "整库的截屏与录屏 · 由主机分类"
        case .portraits:
            return "人像模式拍摄的照片 · 由主机分类"
        case .edited:
            return "在主机上编辑过的条目"
        case .recentViewed:
            return "最近 7 天在主机上看过的"
        case .recentSaved:
            return "最近 7 天新增到图库的"
        case .hidden:
            return "在主机上隐藏的项目"
        case .imports:
            return "从设备导入的批次"
        case .wechatAll:
            return "主机扫描的微信媒体 · 不含缩略图与孤儿封面"
        case .wechatChatImages:
            return "微信聊天里的图片"
        case .wechatChatVideos:
            return "微信聊天里的视频"
        case .wechatMoments:
            return "朋友圈缓存里的媒体"
        case .wechatFavorites:
            return "微信收藏里的媒体"
        case .wechatThumbs:
            return "聊天缩略图 · 辅助素材"
        case .wechatCovers:
            return "视频封面 · 辅助素材"
        case .cinema:
            return "主机图库里的影片 · 点开直接播"
        case .cloudCinema:
            return "WebDAV / 网盘目录 · 不走主机，直接浏览"
        case .networkResource:
            return "资源站索引 · 与 iPhone「资源」是同一套站点"
        case .networkCinema:
            return "分类与跨源搜索 · 与 iPhone「影院」同一套源"
        case .tv:
            return "频道表与节目单 · 由主机提供直播源"
        case .tvSources:
            return "从 Mac 导入或直接导入 M3U"
        case .skills:
            return "5 位一次性码 · 把第三方源装进这台 iPad"
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(MobileTokens.Color.text3)
            TextField("搜索照片、人物、地点", text: $search)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            Text("⌘F")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(MobileTokens.Color.text4)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(MobileTokens.Color.surface2, in: RoundedRectangle(cornerRadius: 4))
        }
        .padding(.horizontal, 9)
        .frame(width: 186, height: 30)
        .background(MobileTokens.Color.surface, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MobileTokens.Color.line2, lineWidth: 0.5))
    }

    private func toolButton(_ icon: String, _ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .medium))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .foregroundStyle(active ? MobileTokens.Color.accent : MobileTokens.Color.text2)
            .background(active ? MobileTokens.Color.accentSoft : MobileTokens.Color.surface2,
                        in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private var avatar: some View {
        Button {
            withAnimation(.easeOut(duration: 0.24)) { showMe.toggle() }
        } label: {
            Circle()
                .fill(LinearGradient(colors: [MobileTokens.Color.accent,
                                              Color(red: 0.48, green: 0.36, blue: 1),
                                              Color(red: 1, green: 0.62, blue: 0.36)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 32, height: 32)
                .overlay(Image(systemName: "person.fill")
                    .font(.system(size: 13)).foregroundStyle(.white))
                .overlay {
                    if showMe {
                        Circle().stroke(MobileTokens.Color.accent, lineWidth: 2)
                            .padding(-3)
                    }
                }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch section {
        case .allPhotos, .videos:
            PadGalleryView(model: model,
                           section: section,
                           scope: $scope,
                           search: search,
                           listLayout: listLayout,
                           onOpen: { showViewer($0) },
                           onOpenList: { showViewer($0, $1) })
        case .albums:
            PadAlbumsView(model: model,
                          onOpen: { showViewer($0) },
                          onOpenList: { showViewer($0, $1) })
        case .people:
            PhoneVisionView(kind: .people, embedded: true)
        case .places:
            PhoneVisionView(kind: .place, embedded: true)
        case .scenes:
            HostSceneCatalogView(model: model,
                                 onOpen: { showViewer($0) },
                                 onOpenList: { showViewer($0, $1) })
        case .keywords:
            PhoneVisionView(kind: .keyword, embedded: true)
        case .favorites:
            PadFavoritesView(model: model, onOpenHost: { showViewer($0) })
        case .collections:
            HostCollectionsView(model: model,
                                onOpen: { showViewer($0) },
                                onOpenList: { showViewer($0, $1) })
        case .cinema:
            PadLocalCinemaView(model: model, search: search, onOpen: { showViewer($0) })
        case .screenshots, .portraits, .edited, .recentViewed, .recentSaved, .hidden, .imports,
             .revisit, .duplicates, .ocr,
             .wechatAll, .wechatChatImages, .wechatChatVideos, .wechatMoments, .wechatFavorites,
             .wechatThumbs, .wechatCovers:
            HostScopedLibraryView(model: model,
                                  scopeKey: section.scopeKey ?? "all",
                                  month: nil,
                                  title: section.title,
                                  search: search,
                                  onOpen: { showViewer($0) },
                                  onOpenList: { showViewer($0, $1) })
        case .cloudCinema:
            // 网盘账号 + 目录浏览：和 iPhone「我的 › 网盘」同一套页面，嵌进外层导航栈。
            MobileCloudLibraryView(embedded: true)
        case .networkResource:
            PadResourceStudioView()
        case .networkCinema:
            PadCinemaView(category: cinemaCategory)
        case .tv:
            PadTelevisionView()
        case .tvSources:
            PadTVSourcesView()
        case .memories:
            PadMemoriesView(embedded: true)
        case .recent:
            PhoneRecentlyDeletedView(embedded: true)
        case .health:
            PhoneHealthView(embedded: true)
        case .librarySettings:
            PhoneLibrarySettingsView(hostTotal: model.total, embedded: true)
        case .skills:
            MobileSkillCodePage(hostModel: model, autoFocus: false)
                .toolbar(.hidden, for: .navigationBar)
        }
    }
}

// MARK: - 导航项

/// 影院分类注册表：侧栏 14 项，和 iPhone 顶部共用同一份顺序与别名。
enum PadCinemaCategory: String, CaseIterable, Identifiable {
    case recommend, short, movie, tv, variety, anime, documentary
    case kids, sports, knowledge, music, life, game, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recommend: return "推荐"
        case .short: return "短剧"
        case .movie: return "电影"
        case .tv: return "电视剧"
        case .variety: return "综艺"
        case .anime: return "动漫"
        case .documentary: return "纪录片"
        case .kids: return "少儿"
        case .sports: return "体育"
        case .knowledge: return "知识"
        case .music: return "音乐"
        case .life: return "生活资讯"
        case .game: return "游戏电竞"
        case .other: return "其他"
        }
    }

    var icon: String {
        switch self {
        case .recommend: return "sparkles"
        case .short: return "bolt.fill"
        case .movie: return "film"
        case .tv: return "tv"
        case .variety: return "theatermasks"
        case .anime: return "sparkle"
        case .documentary: return "globe.asia.australia"
        case .kids: return "face.smiling"
        case .sports: return "sportscourt"
        case .knowledge: return "books.vertical"
        case .music: return "music.note"
        case .life: return "house"
        case .game: return "gamecontroller"
        case .other: return "square.grid.2x2"
        }
    }

    /// 站点分类名 → 我们的分类：包含任一别名即命中；推荐不走分类。
    var aliases: [String] {
        switch self {
        case .recommend: return []
        case .short: return ["短剧", "微短剧", "竖屏"]
        case .movie: return ["电影"]
        case .tv: return ["电视剧", "剧集", "连续剧"]
        case .variety: return ["综艺", "真人秀"]
        case .anime: return ["动漫", "动画"]
        case .documentary: return ["纪录"]
        case .kids: return ["少儿", "儿童", "亲子"]
        case .sports: return ["体育", "赛事"]
        case .knowledge: return ["知识", "科教", "教育"]
        case .music: return ["音乐"]
        case .life: return ["生活", "资讯", "美食", "旅游"]
        case .game: return ["游戏", "电竞"]
        case .other: return ["其他", "其它"]
        }
    }

    func matches(_ name: String) -> Bool {
        aliases.contains { name.contains($0) }
    }
}

enum PadSection: String, CaseIterable, Identifiable {
    case allPhotos, videos, albums, people, places, scenes, keywords, favorites
    case collections, revisit, duplicates, ocr
    case memories, recent, health, librarySettings
    case screenshots, portraits, edited, recentViewed, recentSaved, hidden, imports
    case wechatAll, wechatChatImages, wechatChatVideos, wechatMoments, wechatFavorites,
         wechatThumbs, wechatCovers
    case cinema, cloudCinema, networkCinema
    case tv, tvSources
    case networkResource, skills

    var id: String { rawValue }

    /// 标题与图标来自两端共用的 `MobileCapability` 清单，iPad 不再单独维护一份文案。
    var title: String {
        MobileCapability.capability(entry)?.title ?? entry.rawValue
    }

    var icon: String {
        MobileCapability.capability(entry)?.icon ?? "square"
    }

    /// 主机 `/v1/query?scope=` 的分类键；nil 表示这一项不是主机分类。
    /// 映射表在 `MobileCapability.Entry.hostScope`，iPhone 的分类页共用同一份。
    var scopeKey: String? { entry.hostScope }

    private var entry: MobileCapability.Entry {
        switch self {
        case .allPhotos: return .gallery
        case .videos: return .videos
        case .albums: return .albums
        case .people: return .people
        case .places: return .places
        case .scenes: return .scenes
        case .keywords: return .keywords
        case .favorites: return .favorites
        case .collections: return .collections
        case .revisit: return .revisit
        case .duplicates: return .duplicates
        case .ocr: return .ocr
        case .screenshots: return .screenshots
        case .portraits: return .portraits
        case .edited: return .edited
        case .recentViewed: return .recentViewed
        case .recentSaved: return .recentSaved
        case .hidden: return .hidden
        case .imports: return .imports
        case .wechatAll: return .wechatAll
        case .wechatChatImages: return .wechatChatImages
        case .wechatChatVideos: return .wechatChatVideos
        case .wechatMoments: return .wechatMoments
        case .wechatFavorites: return .wechatFavorites
        case .wechatThumbs: return .wechatThumbs
        case .wechatCovers: return .wechatCovers
        case .memories: return .memories
        case .recent: return .recent
        case .health: return .health
        case .librarySettings: return .settings
        case .cinema: return .cinema
        case .cloudCinema: return .cloudCinema
        case .networkCinema: return .networkCinema
        case .tv: return .tv
        case .tvSources: return .tvSources
        case .networkResource: return .networkResource
        case .skills: return .skillCode
        }
    }
}

// MARK: - 一级功能区

/// 侧栏上段：四个功能区。每个功能区对应一组二级切换；设置走底部入口与头像。
enum PadPrimary: String, CaseIterable, Identifiable {
    case library, tv, cinema, resource

    var id: String { rawValue }

    var title: String {
        switch self {
        case .library: return "图库"
        case .tv: return "电视"
        case .cinema: return "影院"
        case .resource: return "资源"
        }
    }

    var icon: String {
        switch self {
        case .library: return "photo.on.rectangle.angled"
        case .tv: return "tv"
        case .cinema: return "play.rectangle"
        case .resource: return "link"
        }
    }

    /// 二级列表标题：跟着功能区变，和原型里的「影院分类」同一位置。
    var secondaryLabel: String {
        switch self {
        case .library: return "图库"
        case .tv: return "电视"
        case .cinema: return "影院"
        case .resource: return "资源"
        }
    }

    var sections: [PadSection] {
        secondaryGroups.flatMap(\.items)
    }

    /// 对应 Mac 侧栏的分组：图库 / 媒体类型 / 更多项目 / 智能分类 / 本地存储。
    var secondaryGroups: [PadSecondaryGroup] {
        switch self {
        case .library:
            return [
                PadSecondaryGroup(title: "图库", items: [.allPhotos, .albums]),
                PadSecondaryGroup(title: "媒体类型", items: [.videos, .screenshots, .portraits]),
                PadSecondaryGroup(title: "更多项目", items: [.favorites, .collections, .revisit,
                                                             .duplicates, .ocr, .edited,
                                                             .recentViewed, .recentSaved,
                                                             .recent, .imports, .hidden,
                                                             .health, .memories, .librarySettings]),
                PadSecondaryGroup(title: "智能分类", items: [.people, .places, .scenes, .keywords]),
                PadSecondaryGroup(title: "本地存储", items: [.wechatAll, .wechatChatImages,
                                                             .wechatChatVideos, .wechatMoments,
                                                             .wechatFavorites, .wechatThumbs,
                                                             .wechatCovers])
            ]
        case .tv:
            return [PadSecondaryGroup(title: "电视", items: [.tv, .tvSources])]
        case .cinema:
            return [PadSecondaryGroup(title: "影院", items: [.cinema, .cloudCinema, .networkCinema])]
        case .resource:
            return [PadSecondaryGroup(title: "资源", items: [.networkResource, .skills])]
        }
    }
}

struct PadSecondaryGroup: Identifiable {
    let title: String
    let items: [PadSection]

    var id: String { title }
}

// MARK: - 图库

struct PadGalleryView: View {
    let model: MobileHostModel
    let section: PadSection
    @Binding var scope: LibraryScope
    let search: String
    let listLayout: Bool
    let onOpen: (HostAssetSummary) -> Void
    /// 整组翻页：给出当前这一页的条目与起点。
    var onOpenList: (([HostAssetSummary], Int) -> Void)?

    /// 网格层用 Mac 同一套 `LumaGrid`：映射表与缩略图管线都靠这个桥。
    @State private var gridHost = PhotoGridHost()
    @State private var bridge = MobileHostGridBridge()
    @State private var photos: [PhotoItem] = []
    @State private var photosByAsset: [String: PhotoItem] = [:]

    private var items: [HostAssetSummary] {
        let base = section == .videos ? model.assets.filter(\.isVideo) : model.assets
        guard !search.isEmpty else { return base }
        return base.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    controlBar
                    if showsNotice {
                        stageNotice.padding(.top, 40)
                    } else if listLayout {
                        LazyVStack(spacing: 0) { rows }
                    } else {
                        ForEach(groups, id: \.0) { group in
                            dayHeader(group.0, count: group.1.count)
                            SquarePhotoGrid(photos: photos(for: group.1),
                                            availableWidth: max(240, proxy.size.width - 44),
                                            viewerContext: photos)
                                .environment(gridHost)
                                .padding(.bottom, 18)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 12)
                .padding(.bottom, 60)
            }
            .scrollIndicators(.hidden)
        }
        .task {
            gridHost.thumbSize = 132
            bridge.installThumbnailLoader(model: model)
            gridHost.openViewer = { id, _ in open(id) }
            gridHost.handleTap = { id in open(id) }
            rebuild()
        }
        .onChange(of: items.map(\.id)) { _, _ in rebuild() }
    }

    private func open(_ photoID: UUID) {
        guard let asset = bridge.asset(for: photoID) else { return }
        if let onOpenList, let index = items.firstIndex(where: { $0.id == asset.id }) {
            onOpenList(items, index)
        } else {
            onOpen(asset)
        }
    }

    private func rebuild() {
        photos = bridge.photos(for: items)
        photosByAsset = Dictionary(uniqueKeysWithValues: photos.compactMap { photo in
            bridge.assetIDs[photo.id].map { ($0, photo) }
        })
    }

    /// 当天那一组：按主机资产 id 换回网格项，顺序与分组一致。
    private func photos(for group: [HostAssetSummary]) -> [PhotoItem] {
        group.compactMap { photosByAsset[$0.id] }
    }

    private var showsNotice: Bool {
        switch model.stage {
        case .ready: return items.isEmpty
        default: return true
        }
    }

    private var controlBar: some View {
        HStack(spacing: 8) {
            if section == .allPhotos {
                Picker("范围", selection: $scope) {
                    Text("年").tag(LibraryScope.year)
                    Text("月").tag(LibraryScope.month)
                    Text("所有照片").tag(LibraryScope.all)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 232)
            } else {
                Text("\(items.count) 段视频")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MobileTokens.Color.text2)
            }
            Spacer()
            Text("本机 · 缓存 0 B")
                .font(.system(size: 11.5))
                .foregroundStyle(MobileTokens.Color.text3)
            Button("全选") {}
                .font(.system(size: 11.5))
                .foregroundStyle(MobileTokens.Color.text2)
                .buttonStyle(.plain)
        }
        .padding(.bottom, 14)
    }

    private func dayHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 13.5, weight: .semibold))
            Text("\(count) 项").font(.system(size: 11)).foregroundStyle(MobileTokens.Color.text3)
            Spacer()
        }
        .padding(.bottom, 8)
        .padding(.top, 2)
    }

    private var rows: some View {
        ForEach(items) { asset in
            Button { onOpen(asset) } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7).fill(MobileTokens.Color.surface2)
                        if let image = model.thumbnails[asset.id] {
                            Image(uiImage: image).resizable().scaledToFill()
                                .frame(width: 52, height: 52)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                    }
                    .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(asset.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(MobileTokens.Color.text)
                            .lineLimit(1)
                        Text("\(dateText(asset.capturedAtEpoch)) · \(asset.width)×\(asset.height)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(MobileTokens.Color.text3)
                    }
                    Spacer()
                    if asset.isVideo {
                        Text(timecode(asset.durationMs))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(MobileTokens.Color.text3)
                    }
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Rectangle().fill(MobileTokens.Color.line).frame(height: 0.5)
        }
    }

    @ViewBuilder
    private var stageNotice: some View {
        switch model.stage {
        case .unpaired:
            ContentUnavailableView("还没有配对主机", systemImage: "wifi.router",
                                   description: Text("点右上角头像 →「重新配对」，输入主机地址与 6 位配对码。"))
        case .failed(let message):
            ContentUnavailableView("连不上主机", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
        case .pairing:
            ProgressView().controlSize(.large)
        case .ready:
            if items.isEmpty {
                ContentUnavailableView(search.isEmpty ? "图库还是空的" : "没有匹配项",
                                       systemImage: search.isEmpty ? "photo.on.rectangle" : "magnifyingglass",
                                       description: Text(search.isEmpty ? "主机上添加照片后会出现在这里。" : "换个关键词试试。"))
            }
        }
    }

    private var groups: [(String, [HostAssetSummary])] {
        var order: [String] = []
        var buckets: [String: [HostAssetSummary]] = [:]
        for asset in items {
            let label = groupLabel(asset.capturedAtEpoch)
            if buckets[label] == nil { order.append(label) }
            buckets[label, default: []].append(asset)
        }
        return order.map { ($0, buckets[$0] ?? []) }
    }

    private func groupLabel(_ epoch: Int) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(epoch))
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        switch scope {
        case .year: return "\(c.year ?? 0)年"
        case .month: return "\(c.year ?? 0)年 \(c.month ?? 0) 月 \(c.day ?? 0) 日"
        case .all: return "\(c.year ?? 0)年 \(c.month ?? 0) 月"
        }
    }

    private func dateText(_ epoch: Int) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(epoch)))
    }

    private func timecode(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

// MARK: - 回忆（iPad）

/// iPad 上的回忆：和手机同一套生成规则，铺成三列卡片，点开看整组。
struct PadMemoriesView: View {
    /// 从侧栏 push 进来时为 true：不再自带 `NavigationStack`，交给外层提供。
    var embedded: Bool = false

    @Environment(\.dismiss) private var dismiss
    @State private var local = MobileLocalLibrary.shared
    @State private var memories: [MobileMemory] = []
    @State private var target: MobileMemory?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        PhoneEmbeddedPage(embedded: embedded) { page }
            .sheet(item: $target) { memory in
                PhoneMemoryView(memory: memory)
            }
    }

    private var page: some View {
        ScrollView {
                if memories.isEmpty {
                    ContentUnavailableView("还没有可以回看的回忆",
                                           systemImage: "sparkles.rectangle.stack",
                                           description: Text("往年今天、去年这个月、收藏与一年的影像会出现在这里。"))
                        .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(memories) { memory in
                            Button { target = memory } label: {
                                card(memory)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(22)
                }
            }
            .background(MobileTokens.Color.bg)
            .navigationTitle("回忆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
            }
            .task {
                await local.prepare()
                memories = MobileMemoryBuilder.build(from: local.archiveSnapshots())
            }
    }

    private func card(_ memory: MobileMemory) -> some View {
        ZStack(alignment: .bottomLeading) {
            MobileTokens.Color.surface2
            if let cover = memory.cover {
                MobileLocalThumb(asset: cover, pixel: 480)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
            LinearGradient(colors: [.clear, .black.opacity(0.72)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(memory.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text(memory.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .padding(10)
        }
        .frame(height: 132)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - 影院

struct PadCinemaView: View {
    /// 侧栏选中的影院分类：推荐走 hero + 热播，其余分类走五列网格。
    var category: PadCinemaCategory = .recommend

    @Environment(\.phoneTheme) private var theme
    @State private var store = MobileSourceStore.shared
    @State private var rails: [CinemaRail] = []
    @State private var hot: [MobileHotItem] = []
    @State private var resumeItems: [CatalogProgress] = []
    @State private var isLoading = false
    @State private var loadToken = UUID()
    @State private var selected: PadCinemaSelection?
    /// 本周精选：编排过的聚合专题，从推荐页的入口卡进入。
    @State private var showWeekly = false
    /// 右栏里点演员后叠一层演员页；作品继续进聚合，返回逐层退回。
    @State private var personName: String?
    @State private var personPath: [MobileSourceRoute] = []

    private var sources: [CatalogSource] { store.cinemaSources }

    var body: some View {
        Group {
            if showWeekly {
                weeklyView
            } else {
                GeometryReader { geo in
                    let railWidth = min(max(320, geo.size.width * 0.40), geo.size.width * 0.60)
                    ZStack(alignment: .topTrailing) {
                        // 左边列表一直保留：点海报只在右侧展开，关掉继续逛。
                        wall
                            .padding(.trailing, selected == nil ? 0 : railWidth)
                            .animation(.easeOut(duration: 0.18), value: selected?.item.id)
                        if let selected {
                            detailRail(selected)
                                .frame(width: railWidth)
                                .frame(maxHeight: .infinity)
                                .background(theme.bg)
                                .overlay(alignment: .leading) {
                                    Rectangle().fill(MobileTokens.Color.line).frame(width: 0.5)
                                }
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                }
            }
        }
        .task(id: category.rawValue) { await load(token: loadToken) }
        .onChange(of: sources.map(\.id)) { _, _ in
            loadToken = UUID()
            Task { await load(token: loadToken) }
        }
    }

    private var wall: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if sources.isEmpty {
                    emptyState
                } else if rails.isEmpty && isLoading {
                    ProgressView().controlSize(.large)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 120)
                } else if category == .recommend {
                    recommendWall
                } else {
                    categoryWall
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 50)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(category.title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(theme.text)
            Text(sources.isEmpty ? "还没有源" : "\(sources.count) 个源")
                .font(.system(size: 11))
                .foregroundStyle(theme.text4)
            Spacer()
            if isLoading { ProgressView().controlSize(.small) }
        }
    }

    // MARK: 推荐

    @ViewBuilder
    private var recommendWall: some View {
        if let hero = heroEntry {
            heroCard(hero)
        }
        if !weeklyPicks.isEmpty {
            weeklyEntryCard
        }
        let resumable = resumeItems.compactMap { progress -> (CatalogProgress, CatalogSource, CatalogItem)? in
            guard let hit = target(for: progress) else { return nil }
            return (progress, hit.0, hit.1)
        }
        if !resumable.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                sectionHead("继续观看", trailing: "\(resumable.count) 部")
                HStack(spacing: 12) {
                    ForEach(Array(resumable.prefix(2).enumerated()), id: \.offset) { row in
                        resumeCard(row.element.0, source: row.element.1, item: row.element.2)
                    }
                }
            }
        }
        if !hotPlayable.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionHead("热播", trailing: "跨源合并 · \(hotPlayable.count) 部")
                LazyVGrid(columns: columns(5), alignment: .leading, spacing: 16) {
                    ForEach(Array(hotPlayable.prefix(15))) { entry in
                        posterCard(entry.item!, source: entry.source!)
                    }
                }
            }
        }
        ForEach(rails) { rail in
            if !rail.items.isEmpty { railSection(rail) }
        }
    }

    private var heroEntry: (CatalogSource, CatalogItem)? {
        if let first = hot.first(where: { $0.source != nil && $0.item != nil }),
           let source = first.source, let item = first.item {
            return (source, item)
        }
        if let rail = rails.first(where: { !$0.items.isEmpty }) {
            return (rail.source, rail.items[0])
        }
        return nil
    }

    private var hotPlayable: [MobileHotItem] {
        hot.filter { $0.source != nil && $0.item != nil }
    }

    private func heroCard(_ entry: (CatalogSource, CatalogItem)) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                selected = PadCinemaSelection(source: entry.0, item: entry.1)
            }
        } label: {
            CatalogWideBackdrop(source: entry.0, urlString: entry.1.coverURL)
                .frame(maxWidth: .infinity)
                .frame(height: 250)
                .overlay {
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.04), location: 0),
                        .init(color: .black.opacity(0.52), location: 0.62),
                        .init(color: .black.opacity(0.82), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("今晚推荐")
                            .font(.system(size: 9.5, weight: .semibold))
                            .kerning(2)
                            .foregroundStyle(.white.opacity(0.78))
                        Text(entry.1.title)
                            .font(.system(size: 27, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                        if let badge = entry.1.episodeBadge {
                            Text(badge)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill").font(.system(size: 10, weight: .bold))
                            Text("播放").font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(.black.opacity(0.86))
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(.white, in: Capsule())
                        .padding(.top, 4)
                    }
                    .padding(22)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    // MARK: 本周精选

    private static let weeklyClock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private var weeklyPicks: [MobileHotItem] { Array(hotPlayable.prefix(3)) }

    /// 至少两个源首页都出现过的片子：这才是跨源合并才有的东西。
    private var multiSource: [MobileHotItem] {
        hotPlayable.filter { entry in
            guard let item = entry.item else { return false }
            return sourceCount(for: item) >= 2
        }
    }

    private func sourceCount(for item: CatalogItem) -> Int {
        let key = MobileHotKey.normalize(item.title)
        var ids = Set<UUID>()
        for rail in rails where rail.items.contains(where: { MobileHotKey.normalize($0.title) == key }) {
            ids.insert(rail.source.id)
        }
        return ids.count
    }

    /// 今日上新：站点上架时间就是今天；没有时间的条目不硬塞进来。
    private var todayItems: [(CatalogSource, CatalogItem)] {
        var seen = Set<String>()
        return rails
            .flatMap { rail in rail.items.map { (rail.source, $0) } }
            .filter { entry in
                guard let date = entry.1.publishedAt else { return false }
                return Calendar.current.isDateInToday(date)
            }
            .sorted { ($0.1.publishedAt ?? .distantPast) > ($1.1.publishedAt ?? .distantPast) }
            .filter { seen.insert(MobileHotKey.normalize($0.1.title)).inserted }
    }

    private var weeklyEntryCard: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { showWeekly = true }
        } label: {
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    ForEach(Array(weeklyPicks.prefix(3).enumerated()), id: \.offset) { row in
                        if let source = row.element.source, let item = row.element.item {
                            CatalogArtwork(source: source, urlString: item.coverURL)
                                .frame(width: 44)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .stroke(theme.line, lineWidth: 0.5)
                                }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("本周精选")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(theme.text)
                    Text(multiSource.isEmpty
                         ? "跨源共推 · 今日上新"
                         : "跨源共推 \(multiSource.count) 部 · 只收两个源以上都在推的")
                        .font(.system(size: 10))
                        .foregroundStyle(theme.text4)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.text4)
            }
            .padding(12)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(theme.line, lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
    }

    private var weeklyView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { showWeekly = false }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                            Text("返回影院")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("本周精选")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(theme.text)
                        Text("跨源共推 · 今日上新")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                    }
                    Spacer()
                }

                if let hero = multiSource.first,
                   let source = hero.source,
                   let item = hero.item {
                    heroCard((source, item))
                }

                VStack(alignment: .leading, spacing: 10) {
                    sectionHead("多源共推", trailing: "≥ 2 个源同时推荐")
                    if multiSource.isEmpty {
                        weeklyEmpty("还没有两个源同时推荐的片子",
                                    detail: "等更多源接进来，这里只收跨源重合的。")
                    } else {
                        LazyVGrid(columns: columns(5), alignment: .leading, spacing: 16) {
                            ForEach(Array(multiSource.prefix(15))) { entry in
                                if let source = entry.source, let item = entry.item {
                                    posterCard(item, source: source)
                                }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    sectionHead("今日上新", trailing: "按站点上架时间")
                    if todayItems.isEmpty {
                        weeklyEmpty("今天还没有新上架",
                                    detail: "站点没报日期时不会猜，明天再看。")
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(todayItems.prefix(12).enumerated()), id: \.offset) { row in
                                Button {
                                    withAnimation(.easeOut(duration: 0.18)) {
                                        showWeekly = false
                                        selected = PadCinemaSelection(source: row.element.0,
                                                                      item: row.element.1)
                                    }
                                } label: {
                                    HStack(spacing: 10) {
                                        Text(row.element.1.publishedAt
                                             .map { Self.weeklyClock.string(from: $0) } ?? "--:--")
                                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(theme.accent)
                                            .frame(width: 40, alignment: .leading)
                                        CatalogArtwork(source: row.element.0,
                                                       urlString: row.element.1.coverURL)
                                            .frame(width: 32)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(row.element.1.title)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundStyle(theme.text)
                                                .lineLimit(1)
                                            Text(row.element.0.name)
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(theme.text4)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "play.circle")
                                            .font(.system(size: 15))
                                            .foregroundStyle(theme.text4)
                                    }
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Rectangle().fill(theme.line).frame(height: 0.5)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 50)
        }
    }

    private func weeklyEmpty(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.text2)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(theme.text4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func resumeCard(_ progress: CatalogProgress,
                            source: CatalogSource,
                            item: CatalogItem) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                selected = PadCinemaSelection(source: source, item: item)
            }
        } label: {
            CatalogWideBackdrop(source: source, urlString: item.coverURL)
                .frame(maxWidth: .infinity)
                .frame(height: 96)
                .overlay {
                    LinearGradient(colors: [.black.opacity(0.08), .black.opacity(0.74)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("第 \(progress.episode) 集 · \(MobilePlayerModel.clock(progress.seconds)) / \(MobilePlayerModel.clock(progress.duration))")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.24))
                                Capsule().fill(.white.opacity(0.92))
                                    .frame(width: max(4, geo.size.width * ratio(progress)))
                            }
                        }
                        .frame(height: 3)
                    }
                    .padding(12)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func ratio(_ progress: CatalogProgress) -> CGFloat {
        guard progress.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, progress.seconds / progress.duration)))
    }

    // MARK: 分类

    @ViewBuilder
    private var categoryWall: some View {
        let all = rails.flatMap { rail in rail.items.map { (rail.source, $0) } }
        if all.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "film.stack")
                    .font(.system(size: 30))
                    .foregroundStyle(theme.text4)
                Text("这个分类暂时没有内容")
                    .font(.system(size: 13, weight: .semibold))
                Text("站点可能没有对应分类，换一个分类看看。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.text3)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 90)
        } else {
            LazyVGrid(columns: columns(5), alignment: .leading, spacing: 16) {
                ForEach(Array(all.enumerated()), id: \.offset) { pair in
                    posterCard(pair.element.1, source: pair.element.0)
                }
            }
        }
    }

    private func columns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    private func sectionHead(_ title: String, trailing: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.text)
            Text(trailing).font(.system(size: 10.5)).foregroundStyle(theme.text4)
            Spacer()
        }
    }

    private func posterCard(_ item: CatalogItem, source: CatalogSource) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.16)) {
                selected = PadCinemaSelection(source: source, item: item)
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                CatalogArtwork(source: source, urlString: item.coverURL)
                Text(item.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(item.remark.isEmpty ? source.name : item.remark)
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.text4)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    private func railSection(_ rail: CinemaRail) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(rail.source.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
                if let error = rail.error {
                    Text(error).font(.system(size: 10)).foregroundStyle(theme.danger).lineLimit(1)
                }
                Spacer()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(rail.items) { item in
                        posterCard(item, source: rail.source)
                            .frame(width: 118)
                    }
                }
            }
        }
    }

    private func target(for progress: CatalogProgress) -> (CatalogSource, CatalogItem)? {
        if let rail = rails.first(where: { $0.source.id == progress.sourceID }),
           let item = rail.items.first(where: { $0.id == progress.itemID }) {
            return (rail.source, item)
        }
        guard let source = sources.first(where: { $0.id == progress.sourceID }) else {
            return nil
        }
        return (source, CatalogItem(id: progress.itemID,
                                    title: progress.title,
                                    coverURL: progress.coverURL,
                                    remark: ""))
    }

    /// 右上角详情栏：片名 + 关闭，下面是紧凑版详情（大图 / 首屏播放 / 选集）。
    private func detailRail(_ selection: PadCinemaSelection) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if personName != nil {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            personName = nil
                            personPath = []
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                            Text("影片")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .foregroundStyle(theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                Text(personName ?? selection.item.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        selected = nil
                        personName = nil
                        personPath = []
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(theme.text3)
                        .frame(width: 24, height: 24)
                        .background(theme.surface2, in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            Rectangle().fill(MobileTokens.Color.line).frame(height: 0.5)

            if let personName {
                // 演员页在同一列里叠上来：列表不丢，作品还能继续进跨源聚合。
                NavigationStack(path: $personPath) {
                    MobilePersonPage(name: personName, path: $personPath)
                        .toolbar(.hidden, for: .navigationBar)
                        .navigationDestination(for: MobileSourceRoute.self) { route in
                            if case .aggregate(let title) = route {
                                MobileTitleAggregatePage(title: title, path: $personPath, scope: .cinema)
                                    .toolbar(.hidden, for: .navigationBar)
                            }
                        }
                }
            } else {
                MobileCatalogDetailView(source: selection.source,
                                        item: selection.item,
                                        onOpenPerson: { name in
                                            withAnimation(.easeOut(duration: 0.16)) {
                                                personName = name
                                                personPath = []
                                            }
                                        },
                                        railLayout: true,
                                        scope: .cinema)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "film.stack")
                .font(.system(size: 34))
                .foregroundStyle(theme.text4)
            Text("影院还没有源").font(.system(size: 13.5, weight: .semibold))
            Text("在「主机与设备 › 我的 › 源」里添加资源站后，这里出现海报墙。")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
    }

    private func load(token: UUID) async {
        let list = sources
        guard !list.isEmpty else {
            rails = []
            hot = []
            resumeItems = []
            return
        }
        isLoading = true
        var loaded: [CinemaRail] = []
        for source in list where MobileCatalogClient.isSupported(source) {
            do {
                let page: CatalogPage
                if category == .recommend {
                    page = try await MobileCatalogClient.home(source, page: 1)
                } else {
                    let categories = try await MobileCatalogClient.categories(source)
                    guard let hit = categories.first(where: { category.matches($0.title) }) else {
                        loaded.append(CinemaRail(source: source, items: [],
                                                 error: "没有「\(category.title)」分类"))
                        continue
                    }
                    page = try await MobileCatalogClient.category(source, category: hit, page: 1)
                }
                loaded.append(CinemaRail(source: source, items: page.items,
                                         page: page.page, hasMore: page.hasMore))
            } catch {
                loaded.append(CinemaRail(source: source, items: [], error: error.localizedDescription))
            }
        }
        guard !Task.isCancelled, token == loadToken else { return }
        rails = loaded
        hot = MobileHotItem.network(rails: loaded)
        resumeItems = MobileProgressStore.shared.recent(limit: 6)
        isLoading = false
        #if DEBUG
        // 截图用：SIMCTL_CHILD_LUMA_DEV_PAD_CINEMA_DETAIL=1 自动打开第一条影片详情。
        if ProcessInfo.processInfo.environment["LUMA_DEV_PAD_CINEMA_DETAIL"] == "1",
           selected == nil,
           let first = loaded.first(where: { !$0.items.isEmpty }) {
            selected = PadCinemaSelection(source: first.source, item: first.items[0])
        }
        #endif
    }
}

/// iPad 右栏当前选中的影片。`CatalogItem` 没有唯一 id 语义（不同源可能同名），
/// 所以连源一起记，避免跨源误判。
private struct PadCinemaSelection {
    var source: CatalogSource
    var item: CatalogItem
}

// MARK: - 电视

struct PadTelevisionView: View {
    @Environment(\.phoneTheme) private var theme
    @Environment(MobilePlaybackCenter.self) private var player
    @Environment(PhoneToast.self) private var toast
    @State private var store = MobileSourceStore.shared
    /// 电视数据放进共享 feed：切走再回来不再重新拉 8 个源。
    @State private var feed = PadTVFeed.shared
    @State private var selectedID: String?

    private var playlists: [TVPlaylist] { store.television }
    private var channels: [MobileChannel] { feed.channels }
    private var epg: TVEPGData { feed.epg }
    private var errors: [String] { feed.errors }
    private var isLoading: Bool { feed.isLoading }

    private var selected: MobileChannel? {
        if let selectedID, let hit = channels.first(where: { $0.id == selectedID }) { return hit }
        return channels.first
    }

    var body: some View {
        HStack(spacing: 0) {
            channelColumn
            Rectangle().fill(MobileTokens.Color.line).frame(width: 0.5)
            guideArea
        }
        .task {
            feed.prepare(playlists: playlists)
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_PAD_TV_DEMO=1 造几个频道与整点节目，验证网格排版。
            if ProcessInfo.processInfo.environment["LUMA_DEV_PAD_TV_DEMO"] == "1" {
                feed.applyDemoGuide()
            }
            #endif
        }
        .onChange(of: playlists.map(\.urlString)) { _, _ in
            feed.prepare(playlists: playlists)
        }
    }

    // MARK: - 频道列

    private var channelColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("直播")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text(channels.isEmpty ? "还没有源" : "\(channels.count) 个频道")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer()
                if isLoading { ProgressView().controlSize(.mini) }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            if let first = errors.first {
                Text(first)
                    .font(.system(size: 10))
                    .foregroundStyle(theme.danger)
                    .lineLimit(2)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(channels) { channel in
                        Button { selectedID = channel.id } label: {
                            HStack(spacing: 9) {
                                Text(channel.name)
                                    .font(.system(size: 12, weight: selected?.id == channel.id ? .semibold : .regular))
                                    .foregroundStyle(selected?.id == channel.id ? theme.text : theme.text2)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16)
                            .frame(height: 34)
                            .background(selected?.id == channel.id ? theme.surface2 : .clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
        }
        .frame(width: 236)
        .frame(maxHeight: .infinity)
        .background(theme.surface)
    }

    // MARK: - 节目单

    @ViewBuilder
    private var guideArea: some View {
        if channels.isEmpty && playlists.isEmpty {
            hint("tv", title: "还没有直播源",
                 detail: "直播源在主机端配置；接入后这里显示频道列 + 时段节目单。")
        } else if channels.isEmpty && isLoading {
            ProgressView().controlSize(.large).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if channels.isEmpty {
            hint("tv", title: "频道拉取失败",
                 detail: errors.first ?? "检查直播源地址后重试。")
        } else {
            // 所有频道铺成一张时间网格：左列固定频道名，右侧节目块按时长铺开。
            PadEPGGrid(channels: channels, epg: epg, selectedID: selected?.id,
                       onSelect: { channel in selectedID = channel.id },
                       onPlay: { channel, program in
                           playProgram(program, channel: channel)
                       })
        }
    }

    // MARK: - 播放

    /// 和 iPhone 电视页同一个入口：直播带节目单，回看走 catchup 模板。
    private func play(_ channel: MobileChannel) {
        MobileProgressStore.shared.recordVisit(sourceID: channel.tv.playlistID,
                                               itemID: channel.id,
                                               title: channel.name,
                                               coverURL: channel.logo ?? "")
        // 与 iPhone / Mac 一致：频道墙一起带进播放器，顶栏显示台号 / 台标 / 节目并把换台打开。
        player.play(.tvLive(channel: channel,
                            wall: feed.channels,
                            playlists: playlists,
                            epgURLString: guide(for: channel).epgURLString))
    }

    private func playProgram(_ program: TVEPGProgram, channel: MobileChannel) {
        if program.isLive || program.start > Date() {
            play(channel)
            return
        }
        let window = "\(PadTVClock.string(from: program.start))–\(PadTVClock.string(from: program.end))"
        Task { @MainActor in
            guard let target = await MobilePlaybackTarget.tvCatchUpResolved(channel: channel,
                                                                            program: program,
                                                                            wall: feed.channels,
                                                                            playlists: playlists,
                                                                            epgURLString: guide(for: channel).epgURLString,
                                                                            window: window) else {
                toast.show(channel.tv.catchUpSource?.isEmpty == false
                           ? "回看地址展开失败"
                           : TVCNTVCatchUp.supports(channel.tv)
                           ? "这档节目没有央视官方回看"
                           : "\(channel.name) 没有回看地址，只能看直播")
                return
            }
            MobileProgressStore.shared.recordVisit(sourceID: channel.tv.playlistID,
                                                   itemID: "\(channel.id)-\(program.id)",
                                                   title: "\(channel.name) · \(program.title)",
                                                   coverURL: channel.logo ?? "")
            player.play(target)
        }
    }

    private func guide(for channel: MobileChannel) -> MobilePlaybackGuide {
        let playlist = playlists.first { $0.id == channel.tv.playlistID } ?? playlists.first
        return MobilePlaybackGuide(channelName: channel.name,
                                   tv: channel.tv,
                                   epgURLString: playlist.flatMap { MobileEPG.feedURLs(for: [$0]).first })
    }

    private func hint(_ icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34))
                .foregroundStyle(theme.text4)
            Text(title).font(.system(size: 13.5, weight: .semibold))
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text3)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bg)
    }
}

// MARK: - 电视数据源

/// 电视页的时钟：节目单与播放器顶栏共用。
private enum PadTVClock {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    static func string(from date: Date) -> String { formatter.string(from: date) }
}

/// 电视页的共享数据：频道墙与节目单只拉一次，切页 / 回退都直接复用。
///
/// 速度策略（进入电视页不再卡主线程）：
/// 1. 第一次进：M3U 磁盘缓存的后台解析先铺频道墙，解析不再压在 main；
/// 2. 节目单先并行读本地快照，网络回来再替换；
/// 3. 频道 10 分钟、节目单 30 分钟内不重复联网；
/// 4. 切走页面时取消拉取，但已拿到的结果留在 feed 里，回来秒开。
@Observable
@MainActor
final class PadTVFeed {
    static let shared = PadTVFeed()

    private(set) var channels: [MobileChannel] = []
    private(set) var epg = TVEPGData(programs: [], channelNames: [:])
    private(set) var errors: [String] = []
    private(set) var isLoading = false

    private var signature = ""
    private var channelsRefreshedAt: Date?
    private var epgRefreshedAt: Date?
    private var task: Task<Void, Never>?

    private let channelMaxAge: TimeInterval = 10 * 60
    private let epgMaxAge: TimeInterval = 30 * 60

    /// 与 iPhone / Mac 同一套合并设置：优选源 + 默认最优源。
    private var preferredSourceID: UUID? { MobileSourceStore.shared.preferredPlaylistID }
    private var preferBestSource: Bool {
        UserDefaults.standard.object(forKey: SettingsKeys.mobileTVPreferBestSource) as? Bool ?? true
    }

    func prepare(playlists: [TVPlaylist], force: Bool = false) {
        guard !playlists.isEmpty else {
            if !signature.isEmpty {
                signature = ""
                channels = []
                epg = TVEPGData(programs: [], channelNames: [:])
                errors = []
                channelsRefreshedAt = nil
                epgRefreshedAt = nil
            }
            task?.cancel()
            task = nil
            isLoading = false
            return
        }

        let freshSignature = playlists.map { "\($0.id.uuidString)|\($0.urlString)" }.joined(separator: ",")
            // 优选源 / 默认最优源切换后也要重新并墙，否则 iPad 会停在旧的合并结果上。
            + "|best:\(preferBestSource)|pref:\(preferredSourceID?.uuidString ?? "-")"
        if freshSignature != signature {
            signature = freshSignature
            channels = []
            epg = TVEPGData(programs: [], channelNames: [:])
            errors = []
            channelsRefreshedAt = nil
            epgRefreshedAt = nil
            task?.cancel()
            task = nil
        }

        let channelsFresh = channelsRefreshedAt.map { Date().timeIntervalSince($0) < channelMaxAge } ?? false
        let epgFresh = epgRefreshedAt.map { Date().timeIntervalSince($0) < epgMaxAge } ?? false
        if !force && !channels.isEmpty && channelsFresh && epgFresh { return }
        guard task == nil else { return }

        isLoading = true
        let list = playlists
        task = Task { [weak self] in
            await self?.reload(playlists: list, force: force)
        }
    }

    private func reload(playlists: [TVPlaylist], force: Bool) async {
        let identity = signature
        defer {
            isLoading = false
            task = nil
        }

        // 1. 磁盘缓存：M3U 解析很重，放到后台线程；哪个源先解析完就先并进墙里。
        if channels.isEmpty {
            var parsed: [[MobileChannel]] = []
            await withTaskGroup(of: (Int, [MobileChannel]).self) { group in
                for (index, playlist) in playlists.enumerated() {
                    group.addTask {
                        (index, MobileIPTVClient.cachedChannels(for: playlist))
                    }
                }
                for await (_, list) in group {
                    guard !Task.isCancelled, identity == signature else { return }
                    guard !list.isEmpty else { continue }
                    parsed.append(list)
                    channels = MobileIPTVClient.merge(parsed,
                                                      preferred: preferredSourceID,
                                                      bestQuality: preferBestSource)
                }
            }
            guard !Task.isCancelled, identity == signature else { return }
        }

        // 2. 节目单快照：多份并行读盘，读到一份就先排一份。
        if epg.programs.isEmpty {
            let feeds = MobileEPG.feedURLs(for: playlists)
            var cachedFeeds: [TVEPGData] = []
            await withTaskGroup(of: TVEPGData?.self) { group in
                for url in feeds {
                    group.addTask { await MobileEPG.cached(urlString: url) }
                }
                for await data in group {
                    guard !Task.isCancelled, identity == signature else { return }
                    guard let data, !data.programs.isEmpty else { continue }
                    cachedFeeds.append(data)
                    epg = MobileEPG.merge(cachedFeeds)
                }
            }
            guard !Task.isCancelled, identity == signature else { return }
        }

        // 3. 网络：频道 10 分钟、节目单 30 分钟内不重复拉。
        let needChannels = force
            || channelsRefreshedAt.map { Date().timeIntervalSince($0) >= channelMaxAge } ?? true
        if needChannels {
            var collected: [String] = []
            for await result in MobileIPTVClient.stream(playlists: playlists,
                                                        preferred: preferredSourceID,
                                                        bestQuality: preferBestSource) {
                guard !Task.isCancelled, identity == signature else { return }
                channels = result.channels
                collected = result.errors
            }
            guard !Task.isCancelled, identity == signature else { return }
            errors = collected
            channelsRefreshedAt = Date()
        }

        let needEPG = force
            || epgRefreshedAt.map { Date().timeIntervalSince($0) >= epgMaxAge } ?? true
        if needEPG {
            let feeds = MobileEPG.feedURLs(for: playlists)
            var feedsData: [TVEPGData] = []
            // 多份节目单并行拉：坏源超时不再拖住另一份。
            await withTaskGroup(of: TVEPGData?.self) { group in
                for url in feeds {
                    group.addTask { await MobileEPG.refreshIfNeeded(urlString: url) }
                }
                for await data in group {
                    guard !Task.isCancelled, identity == signature else { return }
                    guard let data, !data.programs.isEmpty else { continue }
                    feedsData.append(data)
                    epg = MobileEPG.merge(feedsData)
                }
            }
            guard !Task.isCancelled, identity == signature else { return }
            if !feedsData.isEmpty {
                epg = MobileEPG.merge(feedsData)
                epgRefreshedAt = Date()
            }
        }
    }

    #if DEBUG
    /// 截图用：造几个频道与整点节目，验证网格排版。
    func applyDemoGuide() {
        guard ProcessInfo.processInfo.environment["LUMA_DEV_PAD_TV_DEMO"] == "1" else { return }
        let names = ["央视一套", "央视十三套", "湖南卫视", "东方卫视", "凤凰中文", "求索纪录"]
        let demo = names.enumerated().map { index, name in
            MobileChannel(tv: TVChannel(id: "demo-\(index)",
                                        name: name,
                                        group: "演示",
                                        streamURL: "https://example.com/demo.m3u8",
                                        headers: [:],
                                        isHLS: true,
                                        qualityLabel: "1080P",
                                        playlistID: UUID(),
                                        region: .mainland,
                                        tvgID: "demo-\(index)"))
        }
        channels = demo

        let hour = Calendar.current.dateInterval(of: .hour, for: Date())?.start ?? Date()
        var programs: [TVEPGProgram] = []
        for (index, channel) in demo.enumerated() {
            var cursor = hour.addingTimeInterval(-3600)
            var sequence = 0
            while cursor < hour.addingTimeInterval(6 * 3600) {
                let minutes = [30, 60, 45, 90][(index + sequence) % 4]
                programs.append(TVEPGProgram(id: "\(channel.id)-\(sequence)",
                                             channelID: channel.id,
                                             title: "\(channel.name) · 第 \(sequence + 1) 档",
                                             start: cursor,
                                             end: cursor.addingTimeInterval(TimeInterval(minutes) * 60)))
                cursor = cursor.addingTimeInterval(TimeInterval(minutes) * 60)
                sequence += 1
            }
        }
        epg = TVEPGData(programs: programs, channelNames: [:])
    }
    #endif
}

// MARK: - 直播源

/// 直播源管理：复用 iPhone 的 `TVSourcesPage`，外边按它的路由补一层导航栈。
/// 这样从列表点进某个源时，仍然能 push 到和手机同一页的频道列表。
struct PadTVSourcesView: View {
    @State private var path: [MobileSourceRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            TVSourcesPage(path: $path)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: MobileSourceRoute.self) { route in
                    switch route {
                    case .television(let playlist):
                        MobileTVChannelsView(playlist: playlist)
                    default:
                        EmptyView()
                    }
                }
        }
    }
}

// MARK: - 查看器

/// 查看器要打开的整组：分类网格给整组，卡片类入口只给一张。
struct PadViewerTarget: Identifiable {
    let id = UUID()
    let assets: [HostAssetSummary]
    let index: Int
}

struct PadAssetViewer: View {
    let assets: [HostAssetSummary]
    let client: HostClient?
    @Environment(\.dismiss) private var dismiss
    @Environment(MobilePlaybackCenter.self) private var playback
    @Environment(PhoneToast.self) private var toast
    @State private var index: Int
    @State private var image: Image?
    @State private var failed = false
    @State private var resolving = false

    init(assets: [HostAssetSummary], startIndex: Int, client: HostClient?) {
        self.assets = assets
        self.client = client
        _index = State(initialValue: min(max(0, startIndex), max(0, assets.count - 1)))
    }

    private var asset: HostAssetSummary {
        assets[min(index, max(0, assets.count - 1))]
    }

    var body: some View {
        ZStack {
            MobileTokens.Color.mediaBg.ignoresSafeArea()

            Group {
                if let image {
                    image.resizable().scaledToFit()
                } else if failed {
                    ContentUnavailableView("缩略图读取失败", systemImage: "exclamationmark.triangle",
                                           description: Text("主机可能已离线。"))
                        .colorScheme(.dark)
                } else {
                    ProgressView().controlSize(.large).tint(.white)
                }
            }
            .padding(24)
            .opacity(asset.isVideo ? 0.5 : 1)
            // 整组左右翻：手势挂在图上，别抢播放键的点击。
            .gesture(
                DragGesture(minimumDistance: 30)
                    .onEnded { value in
                        guard assets.count > 1 else { return }
                        if value.translation.width < -60 { step(1) }
                        else if value.translation.width > 60 { step(-1) }
                    }
            )

            // 视频：和 iPhone 查看器一样，点大播放键向主机换票据再交给全局播放器。
            if asset.isVideo {
                Button { playVideo() } label: {
                    VStack(spacing: 10) {
                        ZStack {
                            Circle().fill(.white.opacity(0.16)).frame(width: 64, height: 64)
                            if resolving {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .offset(x: 2)
                            }
                        }
                        Text("播放 · \(timecode(asset.durationMs))")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                .buttonStyle(.plain)
                .disabled(resolving)
            }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(.white.opacity(0.13), in: Circle())
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(asset.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("\(asset.width)×\(asset.height) · \(asset.isVideo ? "视频" : "照片")")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.62))
                    }
                    Spacer()
                    if assets.count > 1 {
                        Button { step(-1) } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 30, height: 30)
                                .foregroundStyle(.white.opacity(index > 0 ? 0.9 : 0.3))
                                .background(.white.opacity(0.10), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(index == 0)
                        Text("\(index + 1) / \(assets.count)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.72))
                        Button { step(1) } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 30, height: 30)
                                .foregroundStyle(.white.opacity(index < assets.count - 1 ? 0.9 : 0.3))
                                .background(.white.opacity(0.10), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(index >= assets.count - 1)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(LinearGradient(colors: [.black.opacity(0.62), .clear],
                                           startPoint: .top, endPoint: .bottom))
                Spacer()
            }
        }
        .task(id: asset.id) {
            image = nil
            failed = false
            guard let client else { failed = true; return }
            if let data = try? await client.thumbnail(id: asset.id, pixel: 1024),
               let decoded = MobileImage.decode(data) {
                image = decoded
            } else {
                failed = true
            }
        }
    }

    /// 左右翻一张：到边界就停住，不循环。
    private func step(_ delta: Int) {
        let next = min(max(0, index + delta), assets.count - 1)
        guard next != index else { return }
        withAnimation(.easeOut(duration: 0.18)) { index = next }
    }

    /// 和 iPhone 查看器同一套：换票据 → 拼绝对地址 → 带 Bearer 交给全局播放器。
    private func playVideo() {
        guard let client else { return }
        resolving = true
        Task {
            defer { Task { @MainActor in resolving = false } }
            guard let ticket = try? await client.playbackTicket(id: asset.id) else {
                await MainActor.run { toast.show("连不上主机 · 稍后再试") }
                return
            }
            let absolute = URL(string: ticket.url, relativeTo: client.endpoint.baseURL)?.absoluteString
                ?? ticket.url
            var headers: [String: String] = [:]
            if let token = client.token, !token.isEmpty {
                headers["Authorization"] = "Bearer \(token)"
            }
            await MainActor.run {
                playback.play(MobilePlaybackTarget(title: asset.name,
                                                   subtitle: nil,
                                                   url: absolute,
                                                   headers: headers,
                                                   containerExtension: ticket.containerPathExtension,
                                                   danmakuAssetID: asset.id))
                dismiss()
            }
        }
    }

    private func timecode(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
#endif