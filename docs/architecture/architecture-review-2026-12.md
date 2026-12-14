# Luma 架构评审与改进路线（2026-12）

> **唯一目标：跨端共享。** 同一件事只写一遍，mac / iPhone / iPad / Android / Windows 从同一份实现受益。
>
> 本文档是这次重构的唯一进度载体。完成一项就把 `- [ ]` 改成 `- [x]`，并在行尾补 `— 完成于 YYYY-MM-DD`。
> 未在本文档登记的工作不进入重构范围；新增任务必须带 ID、验收标准和证据锚点。
> 本文档只描述「要改成什么」和「怎么判断改完了」，不含工期估算。
>
> **硬性约束（用户指定）：任何改动都不能让性能退化。** 缩略图热路径（`cloudThumbnail` / `cloudQuickThumbnail` / `hydrateCloudCache` / 目录载入链路 / `ImportService.writeJPEG`）暂不碰，留给单独的调优轮次。

---

## 0. 结论摘要

1. **共享的骨架已经成立**：SwiftPM 用真实 target 边界把「纯逻辑 / 契约 / 源解析 / 领域模型 / 播放内核 / 设计基底 / 网格组件」分了出来，iOS 与 iPad 只是两个 14 行的外壳，Android / Windows 只是 `/v1` 的薄客户端。依赖方向正确，没有反向依赖 App。
2. **共享的内容还不够宽**：真正被多端共用的只有「站点解析 + 直播编排 + 播放内核 + HTTP 契约 + 照片网格」，九个共享 target 合计 53,547 行；而 `Sources/Luma` 一个 target 就有 **234,682 行 / 68%**，其中绝大部分是只有 mac 用得到的业务编排与视图。
3. **最该补的不是「拆 App」，而是「把几处已经写了两遍的东西收进共享层」**：源配置分享格式、错误语义、标题归一化、TMDB DTO、品牌色/设计令牌、钥匙串格式。每一项都有实测证据（见 §4 S 系列），改动小、收益直接落在「下一次改文案不用改四处」。
4. **判断标准从「行数」改成「唯一实现」**：B3 的「`LibraryStore` ≤ 8,000 行」已被实测推翻（搬走 334 行后总行数 +18），跨端共享真正该断言的是「同一语义只有一处定义 + 各端只做适配层」。

---

## 1. 现状基线（2026-12-03 实测）

### 1.1 共享层 target

| Target | 文件 | 行数 | 角色 | 链接方 |
|---|---:|---:|---|---|
| `Luma` | 539 | 234,682 | macOS App（主机 + 完整桌面端） | — |
| `LumaMobileUI` | 53 | 29,989 | iPhone / iPad 共用界面 | iOS / iPad 外壳 |
| `LumaSourceKit` | 61 | 19,628 | 站点抓取 / 页面解析 / 网盘客户端 | mac、MobileKit |
| `LumaDomain` | 62 | 15,797 | 纯领域模型、查询描述、TV/AI/影院 DTO | 几乎所有人 |
| `LumaPersistence` | 18 | 11,436 | SQLite、图库元数据、系统图库索引 | 仅 mac |
| `PlaybackCore` | 27 | 7,675 | 播放内核（AVFoundation / ffmpeg / 字幕） | mac、MobileKit |
| `LumaAI` | 28 | 5,894 | AI 契约、OpenAI 兼容实现、工具定义 | mac |
| `LumaMobileKit` | 21 | 5,577 | 移动端逻辑层（无 SwiftUI） | iOS / iPad 外壳 |
| `LumaContentCore` | 18 | 3,625 | 源 / 内容 / 任务 / 错误 / 进度契约 | mac、MobileKit |
| `LumaHostCore` | 11 | 2,146 | 主机 `/v1` HTTP 基座与路由 | mac、HostDev、DataChecks |
| `LumaCore` | 14 | 1,644 | 纯算法与尺寸策略 | 所有人 |
| `LumaDesktopUI` | 3 | 1,623 | AppKit 画布 / 窗口 / 键盘（仅 macOS） | mac |
| `LumaGrid` | 8 | 1,564 | 照片网格组件（跨平台） | mac、MobileUI |
| `LumaMemories` | 7 | 1,304 | 回忆片生成与播放 | mac |
| `LumaDesign` | 4 | 798 | 设计基底与通用修饰器（跨平台） | mac、Grid、MobileUI |
| `LumaRemoteClient` | 4 | 670 | `/v1` 调用、配对、令牌 | mac、MobileKit |
| `LumaWidget` | 1 | 251 | 桌面小组件（只读快照） | 独立进程 |
| `LumaUI` | 1 | 4 | `@_exported` 兼容入口 | mac |

`Sources/Luma` 内部：

| 子目录 | 文件 | 行数 | 说明 |
|---|---:|---:|---|
| `Features/` | 261 | 135,958 | 23 个功能域视图（F2 拆完后 mac 侧单文件均 ≤800 行） |
| `Store/` | 119 | 57,393 | 其中 90 文件是 `LibraryStore` 的扩展 |
| `Services/` | 127 | 33,118 | 平台服务、缓存、模型、导入、播放桥 |
| `UI/` | 25 | 4,083 | 通用组件 |
| `App/` | 7 | 4,130 | 组合根 |

### 1.2 跨端拓扑

```
                         ┌──────────────────────────────┐
                         │  Generated/Contract/（生成物，唯一真源） │
                         │  kotlin ← gen_kotlin.py      │
                         │  csharp ← gen_csharp.py      │
                         └───────┬──────────────┬───────┘
                                 │              │
        ┌────────────────────────┴──┐     ┌─────┴───────────────┐
        │ Android（8 kt / 1,600 行）│     │ Windows（~1,900 行）│
        │ :core :mobile :tv         │     │ Core / App / Checks │
        │ 只消费 /v1                │     │ 只消费 /v1 + 本地库 │
        └───────────────────────────┘     └─────────────────────┘
                                 │
        ┌────────────────────────┴──────────────────────────────┐
        │ macOS：主机 + 完整桌面端（Luma，234,682 行）            │
        │   ├─ LumaHostCore  /v1 服务                             │
        │   ├─ LumaPersistence  SQLite（仅 mac）                  │
        │   └─ 共享层：Core / ContentCore / Domain / SourceKit /  │
        │              PlaybackCore / AI / Design / Grid          │
        └────────────────────────────────────────────────────────┘
                                 │ 同一批 SwiftPM 库
        ┌────────────────────────┴──────────────────────────────┐
        │ iPhone / iPad：两个 14 行外壳                            │
        │   └─ LumaMobileUI（29,989）+ LumaMobileKit（5,577）      │
        │       依赖 LumaDomain / SourceKit / ContentCore /       │
        │            PlaybackCore / RemoteClient / Design / Grid  │
        └────────────────────────────────────────────────────────┘
```

### 1.3 关键集中度

- `LibraryStore`：90 个扩展文件 / 核心文件 460 个属性；被 272 个文件引用。**跨端收益为零**，它是 mac 专属的图库编排中枢。
- 第二梯队同构上帝对象：`CatalogBrowserModel`（3 文件 / 4,482 行 / 236 方法）、`IPTVBrowserModel`（11 文件 / 2,741 行 / 139 方法）。
- 巨型视图：`MobilePlayer` 2,900、`PadRootView` 2,626、`CatalogChannelComponents` 2,584、`PhoneCinemaView` 2,375、`MobileSourceViews` 2,313。**移动端视图层正走一遍 mac 曾经走过的路**（F2 只在 mac 侧做过）。
- 全仓无 `*ViewModel.swift`：状态挂在 `@Observable` 的 `Store/*` 上，视图通过 `@Environment(LibraryStore.self)` 直接取值。移动端则是 `MobileHostModel` + 各 `@State`。

---

## 2. 共享成熟度模型

跨端共享不是「能编进同一个包」就算完成。按依赖成本从低到高分五层，每层有自己的判定方式：

| 层 | 内容 | 判定 | 当前 |
|---|---|---|---|
| **L0 语言无关契约** | `/v1` 路径、DTO、错误码 | 生成物 `--check` 通过；手写 DTO 为 0 | ✅ 达成 |
| **L1 纯逻辑** | 算法、尺寸、解析、标题归一、格式判定 | 目标 target 不依赖平台框架；两端调用点只有一处实现 | 🟡 部分（标题归一化 2 份） |
| **L2 领域模型** | `PhotoItem` / `TVChannel` / `CatalogSource` / `CatalogProgress` … | 模型只在 `LumaDomain` 定义，端侧只做包装 | ✅ 达成 |
| **L3 领域编排** | 并线、EPG 匹配、续播判定、进度状态机 | 一处实现，两端只做形状适配 | 🟡 部分（G1/G2 已收，续播/源配置未收） |
| **L4 表现层** | 设计令牌、网格组件、通用修饰器 | 值层共享，平台层分叉 | 🟡 部分（品牌色各写一套且同名） |

**跨端共享的验收句式统一为**：某个语义，全仓只有一处定义；各端只保留「IO 位置 + 平台 API + 文案外壳」的适配层。

---

## 3. 已共享（达标，仅作基线记录）

### 3.1 契约与主机（L0）

- [x] **契约单一真源 + codegen**：解析 Swift 源码而非模板（[gen_kotlin.py](../../Tools/contract/gen_kotlin.py)、[gen_csharp.py](../../Tools/contract/gen_csharp.py)）；Android `:core` 直接 `srcDir` 引生成物，Windows 引 `Generated/Contract/csharp/LumaContract.cs`
- [x] **Android 零手写 JSON**：`HostApi.kt` 全部 `typealias` 到生成 DTO，`org.json` 已删除 — 完成于 2026-12-01
- [x] **主机能力对齐**：macOS 补齐 `/v1/asset/detail`、`/v1/playback`、`/v1/asset`、`/v1/video`（Range 切片）；`LumaHostDev` 同步实现 — 完成于 2026-12-01
- [x] **客户端网络层共用**：`LumaRemoteClient`（4 文件 / 670 行）被 mac 与 MobileKit 同时链接，配对 / 令牌 / 发现只有一份
- [x] **可空字段在 Kotlin 侧补默认值** — 完成于 2026-12-03
  - Swift 的可选属性编码时会整键省略，而 kotlinx.serialization 没有默认值就要求键必须存在
  - 后果实测：Android 连上主机后 `/v1/query` 直接抛 `MissingFieldException`（`mediaKind` / `isScreenshot` / `isEdited` / `isHidden` / `addedAtEpoch` / `source` / `wechatSource` / `wechatMonth`），界面显示「连不上主机」
  - 修法：`gen_kotlin.py` 对可空类型统一生成 `= null`；C# 生成器本来就用 `required` 区分了可空与非可空
- [x] **嵌套枚举改为顶层类型** — 完成于 2026-12-03
  - 契约生成器只认文件顶层的声明，`HostPairStatusResponse.State` 被引用却从未生成，Kotlin 端把它解析成 `kotlin.collections.State`，报「Ambiguity: State」
  - 修法：`HostPairState` 提升为顶层 `// @wire` 枚举；线上格式不变（属性仍叫 `state`）
- [x] **协议版本与能力位判定共用一份** — 完成于 2026-12-03
  - [HostCompatibility.swift](../../Sources/LumaDomain/RemoteContract/HostCompatibility.swift)：`HostCapability`（library / cinema / catalog / television / cloud）、`status(hostVersion:clientVersion:)`、`message(_:)`
  - mac 主机本来就在按 `settings.module*` 下发能力位；本轮补齐的是一直空着的消费侧（iOS / iPad / Android）
  - 口径：协议版本「破坏性改动才 +1」，所以只有完全相等才算兼容；能力位只回答「主机怎么说」，本地开关仍然独立生效（两者取与）

### 3.2 源解析（L1/L3）

- [x] **站点解析全链路共用一份**：`MobileCatalogClient` 只做三件事（取 provider、错误转中文、封面进缓存），分类 / 首页 / 分类页 / 搜索 / 详情 / 剧集 / 播放地址 / 封面解密全部委托 `CatalogProviders.provider(for:)`
- [x] **源接入唯一入口**：`CatalogProviders.importSources(from:)` + `CatalogProviderKind` 路由表；接入向导只剩一行转发；9 条路由断言在 `LumaContentChecks`
- [x] **provider 横向去重**：AES 封面密钥 / UA / `parseTitle` 各 1 处；其余差异经核对是站点结构本身，保留本地实现（见 A6）
- [x] **TMDB 窄接口与 DTO**：`LumaSourceKit/Metadata/TMDBEnrichment`（详情 / 分集 / 人物 / 作品 / 周榜 / 上映日期 / 横版剧照 + 五个 DTO + 全部 JSON 映射）— 完成于 2026-12-03
  - mac 的 `TMDBClient` 仍用 `CinemaDetails` 那套宽结构（主机刮削入库要分级 / 合集 / 制片公司），字段集不同是产品差异；请求与标题归一化两端同一份

### 3.3 直播与播放（L3）

- [x] **播放列表 → 频道模型**：`TVPlaylistService.load()` 在 `LumaSourceKit/TV`，mac 与 iOS 产出同一个 `TVChannel`
- [x] **并线 / 分组 / 画质 / EPG 匹配 / 回看模板**：全部收进 `LumaDomain/TV/{TVChannelWall,TVChannelQuality,TVEPGMatching,TVCatchupTemplate}` — 完成于 2026-12-03
- [x] **续播阈值**：`PlaybackProgressMerge.resumeThreshold = 3` 唯一来源 — 完成于 2026-12-03
- [x] **播放内核**：`PlaybackCore` 被 mac 与 MobileKit 同时链接；弹幕（`DanmakuCore` / `DanmakuParser` / `DanmakuSidecar`）在 `MobileDanmaku.swift` 里只是薄适配

### 3.4 领域模型（L2）

- [x] `TVChannel` / `CatalogSource` / `CatalogItem` / `CatalogProgress` / `PhotoItem` / `CinemaModels` 等全部在 `LumaDomain`，移动端只做 `var tv: TVChannel` 一类包装
- [x] `MobileChannel` 不再自造字段（A2）

### 3.5 表现层（L4）

- [x] **视图基础层拆分**：`LumaUI` 从 14 文件 / 4,149 行变成 4 行 re-export，实体在 `LumaDesign` / `LumaGrid` / `LumaDesktopUI`
- [x] **网格组件跨端**：`LumaGrid`（单元格 / 网格 / 框选 / 缩略图管线）被 mac 与 `LumaMobileUI`（`MobileHostGrid` / `PhoneRootView` / `PadRootView` / `PhoneGridProbe`）同时链接；位图走 `LumaImage` 别名，输入差异收在 `LumaPlatform`
- [x] **布局算法共用**：`LumaCore/GridLayout`、`ThumbnailSizing`、`PhotoWallLayout`、`WallViewport` 两端都调

### 3.6 数据层不变量（仅 mac，但必须守住）

- [x] `Locked` 收编 8 个直连缓存；迁移事务化 + `user_version` 守卫；`Luma.sqlite` 全仓仅一条活动写连接
- [x] 海报淘汰不再每次全表扫（新增量闸门 64 MB）
- [x] 回归用例：`runSchemaVersionGuardChecks` / `runLockedCacheChecks` / catalog attach 后读写

---

## 4. 跨端共享缺口（S 系列，按收益排序）

> 每条都给出「现在几份 / 在哪几行 / 修完之后怎么断言」。收益衡量：**改一次文案或加一个枚举值，需要动几个文件**。

### S1 源配置分享格式写了两遍（最高优先）— 已修，完成于 2026-12-03

两端交换 `luma.sources` 文件，原来格式定义各写一套：

| 端 | 文件 | 内容 |
|---|---|---|
| mac | [SourceTransfer.swift](../../Sources/Luma/Services/Infrastructure/SourceTransfer.swift) | 只剩 `SourceTransferOutcome`（菜单文案）；格式定义已下沉 |
| iOS | [MobileSources.swift](../../Sources/LumaMobileKit/MobileSources.swift) | 只剩 `MobileSourceStore`（持久化 / 主机合并 / 技能码）；格式定义已下沉 |
| 共享 | [SourceTransferModels.swift](../../Sources/LumaDomain/SourceTransfer/SourceTransferModels.swift) | `SourceTransferScope`（含 title / symbol / fileNamePrefix）、`SourceTransferFile`、`SourceTransferHeader`、`SourceTransferJSON`、`CatalogDomain.transferScope` |

- 落地：
  - 删掉 iOS 侧的 `MobileSourceScope`（三个 case 与中文标题原本与 mac 逐字相同）、`MobileSourceHeader`、`MobileSourceEnvelope`
  - iOS 改为 `SourceTransferJSON.header(of:)` + `items(_:from:)`：先按 header 判范围，再按范围选条目类型；格式标记与版本号都来自共享常量
  - `CatalogWizardView` 里手写的 `JSONSerialization` + `"luma.sources"` 字面量嗅探改为 `SourceTransferJSON.header(of:)`
- 实测：`grep -rn "MobileSourceScope" Sources` → **0**；`"luma.sources"` 字面量在 `Sources` 内 **1** 处
- 验证：`swift build`（18.32 秒）、`swift run LumaDataChecks` / `LumaContentChecks` 全绿、`make ios` 两个 scheme 通过

### S2 错误语义三份 — 已修，完成于 2026-12-03

| 位置 | 现在的角色 |
|---|---|
| [SourceError](../../Sources/LumaContentCore/Errors/SourceError.swift) | 唯一错误类型：11 个恢复动作 + 10 种 kind，mac 与 iOS 都用它 |
| [HostErrorMapper](../../Sources/LumaRemoteClient/HostErrorMapper.swift) | 主机报错的用户文案唯一来源（跟着 `HostClient` 同模块，iOS / iPad 共用） |
| `SourceErrorMapper`（mac） | 只做「各模块内部错误 → `SourceError`」的收敛，留在 App（它要认识 `CloudOAuthError` 等 `LumaSourceKit` 类型，放共享层会让网络层反向依赖解析层） |

- 落地：
  - 删除 `MobileFriendlyError`（30 行），改调 `HostErrorMapper.text`；`MobileHostModel` 与 `PhoneMeView` / `PhoneLibraryView` 三处调用点
  - 删除 `MobileSourceError`（4 个 case / 17 处引用），全部改为 `SourceError`：格式与空内容 → `.parse`、版本过新 → `.unsupported`、读不到 → `.unavailable`；文案逐字保留
  - iOS 的 `MobileSourceStore` 因此与 mac 共用同一套错误模型，界面拿到的都是 `LocalizedError.errorDescription`
- 实测：`grep -rn "MobileSourceError\|MobileFriendlyError" Sources` → **0**
- 验证：iPhone / iPad 两个 scheme 编译通过；`swift build` 通过

### S3 标题归一化两份 — 已修，完成于 2026-12-03

| 位置 | 现在的角色 |
|---|---|
| [TitleNormalizer.swift](../../Sources/LumaSourceKit/Metadata/TitleNormalizer.swift) | 唯一实现：括号 / 第X季 / 年份 / 画质标记的正则，加 `key()` 比对键 |
| [TMDBAPI.swift](../../Sources/LumaSourceKit/Metadata/TMDBAPI.swift) | `cleanedTitle` / `normalizedTitle` 各一行委托（mac 查 TMDB 用温和版本） |
| [MobileHot.swift](../../Sources/LumaMobileKit/MobileHot.swift) | `MobileHotKey.normalize` 一行委托 `matchKey`（聚合用激进版本） |

- 两处差异用 `qualityTagsInAnyPosition` 表达：TMDB 只剪**结尾**的 `HD/高清/正片/全集/完结`（片名中间不动，查询命中率更高）；聚合剪**任意位置**的 `4K/中字/国语/粤语` 等
- 断言：`LumaContentChecks` 新增 7 组——四种写法归一到同一个 key、英文片名、标点、结尾画质、温和版本保留中间文字、聚合版本剪掉中间文字、TMDB 两个入口与共享实现一致
- **行为差异登记**：`cleanedTitle` 现在也会剪掉方括号补充（`[国语]`），比原来多剪一类；`【片名】副标题` 仍会把主标题整段剪掉——这是两端一直有的行为，要改需单独评估

### S4 TMDB DTO 两份 — 已修，完成于 2026-12-03

| 位置 | 现在的角色 |
|---|---|
| [TMDBEnrichment.swift](../../Sources/LumaSourceKit/Metadata/TMDBEnrichment.swift) | 唯一实现：`TMDBEpisode` / `TMDBPerson` / `TMDBPersonCredit` / `TMDBMeta` / `TMDBTrendItem` 五个 DTO，加 `TMDBEnricher`（详情 / 分集 / 人物 / 作品 / 周榜 / 上映日期 / 横版剧照）与全部「JSON → DTO」纯映射 |
| [MobileTMDB.swift](../../Sources/LumaMobileKit/MobileTMDB.swift) | 87 行：只留「用哪把 Key（`MobileScrapeConfig`）、超时 8 秒、进程内缓存」，其余六个方法都是一行转发；`typealias` 让界面层调用点零改动 |
| [TMDBClient.swift](../../Sources/LumaSourceKit/Metadata/TMDBClient.swift)（mac） | 仍走 `CinemaMetadataSource` / `CinemaDetails` 那套宽结构——那是主机刮削入库用的字段集，与移动端详情页要的不是同一组需求 |

- 为什么要两套 DTO：mac 要分级、合集、制片公司、IMDb ID；移动端详情页只要评分 / 简介 / 分集 / 演员 / 作品。**共用的部分是请求与归一化**（同一个 `TMDBAPI`、同一个 `TitleNormalizer`），字段集不同是产品差异，不是重复
- 顺手修掉的重复：`departmentLabel`（TMDB 部门英文名 → 中文身份）、`nonEmpty`、`parseDate`、季号挑选、作品去重排序原来都在 iOS 侧，现在只有一份
- 实测：五个 DTO 各 **1** 处声明；`MobileTMDB.swift` 362 → **87** 行
- 断言：`LumaContentChecks` 新增 `runTMDBEnrichmentChecks`，覆盖单集映射（跳过无集号 / 空标题归 nil / 剧照尺寸）、季号挑选、作品去重与排序、榜单字段挑选、人物详情补齐与部门翻译

### S5 品牌色与设计令牌两套，且同名冲突 — 已修，完成于 2026-12-03

| 位置 | 现在的角色 |
|---|---|
| [LumaDesign.swift#L46-L74](../../Sources/LumaDesign/LumaDesign.swift#L46-L74) `LumaBrand` | **官网色板唯一真源**（coral / amber / mint / cyan / violet / pink），mac 侧 772 处引用，本轮**一行未动** |
| [PhoneBrand.swift](../../Sources/LumaMobileUI/PhoneBrand.swift) `MobileBrand` | 移动端品牌的**唯一真源**：暮金四步 + 界面强调色两档 + `ok` / `warn` / `danger` 语义色 |
| [PhoneTheme.swift](../../Sources/LumaMobileUI/PhoneTheme.swift) | 只做「按深浅模式挑值」：light / dark / media 三套里的颜色全部引用 `MobileBrand` |
| [MobileTokens.swift](../../Sources/LumaMobileUI/MobileTokens.swift) | iPad 原型语言的值层（中性灰底 + 蓝强调）；`ok` / `warn` / `danger` 改取 `MobileBrand` |

- 冲突根因：**同名不同类型**。`LumaMobileUI` 内的 `LumaBrand` 会遮蔽 `LumaDesign` 的 `LumaBrand`，同一个 `LumaBrand.amber` 在手机解析成褐金、在 mac 解析成浅黄，编译不报错；`gradient` 两边类型也不同（`Gradient` vs `LinearGradient`），但都满足 `ShapeStyle`
- 修法（按「mac 为准」）：mac 的 `LumaBrand` 命名与色值不动，**移动端改名 `MobileBrand`**（78 处引用 + `LumaBrandTile` → `MobileBrandTile`）
- 值层统一：`PhoneTheme` 三套里重复的强调色 / 语义色收进 `MobileBrand`，字面量逐位照抄（`accentOnLight 0.596/0.408/0.153`、`accentOnDark 0.910/0.706/0.404`、`ok 0.090/0.592/0.416`……），**像素零变化**；`MobileTokens` 的 `ok` / `warn` / `danger` 原先与 `PhoneTheme` 各存一份字面量（值相同），现在只有一份
- 登记为**合法双值层**：`MobileTokens`（iPad 原型：中性灰 + 蓝强调 `#2F6BFF`）与 `PhoneTheme`（iPhone 暮金）是两套产品语言，不是重复；两者只共用品牌色与语义色。改一次品牌色仍需同时确认 iPad 是否跟改，但不会再出现「同名两种含义」
- 实测：`enum LumaBrand` 1 处（`LumaDesign`）、`enum MobileBrand` 1 处、`MobileTokens` / `PhoneTheme` 各 1 处声明；移动端 `LumaBrand` 代码引用 **0**（只剩注释里的说明）
- 验证：`swift build` 通过；iPhone / iPad 两个 scheme 通过；两端启动无崩溃。截图逐像素比对在本机不可用（同一构建内 3 秒间隔的基线噪声就有 34%，内容动画主导），因此以「字面量逐位照抄」作为像素不变的依据

### S6 钥匙串格式手工对齐 — 已修，完成于 2026-12-03

- 共享：[CredentialVaultFormat.swift](../../Sources/LumaDomain/CredentialVault/CredentialVaultFormat.swift) 提供 service / account、`cloud.` 与 `cinema.` 前缀、`cloudPassword(id:)`、两个刮削键、`__meta.` / `__blocked.` 前缀，以及 `[String: Data]` 的编解码
- mac：`LumaKeychainVault` / `CloudSecretStore` / `CinemaKeychain` 三处都改为引用共享常量，旧条目迁移逻辑仍留在 mac（那是历史包袱，不是契约）
- iOS：`MobileKeychainVault` / `MobileCloudKeychain` / `MobileScrapeConfig` 改为引用同一份常量
- 实测：`"com.baymax.luma.credentials"` 全仓 **1** 处；`"cloud.password` 字面量 **1** 处；`"cinema.scraper_*"` 字面量 **0** 处（由前缀拼出）
- 验证：`swift run LumaDataChecks` 新增 `runSharedFormatChecks`，覆盖 service / account / 两个键 / 往返不丢字节 / 坏数据返回 nil

### S7 续播存储：判定为**合法的双实现**，只收状态机 — 已修，完成于 2026-12-03

| 位置 | 现在的角色 |
|---|---|
| [PlaybackProgressPolicy.swift](../../Sources/LumaDomain/Playback/PlaybackProgressPolicy.swift) | 判定唯一来源：`resumeThreshold` / `finishTolerance` / `hasPosition` / `isFinished` / `sameEpisode` |
| [SourcePlaybackProgressStore.swift](../../Sources/Luma/Services/Playback/SourcePlaybackProgressStore.swift)（mac） | 落盘到影院 JSON 与 `catalog_progress` 表；写入前调 `hasPosition` |
| [MobileProgress.swift](../../Sources/LumaMobileKit/MobileProgress.swift)（iOS） | 落盘到 `progress.json`；`save` 的三条判定全部委托 policy |
| [PlaybackProgressMerge.swift](../../Sources/LumaDomain/Playback/PlaybackProgressMerge.swift) | 只剩「两份进度留哪一份」；`resumeThreshold` 已搬去 policy，避免两处各存一个 3 |

- **不合并的理由**：两端都必须能离线续看，落盘介质本身就不同（主机 SQLite vs 设备沙盒）。硬合并只会引入「设备上写一条空进度」的同步问题
- 收掉的东西：`MobileProgressStore.save` 里的 `duration - 10` 与两处 `> resumeThreshold`、`LibraryStore+Cinema` 里裸写的 `record.position > 3`——这些数字以前分散在三个文件里
- **性能约束（本轮硬要求）**：policy 全部是 `Double` / `Int?` 比较，三个函数都加了 `@inlinable`，跨模块内联后编译产物等同于原来的内联比较；零分配、零 IO、不跨 actor。实际调用节奏也没变：`MobilePlayer` 的 `addPeriodicTimeObserver` 是 0.4 秒一拍，而 `saveProgress` 本身有 `≥5 秒` 的节流，policy 最多 0.2 次/秒。`MobileProgressStore.flush()` 的写盘策略**一行未动**
- 断言：`LumaDataChecks` 新增 `runPlaybackProgressPolicyChecks`（12 条），覆盖阈值边界（等于阈值不算有进度）、剩余 9 秒 / 11 秒 / 恰好播完、时长未知不算看完、同集保留 / 换集归零 / 无历史归零 / 直播集号 0
- 实测：`resumeThreshold` 常量全仓 1 处定义；`PlaybackProgressMerge.` 的外部引用 0 处

### S8 缓存分类描述（观察项，不排期）

`MobileCacheKind`（6 类，标题 + 软上限 300/400/80/60 MB）与 mac 的 `LibraryStore+Maintenance` + `TVStorageCenter` 描述同一批概念，但目录布局完全不同。共享收益低、改动面大，**先记录不动**。

### S9 移动端视图层正在重走 mac 的老路

- `MobilePlayer` 2,900 行、`PadRootView` 2,626、`PhoneCinemaView` 2,375、`MobileSourceViews` 2,313、`PhoneTVView` 2,111——单文件规模已经超过 F2 拆之前的 `SettingsView`（5,077 是极端值，但 2,000+ 的还有 5 个）
- 参考 F2 的拆法（主类型 + `body` + 带属性包装器的存储属性留在原文件，计算属性/方法进 extension）在移动端复做一轮
- 验收：`Sources/LumaMobileUI` 单文件 ≤800 行

---

## 5. 任务清单

### 5.1 阶段 A：共享层（S 系列 + A/G 系列）

- [x] **S1 源配置分享格式下沉 `LumaDomain`** — 完成于 2026-12-03（见 §4 S1）
  - 验收：`MobileSourceScope` = 0（实测）；`"luma.sources"` 字面量 1 处（实测）
- [x] **S2 错误语义收口** — 完成于 2026-12-03（见 §4 S2）
  - 验收：`MobileSourceError` / `MobileFriendlyError` 为 0（实测）
- [x] **S3 标题归一化统一** — 完成于 2026-12-03（见 §4 S3）
  - 验收：`LumaContentChecks` 7 组断言全绿
- [x] **S4 TMDB DTO 下沉** — 完成于 2026-12-03（见 §4 S4）
  - 验收：五个 DTO 各 1 处声明（实测）；`MobileTMDB.swift` 362 → **87** 行（验收线 ≤150）
- [x] **S5 设计令牌值层统一** — 完成于 2026-12-03（见 §4 S5）
  - mac 的 `LumaBrand` 与 772 处引用一行未动；移动端改名 `MobileBrand`（78 处），同名遮蔽消除
  - 验收：`enum LumaBrand` / `enum MobileBrand` / `MobileTokens` / `PhoneTheme` 各 1 处声明（实测）；移动端 `LumaBrand` 代码引用 0（实测）
- [x] **S6 钥匙串格式共用一个常量文件** — 完成于 2026-12-03（见 §4 S6）
  - 验收：`"com.baymax.luma.credentials"` 1 处（实测）；`"cloud.password` 1 处（实测）
- [x] **S7 续播判定抽 `PlaybackProgressPolicy`** — 完成于 2026-12-03（见 §4 S7）
  - 判定收进 `LumaDomain`，`@inlinable` 保证热路径等同于内联比较；落盘双实现保留
  - 验收：`LumaDataChecks` 新增 12 条断言；`resumeThreshold` 1 处定义
- [ ] **S9 移动端巨型视图拆分**（见 §4 S9）
- [x] **A1 直播源语义下沉** — 完成于 2026-12-01
  - `Sources/LumaSourceKit/TV/TVPlaylistService.swift`（`load` / `loadText` / `epgURL` / `catchupTemplate`）；`IPTVService` 退化为形状适配
- [x] **A2 频道模型统一** — 完成于 2026-12-01
  - `MobileChannel` 退化为 `TVChannel` 的界面包装
- [x] **A3 传输层收编** — 完成于 2026-12-01
  - `MobileHTTP` 改走 `HTTPSourceTransport`，自签信任统一由 `RequestProfile.trustSelfSigned` 表达
- [x] **A5 源接入统一派发** — 完成于 2026-12-01
  - `CatalogProviders.importSources(from:)` + 路由表；补上此前从未被路由到的 `huangguo`
- [x] **A6 provider 横向去重（按实测重新界定）** — 完成于 2026-12-01
  - 密钥 / UA / `parseTitle` 各 1 处；实测 `Catalog/` 14,747 → 14,722 行。原定 −1,500 行不成立：这些行数来自站点各自的解析逻辑，不是复制粘贴
  - 未做：镜像轮换 5 套统一（网络行为改造，需真机联调）
- [x] **G1 电视 / EPG 编排下沉** — 完成于 2026-12-03
  - 位置修正：`TVChannel` / `TVEPGData` 在 `LumaDomain`，而 `LumaContentCore` 不依赖 `LumaDomain`，所以共享层落在 `LumaDomain/TV/`
  - 画质档位统一：以前 mac 返回 2160/1080/1000/720、移动端返回 4/3/2/1/0，同一个频道两端会挑到不同线路
- [x] **G2 进度合并统一** — 完成于 2026-12-03

### 5.2 阶段 B：结构边界（mac 专属，跨端收益为间接）

> 说明：B 阶段降级。`LibraryStore` 是 mac 独有的图库编排中枢，iOS 走 `/v1` 不读它，所以「拆小它」对跨端共享**没有直接收益**。保留这些任务是因为它们的验收（单向依赖、无视图类型）是 L3「领域编排可下沉」的前提。

- [x] **B1 组合根化** — 完成于 2026-12-03
  - [AppEnvironment.swift](../../Sources/Luma/Store/AppEnvironment.swift) 持有 8 个跨图库域模型；`LibraryStore` 改计算属性转发（零分配、不进 Observation 追踪）
  - 留在 Store 的三个（`sourceHub` / `playbackProgressStore` / `playbackCoordinator`）构造即需 Store 实例，属「图库本体」而非「跨图库域模型」
- [ ] **B2 AI 域拆出**：`Store/AI`（34 文件 / 15,921 行）独立为 `AIStore`
  - 验收：`AIStore` 不 import `Features`；`LibraryStore` 行数下降 ≥ 12,000
- [x] **B3-Cloud 第一步** — 完成于 2026-12-03
  - 新增 `CloudDomain`，10 条连接 / 凭据动作（334 行）搬出；删 3 个 `LibraryStore+*`
  - 实测 Store 行数 57,303 → 57,321（**+18**）：域模型持 `store` 反向引用，`store.` 前缀吃掉了节省的字数
- [ ] **B3-Cloud 后续**：`+Cloud`(1,110)、`+CloudSnapshot`(871)、`+CloudLocal`(764)、`+CloudInfo`(694)、`+CloudInsight`(470)、`+Aggregate`(389)、`+CloudCache`(134)。`hydrateCloudCache` / `cloudThumbnail` 在缩略图热路径上，**本轮不动**
- [ ] **B3 验收标准重界定**：放弃「`LibraryStore` ≤ 8,000 行」，改为「新增功能默认落在域模型、`LibraryStore` 不再新增扩展文件」
- [x] **B4 消除 Store → Features 倒挂（第一批）** — 完成于 2026-12-03
  - `AppSettings` / `SettingsModels` / `AppModules` 下沉 `Services/`；`SystemUIActions` 移到 `Services/System`
  - 实测：Store + Services 引用到的 Features 类型 27 → 16（其中 5 个是注释或 `#if DEBUG` 脚手架）
- [ ] **B4b 剩余 11 个 UI 状态类型归位**：`NetworkCinemaSort`、`CloudStoragesHubTab`、`NamePromptPayload`、`CinemaDetailTarget`、`CinemaSubtitleQuery`、`AlbumPlaceholderStyle`、`AtlasLook`、`VideoPlaybackUI`、`HostApprovalPanel`、`EditState`、`PhotoRenderer`。收益记在 B3
- [x] **H1-a 切断 Store → Features（第一批，纯搬移）** — 完成于 2026-12-03
- [x] **H1-b 清 Store 里剩余的 UI 依赖** — 完成于 2026-12-03
  - `Store/` 下 `import SwiftUI` 23 → **2**、`import AppKit` 41 → **8**（全为 `NSImage` / `NSPasteboard` 等数据或系统类型）
  - 全程只删导入、只移动用户触发的菜单命令，热路径零改动

### 5.3 阶段 C：IO 与平台能力

- [ ] **C1 图片加载服务化**：`AtlasRemoteImage` 的 `URLSession + NSCache` 抽成 `ImageLoader`（带重试与内存上限），视图只订阅
  - 验收：`Features/` 下无 `URLSession.shared.data`
- [ ] **C2 ffmpeg 抽帧下沉**：`VideoScrubThumbnails` 的 `Process` 启动与管道读取移到 `PlaybackCore` 或 `Services`
  - 验收：`Features/` 下无 `Process(`
- [ ] **C3 播放器状态机化**：`VideoPlayerStage` 的 46 个 `@State` 收敛为 `VideoPlayerModel` 状态机
  - 验收：`@State` ≤ 10；播放 / 失败 / 转码判定可在无 UI 环境断言
  - 跨端收益：`PlaybackCore/VideoPlayerModel` 已存在，收敛后移动端 `MobilePlayer` 可直接复用同一状态机（S9 的前置）
- [x] **C4 主线程磁盘 IO 清零** — 完成于 2026-12-03
  - `commitEditedImage` 改 `async -> Bool`：JPEG 写盘 + 缩略图进 `Task.detached`，写成功才发布状态，写完重新定位 `photos` 下标
  - `PhotoEditor.save()`：渲染与 JPEG 编码一起进后台；`jpegData(from:)` → `nonisolated encodeJPEG`
  - `writePoster`：PNG 编码 + 写盘进后台，原子写、写完才提示
  - `EditPresetStore.saveCustom` 改 `async -> Bool`，走串行队列（保证「保存 → 删除 → 保存」顺序）
  - `applyStyle` / `commitBeautyRenders`：逐张写盘 + 缩略图进后台，失败的那张不发布状态
  - 缓存体积统计（缩略图 / 视频 / 电视 / 模型）与清理全部 `Task.detached`；`PlaceCache.json` 改串行后台队列
  - **未动**：`cloudThumbnail` / `cloudQuickThumbnail` / `hydrateCloudCache` / 目录载入链路 / `ImportService.writeJPEG`

### 5.4 阶段 D：数据层正确性（仅 mac，守住即可）

- [x] **D1 消除直连缓存数据竞争** — 完成于 2026-12-01
- [x] **D2 迁移事务化 + 版本校验** — 完成于 2026-12-01（`schemaVersion = 7`）
- [x] **D2-fix `user_version` 读失败不再当 0** — 完成于 2026-12-03
- [x] **D3 单写连接** — 完成于 2026-12-01（`CatalogDatabase.attach`）
- [x] **D4 批量写路径统一** — 完成于 2026-12-01（`assetInsertSQL` + `assetRow` 单点维护列序）
- [x] **D5 海报淘汰不再每次全表扫** — 完成于 2026-12-03
  - 前提校正：`SQLiteDatabase.transaction` 全程持 `NSRecursiveLock`，事务边界本就原子。真正的问题是持锁时长与无谓全表扫
  - 改法：`didReindexArtwork` 每次 attach 只跑一次；`bytesSinceEviction` 攒够 64 MB 才算总量；N 条 `DELETE` 合并 `executeMany`
- [x] **D6 并发收尾** — 完成于 2026-12-03（`onDirectCountsReady` / `searchIndex` → `Locked`；预热改 `takeFirst()`）
- [x] **D7 数据层回归用例** — 完成于 2026-12-03

### 5.5 阶段 E / F / J：契约与交付

- [x] **E1 Android 接入生成契约** — 完成于 2026-12-01
- [x] **E2 主机能力对齐** — 完成于 2026-12-01
- [x] **E3 版本与能力协商** — 完成于 2026-12-03
  - 共享判定：[HostCompatibility.swift](../../Sources/LumaDomain/RemoteContract/HostCompatibility.swift)（`HostCapability` 五个位 + `Status` + 文案 + `HostInfoResponse.compatibility` / `hostEnables`）
  - iOS：`MobileHostModel.hostCompatibility` / `hostEnables(_:)`；`PhoneRootView.visibleTabs` 与 `PadRootView.visiblePrimary` 都改成「本地开关 && 主机能力位」，当前页落在一个消失的入口上时退回图库；版本不一致时用同一份文案弹 toast（iPhone 与 iPad 都接了 `model.notice`）
  - Android：`core/HostCompatibility.kt`（同一套 `compatible / hostOutdated / clientOutdated`）、`PhoneApp` 按 `features` 过滤页签、底部显示一句版本提示
  - 主机侧本来就在按 `settings.module*` 下发这五个位，本轮没动主机
  - 验收：`swift run LumaDataChecks` 新增 `runHostCompatibilityChecks`（11 条：三种版本关系、默认用 `HostProtocolRules.version`、文案为空/可区分、五个能力位逐个映射）；`swift build` + iPhone / iPad scheme + `make android` 全部通过
  - 未做：Windows 端（本机无 .NET，仓库约定在 VM 内编译）
- [x] **E4 契约生成器补齐两个缺口** — 完成于 2026-12-03
  - 嵌套枚举：`HostPairStatusResponse.State` → 顶层 `HostPairState`（生成器只认顶层声明）
  - 可空默认值：`gen_kotlin.py` 对 `T?` 生成 `= null`，旧主机不返回新字段时不再抛 `MissingFieldException`
  - 验收：`make android` 从「编译失败」变为通过；Android 模拟器读到主机 60 项并渲染网格（见 §8.4）
- [x] **F1 测试脚手架出生产包** — 完成于 2026-12-03
  - `TestKitHarness`(1,447) / `UIBenchmarkRunner` / `UIPerformanceMonitor` 与 `RootView` 两处调用点进 `#if DEBUG`；`swift build -c release --product Luma` 通过
- [x] **F2 mac 巨型视图拆分** — 完成于 2026-12-03
  - `SettingsView` 5,077→762、`AIAssistantView` 4,724→728、`CatalogDetailView` 3,003→708，共 35 个 `+区域` 文件
- [x] **J1 Widget 快照单副本** — 完成于 2026-12-03
  - 先图后 feed、读写共用候选列表、读侧按 mtime 取最新并跳过中间态
- [x] **J1-b iOS App Group** — 完成于 2026-12-03
  - `Resources/LumaMobile.entitlements` 与 `LumaMobileWidget.entitlements` 补上 `com.apple.security.application-groups` = `group.ai.luma.shared`，与 `WidgetFeedStore.appGroupID` 的 iOS 分支逐字一致
  - 修前：`containerURL(forSecurityApplicationGroupIdentifier:)` 返回 nil，App 只能写进自己的沙盒，扩展读不到 → **真机上四个小组件全空**；模拟器因为走 `/tmp/luma-widget` 兜底看不出来
  - 实测：构建后 `LumaMobile.app-Simulated.xcent` 与 `LumaMobileWidgets.appex-Simulated.xcent` 都含该分组；启动 App 后共享容器里出现 `WidgetFeed.json` + `WidgetImages/`
  - 注意：真机安装需要带 App Group 能力的签名（免费 Apple ID 重签会丢掉该能力，届时小组件仍是空态）

---

## 6. 顺序与依赖

| 里程碑 | 内容 | 依赖 | 判断标准 |
|---|---|---|---|
| **M1 共享缺口** | S1–S7 | 无 | 每项「唯一实现」断言成立；`make verify-contract` 通过 |
| **M2 契约闭环** | E3 | M1（错误语义已统一） | 三端同一套版本 / 能力判定 |
| **M3 移动端视图** | S9 | M1（设计令牌先统一） | `LumaMobileUI` 单文件 ≤800 行 |
| **M4 结构边界** | B2 / B3 后续 / B4b | 无 | 单向依赖；`LibraryStore` 不再新增扩展文件 |
| **M5 播放器复用** | C1 / C2 / C3 | M3 | 两端共用 `VideoPlayerModel` |

原则：**先把「已经写了两遍」的收成一份（S），再把移动端视图拉回可维护规模（S9），最后才谈拆 mac 的上帝对象（B）。** 数据层有竞争时不做大范围搬移。

---

## 7. 验收命令

```bash
make verify-contract        # 契约生成物 check + Mac 编译 + Android 两端编译
swift build                 # 全模块编译
swift run LumaCoreChecks    # 核心算法 / 播放规划 / 归一化断言
swift run LumaContentChecks # 源激活策略 / 能力位 / 源接入路由
swift run LumaDataChecks    # 领域模型 + SQLite 持久化 + Locked 并发
swift run LumaAIChecks      # AI 能力契约 + 任务卡
make ios                    # iPhone / iPad 两个 scheme（XcodeGen）
make ios-ipa                # 未签名 ipa，供对方自签
make smoke-api              # 主机 /v1 冒烟：配对 → query → thumb → 401
make smoke-android          # 安卓端读库冒烟
```

跨端一致性只认 `make verify-contract` + `make smoke-*` + `make ios` 的组合；任何「本地能跑」不算通过。

**共享类断言（本轮新增，建议进 CI）**：

```bash
grep -rn "MobileSourceScope" Sources | wc -l          # S1 期望 0（已达标）
grep -rn '"luma\.sources"' Sources | wc -l            # S1 期望 1（已达标）
grep -rn "MobileSourceError\|MobileFriendlyError" Sources | wc -l   # S2 期望 0（已达标）
grep -rn '第\[一二三四五六七八九十0-9\]+季' Sources | wc -l            # S3 期望 1（已达标）
grep -rn "struct TMDBEpisode\|struct TMDBPerson\|struct TMDBPersonCredit\|struct TMDBMeta" Sources | wc -l  # S4 期望 4（已达标）
wc -l Sources/LumaMobileKit/MobileTMDB.swift           # S4 期望 ≤150（实测 87）
grep -rn "enum LumaBrand" Sources | wc -l             # S5 期望 1（已达标）
grep -rn "enum MobileBrand" Sources | wc -l           # S5 期望 1（已达标）
grep -rn "LumaBrand" Sources/LumaMobileUI | grep -v "///" | wc -l  # S5 期望 0 处代码引用（已达标；剩余命中只在注释里）
grep -rn "struct PhoneTheme\b" Sources | wc -l         # S5 期望 1（已达标）
grep -rn "resumeThreshold: Double" Sources | wc -l    # S7 期望 1（已达标）
grep -rn "PlaybackProgressMerge\." Sources | grep -v "PlaybackProgressMerge.swift" | wc -l  # S7 期望 0（已达标；合并规则只经 extension 调用）
grep -rn "enum HostCompatibility" Sources | wc -l     # E3 期望 1（已达标）
grep -rn "protocolVersion ==" Sources/LumaMobileUI Sources/LumaMobileKit | wc -l  # E3 期望 0（版本比较只在共享层）
grep -rn '"com\.baymax\.luma\.credentials"' Sources | wc -l  # S6 期望 1（已达标）
grep -rn '"cloud\.password' Sources | wc -l            # S6 期望 1（已达标）
find Sources/LumaMobileUI -name '*.swift' -exec wc -l {} + | sort -rn | head -6  # S9 期望全部 ≤800
```

---

## 8. 复审记录（2026-12-03，以当前代码为准）

代码在此期间改动很大（拆出 `LumaDesign` / `LumaGrid` / `LumaDesktopUI` / `LumaMobileKit`，新增 `LumaWidget`）。本轮以「跨端共享」为唯一目标重新核对，结论如下。

### 8.1 确认改善

- **视图基础层按平台切开**：`LumaUI` 只剩 4 行 re-export；`LumaGrid` 与 `LumaDesign` 可被 iOS 链接，`LumaDesktopUI`（AppKit）只给 mac。这是 L4 层第一次真正成形。
- **移动端逻辑与界面分层**：`LumaMobileKit`（无 SwiftUI）承载连接、源、缓存、回传；`LumaMobileUI` 只做界面；Kit 复用 `CatalogProviders` / `TVPlaylistService` / `TMDBAPI` / `XMLTVParser` / `HTTPSourceTransport`。
- **契约是当前最干净的一条线**：Kotlin 生成物进 `:core` 编译、Android 零 `org.json`、Windows 直接引 `LumaContract.cs`、mac 主机四条新路由全部注册。
- **数据层三处修复仍在**：`Locked` 收编、迁移事务化、单写连接；`user_version` 守卫漏洞已修。
- **mac 侧边界收紧**：`Store/` 的 `import SwiftUI` 23→2、`import AppKit` 41→8，UI 类型引用归零。
- **编排下沉见效**：电视并线 / 画质 / EPG 匹配 / 回看模板在 `LumaDomain/TV`，续播阈值统一，Widget 快照先图后 feed。

### 8.2 未改善 / 恶化

| 问题 | 实测 | 相对上次 |
|---|---|---|
| `LibraryStore` 仍是上帝对象 | 90 文件 / 45,405 行 / 1,648 方法 / 被 272 文件引用 | 文件 −1，行数 +71、方法 +52、引用 +6 |
| 第二梯队上帝对象 | `CatalogBrowserModel` 4,482 行 / 236 方法；`IPTVBrowserModel` 2,741 行 / 139 方法 | 同一反模式已成 3 份 |
| **移动端巨型视图** | `MobilePlayer` 2,900、`PadRootView` 2,626、`PhoneCinemaView` 2,375、`MobileSourceViews` 2,313、`PhoneTVView` 2,111 | **新识别**，相当于 F2 之前的 mac（S9） |
| **源配置格式两套** | `SourceTransferScope` ⟷ `MobileSourceScope` 三个 case 与中文标题逐字相同 | **S1 已修** |
| **错误语义三份** | `SourceError` / `MobileSourceError` / `MobileFriendlyError` | **S2 已修** |
| **品牌色同名两套** | `LumaDesign.LumaBrand`（官网色）⟷ `LumaMobileUI.LumaBrand`（暮金） | **新识别**（S5） |
| **标题归一化两份** | `TMDBAPI.cleanedTitle` ⟷ `MobileHotKey.normalize` | **S3 已修** |
| 视图层直接做 IO | `AtlasComponents.swift:115` 的 `URLSession.shared.data`；`VideoScrubThumbnails.swift:232` 起 `Process()` | 未动（C1/C2） |
| Widget 跨进程可见性 | App Group entitlement 未配置 | **已修（J1-b）** |

### 8.3 结论变化说明

1. **第一优先级从「拆 LibraryStore」改为「收共享缺口（S1–S7）」**：拆 mac 的上帝对象对 iOS / Android / Windows 零收益，而这七项每收一项，四个端同时受益。
2. **第二优先级是移动端视图（S9）**：`LumaMobileUI` 已经有 5 个 2,000+ 行文件，正在复制 mac 的老问题。趁 F2 的拆法还新鲜，先拆。
3. **「行数」不再是共享的度量**：B3 的实测（搬走 334 行后 +18）证明行数对共享毫无解释力。改用「同一语义的定义处数」。
4. **合法的双实现要明确登记**：续播落盘（S7）、缓存目录（S8）是产品需求导致的分叉，写进文档避免下一轮又有人去「合并」它们。

### 8.4 三端实跑记录（2026-12-03）

S1 / S6 完成后，把三端真正跑起来看了一遍。**跑起来才发现两个契约级 bug**，都已修（E4）。

| 端 | 构建 | 运行 | 结果 |
|---|---|---|---|
| macOS | `swift build` 67.38 秒 | 启动后进程存活、`System Events` 报 1 个窗口、无崩溃报告 | 通过 |
| iPhone | `xcodebuild LumaMobile` exit 0 | 模拟器安装启动 | 首页「影院还是空的」空态正常，5 个 Tab 就位 |
| iPad | `xcodebuild LumaPad` exit 0 | 模拟器安装启动 | 图库网格 + 侧栏全部渲染，连上 `LumaHostDev`，读到主机的项 |
| Android | `make android` 从失败到通过 | `luma-phone` 模拟器安装启动 | 我的页显示「LumaHostDev · photos · 60 项」，图库网格读到 60 项缩略图 |

Android 冷启动 `am start -W`：`TotalTime 1873 ms`（模拟器 + swiftshader 软渲染，非真机数据）。

**跑出来的两个问题（都已修）**

1. Android 编译不过：`HostPairStatusResponse.State` 是嵌套枚举，生成器只认顶层声明，Kotlin 端落到 `kotlin.collections.State` 报 `Ambiguity: State` → 提升为顶层 `HostPairState`。
2. Android 编译过了但读不到图库：`/v1/query` 抛 `MissingFieldException`，因为 Swift 的可选字段编码时整键省略，而 Kotlin DTO 没给默认值 → 生成器对可空类型补 `= null`。修复后同一台模拟器读到 60 项并渲染网格。

**没验证到的**

- **Windows**：仓库约定在 VM 内编译（`Makefile` 注释：「Windows 在 VM 内单独编译，不在这里」），本机没有 .NET 目标环境，未跑。
- **mac 界面截图**：`LUMA_SNAPSHOT` 能抓到窗口，但截图含用户照片内容，未纳入本文档；mac 的渲染由 iPad 端（同一套 `LumaGrid` / `LumaDesign`）间接佐证。
- **性能基线**：本轮只记录构建耗时与 Android 冷启动，没有做 C4 / D5 的前后对照 profiling。这两项的正确性由代码与 `LumaDataChecks` 断言保证，量化收益需要单独的基准轮次。

---

## 9. 变更记录

| 日期 | 变更 | 说明 |
|---|---|---|
| 2026-12 | 建立文档 | 基线来自全仓结构评审（App target / SourceKit / Persistence / 多端契约 / UI 重复度） |
| 2026-12-01 | M1 部分完成 | A1 直播源下沉；A2 移动端改用 `TVChannel`；A3 `MobileHTTP` 收编到 `HTTPSourceTransport` |
| 2026-12-01 | M2 完成 | D1 `Locked`；D2 迁移事务化 + `user_version` 校验；D3 单写连接 |
| 2026-12-01 | 契约闭环 | E1 Android 接入生成物；E2 mac 主机补齐 detail / playback / Range 切片 |
| 2026-12-01 | A5 完成 | 源接入唯一入口 + 路由表；新增 9 条路由断言 |
| 2026-12-01 | D4 完成 | 批量写统一：`assetInsertSQL` + `assetRow`；批量删并成 `IN (...)` |
| 2026-12-01 | A6 完成（重界定） | 密钥 / UA / `parseTitle` 各 1 处；实测 −25 行，原 −1,500 行目标源于对「重复」的误判 |
| 2026-12-03 | 复审并重置目标 | 目标统一为「跨端共享」；新增 S1–S9；B 阶段降级为结构边界；验收从「行数」改为「唯一实现」 |
| 2026-12-03 | H1-a / H1-b 完成 | `Store/` UI 类型引用归零；`import SwiftUI` 23→2、`import AppKit` 41→8；零热路径改动 |
| 2026-12-03 | D5 / D6 / D7 完成 | 海报淘汰新增量闸门；`SystemIndex` 剩余裸 var 进 `Locked`；新增三组回归用例 |
| 2026-12-03 | G1 / G2 完成 | `LumaDomain/TV/` 四件套；两侧委托；`resumeThreshold` 唯一来源 |
| 2026-12-03 | J1 完成 | Widget 先图后 feed、按 mtime 取最新、写完整理旧图 |
| 2026-12-03 | F1 / F2 完成 | 脚手架进 `#if DEBUG`（release 376.94 秒通过）；三个 mac 巨型视图 12,804 → 2,198 行 |
| 2026-12-03 | B1 完成 | 新增 `AppEnvironment` 组合根；8 个域模型改为计算属性转发 |
| 2026-12-03 | B4 第一批完成 | 设置层下沉 `Services/`；Store+Services 引用 Features 类型 27 → 16 |
| 2026-12-03 | B3-Cloud 第一步 | 新增 `CloudDomain`；10 条动作 / 334 行搬出；实测 Store 行数 +18，行数目标作废 |
| 2026-12-03 | C4 完成 | 编辑器 / 海报 / 预设 / 批量套用 / 缓存统计的磁盘 IO 全部离开主线程；缩略图热路径按要求不动 |
| 2026-12-03 | S1 完成 | `luma.sources` 的 scope 枚举 / 文件外壳 / 编解码下沉 `LumaDomain/SourceTransfer`；删 iOS 侧 `MobileSourceScope`、`MobileSourceHeader`、`MobileSourceEnvelope`；`CatalogWizardView` 去掉手写 JSON 嗅探。实测 `MobileSourceScope` 0、`"luma.sources"` 1 处；`swift build` + `make ios` + 两个检查套件通过 |
| 2026-12-03 | S6 完成 | 新增 `LumaDomain/CredentialVault/CredentialVaultFormat`：service / account / `cloud.` 与 `cinema.` 前缀 / 网盘密码键 / 两个刮削键 / 值编解码。mac 三处（`LumaKeychainVault`、`CloudSecretStore`、`CinemaKeychain`）与 iOS 三处（`MobileKeychainVault`、`MobileCloudKeychain`、`MobileScrapeConfig`）改为引用同一份常量。实测字符串字面量各 1 处 |
| 2026-12-03 | E4 完成（跑出来的） | 三端实跑发现两个契约级 bug：嵌套枚举 `State` 未生成（Kotlin 编译失败）、可空字段无默认值（Android 运行时 `MissingFieldException`）。分别改为顶层 `HostPairState` 与 `gen_kotlin.py` 生成 `= null`。`make android` 通过，模拟器读到主机 60 项并渲染网格；`LumaDataChecks` 新增 S1/S6 共享层断言全绿 |
| 2026-12-03 | S3 完成 | 新增 `LumaSourceKit/Metadata/TitleNormalizer`，`TMDBAPI.cleanedTitle` / `normalizedTitle` 与 `MobileHotKey.normalize` 各一行委托；差异用 `qualityTagsInAnyPosition` 表达。`LumaContentChecks` 新增 7 组断言（四种写法同一 key、温和/激进两种剪枝、TMDB 入口一致） |
| 2026-12-03 | S2 完成 | 新增 `LumaRemoteClient/HostErrorMapper`（主机报错文案唯一来源）；删 `MobileFriendlyError` 与 `MobileSourceError`，iOS 统一抛 `SourceError`（格式 → `.parse`、版本 → `.unsupported`、IO → `.unavailable`）。实测两个符号引用为 0；iPhone / iPad scheme 均编译通过 |
| 2026-12-03 | S4 完成 | 新增 `LumaSourceKit/Metadata/TMDBEnrichment`：五个 DTO + `TMDBEnricher` + 全部「JSON → DTO」纯映射（含部门翻译、季号挑选、作品去重排序）。`MobileTMDB` 362 → 87 行，只留 Key / 超时 / 缓存，`typealias` 保证界面调用点零改动。`LumaContentChecks` 新增 `runTMDBEnrichmentChecks`；`swift build` + iPhone / iPad 两个 scheme 通过 |
| 2026-12-03 | S5 完成 | 以 mac 为准：`LumaDesign.LumaBrand` 与 772 处引用一行未动；移动端 `LumaBrand` → `MobileBrand`（78 处 + `LumaBrandTile`），同名遮蔽消除。`PhoneTheme` 三套主题的颜色改为引用 `MobileBrand`，字面量逐位照抄（像素零变化）；`MobileTokens` 的 ok / warn / danger 收为同一份。登记 `MobileTokens`（iPad 原型）与 `PhoneTheme`（iPhone 暮金）为合法双值层。`swift build` + 两个 scheme 通过 |
| 2026-12-03 | S7 完成 | 新增 `LumaDomain/Playback/PlaybackProgressPolicy`：`resumeThreshold` / `finishTolerance` / `hasPosition` / `isFinished` / `sameEpisode`。三个函数 `@inlinable`，热路径开销等同于内联比较，零分配零 IO，`flush()` 写盘策略未动。mac 四处与 iOS 两处调用点改为语义调用，`LibraryStore+Cinema` 里裸写的 `> 3` 一并收掉。`LumaDataChecks` 新增 12 条断言；`swift build` + iPhone / iPad scheme 通过 |
| 2026-12-03 | E3 完成 | 新增 `LumaDomain/RemoteContract/HostCompatibility`：`HostCapability` 五能力位 + 版本状态 + 文案 + `HostInfoResponse` 扩展。iOS 的 `MobileHostModel.hostCompatibility` / `hostEnables` 接了 `PhoneRootView.visibleTabs` 与 `PadRootView.visiblePrimary`，版本不一致弹同一份文案；Android 新增 `core/HostCompatibility.kt` 并按 `features` 过滤页签。`LumaDataChecks` 新增 11 条断言；`swift build` + 两个 iOS scheme + `make android` 通过（Windows 未编译） |
| 2026-12-03 | J1-b 完成 | iOS 主 App 与小组件扩展补 App Group `group.ai.luma.shared`。修前真机小组件读不到快照（模拟器靠 `/tmp` 兜底看不出来）。实测两个 target 的 Simulated xcent 都带该分组，启动后共享容器出现 `WidgetFeed.json` 与 `WidgetImages/`。顺带跑通 Windows：`Luma.Windows.Core` + `Checks`（net9.0）`0 警告 0 错误`，`App` 是 `net9.0-windows` 只能在 Windows 上编；三个生成物 check 一致 |