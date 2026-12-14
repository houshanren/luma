#if os(iOS)
import SwiftUI
import AVFoundation
import Observation
import UIKit
import LumaDomain
import LumaMobileKit
import LumaSourceKit
import PlaybackCore

// MARK: - 播放器池

/// 三个播放器：当前 + 前后各一。
///
/// 为什么不五个：每个 AVPlayer 都占一份解码器与缓冲，五路一起挂会抢带宽、
/// 也会让正在播的那一路起播变慢。抖音这类流的常规做法是「当前 + 后 1~2」，
/// 前后各留一个已经能满足「抬手即播」，再多收益很小。
@MainActor
@Observable
final class FeedPlayerPool {
    final class Slot {
        let player = AVPlayer()
        var itemID: String?
        var task: Task<Void, Never>?
        var relay: HLSRelay?
        var loader: CloudAssetResourceLoader?
        var startSeconds: Double = 0
        var endSeconds: Double?
        /// item 就绪的观察：就绪后给「非当前卡」补一次 preroll。
        var readyObservation: NSKeyValueObservation?
    }

    private(set) var slots: [Slot] = [Slot(), Slot(), Slot()]
    private(set) var activeID: String?
    private(set) var progress: Double = 0
    /// 当前这一张播到第几秒（绝对秒数，含跳过的片头）：写历史要用它，不是比例。
    private(set) var seconds: Double = 0
    /// 当前这一段的长度（秒）：`progress × span` 就是「这段实际看了多久」，完播率靠它算。
    private(set) var span: Double = 0
    private(set) var isPlaying = false
    /// 已经出过画面的卡片：只有它们才铺播放器层，避免预热阶段的黑屏盖住封面。
    private(set) var readyIDs: Set<String> = []
    /// 取不到地址的卡片：界面给一条可读的提示，而不是一直转圈。
    private(set) var failedIDs: Set<String> = []
    /// 静音默认开：自动播放在公共场合不应该突然出声。
    var muted = true {
        didSet {
            for slot in slots { slot.player.isMuted = muted }
            if !muted { activateAudioSession() }
        }
    }

    /// 这一段播完：界面据此自动滑到下一张。
    var onReachEnd: ((String) -> Void)?

    private var ticker: Any?
    private var tickerSlot: Slot?
    private var endFired = false

    func player(for itemID: String) -> AVPlayer? {
        slots.first { $0.itemID == itemID }?.player
    }

    /// 这张卡是否已经出过画面：没出过就继续显示封面 + 预热提示。
    func isReady(_ itemID: String) -> Bool { readyIDs.contains(itemID) }
    func isFailed(_ itemID: String) -> Bool { failedIDs.contains(itemID) }

    /// 换到第 index 张：窗口内的准备好，窗口外的释放。
    func focus(items: [FeedItem], index: Int, store: MobileFeedStore, autoplay: Bool = true) {
        guard items.indices.contains(index) else { return }
        let window = [index - 1, index, index + 1].filter { items.indices.contains($0) }
        let wanted = window.map { items[$0] }

        for slot in slots {
            if let id = slot.itemID, !wanted.contains(where: { $0.id == id }) {
                release(slot)
            }
        }

        for itemIndex in window {
            let item = items[itemIndex]
            guard let slot = ensureSlot(for: item.id) else { continue }
            // 上次取地址失败的那张，滑回来时重试一次。
            let retry = itemIndex == index && failedIDs.contains(item.id)
            if slot.itemID != item.id || retry {
                prepare(slot, item: item, store: store)
            }
        }

        let activeID = items[index].id
        self.activeID = activeID
        endFired = false
        progress = 0
        span = 0
        seconds = 0
        // 上一张还在窗口里预热，但它已经不是当前卡：先停掉，
        // 否则翻到下一张后耳朵里还是上一条的声音。
        for slot in slots where slot.itemID != activeID {
            slot.player.pause()
            // 预备播放：只把数据拉进缓冲，不出声、不占当前卡的码率优先级。
            // 不 preroll 的话下一张只剩元数据，滑过去还要重新等分片。
            //
            // 只有在 readyToPlay 之后才能 preroll：AVPlayer 的 item 还没就绪时
            // 调它会抛 NSInvalidArgumentException（真机直接闪退，不是返回错误）。
            // 还没就绪的那张，等 item 就绪后再由 prepare 里的观察补上。
            if slot.player.status == .readyToPlay {
                slot.player.preroll(atRate: 1.0, completionHandler: nil)
            }
        }
        bindTicker()
        if autoplay { play(activeID) } else { pauseAll() }
    }

    func togglePlay() {
        guard let slot = activeSlot() else { return }
        if slot.player.rate > 0 {
            slot.player.pause()
            isPlaying = false
        } else {
            slot.player.play()
            isPlaying = true
        }
    }

    /// 拖进度条：按当前这一段的比例跳，只作用于当前卡。
    func seek(toFraction fraction: Double) {
        guard let slot = activeSlot(), let item = slot.player.currentItem else { return }
        let start = slot.startSeconds
        let end: Double
        if let fixed = slot.endSeconds {
            end = fixed
        } else {
            let duration = item.duration.seconds
            guard duration.isFinite, duration > start else { return }
            end = duration
        }
        guard end > start else { return }
        let clamped = min(1, max(0, fraction))
        let target = start + (end - start) * clamped
        slot.player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                         toleranceBefore: .zero,
                         toleranceAfter: .zero)
        progress = clamped
        // 往回拖到结尾之前，播到结尾还能再触发一次自动翻页。
        endFired = false
    }

    func pauseAll() {
        for slot in slots { slot.player.pause() }
        isPlaying = false
    }

    /// 回到首页：接着播当前这一张（切走时只是暂停，没有释放）。
    func resumeActive() {
        guard let activeID, slots.contains(where: { $0.itemID == activeID }) else { return }
        play(activeID)
    }

    /// 离开首页：释放所有播放器与中转服务。
    func stop() {
        if let ticker, let slot = tickerSlot {
            slot.player.removeTimeObserver(ticker)
        }
        ticker = nil
        tickerSlot = nil
        for slot in slots { release(slot) }
        activeID = nil
        isPlaying = false
        progress = 0
        seconds = 0
        span = 0
    }

    // MARK: 内部

    private func activeSlot() -> Slot? {
        guard let activeID else { return nil }
        return slots.first { $0.itemID == activeID }
    }

    private func ensureSlot(for itemID: String) -> Slot? {
        if let hit = slots.first(where: { $0.itemID == itemID }) { return hit }
        if let free = slots.first(where: { $0.itemID == nil }) { return free }
        // 三个都在用：抢最早的那个（窗口最多三张，正常情况下不会走到这里）。
        return slots.first
    }

    private func prepare(_ slot: Slot, item: FeedItem, store: MobileFeedStore) {
        releaseResources(slot)
        slot.player.pause()
        slot.itemID = item.id
        readyIDs.remove(item.id)
        failedIDs.remove(item.id)
        slot.task = Task { [weak self] in
            guard let self else { return }
            guard let playback = await store.playback(for: item) else {
                guard slot.itemID == item.id else { return }
                #if DEBUG
                NSLog("[LumaFeed] 取不到播放地址 %@ / %@", item.title, item.itemID)
                #endif
                failedIDs.insert(item.id)
                return
            }
            #if DEBUG
            NSLog("[LumaFeed] 预热 %@ hls=%@ headers=%@ start=%.0f",
                  item.title, playback.isHLS ? "1" : "0",
                  playback.headers.keys.sorted().joined(separator: ","), playback.startSeconds)
            #endif
            guard !Task.isCancelled, slot.itemID == item.id else { return }
            let asset = Self.makeAsset(playback, slot: slot)
            let playerItem = AVPlayerItem(asset: asset)
            playerItem.preferredForwardBufferDuration = 8
            slot.startSeconds = playback.startSeconds
            slot.endSeconds = playback.endSeconds
            slot.player.replaceCurrentItem(with: playerItem)
            slot.player.isMuted = self.muted
            // 预备卡就绪后再 preroll：此时才允许调，提前调会抛异常。
            // 当前卡不走 preroll，直接 playImmediately 起播。
            slot.readyObservation = playerItem.observe(\.status, options: [.new]) { [weak self, weak slot] observed, _ in
                guard observed.status == .readyToPlay else { return }
                DispatchQueue.main.async {
                    guard let self, let slot, slot.itemID == item.id, self.activeID != item.id else { return }
                    slot.player.preroll(atRate: 1.0, completionHandler: nil)
                }
            }
            // 跳片头不等 seek 回来：先起播再跳，首帧不会被一次远距离 seek 拖住。
            if playback.startSeconds > 0.05 {
                playerItem.seek(to: CMTime(seconds: playback.startSeconds, preferredTimescale: 600),
                                toleranceBefore: .positiveInfinity,
                                toleranceAfter: .positiveInfinity,
                                completionHandler: nil)
            }
            if self.activeID == item.id, self.isPlaying {
                slot.player.play()
            }
            // 12 秒还不出画面：按「暂时取不到」处理，别让用户一直盯着转圈。
            // 只对当前卡生效：隔壁两张只是在预热，本来就不会播。
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, slot.itemID == item.id else { return }
            if self.activeID == item.id,
               !self.readyIDs.contains(item.id),
               !self.failedIDs.contains(item.id) {
                #if DEBUG
                NSLog("[LumaFeed] 超时未出画 %@", item.title)
                #endif
                self.failedIDs.insert(item.id)
            }
        }
    }

    private static func makeAsset(_ playback: MobileFeedPlayback, slot: Slot) -> AVURLAsset {
        // HLS 一律走本机中转：补请求头，也让中转并行预取分片。
        // 回环地址（主机 /v1）不能再套一层。
        if playback.isHLS, !MobileRelayPolicy.isLoopback(playback.url) {
            let relay = HLSRelay(headers: playback.headers)
            if let local = try? relay.localURL(for: playback.url) {
                slot.relay = relay
                return AVURLAsset(url: local)
            }
            relay.stop()
        }
        if !playback.isHLS, !playback.headers.isEmpty,
           let made = CloudAssetResourceLoader.makeAsset(upstreamURL: playback.url,
                                                        headers: playback.headers,
                                                        trustSelfSigned: playback.trustSelfSigned) {
            slot.loader = made.loader
            return made.asset
        }
        return AVURLAsset(url: playback.url)
    }

    private func play(_ itemID: String) {
        guard let slot = slots.first(where: { $0.itemID == itemID }) else { return }
        // 同一时间只允许一路出声：别的槽位即使还在预热也保持暂停。
        for other in slots where other !== slot {
            other.player.pause()
        }
        slot.player.isMuted = muted
        // 抖音式翻页要「抬手即播」：预备卡已经 preroll 过，直接起播，
        // 不再等 AVPlayer 自己判断缓冲是否足够。
        slot.player.playImmediately(atRate: 1)
        isPlaying = true
        if !muted { activateAudioSession() }
    }

    private func release(_ slot: Slot) {
        slot.task?.cancel()
        slot.task = nil
        slot.player.pause()
        slot.player.replaceCurrentItem(with: nil)
        releaseResources(slot)
        slot.itemID = nil
        slot.startSeconds = 0
        slot.endSeconds = nil
    }

    private func releaseResources(_ slot: Slot) {
        slot.readyObservation?.invalidate()
        slot.readyObservation = nil
        slot.relay?.stop()
        slot.relay = nil
        slot.loader?.invalidate()
        slot.loader = nil
    }

    private func bindTicker() {
        if let ticker, let slot = tickerSlot {
            slot.player.removeTimeObserver(ticker)
        }
        ticker = nil
        tickerSlot = nil
        guard let slot = activeSlot() else { return }
        tickerSlot = slot
        ticker = slot.player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.35, preferredTimescale: 600),
                                                     queue: .main) { [weak self] time in
            Task { @MainActor in self?.tick(time.seconds) }
        }
    }

    private func tick(_ current: Double) {
        guard let slot = activeSlot(), let id = slot.itemID, current.isFinite else { return }
        seconds = current
        let end = slot.endSeconds ?? slot.player.currentItem?.duration.seconds
        let span = max(0.5, (end ?? 0) - slot.startSeconds)
        self.span = span
        progress = min(1, max(0, (current - slot.startSeconds) / span))
        // 真的出画面了才摘掉封面：AVPlayerLayer 在第一帧之前是全黑的。
        if current > 0.03, !readyIDs.contains(id) {
            readyIDs.insert(id)
            #if DEBUG
            NSLog("[LumaFeed] 出画 %@ %.2fs", id, current)
            #endif
        }
        guard let end, end.isFinite, !endFired else { return }
        if current >= end - 0.2 {
            endFired = true
            onReachEnd?(id)
        }
    }

    private func activateAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }
}

// MARK: - 播放画面

/// 只铺画面，不带任何系统控件。
private struct FeedPlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    final class PlayerLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            playerLayer.videoGravity = .resizeAspectFill
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    }
}

// MARK: - 首页

/// 首页：全屏竖滑的单集流。
///
/// - 顶部完全穿透，只留 `≡`（抽屉：搜索 / 频道）与静音开关；
/// - 右侧一列操作：站点标识、收藏、点赞、不感兴趣、分享；
/// - 底部是剧名、站点来源、第几集、进度条与「看正片」。
struct PhoneFeedView: View {
    /// 频道条：顶部横向排开「首页 / 推荐 / 电视剧 …」，点一下就切到那一档。
    var channels: [(key: String, title: String)] = []
    var onSelectChannel: (String) -> Void = { _ in }
    /// 打开全库搜索：复用影院页已有的搜索页，不再造第二套。
    var onOpenSearch: () -> Void = {}
    /// 打开「全部频道」面板：和影院其它页右上角那枚竖向三点是同一个入口。
    var onOpenChannels: () -> Void = {}

    @Environment(\.phoneTheme) private var theme
    /// 底部胶囊从安全区里多占的高度：悬浮控件要按它补回来，别被顶高一截。
    @Environment(\.phoneBottomReserve) private var bottomReserve
    @Environment(MobilePlaybackCenter.self) private var playback
    @Environment(PhoneToast.self) private var toast

    @State private var store = MobileFeedStore.shared
    /// 源清单：主机刚下发的源要能触发首页重新招一批。
    @State private var sourceStore = MobileSourceStore.shared
    @State private var pool = FeedPlayerPool()
    @State private var currentID: String?
    @State private var showDrawer = false
    /// 正在拖进度条：显示一个小圆点，松手就收回。
    @State private var draggingProgress = false
    /// 聚合过场里的两团光：慢慢呼吸。
    @State private var pulse = false
    /// 刚刚自然播完的那一张：它已经由 `finish` 推到下一集，不要再写回上一集的位置。
    @State private var endedNaturally: String?

    private var currentItem: FeedItem? {
        guard let currentID else { return nil }
        return store.items.first { $0.id == currentID }
    }

    /// 启用中的影院源：换了人才重招，用来判断「这批是不是按旧源招的」。
    private var feedSourcesKey: String {
        sourceStore.cinemaSources.filter(\.isEnabled).map(\.id.uuidString).joined(separator: ",")
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black
            // 画面自己穿透到状态栏与底栏后面；上面这些控件留在安全区内。
            feedScroll
                .ignoresSafeArea()

            if store.items.isEmpty {
                if store.statusText == nil {
                    loadingStage
                } else {
                    emptyState
                }
            } else if let item = currentItem {
                bottomOverlay(item)
                preheatingHint(item)
                if pool.isReady(item.id), !pool.isPlaying {
                    // 暂停态：一枚居中的播放键。
                    // 外层 ZStack 是 .top 对齐，这里得自己撑满整屏才会居中。
                    Image(systemName: "play.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 70, height: 70)
                        .background(Color.black.opacity(0.28), in: Circle())
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
            }

            topBar
                .opacity(store.items.isEmpty && store.statusText != nil ? 0 : 1)
        }
        .background(Color.black)
        .task {
            pool.onReachEnd = { finishedID in
                advance(after: finishedID)
            }
            await store.reload()
            if currentID == nil {
                // 上次停的那一条还在就接着看，切页签回来不会跳回第一条。
                let resume = store.lastID.flatMap { id in
                    store.items.contains(where: { $0.id == id }) ? id : nil
                }
                currentID = resume ?? store.items.first?.id
            }
            if let currentID { focus(currentID) }
            #if DEBUG
            // 截图与冒烟用：LUMA_DEV_OPEN_DETAIL=1 直接进第一张的详情页。
            if ProcessInfo.processInfo.environment["LUMA_DEV_OPEN_DETAIL"] == "1",
               let first = store.items.first {
                try? await Task.sleep(for: .milliseconds(400))
                openDetail(first)
            }
            #endif
        }
        .onChange(of: currentID) { oldValue, newValue in
            // 翻走之前把上一张的真实位置写进历史。
            if let oldValue,
               oldValue != endedNaturally,
               let item = store.items.first(where: { $0.id == oldValue }) {
                store.saveProgress(for: item, seconds: pool.seconds)
            }
            endedNaturally = nil
            guard let newValue else { return }
            focus(newValue)
            Task { await store.loadMoreIfNeeded(currentID: newValue) }
        }
        .onChange(of: store.items.count) { _, _ in
            if currentID == nil { currentID = store.items.first?.id }
        }
        // 源清单换了人（主机下发了新源 / 关掉了旧源）：首页按新的一批重招，
        // 否则会一直停在冷启动那一刻的那几个源上。
        .onChange(of: feedSourcesKey) { _, _ in
            Task { await store.reload() }
        }
        .onChange(of: store.generation) { _, _ in
            // 新一批算完：正在顶住的那张如果不在新批里，就落到新的第一张。
            guard currentID == nil || !store.items.contains(where: { $0.id == currentID }) else { return }
            currentID = store.items.first?.id
            if let id = currentID { focus(id) }
        }
        .onChange(of: pool.failedIDs) { _, _ in
            if let id = currentID { scheduleSkipIfFailed(id) }
        }
        .onDisappear {
            saveCurrentProgress()
            pool.stop()
        }
        // 影院页切走时页面还在栈里（只是不可见），音频得主动停：不然电影看了两页还在响。
        .onReceive(NotificationCenter.default.publisher(for: .lumaPhoneTabChanged)) { note in
            let from = note.userInfo?["from"] as? String
            let to = note.userInfo?["to"] as? String
            if from == PhoneTab.cinema.rawValue, to != PhoneTab.cinema.rawValue {
                saveCurrentProgress()
                pool.pauseAll()
            } else if to == PhoneTab.cinema.rawValue {
                pool.resumeActive()
            }
        }
        .sheet(isPresented: $showDrawer) {
            feedDrawer
                .presentationDetents([.medium])
                .presentationBackground(theme.bg)
                .presentationCornerRadius(PhoneSpacing.sheetRadius)
        }
    }

    // MARK: 滚动

    private var feedScroll: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(store.items) { item in
                    card(item)
                        // 一屏一张：分页吸附按容器高度算。
                        .containerRelativeFrame(.vertical)
                        .id(item.id)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $currentID)
        .scrollIndicators(.never)
        // 顶部下拉刷新：重新召回一批。黑底上深色进度圈看不见，顺手提亮。
        .refreshable {
            await store.reload(force: true)
            // 刷新后原来那条不在了就落到新的第一条，别留在空位上。
            if let id = currentID, !store.items.contains(where: { $0.id == id }) {
                currentID = store.items.first?.id
            }
        }
        .tint(.white)
        // 点一下暂停 / 继续；和分页手势一起生效，不会抢滑动。
        .simultaneousGesture(TapGesture().onEnded {
            pool.togglePlay()
            // 停下来就把位置落进历史，切走 App 也不会丢。
            if !pool.isPlaying { saveCurrentProgress() }
        })
    }

    // MARK: 单张卡

    /// 卡片只负责画面：封面兜底 + 出画后叠播放器层。
    /// 叠层晚了会黑屏，早了会盖住封面 —— 用 `isReady` 作为分界。
    private func card(_ item: FeedItem) -> some View {
        let active = item.id == currentID
        return ZStack {
            cover(item)
            if active, pool.isReady(item.id), let player = pool.player(for: item.id) {
                FeedPlayerSurface(player: player)
            }
            LinearGradient(colors: [.black.opacity(0.34), .clear, .clear, .black.opacity(0.72)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.24), value: pool.isReady(item.id))
    }

    /// 预热提示：还没出第一帧时压在画面中间，告诉用户「在干活」而不是卡死了。
    private func preheatingHint(_ item: FeedItem) -> some View {
        let failed = pool.isFailed(item.id)
        let ready = pool.isReady(item.id)
        return VStack(spacing: 10) {
            if !failed {
                ZStack {
                    Circle()
                        .fill(.white.opacity(0.12))
                        .frame(width: 54, height: 54)
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.05)
                }
            }
            Text(failed ? "这一段暂时取不到" : (ready ? "" : "正在为你预热这一集"))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
            Text(failed
                 ? "正在换下一条…"
                 : "\(item.sourceName) · 第 \(item.episodeIndex) 集")
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.62))
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(.black.opacity(0.34), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(ready ? 0 : 1)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func cover(_ item: FeedItem) -> some View {
        if let source = store.source(for: item) {
            CatalogWideBackdrop(source: source, urlString: item.coverURL, blur: 0)
        } else if let url = URL(string: item.coverURL), !item.coverURL.isEmpty {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Color.black
                }
            }
        } else {
            Color.black
        }
    }

    // MARK: 底部信息

    private func bottomInfo(_ item: FeedItem) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                sourceBadge(item)
                if item.coverage > 1 {
                    Text("\(item.coverage) 源可播")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.18), in: Capsule())
                }
                if item.totalEpisodes > 1 {
                    Text("第 \(item.episodeIndex)/\(item.totalEpisodes) 集")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.14), in: Capsule())
                }
            }

            Text(item.title)
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .shadow(color: .black.opacity(0.5), radius: 6, y: 1)

            Text(metaLine(item))
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)

            HStack(spacing: 10) {
                Button {
                    openFullPlayback(item)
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

                if item.sourceID != "douban" {
                    Button {
                        openDetail(item)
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
            }

            // 这一段播到哪了：细线，不抢画面；按住就能拖。
            progressBar(item)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 进度条：一条带柔光的光线 + 拖动时才露面的圆点。
    /// 静态播放时只有 3pt 高，细但有微光；按住加粗、出现旋钮，手感接近系统播放器。
    private func progressBar(_ item: FeedItem) -> some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let fraction = min(1, max(0, item.id == currentID ? pool.progress : 0))
            let barHeight: CGFloat = draggingProgress ? 4 : 3
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.black.opacity(0.28))
                    .overlay(Capsule().fill(.white.opacity(0.16)))
                    .frame(height: barHeight)
                Capsule()
                    .fill(LinearGradient(colors: [.white, .white.opacity(0.82)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: width * fraction, height: barHeight)
                    .shadow(color: .white.opacity(0.5), radius: 3)
                Circle()
                    .fill(.white)
                    .frame(width: draggingProgress ? 10 : 0, height: draggingProgress ? 10 : 0)
                    .overlay {
                        Circle()
                            .stroke(.white.opacity(0.28), lineWidth: 4)
                            .scaleEffect(draggingProgress ? 1 : 0.4)
                            .opacity(draggingProgress ? 1 : 0)
                    }
                    .offset(x: max(0, min(width - 10, width * fraction - 5)))
                    .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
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

    private func sourceBadge(_ item: FeedItem) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(badgeColor(item))
                .frame(width: 13, height: 13)
                .overlay {
                    Text(String(item.sourceName.prefix(1)))
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                }
            Text(item.sourceName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
        }
        .padding(.leading, 3)
        .padding(.trailing, 8)
        .padding(.vertical, 2.5)
        .background(.white.opacity(0.16), in: Capsule())
    }

    /// 站点标识色：按名字散列，固定下来之后同一个源永远同一种颜色。
    private func badgeColor(_ item: FeedItem) -> Color {
        let seed = abs(item.sourceName.hashValue) % 4
        switch seed {
        case 0: return theme.accent
        case 1: return Color(red: 0.36, green: 0.55, blue: 0.96)
        case 2: return Color(red: 0.92, green: 0.45, blue: 0.42)
        default: return Color(red: 0.30, green: 0.72, blue: 0.56)
        }
    }

    private func metaLine(_ item: FeedItem) -> String {
        var parts: [String] = []
        switch item.clip.reason {
        case .fullEpisode:
            let skip = Int(item.clip.startSeconds.rounded())
            parts.append(skip > 0 ? "短剧 · 跳过 \(skip) 秒片头" : "短剧 · 整集")
        case .introSkip: parts.append("正片片段 · 已跳过片头")
        case .trailer: parts.append("预告 / 花絮")
        case .highlight: parts.append("精彩片段")
        }
        if !item.remark.isEmpty { parts.append(item.remark) }
        if item.updatedAtEpoch > 0 {
            let date = Date(timeIntervalSince1970: TimeInterval(item.updatedAtEpoch))
            let formatter = DateFormatter()
            formatter.dateFormat = "M月d日"
            parts.append(formatter.string(from: date) + " 更新")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: 右侧操作

    private func actionRail(_ item: FeedItem) -> some View {
        VStack(spacing: 13) {
            railButton(icon: pool.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                       label: pool.muted ? "静音" : "有声") {
                pool.muted.toggle()
            }
            railButton(icon: store.isLiked(item) ? "heart.fill" : "heart",
                       label: "点赞",
                       active: store.isLiked(item)) {
                store.record(.like, item: item)
            }
            railButton(icon: store.isFavorited(item) ? "star.fill" : "star",
                       label: "收藏",
                       active: store.isFavorited(item)) {
                store.record(.favorite, item: item)
                if store.isFavorited(item) { toast.show("已收藏") }
            }
            railButton(icon: "hand.thumbsdown", label: "不感兴趣") {
                store.record(.notInterested, item: item)
                toast.show("少推这类")
                advance(after: item.id)
            }
            ShareLink(item: "\(item.title) · \(item.sourceName)") {
                railIcon("square.and.arrow.up", label: "分享", active: false)
            }
            .buttonStyle(.plain)
        }
    }

    private func railButton(icon: String,
                            label: String,
                            active: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            railIcon(icon, label: label, active: active)
        }
        .buttonStyle(.plain)
    }

    private func railIcon(_ icon: String, label: String, active: Bool) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(active ? theme.accent : .white)
                .frame(width: 44, height: 44)
                .background(.black.opacity(0.24), in: Circle())
                .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
            Text(label)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.white.opacity(0.82))
        }
    }

    // MARK: 顶部

    private var topBar: some View {
        PhoneCinemaTopBar(channels: channels,
                          activeKey: PhoneCinemaView.feedKey,
                          onImage: true,
                          onMenu: { showDrawer = true },
                          onSelectChannel: onSelectChannel,
                          onSearch: onOpenSearch,
                          onMore: onOpenChannels)
    }

    /// 底部信息 + 右侧操作：整屏只有这一份，跟着当前卡走，不再每张卡各画一遍。
    private func bottomOverlay(_ item: FeedItem) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(alignment: .bottom, spacing: 12) {
                bottomInfo(item)
                actionRail(item)
                    .padding(.bottom, 2)
            }
            .padding(.horizontal, 14)
            // 底部悬浮胶囊栏压在页面最上层：让出它的高度，
            // 但别再像之前那样多垫一截，进度条上方不留大片空白。
            // 胶囊自己占走的安全区也要扣掉，否则这一块会被顶高。
            .padding(.bottom, max(0, 74 - bottomReserve))
        }
    }

    private var feedDrawer: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("首页")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(theme.text)
                Text("\(store.items.count) 条 · \(store.sourceCount) 站")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer()
                Button {
                    showDrawer = false
                    refreshFeed()
                } label: {
                    Text("换一批")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.text2)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(theme.surface2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.top, 22)

            Button {
                showDrawer = false
                onOpenSearch()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.text3)
                    Text("搜片名 · 演员 · 分类")
                        .font(.system(size: 13))
                        .foregroundStyle(theme.text4)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(theme.surface2, in: RoundedRectangle(cornerRadius: 11))
            }
            .buttonStyle(.plain)
            .padding(.horizontal, PhoneSpacing.page)
            .padding(.top, 14)

            Text("这一屏只有短剧单集与预告；换口味去「推荐」按频道挑。")
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text3)
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 16)

            if !channels.isEmpty {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3),
                              spacing: 8) {
                        ForEach(channels, id: \.key) { channel in
                            Button {
                                showDrawer = false
                                onSelectChannel(channel.key)
                            } label: {
                                Text(channel.title)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(theme.text)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 34)
                                    .background(theme.surface2, in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                }
                .padding(.top, 14)
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: 聚合过场

    /// 取流时的过场：不要一块干黑。两团光慢慢呼吸，中间是一圈转动的光轨。
    private var loadingStage: some View {
        ZStack {
            Color.black
            GeometryReader { proxy in
                let size = proxy.size
                ZStack {
                    RadialGradient(colors: [MobileTokens.Color.gold.opacity(0.28), .clear],
                                   center: .center, startRadius: 6, endRadius: 190)
                        .frame(width: 360, height: 360)
                        .blur(radius: 26)
                        .position(x: size.width * 0.26, y: size.height * 0.30)
                        .opacity(pulse ? 1 : 0.42)
                    RadialGradient(colors: [theme.accent.opacity(0.24), .clear],
                                   center: .center, startRadius: 6, endRadius: 230)
                        .frame(width: 430, height: 430)
                        .blur(radius: 34)
                        .position(x: size.width * 0.76, y: size.height * 0.66)
                        .opacity(pulse ? 0.48 : 1)
                }
            }
            .ignoresSafeArea()

            VStack(spacing: 18) {
                FeedOrbitMark()
                VStack(spacing: 7) {
                    Text("正在聚合这一屏")
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                    Text("挑出各站最新的一集 · 短剧优先 · 一屏一段")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .offset(y: -8)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .onDisappear { pulse = false }
    }

    /// 聚合过场里的光轨：两段反向转动的弧线 + 一颗中心光点。
    private struct FeedOrbitMark: View {
        @State private var spinning = false

        var body: some View {
            ZStack {
                Circle()
                    .strokeBorder(.white.opacity(0.08), lineWidth: 0.8)
                    .frame(width: 64, height: 64)
                Circle()
                    .trim(from: 0, to: 0.3)
                    .stroke(LinearGradient(colors: [.white.opacity(0.92), .white.opacity(0.04)],
                                           startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 64, height: 64)
                    .rotationEffect(.degrees(spinning ? 360 : 0))
                Circle()
                    .trim(from: 0.55, to: 0.78)
                    .stroke(MobileTokens.Color.gold.opacity(0.85),
                            style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .frame(width: 44, height: 44)
                    .rotationEffect(.degrees(spinning ? -360 : 0))
                Circle()
                    .fill(.white.opacity(0.92))
                    .frame(width: 4, height: 4)
            }
            .frame(width: 64, height: 64)
            .onAppear {
                withAnimation(.linear(duration: 2.2).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
        }
    }

    // MARK: 空态

    private var emptyState: some View {
        VStack(spacing: 10) {
            if store.isLoading {
                ProgressView().controlSize(.large)
            } else {
                Image(systemName: "rectangle.stack.badge.play")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(.white.opacity(0.6))
                Text(store.statusText ?? "还没有可播的内容")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.86))
                Text("在「影院 › 来源」里启用站点后，这里会自动铺满。主机上的源要等主机在线，导入到本机的源随时能播。")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                Button("重新加载") {
                    Task { await store.reload(force: true) }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background(.white, in: Capsule())
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 行为

    private func focus(_ id: String) {
        guard let index = store.items.firstIndex(where: { $0.id == id }) else { return }
        store.lastID = id
        let previous = pool.activeID
        // 先记下上一张看了多少，`focus` 会把进度归零。
        let previousProgress = pool.progress
        let previousSpan = pool.span
        let previousWatch = previousProgress * previousSpan
        pool.focus(items: store.items, index: index, store: store, autoplay: true)
        if let previous, previous != id,
           let item = store.items.first(where: { $0.id == previous }) {
            // 不管滑得快慢，都先记一次「这一段看了多大比例」，表现表靠它算完播率。
            store.recordViewing(item: item, watched: previousWatch, span: previousSpan)
            if previousProgress < 0.12 {
                // 上一张停得很快就算划过：降权这部，下次少推。
                store.record(.skip, item: item, watched: previousWatch)
            }
        }
        if let item = store.items.first(where: { $0.id == id }) {
            store.record(.start, item: item, watched: 0)
        }
        // 预取后面两条的详情，滑过去时少等一次网络。
        for offset in 1...2 {
            let next = index + offset
            if store.items.indices.contains(next) {
                store.prefetchDetail(for: store.items[next])
            }
        }
        // 这张之前就判定过取不到（预热阶段失败的邻居）：直接换下一条，不停在这儿。
        scheduleSkipIfFailed(id)
    }

    /// 换一批：跳过当天的快照，重新召回 + 排序一次，并回到第一张。
    private func refreshFeed() {
        Task {
            await store.reload(force: true)
            let first = store.items.first?.id
            currentID = first
            if let first { focus(first) }
        }
    }

    /// 这一段取不到时别停在原地：让提示露一下，然后自动换下一条。
    private func scheduleSkipIfFailed(_ id: String) {
        guard pool.isFailed(id) else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled, currentID == id, pool.isFailed(id) else { return }
            skipFailed(id)
        }
    }

    private func skipFailed(_ id: String) {
        guard let index = store.items.firstIndex(where: { $0.id == id }),
              store.items.indices.contains(index + 1) else { return }
        withAnimation(.easeOut(duration: 0.28)) {
            currentID = store.items[index + 1].id
        }
    }

    /// 把当前这一张播到第几秒写进历史（观看足迹 / 续看都用它）。
    private func saveCurrentProgress() {
        guard let id = currentID ?? pool.activeID,
              let item = store.items.first(where: { $0.id == id }) else { return }
        store.saveProgress(for: item, seconds: pool.seconds)
    }

    private func advance(after id: String) {
        guard let index = store.items.firstIndex(where: { $0.id == id }),
              store.items.indices.contains(index + 1) else { return }
        if let item = store.items.first(where: { $0.id == id }) {
            store.record(.finish, item: item, watched: pool.span)
        }
        endedNaturally = id
        withAnimation(.easeOut(duration: 0.28)) {
            currentID = store.items[index + 1].id
        }
    }

    private func openFullPlayback(_ item: FeedItem) {
        store.record(.openDetail, item: item)
        // 正片交给全局播放器，这一屏先停：两路同时出声是最常见的「上一段还在响」。
        pool.pauseAll()
        Task {
            guard let stream = await store.playback(for: item, respectingClip: false) else {
                toast.show("取不到播放地址")
                return
            }
            var target = MobilePlaybackTarget(title: item.title,
                                              subtitle: item.totalEpisodes > 1 ? "第 \(item.episodeIndex) 集" : nil,
                                              url: stream.url.absoluteString,
                                              headers: stream.headers,
                                              trustSelfSigned: stream.trustSelfSigned)
            if let sourceID = UUID(uuidString: item.sourceID) {
                target.progressSourceID = sourceID
                target.progressItemID = item.itemID
                target.progressEpisode = item.episodeIndex
                target.progressCoverURL = item.coverURL
            }
            playback.play(target)
        }
    }

    private func openDetail(_ item: FeedItem) {
        store.record(.openDetail, item: item)
        // 进详情页前先把这一屏停掉，详情页里的预告 / 播放就不会和它叠在一起。
        pool.pauseAll()
        guard let source = store.source(for: item) else { return }
        let catalogItem = CatalogItem(id: item.itemID,
                                      title: item.title,
                                      coverURL: item.coverURL,
                                      remark: item.remark)
        // 详情页挂在影院页的导航栈上：用通知让宿主页 push，避免这里再造一套栈。
        NotificationCenter.default.post(name: .lumaFeedOpenDetail,
                                        object: nil,
                                        userInfo: ["source": source, "item": catalogItem])
    }
}

extension Notification.Name {
    /// 首页点「详情」：由影院页接住并 push 详情。
    static let lumaFeedOpenDetail = Notification.Name("luma.feed.openDetail")
}
#endif