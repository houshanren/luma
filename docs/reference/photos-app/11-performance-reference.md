# 11 性能极致优化：参考实现

目标不是"再快一点"，而是把照片墙从"每格一个 SwiftUI 视图"换成官方那套**布局 / 渲染 / 调度 / 交互**四层分离的结构，并为 Luma 给出一份可以直接照着写代码的参考实现。

证据来源：[03-grid-engine.md](03-grid-engine.md)、`dump/inventory/Tungsten.txt`、`dump/methods/Tungsten.methods.txt`。

## 0. 指标（先定验收，再谈实现）

以 1920×1200 窗口、正方形网格最小档（约 1000 个可见格）为基准：

| 指标 | 目标 | 现状（A 批之后） |
|---|---|---|
| 滚动帧率 | 60fps 稳定；ProMotion 下 90+ | 受限可见格数量，甩动掉帧 |
| 长帧（>50ms） | 甩动 3 秒内 0 次 | 有 |
| 首屏出图 | 首个缩略图 <150ms，整屏铺满 <800ms | 依赖磁盘，波动大 |
| 缓存命中出图 | <16ms（一帧内） | 逐格 `.task` 调度，常被排队 |
| 捏合落位 | 松手后 1 帧内换档完成 | 每帧改 `thumbSize`，逐格重解码 |
| 开图（查看器） | 缓存命中 <80ms | 整图解码，偶发 >300ms |
| 缩略图内存 | 峰值 ≤384MB，命中率 >95% | 384MB 上限，命中率未度量 |
| 主线程 | 滚动期间无同步 IO / 无同步解码 | 仍有 `NSImage(contentsOf:)` 路径 |

## 1. 官方机制 → Luma 等价物

| 官方（Tungsten / GridZero） | Luma 参考实现 | 说明 |
|---|---|---|
| `PXGView` + `PXGEngine`（单视图、Metal） | `WallNSView`（单视图，CALayer 池；压测后再评估 Metal 图集） | 一屏只挂一个 NSView |
| `PXGLayout` / `PXGItemsLayout` / `PXGGridLayout` | `PhotoWallLayout`（纯值类型、可后台计算） | 行式布局 + 增量 diff |
| `PXGTextureManager` / `PXGMetalTextureAtlasManager` | `WallTextureStore`（CGImage 预算 LRU）→ 可选 `WallTextureAtlas` | 先内存 LRU，图集是第二步 |
| `PXGTextureManagerPreheatingStrategy`（stopped/slow/medium/fast 四档） | `WallViewportPlanner` | 预取带按速度与方向 |
| `PXGImageRequestQueue.performRequestsWithAllowedIDs:` | `ThumbnailRequestQueue`（优先级 + 每帧预算 + 单飞） | A 批只做了预算与单飞，缺视口优先级 |
| `PXGThumbnailRequestQueue.sortRequests` | 按「到视口中心距离」排序 | 可见 > 预取带 > 远景 |
| `PXPhotosGridAssetDecorationSource` | `WallDecorationSnapshot` | 角标一次性算好传入 |
| `PXGViewGestureController` / `dropTargetObjectReferenceForLocation:` | `WallInteraction`（容器级 hit test） | 取消每格 tracking area |
| `PXGAnimator`（精灵插值） | `WallAnimator`（显示链路插值 + match-move） | 缩放/换档不重排视图树 |
| `_blockOnThumbnailsIfNeededWithGeometries:` | `WallTextureStore.blockingDeadline` | 允许极短的同步等待换稳定 |

## 2. 架构与数据流

```
SwiftUI 外壳（侧栏 / 工具栏 / 查看器 / 检查器）
        │  只传：数据数组、视口、选中、配置
        ▼
WallView (NSViewRepresentable)
 ├─ PhotoWallLayout        纯计算：section → rows → item frames（可后台）
 ├─ WallRenderer           单视图绘制：可见 + 预取带的纹理
 ├─ WallViewportPlanner    视口 + 速度 → 目标矩形 / 预取带
 ├─ WallInteraction        悬停 / 点击 / 框选 / 拖放（容器级）
 └─ WallAnimator           换档 / 布局变化 / 开图转场
        │
        ▼
ThumbnailRequestQueue (actor)
 ├─ 优先级队列 + 每帧放行预算 + 同图同档位单飞
 └─ WallTextureStore（内存 LRU，cost = w*h*4）→ ImageLoader（现有解码管线）
```

**关键原则**：SwiftUI 不参与"每个格子"的布局与绘制，只负责外壳与数据；所有逐格的东西都在 `WallView` 内部，用一次 `draw(_:)` 或一层 layer 树完成。

## 3. 核心类型（参考签名）

```swift
// 纯值类型：可在后台线程算，主线程只做替换
struct WallMetrics: Equatable {
    var contentWidth: CGFloat
    var columns: Int
    var itemSize: CGFloat
    var spacing: CGFloat
    var sectionHeaderHeight: CGFloat
}

struct WallSection: Identifiable {
    let id: SectionID
    var itemCount: Int
    var estimatedHeight: CGFloat      // 未 fault-in 时的占位高度
    var measuredHeight: CGFloat?      // fault-in 后回填
    var isFaulted: Bool
}

struct WallItemFrame { let rect: CGRect; let itemIndex: Int; let section: SectionID }

/// 布局只回答两件事：给定视口要哪些 item、给定 item 在哪
struct WallLayoutSnapshot {
    var contentHeight: CGFloat
    var sections: [WallSection]
    func itemRange(in rect: CGRect) -> Range<Int>
    func frame(of index: Int) -> CGRect
}

enum WallRegime { case stopped, slow, medium, fast }   // 官方四档预热

struct WallViewport {
    var visibleRect: CGRect
    var velocity: CGVector            // pt/s
    var regime: WallRegime
    var displayScale: CGFloat
}
```

```swift
// 调度：actor，单入口
actor ThumbnailRequestQueue {
    struct Request { let photoID: UUID; let bucket: Int; let priority: Int
                     let distance: CGFloat; let seq: Int }
    func request(_ req: Request, token: CancellationToken) async -> CGImage?
    func setViewport(_ rect: CGRect, regime: WallRegime)   // 重排 + 取消带外请求
    func tick()                                            // 每帧放行 N 个
}
```

```swift
// 渲染：一个视图，可见区 + 预取带
final class WallNSView: NSView {
    var snapshot: WallLayoutSnapshot
    var textures: WallTextureStore
    override func draw(_ dirtyRect: NSRect)     // 或 layer 池：只改 contents / position
    func hitTest(_ point: NSPoint) -> WallItemFrame?
}
```

## 4. 四个交付切片（每片单独可上线、可回滚）

### S1 调度层（1 个迭代，风险低）

在现有 SwiftUI 网格上先做，不动渲染：

1. `ThumbnailRequestQueue` 取代现有 `ThumbnailDecodeGate` 的排队逻辑（保留闸门做并发上限）。
2. 视口驱动：`WallViewportPlanner` 算出目标矩形（可见 + 按档位的前伸/后伸），队列**只保留目标矩形内的请求**，其余取消。
3. 每帧放行预算（已有）+ 优先级（可见 > 近带 > 远带）+ 同图同档位单飞（已有）。
4. 度量：请求命中率、排队时长 p95、取消率。

验收：甩动 3 秒内长帧 ≤1；首屏铺满时间下降 ≥30%。

### S2 布局引擎（1–2 个迭代，风险中）

1. 新增 `PhotoWallLayout`（纯计算），先在**不变渲染**的前提下替换"section 高度 + 分页占位"：
   - section 故障注入：未进入邻域用 `estimatedHeight`，进入后回填 `measuredHeight`；
   - 锚点：换页/换档时记录 `(sectionID, itemIndex, 相对偏移)`，完成后还原；
   - 行式布局：固定列数 → 行高 = 列宽，二分查行。
2. `GalleryView+Content` 的 `windowedPhotos` / 虚拟占位改为读取 `WallLayoutSnapshot`。

验收：拖滚动条落点误差 <1 行；跨年跳转不跳位。

### S3 渲染层（2–3 个迭代，风险高，收益最大）

**S3a（默认方案）CALayer 池**

1. `WallNSView` 持有固定大小的 `CALayer` 池（约"两屏可见格数"），`contents = CGImage`。
2. 滚动时只更新池内 layer 的 `contents` / `position`；离屏 layer 归还池。
3. 角标（时长/收藏/堆叠/选中）作为**一个装饰层**统一绘制，不为每格加子层。
4. `wallRenderer=v2` 功能开关，可随时回退 SwiftUI 网格。

**S3b（仅在 S3a 达不到指标时才做）Metal 纹理图集**

- 参照 `PXGMetalTextureAtlasManager`：把 128/192 档缩略图打进 2048/4096 图集，精灵只存 UV；
- 只有在 S3a 的 `CADisplayLink` 统计显示"图层合成是瓶颈"时才启动，避免过度工程。

验收：1000 可见格、甩动 3 秒，长帧 0；内存不高于现网 +10%。

### S4 交互与动画（1–2 个迭代，风险中）

1. `WallInteraction`：一个 tracking area + 二分命中，负责悬停、点击、双击、框选、拖放、右键；
2. 捏合：过程只做 `transform` 预览，`onEnded` 换列数档位并重排一次（对应 `_createLayoutWithNumberOfColumns:`）；
3. 开图转场：格子 frame + 圆角 + 内容做 match-move（对应 `PXPhotosLayoutAnimationHelperMatchMove`）；
4. 动画由 `WallAnimator` 驱动（`CVDisplayLink`/`CADisplayLink`），不靠 SwiftUI 隐式动画。

验收：悬停响应 <50ms；捏合落位 1 帧；开合 20 次无闪白。

## 5. 关键算法

### 5.1 视口 → 行区间

```
rowHeight = itemSize + spacing
firstRow = floor((visible.minY - sectionsOffset) / rowHeight)
lastRow  = ceil((visible.maxY - sectionsOffset) / rowHeight)
itemRange = firstRow*columns ..< min(count, (lastRow+1)*columns)
```
跨 section 时按"section 偏移数组"二分定位，O(log sections + visibleRows)。

### 5.2 预取带（四档）

```
base = visible.insetBy(dx: 0, dy: -visible.height * 0.5)
switch regime {
case .stopped: ahead = 0.5屏, behind = 0.2屏
case .slow:    ahead = 1.0屏, behind = 0.3屏
case .medium:  ahead = 1.5屏, behind = 0.2屏
case .fast:    ahead = 2.0屏, behind = 0      // 甩动时只押前方，且只取小档
}
targetRect = base ∪ (运动方向的一侧扩展)
```
甩动（`fast`）时只请求 128/192 档，落稳后再补目标档——这正是官方 `_imageSizeSatisfiedByThumbnail:` + 速度分档的组合。

### 5.3 队列调度

```
loop每帧:
  允许 = budget(regime)            // stopped 少、slow 中、fast 多但只小档
  按 (priority, distance, seq) 取前 N
  若 key 已在飞 → 合并等待，不重复解码
  若请求已不在 targetRect → 取消（不入队）
```

### 5.4 纹理预算与淘汰

- `cost = pixelW * pixelH * 4`，总预算按"可见格数 × 单格成本 × 2.5"动态计算，上限 384MB；
- 淘汰顺序：离屏且距离最远 → 大档优先于小档（小档更常用）；
- 换列数档位时整档失效（对应官方换布局档）。

### 5.5 换档锚点

```
anchor = (sectionID, itemIndex, 相对该 item 的偏移比例)
换档后: 新 snapshot 里查同一 item 的 frame，反算 contentOffset 使相对偏移不变
```

## 6. 极端场景清单（每条都要有验收）

| 场景 | 期望 |
|---|---|
| 10 万张库、滚动条全程拖动 | 落点误差 <1 行，无白屏 |
| 外接机械盘 | 首屏铺满 <2s；甩动仍 60fps（只影响出图，不影响帧率） |
| 网盘缩略图（需下载） | 甩动不发起网络请求；落稳 300ms 后才请求 |
| 最小档 1000+ 可见格 | 长帧 0；CPU <40% |
| 捏合跨 4 个档位 | 每档一次重排，松手 1 帧落位 |
| 双窗口 / 5K 外接屏 | 按窗口独立视口与预算，不共享队列饥饿 |
| 低电量模式 | 自动降为"最快出图、不做预取" |

## 7. 度量与门禁

1. **应用内**：`WallSignpost`（os_signpost）记录 布局 / 请求 / 解码 / 合成 四段；`WallStats` 暴露 帧率、长帧、命中率、队列深度、取消率。
2. **基准**：扩展 `Tools/dev/ui_perf.py` 场景：
   - `wall-scroll-1200`（1200 张/秒甩动）
   - `wall-zoom`（连续捏合 4 档）
   - `wall-open`（连续开合 20 次）
   - `wall-100k`（十万张库首屏 + 跳转）
3. **门禁**：基线稳定后把"长帧数 / slowRatio / 首屏铺满时间"写进 CI，回归超过 10% 直接失败。
4. **Instruments 模板**：Time Profiler（主线程）+ Core Animation（合成）+ File Activity（外接盘），每次渲染层改动都跑一遍。

## 8. 风险与决策门

| 风险 | 处置 |
|---|---|
| CoreAnimation 图层数量上限 | S3a 的 layer 池固定为"两屏"，不随库大小增长；压测 1000 格 |
| `WallNSView` 与 SwiftUI 选择/拖拽边界 | 交互全部走 `WallInteraction` 回调，SwiftUI 只收事件结果 |
| 迁移期双轨 | `wallRenderer=v2` 开关 + 同一套 `PhotoWallLayout` 数据，两套渲染可切换 |
| 布局在后台算导致闪烁 | snapshot 不可变，主线程原子替换；版本号防乱序 |
| 过度工程（一上来就 Metal） | 明确决策门：S3a 达到指标即停，Metal 只在合成瓶颈时启动 |
| 只优化帧率、不优化出图 | 指标同时约束"帧率"和"首屏/命中 p95"，避免两边偏科 |

## 9. 与现有代码的衔接

| 现文件 | 在参考实现里的角色 |
|---|---|
| `Sources/LumaUI/PhotoGrids.swift` | 迁移期保留；S3 完成后由 `WallView` 取代 |
| `Sources/LumaUI/PhotoCell.swift` | S4 之前保留；S3 后只保留"装饰层"的绘制逻辑 |
| `Sources/Luma/Features/Gallery/GalleryView+Content.swift` | 视口与分页改为读 `WallLayoutSnapshot`；滚动观察保留 |
| `Sources/Luma/UI/Components/PhotoThumbnailLoader.swift` | 解码入口不变；排队与优先级迁到 `ThumbnailRequestQueue` |
| `Sources/Luma/Services/Media/ImageLoader.swift` | 不变（仍是唯一解码实现） |
| `Sources/LumaUI/PhotoGridHost.swift` | 新增 `wallRenderer` 开关与 `WallInteraction` 回调桥 |

## 10. 实施进度

| 切片 | 状态 | 落点 |
|---|---|---|
| **S1 调度** | ✅ 已完成 | `Sources/LumaCore/WallViewport.swift`（视口状态与三档优先级）、`PhotoThumbnailLoader.swift`（闸门按优先级+距离排队）、`PhotoGrids.swift`（格子带 `itemIndex` / 段偏移）、`GalleryView+Content.swift`（滚动时发布视口与速度档） |
| **S2 布局核心** | ✅ 已完成 | `Sources/LumaCore/PhotoWallLayout.swift`（段高估算/实测、偏移↔下标、锚点、可见范围）、`PhotoGrids.swift` 实测段头高度、`GalleryView+Content.swift` 用分段布局换算预取中心；18 条 checks 在 `Tests/LumaCoreChecks/ChecksLayout.swift` |
| **S2.1 窗口高度/排名按段** | ✅ 已完成 | `TimelineLayout` 的 `windowHeight` 改用分段布局（含段头），`rank(atCenter:)` 用 `itemIndex(at:)` 换算窗口内下标 |
| S2.2 卸载区占位按段 | 待数据层 | 上/下未加载区仍是一整块虚拟占位：Store 只暴露数量、没有未加载段的月份明细，暂无段级占位 |
| **S3a 渲染** | ✅ 已完成 | `Sources/LumaUI/PhotoWallView.swift`：一个 `NSScrollView` + `PhotoWallDocumentView`（`isFlipped`、`layerContentsRedrawPolicy = .never`）同时接管滚动 / 布局 / 渲染 / 命中；固定槽位池按「全局下标 % 容量」复用；`CATransaction.setDisableActions(true)` 关掉 `contents` 的隐式淡入（官方是受控 crossfade，网格滚动时应无感替换）；两段式贴图（64px 微缩略图先上屏 → 目标档位替换） |
| **S3a.1 全范围接入** | ✅ 已完成 | `GalleryView+Content.swift#wallGrid`：分页范围用 `loadedWindowPhotos`，**相簿 / 收藏 / 本地存储 / 网络存储 / 媒体类型 / 聚合视角**用 `visiblePhotos`（此前这些页面在自绘墙下会算出 0 张 → 整页空白）；`timelineLayout(loadedCount:)` 显式接收张数；`allPhotosGrid` 无条件走自绘墙，SwiftUI 网格不再参与图库渲染 |
| **S3a.2 空闲预热** | ✅ 已完成 | `PhotoWallDocumentView` 的按帧 ticker：可见区不变时零重排；停手 0.25s 后按最后滚动方向预取视野外一段（≈2 屏，上限 160 张）小图，对应官方 `preheatThumbnailsWhenIdle`。出口是 `ThumbnailPreheatRegistry`（`LumaApp` 注入 `ImageLoader.prefetchGridQuick`），走 `ThumbnailDecodeGate.prefetch` 独立闸门，不抢可见格子的解码槽位 |
| **S3a.3 滚动跟随** | ✅ 已完成 | `scrollTargetID` 接进自绘墙（`reveal(_:minimal:)`）：方向键移动选择、关闭查看器回到原处、月总览定位都会真正滚过去 |
| **S3a.4 装饰与交互** | ✅ 主干 | 悬停高光用**一个共享 CALayer** 跟指针走（非每格装饰视图）；底部角标（收藏 / 时长 / 堆叠）用每槽一个 `CATextLayer`；右键菜单走 `menu(for:)` + App 侧 `PhotoWallMenu`（NSMenu）；拖出实现 `NSDraggingSource`、拖入 `performDragOperation` → `handleCellDrop`；框选用一个 marquee 图层 + 矩形求交 |
| **S3a.5 大列表懒加载** | ✅ 已完成 | `MasonryPhotoGrid` 改为「按行 justified + 单层 `LazyVStack`」：原实现是多列 `HStack` 里套 `LazyVStack`，嵌套懒容器拿不到确定高度，会把整列子视图一次性实例化 |
| S3b Metal | 按需 | — |
| S4 交互/动画 | 部分完成 | 已补：悬停高光、角标、右键菜单、拖放、框选。剩余：悬停快捷操作、捏合换档、match-move 转场 |

S1 的实际行为：

1. 滚动时 `publishWallViewport` 把「视口中心下标 / 列数 / 可见格数 / 速度档」写进 `WallViewportState.shared`（每帧写字段，不触发 SwiftUI 刷新）。
2. 单元格取图时读取该状态，算出 `priority(0/1/2)` 与「离中心多少个格子」，交给 `ThumbnailDecodeGate`。
3. 闸门在 `release()` 时不再 FIFO，而是挑「优先级最高、距离最近、入队最早」的等待者接管槽位。
4. 视口超过 2 秒未上报（切页 / 停止滚动）自动失效，所有格子回到同一优先级，避免上一页的中心位置饿死当前页。
5. 反序网格（新照片在底部）暂不发布视口：它的下标方向与已加载窗口相反，先按统一优先级处理。

S2 的实际行为：

1. `PhotoWallLayout` 输入「尺寸 + 每段张数（可选实测高度）」，输出段几何、内容高度、偏移↔全局下标、锚点、矩形内 item 范围；纯值类型，无 SwiftUI 依赖。
2. 段头高度由 `SectionHeaderView` 实测一次写入 `WallViewportState.sectionHeaderHeight`（macOS 15 用 `onGeometryChange`，旧系统走 `onAppear`）。
3. 预取中心下标改为用分段布局换算（含段头高度）；段内张数之和与已加载窗口对不上时自动回退到按行估算。
4. 校验：`./.build/debug/LumaCoreChecks` 全部通过（含 18 条布局用例）。

下一步：S2.2（卸载区占位按段）依赖数据层补「未加载段的月份明细」，暂搁置；可以直接进 S3a 渲染层。

## 10.1 接入审计（所有网格 / 缩略图路径）

| 视图 / 路径 | 传 `itemIndex` | 视口参与排序 |
|---|---|---|
| `SquarePhotoGrid` | ✅（含 `indexOffset` 段偏移） | 主图库正序分页页 ✅ |
| `MasonryPhotoGrid` | ✅（全局下标） | 回退统一优先级 |
| `JustifiedPhotoGrid` | ✅（本次补上） | 回退统一优先级 |
| `PhotoListView` | ✅（本次补上） | 回退统一优先级 |
| `PhotoThumbnailView`（封面 / 头像 / 列表缩略图） | ✅ 新增 `itemIndex`，默认 -1 | 随所属网格 |
| 地图大头针 `MapCanvas` | 独立 `PinDecodeGate` | 不参与（有意为之） |
| 查看器连拍帧 `PhotoViewer+LiveBurst` | 直接调用解码 | 不参与 |

结论：**图库主路径已经只剩一条渲染链**（`PhotoWallView`），SwiftUI 网格只在总览卡片、人物详情、地点详情这类"固定小集合"的页面上使用（不参与滚动分页，缺的只是视口优先级，不会更慢）。

1. 视口发布已覆盖自绘墙的全部范围：分页图库、相簿、收藏、本地存储、网络存储、媒体类型、聚合视角都会在滚动时把「中心下标 / 列数 / 可见格数 / 速度档」写进 `WallViewportState`（`prefetchVisibleThumbnails` 不再以 `isPagedScope` 为前提，只有「按中心取下一段预取」仍限分页）。
2. 自绘墙自带空闲预热与槽位复用，不再依赖 SwiftUI 每格的 `.task`；地图大头针与查看器连拍帧是独立解码路径，继续走各自的闸门。

要让其余页面也享受优先级，需要把「视口发布」下沉成通用 modifier（按各自 ScrollView 的 `onScrollGeometryChange` + 当前 metrics 计算中心），这是 S1.2。

## 11. 排期（相对顺序，不是日历）

```
S1 调度 ──→ S2 布局 ──→ S3a 渲染 ──→ S4 交互/动画 ──→ （S3b Metal，仅按需）
                │                          │
                └──→ 体验项 A1 转场 / A3 连续缩放 依赖 S3/S4 的 frame 与 snapshot
```

A1（开图转场）与 A3（连续缩放）必须等 S2/S3 提供稳定的 item frame，否则会在两套渲染上做两遍。