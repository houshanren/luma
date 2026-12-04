#if os(iOS)
import AVFoundation
import LumaDomain
import Photos
import UIKit

/// 本机「照片」App 里的一条：只保留网格要用的字段，原图 / 视频等界面要时再向 PhotoKit 取。
package struct MobileLocalAsset: Identifiable, Hashable {
    package let id: String
    /// 原始文件名：读 PhotoKit 资源列表很贵，先生成占位名，后台解析完再补上。
    package var name: String
    package let capturedAt: Date
    package let pixelWidth: Int
    package let pixelHeight: Int
    package let isVideo: Bool
    package let durationMs: Int
    package let isFavorite: Bool
    /// 系统截图：体检里单独归一类。
    package let isScreenshot: Bool
    /// 有没有拍摄地点：体检「缺地点」与回忆分组用。
    package let hasLocation: Bool
    /// 拍摄坐标：本机「地点」聚合按它分堆（系统相册里没定位的就是 nil）。
    package let latitude: Double?
    package let longitude: Double?
}

/// 「最近删除」里的一条：系统回收站不向第三方开放，
/// 这里只记「在拾光里删掉的」本机照片，缩略图留在本机，方便回看与去照片 App 恢复。
package struct MobileTrashEntry: Identifiable, Codable, Hashable {
    package let id: String
    package let name: String
    package let deletedAt: Date
    package let isVideo: Bool
    package let thumbFileName: String?
}

/// 本机相簿：系统智能相簿 + 用户自建相簿 + 共享相簿。
package struct MobileLocalAlbum: Identifiable, Hashable {
    package enum Kind: String {
        case smart
        case user
        case shared
    }

    package let id: String
    package let title: String
    package let count: Int
    package let kind: Kind
    /// 封面拼图用的前几张（最多 4 张），已经登记进 `MobileLocalLibrary.photos`，可以直接出缩略图。
    package let preview: [MobileLocalAsset]
}

/// 图库网格的一条：主机镜像 + 本机相册合并后的统一视图。
/// 两边 id 都带前缀，收藏 / 多选不会互相串。
package enum MobileLibraryEntry: Identifiable, Hashable {
    case host(HostAssetSummary)
    case local(MobileLocalAsset)

    package var id: String {
        switch self {
        case .host(let value): return "host-" + value.id
        case .local(let value): return "local-" + value.id
        }
    }

    package var capturedAt: Date {
        switch self {
        case .host(let value): return Date(timeIntervalSince1970: TimeInterval(value.capturedAtEpoch))
        case .local(let value): return value.capturedAt
        }
    }

    package var displayName: String {
        switch self {
        case .host(let value): return value.name
        case .local(let value): return value.name
        }
    }

    package var isVideo: Bool {
        switch self {
        case .host(let value): return value.isVideo
        case .local(let value): return value.isVideo
        }
    }

    package var durationMs: Int {
        switch self {
        case .host(let value): return value.durationMs
        case .local(let value): return value.durationMs
        }
    }

    package var pixelWidth: Int {
        switch self {
        case .host(let value): return value.width
        case .local(let value): return value.pixelWidth
        }
    }

    package var pixelHeight: Int {
        switch self {
        case .host(let value): return value.height
        case .local(let value): return value.pixelHeight
        }
    }

    package var hostAsset: HostAssetSummary? {
        if case .host(let value) = self { return value }
        return nil
    }

    package var localAsset: MobileLocalAsset? {
        if case .local(let value) = self { return value }
        return nil
    }
}

/// 本机相册：授权、分页读元数据、缩略图 / 大图 / 视频条目的按需加载。
///
/// 只读权限即可：手机端不直接改系统相册，删除仍然走主机。
@MainActor
@Observable
package final class MobileLocalLibrary {
    package static let shared = MobileLocalLibrary()

    package enum Access: Equatable {
        case unknown
        case denied
        case limited
        case granted

        package var canRead: Bool { self == .granted || self == .limited }
    }

    package private(set) var access: Access = .unknown
    package private(set) var assets: [MobileLocalAsset] = []
    package private(set) var total = 0
    package private(set) var isLoading = false
    package private(set) var loadError: String?
    /// 「相簿」页的系统智能相簿 + 用户相簿。
    package private(set) var albums: [MobileLocalAlbum] = []
    package private(set) var isLoadingAlbums = false
    /// 在拾光里删除的本机照片记录：系统回收站不开放，这里留名称、时间与缩略图。
    package private(set) var trash: [MobileTrashEntry] = []

    private let manager = PHCachingImageManager()
    private var fetchResult: PHFetchResult<PHAsset>?
    private var photos: [String: PHAsset] = [:]
    private var loadedCount = 0
    private let pageSize = 240
    /// 缩略图内存缓存：必须带成本上限，否则几千张 440pt 的图能把内存吃穿。
    private let thumbs = NSCache<NSString, UIImage>()
    /// 查看器大图单独放：一张 2400px 就是二十多兆，不能挤掉整屏缩略图。
    private let fullImages = NSCache<NSString, UIImage>()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    /// 文件名补齐后 +1：图库据此重建一次时间线，列表里才会显示真实文件名。
    package private(set) var namesVersion = 0
    private var requested = false
    private var albumsLoaded = false
    private var collections: [String: PHAssetCollection] = [:]
    private var albumPreview: [String: [MobileLocalAsset]] = [:]
    private var albumFull: [String: [MobileLocalAsset]] = [:]
    /// 全库元数据快照：回忆和体检共用，避免每次进来都重扫。
    private var archiveCache: [MobileLocalAsset]?
    /// 删除记录的缩略图：存在 Application Support/LumaMobile/trash 下。
    private var trashImages: [String: UIImage] = [:]
    private var trashLoaded = false

    private var trashDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LumaMobile", isDirectory: true)
            .appendingPathComponent("trash", isDirectory: true)
    }

    private var trashFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("LumaMobile", isDirectory: true)
            .appendingPathComponent("trash.json")
    }

    private init() {
        // 缩略图按成本算：约 600KB 一张，上限 180MB 足够一整屏来回滑。
        thumbs.countLimit = 600
        thumbs.totalCostLimit = 180 * 1024 * 1024
        fullImages.countLimit = 3
        fullImages.totalCostLimit = 96 * 1024 * 1024
        try? FileManager.default.createDirectory(at: trashDirectory, withIntermediateDirectories: true)
        loadTrash()
    }

    /// 进图库时调一次：没问过就弹系统授权，问过就按当前权限读。
    package func prepare() async {
        guard !requested else { return }
        requested = true
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .notDetermined:
            access = .unknown
            await requestAccess()
        default:
            refreshAccess()
            if access.canRead { fetch(reset: true) }
        }
    }

    package func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        apply(status)
        if access.canRead { fetch(reset: true) }
    }

    package func refreshAccess() {
        apply(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    /// 从系统设置回来后重新对齐权限：刚补选的「部分照片」能立刻出现在网格里。
    package func refreshAccessAndReloadIfNeeded() {
        let before = access
        refreshAccess()
        guard access != before else { return }
        if access.canRead {
            fetch(reset: true)
        } else {
            assets = []
            total = 0
        }
    }

    private func apply(_ status: PHAuthorizationStatus) {
        switch status {
        case .authorized: access = .granted
        case .limited: access = .limited
        case .denied, .restricted: access = .denied
        case .notDetermined: access = .unknown
        @unknown default: access = .denied
        }
    }

    package func reload() {
        refreshAccess()
        guard access.canRead else {
            assets = []
            total = 0
            albums = []
            archiveCache = nil
            return
        }
        archiveCache = nil
        fetch(reset: true)
        loadAlbumsIfNeeded(force: true)
    }

    private func fetch(reset: Bool) {
        isLoading = true
        defer { isLoading = false }
        if reset {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d",
                                            PHAssetMediaType.image.rawValue,
                                            PHAssetMediaType.video.rawValue)
            fetchResult = PHAsset.fetchAssets(with: options)
            total = fetchResult?.count ?? 0
            loadedCount = 0
            photos.removeAll(keepingCapacity: true)
            assets.removeAll(keepingCapacity: true)
        }
        guard let result = fetchResult, loadedCount < result.count else { return }
        let end = min(result.count, loadedCount + pageSize)
        var batch: [MobileLocalAsset] = []
        batch.reserveCapacity(end - loadedCount)
        for index in loadedCount..<end {
            let photo = result.object(at: index)
            photos[photo.localIdentifier] = photo
            batch.append(Self.snapshot(photo))
        }
        loadedCount = end
        assets.append(contentsOf: batch)
        resolveNames(for: batch.map(\.id))
    }

    /// 后台补齐真实文件名：`PHAssetResource` 只在后台线程查，主线程只负责把名字贴回去。
    private func resolveNames(for ids: [String]) {
        guard !ids.isEmpty else { return }
        Task {
            let names: [String: String] = await Task.detached(priority: .utility) {
                let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
                var map: [String: String] = [:]
                map.reserveCapacity(fetched.count)
                fetched.enumerateObjects { asset, _, _ in
                    if let name = PHAssetResource.assetResources(for: asset).first?.originalFilename {
                        map[asset.localIdentifier] = name
                    }
                }
                return map
            }.value
            guard !names.isEmpty else { return }
            var patched = false
            for index in assets.indices {
                if let name = names[assets[index].id] {
                    assets[index].name = name
                    patched = true
                }
            }
            if patched { namesVersion += 1 }
        }
    }

    /// 滚到列表底部再读下一页元数据：几万张的相册也不会一次全塞进内存。
    package func loadMore() {
        guard access.canRead, !isLoading, loadedCount < total else { return }
        fetch(reset: false)
    }

    // MARK: - 相簿

    /// 读本机的智能相簿 / 用户相簿 / 共享相簿，并取出前几张做封面拼图。
    package func loadAlbumsIfNeeded(force: Bool = false) {
        guard access.canRead, !isLoadingAlbums else { return }
        guard force || !albumsLoaded else { return }
        isLoadingAlbums = true
        defer { isLoadingAlbums = false }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        collections.removeAll(keepingCapacity: true)
        albumPreview.removeAll(keepingCapacity: true)
        albumFull.removeAll(keepingCapacity: true)

        var result: [MobileLocalAlbum] = []
        func absorb(_ fetched: PHFetchResult<PHAssetCollection>, kind: MobileLocalAlbum.Kind) {
            fetched.enumerateObjects { collection, _, _ in
                // 「最近删除」是回收站，不该出现在相簿墙里。
                let title = collection.localizedTitle ?? "未命名相簿"
                if title.contains("最近删除") || title.contains("Recently Deleted") { return }
                let members = PHAsset.fetchAssets(in: collection, options: options)
                guard members.count > 0 else { return }
                let previewCount = min(4, members.count)
                var preview: [MobileLocalAsset] = []
                preview.reserveCapacity(previewCount)
                for index in 0..<previewCount {
                    let photo = members.object(at: index)
                    self.photos[photo.localIdentifier] = photo
                    preview.append(Self.snapshot(photo))
                }
                self.collections[collection.localIdentifier] = collection
                self.albumPreview[collection.localIdentifier] = preview
                result.append(MobileLocalAlbum(id: collection.localIdentifier,
                                               title: title,
                                               count: members.count,
                                               kind: kind,
                                               preview: preview))
            }
        }
        absorb(PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .any, options: nil),
               kind: .smart)
        absorb(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil),
               kind: .user)
        absorb(PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumCloudShared, options: nil),
               kind: .shared)

        albums = result
        albumsLoaded = true
    }

    /// 打开某个相簿：按拍摄时间倒序读前 `limit` 张，登记进 photos 后就能直接出缩略图。
    package func assets(in album: MobileLocalAlbum, limit: Int = 2000) -> [MobileLocalAsset] {
        if let cached = albumFull[album.id] { return cached }
        guard access.canRead, let collection = collections[album.id] else {
            return albumPreview[album.id] ?? album.preview
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let members = PHAsset.fetchAssets(in: collection, options: options)
        let end = min(members.count, limit)
        var result: [MobileLocalAsset] = []
        result.reserveCapacity(end)
        for index in 0..<end {
            let photo = members.object(at: index)
            photos[photo.localIdentifier] = photo
            result.append(Self.snapshot(photo))
        }
        albumFull[album.id] = result
        return result
    }

    private static func snapshot(_ asset: PHAsset) -> MobileLocalAsset {
        // 不在这里读 originalFilename：`PHAssetResource.assetResources` 每张都要查一次资源表，
        // 240 张一页在主线程上就是几百毫秒的卡顿。先用占位名，交给 `resolveNames` 后台补齐。
        MobileLocalAsset(id: asset.localIdentifier,
                         name: asset.mediaType == .video ? "本机视频" : "本机照片",
                         capturedAt: asset.creationDate ?? Date(timeIntervalSince1970: 0),
                         pixelWidth: asset.pixelWidth,
                         pixelHeight: asset.pixelHeight,
                         isVideo: asset.mediaType == .video,
                         durationMs: Int(asset.duration * 1000),
                         isFavorite: asset.isFavorite,
                         isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
                         hasLocation: asset.location != nil,
                         latitude: asset.location?.coordinate.latitude,
                         longitude: asset.location?.coordinate.longitude)
    }

    /// 同步读一次内存缓存：格子被回收重建时先直接出图，不再闪一下底色。
    package func cachedThumbnail(for asset: MobileLocalAsset, pixel: CGFloat) -> UIImage? {
        thumbs.object(forKey: "\(asset.id)|\(Int(pixel))" as NSString)
    }

    package func thumbnail(for asset: MobileLocalAsset, pixel: CGFloat) async -> UIImage? {
        guard let photo = photos[asset.id] else { return nil }
        let key = "\(asset.id)|\(Int(pixel))"
        if let hit = thumbs.object(forKey: key as NSString) { return hit }
        if let running = inflight[key] { return await running.value }
        let task = Task<UIImage?, Never> {
            await Self.requestImage(for: photo, pixel: pixel, manager: manager, mode: .aspectFill)
        }
        inflight[key] = task
        let image = await task.value
        inflight[key] = nil
        if let image { store(image, for: key) }
        return image
    }

    private func store(_ image: UIImage, for key: String) {
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        thumbs.setObject(image, forKey: key as NSString, cost: Int(pixels * 4))
    }

    package func fullImage(for asset: MobileLocalAsset) async -> UIImage? {
        guard let photo = photos[asset.id] else { return nil }
        let key = "\(asset.id)|full"
        if let hit = fullImages.object(forKey: key as NSString) { return hit }
        let image = await Self.requestImage(for: photo, pixel: 2400, manager: manager, mode: .aspectFit)
        if let image {
            let pixels = image.size.width * image.scale * image.size.height * image.scale
            fullImages.setObject(image, forKey: key as NSString, cost: Int(pixels * 4))
        }
        return image
    }

    /// 本机视频：先向 PhotoKit 取播放条目，再交给查看器里的 AVPlayer。
    package func playerItem(for asset: MobileLocalAsset) async -> AVPlayerItem? {
        guard let photo = photos[asset.id], photo.mediaType == .video else { return nil }
        return await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            let gate = ResumeGate()
            manager.requestPlayerItem(forVideo: photo, options: options) { item, _ in
                guard gate.claim() else { return }
                continuation.resume(returning: item)
            }
        }
    }

    private static func requestImage(for photo: PHAsset,
                                     pixel: CGFloat,
                                     manager: PHCachingImageManager,
                                     mode: PHImageContentMode) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            // 只收最终质量：`.opportunistic` / `.fastFormat` 会先回一张降级图，
            // 那张图一旦被缓存，格子就会一直糊着（这正是之前缩略图发虚的原因）。
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            let gate = ResumeGate()
            manager.requestImage(for: photo,
                                 targetSize: CGSize(width: pixel, height: pixel),
                                 contentMode: mode,
                                 options: options) { image, info in
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) == true
                guard !degraded, gate.claim() else { return }
                continuation.resume(returning: image)
            }
        }
    }

    // MARK: - 回传：全量扫描与原始资源导出

    /// 按拍摄时间倒序列出资产（只读元数据）。回传扫描用，不受网格分页影响。
    ///
    /// 只取 PHAsset 上的日期与尺寸，不逐条读文件名：几万张库也能秒扫完，
    /// 真正的原始文件名在导出原片时随 `MobileOriginalExport` 带出来。
    package func allAssetSnapshots(limit: Int = 2000) -> [MobileLocalAsset] {
        guard access.canRead else { return [] }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d",
                                        PHAssetMediaType.image.rawValue,
                                        PHAssetMediaType.video.rawValue)
        let result = PHAsset.fetchAssets(with: options)
        let end = min(result.count, limit)
        var list: [MobileLocalAsset] = []
        list.reserveCapacity(end)
        for index in 0..<end {
            let photo = result.object(at: index)
            photos[photo.localIdentifier] = photo
            list.append(Self.scanSnapshot(photo))
        }
        return list
    }

    /// 导出原图 / 原片到临时文件：回传只上传原始资源，编辑副本不参与。
    package func exportOriginal(for asset: MobileLocalAsset) async -> MobileOriginalExport? {
        let photo = photos[asset.id]
            ?? PHAsset.fetchAssets(withLocalIdentifiers: [asset.id], options: nil).firstObject
        guard let photo else { return nil }
        photos[asset.id] = photo

        let resources = PHAssetResource.assetResources(for: photo)
        let wanted: [PHAssetResourceType] = photo.mediaType == .video
            ? [.fullSizeVideo, .video]
            : [.fullSizePhoto, .photo, .alternatePhoto]
        guard let resource = resources.first(where: { wanted.contains($0.type) }) ?? resources.first else {
            return nil
        }
        let filename = resource.originalFilename
        let ext = (filename as NSString).pathExtension.lowercased()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("luma-up-\(UUID().uuidString).\(ext.isEmpty ? "dat" : ext)")

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            let gate = ResumeGate()
            PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
                guard gate.claim() else { return }
                if error == nil {
                    continuation.resume(returning: MobileOriginalExport(url: url, filename: filename))
                } else {
                    try? FileManager.default.removeItem(at: url)
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private static let scanDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    /// 扫描用的轻量快照：不做 `PHAssetResource` 查询，避免几千张资产逐条读文件信息。
    private static func scanSnapshot(_ asset: PHAsset) -> MobileLocalAsset {
        let date = asset.creationDate ?? Date(timeIntervalSince1970: 0)
        return MobileLocalAsset(id: asset.localIdentifier,
                                name: scanDateFormatter.string(from: date),
                                capturedAt: date,
                                pixelWidth: asset.pixelWidth,
                                pixelHeight: asset.pixelHeight,
                                isVideo: asset.mediaType == .video,
                                durationMs: Int(asset.duration * 1000),
                                isFavorite: asset.isFavorite,
                                isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot),
                                hasLocation: asset.location != nil,
                                latitude: asset.location?.coordinate.latitude,
                                longitude: asset.location?.coordinate.longitude)
    }

    /// 全库元数据快照（含日期、尺寸、截图、地点）：回忆导轨与图库体检共用。
    /// 只读 PHAsset 字段，不逐条读文件名；结果缓存到下次刷新图库。
    package func archiveSnapshots(force: Bool = false, limit: Int = 8000) -> [MobileLocalAsset] {
        guard access.canRead else { return [] }
        if !force, let archiveCache { return archiveCache }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d",
                                        PHAssetMediaType.image.rawValue,
                                        PHAssetMediaType.video.rawValue)
        let result = PHAsset.fetchAssets(with: options)
        let end = min(result.count, limit)
        var list: [MobileLocalAsset] = []
        list.reserveCapacity(end)
        for index in 0..<end {
            let photo = result.object(at: index)
            photos[photo.localIdentifier] = photo
            list.append(Self.scanSnapshot(photo))
        }
        archiveCache = list
        return list
    }

    // MARK: - 最近删除（本 App 的删除记录）

    package var trashCount: Int { trash.count }

    package func loadTrashIfNeeded() {
        guard !trashLoaded else { return }
        loadTrash()
    }

    private func loadTrash() {
        trashLoaded = true
        guard let data = try? Data(contentsOf: trashFileURL),
              let decoded = try? JSONDecoder().decode([MobileTrashEntry].self, from: data) else {
            trash = []
            return
        }
        trash = decoded
        pruneExpiredTrash()
    }

    private func saveTrash() {
        guard let data = try? JSONEncoder().encode(trash) else { return }
        try? FileManager.default.createDirectory(
            at: trashFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: trashFileURL, options: .atomic)
    }

    /// 系统只保留 30 天：过期的记录和缩略图一起清掉。
    private func pruneExpiredTrash() {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        let expired = trash.filter { $0.deletedAt < cutoff }
        guard !expired.isEmpty else { return }
        trash.removeAll { $0.deletedAt < cutoff }
        for entry in expired {
            trashImages[entry.id] = nil
            if let name = entry.thumbFileName {
                try? FileManager.default.removeItem(at: trashDirectory.appendingPathComponent(name))
            }
        }
        saveTrash()
    }

    /// 删除本机照片：先留缩略图与名称，再交给 PhotoKit 移入系统「最近删除」。
    /// 主机条目没有删除接口，由调用方过滤掉。
    @discardableResult
    package func deleteLocal(_ targets: [MobileLocalAsset]) async -> Int {
        guard access.canRead, !targets.isEmpty else { return 0 }
        try? FileManager.default.createDirectory(at: trashDirectory, withIntermediateDirectories: true)

        var pending: [MobileTrashEntry] = []
        for asset in targets {
            var thumbName: String?
            if let image = await thumbnail(for: asset, pixel: 280),
               let data = image.jpegData(compressionQuality: 0.72) {
                let name = "\(UUID().uuidString).jpg"
                let url = trashDirectory.appendingPathComponent(name)
                if (try? data.write(to: url)) != nil {
                    thumbName = name
                    trashImages[asset.id] = image
                }
            }
            pending.append(MobileTrashEntry(id: asset.id,
                                            name: asset.name,
                                            deletedAt: Date(),
                                            isVideo: asset.isVideo,
                                            thumbFileName: thumbName))
        }

        let ids = targets.map(\.id)
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var objects: [PHAsset] = []
        fetched.enumerateObjects { photo, _, _ in objects.append(photo) }
        guard !objects.isEmpty else { return 0 }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(objects as NSArray)
            }
        } catch {
            return 0
        }

        trash.insert(contentsOf: pending, at: 0)
        saveTrash()
        let removed = Set(ids)
        assets.removeAll { removed.contains($0.id) }
        total = max(0, total - removed.count)
        for id in removed { photos[id] = nil }
        archiveCache = nil
        return removed.count
    }

    package func trashImage(for entry: MobileTrashEntry) -> UIImage? {
        if let hit = trashImages[entry.id] { return hit }
        guard let name = entry.thumbFileName else { return nil }
        let url = trashDirectory.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        trashImages[entry.id] = image
        return image
    }

    /// 系统的「最近删除」没有恢复 API：把用户送回照片 App 自己恢复。
    package func openPhotosApp() {
        guard let url = URL(string: "photos-redirect://") else { return }
        UIApplication.shared.open(url)
    }

    /// 权限相关按钮：去系统设置（`.limited` 时用户也能在那里补选照片）。
    package func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

/// 回传用的一次原片导出：临时文件 + 系统里的原始文件名（主机据此保留扩展名与名称）。
package struct MobileOriginalExport {
    package let url: URL
    package let filename: String
}

/// PhotoKit 的回调可能来两次（预览 + 高清 / 取消），保证 continuation 只 resume 一次。
private final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    package func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return false }
        done = true
        return true
    }
}
#endif