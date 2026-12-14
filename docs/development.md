# 拾光 Luma · 代码开发文档

> 本文按**当前仓库的真实目录与常量**编写，文中每个文件名、表名、阈值都能在源码里直接核对。
> 规范类硬约束以 [AGENTS.md](../AGENTS.md) 为准；本文负责「地图 + 机制」，AGENTS.md 负责「规矩 + 边界」。
> 两者冲突时以 AGENTS.md 为准，并在同一次改动里同步两份。

---

## 0. 先看这里：这份文档怎么用

| 你想做的事 | 看哪一节 |
| --- | --- |
| 找某个界面的代码 | §4 目录清册 → `Features/<模块>/` |
| 找某个状态 / 方法 | §4.6 `Store/` + §6 状态与数据流 |
| 新增一张表、一次查询 | §8 数据层 + §9 分页常量 |
| 改搜索 | §10 搜索 |
| 改播放器 | §14 播放内核 |
| 判断某个能力该由本端还是主机做 | §13.1 离线标准（主机可选） |
| 跑测试 / 看界面性能 | §19 测试 |
| 生成测试集 / 拍产品截图 / 视频性能 | §19.9 测试集与产品截图 + [Tools/testkit/README.md](../Tools/testkit/README.md) |
| 打包 / 签名 / 排查构建 | §18 构建与发布 + §21 排错 |

**同步规则**：新增或移动文件后，必须同时更新 §4 清册与 AGENTS.md 的「文件职责」表；否则下一个人（或 Agent）会照着过期路径找你根本不存在的东西。这是本项目最容易被忽略的一条。

---

## 1. 硬约束

- Swift 5.9 / SwiftPM，最低 **macOS 14**，零第三方依赖。
- 链接的系统库只有三个：`libsqlite3`、`NetFS`、`Photos`（见 `Package.swift` 的 `linkerSettings`）。
- UI 全部 SwiftUI；只有需要系统面板或图片桥接时才 `import AppKit`（`NSOpenPanel` / `NSSavePanel` / `NSWorkspace` / `NSImage`）。
- 不使用 `.xcassets`。图标是 `Resources/AppIcon.icns`，源图 `Resources/icon_1024.png`，由矢量源 `Tools/design/luma-icon.svg` 经 `Tools/design/render_icons.sh` 渲染后 `iconutil` 打包；Android mipmap 与电视横幅、官网图标都由同一支脚本导出。
- 界面文案与代码注释统一简体中文。
- 产物固定为 `build/Luma.app`（可执行文件 `Luma`，bundle id `com.baymax.luma`，显示名「拾光」）；`debug` / `preview` 分别落 `build/debug/`、`build/preview/`，不覆盖发布包。
- `LumaCore` / `PlaybackCore` / `LumaContentCore` 三个库**不得** import SwiftUI / AppKit。
- **主机是可选的（离线大标准）**：任何一端（macOS / iPhone / iPad / Android 手机 / Android TV / Windows）都不得把「主机可达」当作影视、电视、网络资源入口的前置条件。本端自己的网络源（资源站 / 网盘 / WebDAV / SMB / IPTV / Emby）由本端直连；主机只额外提供索引、转码、聚合与跨端同步。全文见 [离线优先标准](product/luma-offline-network-sources-2026-12.md)，边界条款见 [AGENTS.md](../AGENTS.md) §3「主机可选与网络源直连」。

---

## 2. 仓库根清单（实际）

```
photos/
├── Package.swift              # SwiftPM：Mac / iPhone / iPad 共用的共享层与 App
├── version.json               # 六端版本唯一真源（make bump / version-check 读写）
├── Makefile                   # 多端唯一入口：gates / verify / build-all / release / smoke
├── build.sh                   # 组装 Luma.app（支持 preview / PACKAGE / NOTARIZE）
├── README.md                  # 对外的产品介绍（多端）
├── AGENTS.md                  # 开发规范（硬约束、文件职责、权限矩阵、行数上限）
├── CHANGELOG.md
├── .gitignore
├── .github/                   # CI（verify.yml）与 PR 模板
├── Apps/                      # XcodeGen 真源 project.yml 与生成物 Luma.xcodeproj（iPhone / iPad）
├── Luma.Android/              # Android 手机 / TV：core + mobile + tv
├── Luma.Windows/              # Windows 主机：Core + Checks
├── Generated/Contract/        # 由 LumaDomain 生成的 Kotlin / C# DTO（不要手改）
├── Resources/                 # 随包资源，见 §2.1
├── Sources/                   # 共享层与 Mac App 源码，见 §4
├── Tests/                     # 四个可执行断言 target
├── Tools/                     # 构建 / 素材 / 资料库 / 发版脚本，见 §2.2
├── Vendor/                    # 构建时下载的 ffmpeg，不入库
├── docs/                      # 本文档 + 产品 / UI / 发版文档 + 设计底稿
├── website/                   # 官网与手册（index.html / manual.html + PDF）
├── build/                     # 本地产物：Luma.app、macOS zip、ipa、windows 包与中间件
├── dist/                      # 发布归档 dist/<版本>/，只在本机生成，不入库
└── StreamSource/              # 本机导出的源分享包（含凭据，不入库）
```

> Mac 发布包 `Luma-<版本>-macOS.zip` 与 `Luma.app` 都由 `build.sh` 写在 `build/`（已被 `.gitignore` 忽略）；`make release` 再把 zip 复制进 `dist/<版本>/`。

### 2.1 `Resources/`

| 路径 | 内容 |
| --- | --- |
| `Info.plist` | bundle 元信息：`com.baymax.luma`、显示名「拾光」、`LSMinimumSystemVersion 14.0`、`photoslibrary` 文档类型、相册 / 局域网权限说明 |
| `AppIcon.icns` · `icon_1024.png` | 应用图标 |
| `Luma.entitlements` | 正式签名用的权限（仅 `CODESIGN_IDENTITY` 分支使用） |
| `PrivacyInfo.xcprivacy` | 隐私清单 |
| `CloudIcons/` | `aliyun.png` `baidu.png` `quark.png` `pan115.png`，网盘品牌图标 |
| `Catalog/catalog.sqlite` | 资料库源文件：演员 / 片商 / 标签 / 头像 / 作品。**不随安装包内置**，只由 `Tools/catalog_build` 生成；用户从菜单「文件 › 星图 › 加载星图资料库…」选择后，标题识别、目录档案与星图一起读它 |
| `Models/YOLO11n/` | Core ML 目标检测模型 |
| `Models/Places/world-cities.json` | 离线城市库 |
| `Models/SigLIP2Assets/` | 场景识别的文本塔与词表（tokenizer 三个 bin + `tags.json` + `tag_embeddings.bin`） |
| `Models/manifest.json` · `NOTICE.txt` | 模型清单与许可 |
| `NSFW.mlmodel` · `NSFW-LICENSE.txt` | 内容分级模型与其许可 |

### 2.2 `Tools/`

| 文件 | 用途 |
| --- | --- |
| `catalog_build/` | 资料库流水线，入口 `catalog_build/refresh_catalog.sh`（抓取 / 归一 / R18 / 建库 / 头像 / 打包） |
| `catalog_build/fetch/` | `fetch_*.py` 一手源抓取 |
| `catalog_build/build/` | `build_*.py` 本地归一、`fix_*` / `match_*` 补丁、`build_catalog_db.py` 生成 `~/Downloads/catalog.sqlite`（可用 `LUMA_CATALOG_DB` 覆盖） |
| `catalog_build/import/` | `import_*.py` 大盘数据导入（javrate / R18 dump） |
| `catalog_build/t2s.swift` | 简繁转换（归一化共用） |
| `build/` | `make_vendor_runtime.sh` 生成 `Vendor/ffmpeg-dv`、`bundle_ffmpeg.py` 整理 ffmpeg 依赖、`quick_app.sh` 快速重启 |
| `design/` | `luma-icon.svg` / `luma-banner.svg` 图标与电视横幅的矢量源、`render_icons.sh` 六端导出、`brand_hero_gif.py` 生成 README 品牌动图 |
| `dev/` | `avplayer_probe.swift` · `media_matrix.py` 片源能力探测与媒体矩阵、`playback_log_report.py` 播放日志归因、`ui_perf.py` 界面性能基准、`ui_trace.sh` Instruments trace、`check_tv_source.py` 电视清单一致性门禁、`check_shared_imports.sh` 共享包边界、`doc_lint.sh` 文档口径、`smoke_*.sh` 端上冒烟 |
| `release/` | `version.py` 版本真源读写与逐端比对、`package.py` 发布归档（`dist/<版本>/` + `SHA256SUMS` + `release.json`） |
| `contract/` | `gen_kotlin.py` / `gen_csharp.py`：从 `LumaDomain` 的 `// @wire` 类型生成 Android / Windows DTO，`--check` 防漂移 |
| `tv-playlist/` | 频道清单构建与验收（`export_source.py` 导出 Apple 分享包） |
| `testkit/` | 测试集 / 产品截图 / 视频性能：入口 `testkit.py`（`dataset` / `serve` / `screens` / `perf` / `validate` / `regression`）；`mock_sources.py` 提供 WebDAV、苹果CMS、HLS、EPG；`fixtures/generate_images.swift` 生成带 EXIF 的照片与海报；`screens/screens.json` 是截图页面清单与 AI 文档入口 |

`Vendor/` 下的 `ffmpeg/`、`ffmpeg-dv/` 都是 `build.sh` 现场生成或下载的，不进版本库。

---

## 3. 十四个 target

`Package.swift` 里 `Luma` 是唯一可执行 App，其余是共享库与命令行检查器；iPhone / iPad 通过 `Apps/project.yml` 链接这些库。

| target | 类型 | 路径 | 依赖 | 备注 |
| --- | --- | --- | --- | --- |
| `Luma` | executable | `Sources/Luma` | `LumaCore` `PlaybackCore` `LumaContentCore` `LumaDomain` `LumaPersistence` `LumaAI` `LumaUI` `LumaMemories` | 链接 sqlite3 / NetFS / Photos |
| `LumaCore` | library | `Sources/LumaCore` | — | 纯算法，无 UI、无 IO |
| `PlaybackCore` | library | `Sources/PlaybackCore` | — | 仅 Foundation + AVFoundation + AVKit |
| `LumaContentCore` | library | `Sources/LumaContentCore` | `LumaCore` `PlaybackCore` | 只有契约，没有实现 |
| `LumaDomain` | library | `Sources/LumaDomain` | `LumaCore` `PlaybackCore` `LumaContentCore` | 模型 / 查询描述 / 格式判定，无 AppKit、无 IO |
| `LumaPersistence` | library | `Sources/LumaPersistence` | `LumaDomain` `LumaCore` `LumaContentCore` | SQLite 与图库 / 电视 / 资源站库表 |
| `LumaAI` | library | `Sources/LumaAI` | `LumaDomain` | 模型后端契约 / OpenAI 兼容实现 / 提示词上下文 / 工具定义 |
| `LumaUI` | library | `Sources/LumaUI` | `LumaDomain` `LumaCore` | 设计 token / 通用视图修饰器 / 照片网格与缩略图组件 / 拖放 · 键盘 · 窗口胶水 |
| `LumaMemories` | library | `Sources/LumaMemories` | `LumaDomain` `LumaContentCore` | 回忆影片：生成 / 导出 / 全窗口播放，宿主能力靠注入 |
| `TestSupport` | library | `Tests/TestSupport` | — | 命令行断言记录器 |
| `LumaCoreChecks` | executable | `Tests/LumaCoreChecks` | `TestSupport` `LumaCore` `PlaybackCore` | 命令行断言 |
| `LumaContentChecks` | executable | `Tests/LumaContentChecks` | `TestSupport` `LumaContentCore` `PlaybackCore` | 命令行断言 |
| `LumaDataChecks` | executable | `Tests/LumaDataChecks` | `TestSupport` `LumaDomain` `LumaPersistence` | 领域模型与 SQLite 边界断言 |
| `LumaAIChecks` | executable | `Tests/LumaAIChecks` | `TestSupport` `LumaAI` `LumaDomain` | AI 能力契约断言 + L1 任务卡 / L2 轨迹 / L3 模型在环 |

---

## 4. `Sources/Luma` 目录清册

5 个一级目录：`App` / `Features` / `Services` / `Store` / `UI`。
`LumaDomain` / `LumaPersistence` / `LumaAI` / `LumaUI` / `LumaMemories` 是独立 target，清单见 §4.3。
下面按目录列全部文件——**新增文件就加在这里**。

### 4.1 `App/`（6）

```
AboutWindowView.swift      LibraryPickerView.swift   LibrarySetupView.swift
LumaApp.swift              RootView.swift
Shortcuts/ShortcutCatalog.swift
```

- `LumaApp`：`@main`、窗口与菜单、启动流程（是否进建库引导 / 选库面板），也是组合根：注入 `LibraryUserInteraction` 等端口。
- `RootView`：主界面骨架、覆盖层（查看器 / 搜索 / 播放器）的门禁；`store.needsLibrarySetup` 为真时直接渲染 `LibrarySetupView`。
- `Shortcuts/ShortcutCatalog`：快捷键清单与帮助页数据源。

### 4.2 `UI/`（13，通用界面层）

```
Components/    AnimatedImageView.swift   Components.swift          PhotoContextMenu.swift
               PhotoThumbnailLoader.swift
Platform/      PhotoPicker.swift         PrintSupport.swift
Shared/        AppKitLibraryUserInteraction.swift                 LibraryInteraction.swift
               LumaStateViews.swift       ModuleReadoutBar.swift    SourceErrorView.swift
               SourceJobStatusBar.swift   SourceTransferMenu.swift
```

- `Components/`：跨页面复用的通用视图组件。`PhotoThumbnailLoader` 是**唯一**取图管线（缓存命中、快速层、目标档位与取消），由 `LumaApp` 组合根注入给 `LumaUI` 的 `PhotoThumbnailView`；`ThumbnailPurpose` 四种：`.grid(maxPixel:)` `.cover(_:)` `.filmstrip(_:)` `.preview(_:)`。`PhotoContextMenu` 是网格 / 列表共用的右键菜单实现（菜单项全部是 Store 业务动作，所以留在 App）。
- `Platform/`：需要 Store 或 App 服务的系统胶水——系统照片选择器（`PhotoPicker`，注入 `LibraryStore`）与打印（`PrintSupport`，依赖 `ImageLoader`）。零依赖的拖放 / 键盘 / 窗口访问、照片网格组件已移入 `LumaUI`（见 §4.3.3）。
- `Shared/`：页面级共享视图 + 交互端口。`LibraryInteraction` 定义文件面板 / 确认弹窗的协议与请求模型；`AppKitLibraryUserInteraction` 是其 AppKit 实现，由 `LumaApp` 组合根注入，Store 不直接创建弹窗。
- 网格布局 / 单元格 / 框选不在这个目录，在 `LumaUI`（见 §4.3.3）。

### 4.3 `Sources/LumaDomain`（独立 target，42 个文件）

```
AIAgentModels              AssetOverlay               BeautyRecommendation
CacheRecords               CatalogDiscoveryModels     CatalogModels
CatalogPageSnapshot        CinemaModels               CloudBrand
CloudIndexState            CloudInsight               CloudModels
CloudPhotoEXIF             CloudWizardModels          Duplicates
ExportOptions              FavoritesDigest            ImportTypes
LibraryData                LibraryHealth              LibraryHealthTuning
LibraryOverview            LibraryVault               LocalPerson
MediaTypeSupport           Models                     NetworkCinemaModels
PersonInsight              PhotoGridSurface           PhotoQuery
PhotoTags                  PlaceInsight               PlaceSupport
RevisitInsight             SceneTags                  SearchQuery
SmartAlbum                 SystemQuery                TVEPGModels
TVModels                   VideoFormats               VideoHub
```

- 只放可序列化模型、查询描述、派生 DTO 与格式判定；不 import AppKit / SwiftUI，不读写文件、不发网络请求。
- `Models.swift`：`SidebarItem`（`library` / `cloudMount(UUID)` / `iptv` …）、`PhotoItem` 等基础模型。
- `PhotoQuery` / `SystemQuery` / `SearchQuery`：三个可下推的查询描述，分别对应自建库、系统图库、搜索。
- `VideoFormats` / `MediaTypeSupport`：导入与网盘浏览共用的媒体类型判定（白名单 + UTType + 蓝光镜像）。
- `PlaceSupport`：坐标校验、地点聚类与 GCJ-02 / BD-09 坐标换算，纯计算。
- `SourceKind`（`library` / `cloudMount` / `cinemaFeed` / `catalogSite` / `iptv`）定义在 `Sources/LumaContentCore/Source/Source.swift`，不在本目录。
- `CatalogProviderKind.supportsNetworkCinema` 在 `CatalogModels.swift`，决定一个资源站是「网络影院」还是「网络资源」。

### 4.3.1 `Sources/LumaPersistence`（独立 target，17 个文件）

```
CatalogDatabase            CatalogPaths              LibraryPaths
MetadataStore              MetadataStore+CloudIndex  MetadataStore+DerivedCache
MetadataStore+Query        PersistenceLog            SQLite
SystemIndex                SystemIndex+Direct        SystemIndex+DirectQuery
SystemIndex+DirectSets     SystemIndex+Metadata      SystemIndex+Query
SystemPhotosLibrary        TVDatabase
```

- `SQLite` 是全仓库唯一 import `SQLite3` 的地方；`MetadataStore` / `SystemIndex` / `TVDatabase` / `CatalogDatabase` 是各领域仓库。
- `LibraryPaths` / `CatalogPaths` 收口所有本地路径；Domain 不得依赖它们（`CatalogPaths` 因此从 Domain 移到这里）。
- `PersistenceLog` 是数据层日志出口，由 `LumaApp` 组合根把 `Diagnostics.record` 注入 `sink`；数据层不得反向引用 App 的 `Diagnostics`。

### 4.3.2 `Sources/LumaAI`（独立 target，12 个文件）

```
AICapability                AIChatProvider             AIChatProviderFactory
AILibraryCatalogTools       AILibraryCinemaTools       AILibraryContext
AILibraryNetworkCinemaTools AILibraryTools             AILibraryTVTools
AITool                      LocalRuntimeScanner        OpenAICompatibleProvider
```

- 只依赖 `LumaDomain`；模型后端契约（`AIChatProvider` / `AIChatRequest` / `AICompletion`）、OpenAI 兼容实现、提示词上下文、能力目录（`AICapabilityCatalog`）与动作注册表（`AICommandRegistry`）都在这里。
- 能力面：`AICapabilityTools` 定义 11 个基础能力的 schema；`AIRef` / `AIEntityResolver` 负责统一引用；`AIUnderstandProjection` 负责证据化理解；`AICapabilityRouting` 把能力翻译成旧工具调用。
- 旧工具 schema 已删除（PR 12）：`AILibraryTools` 只保留 get / understand / navigate / operate 四份能力位定义与参数解析 / 风险判定 / 旧工具名基线；`AILibraryCatalogTools`、`AILibraryCinemaTools`、`AILibraryNetworkCinemaTools`、`AILibraryTVTools` 的定义仍承担 provider 路由，不再进入模型上下文。
- 需要 `LibraryStore` 的执行侧留在 App：`Services/AI/Integrations/AIIntegration.swift`、`Services/AI/Tools/AIToolProviders.swift`（执行分派）、`Store/AI/LibraryStore+AITools*.swift`（各业务域执行）、`Store/AI/LibraryStore+AICapabilities.swift` 与 `LibraryStore+AICommands.swift`（能力适配与 `operate` 执行）。

### 4.3.3 `Sources/LumaUI`（独立 target，10 个文件）

```
DragSupport        KeyboardMonitor           LumaDesign
PhotoCell          PhotoGridHost             PhotoGrids
PhotoMarqueeSelection                        PhotoThumbnailView
ViewSupport        WindowAccessor
```

- 只依赖 `LumaDomain` / `LumaCore`，不依赖 Store 或任何功能模块；跨 target 成员统一用 `package` 标注，不再逐个写 `public`。
- `LumaDesign`：`LumaMetrics`（间距 / 圆角 / 侧边栏尺寸）、`LumaBrand`（官网六色与渐变）、环境光背景、磨砂卡片 / 胶囊、行高亮、面包屑。
- `ViewSupport`：`searchableIf` 与 `PhotoColorLabel` / `PhotoFlag` 的展示色。
- `DragSupport` / `KeyboardMonitor` / `WindowAccessor`：站内拖拽、窗口级按键监听与粘贴快捷键兜底、窗口尺寸访问。
- `PhotoThumbnailView`：`ThumbnailPurpose` + 组件本体；取图走 `ThumbnailLoaderRegistry` 的一次闭包调用，管线（缓存 / 快速层 / 解码 / 取消）仍在 App 的 `PhotoThumbnailLoader`，由 `LumaApp` 组合根注入，性能路径不变。
- `PhotoGridHost`：网格组件与宿主的唯一交互面——展示参数（`thumbSize` / `smallCoverRadius` / `accentColor` / `metadata` / 动效 / `photoOpenMode`）+ 选中 / 堆叠 / 点击 / 拖放 / 右键菜单闭包。组件只读这里、不感知 `LibraryStore`。
- `PhotoCell` / `PhotoGrids` / `PhotoMarqueeSelection`：单元格、四种网格（正方形 / 完整比例 / 瀑布流 / 列表）与空白框选；`GridLayout` / `ThumbnailSizing` 仍来自 `LumaCore`，布局与档位不变。
- App 侧桥接：`Store/Shared/LibraryPhotoGridBridge.swift` 把 `LibraryStore` / `AppSettings` / `SelectionModel` 的值与动作填进 `PhotoGridHost`，由 `LumaApp` 在根视图注入一次；右键菜单实现留在 App（`UI/Components/PhotoContextMenu.swift`）。
- 依赖 Store 的界面胶水仍留在 `UI/Platform/`：`PhotoPicker`（注入 `LibraryStore`）、`PrintSupport`（依赖 `ImageLoader`）。

### 4.3.4 `Sources/LumaMemories`（独立 target，6 个文件）

```
Memories        MemoryExporter            MemoryFrameLoader
MemoryMovieView MemoryHost
Trips
```

- 回忆影片的完整功能片：`MemoryBuilder` / `TripBuilder` 生成候选，`MemoryExporter` 渲染无声 mp4，`MemoryMovieView` 是全窗口播放界面。
- 不依赖 `LibraryStore`：视图只面向 `MemoryHost`（任务中心 + 提示 + 关闭回忆），取图走 `MemoryFrameLoader`，两者都由组合根注入。
- `Luma` 侧适配：`Store/Shared/LibraryStore+FeatureHosts.swift` 实现 `MemoryHost`，`LumaApp.init` 把 `ImageLoader.displayImage` 注入 `MemoryFrameLoader.load`。
- 这是 Feature target 的试点模式：功能模块自包含视图与服务，App 只实现宿主协议与调用点。

### 4.4 `Features/`（21 个子目录，194 个文件）

```
AI/            AIAssistantView
Atlas/         AtlasArchiveView · AtlasPersonDetailView · AtlasDomesticView
               AtlasConstellationView · AtlasDiscoverView · AtlasGalleriesView
               AtlasHubView · AtlasHubTabs · AtlasPeopleAnalysis · AtlasTheaterView · AtlasWorksView
Catalog/       CatalogAvatarView · CatalogCalendarView · CatalogChannelComponents
               CatalogChannelView · CatalogDetailView · CatalogFollowingView
               CatalogHistoryView · CatalogHubView · CatalogPalette
               CatalogPersonProfileView · CatalogPlaylistViews · CatalogPlaylistsView
               CatalogRankingView · CatalogResourceConsole · CatalogSidebarRow
               CatalogSourceEditorSheet · CatalogSourcesOverviewView
               CatalogTalentLibraryView · CatalogWizardView
Cinema/        CinemaArtworkPicker · CinemaCardViews · CinemaDetailSupport
               CinemaDetailView · CinemaLibraryView · CinemaLibraryView+CardMode
               CinemaLibraryView+Folders · CinemaLibraryView+List
               CinemaLibraryView+Shelves · CinemaLibraryView+States
               CinemaLibraryView+Wall · CinemaMatchSheet · CinemaPanels
               CinemaPersonViews · CinemaPosterCards · CinemaSeriesDetailView
               CinemaSheets · CinemaShelfViews · CinemaToolbarConsole
               CinemaTrailerOverlay
Cloud/         CloudBrandIcon · CloudStoragesCinemaView · CloudStoragesHub
               CloudStoragesPhotosView · CloudViews · CloudWizard
               CloudWizard+AList · CloudWizard+Cookie · CloudWizard+OAuth
               CloudWizard+SMB · CloudWizard+WebDAV
Collections/   CollectionAlbumComponents · CollectionOverviewViews · CollectionsView
               FavoritesDigestView · KeywordGalleryView · LibraryHubView
               SystemCollectionsView · TripStoryView
Compression/   PhotoCompression
Editor/        EditAdvanced · EditPoster · EditPro · EditState+Beauty
               EditStudio · PhotoEditor
Gallery/       DeleteConfirmView · DuplicatesView · GalleryChrome
               GalleryView · GalleryView+Chrome · GalleryView+Content
               GalleryView+Keyboard · GalleryView+ModuleReadout
               GalleryView+VideoHub · SearchResultsPage
               TimelineOverviewView
Import/        ImportView
Maps/          FootprintPlaybackView · MapCanvas · MapPlaceGridView
               PhotoMapView · PlaceDetailView · PlaceStatisticsView
NetworkCinema/ NetworkCinemaDetailView · NetworkCinemaHubPages
               NetworkCinemaHubView · NetworkCinemaPersonView
               NetworkCinemaSidebarRow
Organize/      BatchChangeView · BeautyRecommendView · ExportOptionsView
               LibraryHealthView · OrganizeStudioView · SmartAlbumEditorView
People/        PeopleLocalView · PersonInsightViews · PersonMapPanel
Revisit/       RevisitView
Search/        SearchPanel
Settings/      AboutBrandHeroView · AppModules · AppSettings
               CinemaSettingsSection · LocalModelsSettingsSection
               ProductizationSettingsView · SettingsKeys · SettingsModels
               SettingsView · ShortcutSettingsView · VaultSettingsView
Shared/        LumaStateViews · ModuleReadoutBar · SourceErrorView
               SourceJobStatusBar · SourceTransferMenu
Sidebar/       CloudMountDetailView · CloudMountSidebarRow · NamePromptSheet
               SidebarDropSupport · SidebarSectionComponents
               SidebarStateStorage · SidebarView · SourceSidebarRow
               SystemFolderOrganizeSheet · SystemToolsSheet
TV/            TVBrand · TVHubView · TVRecordingsPanel · TVSourceWizardView
               TVTimeRingStage
Videos/        VideoHoverPreview · VideoHubView
Viewer/        FilmstripView · InfoPanelView · LivePhotoLayerView
               PhotoViewer · ShortcutHelpView · SlideshowView
               TVChannelActions · TVPlaybackOverlay
               VideoPlayback · VideoPlaybackUI · VideoScrubThumbnails
```

分工要点：

- `Gallery/` 是图库主界面：`GalleryView` 是容器（网格 / 工具栏 / 拖放 / 框选），`+Content` `+Chrome` `+Keyboard` `+ModuleReadout` `+VideoHub` 是它的扩展；`SearchResultsPage` 是搜索结果页（虽然叫 Search，但它属于图库页）。四种网格布局已上移到 `LumaUI`（见 §4.3.3）。
- `Viewer/` 同时承载图片查看器与视频播放界面：`PhotoViewer`、`FilmstripView`、`InfoPanelView`、`SlideshowView` 是图片侧；`VideoPlayback` / `VideoPlaybackUI` / `VideoScrubThumbnails` / `TVPlaybackOverlay` 是视频侧。
- `Catalog/` = 网络资源（站点聚合、海报墙、详情、演员、片单、追更）；`NetworkCinema/` = 网络影院（影视源聚合）；两者数据源同类但页面不同，不要互相引用视图。
- `Settings/AppModules.swift` 定义 `AppModule` 的 5 个模块（`library` / `cloud` / `catalog` / `television` / `cinema`），控制侧边栏入口、搜索来源与文案；关闭模块不删数据。星图不在这里：它由资料库是否加载决定。
- `Atlas/` = 拾光星图（资料库 × 网络资源的大结合，六个看法：发现 / 星图 / 影院 / 作品集 / 图集 / 人物）。它不是模块开关：安装包不内置 `catalog.sqlite`，用户从菜单「文件 › 星图 › 加载星图资料库…」选中并校验通过后，侧边栏入口与搜索来源才出现；卸载后一起消失。人物页分列表与详情两级：列表逐个看；详情是四栏（身份 / 作品 / 关系 / 笔记），作品栏同时承载影像与图集并分页，关系限 1 跳；「胸型谱」把罩杯拟人成全身女性剪影（初樱→山峦，`AtlasBustGlyph` + `AtlasFemaleFigureShape`，胸部随杯变化，并给出该杯平均胸围）；「身高谱」一排女性剪影站在同一条地平线（同一套身形）；「标签星座」把 tags 分成身材 / 长相 / 气质 / 风格四片星区，每个标签都画成一个对应的小人（`AtlasTagMotif` / `AtlasTagGlyph`：罩杯身形、头像、姿态、道具）并给共现；「作品量」五档（殿堂 / 常青 / 高产 / 活跃 / 新人）。花名册与分析结果共用 `AtlasPersonSort` 排序（作品数 / 身高 / 罩杯 / 名字 / 出生），标签另有按人数 / 名称切换。各视角的结果卡点一下回档案并自动加载在线资源，右侧 ↗ 直接去图集站找她。这些分面全部落到 SQL（`rosterPeople` / `rosterCount` / `cupFacets` / `heightBands` / `tagFacets` / `cupHeightMatrix` / `workTierFacets`），筛选结果与图上的计数同源；档案里的三围用 60–110cm 小尺子画。它与 `Catalog/`（网络资源）的耦合点只有两处：`AtlasOnlineStore` 用 `CatalogSearchSupport` 跨源抓视频 / 图集（带 7 天缓存），点开时写入 `CatalogBrowserModel.pendingInlineItem` 并 `navigate(.catalogSource)`；视图层不引用 `Catalog/` 的页面。

### 4.5 `Services/`（19 个子目录，151 个文件）

```
AI/            Integrations/ · Media/ · Tools/
AI/Integrations/ AIIntegration
AI/Media/      AIImageEncoder · AIKeychain
AI/Tools/      AIToolProviders
App/           Diagnostics · UpdateChecker
               UIBenchmarkRunner · UIPerformanceMonitor · UIPerformanceMetrics
Catalog/       AvgleCatalogProvider · AvpleCatalogProvider · CatalogArtworkCache
               CatalogArtworkMemory · CatalogClient · CatalogCrypto
               CatalogMaintenance · CatalogNameDictionary
               CatalogNameParser · CatalogPersonInfoService
               CatalogSnapshotStore · CatalogStore · FoFoCatalogProvider
               FoFoCloudflareGate · HuangguoAddressResolver
               HuangguoCatalogProvider · IKanPPCatalogProvider
               IYFCatalogProvider · JavClCatalogProvider · JavGGCatalogProvider
               MacCMSCatalogProvider · MadouCatalogProvider · MissavCatalogProvider
               NinetyOneCatalogProvider · NinetyOnePornaCatalogProvider
               QuanjiCatalogProvider · RouHLSProxy · RouVideoCatalogProvider
               ShiseCatalogProvider · WebCatalogSupport · XszCatalogProvider
               CatalogAvatarStore · CatalogPortraitLoader
Cinema/        AssrtSubtitleClient · CinemaArtworkCache · CinemaIntroDetector
               CinemaIntroOnline · CinemaKeychain · CinemaMetadataSource
               CinemaNFO · CinemaScraper · DoubanClient · DoubanTrailerClient
               NetworkCinemaSnapshotStore · OpenSubtitlesClient
               SubtitleProviderService · TMDBClient · TVDBClient
Cloud/         AliyunCookieAuth · CloudEXIF · CloudProviders · CloudScanner
               CloudSecretStore · CloudSupport · CloudThumbnailResult
               JPEGMetadata · Pan115Drive · QuarkDrive · SMBClient
               WebDAVClient · WebDAVResourceLoader
Compression/   PhotoCompressor
Import/        ImportCandidate · ImportService
Infrastructure/ KeychainAccess · LumaKeychainVault · SourceTransfer
Library/       LibraryOverviewService · LibraryVaultService · LocalCinemaWatcher
Media/         ArtworkCache · EditLUTLoader · FFmpegPrewarm · ImageLoader
               ImageTransform · ObjectDetector · PersonAvatarLoader
               PersonPalette · PhotoBeauty · PhotoHasher · PhotoIntelligence
               PhotoKitBridge · PhotoKitThumbnailProvider · PhotoQuality
               RawSupport · SigLIPEngine · SigLIPTokenizer
               ThumbnailFileIndex · VideoSupport
Maps/          BaiduTileService
Models/        ModelInstaller · ModelManifest · ModelRegistry
People/        FaceClustering
Places/        WorldCityIndex
Playback/      PlaybackSourceResolver · SourcePlaybackProgressStore
Search/        LibrarySearchCrossLibrary · SearchCenter · SearchProviders
               SearchSessionStore · SearchTypes
TV/            IPTVService · TVCatchupURL · TVClipRecorder
               TVEPGService · TVLogoCache · TVPreviewCache · TVReminderCenter
UseCases/      CinemaMetadataEnricher · ContentRepositories
               EnrichedContentRepository · LibraryIngestService
               NetworkCinemaMetadataEnricher · SnapshottedContentRepository
               SourceContentCache · SourceErrorMapper · SourceSessions
Video/         DisplayModeMatcher · EmbeddedSubtitleLoader · NowPlayingCenter
               PlaybackCoreBridge · SubtitleLoader
```

边界：

- 数据仓库（SQLite / 图库元数据 / 系统索引 / 三套库表）在独立 target `LumaPersistence`，本目录只留服务与编排。
- AI 的模型后端契约、OpenAI 兼容实现、提示词上下文与工具定义在独立 target `LumaAI`；本目录 `AI/` 只留需要 `LibraryStore` 的执行侧。
- `Library/` 是图库服务；`Media/` 是解码与视觉计算；`Cloud/` 是协议；`Catalog/` 是资源站抓取；`Cinema/` 是刮削与字幕；`TV/` 是 IPTV；`Video/` 是播放器的 App 侧胶水（把 `PlaybackCore` 接到 UI 与系统能力）。
- `Infrastructure/` 只放系统能力适配（Security.framework 钥匙串、分享文件编解码），不持有业务状态；`UseCases/` 放跨模块业务编排（内容仓库包装、快照缓存、元数据补全、入库、会话适配、错误归一）。
- `Services/Infrastructure/KeychainAccess.swift` 是全应用唯一直接调用 Security.framework 的地方；`LumaKeychainVault` 在其上做统一凭据保险库。
- `Services/App/UpdateChecker` 是唯一对外网络访问（GitHub Releases）；`Diagnostics` 生成不含照片与凭据的诊断报告。
- `Services/App/UIBenchmarkRunner` 只在 `LUMA_UI_BENCH` 环境变量下运行，正常启动不注册 display link、不采样图片加载；`UIPerformanceMonitor` 采样帧间隔并驱动 NSScrollView，`UIPerformanceMetrics` 记录缩略图 / 海报加载耗时。

### 4.6 `Store/`（89 个文件，其中 62 个 `LibraryStore+*` 扩展；按领域分 8 组）

```
Library/   LibraryStore.swift
           LibraryStore+Beauty · +Burst · +CompressionExport · +Deletion
           +EditorStyle · +Favorites · +Hashing · +Health · +Import
           +Intelligence · +Maintenance · +Metadata · +Organize · +Paging
           +People · +PlaybackHooks · +Query · +Revisit · +SearchBridge
           +Selection · +Stacking · +SystemAlbums · +SystemCache
           +SystemImport · +SystemLibrary · +SystemMedia · +Undo
           +Vault · +VideoHub · +Viewer
           SelectionModel · ViewerModel
AI/        LibraryStore+AIAgent · +AICinemaTools · +AIContext
           +AINetworkCinemaTools · +AITools · +AIToolsCatalog · +AIToolsCinema
           +AITVTools
Atlas/     AtlasCatalogLibrary · AtlasDatabase · AtlasOnlineStore · AtlasStore
Catalog/   CatalogBrowserModel · CatalogBrowserModel+Discovery · LibraryStore+Catalog
Cinema/    LibraryStore+Cinema · +CinemaBrowse · +CinemaDetail · +CinemaFiles
           NetworkCinemaModel
Cloud/     CloudBrowserModel
           LibraryStore+AliyunCookie · +Cloud · +CloudCache · +CloudInfo
           +CloudInsight · +CloudLocal · +CloudSnapshot · +Pan115 · +Quark
Shared/    LibraryPhotoGridBridge · LibraryStore+FeatureHosts · +SourceJobs
           +SourceRegistry · SourceHubModel
TV/        IPTVBrowserModel · LibraryStore+TV
```

**分组规矩**：`Library/` 是图库本身的读写与派生（默认落点）；其余目录只放该领域的扩展与状态对象，跨领域共用逻辑放 `Shared/`。

独立状态对象（各自 `@Observable`，避免一张照片的选择触发整页重算）：

```
AtlasCatalogLibrary · AtlasOnlineStore · AtlasStore · CatalogBrowserModel · CatalogBrowserModel+Discovery · CloudBrowserModel
IPTVBrowserModel · NetworkCinemaModel · SelectionModel
SourceHubModel · ViewerModel
```

**扩展的硬规矩**：存储属性只能写在 `LibraryStore.swift`（Swift 的 extension 不能声明存储属性）；新领域一律新建 `LibraryStore+Xxx.swift`，不要塞回主文件。

---

## 5. 分层与依赖方向

```
Luma (SwiftUI / AppKit / Store / Services)
 ├─ LumaMemories     ── LumaDomain ── LumaContentCore ── PlaybackCore ── LumaCore
 ├─ LumaUI           ── LumaDomain ── LumaCore
 ├─ LumaAI           ── LumaDomain
 ├─ LumaContentCore  ── PlaybackCore ── LumaCore
 ├─ LumaDomain       ── PlaybackCore ── LumaCore
 ├─ LumaPersistence  ── LumaDomain ── LumaContentCore ── LumaCore
 └─ LumaCore
```

- `LumaMemories` / `LumaUI` / `LumaAI` 只向下依赖 Domain / ContentCore / Core；需要 App 能力时用宿主协议或注入出口（`MemoryHost` / `MemoryFrameLoader` / `PhotoGridHost` / `ThumbnailLoaderRegistry` / `PhotoTagCatalog.resourceResolver`），不得反向引用 Store。

- 依赖只向下。UI 不直接 import `PlaybackCore` 的内部类型，统一走 `Services/Video/PlaybackCoreBridge`。
- Luma 内部固定为 `Features → Store → Services（UseCases → Infrastructure）→ LumaPersistence（MetadataStore / SystemIndex / TVDatabase / CatalogDatabase / SQLite）→ SQLite / 文件 / 网络`；`LumaPersistence` 只依赖 `LumaDomain` 与路径入口，不得反向引用 Store、Services 或视图。
- `LumaDomain` 只依赖 `LumaCore` / `PlaybackCore` / `LumaContentCore`；跨回 Luma 时一律通过组合根注入（`PersistenceLog.sink`、`PhotoTagCatalog.resourceResolver`）。
- `PlaybackCore` 不碰文件路径、不写日志、不读 UserDefaults：缓存目录、ffmpeg 路径、日志与进度落盘由 App 注入。
- `LumaContentCore` 只有契约：`Source` / `SourceSession` / `Content` / `PlaybackContract` / `PlaybackCoordinator` / `ContentSnapshot` / `SourceRevision` / `SourceJob` / `CommandPolicy` / `HTTPTransport` / `SourceError` / `M3U` / `IngestService`。
- 具体源实现留在 `Luma/Services/*`，不要往 `LumaContentCore` 里加协议实现。

---

## 6. 状态与数据流

```
SwiftUI View ──读 @Published / 调方法──▶ LibraryStore(@MainActor) ──▶ MetadataStore(Luma.sqlite)
      │                                        │
      │                                        └──▶ LibraryPaths（本地文件）
      ├── PhotoThumbnailView / PhotoCell(LumaUI) ◀── ThumbnailLoaderRegistry ◀── PhotoThumbnailLoader ◀── ImageLoader ◀── LibraryPaths / CloudPaths / 网络
      └── PhotoGrids(LumaUI) ◀── PhotoGridHost ◀── LibraryPhotoGridBridge ◀── LibraryStore / AppSettings / SelectionModel
```

- **唯一状态源**：`LibraryStore`（`@MainActor` + `ObservableObject`，见 `Store/Library/LibraryStore.swift`）。
- 视图不持有照片 / 相簿数组，不自己开数据库、不自己拼路径；总数用 `store.visibleCount` / `visibleVideoCount`，不要用 `visiblePhotos.count`（分页窗口下两者不同）。
- 视图 → Store 单向调用；Store 不持有任何 View。跨视图通信用 `@Published` 状态（`viewerID`、`showLibraryPicker`、`pendingLibraryOpen`、`needsLibrarySetup` 等）。
- 唯一落盘入口：元数据走 `MetadataStore`（由 `LibraryStore.save()` 触发）；文件走 `LibraryPaths` / `CloudPaths` 提供的 URL，且只允许在 Store / `ImportService` / `ImageLoader` 里做。
- 唯一路径入口：`LibraryPaths`（本地与图库内缓存）、`CloudPaths`（`Services/Cloud/CloudSupport.swift`，网盘缓存）。视图层不得拼路径。
- **取流分两条路，互不依赖**：`local://`（本机文件）与 `source://<源ID>/`（本端直连的资源站 / 网盘 / WebDAV / SMB / IPTV / Emby）由本端自己解析，不经过主机；只有 `host://<主机ID>/` 才走主机聚合接口。主机不可达时只应让 `host://` 这一段失效，不能把影视 / 电视模块整体置灰（详见 §13.1）。

### 6.1 设置作用域

| 作用域 | 存放 | 例子 |
| --- | --- | --- |
| App 级 | `UserDefaults`（`Features/Settings/AppSettings`） | 默认网格密度、动效、诊断开关 |
| 图库级 | 当前图库 `Luma/database/Luma.sqlite` 的 `settings` 表 | 外观 / 强调色、视图状态、导入选项、缓存预算、系统图库连接、网盘挂载、AI 配置与对话、影院与电视开关 |

`AppSettings` 持有 `libraryReader` / `libraryWriter` 两个闭包（由 `LibraryStore` 注入）：有图库时读写 `settings` 表，没有图库时退回 `UserDefaults`。切库由 `reloadPerLibraryState()` 整体重读，所以主题会跟着图库变。

新增设置项先判断作用域：跟图库走的写 `settings` 表，跟 App 走的写 `AppSettings`。

---

## 7. 图库文件布局与迁移

```
My.photoslibrary/                     # 官方库的情况
├── database/Photos.sqlite            # Apple 的库（只读）
├── originals/ · resources/           # Apple 的原图与派生图（只读）
├── scopes/cloudsharing/              # 共享相簿
└── Luma/                             # 拾光的旁挂数据，一律写这里
    ├── database/Luma.sqlite          # 自建库的元数据 + 图库级 settings
    ├── originals/                    # 自建库原图
    ├── resources/derivatives         # 自建库缩略图与派生图
    ├── resources/renders             # 编辑结果
    ├── resources/transcodes          # 转码产物
    ├── resources/backups             # 备份（Vault）
    ├── resources/presets.json        # 用户编辑预设（跟库走）
    ├── resources/luts/               # 导入的 3D LUT
    ├── resources/catalog/            # 网络资源的源、续看、片单、更新日历
    ├── resources/tv/Television.sqlite# 网络电视源与频道
    ├── resources/tv/playlists/       # 复制进库的 M3U
    ├── resources/system-cache/       # 系统图库扫描结果 + import-manifest.json
    ├── cloud/thumbs/                 # 网盘缩略图
    ├── tv-logos/ · tv-previews/      # 台标与预览图
    └── source-snapshots/             # 网络源内容快照
```

**刻意不放在图库里的两处**（都落在 `~/Library/Application Support/Luma/resources/`）：

- `system-thumbs/`：系统图库的格子小图。图库常在外置盘上，为每个格子往同一块盘写小文件会拖慢滚动。
- `system-index/SystemIndex-<hash>.sqlite`：系统图库的只读索引库，按图库路径哈希命名，可以同时缓存多个系统图库。

迁移与定位规则：

- 当前图库的真源是 `Application Support/Luma/ContainerPath.txt`（`LibraryPaths.bootstrapFile`）；最近图库记录在 `UserDefaults["settings.recentLibraries"]`（`LibraryPaths.recentLibrariesKey`）。
- 只有 `LibraryPaths.requiresLibrarySetup` 为假才允许创建数据；`needsLibrarySetup == true` 时 `LibraryStore` 不打开 `MetadataStore`，`RootView` 用 `LibrarySetupView` 挡住界面。
- 切库必须走 `LibraryStore.activateLibrary(_:)`（`LibraryStore+SystemLibrary.swift`），不要手搬文件。
- 旧版 `private/com.lijialong.photosclone/` 与摊在库根的数据由 `LibraryPaths.migrateSidecarToLibraryRootIfNeeded` 幂等上移；旧库路径 / 旧文件名由 `existingMetadataFile(in:)` 兼容读取。
- **迁移 SQLite 禁止直接搬 `-wal` / `-shm`**：先把三件套复制到临时目录、`wal_checkpoint(TRUNCATE)` 合并，再只搬主库文件。`LibraryPaths.migrateMetadataFileIfNeeded` 已经这么做，不要另写一套。
- 官方库的缩略图优先复用 `resources/derivatives/<首字符>/<UUID>_1_105_c.jpeg`（视频是 `_1_102_o.jpeg`），共享相簿走 `scopes/cloudsharing/...`，缺失才生成到 `system-thumbs/`。

---

## 8. 数据层

项目里有 4 个 SQLite，职责完全分开：

| 库 | 位置 | 谁写 |
| --- | --- | --- |
| `Luma.sqlite` | 图库内 `Luma/database/` | `MetadataStore`（自建库元数据、系统库识别缓存、网盘缓存、影院条目、图库级设置） |
| `Television.sqlite` | 图库内 `Luma/resources/tv/` | `TVDatabase` |
| `SystemIndex-<hash>.sqlite` | `Application Support/Luma/resources/system-index/` | `SystemIndex`（系统图库只读索引） |
| `catalog.sqlite` | 用户选择的位置（不随包内置） | `CatalogDatabase` / 星图只读；路径存在 `UserDefaults["atlas.catalogPath"]` |

### 8.1 `MetadataStore` 的表（16）

```
assets  folders  albums  album_assets  settings
people  person_assets  scanned_faces
asset_analysis  asset_overlays
system_analysis  derived_reports
cloud_assets  cloud_people  cloud_person_assets
cinema_entries
```

| 表 | 用途 |
| --- | --- |
| `assets` | 自建库媒体：文件名、原始文件名、时间、大小、相机 / 镜头、GPS、时长、宽高、哈希等 |
| `folders` / `albums` / `album_assets` | 文件夹、相簿、相簿关系（含手动排序） |
| `settings` | 图库级键值：视图状态、连接、主题、AI 配置… |
| `people` / `person_assets` / `scanned_faces` | 人物、人物照片、已扫描人脸 |
| `asset_analysis` | 端侧识别结果（场景、OCR、特征） |
| `asset_overlays` | 拾光补充元数据：收藏、隐藏、关键词、标题等，不改 Apple 的表 |
| `system_analysis` | 系统图库识别缓存，按 `library_path` 分区 |
| `derived_reports` | 派生报告缓存（体检、美化、收藏摘要），按范围 key + signature |
| `cloud_assets` / `cloud_people` / `cloud_person_assets` | 网盘 EXIF、识别、特征、查看记录、人物，按 `mount_id + path` |
| `cinema_entries` | 本地 / 网盘影院刮削条目 |

`MetadataStore+CloudIndex` 另建 3 张网盘目录索引表：`cloud_index_folders`、`cloud_index_assets`、`cloud_index_state`（各自带 parent / captured 索引）。

主要索引：`assets` 的 `captured_at`、`added_at`、`deleted_at`、`content_hash`、`rating`，四个「live」组合索引（captured / added / size / title + id），`album_assets(album_id)` 与 `(asset_id)`，`system_analysis(library_path)`，`cloud_assets(mount_id)`。

### 8.2 `TVDatabase` 的表（3）

`tv_playlists`、`tv_channels`（带 `idx_tv_channels_source(playlist_id, position)`）、`tv_settings`。

### 8.3 写入纪律

- 元数据写入统一走 `LibraryStore.save()`，业务代码不直接开 SQLite。
- 任何缓存都必须带失效条件：系统库用 `systemCacheSignature`（`Photos.sqlite` 大小 + 修改时间），网盘用远端文件大小，断开挂载时 `purgeCloudAssets`。
- 查询构建器 `PhotoQuery`：范围 / 筛选 / 关键词 / 排序 / 评分 / 旗标 / 色标全部下推 `MetadataStore+Query`。

### 8.4 `SystemIndex` 的两种模式

| 模式 | 入口 | 行为 |
| --- | --- | --- |
| 直连 | `SystemIndex.openDirect` | 只读连 `Photos.sqlite`，实时查询；`+DirectQuery` 出 SQL，`+DirectSets` 处理连拍 / 相簿 / 人物 / 导入会话 |
| 索引 | `SystemIndex` + `system-index` 缓存 | 把关键字段同步到本机索引库，查询走 `SystemIndex+Query`；签名变化即重建 |

- 相簿 / 文件夹 / 人物是纯元数据，先由 `albumMetadata` / `peopleMetadata` 读出来展示，扫描完成后再替换。
- 拾光补充数据以 overlay 合并展示；**绝不写 Apple 的表**。真实编辑 / 删除 / 相簿写回只能经 `PhotoKitBridge`。
- 直连模式的日期条件必须直接比较 `ZDATECREATED`（Core Data 秒）；写成表达式会失去 Apple 的日期索引（实测 0.37s → 66s）。

---

## 9. 查询、分页与渲染

| 常量 | 值 | 位置 |
| --- | --- | --- |
| `LibraryStore.windowThreshold` | 5000 | `LibraryStore.swift` |
| `LibraryStore.windowPageSize` | 600 | `LibraryStore.swift` |
| `LibraryStore.systemStreamDisplayLimit` | 40 000 | `LibraryStore+SystemLibrary.swift` |
| `GalleryView.systemRenderLimit` | 1200（每次 +1200） | `GalleryView.swift` / `+Content` |
| `LibraryStore.thumbnailPrewarmLimit` | 300 | `LibraryStore+Organize.swift` |
| `LibraryStore.cloudPeoplePageSize` | 300 | `LibraryStore+CloudInfo.swift` |
| `LibraryStore.largeVideoBytes` | 300 MB | `LibraryStore+Health.swift` |

- 本地图库超过 5000 张且处于「所有照片」网格时启用分页窗口：范围 / 筛选 / 排序下推 SQL，`visiblePhotos` 只持已加载窗口，每页 600。
- 窗口按查询指纹 `query.key` 失效重建；`systemQueryCache` 缓存 `SystemQuery` 与其 key，避免 SwiftUI body 反复拼长 SQL。
- 全量操作用 `index.allIDs(query)` 只取 UUID，再 `photos(ids:)` 每 500 张一批取回。
- 系统图库网格先渲染 1200 张，滚动到底再加 1200（`systemRenderLimit += 1_200`）；索引构建期间用 `systemStreamDisplayLimit` 缓冲先显示。
- 打开相簿 / 文件夹时 `prewarmOpenedCollection` 预热前 300 张**快速层**缩略图。
- 视图层禁止对整库 `filter` / `sorted`；百万级库的 `LIKE '%x%'` 无法走索引，必须放后台任务并接受较慢（这是"结果完整"的代价）。

---

## 10. 搜索

```
搜索框 / ⌘F
  └─ SearchCenter（防抖 260ms；六来源并发；结果流式落地；同词复用）
       └─ SearchProviders.makeAll
            ├─ LibrarySearchProvider        当前库 + 其它已接入图库（跨库只读）
            ├─ CloudSearchProvider          cloud_index_assets / folders
            ├─ CinemaSearchProvider         本地 / 网盘影院索引
            ├─ NetworkCinemaSearchProvider  影视源并发检索
            ├─ TelevisionSearchProvider     频道 + EPG 节目
            └─ CatalogSearchProvider        资源站统一检索
```

- `SearchSection` = 命中数组 + `kindCounts` + `total`；`SearchHitKind` 7 种：`photo` `video` `album` `folder` `person` `scene` `place`。
- **任何来源都不做条数截断**：去掉所有 `prefix(limit)` 与 channelBudget，命中多少返回多少。展示与速度可以优化，但结果必须完整。
- 图库命中字段：文件名 / 原始文件名 / 标题 / 相机镜头 / 地名 / 官方关键词（`ZKEYWORD`）/ 端侧场景标签与 OCR。
- 系统图库把关键词与 AI/OCR 命中换算成资产 UUID，作为该 token 的 OR 条件并入 SQL（`SystemQuery.tokenKeywordIDs`）。
- 关键词查询走 `SystemIndex.nativeKeywordAssetIDs`：先筛小表 `ZKEYWORD` 拿到 PK，再按 PK 关联 `Z_1KEYWORDS` / `ZADDITIONALASSETATTRIBUTES` / `ZASSET`；`limit == 0` 时不拼 LIMIT（整表 join 要 7 秒，先筛小表 0.03 秒）。
- **当前模块不含图库数据时的坑**：浏览网络影院 / 电视 / 资源时，`store` 里没有图库内容（`sidebarItem` 不在系统图库范围、`photos` 为空）。所以 `storeServesLibrary = store.isSystemScope || !store.isNativeContainer`；为假时当前图库也改走只读直连，否则图库来源永远 0 命中。
- 系统图库分页窗口是异步装填的：搜索词一变先清空再跑 SQL。统计前必须 `waitForSystemWindow(store:)`（最多 2.5s，120ms 轮询），否则大库上会瞬间得到「图库 0」并被会话缓存住。
- 跨库打开：`openSearchResultInLibrary(path:pending:)` → 切 / 连目标库 → `consumePendingLibraryOpenIfReady()` 在原查看器打开（`Store/Library/LibraryStore+SearchBridge.swift`）。
- 会话缓存：`SearchSessionStore` 以「关键词 + 来源集合」为键保留最近 **4** 轮，返回搜索页不重跑。
- 已知性能债：文件名与关键词是 `LIKE` 全表扫描。后续可建 FTS 表提速，但不得改变「结果完整」的语义。

---

## 11. 源与模块

- `AppModule`（`Features/Settings/AppModules.swift`）5 个：`library` `cloud` `catalog` `television` `cinema`。每个模块带标题、副标题、关闭说明、SF Symbol、双色渐变、`UserDefaults` key、对应 `SourceKind`。图库模块始终开启。星图不是模块开关：`AtlasCatalogPaths.isLoaded` 决定入口与搜索来源。
- `SourceKind`（`Sources/LumaContentCore/Source/Source.swift`）5 种：`library` `cloudMount` `cinemaFeed` `catalogSite` `iptv`。
- `SourceDescriptor` 是侧边栏统一行模型（`Store/Shared/LibraryStore+SourceRegistry.swift`）；新增来源 = 新增 provider + 注册表条目 + 能力位，不改侧边栏结构。
- 归类看 `CatalogProviderKind.supportsNetworkCinema`（`maccms` / `fofo` / `ikanpp` / `iyf`）：它们只进「网络影院」，不再在「网络资源」重复出现；网盘里的影片随「网络存储」，不算影院模块。
- 侧边栏分区：拾光 / 系统图库 / 网络存储。当前库本身就是官方库（`isNativeContainer`）时，主分区直接展示该库结构。

---

## 12. 权限与写入边界

| 范围 | 读 | 改元数据 / 删除 / 编辑 | 上传 / 重命名 / 新建文件夹 |
| --- | --- | --- | --- |
| 自建图库 | ✅ | ✅ | ✅ |
| 官方库作为**当前图库** | ✅ | 补充元数据写 `asset_overlays`；编辑 / 删除 / 相簿写回经 PhotoKit | ❌ |
| 官方库作为**额外连接**（只读） | ✅ | ❌ | ❌ |
| WebDAV | ✅ | ❌ | ✅ |
| SMB | ✅ | ❌ | ❌ |
| 阿里云盘 / 百度 / 夸克 / 115 | ✅ | ❌ | ❌ |

- 系统图库写入前必须 `prepareSystemLibraryWrite()`（权限 + 样本校验），且 `canWriteSystemOriginals` / `canDeleteSystemPhotos` / `canManageSystemAlbums` 为真。
- 禁止用 SQL 改 `Photos.sqlite`；禁止对额外连接的系统库做真实写入。

---

## 13. 网络、影视与直播

- 网盘：`CloudProviders` + `SMBClient` / `WebDAVClient` / `AliyunCookieAuth` / `Pan115Drive` / `QuarkDrive`；密钥在 `CloudSecretStore`（转调 `LumaKeychainVault`）。
- EXIF：SMB 直读挂载文件；WebDAV 用 `Range: bytes=0-262143`；官方网盘用直链 + Range。结果写 `cloud_assets` 并回填目录缓存（`CloudScanner` / `MetadataStore+CloudIndex`）。
- 资源站：`Services/Catalog/*CatalogProvider`（苹果 CMS、FoFo、爱看、爱壹帆、黄果、MissAV、JavCI、JavGG、麻豆、91 系、视色、AVple、Avgle、全集、肉等），统一经 `CatalogClient` / `CatalogDatabase` / `CatalogSnapshotStore`；海报缓存 `CatalogArtworkCache`（内存层 `CatalogArtworkMemory`）；标题识别走 `CatalogNameParser` + `CatalogNameDictionary`。
- 影院：`CinemaScraper` + `TMDBClient` / `DoubanClient` / `TVDBClient` / `AssrtSubtitleClient` / `OpenSubtitlesClient`，结果落 `cinema_entries` 与 `NetworkCinemaSnapshotStore`。
- 电视：`IPTVService` + `TVDatabase` + `TVEPGService` + `TVCatchupURL` + `TVReminderCenter` + `TVClipRecorder`。

### 13.1 离线标准：主机可选，网络源各端直连

一句话：**每一端都是一台独立的播放器**。断网或主机不在时，只要本端能上网（或能连到同一局域网的 NAS / 网盘 / 资源站 / IPTV），就要能照常找到并播放网络资源；连上主机之后，额外获得主机上的内容。主机是增强，不是入口。真源文档：[离线优先标准](product/luma-offline-network-sources-2026-12.md)。

**两个能力面**

| 能力面 | 谁执行 | 依赖主机 | 例子 |
| --- | --- | --- | --- |
| 本端直连 | 当前端自己 | 否 | 资源站抓取、网盘 / WebDAV / SMB 列目录、IPTV 拉流、Emby 播放 |
| 主机聚合 | 主机 + `/v1/*` | 是 | 主机索引、转码、聚合视图、跨端同步、回传 |

**三种模式只增减数据源，不重建界面**

| 模式 | 判定 | 界面 | 内容 |
| --- | --- | --- | --- |
| 独立 | 从未配对 | 与已连接同一套骨架 | 本机文件 + 本端网络源 |
| 已连接 | 配对成功且 `/v1/info` 可达 | 同上，多出主机来源 | 上面两条 + `host://` 全部能力 |
| 主机不可达 | 已配对但请求失败 | 同上，主机来源标灰并给出重试 | 本机文件 + 本端网络源照常可用 |

**取流优先级**（逐级回退，任一级成功即停）：本机文件 → 本端源直连 → 主机 `/v1/asset` · `/v1/hls` → 离线缓存（只兜主机内容，不兜本端源）。

**实现约束**

- 入口的可用性由本端源配置决定，不由主机健康检查决定；主机探测只能影响 `host://` 那一段。
- 源配置与凭据存本端（`CloudSecretStore` / `LumaKeychainVault` / 各端 Keychain、SharedPreferences + Keystore），只有用户明确授权才上行到主机。
- 播放内核只接受「普通 URL + 请求头」；主机票据 `/v1/playback` 只是可选的第 3 顺位，不是唯一通路。
- 空态与状态文案必须区分「主机离线」与「网络断开」，禁止用「离线模式」笼统描述。
- 缓存只兜主机内容；本端源失效时要如实报错，不能拿旧缓存假装可播。

**P0 验收**（每端提交前跑一遍）：拔掉主机 → 加一个源 → 看到列表 → 播放一条。

---

## 14. 播放内核（`Sources/PlaybackCore`，23 个文件）

| 文件 | 职责 |
| --- | --- |
| `VideoPlayerModel` | 播放器门面：状态、seek、字幕、音轨、倍速、进度 |
| `PlaybackSession` · `VideoStreamSession` | 会话、边下边播、断流重建 |
| `StreamPlanner` · `SeekPlanner` · `HTTPByteRange` · `RemoteRangeSource` | 片源计划：直连 / Range / HLS |
| `LocalHLSServer` · `PlaybackCache` · `BufferAdaptationState` · `BufferProfile` | 本地 HLS、缓存与缓冲策略 |
| `TranscodeProfile` · `PlaybackFilters` · `BluraySource` · `VideoFraming` · `PlaybackOutputOptions` | 转码、HDR 映射、蓝光、画幅、输出 |
| `SubtitleCore` · `SubtitlePreference` | 字幕解析与偏好 |
| `PlaybackTimeline` · `PlaybackHooks` · `PlaybackEnvironment` · `PlaybackMode` · `PlaybackModels` | 时间轴、钩子、环境注入、模式与模型 |

- **逐级加速**：`VideoPlayerModel.seekStep(_:base:isRepeat:)`，倍率 `seekAccelSteps = [1, 2, 3, 4, 6, 8]`；同方向且间隔 < 1.2s 才升级，换向或停顿 1.2s 回到 1×；单步上限 600s（10 分钟）；`isRepeat` 时限频 0.12s。
- **按住重复**：UI 侧 `HoldRepeatGesture`（`Features/Viewer/VideoPlayback.swift`）按下立刻执行一次，然后每 0.30s 一次，间隔每拍减 20ms，降到 0.14s 后匀速。阈值与内核的倍率阶梯是两套机制：UI 决定「多久点一次」，内核决定「这次点多大一步」。
- 4K50/60 `hev1` 直连不可解码时自动改走重编码，避免「有声音没画面」。
- 内置 ffmpeg 由 `build.sh` 提供（优先 `Vendor/ffmpeg-dv`：ffmpeg-full + libplacebo + MoltenVK，支持杜比视界 Profile 5；否则静态包带 zscale + tonemap），运行时可回退系统 ffmpeg。
- 按片源帧率匹配显示器刷新率：`Services/Video/DisplayModeMatcher`。

---

## 15. 缩略图与缓存

- 唯一入口 `ImageLoader`；`PhotoThumbnailView(photo:purpose:)` 只选档位（`.grid` / `.cover` / `.filmstrip` / `.preview`），禁止视图里另写解码顺序。
- 三级内存池：`cache` 384MB（网格缩略图）、`fullCache` 512MB、`displayCache` 192MB。
- 并发自适应 `ThumbnailPrefetchTuner`：按实测「读盘 + 解码」EWMA 调并发——≤18ms 用 4 路、>18ms 用 3 路、>45ms 用 2 路；单批上限 160 / 120 / 80 张。机械盘与网络盘上自动缩小，避免抢可见格子的 IO。
- 显示层预取另有 `DisplayPrefetchLimiter`（上限 2 个并发）与 `ThumbnailGenerationGate`（同文件去重）。
- `cacheKey` 含 `editVersion`；编辑保存后必须 `ImageLoader.invalidate`。
- 不得把 `NSImage` 放进 `PhotoItem` 或任何 `Codable` 模型。

---

## 16. 端侧智能与助手

- 识别：`Services/Media/PhotoIntelligence`（Vision 分类 / OCR / 特征）、`SigLIPEngine` / `SigLIPTokenizer`、`ObjectDetector`、`PhotoQuality`、`PhotoBeauty`；模型由 `ModelInstaller` / `ModelManifest` / `ModelRegistry` 管理。
- 人物：`FaceClustering` 聚类，`LibraryStore+People` 编排；`PersonPalette` / `PersonAvatarLoader` 管头像与色调。
- 编排层 `LibraryStore+Intelligence` 只做调度，不直接发 Vision 请求。
- 助手：配置与对话是**图库级**数据；API Key 只进钥匙串（`AIKeychain` → `LumaKeychainVault`）；请求只经 `AIChatProvider`（默认 `OpenAICompatibleChatProvider`，由 `AIChatProviderFactory` 选择）；提示词只由 `AILibraryContext` / `AIContextBuilder` 组装。
- 工具定义在 `LumaAI`：`AILibraryTools`（get / understand / navigate / operate 四份能力位 schema + 参数解析 / 风险判定 / 旧工具名基线）与同目录的 `AILibraryCatalogTools` / `AILibraryCinemaTools` / `AILibraryNetworkCinemaTools` / `AILibraryTVTools`（模块 provider 的定义同时承担路由），每个域文件自带写操作白名单与确认文案；执行分派在 `AIToolProviders`（`handles` 由定义列表推导）。图库基础工具在 `LibraryStore+AITools`，网络资源与影院分别拆在 `+AIToolsCatalog` / `+AIToolsCinema`，影院个人状态在 `+AICinemaTools`，网络影院在 `+AINetworkCinemaTools`，电视在 `+AITVTools`。所有写操作先确认，失败结果必须回传模型；MCP / 技能 / 快捷指令等外部能力实现 `AIIntegration` 后只注册工具 provider。

---

## 17. 并发与性能守则

- UI 与状态 `@MainActor`；扫码、索引、哈希、解码、网络在 `Task.detached` / 后台队列，完成后回主线程写状态。
- body 里只读派生值；查询 key、日期格式化、大数组排序在 Store 层缓存。
- 长任务可取消，并进任务中心（`SourceJob*` / `LibraryStore+SourceJobs`）。
- 视图里禁止：整库 `filter` / `sorted`、拼 SQL、解码原图、为系统图库复制原图。
- 单文件 2000 行是硬上限；超了先按职责拆（见 AGENTS.md）。

---

## 18. 构建、预览与发布

多端仓库统一从根目录 `Makefile` 出发（`make help` 看全部命令）：

```sh
make verify             # 提交前：门禁 + Mac 编译 + 三组 Swift 断言
make verify-full        # 发版前：verify + Android 两端 + :core 单测 + iOS 两 scheme
make mac-build          # Mac 发布包 → 仓库根 Luma-<版本>-macOS.zip
make mac-run            # 增量编译 + 重启 App（等价 ./build.sh preview）
make ios / make ios-ipa # iPhone / iPad 模拟器编译 / 未签名 ipa
make android            # Android debug APK（日常）
make android-release    # Android release APK（分发）
make windows            # Windows 主机命令行 zip（win-arm64）
make release            # 收产物到 dist/<版本>/ + SHA256SUMS + release.json
```

`<版本>` 来自 `version.json`，不要手写。发版流程见 [发版 Runbook](release/release-runbook.md)，版本规则见 [版本策略](release/versioning.md)。

### 18.1 Mac 打包（`build.sh` 的实际行为）

```sh
./build.sh              # release 构建 → build/Luma.app（发布产物）
./build.sh debug        # debug 构建 → build/debug/Luma.app
./build.sh preview      # 增量编译 → build/preview/Luma.app，并装到 /Applications/Luma.app 重启
swift run LumaCoreChecks
swift run LumaContentChecks
swift run LumaDataChecks
```

**目录分工**：只有 release 写 `build/Luma.app`；`debug` / `preview` 各自写 `build/debug/`、`build/preview/`。发布包只能从 `build/Luma.app` 归档（`PACKAGE=1` 也只允许 release）。

`build.sh` 的实际行为（按执行顺序）：

1. `swift build -c <config> --product Luma`，每个架构单独编一次并校验产物路径里的 `Release` / `Debug` 与配置一致（防止拿到另一个配置的切片）。
2. 删除旧包目录，`lipo -create` 合成通用二进制后 **`strip -x` 去符号**（必须在签名之前），再重建 `Contents` 并写入 `build-info.json`。
3. 拷贝 `AppIcon.icns`、`PrivacyInfo.xcprivacy`、`CloudIcons/*.png`、`Models/*`（`SigLIP2*` 除外）；`Resources/Catalog/catalog.sqlite` **不随包内置**，由用户从菜单手动加载。
4. ffmpeg：优先复制 `Vendor/ffmpeg-dv/{bin,lib}`（缺失则先跑 `Tools/build/make_vendor_runtime.sh` 现场生成），并附 `FFmpeg-VERSIONS.txt` 与 GPL `FFmpeg-NOTICE.txt`；没有 dv 运行时才下载静态 `ffmpeg` / `ffprobe` 到 `Vendor/ffmpeg` 并拷进 `Contents/Resources/bin/`。
5. 签名：**先签内嵌 dylib，再签 ffmpeg / ffprobe，最后签外层 App**（hardened runtime 不允许未签名的嵌套可执行文件）。
6. 可选打包与公证。

签名分支（容易误解，按源码为准）：

| 条件 | 实际签名 |
| --- | --- |
| 设置了 `CODESIGN_IDENTITY` | `codesign --force --deep --options runtime --timestamp --entitlements Resources/Luma.entitlements`，用你的开发者证书 |
| 未设置，但 `ensure_local_signing` 成功 | 固定本地自签身份 **`Luma Local Dev`**，证书在 `~/Library/Keychains/LumaDev.keychain-db`。这样重编译不会因为身份（=二进制哈希）变化而反复弹钥匙串授权 |
| 以上都失败 | ad-hoc（`codesign --sign -`） |

| 环境变量 | 作用 |
| --- | --- |
| `PACKAGE=1` | 额外生成 `Luma-<CFBundleShortVersionString>-macOS.zip`（`ditto -c -k --keepParent`） |
| `NOTARIZE=1` | 需要 `APPLE_ID` / `TEAM_ID` / `APP_PASSWORD`，`notarytool submit --wait` 后 `stapler staple` |

`preview` 分支只做 `swift build -c release -Xswiftc -no-whole-module-optimization --product Luma`，把二进制覆盖到 `build/preview/Luma.app/Contents/MacOS/Luma`（首次会从 `build/Luma.app` 复制一份作底），然后签名、同步到 `/Applications/Luma.app`、`quit` + `open` 重启。它**不复制资源、不打包 zip**——改了 `Resources/` 必须跑完整构建。

版本号真源是仓库根 `version.json`（`make bump VERSION=x.y.z` 写入 `Resources/Info.plist`、`Apps/project.yml`、
两个 `build.gradle.kts`、`Directory.Build.props` 与 README 下载区；`make version-check` 逐端比对）。

**打包体积的三条硬规则**：

- **签名前必须 strip**：未去符号的通用二进制约 320MB，`strip -x` 后约 110MB；`build.sh` 已在 `lipo` 之后、签名之前处理主程序与小组件。
- **SigLIP2 不内置**：`Resources/Models` 只拷 `YOLO11n`、`Places` 等轻量模型，`SigLIP2*` 一律跳过（目录名是 `SigLIP2Assets`，匹配要用通配）。
- **两套 ffmpeg 按架构分目录**：Apple 芯片用 `Resources/bin` + `lib`（ffmpeg-full + libplacebo），Intel 用 `Resources/bin-x86_64`（静态包）。通用包会同时包含两者，这是体积的主要来源，属预期。

**一个已知的坑**：出现 `error: input file '...' was modified during the build` 说明有另一个进程在写源码：等待后重试，**不要删 `.build`**。

### 18.2 各端构建与调试

| 端 | 编译 | 装 / 跑 | 依赖 |
| --- | --- | --- | --- |
| macOS | `make mac-build`（`PACKAGE=1 ./build.sh`） | `open build/Luma.app`（日常迭代用 `make mac-run`） | Xcode 27+ |
| iPhone | `make ios`（`LumaMobile` scheme） | `make ios-run` | XcodeGen、iOS 27.2 模拟器 |
| iPad | `make ios`（`LumaPad` scheme） | `simctl install` + `launch` | iPad 26.4 模拟器 |
| Android 手机 | `make android` / `make android-release` | `./gradlew :mobile:installDebug` | JDK 17、Android SDK 35、AVD `luma-phone` |
| Android TV | `make android` | `adb connect <IP>:5555 && adb install -r <apk>` | JDK 17、Android SDK 35 |
| Windows | `make windows`（Mac 上 publish win-arm64） | 解压后 `Luma.Windows.Checks.exe serve <目录>` | .NET 9 SDK；目标机装 .NET 9 运行时 |

- iOS 工程是生成物：改 `Apps/project.yml` 后跑 `make ios-project`，不要手改 `Luma.xcodeproj`。
- Android `:core` 的 DTO 来自 `Generated/Contract/kotlin`：改契约后先跑 `python3 Tools/contract/gen_kotlin.py`，再编 Android。
- Windows 只有 `Core` + `Checks`，没有 App 项目；对外产物口径见 [分发渠道](release/distribution.md) §4。
- 端上冒烟：`make smoke-all`（api → 手机 → TV → iOS），单端脚本在 `Tools/dev/smoke_*.sh`。

---

## 19. 测试

命令行工具链没有 XCTest，测试是「可执行 target + 断言」：四个检查器把每条断言打印成 `PASS` / `FAIL`，只要有一项失败就以退出码 1 结束，可以直接串进脚本或 CI。用例按领域拆文件，避免单个 `main.swift` 持续膨胀。

### 19.1 运行

多端仓库先跑门禁，再跑对应端的断言 / 冒烟：

```sh
make gates                      # 版本号 / 电视清单 / 共享包边界 / 文档口径 / 契约生成物
make verify                     # gates + Mac 编译 + 下面三组断言
swift run LumaCoreChecks        # 纯算法：布局 / 转码 / 播放决策 / 字幕 / 导入规则
swift run LumaContentChecks     # 内容契约：源语义 / 传输 / 播放协调 / 网络资源 / IPTV
swift run LumaDataChecks        # 领域模型 + SQLite 读写
swift run LumaAIChecks          # AI 能力契约：11 个能力 / 32 类 ref / 45 个动作 / URL 安全 / 预算
echo $?                         # 0 = 全过；1 = 有断言失败
```

端上测试：

```sh
make verify-full                # Android debug 两端 + :core 单测 + iOS 两 scheme
make android-test               # :core 的 JVM 单测（RegionMatcher / 能力表）
make smoke-all                  # /v1 → Android 手机 → Android TV → iOS 模拟器
```

按端的手工验收清单与「增量测试」口径见 [多端 QA 矩阵](release/qa-matrix.md)。

AI 能力另有三层评测套件，共用 `Tests/LumaAIChecks/cards/l1.json` 的 20 张任务卡：

```sh
swift run LumaAIChecks -- --suite l1    # 任务卡结构校验（离线）
swift run LumaAIChecks -- --suite l2    # 金牌轨迹回放：能力 → 旧工具 → 参数（离线）
swift run LumaAIChecks -- --suite l3    # 模型在环：需要 LUMA_L3_BASE_URL / API_KEY / MODEL，未配置时 exit 2
```

- 四个 target 互不依赖，可以并行跑；单个 target 全量在秒级完成（L3 取决于模型速度）。
- 检查器不读真实图库、不联网、不写用户目录，用例需要的输入都在文件内就地构造；L3 只在配置了模型凭据时才发请求。
- `swift run` 与 `./build.sh` 共用 `.build`；同时跑会撞上 `input file '...' was modified during the build`，等一边结束再跑另一边。

### 19.2 断言 API（`Tests/TestSupport/CheckContext.swift`）

| API | 说明 |
| --- | --- |
| `expect(条件, "描述")` | 布尔断言；失败累加计数并打印 `FAIL 描述` |
| `expectEqual(实际, 期望, "描述")` | 相等断言，失败时打印实际值与期望值 |
| `expectClose(实际, 期望, accuracy: 精度, "描述")` | `CGFloat` 近似相等，用于几何 / 布局 |
| `CheckRecorder.shared.finish()` | 汇总失败数并以非零码退出；每个 `main.swift` 末尾必须调用 |

`expect` 的参数是 `@autoclosure`，只有真正断言时才求值；断言失败不会中断后续用例，一次能看到全部问题。

### 19.3 检查器清单

- `Tests/TestSupport/CheckContext.swift`：检查器共用的断言记录器（PASS / FAIL 汇总、非零退出）。
- `Tests/LumaDataChecks/main.swift`：`LumaDomain` / `LumaPersistence` 的公开边界回归——视频 / RAW 格式判定、坐标校验、地点聚类、UUID 分片、SQLite 读写与 `MetadataStore` 的照片 / 设置往返。
- `Tests/LumaAIChecks/`：
  - `main.swift`：默认套件近 190 条断言——11 个能力 schema、32 类 ref 闭环、45 个动作与 9 个 domain、原生动作、设置白名单、推荐项解析、URL 安全、外部媒体分类、工具描述与预算（旧工具路由已下线）；同时按 `--suite` 分发 L1 / L2 / L3。
  - `L1Cards.swift`：20 张任务卡的结构校验（能力名、动作 id、ref kind、禁止项、10/5/5 配额）。
  - `L2Trajectory.swift`：金牌轨迹回放，把每张卡走一遍「能力 → 旧工具 → 参数」，不调模型。
  - `L3Model.swift`：模型在环，多轮对话 + 合成工具结果；只换模型，判定能力 / 动作选择是否符合期望。
- `Tests/LumaCoreChecks/`：
  - `ChecksLayout.swift`：缩略图档位、网格与瀑布流、行程分段。
  - `ChecksMediaInsight.swift`：美化建议、JPEG 元数据剥离、票据 / 证件文字、地标、感知哈希。
  - `ChecksFootprint.swift`：足迹回放与连续巡航时间轴。
  - `ChecksVideoPlanning.swift`：转码档位、滤镜链、缓冲档位、音频策略、失败分类、原生直读与画面比例。
  - `ChecksBluray.swift`：蓝光原盘输入、MPLS 章节、多角度与字幕语言偏好。
  - `ChecksPlaybackRuntime.swift`：缓冲自适应、HLS 缓存键 / 清理、电视线路重试、seek 决策与时间轴。
  - `ChecksVideoMatrix.swift`：媒体矩阵的纯决策回归（可直通编码、hvc1 / DV 标签、降档、HDR 映射、多音轨、直播参数）。
  - `ChecksSubtitles.swift`：SRT / VTT / ASS 解析、样式、时间命中与烧录路径转义。
  - `ChecksImport.swift`：视频 / RAW 扩展名、实况照片配对、媒体归类、蓝光失败文案与 EXIF 时间。
- `Tests/LumaContentChecks/`：
  - `ChecksSource.swift`：源激活语义、能力位、错误恢复、任务中心、任务耗时与内容模型。
  - `ChecksTransport.swift`：HTTP 重试、Mock 传输、快照与修订号。
  - `ChecksPlayback.swift`：播放协调器、占位仓库与 provider 解析失败。
  - `ChecksCatalogPlayback.swift`：网络资源的播放目标、请求画像、续看进度与适配器解析契约。
  - `ChecksIPTV.swift`：M3U 解析 / 多线路排序、频道名本地化与省份归类。

### 19.4 新增一条检查

1. 纯逻辑先落到库里：算法 → `Sources/LumaCore`，播放 → `Sources/PlaybackCore`，内容契约 → `Sources/LumaContentCore`，数据层 → `Sources/LumaDomain` / `Sources/LumaPersistence`。**不要在 `Sources/Luma` 里加只给测试用的分支。**
2. 在对应 target 已有的 `Checks<领域>.swift` 里加 `func runXxxChecks()`，内部用 `expect*`；同一领域沿用已有文件，不要为一条用例新建文件（每个 `Checks*.swift` 控制在 400 行以内，超了按子领域再拆）。
3. 新文件才需要在 `Tests/<target>/main.swift` 里加一行调用；已存在的文件只需在函数里补断言，并在 `finish()` 之前执行。
4. `swift run <target>` 跑绿后，再跑另外两个 target，确认没有互相影响。

约定：

- 检查器只覆盖「不依赖真实样片 / 网络 / 用户库」的决策与契约。容器 × 编码 × HDR × 音轨的真实解码矩阵仍用 `Tools/dev/media_matrix.py`；检查器负责把矩阵结论固化成断言（可直通编码、hvc1 / DV 标签、降档、映射、多音轨），防止结论与代码漂移。
- 站点 HTML / 直链提取属于适配器层，需要真实页面样本才能验证；播放链路本身的公共语义放在 `ChecksCatalogPlayback.swift`。
- 涉及数据层的行为优先写进 `Tests/LumaDataChecks`（临时目录 + `MetadataStore(url:)`），不再依赖手工验证。
- 导入规则（扩展名、实况照片配对、媒体归类、蓝光文案、EXIF 时间）只有 `Sources/LumaCore/ImportRules.swift` 一份实现，App 与 `ChecksImport.swift` 共用；不要在 App 层另写一套。

### 19.5 手工回归清单

建库引导（浅 / 深 / 自动 × 极端强调色）、百万级滚动、统一搜索六来源、跨库打开、播放器按住加速与字幕、切库后主题与设置、系统图库只读边界、离线标准（断网后本端网络源仍能「加源 → 列表 → 播放」，主机不可达时影视 / 电视入口不禁用，文案区分「主机离线」与「网络断开」）。

### 19.6 界面性能基准（应用内采集）

没有 Instruments 也能量化图库滚动与缩略图加载。基准在 App 内执行，Python 只负责启动、等待与汇总：

```sh
./build.sh
python3 Tools/dev/ui_perf.py                                       # 全部场景，单轮 5 秒
python3 Tools/dev/ui_perf.py --scenes grid-square,cinema-wall --seconds 8
python3 Tools/dev/ui_perf.py --min-fps 55 --max-slow-ratio 0.03    # 不达标退出码 1
python3 Tools/dev/ui_perf.py --build                               # 先完整构建再跑
python3 Tools/dev/ui_perf.py --report /tmp/luma-ui-trace-xxx.json  # 只解析已有报告
```

`ui_perf.py` 参数：

| 参数 | 默认 | 作用 |
| --- | --- | --- |
| `--scenes` | 五个全跑 | 逗号分隔的场景名 |
| `--seconds` | 5 | 单轮滚动秒数（每个场景跑两轮） |
| `--out` | `/tmp/luma-ui-perf-<时间戳>.json` | 报告路径 |
| `--report` | — | 只解析已有 JSON，不启动应用 |
| `--min-fps` / `--max-slow-ratio` | 不校验 | 阈值；任一不满足则退出码 1 |
| `--timeout` | 360 | 等报告的秒数 |
| `--build` | 关 | 启动前跑一次 `./build.sh` |
| `--allow-running` | 关 | 允许已有 Luma 实例（单实例下新进程会直接退出，不建议） |

场景（`--scenes` 的可选值）：

| 场景 | 实际在测什么 |
| --- | --- |
| `grid-square` | 图库方形网格：`LazyVGrid` + 快速层缩略图 |
| `grid-actual` | 图库原始比例网格：不同高度单元格的重排 |
| `grid-masonry` | 瀑布流：列高计算与增量布局 |
| `cinema-wall` | 影院海报墙：`poster.poster` 封面加载 |
| `catalog-channel` | 网络资源频道货架：远程封面与列表加载 |

应用侧实现在 `Sources/Luma/Services/App/`，三段职责：

| 文件 | 职责 |
| --- | --- |
| `UIBenchmarkRunner.swift` | 编排：切场景 → 找可滚动视图 → 跑两轮 → 写 JSON → 退出；由 `RootView` 的 `.task` 在检测到环境变量时触发 |
| `UIPerformanceMonitor.swift` | 用 `CADisplayLink` 采样真实刷新节奏，并按 1800pt/s 驱动底层 `NSScrollView` 的 clip view |
| `UIPerformanceMetrics.swift` | 线程安全地收集缩略图 / 海报加载耗时；正常启动时 `collecting == false`，记录是空操作 |

环境变量（通常由 `ui_perf.py` / `ui_trace.sh` 注入，手工调试时才自己设）：

| 环境变量 | 作用 |
| --- | --- |
| `LUMA_UI_BENCH` | 报告 JSON 路径；设置后启动即进入基准模式，跑完自动退出 |
| `LUMA_UI_BENCH_SCENES` | 逗号分隔场景名；非法或为空时退回全部 |
| `LUMA_UI_BENCH_SECONDS` | 单轮滚动秒数（默认 5） |

采集口径：

- 帧间隔来自 `CADisplayLink` 的 `timestamp`；`expectedFrameMs` 取首帧的 `link.duration`，60Hz / 120Hz 屏各按自己的刷新率计算。
- 慢帧阈值 `max(1.5 × 帧间隔, 24ms)`；丢帧按 `round(间隔 / 帧间隔) - 1` 折算；`p50 / p95 / p99 / max` 都按同一套向上取整分位口径。
- 滚动到片尾会跳回顶部，保证整轮持续有新格子进入可视区，形成真实渲染负载；走的仍是 SwiftUI `LazyVGrid` / `LazyVStack` 的创建、复用与图片加载路径。
- 每个场景跑两轮：`pass1` 偏冷（首次解码 / 磁盘读）、`pass2` 偏热（缓存命中）；两轮的图片加载分开统计。
- 图片加载按 key 聚合：`grid.quick`（快速层）、`grid.target`（目标档位）、`cover.target`（封面）、`poster.poster`（海报），各给 `count / failures / p50 / p95 / max`。
- 场景状态：`ok` = 有数据且滚动出帧；`skipped` = 数据不足（空库 / 无已刮削条目 / 无已启用网络资源）；`failed` = 内容高度不足或没有收到 `CADisplayLink` 回调。
- 数据与图库规模、海报数量、网络响应强相关。**只比较同一图库、同一版本下同场景的差异**，不要跨机器比绝对值。

报告结构（`schemaVersion: 1`）：

```
{ appVersion, osVersion, architecture, libraryPath, libraryPhotoCount, generatedAt,
  scenes: [ { scene, status, note, itemCount, scrollable,
              passes: [ { frame: { label, seconds, frames, fps, expectedFrameMs,
                                   p50Ms, p95Ms, p99Ms, maxMs,
                                   slowFrameCount, slowFrameRatio, estimatedDroppedFrames,
                                   documentHeight, viewportHeight, startOffset, endOffset },
                          imageLoads: [ { key, count, failures, p50Ms, p95Ms, maxMs } ] } ] } ] }
```

### 19.7 Instruments trace（需要完整 Xcode）

`Tools/dev/ui_trace.sh` 用 `xctrace` 录制 trace，同时用同一套环境变量触发应用内基准，一次拿到「Instruments 时间线 + JSON 数字」：

```sh
./build.sh
Tools/dev/ui_trace.sh                                              # Animation Hitches，全部场景
Tools/dev/ui_trace.sh --template "Time Profiler" --scenes grid-square --seconds 6
Tools/dev/ui_trace.sh --template "Metal System Trace" --output /tmp/luma-metal.trace
```

| 参数 | 默认 | 作用 |
| --- | --- | --- |
| `--template` | `Animation Hitches` | `xcrun xctrace list templates` 里的模板名 |
| `--scenes` | 五个全跑 | 与 `ui_perf.py` 同名的场景 |
| `--seconds` | 5 | 单轮滚动秒数 |
| `--output` | `/tmp/luma-ui-trace-<时间戳>.trace` | trace 路径；同名 `.json` 报告并排生成 |

- 模板选择：掉帧 / 卡顿看 `Animation Hitches`，CPU 热点看 `Time Profiler`，GPU 与合成看 `Metal System Trace`，内存增长看 `Allocations`。
- 脚本结束会自动调 `ui_perf.py --report` 打印同一份数字；trace 用 `open <x.trace>` 在 Instruments 里看。
- 录制上限按「场景数 ×（2 轮 + 准备余量）」估算，最长 10 分钟，避免异常时一直录。

前置（缺 `xctrace` 时脚本会打印同样的指引并以退出码 2 结束）：

```sh
# 方式一：App Store 搜索 Xcode，或 https://developer.apple.com/download/all/ 下载
# 方式二：xcodes CLI（安装时会交互提示输入 Apple ID / app 专用密码）
xcodes install --latest --select

sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -license accept
xcrun xctrace list templates      # 应能看到 Animation Hitches / Time Profiler
```

注意：`xctrace record` 首次会申请录制权限；应用是单实例，录之前先退出正在运行的 Luma。

### 19.8 新增埋点或基准场景

- **新增图片加载埋点**：在加载路径记下 `CFAbsoluteTimeGetCurrent()` 起始时间，完成后调用 `UIPerformanceMetrics.shared.record(kind:tier:seconds:success:)`。`tier` 只有 `quick / target / poster`，新类型优先复用 `kind` 区分而不是加 `Tier`；没开基准时调用是空操作。
- **新增基准场景**：在 `UIBenchmarkRunner.Scene` 加 case（`rawValue` 就是 `--scenes` 用的名字），在 `prepare(_:store:)` 里切好界面并等到有数据，滚动与采样交给现有逻辑；再把场景名补进 `ui_perf.py` 的 `DEFAULT_SCENES` 和 `ui_trace.sh` 的默认 `SCENES`，最后更新 19.6 的场景表。

### 19.9 测试集、产品截图与视频性能（`Tools/testkit`）

入口只有一个：`python3 Tools/testkit/testkit.py`。产物默认写 `~/Movies/LumaTestKit`，**不提交**；仓库里只保留脚本、页面清单与说明。

| 命令 | 作用 |
| --- | --- |
| `dataset` | 生成图片（65 张 EXIF / GPS / IPTC 标签的家庭照片，覆盖自拍 / 全景 / 动图 / RAW / 截屏 / 实况）、视频矩阵、WebDAV 目录树、影院 NFO、苹果CMS 海报、图集站素材、HLS / 台标 / EPG；`--total 5000` 进入规模模式：图片 + 视频一共 5000 个（视频占 4%），照片铺进故事线主题相簿 |
| `serve` | 启动 mock 源：WebDAV（PROPFIND / Range）、苹果CMS JSON、图集站 HTML、HLS、XMLTV、多线路 M3U |
| `screens` | 构建并启动应用内 `TestKitHarness`，导入演示图库、接入 mock 源、逐页截真实界面 |
| `perf` | 转封装 / 重编码实时倍率、拖动解码耗时、AVPlayer 可播性，输出 JSON + Markdown |
| `validate` | 校验媒体可解析、EXIF / GPS / IPTC 标签、拍摄设备矩阵、损坏样本、HLS、NFO、海报与 mock 源自检 |
| `regression` | `validate` + 三组 Swift 断言（可选 `--with-ui` 再跑全部截图） |

**测试集故事线**：一个中国家庭（爸爸、妈妈、姐姐、弟弟）2010–2026 年的生活记录——照片按主题相簿组织：第一次出发、家里日常（上学 / 上班 / 超市 / 生日）、亚洲邻居、周末与补课（钢琴 / 奥数 / 运动会 / 长隆 / 水世界 / 迪士尼 / 婚礼 / 写作业）、欧洲夏天、跨过海洋、国内山河（九寨沟 / 布达拉宫 / 张家界 / 黄山 / 迪士尼烟花 / 全家福），另有自拍、全景足迹、动图、RAW 与摄影练习。演示库导入后会自动建好 4 个文件夹（旅行 / 家里与成长 / 国内山河 / 精选）、14 个相簿，并把精选、每个相簿首张与自拍 / 全景标为收藏、写入星级，让「个人收藏」「图库整理」有真实分布。`--total 5000` 会把场景铺满各自的主题相簿（约 4800 张照片 + 200 个视频），用于图库规模 / 性能回归。视频矩阵的每一帧都取自对应照片并叠加「年月 + 地点」角标，编码 / 容器 / HDR / 音轨 / 字幕能力保持不变；视频拍摄时间写进 `creation_time`，MKV / TS / AVI 由 `dataset/.meta/video_dates.json` 兜底，应用内自动应用。来源侧由 `StreamSource/` 的三份导出 JSON（网络资源 / 网络影院 / 网络电视）在启动时直接导入，覆盖「创建 → 导入」链路。

**真实照片与拍摄设备**：`dataset` 首次会从 picsum（Unsplash 授权的公开镜像）下载一批真实实拍照片，缓存到 `~/Movies/LumaTestKit/.cache/real`；照片按目标画幅裁剪、轻微调色后复用，家庭人物只稀疏出现在部分场景。每张照片写入真实设备矩阵（iPhone 4S→16 Pro Max、Canon EOS 600D→R5 II、Nikon D750 / Z 6_2、Sony NEX / A7M3 / A7M4、富士 X-T3 / X-T5、华为 P20 Pro / Mate 60 Pro、小米 12S Ultra、大疆无人机）与镜头 / 光圈 / 快门 / ISO / 焦距；同一组数据同时写进 IPTC 关键词：`主题/…`、`年份/…`、`国家/…`、`省份/…`、`地点/…`、`活动/…`、`人物/…`、`季节/…`、`设备/…`、`镜头/…`，以及曝光三要素 `曝光三要素/光圈`、`曝光三要素/快门`、`曝光三要素/ISO` 与 `拍摄参数/焦距`。关键词路径用 `/` 分层，所以 `ƒ/1.8`、`1/320 秒` 这类数值统一写成 `ƒ⁄1.8`、`1⁄320 秒`（U+2044），避免把参数值再切成一层。`ImportService.imageItem` 读取 IPTC，导入后直接成为标签树与地点字段。

**照片级真人**：`Tools/testkit/fixtures/faces/` 内置 `father / mother / elder / younger` 四张透明背景人像（Pexels License，可免费商用），`dataset` 会自动带 `--faces-dir`，按身高把真人照片叠到真实底片上（脚底对齐地面，孩子随年份长高）。删掉这四张即退回纯实拍照片 / 程序化人物。换人时用 `Tools/testkit/fixtures/split_family.swift`（全家福按列拆人）或 `cutout_faces.swift`（单人照抠图）重新生成素材，两者都走 Vision 人像分割。素材只在本地使用，不联网。

**应用内入口**：`Sources/Luma/Services/App/TestKitHarness.swift`。只由环境变量触发，正常启动不参与；支持 `LUMA_TESTKIT_DATASET` / `LUMA_TESTKIT_SEED` / `LUMA_TESTKIT_MODULES` / `LUMA_TESTKIT_SERVER` / `LUMA_TESTKIT_TV_PLAYLIST` / `LUMA_TESTKIT_SOURCE_BUNDLE` / `LUMA_TESTKIT_SIDEBAR_EXPAND` / `LUMA_TESTKIT_IMPORT_LIMIT` / `LUMA_TESTKIT_SCREEN` / `LUMA_TESTKIT_SCREENS` / `LUMA_TESTKIT_SHOTS` / `LUMA_TESTKIT_SETTLE` / `LUMA_TESTKIT_SIZE` / `LUMA_TESTKIT_QUIT`。

**截图页面清单**：`Tools/testkit/screens/screens.json`，字段为 `id / title / module / description / docSection / suggestedCaption / action`。给官网、手册或 AI 写文档时：

1. 按章节选 `id`；
2. 运行 `python3 Tools/testkit/testkit.py screens --screens <id>`；
3. 引用 `~/Movies/LumaTestKit/screenshots/<id>.png`，图注用 `suggestedCaption`；
4. 不编造截图里没有的功能。

**新增截图页面**：只改 `screens.json`。`action.kind` 支持 `gallery`（视图 / 分组 / 排序）、`navigate`（侧边栏目标）、`viewer`（照片 / 视频 / 信息面板）、`search`、`select`（多选 N 张）、`sheet`（新建相簿 / 命名 / 批量修改 / 导出 / 压缩 / 关键词 / 快捷键）、`overlay`（删除确认 / 幻灯片）、`editor`、`wizard`（资源 / 网盘 / 电视接入）、`menu`（右键菜单，按窗口比例定位）、`window`（导入等独立窗口）、`sidebar`（侧边栏逐项点击，一条 JSON 产出多张 `<id>.<suffix>.png`，`target` 为 `basics / albums / folders / cloud / catalog / tv / scenes`）、`ai`（AI 智能助手整页，`target` 为 `welcome / chat / approval`）。应用内的 `TestKitHarness` 只按 `action` 执行，不再维护第二份页面清单；新增一种交互才需要加一个 `kind`。

**侧边栏逐层展开**：`LUMA_TESTKIT_SIDEBAR_EXPAND=1` 会让 `SidebarView` 把所有分区 / 文件夹 / 网盘 / 电视源一次展开；`sidebar` 分组还会按目标分区（图库 / 相簿 / 网盘 / 资源 / 电视）自动收拢其它一级分区，让被拍摄的那一段落在可视区域（见 `SidebarView.expandLevels(focus:)`）。

**已知边界**：真实照片底片需要一次联网（picsum.photos），缓存后离线可重跑；`screens` 默认抽样导入 1200 个媒体（视频全量），`--import-limit 0` 可全量导入 5000（约 15 分钟），`validate` 校验完整测试集；mock 图集站只实现 Tuzac 一套 HTML 模板，其它网页源适配器仍依赖真实站点；本地影院刮削需要用户自备 TMDB / 豆瓣网络与凭据（自动截图不包含本地影院，产品图用网络影院）；电视录制 / 时移需要真实播放会话；SMB 网络存储需要本机共享与钥匙串里的账号密码，测试集默认用 WebDAV mock；设置（SwiftUI `Settings` scene）暂不纳入批量截图。详细清单见 [Tools/testkit/README.md](../Tools/testkit/README.md)。

---

## 20. 编码规范

- 注释解释「为什么」，尤其是性能与并发的取舍；不复述「是什么」。
- 单文件按领域拆分；`LibraryStore` 主文件只放存储属性与生命周期。
- 命名：类型 UpperCamelCase、方法 / 属性 lowerCamelCase；SwiftUI 私有视图用 `private struct`。
- 新增可配置项先判断作用域（App 级 → `AppSettings`；图库级 → `settings` 表）。
- 不引入第三方框架，不新增资源目录，不改产物名。

---

## 21. 排错

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| 启动落在建库引导 | 上次图库被移动 / 外置盘未挂载 / `ContainerPath.txt` 失效 | `⌥⌘O` 重选图库 |
| 图库搜索很慢 | 百万级 `LIKE '%x%'` 全表扫描，用不上索引 | 等待完成；关键词 / 相簿 / 文件夹命中会先返回 |
| 图库搜索为 0 | 当前模块不含图库数据、窗口未装填、或场景 / 人物还没跑识别 | 检查 `storeServesLibrary` 与 `waitForSystemWindow`；先跑识别 |
| 只有 10 张图 | 历史上跨库配额截断（已移除） | 确认走的是当前版本：搜索不做任何条数限制 |
| 播放黑屏有声 | 4K50/60 `hev1` 直连不可解码 | 自动改重编码，等待准备 |
| 缩略图不更新 | `editVersion` 未变或未失效 | 保存后调用 `ImageLoader.invalidate` |
| 构建被并发改动打断 | 另一个进程在写源码 | 等待后重试，不要删 `.build` |
| 重编译后反复弹钥匙串授权 | 用了 ad-hoc 签名（身份随二进制变） | 让 `ensure_local_signing` 生效，用固定 `Luma Local Dev` 身份 |

---

## 22. 变更同步清单

改完代码，至少问自己这五句：

1. 新增 / 移动 / 删除了文件？→ 更新 §4 清册 + AGENTS.md 文件职责表。
2. 新增了表、索引、缓存目录？→ 更新 §7 / §8，并写明失效条件。
3. 改了口径（阈值、防抖、倍率、分页）？→ 更新 §9 / §10 / §14。
4. 改了构建、签名、打包？→ 更新 §18，并实际跑一遍 `./build.sh`。
5. 改了检查器、基准场景或性能埋点？→ 更新 §19 的清单 / 场景表 / 参数表，并跑一遍对应 target。
6. 改了入口、取流顺序或空态文案？→ 检查是否破坏「主机可选」标准，并对照 §13.1 的 P0 验收跑一遍。
