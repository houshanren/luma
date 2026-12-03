import AppKit
import Foundation
import ImageIO
import WidgetKit
import LumaSourceKit

/// 小组件的数据泵：把图库、影院、电视、资源四块内容算好写进快照，再通知 WidgetKit 刷新。
///
/// 小组件进程不碰 `LibraryStore` 与图库数据库，App 侧定时（以及回到前台时）刷新即可。
/// 素材筛选在主线程做（只读数组），降采样与落地放到后台，避免大图库卡住界面。
@MainActor
enum WidgetFeedWriter {
    private struct PosterSeed {
        var id: String
        var title: String
        var subtitle: String
        var badge: String?
        var imageURL: String?
        var source: CatalogSource?
        var progress: Double?
        var sourceName: String?
    }

    private struct TVSeed {
        var id: String
        var channel: String
        var program: String
        var timeRange: String
        var logoURL: String?
        var streamURL: String
        var headers: [String: String]
        var progress: Double?
        var nextProgram: String?
    }

    private struct ResourceSeed {
        var id: String
        var title: String
        var subtitle: String
        var imageURL: String?
        var source: CatalogSource?
        var sourceName: String
        var isNew: Bool
    }

    /// 重建快照并通知小组件刷新。四块都没有内容时直接跳过，避免把上一份好数据盖空。
    @discardableResult
    static func rebuild(store: LibraryStore) -> Bool {
        let photos = snapshotCandidates(from: store)
        let cinemaSeeds = cinemaSeeds(from: store)
        let tvSeeds = tvSeeds(from: store)
        let resourceSeeds = resourceSeeds(from: store)
        let sites = siteActivities(from: store)
        guard !photos.isEmpty || !cinemaSeeds.isEmpty || !tvSeeds.isEmpty || !resourceSeeds.isEmpty else {
            Diagnostics.record("小组件快照：四块内容都为空，跳过")
            return false
        }

        Task.detached(priority: .utility) {
            // 小组件在沙盒里读不到外置盘 / 图库目录，图先降采样成小 JPEG 写进共享目录。
            var images: [String: Data] = [:]
            var cursor = 0
            func keep(_ data: Data?, prefix: String) -> String? {
                guard let data else { return nil }
                cursor += 1
                let name = "\(prefix)-\(cursor).jpg"
                images[name] = data
                return name
            }

            // MARK: 图库

            func imageName(for photo: PhotoItem) -> String? {
                guard let path = thumbnailPath(for: photo),
                      let data = thumbnailJPEG(path: path) else { return nil }
                return keep(data, prefix: "g")
            }

            let memories = MemoryBuilder.build(from: photos, limit: 3).map { memory in
                WidgetFeed.Memory(id: memory.id,
                                  title: memory.title,
                                  subtitle: memory.subtitle,
                                  imagePaths: memory.photos.prefix(4).compactMap(imageName))
            }
            let daily = dailyPicks(from: photos).map { photo in
                WidgetFeed.Card(id: photo.id,
                                title: photo.displayTitle,
                                subtitle: subtitle(for: photo),
                                imagePath: imageName(for: photo))
            }

            // MARK: 影院

            var cinema: [WidgetFeed.CinemaCard] = []
            for seed in cinemaSeeds {
                var imagePath: String?
                if let url = seed.imageURL, !url.isEmpty {
                    imagePath = keep(await posterJPEG(urlString: url, source: seed.source), prefix: "c")
                }
                cinema.append(WidgetFeed.CinemaCard(id: seed.id,
                                                    title: seed.title,
                                                    subtitle: seed.subtitle,
                                                    badge: seed.badge,
                                                    imagePath: imagePath,
                                                    progress: seed.progress,
                                                    sourceName: seed.sourceName))
            }

            // MARK: 电视

            // 直播帧：只抓前 3 个频道，单路最多等 8 秒。
            // 抓不到就退回「台标 + 玻璃卡」，不让一张失败的帧拖住整份快照。
            let frameData = await withTaskGroup(of: (Int, Data?).self) { group -> [Int: Data] in
                for (index, seed) in tvSeeds.prefix(3).enumerated() {
                    group.addTask {
                        (index, await liveFrameJPEG(urlString: seed.streamURL, headers: seed.headers))
                    }
                }
                var frames: [Int: Data] = [:]
                for await (index, data) in group {
                    if let data { frames[index] = data }
                }
                return frames
            }

            var tv: [WidgetFeed.TVRow] = []
            for (index, seed) in tvSeeds.enumerated() {
                var logoPath: String?
                if let url = seed.logoURL, !url.isEmpty {
                    logoPath = keep(await posterJPEG(urlString: url, source: nil), prefix: "t")
                }
                tv.append(WidgetFeed.TVRow(id: seed.id,
                                           channel: seed.channel,
                                           program: seed.program,
                                           timeRange: seed.timeRange,
                                           logoPath: logoPath,
                                           framePath: keep(frameData[index], prefix: "v"),
                                           progress: seed.progress,
                                           nextProgram: seed.nextProgram))
            }

            // MARK: 资源

            var resources: [WidgetFeed.ResourceRow] = []
            for seed in resourceSeeds {
                var imagePath: String?
                if let url = seed.imageURL, !url.isEmpty {
                    imagePath = keep(await posterJPEG(urlString: url, source: seed.source), prefix: "r")
                }
                resources.append(WidgetFeed.ResourceRow(id: seed.id,
                                                        title: seed.title,
                                                        subtitle: seed.subtitle,
                                                        imagePath: imagePath,
                                                        sourceName: seed.sourceName,
                                                        isNew: seed.isNew))
            }

            let feed = WidgetFeed(generatedAt: Date(),
                                  totalCount: photos.count,
                                  memories: memories,
                                  daily: daily,
                                  cinema: cinema,
                                  tv: tv,
                                  resources: resources,
                                  sites: sites,
                                  cinemaUpdatedAt: cinema.isEmpty ? nil : Date(),
                                  tvUpdatedAt: tv.isEmpty ? nil : Date(),
                                  resourcesUpdatedAt: resources.isEmpty ? nil : Date())
            let saved = WidgetFeedStore.save(feed, images: images)
            Diagnostics.record("小组件快照：图库 \(photos.count) / 影院 \(cinema.count) / 电视 \(tv.count) / 资源 \(resources.count) / 图片 \(images.count) / 写入 \(saved ? "成功" : "失败")")
            guard saved else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
        return true
    }

    // MARK: - 图库素材

    /// 取一组「最近照片」做快照素材。
    /// 大图库 / 系统图库的 `photos` 可能只是已加载的窗口甚至为空，
    /// 这里直接按拍摄时间倒序读一页，避免受当前侧边栏页面与筛选影响。
    private static func snapshotCandidates(from store: LibraryStore, limit: Int = 600) -> [PhotoItem] {
        let raw: [PhotoItem]
        if let index = store.systemIndex {
            var query = SystemQuery()
            query.scope = .all
            query.sortKey = .capturedAt
            query.ascending = false
            query.onlyPhotos = true
            raw = index.page(query, offset: 0, limit: limit).map { store.applySystemOverlay($0) }
        } else if let metadataStore = store.metadataStore {
            raw = metadataStore.loadAssets(limit: limit, offset: 0)
        } else {
            raw = store.photos
        }
        let filtered = raw.filter { $0.deletedAt == nil && !$0.isHidden && !$0.isVideo }
        Diagnostics.record("小组件素材：原生=\(store.isNativeContainer) 索引=\(store.systemIndex != nil) 元数据=\(store.metadataStore != nil) photos=\(store.photos.count) 取样=\(raw.count) 可用=\(filtered.count)")
        return filtered
    }

    nonisolated private static func dailyPicks(from photos: [PhotoItem], limit: Int = 6) -> [PhotoItem] {
        let pool = photos.sorted { $0.capturedAt > $1.capturedAt }.prefix(2000)
        guard !pool.isEmpty else { return [] }
        let items = Array(pool)
        let day = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 / 86_400)
        let step = max(1, items.count / limit)
        var picked: [PhotoItem] = []
        var seen = Set<UUID>()
        for index in 0..<limit {
            let offset = (day &* 37 &+ index &* step) % items.count
            let photo = items[offset]
            if seen.insert(photo.id).inserted { picked.append(photo) }
            if picked.count == limit { break }
        }
        var cursor = 0
        while picked.count < limit, cursor < items.count {
            let photo = items[cursor]
            if seen.insert(photo.id).inserted { picked.append(photo) }
            cursor += 1
        }
        return picked
    }

    nonisolated private static func thumbnailPath(for photo: PhotoItem) -> String? {
        let full = LibraryPaths.thumbnailURL(for: photo)
        if FileManager.default.fileExists(atPath: full.path) { return full.path }
        let quick = LibraryPaths.quickThumbnailURL(for: photo)
        return FileManager.default.fileExists(atPath: quick.path) ? quick.path : nil
    }

    nonisolated private static func thumbnailJPEG(path: String, maxPixel: Int = 700) -> Data? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return downsampleJPEG(data, maxPixel: maxPixel)
    }

    nonisolated private static func downsampleJPEG(_ data: Data, maxPixel: Int = 700) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return NSBitmapImageRep(cgImage: image)
            .representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }

    nonisolated private static func subtitle(for photo: PhotoItem) -> String {
        var parts: [String] = []
        if let city = photo.placeCity, !city.isEmpty { parts.append(city) }
        parts.append(DateText.dayFormatter.string(from: photo.capturedAt))
        return parts.joined(separator: " · ")
    }

    // MARK: - 影院

    private static func cinemaSeeds(from store: LibraryStore) -> [PosterSeed] {
        var seeds: [PosterSeed] = []
        var seen = Set<String>()

        func append(_ seed: PosterSeed) {
            let key = TitleNormalizer.matchKey(seed.title)
            guard !key.isEmpty, seen.insert(key).inserted else { return }
            seeds.append(seed)
        }

        // 继续观看：用户最近打开过、还没看完的片子优先。
        let records = store.cinemaProgress.values
            .filter { !$0.isFinished && $0.duration > 0 && PlaybackProgressPolicy.hasPosition($0.position) }
            .sorted { $0.updatedAt > $1.updatedAt }
        for record in records.prefix(4) {
            let entry = store.cinemaEntries[record.photoID]
            append(PosterSeed(id: "continue-\(record.photoID.uuidString)",
                              title: entry?.title ?? record.title,
                              subtitle: record.subtitle ?? entry?.subtitle ?? "继续观看",
                              badge: nil,
                              imageURL: entry?.artworkURL ?? record.artworkURL,
                              source: nil,
                              progress: record.fraction,
                              sourceName: nil))
        }

        // 热播：网络影院当前列表；没进过影院页时退回磁盘快照。
        let model = store.networkCinemaModel
        var items = model.items
        if items.isEmpty {
            items = (NetworkCinemaSnapshotStore.load(tab: .movies)?.items ?? [])
                + (NetworkCinemaSnapshotStore.load(tab: .shows)?.items ?? [])
        }
        for item in items {
            let enrichment = model.enrichment(for: item)
            let title = enrichment?.title ?? item.item.title
            var subtitleParts: [String] = []
            if let year = enrichment?.year { subtitleParts.append(String(year)) }
            if !item.item.remark.isEmpty { subtitleParts.append(item.item.remark) }
            if subtitleParts.isEmpty { subtitleParts.append(item.isTV ? "剧集" : "电影") }
            let rating = enrichment?.rating ?? model.cachedDoubanRating(for: item)
            append(PosterSeed(id: item.id,
                              title: title,
                              subtitle: subtitleParts.joined(separator: " · "),
                              badge: rating.map { String(format: "%.1f", $0) },
                              imageURL: enrichment?.posterURL ?? item.item.coverURL,
                              source: item.source,
                              progress: nil,
                              sourceName: item.source.name))
            if seeds.count >= 8 { break }
        }

        // 影院索引里已刮削的本地片：上面两块都空时兜底，不让组件永远显示空态。
        if seeds.count < 4 {
            let recent = store.cinemaEntries.values
                .sorted { $0.file.capturedAt > $1.file.capturedAt }
                .prefix(8)
            for entry in recent {
                append(PosterSeed(id: "local-\(entry.id.uuidString)",
                                  title: entry.title,
                                  subtitle: entry.subtitle.isEmpty ? "本地影院" : entry.subtitle,
                                  badge: entry.rating.map { String(format: "%.1f", $0) },
                                  imageURL: entry.artworkURL,
                                  source: nil,
                                  progress: nil,
                                  sourceName: nil))
                if seeds.count >= 8 { break }
            }
        }

        return Array(seeds.prefix(8))
    }

    // MARK: - 电视

    private static func tvSeeds(from store: LibraryStore) -> [TVSeed] {
        let model = store.tvModel
        var channels = model.channels
        let epgPrograms: (TVChannel) -> (TVEPGProgram?, TVEPGProgram?) = { channel in
            (model.currentProgram(for: channel), model.nextProgram(for: channel))
        }

        if channels.isEmpty {
            let playlists = TVDatabase.shared.loadPlaylists().filter(\.isEnabled)
            if !playlists.isEmpty {
                var loaded: [TVChannel] = []
                for playlist in playlists {
                    loaded.append(contentsOf: TVDatabase.shared.loadChannels(for: playlist.id))
                }
                channels = loaded
            }
        }

        guard !channels.isEmpty else { return [] }

        var ordered: [TVChannel] = []
        var seen = Set<String>()
        let preferred = model.favoriteIDs + model.recentIDs
        for id in preferred {
            guard let channel = channels.first(where: { $0.id == id }) else { continue }
            if seen.insert(channel.id).inserted { ordered.append(channel) }
        }
        for channel in channels where seen.insert(channel.id).inserted {
            ordered.append(channel)
        }

        let now = Date()
        return ordered.prefix(6).map { channel in
            let pair = epgPrograms(channel)
            let current = pair.0
            let next = pair.1
            let progress: Double? = {
                guard let current, current.end > current.start else { return nil }
                return min(1, max(0, now.timeIntervalSince(current.start) / current.end.timeIntervalSince(current.start)))
            }()
            return TVSeed(id: channel.id,
                          channel: channel.name,
                          program: current?.title ?? "暂无节目单",
                          timeRange: current.map { "\(clock($0.start))-\(clock($0.end))" } ?? "—",
                          logoURL: channel.logoURL,
                          streamURL: channel.streamURL,
                          headers: channel.headers,
                          progress: progress,
                          nextProgram: next?.title)
        }
    }

    nonisolated private static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    // MARK: - 资源

    private static func resourceSeeds(from store: LibraryStore) -> [ResourceSeed] {
        let model = store.catalogModel
        let sevenDaysAgo = Date().addingTimeInterval(-7 * 24 * 3600)
        var seeds: [ResourceSeed] = []
        var seen = Set<String>()

        func append(_ seed: ResourceSeed) {
            guard seen.insert(seed.id).inserted else { return }
            seeds.append(seed)
        }

        let feed = model.galleryFeed
        if !feed.isEmpty {
            for entry in feed.prefix(16) {
                let item = entry.item
                append(ResourceSeed(id: "\(entry.sourceID.uuidString)|\(item.id)",
                                    title: item.title,
                                    subtitle: item.remark.isEmpty ? "刚刚更新" : item.remark,
                                    imageURL: item.coverURL,
                                    source: model.sources.first { $0.id == entry.sourceID },
                                    sourceName: entry.sourceName,
                                    isNew: (item.publishedAt ?? .distantPast) > sevenDaysAgo))
            }
        } else {
            for entry in model.calendarItems.prefix(16) {
                let sourceName = model.sources.first { $0.id == entry.sourceID }?.name ?? "资源站"
                append(ResourceSeed(id: "\(entry.sourceID.uuidString)|\(entry.itemID)",
                                    title: entry.title,
                                    subtitle: entry.remark.isEmpty ? "更新日历" : entry.remark,
                                    imageURL: entry.coverURL,
                                    source: model.sources.first { $0.id == entry.sourceID },
                                    sourceName: sourceName,
                                    isNew: entry.firstSeen > sevenDaysAgo))
            }
        }

        return Array(seeds.prefix(12))
    }

    private static func siteActivities(from store: LibraryStore) -> [WidgetFeed.SiteActivity] {
        let model = store.catalogModel
        let sevenDaysAgo = Date().addingTimeInterval(-7 * 24 * 3600)
        var counts: [UUID: (name: String, count: Int)] = [:]

        for entry in model.galleryFeed {
            guard let date = entry.item.publishedAt, date > sevenDaysAgo else { continue }
            var hit = counts[entry.sourceID] ?? (entry.sourceName, 0)
            hit.count += 1
            counts[entry.sourceID] = hit
        }

        if counts.isEmpty {
            for entry in model.calendarItems where entry.firstSeen > sevenDaysAgo {
                let name = model.sources.first { $0.id == entry.sourceID }?.name ?? "资源站"
                var hit = counts[entry.sourceID] ?? (name, 0)
                hit.count += 1
                counts[entry.sourceID] = hit
            }
        }

        return counts
            .map { WidgetFeed.SiteActivity(id: $0.key.uuidString,
                                           name: $0.value.name,
                                           newCount: $0.value.count) }
            .sorted { $0.newCount > $1.newCount }
            .prefix(6)
            .map { $0 }
    }

    // MARK: - 网络图片

    /// 海报 / 封面 / 台标统一走这里：优先用源自己的取图逻辑（带 Cookie / 解密），
    /// 失败再直连；最后统一降采样，避免把几百 KB 的图原样塞进快照。
    nonisolated private static func posterJPEG(urlString: String, source: CatalogSource?) async -> Data? {
        var data: Data?
        if let source, let provider = CatalogProviders.provider(for: source.kind) {
            data = try? await provider.coverData(source: source, urlString: urlString)
        }
        if data == nil { data = await fetchImageData(urlString) }
        guard let data else { return nil }
        return downsampleJPEG(data, maxPixel: 640)
    }

    nonisolated private static func fetchImageData(_ urlString: String) async -> Data? {
        guard let url = URL(string: urlString) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        request.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        if let scheme = url.scheme, let host = url.host {
            request.setValue("\(scheme)://\(host)/", forHTTPHeaderField: "Referer")
        }
        return try? await URLSession.shared.data(for: request).0
    }

    /// 直播流抓帧：HLS 是持续流，AVAssetImageGenerator 在直播窗口上常常不回调；
    /// 这里直接用 App 内置的 ffmpeg 取一帧，再降采样成小组件尺寸。
    /// 单路 10 秒超时，抓不到就退回台标卡。
    nonisolated private static func liveFrameJPEG(urlString: String,
                                                   headers: [String: String],
                                                   maxPixel: CGFloat = 640) async -> Data? {
        guard !urlString.isEmpty, let ffmpeg = FFmpeg.executable else { return nil }
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-tvframe-\(UUID().uuidString).jpg")

        return await withCheckedContinuation { continuation in
            let gate = FrameGate()
            let process = Process()
            process.executableURL = ffmpeg
            var arguments = ["-y", "-loglevel", "error", "-rw_timeout", "8000000"]
            if !headers.isEmpty {
                let headerText = headers.map { "\($0.key): \($0.value)" }
                    .joined(separator: "\r\n") + "\r\n"
                arguments += ["-headers", headerText]
            }
            arguments += ["-i", urlString,
                          "-frames:v", "1",
                          "-vf", "scale=\(Int(maxPixel)):-2",
                          "-f", "image2", temp.path]
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { _ in
                guard gate.claim() else { return }
                let data = try? Data(contentsOf: temp)
                try? FileManager.default.removeItem(at: temp)
                continuation.resume(returning: data)
            }
            do {
                try process.run()
            } catch {
                try? FileManager.default.removeItem(at: temp)
                continuation.resume(returning: nil)
                return
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 10) {
                guard gate.claim() else { return }
                process.terminate()
                try? FileManager.default.removeItem(at: temp)
                continuation.resume(returning: nil)
            }
        }
    }
}

/// 直播帧可能同时被「成功回调」和「超时」结束，只允许第一个结果恢复 continuation。
private final class FrameGate: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return false }
        finished = true
        return true
    }
}

/// 触发节奏：启动后一次、回到前台一次、之后每 20 分钟一次。
/// 图库变了不需要逐条响应，小组件不是实时视图。
@MainActor
enum WidgetFeedScheduler {
    private static var timer: Timer?
    private static var activationObserver: NSObjectProtocol?
    private static var pending: DispatchWorkItem?

    static func start() {
        guard timer == nil else { return }
        Diagnostics.record("小组件：刷新调度已启动")
        scheduleRebuild(after: 8)
        timer = Timer.scheduledTimer(withTimeInterval: 1200, repeats: true) { _ in
            Task { @MainActor in rebuildNow() }
        }
        timer?.tolerance = 120
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in scheduleRebuild(after: 5) }
        }
    }

    /// 图库加载完成 / 内容变化后调用：合并短时间内的多次请求，只重建最后一次。
    static func scheduleRefresh(after seconds: TimeInterval = 4) {
        scheduleRebuild(after: seconds)
    }

    private static func scheduleRebuild(after seconds: TimeInterval) {
        pending?.cancel()
        let work = DispatchWorkItem {
            Task { @MainActor in rebuildNow() }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private static func rebuildNow() {
        guard let store = LibraryStore.current else {
            Diagnostics.record("小组件快照：LibraryStore.current 为空")
            return
        }
        WidgetFeedWriter.rebuild(store: store)
    }
}