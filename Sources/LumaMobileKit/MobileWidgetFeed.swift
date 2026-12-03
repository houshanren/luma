#if os(iOS)
import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import QuartzCore
import UIKit
import WidgetKit
import LumaDomain

/// iPhone / iPad 侧的小组件快照写入器。
///
/// 数据来自本机相册、主机图库、续看记录、缓存的热播导轨、直播频道与 EPG、资源站首页缓存；
/// 全部在 App 前台时算好写进 App Group，小组件进程只读 JSON。
@MainActor
public enum MobileWidgetFeedScheduler {
    private static weak var model: MobileHostModel?
    private static var timer: Timer?
    private static var pending: DispatchWorkItem?
    private static var lastBuild = Date.distantPast
    private static var isBuilding = false

    /// 进前台 / 冷启动时调一次：延迟几秒等首屏数据落定，再生成快照。
    public static func start(model: MobileHostModel) {
        self.model = model
        schedule(after: 6)
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { _ in
            Task { @MainActor in rebuildNow() }
        }
        timer?.tolerance = 60
    }

    /// 切页签 / 回前台 / 数据变化后调用：合并短时间内的多次请求。
    public static func refresh(model: MobileHostModel, after seconds: TimeInterval = 5) {
        self.model = model
        schedule(after: seconds)
    }

    public static func stop() {
        timer?.invalidate()
        timer = nil
        pending?.cancel()
        pending = nil
    }

    private static func schedule(after seconds: TimeInterval) {
        pending?.cancel()
        let work = DispatchWorkItem {
            Task { @MainActor in rebuildNow() }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private static func rebuildNow() {
        guard let model, !isBuilding else { return }
        let now = Date()
        guard now.timeIntervalSince(lastBuild) > 90 else { return }
        lastBuild = now
        isBuilding = true
        Task { @MainActor in
            let saved = await MobileWidgetFeedWriter.rebuild(model: model)
            // 这一轮没有可写内容（刚启动、图库还没就绪）：不占用 90 秒节流窗口，
            // 等下一次进图库 / 回前台的触发继续尝试。
            if !saved { lastBuild = .distantPast }
            isBuilding = false
        }
    }
}

@MainActor
enum MobileWidgetFeedWriter {
    private struct GalleryItem {
        var id: String
        var title: String
        var subtitle: String
        var date: Date
        var imageName: String?
    }

    private struct PosterSeed {
        var id: String
        var title: String
        var subtitle: String
        var badge: String?
        var imageURL: String
        var source: CatalogSource?
        var progress: Double?
        var sourceName: String?
    }

    private struct ResourceSeed {
        var id: String
        var title: String
        var subtitle: String
        var imageURL: String
        var sourceName: String
        var isNew: Bool
    }

    static func rebuild(model: MobileHostModel) async -> Bool {
        var images: [String: Data] = [:]
        var cursor = 0
        var remoteBudget = 6

        func keep(_ image: UIImage?, prefix: String) -> String? {
            guard let data = image?.jpegData(compressionQuality: 0.82) else { return nil }
            return keepJPEG(data, prefix: prefix)
        }

        /// 已经是 JPEG 字节的（直播帧）直接落盘，不必再解一次图。
        func keepJPEG(_ data: Data?, prefix: String) -> String? {
            guard let data, !data.isEmpty else { return nil }
            cursor += 1
            let name = "\(prefix)-\(cursor).jpg"
            images[name] = data
            return name
        }

        func cachedImage(source: CatalogSource?, urlString: String) async -> UIImage? {
            guard !urlString.isEmpty else { return nil }
            if let source {
                let key = "artwork|\(source.id.uuidString)|\(urlString)"
                if let data = await MobileCache.read(.artworks, key: key),
                   let image = UIImage(data: data) { return image }
            }
            if let data = await MobileCache.read(.artworks, key: "plain|\(urlString)"),
               let image = UIImage(data: data) { return image }
            return nil
        }

        func image(source: CatalogSource?, urlString: String) async -> UIImage? {
            guard !urlString.isEmpty else { return nil }
            if let hit = await cachedImage(source: source, urlString: urlString) { return hit }
            guard remoteBudget > 0 else { return nil }
            remoteBudget -= 1
            if let source {
                return await MobileArtworkCache.shared.image(for: source, urlString: urlString)
            }
            return await MobileArtworkCache.shared.image(forURL: urlString)
        }

        // MARK: 图库

        let localLibrary = MobileLocalLibrary.shared
        let localPhotos = localLibrary.access.canRead
            ? localLibrary.allAssetSnapshots(limit: 160).filter { !$0.isVideo }
            : []
        let hostPhotos = model.assets.filter { !$0.isVideo && $0.isHidden != true }

        var gallery: [GalleryItem] = []
        for asset in localPhotos.prefix(12) {
            let thumb = await localLibrary.thumbnail(for: asset, pixel: 600)
            gallery.append(GalleryItem(id: asset.id,
                                       title: asset.name,
                                       subtitle: dayText(asset.capturedAt),
                                       date: asset.capturedAt,
                                       imageName: keep(thumb, prefix: "g")))
        }
        if gallery.count < 12 {
            let hostID = model.host?.hostID
            for asset in hostPhotos.prefix(12 - gallery.count) {
                var thumb = model.thumbnails[asset.id]
                if thumb == nil, let hostID,
                   let data = await MobileCache.read(.thumbnails,
                                                     key: "\(hostID)|\(asset.id)|320") {
                    thumb = UIImage(data: data)
                }
                let date = Date(timeIntervalSince1970: TimeInterval(asset.capturedAtEpoch))
                gallery.append(GalleryItem(id: "host-\(asset.id)",
                                           title: asset.name,
                                           subtitle: dayText(date),
                                           date: date,
                                           imageName: keep(thumb, prefix: "g")))
            }
        }
        gallery.sort { $0.date > $1.date }

        let memories = memoryCards(from: gallery)
        let daily = dailyCards(from: gallery)

        // MARK: 影院

        var cinemaSeeds: [PosterSeed] = []
        var seenTitles = Set<String>()

        func appendCinema(_ seed: PosterSeed) {
            let key = MobileHotKey.normalize(seed.title)
            guard !key.isEmpty, seenTitles.insert(key).inserted else { return }
            cinemaSeeds.append(seed)
        }

        let progressRecords = MobileProgressStore.shared.recent(limit: 8)
        for record in progressRecords.prefix(4) {
            let source = MobileSourceStore.shared.cinemaSources.first { $0.id == record.sourceID }
            appendCinema(PosterSeed(id: "continue-\(record.key)",
                                    title: record.title,
                                    subtitle: record.episode > 0 ? "第 \(record.episode) 集 · 继续观看" : "继续观看",
                                    badge: nil,
                                    imageURL: record.coverURL,
                                    source: source,
                                    progress: record.fraction > 0 ? record.fraction : nil,
                                    sourceName: source?.name))
        }

        let cinemaSources = MobileSourceStore.shared.cinemaSources.filter(\.isEnabled)
        var rails: [CinemaRail] = []
        for source in cinemaSources.prefix(4) {
            guard let page = await MobileCatalogClient.cachedHome(source, page: 1) else { continue }
            rails.append(CinemaRail(source: source, items: page.items))
        }
        var hot = MobileHotItem.network(rails: rails, limit: 12)
        if hot.isEmpty {
            hot = MobileHotStore.shared.tmdb + MobileHotStore.shared.douban
        }
        for item in hot {
            let parts = [item.subtitle, item.badge.map { "\($0) 分" }].compactMap { $0 }
            appendCinema(PosterSeed(id: item.id,
                                    title: item.title,
                                    subtitle: parts.isEmpty ? (item.isTV == true ? "剧集热播" : "电影热播")
                                                            : parts.joined(separator: " · "),
                                    badge: item.badge,
                                    imageURL: item.posterURL,
                                    source: item.source,
                                    progress: nil,
                                    sourceName: item.source?.name))
            if cinemaSeeds.count >= 8 { break }
        }

        var cinema: [WidgetFeed.CinemaCard] = []
        for seed in cinemaSeeds.prefix(8) {
            let thumb = await image(source: seed.source, urlString: seed.imageURL)
            cinema.append(WidgetFeed.CinemaCard(id: seed.id,
                                                title: seed.title,
                                                subtitle: seed.subtitle,
                                                badge: seed.badge,
                                                imagePath: keep(thumb, prefix: "c"),
                                                progress: seed.progress,
                                                sourceName: seed.sourceName))
        }

        // MARK: 电视

        let playlists = MobileSourceStore.shared.television
        var channels = MobileIPTVClient.cachedMerge(playlists: playlists,
                                                    preferred: MobileSourceStore.shared.preferredPlaylistID)
        if channels.isEmpty {
            channels = playlists.flatMap { MobileIPTVClient.cachedChannels(for: $0) }
        }
        var epg = TVEPGData(programs: [], channelNames: [:])
        let feedURLs = MobileEPG.feedURLs(for: playlists)
        if !feedURLs.isEmpty {
            var feeds: [TVEPGData] = []
            for url in feedURLs {
                if let snapshot = await MobileEPG.cachedSnapshot(urlString: url) {
                    feeds.append(snapshot.data)
                }
            }
            epg = MobileEPG.merge(feeds)
        }

        let reminderChannelIDs = Set(MobileTVReminders.shared.scheduled.map(\.channelID))
        var orderedChannels: [MobileChannel] = []
        var seenChannels = Set<String>()
        for channel in channels where reminderChannelIDs.contains(channel.id) {
            if seenChannels.insert(channel.id).inserted { orderedChannels.append(channel) }
        }
        for channel in channels where seenChannels.insert(channel.id).inserted {
            orderedChannels.append(channel)
        }

        let now = Date()
        let visibleChannels = Array(orderedChannels.prefix(6))

        // 直播帧：前 2 个频道并发抓，单路 8 秒超时；抓不到就退回台标卡。
        // 移动端用 AVPlayerItemVideoOutput 取帧（直播 HLS 上 AVAssetImageGenerator 不回调）。
        let frameData = await withTaskGroup(of: (Int, Data?).self) { group -> [Int: Data] in
            for (index, channel) in visibleChannels.prefix(2).enumerated() {
                group.addTask {
                    (index, await liveFrameJPEG(urlString: channel.tv.streamURL,
                                                headers: channel.tv.headers))
                }
            }
            var frames: [Int: Data] = [:]
            for await (index, data) in group {
                if let data { frames[index] = data }
            }
            return frames
        }

        var tv: [WidgetFeed.TVRow] = []
        for (index, channel) in visibleChannels.enumerated() {
            let programs = MobileEPG.programs(for: channel.tv, in: epg)
            let current = programs.first { $0.start <= now && now < $0.end }
            let next = programs.first { $0.start > now }
            let progress: Double? = {
                guard let current, current.end > current.start else { return nil }
                return min(1, max(0, now.timeIntervalSince(current.start)
                                    / current.end.timeIntervalSince(current.start)))
            }()
            var logoPath: String?
            if let logo = channel.logo, !logo.isEmpty {
                logoPath = keep(await image(source: nil, urlString: logo), prefix: "t")
            }
            tv.append(WidgetFeed.TVRow(id: channel.id,
                                       channel: channel.name,
                                       program: current?.title ?? "暂无节目单",
                                       timeRange: current.map { "\(clock($0.start))-\(clock($0.end))" } ?? "—",
                                       logoPath: logoPath,
                                       framePath: keepJPEG(frameData[index], prefix: "v"),
                                       progress: progress,
                                       nextProgram: next?.title))
        }

        // MARK: 资源

        let resourceSources = MobileSourceStore.shared.catalogSources.filter(\.isEnabled)
        let sevenDaysAgo = Date().addingTimeInterval(-7 * 24 * 3600)
        var resourceSeeds: [ResourceSeed] = []
        var seenResources = Set<String>()
        var siteCounts: [String: (name: String, count: Int)] = [:]

        for source in resourceSources.prefix(5) {
            guard let page = await MobileCatalogClient.cachedHome(source, page: 1) else { continue }
            for item in page.items.prefix(12) {
                let isNew = (item.publishedAt ?? .distantPast) > sevenDaysAgo
                if isNew {
                    var hit = siteCounts[source.name] ?? (source.name, 0)
                    hit.count += 1
                    siteCounts[source.name] = hit
                }
                let key = "\(source.id.uuidString)|\(item.id)"
                guard seenResources.insert(key).inserted else { continue }
                resourceSeeds.append(ResourceSeed(id: key,
                                                  title: item.title,
                                                  subtitle: item.remark.isEmpty ? "刚刚更新" : item.remark,
                                                  imageURL: item.coverURL,
                                                  sourceName: source.name,
                                                  isNew: isNew))
            }
        }
        resourceSeeds.sort {
            // 有「新」标记的排前面，其余保持站点顺序。
            if $0.isNew != $1.isNew { return $0.isNew }
            return false
        }

        var resources: [WidgetFeed.ResourceRow] = []
        for seed in resourceSeeds.prefix(12) {
            let source = resourceSources.first { $0.name == seed.sourceName }
            let thumb = await image(source: source, urlString: seed.imageURL)
            resources.append(WidgetFeed.ResourceRow(id: seed.id,
                                                    title: seed.title,
                                                    subtitle: seed.subtitle,
                                                    imagePath: keep(thumb, prefix: "r"),
                                                    sourceName: seed.sourceName,
                                                    isNew: seed.isNew))
        }

        let sites = siteCounts
            .map { WidgetFeed.SiteActivity(id: $0.key, name: $0.value.name, newCount: $0.value.count) }
            .sorted { $0.newCount > $1.newCount }
            .prefix(6)
            .map { $0 }

        guard !daily.isEmpty || !cinema.isEmpty || !tv.isEmpty || !resources.isEmpty || !sites.isEmpty else {
            return false
        }

        let feed = WidgetFeed(generatedAt: Date(),
                              totalCount: max(localLibrary.total, model.total),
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
        #if DEBUG
        print("小组件快照：图库 \(gallery.count) / 影院 \(cinema.count) / 电视 \(tv.count) / 资源 \(resources.count) / 图片 \(images.count) / 写入 \(saved ? "成功" : "失败")")
        #endif
        if saved {
            WidgetCenter.shared.reloadAllTimelines()
        }
        return saved
    }

    // MARK: - 图库分组

    private static func memoryCards(from gallery: [GalleryItem], limit: Int = 3) -> [WidgetFeed.Memory] {
        let calendar = Calendar.current
        var groups: [String: [GalleryItem]] = [:]
        var order: [String] = []
        for item in gallery {
            let components = calendar.dateComponents([.year, .month], from: item.date)
            let key = "\(components.year ?? 0)-\(components.month ?? 0)"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(item)
        }
        return order.prefix(limit).compactMap { key in
            guard let items = groups[key], let first = items.first else { return nil }
            let components = calendar.dateComponents([.year, .month], from: first.date)
            let month = components.month ?? 0
            return WidgetFeed.Memory(id: "month-\(key)",
                                     title: "\(month) 月的回忆",
                                     subtitle: "\(items.count) 张照片",
                                     imagePaths: items.prefix(4).compactMap(\.imageName))
        }
    }

    private static func dailyCards(from gallery: [GalleryItem], limit: Int = 9) -> [WidgetFeed.Card] {
        guard !gallery.isEmpty else { return [] }
        let day = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 / 86_400)
        let step = max(1, gallery.count / limit)
        var picked: [GalleryItem] = []
        var seen = Set<String>()
        for index in 0..<limit {
            let offset = (day &* 37 &+ index &* step) % gallery.count
            let item = gallery[offset]
            if seen.insert(item.id).inserted { picked.append(item) }
        }
        var cursor = 0
        while picked.count < limit, cursor < gallery.count {
            let item = gallery[cursor]
            if seen.insert(item.id).inserted { picked.append(item) }
            cursor += 1
        }
        return picked.map { item in
            WidgetFeed.Card(id: UUID(),
                            title: item.title,
                            subtitle: item.subtitle,
                            imagePath: item.imageName)
        }
    }

    // MARK: - 文案

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static func dayText(_ date: Date) -> String {
        dayFormatter.string(from: date)
    }

    private static func clock(_ date: Date) -> String {
        clockFormatter.string(from: date)
    }

    /// 从直播流抓一帧：直播 HLS 没有可 seek 的静态时间轴，
/// 用 AVPlayerItemVideoOutput 播一小段、从输出里取第一帧，再降采样。
    /// 单路 8 秒超时；抓不到就让组件退回台标卡。
    private static func liveFrameJPEG(urlString: String,
                                      headers: [String: String],
                                      maxPixel: CGFloat = 640) async -> Data? {
        guard !urlString.isEmpty, let url = URL(string: urlString) else { return nil }
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 1
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        item.add(output)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.volume = 0
        player.automaticallyWaitsToMinimizeStalling = false
        player.play()

        defer {
            player.pause()
            player.replaceCurrentItem(with: nil)
        }

        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            try? await Task.sleep(for: .milliseconds(250))
            let hostTime = CACurrentMediaTime()
            let itemTime = output.itemTime(forHostTime: hostTime)
            guard output.hasNewPixelBuffer(forItemTime: itemTime),
                  let buffer = output.copyPixelBuffer(forItemTime: itemTime,
                                                      itemTimeForDisplay: nil) else { continue }
            let image = CIImage(cvPixelBuffer: buffer)
            let extent = image.extent
            guard extent.width > 0, extent.height > 0 else { continue }
            let scale = min(1, maxPixel / max(extent.width, extent.height))
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let context = CIContext(options: [.useSoftwareRenderer: false])
            guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { continue }
            return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.78)
        }
        return nil
    }
}
#endif