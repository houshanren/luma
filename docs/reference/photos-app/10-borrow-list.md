# 10 对 Luma 的借鉴清单

> 网格性能的完整方案已单独展开为 [11-performance-reference.md](11-performance-reference.md)（含类型签名、算法、切片与指标），本文的 P1–P3 是它的简版；两者冲突时以 11 号为准。

按"收益 / 风险"排序，落点都对应到本仓库文件。官方机制的依据见各子系统文档。

## P0 已完成（A 批）

| 改动 | 文件 | 依据 |
|---|---|---|
| 解码起始预算（每 1/120s 限量） | `Sources/Luma/UI/Components/PhotoThumbnailLoader.swift` | `PXGImageRequestQueue.performRequestsWithAllowedIDs:` |
| 同图同档位单飞合并 | 同上 | `PXGImageRequestSharedState` |
| 两档加载只在 ≥512 启用；解码不超过源图长边 | 同上 / `Sources/Luma/Services/Media/ImageLoader.swift` | `_imageSizeSatisfiedByThumbnail:` |
| 预取带按速度分档 + 方向感知 + 甩动暂停 | `Sources/Luma/Features/Gallery/GalleryView+Content.swift`、`LibraryStore+Paging.swift` | `PXGTextureManagerPreheatingStrategy` 四档偏移 |
| 去掉每格 `ProgressView` | `Sources/LumaUI/PhotoCell.swift` | `noThumbnailPlaceholderImage` |

已跑过 `swift build`；性能回归用 `python3 Tools/dev/ui_perf.py --scenes grid-square,grid-masonry`。

## P1 网格布局：按 section 故障注入（收益高，风险中）

官方把每个"年/月/日"做成独立子布局，未进入视口前只用**估算高度**占位，建立后回报真实高度。

Luma 现状：`LibraryStore+Paging` 用"整页窗口 + 整页占位"，跨年拖动落点不准。

做法：
1. `GalleryView.sectionGrid` 的每个 section 包一层 `SectionPlaceholder`：未装载时给估算高度，装载后用 `onGeometryChange` 回报真实高度并修正占位。
2. 估算高度用"该 section 照片数 ÷ 列数 × 行高"，随 `thumbSize` 变化。
3. 收口到 `ScrollViewReader` 的锚点跳转，避免"先建再滚"。

## P2 缩放：换布局档，而不是逐帧改 thumbSize（收益最高，风险中高）

官方 `PXZoomablePhotosLayout` 是按列数生成整套布局，捏合结束时换档；mini 档单独一套精灵修饰并丢掉装饰。
Luma 现在是 `MagnifyGesture` 每帧写 `store.thumbSize` → 所有可见 `PhotoCell` 重新求值 + 重新解码。

做法：
1. 捏合过程中只做**缩放预览**（对现有网格整体 `scaleEffect`，不换图、不改布局）。
2. `onEnded` 时把缩放换算成目标 `thumbSize` 档位，一次性提交。
3. 档位变为马赛克（<56pt）时，额外走轻量渲染路径（见 P3）。

## P3 视图层瘦身（收益高，风险中）

官方一屏上千格 = 一个视图 + 精灵；Luma 一格最多 ~30 个子视图。

优先级：
1. **拆层**：`PhotoCellImage`（只依赖 photo + 尺寸）与 `PhotoCellChrome`（依赖选中 / 元数据）分离，选中变化不再让图片层重算。
2. **马赛克档 `Canvas` 自绘**：自己算行列 + 只画可见与预取范围的 `CGImage`，把上千格压成一个绘制节点。
3. **悬停/拖放上移**：容器级命中测试替代每格 `onContinuousHover` / `onDrop`（对应 `PXGViewGestureController`、`dropTargetObjectReferenceForLocation:`）。
4. **装饰数据源**：把时长/收藏/堆叠/选中统一算一次传进格子（对应 `PXPhotosGridAssetDecorationSource`）。

## P4 查看器：分块 + 兜底层（收益高，仅查看器）

官方 `NeutrinoKit` 的图层栈：`_NUTiledBackfillLayer`（低清铺满）→ `NUTiledImageLayer`（已渲染块）→ `_NUTiledROILayer`（视口高分辨率块），配合 `NUViewportRegionPolicy`。
Luma 查看器是"整张解码 + SwiftUI Image"。

做法：
1. 先用现有缩略图/中等图铺满。
2. 按视口 ROI 异步渲染高分辨率块，**新块就绪再替换，不清空旧块**。
3. 带 `updateNumber` 防乱序（对应 `PAImageAssetClient` 的 `updateNumber` / `isCurrent`）。

## P5 数据层（按需，别提前做）

| 机制 | 触发条件 | 落点 |
|---|---|---|
| 库生命周期状态机 | 启动/切库变慢时 | `LibraryStore` 拆出 `LibrarySession` |
| 迁移/修复可续跑 | schema 变更或缩略图档位调整 | 现有 `MetadataStore` 加 `MigrationJob` |
| 派生品依赖原图版本 | 编辑器做"可回退"时 | 现有 `hasEdits` + 导出链 |
| PSI 式倒排索引 | 需要"某人 + 某地 + 某年"组合检索 | `SearchIndex.swift` |

## P6 人物 / 回忆（按需）

- 人物合并：加入"共同时刻 / 资产重叠 / 年龄修正"三个判定（`PNPersonClusterManager`），现在只有相似度阈值，跨年容易误合并。
- 代表脸：按质量与时间分布挑，而不是取第一张。
- 回忆：先建 moment 节点 + 特征（`PGGraphMomentNode` / `PGGraphBuilder`），再做策展与打分；不要直接从"按天分组"生成故事。

## P7 云与导入导出（按需）

- 网盘同步引入"会话"：可推迟、可预测、配额与冲突策略（`CPLSyncSession`）。
- 导入中先建虚拟相册 + 专用媒体源（`PXImportAssetCollection` / `PXImportMediaProvider`），按扩展名缓存占位图。
- 长视频导出改单遍封装（`PFSinglePassVideoExportItem`）。

## 明确不建议照搬

| 东西 | 原因 |
|---|---|
| `IPX*`（3303 个类） | iPhoto 遗留 AppKit 面板，只服务 macOS 老交互 |
| `PhotoPrintProduct`（587）/ `Slideshows`（548）/ `Geode`（187） | 打印、幻灯片主题、老特效三条独立产品线，与图库性能无关 |
| Story / 生成式回忆（`PXStory*`、`PXGenerativeStorySettings`） | 体量巨大（单 `PXStoryViewModel` 400 方法），Luma 现阶段接不住 |
| 空间媒体（`PhotosSpatialMedia*`） | 依赖 visionOS 生态，收益不匹配 |

## 验证

- 网格：`Tools/dev/ui_perf.py`（fps / slowRatio / 图片 p95），A 批前后对比。
- 查看器：`Tools/dev/ui_trace.sh` 抓一次捏合/平移的帧时间，重点看主线程 hitch。
- 人物/回忆：现有 `Tests` 下的 checks 覆盖不到，需要先用真实库做人工验收。