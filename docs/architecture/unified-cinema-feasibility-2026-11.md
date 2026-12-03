# 网盘影院统一（聚合影院）可行性报告

**主题：把「每个网盘一个影院入口」收敛为「一个聚合影院」，界面复刻单盘影院原始界面并叠加聚合能力**

| 项目 | 内容 |
| --- | --- |
| 版本 | v1.0 |
| 日期 | 2026-11-30 |
| 状态 | 评估稿，不改代码 |
| 关联文档 | [统一聚合影院设计报告](file:///Users/lijialong/Documents/gitlab/photos/docs/design/unified-cinema-design-2026-11.md)、[模块化与公共抽象建议](file:///Users/lijialong/Documents/gitlab/photos/docs/architecture/modularization-abstraction-2026-11.md) |
| 核心结论 | **可行，且成本低于直觉**。影院的模型 / UI / 刮削 / 播放 / 续播六个网盘本来就共用同一套实现，「独立」的只是作用域、索引键与侧边栏入口；聚合影院雏形（`CloudStoragesCinemaView`）已存在。真正的缺口是聚合层控制台降级、聚合在视图层重算、入口分散三件事 |

---

## 0. 结论速览

1. **「每个网盘有独立影院」与代码事实不符**：全部 6 类网盘（WebDAV / SMB / 阿里 / 百度 / 夸克 / 115）共用同一个 `CinemaLibraryView`、同一套 `CinemaModels`、同一条刮削与播放链路，差异收敛在 `CinemaScope.mount(UUID)` 作用域与 `CloudService.stream` 的流分发分支。**要「抽离」的不是代码，是入口与聚合层。**
2. **聚合影院已经存在一半**：`CloudStoragesCinemaView`（网络存储 Hub › 影院分页）已把所有网盘的刮削结果汇成海报墙，复用单盘影院的详情组件与播放入口。它的问题是**控制台降级**（筛选 / 排序 / 视图是独立轻量版枚举）与**聚合在视图层每次 body 重算**。
3. **推荐方案 B：以 `CinemaLibraryView` 为唯一影院界面，引入聚合作用域**。把 `CinemaScope` 扩展出聚合能力，让单盘影院的完整控制台（`CinemaToolbarConsole` 全套筛选 / 排序 / 视图）原样作用于「全部存储」；`.cloudCinema(mountID)` 旧路由保留并重定向为「聚合影院 + 锁定来源」，AI 工具、深链、TestKit 截图全部不受破坏。
4. **不建议彻底删除单盘作用域**：文件夹钻取（`CinemaFolder` 目录树）、按盘刮削、AI 工具的 scope 枚举都依赖单盘作用域。用户可见层只留一个影院入口，内部能力原样保留。
5. **主要风险**：聚合条目 ID 需带来源前缀避免冲突；`CinemaAggregate` 需下沉到 Store 层并缓存（AGENTS.md §11 禁止 body 重计算）；`CloudStoragesCinemaView` 已 2272 行超限（AGENTS.md §3），本方案顺带退役约 1400 行聚合代码，净收益为正。

---

## 1. 背景与问题

当前网络存储区的产品形态：

- 侧边栏每个网盘挂载行主点击即打开**该盘的影院**（[CloudMountSidebarRow.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Sidebar/CloudMountSidebarRow.swift) L191-194 → `store.sourceHub.activate(.mountCinema(mount.id))`）。
- 网络存储 Hub（[CloudStoragesHub.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Cloud/CloudStoragesHub.swift) L10：网盘管理 / 图库 / 影院 / 续播四分页）里另有一个**聚合影院分页**。

问题：

1. 两个影院入口并存（每盘一个 + 聚合一个），用户要在 N 个盘的影院之间来回切换才能看到全部影片；
2. 聚合影院是**降级体验**：筛选只有 3 档（全部 / 有海报 / 最近 30 天）、排序只有 3 种（[CloudCinemaModels.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Cloud/CloudCinemaModels.swift) L34-77），而单盘影院有观看状态 / 分辨率 / DV·HDR·Atmos·HFR 规格 / 时长 / 评分完整筛选与 6 种排序（[CinemaModels.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/LumaDomain/CinemaModels.swift) L392-471）；
3. 同一部剧分散在多个盘时（115 存一份、夸克存一份），没有任何合并或线索。

目标：**一个影院**。界面为影院原始界面的复刻（同一套控制台、视图形态、详情页），叠加聚合带来的新内容（来源徽章、跨盘续看、按盘汇总、跨盘版本合并）。

---

## 2. 现状盘点

### 2.1 「独立影院」的真实含义（重要纠偏）

在 `Sources/` 全库检索 `(quark|aliyun|baidu|115|webdav|smb) × (cinema|影院)` 的组合，**不存在任何按网盘品牌拆分的影院代码**。实际结构：

| 层 | 是否按网盘拆分 | 事实 |
| --- | --- | --- |
| 数据模型 | ❌ 共用 | `CinemaEntry` / `CinemaSeries` / `CinemaFile`（[CinemaModels.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/LumaDomain/CinemaModels.swift) L1098-1601）无任何网盘分支 |
| 影院 UI | ❌ 共用 | `CinemaLibraryView(mountID:)`（[CinemaLibraryView.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Cinema/CinemaLibraryView.swift) L10）+ 21 个扩展文件，`mountID` 仅用于推导 `CinemaScope` |
| 刮削 | ❌ 共用 | `CinemaScraper`（TMDB / 豆瓣 / TVDB），产出按 scope 存 `cinemaIndexes` |
| 持久化 | ⚠️ 分键 | `cinema_index`（本地）/ `cinema_index_<mountUUID>`（每盘），见 [LibraryStore+Cinema.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Store/Cinema/LibraryStore+Cinema.swift) L90-97 |
| 播放 | ❌ 共用 | `PlaybackTarget.provider(.mountCinema(uuid))` → `CloudService.stream` 按 kind 分发 |
| 流解析 | ✅ 分支 | 唯一真正差异点：[CloudProviders.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Services/Cloud/CloudProviders.swift) L1037-1164 的 switch |
| 入口 | ✅ 每盘一个 | 侧边栏 `.cloudCinema(UUID)` 路由 |

**结论：所谓「抽离成一个影院」，工程上是把「多入口 + 视图层聚合」改成「单入口 + 作用域聚合」，不涉及任何网盘协议改造。**

### 2.2 网盘流分发差异（聚合层无需关心的部分）

| 网盘 | 鉴权 | 播放地址 | 特殊逻辑 |
| --- | --- | --- | --- |
| WebDAV | Basic | 目录真实 href | 唯一支持写入 |
| SMB | 账密 + 系统挂载 | 本地挂载点 fileURL | 依赖挂载可用性 |
| 阿里云盘 | OAuth / Cookie / 扫码 | downloadURL，失败回退官方 HLS | Referer 校验 |
| 百度网盘 | OAuth | `BaiduOAuth.streamURL(fsID:)` | 20MB 以上强制 UA |
| 夸克 | Cookie | 转码 CDN 直链 → 回退下载直链 | `cloudRestricted` 风险内容拦截 |
| 115 | Cookie | downloadURL(pickCode) | 双 UA 重试 + 探活 |

这些差异全部被 `ResolvedStream(isHLS:)` 归一化，播放内核 `PlaybackCore` 无感知。聚合影院唯一需要透出的盘级字段是 `CinemaFile.cloudRestricted`（夸克受限内容）与 `CloudMount` 品牌图标 / 名称。

### 2.3 两套影院体系辨析（避免方案混淆）

项目里「影院」有两套，本报告只针对前者：

| | 网盘影院（刮削影院） | 网络影院（NetworkCinema） |
| --- | --- | --- |
| 数据来源 | 网盘 / 本地**文件** → 刮削（TMDB / 豆瓣 / TVDB） | 苹果 CMS 等在线源实时拉取 |
| 主模型 | `CinemaEntry` / `CinemaSeries` | `NetworkCinemaItem`（[NetworkCinemaModels.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/LumaDomain/NetworkCinemaModels.swift) 文件头明确声明两套体系独立） |
| 播放 | `.provider(.mountCinema/.localCinema)` | `.provider(.catalog)` |

两者已有桥接点：`store.searchOnlineCinema(_:)`（影院 → 网络影院搜索）与 `cinemaEntry(tmdbID:kind:)` 反查。**聚合影院不合并这两套数据层**（详见风险节）。

### 2.4 已就位的六层聚合基础

1. **UI 聚合雏形**：`CloudStoragesCinemaView`（[CloudStoragesCinemaView.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Cloud/CloudStoragesCinemaView.swift)）已实现 `buildWall()` 跨盘聚合、内联复用 `CinemaDetailView` / `CinemaSeriesDetailView`、打开 / 续看时先 `activateCinemaScope(.mount)` 再走原链路（L1100-1142）。
2. **源注册**：`SourceHubModel` + [LibraryStore+SourceRegistry.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Store/Shared/LibraryStore+SourceRegistry.swift) L109-138 已把「本地影院 + 每盘影院」注册为 `SourceDescriptor(kind: .cinemaFeed)`。
3. **统一内容仓库**：`CinemaContentRepository`（ContentRepositories.swift L294）按单 scope 实现，天然可多实例并行聚合。
4. **统一播放**：`PlaybackContract` / `PlaybackCoordinator` / `LibraryPlaybackProvider` 全源收敛。
5. **统一续播**：`CinemaProgressRecord.mountID`（CinemaModels.swift L1411-1413）+ `cloudMountContinueRecords` 已天然跨盘。
6. **AI 工具**：`list_cinema_scopes` / `cinema_health_report`（[AILibraryCinemaTools.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/LumaAI/AILibraryCinemaTools.swift)）已按「作用域集合」而非「单个盘」设计。

---

## 3. 方案可行性分析

### 3.1 方案对比

| | 方案 A：升级聚合页 | **方案 B：聚合作用域进原影院（推荐）** | 方案 C：Store 级大重构 |
| --- | --- | --- | --- |
| 思路 | 把单盘控制台搬进 `CloudStoragesCinemaView` | `CinemaScope` 增聚合 case，`CinemaLibraryView` 原样渲染聚合作用域 | 新建跨 scope 聚合快照层 + 新页面 |
| 「原始界面复刻」 | ✗ 属于重做 | ✓ 同一个视图、同一套组件，零重写 | ✗ 新界面 |
| 控制台能力 | 需复制全套筛选（易分叉） | 天然完整（`CinemaToolbarConsole` 不动） | 需重建 |
| 代码量 | 净增（聚合页已 2272 行超限） | **净减**（退役聚合页约 1148 行 + CloudCinemaModels 237 行） | 大增 |
| 单盘能力（文件夹钻取等） | 保留原入口 | 「聚合 + 锁定来源」覆盖全部 | 需额外保留 |
| 风险 | 两套 UI 长期分叉 | `CinemaBrowse` 56 个函数需支持多 scope | 迁移面最大 |

**推荐方案 B**。它与用户诉求「界面为影院的原始界面复刻」逐字吻合：影院还是那个影院，只是作用域从「一个盘」变成「全部盘 + 可锁定单盘」。

### 3.2 方案 B 的技术可行性逐层验证

**Domain 层（可行，改动小）**

- `CinemaScope`（CinemaModels.swift L146-149）现只有 `.local` / `.mount(UUID)`。新增 `case allMounts`（或 `case aggregate(Set<UUID>)`）。`CinemaScope` 是 `Hashable` 字典键，扩 case 不影响既有分键持久化。
- 聚合条目 ID：`CinemaEntry.id` / 剧集 `photoID` 在单盘内唯一，跨盘需验证。稳妥做法是聚合层包装 `AggregateCinemaItemID = (mountID, entryID)`，卡片 `Identifiable` 用 `"movie-\(mount.id)-\(entry.id)"`（聚合影院 `buildWall()` L1055 已是这个格式，直接沿用）。

**Store 层（可行，中等改动）**

- `cinemaAggregate(for:)` / `cinemaEntries(for:)` / `cinemaSeries(for:)`（[LibraryStore+CinemaBrowse.swift](file:////Users/lijialong/Documents/gitlab/photos/Sources/Luma/Store/Cinema/LibraryStore+CinemaBrowse.swift)）在 `.allMounts` 分支合并各盘字典。合并为纯内存拼接，条目量级 = 各盘刮削条目之和（数千级以内），性能可控。
- 必须按 AGENTS.md §11 缓存：聚合快照以「各 scope 索引版本 + mounts 列表」为缓存键，刮削写回时失效。
- `cinemaPassesFilters` 等筛选函数作用于条目本身，与 scope 无关，天然可复用。

**UI 层（可行，改动小）**

- `CinemaLibraryView` 渲染逻辑读 `cinemaAggregate(for: scope)`，聚合作用域进来即「原始界面复刻」。
- 增量 UI 只有三处：控制台加「来源」选择器（锁定某盘 = 现单盘影院，含文件夹 Tab）；卡片 / 列表行加来源徽章（复用 `CloudCinemaPosterCard` L97-108 已有的胶囊样式）；书架「接着看」用跨盘 `cloudMountContinueRecords`。

**导航层（可行，兼容性可保）**

- 侧边栏网盘行主点击从 `openCinema()` 改为「聚合影院 + 锁定该盘」；右键「打开影院」同理。
- `.cloudCinema(UUID)` 路由**保留**，GalleryView 分发时改为 `CinemaLibraryView(scope: .aggregate, locked: mountID)`（现为 L789 `SidebarItem.cloudCinema(UUID)` → `CinemaLibraryView(mountID:)`）。旧路径、AI `navigate` 工具、TestKit `screens.json` 不破坏。
- `CloudStoragesHub` 影院分页改为承载同一个聚合作用域视图（或直接路由到影院页）。

**播放 / 续播（已就绪，零改动）**

- 播放走 `entry.file.cloudMountID` → `PlaybackTarget.provider(.mountCinema)`，与当前作用域无关（PlaybackSourceResolver.swift L60-69）。
- 跨盘续播：`CinemaProgressRecord.mountID` + `activateCinemaScope(.mount)` + `openCinema`，聚合影院 `resume()`（L1129-1137）已实现，直接搬入。

**刮削（可行，需补队列）**

- 现状按盘 `startCinemaScrape(for: .mount(id))`。聚合作用域补「刮削全部存储」= 顺序执行各盘（复用现有任务中心 `SourceJob` / 进度 UI），无协议改动。

### 3.3 需要明确的语义决策

| 决策点 | 建议 |
| --- | --- |
| 跨盘同剧（同 tmdbID）是否合并成一张卡 | 一期不合并、展示来源徽章与「N 个存储」角标；二期做合并 + 版本 / 线路切换（对齐网络影院多源线路的成熟模式） |
| 文件夹 Tab 在聚合作用域 | 禁用并说明「文件夹按存储组织，请先在来源选择器锁定存储」；锁定单盘后文件夹钻取原样可用 |
| `.local` 本地影院是否并入聚合 | 一期只聚合网盘（与用户诉求一致）；本地影院入口不变。模型上 `allMounts` 不含 `.local`，避免混淆本地库与网盘内容 |
| `SourceHub` 的 `.mountCinema(uuid)` 激活语义 | 保留（等于「聚合 + 锁定」），`SourceRegistry` 不需要新增聚合源描述符，聚合影院是一个页面而非一个源 |

### 3.4 影响面清单（改动前后必须同步）

按 AGENTS.md §15 / §16 要求，以下文件需随方案同步：

- [AGENTS.md](file:///Users/lijialong/Documents/gitlab/photos/AGENTS.md) §10「网盘侧边栏的树结构…影院（网盘自有）」的描述；
- `README.md` 影院相关章节；
- `Tools/testkit/screens/screens.json` 与 `TestKitHarness.screens`（若聚合影院页 ID / 标题变化）；
- 超限文件清单（AGENTS.md §3）：`CloudStoragesCinemaView` 2272 行 → 退役后移出清单。

---

## 4. 风险与约束

| # | 风险 | 等级 | 缓解 |
| --- | --- | --- | --- |
| 1 | **视图层聚合性能**：现 `buildWall()` 在 body 里每次重算，多盘后帧率下降 | 高 | 下沉 Store 层 + 按索引版本缓存（AGENTS.md §11 硬约束） |
| 2 | **跨盘 ID 冲突**：聚合集合中 `entry.id` / `photoID` 可能撞车 | 中 | 聚合层统一使用 `(mountID, id)` 复合键；播放 / 详情反查时先回单盘索引 |
| 3 | **两套影院误合并**：把 NetworkCinema 也塞进聚合 | 中 | 明确边界：聚合影院只聚合刮削索引；网络影院经 `searchOnlineCinema` 点对点桥接（现状已够用） |
| 4 | **删除入口的肌肉记忆破坏**：用户习惯点网盘行进影院 | 中 | 主点击 = 聚合 + 锁定该盘，行为近似原单盘影院（同一界面、同一控制台、默认来源锁死），感知成本≈0 |
| 5 | **文件夹钻取语义**：聚合作用域无统一目录树 | 低 | 锁定来源后启用文件夹 Tab |
| 6 | **夸克受限内容透出**：`cloudRestricted` 在聚合墙上的可播性提示 | 低 | 卡片角标 + 点击时沿用现有可读错误 |
| 7 | **单文件 2000 行上限** | 低 | 方案 B 净减代码；新增逻辑放 `CinemaLibraryView+Aggregate.swift` 等新扩展文件 |
| 8 | **刮削风暴**：「刮削全部」并发打满配额 | 低 | 顺序队列 + 任务中心统一进度 / 取消 |

---

## 5. 实施分期建议

| 期 | 内容 | 验证 |
| --- | --- | --- |
| P1 骨架 | `CinemaScope` 聚合 case + Store 层聚合快照（含缓存）+ `CinemaLibraryView` 渲染聚合作用域 + 侧边栏 / Hub 入口收敛 + `.cloudCinema` 重定向 | `./build.sh debug`；testkit `screens` 截聚合影院页；旧路由跳转正确 |
| P2 补齐 | 控制台来源选择器、卡片来源徽章、跨盘接着看、每存储汇总行、「刮削全部」队列 | `swift run LumaCoreChecks`；`ui_perf.py` 聚合墙滚动帧率 |
| P3 增强 | 跨盘同剧合并（tmdbID）+ 多存储版本切换、聚合体检报告（复用 `cinema_health_report`）、退役 `CloudStoragesCinemaView` 与 `CloudCinemaModels` | 行为保持重构单独提交（AGENTS.md §3） |

---

## 6. 结论

**「把每个网盘的独立影院抽离成一个影院」可行，且比预期便宜。**

- 影院本体（模型 / UI / 刮削 / 播放 / 续播）六个网盘早已共用一套代码，「独立」的只是 `CinemaScope` 作用域与侧边栏入口——这是本方案成本低的根本原因。
- 采用方案 B：**不新写界面，把聚合作为新作用域灌进现有 `CinemaLibraryView`**，即天然满足「影院原始界面复刻」；聚合带来的增量（来源选择器、来源徽章、跨盘续看、按盘汇总、全盘刮削）逐层叠加。
- 保留 `.mountCinema` 作用域与 `.cloudCinema(UUID)` 路由作为兼容层，删除的只是「每个盘一个影院页面」的用户感知，不删除任何能力。
- 主要工程风险集中在 Store 层聚合缓存与跨盘 ID 复合键，均为常规工程问题，无协议 / 无第三方依赖引入，符合 AGENTS.md 全部硬约束。

设计层面（页面结构、控制台规格、卡片 / 书架 / 详情的聚合增量、交互与状态）见《[统一聚合影院设计报告](file:///Users/lijialong/Documents/gitlab/photos/docs/design/unified-cinema-design-2026-11.md)》。
