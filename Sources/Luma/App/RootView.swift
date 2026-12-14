import SwiftUI
import AppKit
import LumaUI

/// 侧边栏是否展开：工具栏按钮和菜单「显示/隐藏边栏」共用这一份状态。
///
/// 系统自带的 sidebar toggle 在侧边栏收起后会跟着侧边栏一起从工具栏消失，
/// 这时只剩 SwiftUI 的 `columnVisibility` 绑定，用户没有任何入口能再打开。
/// 所以自己持有可见性，按钮常驻，关闭后仍能一键展开。
@MainActor
final class SidebarChrome: ObservableObject {
    @Published var isVisible = true
}

struct RootView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(CloudBrowserModel.self) private var cloud
    @Environment(CatalogBrowserModel.self) private var catalog
    @Environment(IPTVBrowserModel.self) private var tv
    @Environment(ViewerModel.self) private var viewer
    @Environment(AppSettings.self) private var settings
    @EnvironmentObject private var sidebarChrome: SidebarChrome
    @ObservedObject private var aiAssist = AIAssistCenter.shared
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    /// 主窗口与全局空格键监听：相簿 / 媒体类型 / 人物 / 地点等任意照片网格都能用空格打开查看。
    @State private var hostWindow: NSWindow?
    @State private var spaceMonitor: Any?
    /// 当前侧边栏可见性；视频全屏时临时切到 `.detailOnly`，退出后恢复。
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var columnVisibilityBeforeFullScreen: NavigationSplitViewVisibility = .all
    /// 侧边栏重建信号：视频全屏 / 窗口尺寸还原 / 模块总览页切换后，SwiftUI 偶尔会把分栏停在
    /// 「列还在、内容没铺开」的中间态（左侧一片空白）。换个身份强制重建侧边栏内容。
    @State private var sidebarRelayoutToken = 0
    /// 合并短时间内的多次侧边栏重建请求：来回快速切换时只重建最后一次，
    /// 避免每次切换都整棵侧边栏重建、把点击回应拖慢。
    @State private var sidebarRelayoutTask: Task<Void, Never>?
    /// 进入视频全屏前的窗口尺寸，退出全屏后还原。
    @State private var windowFrameBeforeFullScreen: NSRect?
    /// 浮窗尺寸：右下角拖拽调整（窗口本身不再可拖动）。
    @State private var aiFloatingSize = CGSize(width: 880, height: 740)
    @State private var aiFloatingSizeBase = CGSize(width: 880, height: 740)
    /// 侧栏拖宽：拖动开始时记一次基准，避免每次增量叠加。
    @State private var aiDockWidthBase: Double?
    /// 网格 → 查看器的补间（打开照片时短暂出现，结束后移除）。
    @State private var matchMove: MatchMoveRequest?
    /// 补间清理任务：连点两张照片时后一次要能覆盖前一次。
    @State private var matchMoveCleanup: Task<Void, Never>?
    /// 关闭查看器时 viewerID 已经置空，转场还需要知道刚关掉的是哪一张。
    @State private var lastViewerPhotoID: UUID?

    var body: some View {
        @Bindable var store = store
        ZStack {
            if store.needsLibrarySetup {
                LibrarySetupView()
                    .environment(store)
                    .toolbar(.hidden, for: .windowToolbar)
                    .transition(.opacity)
            } else if store.libraryPickerOnLaunch {
                // 启动占位：选定图库之前不打开任何图库。此时主窗口已被选取图库窗口整窗隐藏，
                // 这里的空白环境光只兜住隐藏生效前一瞬间的画面。
                LumaAmbientBackground()
                    .toolbar(.hidden, for: .windowToolbar)
                    .transition(.opacity)
            } else {
                mainContent
            }

            ToastView()
                .zIndex(4)

            // 删除前的确认卡片：盖在网格、查看器与编辑器之上，确认后才真正删除。
            if let request = store.pendingDeletion {
                DeleteConfirmOverlay(request: request)
                    .environment(store)
                    .environment(settings)
                    .transition(.opacity)
                    .zIndex(8)
            }

            // 断开系统图库 / 网络存储前的确认卡片。
            if let request = store.pendingDisconnect {
                DisconnectConfirmOverlay(request: request)
                    .environment(store)
                    .environment(settings)
                    .transition(.opacity)
                    .zIndex(8)
            }
        }
        .sheet(isPresented: Bindable(catalog).showWizard) {
            CatalogWizardView()
                .environment(catalog)
                .environment(store)
        }
        // 粘贴 Cookie：Wuso / V2PH 不在应用内登录，从浏览器复制 Cookie 粘进来，
        // 保存后自动续期会带着这份登录态在后台重新访问站点。
        .sheet(item: Bindable(catalog).cookiePromptSource) { source in
            CatalogCookiePasteSheet(source: source) { cookie in
                catalog.applyCookie(for: source, cookie: cookie, expiresAt: nil)
                catalog.dismissCookiePrompt()
            }
        }
        .sheet(isPresented: Bindable(tv).showWizard) {
            TVSourceWizardView()
                .environment(tv)
                .environment(store)
        }
        .sheet(isPresented: $store.showNewAlbumSheet) {
            NewAlbumSheet()
                .environment(store)
        }
        // 「新建图库」复用首次启动的建库流程（能力 → 位置并创建），
        // 不再另造一套表单；建好后立刻切到新图库。
        .sheet(isPresented: $store.showNewLibrarySheet) {
            LibrarySetupView(creatingAdditionalLibrary: true)
                .environment(store)
                .environment(settings)
        }
        .sheet(isPresented: $store.showKeywordManager) {
            KeywordManagerView()
                .environment(store)
        }
        .sheet(item: $store.systemToolsRequest) { request in
            SystemToolsSheet(request: request)
                .environment(store)
        }
        // 命名弹窗由根视图统一呈现：⌘⇧N、侧边栏右键都写同一个状态，
        // 侧边栏收起时也要能弹出。
        .sheet(item: $store.namePrompt) { payload in
            NamePromptSheet(payload: payload)
                .environment(store)
        }
        .sheet(isPresented: $store.showCompressionSheet) {
            CompressionSheetView()
                .environment(store)
        }
        // 视频编辑（C2 最小集）：裁剪 / 静音 / 封面 / 导出副本。
        .sheet(isPresented: Binding(get: { store.videoEditPhotoID != nil },
                                    set: { if !$0 { store.videoEditPhotoID = nil } })) {
            if let id = store.videoEditPhotoID, let photo = store.anyPhoto(id: id) {
                VideoEditSheet(photo: photo)
                    .environment(store)
            }
        }
        // 实况编辑（C3 最小集）：关键帧 / 静音 / 裁剪前 3 秒。
        .sheet(isPresented: Binding(get: { store.liveEditPhotoID != nil },
                                    set: { if !$0 { store.liveEditPhotoID = nil } })) {
            if let id = store.liveEditPhotoID, let photo = store.anyPhoto(id: id) {
                LiveEditSheet(photo: photo)
                    .environment(store)
            }
        }
        .sheet(isPresented: $store.showShortcutHelp) {
            ShortcutHelpView(showsCloseButton: true)
        }
        // 「打开磁力链接…」：应用内的小卡片，不弹系统告警。
        .sheet(isPresented: $store.showMagnetPrompt) {
            MagnetPromptSheet()
                .environment(store)
        }
        // 功能缺运行时 / 模型：统一确认卡，确认后下载进左下角任务中心。
        .sheet(item: Binding(get: { store.dependencyGate.pending },
                             set: { if $0 == nil { store.dependencyGate.cancel() } })) { requirement in
            DependencyPromptSheet(requirement: requirement)
                .environment(store)
        }
        // 六个一次性 AI 辅助里从查看器发起的两个：分享文案 / 关键词补全。
        .sheet(isPresented: $aiAssist.showShareSheet) {
            AIShareCopySheet()
                .environment(store)
        }
        .sheet(isPresented: $aiAssist.showKeywordSheet) {
            AIKeywordSheet()
                .environment(store)
        }
        .sheet(isPresented: $aiAssist.showPlaceSheet) {
            AIPlaceSuggestionSheet()
                .environment(store)
        }
        // 事件三元组：从相册 / 文件夹右键发起，或由助手工具触发。
        .sheet(isPresented: $aiAssist.showEventSheet) {
            EventTripleSheet()
                .environment(store)
        }
        // 影院顶栏控制台触发的两个只读面板。
        .sheet(isPresented: $store.cinemaWatchPlanVisible) {
            CinemaWatchPlanSheet(scope: store.cinemaConsoleScope)
                .environment(store)
        }
        .sheet(isPresented: $store.cinemaGapReportVisible) {
            CinemaGapSheet(scope: store.cinemaConsoleScope)
                .environment(store)
        }
        // 任务中心挂在主窗口：助手收起后，从菜单打开仍能看到运行中的任务。
        .sheet(isPresented: $store.showAITaskCenter) {
            AITaskCenterSheet()
                .environment(store)
                .environment(settings)
        }

        .sheet(isPresented: $store.showBeautyPanel) {
            BeautyRecommendView()
                .environment(store)
                .environment(settings)
        }
        .sheet(isPresented: Bindable(cloud).showSheet) {
            CloudConnectSheet()
                .environment(store)
        }
        .sheet(isPresented: Bindable(cloud).showWizard) {
            CloudSetupWizardView()
                .environment(store)
        }
        // Cookie / 令牌失效：原地重新登录，保存后自动刷新当前网盘。
        .sheet(item: Bindable(cloud).reauthMount) { mount in
            CloudCookieReauthView(mount: mount)
                .environment(store)
        }
        .sheet(item: Bindable(cloud).nameRequest) { request in
            CloudNameSheet(request: request)
                .environment(store)
        }
        .sheet(item: $store.editingSmartAlbum) { album in
            SmartAlbumEditorView(album: album)
                .environment(store)
        }
        .sheet(isPresented: $store.showBatchChangeSheet) {
            BatchChangeView()
                .environment(store)
        }
        .sheet(isPresented: $store.showExportSheet) {
            ExportOptionsView()
                .environment(store)
        }
        .sheet(isPresented: $store.showPhotoPicker) {
            PhotoPickerSheet()
                .environment(store)
                .frame(minWidth: 760, minHeight: 520)
        }
        // 相簿 / 网格右键「手动匹配…」：不用先进入影院，直接在当前窗口完成匹配。
        .sheet(item: $store.cinemaQuickMatch) { request in
            CinemaMatchSheet(photos: request.photos) {
                store.cinemaQuickMatch = nil
            }
            .environment(store)
        }
        .onChange(of: store.showImportSheet) { _, visible in
            if visible {
                openWindow(id: "import")
            } else {
                dismissWindow(id: "import")
            }
        }
        .onChange(of: store.importPanelOpenRequest) { _, _ in
            openWindow(id: "import")
        }
        .onChange(of: store.showLibraryPicker) { _, visible in
            syncLibraryPickerWindow(visible: visible)
        }
        // 视频全屏：进入系统全屏时收起侧边栏，退出时恢复进入前的状态。
        // 用 willEnter 而不是 didEnter：侧边栏与系统全屏动画同时开始，避免先看到一条完整侧边栏。
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { note in
            guard let window = note.object as? NSWindow, window === hostWindow else { return }
            FullScreenDiagnostics.log("willEnter frame=\(window.frame)")
            beginVideoImmersiveFullScreenIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            guard let window = note.object as? NSWindow, window === hostWindow else { return }
            FullScreenDiagnostics.log("didExit frame=\(window.frame)")
            endVideoImmersiveFullScreen()
            restoreWindowFrameAfterFullScreen()
            // 全屏进出 + 窗口 frame 还原之后，分栏偶尔不再给侧边栏铺内容：
            // 等回位动画结束再重建一次侧边栏，避免左侧留一片空白。
            nudgeSidebarLayout(after: 0.9)
        }
        // 工具栏从隐藏切回可见时，SwiftUI 偶尔不会把自定义项重新挂回去
        // （影院控制台整条不见）：主动让 AppKit 校验一次可见项。
        .onChange(of: toolbarHidden) { _, hidden in
            guard !hidden, let window = hostWindow else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                window.toolbar?.validateVisibleItems()
            }
        }
        .onChange(of: viewer.viewerID) { _, newValue in
            handleViewerIDChange(newValue)
        }
        .onOpenURL { url in
            // 桌面小组件点击：luma://gallery / cinema / tv / resource
            if url.scheme?.lowercased() == "luma" {
                switch (url.host ?? "").lowercased() {
                case "gallery", "library", "photos":
                    store.sidebarItem = .library
                    return
                case "cinema", "movie", "movies":
                    store.sidebarItem = .cinema
                    return
                case "tv", "live":
                    store.sidebarItem = .iptv
                    return
                case "resource", "resources", "catalog":
                    store.sidebarItem = .catalogSources
                    return
                default:
                    break
                }
            }
            store.handleOpenedLibrary(url)
        }
        .task(id: store.visibleCount) {
            guard ProcessInfo.processInfo.environment["LUMA_OPEN_FIRST"] != nil,
                  store.viewerID == nil else { return }
            let wantsVideo = ProcessInfo.processInfo.environment["LUMA_OPEN_VIDEO"] != nil
            let target = wantsVideo
                ? store.visiblePhotos.first(where: { $0.isVideo })
                : store.visiblePhotos.first(where: { !$0.isVideo })
            guard let target else { return }
            store.openViewer(target.id)
        }
        // 环境变量驱动的界面性能基准：自动切换场景、滚动并输出 JSON 报告。
        #if DEBUG
        .task {
            guard let reportPath = ProcessInfo.processInfo.environment["LUMA_UI_BENCH"] else { return }
            await UIBenchmarkRunner.runIfRequested(store: store, reportPath: reportPath)
        }
        #endif
        // 桌面小组件：图库第一次有内容 / 换库后刷新快照。
        .task(id: store.visibleCount > 0) {
            guard store.visibleCount > 0 else { return }
            WidgetFeedScheduler.scheduleRefresh()
        }
        // 环境变量驱动的测试集 / 产品截图入口：导入演示库、接入 mock 源并逐页截图。
        #if DEBUG
        .task {
            await TestKitHarness.runIfRequested(store: store, settings: settings,
                                                catalog: catalog, tv: tv, cloud: cloud)
        }
        #endif
        // 影院详情跟随应用外观：浅色皮肤下页面、标题栏与控制台一起保持浅色，
        // 深色皮肤下仍是影院暗色，不再整窗固定切深色。
        .preferredColorScheme(settings.appearance.colorScheme)
        // tint 负责控件（滑杆、开关、按钮），accentColor 让 Color.accentColor（选中框、高亮、强调文字）
        // 解析成同一个颜色，避免出现「滑杆粉色、选中框蓝色」两套配色。
        .tint(settings.accentColor)
        .accentColor(settings.accentColor)
        .animation(settings.motion.overlay, value: viewer.editorID == nil)
        .animation(settings.motion.overlay, value: store.showSlideshow)
        .animation(settings.motion.overlay, value: store.activeMemory?.id)
        .animation(settings.motion.overlay, value: store.activeTrip?.id)
        .animation(settings.motion.overlay, value: store.pendingDeletion?.id)
        .animation(settings.motion.overlay, value: store.pendingDisconnect?.id)
        .overlay {
            if store.aiSurfaceMode == .floating, !store.needsLibrarySetup {
                aiFloatingOverlay
                    .transition(.opacity)
                    .zIndex(30)
            }
        }
        // 从工作台切到别的页面：助手形态跟着收起，避免「工作台页」和「并排 / 叠放」叠在一起。
        .onChange(of: store.sidebarItem) { _, item in
            if store.aiSurfaceMode == .workspace, item != .assistant {
                store.aiSurfaceMode = .hidden
            }
        }
        .background(WindowAccessor { window in
            if hostWindow !== window { hostWindow = window }
            // 选取图库窗口打开期间主窗口不能露出框架：捕获到窗口就立刻隐藏，
            // 覆盖按住 Option 启动、主窗口刚建好就被前置的首帧。
            if store.showLibraryPicker, let window {
                window.orderOut(nil)
            }
        })
        .onAppear {
            installSpaceMonitor()
            // 截图验收：测试台用环境变量指定浮窗初始尺寸（正常启动不参与）。
            if let raw = ProcessInfo.processInfo.environment["LUMA_TESTKIT_AI_FLOAT_SIZE"] {
                let parts = raw.lowercased().split(separator: "x")
                if parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]) {
                    aiFloatingSize = CGSize(width: width, height: height)
                    aiFloatingSizeBase = aiFloatingSize
                }
            }
            // 临时诊断：自动进入影院并打开第一条视频，用于排查播放时的标题栏布局。
            if ProcessInfo.processInfo.environment["LUMA_DEBUG_PLAY"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    if case .cinema = store.sidebarItem {
                    } else if let mount = store.cloudMounts.first(where: {
                        !store.cinemaEntries(for: .mount($0.id)).isEmpty
                    }) {
                        store.sidebarItem = .cloudCinema(mount.id)
                    } else {
                        store.sidebarItem = .cinema
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                    let scope: CinemaScope
                    if case .cloudCinema(let id) = store.sidebarItem { scope = .mount(id) } else { scope = .local }
                    let entries = Array(store.cinemaEntries(for: scope).values)
                    if let entry = entries.first(where: { $0.file.photoItem.isVideo }) ?? entries.first {
                        store.openCinema(entry)
                    }
                }
            }
            // 临时诊断：直接用磁力起播，验证"引擎 → Range → 转封装 → AVPlayer"整条链路。
            #if DEBUG
            if let magnet = ProcessInfo.processInfo.environment["LUMA_DEBUG_TORRENT"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    TorrentPlayback.shared.play(magnet: magnet, in: store)
                }
            }
            #endif
            // 按住 Option 启动：store 在 init 里已置位，这里直接开选择器窗口。
            if store.showLibraryPicker { syncLibraryPickerWindow(visible: true) }
        }
        .task {
            // 启动兜底：极端时序下 onAppear 里的 openWindow 可能被 SwiftUI 丢弃，
            // 主窗口已隐藏而选择器没弹出会让应用看起来「无窗口」。稍后补开一次。
            try? await Task.sleep(nanoseconds: 500_000_000)
            if store.showLibraryPicker { openWindow(id: "libraryPicker") }
        }
        .task {
            // 自动检查更新：每 24 小时最多一次，静默进行，发现新版本只提醒不打断。
            await autoCheckForUpdates()
        }
        .modifier(CinemaWindowSizeLock(window: hostWindow, isCinema: isCinemaPage))
        .onDisappear { removeSpaceMonitor() }
    }

    /// 影院页（本地影院、某个网盘的影院、全部网盘影院）：进入时锁一次窗口尺寸。
    private var isCinemaPage: Bool {
        switch store.sidebarItem {
        case .cinema, .cloudCinema, .cloudCinemaAll: return true
        default: return false
        }
    }

    /// 会替换工具栏中区的模块总览页：网络存储 / 本地存储 / 网络资源 / 网络影院 / 网络电视 / 图库总览 / 星图。
    /// 这些页面整体换掉工具栏中区，SwiftUI 重建工具栏时偶尔不再给侧边栏铺内容，需要触发一次侧边栏重建。
    private static func isModuleHubItem(_ item: SidebarItem) -> Bool {
        switch item {
        case .cloudStorages, .localStorages, .catalogSources, .networkCinema, .torrents, .iptv, .systemLibraries, .atlas:
            return true
        default:
            return false
        }
    }

    /// 全屏 / 窗口尺寸变化 / 模块总览页切换后重建侧边栏内容，修复「列还在、内容空白」的分栏中间态。
    private func nudgeSidebarLayout(after delay: TimeInterval) {
        sidebarRelayoutTask?.cancel()
        sidebarRelayoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled, sidebarChrome.isVisible else { return }
            sidebarRelayoutToken &+= 1
        }
    }

    /// 启动后静默检查一次更新：只读版本信息，有新版本时提醒去「设置 › 关于」更新。
    /// 24 小时内只查一次；网络失败直接跳过，下次启动再试。
    private func autoCheckForUpdates() async {
        guard settings.autoCheckUpdates, UpdateChecker.autoCheckDue() else { return }
        // 等首屏与图库打开完成，不在启动阶段抢网络。
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        guard let info = try? await UpdateChecker.fetchLatest() else { return }
        UpdateChecker.markChecked()
        guard UpdateChecker.isNewer(info.version, than: UpdateChecker.currentVersion) else { return }
        UpdateCenter.shared.setLatest(info)
        store.showToast("发现新版本 v\(info.version)：设置 › 关于 里可以下载更新")
    }

    // MARK: - 选取图库窗口

    /// 图库选择器走独立小窗口（对齐系统「照片」）：打开期间主窗口整窗隐藏（含框架），
    /// 选定 / 取消 / 红叉关闭后由 `showLibraryPicker` 归零触发恢复。
    /// 不能改回挂主窗口的 sheet：sheet 是主窗口的子窗口，主窗口一隐藏 sheet 会跟着消失。
    private func syncLibraryPickerWindow(visible: Bool) {
        if visible {
            openWindow(id: "libraryPicker")
            hostWindow?.orderOut(nil)
            // 下一帧再补一次：兜住启动过程中 SwiftUI 把主窗口重新前置的时序。
            DispatchQueue.main.async {
                hostWindow?.orderOut(nil)
            }
        } else {
            dismissWindow(id: "libraryPicker")
            hostWindow?.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - 空格键

    private func installSpaceMonitor() {
        guard spaceMonitor == nil else { return }
        spaceMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleSpaceKey(event) ? nil : event
        }
    }

    private func removeSpaceMonitor() {
        if let spaceMonitor {
            NSEvent.removeMonitor(spaceMonitor)
            self.spaceMonitor = nil
        }
    }

    /// 空格：任意照片网格里打开所选照片，查看器里再次按下收起（由查看器自己的键盘处理）。
    /// 放在 RootView 是为了让相簿 / 媒体类型 / 人物 / 地点 / 重复项等所有页面行为一致。
    private func handleSpaceKey(_ event: NSEvent) -> Bool {
        // 忽略长按产生的重复事件：否则一次稍长的空格会在「打开 → 关闭」之间反复切换。
        guard event.keyCode == 49, !event.isARepeat else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        guard let window = hostWindow ?? event.window,
              event.window === window,
              window.attachedSheet == nil else { return false }
        // 查看器 / 编辑器 / 幻灯片 / 回忆 / 行程 / 确认卡片 / 文本输入都交给各自的处理器。
        // 助手浮窗打开时同理：空格属于浮窗，不能再打开后面的照片。
        guard store.viewerID == nil, store.editorID == nil,
              !store.showSlideshow, store.activeMemory == nil, store.activeTrip == nil,
              store.aiSurfaceMode != .floating,
              !store.hasPendingConfirmation else { return false }
        let responder = window.firstResponder
        if responder is NSTextView || responder is NSTextField { return false }
        guard !store.selection.isEmpty else { return false }
        store.openSelectionInViewer()
        return true
    }

    /// 侧栏是否可见：只在浏览态停靠；查看器 / 编辑器 / 全屏时让位。
    private var aiDockVisible: Bool {
        store.aiSurfaceMode == .docked && store.aiDockAvailable
    }

    /// 叠放是否可见：浮卡盖在内容上、不参与布局；看图 / 播放时同样让位。
    private var aiOverlayVisible: Bool {
        store.aiSurfaceMode == .overlay && store.aiDockAvailable
    }

    /// 叠放：右侧浮卡，和并排共用同一份宽度记忆，拖左边缘改宽。
    private var aiOverlayPanel: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                aiDockResizeHandle
                AIAssistantView(presentation: .overlay,
                                onClose: { store.hideAISurface() },
                                onExpand: { store.expandAISurface() },
                                onCollapse: { store.dockAISurface() },
                                fillContainer: true)
            }
            // 窗口比记忆宽度还窄时按窗口收窄，避免叠放卡溢出到左侧把内容挤乱。
            .frame(width: min(CGFloat(store.aiInspectorWidth) + 9,
                              max(300, geo.size.width - 24)))
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.primary.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.22), radius: 28, y: 10)
            .padding(.vertical, 12)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
        }
    }

    /// 助手面板开合用的动画：宽度在变，所以只能用「不回调」的曲线。
    /// 之前用的是「丝滑」弹簧：弹簧收尾会过冲一下再回来，宽度就多量了一轮，
    /// 照片网格跟着重排两次，看起来就是抖动 / 照片在滑。
    private var aiSurfacesAnimation: Animation? {
        switch settings.motion {
        case .off: return nil
        case .quick: return .easeOut(duration: 0.15)
        case .standard: return .easeInOut(duration: 0.24)
        // 缓出到位、全程不过冲，收尾干净，和系统「照片」的侧栏手感接近。
        case .silky: return .timingCurve(0.22, 1, 0.36, 1, duration: 0.34)
        }
    }

    /// 侧栏左边缘：横向拖拽调整宽度。9pt 热区保证好抓，中间只画 1pt 细线。
    private var aiDockResizeHandle: some View {
        ZStack {
            Rectangle()
                .fill(Color.clear)
            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(width: 1)
        }
        .frame(width: 9)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside {
                NSCursor.resizeLeftRight.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .gesture(
            DragGesture()
                .onChanged { value in
                    let base = aiDockWidthBase ?? store.aiInspectorWidth
                    if aiDockWidthBase == nil { aiDockWidthBase = base }
                    store.aiInspectorWidth = min(560, max(320, base - value.translation.width))
                }
                .onEnded { _ in
                    aiDockWidthBase = nil
                }
        )
        .help("左右拖动调整助手宽度")
    }

    /// 统一浮窗：同一段会话，盖在当前页面上，可缩放、可收进侧栏。
    /// 浮窗打开期间下层内容整体禁用命中测试（见 `mainContent`），鼠标与键盘都不会穿透。
    private var aiFloatingOverlay: some View {
        ZStack {
            // 只铺满内容区，不盖住标题栏 / 搜索框：否则再点「问 AI」会先命中遮罩，
            // 表现成「点一次开、再点一次关」的假开关。
            Color.black.opacity(0.18)
                .contentShape(Rectangle())
                .onTapGesture {
                    store.hideAISurface()
                }
            GeometryReader { geo in
                AIAssistantView(presentation: .sheet,
                                onClose: { store.hideAISurface() },
                                onCollapse: { store.collapseAISurface() },
                                fillContainer: true)
                    .environment(store)
                    .environment(settings)
                    .frame(width: min(max(aiFloatingSize.width, 520), geo.size.width - 72),
                           height: min(max(aiFloatingSize.height, 480), geo.size.height - 64))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.primary.opacity(0.10), lineWidth: 1)
                    )
                    .overlay(alignment: .bottomTrailing) {
                        aiFloatingResizeHandle
                    }
                    .shadow(color: Color.black.opacity(0.30), radius: 42, y: 18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var aiFloatingResizeHandle: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(7)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside {
                    NSCursor.resizeLeftRight.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
            .gesture(
                DragGesture()
                    .onChanged { value in
                        aiFloatingSize = CGSize(
                            width: max(520, aiFloatingSizeBase.width + value.translation.width),
                            height: max(480, aiFloatingSizeBase.height + value.translation.height)
                        )
                    }
                    .onEnded { _ in
                        aiFloatingSizeBase = aiFloatingSize
                    }
            )
            .help("拖拽调整浮窗大小")
    }

    @ViewBuilder
    private var mainContent: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(relayoutToken: sidebarRelayoutToken)
                // 浮窗打开时锁死下层：鼠标点击不会穿透到侧边栏选择页面。
                .allowsHitTesting(store.aiSurfaceMode != .floating)
        } detail: {
            HStack(spacing: 0) {
                ZStack {
                    // 工作台是左侧菜单里的独立一页：整幅对话，不叠加照片页的网格与工具栏控件。
                    if store.aiSurfaceMode == .workspace {
                        AIWorkspacePageView()
                            .transition(.opacity)
                    } else {
                        GalleryView()
                            // 浮窗打开时锁死下层：工具栏 / 网格 / 右键都不再响应。
                            .allowsHitTesting(store.aiSurfaceMode != .floating)
                    }
                    // 叠放：侧栏盖在页面上，不挤压布局，也不遮标题栏（搜索仍然可用）。
                    if aiOverlayVisible {
                        aiOverlayPanel
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                            .zIndex(1.6)
                    }
                    // 并排助手：参与横向布局，打开时内容区顺势让出宽度。
                    // 关键是只用不回调的缓动（见 aiSurfacesAnimation）：弹簧过冲会让照片网格
                    // 在收尾时来回重排一次，那才是「抖动」的来源。
                    if settings.viewerLayout == .window, store.viewerPhoto != nil {
                        PhotoViewerView(embedded: true)
                            // 视频真全屏：查看器自身伸进顶部安全区，把工具栏空出来的那一条吃掉。
                            // 只加在组件上、不加在整窗或分栏上，避免影响窗口尺寸计算。
                            .ignoresSafeArea(edges: viewer.videoImmersiveFullScreen ? .all : [])
                            .background(Color(nsColor: .windowBackgroundColor))
                            .transition(.opacity)
                            .zIndex(1)
                    }
                }

                if aiDockVisible {
                    aiDockResizeHandle
                    AIAssistantView(presentation: .inspector,
                                    onClose: { store.hideAISurface() },
                                    onExpand: { store.expandAISurface() },
                                    onCollapse: { store.dockAISurface() })
                        .frame(width: CGFloat(store.aiInspectorWidth))
                        // 不再叠加位移过渡：宽度本身在变，再位移一次会和收缩方向打架。
                        .transition(.opacity)
                        .zIndex(2)
                }
            }
            // 环境光垫在整个详情区之下（内容 + 并排助手）：两侧共用同一层窗口底，
            // 助手不再自己铺一层更深的背景，看起来不会像贴上去的一块。
            .background {
                LumaAmbientBackground()
            }
            .animation(aiSurfacesAnimation, value: store.aiSurfaceMode)
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(toolbarHidden ? .hidden : .visible, for: .windowToolbar)
        // 两个方向同步：菜单 / 按钮改可见性 → 动分栏；系统侧收起（全屏等）→ 回写状态。
        .onChange(of: sidebarChrome.isVisible) { _, visible in
            let target: NavigationSplitViewVisibility = visible ? .all : .detailOnly
            guard columnVisibility != target else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                columnVisibility = target
            }
        }
        .onChange(of: columnVisibility) { _, visibility in
            let visible = visibility != .detailOnly
            if sidebarChrome.isVisible != visible {
                sidebarChrome.isVisible = visible
            }
        }
        // 模块总览页会整体换掉工具栏中区（分页控件），SwiftUI 重建工具栏时
        // 偶尔不再给侧边栏铺内容：列还在、左栏一片空白。切换模块页后重建一次侧边栏；
        // 等分区收展动画（最长 0.42s）结束再重建，避免重建又落回中间态。
        .onChange(of: store.sidebarItem) { _, item in
            guard Self.isModuleHubItem(item) else { return }
            nudgeSidebarLayout(after: 0.45)
        }

        if store.viewerPhoto != nil, settings.viewerLayout == .fullscreen {
            PhotoViewerView()
                // 只淡入：几何变化交给 match-move 补间，再叠一次缩放会和补间打架。
                .transition(.opacity)
                .zIndex(2)
        }

        // 网格 → 查看器的补间：在查看器之上显示 0.28s，背景是同一张缩略图放大，
        // 所以这段里看不出"换了一层"。
        if let matchMove {
            GeometryReader { geo in
                MatchMoveOverlay(request: matchMove, container: geo.size)
            }
            .allowsHitTesting(false)
            .zIndex(3)
        }

        if let editorID = viewer.editorID, let photo = store.anyPhoto(id: editorID) {
            PhotoEditorView(photo: photo)
                .transition(.opacity.combined(with: .scale(scale: settings.motion.viewerScale)))
                .zIndex(3)
        }

        if store.showSlideshow {
            SlideshowView()
                .environment(store)
                .transition(.opacity)
                .zIndex(6)
        }

        if let trip = store.activeTrip {
            TripStoryView(trip: trip)
                .environment(store)
                .environment(settings)
                .transition(.opacity)
                .zIndex(6.5)
        }

        if let memory = store.activeMemory {
            MemoryMovieView<LibraryStore>(memory: memory)
                .environment(store)
                .transition(.opacity)
                .zIndex(7)
        }
    }

    /// 进入系统全屏且当前看的是视频：隐藏侧边栏，画面独占整个窗口。
    private func beginVideoImmersiveFullScreenIfNeeded() {
        guard viewer.viewerID != nil, store.viewerPhoto?.isVideo == true else { return }
        guard !viewer.videoImmersiveFullScreen else { return }
        // 记住进入前的窗口尺寸：反复进出全屏时，AppKit 会按内容算回退尺寸，
        // 不还原就会一次比一次矮。
        if let window = hostWindow, !window.styleMask.contains(.fullScreen) {
            windowFrameBeforeFullScreen = window.frame
        }
        columnVisibilityBeforeFullScreen = columnVisibility
        viewer.videoImmersiveFullScreen = true
        FullScreenDiagnostics.log("begin immersive savedFrame=\(String(describing: windowFrameBeforeFullScreen))")
        // 不叠加 SwiftUI 动画：系统正在播放全屏动画，两套动画同时改侧边栏
        // 会把分栏停在「侧边栏已收起、详情列还是旧宽度」的中间态。
        columnVisibility = .detailOnly
        // SwiftUI 的 toolbar(.hidden) 在系统全屏动画期间会被 AppKit 忽略：
        // 动画结束后再补一次原生隐藏，顶部不再留一条黑带。
        if let window = hostWindow {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                window.toolbar?.isVisible = false
            }
        }
    }

    /// 退出全屏：恢复进入前的侧边栏可见性，顶栏随全屏状态自动恢复。
    private func endVideoImmersiveFullScreen() {
        guard viewer.videoImmersiveFullScreen else { return }
        viewer.videoImmersiveFullScreen = false
        FullScreenDiagnostics.log("end immersive")
        columnVisibility = columnVisibilityBeforeFullScreen
        hostWindow?.toolbar?.isVisible = true
    }

    /// 退出全屏后把窗口拉回进入前的尺寸，避免多次进出后窗口越来越矮。
    private func restoreWindowFrameAfterFullScreen() {
        guard let frame = windowFrameBeforeFullScreen, let window = hostWindow else { return }
        windowFrameBeforeFullScreen = nil
        // 等系统退出全屏的回位动画和窗口 frame 自动保存都结束再钉回原尺寸，
        // 太早设置会被 AppKit 后续的回位覆盖掉。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard !window.styleMask.contains(.fullScreen) else { return }
            FullScreenDiagnostics.log("restore frame saved=\(frame) current=\(window.frame)")
            window.setFrame(frame, display: true)
        }
    }

    private func handleViewerIDChange(_ newValue: UUID?) {
        FullScreenDiagnostics.log("viewerID -> \(String(describing: newValue)) immersive=\(viewer.videoImmersiveFullScreen)")
        // 打开照片：如果自绘墙刚记录了格子位置，就在查看器淡入的同时做一次 match-move。
        if let newValue {
            lastViewerPhotoID = newValue
            // 打开不做转场：按回车 / 双击直接出图，不要再看到画面「长出来」。
            WallMatchMove.shared.pending = nil
        } else {
            startCloseMatchMoveIfPossible()
            lastViewerPhotoID = nil
        }
        // 幽灵查看器兜底：ID 还在但照片已找不到时，覆盖层会留下一块空白。
        // 等一个 runloop 再判断，避免打开瞬间的正常空档被误关。
        if let newValue {
            DispatchQueue.main.async {
                guard store.viewerID == newValue, store.viewerPhoto == nil else { return }
                store.closeViewer()
            }
        }
        // 全屏里直接关掉查看器：只退出全屏，布局与侧边栏等系统退出后再恢复，
        // 避免退出动画途中改布局把窗口尺寸算歪（反复进出会让窗口越来越矮）。
        guard newValue == nil, viewer.videoImmersiveFullScreen else { return }
        hostWindow?.toggleFullScreen(nil)
    }

    /// 关闭查看器：把画面缩回网格里的那一格。
    ///
    /// 画面矩形由查看器在布局时持续上报（`ViewerStageRegistry`）；格子矩形由自绘墙给，
    /// 不在视野里时会先滚过去再取。两边任一缺失就退化成淡出，不做半个动画。
    private func startCloseMatchMoveIfPossible() {
        guard let photoID = lastViewerPhotoID,
              let snapshot = ViewerStageRegistry.consume(photoID: photoID),
              let cell = PhotoWallRegistry.cellWindowRect(for: photoID, revealIfNeeded: true) else {
            matchMoveCleanup?.cancel()
            matchMove = nil
            return
        }
        matchMoveCleanup?.cancel()
        matchMove = MatchMoveRequest(photoID: photoID,
                                     fromWindowRect: snapshot.windowRect,
                                     toWindowRect: cell,
                                     image: snapshot.image,
                                     fromCornerRadius: 0,
                                     toCornerRadius: 0,
                                     opening: false)
        matchMoveCleanup = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 240_000_000)
            guard !Task.isCancelled else { return }
            matchMove = nil
        }
    }

    private var toolbarHidden: Bool {
        // 窗口内浏览保留统一工具栏：返回、缩放、拍摄时间与操作都放在工具栏里。
        // 编辑器 / 「整窗查看器」/ 视频真全屏都会盖满窗口：整条隐藏，
        // 视频全屏改用画面内控制条（底部已有的那一条），顶部不再占一条黑带。
        // 退出全屏后由 toolbarHidden 的 onChange 主动 validateVisibleItems，
        // 避免 SwiftUI 偶尔不把影院控制台重新挂回标题栏。
        viewer.editorID != nil
            || (store.viewerPhoto != nil && settings.viewerLayout == .fullscreen)
            || viewer.videoImmersiveFullScreen
            // 助手浮窗自带全窗遮罩：标题栏（含统一搜索框）在视图层之上，
            // 不隐藏就会浮在遮罩之上、仍可点击。浮窗期间整条让出，收起后恢复。
            || store.aiSurfaceMode == .floating
    }
}

/// 进入影院时短暂锁住窗口尺寸。
///
/// 影院页会把工具栏整体让给标题栏控制台；SwiftUI 重建工具栏 / 标题栏浮层时，
/// 偶尔会按内容理想尺寸把主窗口缩回默认大小。这里在尺寸真正变小时立即还原，
/// 用户自己拖拽窗口时立刻解锁，绝不和用户抢尺寸。
private struct CinemaWindowSizeLock: ViewModifier {
    let window: NSWindow?
    let isCinema: Bool

    @State private var lockedFrame: NSRect?
    @State private var unlockTask: DispatchWorkItem?
    @State private var isLiveResizing = false
    @State private var isApplying = false
    /// 用户亲自调好的最后一个尺寸：进入影院时如果窗口已经被 SwiftUI 抢先缩小，
    /// 用这个尺寸还原，而不是把刚缩小的尺寸当成「用户想要的尺寸」锁住。
    @State private var settledFrame: NSRect?

    func body(content: Content) -> some View {
        content
            .onChange(of: isCinema) { _, entered in
                if entered {
                    lock()
                } else {
                    release()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willStartLiveResizeNotification)) { note in
                guard (note.object as? NSWindow) === window else { return }
                isLiveResizing = true
                release()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndLiveResizeNotification)) { note in
                guard let changed = note.object as? NSWindow, changed === window else { return }
                isLiveResizing = false
                settledFrame = changed.frame
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification)) { note in
                enforce(note.object as? NSWindow)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMoveNotification)) { note in
                guard let changed = note.object as? NSWindow, changed === window else { return }
                if settledFrame != nil { settledFrame = changed.frame }
            }
            .onAppear {
                if settledFrame == nil { settledFrame = window?.frame }
            }
    }

    private func lock() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        let current = window.frame
        // 进入影院这一帧 SwiftUI 可能已经把窗口缩到内容最小尺寸：按用户上一份尺寸还原。
        if let settled = settledFrame,
           current.width < settled.width - 1 || current.height < settled.height - 1 {
            isApplying = true
            FullScreenDiagnostics.log("cinema lock restore \(current) -> \(settled)")
            window.setFrame(settled, display: true)
            isApplying = false
            lockedFrame = settled
        } else {
            lockedFrame = current
            settledFrame = current
        }
        unlockTask?.cancel()
        let task = DispatchWorkItem { lockedFrame = nil }
        unlockTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: task)
    }

    private func release() {
        unlockTask?.cancel()
        unlockTask = nil
        lockedFrame = nil
    }

    private func enforce(_ changed: NSWindow?) {
        guard let changed, changed === window,
              !isApplying,
              !isLiveResizing,
              !changed.styleMask.contains(.fullScreen),
              let locked = lockedFrame else { return }
        let current = changed.frame
        guard current.width < locked.width - 1 || current.height < locked.height - 1 else { return }
        isApplying = true
        FullScreenDiagnostics.log("cinema size lock \(current) -> \(locked)\n"
                                  + Thread.callStackSymbols.prefix(14).joined(separator: "\n"))
        changed.setFrame(locked, display: true)
        isApplying = false
    }
}

/// 临时诊断：视频全屏进出与窗口尺寸问题排查用，定位后删除。
enum FullScreenDiagnostics {
    static func log(_ message: String) {
        let url = URL(fileURLWithPath: "/tmp/luma-fs.log")
        let line = "\(String(format: "%.3f", Date().timeIntervalSince1970)) \(message)\n"
        let data = Data(line.utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
