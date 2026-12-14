import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LumaCore
import LumaUI

/// 图库主内容与底部计数胶囊。

extension GalleryView {
    // MARK: - Content

    @ViewBuilder
    func content(width: CGFloat) -> some View {
        if isUnifiedSearchActive {
            // 全局搜索调度所有已启用来源；模块内搜索只调度当前功能自己的来源。
            SearchResultsPage(query: store.searchText.trimmingCharacters(in: .whitespacesAndNewlines),
                              store: store,
                              catalog: catalog,
                              tv: store.tvModel,
                              scopes: store.searchScope == .module ? moduleSearchScopes : nil) {
                photoContent(width: width)
            }
            // 切换搜索范围 / 模块来源要换一组来源重搜：重建结果页，让 StateObject 按新范围初始化。
            .id(searchPageIdentity)
        } else if showsWindowSearchGrid {
            photoContent(width: width)
        } else {
            switch store.sidebarItem {
            case .assistant:
                // 工作台一般由 RootView 整幅呈现；这里兜住经其它路径回到该页的情况。
                AIWorkspacePageView()
            case .cinema:
                CinemaLibraryView()
            case .videos, .systemVideos:
                VideoHubView()
            case .cloudCinema, .cloudCinemaAll:
                // 网盘影院已收敛成一个聚合影院：锁定来源与否由 Store 的来源选择决定。
                CinemaLibraryView()
            case .collections:
                CollectionsView()
            case .systemCollections:
                SystemCollectionsView()
            case .map, .systemMap:
                PhotoMapView()
            case .places, .systemPlaces:
                PlaceStatisticsView(query: $placesQuery)
            case .duplicates:
                DuplicatesView()
            case .systemDuplicates:
                DuplicatesView(system: true)
            case .health, .systemHealth:
                LibraryHealthView()
            case .ratings, .systemRatings, .flags, .systemFlags,
                 .colorLabels, .systemColorLabels:
                OrganizeStudioView()
            case .allAlbums:
                AlbumsOverviewView()
            case .folder(let id):
                AlbumsOverviewView(folderID: id)
            case .systemFolder(let id):
                SystemFolderOverviewView(folderID: id)
            case .systemAlbums:
                SystemFolderOverviewView()
            case .mediaTypes, .systemMediaTypes:
                MediaTypesOverviewView()
            case .scenes, .systemScenes:
                ScenesOverviewView()
            case .moreItems:
                MoreItemsOverviewView(system: false)
            case .systemMoreItems:
                MoreItemsOverviewView(system: true)
            case .keywords:
                KeywordGalleryView(system: false)
            case .systemKeywords:
                KeywordGalleryView(system: true)
            case .systemImports:
                ImportSessionsOverviewView()
            case .systemLibraries:
                LibraryHubView()
            case .cloudStorages:
                CloudStoragesHubView()
            case .localStorages:
                LocalStoragesHubView()
            case .catalogSources:
                CatalogHubView()
            case .networkCinema:
                NetworkCinemaHubView()
                    .environment(store.networkCinemaModel)
            case .torrents:
                TorrentPage()
            case .atlas:
                AtlasHubView()
            case .people, .systemPeople:
                PeopleView()
            case .revisit, .systemRevisit:
                RevisitView()
            case .catalogSource(let id):
                CatalogChannelView(sourceID: id)
            case .iptv:
                TVHubView()
            case .cloudMount:
                if isCloudGridScope {
                    // 与拾光 / 系统图库同一套网格：分组、排序、筛选、缩放、列表形式与计数胶囊都复用。
                    photoContent(width: width)
                        .task(id: cloudGridPrefetchKey) {
                            guard let task = store.prefetchCloudThumbnails(for: store.visiblePhotos) else { return }
                            await withTaskCancellationHandler {
                                await task.value
                            } onCancel: {
                                task.cancel()
                            }
                        }
                } else if let section = store.cloudOverviewSection {
                    CloudOverviewView(section: section)
                } else {
                    // 网盘专属页面：与拾光 / 系统图库的同名页面共用同一个入口位置。
                    switch store.cloudScope {
                    case .map:
                        PhotoMapView()
                    case .places:
                        PlaceStatisticsView(query: $placesQuery)
                    case .keywords:
                        CloudKeywordGalleryView()
                    case .people:
                        CloudPeopleView()
                    case .duplicates:
                        CloudDuplicatesView()
                    case .health:
                        CloudHealthView()
                    case .revisit:
                        // 与拾光 / 系统图库同一套「值得重看」主体页，数据源切到当前网盘目录。
                        RevisitView()
                    case .ratings:
                        // 与系统图库同一套整理工作台：评分 / 旗标 / 色标只在拾光本地记录。
                        OrganizeStudioView()
                    case .recentlyEdited, .trash, .imports:
                        CloudReadOnlyScopeView(scope: store.cloudScope)
                    default:
                        photoContent(width: width)
                    }
                }
            case .favorites, .systemFavorites:
                if store.favoritesViewMode != .all, store.selectedFavoriteBucket == nil {
                    FavoritesDigestView()
                } else if store.selectedFavoriteBucket != nil {
                    photoContent(width: width)
                        .task(id: store.favoritesDigestToken) {
                            store.loadFavoritesDigestIfNeeded()
                        }
                } else {
                    photoContent(width: width)
                }
            case .aggregatePhotos, .aggregateVideos:
                // 聚合视角：网格、筛选、缩放与查看器全部沿用同一套照片网格，
                // 数据源换成「图库 + 全部存储」的合并集合；索引 / 图库就绪后自动重建。
                photoContent(width: width)
                    .task(id: store.aggregateLoadKey) {
                        store.ensureAggregatePhotosLoadedIfNeeded()
                    }
            default:
                photoContent(width: width)
            }
        }
    }

    /// 普通照片网格：空状态、加载状态与年 / 月总览都在这里。
    @ViewBuilder
    func photoContent(width: CGFloat) -> some View {
        // 年 / 月总览的数据来自分区查询，系统图库的内存窗口此时为空，
        // 不能按 visibleCount 判定为「没有照片」，否则会直接显示空状态。
        let showsTimelineOverview = store.isTimelineScope && store.grouping != .all
        if store.visibleCount == 0, !showsTimelineOverview {
            if store.isCloudScope {
                // 网盘的空态还要承担扫描进度、错误与重新授权入口。
                CloudGridEmptyState()
            } else if store.isAggregateScope, store.aggregateLoading {
                // 聚合视角：首次进入或索引变化后在后台合并各存储，先给加载态而不是「没有照片」。
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在合并各存储的索引…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.isPagedScope, store.isPagedWindowLoading || !store.hasLoadedPagedWindow {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在读取图库…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.isLoadingSystemLibrary, store.isSystemScope {
                // 读取进度统一显示在顶部状态胶囊里，这里留空避免同一句文案出现两遍。
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.isSystemSearchIndexPending {
                // 首次搜索时全文索引还在后台建：不能显示「没有找到照片」，
                // 也不能退回全表 LIKE（137 万行两分钟）。等索引建好会自动刷新结果。
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.large)
                    Text(store.systemSearchIndexProgress.map {
                        "正在建立搜索索引… \(Int(($0 * 100).rounded()))%"
                    } ?? "正在建立搜索索引…")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("首次建立约需几分钟，完成后搜索立即可用，期间不影响浏览图库。")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                EmptyStateView()
            }
        } else if store.isPagedScope, store.loadedWindowPhotos.isEmpty {
            // 分页窗口还没到位（首次进入 / 换页途中 / 一次取页失败）：
            // 不能只留一片虚拟占位，否则整屏空白且没有滚动条；
            // 这里补一个加载态，并主动再要一次窗口。
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("正在读取图库…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                // 首屏窗口由 GalleryView 的 `.task(id: pagedKey)` 负责加载；
                // 这里只做兜底重试：1.5 秒后仍然为空，才认为上一次取页失败。
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled, store.loadedWindowPhotos.isEmpty else { return }
                store.reloadVisibleWindowIfNeeded()
            }
        } else {
            photoGrid(width: width)
        }
    }

    // MARK: - 底部计数胶囊

    /// 网格页在底部居中显示当前范围的照片/视频总数（对齐系统「照片」）。
    /// 选中照片后计数标签仍然保留，方便边选边看范围规模。
    var showsCountPill: Bool {
        (isGridScope || showsWindowSearchGrid) && store.visibleCount > 0
            && !(store.isFavoritesScope && store.favoritesViewMode != .all
                 && store.selectedFavoriteBucket == nil)
    }

    var countPill: some View {
        HStack(spacing: 6) {
            Image(systemName: store.visibleVideoCount > 0 && store.visibleCount == store.visibleVideoCount
                  ? "video" : "photo.stack")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text(countPillText)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .lumaGlassCapsule()
        .animation(settings.motion.overlay, value: countPillText)
        .accessibilityLabel(countPillText)
    }

    var countPillText: String {
        let total = store.visibleCount
        let videos = store.visibleVideoCount
        let photos = total - videos
        var parts: [String] = []
        if photos > 0 { parts.append("\(photos.formatted()) 张照片") }
        if videos > 0 { parts.append("\(videos.formatted()) 个视频") }
        return parts.joined(separator: "、")
    }

    @ViewBuilder
    func photoGrid(width: CGFloat) -> some View {
        if store.isTimelineScope, store.grouping != .all {
            // 年 / 月共用一个滚动视图：换档只换内容，不重建滚动容器（见 TimelineOverviewScroll）。
            TimelineOverviewScroll(width: width)
        } else {
            allPhotosGrid(width: width)
        }
    }

    /// 系统图库超大时按「首屏 1200 张」渐进渲染；索引分页模式由 `loadMoreVisibleWindow` 负责。
    var systemWindowActive: Bool {
        !store.isSystemPagedScope && store.isSystemScope && store.grouping == .all && store.visibleCount > 1_500
    }

    var canLoadMoreSystemWindow: Bool {
        systemWindowActive && systemRenderLimit < store.visibleCount
    }

    /// 范围、筛选、搜索或排序变化时，把系统图库的渲染窗口收回首屏。
    var systemWindowKey: String {
        [String(describing: store.sidebarItem), store.photoFilter.rawValue,
         store.keywordFilter ?? "", store.searchText,
         store.sortKey.rawValue, String(store.sortAscending)]
            .joined(separator: "\u{1F}")
    }

    /// 消费 `store.scrollTargetID`：默认居中，关闭查看器时用最小滚动（已可见就不动）。
    func scrollToRequestedTarget(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let target = store.scrollTargetID else { return }
        let anchor: UnitPoint? = store.scrollTargetMinimal ? nil : .center
        store.scrollTargetMinimal = false
        if animated {
            withAnimation(.snappy(duration: 0.28)) {
                proxy.scrollTo(target, anchor: anchor)
            }
        } else {
            proxy.scrollTo(target, anchor: anchor)
        }
        store.scrollTargetID = nil
    }

    func windowedPhotos(_ photos: [PhotoItem]) -> [PhotoItem] {
        guard systemWindowActive, photos.count > systemRenderLimit else { return photos }
        return Array(photos.prefix(systemRenderLimit))
    }

    /// 自绘图库（S3a）：滚动、布局、命中都由一个 NSScrollView 承担。
    ///
    /// 图库只保留这一条渲染路径：堆叠收起、旧 SwiftUI 网格兜底全部去掉，
    /// 这样滚动/布局/命中永远只有一个坐标系，不存在两套实现互相打架。
    func wallGrid(width: CGFloat, viewport: CGSize) -> some View {
        let orientation: TimelineOrientation = store.timelineShowsNewestAtBottom
            ? .newestAtBottom
            : .newestAtTop
        // 分页范围（图库 / 系统图库）用已加载窗口；相簿、收藏、本地存储、网络存储、
        // 媒体类型、聚合视角这些一次性载入的范围没有分页窗口，直接铺 `visiblePhotos`。
        // 之前无条件取 `loadedWindowPhotos`，这些页面在自绘图库下会算出 0 张 → 整页空白。
        let window = store.isPagedScope ? store.loadedWindowPhotos : store.visiblePhotos
        let layout = timelineLayout(width: width, orientation: orientation, loadedCount: window.count)
        // 直接用窗口的原始顺序：不再经过分段/堆叠收起，
        // 张数与 `timelineLayout` 的 loadedCount 严格一致，占位高度不会算歪。
        let photos = orientation == .newestAtBottom ? Array(window.reversed()) : window
        let metrics = layout.metrics
        let cell = max(8, metrics.rowHeight - 2)
        return PhotoWallView(
            photos: photos,
            indexOffset: 0,
            columns: metrics.columns,
            cellSide: cell,
            spacing: 2,
            cornerRadius: 0,
            maxPixel: cell * 2,
            windowTop: layout.windowTop,
            contentHeight: layout.contentHeight,
            selectedIDs: gridHost.selectedIDs,
            startAtBottom: orientation == .newestAtBottom,
            // 正序网格里窗口不在文档顶部（例如按导入批次分段的会话）：首帧要落在窗口上沿，
            // 否则视野停在窗口外的虚拟占位区，整屏空白。
            initialScrollY: orientation == .newestAtTop && layout.newerCount > 0
                ? layout.windowTop : nil,
            scrollTargetID: store.scrollTargetID,
            scrollTargetMinimal: store.scrollTargetMinimal,
            badgeRevision: store.contentRevision,
            onScroll: { offset, height in
                let vp = max(1, height)
                prefetchVisibleThumbnails(offset: offset, viewport: vp,
                                          width: width, orientation: orientation,
                                          loadedCount: photos.count)
                if orientation == .newestAtBottom {
                    preloadReversePageIfNeeded(offset: offset, viewport: vp, width: width)
                } else {
                    preloadForwardPageIfNeeded(offset: offset, viewport: vp, width: width)
                }
                handleTimelineScroll(offset: offset,
                                     viewport: CGSize(width: width, height: vp),
                                     width: width,
                                     orientation: orientation)
            },
            onClick: { id, flags in
                if flags.contains(.command) || flags.contains(.shift) {
                    gridHost.handleTap(id)
                } else if gridHost.selectedIDs.contains(id), gridHost.selectedIDs.count > 1 {
                    gridHost.setSelectionAnchor(id)
                } else {
                    gridHost.handleTap(id)
                }
            },
            onDoubleClick: { id in
                gridHost.openPhoto(id, gridHost.photoOpenMode)
            },
            onBackgroundClick: {
                gridHost.clearSelection()
            },
            onScrollTargetConsumed: {
                store.scrollTargetMinimal = false
                store.scrollTargetID = nil
            },
            dragIDs: { id in
                gridHost.selectedIDs.contains(id) && !gridHost.selectedIDs.isEmpty
                    ? gridHost.selectedIDs : [id]
            },
            onDrop: { providers, targetID, after in
                gridHost.handleCellDrop(providers, targetID, after)
            },
            onContextMenu: { id, ids in
                guard let photo = store.anyPhoto(id: id) else { return nil }
                return PhotoWallMenu.make(store: store,
                                          selection: selectionModel,
                                          photo: photo,
                                          ids: ids)
            },
            onMarquee: { ids in
                gridHost.setSelectedIDs(ids)
            },
            // 捏合：按住期间墙自己只缩图层，松手才写一次 `thumbSize`；
            // 缩到最小还继续缩就切到月总览，锚点是指针下的照片。
            onPinchEnd: { cell in
                let clamped = min(LibraryStore.thumbSizeRange.upperBound,
                                  max(LibraryStore.thumbSizeRange.lowerBound, Double(cell)))
                if abs(clamped - store.thumbSize) > 0.5 {
                    store.thumbSize = clamped
                }
            },
            onPinchOut: { anchorID in
                store.openMonths(anchoredAt: anchorID)
            },
            // 选中框 / 悬停框用 App 设置里的强调色，和 SwiftUI 网格保持一致。
            accentColor: NSColor(settings.accentColor)
        )
        .id(gridPageIdentity)
    }

    @ViewBuilder
    func allPhotosGrid(width: CGFloat) -> some View {
        if store.thumbnailAspect == .square {
            // 正方形是官方「照片」的网格形态，也是唯一走自绘墙的形态。
            let _ = WallDiagnostics.note("wall used count=\(store.loadedWindowPhotos.count)"
                + " total=\(store.visibleCount)"
                + " newestBottom=\(store.timelineShowsNewestAtBottom)"
                + " paged=\(store.isPagedScope)")
            ScrollViewReader { _ in
                GeometryReader { container in
                    wallGrid(width: width, viewport: container.size)
                }
            }
            // 单元格矩形缓存只服务 SwiftUI 网格的框选；自绘墙不需要逐帧回传。
            .environment(\.photoFrames, frameCache)
        } else {
            // 完整宽高比 / 瀑布流 / 列表是另一种浏览形态（变高度单元格、文字行），
            // 自绘墙只实现等宽正方形，这三种继续用原来的 SwiftUI 网格。
            ScrollViewReader { proxy in
                GeometryReader { container in
                    if store.timelineShowsNewestAtBottom {
                        reversePhotoGrid(width: width, viewport: container.size, proxy: proxy)
                    } else {
                        forwardPhotoGrid(width: width, viewport: container.size, proxy: proxy)
                    }
                }
            }
            .environment(\.photoFrames, frameCache)
        }
    }

    /// 回到「所有照片」后把视野拉回已加载窗口：窗口不在最新一页时，
    /// 下方全是按总数生成的空白占位，停在默认位置会整屏空白。
    func restoreTimelinePosition(_ proxy: ScrollViewProxy) {
        guard needsTimelineRestore else { return }
        // 范围切换后新窗口是异步取回的：旧窗口还在时先不定位，
        // 等 `hasLoadedPagedWindow` 变化后再由调用方补一次。
        if store.isPagedScope, !store.isPagedWindowFresh { return }
        guard let target = store.newestLoadedPhotoID else { return }
        needsTimelineRestore = false
        DispatchQueue.main.async {
            proxy.scrollTo(target, anchor: store.timelineShowsNewestAtBottom ? .bottom : .top)
        }
    }

    /// 时间轴网格的页面身份：范围 / 分组 / 排序 / 过滤变化时重建滚动视图，
    /// 与 macOS 官方「照片」一致，换页后不再沿用上一页的滚动偏移。
    var gridPageIdentity: String {
        [String(describing: store.sidebarItem),
         store.grouping.rawValue,
         store.sortKey.rawValue,
         String(store.sortAscending),
         store.photoFilter.rawValue,
         String(store.timelineShowsNewestAtBottom),
         favoritesPageIdentity,
         cloudPageIdentity]
            .joined(separator: "|")
    }

    /// 收藏页身份：汇总 / 下钻某个分类 / 切回全部是三种不同的内容，
    /// 必须重建滚动视图，否则会沿用上一页的偏移而落在照片区之外（整屏空白）。
    var favoritesPageIdentity: String {
        guard store.isFavoritesScope else { return "" }
        return [store.favoritesViewMode.rawValue,
                store.selectedFavoriteBucket?.id ?? ""].joined(separator: "|")
    }

    /// 网盘页面身份：sidebarItem 始终是 `.cloudMount`，切换范围 / 目录 / 总览必须显式参与身份。
    var cloudPageIdentity: String {
        guard store.isCloudScope else { return "" }
        return [store.currentCloudMountID?.uuidString ?? "",
                store.cloudSelectedFolderPath ?? "",
                String(describing: store.cloudScope),
                store.cloudOverviewSection?.rawValue ?? ""]
            .joined(separator: "|")
    }

    /// 网盘缩略图预取键：范围 / 目录 / 数量变化时重启预取。
    var cloudGridPrefetchKey: String {
        guard store.isCloudScope else { return "" }
        return [cloudPageIdentity,
                String(store.visibleCount / 200)]
            .joined(separator: "|")
    }

    /// 常规方向（最新在上）：分段网格 + 悬浮分段头 + 底部继续加载。
    func forwardPhotoGrid(width: CGFloat, viewport: CGSize, proxy: ScrollViewProxy) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                // 滚动探针：把内容上移量换算成当前可见区域，驱动顶栏日期范围。
                GeometryReader { geo in
                    Color.clear.preference(
                        key: GalleryScrollOffsetKey.self,
                        value: -geo.frame(in: .named(GalleryScrollSpace.name)).minY
                    )
                }
                .frame(height: 0)

                ForEach(store.sections) { section in
                    Section {
                        sectionGrid(photos: windowedPhotos(section.photos), width: width)
                    } header: {
                        if let title = section.title {
                            SectionHeaderView(title: title, count: section.photos.count)
                        }
                    }
                }
                if store.canLoadMoreVisible || canLoadMoreSystemWindow {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在加载更多…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .lumaGlassCapsule(shadow: false)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .onAppear {
                        if store.canLoadMoreVisible {
                            store.loadMoreVisibleWindow()
                        } else if canLoadMoreSystemWindow {
                            systemRenderLimit += 1_200
                        }
                    }
                    // 堆叠视图也会走这条流式加载（系统图库分页同样追加到窗口）：
                    // 监听已加载窗口而不是本地窗口，两种分页模式都能继续取下一页。
                    .onChange(of: store.loadedWindowPhotos.count) { _, _ in
                        store.loadMoreVisibleWindow()
                    }
                    .help("继续加载更多照片")
                }
                Color.clear.frame(height: 76)
            }
            .onPreferenceChange(PhotoFramePreferenceKey.self) { frames in
                frameCache.mergeFrames(frames)
            }
            .onPreferenceChange(GalleryScrollOffsetKey.self) { offset in
                lastScrollOffset = offset
                // macOS 14 没有 onScrollGeometryChange：用滚动探针换算的偏移兜底驱动取页。
                if #unavailable(macOS 15.0) {
                    preloadForwardPageIfNeeded(offset: offset, viewport: viewport.height, width: width)
                    handleTimelineScroll(offset: offset,
                                         viewport: viewport,
                                         width: width,
                                         orientation: .newestAtTop)
                }
            }
            .photoMarqueeSelection(fillHeight: viewport.height)
        }
        .scrollIndicators(.visible)
        .coordinateSpace(name: GalleryScrollSpace.name)
        .defaultScrollAnchor(.top)
        .onAppear {
            if store.scrollTargetID != nil {
                DispatchQueue.main.async {
                    scrollToRequestedTarget(proxy, animated: false)
                }
            } else {
                restoreTimelinePosition(proxy)
            }
        }
        .onChange(of: systemWindowKey) { _, _ in systemRenderLimit = 1_200 }
        .simultaneousGesture(pinchGesture)
        .onChange(of: store.scrollTargetID) { _, target in
            guard target != nil else { return }
            scrollToRequestedTarget(proxy, animated: true)
        }
    }

    /// 正序（最新在上）的分页网格：已加载窗口在上，下面按整库总数留出「更早照片」的等高占位，
    /// 滚动条因此一次覆盖整库；滚到窗口下沿自动取下一页，拖进占位区则按排名重定位窗口。
    func forwardPagedGrid(width: CGFloat, viewport: CGSize, proxy: ScrollViewProxy) -> some View {
        let layout = timelineLayout(width: width, orientation: .newestAtTop)
        // 每段在整页序列里的起始下标：单元格取图时用它把「段内下标」换算成全局下标，
        // 视口中心（publishWallViewport 里按已加载窗口算）才能和格子对上。
        let sectionOffsets = Self.sectionOffsets(store.sections)
        return ScrollView {
            // 与反序时间轴同款非懒容器：整库占位交给 VStack 首帧定高，网格内部仍由 LazyVGrid 懒渲染。
            VStack(alignment: .leading, spacing: 0) {
                // 滚动探针：把内容上移量换算成当前可见区域，驱动顶栏日期范围。
                GeometryReader { geo in
                    Color.clear.preference(
                        key: GalleryScrollOffsetKey.self,
                        value: -geo.frame(in: .named(GalleryScrollSpace.name)).minY
                    )
                }
                .frame(height: 0)

                // 窗口上方（更新）未加载的照片。
                if layout.newerCount > 0 {
                    Color.clear.frame(height: layout.newerHeight)
                }
                ForEach(store.sections) { section in
                    if let title = section.title {
                        SectionHeaderView(title: title, count: section.photos.count)
                    }
                    sectionGrid(photos: section.photos, width: width,
                                indexOffset: sectionOffsets[section.id] ?? 0)
                }
                // 窗口下方（更早）未加载的照片：用等高空白代表，滚动条才反映整库长度。
                if layout.olderCount > 0 {
                    Color.clear.frame(height: layout.olderHeight)
                }
                Color.clear.frame(height: 76)
            }
            .onPreferenceChange(PhotoFramePreferenceKey.self) { frames in
                frameCache.mergeFrames(frames)
            }
            .onPreferenceChange(GalleryScrollOffsetKey.self) { offset in
                lastScrollOffset = offset
            }
            .photoMarqueeSelection(fillHeight: viewport.height)
        }
        .scrollIndicators(.visible)
        .coordinateSpace(name: GalleryScrollSpace.name)
        .defaultScrollAnchor(.top)
        .modifier(TimelineScrollObserver { value in
            lastScrollOffset = value.offset
            // 先补下一屏的缩略图，再决定是否取页：滚动到那里时不会整屏转灰。
            prefetchVisibleThumbnails(offset: value.offset,
                                      viewport: value.viewport,
                                      width: width,
                                      orientation: .newestAtTop)
            // 提前一屏预取下一页：等滚到占位边缘时数据已经到手，不会出现空白停顿。
            preloadForwardPageIfNeeded(offset: value.offset, viewport: value.viewport, width: width)
            handleTimelineScroll(offset: value.offset,
                                 viewport: CGSize(width: width, height: value.viewport),
                                 width: width,
                                 orientation: .newestAtTop)
        })
        .onAppear {
            lastTimelineJumpOffset = -1
            if store.scrollTargetID != nil {
                DispatchQueue.main.async {
                    scrollToRequestedTarget(proxy, animated: false)
                }
            } else {
                restoreTimelinePosition(proxy)
            }
        }
        .onChange(of: store.pagedKey) { _, _ in
            lastTimelineJumpOffset = -1
            timelineJumpTask?.cancel()
        }
        .onChange(of: store.loadedWindowPhotos.count) { _, _ in
            // 换页 / 接续加载完成后占位已重新配平：清掉旧偏移，下一次滚动按新布局重新决策。
            lastTimelineJumpOffset = -1
            restoreTimelinePosition(proxy)
            // 缩放时窗口正忙导致那次补齐被跳过：加载完成后在这里补上。
            store.ensureWindowCoverageForZoom()
        }
        .onChange(of: store.hasLoadedPagedWindow) { _, loaded in
            // 范围切换后新窗口取回：此时才按真实数据把视野锚回时间轴起点。
            guard loaded else { return }
            restoreTimelinePosition(proxy)
        }
        .onChange(of: store.timelineJumpLandingID) { _, target in
            guard let target else { return }
            // 换页后的落位滚动由系统执行，期间不要把它当成用户拖动再次换页。
            suppressTimelineJumpsUntil = Date().timeIntervalSince1970 + 0.6
            DispatchQueue.main.async {
                proxy.scrollTo(target, anchor: .center)
                store.timelineJumpLandingID = nil
            }
        }
        .onChange(of: store.scrollTargetID) { _, target in
            guard target != nil else { return }
            scrollToRequestedTarget(proxy, animated: true)
        }
        .simultaneousGesture(pinchGesture)
    }

    /// 「新照片在底部」：内容按旧 → 新排列，进入即停在最新一屏；上方按未加载数量留虚拟占位，
    /// 滚动条因此代表整库长度（整库超高时按比例压缩，避免超出 macOS 可渲染高度导致整屏空白）。
    /// 向上滚到已加载窗口顶部时接续取更早一页；拖动条拖进占位区时按排名整体重定位窗口。
    func reversePhotoGrid(width: CGFloat, viewport: CGSize, proxy: ScrollViewProxy) -> some View {
        let photos = store.sections.reversed().flatMap { $0.photos.reversed() }
        let layout = timelineLayout(width: width, orientation: .newestAtBottom)
        return ScrollView {
            // 这里必须用非懒容器：外层 LazyVStack 会把「巨大占位 + 网格」一起懒估算，
            // 实测网格内容高度为 0（一张都不渲染）；VStack 让高度在首帧就确定。
            VStack(alignment: .leading, spacing: 0) {
                // 未加载的更早照片：用等高空白代表，滚动条才反映整库长度。
                if layout.olderCount > 0 {
                    Color.clear.frame(height: layout.olderHeight)
                }
                sectionGrid(photos: photos, width: width)
                if layout.newerCount > 0 {
                    Color.clear.frame(height: layout.newerHeight)
                }
                Color.clear.frame(height: 76)
            }
            .onPreferenceChange(PhotoFramePreferenceKey.self) { frames in
                frameCache.mergeFrames(frames)
            }
            .photoMarqueeSelection(fillHeight: viewport.height)
        }
        .scrollIndicators(.visible)
        .coordinateSpace(name: GalleryScrollSpace.name)
        .defaultScrollAnchor(.bottom)
        .onChange(of: store.loadedWindowPhotos.count) { _, _ in
            // 窗口异步加载完成：从年 / 月总览回来时在这里补做一次视野恢复。
            restoreTimelinePosition(proxy)
            guard let anchor = olderLoadAnchor else { return }
            olderLoadAnchor = nil
            // 更早的一页追加后，占位会同步缩小但压缩比例不同：
            // 滚回原来最上面那张，视野里的照片保持不动。
            DispatchQueue.main.async {
                proxy.scrollTo(anchor, anchor: .top)
            }
        }
        .onChange(of: store.hasLoadedPagedWindow) { _, loaded in
            guard loaded else { return }
            restoreTimelinePosition(proxy)
        }
        .modifier(TimelineScrollObserver { value in
            lastScrollOffset = value.offset
            // 打开页面时窗口宽度 / 侧边栏在动画，占位高度会跟着变，滚动位置也会连续跳。
            // 先等一小段时间再开始响应换页，避免把动画过程当成用户拖动。
            // 注意不能要求「此刻仍贴住底部」：用户进页面后立刻快速上滑时那个条件永远不成立，
            // 时间轴换页会被永久关掉，表现就是滚进虚拟占位后一直空白。
            if !timelineGridReady {
                guard value.contentHeight > value.viewport else { return }
                timelineAnchorReadyTask?.cancel()
                timelineAnchorReadyTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    guard !Task.isCancelled else { return }
                    timelineGridReady = true
                }
                return
            }
            prefetchVisibleThumbnails(offset: value.offset,
                                      viewport: value.viewport,
                                      width: width,
                                      orientation: .newestAtBottom)
            // 连续上滑时提前接续更早的一页：滚到窗口顶部前内容已经到齐，不会先空白再补。
            preloadReversePageIfNeeded(offset: value.offset, viewport: value.viewport, width: width)
            handleTimelineScroll(offset: value.offset,
                                 viewport: CGSize(width: width, height: value.viewport),
                                 width: width,
                                 orientation: .newestAtBottom)
        })
        .onAppear {
            timelineGridReady = false
            lastTimelineJumpOffset = -1
            // 网格是新建的：遗留的定位请求（年 / 月总览点某天、选中项定位）在这里消费，
            // 否则它永远不会被 onChange 触发，视野会停在空白占位里。
            if let target = store.scrollTargetID,
               store.loadedWindowPhotos.contains(where: { $0.id == target }) {
                DispatchQueue.main.async {
                    scrollToRequestedTarget(proxy, animated: false)
                }
            } else {
                restoreTimelinePosition(proxy)
            }
        }
        .onChange(of: store.pagedKey) { _, _ in
            timelineGridReady = false
            lastTimelineJumpOffset = -1
        }
        .simultaneousGesture(pinchGesture)
        .onChange(of: store.timelineJumpLandingID) { _, target in
            guard let target else { return }
            // 换页后的落位滚动由系统执行，期间不要把它当成用户拖动再次换页。
            suppressTimelineJumpsUntil = Date().timeIntervalSince1970 + 0.6
            timelineGridReady = true
            // 新一页的视图可能还没完成布局，稍后再滚一次确保真的落到这张照片上。
            DispatchQueue.main.async {
                proxy.scrollTo(target, anchor: .center)
                store.timelineJumpLandingID = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    proxy.scrollTo(target, anchor: .center)
                }
            }
        }
        .onChange(of: store.scrollTargetID) { _, target in
            guard target != nil else { return }
            scrollToRequestedTarget(proxy, animated: true)
        }
    }

    /// 虚拟占位可用的最大高度。macOS 上滚动内容高度一旦超出可渲染范围（实测约两千万点），
    /// SwiftUI 会直接不绘制内容、整屏空白；所以整库占位统一按比例压缩到安全高度以内，
    /// 排名换算用同一比例还原，滚动条依然覆盖整库而不是只有一页。
    static let maxVirtualTimelineHeight: CGFloat = 1_500_000

    /// 已加载窗口的硬上限（约 6 页）。连续单向滚动时窗口只会不断追加，
    /// 不设上限就会越滚越大：几千、几万张同时参与 LazyVGrid 的布局与 diff，
    /// 表现就是「一直往上拉，最后整个 App 卡死」。超过上限就整页重定位到视野中心，
    /// 用已经验证过的换页 + 落位机制把窗口收回去。
    static let maxLoadedWindow = 7_200

    /// 虚拟占位 / 排名换算用的列数与行高（与网格同一套尺寸估算）。
    struct TimelineGridMetrics {
        let columns: Int
        let rowHeight: CGFloat
        /// 整库占位相对真实网格高度的压缩比例（1 = 不压缩）。
        let placeholderScale: CGFloat

        func rows(for count: Int) -> Int {
            guard count > 0, columns > 0 else { return 0 }
            return (count + columns - 1) / columns
        }

        /// 已加载窗口的真实高度。
        func windowHeight(for count: Int) -> CGFloat {
            CGFloat(rows(for: count)) * rowHeight
        }

        /// 未加载照片的虚拟占位高度（按整库比例压缩）。
        func placeholderHeight(for count: Int) -> CGFloat {
            CGFloat(rows(for: count)) * rowHeight * placeholderScale
        }

        /// 整库按同一套行高铺开的真实高度。
        func fullHeight(for count: Int) -> CGFloat {
            CGFloat(rows(for: count)) * rowHeight
        }
    }

    /// 时间轴网格的排布方向：新照片在底部（反序）或最新在上（正序）。
    enum TimelineOrientation {
        case newestAtBottom
        case newestAtTop
    }

    /// 时间轴网格的纵向分段：把「窗口前占位 → 已加载窗口 → 窗口后占位」拼成整库长度。
    /// 反序时窗口前是更早的照片、窗口后是更新的照片；正序则相反。
    struct TimelineLayout {
        let metrics: TimelineGridMetrics
        let orientation: TimelineOrientation
        let olderCount: Int
        let loadedCount: Int
        let newerCount: Int
        let total: Int
        /// 已加载窗口的真实高度（按分段布局算，含段头）；nil = 回退到「行数 × 行高」。
        let windowHeightOverride: CGFloat?
        /// 已加载窗口的分段布局：把窗口内偏移换算成窗口内下标时会计入段头高度。
        let wall: PhotoWallLayout?

        /// 已加载窗口上方（更早）的占位高度。
        ///
        /// 取「固定目标总高 − 已加载窗口 − 更新侧占位」的余量，而不是按未加载张数单独估算：
        /// 否则每加载一页，占位按压缩比例缩、真实内容按实际高度长，一压缩一增长，
        /// 内容总高就会随着拖动不断变长（滚动条一拖就"长出来"）。
        /// 这样总高从第一帧起就是定值，滚动条位置始终代表整库。
        var olderHeight: CGFloat {
            let target = min(metrics.fullHeight(for: total), GalleryView.maxVirtualTimelineHeight)
            return max(0, max(target, windowHeight) - windowHeight - newerHeight)
        }
        var windowHeight: CGFloat {
            windowHeightOverride ?? metrics.windowHeight(for: loadedCount)
        }
        var newerHeight: CGFloat { metrics.placeholderHeight(for: newerCount) }
        var contentHeight: CGFloat { olderHeight + windowHeight + newerHeight }

        /// 已加载窗口在内容坐标里的上沿 / 下沿。
        var windowTop: CGFloat { orientation == .newestAtBottom ? olderHeight : newerHeight }
        var windowBottom: CGFloat { windowTop + windowHeight }

        /// 已加载窗口里最新一张的整库排名（0 = 最新）。
        var startRank: Int {
            orientation == .newestAtBottom
                ? max(0, total - olderCount - loadedCount)
                : max(0, newerCount)
        }

        /// 视口中心落在整库里的第几张（0 = 最新）：占位按压缩比例换算回真实排名。
        func rank(atCenter center: CGFloat) -> Int {
            guard total > 0 else { return 0 }
            let y = min(max(0, center), max(0, contentHeight - 0.5))
            switch orientation {
            case .newestAtBottom:
                if olderCount > 0, olderHeight > 0, y < olderHeight {
                    let ratio = Double((olderHeight - y) / olderHeight)
                    return clampedRank(Double(startRank + loadedCount - 1) + ratio * Double(olderCount))
                }
                if y < olderHeight + windowHeight {
                    return clampedRank(Double(startRank + loadedCount - 1
                                              - localIndex(inWindow: y - olderHeight)))
                }
                guard newerCount > 0, newerHeight > 0 else { return clampedRank(Double(startRank)) }
                let ratio = Double((y - olderHeight - windowHeight) / newerHeight)
                return clampedRank(Double(startRank - 1) - ratio * Double(newerCount))
            case .newestAtTop:
                if newerCount > 0, newerHeight > 0, y < newerHeight {
                    let ratio = Double((newerHeight - y) / newerHeight)
                    return clampedRank(Double(startRank) - ratio * Double(newerCount))
                }
                if y < newerHeight + windowHeight {
                    return clampedRank(Double(startRank + localIndex(inWindow: y - newerHeight)))
                }
                guard olderCount > 0, olderHeight > 0 else {
                    return clampedRank(Double(startRank + loadedCount - 1))
                }
                let ratio = Double((y - newerHeight - windowHeight) / olderHeight)
                return clampedRank(Double(startRank + loadedCount - 1) + ratio * Double(olderCount))
            }
        }

        private func localIndex(inWindow offset: CGFloat) -> Int {
            if let wall, let index = wall.itemIndex(at: offset) { return index }
            let row = Int((offset / max(metrics.rowHeight, 1)).rounded(.down))
            return row * metrics.columns
        }

        private func clampedRank(_ value: Double) -> Int {
            guard value.isFinite else { return 0 }
            return min(max(0, Int(value.rounded())), max(0, total - 1))
        }
    }

    func timelineMetrics(width: CGFloat, total: Int) -> TimelineGridMetrics {
        let contentWidth = max(120, width)
        let spacing: CGFloat = 2
        let columns: Int
        let rowHeight: CGFloat
        switch store.thumbnailAspect {
        case .square:
            let target = CGFloat(store.thumbSize)
            columns = GridLayout.columns(contentWidth: contentWidth,
                                         targetSize: target,
                                         spacing: spacing)
            let cell = GridLayout.squareCellWidth(contentWidth: contentWidth,
                                                  columns: columns,
                                                  spacing: spacing)
            rowHeight = cell + spacing
        case .actual:
            rowHeight = max(60, CGFloat(store.thumbSize) * 0.92) + spacing
            columns = max(1, Int(contentWidth / max((rowHeight - spacing) * 1.2, 1)))
        case .masonry:
            let target = max(90, CGFloat(store.thumbSize))
            columns = GridLayout.columns(contentWidth: contentWidth,
                                         targetSize: target,
                                         spacing: spacing)
            rowHeight = target * 1.25 + spacing
        case .list:
            columns = 1
            rowHeight = 34
        }
        let safeColumns = max(1, columns)
        let fullRows = (max(total, 0) + safeColumns - 1) / safeColumns
        let fullHeight = CGFloat(fullRows) * rowHeight
        let scale = fullHeight > Self.maxVirtualTimelineHeight
            ? Self.maxVirtualTimelineHeight / fullHeight
            : 1
        return TimelineGridMetrics(columns: safeColumns,
                                   rowHeight: rowHeight,
                                   placeholderScale: scale)
    }

    /// 时间轴网格的当前分段布局。换页 / 接续加载刚完成时视图里捕获的布局已经过期，
    /// 决策时必须以 Store 的实时状态重算，否则会按旧高度算出错误排名、来回跳。
    /// - Parameter loadedCount: 已加载张数。分页模式默认取分页窗口；
    ///   相簿 / 收藏 / 本地与网络存储这类一次性载入的范围没有分页窗口，必须由调用方传 `visiblePhotos` 的张数，
    ///   否则布局会按 0 张算出零高度（整页空白）。
    func timelineLayout(width: CGFloat, orientation: TimelineOrientation,
                        loadedCount explicitCount: Int? = nil) -> TimelineLayout {
        // 「相似照片」是固定集合的过滤视图，窗口总数不等于可见数量，不能按整库留占位。
        let jumpable = store.supportsTimelineJump && store.similarScope == nil
        let metrics = timelineMetrics(width: width, total: store.visibleCount)
        let loadedCount = explicitCount ?? store.loadedWindowPhotos.count
        // 已加载窗口按分段布局算真实高度（段头也占高度）：滚动条与排名换算不再少算一截。
        let wall = wallLayout(columns: metrics.columns,
                              rowHeight: metrics.rowHeight,
                              loadedCount: loadedCount)
        return TimelineLayout(metrics: metrics,
                              orientation: orientation,
                              olderCount: jumpable ? store.timelineOlderUnloadedCount : 0,
                              loadedCount: loadedCount,
                              newerCount: jumpable ? store.timelineNewerUnloadedCount : 0,
                              total: store.visibleCount,
                              windowHeightOverride: wall?.contentHeight,
                              wall: wall)
    }

    /// 时间轴网格滚动：停下后再决策（滚动途中布局连续变化，按中途状态取页只会来回跳）。
    func handleTimelineScroll(offset: CGFloat, viewport: CGSize, width: CGFloat,
                                      orientation: TimelineOrientation) {
        guard offset.isFinite, viewport.height > 1 else { return }
        guard Date().timeIntervalSince1970 > suppressTimelineJumpsUntil else { return }
        guard abs(offset - lastTimelineJumpOffset) > 8 else { return }
        lastTimelineJumpOffset = offset
        timelineJumpTask?.cancel()
        timelineJumpTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 320_000_000)
            guard !Task.isCancelled else { return }
            decideTimelineWork(offset: offset, viewport: viewport.height, width: width,
                               orientation: orientation)
        }
    }

    func decideTimelineWork(offset: CGFloat, viewport: CGFloat, width: CGFloat,
                                    orientation: TimelineOrientation) {
        // 刚换过页：等占位与视野重新稳定，避免按旧布局再跳一次。
        guard Date().timeIntervalSince1970 > suppressTimelineJumpsUntil else { return }
        guard store.supportsTimelineJump, !store.isPagedWindowLoading else { return }
        let layout = timelineLayout(width: width, orientation: orientation)
        guard layout.total > 0, layout.loadedCount > 0 else { return }
        let center = offset + viewport / 2
        // 窗口已经追到上限：先把窗口收回一页再谈追加。连续单向滚动时窗口只会变长，
        // 到几千张之后每次追加都要重排整张网格，最终表现为拖不动、整个 App 卡死。
        if layout.loadedCount >= Self.maxLoadedWindow {
            jumpTimelineTo(centerRank: layout.rank(atCenter: center), layout: layout, force: true)
            return
        }
        let edge = layout.metrics.rowHeight * 2
        guard center >= layout.windowTop, center < layout.windowBottom else {
            // 视野落在虚拟占位里（拖动条被拖到远处 / 快速甩动）：按排名整体重定位窗口。
            jumpTimelineTo(centerRank: layout.rank(atCenter: center), layout: layout)
            return
        }
        switch orientation {
        case .newestAtBottom:
            if layout.olderCount > 0, center - layout.windowTop < edge {
                // 正常向上滚动到已加载窗口的顶部：接续取更早一页，高度差用锚点照片补偿。
                loadOlderTimelinePage(restoreAnchor: true)
            } else if layout.newerCount > 0, layout.windowBottom - center < edge {
                // 往下（更新）一侧没有追加接口：整体重定位到当前视野的中心。
                jumpTimelineTo(centerRank: layout.rank(atCenter: center), layout: layout)
            }
        case .newestAtTop:
            if layout.olderCount > 0, layout.windowBottom - center < edge {
                // 正序：更早的照片就在窗口下方，直接追加下一页，顶部锚定不需要补偿。
                loadOlderTimelinePage(restoreAnchor: false)
            } else if layout.newerCount > 0, center - layout.windowTop < edge {
                // 窗口上方还有更新的照片：整体重定位到当前视野的中心。
                jumpTimelineTo(centerRank: layout.rank(atCenter: center), layout: layout)
            }
        }
    }

    func loadOlderTimelinePage(restoreAnchor: Bool) {
        guard store.canLoadMoreVisible, !store.isPagedWindowLoading else { return }
        olderLoadAnchor = restoreAnchor ? store.loadedWindowPhotos.last?.id : nil
        store.loadMoreVisibleWindow()
    }

    /// 正序网格的提前预取：视口下沿接近已加载窗口底部时先把下一页取回来，
    /// 等真正滚到占位边缘时数据已就绪，不会先看到一片空白再补内容。
    func preloadForwardPageIfNeeded(offset: CGFloat, viewport: CGFloat, width: CGFloat) {
        guard store.supportsTimelineJump, store.similarScope == nil,
              store.canLoadMoreVisible, !store.isPagedWindowLoading else { return }
        guard abs(offset - lastForwardPreloadOffset) >= 24 else { return }
        lastForwardPreloadOffset = offset
        let layout = timelineLayout(width: width, orientation: .newestAtTop)
        guard layout.olderCount > 0, layout.loadedCount > 0 else { return }
        // 窗口到了上限就不再追加：交给停稳后的收窗口逻辑，避免越滚越长。
        guard layout.loadedCount < Self.maxLoadedWindow else { return }
        // 只在窗口内容还占着屏幕时预取；拖进占位区交给滚动停稳后的重定位逻辑。
        // 提前量按视口高度给：快速下滑时三行之内再取页来不及，会先看到空白再补。
        let lead = max(layout.metrics.rowHeight * 3, viewport * 0.75)
        guard offset < layout.windowBottom,
              offset + viewport >= layout.windowBottom - lead else { return }
        store.loadMoreVisibleWindow()
    }

    /// 反序网格（新照片在底部）向上滚时，提前把「更早的一页」取回来。
    /// 与正序的 `preloadForwardPageIfNeeded` 对应：连续上滑时窗口始终有内容，
    /// 不会滚进虚拟占位区先看到一整屏空白，再等 0.3 秒防抖后才补。
    func preloadReversePageIfNeeded(offset: CGFloat, viewport: CGFloat, width: CGFloat) {
        guard store.supportsTimelineJump, store.similarScope == nil,
              store.canLoadMoreVisible, !store.isPagedWindowLoading else { return }
        guard abs(offset - scrollBook.lastReversePreloadOffset) >= 24 else { return }
        scrollBook.lastReversePreloadOffset = offset
        let layout = timelineLayout(width: width, orientation: .newestAtBottom)
        guard layout.olderCount > 0, layout.loadedCount > 0 else { return }
        // 同上：窗口到上限后不再追加，交给停稳后的收窗口逻辑。
        guard layout.loadedCount < Self.maxLoadedWindow else { return }
        // 提前量按视口高度给：上滑速度快时，三行之内再取页已经来不及，会先滚进空白占位。
        let lead = max(layout.metrics.rowHeight * 3, viewport * 0.75)
        // 只在窗口内容还占着屏幕时预取；已经拖进占位区就交给停稳后的重定位逻辑。
        guard offset + viewport > layout.windowTop,
              offset <= layout.windowTop + lead else { return }
        loadOlderTimelinePage(restoreAnchor: true)
    }

    /// 按视野中心提前预取下一屏缩略图：滚到那里时快速层已就绪，不再整屏转灰。
    func prefetchVisibleThumbnails(offset: CGFloat, viewport: CGFloat, width: CGFloat,
                                   orientation: TimelineOrientation, loadedCount: Int? = nil) {
        // 先记账速度：几何回调每帧都来，这里只写引用类型字段，不会触发整页刷新。
        scrollBook.noteGeometry(offset: offset)
        let layout = timelineLayout(width: width, orientation: orientation, loadedCount: loadedCount)
        guard layout.loadedCount > 1, layout.metrics.rowHeight > 1 else { return }
        let centerY = offset + viewport / 2
        let localCenter = centerY - layout.windowTop
        // 用分段布局换算「偏移 → 照片下标」：把每段段头的高度也算进去，
        // 否则滚过分段头时预取中心会整体偏移（系统「照片」由 sectioned layout 直接给出 item）。
        let localIndex: Int
        if let mapped = wallItemIndex(at: localCenter,
                                      columns: layout.metrics.columns,
                                      rowHeight: layout.metrics.rowHeight,
                                      loadedCount: layout.loadedCount) {
            localIndex = mapped
        } else {
            let rows = max(0, Int((localCenter / layout.metrics.rowHeight).rounded(.down)))
            localIndex = rows * layout.metrics.columns
        }
        let index = orientation == .newestAtTop
            ? localIndex
            : layout.loadedCount - 1 - localIndex
        let clamped = min(max(0, index), layout.loadedCount - 1)
        let speed = abs(scrollBook.scrollVelocity())
        // 先发布视口（每帧都更新）：单元格取图时据此按「离屏幕中心多远」排队。
        publishWallViewport(centerIndex: clamped,
                            columns: layout.metrics.columns,
                            viewport: viewport,
                            rowHeight: layout.metrics.rowHeight,
                            speed: speed)
        let now = Date().timeIntervalSince1970
        // 分页窗口才需要这里按中心预取；相簿 / 存储这类整表已在内存，
        // 真正的「停手后空闲预热」由自绘图库自己做（对应官方 preheatThumbnailsWhenIdle）。
        guard store.isPagedScope, store.similarScope == nil else { return }
        guard abs(clamped - scrollBook.lastPrefetchCenterIndex) >= 24,
              now - scrollBook.lastPrefetchStamp > 0.15 else { return }
        scrollBook.lastPrefetchCenterIndex = clamped
        scrollBook.lastPrefetchStamp = now
        // 滚动速度分档：甩动时只预取眼前一小段、甚至完全不预取 —— 可见格子已经把解码闸门
        // 占满，再排一批预取只会抢 IO（系统「照片」也按 fast/medium/slow 档位收缩预热矩形）。
        guard speed < 3_600 else { return }
        let fast = speed > 1_200
        // 预取带的「前」是运动方向：往哪边滚就只在那一边多押一屏，另一边只留很少。
        let movingForward = orientation == .newestAtTop
            ? scrollBook.scrollVelocity() >= 0
            : scrollBook.scrollVelocity() < 0
        store.prefetchTimelineThumbnails(centerIndex: clamped,
                                         ahead: fast ? 150 : 90,
                                         behind: fast ? 12 : 36,
                                         indexDirection: movingForward ? 1 : -1)
    }

    /// 用分段布局把「已加载窗口内的纵向偏移」换算成窗口内的照片下标。
    ///
    /// 段内张数之和与已加载窗口对不上时返回 nil（例如「所有照片」只有一段但覆盖整库），
    /// 调用方回退到按行估算。段头高度取自实际视图的实测值。
    func wallItemIndex(at localOffset: CGFloat, columns: Int, rowHeight: CGFloat,
                       loadedCount: Int) -> Int? {
        wallLayout(columns: columns, rowHeight: rowHeight, loadedCount: loadedCount)?
            .itemIndex(at: localOffset)
    }

    /// 按当前段构建已加载窗口的布局；段内张数之和与窗口对不上（如堆叠开启）时返回 nil。
    func wallLayout(columns: Int, rowHeight: CGFloat, loadedCount: Int) -> PhotoWallLayout? {
        let sections = store.sections
        guard !sections.isEmpty, loadedCount > 0 else { return nil }
        let total = sections.reduce(0) { $0 + $1.photos.count }
        guard total == loadedCount else { return nil }
        let specs = sections.map { WallSectionSpec(id: $0.id, itemCount: $0.photos.count) }
        return PhotoWallLayout(metrics: WallMetrics(columns: columns,
                                                    rowHeight: rowHeight,
                                                    headerHeight: gridHost.viewport.sectionHeaderHeight),
                               sections: specs)
    }

    /// 每段在整页序列里的起始下标。只服务取图优先级，不参与布局。
    static func sectionOffsets(_ sections: [PhotoSection]) -> [String: Int] {
        var offsets: [String: Int] = [:]
        var running = 0
        for section in sections {
            offsets[section.id] = running
            running += section.photos.count
        }
        return offsets
    }

    /// 把可视中心与滚动速度档写进共享视口状态。
    ///
    /// 只写引用类型字段，不触发视图刷新；单元格取图时读它算「离屏幕中心多远」，
    /// 解码闸门据此决定先给谁槽位（对应官方 `PXGThumbnailRequestQueue.sortRequests`）。
    /// 两种排布方向都发布：传入的 `centerIndex` 一律是**视觉下标**（与 `PhotoCell.itemIndex`
    /// 同一空间），反序网格在调用方已经把数据下标翻转过来。
    func publishWallViewport(centerIndex: Int, columns: Int,
                             viewport: CGFloat, rowHeight: CGFloat, speed: CGFloat) {
        let visibleRows = max(1, Int((viewport / max(rowHeight, 1)).rounded(.up)))
        let regime: WallScrollRegime
        switch speed {
        case ..<80: regime = .stopped
        case ..<800: regime = .slow
        case ..<2_400: regime = .medium
        default: regime = .fast
        }
        gridHost.viewport.update(centerIndex: centerIndex,
                                 columns: columns,
                                 visibleCount: visibleRows * max(columns, 1),
                                 regime: regime)
    }

    /// 把分页窗口整体重定位到「视野中心那张」附近。
    func jumpTimelineTo(centerRank rank: Int, layout: TimelineLayout, force: Bool = false) {
        let pageSize = layout.loadedCount
        guard pageSize > 0, layout.total > pageSize else { return }
        let start = layout.startRank
        // 目标本来就在当前窗口里：不需要重定位。`force` 用于窗口长到上限时收窗口。
        guard force || rank < start || rank >= start + pageSize else { return }
        // 目标按「这一页实际会取多少张」居中，而不是按当前窗口宽度：
        // 换页后 `landOnCenter` 会落到新页的中间，只有两者一致，落点才正好是你拖到的那一张。
        // 用 `loadedCount`（窗口可能已经追到几千张）或窗口剩余张数都会让落点整体偏移半页。
        let fetchSize = store.windowPageSizeForCurrentZoom
        let target = min(max(0, rank - fetchSize / 2), max(0, layout.total - fetchSize))
        // 换页后内容高度会整体重排并连续回调几何值，静默一小段时间避免被当成新的拖动。
        // 0.6 秒与「滚动途中换页」的限流一致：快速甩动时大约每秒补一页，
        // 既不会连续取消取页，也不会让用户长时间停在空白占位里。
        suppressTimelineJumpsUntil = Date().timeIntervalSince1970 + 0.6
        store.jumpTimelineWindow(toRank: target)
    }

    /// 缩放档位变化后补齐分页窗口：停手 0.26 秒再按缺口追加。
    /// 捏合过程中绝不取页，避免每跨一档就重取一页、整表替换并弹出加载提示。
    func scheduleZoomWindowFill() {
        zoomFillTask?.cancel()
        zoomFillTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard !Task.isCancelled else { return }
            store.ensureWindowCoverageForZoom()
        }
    }

    /// 按用户选择的显示形式渲染一段照片：正方形 / 完整宽高比 / 瀑布流 / 列表。
    /// 统一留出顶部间距：无分段标题时（「所有照片」）首排照片不会贴着工具栏。
    @ViewBuilder
    func sectionGrid(photos: [PhotoItem], width: CGFloat, indexOffset: Int = 0) -> some View {
        Group {
            switch store.thumbnailAspect {
            case .square:
                SquarePhotoGrid(photos: photos, availableWidth: width,
                                indexOffset: indexOffset)
                    .padding(.bottom, 26)
            case .actual:
                JustifiedPhotoGrid(photos: photos,
                                   availableWidth: width,
                                   targetHeight: CGFloat(store.thumbSize) * 0.92)
                    .padding(.bottom, 26)
            case .masonry:
                MasonryPhotoGrid(photos: photos,
                                 availableWidth: width,
                                 targetWidth: CGFloat(store.thumbSize))
                    .padding(.bottom, 26)
            case .list:
                PhotoListView(photos: photos, availableWidth: width)
                    .padding(.bottom, 20)
            }
        }
        .padding(.top, 10)
    }

    var pinchGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.005)
            .onChanged { value in
                if pinchBase == nil { pinchBase = store.thumbSize }
                guard let base = pinchBase else { return }
                store.thumbSize = min(LibraryStore.thumbSizeRange.upperBound,
                                        max(LibraryStore.thumbSizeRange.lowerBound, base * value.magnification))
            }
            .onEnded { _ in pinchBase = nil }
    }
}
