#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import LumaContentCore
import LumaDomain
import LumaMobileKit
import LumaSourceKit

/// 电视页：接入的直播源直接展开成频道墙。
/// 直播按 mac 的分组与顺序排，进入时顺带测一轮线路延迟；
/// 夜航与回看用源的 XMLTV 节目单（epg + catchup-source），点节目就播。
struct PhoneTVView: View {
    var onAskAI: (String) -> Void

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @Environment(MobilePlaybackCenter.self) private var player
    @State private var store = MobileSourceStore.shared

    @State private var path: [MobileSourceRoute] = []
    /// 直播 / 夜航 / 回看与选中的源也记住，下次直接进上次那一屏。
    @AppStorage(SettingsKeys.mobileTVSegment) private var segmentRaw = TVSegment.live.rawValue
    @AppStorage(SettingsKeys.mobileTVSource) private var selectedIDRaw = ""
    @State private var channels: [MobileChannel] = []
    /// 当前源整台都没有的央视常看台：从别的启用源补进来，记下每条来自哪个源。
    @State private var foreignSourceNames: [String: String] = [:]
    @State private var supplementing = false
    @State private var loadedKey: String?
    @State private var isLoading = false
    /// 后台还在并源：首屏用缓存先出来，这里只做一条轻提示。
    @State private var isRefreshing = false
    @State private var loadedSources = 0
    @State private var totalSources = 0
    @State private var errorText: String?
    @State private var keyword = ""
    /// 频道分组也记住：下次进来还是上次停留的那一组。
    @AppStorage(SettingsKeys.mobileTVGroup) private var groupRaw = ""
    private var group: String? {
        get { groupRaw.isEmpty ? nil : groupRaw }
        nonmutating set { groupRaw = newValue ?? "" }
    }
    /// 分组方式与 mac 一致：按类型 / 按省份 / 按国家。
    @AppStorage(SettingsKeys.mobileTVGroupMode) private var groupModeRaw = TVGroupingMode.category.rawValue
    private var groupMode: TVGroupingMode {
        get { TVGroupingMode(rawValue: groupModeRaw) ?? .category }
        nonmutating set { groupModeRaw = newValue.rawValue }
    }
    /// 当前分组方式下的可选分组：只在频道或分组方式变化时重算。
    @State private var groupOptions: [String] = []
    /// 所在地省份（IP 归属地）：地方台面板把它排在第一位，与 mac / 电视端一致。
    @State private var homeProvince: String? = TVHomeRegion.cached
    /// 拉取失败过的源：自动换源时跳过，避免在几个坏源之间来回跳。
    @State private var failedPlaylists: Set<UUID> = []
    @State private var showImporter = false
    @State private var showGuide = false
    /// 左侧筛选抽屉：来源 / 分组 / 聚合方式都收在这里。
    @State private var showFilter = false
    @State private var filterIn = false
    /// 频道健康记录的版本号：恢复一个台后自增，让抽屉与频道墙重新读一遍隐藏表。
    @State private var healthTick = 0
    /// 已经预热过的频道数：只在频道数量变化时再握一次手，切分组 / 搜索不重复。
    @State private var prefetchedCount = 0
    /// 回看频道带分页：一次只铺这么多，点「更多」再往后接。
    @State private var catchupRailLimit = 40
    /// 分段横滑：拖动时整页跟着手指走，松手换页后再从另一侧滑回来。
    @State private var pageDrag: CGFloat = 0
    @State private var isSlidingSegment = false

    /// mac 的「最优源 / 本台线路」：默认最优源，同名频道并线后按画质挑线路。
    @AppStorage(SettingsKeys.mobileTVPreferBestSource) private var preferBestSource = true

    @State private var probes: [String: ProbeState] = [:]
    @State private var epg: TVEPGData?
    @State private var epgKey: String?
    @State private var isLoadingEPG = false
    /// 节目单的失败原因：区分「没拉到」与「台名没对上」，空态里直接说清楚。
    @State private var epgError: String?
    /// 夜航：节目分类与选中时段（nil = 全部时段）。
    @State private var nightFilter: NightFilter = .all
    @State private var nightHour: Int?
    /// 回看：时光尺选中的日期与频道；默认今天 + 第一个支持回看的频道。
    @State private var catchupDay = Date()
    @State private var catchupChannelID: String?
    /// 提醒中心：预约 / 追剧 / 赛事关注都收在这里。
    @State private var reminders = MobileTVReminders.shared
    @State private var showReminders = false
    /// 频道墙分批铺开：一次 80 个，滑到底自动续，和 mac 的频道墙一致。
    @State private var visibleCount = 80
    /// 频道分组 / 可回看频道 / 今晚节目缓存：只在 channels、epg 变化时重算。
    /// 之前这些都是计算属性，切一次分段要把几千个频道重新分组、把节目单重新扫好几遍。
    @State private var catchupChannels: [MobileChannel] = []
    @State private var tonightCache: [TonightEntry] = []
    /// 正在后台算今晚节目：首屏还没出来时给一屏会动的加载态，而不是空等。
    @State private var isBuildingTonight = false
    /// 夜航的补算任务：先算前几个台把界面铺出来，剩下的在后台逐段补。
    @State private var tonightTask: Task<Void, Never>?
    /// 回看当前频道所选日期的节目：缓存起来，body 里不再反复扫整份节目单。
    @State private var catchupPrograms: [TVEPGProgram] = []
    @State private var catchupTask: Task<Void, Never>?
    /// 当前频道在节目单里到底有没有排期：区分「这天没有」与「这个台没对上」。
    @State private var catchupChannelMatched = false
    /// 央视官方回看的查询计数：查完一天就自增，让「可回看」角标重算一次。
    @State private var cntvTick = 0
    /// 正在算当前频道的节目：给一屏骨架，别先闪一下「这一天没有节目单」。
    @State private var isLoadingCatchup = false

    private var segment: TVSegment {
        get { TVSegment(rawValue: segmentRaw) ?? .live }
        nonmutating set { segmentRaw = newValue.rawValue }
    }

    /// 切分段：电视 / 夜航 / 回看共用一处，顺手处理节目单的加载态。
    /// 重活（节目单匹配）一律放到这一帧画完之后再开始：
    /// 先让页面滑到位，用户看到的是「正在加载」，不是卡住的旧画面。
    private func selectSegment(_ next: TVSegment) {
        guard next != segment else { return }
        // 切到需要节目单的页时立刻进入加载态：别先闪一下「今晚还没有节目」再转圈。
        // 切回直播时把还没开始的加载态收掉，避免小转圈一直挂着。
        if next != .live, epg == nil {
            isLoadingEPG = true
        } else if next == .live, epg == nil {
            isLoadingEPG = false
        }
        if next == .night, tonightCache.isEmpty { isBuildingTonight = true }
        if next == .catchup, catchupPrograms.isEmpty { isLoadingCatchup = true }
        // 切走就把后台计算停掉，别在别的页上白占 CPU。
        if next != .night {
            tonightTask?.cancel()
            isBuildingTonight = false
        }
        if next != .catchup {
            catchupTask?.cancel()
            isLoadingCatchup = false
        }
        segment = next
        Task { @MainActor in
            await Task.yield()
            guard segment == next else { return }
            // 夜航只在切进来时算一次今晚节目；直播 / 回看不背这份开销。
            if next == .night { rebuildTonight() }
            if next == .catchup { refreshCatchupPrograms() }
        }
    }

    private var selectedID: UUID? {
        get { UUID(uuidString: selectedIDRaw) }
        nonmutating set { selectedIDRaw = newValue?.uuidString ?? "" }
    }

    /// 夜航的节目分类：对应 mac 的「全部 / 新闻 / 剧集 / 纪实 / 精选」胶囊，外加赛事。
    private enum NightFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case event = "赛事"
        case news = "新闻"
        case drama = "剧集"
        case doc = "纪实"
        case pick = "精选"

        var id: String { rawValue }
    }

    private enum ProbeState: Hashable {
        case ok(Int)
        case failed
    }

    private struct TonightEntry: Identifiable {
        var channel: MobileChannel
        var program: TVEPGProgram
        var id: String { channel.id + "|" + program.id }
    }

    /// 时间格式化只建一次：节目单可能上百行，每行新建 DateFormatter 会明显拖慢切页。
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let hourFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:00"
        return formatter
    }()

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "EEE"
        return formatter
    }()

    private static let dayNumberFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "d"
        return formatter
    }()

    private static let monthDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private var playlists: [TVPlaylist] { store.television }

    /// 默认源：启用中的第一个；都没启用时用第一个。
    private var defaultPlaylist: TVPlaylist? {
        let enabled = playlists.filter(\.isEnabled)
        return (enabled.isEmpty ? playlists : enabled).first
    }

    /// 第一次进页面挑源：优先本地有缓存、能秒开的那个。
    /// 主机下发的源可能只有 `inline://` 占位地址、缺播放列表文本，这种源进来只会报错，
    /// 所以排在「地址 / 内嵌文本完整的源」之后。
    private func pickInitialPlaylist() -> TVPlaylist? {
        let enabled = playlists.filter(\.isEnabled)
        let pool = enabled.isEmpty ? playlists : enabled
        let loaded = pool.first { !MobileIPTVClient.cachedChannels(for: $0).isEmpty }
        if let loaded { return loaded }
        func complete(_ playlist: TVPlaylist) -> Bool {
            if let inline = playlist.inlinePlaylist, !inline.isEmpty { return true }
            let url = playlist.urlString.lowercased()
            return url.hasPrefix("http://") || url.hasPrefix("https://") || url.hasPrefix("file://")
        }
        return pool.first(where: complete) ?? pool.first
    }

    /// 当前源拉不到时换哪个：优先同地区、还没失败过的启用源。
    private func fallbackPlaylist(after current: TVPlaylist?) -> TVPlaylist? {
        let enabled = playlists.filter(\.isEnabled)
        let pool = enabled.isEmpty ? playlists : enabled
        let candidates = pool.filter { $0.id != current?.id && !failedPlaylists.contains($0.id) }
        guard !candidates.isEmpty else { return nil }
        if let region = current?.region,
           let sameRegion = candidates.first(where: { $0.region == region }) {
            return sameRegion
        }
        return candidates.first
    }

    /// 当前源：记住的那一个，没记住就落到默认源。
    /// 不再有「全部源」聚合：多源并线要合并上千个频道，进页面明显变慢。
    private var activePlaylist: TVPlaylist? {
        playlists.first { $0.id == selectedID } ?? defaultPlaylist
    }

    /// 一次只解析一个源：频道墙、节目单、探测都只围绕它。
    private var loadTargets: [TVPlaylist] {
        activePlaylist.map { [$0] } ?? []
    }

    /// 优选源：和 mac 一样，同一时间只有一个；「本台线路」时不做跨源挑线。
    private var preferredSourceID: UUID? {
        preferBestSource ? store.preferredPlaylistID : nil
    }

    /// 拉取参数变化（换源 / 换聚合方式 / 换优选源）都要重载。
    private var loadSignature: String {
        let ids = loadTargets.map(\.id.uuidString).joined(separator: ",")
        return "\(ids)|\(preferBestSource)|\(preferredSourceID?.uuidString ?? "-")"
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                if playlists.isEmpty {
                    emptyState
                } else {
                    // 一行头：直播 / 夜航 / 回看 + 搜索 + 筛选；源与聚合方式收进筛选抽屉。
                    tvHeader
                        .padding(.top, 6)
                        .padding(.bottom, 8)
                    // 三个分段走跟手横滑：内容跟着手指走，换页后从另一侧滑回原位。
                    // 这里不再用淡入淡出——滑出去的那一下已经把「在换页」说清楚了。
                    ZStack {
                        Group {
                            switch segment {
                            case .live: liveContent
                            case .night: nightContent
                            case .catchup: catchupContent
                            }
                        }
                        .id(segment)
                        .offset(x: pageDrag)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(theme.bg)
            .overlay {
                if showFilter { filterCover }
            }
            .navigationBarHidden(true)
            .navigationDestination(for: MobileSourceRoute.self) { route in
                switch route {
                case .tvSources:
                    TVSourcesPage(path: $path)
                case .television(let playlist):
                    MobileTVChannelsView(playlist: playlist)
                case .catalog(let source):
                    MobileCatalogBrowseView(source: source, path: $path)
                case .detail(let source, let item):
                    MobileCatalogDetailView(source: source, item: item,
                                            onOpenPerson: { path.append(.person($0)) },
                                            scope: .cinema)
                case .person(let name):
                    MobilePersonPage(name: name, path: $path)
                case .aggregate(let title):
                    MobileTitleAggregatePage(title: title, path: $path, scope: .cinema)
                case .resourceLatest:
                    MobileResourceLatestPage(path: $path)
                case .cloudAccount, .cinemaSources, .resourceSites:
                    EmptyView()
                }
            }
        }
        .task(id: loadSignature) { await loadChannels() }
        .task(id: epgTaskKey) { await loadEPGIfNeeded() }
        .task {
            // 地方台面板的「所在地置顶」：与 mac 同一套规则，缓存命中就立即生效。
            if homeProvince == nil {
                if let cached = TVHomeRegion.cached {
                    homeProvince = cached
                } else {
                    homeProvince = await TVHomeRegion.detectIfNeeded()
                }
                rebuildGroupOptions()
            }
        }
        .onChange(of: filterKey) { _, _ in
            visibleCount = 80
            catchupRailLimit = 40
            probeVisiblePage()
        }
        // 翻到下一批再测下一批：进页面只测首屏这一页。
        .onChange(of: visibleCount) { _, _ in probeVisiblePage() }
        // 回看：换频道 / 拖日期都重算当前这一屏，不阻塞主线程扫整份节目单。
        .onChange(of: catchupDay) { _, _ in refreshCatchupPrograms() }
        .onChange(of: catchupChannelID) { _, _ in refreshCatchupPrograms() }
        .onChange(of: groupModeRaw) { _, _ in
            group = nil
            rebuildGroupOptions()
            visibleCount = 80
        }
        .onAppear {
            // 没有记住的源就落到默认源：现在没有「全部源」这一档了。
            // 挑第一个本地有缓存的源，进页面能直接铺墙，不会先撞上已失效的地址。
            if selectedID == nil { selectedID = pickInitialPlaylist()?.id }
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_TV_SEGMENT=night / catchup
            if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_TV_SEGMENT"],
               let wanted = TVSegment(rawValue: raw) {
                segment = wanted
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_TV_FILTER=1 直接展开筛选抽屉
            if ProcessInfo.processInfo.environment["LUMA_DEV_TV_FILTER"] == "1" {
                openFilter()
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_TV_REMINDERS=1 直接展开提醒中心
            if ProcessInfo.processInfo.environment["LUMA_DEV_TV_REMINDERS"] == "1" {
                showReminders = true
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_TV_SEARCH=CCTV 预填关键词，看搜索范围胶囊
            if let word = ProcessInfo.processInfo.environment["LUMA_DEV_TV_SEARCH"], !word.isEmpty {
                keyword = word
            }
            // 录像用：SIMCTL_CHILD_LUMA_DEV_TV_SWIPE=1 延迟一秒自动滑到下一段。
            if ProcessInfo.processInfo.environment["LUMA_DEV_TV_SWIPE"] == "1",
               let target = stepTarget(1) {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(1200))
                    slideToSegment(target)
                }
            }
            #endif
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json],
                      allowsMultipleSelection: true) { result in
            handleImport(result)
        }
        .sheet(isPresented: $showGuide) {
            MobileSourceGuideSheet {
                showGuide = false
                showImporter = true
            }
        }
        .sheet(isPresented: $showReminders) {
            MobileTVReminderSheet(refs: reminderRefs)
                .environment(\.phoneTheme, theme)
        }
    }

    // MARK: - 一行头（分段 + 搜索 + 筛选）

    /// 顶部只占一行：直播 / 夜航 / 回看 + 搜索 + 筛选。
    /// 源与聚合方式都收进左侧筛选抽屉，进页面不再先铺一长条源名。
    private var tvHeader: some View {
        HStack(spacing: 8) {
            ForEach(TVSegment.allCases, id: \.self) { item in
                let active = segment == item
                Button {
                    guard !active else { return }
                    slideToSegment(item)
                } label: {
                    VStack(spacing: 3) {
                        Text(item.label)
                            .font(.system(size: 14.5, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? theme.text : theme.text3)
                        Capsule()
                            .fill(active ? theme.accent : .clear)
                            .frame(width: active ? 16 : 0, height: 2.5)
                    }
                    // 选中放大：切换时有明确的「按下去」反馈，不用等页面内容出来。
                    .scaleEffect(active ? 1.1 : 1)
                    .padding(.horizontal, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            // 这一屏还在算（节目单 / 今晚排期 / 回看节目）就先转起来：
            // 切过去马上有反馈，不会看着像卡住了。
            if sectionLoading {
                SegmentSpinner()
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.text4)
                TextField("搜频道", text: $keyword)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .autocorrectionDisabled()
                if !keyword.isEmpty {
                    Button { keyword = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.text4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .frame(maxWidth: 168)
            .background(theme.surface2, in: Capsule())

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                openFilter()
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(filterActive ? theme.accent : theme.text2)
                    .frame(width: 32, height: 32)
                    .background(filterActive ? theme.accentSoft : theme.surface2, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("筛选")
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.66), value: segment)
        .animation(.easeOut(duration: 0.18), value: sectionLoading)
        .padding(.horizontal, PhoneSpacing.page)
    }

    /// 当前分段还有没有在算：顶部小转圈与加载骨架都看它。
    private var sectionLoading: Bool {
        switch segment {
        case .live:
            return isLoading && channels.isEmpty
        case .night:
            return isLoadingEPG || (isBuildingTonight && tonightEntries.isEmpty)
        case .catchup:
            return isLoadingEPG || isLoadingCatchup || (isLoading && channels.isEmpty)
        }
    }

    /// 筛选里改过任何一项（换源 / 挑分组 / 换聚合）就点亮按钮。
    private var filterActive: Bool {
        group != nil || !preferBestSource || store.preferredPlaylistID != nil
    }

    // MARK: - 左侧筛选抽屉

    private func openFilter() {
        filterIn = false
        showFilter = true
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { filterIn = true }
    }

    private func closeFilter() {
        withAnimation(.easeOut(duration: 0.2)) { filterIn = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            if !filterIn { showFilter = false }
        }
    }

    private var filterCover: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                filterPanel
                    .frame(width: min(330, geo.size.width - 40))
                    // 面板里的内容按安全区排版：底部已经让开了胶囊栏，
                    // 「完成」和「添加直播源」不会再被底栏压住。
                    .background {
                        theme.bg.ignoresSafeArea(edges: [.top, .bottom])
                    }
                    .offset(x: filterIn ? 0 : -400)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background {
                Color.black.opacity(0.001).ignoresSafeArea()
            }
            .onTapGesture { closeFilter() }
            .simultaneousGesture(
                DragGesture(minimumDistance: 18)
                    .onEnded { value in
                        let dx = value.translation.width
                        guard dx < -60, abs(dx) > abs(value.translation.height) else { return }
                        // 只有从左边缘或标题区起手的左滑才关，横滑分组不带走面板。
                        guard value.startLocation.x < 26 || value.startLocation.y < 100 else { return }
                        closeFilter()
                    }
            )
        }
    }

    private var filterPanel: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("筛选")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(theme.text)
                    Text("换源、挑分组、调聚合方式")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                }
                Spacer(minLength: 0)
                Button { closeFilter() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.text3)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(theme.surface2))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    filterSection("01", "来源") {
                        chipCloud(playlists.map(\.name),
                                  selected: activePlaylist?.name ?? "") { name in
                            guard let hit = playlists.first(where: { $0.name == name }),
                                  hit.id != activePlaylist?.id else { return }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            failedPlaylists.remove(hit.id)
                            withAnimation(.easeOut(duration: 0.18)) {
                                selectedID = hit.id
                                group = nil
                                keyword = ""
                                catchupChannelID = nil
                                visibleCount = 80
                                catchupRailLimit = 40
                            }
                        }
                    }

                    filterSection("02", "分组") {
                        VStack(alignment: .leading, spacing: 8) {
                            // 与 mac 一致：按类型 / 按省份 / 按国家。
                            HStack(spacing: 4) {
                                ForEach(TVGroupingMode.allCases) { mode in
                                    let active = groupMode == mode
                                    Button {
                                        guard !active else { return }
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        withAnimation(.easeOut(duration: 0.18)) {
                                            groupMode = mode
                                            group = nil
                                            visibleCount = 80
                                        }
                                    } label: {
                                        Text(mode.title)
                                            .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                            .foregroundStyle(active ? theme.bg : theme.text2)
                                            .padding(.horizontal, 10)
                                            .frame(height: 26)
                                            .background {
                                                RoundedRectangle(cornerRadius: 7)
                                                    .fill(active ? theme.text : theme.surface2)
                                            }
                                    }
                                    .buttonStyle(.plain)
                                }
                                Spacer(minLength: 0)
                            }
                            chipCloud(groupMode == .province ? groupOptions : ["全部"] + groupOptions,
                                      selected: group ?? (groupMode == .province ? "" : "全部")) { picked in
                                withAnimation(.easeOut(duration: 0.18)) {
                                    group = (picked == "全部" || picked == group) ? nil : picked
                                    visibleCount = 80
                                }
                            }
                        }
                    }

                    filterSection("03", "聚合方式") {
                        VStack(alignment: .leading, spacing: 10) {
                            Toggle("默认最优源（同名台按画质并线）", isOn: $preferBestSource)
                                .font(.system(size: 12.5))
                                .tint(theme.accent)
                            Text("优选源 · 同画质时优先")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.text4)
                            chipCloud(["跟随画质"] + playlists.map(\.name),
                                      selected: selectedPreferredName) { name in
                                if name == "跟随画质" {
                                    store.setPreferredPlaylist(nil)
                                } else if let hit = playlists.first(where: { $0.name == name }) {
                                    store.setPreferredPlaylist(hit.id)
                                }
                            }
                        }
                    }

                    filterSection("04", "频道健康") {
                        VStack(alignment: .leading, spacing: 8) {
                            // healthTick 只是让恢复后重新读一遍隐藏表；隐藏表本身在单例里。
                            let hidden = hiddenChannelRows
                            Text(hidden.isEmpty
                                 ? "没有隐藏的频道 · 连续起播失败 3 次会自动隐藏"
                                 : "已隐藏 \(hidden.count) 个频道")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.text4)
                            if !hidden.isEmpty {
                                VStack(spacing: 6) {
                                    ForEach(hidden.prefix(20)) { row in
                                        HStack(spacing: 8) {
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(row.name)
                                                    .font(.system(size: 11.5, weight: .medium))
                                                    .foregroundStyle(theme.text2)
                                                    .lineLimit(1)
                                                Text("失败 \(row.failures) 次")
                                                    .font(.system(size: 9.5).monospacedDigit())
                                                    .foregroundStyle(theme.text4)
                                            }
                                            Spacer(minLength: 0)
                                            Button {
                                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                MobileTVChannelHealth.shared.restore(key: row.key)
                                                healthTick += 1
                                                visibleCount = 80
                                            } label: {
                                                Text("恢复")
                                                    .font(.system(size: 10.5, weight: .semibold))
                                                    .foregroundStyle(theme.accent)
                                                    .padding(.horizontal, 9)
                                                    .frame(height: 24)
                                                    .background(theme.accentSoft, in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 6)
                                        .background(theme.surface2, in: RoundedRectangle(cornerRadius: 9))
                                    }
                                }
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    MobileTVChannelHealth.shared.restoreAll()
                                    healthTick += 1
                                    visibleCount = 80
                                    toast.show("已恢复全部隐藏频道")
                                } label: {
                                    Text("全部恢复（\(hidden.count)）")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(theme.accent)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 32)
                                        .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 9))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Button { showImporter = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 11, weight: .semibold))
                            Text("添加直播源")
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundStyle(theme.accent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 11))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 16)
            }

            Button { closeFilter() } label: {
                Text("完成")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(RoundedRectangle(cornerRadius: 13).fill(theme.accent))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
        }
        .background(theme.bg)
        .overlay(alignment: .trailing) {
            Rectangle().fill(theme.line).frame(width: 0.5)
        }
    }

    private var selectedPreferredName: String {
        playlists.first { $0.id == store.preferredPlaylistID }?.name ?? "跟随画质"
    }

    /// 频道健康里已隐藏的台：键 / 展示名 / 失败次数。
    private struct HiddenChannelRow: Identifiable {
        var key: String
        var name: String
        var failures: Int
        var id: String { key }
    }

    private var hiddenChannelRows: [HiddenChannelRow] {
        MobileTVChannelHealth.shared.hiddenChannels().compactMap { line in
            let parts = line.components(separatedBy: "\u{1F}")
            guard parts.count >= 3, let failures = Int(parts[2]) else { return nil }
            return HiddenChannelRow(key: parts[0], name: parts[1], failures: failures)
        }
    }

    private func filterSection<Content: View>(_ index: String, _ title: String,
                                              @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(index)
                    .font(.system(size: 9, weight: .bold).monospacedDigit())
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 5)
                    .frame(height: 15)
                    .background(theme.accentSoft, in: Capsule())
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
            }
            content()
        }
    }

    /// 和影院筛选同一套胶囊：固定高度、选中反色。
    private func chipCloud(_ options: [String], selected: String,
                           onPick: @escaping (String) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 58), spacing: 6)],
                  alignment: .leading, spacing: 6) {
            ForEach(options, id: \.self) { option in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onPick(option)
                } label: {
                    Text(option)
                        .font(.system(size: 11.5, weight: selected == option ? .semibold : .regular))
                        .foregroundStyle(selected == option ? theme.bg : theme.text2)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .frame(maxWidth: .infinity)
                        .background {
                            RoundedRectangle(cornerRadius: 7)
                                .fill(selected == option ? theme.text : theme.surface2)
                        }
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 直播

    private var liveContent: some View {
        VStack(spacing: 0) {
            groupRail
            channelContent
                // 频道墙上左右滑：直播 → 夜航 → 回看。
                .simultaneousGesture(segmentSwipe)
        }
    }

    private var segmentSwipe: some Gesture {
        // 起手 12pt 就认定「这是横滑」，别让卡片的点击先被抬起。
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !isSlidingSegment else { return }
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height) * 1.2 else { return }
                // 到头了还往里拖：给一点阻尼，明确告诉用户没有下一段了。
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
    private func stepTarget(_ delta: Int) -> TVSegment? {
        let all = TVSegment.allCases
        guard let index = all.firstIndex(of: segment) else { return nil }
        let next = index + delta
        return all.indices.contains(next) ? all[next] : nil
    }

    private func snapBack() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) { pageDrag = 0 }
    }

    /// 换分段的三步：旧页滑出去 → 换内容（不带动画，直接放到另一侧）→ 滑回原位。
    /// 重活都在 `selectSegment` 里延后一帧，滑入的这段时间不会被计算卡住。
    private func slideToSegment(_ target: TVSegment) {
        guard target != segment, !isSlidingSegment else { return }
        let all = TVSegment.allCases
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
                selectSegment(target)
            }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.9)) { pageDrag = 0 }
            isSlidingSegment = false
        }
    }

    private var groupNames: [String] { groupOptions }

    @ViewBuilder
    private var groupRail: some View {
        if !groupNames.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    // 地方台面板不给「全部」：第一颗就是所在地省份，再点一次取消。
                    if groupMode != .province {
                        PhoneChip(text: "全部", selected: group == nil) { group = nil }
                    }
                    ForEach(groupNames, id: \.self) { name in
                        PhoneChip(text: name, selected: group == name) {
                            group = group == name ? nil : name
                        }
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
            .padding(.bottom, 8)
        }
    }

    /// 频道在当前分组方式下的归属：与 mac 的 `section(for:)` 同一套规则。
    /// 省份模式只对大陆频道生效，境外频道退回按类型分组。
    private func groupName(for channel: MobileChannel) -> String {
        switch groupMode {
        case .category:
            return channel.group ?? "其他"
        case .province:
            guard channel.tv.region == .mainland else { return channel.group ?? "其他" }
            return channel.tv.province ?? TVProvinces.section(for: channel.name)
        case .country:
            return TVCountries.country(for: channel.tv)
        }
    }

    /// 省份分组的顺序：省市按行政区排；认不出省份的退回类型顺序排在后面。
    private func groupRank(_ name: String) -> Int {
        switch groupMode {
        case .category:
            return TVGrouping.rank(name)
        case .province:
            let index = TVProvinces.rank(name)
            return index < TVProvinces.ordered.count ? index : TVProvinces.ordered.count + TVGrouping.rank(name)
        case .country:
            return TVCountries.rank(name)
        }
    }

    /// 当前分组方式下的分组清单：只列出这个源里真实存在的分组。
    private func rebuildGroupOptions() {
        var names = Set<String>()
        var minNumber: [String: Int] = [:]
        for channel in channels {
            let name = groupName(for: channel)
            names.insert(name)
            if let value = channel.tv.channelNumberValue {
                minNumber[name] = min(minNumber[name] ?? value, value)
            }
        }
        groupOptions = names.sorted { lhs, rhs in
            // 清单写死台号时按组内最小台号排：这就是电视端的分组顺序（直辖市 → 省份 → 港澳台）。
            let left = minNumber[lhs], right = minNumber[rhs]
            if let left, let right, left != right { return left < right }
            if left != nil && right == nil { return true }
            if left == nil && right != nil { return false }
            let leftRank = groupRank(lhs), rightRank = groupRank(rhs)
            return leftRank == rightRank ? lhs < rhs : leftRank < rightRank
        }
        // 所在地省份置顶：与 mac 一致，地方台面板第一颗就是「我在的省」。
        if groupMode == .province, let home = homeProvince,
           let index = groupOptions.firstIndex(of: home), index > 0 {
            groupOptions.remove(at: index)
            groupOptions.insert(home, at: 0)
        }
    }

    /// 分组 + 搜索后仍保持 mac 的顺序。
    /// 分组直接取缓存好的组内数组，不再逐条在 channels 里二次查找（几千条时是平方级）。
    /// 被频道健康隐藏的台不进列表；搜索同时认中文 / 英文与拼音首字母。
    private var filteredChannels: [MobileChannel] {
        var list = channels.filter { !MobileTVChannelHealth.shared.isHidden(channel: $0.tv) }
        if let group {
            list = list.filter { groupName(for: $0) == group }
        }
        let key = keyword.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty {
            list = list.filter { MobilePinyin.matches($0.name, query: key) }
        }
        return list
    }

    /// 换源 / 换分组 / 改搜索时重新从第一批铺起。
    private var filterKey: String {
        "\(selectedID?.uuidString ?? "all")|\(group ?? "")|\(keyword)|\(channels.count)"
    }

    @ViewBuilder
    private var channelContent: some View {
        // 一次渲染只算一遍筛选结果：之前每个分支各算一次，等于一次切换算四遍。
        let list = filteredChannels
        if isLoading && channels.isEmpty {
            ScrollView {
                PhoneLoadingHint(title: "正在接通频道…",
                                 subtitle: "正在读取直播源的频道表")
                    .padding(.top, 6)
                // 和频道卡同尺寸的骨架：先给出墙面，再一格格亮起来。
                LazyVGrid(columns: [GridItem(.flexible())], spacing: 8) {
                    ForEach(0..<8, id: \.self) { _ in
                        HStack(spacing: 12) {
                            PhoneSkeleton(corner: 12)
                                .frame(width: 64, height: 64)
                            VStack(alignment: .leading, spacing: 5) {
                                PhoneSkeleton(corner: 3).frame(height: 13)
                                PhoneSkeleton(corner: 3).frame(width: 72, height: 9)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.line, lineWidth: 0.5))
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
        } else if let errorText {
            VStack(spacing: 10) {
                PhoneEmptyState(icon: "tv.slash", title: "拉不到频道", message: errorText,
                                actionTitle: "重试") {
                    Task { await loadChannels(force: true) }
                }
                Spacer()
            }
            .padding(.top, 26)
        } else if channels.isEmpty {
            VStack(spacing: 10) {
                PhoneEmptyState(icon: "tv", title: "这个源里没有频道",
                                message: "检查 M3U 内容，或换一个直播源。")
                Spacer()
            }
            .padding(.top, 26)
        } else if list.isEmpty {
            VStack(spacing: 10) {
                PhoneEmptyState(icon: "magnifyingglass", title: "没有匹配的频道",
                                message: "换个关键词，或切回「全部」分组；已隐藏的台可在筛选 › 频道健康里恢复。")
                Spacer()
            }
            .padding(.top, 26)
        } else {
            let shown = Array(list.prefix(visibleCount))
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible())], spacing: 8) {
                    ForEach(shown) { channel in
                        channelCard(channel)
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)

                if visibleCount < list.count {
                    MobilePagingFooter(isLoading: false, hasMore: true, doneText: "", autoTrigger: false) {
                        visibleCount += 80
                    }
                } else {
                    Text("已显示全部 \(list.count) 个频道")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                        .frame(height: 40)
                        .frame(maxWidth: .infinity)
                }
            }
            // 离底部不足一屏就继续铺频道，不用手动点「加载更多」。
            .mobileAutoPaging(isEnabled: visibleCount < list.count) {
                visibleCount += 80
            }
            .refreshable { await loadChannels(force: true) }
        }
    }

    private func channelCard(_ channel: MobileChannel) -> some View {
        Button {
            play(channel)
        } label: {
            HStack(spacing: 12) {
                // 一列布局里台标是唯一的大图：给到 64，占位更实在。
                ChannelMark(channel: channel, size: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text(channel.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text(channel.subtitle.isEmpty ? (channel.group ?? "直播") : channel.subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.text4)
                            .lineLimit(1)
                        probeBadge(channel)
                        if let donor = foreignSourceNames[channel.id] {
                            foreignBadge(donor)
                        }
                    }
                }
                Spacer(minLength: 6)
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 23))
                    .foregroundStyle(theme.accent.opacity(0.85))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.line, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 从别的源补进来的台：标出它来自哪个源。
    private func foreignBadge(_ donor: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "arrow.triangle.merge")
                .font(.system(size: 8, weight: .bold))
            Text("来自 \(donor)")
                .font(.system(size: 9))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .foregroundStyle(theme.isDark ? MobileBrand.glow : MobileBrand.ember)
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(MobileBrand.amber.opacity(0.16), in: Capsule())
        .frame(maxWidth: 118, alignment: .leading)
    }

    @ViewBuilder
    private func probeBadge(_ channel: MobileChannel) -> some View {
        switch probes[channel.id] {
        case .ok(let milliseconds):
            latencyBadge(dot: latencyColor(milliseconds), text: "\(milliseconds)")
        case .failed:
            latencyBadge(dot: Color.red.opacity(0.85), text: "慢")
        default:
            EmptyView()
        }
    }

    /// 探测结果的小胶囊：一列布局后台标不再是深色底，改用主题色，浅色模式下也看得清。
    private func latencyBadge(dot: Color, text: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(dot).frame(width: 5, height: 5)
            Text(text)
                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                .foregroundStyle(theme.text4)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(theme.surface2, in: Capsule())
    }

    private func latencyColor(_ milliseconds: Int) -> Color {
        if milliseconds < 400 { return .green }
        if milliseconds < 1200 { return .yellow }
        return .orange
    }

    // MARK: - 夜航

    /// 夜航节目缓存：channels / epg 变化后重算一次，渲染、筛选、提醒都用它。
    private var tonightEntries: [TonightEntry] { tonightCache }

    /// 一批频道在今晚窗口里的节目（18:00 起 8 小时）。
    /// 台名匹配要扫整份节目单：放进后台算，主线程只负责把结果贴上去。
    /// 这样切到夜航时界面不会被一次几百毫秒的匹配冻住。
    private nonisolated static func tonightChunk(_ list: [MobileChannel],
                                                 start: Date, end: Date,
                                                 epg: TVEPGData) -> [TonightEntry] {
        var result: [TonightEntry] = []
        for channel in list {
            let programs = MobileEPG.programs(for: channel.tv, in: epg)
                .filter { $0.end > start && $0.start < end && $0.start > start.addingTimeInterval(-1800) }
            for program in programs.prefix(6) {
                result.append(TonightEntry(channel: channel, program: program))
            }
        }
        return result
    }

    private nonisolated static func tonightChunkAsync(_ list: [MobileChannel],
                                                      start: Date, end: Date,
                                                      epg: TVEPGData) async -> [TonightEntry] {
        await Task.detached(priority: .userInitiated) {
            tonightChunk(list, start: start, end: end, epg: epg)
        }.value
    }

    /// 先在后台算前 6 个台把第一屏顶出来，其余每 12 个台补一段。
    /// 全程不占主线程；加载期间界面是那个会动的「正在搜台」骨架。
    private func rebuildTonight() {
        tonightTask?.cancel()
        guard segment == .night, let epg, !channels.isEmpty else {
            tonightCache = []
            isBuildingTonight = false
            return
        }
        let calendar = Calendar.current
        let now = Date()
        let start = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now
        let end = calendar.date(byAdding: .hour, value: 8, to: start) ?? now
        let all = Array(channels.prefix(60))
        let head = Array(all.prefix(6))
        isBuildingTonight = tonightCache.isEmpty
        tonightTask = Task { @MainActor in
            // 第一段：最快速度给出第一屏。
            let first = await Self.tonightChunkAsync(head, start: start, end: end, epg: epg)
            guard !Task.isCancelled else { return }
            tonightCache = first.sorted { $0.program.start < $1.program.start }
            isBuildingTonight = false
            // 剩下的：一段一段补，每段之间让界面先画。
            var result = tonightCache
            var index = all.count > head.count ? head.count : all.count
            while index < all.count {
                if Task.isCancelled { return }
                await Task.yield()
                let next = min(index + 12, all.count)
                let chunk = await Self.tonightChunkAsync(Array(all[index..<next]),
                                                         start: start, end: end, epg: epg)
                guard !Task.isCancelled else { return }
                result.append(contentsOf: chunk)
                tonightCache = result.sorted { $0.program.start < $1.program.start }
                index = next
            }
        }
    }

    /// channels 变化后统一重建缓存：分组、可回看频道、今晚节目。
    private func rebuildChannelCaches() {
        catchupChannels = channels.filter {
            $0.tv.catchUpSource?.isEmpty == false || TVCNTVCatchUp.supports($0.tv)
        }
        rebuildGroupOptions()
        if let group, !groupOptions.contains(group) { self.group = nil }
        refreshCatchupPrograms()
        // 今晚节目要按 EPG 逐台匹配：只在夜航页重算，直播 / 回看不为它白扫一遍。
        if segment == .night { rebuildTonight() }
        prefetchChannelsIfNeeded()
    }

    /// 换台预热：频道表加载完成后（按频道数量判断只调一次）把前几条主线路提前握手。
    /// 已隐藏的台不预热——它们本来就不会被点到。
    private func prefetchChannelsIfNeeded() {
        let list = channels.filter { !MobileTVChannelHealth.shared.isHidden(channel: $0.tv) }
        guard !list.isEmpty, list.count != prefetchedCount else { return }
        prefetchedCount = list.count
        MobileTVChannelPrefetch.shared.warm(channels: list.map(\.tv))
    }

    private var nightContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14, pinnedViews: [.sectionHeaders]) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Image(systemName: "moon.stars.fill")
                                .font(.system(size: 10, weight: .semibold))
                            Text("夜航 · 今晚 18:00 起")
                                .font(.system(size: 9.5, weight: .semibold))
                                .kerning(1)
                        }
                        .foregroundStyle(theme.accent)
                        Text("今晚看什么")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(theme.text)
                    }
                    Spacer()
                    Button { showReminders = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bell")
                                .font(.system(size: 10, weight: .semibold))
                            Text("提醒")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(theme.text2)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(theme.surface2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Button { onAskAI("帮我排今晚的节目单") } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles").font(.system(size: 10, weight: .semibold))
                            Text("AI 排一下").font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(theme.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, PhoneSpacing.page)

                if isLoadingEPG || (isBuildingTonight && tonightEntries.isEmpty) {
                    TVGuideLoading(kind: .night)
                } else if epg == nil || tonightEntries.isEmpty {
                    PhoneEmptyState(icon: "antenna.radiowaves.left.and.right",
                                    title: epgError == nil ? "今晚还没有节目" : "节目单没对上",
                                    message: epgError ?? "节目单里没有 18:00 之后的排期，换个源或明天再看。",
                                    actionTitle: "重新拉取") {
                        Task { await loadEPG(force: true) }
                    }
                    .padding(.top, 20)
                } else {
                    heatStrip
                    eventSection
                    nightFilterChips
                    nightProgramsOrEmpty
                        // 节目列表上左右滑：夜航 ⇄ 直播 / 回看。
                        .simultaneousGesture(segmentSwipe)
                }
            }
            .padding(.top, 2)
        }
        .refreshable { await loadEPG(force: true) }
    }

    /// 时段热度：每小时有多少节目，点一根柱子就只看那个时段。
    private var heatStrip: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "flame.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(MobileBrand.gold)
                Text("时段热度")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.text2)
                Text("点柱子筛选")
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.text4)
                Spacer()
            }
            .padding(.horizontal, PhoneSpacing.page)

            HStack(alignment: .bottom, spacing: 6) {
                ForEach(nightHeatHours, id: \.hour) { slot in
                    let selected = nightHour == slot.hour
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            nightHour = selected ? nil : slot.hour
                        }
                    } label: {
                        VStack(spacing: 4) {
                            Text(slot.count > 0 ? "\(slot.count)" : "·")
                                .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                .foregroundStyle(selected ? theme.accent : theme.text4)
                            RoundedRectangle(cornerRadius: 5)
                                .fill(selected
                                      ? AnyShapeStyle(LinearGradient(colors: [MobileBrand.gold, MobileBrand.amber],
                                                                     startPoint: .top, endPoint: .bottom))
                                      : AnyShapeStyle(theme.surface3))
                                .frame(height: 8 + slot.height)
                            Text(slot.label)
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(selected ? theme.accent : theme.text4)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    private var nightHeatHours: [(hour: Int, label: String, count: Int, height: CGFloat)] {
        let calendar = Calendar.current
        let counts = Dictionary(grouping: tonightEntries) { calendar.component(.hour, from: $0.program.start) }
            .mapValues(\.count)
        let maxCount = max(counts.values.max() ?? 1, 1)
        return (18...23).map { hour in
            let count = counts[hour] ?? 0
            return (hour: hour,
                    label: String(format: "%02d", hour),
                    count: count,
                    height: CGFloat(count) / CGFloat(maxCount) * 26)
        }
    }

    /// 最近赛事：节目名里带「杯 / 联赛 / 决赛 / vs」的，单独拎出来先看。
    private static let eventWords = ["世界杯", "欧洲杯", "欧冠", "英超", "西甲", "意甲", "德甲", "中超",
                                     "NBA", "CBA", "网球", "斯诺克", "大奖赛", "决赛", "半决赛",
                                     "1/8", "1/16", "1/4", "vs", "VS", "对阵", "联赛", "杯"]

    private static func isEvent(_ title: String) -> Bool {
        eventWords.contains { title.range(of: $0, options: .caseInsensitive) != nil }
    }

    private var eventEntries: [TonightEntry] {
        tonightEntries.filter { Self.isEvent($0.program.title) }
    }

    @ViewBuilder
    private var eventSection: some View {
        let events = eventEntries
        if !events.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: "sportscourt.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(MobileBrand.ember)
                    Text("最近赛事")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.text2)
                    Text("\(events.count) 场")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                    Spacer()
                    Button { showReminders = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bell.badge")
                                .font(.system(size: 9.5))
                            Text(reminders.sportFollows.isEmpty ? "关注赛事" : "已关注 \(reminders.sportFollows.count)")
                                .font(.system(size: 10))
                        }
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(theme.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, PhoneSpacing.page)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 9) {
                        ForEach(events.prefix(8)) { entry in
                            eventCard(entry)
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                }
            }
        }
    }

    private func eventCard(_ entry: TonightEntry) -> some View {
        Button {
            playProgram(entry.program, channel: entry.channel)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 5) {
                    Text(startClock(entry.program))
                        .font(.system(size: 15, weight: .bold).monospacedDigit())
                        .foregroundStyle(entry.program.isLive ? theme.danger : theme.text)
                    if entry.program.isLive {
                        liveBadge
                    }
                    Spacer()
                }
                Text(entry.program.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.text)
                    .lineLimit(2)
                    .frame(height: 34, alignment: .topLeading)
                HStack(spacing: 4) {
                    ChannelMark(channel: entry.channel, size: 16)
                    Text(entry.channel.name)
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    Image(systemName: entry.program.isLive ? "dot.radiowaves.left.and.right" : "clock.arrow.circlepath")
                        .font(.system(size: 9))
                    Text(entry.program.isLive ? "看直播" : "回看")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundStyle(entry.program.isLive ? theme.danger : theme.accent)
            }
            .padding(11)
            .frame(width: 176, alignment: .leading)
            .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .stroke(entry.program.isLive ? theme.danger.opacity(0.35) : theme.line, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(followCandidates(entry.program.title), id: \.self) { word in
                Button(reminders.isFollowingSport(word) ? "取消关注「\(word)」" : "关注「\(word)」") {
                    toast.show(reminders.toggleSportFollow(word))
                }
            }
            if !followCandidates(entry.program.title).isEmpty { Divider() }
            Button(reminders.isReminded(programID: entry.program.id) ? "取消预约" : "预约这场") {
                Task {
                    toast.show(await reminders.toggleReminder(ref(entry.program, channel: entry.channel)))
                }
            }
        }
    }

    /// 从节目名里拆出可以关注的球队 / 联赛词：太泛的词不出现，避免一堆无意义的关注。
    private func followCandidates(_ title: String) -> [String] {
        let separators = CharacterSet(charactersIn: " ·-/|:：·（）()【】[]")
        let generic = ["直播", "回看", "高清", "超清", "标清", "比赛", "赛事", "体育",
                       "频道", "央视", "卫视", "今晚", "节目", "国际", "小组", "第", "轮"]
        var seen: [String] = []
        for raw in title.components(separatedBy: separators) {
            let word = raw.trimmingCharacters(in: .whitespaces)
            guard word.count >= 2, word.count <= 8,
                  !word.allSatisfy({ $0.isNumber }),
                  !generic.contains(where: { word.contains($0) }),
                  !seen.contains(word) else { continue }
            seen.append(word)
        }
        return Array(seen.prefix(4))
    }

    private var nightFilterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(NightFilter.allCases) { item in
                    PhoneChip(text: item.rawValue, selected: nightFilter == item) {
                        withAnimation(.easeOut(duration: 0.18)) { nightFilter = item }
                    }
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    private var nightFilteredEntries: [TonightEntry] {
        let calendar = Calendar.current
        return tonightEntries.filter { entry in
            guard let hour = nightHour else { return matchesNightFilter(entry) }
            return calendar.component(.hour, from: entry.program.start) == hour
                && matchesNightFilter(entry)
        }
    }

    @ViewBuilder private var nightProgramsOrEmpty: some View {
        if nightFilteredEntries.isEmpty {
            PhoneEmptyState(icon: "line.3.horizontal.decrease.circle",
                            title: "这一段没有节目",
                            message: "换个时段或换个分类看看，点上面柱子可以取消筛选。")
                .padding(.top, 18)
        } else {
            nightProgramSections
        }
    }

    private var nightProgramSections: some View {
        var order: [String] = []
        var buckets: [String: [TonightEntry]] = [:]
        for entry in nightFilteredEntries {
            let hour = Self.hourFormatter.string(from: entry.program.start)
            if buckets[hour] == nil {
                buckets[hour] = []
                order.append(hour)
            }
            buckets[hour]?.append(entry)
        }
        return ForEach(order, id: \.self) { hour in
            Section {
                ForEach(buckets[hour] ?? []) { entry in
                    nightRow(entry)
                }
            } header: {
                HStack(spacing: 6) {
                    Text(hour)
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(theme.accent)
                    Text("\(buckets[hour]?.count ?? 0) 个节目")
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                    Rectangle().fill(theme.line).frame(height: 0.5)
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.vertical, 7)
                .background(theme.bg)
            }
        }
    }

    private static let newsWords = ["新闻", "联播", "朝闻", "午间", "晚间", "访谈", "观察", "播报"]
    private static let dramaWords = ["剧", "影院", "片场", "电视剧"]
    private static let docWords = ["纪录", "自然", "探索", "人文", "地理"]

    private func matchesNightFilter(_ entry: TonightEntry) -> Bool {
        let title = entry.program.title
        switch nightFilter {
        case .all:
            return true
        case .event:
            return Self.isEvent(title)
        case .news:
            return Self.newsWords.contains { title.contains($0) }
        case .drama:
            return Self.dramaWords.contains { title.contains($0) }
        case .doc:
            return Self.docWords.contains { title.contains($0) }
        case .pick:
            return entry.channel.tv.catchUpSource?.isEmpty == false
                || TVCNTVCatchUp.supports(entry.channel.tv)
                || entry.program.isLive
        }
    }

    private func startClock(_ program: TVEPGProgram) -> String {
        Self.clockFormatter.string(from: program.start)
    }

    private var liveBadge: some View {
        Text("直播中")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(theme.danger, in: Capsule())
    }

    private func nightRow(_ entry: TonightEntry) -> some View {
        Button {
            playProgram(entry.program, channel: entry.channel)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(timeRange(entry.program))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(entry.program.isLive ? theme.danger : theme.text4)
                    Text(entry.channel.name)
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                        .lineLimit(1)
                }
                .frame(width: 68, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.program.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.text)
                        .lineLimit(1)
                    if let subtitle = entry.program.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(theme.text4)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)

                if entry.program.isLive {
                    liveBadge
                } else if entry.channel.tv.catchUpSource?.isEmpty == false
                    || TVCNTVCatchUp.canCatchUp(channel: entry.channel.tv, program: entry.program) {
                    HStack(spacing: 3) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 10))
                        Text("回看")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(theme.accent)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5)
                .padding(.leading, PhoneSpacing.page + 68)
        }
    }

    // MARK: - 回看

    private var catchupChannel: MobileChannel? {
        if let id = catchupChannelID,
           let hit = catchupChannels.first(where: { $0.id == id }) {
            return hit
        }
        return catchupChannels.first
    }

    /// 时光尺：前三天留给回看，今天与明天用来预约。
    private var rulerDays: [(date: Date, weekday: String, day: String, isToday: Bool)] {
        let calendar = Calendar.current
        return (-3...1).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: Date()) else { return nil }
            return (date: date,
                    weekday: Self.weekdayFormatter.string(from: date),
                    day: Self.dayNumberFormatter.string(from: date),
                    isToday: calendar.isDateInToday(date))
        }
    }

    private var catchupDayPrograms: [TVEPGProgram] { catchupPrograms }

    /// 重算回看节目：先清空让骨架屏（或上一屏）立刻让位，下一帧再做台名匹配。
    /// 换频道 / 拖时光尺时不会卡在「扫完整份节目单」上。
    private func refreshCatchupPrograms() {
        catchupTask?.cancel()
        guard let channel = catchupChannel, let epg else {
            catchupPrograms = []
            catchupChannelMatched = false
            isLoadingCatchup = false
            return
        }
        catchupPrograms = []
        isLoadingCatchup = true
        catchupTask = Task { @MainActor in
            await Task.yield()
            let day = catchupDay
            let matched = await Self.catchupMatch(channel.tv, epg: epg)
            if Task.isCancelled { return }
            // 央视官方回看：按「频道 + 日期」查一次，下面才敢在行内标「可回看」。
            if let key = TVCNTVCatchUp.channelKey(name: channel.name, tvgID: channel.tv.tvgID) {
                await TVCNTVCatchUp.vodStarts(channelKey: key, day: day)
                if Task.isCancelled { return }
                cntvTick &+= 1
            }
            isLoadingCatchup = false
            catchupChannelMatched = !matched.isEmpty
            catchupPrograms = matched
                .filter { Calendar.current.isDate($0.start, inSameDayAs: day) }
        }
    }

    /// 台名匹配同样扫整份节目单：放后台算，主线程只贴结果。
    private nonisolated static func catchupMatch(_ channel: TVChannel,
                                                 epg: TVEPGData) async -> [TVEPGProgram] {
        await Task.detached(priority: .userInitiated) {
            MobileEPG.programs(for: channel, in: epg)
        }.value
    }

    /// 排提醒用的节目引用：回看页当前频道所选日期 + 夜航里的今晚节目。
    private var reminderRefs: [MobileTVProgramRef] {
        let channel = catchupChannel
        let dayRefs = catchupDayPrograms.map { ref($0, channel: channel) }
        return dayRefs + tonightEntries.map { ref($0.program, channel: $0.channel) }
    }

    private func ref(_ program: TVEPGProgram, channel: MobileChannel?) -> MobileTVProgramRef {
        MobileTVProgramRef(programID: program.id,
                           title: program.title,
                           channelID: channel?.id ?? "",
                           channelName: channel?.name ?? "",
                           start: program.start,
                           end: program.end,
                           catchUpAvailable: channel.map { TVCNTVCatchUp.supports($0.tv) } ?? false)
    }

    private var catchupContent: some View {
        VStack(spacing: 0) {
            catchupHeader
            channelRail
            timeRuler
            catchupProgramList
        }
    }

    private var catchupHeader: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 10, weight: .semibold))
                    Text("回看 · 时光尺")
                        .font(.system(size: 9.5, weight: .semibold))
                        .kerning(1)
                }
                .foregroundStyle(theme.accent)
                Text(catchupChannel?.name ?? (isLoading && channels.isEmpty ? "正在读取频道…" : "没有可回看的频道"))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
            }
            Spacer()
            Button { showReminders = true } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "bell")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.text2)
                        .frame(width: 32, height: 30)
                    let count = reminders.upcoming.count
                    if count > 0 {
                        Text("\(min(count, 9))")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(minWidth: 13, minHeight: 13)
                            .background(theme.danger, in: Capsule())
                            .offset(x: 4, y: -2)
                    }
                }
            }
            .buttonStyle(.plain)
            Button { Task { await loadEPG(force: true) } } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text2)
                    .frame(width: 30, height: 30)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 2)
    }

    private var channelRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(catchupChannels.prefix(catchupRailLimit))) { channel in
                    let active = catchupChannel?.id == channel.id
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { catchupChannelID = channel.id }
                    } label: {
                        HStack(spacing: 5) {
                            ChannelMark(channel: channel, size: 16)
                            Text(channel.name)
                                .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                .lineLimit(1)
                            if active {
                                Text("\(channel.tv.effectiveCatchUpDays) 天")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(theme.accent)
                            }
                        }
                        .foregroundStyle(active ? theme.text : theme.text3)
                        .padding(.horizontal, 9)
                        .frame(height: 30)
                        .background(active ? theme.surface : theme.surface2, in: Capsule())
                        .overlay(Capsule().stroke(active ? theme.accent.opacity(0.35) : theme.line,
                                                  lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }

                // 可回看频道只铺一批，剩下的点「更多」再接，横滑不会先铺几百个台。
                if catchupChannels.count > catchupRailLimit {
                    Button {
                        catchupRailLimit += 40
                    } label: {
                        Text("更多 \(catchupChannels.count - catchupRailLimit)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(theme.accent)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(theme.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
        .padding(.top, 9)
    }

    /// 时光尺：五天均分一条，按住左右拖就能换日，和 mac 的传送门是同一件事的手机版。
    private var timeRuler: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let count = max(rulerDays.count, 1)
            let column = width / CGFloat(count)
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(theme.line, lineWidth: 0.5))
                HStack(spacing: 0) {
                    ForEach(rulerDays, id: \.date) { item in
                        let active = Calendar.current.isDate(item.date, inSameDayAs: catchupDay)
                        VStack(spacing: 3) {
                            Text(item.isToday ? "今天" : item.weekday)
                                .font(.system(size: 9, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? theme.accent : theme.text4)
                            Text(item.day)
                                .font(.system(size: 16, weight: active ? .bold : .medium).monospacedDigit())
                                .foregroundStyle(active ? theme.text : theme.text3)
                            Capsule()
                                .fill(active ? MobileBrand.gold : Color.clear)
                                .frame(width: 14, height: 2.5)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .contentShape(Rectangle())
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard !rulerDays.isEmpty else { return }
                        let index = min(max(Int(value.location.x / column), 0), rulerDays.count - 1)
                        let target = rulerDays[index].date
                        if !Calendar.current.isDate(target, inSameDayAs: catchupDay) {
                            catchupDay = target
                        }
                    }
            )
            .accessibilityLabel("回看日期")
            .accessibilityValue(dayLabelForRuler)
        }
        .frame(height: 56)
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 8)
    }

    private var dayLabelForRuler: String {
        Self.monthDayFormatter.string(from: catchupDay)
    }

    @ViewBuilder
    private var catchupProgramList: some View {
        if isLoading && channels.isEmpty {
            // 频道表还在拉：先给会动的加载态，别先报「这个源没有回看」。
            TVGuideLoading(kind: .catchup)
            Spacer(minLength: 20)
        } else if catchupChannels.isEmpty {
            PhoneEmptyState(icon: "clock.arrow.circlepath", title: "这个源没有回看",
                            message: "回看由直播源声明（catchup-source）；接入后按频道显示节目单。")
                .padding(.top, 24)
            Spacer(minLength: 20)
        } else if isLoadingEPG || isLoadingCatchup {
            TVGuideLoading(kind: .catchup)
        } else if catchupDayPrograms.isEmpty {
            let channelMatched = catchupChannelMatched
            PhoneEmptyState(icon: channelMatched ? "calendar.badge.exclamationmark" : "text.magnifyingglass",
                            title: epgError == nil && channelMatched ? "这一天没有节目单" : "这个频道没对上节目单",
                            message: channelMatched
                                ? "节目单里没有这天的排期，往前翻几天，或换一个频道看看。"
                                : (epgError ?? "节目单里没有「\(catchupChannel?.name ?? "这个频道")」的排期。"),
                            actionTitle: "重新拉取") {
                Task { await loadEPG(force: true) }
            }
            .padding(.top, 22)
            Spacer(minLength: 20)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(catchupDayPrograms) { program in
                        if let channel = catchupChannel {
                            catchupRow(program, channel: channel)
                        }
                    }
                }
                .padding(.bottom, 84)
            }
            .refreshable { await loadEPG(force: true) }
            // 节目列表上左右滑：回看 ⇄ 夜航 / 直播。
            .simultaneousGesture(segmentSwipe)
        }
    }

    private func catchupRow(_ program: TVEPGProgram, channel: MobileChannel) -> some View {
        let live = program.isLive
        let past = program.end <= Date()
        let canCatchUp = TVCNTVCatchUp.canCatchUp(channel: channel.tv, program: program)
        _ = cntvTick
        let future = program.start > Date()
        let reminded = reminders.isReminded(programID: program.id)
        let followed = reminders.isSubscribed(title: program.title)
        return HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text(startClock(program))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(live ? theme.danger : theme.text)
                Text(String(timeRange(program).suffix(5)))
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(theme.text4)
            }
            .frame(width: 50, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                Text(program.title)
                    .font(.system(size: 13))
                    .foregroundStyle(past && !canCatchUp ? theme.text3 : theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 5) {
                    if live { liveBadge }
                    if canCatchUp {
                        Text("可回看")
                            .font(.system(size: 9))
                            .foregroundStyle(theme.accent)
                    } else if future, reminded {
                        Text("已预约")
                            .font(.system(size: 9))
                            .foregroundStyle(theme.accent)
                    } else if past {
                        Text("已结束")
                            .font(.system(size: 9))
                            .foregroundStyle(theme.text4)
                    }
                }
            }
            Spacer(minLength: 6)

            Button { toggleSubscription(program) } label: {
                Image(systemName: followed ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 13))
                    .foregroundStyle(followed ? MobileBrand.gold : theme.text4)
                    .frame(width: 26, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { primaryAction(program, channel: channel) } label: {
                Text(live ? "看直播" : canCatchUp ? "回看" : future ? (reminded ? "已预约" : "预约") : "已结束")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(live ? .white
                                     : (canCatchUp || (future && !reminded) ? theme.accent : theme.text4))
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(live ? theme.danger : theme.accentSoft, in: Capsule())
                    .opacity(past && !canCatchUp ? 0.45 : 1)
            }
            .buttonStyle(.plain)
            .disabled(past && !canCatchUp)
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture { primaryAction(program, channel: channel) }
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5)
                .padding(.leading, PhoneSpacing.page + 59)
        }
    }

    private func primaryAction(_ program: TVEPGProgram, channel: MobileChannel) {
        let canCatchUp = TVCNTVCatchUp.canCatchUp(channel: channel.tv, program: program)
        if program.isLive || canCatchUp {
            playProgram(program, channel: channel)
        } else if program.start > Date() {
            Task { toast.show(await reminders.toggleReminder(ref(program, channel: channel))) }
        }
    }

    private func toggleSubscription(_ program: TVEPGProgram) {
        Task {
            toast.show(await reminders.toggleSubscription(title: program.title,
                                                          upcoming: reminderRefs))
        }
    }

    // MARK: - 空态

    private var emptyState: some View {
        VStack(spacing: 10) {
            PhoneEmptyState(icon: "tv", title: "还没有直播源",
                            message: "直播源在本端解析。从 mac 的「网络电视」导出配置，或直接导入 M3U。",
                            actionTitle: "导入直播源") {
                showImporter = true
            }
            Button { showGuide = true } label: {
                Text("看看怎么把 mac 上的源带过来")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.accent)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 20)
        }
        .padding(.top, 26)
    }

    // MARK: - 动作

    private func play(_ channel: MobileChannel) {
        recordVisit(channel)
        // 频道墙一起带进播放器：顶栏显示台号 / 台标 / 节目，并支持上一台 / 下一台。
        // 记住的线路由 `MobilePlaybackTarget.tvLive` 统一排到首位，这里不再重复处理。
        player.play(.tvLive(channel: channel,
                            wall: channels,
                            playlists: loadTargets,
                            epgURLString: guide(for: channel).epgURLString))
    }

    /// 直播没有时长，只留一条「在哪个源看过哪个台」的足迹，收进「我的 › 观看足迹」。
    private func recordVisit(_ channel: MobileChannel) {
        MobileProgressStore.shared.recordVisit(sourceID: channel.tv.playlistID,
                                               itemID: channel.id,
                                               title: channel.name,
                                               coverURL: channel.logo ?? "")
    }

    /// 直播播放时带上频道与节目单地址：播放器里点「节目单」就能看时间轴、点回看。
    private func guide(for channel: MobileChannel) -> MobilePlaybackGuide {
        let playlist = playlists.first { $0.id == channel.tv.playlistID }
            ?? activePlaylist
            ?? playlists.first
        return MobilePlaybackGuide(channelName: channel.name,
                                   tv: channel.tv,
                                   epgURLString: playlist.flatMap { MobileEPG.feedURLs(for: [$0]).first })
    }

    /// 正在播的节目直接看直播，过去的节目走回看（源模板或央视官方 VOD）。
    private func playProgram(_ program: TVEPGProgram, channel: MobileChannel) {
        if program.isLive || program.start > Date() {
            play(channel)
            return
        }
        Task { @MainActor in
            guard let target = await MobilePlaybackTarget.tvCatchUpResolved(channel: channel,
                                                                            program: program,
                                                                            wall: channels,
                                                                            playlists: loadTargets,
                                                                            epgURLString: guide(for: channel).epgURLString,
                                                                            window: timeRange(program)) else {
                toast.show(channel.tv.catchUpSource?.isEmpty == false
                           ? "回看地址展开失败"
                           : TVCNTVCatchUp.supports(channel.tv)
                           ? "这档节目没有央视官方回看"
                           : "\(channel.name) 没有回看地址，只能看直播")
                return
            }
            recordVisit(channel)
            player.play(target)
        }
    }

    private func timeRange(_ program: TVEPGProgram) -> String {
        "\(Self.clockFormatter.string(from: program.start))–\(Self.clockFormatter.string(from: program.end))"
    }

    private func loadChannels(force: Bool = false) async {
        let targets = loadTargets
        guard !targets.isEmpty else { return }
        let key = loadSignature
        if !force, loadedKey == key, !channels.isEmpty { return }
        errorText = nil
        // 换源 / 重拉：上一次补进来的台先清掉，避免带着旧来源的标记。
        foreignSourceNames = [:]
        // 手动重试 = 再给这个源一次机会。
        if force, let id = activePlaylist?.id { failedPlaylists.remove(id) }

        // 1. 先把上次缓存的频道墙铺出来：M3U 文本缓存解析只要几毫秒，不用白屏等网络。
        // 顺手预热节目单：进电视页就把 EPG 刷到本地，12 小时内打开节目单都直接读盘。
        Task { await MobileEPG.prewarm(playlists: targets) }
        if channels.isEmpty {
            let cached = MobileIPTVClient.cachedMerge(playlists: targets,
                                                      preferred: preferredSourceID,
                                                      bestQuality: preferBestSource)
            if !cached.isEmpty {
                channels = cached
                rebuildChannelCaches()
                probeVisiblePage()
            }
        }

        isLoading = channels.isEmpty
        isRefreshing = true
        totalSources = targets.count
        loadedSources = 0
        defer {
            isLoading = false
            isRefreshing = false
        }

        // 2. 逐源并入：哪个源先回来先显示，剩下的继续在后台拉，不再等全部。
        var lastErrors: [String] = []
        for await batch in MobileIPTVClient.stream(playlists: targets,
                                                   preferred: preferredSourceID,
                                                   bestQuality: preferBestSource) {
            loadedSources += 1
            lastErrors = batch.errors
            guard !batch.channels.isEmpty else { continue }
            channels = batch.channels
            rebuildChannelCaches()
            errorText = nil
            probeVisiblePage()
        }
        guard !Task.isCancelled else { return }
        loadedKey = key
        // 有些源（地方台补充 / 凤凰）整台都没有央视一套：后台从别的源补进来，不挡首屏。
        Task { await supplementCentralChannels(for: key) }

        if channels.isEmpty {
            // 这个源拉不到就自动换下一个能用的：单源模式下不因为一个坏源把整页锁在错误态。
            let current = activePlaylist
            if let id = current?.id { failedPlaylists.insert(id) }
            if let fallback = fallbackPlaylist(after: current) {
                withAnimation(.easeOut(duration: 0.2)) {
                    selectedID = fallback.id
                    group = nil
                    keyword = ""
                    visibleCount = 80
                }
                toast.show("「\(current?.name ?? "这个源")」拉不到，已切到「\(fallback.name)」")
                return
            }
            errorText = lastErrors.first ?? "没有解析出频道"
            return
        }
        if !lastErrors.isEmpty {
            toast.show("部分源没拉到 · \(lastErrors.count) 个失败")
        }
        #if DEBUG
        // 截图用：SIMCTL_CHILD_LUMA_DEV_TRAIL_TV=1 造两条电视足迹
        if ProcessInfo.processInfo.environment["LUMA_DEV_TRAIL_TV"] == "1" {
            channels.prefix(2).forEach(recordVisit)
        }
        // 截图用：SIMCTL_CHILD_LUMA_DEV_TV_CATCHUP_CHANNEL=1 直接进回看频道
        if ProcessInfo.processInfo.environment["LUMA_DEV_TV_CATCHUP_CHANNEL"] == "1",
           catchupChannelID == nil,
           let first = channels.first(where: { $0.tv.catchUpSource?.isEmpty == false }) {
            catchupChannelID = first.id
        }
        // 截图用：SIMCTL_CHILD_LUMA_DEV_TV_PLAY_FIRST=1 直接播一条多线路频道，看播放器换源菜单。
        if ProcessInfo.processInfo.environment["LUMA_DEV_TV_PLAY_FIRST"] == "1",
           player.target == nil,
           let first = (channels.first { $0.tv.streamLines.count > 1 && $0.url.contains(".m3u8") }
                   ?? channels.first { $0.url.contains(".m3u8") }) {
            play(first)
        }
        #endif
    }

    /// 央视 1–17 的规范显示名：站点怎么写（CCTV-1 / CCTV1 综合 / 央视一套），
    /// 解析层最后都会翻成这一套，补台按它做匹配。
    private static let centralChannelNames: [String] = (1...17).map {
        TVChannelNames.chinese(name: "CCTV\($0)", key: "cctv\($0)")
    }

    /// 当前源整台都没有央视常看台时的补台。
    /// 只查其它启用源的缓存（最多两个源，没有缓存时只给排名第一的源一次网络机会），
    /// 补进来的台按央视顺序并进频道墙，卡片上标「来自 XX」。
    private func supplementCentralChannels(for signature: String) async {
        guard !supplementing else { return }
        let canonical = Self.centralChannelNames
        let present = Set(channels.map(\.name))
        let missing = canonical.filter { !present.contains($0) }
        guard !missing.isEmpty, let currentID = activePlaylist?.id else { return }

        supplementing = true
        defer { supplementing = false }

        let donors = playlists.filter { $0.isEnabled && $0.id != currentID }
        var ranked = donors.map { playlist -> (TVPlaylist, [MobileChannel]) in
            (playlist, MobileIPTVClient.cachedChannels(for: playlist))
        }
        // 先按缓存里「有多少个央视台」排队：地方台补充、凤凰这类源本身就缺，排在后面。
        ranked.sort { lhs, rhs in
            let left = lhs.1.filter { canonical.contains($0.name) }.count
            let right = rhs.1.filter { canonical.contains($0.name) }.count
            return left > right
        }

        var picked: [(channel: MobileChannel, donor: String)] = []
        var found = Set<String>()
        for (index, entry) in ranked.prefix(2).enumerated() {
            if found.count == missing.count { break }
            var list = entry.1
            if list.isEmpty, index == 0 {
                list = (try? await MobileIPTVClient.channels(for: entry.0)) ?? []
            }
            guard !list.isEmpty else { continue }
            for name in missing where !found.contains(name) {
                if let hit = list.first(where: { $0.name == name }) {
                    picked.append((hit, entry.0.name))
                    found.insert(name)
                }
            }
        }
        guard !Task.isCancelled, loadSignature == signature, !picked.isEmpty else { return }

        let known = Set(channels.map(\.id))
        let additions = picked.filter { !known.contains($0.channel.id) }
        guard !additions.isEmpty else { return }
        for item in additions { foreignSourceNames[item.channel.id] = item.donor }
        channels = MobileIPTVClient.sorted(channels + additions.map(\.channel))
        rebuildChannelCaches()
    }

    /// 探测当前页：并发压在 5 条，翻页时再顺着往下测。
    private func startProbing(_ list: [MobileChannel]) {
        let jobs = list
            .filter { probes[$0.id] == nil }
            .map { (id: $0.id, url: $0.url, headers: $0.headers) }
        guard !jobs.isEmpty else { return }
        Task {
            await withTaskGroup(of: (String, ProbeState).self) { group in
                var pending = jobs[...]
                let limit = 5
                for _ in 0..<min(limit, jobs.count) {
                    if let job = pending.popFirst() {
                        group.addTask { (job.id, await Self.probe(url: job.url, headers: job.headers)) }
                    }
                }
                for await result in group {
                    probes[result.0] = result.1
                    if let job = pending.popFirst() {
                        group.addTask { (job.id, await Self.probe(url: job.url, headers: job.headers)) }
                    }
                }
            }
        }
    }

    private nonisolated static func probe(url: String, headers: [String: String]) async -> ProbeState {
        guard let milliseconds = await MobileIPTVClient.probe(urlString: url, headers: headers) else {
            return .failed
        }
        return .ok(milliseconds)
    }

    /// 频道页里真正可见的那一段：探测、分页都跟着它走。
    private func probeVisiblePage() {
        guard segment == .live else { return }
        startProbing(Array(filteredChannels.prefix(visibleCount)))
    }

    private var epgTaskKey: String {
        let id = activePlaylist?.id.uuidString ?? "all"
        let wanted = segment == .live ? "live" : "guide"
        return "\(id)|\(wanted)"
    }

    private func loadEPGIfNeeded() async {
        guard segment != .live else { return }
        #if DEBUG
        // 截图用：SIMCTL_CHILD_LUMA_DEV_TV_EPG=1 造一份今晚的节目单。
        if ProcessInfo.processInfo.environment["LUMA_DEV_TV_EPG"] == "1" {
            for _ in 0..<40 where channels.isEmpty {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            epg = Self.devEPG(channels: channels)
            rebuildTonight()
            refreshCatchupPrograms()
            return
        }
        #endif
        await loadEPG(force: false)
    }

    #if DEBUG
    /// 截图用：按现有频道造一份 19:00 起的节目单（含赛事 / 新闻 / 剧集）。
    private static func devEPG(channels: [MobileChannel]) -> TVEPGData {
        let calendar = Calendar.current
        let base = calendar.date(bySettingHour: 19, minute: 0, second: 0, of: Date()) ?? Date()
        let titles = ["新闻联播", "晚间新闻", "电视剧 · 夜航", "纪录片 · 蓝色星球",
                      "2026 国际足联世界杯 1/16 决赛", "NBA 常规赛 湖人 vs 勇士",
                      "黄金影院 · 长夜将尽", "综艺 · 你好星期六", "英超 第 15 轮", "午夜剧场"]
        var programs: [TVEPGProgram] = []
        var names: [String: [String]] = [:]
        for (index, channel) in channels.prefix(14).enumerated() {
            let key = (channel.tv.tvgID?.isEmpty == false ? channel.tv.tvgID! : channel.name)
            names[key] = [channel.name]
            var cursor = base.addingTimeInterval(TimeInterval(index % 3) * 600)
            for step in 0..<6 {
                let end = cursor.addingTimeInterval(TimeInterval(3600 + (step % 2) * 1800))
                programs.append(TVEPGProgram(id: "dev-\(index)-\(step)",
                                             channelID: key,
                                             title: titles[(index + step) % titles.count],
                                             start: cursor,
                                             end: end))
                cursor = end
            }
        }
        return TVEPGData(programs: programs, channelNames: names)
    }
    #endif

    private func loadEPG(force: Bool) async {
        let targets = loadTargets
        let urls = MobileEPG.feedURLs(for: targets)
        let key = "\(targets.map(\.id.uuidString).joined(separator: ","))|\(urls.joined(separator: "|"))"
        if !force, epgKey == key, epg != nil { return }

        // 1. 先用上次解析好的节目单：夜航 / 回看打开就有排期，不用等 XMLTV 下载解析。
        if !force, epg == nil {
            var cached: [TVEPGData] = []
            for url in urls {
                if let data = await MobileEPG.cached(urlString: url) { cached.append(data) }
            }
            if !cached.isEmpty {
                // 多份节目单合并要按 id 去重十几万条：放后台合并，切页不等它。
                let merged = await Task.detached(priority: .userInitiated) {
                    MobileEPG.merge(cached)
                }.value
                epg = merged
                epgKey = key
                epgError = nil
                rebuildTonight()
                refreshCatchupPrograms()
                if Self.channelProgramCount(in: merged, channels: channels) == 0 {
                    epgError = "节目单里没有这些频道的排期"
                }
            }
        }

        // 2. 各路节目单并行拉取再合并：源里那份可能只覆盖少数频道，公共节目单兜底。
        //    非手动刷新时走 12 小时缓存：本地没过期就不再下载。
        isLoadingEPG = epg == nil
        defer { isLoadingEPG = false }
        var fresh: [TVEPGData] = []
        await withTaskGroup(of: TVEPGData?.self) { group in
            for url in urls {
                group.addTask {
                    force ? await MobileEPG.load(urlString: url) : await MobileEPG.refreshIfNeeded(urlString: url)
                }
            }
            for await data in group {
                if let data, !data.programs.isEmpty { fresh.append(data) }
            }
        }
        guard !fresh.isEmpty else {
            if epg == nil { epgError = "节目单没拉到，检查网络或换一个源" }
            return
        }
        let merged = await Task.detached(priority: .userInitiated) {
            MobileEPG.merge(fresh)
        }.value
        epg = merged
        epgKey = key
        rebuildTonight()
        refreshCatchupPrograms()
        let matched = Self.channelProgramCount(in: merged, channels: channels)
        epgError = matched == 0 ? "节目单里没有这些频道的排期" : nil
    }

    /// 这批频道能从节目单里对上几个：用来区分「没拉到节目单」和「台名没对上」。
    private static func channelProgramCount(in data: TVEPGData, channels: [MobileChannel]) -> Int {
        channels.prefix(60).reduce(0) { count, channel in
            count + (MobileEPG.programs(for: channel.tv, in: data).isEmpty ? 0 : 1)
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var messages: [String] = []
            for url in urls {
                do {
                    messages.append(try store.importFile(at: url))
                } catch {
                    messages.append(error.localizedDescription)
                }
            }
            if selectedID == nil { selectedID = playlists.first?.id }
            toast.show(messages.joined(separator: " · "))
        case .failure(let error):
            toast.show("导入失败：\(error.localizedDescription)")
        }
    }
}

// MARK: - 节目单加载态

/// 节目单加载：把「搜台」画出来，而不是一个转圈。
/// 左侧一圈圈扩散的信号波纹，右侧一排被暖光扫过的骨架，文案轮换着说进展。
private struct TVGuideLoading: View {
    enum Kind {
        case night
        case catchup

        var title: String { self == .night ? "正在搜台" : "正在取回看节目单" }
        var rows: Int { self == .night ? 4 : 6 }
    }

    let kind: Kind

    @Environment(\.phoneTheme) private var theme
    @State private var sweeping = false
    @State private var step = 0
    @State private var pulse = false

    private let lines = ["对齐频道名…", "读节目单…", "排好时段…", "快好了…"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                signalBadge
                VStack(alignment: .leading, spacing: 3) {
                    Text(kind.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(theme.text)
                    Text(lines[step])
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                        .contentTransition(.opacity)
                }
                Spacer(minLength: 0)
                Text("EPG")
                    .font(.system(size: 9, weight: .bold))
                    .kerning(1)
                    .foregroundStyle(theme.accent.opacity(0.7))
                    .padding(.horizontal, 7)
                    .frame(height: 20)
                    .background(theme.accentSoft, in: Capsule())
            }

            VStack(spacing: 10) {
                ForEach(0..<kind.rows, id: \.self) { index in
                    skeletonRow(index)
                }
            }
        }
        .padding(14)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16).stroke(theme.line, lineWidth: 0.5)
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 6)
        .onAppear {
            withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
                sweeping = true
            }
            withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    step = (step + 1) % lines.count
                }
            }
        }
    }

    /// 信号源：两圈向外扩散的波纹，中心是一根天线。
    private var signalBadge: some View {
        ZStack {
            ForEach(0..<2, id: \.self) { index in
                Circle()
                    .stroke(MobileBrand.gold.opacity(0.5), lineWidth: 1)
                    .frame(width: 30, height: 30)
                    .scaleEffect(pulse ? 1.55 : 0.75)
                    .opacity(pulse ? 0 : 0.9)
                    .animation(.easeOut(duration: 1.8)
                        .repeatForever(autoreverses: false)
                        .delay(Double(index) * 0.9), value: pulse)
            }
            Circle()
                .fill(theme.accentSoft)
                .frame(width: 30, height: 30)
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.accent)
        }
        .frame(width: 40, height: 40)
    }

    private func skeletonRow(_ index: Int) -> some View {
        let width: CGFloat = [0.7, 0.52, 0.62, 0.44, 0.58, 0.48][index % 6]
        return HStack(spacing: 10) {
            Capsule().fill(theme.surface3).frame(width: 36, height: 9)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.surface3)
                    Capsule()
                        .fill(LinearGradient(colors: [.clear, MobileBrand.gold.opacity(0.35), .clear],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * 0.4)
                        .offset(x: sweeping ? geo.size.width : -geo.size.width * 0.4)
                }
            }
            .frame(height: 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .scaleEffect(x: width, y: 1, anchor: .leading)
        }
    }
}

/// 分段切换时顶部的小转圈：页面还在算就转着，让人知道「正在加载」而不是卡住了。
private struct SegmentSpinner: View {
    @Environment(\.phoneTheme) private var theme
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.12, to: 0.74)
            .stroke(theme.accent.opacity(0.9),
                    style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            .frame(width: 12, height: 12)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spinning)
            .onAppear { spinning = true }
            .accessibilityLabel("正在加载")
    }
}

// MARK: - 台标

/// 频道缩略图：有台标就显示台标，没有就用台名首字拼一块渐变台标。
/// 台标底板按画面亮度自动深浅——白字台标配浅色底板会整片消失，这也是之前「看不到台标」的原因。
struct ChannelMark: View {
    let channel: MobileChannel
    var size: CGFloat = 40

    @Environment(\.phoneTheme) private var theme
    @State private var image: UIImage?
    /// 浅色台标（白字 / 透明底）换深色底板。
    @State private var darkPlate = false

    private var monogram: String {
        let cleaned = channel.name
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
        return String(cleaned.prefix(2)).uppercased()
    }

    private var tint: [Color] {
        let hash = abs(channel.name.hashValue)
        let palettes: [[Color]] = [
            [Color(red: 0.29, green: 0.45, blue: 0.86), Color(red: 0.42, green: 0.30, blue: 0.80)],
            [Color(red: 0.86, green: 0.42, blue: 0.32), Color(red: 0.78, green: 0.25, blue: 0.46)],
            [Color(red: 0.22, green: 0.60, blue: 0.52), Color(red: 0.18, green: 0.42, blue: 0.62)],
            [Color(red: 0.55, green: 0.40, blue: 0.82), Color(red: 0.30, green: 0.30, blue: 0.72)],
            [Color(red: 0.80, green: 0.56, blue: 0.22), Color(red: 0.62, green: 0.35, blue: 0.28)]
        ]
        return palettes[hash % palettes.count]
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24)
                .fill(darkPlate
                      ? Color(red: 0.114, green: 0.106, blue: 0.098)
                      : theme.surface2)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.14)
            } else {
                LinearGradient(colors: tint, startPoint: .topLeading, endPoint: .bottomTrailing)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.24))
                Text(monogram)
                    .font(.system(size: size * 0.34, weight: .bold))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
        }
        .frame(width: size, height: size)
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.24)
                .strokeBorder(theme.line, lineWidth: 0.5)
        }
        .task(id: channel.logo ?? "") {
            // 台标走本地仓库：按台名缓存原图，换源 / 清缓存 / 断网后仍能显示。
            guard let loaded = await MobileLogoStore.shared.image(name: channel.name,
                                                                 urlString: channel.logo) else {
                image = nil
                return
            }
            image = loaded
            darkPlate = !Self.isDarkArtwork(loaded)
        }
    }

    /// 采样 32×32，按亮度决定底板：白字台标几乎全是高亮像素，要深色底才看得见。
    private static func isDarkArtwork(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return false }
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &pixels,
                                      width: side,
                                      height: side,
                                      bitsPerComponent: 8,
                                      bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        var weighted = 0.0
        var weight = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = Double(pixels[index + 3]) / 255
            guard alpha > 0.35 else { continue }
            let luminance = (0.2126 * Double(pixels[index])
                + 0.7152 * Double(pixels[index + 1])
                + 0.0722 * Double(pixels[index + 2])) / 255
            weighted += luminance * alpha
            weight += alpha
        }
        guard weight > 0 else { return false }
        return weighted / weight < 0.6
    }
}

// MARK: - 直播源管理

struct TVSourcesPage: View {
    @Binding var path: [MobileSourceRoute]

    @Environment(\.phoneTheme) private var theme
    @Environment(PhoneToast.self) private var toast
    @State private var store = MobileSourceStore.shared
    @State private var showImporter = false
    @State private var showGuide = false
    /// 左滑展开的删除块：同一时刻只留一行。
    @State private var swipe = PhoneSwipeCoordinator()

    private var playlists: [TVPlaylist] { store.television }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("\(playlists.count) 个源")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.text3)
                    Spacer()
                    Button { showImporter = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                            Text("导入源").font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, PhoneSpacing.page)

                if playlists.isEmpty {
                    PhoneEmptyState(icon: "tv", title: "还没有直播源",
                                    message: "导入 mac 导出的「Luma-网络电视.json」，或直接导入 M3U。",
                                    actionTitle: "导入直播源") {
                        showImporter = true
                    }
                } else {
                    VStack(spacing: 0) {
                        ForEach(playlists) { playlist in
                            row(playlist)
                        }
                    }
                    .padding(.horizontal, 12)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.line, lineWidth: 0.5))
                    .padding(.horizontal, PhoneSpacing.page)
                }

                Button { showGuide = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "questionmark.circle").font(.system(size: 12))
                        Text("怎么把 mac 的源带过来").font(.system(size: 12))
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(theme.text3)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, PhoneSpacing.page)
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 8)
            .padding(.bottom, 26)
        }
        .background(theme.bg)
        .navigationTitle("直播源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(theme.bg, for: .navigationBar)
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                var messages: [String] = []
                for url in urls {
                    do {
                        messages.append(try store.importFile(at: url))
                    } catch {
                        messages.append(error.localizedDescription)
                    }
                }
                toast.show(messages.joined(separator: " · "))
            case .failure(let error):
                toast.show("导入失败：\(error.localizedDescription)")
            }
        }
        .sheet(isPresented: $showGuide) {
            MobileSourceGuideSheet {
                showGuide = false
                showImporter = true
            }
        }
    }

    private func row(_ playlist: TVPlaylist) -> some View {
        PhoneSwipeDelete(id: playlist.id.uuidString, coordinator: swipe) {
            Task { toast.show(await store.remove(sourceID: playlist.id, scope: .television)) }
        } content: {
            Button {
                path.append(.television(playlist))
            } label: {
                HStack(spacing: 11) {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(theme.surface2)
                        .frame(width: 36, height: 36)
                        .overlay(Image(systemName: "tv")
                            .font(.system(size: 14))
                            .foregroundStyle(theme.text2))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playlist.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.text)
                            .lineLimit(1)
                        Text("\(playlist.region.title) · \(playlist.inlinePlaylist?.isEmpty == false ? "内嵌列表" : playlist.urlString)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.text4)
                }
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("删除", role: .destructive) {
                    Task { toast.show(await store.remove(sourceID: playlist.id, scope: .television)) }
                }
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 47)
        }
    }
}

enum TVSegment: String, CaseIterable { case live, night, catchup
    var label: String {
        switch self { case .live: return "直播"; case .night: return "夜航"; case .catchup: return "回看" }
    }
}
#endif