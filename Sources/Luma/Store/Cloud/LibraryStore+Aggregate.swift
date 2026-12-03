import Foundation
import LumaContentCore
import LumaSourceKit

/// 聚合视角（图片 / 视频）的只读集合：当前图库 + 全部本地存储 / 网络存储的索引合成一份。
///
/// - 图库：当前打开的就是系统「照片」图库时取 `systemPhotos`（快照已载入全量），
///   否则取拾光库自己的 `photos`；两者都已在内存里，不再额外读盘。
/// - 存储：每个挂载从 `cloud_index_assets` 恢复上一次扫描的清单
///   （`loadCloudAlbumSnapshotAndPhotos`），合并后按拍摄时间倒序。
extension LibraryStore {
    // MARK: - 视角切换

    /// 切换视角：先记下旧视角停留的页面，再落到新视角上次停留的页面。
    func switchSidebarLayoutMode(from old: SidebarLayoutMode) {
        if old == .bySource {
            lastSourceSidebarItem = sidebarItem
        } else {
            lastContentSidebarItem = sidebarItem
        }
        let target: SidebarItem
        if sidebarLayoutMode == .byContent {
            target = lastContentSidebarItem.isAggregateScope ? lastContentSidebarItem : .aggregatePhotos(.all)
        } else {
            target = lastSourceSidebarItem.isAggregateScope ? .library : lastSourceSidebarItem
        }
        navigate(to: target)
    }

    /// 进入聚合视角的页面：数据还没载入或输入变了，就在后台重建集合。
    func ensureAggregatePhotosLoadedIfNeeded() {
        guard sidebarLayoutMode == .byContent || isAggregateScope else { return }
        // 当前库是系统「照片」图库时，先把图库本身读起来：平时只在进入系统图库页面时才加载，
        // 聚合视角不经过那些页面，不主动触发的话「图库」这个来源会一直是 0。
        if isNativeContainer, systemPhotos.isEmpty, systemIndex == nil,
           !isLoadingSystemLibrary, let container = LibraryPaths.containerLibraryURL {
            if systemLibraryName == nil {
                systemLibraryName = container.deletingPathExtension().lastPathComponent
            }
            loadSystemLibrary(at: container, informOnFailure: true)
        }
        let key = aggregateLoadKey
        guard !aggregateLoading, key != aggregateLoadedKey else { return }
        Task { [weak self] in
            await self?.loadAggregatePhotos(key: key)
        }
    }

    /// 图库来源在聚合视角里的名字：优先用图库名，拿不到时退回「图库」。
    var aggregateLibraryName: String {
        if let name = systemLibraryName, !name.isEmpty { return name }
        if let path = containerLibraryPath {
            return URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        }
        return "图库"
    }

    /// 当前图库自己的照片（只读快照）：系统「照片」图库用 `systemPhotos`，其余用拾光库。
    var aggregateLibraryPhotos: [PhotoItem] {
        let source = isNativeContainer ? systemPhotos : photos
        return source.filter { $0.deletedAt == nil && !$0.isHidden }
    }

    /// 输入指纹（便宜、不碰数据库）：图库版本 + 挂载清单 + 接入范围 + 索引版本 + 本地标记数量。
    /// 任一变化都会让合并结果过期，侧边栏计数与网格一起刷新。
    var aggregateLoadKey: String {
        var parts: [String] = []
        for mount in cloudMounts {
            parts.append("\(mount.id.uuidString)|\(mount.kind.rawValue)|\(Self.scopeSignature(mount))")
        }
        parts.append(String(isNativeContainer))
        parts.append(String(photos.count))
        parts.append(String(systemPhotos.count))
        parts.append(systemIndexSignature)
        parts.append(String(cloudModel.cloudIndexRevision))
        parts.append(String(cloudModel.revision))
        parts.append(String(cloudFavorites.count))
        parts.append(String(cloudKeywords.count))
        parts.append(String(cloudMarks.count))
        parts.append(String(cloudModel.viewedAt.count))
        return parts.joined(separator: "\u{1F}")
    }

    /// 后台重建聚合集合：图库照片 + 逐个挂载读索引、映射成 `PhotoItem`，最后统一排序。
    func loadAggregatePhotos(key: String) async {
        guard !aggregateLoading else { return }
        aggregateLoading = true
        defer {
            aggregateLoading = false
            // 载入过程中输入又变了（扫描完成、收藏变化）：补一次，避免停在旧集合。
            if aggregateLoadKey != aggregateLoadedKey { ensureAggregatePhotosLoadedIfNeeded() }
        }

        // 图库：系统图库索引模式按页取回全量；否则直接用内存里已有的整库快照。
        var collected: [PhotoItem]
        if let index = systemIndex {
            let query = buildSystemQuery(scope: .all)
            let raw = await Task.detached(priority: .userInitiated) {
                Self.loadSystemIndexPhotos(index, query: query)
            }.value
            collected = raw.map { applySystemOverlay($0) }
        } else {
            collected = aggregateLibraryPhotos
        }
        collected = collected.filter { $0.deletedAt == nil && !$0.isHidden }
        let mounts = cloudMounts
        guard !mounts.isEmpty else {
            collected.sort { $0.capturedAt > $1.capturedAt }
            aggregatePhotos = collected
            aggregateLoadedKey = key
            return
        }
        let meta = metadataStore
        let favorites = cloudFavorites
        let keywords = cloudKeywords
        let marks = cloudMarks
        let viewedAt = cloudModel.viewedAt

        for mount in mounts {
            let signature = Self.scopeSignature(mount)
            let photos = await Task.detached(priority: .userInitiated) { () -> [PhotoItem] in
                LibraryStore.loadCloudAlbumSnapshotAndPhotos(store: meta,
                                                             mount: mount,
                                                             signature: signature,
                                                             favorites: favorites,
                                                             keywords: keywords,
                                                             marks: marks,
                                                             viewedAt: viewedAt)?.1 ?? []
            }.value
            collected.append(contentsOf: photos)
        }
        // 与云网格一致：按拍摄时间倒序（索引里已是倒序，多源合并后再统一排一次）。
        collected.sort { $0.capturedAt > $1.capturedAt }
        aggregatePhotos = collected
        aggregateLoadedKey = key
    }

    // MARK: - 二级计数

    /// 聚合集合的分类计数：一次遍历算完，随集合版本缓存。
    ///
    /// 只统计内容维度（媒体类型、时长、画质、年份、微信场景与归档月），
    /// 不按来源分组——来源视角才需要「按来源 / 相簿」。
    var aggregateCounts: AggregatePhotoCounts {
        let key = "\(aggregateRevision)\u{1F}\(aggregatePhotos.count)"
        if key == aggregateCountsCacheKey, let cached = aggregateCountsCacheValue { return cached }
        var counts = AggregatePhotoCounts()
        var months: [String: Int] = [:]
        for photo in aggregatePhotos where !photo.isHidden {
            let year = Self.aggregateYear(photo.capturedAt)
            if photo.isVideo {
                counts.videoTotal += 1
                counts.videoByYear[year, default: 0] += 1
                for bucket in VideoDurationBucket.allCases where bucket.matches(seconds: photo.duration) {
                    counts.durationBuckets[bucket.rawValue, default: 0] += 1
                }
                for bucket in VideoResolutionBucket.allCases
                where bucket.matches(width: photo.pixelWidth) {
                    counts.resolutionBuckets[bucket.rawValue, default: 0] += 1
                }
            } else {
                counts.photoTotal += 1
                counts.photoByYear[year, default: 0] += 1
            }
            // 媒体类型：一次遍历把所有可判定类型都算完，图片 / 视频共用同一份表。
            for type in MediaTypeKey.allCases where aggregateMatches(photo, mediaType: type) {
                counts.mediaCounts[type.rawValue, default: 0] += 1
            }
            // 微信目录识别出的内容场景（聊天图片 / 朋友圈 / 微信收藏 / 聊天视频）。
            guard let path = photo.cloudPath,
                  let hit = WeChatLocalCatalog.classify(path: path) else { continue }
            if photo.isVideo {
                counts.weChatVideo[hit.source.rawValue, default: 0] += 1
            } else {
                counts.weChatPhoto[hit.source.rawValue, default: 0] += 1
                if hit.source == .chatImages, let month = hit.month {
                    months[month, default: 0] += 1
                }
            }
        }
        // 月份倒序：最新一个月排在最前，与微信目录的归档顺序一致。
        counts.weChatMonths = months
            .sorted { $0.key > $1.key }
            .map { WeChatMonthCount(month: $0.key, count: $0.value) }
        aggregateCountsCacheKey = key
        aggregateCountsCacheValue = counts
        return counts
    }

    /// 年份键：按本机时区取自然年。
    static func aggregateYear(_ date: Date) -> Int {
        Calendar.current.component(.year, from: date)
    }

    /// 某个媒体形态的数量（图片 / 视频共用一份统计）。
    func aggregateMediaCount(_ type: MediaTypeKey) -> Int {
        aggregateCounts.mediaCounts[type.rawValue] ?? 0
    }

    /// 某个拍摄年份的数量。
    func aggregateCount(year: Int, videos: Bool) -> Int {
        let counts = aggregateCounts
        return videos ? (counts.videoByYear[year] ?? 0) : (counts.photoByYear[year] ?? 0)
    }

    func aggregateCount(duration bucket: VideoDurationBucket) -> Int {
        aggregateCounts.durationBuckets[bucket.rawValue] ?? 0
    }

    func aggregateCount(resolution bucket: VideoResolutionBucket) -> Int {
        aggregateCounts.resolutionBuckets[bucket.rawValue] ?? 0
    }

    /// 微信某个内容场景的数量。
    func aggregateCount(weChat source: WeChatLocalSource, videos: Bool) -> Int {
        aggregateCounts.weChatCount(source, videos: videos)
    }

    // MARK: - 当前页面的照片

    /// 聚合页面的照片：按内容轴与二级筛选过滤，再套搜索与排序。
    /// 与 `cloudVisiblePhotos` 同一套口径，只是数据源换成了图库 + 全部挂载的合并集合。
    var aggregateVisiblePhotos: [PhotoItem] {
        guard let axis = sidebarItem.aggregateAxis else { return [] }
        let filter = sidebarItem.aggregateFilter ?? .all
        let key = [
            String(aggregateRevision),
            axis.rawValue,
            String(describing: filter),
            searchText,
            searchScope.rawValue,
            sortKey.rawValue,
            String(sortAscending)
        ].joined(separator: "\u{1F}")
        if key == aggregateVisibleCacheKey { return aggregateVisibleCacheValue }

        var items = aggregatePhotos.filter { !$0.isHidden }
        switch axis {
        case .videos:
            items = items.filter { $0.isVideo }
        case .photos:
            items = items.filter { !$0.isVideo }
        default:
            items = []
        }
        switch filter {
        case .all:
            break
        case .mediaType(let raw):
            guard let key = MediaTypeKey(rawValue: raw) else { return [] }
            items = items.filter { aggregateMatches($0, mediaType: key) }
        case .year(let year):
            items = items.filter { Self.aggregateYear($0.capturedAt) == year }
        case .duration(let raw):
            guard let bucket = VideoDurationBucket(rawValue: raw) else { return [] }
            items = items.filter { bucket.matches(seconds: $0.duration) }
        case .resolution(let raw):
            guard let bucket = VideoResolutionBucket(rawValue: raw) else { return [] }
            items = items.filter { bucket.matches(width: $0.pixelWidth) }
        default:
            items = items.filter { matchesAggregateFilter($0, filter: filter) }
        }
        let query = currentSearchQuery
        if !query.isEmpty {
            let peopleByID = Dictionary(uniqueKeysWithValues: localPeople.map { ($0.id, $0) })
            items = items.filter { matchesSearch($0, query: query, peopleByID: peopleByID) }
        }
        let sorted = sortedByCurrentKey(items)
        aggregateVisibleCacheKey = key
        aggregateVisibleCacheValue = sorted
        return sorted
    }

    /// 二级筛选：媒体类型按文件名 / 元数据判定（网盘没有 PhotoKit 的智能分类）。
    func matchesAggregateFilter(_ photo: PhotoItem, filter: AggregateFilter) -> Bool {
        switch filter {
        case .all:
            return true
        case .mediaType(let raw):
            guard let key = MediaTypeKey(rawValue: raw) else { return false }
            return aggregateMatches(photo, mediaType: key)
        case .scene:
            // 场景识别结果只在当前打开的挂载内存里，跨挂载聚合没有可靠数据，一期不提供该行。
            return false
        case .weChat(let raw):
            guard let path = photo.cloudPath,
                  let hit = WeChatLocalCatalog.classify(path: path) else { return false }
            return hit.source.rawValue == raw
        case .weChatMonth(let month):
            guard let path = photo.cloudPath,
                  let hit = WeChatLocalCatalog.classify(path: path) else { return false }
            return hit.source == .chatImages && hit.month == month
        case .year(let year):
            return Self.aggregateYear(photo.capturedAt) == year
        case .duration(let raw):
            return VideoDurationBucket(rawValue: raw)?.matches(seconds: photo.duration) ?? false
        case .resolution(let raw):
            return VideoResolutionBucket(rawValue: raw)?.matches(width: photo.pixelWidth) ?? false
        }
    }

    /// 媒体类型判定：网盘条目只有文件名与尺寸，按与 `cloudScopeCounts` 相同的规则推断。
    func aggregateMatches(_ photo: PhotoItem, mediaType: MediaTypeKey) -> Bool {
        switch mediaType {
        case .videos:
            return photo.isVideo
        case .screenshots:
            return !photo.isVideo && CloudMediaNaming.looksLikeScreenshot(photo.originalName)
        case .screenRecordings:
            return photo.isVideo && CloudMediaNaming.looksLikeScreenRecording(photo.originalName)
        case .panoramas:
            return !photo.isVideo && CloudMediaNaming.looksLikePanorama(photo.originalName,
                                                                        pixelWidth: photo.pixelWidth,
                                                                        pixelHeight: photo.pixelHeight)
        case .animated:
            return photo.isAnimated || photo.isAnimatedFile
        case .raws:
            return photo.isRAWFile
        default:
            return mediaType.matches(photo)
        }
    }

    /// 系统图库索引模式：取回查询范围内的全部照片。
    /// 在后台线程按块读取，避免一次展开上百万行时把主线程与内存打满。
    nonisolated static func loadSystemIndexPhotos(_ index: SystemIndex,
                                                  query: SystemQuery) -> [PhotoItem] {
        let ids = index.allIDs(query)
        guard !ids.isEmpty else { return [] }
        let chunkSize = 2_000
        var result: [PhotoItem] = []
        result.reserveCapacity(ids.count)
        var start = 0
        while start < ids.count {
            let end = min(start + chunkSize, ids.count)
            result.append(contentsOf: index.photos(ids: Array(ids[start..<end])))
            start = end
        }
        return result
    }

    // MARK: - 单张查询

    /// 聚合集合里的单张照片：查看器 / 选择 / 右键菜单按 id 反查时使用。
    func aggregatePhoto(id: UUID) -> PhotoItem? {
        guard !aggregatePhotos.isEmpty else { return nil }
        guard aggregatePhotos.count > Self.cloudPhotoIndexThreshold else {
            return aggregatePhotos.first { $0.id == id }
        }
        let revision = aggregateRevision
        if let cache = aggregatePhotoIndexCache, cache.revision == revision {
            return cache.index[id]
        }
        var index: [UUID: PhotoItem] = [:]
        index.reserveCapacity(aggregatePhotos.count)
        for item in aggregatePhotos { index[item.id] = item }
        aggregatePhotoIndexCache = (revision, index)
        return index[id]
    }
}

/// 聚合集合的分类计数：侧边栏二级行的数字都取自这里。
///
/// 只有内容维度，没有来源维度：来源视角才按图库 / 挂载 / 根目录分组。
struct AggregatePhotoCounts {
    var photoTotal = 0
    var videoTotal = 0
    /// 媒体形态计数：key 为 `MediaTypeKey.rawValue`（图片与视频共用一份，键本身已区分）。
    var mediaCounts: [String: Int] = [:]
    /// 拍摄年份计数。
    var photoByYear: [Int: Int] = [:]
    var videoByYear: [Int: Int] = [:]
    /// 视频时长 / 画质分档：key 为对应分档的 rawValue。
    var durationBuckets: [String: Int] = [:]
    var resolutionBuckets: [String: Int] = [:]
    /// 微信内容场景计数：key 为 `WeChatLocalSource.rawValue`，图片与视频分开计。
    var weChatPhoto: [String: Int] = [:]
    var weChatVideo: [String: Int] = [:]
    /// 「聊天图片 · 按月」：按月份倒序（目录名 `yyyy-MM`）。
    var weChatMonths: [WeChatMonthCount] = []

    func weChatCount(_ source: WeChatLocalSource, videos: Bool) -> Int {
        (videos ? weChatVideo : weChatPhoto)[source.rawValue] ?? 0
    }

    /// 某个内容轴里的年份，倒序。
    func years(videos: Bool) -> [Int] {
        (videos ? videoByYear : photoByYear).keys.sorted(by: >)
    }
}