#if os(iOS)
import Foundation
import LumaDomain
import LumaSourceKit

/// 首页信息流的一段可播地址：已经带好鉴权头与片头偏移。
package struct MobileFeedPlayback {
    package var url: URL
    package var headers: [String: String]
    package var isHLS: Bool
    package var trustSelfSigned: Bool
    /// 从这一秒开始播（长剧 = 跳过片头之后的位置）。
    package var startSeconds: Double
    /// 播到这一秒就切下一张卡；nil 表示播到结尾。
    package var endSeconds: Double?
}

/// 首页信息流的手机端数据源：召回候选 → 交给共享引擎排序 → 按页吐卡片。
///
/// 排序与分段规则只有一份（`CatalogFeedEngine`），这里只负责：
/// - 从各源「短剧」分类 + 站点预告里取候选；
/// - 把豆瓣的 mp4 预告插进来；
/// - 记住点赞 / 收藏 / 划过 / 不感兴趣，以及看到第几集；
/// - 按卡片解析可播地址（详情 → 剧集 → 直链）。
@MainActor
@Observable
package final class MobileFeedStore {
    package static let shared = MobileFeedStore()

    package private(set) var items: [FeedItem] = []
    package private(set) var isLoading = false
    package private(set) var isLoadingMore = false
    package private(set) var statusText: String?
    package private(set) var sourceCount = 0
    /// 批次号：每换一批 +1。界面据此判断「我正播的这张还在不在新一批里」。
    package private(set) var generation = 0
    /// 点赞 / 收藏 / 不感兴趣：界面直接读这三份，不用再查信号表。
    package private(set) var liked: Set<String> = []
    package private(set) var favorites: Set<String> = []
    package private(set) var blocked: Set<String> = []
    /// 上次停在哪一张：切去别的页签再回来，从这一张继续，而不是从第一条重来。
    package var lastID: String?

    private var cursor = ""
    private var hasMore = true
    private var ranked: [FeedItem] = []
    private var sources: [CatalogSource] = []
    /// 当前这一批是按哪些源招回的：启用清单换人时据此决定要不要重新招一批。
    private var batchSourceKey = ""
    /// 换源请求撞上正在招的那一批：等它落地再补一次。
    private var pendingSourceReload = false
    private var signals: [FeedSignal] = []
    /// 曝光表：条目键 → 最后一次露面的时间。
    private var exposure: [String: Double] = [:]
    /// 上一批的前 12 个条目键。
    private var lastTop: Set<String> = []
    /// 一部剧在本机跑出来的真实表现：曝光 / 开播 / 完播 / 平均看多久。
    /// 落盘与系数在共享层（`FeedPerformanceStore` / `CatalogFeedEngine.Performance`），
    /// 手机、平板、Mac 共用同一份。
    private var performance: [String: CatalogFeedEngine.Performance] {
        FeedPerformanceStore.shared.all
    }
    /// 这一批走哪一桶：control 只用表现系数，explore 再加几个探索位。
    private var currentArm = MobileFeedStore.controlArm
    /// 这一批实际插了几个探索位：调试日志用。
    private var explorationCount = 0
    /// 跨启动累计的批次号：`generation` 每次启动都从 0 开始，不能用来分桶。
    private var batchIndex = UserDefaults.standard.integer(forKey: MobileFeedStore.batchIndexKey)
    /// 豆瓣预告的直链与 Referer：豆瓣 CDN 不带 Referer 会 418。
    private var doubanPlayback: [String: MobileFeedPlayback] = [:]
    private var detailCache: [String: CatalogDetail] = [:]
    /// 后台补预告的任务：换批时取消上一批，避免旧预告插进新批次。
    private var trailerTask: Task<Void, Never>?
    private let defaults = UserDefaults.standard

    private static let signalsKey = "luma.feed.signals.v1"
    private static let snapshotKey = "feed.snapshot.v1"
    /// 最近曝光过的条目：下次召回降权，避免每次随机又撞回同一批。
    private static let exposureKey = "luma.feed.exposure.v1"
    /// 上一批打头的 12 张：新一批把它们挪到队尾，保证「每次打开第一张都不一样」。
    private static let lastTopKey = "luma.feed.lastTop.v1"
    /// 分桶实验的两条腿：control 只有表现系数，explore 再加探索位。
    private static let controlArm = "control"
    private static let exploreArm = "explore"
    /// 探索位：前 12 张里的第 4 / 8 / 11 位。不放第一张——首屏要稳，探索不是拿打开率赌运气。
    private static let explorationSlots = [3, 7, 10]
    /// 跨启动累计的批次号：两桶轮流上场靠它，不能靠每次启动都归零的 `generation`。
    private static let batchIndexKey = "luma.feed.batchIndex.v1"
    private static let introSkipSeconds: Double = 75
    private static let pageSize = 12

    /// 一天的片单快照：同一天里反复打开首页，看到的是同一批、同一个顺序。
    /// 想换一批走 `reload(force: true)`（抽屉里的「换一批」）。
    private struct FeedSnapshot: Codable {
        struct Clip: Codable {
            var url: String
            var headers: [String: String]
            var isHLS: Bool
            var trustSelfSigned: Bool
            var start: Double
            var end: Double?
        }

        var day: String
        var items: [FeedItem]
        var douban: [String: Clip]
    }

    private init() {
        loadSignals()
        loadExposure()
        loadLastTop()
    }

    // MARK: - 取流

    package func reload(force: Bool = false) async {
        guard !isLoading else {
            // 上一批还在招：等它落地后再对着最新的源清单看一次，别把新源漏掉。
            pendingSourceReload = true
            return
        }
        // 主机刚下发的源（或开关变化）会让启用清单换人：这时手上这批是按旧源招回的，
        // 得重新招一批，否则首页会一直停在老的几个源上。
        let live = MobileSourceStore.shared.sources(for: .networkCinema)
            .filter { $0.isEnabled && MobileCatalogClient.isSupported($0) }
        let liveKey = live.map(\.id.uuidString).joined(separator: ",")
        if !force, !items.isEmpty, liveKey == batchSourceKey { return }
        isLoading = true
        defer {
            isLoading = false
            if pendingSourceReload {
                pendingSourceReload = false
                Task { await self.reload() }
            }
        }
        statusText = nil

        sources = live
        batchSourceKey = liveKey
        guard !sources.isEmpty else {
            items = []
            ranked = []
            statusText = "还没有启用任何在线影院源"
            return
        }

        // 冷启动先用上一批的第一张顶住：封面、标题、站点立刻就有，
        // 正片照常在后台解析；等新一批算完再整批替换。
        if !force, items.isEmpty {
            await preloadWarmStart()
        }
        #if DEBUG
        let batchStarted = Date()
        #endif

        // 每次冷启动都重新召回一批：以前按天固定，同一天打开几次都是同一批。
        // 快照只在「一条候选都拿不到」时兜底，保证断网/源全挂时还能播点东西。
        let pool = await Self.collectCandidates(sources: sources)
        guard !pool.isEmpty else {
            if await restoreSnapshot() {
                generation += 1
                return
            }
            if items.isEmpty { statusText = "这些源暂时没有「短剧」分类" }
            return
        }

        let candidates = Self.stratify(pool)
        let context = CatalogFeedEngine.Context(signals: signals,
                                                continueWatching: continueWatching(),
                                                introSkipSeconds: Self.introSkipSeconds,
                                                performance: performance,
                                                now: Date())
        var ordered = CatalogFeedEngine.rank(candidates, context: context, limit: 120)
        // 最近露面过的降权 + 上一批打头的整组挪到队尾：换批要换脸，不能只是换个顺序。
        ordered = rotateAwayFromLastBatch(applyExposurePenalty(ordered))
        // 分桶：跨启动的批次号轮流上场。control 只吃表现系数，explore 再给没露过面的片子留几个位。
        batchIndex += 1
        defaults.set(batchIndex, forKey: Self.batchIndexKey)
        currentArm = batchIndex.isMultiple(of: 2) ? Self.controlArm : Self.exploreArm
        ordered = injectExploration(into: ordered)
        // 豆瓣预告不挡首屏：先前发布这一批，预告回来之后再往片单里补。
        // 以前这里是 await，豆瓣一次超时 12 秒，暖启动那张得一直顶到它回来。
        ranked = ordered
        cursor = ""
        hasMore = !ordered.isEmpty
        items = []
        sourceCount = Set(ordered.map(\.sourceID)).count
        await loadMore()
        recordExposure(Array(ordered.prefix(60)))
        saveLastTop(Array(ordered.prefix(12)))
        saveSnapshot()
        // 通知界面：新一批就位了，当前这张不在里面就换到新的第一张。
        generation += 1
        #if DEBUG
        NSLog("[LumaFeed] 新批次就位 %.1fs 首张 %@ arm=%@ 探索 %d",
              Date().timeIntervalSince(batchStarted), items.first?.title ?? "-",
              currentArm, explorationCount)
        logMetrics()
        #endif
        attachTrailersInBackground()
    }

    /// 豆瓣预告在后台补插：首屏不等它，回来多少补多少。
    private func attachTrailersInBackground() {
        trailerTask?.cancel()
        let base = ranked
        trailerTask = Task { [weak self] in
            guard let self else { return }
            let trailers = await self.doubanTrailers(after: base)
            guard !Task.isCancelled, !trailers.isEmpty else { return }
            self.attachTrailers(trailers, base: base)
        }
    }

    /// 预告只往已经发出去的那一页里补，不重排用户正在看的位置。
    private func attachTrailers(_ trailers: [FeedItem], base: [FeedItem]) {
        // 中途又换过批：这一批的预告已经过时，丢掉。
        guard ranked.first?.id == base.first?.id else { return }
        ranked = Self.interleave(base, trailers: trailers)
        var pending = Array(trailers.prefix(4))
        var merged: [FeedItem] = []
        for (index, item) in items.enumerated() {
            merged.append(item)
            if (index + 1) % 4 == 0, !pending.isEmpty { merged.append(pending.removeFirst()) }
        }
        merged.append(contentsOf: pending)
        items = merged
        saveSnapshot()
    }

    #if DEBUG
    /// 指标看板（仅调试）：整表完播率 / 平均观看比例，以及两个实验桶的对比。
    private func logMetrics() {
        let rows = performance.values
        let starts = rows.reduce(0) { $0 + $1.starts }
        let finishes = rows.reduce(0) { $0 + $1.finishes }
        let watch = rows.reduce(0.0) { $0 + $1.watchRatioSum }
        NSLog("[LumaFeed] 表现 %d 部 开播 %d 完播 %.0f%% 平均观看 %.0f%%",
              rows.count, starts,
              starts > 0 ? Double(finishes) / Double(starts) * 100 : 0,
              starts > 0 ? watch / Double(starts) * 100 : 0)
        for (arm, entry) in FeedExperimentStore.shared.all.sorted(by: { $0.key < $1.key }) {
            NSLog("[LumaFeed] 实验 %@ 曝光 %d 开播 %d 完播 %.0f%% 平均观看 %.0f%%%@",
                  arm, entry.impressions, entry.starts,
                  entry.completionRate * 100, entry.averageWatchRatio * 100,
                  entry.isReady ? "" : "（样本不足）")
        }
    }
    #endif

    /// 从上一批的快照里只取第一张，先把首屏顶住。
    /// 不碰 `ranked` 的其余部分：新一批算完会整批替换，旧批次不参与续页。
    private func preloadWarmStart() async {
        guard let data = await MobileCache.read(.catalog, key: Self.snapshotKey),
              let snapshot = try? JSONDecoder().decode(FeedSnapshot.self, from: data),
              !snapshot.items.isEmpty else { return }
        let alive = Set(sources.map { $0.id.uuidString })
        guard let first = snapshot.items.first(where: {
            alive.contains($0.sourceID) || $0.sourceID == "douban"
        }) else { return }
        doubanPlayback = snapshot.douban.compactMapValues { clip in
            guard let url = URL(string: clip.url) else { return nil }
            return MobileFeedPlayback(url: url,
                                      headers: clip.headers,
                                      isHLS: clip.isHLS,
                                      trustSelfSigned: clip.trustSelfSigned,
                                      startSeconds: clip.start,
                                      endSeconds: clip.end)
        }
        items = [first]
        ranked = [first]
        cursor = ""
        hasMore = false
        sourceCount = 1
        #if DEBUG
        NSLog("[LumaFeed] 暖启动顶住 %@", first.title)
        #endif
    }

    package func loadMore() async {
        guard hasMore, !isLoadingMore, !ranked.isEmpty else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        let page = CatalogFeedEngine.page(items: ranked,
                                          cursor: cursor,
                                          limit: Self.pageSize,
                                          perDrama: 2)
        cursor = page.cursor
        hasMore = page.hasMore
        let known = Set(items.map(\.id))
        let fresh = page.items.filter { !known.contains($0.id) }
        markExposed(fresh)
        items.append(contentsOf: fresh)
    }

    /// 滑到倒数第三张就补下一页：不等到最后一张才转圈。
    package func loadMoreIfNeeded(currentID: String?) async {
        guard let currentID,
              let index = items.firstIndex(where: { $0.id == currentID }),
              index >= items.count - 3 else { return }
        await loadMore()
    }

    // MARK: - 当日快照

    private static func dayKey(_ date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// 读回上一次的片单兜底：召回和排序都是实时的，只有「这一批是什么」落到盘上。
    /// 不再要求同一天——它只在新召回失败时用，跨天也比空屏强。
    private func restoreSnapshot() async -> Bool {
        guard let data = await MobileCache.read(.catalog, key: Self.snapshotKey),
              let snapshot = try? JSONDecoder().decode(FeedSnapshot.self, from: data),
              !snapshot.items.isEmpty else { return false }
        // 源被删掉之后，快照里那几张卡已经播不了：直接丢掉。
        let alive = Set(sources.map { $0.id.uuidString })
        let kept = snapshot.items.filter { alive.contains($0.sourceID) || $0.sourceID == "douban" }
        guard !kept.isEmpty else { return false }
        ranked = kept
        doubanPlayback = snapshot.douban.compactMapValues { clip in
            guard let url = URL(string: clip.url) else { return nil }
            return MobileFeedPlayback(url: url,
                                      headers: clip.headers,
                                      isHLS: clip.isHLS,
                                      trustSelfSigned: clip.trustSelfSigned,
                                      startSeconds: clip.start,
                                      endSeconds: clip.end)
        }
        cursor = ""
        hasMore = true
        items = []
        sourceCount = Set(kept.map(\.sourceID)).count
        await loadMore()
        return !items.isEmpty
    }

    private func saveSnapshot() {
        let douban = doubanPlayback.mapValues { clip in
            FeedSnapshot.Clip(url: clip.url.absoluteString,
                              headers: clip.headers,
                              isHLS: clip.isHLS,
                              trustSelfSigned: clip.trustSelfSigned,
                              start: clip.startSeconds,
                              end: clip.endSeconds)
        }
        let snapshot = FeedSnapshot(day: Self.dayKey(), items: ranked, douban: douban)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        MobileCache.writeSoon(.catalog, key: Self.snapshotKey, data: data)
    }

    // MARK: - 播放地址

    /// 解析某张卡的可播地址；同一条目只取一次详情。
    /// `respectingClip == false` 时给整集（「看正片」用），不做片头偏移。
    package func playback(for item: FeedItem, respectingClip: Bool = true) async -> MobileFeedPlayback? {
        if item.sourceID == "douban" { return doubanPlayback[item.id] }
        guard let source = sources.first(where: { $0.id.uuidString == item.sourceID }) else { return nil }
        let key = "\(item.sourceID)|\(item.itemID)"
        var detail = detailCache[key]
        if detail == nil {
            let probe = CatalogItem(id: item.itemID,
                                    title: item.title,
                                    coverURL: item.coverURL,
                                    remark: item.remark)
            detail = try? await MobileCatalogClient.detail(source, item: probe)
            if let detail { detailCache[key] = detail }
        }
        guard let detail, !detail.episodes.isEmpty else { return nil }
        let episode = detail.episodes.first { $0.index == item.episodeIndex } ?? detail.episodes[0]
        guard let stream = try? await MobileCatalogClient.stream(source, episode: episode) else { return nil }
        guard respectingClip else {
            return MobileFeedPlayback(url: stream.url,
                                      headers: stream.headers,
                                      isHLS: stream.isHLS,
                                      trustSelfSigned: source.allowsInsecureTLS == true,
                                      startSeconds: 0,
                                      endSeconds: nil)
        }
        let start = max(0, item.clip.startSeconds)
        let end = item.clip.durationSeconds > 0 ? start + item.clip.durationSeconds : nil
        return MobileFeedPlayback(url: stream.url,
                                  headers: stream.headers,
                                  isHLS: stream.isHLS,
                                  trustSelfSigned: source.allowsInsecureTLS == true,
                                  startSeconds: start,
                                  endSeconds: end)
    }

    /// 卡片对应的站点：封面取图要按站点解密，界面不能只拿 URL。
    package func source(for item: FeedItem) -> CatalogSource? {
        sources.first { $0.id.uuidString == item.sourceID }
    }

    /// 预取下一条的详情：只算详情，不解析直链（直链短时效，提前拿没意义）。
    package func prefetchDetail(for item: FeedItem) {
        guard item.sourceID != "douban" else { return }
        let key = "\(item.sourceID)|\(item.itemID)"
        guard detailCache[key] == nil,
              let source = sources.first(where: { $0.id.uuidString == item.sourceID }) else { return }
        Task {
            let probe = CatalogItem(id: item.itemID, title: item.title,
                                    coverURL: item.coverURL, remark: item.remark)
            if let detail = try? await MobileCatalogClient.detail(source, item: probe) {
                detailCache[key] = detail
            }
        }
    }

    // MARK: - 反馈

    package func record(_ kind: FeedSignalKind, item: FeedItem, watched: Double = 0) {
        // 写进信号的时长只用于算完播率；短剧整集没有固定段长，留空按「秒数」判断。
        let clipDuration = item.clip.durationSeconds > 0 ? item.clip.durationSeconds : nil
        signals.append(FeedSignal(itemID: item.itemID,
                                  sourceID: item.sourceID,
                                  kind: kind,
                                  watchedSeconds: watched,
                                  clipDuration: clipDuration))
        if signals.count > 400 { signals.removeFirst(signals.count - 400) }
        let key = Self.signalKey(item)
        switch kind {
        case .like:
            if liked.contains(key) { liked.remove(key) } else { liked.insert(key) }
        case .favorite:
            if favorites.contains(key) { favorites.remove(key) } else { favorites.insert(key) }
        case .notInterested:
            blocked.insert(key)
        default:
            break
        }
        // 表现表只记次数：曝光 / 开播 / 完播 / 划过。
        FeedPerformanceStore.shared.noteSignal(kind, dramaKey: Self.dramaKey(item))
        FeedExperimentStore.shared.noteSignal(kind, arm: currentArm)
        persistSignals()
        mirrorProgress(kind: kind, item: item, watched: watched)
    }

    /// 记一段观看比例：不是信号，只喂给「流量池」表现表。
    /// 滑走时不管算不算「划过」，都会先记一次，这样 60% 完播这种中间值也留得下来。
    package func recordViewing(item: FeedItem, watched: Double, span: Double) {
        FeedPerformanceStore.shared.noteWatch(dramaKey: Self.dramaKey(item),
                                              watched: watched,
                                              span: span)
        FeedExperimentStore.shared.noteWatch(arm: currentArm, watched: watched, span: span)
    }

    /// 曝光：卡片进了这一页就算露过面，表现表据此判断「试水够不够」。
    private func markExposed(_ list: [FeedItem]) {
        for item in list {
            FeedPerformanceStore.shared.noteImpression(dramaKey: Self.dramaKey(item))
            FeedExperimentStore.shared.noteImpression(arm: currentArm)
        }
    }

    /// 表现表的键：剧键（`id` 去掉最后的集号）。同一部剧换集仍然算一部。
    private static func dramaKey(_ item: FeedItem) -> String {
        guard let bar = item.id.lastIndex(of: "|") else { return item.id }
        return String(item.id[..<bar])
    }

    package func isLiked(_ item: FeedItem) -> Bool { liked.contains(Self.signalKey(item)) }
    package func isFavorited(_ item: FeedItem) -> Bool { favorites.contains(Self.signalKey(item)) }
    package func isBlocked(_ item: FeedItem) -> Bool { blocked.contains(Self.signalKey(item)) }

    /// 把这一张的真实播放位置写进历史：流里看过的每一段都能在「观看足迹」里找回。
    /// `seconds` 是这一段播了多久，加上跳过片头的起点才是整集里的位置。
    package func saveProgress(for item: FeedItem, seconds: Double) {
        guard seconds > 1,
              let sourceID = UUID(uuidString: item.sourceID) else { return }
        MobileProgressStore.shared.save(sourceID: sourceID,
                                        itemID: item.itemID,
                                        episode: item.episodeIndex,
                                        seconds: item.clip.startSeconds + seconds,
                                        duration: 0,
                                        title: item.title,
                                        coverURL: item.coverURL)
    }

    /// 反馈集合的键：源 + 条目（同一部剧换集会算同一条）。
    private static func signalKey(_ item: FeedItem) -> String {
        "\(item.sourceID)|\(item.itemID)"
    }

    /// 把流里的行为折成「续看」：起播先留足迹，播完把进度推到下一集。
    private func mirrorProgress(kind: FeedSignalKind, item: FeedItem, watched: Double) {
        guard let sourceID = UUID(uuidString: item.sourceID) else { return }
        switch kind {
        case .start, .impression:
            MobileProgressStore.shared.recordVisit(sourceID: sourceID,
                                                   itemID: item.itemID,
                                                   episode: item.episodeIndex,
                                                   title: item.title,
                                                   coverURL: item.coverURL)
        case .finish:
            MobileProgressStore.shared.recordVisit(sourceID: sourceID,
                                                   itemID: item.itemID,
                                                   episode: item.episodeIndex + 1,
                                                   title: item.title,
                                                   coverURL: item.coverURL,
                                                   reset: true)
        case .openDetail:
            MobileProgressStore.shared.recordVisit(sourceID: sourceID,
                                                   itemID: item.itemID,
                                                   episode: item.episodeIndex,
                                                   title: item.title,
                                                   coverURL: item.coverURL)
        default:
            break
        }
    }

    // MARK: - 候选

    /// 候选 + 它所属的桶：「源 × 短剧分类 × 新鲜度」。
    /// 分层抽样按桶抽，保证每次开屏既有新片，也不会整屏都来自同一个源。
    private struct BucketCandidate {
        var bucket: String
        var candidate: CatalogFeedEngine.Candidate
    }

    private static func collectCandidates(sources: [CatalogSource]) async -> [BucketCandidate] {
        await withTaskGroup(of: [BucketCandidate].self) { group in
            for source in sources {
                group.addTask { await candidates(in: source) }
            }
            var all: [BucketCandidate] = []
            for await list in group { all.append(contentsOf: list) }
            return all
        }
    }

    /// 单个源的候选：随机挑两个短剧分类、各随机翻一页，再并上站点自带的预告。
    private nonisolated static func candidates(in source: CatalogSource) async -> [BucketCandidate] {
        var tree = await MobileCatalogClient.cachedCategories(source)
        if tree == nil || tree?.isEmpty == true {
            tree = try? await MobileCatalogClient.categories(source)
        }
        var result: [BucketCandidate] = []

        let dramas = shortDramaCategories(in: tree ?? [])
        for category in dramas.shuffled().prefix(2) {
            let items = await randomPage(source: source, category: category)
            for item in items.prefix(30) {
                result.append(BucketCandidate(
                    bucket: "\(source.id.uuidString)|\(category.id)|\(freshnessBucket(item))",
                    candidate: CatalogFeedEngine.Candidate(source: source,
                                                           item: item,
                                                           episodeCount: episodeCount(from: item.remark),
                                                           isShort: true)))
            }
        }

        if let home = try? await MobileCatalogClient.home(source, page: 1) {
            for item in home.items where isTrailer(item) {
                result.append(BucketCandidate(
                    bucket: "\(source.id.uuidString)|trailer|\(freshnessBucket(item))",
                    candidate: CatalogFeedEngine.Candidate(source: source,
                                                           item: item,
                                                           episodeCount: 1,
                                                           isShort: false)))
            }
        }
        return result
    }

    /// 随机翻一页（1…4）；站点页数不够翻空时退回第 1 页，不能因为随机就少一个源。
    private nonisolated static func randomPage(source: CatalogSource,
                                               category: CatalogCategory) async -> [CatalogItem] {
        let page = Int.random(in: 1...4)
        if let data = try? await MobileCatalogClient.category(source,
                                                              category: category,
                                                              sort: .latest,
                                                              page: page),
           !data.items.isEmpty {
            return data.items
        }
        return (try? await MobileCatalogClient.category(source,
                                                        category: category,
                                                        sort: .latest,
                                                        page: 1))?.items ?? []
    }

    /// 分层抽样：每个「源 × 分类 × 新鲜度」桶随机抽 4 条，再交给排序引擎。
    private static func stratify(_ pool: [BucketCandidate],
                                 perBucket: Int = 4) -> [CatalogFeedEngine.Candidate] {
        guard !pool.isEmpty else { return [] }
        var buckets: [String: [BucketCandidate]] = [:]
        for entry in pool { buckets[entry.bucket, default: []].append(entry) }

        var picked: [CatalogFeedEngine.Candidate] = []
        for key in buckets.keys.shuffled() {
            for entry in buckets[key]!.shuffled().prefix(perBucket) {
                picked.append(entry.candidate)
            }
        }
        // 桶太少（一两个源）时，再从全池随机补一点，免得一滑就到底。
        if picked.count < 24 {
            picked += pool.shuffled().prefix(24).map(\.candidate)
        }
        var seen = Set<String>()
        return picked.filter {
            seen.insert("\($0.source.id.uuidString)|\($0.item.id)").inserted
        }
    }

    /// 新鲜度分桶：越新越容易被抽中，但不会整屏都是今天上架的。
    private nonisolated static func freshnessBucket(_ item: CatalogItem) -> String {
        guard let date = item.publishedAt else { return "unknown" }
        let days = Date().timeIntervalSince(date) / 86_400
        if days <= 3 { return "fresh" }
        if days <= 14 { return "recent" }
        return "older"
    }

    /// 扁平分类树里所有「短剧 / 微短剧 / AI短剧」分类，深层的排前面。
    private nonisolated static func shortDramaCategories(in tree: [CatalogCategory]) -> [CatalogCategory] {
        var deep: [CatalogCategory] = []
        var shallow: [CatalogCategory] = []
        func walk(_ categories: [CatalogCategory], depth: Int) {
            for category in categories {
                let title = category.title
                if title.contains("短剧") || title.contains("微短剧") {
                    if depth > 0 { deep.append(category) } else { shallow.append(category) }
                }
                if let children = category.children, !children.isEmpty {
                    walk(children, depth: depth + 1)
                }
            }
        }
        walk(tree, depth: 0)
        return deep + shallow
    }

    /// 从「更新至 24 集 / 全 12 集」里取集数；取不到按 0（电影 / 未知）。
    private nonisolated static func episodeCount(from remark: String) -> Int {
        let pattern = "(\\d+)\\s*集"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: remark, range: NSRange(remark.startIndex..., in: remark)),
              let range = Range(match.range(at: 1), in: remark) else { return 0 }
        return Int(remark[range]) ?? 0
    }

    private nonisolated static func isTrailer(_ item: CatalogItem) -> Bool {
        let text = item.title + " " + item.remark
        return text.contains("预告") || text.contains("花絮") || text.contains("片花")
    }

    // MARK: - 豆瓣预告

    /// 给排在前面的长剧补豆瓣预告：一次最多查 3 部，失败的直接跳过。
    private func doubanTrailers(after items: [FeedItem]) async -> [FeedItem] {
        let targets = items.filter { !$0.isShort }.prefix(3)
        guard !targets.isEmpty else { return [] }
        var result: [FeedItem] = []
        for target in targets {
            let trailers = await DoubanTrailerClient.trailers(title: target.title,
                                                              originalTitle: nil,
                                                              year: nil,
                                                              isTV: target.totalEpisodes > 1)
            guard let trailer = trailers.first else { continue }
            let id = "douban|\(trailer.id)"
            let item = FeedItem(id: id,
                                sourceID: "douban",
                                sourceName: "豆瓣预告",
                                itemID: trailer.id,
                                title: "\(target.title) · \(trailer.title)",
                                coverURL: trailer.coverURL ?? target.coverURL,
                                episodeIndex: 1,
                                episodeTitle: trailer.title,
                                totalEpisodes: 1,
                                remark: trailer.runtime.map { "预告 · \($0)" } ?? "预告",
                                clip: FeedClip(startSeconds: 0, durationSeconds: 0, reason: .trailer),
                                isShort: false,
                                coverage: 1,
                                score: max(40, target.score - 6),
                                updatedAtEpoch: 0)
            doubanPlayback[id] = MobileFeedPlayback(url: trailer.url,
                                                    headers: ["Referer": trailer.referer,
                                                              "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)"],
                                                    isHLS: false,
                                                    trustSelfSigned: false,
                                                    startSeconds: 0,
                                                    endSeconds: nil)
            result.append(item)
        }
        return result
    }

    /// 每 4 张卡后插一条预告，最多 4 条；预告本身不占剧集的曝光配额。
    private static func interleave(_ items: [FeedItem], trailers: [FeedItem]) -> [FeedItem] {
        guard !trailers.isEmpty else { return items }
        var output: [FeedItem] = []
        var pending = Array(trailers.prefix(4))
        for (index, item) in items.enumerated() {
            output.append(item)
            if (index + 1) % 4 == 0, !pending.isEmpty {
                output.append(pending.removeFirst())
            }
        }
        if !pending.isEmpty { output.append(contentsOf: pending) }
        return output
    }

    // MARK: - 续看

    /// 续看表：key 是归一标题键，value 是下一集。
    private func continueWatching() -> [String: Int] {
        var map: [String: Int] = [:]
        for progress in MobileProgressStore.shared.recent(limit: 200) {
            let probe = CatalogItem(id: progress.itemID,
                                    title: progress.title,
                                    coverURL: progress.coverURL,
                                    remark: "")
            let key = CatalogFeedEngine.titleKey(probe)
            let finished = progress.duration > 0 && progress.seconds / progress.duration >= 0.9
            map[key] = progress.episode + (finished ? 1 : 0)
        }
        return map
    }

    // MARK: 曝光去重

    private static func exposureKey(_ item: FeedItem) -> String {
        "\(item.sourceID)|\(item.itemID)"
    }

    /// 最近露过面的降权到 35%：随机换批也不能每次都是同一批。
    private func applyExposurePenalty(_ items: [FeedItem]) -> [FeedItem] {
        guard !exposure.isEmpty else { return items }
        var list = items
        for index in list.indices where exposure[Self.exposureKey(list[index])] != nil {
            list[index].score = Int(Double(list[index].score) * 0.35)
        }
        return list.sorted { $0.score > $1.score }
    }

    private func recordExposure(_ items: [FeedItem]) {
        let now = Date().timeIntervalSince1970
        for item in items { exposure[Self.exposureKey(item)] = now }
        if exposure.count > 200 {
            exposure = Dictionary(uniqueKeysWithValues:
                exposure.sorted { $0.value > $1.value }.prefix(200).map { ($0.key, $0.value) })
        }
        if let data = try? JSONEncoder().encode(exposure) {
            defaults.set(data, forKey: Self.exposureKey)
        }
    }

    private func loadExposure() {
        guard let data = defaults.data(forKey: Self.exposureKey),
              let decoded = try? JSONDecoder().decode([String: Double].self, from: data) else { return }
        exposure = decoded
    }

    /// 上一批的前 12 张整组挪到队尾：池子小的时候也能保证第一张换人。
    private func rotateAwayFromLastBatch(_ items: [FeedItem]) -> [FeedItem] {
        guard !lastTop.isEmpty, items.count > lastTop.count else { return items }
        let tail = items.filter { lastTop.contains(Self.exposureKey($0)) }
        let head = items.filter { !lastTop.contains(Self.exposureKey($0)) }
        return head + tail
    }

    /// 探索配额：前 12 张里留 3 个位置给「曝光最少」的剧。
    /// 排序先按曝光次数从少到多，同曝光再看分数；池子被探完之后自然退化成「轮流试水」。
    /// 不放在第一张，避免首屏被冷门片拖住。
    private func injectExploration(into items: [FeedItem]) -> [FeedItem] {
        explorationCount = 0
        guard currentArm == Self.exploreArm, items.count > Self.pageSize else { return items }
        let headKeys = Set(items.prefix(Self.pageSize).map(\.id))
        let picks = items
            .filter { !headKeys.contains($0.id) }
            .sorted { lhs, rhs in
                let left = performance[Self.dramaKey(lhs)]?.impressions ?? 0
                let right = performance[Self.dramaKey(rhs)]?.impressions ?? 0
                if left != right { return left < right }
                return lhs.score > rhs.score
            }
            .prefix(Self.explorationSlots.count)
        guard !picks.isEmpty else { return items }
        explorationCount = picks.count

        let pickedIDs = Set(picks.map(\.id))
        var merged = items.filter { !pickedIDs.contains($0.id) }
        // 从后往前插：先插靠后的位置，前面插入时不会打乱已经放好的那几张。
        for (offset, pick) in picks.enumerated().reversed() {
            let slot = Self.explorationSlots[offset]
            guard merged.count > slot else { continue }
            merged.insert(pick, at: slot)
        }
        return merged
    }

    private func loadLastTop() {
        lastTop = Set(defaults.stringArray(forKey: Self.lastTopKey) ?? [])
    }

    private func saveLastTop(_ items: [FeedItem]) {
        lastTop = Set(items.map(Self.exposureKey))
        defaults.set(Array(lastTop), forKey: Self.lastTopKey)
    }

    // MARK: 信号落盘

    private func loadSignals() {
        guard let data = defaults.data(forKey: Self.signalsKey),
              let decoded = try? JSONDecoder().decode([FeedSignal].self, from: data) else { return }
        signals = decoded
        for signal in decoded {
            let key = "\(signal.sourceID)|\(signal.itemID)"
            switch signal.kind {
            case .like: liked.insert(key)
            case .favorite: favorites.insert(key)
            case .notInterested: blocked.insert(key)
            default: break
            }
        }
    }

    private func persistSignals() {
        guard let data = try? JSONEncoder().encode(signals) else { return }
        defaults.set(data, forKey: Self.signalsKey)
    }
}
#endif