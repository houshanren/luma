# 磁力播放 · Mac 端使用与搜索设计（2026-12）

播放底座已经通了：磁力 / 种子 → rqbit 引擎 → 标准 Range 端点 → 现有远端播放链路（转封装 → HLS → AVPlayer）。本文定义 Mac 端怎么把它用起来：入口、页面、搜索排序与过滤、边界与分期（P0 / P1 已实现）。

相关：`docs/playback/video-playback-capability-design-2026-11.md`（播放链路）、`docs/design/host-menu-bar-2026-12.md`（菜单栏常驻形态）。

## 1. 结论与边界

- **磁力是工具，不是内容库**：粘链接、看、关掉，不写图库、不进照片索引、不参与「影院」刮削。
- **不做内置资源发现**：App 不内置任何影视索引站点。搜索走「可配置索引源」，内置源只有 Internet Archive 公共领域影视；第三方源由用户自行添加，合规责任由添加者承担。
- **零界面直达播放**优先：粘贴 / 拖拽 / 快捷键都直接进播放器，不强制先进列表。
- **页面只做控制面**：任务进度、暂停/续播、删除、搜索；不做浏览、不做缩略图墙。
- **不改变现有导航**：不新增侧边栏项，不参与模块开关；入口是顶栏「下载 · 搜索 · 问 AI」组合条里的下载图标，页面在内容区（⌘⇧M）。
- **任务历史跨启动保留**：靠 rqbit 的持久化 + 应用侧播放时间记录；同时支撑「7 天闲置 / 20GB 上限」的清理策略。

## 2. 现状盘点

| 能力 | 现状 | 位置 |
| --- | --- | --- |
| BT 引擎 | 已实现：rqbit 子进程、进程内单例、残留进程回收、`-i 120s` | `Sources/LumaHostCore/HostTorrentService.swift` |
| Range 代理 | 已实现：`/v1/torrent/stream` 原样透传 206 / Content-Range | `Sources/LumaHostCore/HostHTTPServer.swift` |
| 播放接入 | 已实现：磁力 → 最大视频文件 → `playRemoteURL` 复用远端链路 | `Sources/Luma/Services/Playback/TorrentPlayback.swift` |
| 只下视频 | 已实现：多文件种子 `update_only_files` 只勾选视频 | 同上 |
| 起播优化 | 已实现：磁力流专属 `-readrate_initial_burst`（≤8s） | `Sources/PlaybackCore/StreamPlanner.swift` |
| 播完收手 | 已实现：关闭播放页暂停种子，再打开自动恢复 | `VideoPlayerStage.swift` + `TorrentPlayback` |
| 缓存清理 | 已实现：已完成且（闲置 7 天 或 超 20GB）→ forget + 删文件，每小时最多一次 | `TorrentPlayback.swift` |
| 入口 | 顶栏组合条下载图标 + 菜单项 + 拖拽 + 剪贴板快捷键 ⌥⇧⌘V | `TorrentDownloadSegment.swift` / `LumaApp.swift` |
| 任务列表 | 已实现：任务 / 搜索 / 设置三 tab 的内容区页面 | `Sources/Luma/Features/Torrent/` |
| 搜索 | 已实现：Internet Archive + 自定义源、三层排序、七组筛选、折叠 | `HostTorrentSearch.swift` / `TorrentSearchRanking.swift` |

## 3. 入口设计

按「发现 → 效率 → 系统集成」分三层。第一版做 P0 五项。

| 层 | 入口 | 行为 | 优先级 |
| --- | --- | --- | --- |
| 发现 | 顶栏「下载 · 搜索 · 问 AI」组合条里的「下载」图标 | 点一次进入内容区的磁力页，再点一次关闭；不新增侧边栏项、不弹浮动窗 | P0 |
| 效率 | 文件 › 磁力任务（⌘⇧M） | 直接跳到该页面 | P0 |
| 效率 | 文件 › 打开磁力链接…（⌥⌘M） | 输入框，可粘贴磁力或选本地 `.torrent`（⌘⇧O 已被「在照片中打开图库」占用） | P0 |
| 效率 | 主窗口任意位置拖入 | `.torrent` / 磁力文本直接开播，用 toast 提示文件名，不弹窗；其它文件照旧进导入 | P0 |
| 效率 | 剪贴板快捷键 ⌥⇧⌘V | 已有，直接开播 | 已完成 |
| 系统 | 服务菜单「用拾光播放磁力」 | Safari / 备忘录选中磁力文本 → 右键 → 服务 | P1 |
| 系统 | Dock 右键菜单 | 打开磁力链接…、最近任务 | P1 |
| 系统 | 空状态文案 | 图库 / 影院空页加「有磁力链接？拖进来或 ⌥⌘M」 | P1 |
| 系统 | 播放器右上角来源徽标 | 打开磁力任务页并定位到当前任务 | P2 |
| 系统 | `magnet:` URL scheme / `.torrent` 关联 | 浏览器点击或双击种子文件直接唤起 | P2（需系统确认，暂缓） |

「下载」与搜索框、问 AI 是一整条组合：新增 `TorrentDownloadSegment` 公共组件（`Sources/Luma/UI/Components/`），凡是有搜索 + 问 AI 的位置都按同一顺序拼上，不单独外挂按钮。磁力不使用工具栏独立按钮、菜单栏图标与侧边栏项。

## 4. 磁力任务页

内容区一整页，三个 tab 放在**窗口工具栏**（玻璃胶囊：任务 / 搜索 / 设置，默认打开上次停留的 tab）。顶栏组合条的下载图标就是开合按钮：点一次进入，再点一次回到进入前的页面；Esc 同效。没有侧边栏项、没有浮动窗。

```
┌ 工具栏：[任务 5] [搜索] [设置]                    [⬇] 🔍 … ✨问AI ┐
├──────────────────────────────────────────────────────────────┤
│  5 个任务 · 2 个进行中 · 占用 3.4 GB / 20 GB   [打开磁力链接] [清理已完成] │
│  ● 播放中   Interstellar.2014.1080p                          │
│    ↓ 3.8 MiB/s · 24 peers · 42%        1.2 / 2.1 GB   ■  ×   │
│  ○ 已暂停   bbb-pack                          100%   ▶  ⌘  ×  │
└──────────────────────────────────────────────────────────────┘
```

### 4.1 任务状态

| 状态 | 触发 | 页面操作 |
| --- | --- | --- |
| 播放中 | 播放器打开该流 | 暂停下载、删除 |
| 已暂停 | 关闭播放页（自动）/ 手动暂停 | 播放（续播）、删除 |
| 下载中 | 手动开始下载但未播放 | 暂停、播放、删除 |
| 已完成 | 进度 100% | 播放、在访达中显示、删除 |

- 播放中关闭播放器 → 自动转「已暂停」，不会在后台继续下完（已实现）。
- 删除 = `forget` + 删文件，二次确认一次；「清理已完成」批量执行。
- 页头常显任务数、进行中数量与存储占用 / 上限。

### 4.2 搜索 tab

```
│ 🔍 星际穿越                     [全部源 ▾]  ⟳      │
│ [类型] [分辨率] [编码] [字幕] [体积] [做种] [更多] 清除筛选 │
│ ┌────────────────────────────────────────────────┐ │
│ │ Interstellar (2014) 1080p                      │ │
│ │ 秒开 · 1080p · 中字 · H.264 · 2.1 GB · ▲248      │ │
│ │ Internet Archive · 2014                  [播放]  │ │
│ │ ▸ 同片其它 6 个版本                              │ │
│ └────────────────────────────────────────────────┘ │
```

交互（已实现）：
1. 输入防抖 300ms，回车立即搜索；清空按钮退出结果。
2. 七组筛选（类型 / 分辨率 / 编码 / 字幕 / 体积 / 做种 / 更多）以下拉菜单展开，`更多` 里是排除枪版 / 样张 / 合集；「清除筛选」恢复默认。
3. 内联语法：`1080p`、`4k`、`2014`、`year:2014`、`-cam`、`seeders:>10`；`-词` 直接排除。
4. 结果按第 5 节排序，每条给出可解释标签（可播性 / 清晰度 / 中字 / 体积 / 做种）。
5. 同片多版本折叠成一组，默认展最佳版本，展开看其它版本——这也是「换一个版本」的手动兜底。
6. 只有 `.torrent` 地址时，App 先取回种子（限 8 MB / 15 秒），再交给引擎；有磁力则直接用磁力。
7. 源下拉常驻搜索框右侧；单源失败只显示一行错误，不影响其它源的结果。
8. 偏好（排序 / 中字）跨启动记住；七组筛选在当前会话内保留。

### 4.3 设置 tab

- 默认排序：画质优先 / 速度优先 / 体积优先（跨启动记住）
- 中字优先开关：同分时带中文字幕的排前面（默认开）
- 同时下载上限：0 = 不限，只约束「下载中但没在播放」的任务
- 搜索源：Internet Archive（内置、只读）+ 自定义源（启用 / 编辑 / 删除 / 添加）
- 自定义源格式说明：`{query}` 占位、JSON 数组字段、8 秒超时与 8 MB 上限

## 5. 排序模型

搜索结果天然是「同一部片 × 多个压制版 × 多个源」，排序目标：**能马上看 → 就是这部 → 画质/体积合适**。分三层，不做单一加权总分。

### 第一层 · 可播性（硬门槛）

| 做种数 | 标记 | 处理 |
| --- | --- | --- |
| 0 | — | 默认隐藏（过滤器可放开） |
| 1–4 | 慢 | 展示但排在后面 |
| 5–19 | 可播 | 正常 |
| ≥20 | 秒开 | 优先 |

### 第二层 · 相关性

- 标题词命中率（全部命中 > 部分命中）；中文名或原名任一命中即可
- 用户输入含年份 → 年份强匹配
- 剧集号（`S01E02` / `第 2 集`）命中优先
- `sample` / `样张` / `合集 / pack` 降权

### 第三层 · 偏好（可切换）

| 偏好 | 规则 |
| --- | --- |
| 画质优先（默认） | 2160p > 1080p > 720p，但 2160p 需 `做种 ≥ 5` 才压过 1080p；AV1 在 Intel / 老机型降权（无硬解） |
| 速度优先 | 只按做种数排，清晰度作次级 |
| 体积优先 | 同清晰度取最小 |

同分排序：做种数降序 → 发布时间降序。

默认权重顺序：**可播性 > 匹配度 > 中字 > 清晰度 > 体积**。中字放在清晰度之前，因为中文片源没字幕基本不可看。

### 折叠与去重

- 同一 infohash 来自多个源 → 合并为一条，显示来源数
- 同一部片多个清晰度 → 折叠成组「星际穿越 · 4 个版本（4K / 1080p ×2 / 720p）」，默认展开最佳版本

不折叠的话，列表会被十几个「1080p 压制版」淹没，用户找不到真正的 4K 那条。

## 6. 过滤

### 6.1 快捷 chips（多选、可单独清除、可一键清空）

| 维度 | 选项 |
| --- | --- |
| 类型 | 电影 / 剧集 / 其他 |
| 分辨率 | 4K / 1080p / 720p / 其他 |
| 编码 | H.264 / H.265 / AV1 |
| 语言字幕 | 中字 / 国语 / 原声 |
| 体积 | <1G / 1–5G / 5–20G / >20G |
| 做种下限 | ≥1 / ≥5 / ≥20 |
| 排除（默认开） | 枪版 CAM/TS/TC、样张、合集 |

### 6.2 搜索框内联语法（进阶）

```
星际穿越 1080p 中字 -cam seeders:>10 size:<5GB year:2014
```

第一版只实现 `-关键词` 与清晰度 / 年份识别。

### 6.3 记忆

- 排序偏好跨启动记住
- 过滤器在当前面板会话内记住

### 6.4 运行时兜底

索引源的做种数往往滞后。点「播放」后 15–20 秒内没连上任何 peer：

- 面板该条标红「暂无可用 peer」
- 给「换一个版本」按钮，直接跳到同片其它版本

## 7. 索引源与合规

### 7.1 内置源

只带 **Internet Archive 公共领域影视**：

- 搜索：`advancedsearch.php?q=collection:feature_films AND (<关键词>)&fl[]=identifier,title,year&output=json`
- 种子：`https://archive.org/download/{identifier}/{identifier}_archive.torrent`
- 合法、可按标题 / 年份搜、条目长期稳定

### 7.2 自定义源

用户自行添加：名称、搜索 URL 模板、字段映射（标题 / 大小 / 做种 / 发布日期 / 磁力或种子地址）。App 不内置、不推荐任何第三方站点，也不代理内容。

### 7.3 明确不做

- 内置中文影视 BT 站点列表
- DHT 关键词搜索（协议不支持按名搜）
- 搜索结果聚合站的抓取爬虫

## 8. 技术落点

### 8.1 数据模型

```swift
public struct TorrentSearchHit: Codable, Sendable, Identifiable {
    public var title: String
    public var infoHash: String?
    public var sizeBytes: Int64
    public var fileCount: Int?
    public var seeders: Int?          // nil = 源不提供做种数（如 Internet Archive）
    public var leechers: Int?
    public var publishedAt: Date?
    public var magnet: String?
    public var torrentURL: URL?
    public var sourceID: String
    public var sourceName: String?
    public var kind: TorrentMediaKind? // 源声明的内容类型；nil 时按标题推断
}
```

自定义源配置与持久化也在 `LumaHostCore`：

```swift
public struct TorrentSourceConfig: Codable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var searchURLTemplate: String  // {query} 会替换成 URL 编码后的关键词
    public var enabled: Bool
}
```

### 8.2 主机 `/v1`

搜索放主机侧，Mac 本地直连，后续 iPhone / iPad 也能复用：

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/v1/torrent/search?q=&source=` | 返回 `{hits, errors}`；每源独立 8 秒超时，失败只进 errors |
| GET | `/v1/torrent/sources` | 可用索引源列表（内置 + 用户添加） |
| POST | `/v1/torrents?url=` | 预留：直接给 `.torrent` 下载地址；Mac 端当前在 App 内取回后走 `POST /v1/torrents` |

现有 `/v1/torrents`、`/v1/torrent/control`、`/v1/torrent/stream` 不变。

### 8.3 应用侧

- 页面：`Sources/Luma/Features/Torrent/TorrentPage.swift`（容器 + 氛围底 + 工具栏 tab `TorrentToolbarTabs`）、`TorrentTasksTab.swift`、`TorrentSearchTab.swift`、`TorrentSettingsTab.swift`；进入页面才启动共享引擎并 1s 轮询，离开即停
- 状态：`TorrentSearchModel`（查询 / 筛选 / 结果 / 播放）、`TorrentPreferences`（排序、中字、并发上限、自定义源）
- 入口：`TorrentDownloadSegment` 公共组件拼进搜索 + 问 AI 组合条（图标，不带文字；`SidebarItem.torrents` 只作为页面状态，不显示在侧边栏）
- 播放：仍走 `TorrentPlayback` → `playRemoteURL`，不新增播放路径
- 排序 / 过滤 / 折叠：纯函数，放在 `LumaHostCore/TorrentSearchRanking.swift`，已接入 `LumaCoreChecks`
- 搜索源：`LumaHostCore/HostTorrentSearch.swift`（IA + 自定义 JSON 源 + 失败隔离）
- 并发上限：`TorrentTaskStore.enforceDownloadLimit()` 在轮询后执行，只暂停「下载中且没在播放」的最新任务

## 9. 分期

| 阶段 | 内容 | 验收 |
| --- | --- | --- |
| P0（已完成） | 组合条下载图标 + 两个菜单项 + 拖拽；任务 tab（含历史与清理入口） | 拖一个 `.torrent` 进窗口能播；关掉播放器后任务变「已暂停」；重启后列表还在 |
| P1（已完成） | 搜索 tab + Internet Archive 源 + 三层排序 + 七组筛选 + 播放 | 搜「Metropolis」能出结果并播起来；无做种的结果不出现 |
| P2（大部分完成） | 版本折叠、内联语法、自定义源、并发下载上限、设置 tab；Services / Dock 与无 peer 自动跳转未做 | 同片多版本折叠成一组；自定义源可在设置里增删并参与搜索；结果里可手动展开其它版本换源 |

## 10. 待定

- 「中字」权重：已做成设置开关（默认开，排序在匹配度之后、清晰度之前）
- 是否内置 `.torrent` 文件关联（会与用户已有 BT 客户端抢默认打开方式）
- 页面上次停留的 tab 已记忆；是否需要记忆滚动位置
- 同时下载上限：已落到设置（0 = 不限）；默认不限制，靠播放结束自动暂停