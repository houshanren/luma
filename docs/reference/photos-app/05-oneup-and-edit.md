# 05 单图查看与编辑

## 1. 单图的显示对象：PAImaging

`PAImaging`（119 类）是 macOS 端"单图编辑宿主"，围绕一个 `PAItemController`（134 个方法）组织：

```objc
// PAItemController：一次编辑会话
- _beginEditing:completion:
- _commitEditingToDuplicateOfAsset:contentEditingInput:compositionController:queue:completion:
- _commitTrimEditingToNewAsset:contentEditingInput:compositionController:queue:completion:
- _resetEditing:completion:
- _revertEditsOnAsset:contentEditingInput:compositionController:queue:completion:
- _saveEditsOnAsset:contentEditingInput:compositionController:onlyChangingOriginalChoice:forceSynchronous:queue:completion:
- _editDecision / _nameForEditDecision:
- _currentContentEditingInput / _originalContentEditingInput
```

可以读出三条规则：

1. **编辑 = 会话**：开始 → 改 composition → 提交/丢弃 → 保存或另存副本，每一步都有 completion；
2. **输入是 `contentEditingInput`**（原图 + 调整数据 + 视频补充），不是裸文件路径；
3. **"改回原图"是一等操作**（`_revertEdits...`），不是删除派生品了事。

`PAImageAssetClient`（74）负责把渲染结果推给图层：

```objc
- _notifyWillLoadMasterImage / _notifyDidLoadMasterImage / _notifyFailedToLoadMasterImage:
- _notifyDidUpdateImage:type:region:updateNumber:isCurrent:
- _notifyGeometryChanged:orientation:updateNumber:
- currentROI / currentScale / allowTiling / allowsPredictiveRendering
```

注意 `region` + `updateNumber` + `isCurrent`：**增量区域更新 + 序号防乱序**；`allowTiling` 与 `allowsPredictiveRendering` 说明大图是分块渲染、可预测性渲染的。渲染目标是 `PANeutrinoImageLayer : CALayer`（64）—— 单图显示是 **CALayer 承载 Neutrino 输出**，不是 SwiftUI Image。

Luma 的查看器是"解码整张 → `NSImage` → SwiftUI"，放大时靠重新解码。要做到苹果那种丝滑缩放，需要 tile + 区域更新这套机制。

## 2. 编辑会话与资源加载：PhotosUIEdit

`PhotosUIEdit`（114 类）是较新的 Swift/ObjC 混合编辑组件：

```
PEEditSessionEventBuilder (76)    ← 编辑会话事件（埋点 + 状态）
PEResourceLoader (34)             ← 内容编辑输入的加载/排队/取消
PEValuesCalculator (40)           ← 自动增强、自动裁剪、透视等计算与缓存
PEAdjustmentPresetManager (39)    ← 预设
PECleanupMaskEditorManager (45)   ← 清理/修复蒙版
PEEditActionBatch (28)            ← 批量动作
PEEditAIStatusViewManager / PEAICommonEventBuilder
```

`PEResourceLoader` 的选择器是标准的"资源加载器"：`enqueueRequest:` / `_dequeueRequestIfNeeded` / `cancelAllRequests` / `_requestContentEditingInputForRequest:networkAccessAllowed:` / `_processLoadedContentEditingInput:info:forRequest:`。即 **串行队列 + 可取消 + 网络开关**，与网格取图是同一套思想。

`PEValuesCalculator` 的关键设计是**分层缓存**：

```objc
- _ensureInitialImageValuesAreComputed / _ensureCurrentImageValuesAreComputed
- _ensureInitialGeometricValuesAreComputed / _ensureCurrentGeometricValuesAreComputed
- _geometricCurrentValuesCacheIsValid / _imageCurrentValuesCacheIsValid
```

"初始值"与"当前值"分开缓存，滑动滑杆时只重算受影响的维度。Luma 的 `BeautyAdvisor` / 查看器参数面板若要做实时联动，可以照这个结构。

## 3. 调整模型：PICompositionController

`PICompositionController`（111）是**调整项注册表**：

```objc
- adjustmentKeys / adjustmentConstants
- _adjustmentControllerClassForKey: / adjustmentControllerForKey:expectedClass:
- addAdjustmentWithKey:
- applyChangesFromCompositionController:
- differingAdjustmentsWithComposition:
- dumpComposition
- autoLoopAdjustmentController / cropAdjustmentController / depthAdjustmentController / ...
```

每个可调项是一个 `PIAdjustmentController` 子类，按 key 注册；`differingAdjustmentsWithComposition:` 用于"只把变化的部分写回"，`dumpComposition` 用于诊断。配合 `PhotoImaging` 的 `PIPipelineModule`（每个调整项对应一个 `PIWhiteBalance_v1` 这样的模块），形成"**调整模型 → 渲染管线模块**"的一一映射。

这比"一堆 if/else 改参数"强的地方在于：新增一个调整项只需要加 controller + module + UI，序列化与差异计算自动获得。

## 4. 对 Luma 的落点

| 机制 | 现在 | 建议 |
|---|---|---|
| 编辑是会话（begin/commit/revert） | 直接改文件 + 重载 | 引入 `EditSession`，编辑态与已保存态分离 |
| 增量区域渲染 + updateNumber | 整图重解 | 至少给"缩放中"加区域解码 + 序号防乱序 |
| 初始值 / 当前值双缓存 | 每次重算 | 参数面板实时联动时先缓存基线 |
| 调整项注册表 | 散落字段 | 若编辑功能继续增长，先建 `AdjustmentKey → Controller` 注册表 |