# 02 图库数据层：PhotoLibraryServices

证据：`dump/inventory/PhotoLibraryServices.txt`（1142 类）、`PhotoLibraryServicesCore.txt`（128 类）、`dump/methods/PhotoLibraryServices.methods.txt`。

## 1. 分层

```
PLPhotoLibrary                  ← 数据层门面（177 个方法）
  ├─ PLLibraryServicesManager   ← 生命周期状态机与服务装配（211）
  ├─ PLManagedObject/Asset/...  ← CoreData 模型（PLManagedObject : NSManagedObject）
  ├─ PLPrimaryResourceDataStore ← 资源与派生品
  ├─ PLThumbnailManager(Core)   ← 缩略图档位与生成
  ├─ PSIDatabase                ← 搜索索引（157）
  └─ PLCloudPhotoLibraryManager ← CPL 桥接（252）
PLAssetsdService (153)          ← XPC 边界：外部进程只能走 assetsd
```

`PLManagedObject : NSManagedObject` 是硬证据：图库本体是 **CoreData**，`PLManagedAsset` 有 913 个方法，是整棵树里最重的模型类。

## 2. 库的生命周期是状态机

`PLLibraryServicesManager` 的关键方法：

```objc
- _canTransitionToState:error:
- _awaitLibraryState:sync:completionHandler:
- _enqueueOperation:error:
- _dispatchExternalWaitersForState:
- _increaseStateQueueQoSIfNeeded
```

即：打开图库 = 排队一串带依赖的操作（打开 DB、跑迁移、恢复 CPL、启动后台任务），外部调用方统一 `awaitLibraryState`，QoS 按等待者提升。服务装配全在这一层，按库类型分叉：

```objc
- _initSystemPhotoLibrarySpecificServices
- _initSyndicationPhotoLibrarySpecificServices
- _invalidateCPLReadiness / _invalidateBackgroundJobService
- _invalidateAnalysisCoordinator / _invalidateAvailabilityComputer
- _invalidateCacheDeleteSupport / _invalidateClientSideEncryptionManager
```

注意 `_invalidate*` 模式：所有服务都是懒加载 + 失效重建，不是一次性 new 出来。Luma 目前用 `LibraryStore` 单一对象持有全部状态，功能变多后会变成"初始化顺序 + 可选依赖"的泥潭，值得参考这种"按需装配 + 显式失效"。

## 3. 资产模型：一张照片是一组资源

`PLManagedAsset` 里与资源相关的选择器，能看出苹果的模型：

```objc
- _availableCloudResourcesForPhotosRequireUnadjusted:allowPenultimate:
- _createJPEGResourcesFromFullSizePath:withScopedIdentifier:forMaster:fingerprintScheme:
- _generatePosterFrameResourcesFromVideoURL:withScopedIdentifier:forMaster:fingerprintScheme:
- _generateDeferredAdjustmentWithImageConversionClient:videoConversionClient:reason:...
- _ingestAndApplyMetadataChangesFromAdjustments:updateAdjustmentDictionary:options:...
- _cleanUpTemporaryDirectoriesForRendersIfNeededWithImageURL:videoURL:videoPosterURL:
```

要点：

1. **原图不变，编辑结果作为"派生品"落盘**（fullSizeRender / videoPoster / adjustment），随时可回退；
2. 派生品生成是**延迟 + 可重试 + 可取消**的（deferred adjustment，带 retryNumber）；
3. 云上资源有"penultimate"（次新版本）概念，本地按需保留。

Luma 的 `PhotoItem.hasEdits` + `JPEGMetadataStripper` + 导出流程是同一问题的简化版，但没有"派生品随原图失效"的显式模型，这是编辑功能继续做大会踩的坑。

## 4. 路径与缩略图档位

- `PLPhotoLibraryPathManagerCore`（91）/ `PLPhotoLibraryPathManagerUBF`（46）：所有文件位置由路径管理器统一给出，库可整体搬迁。
- `PLImageFormat`（45）：把"缩略图 / 屏幕尺寸 / 全尺寸"抽象成格式对象 —— 档位是数据，不是散落的常量。
- `PLThumbnailManager : PLThumbnailManagerCore`（49）、`PLThumbnailGenerationOptions`（22）、`PLThumbnailResourceDataStoreKey`（17）、`PLThumbnailMigratorWorkItem`（11）。

即：**缩略图档位集中定义 + 生成任务可迁移/可续跑 + 磁盘布局用 key 描述**。Luma 的 `ThumbnailSizing.buckets` 方向一致，但生成与迁移没有"任务"概念，缓存损坏/版本升级时只能重来。

## 5. 搜索索引：PSI

```
PSIDatabase (157)              ← 索引库（分组、词项、评分、建议）
PLSearchIndexingEngine (55)    ← 增量索引引擎
PLSearchIndexingIncrementalUpdateBatch (20)
PLSearchIndexPendingWorkItem (9)
PLSearchIndexSceneTaxonomyProvider (12)
PLSearchIndexDateFormatter (7)
```

`PSIDatabase` 的选择器暴露了索引结构：`category` + `contentString` + `identifier` 组成 group，`_inqGroupIdForCategory:contentString:identifier:outOwningGroupId:outScore:`；查询侧有 `_inqFilenameGroupsWithMatchingGroupIds:dateFilter:searchResultTypes:`、`_inqAssetUUIDsForAssetIds:range:creationDateSorted:`。

要点：**搜索不是扫全库，而是"类别 → 分组 → 资产 ID 列表"的倒排 + 评分**，且分组自带 owningGroup（人物/地点/场景的层级）。Luma 的 `SearchIndex.swift` 目前是关键词匹配级别，若要支持"某人在某地的照片"这类组合查询，需要这种 group/score 结构。

## 6. assetsd：所有外部访问都过 XPC

`PLAssetsdService`（153）+ 一系列 `PLAssetsd*Client`（library internal / cloud / debug / non-upgrade…）+ `PLPhotoLibraryPathManagerCore`。

含义：图库的写入、迁移、导出一律在 assetsd 进程里做，客户端只发请求。这样做换来的是**崩溃隔离与权限边界**。Luma 是单进程直接开 SQLite / 读文件，短期简单，但一旦引入"后台导入 + 索引 + AI 分析"，单进程内会互相拖慢，值得提前规划进程边界（哪怕先做一个 `ScanService` 的子进程）。

## 7. 对 Luma 的落点

| 机制 | Luma 现状 | 建议 |
|---|---|---|
| 库生命周期状态机 | `LibraryStore` 直接 init | 先把"打开库 / 迁移 / 索引就绪"做成显式阶段与等待点 |
| 派生品模型 | 编辑结果直接覆盖/另存 | 引入"派生品 + 依赖原图版本"的失效判定 |
| 档位即数据 | `ThumbnailSizing.buckets` | 增加"档位 → 磁盘目录/格式"的注册表，迁移与清理可批量做 |
| PSI 倒排索引 | 关键词匹配 | 需要组合检索时再上 group/score，别一步到位 |