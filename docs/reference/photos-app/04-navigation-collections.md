# 04 侧边栏、策展库、回忆

## 1. 侧边栏是"数据源树"，不是硬编码列表

`PhotosUICore.PXSidebarDataController`（42 个方法）：

```objc
- initWithPhotoLibrary:context:options:pickerAllPhotosVirtualCollection:
- childrenOfListItem: / child:ofItem: / infoForItem:childIndex:
- dataSectionManagerForItem: / childDataSectionForItem:
- _childDataSectionManagerForListItem:
- _updateSectionObjectLookupDataForChildItem:
- fetchCollectionsInDisplayCollectionList:
- cancelImageRequest: / imageLoader
- didNavigateToListItem:
```

即：侧边栏的每一行都是一个 `PXNavigationListItem`，子项由独立的 `DataSectionManager` 提供（`PXNavigationListDataSectionManager`、`PXNavigationListItemDataSectionManager`），**层级是懒展开的**，图片请求可以取消（`cancelImageRequest:`）。

Luma 的侧边栏是 `SidebarLayout` + 固定枚举；当"图库 / 相簿 / 文件夹 / 人物 / 地点 / 网盘 / 目录源"继续增加时，会需要一个真正的树数据源与可取消的图标加载。

## 2. 导航被建模成"目标地址"

`PXProgrammaticNavigationDestination`（71 个方法）字段几乎就是一张路由表：

```objc
asset / assetUUID / assetLocalIdentifier / assetCloudIdentifier
assetCollection / assetCollectionUUID / assetCollectionType / assetCollectionSubtype
collectionHierarchy / collectionList / collectionListName / collectionListSubtype
additionalAttributes
```

配合包内的 `photos-navigation` URL scheme 与 `PXProgrammaticNavigationDestination`，外部（小组件、Siri、系统搜索）可以精确落到"某个相册里的某张照片"。这套模型比"设置一个 `scrollTargetID` 再由页面自己消费"要稳，因为它可以跨仓库（本地 / 共享 / 云标识）表达同一个目标。

## 3. 策展库：缩放层级驱动数据源

`PXCuratedLibraryViewModel`（205 个方法）的核心是 **zoom level ↔ 数据源 ↔ 过滤器** 三者联动：

```objc
- curatedLibraryAssetsDataSourceManager:willTransitionFromZoomLevel:toZoomLevel:
- curatedLibraryAssetsDataSourceManager:didTransitionFromZoomLevel:toZoomLevel:
- curatedLibraryAssetsDataSourceManager:dominantAssetCollectionReferenceForZoomLevel:
- curatedLibraryAssetsDataSourceManager:transitionTypeFromZoomLevel:toZoomLevel:
- _updateZoomablePhotosViewModel
- currentContentFilterState / allPhotosContentFilterState / setAllPhotosContentFilterState:
- libraryFilterState
```

要点：

- 年 → 月 → 日 → 全部照片不是"同一个列表换分组"，而是**切换数据源 + 切换布局档**，过渡由 `transitionType` 描述（决定用哪种动画/锚点）；
- 过滤器状态分两层：当前层级的 `currentContentFilterState` 与全局的 `allPhotosContentFilterState`，切换层级时不会互相污染。

`PXCuratedLibraryLayout`（115）继承 `PXGSplitLayout`，说明"头部 + 主体"的组合在精灵树里也是显式布局节点。

## 4. 回忆 / Story：内容生产与播放分离

```
PXStoryModel (285)            ← 时间线模型（clip、转场、音乐、配色）
PXStoryRecipeManager (288)    ← 配方：从图谱/回忆源生成故事
PXStoryClipLayout (268)       ← 每个 clip 的精灵布局
PXStoryViewModel (400)        ← 播放状态机
PhotosUIPrivate.StoryMusicEditor* / StoryColorGradeEditor* / StoryExportHelper
PXGenerativeStorySettings (149)
```

Story 的"配方（recipe）→ 模型 → clip 布局 → 播放"是一条独立流水线，和照片墙共享 Tungsten 渲染但**不共享数据源**。Luma 的 `LumaMemories`（`Memories.swift` / `MemoryMovieView` / `MemoryFrameLoader`）目前是"取帧 + 合成播放"的轻量版本；若要支持转场/配乐/多章节，参考 recipe 这一层会很省事。

## 5. 对 Luma 的落点

1. 侧边栏改成 `SidebarNode` 树 + 每层的懒加载与图标取消，替代固定枚举。
2. 把 `scrollTargetID` 升级成 `NavigationTarget`（asset / collection / collection hierarchy + 本地与云端双标识），让"从回忆、小组件、搜索跳转"共用一条路径。
3. 年/月/日切换按"数据源 + 布局档一起换"实现，而不是同一数组重分组；过滤器状态分"层级内 / 全局"两层。
4. 回忆若要继续做，先补 recipe 模型（clip 序列 + 转场 + 配乐），再谈播放器美化。