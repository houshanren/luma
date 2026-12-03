import AppKit
import Foundation
import LumaCore

/// 网格解码闸门。
///
/// 马赛克墙一屏要出上千个格子，如果每个格子都直接并发读盘解码，IO 会互相抢，
/// 结果是「整墙一起空白 → 过一会儿一起出图」。限流后按格子出现的顺序稳定出图，
/// 首屏几百毫秒内就开始逐块填充，滚动时也始终是「出来一些显示一些」。
/// 并发按核数放宽：外接盘 / SSD 上每格只是一次随机读 + 一次解码，多开几路能明显加快铺满速度。
actor ThumbnailDecodeGate {
    static let shared = ThumbnailDecodeGate(
        limit: max(6, min(14, ProcessInfo.processInfo.activeProcessorCount)),
        startsPerWindow: 8
    )

    /// 32px 微缩略图专用闸门：单张只要几 KB，可以放更多并发来掩盖外接盘的寻道延迟。
    static let tiny = ThumbnailDecodeGate(limit: 32, startsPerWindow: 16)

    /// 滚动预取专用闸门：与可见格子分开排队。
    /// 之前预取不受限地解 100～280 张，外接盘上会把可见格子的读取挤到后面，
    /// 表现就是快速滚动时一片灰、要等一两秒才逐块出图。
    static let prefetch = ThumbnailDecodeGate(limit: 3, startsPerWindow: 4)

    private struct DecodeWaiter {
        let priority: Int
        let distance: CGFloat
        let seq: Int
        let continuation: CheckedContinuation<Void, Never>
    }

    private let limit: Int
    private var available: Int
    private var waiters: [DecodeWaiter] = []
    private var nextSeq = 0

    /// 起始预算：每个 `window` 内最多放行这么多次解码。
    /// 系统「照片」的取图队列按显示帧限量放行（`performRequestsWithAllowedIDs:`），
    /// 目的不是省 CPU，而是避免几十张图在同一帧解码完成、把主线程的图片交接挤成一次卡顿。
    private let startsPerWindow: Int
    private let window: TimeInterval = 1.0 / 120.0
    private var windowStart: TimeInterval = 0
    private var startsInWindow = 0

    init(limit: Int, startsPerWindow: Int) {
        let safeLimit = max(1, limit)
        self.limit = safeLimit
        self.available = safeLimit
        self.startsPerWindow = max(1, startsPerWindow)
    }

    /// 取一个解码槽位。返回 false 表示排队期间已被取消，调用方不要再 `release()`。
    ///
    /// `priority` / `distance` 只影响**排队顺序**：0 是视口内、1 是近带、2 是远带；
    /// 距离是离视口中心多少个格子。对应官方 `PXGThumbnailRequestQueue.sortRequests`
    /// 按目标矩形排序的做法 —— 快速滚动时先出屏幕中间那一片，而不是按视图创建顺序。
    func acquire(priority: Int = 0, distance: CGFloat = 0) async -> Bool {
        while true {
            let now = ProcessInfo.processInfo.systemUptime
            if now - windowStart >= window {
                windowStart = now
                startsInWindow = 0
            }
            if startsInWindow < startsPerWindow {
                startsInWindow += 1
                break
            }
            // 预算用完：等到下一个窗口；期间被取消就直接放弃，不必再占槽位。
            let wait = max(0.0005, window - (now - windowStart))
            do {
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            } catch {
                return false
            }
        }
        if available > 0 {
            available -= 1
            return true
        }
        nextSeq += 1
        await withCheckedContinuation { continuation in
            waiters.append(DecodeWaiter(priority: priority,
                                        distance: distance,
                                        seq: nextSeq,
                                        continuation: continuation))
        }
        return true
    }

    func release() {
        guard !waiters.isEmpty else {
            available = min(limit, available + 1)
            return
        }
        // 槽位直接交给排在最前的等待者（同优先级按距离，再按入队顺序）。
        var best = 0
        for index in waiters.indices.dropFirst() {
            let candidate = waiters[index]
            let current = waiters[best]
            let better = candidate.priority < current.priority
                || (candidate.priority == current.priority
                    && (candidate.distance < current.distance
                        || (candidate.distance == current.distance && candidate.seq < current.seq)))
            if better { best = index }
        }
        waiters.remove(at: best).continuation.resume()
    }
}

/// 缩略图取图的唯一实现：缓存命中、快速层、目标档位解码与取消都在这里，
/// 视图组件与网格单元格共用，避免各处重复写解码顺序。
/// 代码与重构前逐行一致，仅从组件文件里独立出来，由组合根注入给 `LumaUI` 的组件。
@MainActor
enum PhotoThumbnailLoader {
    /// 两档加载的最低目标档位。
    ///
    /// 192px 快速层只在目标档 ≥512 时才有意义：256 / 384 档下先解 192 再解目标，
    /// 等于同一个文件读两遍、解两遍，闸门槽位被占掉一倍，整墙铺满反而更慢。
    /// 系统「照片」对应的是 `_imageSizeSatisfiedByThumbnail:` —— 缩略图够大就不再请求高清。
    private static let twoTierMinBucket = 512

    /// 同一张照片、同一档位只解一次。
    ///
    /// 快速滚动折返时预取和可见格子会同时请求同一张；官方图库的取图队列按
    /// `PXGImageRequestSharedState` 共享同一份请求。这里用一个带令牌的在飞表合并。
    private static var inflightDecodes: [String: (token: UUID, task: Task<NSImage?, Never>)] = [:]
    /// 返回目标档位图像；`onQuick` 会在快速层就绪时先回调（仅 `.grid` 有快速层）。
    /// `itemIndex` 是照片在当前网格里的下标，只用于取图优先级（-1 = 未知）。
    static func load(photo: PhotoItem,
                     purpose: ThumbnailPurpose,
                     itemIndex: Int = -1,
                     store: LibraryStore,
                     onQuick: (NSImage) -> Void = { _ in }) async -> NSImage? {
        // 性能基准只关心「从请求到出图」的端到端时间：快速层与目标档位各记一次。
        let started = CFAbsoluteTimeGetCurrent()
        let kind = purpose.isTwoTier ? "grid" : "cover"
        var recordedQuick = false
        let result = await loadImage(photo: photo, purpose: purpose,
                                     itemIndex: itemIndex, store: store) { quick in
            if !recordedQuick {
                recordedQuick = true
                UIPerformanceMetrics.shared.record(kind: kind, tier: .quick,
                                                   seconds: CFAbsoluteTimeGetCurrent() - started,
                                                   success: true)
            }
            onQuick(quick)
        }
        guard !Task.isCancelled else { return result }
        UIPerformanceMetrics.shared.record(kind: kind, tier: .target,
                                           seconds: CFAbsoluteTimeGetCurrent() - started,
                                           success: result != nil)
        return result
    }

    private static func loadImage(photo: PhotoItem,
                                  purpose: ThumbnailPurpose,
                                  itemIndex: Int,
                                  store: LibraryStore,
                                  onQuick: (NSImage) -> Void) async -> NSImage? {
        // 已刮削的视频优先显示海报 / 背景图，所有网盘与本地库通用。
        if photo.isVideo, let artwork = store.cinemaGridArtwork(for: photo),
           let image = await CinemaArtworkCache.shared.image(for: artwork) {
            return image
        }
        let maxPixel = purpose.maxPixel
        // 网络图集：图片来自站点，直接走图集缓存，不落到网盘缩略图分支。
        if store.catalogGalleryContext(for: photo.id) != nil {
            if purpose.isTwoTier,
               let quick = await store.catalogGalleryThumbnail(for: photo.id) {
                guard !Task.isCancelled else { return nil }
                onQuick(quick)
            }
            return await store.catalogGalleryThumbnail(for: photo.id)
        }
        if photo.isCloud {
            // 云盘两层加载：先读 192px 快速层（纯本地），目标图仍按需走网络。
            if purpose.isTwoTier,
               ImageLoader.pixelBucket(for: maxPixel) >= twoTierMinBucket,
               let quick = await store.cloudQuickThumbnail(for: photo,
                                                           maxPixel: CGFloat(ImageLoader.gridQuickPixel)) {
                guard !Task.isCancelled else { return nil }
                onQuick(quick)
            }
            return await store.cloudThumbnail(for: photo)
        }
        // 本地视频缺封面（导入时尚不支持 MKV）时，用内置 ffmpeg 补一帧。
        if photo.isVideo {
            await ImageLoader.LocalVideoPoster.ensure(for: photo)
        }
        if let cached = ImageLoader.cachedGridImage(for: photo, maxPixel: maxPixel) {
            return cached
        }
        // 原生系统图库：优先由系统「照片」给出缩略图（含预取、iCloud 与共享相簿资源）。
        // 这条路径必须排在本地微缩略图层之前：系统自己维护全量缩略图缓存并支持按窗口预热，
        // 比逐格读盘解码快一个数量级；本地解码只作为它取不到时的兜底。
        if photo.isSystem, store.usesPhotoKitThumbnails {
            let bucket = ImageLoader.pixelBucket(for: maxPixel)
            if purpose.isTwoTier, bucket >= twoTierMinBucket {
                if let quick = await PhotoKitThumbnailProvider.shared.thumbnail(
                    for: photo,
                    maxPixel: ImageLoader.gridQuickPixel,
                    degradedAllowed: true
                ) {
                    guard !Task.isCancelled else { return nil }
                    ImageLoader.storeGridThumbnail(quick, for: photo,
                                                   maxPixel: CGFloat(ImageLoader.gridQuickPixel))
                    onQuick(quick)
                }
            }
            if let image = await PhotoKitThumbnailProvider.shared.thumbnail(for: photo, maxPixel: bucket) {
                guard !Task.isCancelled else { return nil }
                ImageLoader.storeGridThumbnail(image, for: photo, maxPixel: maxPixel)
                return image
            }
            // 系统取不到（该项目不在当前系统照片库等）：继续走本地 derivative / 现场解码。
        }
        // 马赛克档（格子约 ≤ 36pt）走微缩略图层：本地 64px 小图 / 官方 32px THM / 官方 5005 档，
        // 读盘量与解码量都只有原图的百分之一，整墙几乎立刻全部可见。
        if !photo.isCloud, purpose.isTwoTier, maxPixel <= 72,
           let tiny = await decodeTiny(photo: photo, itemIndex: itemIndex) {
            return tiny
        }
        // 快速层只在本地已有 192px 小文件时才走：没有小文件时本来就要完整解码一次主缩略图，
        // 先解一遍 192px 再解一遍目标档位等于把同一个文件读两次、解两次，
        // 外接盘上这两次随机读会直接拖慢整屏出图。
        if purpose.isTwoTier,
           ImageLoader.pixelBucket(for: maxPixel) >= twoTierMinBucket,
           ImageLoader.hasQuickThumbnail(for: photo) {
            if let quick = await decodeGated(photo: photo,
                                             maxPixel: CGFloat(ImageLoader.gridQuickPixel),
                                             itemIndex: itemIndex) {
                guard !Task.isCancelled else { return nil }
                onQuick(quick)
            }
        }
        return await decodeGated(photo: photo, maxPixel: maxPixel, itemIndex: itemIndex)
    }

    /// 走统一闸门解码：可见格子优先（userInitiated）。
    /// 排队期间格子被滚走 / 缩放取消时直接放弃，不浪费一次读盘。
    /// 同一张图同一档位正在解时直接等它的结果，不重复读盘（预取与可见格子经常撞在同一张上）。
    private static func decodeGated(photo: PhotoItem, maxPixel: CGFloat,
                                    itemIndex: Int) async -> NSImage? {
        let key = "\(ImageLoader.pixelBucket(for: maxPixel))|\(photo.cacheKey)"
        if let existing = inflightDecodes[key] {
            return await existing.task.value
        }
        // 优先级在进入排队前算一次：视口每帧都在变，排队时按当时的距离决定先后。
        let viewport = WallViewportState.shared
        let priority = viewport.priority(forIndex: itemIndex)
        let distance = viewport.distance(forIndex: itemIndex)
        let token = UUID()
        let task = Task.detached(priority: .userInitiated) { () -> NSImage? in
            guard await ThumbnailDecodeGate.shared.acquire(priority: priority,
                                                           distance: distance) else { return nil }
            let image = ImageLoader.gridThumbnail(for: photo, maxPixel: maxPixel)
            await ThumbnailDecodeGate.shared.release()
            return image
        }
        inflightDecodes[key] = (token, task)
        let image = await task.value
        if inflightDecodes[key]?.token == token {
            inflightDecodes.removeValue(forKey: key)
        }
        return image
    }

    /// 32px 微缩略图：走更宽的闸门，先让整墙铺满图，再谈清晰度。
    private static func decodeTiny(photo: PhotoItem, itemIndex: Int) async -> NSImage? {
        let viewport = WallViewportState.shared
        guard await ThumbnailDecodeGate.tiny.acquire(priority: viewport.priority(forIndex: itemIndex),
                                                     distance: viewport.distance(forIndex: itemIndex)) else {
            return nil
        }
        guard !Task.isCancelled else {
            await ThumbnailDecodeGate.tiny.release()
            return nil
        }
        let image = await Task.detached(priority: .userInitiated) {
            ImageLoader.tinyThumbnail(for: photo)
        }.value
        await ThumbnailDecodeGate.tiny.release()
        return image
    }
}
