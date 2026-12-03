#if os(iOS)
import SwiftUI
import UIKit
import LumaDomain
import LumaRemoteClient
import LumaMobileKit

/// iPhone 根视图：底部五 Tab（图库 / 电视 / 影院 / 资源 / 我的），
/// AI 助手不再占用 Tab，而是以全局光球的形式浮在任意页面之上。
public struct PhoneRootView: View {
    @State private var model: MobileHostModel
    @State private var tab: PhoneTab = .cinema
    /// 进过一次的页签就常驻：切回来不再重建，滚动位置保留，也不会出现「下拉后切页签白屏」。
    @State private var visitedTabs: Set<PhoneTab> = [.cinema]
    @State private var librarySegment: LibrarySegment = .photos
    @State private var showPairing = false
    @State private var toast = PhoneToast()
    /// 全局播放器：铺在根视图上，横屏与投屏才能生效。
    @State private var playback = MobilePlaybackCenter()
    @State private var aiOpen = false
    @State private var aiSeed: String?
    @State private var aiContext: PhoneTab = .library
    @AppStorage(SettingsKeys.mobileAppearance) private var appearanceRaw = PhoneAppearance.light.rawValue
    /// 问 AI 的光球：默认关闭，想用再从「我的 › 外观与系统」里打开；位置记在本机。
    @AppStorage(SettingsKeys.mobileAssistantOrb) private var showsOrb = false
    @AppStorage(SettingsKeys.mobileOrbDX) private var orbDX = 0.0
    @AppStorage(SettingsKeys.mobileOrbDY) private var orbDY = 0.0
    /// 功能拾起：关掉的页签不再出现（数据不删）。
    @AppStorage(SettingsKeys.mobileFeatureLibrary) private var featureLibrary = true
    @AppStorage(SettingsKeys.mobileFeatureTV) private var featureTV = true
    @AppStorage(SettingsKeys.mobileFeatureCinema) private var featureCinema = true
    @AppStorage(SettingsKeys.mobileFeatureResource) private var featureResource = true
    /// 夜览：整页压一层暖色，降低晚上看片的刺激。
    @AppStorage(SettingsKeys.mobileNight) private var nightMode = false
    @AppStorage(SettingsKeys.mobileMotion) private var motionEnabled = true
    @State private var orbDrag: CGSize = .zero
    /// 底部 Tab 的选中胶囊：切页签时在选项之间滑动。
    @Namespace private var tabPill
    @Environment(\.colorScheme) private var systemScheme
    /// 回到前台时补拉一次主机源清单：Mac 上刚加的站点不用重启 App 才出现。
    @Environment(\.scenePhase) private var scenePhase
    /// 首次进入前台（冷启动）不算「从系统设置回来」，见下方 onChange。
    @State private var didActivate = false

    public init(model: MobileHostModel) {
        _model = State(initialValue: model)
        // 电视 / 影院 / 资源的上部 tab 只是浏览位置，不该跨会话记住：每次冷启动回到默认。
        MobileSubtabMemory.resetAll()
    }

    private var appearance: PhoneAppearance {
        PhoneAppearance(rawValue: appearanceRaw) ?? .light
    }

    private var appearanceBinding: Binding<PhoneAppearance> {
        Binding(get: { appearance }, set: { appearanceRaw = $0.rawValue })
    }

    private var theme: PhoneTheme {
        PhoneTheme.resolve(appearance, system: systemScheme)
    }

    /// 截图与冒烟用：`SIMCTL_CHILD_LUMA_DEV_GRID=1` 打开跨平台网格探针。
    private var showsGridProbe: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["LUMA_DEV_GRID"] == "1"
        #else
        false
        #endif
    }

    private var colorSchemeOverride: ColorScheme? {
        switch appearance {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            theme.bg.ignoresSafeArea()

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // 悬浮胶囊栏浮在页面上：给内容留出它的高度，滚到底不会被挡住。
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear.frame(height: 80)
                }
                // 播放器是铺在最上层的全屏层：进入播放时把底下的页面藏掉，
                // 转横屏时那一帧重排（剧照、剧集列表往右挪）就不会漏到画面上。
                .opacity(playback.target == nil ? 1 : 0)

            // 底部渐隐：内容滚到栏后自然淡出，玻璃胶囊不会压在半截海报上。
            // 拖动时内容一直在动，这里要压得住，图标和文字才始终看得清。
            LinearGradient(stops: [
                .init(color: theme.bg.opacity(0), location: 0),
                .init(color: theme.bg.opacity(0.42), location: 0.55),
                .init(color: theme.bg.opacity(0.78), location: 1)
            ], startPoint: .top, endPoint: .bottom)
                .frame(height: 132)
                .frame(maxWidth: .infinity)
                .padding(.bottom, -30)
                .allowsHitTesting(false)
                .opacity(playback.target == nil ? 1 : 0)

            tabBar
                .padding(.horizontal, 16)
                // 贴着 home indicator 上沿，和地图底栏一样尽量往下靠。
                .padding(.bottom, -6)
                .opacity(playback.target == nil ? 1 : 0)

            // 临时探针：SIMCTL_CHILD_LUMA_DEV_GRID=1 时整屏换成 Mac 那套照片网格，
            // 用来验证 `LumaDesign` / `LumaGrid` 在 iPhone 上能链接、能出图。
            if showsGridProbe {
                PhoneGridProbe(model: model)
                    .zIndex(50)
            }

            if showsOrb && !aiOpen && model.isOnline {
                PhoneAIOrb {
                    askAI(tab: tab, question: nil)
                }
                .scaleEffect(0.74)
                .offset(x: orbDX + orbDrag.width, y: orbDY + orbDrag.height)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 16)
                .padding(.bottom, 82)
                .gesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in orbDrag = value.translation }
                        .onEnded { value in
                            orbDX = min(40, max(-280, orbDX + value.translation.width))
                            orbDY = min(40, max(-520, orbDY + value.translation.height))
                            orbDrag = .zero
                        }
                )
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }

            if aiOpen {
                PhoneAILayer(model: model, context: aiContext, seed: aiSeed) {
                    closeAI()
                }
                .transition(.opacity)
            }

            if let message = toast.message {
                PhoneToastView(message: message)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 92)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if nightMode {
                Color(red: 1.0, green: 0.63, blue: 0.24)
                    .opacity(0.10)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .blendMode(.softLight)
            }
        }
        .environment(\.phoneTheme, theme)
        .environment(toast)
        .environment(playback)
        // 播放器单独占一层窗口：无论当前是 push 页、sheet 还是全屏搜索，
        // 播放窗口都一定在最上面；关闭时窗口一起收掉，不会出现「只出声不出画面」。
        .onChange(of: playback.target?.id, initial: true) { _, _ in
            if playback.target != nil {
                PlayerWindowPresenter.shared.show(center: playback, client: model.client)
            }
        }
        .preferredColorScheme(colorSchemeOverride)
        .transaction { transaction in
            if !motionEnabled { transaction.disablesAnimations = true }
        }
        .onChange(of: visibleTabs) { _, tabs in
            if !tabs.contains(tab) { tab = tabs.first ?? .me }
        }
        .animation(.easeOut(duration: 0.22), value: toast.message)
        .onChange(of: model.notice?.id) { _, _ in
            guard let text = model.notice?.text else { return }
            toast.show(text)
        }
        // 主机上的源会变：回前台、切页签时补拉源清单，不动图库条目。
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            // 冷启动那一次不算「从系统设置回来」：这时还没进图库，
            // 提前碰 PhotoKit 会让「照片」权限弹窗盖在开屏上。
            guard didActivate else {
                didActivate = true
                return
            }
            // 去系统设置补授相册权限后回来，本机照片要立刻补上。
            MobileLocalLibrary.shared.refreshAccessAndReloadIfNeeded()
            Task {
                await model.refreshSources()
                await model.refreshIfStale()
                // 回前台顺手检查节目单：过期（12 小时）才会真的下载。
                await MobileEPG.prewarm(playlists: MobileSourceStore.shared.television)
                MobileWidgetFeedScheduler.refresh(model: model, after: 8)
            }
        }
        .onChange(of: model.isOnline) { _, online in
            // 刚连上主机：其它页签之前是空的，这里把源清单补上，不用手动刷新。
            guard online else { return }
            Task { await model.refreshSources() }
        }
        .onChange(of: tab) { _, new in
            // 刷新策略：下拉刷新为主，切页签时做一次节流后的自动轻刷。
            Task {
                await model.refreshSources()
                if new == .library || new == .cinema { await model.refreshIfStale() }
            }
            MobileWidgetFeedScheduler.refresh(model: model, after: 12)
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: aiOpen)
        .task {
            applyDebugTabIfNeeded()
            model.restore()
            MobileSourceStore.shared.importDocumentsIfNeeded()
            // 缓存裁剪放后台：不阻塞首屏，也不影响启动速度。
            Task.detached(priority: .utility) {
                await MobileCache.maintenance()
            }
            // 节目单预缓存：启动时把直播源的 EPG 拉到本地，12 小时内打开节目单直接读盘。
            let tvPlaylists = MobileSourceStore.shared.television
            Task.detached(priority: .utility) {
                await MobileEPG.prewarm(playlists: tvPlaylists)
            }
            // 主屏幕 / 锁屏小组件：等首屏与缓存落定后生成一份快照。
            MobileWidgetFeedScheduler.start(model: model)
            #if DEBUG
            // 验收用：SIMCTL_CHILD_LUMA_DEV_PAIR_URL="luma://pair?addr=…&code=…"
            // 模拟器里没法点系统那条「在拾光中打开？」，用它直接走一遍扫码配对的解析与连接。
            if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_PAIR_URL"],
               let url = URL(string: raw) {
                handlePairURL(url)
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_AI=1 直接展开光幕。
            if ProcessInfo.processInfo.environment["LUMA_DEV_AI"] == "1" {
                aiContext = tab
                aiOpen = true
            }
            // 排障用：SIMCTL_CHILD_LUMA_DEV_PLAY_URL=https://…/index.m3u8
            if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_URL"],
               !raw.isEmpty {
                var target = MobilePlaybackTarget(title: "调试播放", subtitle: nil, url: raw)
                // 截图用：SIMCTL_CHILD_LUMA_DEV_PLAY_INFO=1 造一份刮削详情，检查「本集详情」面板。
                if ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_INFO"] == "1" {
                    target.title = "拾光测试影片"
                    target.subtitle = "第 3 集"
                    target.episodeInfo = MobileEpisodeInfo(
                        itemTitle: "拾光测试影片",
                        episodeLabel: "第 3 集 · 夜航",
                        rating: "8.7",
                        duration: "45 分钟",
                        synopsis: "一段关于光与时间的测试简介：把散落的照片收进同一束光里，"
                            + "在夜里翻到旧时光的那一页。这段文字用来检查简介的折叠与展开，"
                            + "以及在横屏与竖屏下的排版是否稳定。",
                        facts: [MobileEpisodeFact(label: "地区", value: "中国大陆"),
                                MobileEpisodeFact(label: "年份", value: "2026"),
                                MobileEpisodeFact(label: "类型", value: "剧情 / 悬疑"),
                                MobileEpisodeFact(label: "语言", value: "国语")],
                        cast: ["林深", "周晓", "陈默", "许安", "苏晚"],
                        tags: ["夜航", "拾光", "单元剧", "治愈"])
                }
                // 截图用：SIMCTL_CHILD_LUMA_DEV_PLAY_QUEUE=12 造一条剧集队列，检查选集面板。
                let count = Int(ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_QUEUE"] ?? "") ?? 0
                if count > 1 {
                    let queue = MobilePlaybackQueue(index: 0,
                                                    count: count,
                                                    titles: (1...count).map { "第 \($0) 集" }) { _ in nil }
                    playback.play(target, queue: queue)
                } else {
                    playback.play(target)
                }
                // 截图用：SIMCTL_CHILD_LUMA_DEV_PLAY_GUIDE=http://…/epg.xml 带上节目单
                if let epg = ProcessInfo.processInfo.environment["LUMA_DEV_PLAY_GUIDE"], !epg.isEmpty {
                    let channel = TVChannel(id: "test1",
                                            name: "Luma 测试频道",
                                            group: "测试",
                                            streamURL: raw,
                                            headers: [:],
                                            isHLS: raw.contains(".m3u8"),
                                            playlistID: UUID(),
                                            region: .mainland,
                                            tvgID: "test1",
                                            catchUpSource: raw + "?start=${start}&end=${end}")
                    playback.play(MobilePlaybackTarget(title: "Luma 测试频道",
                                                       subtitle: nil,
                                                       url: raw,
                                                       guide: MobilePlaybackGuide(channelName: "Luma 测试频道",
                                                                                  tv: channel,
                                                                                  epgURLString: epg)))
                }
            }
            #endif
        }
        .sheet(isPresented: $showPairing) {
            PairingSheet(model: model)
                .environment(toast)
        }
        .onOpenURL { url in
            // 扫码配对：luma://pair?addr=192.168.1.20:53652&code=123456
            if url.scheme?.lowercased() == "luma", url.host == "pair" {
                handlePairURL(url)
                return
            }
            // 小组件点击：luma://cinema / tv / resource / gallery
            if handleWidgetURL(url) { return }
            do {
                let message = try MobileSourceStore.shared.importFile(at: url)
                toast.show(message)
            } catch {
                toast.show("导入失败：\(error.localizedDescription)")
            }
        }
    }

    private var content: some View {
        ZStack {
            ForEach(PhoneTab.allCases, id: \.self) { item in
                if visitedTabs.contains(item) {
                    let active = item == tab
                    tabContent(item)
                        // 切页签时按方向横向让位：上一屏往左退、下一屏从右侧进，
                        // 光靠透明度变化太轻，用户感觉不到「换了一页」。
                        .offset(x: active ? 0 : tabOffset(for: item))
                        .scaleEffect(active ? 1 : 0.985)
                        .opacity(active ? 1 : 0)
                        .allowsHitTesting(active)
                        .accessibilityHidden(!active)
                        .zIndex(active ? 1 : 0)
                }
            }
        }
        .onChange(of: tab) { old, fresh in
            // 离开电视 / 影院 / 资源时清掉它们记住的上部 tab：下次回来就是默认那一屏。
            MobileSubtabMemory.reset(for: old)
            visitedTabs.insert(fresh)
        }
    }

    /// 页面横向让位的方向：目标页签在当前页右侧就从右边进，反之从左边进。
    private func tabOffset(for item: PhoneTab) -> CGFloat {
        guard let current = PhoneTab.allCases.firstIndex(of: tab),
              let index = PhoneTab.allCases.firstIndex(of: item) else { return 0 }
        return index < current ? -34 : 34
    }

    @ViewBuilder
    private func tabContent(_ item: PhoneTab) -> some View {
        switch item {
        case .library:
            PhoneLibraryView(model: model, segment: $librarySegment, showPairing: $showPairing) {
                askAI(tab: .library, question: nil)
            }
        case .tv:
            PhoneTVView { question in
                askAI(tab: .tv, question: question.isEmpty ? nil : question)
            }
        case .cinema:
            PhoneCinemaView()
        case .resource:
            PhoneResourceStudioView {
                askAI(tab: .resource, question: nil)
            }
        case .me:
            PhoneMeView(model: model, appearance: appearanceBinding) { playlist in
                // 电视足迹：切回电视页，把这个直播源选上，从上次那台继续。
                UserDefaults.standard.set(playlist.id.uuidString, forKey: SettingsKeys.mobileTVSource)
                UserDefaults.standard.set(TVSegment.live.rawValue, forKey: SettingsKeys.mobileTVSegment)
                tab = .tv
            }
        }
    }

    private var visibleTabs: [PhoneTab] {
        PhoneTab.allCases.filter { item in
            switch item {
            case .library: return featureLibrary && model.hostEnables(.library)
            case .tv: return featureTV && model.hostEnables(.television)
            case .cinema: return featureCinema && model.hostEnables(.cinema)
            case .resource: return featureResource && model.hostEnables(.catalog)
            case .me: return true
            }
        }
    }

    /// 底部导航：对齐 iOS 原生「地图」的底部栏——整条悬浮玻璃胶囊、图标在上文字在下，
    /// 选中项是一枚随页签滑动的浅色胶囊；图标统一细线稿，选中换同款实心。
    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(visibleTabs, id: \.self) { item in
                let active = tab == item
                Button {
                    guard tab != item else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    // 先把目标页挂上来（此时还不可见），再切页签，首访也能走完整的进场效果。
                    visitedTabs.insert(item)
                    withAnimation(.easeOut(duration: 0.26)) { tab = item }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: active ? item.selectedIcon : item.icon)
                            // 未选中用细一档的线，选中换实心，和地图底栏同一套层级。
                            .font(.system(size: 22, weight: active ? .regular : .light))
                            .symbolRenderingMode(.monochrome)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(height: 26)
                        Text(item.title)
                            .font(.system(size: 10, weight: .regular))
                    }
                    .foregroundStyle(active ? theme.accent : theme.text2)
                    .padding(.vertical, 7)
                    .padding(.horizontal, 18)
                    // 选中胶囊：只包住图标与文字，切页签时从旧位置滑到新位置。
                    .background {
                        if active {
                            Capsule(style: .continuous)
                                .fill(theme.accent.opacity(theme.isDark ? 0.26 : 0.14))
                                .matchedGeometryEffect(id: "tab.pill", in: tabPill)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background {
            ZStack {
                if #available(iOS 26.0, *) {
                    // 常规玻璃：带一点模糊，滚动时图标与文字不会被底下的画面吃掉。
                    Capsule()
                        .fill(.clear)
                        .glassEffect(.regular, in: Capsule())
                    // 深色下照片会从玻璃里透出来，在玻璃之上再压一层暗底，图标才稳。
                    if theme.isDark {
                        Capsule().fill(Color.black.opacity(0.42))
                    }
                } else {
                    Capsule().fill(.ultraThinMaterial)
                }
            }
        }
        .overlay {
            Capsule().strokeBorder(theme.isDark
                                   ? Color.white.opacity(0.10)
                                   : Color.black.opacity(0.06),
                                   lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(theme.isDark ? 0.50 : 0.10), radius: 18, y: 6)
        // 胶囊自己走弹簧，页面切换仍用上面的 easeOut，两者互不牵连。
        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: tab)
    }

    // MARK: - AI

    private func askAI(tab: PhoneTab, question: String?) {
        // 助手跑在主机上：没连上就不开，免得进去只能看到空壳。
        guard model.isOnline else {
            toast.show("AI 助手需要先连接主机")
            return
        }
        aiContext = tab
        aiSeed = question
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { aiOpen = true }
    }

    private func closeAI() {
        withAnimation(.easeOut(duration: 0.2)) { aiOpen = false }
        aiSeed = nil
    }

    /// 小组件点击：把 `luma://gallery|cinema|tv|resource` 换成对应的底部页签。
    /// 返回 false 时继续走原来的「配置文件导入」分支。
    private func handleWidgetURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "luma" else { return false }
        let target: PhoneTab
        switch (url.host ?? "").lowercased() {
        case "gallery", "library", "photos": target = .library
        case "cinema", "movie", "movies": target = .cinema
        case "tv", "live": target = .tv
        case "resource", "resources", "catalog": target = .resource
        default: return false
        }
        guard visibleTabs.contains(target) else { return true }
        visitedTabs.insert(target)
        withAnimation(.easeOut(duration: 0.26)) { tab = target }
        return true
    }

    /// 扫码配对：Mac 上那张二维码就是这条链接，手机相机扫完直接进来配对。
    /// 这条路径不依赖 Bonjour，所以两端不在同一个网段也能用——只要地址能访问到。
    private func handlePairURL(_ url: URL) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let address = items.first { $0.name == "addr" || $0.name == "address" }?.value ?? ""
        let code = items.first { $0.name == "code" }?.value ?? ""
        guard !address.isEmpty, code.count == 6, code.allSatisfy(\.isNumber) else {
            toast.show("配对链接不完整 · 在 Mac 上重新扫一次")
            return
        }
        Task {
            // 让用户看见进度：配对过程与结果都在「我的 › 主机」页上。
            tab = .me
            await model.pair(address: address, code: code, deviceName: MobileDeviceName.current)
            if case .ready = model.stage {
                toast.show("已连上 \(model.host?.hostName ?? "主机")")
            } else if case .failed(let message) = model.stage {
                toast.show(message)
            }
        }
    }

    /// 截图与冒烟用：`SIMCTL_CHILD_LUMA_DEV_TAB=cinema` 直接落在指定 Tab。
    private func applyDebugTabIfNeeded() {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_LIBRARY_SEGMENT"],
           let segment = LibrarySegment(rawValue: raw) {
            librarySegment = segment
        }
        guard let raw = ProcessInfo.processInfo.environment["LUMA_DEV_TAB"],
              let target = PhoneTab(rawValue: raw)
        else { return }
        tab = target
        #endif
    }
}

enum PhoneTab: String, CaseIterable {
    case library, tv, cinema, resource, me

    var title: String {
        switch self {
        case .library: return "图库"
        case .tv: return "电视"
        case .cinema: return "影院"
        case .resource: return "资源"
        case .me: return "我的"
        }
    }

    /// 底栏图标：统一细线稿、圆角收边；选中换成同一条线的实心版，和地图底栏一个规矩。
    var icon: String {
        switch self {
        case .library: return "photo"
        case .tv: return "tv"
        case .cinema: return "film"
        case .resource: return "square.grid.2x2"
        case .me: return "person"
        }
    }

    var selectedIcon: String {
        switch self {
        case .library: return "photo.fill"
        case .tv: return "tv.fill"
        case .cinema: return "film.fill"
        case .resource: return "square.grid.2x2.fill"
        case .me: return "person.fill"
        }
    }

    /// AI 面板里显示的“当前所在位置”。
    var aiContextLabel: String {
        switch self {
        case .library: return "图库"
        case .tv: return "电视"
        case .cinema: return "影院"
        case .resource: return "资源"
        case .me: return "我的"
        }
    }
}

/// iPad 端仍在用：时间范围。
enum LibraryScope: CaseIterable { case year, month, all }

// MARK: - 上部 tab 的「不记忆」规则

/// 电视 / 影院 / 资源的上部 tab 只是当前浏览位置，不该当成偏好长期记住：
/// 切换底部页签或重新打开 App 都回到默认那一屏，避免切回来还停在上次的筛选里。
enum MobileSubtabMemory {
    static func resetTV() {
        let defaults = UserDefaults.standard
        defaults.set(TVSegment.live.rawValue, forKey: SettingsKeys.mobileTVSegment)
        defaults.set("", forKey: SettingsKeys.mobileTVSource)
        defaults.set("", forKey: SettingsKeys.mobileTVGroup)
    }

    static func resetCinema() {
        let defaults = UserDefaults.standard
        defaults.set(PhoneCinemaView.allTitle, forKey: SettingsKeys.mobileCinemaCategory)
        defaults.set("", forKey: SettingsKeys.mobileCinemaSource)
    }

    static func resetResource() {
        let defaults = UserDefaults.standard
        defaults.set("", forKey: SettingsKeys.mobileResourceSource)
        defaults.set("", forKey: SettingsKeys.mobileResourceGroup)
    }

    static func resetAll() {
        resetTV()
        resetCinema()
        resetResource()
    }

    static func reset(for tab: PhoneTab) {
        switch tab {
        case .tv: resetTV()
        case .cinema: resetCinema()
        case .resource: resetResource()
        case .library, .me: break
        }
    }
}
#endif