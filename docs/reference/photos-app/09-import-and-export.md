# 09 导入与导出

## 1. 导入：一个会话 + 一个专用媒体源

`PhotosUICore` 里的 `PXImport*`（21 个类）：

```
PXImportManager (13)              ← 入口：importItemProviders:completionHandler:
PXImportSessionInfo (17)          ← 会话：源、目标相簿、进度
PXImportMediaProvider (45)        ← 导入专用的图片源（缓存 + 在飞请求）
PXImportAssetCollection (22)      ← 导入中的"虚拟相册"（还没入库也能浏览）
PXImportImageCache (13) / PXImportImageCacheIdentifier (7)
PXImportThumbnailLoadingRequest (8)
PXImportSectionHeaderLayoutProvider (12)  ← 复用网格的分段头
```

`PXImportManager` 的关键选择器：

```objc
- importItemProviders:completionHandler:
- _sourcesForItemProviders: / _assetsForImportedItemProviders:
- _addProgress:forItemProviders:assetCreationCompletionHandler:
- _handleCompletionOfImportForItemProvider:resultObject:progress:error:
- progress
```

要点：**导入是一个带进度、可观察、按 provider 逐个完成的过程**；导入中的项目先进入 `PXImportAssetCollection`（虚拟相册），用 `PXImportMediaProvider` 出缩略图，入库后再切换到真实资产。

`PXImportMediaProvider` 本身就是一个标准 `PXUIMediaProvider` 实现：

```objc
- requestImageForAsset:targetSize:contentMode:options:resultHandler:
- requestImageForImportItem:ofSize:priority:completion:
- cachedImageForModel:atSize: / imageCache / imageRequestsInflight
- _newPlaceholderImageForItemWithExtension:size: / extensionPlaceholderCachesByRequestSize
- cancelImageRequest:
```

**占位图按扩展名 + 尺寸缓存**（`extensionPlaceholderCachesByRequestSize`），在文件还没解析完时先出图标；请求有优先级（`priority:`）与取消。Luma 的导入工作台可以照这个结构：虚拟相册 + 专用媒体源 + 按扩展名占位。

## 2. 元数据是独立的一层

`PhotosFormats.PFMetadata`（339 个方法）：

```objc
- _computeGPSLocation / _computeGPSTimeStamp: / _computeOrientationValue
- _computePixelWidthAndHeightValue
- _makeDateTimeProperties / _dateTimeSubsecOriginalForSyndicationProperties
- burstUuid / _addImageLivePhotoPropertiesToSyndicationProperties:
```

即：**方向、GPS、时间（含亚秒与时区）、像素尺寸、连拍、实况**都在导入时解析并规范化，而不是显示时临时读。Luma 的 `EXIFDate.swift` / `MetadataEnricher` 承担了一部分，但时间解析的亚秒/时区/侧车文件组合还没到这一层。

`PFAssetBundle`（79）说明"一个导入单元"可能是多文件包（原图 + 实况视频 + 调整 plist + 侧车）。

## 3. 导出：参数化 + 单遍视频

```
IPXExport*（75，App 本体）      ← 导出面板与选项
PFAssetBundle (79)              ← 打包
PFSinglePassVideoExportItem (80)← 单遍视频导出（避免二次编码）
PFVideoSharingOperation (53)    ← 分享导出
MediaConversionService (25)     ← 独立转换服务
```

"单遍导出"值得注意：视频导出不是"先转码再封装"，而是一次完成，减少画质损失与耗时。Luma 的 `ExportOptions` + ffmpeg 组合目前是多步调用，长视频导出会明显慢。

## 4. 存储与文件提供器

- `PhotosStorageExtension.appex`：系统"存储空间"里的照片占用项，能触发清理。
- `PhotosFileProvider.appex`：把图库以文件形式暴露给 Finder/其它 App。
- `PhotosReliveWidget.appex`：回忆小组件。

这三个都在主应用之外，主应用只负责数据与逻辑。Luma 若要做"导出/备份/文件访问"，同样适合独立 target。

## 5. 对 Luma 的落点

| 机制 | 现在 | 建议 |
|---|---|---|
| 导入 = 虚拟相册 + 专用媒体源 | 直接扫描目录再显示 | 导入中先建临时集合，用独立 provider 出图 |
| 按扩展名 + 尺寸缓存占位图 | 统一灰底 | 按类型给占位图标，减少"空窗感" |
| 元数据一次解析并规范化 | 显示时读取 | 入库时把方向/GPS/亚秒时间/连拍/实况算好 |
| 单遍视频导出 | 多步 ffmpeg | 长视频导出改成一次封装完成 |
| 导入/导出独立进程或 target | 主进程内 | 至少把批量导出移到后台服务，避免卡 UI |