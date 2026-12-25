#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

/// 一条足迹：本机记录 + 它属于哪一类来源。
///
/// 影视条目来自「影院 / 资源」的续看记录，电视条目是一条频道足迹
/// （直播没有时长，只记最后看过哪个台、什么时候）。
struct WatchTrailEntry: Identifiable {
    enum Kind: CaseIterable, Equatable {
        case cinema
        case resource
        case television
        /// 记录还在，但它所属的源已经被删除 / 重建（UUID 对不上了）。
        case removed

        var title: String {
            switch self {
            case .cinema: return "影院"
            case .resource: return "资源"
            case .television: return "电视"
            case .removed: return "已移除"
            }
        }

        var symbol: String {
            switch self {
            case .cinema: return "film"
            case .resource: return "play.rectangle.on.rectangle"
            case .television: return "tv"
            case .removed: return "questionmark.folder"
            }
        }

        var tint: Color {
            switch self {
            case .cinema: return MobileBrand.amber
            case .resource: return MobileBrand.gold
            case .television: return MobileBrand.ember
            case .removed: return Color(white: 0.55)
            }
        }
    }

    let progress: CatalogProgress
    let kind: Kind
    /// 源名：影视是站点名，电视是播放列表名。
    let sourceName: String
    /// 影视条目才有站点；电视足迹只有播放列表。
    let source: CatalogSource?
    let playlist: TVPlaylist?

    var id: String { progress.key }
    var title: String { progress.title }
    var isLive: Bool { kind == .television }
}

/// 足迹的读取口：影院、资源、电视三个域的记录都在这里合成一份。
enum WatchTrailEntries {
    /// 读源清单与进度都要在主线程：两边都是主线程隔离的模型。
    @MainActor
    static func load(limit: Int = 200) -> [WatchTrailEntry] {
        let store = MobileSourceStore.shared
        var cinemas: [UUID: CatalogSource] = [:]
        for source in store.sources(for: .networkCinema) { cinemas[source.id] = source }
        var resources: [UUID: CatalogSource] = [:]
        for source in store.sources(for: .catalogResource) { resources[source.id] = source }
        var playlists: [UUID: TVPlaylist] = [:]
        for playlist in store.television { playlists[playlist.id] = playlist }

        return MobileProgressStore.shared.recent(limit: limit).map { progress in
            if let source = cinemas[progress.sourceID] {
                return WatchTrailEntry(progress: progress,
                                       kind: .cinema,
                                       sourceName: source.name,
                                       source: source,
                                       playlist: nil)
            }
            if let source = resources[progress.sourceID] {
                return WatchTrailEntry(progress: progress,
                                       kind: .resource,
                                       sourceName: source.name,
                                       source: source,
                                       playlist: nil)
            }
            if let playlist = playlists[progress.sourceID] {
                return WatchTrailEntry(progress: progress,
                                       kind: .television,
                                       sourceName: playlist.name,
                                       source: nil,
                                       playlist: playlist)
            }
            // 源被删除或重建：记录不丢，标「已移除」继续显示，只能长按删除。
            return WatchTrailEntry(progress: progress,
                                   kind: .removed,
                                   sourceName: "源已移除",
                                   source: nil,
                                   playlist: nil)
        }
    }
}

/// 足迹缩略图：影视走海报，电视走台标（没有台标就落一个暖色电视图标）。
struct WatchTrailThumb: View {
    let entry: WatchTrailEntry
    var width: CGFloat = 48
    var height: CGFloat = 66

    @State private var logo: UIImage?

    var body: some View {
        Group {
            if let source = entry.source {
                CatalogArtwork(source: source, urlString: entry.progress.coverURL)
            } else {
                ZStack {
                    LinearGradient(colors: [MobileBrand.amber.opacity(0.26),
                                            MobileBrand.ember.opacity(0.12)],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing)
                    if let logo {
                        Image(uiImage: logo)
                            .resizable()
                            .scaledToFit()
                            .padding(width * 0.14)
                    } else {
                        Image(systemName: "tv")
                            .font(.system(size: width * 0.36, weight: .medium))
                            .foregroundStyle(MobileBrand.ember.opacity(0.75))
                    }
                }
            }
        }
        .frame(width: width, height: height)
        .task(id: entry.id) {
            guard entry.source == nil, !entry.progress.coverURL.isEmpty else { return }
            logo = await MobileArtworkCache.shared.image(forURL: entry.progress.coverURL)
        }
    }
}

/// 「我的 › 观看足迹」：续看不铺在首页，收进这里。
///
/// 影院、资源、电视的足迹合成一条时间轴：按「今天 / 昨天 / 更早」分组，
/// 分类胶囊可以只看某一类。看过的进度条就是光落在胶片上的长度。
struct PhoneWatchTrailView: View {
    /// 影视条目：交给「我的」的导航栈打开详情页（详情页自己会续到那一集）。
    var onOpen: (CatalogSource, CatalogItem) -> Void
    /// 电视条目：回到「电视」页，并把这个直播源选上。
    var onOpenTV: (TVPlaylist) -> Void = { _ in }

    @Environment(\.phoneTheme) private var theme
    @Environment(MobilePlaybackCenter.self) private var playback
    @Environment(PhoneToast.self) private var toast
    @State private var entries: [WatchTrailEntry] = []
    /// 源清单是主机连上后才补进来的：等它铺开再读一次足迹。
    @State private var sources = MobileSourceStore.shared
    @State private var filter: Filter = .all
    /// 正在解析地址的那一条：连点不会重复发请求。
    @State private var playingKey: String?
    /// 大卡背景：铺满整宽的封面（横版裁切），电视则用台标居中。
    @State private var heroImage: UIImage?
    @State private var showClearConfirm = false

    private enum Filter: String, CaseIterable, Identifiable {
        case all
        case cinema
        case resource
        case television

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "全部"
            case .cinema: return "影院"
            case .resource: return "资源"
            case .television: return "电视"
            }
        }

        var kind: WatchTrailEntry.Kind? {
            switch self {
            case .all: return nil
            case .cinema: return .cinema
            case .resource: return .resource
            case .television: return .television
            }
        }
    }

    private struct DayGroup: Identifiable {
        let day: Date
        let entries: [WatchTrailEntry]
        var id: Date { day }
    }

    var body: some View {
        ScrollView {
            if entries.isEmpty {
                PhoneEmptyState(icon: "shoeprints.fill",
                                title: "还没有留下足迹",
                                message: "看过的片子、听过的台都会停在这里；下次从这一束光继续。")
                    .padding(.top, 40)
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    filterBar

                    if filteredEntries.isEmpty {
                        PhoneEmptyState(icon: "shoeprints.fill",
                                        title: "\(filter.title)还没有足迹",
                                        message: "换一个分类看看，或去\(filter.title)留一段。")
                            .padding(.top, 24)
                    } else {
                        if let latest = filteredEntries.first {
                            latestCard(latest)
                                .padding(.horizontal, PhoneSpacing.page)
                        }
                        ForEach(dayGroups) { group in
                            VStack(alignment: .leading, spacing: 8) {
                                dayHeader(group)
                                dayCard(group)
                            }
                        }
                        Text("足迹只存在这台设备上，不上传主机。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 4)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
        }
        .background(theme.bg)
        .navigationTitle("观看足迹")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showClearConfirm = true
                    } label: {
                        Text("清理")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(MobileTokens.Color.goldDeep)
                    }
                }
            }
        }
        .confirmationDialog("清空全部观看足迹？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空全部足迹", role: .destructive) { clearAll() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("首页的「继续观看」也会一起清掉，播放进度不再保留。只想删一条，可以长按那一行。")
        }
        .onAppear { reload() }
        .onChange(of: sources.catalogSources.count) { _, _ in reload() }
        .onChange(of: sources.cinemaSources.count) { _, _ in reload() }
        .onChange(of: sources.television.count) { _, _ in reload() }
    }

    // MARK: - 分类

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(Filter.allCases) { item in
                    let selected = filter == item
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { filter = item }
                    } label: {
                        HStack(spacing: 5) {
                            if let kind = item.kind {
                                Image(systemName: kind.symbol)
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            Text(item.title)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                            Text("\(count(item))")
                                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                                .opacity(0.72)
                        }
                        .foregroundStyle(selected ? (theme.isDark ? MobileBrand.glow : MobileBrand.ember) : theme.text3)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(selected ? MobileBrand.amber.opacity(0.20) : theme.surface,
                                    in: Capsule())
                        .overlay {
                            Capsule()
                                .stroke(selected ? MobileBrand.gold.opacity(0.45) : theme.line,
                                        lineWidth: 0.5)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    private func count(_ filter: Filter) -> Int {
        guard let kind = filter.kind else { return entries.count }
        return entries.filter { $0.kind == kind }.count
    }

    // MARK: - 最近在看

    private func latestCard(_ entry: WatchTrailEntry) -> some View {
        Button {
            open(entry)
        } label: {
            ZStack(alignment: .bottomLeading) {
                if entry.isLive {
                    liveBackdrop
                } else {
                    Rectangle()
                        .fill(theme.surface2)
                        .overlay {
                            if let heroImage {
                                Image(uiImage: heroImage)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                Image(systemName: "film.stack")
                                    .font(.system(size: 26))
                                    .foregroundStyle(theme.text4)
                            }
                        }
                        .clipped()
                }

                LinearGradient(colors: [.black.opacity(entry.isLive ? 0.18 : 0.10),
                                        .black.opacity(entry.isLive ? 0.62 : 0.82)],
                               startPoint: .top, endPoint: .bottom)

                VStack(alignment: .leading, spacing: 7) {
                    Text("最近在看")
                        .font(.system(size: 9.5, weight: .medium))
                        .tracking(1.6)
                        .foregroundStyle(MobileBrand.glow)
                    Text(entry.title)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Text(heroLine(entry))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                    if !entry.isLive && entry.progress.seconds > 0 {
                        progressBar(entry.progress, tint: MobileBrand.gold)
                            .padding(.top, 2)
                    }

                    HStack(spacing: 5) {
                        Image(systemName: entry.kind == .removed ? "exclamationmark.triangle"
                              : (entry.isLive ? "tv" : "play.fill"))
                            .font(.system(size: 9, weight: .bold))
                        Text(entry.kind == .removed ? "源已移除"
                             : (entry.isLive ? "回到电视" : (entry.progress.seconds > 0 ? "接着看" : "打开")))
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(entry.kind == .removed ? theme.text3 : MobileBrand.glow)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(MobileBrand.amber.opacity(0.22), in: Capsule())
                    .overlay(Capsule().stroke(MobileBrand.gold.opacity(0.45), lineWidth: 0.5))
                    .padding(.top, 4)
                }
                .padding(14)
            }
            .frame(height: 208)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(theme.line, lineWidth: 0.5)
            }
        }
        .buttonStyle(PhonePressStyle())
        .task(id: entry.id) {
            heroImage = nil
            if let source = entry.source {
                heroImage = await MobileArtworkCache.shared.image(for: source,
                                                                 urlString: entry.progress.coverURL)
            } else if !entry.progress.coverURL.isEmpty {
                heroImage = await MobileArtworkCache.shared.image(forURL: entry.progress.coverURL)
            }
        }
    }

    private func heroLine(_ entry: WatchTrailEntry) -> String {
        if entry.isLive {
            return "\(entry.sourceName) · 上次 \(clock(entry.progress.updatedAt))"
        }
        return progressLine(entry.progress)
    }

    /// 电视大卡：暗底 + 台标章 + 两圈光圈弧线，台标是白底图也不会晃眼。
    private var liveBackdrop: some View {
        Rectangle()
            .fill(LinearGradient(colors: [Color(red: 0.20, green: 0.14, blue: 0.10),
                                          Color(red: 0.08, green: 0.06, blue: 0.05)],
                                 startPoint: .topLeading,
                                 endPoint: .bottomTrailing))
            .overlay {
                ZStack {
                    Circle()
                        .trim(from: 0.06, to: 0.44)
                        .stroke(MobileBrand.gold.opacity(0.20),
                                style: StrokeStyle(lineWidth: 1, lineCap: .round))
                        .frame(width: 246, height: 246)
                        .offset(x: 88, y: -26)

                    Circle()
                        .trim(from: 0.52, to: 0.88)
                        .stroke(MobileBrand.amber.opacity(0.13),
                                style: StrokeStyle(lineWidth: 0.8, lineCap: .round))
                        .frame(width: 330, height: 330)
                        .offset(x: 104, y: 12)
                }
            }
            .overlay(alignment: .topTrailing) {
                Group {
                    if let heroImage {
                        Image(uiImage: heroImage)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 76, height: 76)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(.white.opacity(0.12), lineWidth: 0.5)
                            }
                    } else {
                        Image(systemName: "tv")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(MobileBrand.gold.opacity(0.55))
                            .frame(width: 76, height: 76)
                            .background(.white.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
                .padding(16)
            }
            .clipped()
    }

    // MARK: - 一天一束

    private func dayHeader(_ group: DayGroup) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "shoeprints.fill")
                .font(.system(size: 10))
                .foregroundStyle(MobileBrand.amber)
            Text(dayTitle(group.day))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.text2)
            Rectangle()
                .fill(LinearGradient(colors: [MobileBrand.gold.opacity(0.35), theme.line.opacity(0)],
                                     startPoint: .leading,
                                     endPoint: .trailing))
                .frame(height: 0.5)
            Text("\(group.entries.count) 条")
                .font(.system(size: 9.5))
                .foregroundStyle(theme.text4)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private func dayCard(_ group: DayGroup) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(group.entries.enumerated()), id: \.element.id) { index, entry in
                Button {
                    open(entry)
                } label: {
                    row(entry)
                }
                .buttonStyle(PhonePressStyle())
                .contextMenu {
                    if !entry.isLive, let source = entry.source {
                        Button {
                            onOpen(source,
                                   CatalogItem(id: entry.progress.itemID,
                                               title: entry.title,
                                               coverURL: entry.progress.coverURL,
                                               remark: ""))
                        } label: {
                            Label("查看详情", systemImage: "info.circle")
                        }
                    }
                    Button(role: .destructive) {
                        remove(entry)
                    } label: {
                        Label("从足迹里移除", systemImage: "eraser")
                    }
                }
                if index < group.entries.count - 1 {
                    Divider()
                        .overlay(theme.line)
                        .padding(.leading, 72)
                }
            }
        }
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(theme.line, lineWidth: 0.5)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private func row(_ entry: WatchTrailEntry) -> some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottom) {
                WatchTrailThumb(entry: entry, width: 48, height: 66)
                if !entry.isLive && entry.progress.seconds > 0 {
                    Color.black.opacity(0.18)
                        .frame(width: 48, height: 66)
                    progressBar(entry.progress, tint: MobileBrand.gold)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 4)
                }
            }
            .frame(width: 48, height: 66)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(theme.line, lineWidth: 0.5)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    domainChip(entry.kind)
                    Text(entry.sourceName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.text4)
                        .lineLimit(1)
                }
                Text(detailLine(entry))
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 4) {
                Text(clock(entry.progress.updatedAt))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.text3)
                if entry.isLive {
                    Text("直播")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(theme.isDark ? MobileBrand.glow : MobileBrand.ember)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(MobileBrand.amber.opacity(0.20), in: Capsule())
                } else if let remain = remainText(entry.progress) {
                    Text(remain)
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.text3)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.text4)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func domainChip(_ kind: WatchTrailEntry.Kind) -> some View {
        Text(kind.title)
            .font(.system(size: 8.5, weight: .medium))
            .foregroundStyle(theme.isDark ? kind.tint : MobileBrand.ember)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1)
            .background(kind.tint.opacity(0.14), in: Capsule())
    }

    // MARK: - 小组件

    private func progressBar(_ progress: CatalogProgress, tint: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
                Capsule()
                    .fill(tint)
                    .frame(width: max(2, proxy.size.width * fraction(progress)))
            }
        }
        .frame(height: 2.5)
    }

    private func fraction(_ progress: CatalogProgress) -> CGFloat {
        guard progress.duration > 0 else { return 0.04 }
        return CGFloat(min(max(progress.seconds / progress.duration, 0.02), 1))
    }

    private func progressLine(_ progress: CatalogProgress) -> String {
        // 只点开过、还没到续播阈值：没有可续的位置，报「上次观看」就够了。
        guard progress.seconds > 0 || progress.duration > 0 else {
            return "上次观看 · \(dayTitle(Calendar.current.startOfDay(for: progress.updatedAt)))"
        }
        var parts = ["第 \(progress.episode + 1) 集",
                     "看到 \(MobilePlayerModel.clock(progress.seconds))"]
        if progress.duration > 0 {
            parts.append("共 \(MobilePlayerModel.clock(progress.duration))")
        }
        return parts.joined(separator: " · ")
    }

    /// 行内第三行：影视报进度，电视报「上次看」。
    private func detailLine(_ entry: WatchTrailEntry) -> String {
        if entry.kind == .removed {
            return "来源已移除，无法继续播放"
        }
        if entry.isLive {
            return "上次观看 · \(dayTitle(Calendar.current.startOfDay(for: entry.progress.updatedAt)))"
        }
        return progressLine(entry.progress)
    }

    private func remainText(_ progress: CatalogProgress) -> String? {
        guard progress.duration > progress.seconds else { return nil }
        return "剩 \(MobilePlayerModel.clock(progress.duration - progress.seconds))"
    }

    // MARK: - 数据

    private var filteredEntries: [WatchTrailEntry] {
        guard let kind = filter.kind else { return entries }
        return entries.filter { $0.kind == kind }
    }

    /// 按天分组：今天 / 昨天 / 更早，组内按时间倒序。
    private var dayGroups: [DayGroup] {
        let calendar = Calendar.current
        var order: [Date] = []
        var buckets: [Date: [WatchTrailEntry]] = [:]
        for entry in filteredEntries {
            let day = calendar.startOfDay(for: entry.progress.updatedAt)
            if buckets[day] == nil {
                order.append(day)
                buckets[day] = []
            }
            buckets[day]?.append(entry)
        }
        return order.compactMap { day in
            guard let items = buckets[day] else { return nil }
            return DayGroup(day: day, entries: items)
        }
    }

    private func reload() {
        entries = WatchTrailEntries.load()
        #if DEBUG
        NSLog("[Luma] 足迹 \(entries.count) 条 / 进度 \(MobileProgressStore.shared.recent(limit: 500).count) 条")
        #endif
    }

    private func open(_ entry: WatchTrailEntry) {
        if let playlist = entry.playlist {
            onOpenTV(playlist)
            return
        }
        // 足迹上点「接着看」就直接续播：不再先跳到详情页。
        play(entry)
    }

    /// 从足迹续播：取详情 → 找到上次那一集 → 解析地址 → 交给全局播放器。
    private func play(_ entry: WatchTrailEntry) {
        guard let source = entry.source else {
            toast.show("这个源已经移除，没法接着播；长按可以删掉这条足迹")
            return
        }
        guard playingKey == nil else { return }
        let progress = entry.progress
        playingKey = entry.id
        Task {
            defer { playingKey = nil }
            let probe = CatalogItem(id: progress.itemID,
                                    title: progress.title,
                                    coverURL: progress.coverURL,
                                    remark: "")
            guard let detail = try? await MobileCatalogClient.detail(source, item: probe) else {
                toast.show("暂时取不到这一条的详情")
                return
            }
            let episode = detail.episodes.first { $0.index == progress.episode }
                ?? detail.episodes.first
            guard let episode,
                  let stream = try? await MobileCatalogClient.stream(source, episode: episode) else {
                toast.show("取不到播放地址")
                return
            }
            var target = MobilePlaybackTarget(title: progress.title,
                                              subtitle: episode.name ?? episode.title,
                                              url: stream.url.absoluteString,
                                              headers: stream.headers,
                                              trustSelfSigned: source.allowsInsecureTLS == true)
            target.progressSourceID = source.id
            target.progressItemID = progress.itemID
            target.progressEpisode = episode.index
            target.progressCoverURL = progress.coverURL
            // 竖屏短剧从足迹续看也要直接竖屏，不能先横一下再转回来。
            target.prefersPortrait = source.kind == .huangguo
            playback.play(target)
        }
    }

    private func remove(_ entry: WatchTrailEntry) {
        MobileProgressStore.shared.remove(sourceID: entry.progress.sourceID,
                                          itemID: entry.progress.itemID)
        withAnimation(.easeOut(duration: 0.2)) { reload() }
    }

    /// 清空后立刻收起筛选条与日期分组：停在空状态，不再显示旧的分组标题。
    private func clearAll() {
        MobileProgressStore.shared.clearAll()
        withAnimation(.easeOut(duration: 0.22)) {
            entries = []
            filter = .all
        }
        toast.show("已清空观看足迹")
    }

    // MARK: - 时间

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private func clock(_ date: Date) -> String {
        Self.clockFormatter.string(from: date)
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "今天" }
        if calendar.isDateInYesterday(day) { return "昨天" }
        return Self.dayFormatter.string(from: day)
    }
}
#endif