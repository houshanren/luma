#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import LumaContentCore
import LumaDomain
import LumaMobileKit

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
    @State private var showImporter = false
    @State private var showGuide = false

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
    @State private var channelGroups: [MobileChannelGroup] = []
    @State private var catchupChannels: [MobileChannel] = []
    @State private var tonightCache: [TonightEntry] = []

    private var segment: TVSegment {
        get { TVSegment(rawValue: segmentRaw) ?? .live }
        nonmutating set { segmentRaw = newValue.rawValue }
    }

    private var segmentBinding: Binding<TVSegment> {
        Binding(get: { segment }, set: { next in
            guard next != segment else { return }
            // 切到需要节目单的页时立刻进入加载态：别先闪一下「今晚还没有节目」再转圈。
            // 切回直播时把还没开始的加载态收掉，避免小转圈一直挂着。
            if next != .live, epg == nil {
                isLoadingEPG = true
            } else if next == .live, epg == nil {
                isLoadingEPG = false
            }
            segment = next
        })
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

    /// 选中的源；nil 表示「全部」，多源同名频道并成一行（与 mac 的频道墙一致）。
    private var activePlaylist: TVPlaylist? {
        guard let selectedID else { return nil }
        return playlists.first { $0.id == selectedID }
    }

    private var loadTargets: [TVPlaylist] {
        if let activePlaylist { return [activePlaylist] }
        let enabled = playlists.filter(\.isEnabled)
        return enabled.isEmpty ? playlists : enabled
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
                    playlistTabs
                        .padding(.top, 6)
                    PhoneSegmented(items: TVSegment.allCases, label: { $0.label }, selection: segmentBinding)
                        .padding(.horizontal, PhoneSpacing.page)
                        .padding(.bottom, 10)
                    // 三个分段之间淡入淡出：切页不再硬切，加载慢时也不会显得卡住。
                    ZStack {
                        Group {
                            switch segment {
                            case .live: liveContent
                            case .night: nightContent
                            case .catchup: catchupContent
                            }
                        }
                        .id(segment)
                        .transition(.opacity)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(.easeOut(duration: 0.2), value: segment)
                }
            }
            .background(theme.bg)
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
                                            onOpenPerson: { path.append(.person($0)) })
                case .person(let name):
                    MobilePersonPage(name: name, path: $path)
                case .aggregate(let title):
                    MobileTitleAggregatePage(title: title, path: $path)
                case .resourceLatest:
                    MobileResourceLatestPage(path: $path)
                case .cloudAccount, .cinemaSources, .resourceSites:
                    EmptyView()
                }
            }
        }
        .task(id: loadSignature) { await loadChannels() }
        .task(id: epgTaskKey) { await loadEPGIfNeeded() }
        .onChange(of: filterKey) { _, _ in visibleCount = 80 }
        .onAppear {
            #if DEBUG
            // 截图用：SIMCTL_CHILD_LUMA_DEV_TV_SEGMENT=night / catchup
            if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_TV_SEGMENT"],
               let wanted = TVSegment(rawValue: raw) {
                segment = wanted
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_TV_REMINDERS=1 直接展开提醒中心
            if ProcessInfo.processInfo.environment["LUMA_DEV_TV_REMINDERS"] == "1" {
                showReminders = true
            }
            // 截图用：SIMCTL_CHILD_LUMA_DEV_TV_SEARCH=CCTV 预填关键词，看搜索范围胶囊
            if let word = ProcessInfo.processInfo.environment["LUMA_DEV_TV_SEARCH"], !word.isEmpty {
                keyword = word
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

    // MARK: - 源切换

    private var playlistTabs: some View {
        HStack(spacing: 8) {
            ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        selectedID = nil
                        group = nil
                        keyword = ""
                        catchupChannelID = nil
                    }
                } label: {
                    railLabel(title: "全部", active: selectedID == nil)
                }
                .buttonStyle(.plain)
                .id("all")

                ForEach(playlists) { playlist in
                    let active = activePlaylist?.id == playlist.id
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            selectedID = playlist.id
                            group = nil
                            keyword = ""
                            catchupChannelID = nil
                        }
                    } label: {
                        railLabel(title: playlist.name, active: active)
                    }
                    .buttonStyle(.plain)
                    .id(playlist.id.uuidString)
                }
                Button { showImporter = true } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.accent)
                        .frame(width: 32, height: 32)
                        .background(theme.accentSoft, in: Circle())
                }
                .buttonStyle(.plain)
                }
                .padding(.horizontal, PhoneSpacing.page - 9)
            }
            // 源名可能很长：滑动频道墙换源后，把当前源滚到中间，别只剩「已选中」却看不到。
            .onChange(of: selectedID) { _, fresh in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(fresh?.uuidString ?? "all", anchor: .center)
                }
            }
            .onAppear { proxy.scrollTo(selectedID?.uuidString ?? "all", anchor: .center) }
            }

            // 聚合方式固定在右侧：横向滑源时也一直能点到。
            aggregateMenu

            if isRefreshing {
                HStack(spacing: 4) {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(theme.text4)
                    Text("\(loadedSources)/\(totalSources)")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.text4)
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.bottom, 8)
    }

    /// 顶部一级轨统一成「大字号 + 短下划线」，和影院 / 资源的分组轨一致。
    private func railLabel(title: String, active: Bool) -> some View {
        VStack(spacing: 5) {
            Text(title)
                .font(.system(size: active ? 19 : 16, weight: active ? .bold : .medium))
                .foregroundStyle(active ? theme.text : theme.text3)
                .lineLimit(1)
            Capsule()
                .fill(active ? theme.accent : .clear)
                .frame(width: 18, height: 2.5)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    /// 聚合源切换（对齐 mac）：最优源 / 本台线路 + 单选优选源。
    private var aggregateMenu: some View {
        Menu {
            Section("聚合方式") {
                Toggle("默认最优源", isOn: $preferBestSource)
            }
            Section("优选源（同画质时优先）") {
                Button {
                    store.setPreferredPlaylist(nil)
                } label: {
                    if store.preferredPlaylistID == nil {
                        Label("跟随画质", systemImage: "checkmark")
                    } else {
                        Text("跟随画质")
                    }
                }
                ForEach(playlists) { playlist in
                    Button {
                        store.setPreferredPlaylist(playlist.id)
                    } label: {
                        if store.preferredPlaylistID == playlist.id {
                            Label(playlist.name, systemImage: "checkmark")
                        } else {
                            Text(playlist.name)
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(store.preferredPlaylistID == nil && preferBestSource ? theme.text2 : theme.accent)
                .frame(width: 32, height: 32)
                .background(store.preferredPlaylistID == nil && preferBestSource
                            ? theme.surface2 : theme.accentSoft,
                            in: Circle())
        }
    }

    // MARK: - 直播

    private var liveContent: some View {
        VStack(spacing: 0) {
            searchBar
            searchScopeRail
            groupRail
            channelContent
                // 频道墙上左右滑：直播 → 夜航 → 回看。
                .simultaneousGesture(segmentSwipe)
        }
    }

    /// 搜索范围：与资源 / 影院的搜索范围胶囊同一样式。
    /// 电视的「站点」就是直播源，点选后直接切顶部源页签，搜索结果跟着换范围。
    @ViewBuilder
    private var searchScopeRail: some View {
        if playlists.count > 1, !keyword.trimmingCharacters(in: .whitespaces).isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    SearchScopeCapsule(title: "全部", selected: selectedID == nil) {
                        selectSearchScope(nil)
                    }
                    ForEach(playlists) { playlist in
                        SearchScopeCapsule(title: playlist.name,
                                           selected: activePlaylist?.id == playlist.id) {
                            selectSearchScope(playlist.id)
                        }
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
            .padding(.bottom, 8)
        }
    }

    /// 换搜索范围：与点顶部源页签同一个动作，但保留正在输入的关键词。
    private func selectSearchScope(_ id: UUID?) {
        guard selectedID != id else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.18)) {
            selectedID = id
            catchupChannelID = nil
            visibleCount = 80
        }
    }

    private var segmentSwipe: some Gesture {
        DragGesture(minimumDistance: 28)
            .onEnded { value in
                guard abs(value.translation.width) > 70,
                      abs(value.translation.height) < 60 else { return }
                stepSegment(value.translation.width < 0 ? 1 : -1)
            }
    }

    private func stepSegment(_ delta: Int) {
        let all = TVSegment.allCases
        guard let index = all.firstIndex(of: segment) else { return }
        let next = min(max(index + delta, 0), all.count - 1)
        guard next != index else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.easeOut(duration: 0.2)) { segment = all[next] }
    }

    private var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(theme.text4)
            TextField("搜频道，例如：CCTV5", text: $keyword)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .autocorrectionDisabled()
            if !keyword.isEmpty {
                Button {
                    keyword = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text4)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(theme.surface2, in: RoundedRectangle(cornerRadius: 11))
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.bottom, 8)
    }

    private var groupNames: [String] {
        Array(channelGroups.map(\.name).prefix(14))
    }

    @ViewBuilder
    private var groupRail: some View {
        if !groupNames.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    PhoneChip(text: "全部", selected: group == nil) { group = nil }
                    ForEach(groupNames, id: \.self) { name in
                        PhoneChip(text: name, selected: group == name) { group = name }
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
            .padding(.bottom, 8)
        }
    }

    /// 分组 + 搜索后仍保持 mac 的顺序。
    /// 分组直接取缓存好的组内数组，不再逐条在 channels 里二次查找（几千条时是平方级）。
    private var filteredChannels: [MobileChannel] {
        var list = channels
        if let group, let hit = channelGroups.first(where: { $0.name == group }) {
            list = hit.channels
        }
        let key = keyword.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(key) }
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
                                message: "换个关键词，或切回「全部」分组。")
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

    private func rebuildTonight() {
        guard let epg else {
            tonightCache = []
            return
        }
        let calendar = Calendar.current
        let now = Date()
        let start = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now) ?? now
        let end = calendar.date(byAdding: .hour, value: 8, to: start) ?? now
        var result: [TonightEntry] = []
        for channel in channels.prefix(60) {
            let programs = MobileEPG.programs(for: channel.tv, in: epg)
                .filter { $0.end > start && $0.start < end && $0.start > start.addingTimeInterval(-1800) }
            for program in programs.prefix(6) {
                result.append(TonightEntry(channel: channel, program: program))
            }
        }
        tonightCache = result.sorted { $0.program.start < $1.program.start }
    }

    /// channels 变化后统一重建缓存：分组、可回看频道、今晚节目。
    private func rebuildChannelCaches() {
        channelGroups = MobileIPTVClient.grouped(channels)
        catchupChannels = channels.filter { $0.tv.catchUpSource?.isEmpty == false }
        rebuildTonight()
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

                if isLoadingEPG {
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
            return entry.channel.tv.catchUpSource?.isEmpty == false || entry.program.isLive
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
                } else if entry.channel.tv.catchUpSource?.isEmpty == false {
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

    private var catchupDayPrograms: [TVEPGProgram] {
        guard let channel = catchupChannel, let epg else { return [] }
        return MobileEPG.programs(for: channel.tv, in: epg)
            .filter { Calendar.current.isDate($0.start, inSameDayAs: catchupDay) }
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
                           catchUpAvailable: channel?.tv.catchUpSource?.isEmpty == false)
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
                Text(catchupChannel?.name ?? "没有可回看的频道")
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
                ForEach(catchupChannels) { channel in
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
        if catchupChannels.isEmpty {
            PhoneEmptyState(icon: "clock.arrow.circlepath", title: "这个源没有回看",
                            message: "回看由直播源声明（catchup-source）；接入后按频道显示节目单。")
                .padding(.top, 24)
            Spacer(minLength: 20)
        } else if isLoadingEPG {
            TVGuideLoading(kind: .catchup)
        } else if catchupDayPrograms.isEmpty {
            let channelMatched = catchupChannel.map { channel in
                epg.map { !MobileEPG.programs(for: channel.tv, in: $0).isEmpty } ?? false
            } ?? false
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
        }
    }

    private func catchupRow(_ program: TVEPGProgram, channel: MobileChannel) -> some View {
        let live = program.isLive
        let past = program.end <= Date()
        let canCatchUp = past && channel.tv.catchUpSource?.isEmpty == false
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
        let past = program.end <= Date()
        let canCatchUp = past && channel.tv.catchUpSource?.isEmpty == false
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
        player.play(MobilePlaybackTarget(title: channel.name,
                                         subtitle: channel.group,
                                         url: channel.url,
                                         headers: channel.headers,
                                         guide: guide(for: channel)))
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

    /// 正在播的节目直接看直播，过去的节目走 catchup-source 回看。
    private func playProgram(_ program: TVEPGProgram, channel: MobileChannel) {
        if program.isLive || program.start > Date() {
            play(channel)
            return
        }
        guard let template = channel.tv.catchUpSource, !template.isEmpty else {
            toast.show("\(channel.name) 没有回看地址，只能看直播")
            return
        }
        guard let url = TVCatchupTemplate.build(template: template, program: program, channel: channel.tv) else {
            toast.show("回看地址展开失败")
            return
        }
        recordVisit(channel)
        player.play(MobilePlaybackTarget(title: "\(channel.name) · \(program.title)",
                                         subtitle: "\(timeRange(program)) 回看",
                                         url: url.absoluteString,
                                         headers: channel.headers,
                                         guide: guide(for: channel)))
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
                startProbing()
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
            startProbing()
        }
        guard !Task.isCancelled else { return }
        loadedKey = key

        if channels.isEmpty {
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
        #endif
    }

    /// 源测量：只测最前面的一批，避免一进来就把几百条直播地址同时打满。
    private func startProbing() {
        let jobs = channels.prefix(48)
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
                let merged = MobileEPG.merge(cached)
                epg = merged
                epgKey = key
                epgError = nil
                rebuildTonight()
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
        let merged = MobileEPG.merge(fresh)
        epg = merged
        epgKey = key
        rebuildTonight()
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
            guard let logo = channel.logo, !logo.isEmpty else {
                image = nil
                return
            }
            guard let loaded = await MobileArtworkCache.shared.image(forURL: logo) else {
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
                store.remove(sourceID: playlist.id, scope: .television)
                toast.show("已删除 \(playlist.name)")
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