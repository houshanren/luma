#if os(iOS)
import SwiftUI
import AVFoundation
import Observation
import UIKit
import LumaDomain
import LumaMobileKit
import PlaybackCore

/// 资源页「直播流」：参考影院首页的竖滑自动播放。
///
/// - 一屏一条，静音自动播；滑到下一张自动接上，不用点播放；
/// - 黄果优先：先把黄果的短剧铺满，再轮转其它视频站与综合站；
/// - 右侧是静音 / 收藏 / 不感兴趣 / 分享，底部是来源、标题、进度与「看正片 / 详情」。
struct PhoneResourceLiveFeedView: View {
    let sources: [CatalogSource]
    @Binding var path: [MobileSourceRoute]

    @Environment(\.phoneTheme) private var theme
    @Environment(MobilePlaybackCenter.self) private var playback

    @State private var entries: [ResourceLiveEntry] = []
    @State private var currentID: String?
    @State private var pool = ResourceLivePlayerPool()
    @State private var loading = true
    @State private var loadingMore = false
    @State private var sourcePages: [UUID: Int] = [:]
    @State private var sourceHasMore: [UUID: Bool] = [:]
    @State private var draggingProgress = false
    @State private var favorites: Set<String> = ResourceLivePrefs.favorites
    @State private var blocked: Set<String> = ResourceLivePrefs.blocked
    @State private var shareText: String?
    @State private var muted = true

    private var currentEntry: ResourceLiveEntry? {
        guard let currentID else { return nil }
        return entries.first { $0.id == currentID }
    }

    /// 自动播放的窗口：只让当前这一条真正出声，前后各预热一条。
    private var orderedSources: [CatalogSource] {
        let huangguo = sources.filter { $0.kind == .huangguo }
        let video = sources.filter { $0.kind.siteCategory == .video }
        let comprehensive = sources.filter { $0.kind.siteCategory == .comprehensive }
        var seen = Set<UUID>()
        return (huangguo + video + comprehensive)
            .filter { seen.insert($0.id).inserted }
            .prefix(10)
            .map { $0 }
    }

    var body: some View {
        ZStack {
            Color.black

            if loading && entries.isEmpty {
                loadingStage
            } else if entries.isEmpty {
                emptyStage
            } else {
                feedScroll
                if let entry = currentEntry {
                    bottomOverlay(entry)
                    rightRail(entry)
                    preheatHint(entry)
                }
            }
        }
        .background(Color.black)
        .task {
            pool.onReachEnd = { finishedID in
                advance(after: finishedID)
            }
            await load()
            if currentID == nil { currentID = entries.first?.id }
            if let id = currentID { focus(id) }
        }
        .onChange(of: currentID) { _, fresh in
            guard let fresh else { return }
            focus(fresh)
            Task { await loadMoreIfNeeded(currentID: fresh) }
        }
        .onChange(of: pool.failedIDs) { _, failed in
            guard let currentID, failed.contains(currentID) else { return }
            advance(after: currentID, force: true)
        }
        .onDisappear {
            pool.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: .lumaPhoneTabChanged)) { note in
            let to = note.userInfo?["to"] as? String
            if to == PhoneTab.resource.rawValue {
                pool.resumeActive()
            } else {
                pool.pauseAll()
            }
        }
        .sheet(isPresented: Binding(get: { shareText != nil },
                                    set: { if !$0 { shareText = nil } })) {
            if let shareText {
                ResourceLiveShareSheet(items: [shareText])
            }
        }
    }

    // MARK: - 竖滑

    private var feedScroll: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(entries) { entry in
                    card(entry)
                        .containerRelativeFrame(.vertical)
                        .id(entry.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $currentID)
        .scrollIndicators(.never)
        .refreshable {
            await load(force: true)
        }
        // 点一下暂停 / 继续；和分页手势一起生效，不抢滑动。
        .simultaneousGesture(TapGesture().onEnded {
            pool.togglePlay()
        })
    }

    private func card(_ entry: ResourceLiveEntry) -> some View {
        let active = entry.id == currentID
        return ZStack {
            CatalogWideBackdrop(source: entry.source,
                                urlString: entry.item.coverURL,
                                blur: 0)
            if active, pool.isReady(entry.id), let player = pool.player(for: entry.id) {
                ResourceLiveSurface(player: player)
            }
            LinearGradient(colors: [.black.opacity(0.42), .clear, .clear, .black.opacity(0.74)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.22), value: pool.isReady(entry.id))
    }

    // MARK: - 播放控制

    private func focus(_ id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        pool.focus(entries: entries, index: index) { entry in
            await Self.resolvePlayback(entry)
        }
    }

    private func advance(after id: String, force: Bool = false) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        if entries.indices.contains(index + 1) {
            withAnimation(.easeOut(duration: 0.24)) {
                currentID = entries[index + 1].id
            }
        } else if force, let first = entries.first, first.id != id {
            // 取不到画面的最后一条：绕回第一条，直播流不空转。
            withAnimation(.easeOut(duration: 0.24)) {
                currentID = first.id
            }
        }
    }

    /// 只解析当前这一条：详情 → 第一集 → 直链。
    nonisolated private static func resolvePlayback(_ entry: ResourceLiveEntry) async -> ResourceLiveClip? {
        guard let detail = try? await MobileCatalogClient.detail(entry.source, item: entry.item),
              let episode = detail.episodes.first,
              let stream = try? await MobileCatalogClient.stream(entry.source, episode: episode) else {
            return nil
        }
        return ResourceLiveClip(url: stream.url, headers: stream.headers, isHLS: stream.isHLS)
    }

    // MARK: - 底部信息

    private func bottomOverlay(_ entry: ResourceLiveEntry) -> some View {
        VStack {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    sourceBadge(entry)
                    if entry.source.kind == .huangguo {
                        Text("优选")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(Capsule().fill(.white))
                    }
                    Text(entry.isGallery ? "图集" : "影视")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.82))
                }

                Text(entry.item.title)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.45), radius: 6, y: 1)

                if !entry.item.remark.isEmpty {
                    Text(entry.item.remark)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.78))
                        .lineLimit(1)
                }

                HStack(spacing: 10) {
                    Button {
                        playFull(entry)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "play.fill").font(.system(size: 10, weight: .bold))
                            Text("看正片").font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(.white, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        path.append(.detail(entry.source, entry.item))
                    } label: {
                        Text("详情")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 32)
                            .background(.white.opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                progressBar(entry)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                LinearGradient(colors: [.clear, .black.opacity(0.52)],
                               startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
        }
    }

    private func sourceBadge(_ entry: ResourceLiveEntry) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(MobileSourcePalette.color(for: entry.source))
                .frame(width: 13, height: 13)
                .overlay {
                    Text(String(entry.source.name.prefix(1)))
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                }
            Text(entry.source.name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
        }
        .padding(.leading, 3)
        .padding(.trailing, 8)
        .padding(.vertical, 2.5)
        .background(.white.opacity(0.16), in: Capsule())
    }

    private func progressBar(_ entry: ResourceLiveEntry) -> some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let fraction = min(1, max(0, entry.id == currentID ? pool.progress : 0))
            let barHeight: CGFloat = draggingProgress ? 4 : 3
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.black.opacity(0.28))
                    .overlay(Capsule().fill(.white.opacity(0.16)))
                    .frame(height: barHeight)
                Capsule()
                    .fill(.white)
                    .frame(width: width * fraction, height: barHeight)
                Circle()
                    .fill(.white)
                    .frame(width: draggingProgress ? 10 : 0, height: draggingProgress ? 10 : 0)
                    .offset(x: max(0, min(width - 10, width * fraction - 5)))
            }
            .frame(height: 22)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        draggingProgress = true
                        pool.seek(toFraction: value.location.x / width)
                    }
                    .onEnded { value in
                        draggingProgress = false
                        pool.seek(toFraction: value.location.x / width)
                    }
            )
            .animation(.easeOut(duration: 0.16), value: draggingProgress)
        }
        .frame(height: 22)
    }

    // MARK: - 右侧操作

    private func rightRail(_ entry: ResourceLiveEntry) -> some View {
        VStack(spacing: 18) {
            railButton(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", title: muted ? "静音" : "有声") {
                muted.toggle()
                pool.muted = muted
            }
            railButton(favorites.contains(entry.id) ? "heart.fill" : "heart",
                       title: "收藏",
                       tint: favorites.contains(entry.id) ? MobileTokens.Color.gold : .white) {
                toggleFavorite(entry)
            }
            railButton("hand.thumbsdown", title: "不感兴趣") {
                block(entry)
            }
            railButton("square.and.arrow.up", title: "分享") {
                shareText = "\(entry.item.title) · \(entry.source.name)"
            }
        }
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }

    private func railButton(_ icon: String,
                            title: String,
                            tint: Color = .white,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 42, height: 42)
                    .background(.black.opacity(0.30), in: Circle())
                Text(title)
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.82))
            }
        }
        .buttonStyle(.plain)
    }

    private func toggleFavorite(_ entry: ResourceLiveEntry) {
        if favorites.contains(entry.id) {
            favorites.remove(entry.id)
        } else {
            favorites.insert(entry.id)
        }
        ResourceLivePrefs.favorites = favorites
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func block(_ entry: ResourceLiveEntry) {
        blocked.insert(entry.id)
        ResourceLivePrefs.blocked = blocked
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries.removeAll { $0.id == entry.id }
        let next = entries.indices.contains(index) ? entries[index] : entries.last
        currentID = next?.id
    }

    // MARK: - 状态

    private var loadingStage: some View {
        VStack(spacing: 10) {
            ProgressView().tint(.white)
            Text("正在接通各站的直播流…")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private var emptyStage: some View {
        VStack(spacing: 10) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 22))
                .foregroundStyle(.white.opacity(0.6))
            Text("直播流暂时没有画面")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Text("各站没有返回可播的视频条目，检查源是否可用。")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.55))
            Button {
                Task { await load(force: true) }
            } label: {
                Text("重新接通")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .frame(height: 32)
                    .background(Capsule().fill(.white))
            }
            .buttonStyle(.plain)
        }
    }

    private func preheatHint(_ entry: ResourceLiveEntry) -> some View {
        let failed = pool.isFailed(entry.id)
        let ready = pool.isReady(entry.id)
        return VStack(spacing: 10) {
            if !failed {
                ProgressView().tint(.white).scaleEffect(1.05)
            }
            Text(failed ? "这一段暂时取不到，换下一条…" : "正在为你预热这一条")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
            Text("\(entry.source.name) · \(entry.item.title)")
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(.black.opacity(0.34), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
        }
        .opacity(ready ? 0 : 1)
        .allowsHitTesting(false)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 数据

    private func load(force: Bool = false) async {
        guard force || entries.isEmpty else { return }
        loading = entries.isEmpty
        defer { loading = false }

        let targets = orderedSources.filter { MobileCatalogClient.isSupported($0) }
        guard !targets.isEmpty else {
            entries = []
            return
        }

        let collected = await withTaskGroup(of: (CatalogSource, [CatalogItem], Bool)?.self) { group in
            for source in targets {
                group.addTask {
                    guard let page = try? await MobileCatalogClient.home(source, page: 1) else { return nil }
                    let items = page.items.filter { !$0.isGallery(in: source) }
                    return (source, Array(items.prefix(12)), page.hasMore)
                }
            }
            var result: [(CatalogSource, [CatalogItem], Bool)] = []
            for await item in group {
                guard let item else { continue }
                result.append(item)
            }
            return result
        }

        guard !Task.isCancelled else { return }
        var byID = Dictionary(uniqueKeysWithValues: collected.map { ($0.0.id, $0) })
        var mixed: [ResourceLiveEntry] = []
        for source in targets {
            guard let hit = byID.removeValue(forKey: source.id) else {
                sourceHasMore[source.id] = false
                continue
            }
            sourcePages[source.id] = 1
            sourceHasMore[source.id] = hit.2
        }
        // 黄果优先：先把黄果铺满，再按站点轮转其余内容。
        let huangguo = targets.filter { $0.kind == .huangguo }
        let others = targets.filter { $0.kind != .huangguo }
        for source in huangguo {
            let items = collected.first { $0.0.id == source.id }?.1 ?? []
            mixed.append(contentsOf: items.prefix(20).map { ResourceLiveEntry(source: source, item: $0) })
        }
        let buckets: [(source: CatalogSource, items: [CatalogItem])] = others.compactMap { source in
            guard let items = collected.first(where: { $0.0.id == source.id })?.1,
                  !items.isEmpty else { return nil }
            return (source, items)
        }
        var index = 0
        while mixed.count < 60 {
            var advanced = false
            for bucket in buckets where index < bucket.items.count {
                advanced = true
                mixed.append(ResourceLiveEntry(source: bucket.source, item: bucket.items[index]))
                if mixed.count >= 60 { break }
            }
            if !advanced { break }
            index += 1
        }

        var seen = Set<String>()
        entries = mixed.filter { seen.insert($0.id).inserted && !blocked.contains($0.id) }
        if let currentID, !entries.contains(where: { $0.id == currentID }) {
            self.currentID = entries.first?.id
        }
    }

    private func loadMoreIfNeeded(currentID: String) async {
        guard let index = entries.firstIndex(where: { $0.id == currentID }),
              index >= entries.count - 3,
              !loadingMore else { return }
        await loadMore()
    }

    private func loadMore() async {
        guard !loadingMore else { return }
        let targets = orderedSources.filter {
            sourceHasMore[$0.id] == true && MobileCatalogClient.isSupported($0)
        }
        guard !targets.isEmpty else { return }
        loadingMore = true
        defer { loadingMore = false }

        let collected = await withTaskGroup(of: (CatalogSource, [CatalogItem], Bool)?.self) { group in
            for source in targets {
                let next = (sourcePages[source.id] ?? 1) + 1
                group.addTask {
                    guard let page = try? await MobileCatalogClient.home(source, page: next) else { return nil }
                    let items = page.items.filter { !$0.isGallery(in: source) }
                    return (source, Array(items.prefix(12)), page.hasMore)
                }
            }
            var result: [(CatalogSource, [CatalogItem], Bool)] = []
            for await item in group {
                guard let item else { continue }
                result.append(item)
            }
            return result
        }

        guard !Task.isCancelled else { return }
        let known = Set(entries.map(\.id))
        for (source, items, more) in collected {
            sourcePages[source.id] = (sourcePages[source.id] ?? 1) + 1
            sourceHasMore[source.id] = more
            let fresh = items.map { ResourceLiveEntry(source: source, item: $0) }
                .filter { !known.contains($0.id) && !blocked.contains($0.id) }
            entries.append(contentsOf: fresh)
        }
    }

    /// 看正片：走全局播放器，带续看进度与整集。
    private func playFull(_ entry: ResourceLiveEntry) {
        Task {
            guard let detail = try? await MobileCatalogClient.detail(entry.source, item: entry.item),
                  let episode = detail.episodes.first,
                  let stream = try? await MobileCatalogClient.stream(entry.source, episode: episode) else {
                return
            }
            var target = MobilePlaybackTarget(title: entry.item.title,
                                              subtitle: entry.source.name,
                                              url: stream.url.absoluteString,
                                              headers: stream.headers)
            target.trustSelfSigned = entry.source.allowsInsecureTLS == true
            target.prefersPortrait = entry.source.kind == .huangguo
            target.progressSourceID = entry.source.id
            target.progressItemID = entry.item.id
            target.progressEpisode = episode.index
            target.progressCoverURL = entry.item.coverURL
            playback.play(target)
        }
    }
}

// MARK: - 条目与偏好

struct ResourceLiveEntry: Identifiable, Hashable {
    let source: CatalogSource
    let item: CatalogItem

    var id: String { "\(source.id.uuidString)|\(item.id)" }
    var isGallery: Bool { item.isGallery(in: source) }
}

struct ResourceLiveClip {
    var url: URL
    var headers: [String: String]
    var isHLS: Bool
}

enum ResourceLivePrefs {
    private static let favoritesKey = "luma.resource.live.favorites"
    private static let blockedKey = "luma.resource.live.blocked"

    static var favorites: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: favoritesKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: favoritesKey) }
    }

    static var blocked: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: blockedKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: blockedKey) }
    }
}

// MARK: - 播放池

/// 当前 + 前后各一条：只在当前条出声，另外两条预热。
@MainActor
@Observable
final class ResourceLivePlayerPool {
    final class Slot {
        let player = AVPlayer()
        var key: String?
        var task: Task<Void, Never>?
        var timeObserver: Any?
        var readyObservation: NSKeyValueObservation?
        var relay: HLSRelay?
    }

    private(set) var slots: [Slot] = [Slot(), Slot(), Slot()]
    private(set) var activeKey: String?
    private(set) var ready: Set<String> = []
    private(set) var failed: Set<String> = []
    private(set) var progress: Double = 0
    private(set) var isPlaying = false
    var muted = true {
        didSet {
            for slot in slots { slot.player.isMuted = muted }
            if !muted { activateAudioSession() }
        }
    }

    var onReachEnd: ((String) -> Void)?

    /// 一段自动播放多久：到点就滑到下一条，像直播流一样一直在动。
    private static let segmentSeconds: Double = 45
    private var endFired = false

    func player(for id: String) -> AVPlayer? {
        slots.first { $0.key == id }?.player
    }

    func isReady(_ id: String) -> Bool { ready.contains(id) }
    func isFailed(_ id: String) -> Bool { failed.contains(id) }
    var failedIDs: Set<String> { failed }

    func focus(entries: [ResourceLiveEntry],
               index: Int,
               resolve: @escaping (ResourceLiveEntry) async -> ResourceLiveClip?) {
        guard entries.indices.contains(index) else { return }
        let window = [index - 1, index, index + 1].filter { entries.indices.contains($0) }
        let wanted = window.map { entries[$0].id }

        for slot in slots {
            if let key = slot.key, !wanted.contains(key) {
                release(slot)
            }
        }
        for entryIndex in window {
            let entry = entries[entryIndex]
            guard let slot = ensureSlot(for: entry.id) else { continue }
            if slot.key != entry.id {
                prepare(slot, entry: entry, resolve: resolve)
            }
        }

        activeKey = entries[index].id
        endFired = false
        progress = 0
        bindTicker()
        for slot in slots where slot.key != activeKey {
            slot.player.pause()
        }
        guard let slot = slots.first(where: { $0.key == activeKey }) else { return }
        slot.player.isMuted = muted
        if !muted { activateAudioSession() }
        slot.player.playImmediately(atRate: 1)
        isPlaying = true
    }

    func togglePlay() {
        guard let slot = slots.first(where: { $0.key == activeKey }) else { return }
        if slot.player.rate > 0 {
            slot.player.pause()
            isPlaying = false
        } else {
            slot.player.play()
            isPlaying = true
        }
    }

    func pauseAll() {
        for slot in slots { slot.player.pause() }
        isPlaying = false
    }

    func resumeActive() {
        guard let slot = slots.first(where: { $0.key == activeKey }) else { return }
        slot.player.play()
        isPlaying = true
    }

    func seek(toFraction fraction: Double) {
        guard let slot = slots.first(where: { $0.key == activeKey }) else { return }
        let duration = slot.player.currentItem?.duration.seconds ?? 0
        guard duration.isFinite, duration > 0 else { return }
        let target = min(max(0, fraction), 1) * min(duration, Self.segmentSeconds)
        slot.player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                         toleranceBefore: .zero,
                         toleranceAfter: .zero)
        progress = fraction
        endFired = false
    }

    func stop() {
        if let activeSlot = slots.first(where: { $0.key == activeKey }),
           let observer = activeSlot.timeObserver {
            activeSlot.player.removeTimeObserver(observer)
            activeSlot.timeObserver = nil
        }
        for slot in slots { release(slot) }
        activeKey = nil
        ready = []
        failed = []
        isPlaying = false
        progress = 0
    }

    // MARK: 内部

    private func ensureSlot(for key: String) -> Slot? {
        if let hit = slots.first(where: { $0.key == key }) { return hit }
        if let free = slots.first(where: { $0.key == nil }) { return free }
        return slots.first
    }

    private func prepare(_ slot: Slot,
                         entry: ResourceLiveEntry,
                         resolve: @escaping (ResourceLiveEntry) async -> ResourceLiveClip?) {
        release(slot)
        slot.key = entry.id
        ready.remove(entry.id)
        failed.remove(entry.id)
        slot.task = Task { [weak self] in
            guard let self else { return }
            guard let clip = await resolve(entry) else {
                guard slot.key == entry.id else { return }
                failed.insert(entry.id)
                return
            }
            guard !Task.isCancelled, slot.key == entry.id else { return }
            var options: [String: Any] = [:]
            if !clip.headers.isEmpty {
                options["AVURLAssetHTTPHeaderFieldsKey"] = clip.headers
            }
            let asset = AVURLAsset(url: clip.url, options: options)
            let item = AVPlayerItem(asset: asset)
            item.preferredForwardBufferDuration = 6
            slot.player.replaceCurrentItem(with: item)
            slot.player.isMuted = muted
            // 一出画就把播放器层铺上来：不用等 12 秒的超时判断。
            slot.readyObservation = item.observe(\.status, options: [.new]) { [weak self, weak slot] observed, _ in
                guard observed.status == .readyToPlay else { return }
                DispatchQueue.main.async {
                    guard let self, let slot, slot.key == entry.id else { return }
                    self.ready.insert(entry.id)
                    if self.activeKey == entry.id {
                        slot.player.playImmediately(atRate: 1)
                    }
                }
            }
            if activeKey == entry.id {
                slot.player.playImmediately(atRate: 1)
            }
            // 12 秒还不出画面：按取不到处理，界面切到下一条。
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, slot.key == entry.id else { return }
            if !ready.contains(entry.id),
               slot.player.currentItem?.status != .readyToPlay {
                failed.insert(entry.id)
            }
        }
    }

    private func release(_ slot: Slot) {
        slot.task?.cancel()
        slot.task = nil
        slot.readyObservation?.invalidate()
        slot.readyObservation = nil
        slot.player.pause()
        slot.player.replaceCurrentItem(with: nil)
        slot.key = nil
    }

    private func bindTicker() {
        guard let slot = slots.first(where: { $0.key == activeKey }) else { return }
        if let observer = slot.timeObserver {
            slot.player.removeTimeObserver(observer)
            slot.timeObserver = nil
        }
        slot.timeObserver = slot.player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            Task { @MainActor in
                guard let self, let key = self.activeKey else { return }
                let seconds = time.seconds
                guard seconds.isFinite else { return }
                self.progress = min(1, max(0, seconds / Self.segmentSeconds))
                guard !self.endFired else { return }
                let duration = self.player(for: key)?.currentItem?.duration.seconds ?? .nan
                let reachedEnd = duration.isFinite && seconds >= duration - 0.15
                if reachedEnd || seconds >= Self.segmentSeconds {
                    self.endFired = true
                    self.onReachEnd?(key)
                }
            }
        }
    }

    /// 取消静音才激活播放音频会话：自动播放默认静音，不会突然出声。
    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }
}

// MARK: - 画面与分享

private struct ResourceLiveSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            playerLayer.videoGravity = .resizeAspectFill
            backgroundColor = .black
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    }
}

private struct ResourceLiveShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif