# 06 像素管线：Neutrino 渲染图 + 分块显示

## 1. 一次渲染 = 一棵节点树，不是一个函数

`NeutrinoCore`（707 类）是整个像素栈的调度器：

```
NURenderRequest (57)        ← 请求：源、几何、输出类型
   ↓
NURenderJob (182)           ← 任务：准备 / 执行 / 取消 / 完成
   ↓ 构建
NURenderNode (114)          ← 节点：源节点、处理节点、缓存节点
   ├─ NUCGImageSourceNode (68)     图像源
   ├─ NUCacheNode (56)             缓存命中直接短路
   └─ NUCoreImageRenderPipelineProcessor  处理
   ↓
NURenderPipelineState (73)  ← 管线状态：几何、缩放、色彩、区域
NURenderContext (63)        ← 上下文与取消作用域
```

`NURenderJob` 的选择器：

```objc
- initWithRequest:
- evaluateComposition:pipeline:pipelineState:error:
- evaluateRenderDependencies:
- configureRendererOptions:
- _willRun / _didRun / _willRunStage: / _didRunStage:
- addCancelObserver:queue:block: / cancel / cancelCoalescedJob
- complete:
```

三个可借鉴的点：

1. **渲染是"依赖图求值"**：先算出需要哪些节点（`evaluateRenderDependencies`），缓存节点命中就剪枝；不是顺序走一遍滤镜链。
2. **取消是观察者模型**（`addCancelObserver:queue:block:`），任何阶段都能中断，且 `cancelCoalescedJob` 表示同参数任务会合并。
3. **分阶段回调**（prepare → run → per-stage），上层能按阶段做进度与超时。

## 2. 分块显示：NeutrinoKit 的图层栈

`NeutrinoKit`（24 类）非常小但信息量极大：

```
NUMediaView : NSView
 ├─ NUTiledImageLayer          ← 已渲染图块
 ├─ _NUTiledROILayer           ← 当前感兴趣区域（高分辨率块）
 ├─ _NUTiledBackfillLayer      ← 低分辨率兜底（先铺满）
 ├─ _NURenderViewContainerLayer
 ├─ NUViewport / NUViewGeometry           ← 视口几何
 ├─ NUViewportRegionPolicy                ← 视口 → 渲染区域策略
 └─ NUMaskTransformer / NUMaskTransformerResult
```

这就是"查看器缩放为什么顺滑"的答案：**先铺低清兜底层 → 再按视口 ROI 渲染高分辨率块 → 图层叠加**。用户平移/缩放时旧块还在，不会闪白；`NUViewportRegionPolicy` 决定每次要渲染哪块。

`PAImageAssetClient` 向图层推的正是 `region + updateNumber + isCurrent`（见 [05-oneup-and-edit.md](05-oneup-and-edit.md)），两条线在这里合上。

## 3. 调整项 → 管线模块

`PhotoImaging`（572 类）把每个编辑能力做成三件套：

```
PIWhiteBalanceAdjustmentController   ← 调整参数（存 composition）
PIWhiteBalance_v1 : PIPipelineModule  ← 渲染模块
PIWhiteBalanceAutoCalculator          ← 自动值
```

同类还有 `PIPortraitSettings`、`PISemanticStyleRenderer`（57）、`PIParallax*`（视差壁纸）、`PICinematicVideo*`。`PIParallaxSegmentationItem`（133）+ `PISegmentationLoader`（130）说明"主体分割"是重资产：分割结果是一个可复用的 item，不是每次重算。

`PhotosImagingFoundation`（71 类）是这条管线的**几何与元数据模型**：

```
IPARegion (42) / IPAMutableRegion (25)     ← 区域（裁剪、ROI）
IPAColorProfile (23)                       ← 色彩
IPAEditDescription (35) / IPAAdjustmentEnvelope (15)  ← 调整描述与包装
IPAAutoSettings (14) / IPAPreviewSizePolicy (14)
```

`IPAPreviewSizePolicy` 很关键：**预览尺寸是一套策略**（按视口、缩放、设备），不是固定值。Luma 的 `ThumbnailSizing` 只覆盖网格，查看器预览没有对应策略。

## 4. 新一代 Swift 管线

`PhotosRendering`（11 类）是 Swift 的新渲染抽象：

```
RenderSession, ControlValue, ControlValueType,
AnyMedia / ImageMedia / AudioMedia / MetadataMedia / ContainerMedia
```

"媒体类型 → 可渲染组件"的建模，配合 `ControlValue` 做参数绑定。规模还小，但方向是"把 PI 的三件套收成一个统一的 session + 控制值"。

## 5. 编解码与转换

- `CMPhoto`（49）：系统级图像解码/编码（HEIF/JPEG 底层）。
- `MediaConversionService`（25）：独立的转换 XPC（图像/视频），`PLManagedAsset` 的延迟派生品就是调它。
- `Mondrian`（44）：媒体视图布局与 LRU 缓存（`MOMediaViewLayout`、`MOMediaItemsCache`、`MOLiveUpdateController`）。
- `Geode`（187）：老的照片特效（`DGiPhoto*Effect`、`DGCIBitmapRenderer`）。
- `PhotoPrintProduct`（587）/ `Slideshows`（548）：打印与幻灯片两条独立产品线，各有自己的布局引擎。

## 6. 对 Luma 的落点

1. **查看器分块**：先低清铺满，再按视口渲染 ROI，旧块保留到新块就绪。这是"查看器缩放闪白/卡顿"的正解，也是苹果 `_NUTiledBackfillLayer` 的作用。
2. **渲染结果缓存要按"节点 + 参数指纹"**：`NUCacheNode` 的思路比"每张图一个 decoded 缓存"更通用，尤其适合滤镜/裁剪组合。
3. **预览尺寸策略化**：把"要多大像素"从散落的 `* 2` 收成策略对象，网格 / 胶片条 / 查看器 / 缩略图共用。
4. **分割/主体类重结果要缓存成 item**（`PIParallaxSegmentationItem`），不要每次重新推理。