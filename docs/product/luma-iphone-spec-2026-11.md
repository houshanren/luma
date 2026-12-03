# 拾光 iPhone 端实现规格

> 原型：[luma-iphone-prototype/index.html](../design/ui/luma-iphone-prototype/index.html)
> 总方案：[多端适配方案](luma-multi-platform-plan-2026-11.md)
> 
> 本文是 iPhone 端的开发级规格，涵盖导航结构、组件树、数据流、各模块实现逻辑和取舍清单。与 [iOS 版可行性报告](luma-ios-feasibility.md) 互补——该报告论证「能不能做」，本文定义「怎么做」。

---

## 1. 导航与信息架构

### 1.1 `TabView` 五标签

```
┌─────────────────────────────────┐
│  TabView                        │
│  ├─ Tab 1: 相册 (PhotoLibraryView)     │
│  │    ├─ seg: 照片 (PhotoGrid)         │
│  │    ├─ seg: 相簿 (AlbumList)         │
│  │    └─ seg: 搜索 (SearchView)        │
│  ├─ Tab 2: 影院 (CinemaHubView)        │
│  │    ├─ top-tab: 追剧 (CinemaTab)     │
│  │    ├─ top-tab: 网盘 (CloudTab)      │
│  │    └─ top-tab: 资源 (CatalogTab)    │
│  ├─ Tab 3: 电视 (TVView)              │
│  │    └─ 分组频道列表 + EPG 上下文条   │
│  ├─ Tab 4: 助手 (AssistantView)        │
│  │    └─ 对话列表 + 输入框             │
│  └─ Tab 5: 我的 (MeView)               │
│       └─ 连接 / 观看 / 回传 / 遥控 / 外观 / 系统 / 关于 │
└─────────────────────────────────┘
```

### 1.2 导航路径（Push / Modal）

| 来源 | 目标 | 方式 | 动画 |
|---|---|---|---|
| 照片网格 → 查看器 | `PhotoViewer` | 全屏 cover（`.overlay` + 不透明） | 自定义缩放转场 |
| 相簿列表 → 相簿内容 | `AlbumDetailView` | `NavigationLink` push | 默认 |
| 海报卡片 → 详情 | `SeriesDetailView` / `MovieDetailView` | Push | 默认 |
| 详情 → 播放器 | `PlayerView` | 全屏 cover | 淡入 |
| 频道行 → 播放器 | `PlayerView` | 全屏 cover | 淡入 |
| 任意 → 搜索 | `SearchView` | 按 tab 内 seg 切换 | 无 |
| 助手 → 幻灯片/播放 | 执行动作，不跳页面 | 原地消息气泡 + 系统相册 | 无 |

### 1.3 iPad 差异（同一 universal target 的条件编译）

| 维度 | iPhone | iPad |
|---|---|---|
| 顶层容器 | `TabView`（五标签） | `NavigationSplitView`（侧栏=标签，内容=各屏） |
| 相册网格 | 3 列 | 4–8 列动态 |
| 查看器 | 全屏覆盖 | 浮动面板或全屏二选一 |
| 影院/电视 | `List` / `ScrollView` | 侧栏内嵌 `List` |
| 我的 | 第五个 Tab | 右上角头像 / `⌘,` |
| 键盘 | 无 | ⌘1–⌘5 切标签、⌘F 搜索、⌘, 打开我的、Esc 关闭查看器 |

---

## 2. 组件树与代码边界

### 2.1 SwiftUI 视图层（iOS target 内新建）

```
Sources/
├─ Luma (macOS, 已有)
├─ LumaCore (加 .iOS("18.0") 平台条件)
├─ LumaDomain (加 .iOS("18.0") 平台条件)
├─ LumaAI (加 .iOS("18.0") 平台条件)
└─ LumaPhone/ (新建 target)
    ├─ App/ LumaPhoneApp.swift, AppState.swift
    ├─ Views/
    │   ├─ Tab/ PhoneTabView.swift
    │   ├─ Photos/ PhotoGridView, AlbumListView, SearchView
    │   ├─ Viewer/ PhotoViewer.swift, InfoPanelView.swift, FilmstripView.swift
    │   ├─ Cinema/ CinemaHubView, PosterGrid, SeriesDetailView
    │   ├─ Cloud/ CloudBrowserView, CloudFileView
    │   ├─ TV/ TVChannelList, EPGContextBar, LivePlayerView
    │   ├─ AI/ AssistantView, ChatBubble, ActionCard
    │   ├─ Edit/ PhotoEditorView, CropView, FilterView
    │   └─ Map/ PhotoMapView
    ├─ Services/
    │   ├─ API/ LumaAPIClient.swift, Endpoint.swift
    │   ├─ Sync/ PhotoKitImporter.swift, BackgroundSync.swift
    │   ├─ Token/ TokenManager.swift (Keychain)
    │   └─ Discovery/ BonjourBrowser.swift
    └─ State/
        ├─ LibraryViewModel.swift
        ├─ CinemaViewModel.swift
        ├─ TVViewModel.swift
        └─ AssistantViewModel.swift
```

### 2.2 从 macOS 复用的 target（加平台条件，不改代码）

| Target | 复用方式 | 说明 |
|---|---|---|
| **LumaCore** | 直接复用 | 纯算法，无平台依赖 |
| **LumaDomain** | 直接复用 | `PhotoQuery` / DTO 的 `Codable` 直接对齐 `/v1` |
| **LumaAI** | 直接复用 | ToolDefinition、Action 契约在两端一致；工具调用体走 `/v1/aiactions` 回传 Mac 执行 |

### 2.3 不进入 iOS target 的（红线）

| 项 | 原因 |
|---|---|
| `LumaPersistence` | SQLite 只在 Mac 图库包内，iOS 不直连 |
| `AppKit`（100 文件 `import AppKit`） | 不可用，一律不移植 |
| `NetFS` | SMB 不可用，网盘统一走 `/v1/cloud` |
| `Process` → ffmpeg | iOS 禁止子进程 |
| `Photos.sqlite` 解析 | 仅 macOS |
| `PlaybackCore` 服务端部分 | 转码 / 流分发在 Mac，iOS 只拿 HLS URL |

> 关键保留：**PlaybackCore 的客户端直读管线**（`AVPlayer` 原生打开 `/v1/video` 文件流）仍属复用，不需要 ffmpeg。

---

## 3. API 客户端层

### 3.1 接口清单（全量，按标签分组）

```
GET  /v1/info           → 服务端版本 + 能力位协商
GET  /v1/query          → 照片分页查询 (time desc, cursor based)
GET  /v1/sidebar        → 侧栏聚合 (年月/类型/相簿/人物/地点)
GET  /v1/search?q=      → 全文/标签搜索
GET  /v1/thumb/{id}?s=  → 缩略图 (200|600|1200)，ETag + immutable
GET  /v1/asset/{id}     → 原图流
GET  /v1/video/{id}     → 视频流 (Range)
GET  /v1/hls/{id}       → HLS master playlist
GET  /v1/people         → 人物列表
GET  /v1/places         → 地点列表

PATCH /v1/asset/{id}    → 元数据写 (收藏/评分/标题/关键词)，If-Match
DELETE /v1/asset/{id}   → 删除 (移入最近删除)
POST  /v1/imports       → 上传照片
GET  /v1/jobs           → 任务进度 (导入/分析)

// --- 影院域 ---
GET  /v1/cloud/mounts   → 网盘挂载
GET  /v1/cloud/tree     → 目录树
GET  /v1/cloud/assets   → 文件分页
GET  /v1/cloud/thumb    → 网盘缩略图
GET  /v1/cloud/stream   → 网盘播放流
PATCH /v1/cloud/favorites → 收藏

GET  /v1/catalog/sections → 资源分类
GET  /v1/catalog/items    → 资源分页
GET  /v1/catalog/item/{id} → 资源详情
GET  /v1/catalog/search   → 资源搜索
GET  /v1/catalog/play     → 资源播放地址 (服务端解析后返回 URL 或 302 HLS)

GET  /v1/cinema/shelves   → 追剧货架 (继续观看/更新日历/分类)
GET  /v1/cinema/series/{id} → 剧集详情
GET  /v1/cinema/play      → 剧集播放地址 (服务端解析)
PATCH /v1/cinema/progress → 观影进度 (last-write-wins，不参与 revision)

// --- 电视域 ---
GET  /v1/tv/channels    → 频道列表 (分组/收藏)
GET  /v1/tv/epg         → EPG 节目单 (时间段/频道)
GET  /v1/tv/stream/{id} → 直播流代理 (Mac 代理转发 rtp/http/udp)
GET  /v1/tv/replay      → 回看入口
PATCH /v1/tv/favorites  → 收藏/取消收藏频道

// --- AI ---
POST /v1/ai/chat        → 对话 (user message → tool calls → 结果)
GET  /v1/ai/capabilities → 能力位 (前端据此渲染对话建议)
```

### 3.2 客户端端实现

```swift
// LumaPhone/Services/API/LumaAPIClient.swift

actor LumaAPIClient {
    private let base: URL          // https://host.local:8443
    private let session: URLSession
    private let decoder: JSONDecoder

    // 每次请求前从 TokenManager 取 Bearer token
    func request<T: Decodable>(_ endpoint: Endpoint) async throws -> T

    // 流式请求（缩略图、原图、HLS）——不反序列化，直接返回 URL
    func streamURL(_ endpoint: Endpoint) -> URL
}
```

核心决策：
- **所有请求统一经过单例 `LumaAPIClient`**，Bearer Token 注入在 `URLRequest` 拦截层，ViewModel 不感知 token。
- **分页用 cursor**（`/v1/query?cursor=xxx&limit=200`），服务端返回 `nextCursor`，客户端滚动到底即请求下一页。
- **`If-Match` + 409**：写操作 PATCH 带上 `ETag`，冲突时重新拉最新快照后重试（最多一次），用户不接触 revision 语义。
- **Token 过期 / 401 回 401**：重走配对流程（输入 6 位配对码），TokenManager 自动刷新。

---

## 4. 相册 Tab（Tab 1）

### 4.1 照片网格

```
PhotoGridView
├─ SegmentedControl("照片 | 相簿 | 搜索")
├─ ScrollView(.vertical)
│   └─ LazyVGrid(columns: 3, spacing: 2)
│       └─ PhotoThumbnailView (for each item)
└─ onAppear → viewModel.loadFirstPage()
    onScroll → viewModel.loadNextPage()  // cursor-based
```

**分页行为**：
- 初始加载 200 项（`/v1/query?limit=200`），响应含 `nextCursor`
- 滚动到倒数第 30 项时预加载下一页（`limit=200`）
- 缩略图优先级：`/v1/thumb/{id}?s=200` 先显示 200px，`onAppear` 异步替换 600px

**捏合缩放**：
- 3 列 ⇄ 4 列（iPhone）
- 精度调整：监听 `MagnificationGesture` 连续值，跨过阈值时切换列数（带弹簧动画）
- 列数状态由 `@AppStorage("photoGridColumns")` 持久化

### 4.2 相簿列表

```
AlbumListView
├─ List
│   ├─ AlbumRow("最近项目", count, 首四张)
│   ├─ AlbumRow("收藏", count)
│   ├─ AlbumRow("人物", count)  → push AlbumDetailView
│   ├─ AlbumRow("地点", count)  → push PhotoMapView
│   └─ 用户相簿... (来自 /v1/sidebar → 相簿分组)
```

**相簿管理**：
- 创建相簿：右上 `+` → `Alert` / `.sheet` 输入名称 → `POST /v1/albums`
- 添加到相簿：照片长按 / 选择模式 → `MoveToAlbumSheet`
- 移出相簿：相簿内长按 → 移除（仅从相簿移除，不删原片）

### 4.3 搜索

```
SearchView
├─ TextField (聚焦自动弹出键盘)
├─ 近期搜索建议 (Chip cloud)
├─ 实时结果: LazyVGrid (与照片网格复用 PhotoThumbnailView)
└─ 无结果: 空状态插画 + 引导文案
```

搜索输入 300ms 防抖后请求 `/v1/search?q=xxx`，结果复用 `PhotoThumbnailView`。

---

## 5. 影院 Tab（Tab 2）

### 5.1 三合一顶部 Tab

```
CinemaHubView
├─ Picker("追剧 | 网盘 | 资源", selection: $cinemaTab)
└─ TabView(selection: $cinemaTab)
    ├─ CinemaShelfView (追剧)
    │   ├─ Section("继续观看", horizontal scroll of PosterCard)
    │   ├─ Section("今日更新", poster grid)
    │   └─ Section("分类", poster grid)
    ├─ CloudBrowserView (网盘)
    │   ├─ List of cloud mounts (/v1/cloud/mounts)
    │   ├─ DirectoryListView (tree view)
    │   └─ CloudMediaGrid (video/image grid)
    └─ CatalogView (资源)
        ├─ Section list by category
        └─ PosterGrid (与追剧共用 PosterCard 组件)
```

### 5.2 关键交互

**追剧 → 继续观看**：最上方的横向滚动行，左端是第一项（最近观看），卡片底部有进度条。点按进详情页 → 继续播放。

**追剧 → 详情**：`SeriesDetailView` 含海报大图、简介、剧集列表（已看打勾）、选集按钮。点剧集 → 全屏播放器。

**播放地址解析**：全部经 `/v1/catalog/play` 或 `/v1/cinema/play` 服务端解析后返回 URL，客户端不内置解析逻辑。原因是网页源抓取 / 登录 / 验证码依赖 Mac 端状态。

**观影进度**：播放器内部监听 `AVPlayer.currentTime`，每 5 秒上报一次 `PATCH /v1/cinema/progress`（去抖、last-write-wins）。

### 5.3 网盘特有交互

```
CloudBrowserView
├─ Picker(挂载点选择)  // 来自 /v1/cloud/mounts
├─ if selectedMount == directory:
│   └─ DirectoryListView (tree)
│       └─ 点文件夹 → push 下一级
└─ if selectedMount == video_source:
    └─ CloudMediaGrid (视频+图片封面墙)
        └─ 点文件 → 播放 (/v1/cloud/stream → AVPlayer)
```

网盘文件**不下载原片**，全部走 Range 流式播放（`/v1/cloud/stream` 透传 Mac → 网盘 → 数据流），与图库视频共用 `AVPlayer`。

### 5.4 三区视觉区分

三个子 tab 共用 `CinemaHubView` 容器，但通过不同导航栏样式 + 内容形态区分：

| 区 | 导航栏 | 内容形态 | 空状态 |
|---|---|---|---|
| **追剧** | 标题「影院」+ 搜索按钮 | 「继续观看」横向焦点行 + 「今日更新」海报墙 + 分类网格 | 「还没有追剧，在 Mac 上刮削影片即可在此观看」 |
| **网盘** | 标题 = 当前挂载名 + 切换按钮（点按出挂载选择器） | 目录树（文件夹型挂载）或媒体封面墙（视频源型挂载） | 「没有挂载的网盘，在 Mac 上添加或在助手中说"添加网盘"」 |
| **资源** | 标题「资源」+ 搜索按钮 | 分类列表 + 海报网格 | 「没有配置资源源，在 Mac 上添加 CMS 接口即可在此浏览」 |

**三区共用的组件**：`PosterCard`（海报卡片 + 标题 + 进度条）、`SectionHeader`、`SeriesDetailView`（详情页）。各区只负责自己的数据源 ViewModel。

### 5.5 影院播放器（追剧 / 网盘 / 资源的共同放映页）

影院三个子 tab 点播视频进入同一个播放器视图，功能区覆盖：

```
CinemaPlayerView (全屏黑色，与 LivePlayerView 不同——后者轻量浮层)
├─ 顶部返回栏（自动隐藏 3s）
│   ├─ ← 返回（回到详情页 / 目录）
│   ├─ 标题（剧名 · 集数 / 文件名）
│   └─ AirPlay 按钮
├─ 中央控制层（点按唤出/隐藏）
│   ├─ 左半屏：后退 15s（双击左侧）
│   ├─ 中央：播放/暂停（点按）
│   ├─ 右半屏：前进 15s（双击右侧）
│   └─ 底部进度条：可拖拽 seek + 当前时间 / 总时长
├─ 底部控制栏（进度条下方）
│   ├─ 倍速按钮：0.75x / 1.0x / 1.25x / 1.5x / 2.0x（循环切换）
│   ├─ 字幕按钮：关闭 / 选择字幕轨道（来自 HLS 或外挂）
│   ├─ 音轨按钮：选择音频轨道（语言 / 编码）
│   └─ 画幅按钮：适应 / 填充 / 拉伸
├─ 右侧滑动手势：调节音量（系统音量叠加 UI）
├─ 左侧滑动手势：调节亮度（系统亮度叠加 UI）
├─ PiP 按钮（画中画，退到后台继续播放小窗）
├─ 锁定按钮（锁定触摸屏，防误触）
├─ 下一集按钮（剧集场景出现，点按跳下一集 + 自动播）
└─ 片尾自动「下一集」倒计时浮层（5s 倒计时 +「下一集」按钮 + 「取消」）
```

**进度上报**：每 5 秒去抖上报 `PATCH /v1/cinema/progress`，退出播放器时立即上报一次。网盘文件播放不上报进度（没有追剧上下文）。

---

## 6. 电视 Tab（Tab 3）

### 6.1 频道列表

```
TVView
├─ List (grouped by section header)
│   └─ ForEach(channelGroups) { group in
│       Section(group.name) {
│           ForEach(group.channels) { ch in
│               ChannelRow(ch)
│                   .onTap → PlayerView(url: /v1/tv/stream/{ch.id})
│           }
│       }
│   }
└─ EPG Context Bar (底部浮层，上下滑切换)
    └─ ForEach(currentCh.epg) { program in ... }
```

### 6.2 直播播放器

```
LivePlayerView
├─ AVPlayer(url: "/v1/tv/stream/{id}")
├─ overlay: 频道 OSD (名称 + 当前节目 + 进度)
├─ overlay: 收藏按钮 (PATCH /v1/tv/favorites)
├─ overlay: 频道切换 (左右滑或频道列表浮层)
└─ PiP 支持: .pipPossible modifier
```

直播流统一经 Mac 代理（`/v1/tv/stream`），原因：
- M3U 地址可能是 rtp/rtsp/组播，只有 Mac 网段可达
- Mac 统一转 http/ts 或 fMP4 HLS 保证各端兼容
- 移动端走 4G/Wi-Fi 天然需要代理转发

**EPG**：频道节目的数据已在 Mac 的 `TVDatabase`，`/v1/tv/epg` 返回当前时段的节目单。iPhone 上以底部浮层或半屏 sheet 展示当前频道全天节目表，左滑/右滑切换频道。

**开播提醒**：`/v1/tv/epg` 返回的节目含 `startTime`，客户端用 `UNNotificationRequest` 预定本地通知。节目时间变化时重新预定。

### 6.3 电视源添加

M3U / EPG 配置本质是 Mac 桌面操作（粘贴 URL / 导入文件），但 iPhone 端提供**辅助入口**：

| 方式 | 交互 | 限制 |
|---|---|---|
| **助手对话** | 「添加 CCTV 的 M3U 源」→ 助手引导输入 URL → `POST /v1/tv/source/add { url }` → Mac 端 `TVDatabase` 入库 | 仅 URL 型源，不支持文件 |
| **手动表单** | 设置页 → 电视源 → `+` → Alert 输入名称 + URL → 同上 | 同上 |
| **扫描二维码** | Mac 端 Settings → 电视源 → 显示二维码（含内网 URL）→ iPhone 扫码 → 自动填入 | 要求在局域网 |
| **提示引导** | 电视 Tab 空状态：「还没有频道，在 Mac 上导入 M3U 源，或对助⼿说'添加电视源'」 | 无法操作时提供明确路径 |

**不做**的：从手机文件系统选择 M3U 文件、从剪贴板自动识别 M3U 内容——保持与「配置在 Mac」的总原则一致，移动端只做轻量入口。

### 6.4 EPG 与回看

EPG 数据在 Mac 端 `TVDatabase` 定时更新，`/v1/tv/epg?channels=1,2,3&from=now&to=+6h` 返回未来 6 小时节目单。客户端以**底部上下文条**（上下滑切换频道）或**半屏 Sheet**（当前频道全日节目）展示。

回看：`GET /v1/tv/replay?channel={id}&from={timestamp}` → Mac 端检查 EPG 历史 + 录制兼容性 → 返回可回看时间段列表 → 点按时段进入 `LivePlayerView`（流式回放片段）。

---

## 7. 助手 Tab（Tab 4）

### 7.1 对话界面

```
AssistantView
├─ ScrollView (消息列表)
│   └─ ForEach(messages) { msg in
│       ChatBubble(msg)
│       if msg.containsAction { ActionCard(action) }
│   }
├─ HStack {
│   TextField("问拾光助手", $input)
│   Button("↑") → send()
│ }
└─ onAppear: quickSuggestions (来自 /v1/ai/capabilities)
```

### 7.2 对话流

```
用户输入 "播放去年在西湖拍的照片"
  → POST /v1/ai/chat { message: "播放去年在西湖拍的照片" }
  → 服务端 (Mac 上的 LumaAI): 解析意图 → 查询 LumaDomain → 找到结果
  → 响应 { type: "slideshow", result: { query: "...", items: [...] } }
  → 客户端渲染: "找到 23 张西湖照片" 气泡 + "播放幻灯片" ActionCard
  → 用户点 ActionCard → 使用 items ids 启动本地幻灯片
```

**本地动作映射**：AI 服务端返回 `tool_call` + `tool_result`，iPhone 端根据 `tool_name` 执行本地动作：

| tool_name | iPhone 动作 | 备注 |
|---|---|---|
| `slideshow.start` | `PhotoViewer` 幻灯片模式 | 用服务端返回的 ids 列表 |
| `video.play` | `PlayerView` | 跳转全屏播放 |
| `search.execute` | 切换到搜索 seg | 填入关键词 |
| `album.create` | `Alert` 输入名称 | POST 到 Mac |
| `cloud.connect` | 跳转 影院 → 网盘 | 引导页面 |
| `tv.source.add` | 无法在 iPhone 完成 | 提示「请在 Mac 上操作」 |
| 其余 37 + 8 个操作 | 见 `AICapabilityCatalog` 与命令注册表 | 大部分在 Mac 执行，结果回传 |

**37 + 8 个操作的服务端 / 客户端分界**：

- **Mac 侧执行**（大部分）：查询、分析、去重、压缩、导出、导入、刮削、源管理、标签生成——客户端只展示结果气泡或 ActionCard
- **客户端侧执行**（少量）：幻灯片播放、视频打开、搜索跳转、收藏、删除——这些都是轻量本地导航或一次 PATCH

---

## 8. 配置来源

> 总原则：**配置在 Mac，消费在全端**。四个模块的接入向导（网盘连接、资源源导入、电视源添加、刮削设置）全部留在 Mac 桌面。但移动端提供**辅助入口**——不替代 Mac，只是「够得着」。

### 8.1 四个源的移动端入口汇总

| 源类型 | 助手对话 | 手动表单 | 二维码 | 提示引导 |
|---|---|---|---|---|
| **网盘** | ✅「添加 WebDAV 网盘，地址 nas.local:5006，用户名 admin」→ 助手引导输入密码 → `POST /v1/cloud/connect` | ✅ 设置页 → 网盘 → `+` → Form sheet（类型/地址/端口/用户名/密码） | ✅ Mac 显示配对二维码（含内网地址 + 一次性令牌）→ 扫码自动填入 | 网盘空状态：「还没有挂载的网盘，在 Mac 上添加或在助手中说'添加网盘'」 |
| **电视源** | ✅「添加 CCTV 的 M3U 源 https://...」→ `POST /v1/tv/source/add` | ✅ 设置页 → 电视源 → `+` → Alert（名称 + URL） | ✅ Mac 显示二维码 | 电视空状态：「还没有频道，在 Mac 上导入 M3U 源，或对助手说'添加电视源'」 |
| **资源源** | ✅「添加一个影视资源站 https://...」→ `POST /v1/catalog/source/add` | ✅ 设置页 → 资源源 → `+` → Form sheet（名称 + API URL） | ✅ 同上 | 资源空状态：「没有配置资源源，在 Mac 上添加 CMS 接口即可在此浏览」 |
| **影院刮削源** | ⚠️「把 Downloads/Movies 加入影院」→ 助手返回：「需要在 Mac 上选择文件夹，现在去 Mac 操作吗？」→ 发送 Mac 通知 | ❌ 选择文件夹依赖文件面板，移动端不做 | ❌ | 追剧空状态：「还没有追剧，在 Mac 上刮削影片即可在此观看」→「在 Mac 上打开」按钮（发通知到 Mac） |

### 8.2 助手对话型添加（交互流）

以「添加网盘」为例的完整对话流：

```
用户: "添加一个 WebDAV 网盘"
助手: "好的，请告诉我以下信息：\n1. 服务器地址（如 nas.local）\n2. 端口（默认 5006）\n3. 用户名"
用户: "nas.local:5006，用户名 admin"
助手: "还需要密码，请在下方输入（密码不会存储在本设备，会加密传输到你的 Mac）"
     → 显示 secureField 输入框
用户: [输入密码]
助手: → POST /v1/cloud/connect { type: "webdav", host: "nas.local", port: 5006, username: "admin", password: "***" }
     → Mac 尝试连接
     → 成功: "已连接！你可以在「影院 > 网盘」中浏览文件了" + ActionCard「去看看」
     → 失败: "连接失败：认证错误。请检查用户名和密码"
```

**助手工具调用映射**：

| 用户意图 | tool_call | 客户端行为 | Mac 侧执行 |
|---|---|---|---|
| 「添加网盘」 | `cloud.connect` | 引导表单 → post credentials | `/v1/cloud/connect` → 尝试挂载 + 持久化到 LibraryStore |
| 「添加电视源」 | `tv.source.add` | 引导输入 URL | `/v1/tv/source/add` → M3U 解析 + 入库 TVDatabase |
| 「添加资源站」 | `catalog.source.add` | 引导表单 | `/v1/catalog/source/add` → 验证接口 + 入库 |
| 「刮削影片」 | `cinema.scrape` | 提示需要 Mac | 打开刮削向导 / 开始扫描 |

### 8.3 设置页的源管理入口

除 AI 助手外，提供一个「源管理」设置页作为兜底手动入口：

```
SourceManagementView (可从助手 → 齿轮 ⚙ 进入，或从影院/电视空状态引导进入)
├─ Section("网盘")
│   ├─ 已挂载列表（名称 · 类型 · 在线状态）
│   ├─ Button("+ 添加网盘") → FormSheet
│   └─ 左滑删除挂载
├─ Section("电视源")
│   ├─ 已添加列表（名称 · URL · 频道数）
│   ├─ Button("+ 添加 M3U 源") → Alert
│   └─ 左滑删除
├─ Section("资源源")
│   ├─ 已配置列表
│   ├─ Button("+ 添加资源站") → FormSheet
│   └─ 左滑删除
└─ Section("影院")
    └─ Text("刮削源与媒体目录需在 Mac 上配置")
       Button("在 Mac 上打开设置") → 通知 Mac
```

### 8.4 配置来源的红线

| 红线 | 理由 |
|---|---|
| 密码不进客户端数据库 | 经 Keychain → TLS 加密传给 Mac，只在 Mac 的 Keychain 持久化 |
| 源验证在 Mac 做 | 客户端发请求 → Mac 尝试连接 → 返回连接结果，防止客户端被伪造 |
| 不扫描本地文件系统 | 无文件的 M3U 导入、无本地文件夹刮削——这些都是桌面操作 |
| 不改已配置源的参数 | 变更连接参数（改密码/改地址）在 Mac 端 Settings 操作 |

---

## 9. 视频播放器（通用 OSD 与功能区）

> 照片查看器在 §10 单独覆盖。本节覆盖所有**视频播放**场景的通用播放器 OSD，包括：影院点播（追剧/资源/网盘）、电视直播、图库视频。

### 9.1 播放器实例分化

iPhone 端不做一个万能播放器，而是两个优化场景的实例 + 底层共用管线：

| 播放器实例 | 使用场景 | 特性 |
|---|---|---|
| **CinemaPlayerView** | 追剧 / 资源 / 网盘点播 | 全 OSD（§5.5）、下一集、进度上报、字幕音轨全量 |
| **LivePlayerView** | 电视直播 | 轻量浮层 OSD（频道名+当前节目）、频道切换、EPG 上下文 |
| **PhotoVideoPlayer** | 图库视频查看器中的视频 | 空 Chrome 自动播放、上下滑切视频（与照片查看器融合） |

### 9.2 三个实例的 OSD 对照

| 控制项 | CinemaPlayerView | LivePlayerView | PhotoVideoPlayer |
|---|---|---|---|
| 播放/暂停 | ✅ 点按中央 | ✅ 点按中央 | ✅ 点按中央 |
| 进度条可拖拽 | ✅ | ❌（直播无进度） | ✅ |
| 后退/前进 15s | ✅ 双击左右 | ❌ | ✅ 双击左右 |
| 倍速 | ✅ 0.75x–2.0x | ❌（直播不支持） | ✅ 0.5x–2.0x |
| 字幕 | ✅ 选择轨道 | ❌ | ✅ 选择轨道 |
| 音轨 | ✅ 选择轨道 | ❌ | ✅ 选择轨道 |
| 画幅 | ✅ 适应/填充/拉伸 | ✅ 适应/填充 | ✅ 适应/填充 |
| 音量手势 | ✅ 右侧上下滑 | ✅ 右侧上下滑 | ✅ 右侧上下滑 |
| 亮度手势 | ✅ 左侧上下滑 | ✅ 左侧上下滑 | ✅ 左侧上下滑 |
| PiP | ✅ | ✅ | ✅ |
| AirPlay | ✅ | ✅ | ✅ |
| 锁屏 | ✅ | ✅ | ✅ |
| 下一集 | ✅（剧集场景） | ❌（左滑切换频道替代） | ❌ |
| 频道切换 | ❌ | ✅ 左滑/右滑 | ❌ |
| EPG 上下文条 | ❌ | ✅ 底部 | ❌ |
| 收藏 | ❌（从详情页操作） | ✅ 左上收藏按钮 | ❌（从查看器 footer 操作） |

### 9.3 手势优先级（防冲突）

视频播放器中央区域的触摸事件按「点击 → 双击 → 长按 → 滑动」的链式分发：

```
单指点击 (300ms 内) → 检查是否为双击的第二击
  ├─ 是 → 判定为双击（后退/前进 15s，不触发控制层显示）
  └─ 否 → 等 300ms
       ├─ 内有第二次点击 → 保留为控制层切换（显示/隐藏 Chrome）
       └─ 无第二次点击 → 切换控制层

长按 (500ms+) → 触发倍速快进（2x 临时加速，松手恢复）

单指滑动 → 按起手位置判断
  ├─ 左侧 1/4 区域 → 亮度调节
  ├─ 右侧 1/4 区域 → 音量调节
  └─ 中间区域 → seek（拖动进度条组件本身上，不在画面区域 seek）

双指捏合 → 缩放画面（画幅切换）
```

### 9.4 底层共用管线

```
VideoPlayerPipeline (三个实例共用)
├─ AVPlayer + AVPlayerLayer (系统播放器)
├─ AVPlayerItem + AVMetadataItem (字幕/音轨)
├─ AVPictureInPictureController (PiP)
├─ AVRoutePickerView (AirPlay)
├─ MPNowPlayingInfoCenter (锁屏信息)
├─ MPRemoteCommandCenter (锁屏/耳机线控)
└─ PlayerState (ObservableObject)
    ├─ isPlaying, currentTime, duration, bufferProgress
    ├─ selectedAudioTrack, selectedSubtitle
    ├─ playbackSpeed, videoGravity
    └─ onTimeUpdate (每 0.5s 回调，用于进度条 + CinemPlayerView 的进度上报)
```

---

## 10. 照片查看器

### 10.1 全屏查看器结构

```
PhotoViewer (全屏 cover，背景纯黑)
├─ ViewerHeader (顶部渐变遮罩)
│   ├─ Button("←") → dismiss
│   ├─ Button("✎") → EditView (编辑入口)
│   ├─ Button("ⓘ") → toggle InfoPanel
│   └─ Button("⋯") → 更多菜单 (分享/旋转/设为壁纸提示等)
├─ ViewerContent (中间)
│   ├─ TabView(selection: $currentIndex) — 左右滑切换照片
│   │   └─ ForEach(items) { item in
│   │       ZoomableImage(url: /v1/asset/{item.id})
│   │           .gesture(MagnificationGesture) — 缩放/拖拽/双击
│   │   }
│   └─ LivePhotoBadge (实况照片标记，长按触发播放)
├─ InfoPanel (底部上滑浮层，默认隐藏)
│   ├─ 文件名 / 尺寸 / 大小
│   ├─ 拍摄时间 / 设备 / 镜头
│   ├─ 地点 / 关键词
│   └─ EXIF 更多
├─ Filmstrip (底部胶片条，默认隐藏)
│   └─ LazyHStack (缩略图横向滚动，当前选中高亮白框)
└─ ViewerFooter (底部渐变遮罩)
    ├─ Button(↗) → Share Sheet (iOS 原生分享)
    ├─ Button(♥) → toggle favorite (PATCH)
    ├─ Button(🗑) → 删除 (移到最近删除)
    └─ Button(▬) → toggle Filmstrip
```

### 10.2 交互细节

| 手势 | 行为 |
|---|---|
| **点按** | 切换 header/footer 显示（Chrome 隐藏/显示） |
| **双击** | 智能缩放（适配宽/高，比双击位置放大 2.5x） |
| **双指捏合** | 自由缩放 + 平移 |
| **左右滑** | 切上一张/下一张（基于 `TabView(selection:)`） |
| **上下滑** | 切换：向下滑 → 显示信息面板；向上滑 → 显示胶片条 |
| **长按** | 实况照片触发视频段播放（`PHLivePhotoView` 或模拟） |

### 10.3 实况照片

实况照片的 `mov` 配对视频在 `/v1/video/{pairedVideoId}`。查看器中检测实况标记 → 长按触发 `AVPlayer` 播放配对视频段（循环一次）。

### 10.4 渐进加载策略

| 阶段 | 请求 | 用于 |
|---|---|---|
| 1 | `/v1/thumb/{id}?s=600` | 网格式缩略图（立即显示） |
| 2 | `/v1/asset/{id}` (Range: bytes=0-131072) | 查看器首屏（前 128 KB 已包含 JPEG/HEIC 预览头） |
| 3 | `/v1/asset/{id}` (完整流) | 全分辨率查看 / 捏合放大后加载 |

阶段 2 利用图片容器格式的渐进特性：128 KB 足够渲染可接受的预览，完整加载在后台继续。

---

## 11. 管理功能

### 11.1 相簿管理

| 操作 | 入口 | 实现 |
|---|---|---|
| 创建相簿 | 相簿列表右上 `+` | `Alert` 输入名称 → `POST /v1/albums` |
| 添加到相簿 | 照片长按 / 选择模式 | `MoveToAlbumSheet` → `PATCH /v1/asset/{id} { album: "name" }` |
| 移出相簿 | 相簿内长按 | `PATCH /v1/asset/{id} { album: null }` |
| 删除相簿 | 相簿列表左滑 | `DELETE /v1/albums/{name}`（仅删相簿，不删原片） |
| 重命名 | 相簿列表左滑 → 重命名 | `PATCH /v1/albums/{name}` |

### 11.2 人物管理

| 操作 | 入口 | 实现 |
|---|---|---|
| 浏览人物 | 相簿列表 → 人物 | `GET /v1/people` → grid of face cards |
| 命名人物 | 人脸卡片 → 点按 | `Alert` 输入姓名 → `PATCH /v1/people/{id} { name: "xxx" }` |
| 合并人物 | 长按人物卡片 → 合并 | `POST /v1/people/merge { source, target }` |
| 非人物标记 | 长按 → 非人物 | `PATCH /v1/people/{id} { hidden: true }` |

### 11.3 地图页

```
PhotoMapView
├─ Map(coordinateRegion: $region, annotationItems: photoClusters)
├─ 捏合 → 聚合/散开标注
├─ 点标注 → 浮层预览该地点照片网格
└─ 足迹回放按钮 → 时间线动画模式 (MKMapView overlay)
```

地图数据来自 `/v1/places`（聚合后的坐标 + 照片数），标注按缩放级别动态聚合（`MKClusterAnnotation`）。

### 11.4 照片编辑

编辑走 **编辑副本** 模式（非破坏性，不覆盖原片）：

```
PhotoEditorView (sheet 从查看器进入)
├─ ToolPicker: 裁剪 | 旋转 | 滤镜 | 调整
├─ Canvas: 预览区 (Core Image 实时渲染)
├─ Button("保存") → export → POST /v1/imports (作为新照片入库)
└─ Button("取消") → discard sheet
```

- 裁剪、旋转、滤镜使用 `Core Image` 滤镜链（与 Mac 端同名的 CIFilter 保证效果一致）
- 保存时生成新 JPEG/HEIC → 上传到 Mac 库 → 回到查看器显示新照片
- 原片保留不修改

### 11.5 视频编辑

```
VideoEditorView (sheet)
├─ TrimSlider (拖动裁剪起止点)
├─ Preview (AVPlayer 预览裁剪段)
├─ Button("保存") → 在客户端调用 AVAssetExportSession → POST /v1/imports
└─ 原片保留不修改
```

视频编辑限于**裁剪起止点**（trim），不做复杂时间线。拼接和转场留 Mac。

### 11.6 幻灯片放映

| 参数 | 默认值 | 可配置 |
|---|---|---|
| 间隔 | 3 秒 | 2s / 3s / 5s / 10s |
| 过渡 | 溶解 | 溶解 / 滑动 / Ken Burns |
| 音乐 | 无 | 可选手动关联 |
| 范围 | 当前上下文 | 当前相簿 / 搜索结果 / 日期范围 |

幻灯片在 iPhone 上全屏播放，airplay 到电视。细节：放映期间禁止自动锁屏（`UIApplication.shared.isIdleTimerDisabled = true`）。

---

## 12. 相册回传

### 12.1 PhotoKit 导入管线

```
PhotoKitImporter
├─ 权限: Info.plist NSPhotoLibraryUsageDescription
├─ 增量扫描: PHFetchResultChangeObserver
│   └─ 本地新增照片 → SHA-256 哈希 (客户端计算)
│       → POST /v1/imports/check { hashes: [...] }
│       → 服务端返回 needUpload: [hash]
│       → 客户端分块上传 (10MB/chunk, 并行 3 块)
├─ 全量首扫: PHAsset.fetchAssets(with: .image | .video)
│   └─ 同上检查 + 上传管线
└─ 后台上传: BGTaskScheduler
    └─ 系统调度未必准时，回 App 时主动续传
```

### 12.2 分块上传

每张照片上传：
1. `POST /v1/imports/init { sha256, size, filename, contentType }` → 返回 `uploadId`
2. 分块 10 MB：`POST /v1/imports/chunk/{uploadId}/{index}` (body 是 raw bytes)
3. 完成后 `POST /v1/imports/complete/{uploadId}` → 服务端 `ImportService` 入库

断线重连：`GET /v1/imports/pending` 获得未完成的上传列表，按 `uploadId` 补传缺失的 chunk。

---

## 13. 配对与安全

完全沿用 [iOS 可行性报告 §7.5](luma-ios-feasibility.md) 的设计：

```
首次打开 App → 显示配对页面
  ├─ Bonjour 自动发现局域网 Mac (_luma._tcp)
  ├─ 如发现失败 → 手动输入 Mac IP + 端口
  ├─ 请求配对 → Mac 弹出 6 位配对码确认
  ├─ iPhone 输入配对码 → Mac 颁发 Bearer Token
  └─ Token 存入 Keychain，后续请求自动注入
```

**Token 生命周期**：永不过期但可撤销。Mac 侧管理设备白名单（在 Mac 端 Settings → Devices 中可移除设备）。新设备加入时现有设备无需重新配对。

---

## 14. 取舍清单

### 14.1 明确做的（全部 — 用户指示全做）

- [x] 照片浏览（网格 + 四种布局）
- [x] 相簿管理（增删改）
- [x] 搜索（全文 + 标签）
- [x] 查看器（缩放/拖拽/双击/实况/信息面板/胶片条）
- [x] 分享 / 删除 / 收藏
- [x] 人物管理（命名/合并）
- [x] 地图浏览 + 足迹回放
- [x] 照片编辑（裁剪/旋转/滤镜/调整）
- [x] 视频编辑（trim）
- [x] 幻灯片放映
- [x] 影院（追剧 + 网盘 + 资源）三合一
- [x] 电视（直播 + EPG + 回看 + 提醒）
- [x] AI 助手（对话 + 11 能力 / 37 + 8 操作）
- [x] 相册回传（PhotoKit）
- [x] 局域网发现 + 配对
- [x] 我的（连接 / 观看 / 回传 / 遥控 / 外观 / 系统 / 关于）
- [x] PWA 桥接（P0 起步，原生渐进替换）

### 14.2 明确不做的（iPhone 端）

| 项目 | 原因 | 替代方案 |
|---|---|---|
| 打印 | 无用户场景（iPhone 打印照片极罕见） | 分享到系统打印面板 |
| 壁纸设置 | iPhone 壁纸无法由第三方 App 静默设置 | 保存到相册 → 用户手动设壁纸 |
| 全局快捷键 | 无键盘设备不适用 | — |
| 多窗口 | iPhone 不支持 | iPad 支持 Stage Manager |
| 网盘 / 资源源添加 | 配置流程高度依赖键鼠 + 文件面板 | Mac 上操作；助手可触发 `cloud.connect` |
| 刮削设置 | 同上 | Mac 上操作 |
| 本地端侧识别 | iOS 可做但不做——重算成本高且无离线需求 | 依赖 Mac 结果 |
| 多图库切换 | P5 以后服务端实例化 | 当前只连一个 Mac 图库 |

### 14.3 有损降级项

| 项 | 损失 | 接受理由 |
|---|---|---|
| 撤销/重做 | 仅本设备最近一次操作 | 写入都经 `/v1` 回传 Mac，多端撤销链路复杂 |
| 杜比视界 P5 | iPhone 播放降级 HDR10 | 移动端小屏差距可接受 |
| 视频编辑仅 trim | 无拼接、转场、字幕 | 复杂编辑留 Mac |
| 外网访问 | P0 不做，P4 随远程方案一起上 | 内网 Wi-Fi 覆盖多数居家场景 |

---

## 15. 开发里程碑

| 阶段 | 交付 | 验收 |
|---|---|---|
| **P0-1** | `LumaAPIClient` + 配对流程 + Bonjour 发现 | 输对配对码拿到 Token，`/v1/query` 返回正确分页 |
| **P0-2** | PWA 桥接嵌入（`WKWebView` 加载 P0 产出） | PWA 四屏在 iPhone 可用 |
| **P1-1** | 相册 Tab（网格 + 查看器 + 搜索） | 滚动 200 项不掉帧，查看器交互对齐原型 |
| **P1-2** | 相簿管理 + 人物管理 | 创/删/改名同步回 Mac，409 冲突可恢复 |
| **P1-3** | 影院 Tab（追剧 + 网盘 + 资源） | 海报墙滚动流畅，点播起播 < 2s |
| **P1-4** | 电视 Tab + 助手 Tab | 直播起播 < 3s，助手对话正确跳转幻灯片 |
| **P2** | 相册回传 | 100 张照片去重上传无重复，杀 App 续传 |
| **P3** | 编辑 + 地图 + 幻灯片 + 视频 trim | 编辑副本可回传入库，地图聚合正确 |