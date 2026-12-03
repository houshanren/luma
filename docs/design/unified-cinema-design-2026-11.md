# 统一聚合影院设计报告

**主题：一个影院看全部网盘——原始影院界面的完整复刻 + 聚合带来的增量内容**

| 项目 | 内容 |
| --- | --- |
| 版本 | v1.1 |
| 日期 | 2026-11-30 |
| 状态 | 设计稿，不改代码 |
| 关联文档 | [可行性报告](file:///Users/lijialong/Documents/gitlab/photos/docs/architecture/unified-cinema-feasibility-2026-11.md)（方案 B）、[影院海报墙对标研究](file:///Users/lijialong/Documents/gitlab/photos/docs/design/cinema-poster-wall/index.html)、[UI 设计系统](file:///Users/lijialong/Documents/gitlab/photos/docs/ui-design-system.md) |
| 设计原则 | **复刻优先、增量克制**：影院还是用户认识的那个影院（同一控制台 / 视图形态 / 详情页），聚合只带来「来源」这一新维度 |
| 修订 | v1.1（2026-11-30）：拍板两项入口决策——①**全局唯一影院入口**（每盘树内「影院」子行删除，网盘行主点击 / 右键保留一键直达）；②**顶部栏 100% 复刻现影院控制台**，唯一新增控件为来源选择器（方案 A，样式沿用控制台现有组件语言，不另起新视觉） |

---

## 0. 设计目标

1. **原始界面复刻**：聚合影院 = 现单盘影院 `CinemaLibraryView` 的全部界面与交互，一字不差地作用于「全部存储」——完整控制台（分类 Tab、视图模式、观看状态 / 分辨率 / 规格 / 时长 / 评分筛选、6 种排序、搜索、刮萃、家长控制）、四种视图形态（书架 / 海报墙 / 卡片 / 列表）、同一套详情页与演职员页。
2. **聚合增量**：只新增与「来源」相关的信息——来源选择器、来源徽章、跨盘接着看、每存储汇总、全盘刮削、跨盘版本合并。除此之外不新增任何与单盘影院不一致的界面元素。
3. **零能力回退**：锁定单个存储时，能力必须等于现单盘影院（含文件夹钻取、右键重新刮削、合集、PIN）。

---

## 1. 信息架构与入口

### 1.1 入口收敛（改动前后）

**已拍板（v1.1）**：全局只露一个影院入口。每盘树内「影院」子行删除；网盘行主点击与右键保留一键直达（进聚合影院并锁定该盘）；单盘作用域 `.mount(UUID)` 内部保留——**能力不删、入口减一**。

| 入口 | 现状 | 设计后 |
| --- | --- | --- |
| 每盘树内「影院」子行（[CloudMountDetailView.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Sidebar/CloudMountDetailView.swift) L127-175 `cinemaRow`，每盘一个） | 展开即露出，每盘树默认唯一可见入口 | **删除**。每盘树简化为 媒体类型 → 更多项目 → 场景 → 相簿（与系统图库分区平齐）；原行上的已识别数徽章与刮削进度移入 §5.4 每存储汇总行 |
| 侧边栏网盘行主点击 | 打开该盘影院（`.cloudCinema(id)`） | 保留一键直达，进**聚合影院并锁定该盘**（控制台来源选择器选中它；界面与原单盘影院一致，肌肉记忆不变） |
| 侧边栏网盘行右键「打开影院」 | 同上 | 保留（文案不变，语义变为「在聚合影院中查看此盘」） |
| 侧边栏网盘行右键「刮削这个网盘的视频」 | 单盘刮削 | 不变 |
| **全局唯一影院入口**：网络存储分区层「影院」固定行（新增，位于各网盘行之前） | 不存在（由 Hub › 影院分页承担） | 打开聚合影院，**来源 = 全部存储**；与 Hub › 影院分页（同一视图）互为入口 |
| `.cloudCinema(UUID)` 深链 / AI navigate | 单盘影院页 | 聚合影院 + 锁定来源（路由保留，行为重定向；旧深链与 AI 工具不受破坏） |
| 本地影院（`.cinema`） | 本地库影院 | **不并入**（本地库与网盘内容语义不同，一期明确边界） |

入口数量：改动前 = N（每盘一个）+ 1（Hub 聚合页）= **N + 1**；改动后 = **1**（分区层固定行与 Hub 分页同指向聚合影院）。用户从任何盘进入影院，看到的都是同一个界面，只是来源选择器停在不同的盘上。

### 1.2 作用域模型

```text
CinemaScope（扩展）
├─ .local                 本地库影院（现状不变）
├─ .mount(UUID)           单盘作用域（保留：内部索引、刮削、AI 工具、深链兼容）
└─ .allMounts             聚合作用域（新增）＝ 合并全部 .mount(UUID) 的索引
        └─ 来源锁定 = 聚合作用域 + selectedMountID 过滤（非独立作用域）
```

---

## 2. 页面结构总览

聚合影院页（`CinemaLibraryView` 渲染 `.allMounts`）自上而下：

```text
┌──────────────────────────────────────────────────────────┐
│ 控制台（复刻 CinemaToolbarConsole + 来源选择器）           │
│ [来源▾] │ 全部·电影·电视剧·文件夹 │ 书架·墙·卡·列 │        │
│ [筛选▾][排序▾] [搜索] [刮削▾][…]                          │
├──────────────────────────────────────────────────────────┤
│ 统计条：已识别 N 部 · 电影 N · 剧集 N · 待识别 N · 续看 N  │
├──────────────────────────────────────────────────────────┤
│ 书架模式：                                                │
│   [继续看]（跨盘聚合，卡片带来源徽章 + 进度条）             │
│   [推荐 / 最近刮削]（跨盘混合，卡片带来源徽章）            │
│   [每个存储一行汇总]（来源分区行，见 §5.4）                │
│ 海报墙 / 卡片 / 列表模式：                                │
│   跨盘混合网格（字母 / 分类分区沿用单盘逻辑）+ 来源徽章    │
├──────────────────────────────────────────────────────────┤
│ 详情页（内联，复用 CinemaDetailView / CinemaSeriesDetailView）│
│   + 聚合增量块「其它存储中的版本」（见 §6）                │
└──────────────────────────────────────────────────────────┘
```

---

## 3. 控制台规格

**基线（已拍板，v1.1）**：聚合影院顶部栏 **100% 复刻**现单盘影院控制台（[CinemaToolbarConsole.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Cinema/CinemaToolbarConsole.swift)）——组件、形态、顺序、文案、间距全部不变。唯一新增控件为**来源选择器**（方案 A：置于控制台首位，样式沿用控制台现有 `Menu` / 胶囊组件语言，不另起新视觉）：

### 3.1 来源选择器（新增，置于控制台首位）

| 项 | 规格 |
| --- | --- |
| 形态 | `Menu`，标题显示当前来源（「全部存储」/ 网盘名），图标 `externaldrive.connected.to.line.below`，各盘带品牌图标（`Resources/CloudIcons/`：pan115 / quark / aliyun / baidu） |
| 选项 | 「全部存储」+ 各网盘挂载（显示名称 + 已识别数）；选择某盘 = 锁定来源 |
| 锁定后行为 | 界面等同现单盘影院：文件夹 Tab 恢复可用（该盘目录树钻取）、刮萃菜单只作用于该盘、统计条只算该盘 |
| 快捷键 | ⌥← / ⌥→ 在「全部存储」与最近使用的盘之间切换 |
| 状态记忆 | 聚合影院页的来源选择存会话内 `@State`（不持久化，默认「全部存储」）；从侧边栏网盘行进入时初始化为该盘 |

### 3.2 其余控件（复刻，不变）

| 控件 | 聚合作用域行为 | 锁定单盘行为 |
| --- | --- | --- |
| 分类 Tab（全部 / 电影 / 电视剧 / 文件夹） | 文件夹 Tab 置灰 + 提示「文件夹按存储组织，请先锁定存储」 | 与现单盘影院一致 |
| 视图模式（书架 / 海报墙 / 卡片 / 列表） | 全部可用 | 不变 |
| 筛选（观看状态 / 分辨率 / DV·HDR·Atmos·HFR / 时长 / 评分） | 全部可用（聚合条目逐条套用 `cinemaPassesFilters`） | 不变 |
| 排序（最近 / 评分 / 年份 / 片名 / 时长 / 随机） | 全部可用 | 不变 |
| 搜索 | 跨盘标题 / 演职员搜索 | 不变 |
| 刮削菜单 | 新增「刮削全部存储…」顺序队列（见 §5.5）；单盘项保留 | 与现单盘一致 |
| 家长控制 PIN | 不变（按条目分级过滤，与来源无关） | 不变 |

### 3.3 统计条

沿用聚合影院现有读数条样式（[CloudStoragesCinemaView.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Cloud/CloudStoragesCinemaView.swift) L186-228 `compactStats`）：已识别 / 电影 / 剧集 / 待识别 / 续看五格，随来源选择器联动（全部 = 跨盘合计，锁定 = 单盘数）。

---

## 4. 视图形态

### 4.1 书架（默认）

复刻单盘书架（`+Shelves.swift`）三段结构，聚合后语义：

| 段 | 数据源 | 聚合增量 |
| --- | --- | --- |
| 继续看 | `store.cloudMountContinueRecords`（跨盘，按 `updatedAt` 排序） | `CinemaContinueCard` 加来源徽章：左下角「盘名 + 剩余时长」胶囊（沿用 `CloudCinemaContinueCard` L166 的「`mountName · 剩余`」文案与样式） |
| 推荐 / 最近刮削 | 聚合索引（跨盘混合，`spotlight` 取最新有背景图者） | 卡片悬停档案沿用；海报左下角来源胶囊（沿用 `CloudCinemaPosterCard` L97-108：`externaldrive.fill` + 盘名，8.5pt 白字黑底胶囊） |
| 每存储一行 | §5.4 | 聚合专属新增 |

### 4.2 海报墙 / 卡片 / 列表

- 复用单盘的 `wallContent` / `CinemaWideCard` / `CinemaListRow`，网格列数、密度、滚动预取（`prefetchPosters`）不变。
- 增量仅有两处：
  1. **来源徽章**：海报左下角胶囊（书架同款）；列表模式改为副标题行前缀「盘名 ·」。
  2. **未识别分区**：跨盘合并后仍按单盘规则分区展示，右键「重新刮削」作用于条目所在盘。

### 4.3 文件夹钻取

仅锁定单盘时可用（复用 `+Folders.swift` 的 `CinemaFolder` 目录树）。聚合作用域下 Tab 置灰，提示文案引导先锁来源。

---

## 5. 聚合带来的增量内容（与单盘影院的差异清单）

这是「聚合后带来的相关内容」的完整清单——除此之外界面与单盘影院零差异。

### 5.1 来源徽章（所有卡片）

- 竖版海报：左下角胶囊（黑 35% 底、白 86% 字、`externaldrive.fill` 7.5pt 图标 + 盘名 8.5pt）——直接复用 `CloudCinemaPosterCard` 现成实现。
- 悬停档案 / 详情页头部：盘名 + 品牌图标行。
- 受限内容（`cloudRestricted`）：徽章旁加 `exclamationmark.triangle.fill` 角标，点击沿用现有可读错误提示。

### 5.2 跨盘「继续看」

- 跨盘聚合所有 `CinemaProgressRecord`，按 `updatedAt` 排序，信任校验（`isTrustworthy`）与看完隐藏（`isFinished`）规则沿用。
- 点击：`activateCinemaScope(.mount(record.mountID))` → `openCinema`（沿用聚合影院 `resume()` 现成逻辑）。
- 锁定来源时：过滤为该盘记录。

### 5.3 跨盘同剧合并（二期）

- 同 `tmdbID` + 同 kind 的条目 / 剧集合并为一张卡，角标「N 个存储」。
- 详情页内「版本」分组（见 §6.3）：默认播「有进度」的版本，其次「画质最高」（`pixelWidth`），支持手动切换。
- 对齐网络影院多源线路切换（`NetworkCinemaItem` variants）的成熟交互，不发明新模式。

### 5.4 每存储汇总行（书架第三段）

复用现聚合影院 `mountSection` / `CloudMountCinemaItem`：每行 = 网盘品牌图标 + 名称 + 已识别 / 电影 / 剧集 / 待识别计数 + 「上次刮萃时间」+ 两个动作（「打开」（锁定该盘）/「刮削」）。行内计数即时联动筛选状态。

本行同时**承接每盘影院子行删除后**的信息职责：原「影院」行右侧的已识别数徽章与刮削进度（进行中显示 `n/total`，点击跳任务中心）在此展示，盘级状态不因入口移除而失去可见性。

### 5.5 「刮削全部存储」队列

- 入口：聚合影院刮削菜单首项。
- 行为：按挂载顺序逐盘执行 `startCinemaScrape(for: .mount(id))`，任务中心（`SourceJob`）统一展示「第 n / N 个存储」进度，可取消，取消保留已完成盘。
- 完成后聚合影院刷新（缓存按索引版本失效）。

### 5.6 聚合体检报告（三期，可选）

复用 AI 工具 `cinema_health_report` 的跨 scope 逻辑：聚合影院控制台「…」菜单加「体检」项，输出各盘「待识别 / 缺海报 / 缺元数据」分布，引导针对性补刮。

---

## 6. 详情页（复用 + 增量块）

### 6.1 复用

- 电影：`CinemaDetailView`（档案卡、演职员、推荐分组、预告片、换封面、人物二级页）。
- 剧集：`CinemaSeriesDetailView`（季标签、集网格、悬浮集档案、片头尾识别面板）。
- 内联打开 + 「返回聚合影院」胶囊（沿用现聚合影院 L74-101 的返回交互，Esc 可退）。

### 6.2 增量块一：来源信息行

详情页头部信息行追加「存储：`盘名`」+ 品牌图标；受限内容条目附受限提示。

### 6.3 增量块二：「其它存储中的版本」（二期）

同 `tmdbID` 的其它盘条目折叠分组：

- 每行：盘名 + 规格（分辨率 / 规格 DV·HDR·Atmos / 文件体积）+ 「播放」。
- 排序：有进度 > 画质高 > 体积小。
- 设计目标：换盘追剧不打断——当前盘某集缺失时，缺集行自动显示「其它存储有此集」并可直接跳播。

### 6.4 播放行为

- 点播放：`entry.file.cloudMountID` → `PlaybackTarget.provider(.mountCinema)`，解析 / 边下边播 / 转码 / 下一集预热全部走现链路，**与来源选择器无关**（播放永远按条目真实归属盘解析）。
- 连播队列（`stepCinemaQueue`）跨盘成立：队列元素即 `CinemaEntry`，天然可跨盘。

---

## 7. 状态与数据设计

| 状态 | 归属 | 说明 |
| --- | --- | --- |
| 来源选择（`selectedMountID`） | 视图 `@State` | 会话内，默认全部；侧边栏进入时预锁 |
| 聚合索引快照 | `LibraryStore` | `.allMounts` 合并各盘 `cinemaIndexes`，缓存键 =「各 scope 索引版本 + mounts 列表」，刮削写回即失效（AGENTS.md §11：禁止 body 重算） |
| 聚合条目 ID | Store | `(mountID, entryID)` 复合；卡片 `Identifiable` 用 `"<kind>-<mountID>-<id>"`（沿用 buildWall 现格式） |
| 续看记录 | Store（已有） | `cloudMountContinueRecords`，无需改动 |
| 持久化 | 不新增 | 各盘仍分键存 `cinema_index_<mountUUID>`；聚合只是内存派生视图，**不落盘** |
| 网络影院桥接 | 不变 | `searchOnlineCinema` / tmdbID 反查点对点保留 |

---

## 8. 空态 / 边界态

| 状态 | 文案与动作 |
| --- | --- |
| 无任何网盘 | 复用现聚合影院空态：「还没有存储影院 / 接入网络存储并打开影院后，视频会被识别成电影与剧集」+「接入存储」按钮（`presentCloudWizard`） |
| 有网盘、未刮削 | 「已接入 N 个存储，还没有刮削视频」+「刮削全部存储」主按钮 |
| 聚合筛选无结果 | 沿用单盘 `noMatchState`；追加「切换到全部存储试试」动作 |
| 某盘掉线 | 该盘卡片显示离线角标（`exclamationmark.icloud`）；点击详情提示重连；其余盘不受影响 |
| 夸克受限 | 卡片角标 + 点击详情时受限说明（沿用现错误文案） |

---

## 9. 工程落点（文件级映射）

| 改动 | 文件 | 性质 |
| --- | --- | --- |
| `CinemaScope` 增聚合 case | [CinemaModels.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/LumaDomain/CinemaModels.swift) L146-149 | Domain，package 可见 |
| 聚合快照 + 缓存 + 跨盘筛选 | `Store/Cinema/LibraryStore+CinemaBrowse.swift` 新增 aggregate 分支（建议拆 `+CinemaAggregate.swift` 新文件） | Store |
| 影院页支持聚合作用域 + 来源徽章 | `Features/Cinema/CinemaLibraryView.swift` 及扩展（徽章组件建议 `CinemaAggregateBadges.swift` 新文件） | UI |
| 控制台来源选择器 | `CinemaToolbarConsole.swift`（新增段位，注意行数） | UI |
| 侧边栏入口收敛（每盘「影院」行删除 + 分区层「影院」固定行 + 主点击 / 右键直达） | [CloudMountSidebarRow.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Sidebar/CloudMountSidebarRow.swift) L191-194（主点击重定向）、[CloudMountDetailView.swift](file:///Users/lijialong/Documents/gitlab/photos/Sources/Luma/Features/Sidebar/CloudMountDetailView.swift)（删 `cinemaRow` L127-175 及 L21-22 树注释）、`SidebarView`（网络存储分区固定行） | UI |
| Hub 影院分页指向聚合视图 | `CloudStoragesHub.swift` L52-70 | UI |
| `.cloudCinema` 重定向 | `GalleryView+Content.swift` `.cloudCinema` 分发 | UI |
| 刮削队列 | `LibraryStore+Cinema.swift`（`startCinemaScrape` 扩展聚合入口） | Store |
| 详情「其它版本」块（二期） | `CinemaDetailView.swift` / `CinemaSeriesDetailView.swift` 追加 section | UI |
| 退役 `CloudStoragesCinemaView` / `CloudCinemaModels`（P3，行为保持重构单独提交） | `Features/Cloud/` | 删减 |
| 文档同步 | `AGENTS.md` §10、`README.md`、`Tools/testkit/screens/screens.json` + `TestKitHarness.screens` | 必须（§16） |

---

## 10. 交付分期

| 期 | 交付 | 验收 |
| --- | --- | --- |
| P1 | 聚合作用域渲染原影院界面 + 入口收敛 + 旧路由重定向 | `./build.sh debug` 通过；testkit 截图聚合影院页；`.cloudCinema` 深链落到聚合影院并锁定来源 |
| P2 | 来源选择器、来源徽章、跨盘继续看、每存储汇总行、刮削全部队列 | 三视图 + 详情回归；`ui_perf.py` 聚合海报墙滚动无慢帧；统计条与筛选联动正确 |
| P3 | 跨盘同剧合并 + 版本切换、聚合体检、旧聚合影院退役 | 行为保持重构独立提交；AGENTS / README / screens.json 同步完成 |

---

## 11. 设计自检（对照 AGENTS.md）

- ✅ 界面复刻：不新写影院 UI，复用 `CinemaLibraryView` 全家（§6.1「同一套外观」原则）。
- ✅ 胶囊 / 卡片走 `LumaSurfaces` 与既有卡片组件，来源徽章复用现有实现，不手写描边组合。
- ✅ 聚合计算全部下沉 Store 并缓存，body 只读快照。
- ✅ 权限矩阵不变：网盘全部只读，聚合不引入任何写操作。
- ✅ 文案全部简体中文；空态 / 错误态齐备。
- ✅ 单文件不超 2000 行：新增逻辑全部进新扩展文件，P3 净删约 1400 行。
