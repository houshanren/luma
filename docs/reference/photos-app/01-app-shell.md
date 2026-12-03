# 01 应用外壳：包结构、插件、类族

## 1. 包内结构

```
Photos.app/Contents/
├─ MacOS/Photos                 20.5 MB，arm64e + arm64e.x1
├─ MacOS/PhotosRelauncher       168 KB，升级/重启用的引导器
├─ PlugIns/
│   ├─ PhotosFileProvider.appex        给 Finder / 文件提供器暴露图库
│   ├─ PhotosStorageExtension.appex    系统存储管理里的"照片"占用项
│   ├─ PhotosReliveWidget.appex        回忆小组件
│   └─ PhotosMacMusicPickerExtension.appex  回忆配乐选择
├─ XPCServices/
│   └─ com.apple.Photos.librarychooserservice.xpc   启动时选图库
├─ Library/Automator/          17 个 Automator 动作（导入、导出、收藏、幻灯片…）
├─ Resources/Base.lproj/       约 70 个 nib + 80 个 loctable，仍是 AppKit 世界
└─ Resources/                  Assets.car、幻灯片素材、曲线/深度/舞台光图标
```

- `CFBundleIdentifier com.apple.Photos`，版本 12.0（916.58.114），最低系统 27.2。
- URL scheme：`photos:`、`photos-navigation`、`cloudphoto` —— 系统级深链入口，导航是可被外部驱动的（对应下一章的 `PXProgrammaticNavigationDestination`）。
- 权限面很宽：`SensitiveContentAnalysis.intervention.host`、`SocialLayer`、`accounts.appleaccount.fullaccess`、`assistant.cdm.client`、`authkit.client.private`、`chronoservices`、`coreduetd.people`、`PerfPowerServices.data-donation`。说明"照片"承担了敏感内容拦截、Siri 相册检索、小组件、Apple Music 与能耗上报等系统职责。

## 2. 依赖画像

链接 60+ 框架，按职责分组（完整类数见 `dump/inventory/`）：

| 组 | 框架 |
|---|---|
| 渲染引擎 | **Tungsten**（PXG，262 类）、GridZero（84）、PhotosRendering（11） |
| 组件与 UI | PhotosUICore（2417）、PhotosUIFoundation（234）、PhotosUIEdit（114）、PhotosUI（90）、PhotosSwiftUICore（89）、UXKit（91）、_PhotosUIPrivate_SwiftUI（15） |
| 数据 | PhotoLibraryServices（1142）、PhotoLibraryServicesCore（128）、PhotoFoundation（33）、PhotoFoundationLegacy（117） |
| 像素 | PhotoImaging（572）、NeutrinoCore（707）、NeutrinoKit（24）、PAImaging（119）、PAImagingCore（23）、PhotosImagingFoundation（71）、CMPhoto（49） |
| 智能 | PhotosGraph（1432）、PhotosIntelligence（250）、PhotosIntelligenceCore（42）、PhotoAnalysis（212）、PhotosKnowledgeGraph（1） |
| 云 | CloudPhotoLibrary（317）、CPAnalytics（27）、LibraryRepair（2） |
| 播放与媒体 | PhotosPlayer（53）、Mondrian（44）、PhotosFormats（178）、MediaConversionService（25） |
| 空间/生成 | PhotosSpatialMedia（5）、PhotosSpatialMediaCore（21）、PhotosSpatialMediaEditing（15）、PhotosGenerativeServices（45） |
| 打印与幻灯片 | PhotoPrintProduct（587）、Slideshows（548）、Geode（187） |

> 注：早期文档把 `PXG*` 记在 PhotosUICore 名下，实际归属是 **Tungsten**（`PXGView`、`PXGEngine`、`PXGItemsLayout`、`PXGTextureManager`、`PXGMetalTextureAtlasManager` 全部在 Tungsten）。PhotosUICore 只是使用者。

## 3. App 本体：3303 个 IPX 类

App 可执行文件里出现 3303 个 `IPX*` 类名（含少量被引用的名字），11 个 `ILK*`，31 个 Swift 类（如 `_TtCV9PhotosApp25AdjustmentBrickSliderView11Coordinator`）。`IPX` 是 iPhoto 时代的遗留层，承担 macOS 特有的窗口、工具栏、面板与幻灯片： 

| 族 | 数量 | 典型职责 |
|---|---|---|
| `IPXEdit*` | 138 | 编辑面板、调整 brick、批量编辑 |
| `IPXSlideshow*` | 137 | 幻灯片主题、导出、播放控制 |
| `IPXToolbar*` | 136 | 工具栏项、溢出菜单、分段控件 |
| `IPXLibrary*` | 85 | 图库选择、升级、修复、路径设置 |
| `IPXImport*` | 83 | 导入工作台 |
| `IPXAssets*` | 76 | 资源操作（删除、隐藏、复制、导出） |
| `IPXExport*` | 75 | 导出流程与参数 |
| `IPXCrop*` | 70 | 裁剪/旋转 |
| `IPXShared*` / `IPXPhoto*` / `IPXMetadata*` | 66 / 66 / 59 | 共享相簿、单图信息、元数据编辑 |
| `IPXPhotos*` / `IPXEditorial*` / `IPXProject*` | 56 / 54 / 53 | 主窗口、编辑推荐、项目（日历/卡片/书） |

结论：**macOS 的"照片"是 AppKit 外壳 + IPX 遗留面板，现代内容区（照片墙、单图、编辑内核）全部来自 PX / PA / PI 栈**。SwiftUI 只在少数新入口出现（`PhotosSwiftUICore`、`_PhotosUIPrivate_SwiftUI`、`PhotosUIEdit` 的 Swift 类型），不是主干。

## 4. 对 Luma 的意义

- 不要让"整个应用统一到一个 UI 范式"绑住手脚：苹果自己就是 AppKit（外壳）+ ObjC 精灵引擎（照片墙）+ SwiftUI（新组件）三层并存，按"哪里需要性能/哪里需要迭代速度"分开选型。
- 包外能力（文件提供器、存储占用、小组件、深链）都是独立 target 承担，主应用不背这些职责。Luma 现在的"一个 App target 扛全部"在功能继续长的时候会遇到同样的拆分压力。
- 深链（`photos-navigation`）+ 程序化导航（`PXProgrammaticNavigationDestination`）让"回忆/小组件/系统搜索"都能定位到具体照片或相册页。Luma 的 `scrollTargetID` 是同类需求的最小版本，值得正式化成可路由的导航目标。