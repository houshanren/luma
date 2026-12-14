import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore

/// 设置窗口：左侧按场景分组的侧边栏 + 右侧内容区。
/// 同一设置在整窗口只出现一次；播放相关的默认值统一在「播放」，影院与电视只保留各自专属项。
struct SettingsView: View {
    @Environment(LibraryStore.self) var store
    @Environment(CloudBrowserModel.self) var cloud
    @Environment(AppSettings.self) var settings
    @Environment(\.colorScheme) var scheme
    /// 本地模型下载 / 切档位的进度：装好后无论用户停在哪一页都自动接上助手配置。
    @ObservedObject var localLLM = LocalLLMRuntime.shared
    @ObservedObject var aiAssist = AIAssistCenter.shared

    @State var videoCacheSize: Int64 = 0
    @State var showPerformance = false
    @State var diagnosticsMessage: String?
    @State var showPrivacy = false
    @State var showLicenses = false

    /// 与幻灯片窗口共用同一组偏好。
    @AppStorage("slideshowInterval") var slideshowInterval: Double = 3
    @AppStorage("slideshowKenBurns") var slideshowKenBurns = true
    /// 当前分页；其它入口可先写入目标页再打开设置窗口。
    @AppStorage(SettingsKeys.selectedTab) var selectedTab: SettingsTab = .general

    // 电视直播
    @AppStorage("tv.guideMode.v2") var tvGuideModeRaw = TVGuideMode.timeline.rawValue
    @State var tvLogoLimit = TVStorageCenter.logoLimitMB
    @State var tvPreviewLimit = TVStorageCenter.previewLimitMB
    @State var tvEPGRetention = TVStorageCenter.epgRetentionDays
    @State var tvCacheStats: [TVCacheStat] = []
    @State var tvCacheBusy = false
    @State var thumbnailCacheSize: Int64 = 0
    /// 本地模型体积需要扫目录；先占位，窗口出现后再算。
    @State var localModelSizeText = "统计中…"
    /// 设置内的全局搜索：输入即筛选可跳转的设置项。
    @State var searchQuery = ""
    /// 搜索结果里鼠标悬停的那一行：高亮并提示回车直达。
    @State var hoveredSearchEntry: String?
    @FocusState var searchFocused: Bool
    /// 侧边栏悬停高亮，让鼠标位置也有反馈。
    @State var hoveredTab: SettingsTab?
    /// 调试截图：当前页已截到第几屏（0 表示顶部）。
    @State var snapshotScroll = 0

    /// 缓存体积与模型体积算完之前先摆骨架，避免数字从 0 跳到位。
    @State var statsReady = false
    @State var localModelBytes: Int64 = 0
    /// 搜索结果里键盘选中的第几行：↑↓ 移动，↩ 直达。
    @State var searchSelection = 0
    /// 最近去过的分页（逗号分隔），搜索无结果时优先给这些入口。
    @AppStorage("settings.recentTabs") var recentTabsRaw = ""
    /// 预热过的相邻页：只预构建纯 UI 页，避免提前触发联网任务。
    @State var warmedTabs: Set<SettingsTab> = []
    /// 每个分页上次的滚动位置，切回来接着看。
    @State var scrollMemo: [SettingsTab: CGFloat] = [:]
    /// 打开方式卡片悬停时，用它示意「双击之后会发生什么」。
    @State var hoveringOpenMode: PhotoOpenMode?
    /// 白名单词表预览与搜索。
    @State var showTagList = false
    @State var tagQuery = ""
    /// 重新分析是重活，先确认再跑。
    @State var confirmReanalyze = false

    var showTelevision: Bool { settings.moduleTelevision }
    var cloudModule: Bool { settings.moduleCloud }
    var localModule: Bool { settings.moduleLocal }
    var catalogModule: Bool { settings.moduleCatalog }
    var cinemaModule: Bool { settings.moduleCinema }

    /// 功能模块里可关的 5 个（图库常开，不计入）。
    static let trackedModuleCount = 5

    var enabledModuleCount: Int {
        [settings.moduleCloud, settings.moduleLocal, settings.moduleCatalog,
         settings.moduleTelevision, settings.moduleCinema].filter { $0 }.count
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(Color.primary.opacity(0.07))
            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    pageHeader(proxy: proxy)
                    Divider().overlay(Color.primary.opacity(0.055))
                    pageContent
                        .transition(.opacity)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background {
                            LinearGradient(colors: [Color.accentColor.opacity(schemeIsDark ? 0.065 : 0.04),
                                                    Color.clear,
                                                    LumaBrand.cyan.opacity(schemeIsDark ? 0.04 : 0.025)],
                                           startPoint: .topLeading,
                                           endPoint: .bottomTrailing)
                        }
                    footerBar
                }
                .background(Color(nsColor: .windowBackgroundColor))
                .background { warmedPagesLayer }
                .overlay(alignment: .topTrailing) { searchResultsPanel }
            }
        }
        .frame(width: 920, height: 700)
        .preferredColorScheme(settings.appearance.colorScheme)
        .tint(settings.accentColor)
        .accentColor(settings.accentColor)
        .background {
            if snapshotEnabled {
                Button("") { captureAndAdvance() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .opacity(0)
            }
            Button("") { searchFocused = true }
                .keyboardShortcut("k", modifiers: .command)
                .opacity(0)
        }
        .onAppear {
            scheduleCacheRefresh()
            rememberTab(selectedTab)
        }
        .task { await runSnapshotAutomationIfNeeded() }
        .onChange(of: selectedTab) { old, tab in
            saveScroll(for: old)
            rememberTab(tab)
            if tab == .television { Task { await refreshTVCache() } }
            // 新页首帧之后再把滚动位置贴回去，避免和布局同帧打架。
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 60_000_000)
                restoreScroll(for: tab)
            }
            // 预热放到交互结束之后：先把这一页滑顺，再在空闲时构建相邻页。
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                warmNeighbourPages()
            }
        }
        .onChange(of: localLLM.stage) { _, _ in
            store.applyLocalModelConfigIfReady()
        }
        .onChange(of: localLLM.selectedOptionID) { _, _ in
            store.applyLocalModelConfigIfReady()
        }
        .onChange(of: settings.videoCacheLimitGB) { _, _ in
            VideoCache.luma.trimIfNeeded()
            videoCacheSize = VideoCache.luma.totalSize()
        }
        .sheet(isPresented: $showPerformance) {
            LibraryPerformanceSheet()
                .environment(store)
        }
        .sheet(isPresented: $showPrivacy) {
            legalSheet(title: "隐私说明",
                       body: """
                       照片、索引与标签都留在本机：图像理解与本地语言模型全程离线运行，不上传照片。
                       在线 AI 助手只在你主动提问时发送文字、标签与（可选）缩小后的缩略图。
                       网盘、影院与字幕服务的账号、Cookie 与 API Key 只写入本机钥匙串。
                       诊断报告只包含版本、系统、图库路径与最近日志，不包含照片内容。
                       """)
        }
        .sheet(isPresented: $showLicenses) {
            legalSheet(title: "开源许可",
                       body: """
                       本项目使用以下开源组件，遵循各自的许可协议：

                       · FFmpeg（GPL）— 视频解码、转封装与转码
                       · libplacebo（LGPL）— HDR / 杜比视界色调映射
                       · Ollama（MIT）— 本地语言模型运行时
                       · Qwen / SigLIP2 模型权重 — 遵循各自模型许可
                       · 其余 Swift Package 依赖见仓库 Package.resolved
                       """)
        }
    }

    // MARK: - 侧边栏

    var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(LinearGradient(colors: [LumaBrand.violet, LumaBrand.cyan],
                                             startPoint: .topLeading,
                                             endPoint: .bottomTrailing))
                        .shadow(color: LumaBrand.violet.opacity(0.30), radius: 6, y: 2)
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("拾光")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("设置")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.top, 13)
            .padding(.bottom, 9)

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(SettingsGroup.allCases.enumerated()), id: \.offset) { index, group in
                        if index > 0 {
                            Rectangle()
                                .fill(LinearGradient(colors: [.clear,
                                                              Color.primary.opacity(0.08),
                                                              .clear],
                                                     startPoint: .leading,
                                                     endPoint: .trailing))
                                .frame(height: 0.6)
                                .padding(.horizontal, 10)
                                .padding(.top, 5)
                        }
                        Text(group.title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .kerning(0.3)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 10)
                            .padding(.top, 7)
                            .padding(.bottom, 3)
                        ForEach(SettingsTab.allCases.filter { $0.group == group }) { tab in
                            sidebarItem(tab)
                        }
                    }
                }
                .padding(.horizontal, 5)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)

            HStack(spacing: 4) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 9.5))
                Text("凭据只存钥匙串 · 照片不上传")
                    .lineLimit(1)
            }
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5)
            }
        }
        .frame(width: 168)
        .background {
            ZStack {
                Rectangle().fill(.regularMaterial)
                LinearGradient(colors: [Color.accentColor.opacity(schemeIsDark ? 0.10 : 0.055),
                                        Color.clear,
                                        LumaBrand.cyan.opacity(schemeIsDark ? 0.05 : 0.03)],
                               startPoint: .topLeading,
                               endPoint: .bottomTrailing)
            }
        }
    }

    var schemeIsDark: Bool {
        scheme == .dark
    }

    func sidebarItem(_ tab: SettingsTab) -> some View {
        let selected = selectedTab == tab
        let hovered = hoveredTab == tab
        return Button {
            withAnimation(settings.motion.overlay) { selectedTab = tab }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.white : Color.secondary)
                    .frame(width: 22, height: 22)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .fill(LinearGradient(colors: [Color.accentColor,
                                                              Color.accentColor.opacity(0.82)],
                                                     startPoint: .top, endPoint: .bottom))
                                .shadow(color: Color.accentColor.opacity(0.30), radius: 3, y: 1)
                        }
                    }
                Text(tab.title)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.74))
                    .lineLimit(1)
                Spacer(minLength: 2)
            }
            .padding(.horizontal, 7)
            .frame(height: 31)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected
                          ? Color.accentColor.opacity(0.13)
                          : (hovered ? Color.primary.opacity(0.045) : Color.clear))
            }
            .overlay(alignment: .leading) {
                if selected {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 2.5, height: 16)
                        .padding(.leading, 0.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredTab = tab
            } else if hoveredTab == tab {
                hoveredTab = nil
            }
        }
        .help(tab.subtitle)
    }

    // MARK: - 页头

    func pageHeader(proxy: ScrollViewProxy) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(selectedTab.title)
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                Text(selectedTab.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            anchorMenu(proxy: proxy)
            settingsSearchField
            Image(systemName: selectedTab.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, height: 30)
                .background(LinearGradient(colors: [Color.accentColor.opacity(0.18),
                                                    LumaBrand.cyan.opacity(0.08)],
                                           startPoint: .topLeading,
                                           endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.16), lineWidth: 0.8)
                }
        }
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    /// 段落目录：长页面一眼看到有哪几段，点一下直接滚过去。
    @ViewBuilder
    func anchorMenu(proxy: ScrollViewProxy) -> some View {
        let sections = Self.pageSections[selectedTab] ?? []
        if !sections.isEmpty {
            Menu {
                ForEach(Array(sections.enumerated()), id: \.offset) { _, item in
                    Button(item.title) {
                        withAnimation(settings.motion.overlay) {
                            proxy.scrollTo(item.id, anchor: .top)
                        }
                    }
                }
            } label: {
                Image(systemName: "list.bullet.indent")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.045),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
                    }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("跳到本页段落（\(sections.count) 段）")
        }
    }

    /// 本页有哪些段落可跳；只列真的挂了 `.id` 的分页。
    static let pageSections: [SettingsTab: [(id: String, title: String)]] = [
        .general: [("sec-open", "打开方式"), ("sec-startup", "启动与提醒"),
                   ("sec-modules", "功能模块"), ("sec-privacy", "权限与隐私")],
        .appearance: [("sec-theme", "主题与强调色"), ("sec-motion", "动效"), ("sec-cards", "卡片与侧边栏")],
        .browsing: [("sec-grid", "图片列表"), ("sec-sort", "排序与角标"),
                    ("sec-albums", "相簿与分类"), ("sec-viewer", "查看器与幻灯片")],
        .playback: [("sec-play-start", "起播"), ("sec-play-video", "画面与解码"),
                    ("sec-play-audio", "音频"), ("sec-play-network", "网络与缓存")],
        .television: [("sec-tv-open", "打开时"), ("sec-tv-guide", "节目单与回看"),
                      ("sec-tv-play", "电视播放"), ("sec-tv-cache", "直播缓存")],
        .storage: [("sec-src-connected", "已连接"), ("sec-src-add", "添加来源"),
                   ("sec-src-atlas", "星图资料库"), ("sec-library", "当前图库"),
                   ("sec-import", "导入与最近删除"), ("sec-vault", "索引与备份"),
                   ("sec-space", "空间总览"), ("sec-diagnose", "诊断")],
        .vision: [("sec-vision-index", "语义索引"), ("sec-vision-capability", "识别能力"),
                  ("sec-vision-quality", "识别质量与关键词"), ("sec-vision-perf", "性能与相似")]
    ]

    /// 底部常驻状态条：图库、占用、模型，滚到哪都看得到。
    var footerBar: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(localLLM.isServerRunning ? Color.green : Color.secondary.opacity(0.5))
                .frame(width: 5, height: 5)
            Text(store.containerLibraryPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "未连接图库")
                .foregroundStyle(.secondary)
            Text("·").foregroundStyle(.quaternary)
            Text("\(store.visibleCount.formatted()) 项")
                .foregroundStyle(.secondary)
            Text("·").foregroundStyle(.quaternary)
            Text("缓存 \(byteText(thumbnailCacheSize + videoCacheSize))")
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(localLLM.isServerRunning ? "本机模型运行中" : "本机模型未启动")
                .foregroundStyle(localLLM.isServerRunning ? Color.green.opacity(0.9) : Color.secondary)
        }
        .font(.system(size: 9.5, design: .rounded))
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 22)
        .background(Color.primary.opacity(0.02))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5)
        }
    }

    // MARK: - 预热与滚动记忆

    /// 纯 UI 页才能预热：智能三页会联网 / 扫描磁盘，提前构建反而抢资源。
    static let warmableTabs: Set<SettingsTab> = [
        .general, .appearance, .browsing, .playback, .television, .storage, .shortcuts
    ]

    func warmNeighbourPages() {
        let tabs = SettingsTab.allCases
        guard let index = tabs.firstIndex(of: selectedTab) else { return }
        let neighbours = [tabs[(index + 1) % tabs.count],
                          tabs[(index + tabs.count - 1) % tabs.count]]
        for tab in neighbours where Self.warmableTabs.contains(tab) {
            warmedTabs.insert(tab)
        }
        if warmedTabs.count > 4 {
            warmedTabs = Set(Array(warmedTabs).suffix(4))
        }
    }

    @ViewBuilder
    var warmedPagesLayer: some View {
        ZStack {
            ForEach(Array(warmedTabs.subtracting([selectedTab])), id: \.self) { tab in
                page(for: tab)
                    .frame(width: 920, height: 700)
                    .opacity(0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .clipped()
            }
        }
    }

    func settingsScrollView() -> NSScrollView? {
        let windows = NSApp.windows.filter { $0.isVisible && $0.frame.width > 800 && $0.frame.width < 1200 }
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first else { return nil }
        return snapshotScrollView(in: window.contentView)
    }

    func saveScroll(for tab: SettingsTab) {
        guard let scroll = settingsScrollView() else { return }
        scrollMemo[tab] = scroll.contentView.bounds.origin.y
    }

    func restoreScroll(for tab: SettingsTab) {
        guard let y = scrollMemo[tab], y > 2, let scroll = settingsScrollView() else { return }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // MARK: - 最近分页

    var recentTabs: [SettingsTab] {
        recentTabsRaw.split(separator: ",").compactMap { SettingsTab(rawValue: String($0)) }
    }

    func rememberTab(_ tab: SettingsTab) {
        var list = recentTabs.filter { $0 != tab }
        list.insert(tab, at: 0)
        recentTabsRaw = list.prefix(5).map(\.rawValue).joined(separator: ",")
    }

    var settingsSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(searchFocused ? Color.accentColor : Color.secondary)
            TextField("搜索设置", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .focused($searchFocused)
                .onSubmit { openSelectedSearchResult() }
                .onChange(of: searchQuery) { _, _ in searchSelection = 0 }
                .onKeyPress(.downArrow) {
                    moveSearchSelection(1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    moveSearchSelection(-1)
                    return .handled
                }
            if searchQuery.isEmpty {
                Text("⌘K")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else {
                Button {
                    searchQuery = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(width: 178, height: 28)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(searchFocused ? Color.accentColor.opacity(0.50) : Color.primary.opacity(0.07),
                              lineWidth: searchFocused ? 1.2 : 0.8)
        }
    }

    // MARK: - 全局搜索

    var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var searchResults: [SettingsSearchEntry] {
        let query = trimmedSearchQuery.lowercased()
        guard !query.isEmpty else { return [] }
        return Self.searchIndex
            .filter { $0.title.lowercased().contains(query) || $0.keywords.lowercased().contains(query) }
            .prefix(8)
            .map { $0 }
    }

    @ViewBuilder
    var searchResultsPanel: some View {
        if !trimmedSearchQuery.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if searchResults.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("没有匹配的设置")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Text("最近与常用")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                        HStack(spacing: 6) {
                            ForEach(searchSuggestions) { entry in
                                Button {
                                    openSearchEntry(entry)
                                } label: {
                                    Text(entry.title)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.accentColor.opacity(0.10), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                } else {
                    VStack(spacing: 1) {
                        ForEach(Array(searchResults.enumerated()), id: \.element.id) { index, entry in
                            SearchResultRow(entry: entry,
                                            query: trimmedSearchQuery,
                                            highlighted: hoveredSearchEntry == entry.id || searchSelection == index) {
                                openSearchEntry(entry)
                            }
                            .onHover { inside in
                                if inside {
                                    hoveredSearchEntry = entry.id
                                    searchSelection = index
                                } else if hoveredSearchEntry == entry.id {
                                    hoveredSearchEntry = nil
                                }
                            }
                        }
                    }
                    .padding(4)
                }
            }
            .frame(width: 292)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.03))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            .padding(.trailing, 72)
            .padding(.top, 54)
        }
    }

    /// 搜索没有命中时给的入口：最近去过的在前，再补四个常用页。
    var searchSuggestions: [SettingsSearchEntry] {
        var tabs = recentTabs
        for tab in [SettingsTab.playback, .cinema, .storage, .assistant] where !tabs.contains(tab) {
            tabs.append(tab)
        }
        return tabs.prefix(5).map { .init(title: $0.title, keywords: "", tab: $0) }
    }

    func moveSearchSelection(_ delta: Int) {
        let count = searchResults.count
        guard count > 0 else { return }
        searchSelection = (searchSelection + delta + count) % count
        if let entry = searchResults[safe: searchSelection] {
            hoveredSearchEntry = entry.id
        }
    }

    /// 回车直达当前选中项（默认第一条）。
    func openSelectedSearchResult() {
        let index = min(max(searchSelection, 0), max(searchResults.count - 1, 0))
        guard let entry = searchResults[safe: index] ?? searchResults.first else { return }
        openSearchEntry(entry)
    }

    func openSearchEntry(_ entry: SettingsSearchEntry) {
        withAnimation(settings.motion.overlay) { selectedTab = entry.tab }
        rememberTab(entry.tab)
        searchQuery = ""
        searchFocused = false
        hoveredSearchEntry = nil
        searchSelection = 0
    }

    static let searchIndex: [SettingsSearchEntry] = [
        .init(title: "打开方式", keywords: "双击 查看器 编辑 系统应用 默认打开", tab: .general),
        .init(title: "功能模块", keywords: "模块 图库 网盘 资源 电视 影院 开关", tab: .general),
        .init(title: "启动与提醒", keywords: "启动 最近图库 提醒 通知 更新", tab: .general),
        .init(title: "权限与隐私", keywords: "照片 权限 本地网络 隐私", tab: .general),
        .init(title: "主题", keywords: "浅色 深色 跟随系统 外观", tab: .appearance),
        .init(title: "强调色", keywords: "颜色 主题色 高亮", tab: .appearance),
        .init(title: "动效", keywords: "动画 过渡 丝滑 关闭动画", tab: .appearance),
        .init(title: "卡片与侧边栏", keywords: "圆角 悬停 放大 卡片", tab: .appearance),
        .init(title: "图片列表", keywords: "网格 张数 密度 每行", tab: .browsing),
        .init(title: "显示形式", keywords: "完整 方形 瀑布流 列表 布局", tab: .browsing),
        .init(title: "相簿与分类", keywords: "相簿 人物 头像 拼贴", tab: .browsing),
        .init(title: "排序与角标", keywords: "排序 分组 升序 角标 标题 日期 评分", tab: .browsing),
        .init(title: "查看器与幻灯片", keywords: "查看器 全屏 胶片条 信息面板 手势 幻灯片 停留", tab: .browsing),
        .init(title: "起播", keywords: "自动播放 连播 循环 静音 继续播放", tab: .playback),
        .init(title: "画面与解码", keywords: "HDR 硬解 帧率 画面 填充 适应 杜比 16:9 4:3 2.35 1:1 比例 24p 30p 60p 转码 H.264 HEVC", tab: .playback),
        .init(title: "音频", keywords: "声道 音轨 音调 立体声 语言", tab: .playback),
        .init(title: "网络与缓存", keywords: "缓冲 快进 步长 控制条 画中画 媒体键 缓存 GB 1 5 10 20 50 秒", tab: .playback),
        .init(title: "边下边播", keywords: "磁力 种子 BT torrent 边下边播 起播 并发 暂停 离开播放页 清理", tab: .download),
        .init(title: "保存位置", keywords: "下载目录 图库 磁盘 自定义 文件夹 路径 保存到 移动到", tab: .download),
        .init(title: "完成后上传到网盘", keywords: "网盘 WebDAV 上传 自动 传输 远程文件夹", tab: .download),
        .init(title: "空间与清理", keywords: "下载目录 上限 闲置 清理 缓存 磁盘 占用 已下载", tab: .download),
        .init(title: "搜索与排序", keywords: "种子搜索 排序 画质 速度 体积 中字优先 筛选", tab: .download),
        .init(title: "搜索源", keywords: "搜索源 JSON 自定义 Internet Archive magnet 磁力", tab: .download),
        .init(title: "刮削源", keywords: "TMDB 豆瓣 TVDB 刮削 并发 顺序 代理", tab: .cinema),
        .init(title: "字幕", keywords: "字幕 字号 颜色 位置 挂载 OpenSubtitles 伪射手 Assrt", tab: .cinema),
        .init(title: "影院界面", keywords: "海报墙 列表 卡片 评分 背景", tab: .cinema),
        .init(title: "影院播放", keywords: "跳过片头 跳过片尾 倍速 继续观看", tab: .cinema),
        .init(title: "家长控制", keywords: "分级 PIN 锁定 儿童", tab: .cinema),
        .init(title: "影院高级", keywords: "超时 日志 镜像 重建 清理", tab: .cinema),
        .init(title: "节目单与回看", keywords: "节目单 时间轴 频道表 提醒 录制 追剧", tab: .television),
        .init(title: "电视播放", keywords: "换台 数字键 暂停 顺延 最优源 画质", tab: .television),
        .init(title: "直播缓存", keywords: "台标 截帧 节目单 缓存 清理 100 200 500 MB 3 7 30 天", tab: .television),
        .init(title: "已连接", keywords: "网盘 NAS WebDAV 资源站 电视源 来源", tab: .storage),
        .init(title: "添加来源", keywords: "添加 网盘 NAS 资源站 电视源", tab: .storage),
        .init(title: "星图资料库", keywords: "星图 catalog sqlite 资料库", tab: .storage),
        .init(title: "空间总览", keywords: "缓存 缩略图 转码 海报 模型 占用 清理", tab: .storage),
        .init(title: "当前图库", keywords: "图库 切换 新建 访达 路径", tab: .storage),
        .init(title: "导入与最近删除", keywords: "导入 相簿 校验 去重 最近删除 保留 7 30 90 天 永不", tab: .storage),
        .init(title: "索引与备份", keywords: "重建索引 备份 校验 恢复 保险库", tab: .storage),
        .init(title: "诊断", keywords: "日志 诊断 报告 自查", tab: .storage),
        .init(title: "多端访问", keywords: "主机 服务 局域网 端口 地址 复制 配对 技能码 iPhone iPad Android Windows", tab: .devices),
        .init(title: "图像理解", keywords: "SigLIP2 模型 索引 端侧", tab: .vision),
        .init(title: "识别能力", keywords: "OCR 条码 二维码 人物 构图 物体 证件 颜色 特征向量", tab: .vision),
        .init(title: "识别质量与关键词", keywords: "置信度 关键词 白名单 语言 文档", tab: .vision),
        .init(title: "性能与相似", keywords: "相似阈值 返回数量 语义 搜索 并发", tab: .vision),
        .init(title: "本地档位", keywords: "Qwen 模型 下载 档位 1.5B 3B 4B 8B", tab: .llm),
        .init(title: "采样与服务参数", keywords: "num_ctx num_predict 温度 端口 Ollama 上下文", tab: .llm),
        .init(title: "模型来源与下载", keywords: "Ollama LM Studio 运行时 下载源 镜像", tab: .llm),
        .init(title: "接入", keywords: "提供商 API Key 模型 接口地址 OpenAI DeepSeek Kimi 通义 豆包 Claude Gemini", tab: .assistant),
        .init(title: "助手设置 · 概览与用量", keywords: "助手设置 概览 用量 token 成功率 首字", tab: .assistant),
        .init(title: "助手设置 · 对话", keywords: "助手设置 对话 回复长度 历史轮数 温度 超时 流式", tab: .assistant),
        .init(title: "助手设置 · 能力与工具", keywords: "助手设置 能力 工具 联网 网页 动作 审批", tab: .assistant),
        .init(title: "助手设置 · 技能 / 连接器 / MCP", keywords: "助手设置 技能 连接器 MCP 外部工具", tab: .assistant),
        .init(title: "助手设置 · 安全与自动化", keywords: "助手设置 安全 审批 自动化 定时 记忆", tab: .assistant),
        .init(title: "快捷键", keywords: "快捷键 录制 菜单 保留键", tab: .shortcuts),
        .init(title: "关于", keywords: "版本 更新 许可 隐私 开源", tab: .about)
    ]

    /// 缓存体积要扫全盘；放到窗口出现后再算，避免打开设置时卡一下。
    func scheduleCacheRefresh() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            await refreshCacheSize()
            try? await Task.sleep(nanoseconds: 150_000_000)
            await refreshTVCache()
            try? await Task.sleep(nanoseconds: 150_000_000)
            store.refreshVaultState()
            // 模型目录可能上 GB，体积统计是目录遍历，同样放后台。
            let (siglip, llm) = await Task.detached(priority: .utility) {
                (ModelRegistry.sizeOnDisk(.siglip2), ModelRegistry.sizeOnDisk(.localLLM))
            }.value
            localModelBytes = siglip + llm
            localModelSizeText = "SigLIP2 \(byteText(siglip)) · 语言模型 \(byteText(llm))"
            withAnimation(.easeOut(duration: 0.2)) { statsReady = true }
        }
    }

    /// 「资源下载」：磁力搜索、边下边播、引擎与缓存；以后「一个入口搜所有资源」也落在这里。
    @ViewBuilder
    var downloadPage: some View {
        DownloadSettingsSection()
    }

    @ViewBuilder
    var pageContent: some View {
        page(for: selectedTab)
    }

    /// 单页构建入口：当前页与预热页共用，保证两边长得完全一样。
    @ViewBuilder
    func page(for tab: SettingsTab) -> some View {
        switch tab {
        case .general: generalPage
        case .appearance: appearancePage
        case .browsing: browsingPage
        case .playback: playbackPage
        case .download: downloadPage
        case .cinema: CinemaSettingsSection()
        case .television: televisionPage
        case .storage: storagePage
        case .devices: HostAccessSettingsSection()
        case .vision: visionPage
        case .llm: LocalModelsSettingsSection(scope: .llm)
        case .assistant: AssistantSettingsTab()
        case .shortcuts: ShortcutSettingsView()
        case .about: aboutPage
        }
    }
}
