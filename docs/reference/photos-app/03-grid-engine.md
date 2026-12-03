# 03 照片墙：GridZero 编排 + Tungsten(PXG) 渲染

这是本次反编译最重要的部分，也是 Luma 网格性能问题的参照系。

证据：`dump/inventory/GridZero.txt`（84 类）、`Tungsten.txt`（262 类）、`PhotosUICore.txt`，以及 `dump/photosuicore-pxg-classes.txt`。

## 1. 三层分工（不要混为一谈）

| 层 | 框架 | 代表类 | 职责 |
|---|---|---|---|
| 编排 | **GridZero** | `PXPhotosSectionedLayout`、`PXZoomablePhotosLayout`、`PXPhotosViewModel`、`PXStepZoomInteraction`、`PXPhotosContentController` | 分段、缩放档位、一步缩放、把数据源组织成 layout |
| 渲染 | **Tungsten** | `PXGView`(226 方法)、`PXGEngine`(168)、`PXGLayout`、`PXGItemsLayout`、`PXGGridLayout`、`PXGTextureManager`、`PXGMetalTextureAtlasManager`、`PXGAnimator` | 精灵、纹理图集、Metal、显示链路、动画插值 |
| 数据/组件 | **PhotosUICore** | `PXPhotosDataSource`(228)、`PXPhotosDataSourceConfiguration`(61)、`PXCuratedLibraryViewModel`(205)、`PXPhotosAppGridViewModel`(64)、`PXPhotosGridAssetDecorationSource` | 数据源、侧边栏、策展、装饰 |

调用方向永远是：DataSource → GridZero 布局树 → Tungsten 精灵 → 一个 `NSView` 出图。

## 2. 分段是按需"故障注入"的

`PXPhotosSectionedLayout` 的选择器给出关键机制：

```objc
- _shouldFaultInSection:inDataSource:
- didFaultInSublayout:atIndex:fromEstimatedContentSize:
- _updateSublayoutsConfiguration / _updateSublayoutsDataSource / _updateSublayoutsSpec
- enumerateAssetsSectionSublayoutsInRect:usingBlock:
- createAnchorForScrollingToSectionIndexPath:normalizedContentOffset:
- assetSectionLayoutDidUpdateVisibleRectOvershootFactor:
```

即：

1. 每个 section（年/月/日）是一个**独立子布局**，只有进入视口邻域才真正建立（fault in），未建立前用**估算高度**占位；
2. 子布局建好会回报真实内容高度（`didFaultInSublayout:fromEstimatedContentSize:`），上层据此修正滚动条；
3. 滚动跳转靠锚点（`createAnchorForScrollingToSectionIndexPath:`），不是先建再滚。

Luma 现在的做法是"分页窗口 + 虚拟占位高度"（`LibraryStore+Paging`），思路相同但粒度不同：苹果的估算单位是 **section 子布局**，我们是整页。跨年跳转时我们的占位误差会累积，这也是"拖滚动条落点不准"的根源。

## 3. 缩放档位是布局属性，不是视图属性

`PXZoomablePhotosLayout` 的选择器：

```objc
- boundsForLevel:
- frameForItemAtIndexPath:level:
- _scaleForLayout:
- _updateZoom / _updateZoomTransforms
- _updatePrefetching
- _getMiniModeInfo:forLayout: / _modifyMiniModeSpritesForLayout:spriteIndexRange:sprites:
- _wantsDecorationForNumberOfColumns: / _wantsMiniDecorationForNumberOfColumns:
- _createLayoutWithNumberOfColumns:
- _rangeOfItemsForContentInRect:
```

要点：

- 缩放 = **换一套按列数生成的布局**（`_createLayoutWithNumberOfColumns:`），不是给每个 cell 加 `scaleEffect`；
- 每个 level 有独立 `boundsForLevel:` 与 item frame，所以捏合中途不会出现"格子尺寸连续变化导致逐格重排版"；
- 到达 mini 档（马赛克）时用**另一套精灵修饰**（`_modifyMiniModeSpritesForLayout:`），并**主动丢弃装饰**（`_wantsMiniDecorationForNumberOfColumns:`）。

这解释了为什么苹果的捏合是"整块换档"，而 Luma 的捏合是每帧改 `thumbSize` → 每个可见 `PhotoCell` 重新求值 → 换挡位重新解码。这是 Luma 捏合卡顿的直接原因，也是 B 批要改的地方。

## 4. Tungsten：精灵 + 图集 + 一次绘制

`PXGView` 与 `PXGEngine`：

```objc
- engine:shouldRenderLayout:sprites:
- engineDidRender: / engineSetNeedsUpdate:
- _updateEngineLowMemoryMode / _updateEngineLowPowerMode / _updateIsVisible
- canBlockMainThreadIfNeeded / _updateEngineCanBlockMainThreadIfNeeded
- disablePreheating
- _updateProviderPlaceholderConfiguration
```

`PXGLayout` 负责精灵数据（`addSpriteWithInitialState:`、`_enumerateSpritesInRect:transform:usingBlock:`、`_ensureSpriteDataStore`），`PXGTextureManager` 负责纹理：

```objc
- streamTexturesForSpritesInDataStore:presentationDataStore:changeDetails:layout:interactionState:
- _blockOnThumbnailsIfNeededWithGeometries:visibleRect:interactionState:fences:
- _pruneTextures: / releaseCachedResources
- setPreheatingStrategy:
```

`PXGMetalTextureAtlasManager`：

```objc
- initWithThumbnailSize:pixelFormat:capacityPerAtlas:mipmapped:requestQueue:layoutQueue:colorProgram:context:
- addSpriteWithTextureRequestID:thumbnailData:size:bytesPerRow:contentsRect:
- pruneUnusedTextures
```

**缩略图字节直接写进图集纹理**，精灵只存 UV 与几何；一屏上千格 = 一张（或几张）纹理 + 一次 draw。这是 Luma 与官方最大的结构性差距。

## 5. 取图调度：目标矩形 + 速度分档预热

```objc
// PXGTextureProvider
- requestTexturesForSpritesInRange:geometries:styles:infos:inLayout:
- requestIDsInTargetRect / setRequestIDsInTargetRect:
- requestUpdatedTexturesForDisplayLink:

// PXGImageRequestQueue
- enqueueRequestsWithSpriteIndexRange:textureRequestIDs:displayAssetFetchResult:...
- performRequestsWithAllowedIDs:
- sortRequests

// PXGTextureManagerPreheatingStrategy
- preheatingRectForLayout:interactionState:
- stoppedOffset / slowOffset / mediumOffset / fastOffset

// PXGDisplayAssetTextureProvider
- _requestOptionsForUseCase:forDrawing:intent:useLowMemoryDecode:normalizedCropRect:
- _imageSizeSatisfiedByThumbnail:
- _workQueue_performRequestForDisplayAsset:textureRequestID:sharedState:
```

四个机制叠加：

1. **目标矩形**：只有落在 `targetRect` 里的精灵才发给 provider；
2. **每轮限量**：`performRequestsWithAllowedIDs:` 每轮只放行一批，未放行的留在队列；
3. **速度分档预热**：停止/慢/中/快四档对应四个"预取前伸距离"，滚动越快预热矩形越靠前；
4. **够用就不升级**：`_imageSizeSatisfiedByThumbnail:`。

还有一层内存策略：`_blockOnThumbnailsIfNeededWithGeometries:...` 在缺图时允许主线程短暂阻塞在缩略图上（而不是继续画空），配合 `canBlockMainThreadIfNeeded` 控制上限。

## 6. 装饰与内联播放也在容器层

- `PXPhotosGridAssetDecorationSource`（GridZero）：时长、收藏、堆叠、选中、共享库、拖拽、进度全部由**一个数据源统一定义** `assetDecorationInfoForAsset:atSpriteIndex:inLayout:`，并画成精灵；选中态只改精灵样式（`selectedSpriteIndexesInLayout:`）。
- `PXGridInlinePlaybackController`：`maxNumberOfPlayingItems`、`criticallyVisibleEdgeInsets`、`playingRecordsUpdateRateLimit`、`shouldCoalescePlayingRecordsUpdates`、`isDragSessionActive`/`isOneUpVisible`/`lowPowerModeEnabled` —— 连"网格里放几个视频、多久更新一次"都是集中限流的。
- `PXGViewGestureController` + `PXGView.draggingDestinationDelegate` / `dropTargetObjectReferenceForLocation:`：悬停与拖放是**容器级命中测试**。

## 7. Luma 对照（现状 → 目标）

| 机制 | Luma 现在 | 差距 |
|---|---|---|
| 一个视图出完整墙 | 每格 `PhotoCell`（最多 ~30 个子视图） | 结构级差距；1000 格 = 上万个图层节点 |
| 按 section 故障注入 + 估算高度 | 分页窗口 + 整页占位 | 跳转精度与滚动条手感差 |
| 缩放换布局档 | 每帧改 `thumbSize`，逐格重新解码 | 捏合卡顿主因 |
| 目标矩形 + 每轮限量 | 每格 `.task` + FIFO 闸门（A 批已加预算/单飞） | 缺"按视口排序"与"预热带" |
| 纹理图集 | 每格一个 `Image` | 需要 Canvas 或 CALayer 才能接近 |
| 装饰数据源 | 每格现算 chips / 读 selection | 改选中会触发全部可见格重算 |

对应的改造顺序见 [10-borrow-list.md](10-borrow-list.md)。