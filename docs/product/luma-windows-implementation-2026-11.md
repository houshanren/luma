# Windows 实现方案与原型设计

> 子文档之四，对应 [多端适配总方案](luma-multi-platform-plan-2026-11.md) 与 [六端跨端规则](luma-cross-platform-rules-2026-11.md)。本文只回答 Windows 端：**Windows 只做主机——怎么提供 `/v1`、UI 怎么对齐、影院详情怎么对齐、主题 / 技能码 / 设备状态怎么落、分几期做**。
>
> 前置结论（2026-12-01 调整）：**Windows 只做主机，不做 Mac 主机的客户端。** iPhone / iPad / Android / Mac 都可以连它；Windows 侧第一版只做到「目录图库 + `/v1` 读接口 + 配对鉴权」的基本框架，索引、导入、转码、HLS 依次补。

| 项目 | 内容 |
| --- | --- |
| 版本 | v1.0 |
| 日期 | 2026-11-30 |
| 状态 | 设计稿，不改现有 Mac 代码 |
| 范围 | Windows 10 1903+ / Windows 11；WebView2 Runtime |
| 基线 | Mac 的 `RootView` / `CinemaDetailView` / `CinemaSeriesDetailView` |
| 原型 | [Windows](file:///Users/lijialong/Documents/gitlab/photos/docs/design/ui/luma-windows-prototype/index.html) |
| 真实素材 | `docs/design/assets/cinema/`（12 部真实影视）、`docs/design/assets/photos/`（40 张真实照片） |

---

## 0. 一句话方案

**Windows = 两台主机之一，只做主机。**

- 默认浅色，设置里可切深色 / 跟随系统；
- 本机跑 `/v1`，iPhone / iPad / Android / Mac 连它；Windows 自己不去连别的 Mac；
- 首版只做「目录图库」：递归扫一个文件夹 → `/v1/info` / `query` / `thumb` 可读，配对后再读；
- 不做第二写入者、不直连网盘、不解析资源站地址、不在 WebView 里跑 ffmpeg；
- 多端设备状态、技能码、功能拾起与手机 / TV / iPad 共用同一套规则。

---

## 1. 能不能完全复刻 Mac？

| 维度 | 结论 | 说明 |
| --- | --- | --- |
| 视觉 / 布局 | **可以** | 三栏、工具栏控制台、书架 / 海报墙 / 卡片 / 列表、详情 14 / 10 区块都能 1:1 复刻 |
| 交互 | **可以** | 悬停档案、右键菜单、拖放、多窗口、快捷键都能做 |
| 图库浏览 / 搜索 / 元数据 | **可以** | 目录图库已在跑；搜索与元数据需移植 PhotoQuery / MetadataStore |
| 导入 / 去重 / 缩略图 | **可以，但要移植** | 缩略图已用系统 WIC 解码；导入去重仍需移植 ImportService |
| 视频转码 / HLS | **可以，但要 sidecar** | Windows 主机需内置 ffmpeg，或调用 Mac 主机 |
| HDR / 杜比视界 | **受限** | WebView2 只能 SDR；主机模式可接 libmpv / 系统播放器补 |
| 打印 / 壁纸 / 全局快捷键 | **可以** | WebView2 + Tauri API 可做 |
| 多图库实例化 | **可以，但要移植** | `LibraryPaths` 去全局化 |
| AI 助手 | **可以** | 工具执行回传主机；模型与密钥不进客户端 |

结论：**「原样复刻」在 UI 层成立；在主机能力层是「移植 + 取舍」，不是零成本。** 但 Windows 只做主机，客户端能力不需要实现。

---

## 2. 技术选型

**已定：WinUI 3 / C#（.NET 9 + Windows App SDK）。**

| 方案 | 优点 | 缺点 | 结论 |
| --- | --- | --- | --- |
| **WinUI 3 / C#** | 原生 Windows 体验；系统集成最好；托盘 / 深链 / 多窗口 / HDR 通路可控；后续主机模式与客户端同栈 | UI 层零复用，需重写一套；只能在 Windows 上构建 | **已选** |
| Tauri 2 + React / TypeScript + WebView2 | 复用 PWA 前端；体积小；Rust 可做主机服务 | WebView2 播放能力受限；HDR 差；与 WinUI 混用会分裂两套壳 | 备选 |
| Electron | 生态成熟；播放插件多 | 体积 / 内存大；与 PWA 重复 | 否 |
| PWA 直接安装 | 零成本 | 无文件系统 / 托盘 / 深链 / 主机能力 | 作为 P0 兜底 |

代价与补偿：

- **代价**：UI 需要按 Mac 的三栏布局、工具栏控制台、影院详情 14 / 10 区块重新实现一遍；
- **补偿**：交互规则、视觉规格、功能开关、技能码流程全部复用跨端文档，不复用代码只复用规则；
- **契约**：DTO 不手写，由 `Tools/contract/gen_csharp.py` 从 `Sources/LumaDomain/RemoteContract/*.swift` 生成 `Contract/csharp/LumaContract.cs`，与 Kotlin 生成物同源。

推荐工程结构：

```text
Luma.Windows/（.NET 9 + Windows App SDK）
├─ Luma.Windows.App/          应用壳：主机控制台（开关、图库目录、配对、设备）
│  ├─ HostRuntime.cs           进程内装配：设置 + 目录图库 + 设备表 + 服务
│  ├─ ThumbnailRenderer.cs     WinRT/WIC 解码 → JPEG（注入给主机层）
│  ├─ Views/                   （后续）影院 / 电视 / 图库 / 设置
│  ├─ Controls/               （后续）PosterWall / Detail / Player / DeviceStatus
│  └─ Theme/                  浅色 / 深色 / 跟随系统
├─ Luma.Windows.Core/         无 UI 依赖，可在 macOS 上编译
│  ├─ Host/                   主机：目录图库、设备表、socket HTTP 服务、配对鉴权
│  ├─ Network/                `/v1` 路由常量与地址解析
│  └─ Contract/               由生成器产出的 LumaContract.cs
└─ Luma.Windows.Checks/       命令行断言：self / serve
```

已落地（可运行）：

| 工程 | 目标框架 | 说明 |
| --- | --- | --- |
| `Luma.Windows.Core` | `net9.0` | 契约（链接 `Contract/csharp/LumaContract.cs`）、目录图库、设备表、`/v1` 主机服务与配对鉴权。不依赖 WinUI，macOS 上也能 `dotnet build` 校验 |
| `Luma.Windows.App` | `net9.0-windows10.0.19041.0` | WinUI 3 主机控制台，非打包（`WindowsPackageType=None`）+ `WindowsAppSDKSelfContained` |
| `Luma.Windows.Checks` | `net9.0` | 命令行断言：`self` 离线自检、`serve 图库目录 [端口]` 起真实主机走 HTTP 全链路 |

构建环境结论（实测）：

- **不需要 Visual Studio**。`Microsoft.WindowsAppSDK` 1.8 起 PRI 生成不再依赖 VS 的 `Microsoft.Build.Packaging.Pri.Tasks.dll`，只装 .NET SDK 即可 `dotnet build -r win-arm64`；1.7 及更早会在 `MrtCore.PriGen.targets` 的 `ExpandPriContent` 上报 MSB4062。
- 不要再单独引 `Microsoft.Windows.SDK.BuildTools`：WindowsAppSDK 已带匹配版本，显式指定会触发 NU1605 包降级。
- 已验证机型：Parallels + Windows 11 ARM64 + .NET SDK 9.0.321，Core / App / Checks 均 0 警告 0 错误；WinUI 进程内起主机服务后，`http://127.0.0.1:8790/v1/info` 能返回目录图库读数。
- 排障要点：`prlctl exec` 不能带 `--` 分隔符；以 SYSTEM 身份启动的 GUI 不会出现在用户桌面，需用「计划任务 + `/ru <用户> /it`」或 UI Automation 在交互会话里驱动。
- 在 `prlctl exec`（SYSTEM、32 位 cmd）里构建 App 必须显式给平台，否则报 `WindowsAppSDKSelfContained requires a supported Windows architecture`；Checks 是纯控制台工程，不受影响。
- **Parallels 的 Windows 11 虚拟机是 ARM64**：App 要用 `-p:Platform=ARM64` 构建，用 x64 会编译通过但启动时报 `You must install .NET to run this application`（只装了 ARM64 运行时）。

路由进度（Windows 主机实现）：

| 路由 | 状态 | 说明 |
| --- | --- | --- |
| `GET /v1/info` | 已实现 | 协议版本、主机名、图库体量、能力位。**免鉴权**：客户端要靠它先确认连的是谁 |
| `POST /v1/pair` | 已实现 | 6 位配对码换设备令牌；码 5 分钟有效、一次性、失败限流 5 次/分钟 |
| `GET /v1/devices` · `POST /v1/pair/revoke` | 已实现 | 已配对设备列表与撤销；撤销后旧令牌立刻 401 |
| `GET /v1/query` | 已实现 | 分页摘要（offset / limit，上限 200）；总数与 `info.assetCount` 同口径 |
| `GET /v1/thumb` | 已实现 | 按 id + 边长取 JPEG；解码走 App 侧 WinRT/WIC，主机层只收字节 |
| `skills/*` | 待实现 | 需要 Windows 侧的源模型；在此之前由发码站点 + 客户端解封，主机只收 `apply` 的明文配置 |
| `asset` / `video` / `hls` / `imports` / `jobs` / `sidebar` | 待实现 | 原片直链、转码、入库、任务与搜索，按下文分期补 |

鉴权规则：除 `/v1/info` 与 `/v1/pair` 外，所有路由都要求 `Authorization: Bearer <token>`；校验在路由匹配之前，未带令牌的请求连「路由是否存在」都返回 401。令牌由主机生成 32 字节随机串，落盘只存 SHA-256（`%LOCALAPPDATA%\Luma\host-devices.json`）。

实现分层：`Luma.Windows.Core/Host` 只认「分页委托 + 缩略图委托 + 快照」，不读 WinUI、不读系统解码；App 侧 `HostRuntime` 负责设置、目录与 WIC 解码。这样 macOS 上也能 `dotnet build` 校验协议与鉴权，检查用例可直接起服务打 HTTP。

---

## 3. 运行模式：只有主机

- Windows 本地跑主机服务，对外提供同一套 `/v1`；不提供「连接 Mac 主机」的客户端界面；
- 首版能力：目录图库（递归扫描）+ `/v1/info` / `query` / `thumb` + 配对鉴权；
- 本机也可以自己看图，但那只是主机控制台的一部分，不是客户端形态；
- P2 补：导入、去重、HLS 转码、元数据写入、`asset` / `video` 直链；
- Mac 与 Windows 两台主机互不自动同步图库。

### 3.1 主机切换（客户端侧规则，Windows 只作为被连的一方）

| 项 | 规则 |
| --- | --- |
| 发现 | Bonjour / NSD + 手动 IP + 配对码 |
| 列表 | 客厅 Mac mini / 书房 Windows 主机 / 本机内容（列表在客户端侧） |
| 切换 | 清列表缓存，保留离线只读包；进度按主机分区 |
| 离线 | 显示「离线 · 只读缓存」，写操作禁用 |
| 状态 | 设备状态卡常驻客户端侧栏底部 |

---

## 4. 功能拾起

Windows 与六端共用功能注册表（见 [跨端规则 §2](luma-cross-platform-rules-2026-11.md)）：

- 设置 → 功能：全部 / 只看电影 / 只看图库 / 自定义；
- 关闭影院 → 侧栏影院段隐藏，首页不显示继续观看；
- 关闭 IPTV → 电视段隐藏；
- 关闭资源 / 网盘 → 影院来源筛选不出现对应项；
- 关闭 AI → 助手入口隐藏；
- 开关即时生效；主机端关闭后客户端通过 `/v1/info` 同步。

---

## 5. 技能码

### 5.0 服务端边界

技能码服务端是**我们自己的站点**，只做一件事：按「技能码 + 系统 uid」查出预先加密好的数据并下发。

- 服务端不持有任何用户图库，不解析源地址明文，不记录兑换出来的源内容；
- 请求参数：`code`（5 位短码）+ `deviceID`（系统 uid）+ `devicePublicKey`（设备公钥）；
- 响应：`sealedPayload`（AES-256-GCM 密文，内容密钥被设备公钥包裹）+ `sources` 预览（只有名称 / 类型 / 地区，不含地址）；
- 客户端在本机解密，不落盘、不写日志；解密后把用户选中的源提交给主机写入。

Windows 作为主机的技能码角色：

```text
客户端的「添加源 → 技能码」
├─ 粘贴 5 位技能码
├─ 客户端向发码站点请求信封并在本机解封
└─ 客户端把勾选的源提交给主机（POST /v1/skills/apply）
```

- Windows 主机不参与解封，也拿不到密文：只接收客户端已经解开的源配置；
- 主机侧要落库就得有「源模型」（影院 / 资源 / 电视三类）与来源管理界面，这是技能码落地的下一步；
- 在此之前，Windows 主机只提供图库读取，源相关的入口不出现。

规则与加密边界见 [跨端规则 §3](luma-cross-platform-rules-2026-11.md)。

### 5.1 码的形态

- 用户输入的是 **5 位数字**（如 `80427`），输入框 `inputmode=numeric`、`maxlength=5`，只接受数字；
- 短码只是服务端索引，加密信封经 HTTPS 下发；二维码 / 长串是同一信封的其它载体；
- 失败态：位数不对、过期、已使用、设备不匹配、频率限制，各自独立文案，不吞错。

### 5.2 缓存与清理

设置 → 连接与播放 → 缓存与清理，弹窗内含：

- 总占用 + 四色占比条：缩略图 / 视频 / 下载 / 日志；
- 每项「清理」与底部「全部清理」；完成后 toast 带实际释放量；
- 清理范围仅本机 WebView2 缓存与下载副本，不动主机原片；
- 实现：`GET /v1/local/cache` 取数，`POST /v1/local/cache/purge` 清理；清理完成后回到设置页即时刷新。

### 5.3 语音操作

- 标题栏搜索框内麦克风、设置 → 语音操作两个入口；
- 语音转文本后写入搜索框并触发同一搜索链路；「清理缓存」「打开设置」等指令映射到对应页面；
- 只上传识别文本，不上传录音；写操作仍需确认。

---

## 6. 功能取舍矩阵

分级：**A** 完整；**B** 交互重写；**C** 只读；**D** 不做。

| 能力 | Windows 主机 |
| --- | --- |
| 图库：时间轴 / 网格 / 查看器 | A |
| 搜索 / 筛选 / 排序 | A（需移植） |
| 元数据写入 | A（需移植） |
| 相册回传 | A（需移植） |
| 删除 / 恢复 | A（需移植） |
| 影院：四来源 + 七分类 | A（需源模型） |
| 影院详情 14 / 10 区块 | A |
| 播放器：HLS / 字幕 / 音轨 / 倍速 | A（libmpv / 系统播放器） |
| HDR / 杜比视界 | B（取决于播放器） |
| IPTV 直播 / EPG / 回看 | A（需转封装） |
| 网盘 / 资源站 | A（需移植） |
| 手机回传 | A（需移植） |
| AI 助手 | A |
| 多窗口 / 快捷键 / 托盘 | A |
| 拖放文件夹导入 | A（需移植 ImportService） |
| 打印 / 壁纸 | A |
| 多图库实例化 | B（需移植） |

---

## 7. 影院详情：Mac 原样复刻

### 7.1 电影详情（14 区块）

| # | 区块 | Windows 形态 |
| --- | --- | --- |
| 1 | 背景大图 | 全窗 backdrop + 左 / 下双渐变；浅色主题用纯白底 + 低透明冷色渐变，深色用暗场 |
| 2 | 顶部操作 | 返回、分享、收藏、更多；滚动出现紧凑标题条 |
| 3 | 标题块 | 中文片名 42px 衬线；原名大写；宣传语 |
| 4 | 三源评分 | TMDB / 豆瓣 / 我的 |
| 5 | 状态胶囊 | 已上映 / 连载 / 已完结 / 已取消 / 制作中 / 已计划 |
| 6 | 动作行 | 开始 / 继续 / 从头；预告、收藏、想看、评分、清单、更多 |
| 7 | 简介 | 默认 3–5 行，展开全文 |
| 8 | 资料网格 | 两列 key-value，缺项不占位 |
| 9 | 演职员 | 横向圆角卡；点按进人物页 |
| 10 | 合集 | 横向 96×144 海报；仅 collectionID 存在时出现 |
| 11 | 版本 | 行列表：勾选 + 文件名 + 分辨率 / 大小 / 时长 |
| 12 | 技术信息 | 规格胶囊 + 6 行信息 |
| 13 | 相似推荐 | 横向卡片 + 来源 tab |
| 14 | 来源与文件 | 来源徽章 + 路径 + 片商 + 匹配度 |

### 7.2 剧集详情（10 区块）

剧集档案卡、动作行、资料网格、季标签、集网格、集状态、单集档案、片头尾、连播、详情记忆。全部与 Mac 一致，不删块。

### 7.3 交互转译

| Mac | Windows |
| --- | --- |
| 悬停档案 | 悬停 1.2s 浮层 / 右键固定 |
| 右键菜单 | 原生 context menu |
| 窗口标题栏控制台 | 同位置复刻；Windows 控制按钮在右 |
| 在访达显示 | 在资源管理器中显示 |
| 多窗口 | Tauri 多 WebviewWindow；详情可独立窗口 |
| 快捷键 | `Ctrl+K` 搜索、空格播放、`Esc` 分层返回、`Ctrl+,` 设置 |

---

## 8. 主题、Logo、设备状态、分类

### 8.1 主题

- 默认浅色；设置 → 外观：浅色 / 深色 / 跟随系统；
- 使用 WinUI 主题资源；标题栏、侧栏、网格、详情、设置同步；
- 播放器始终深色；
- 「跟随系统」直接映射 `Application.RequestedTheme`。

### 8.2 Logo

- 使用 Mac `Resources/icon_1024.png`；
- 标题栏 24×24、关于页 64×64、窗口图标同源；
- 不再用渐变方块占位。

### 8.3 设备状态

- 侧栏底部 + 标题栏右侧；
- 「客厅 Mac mini 已连接 · 1,247 项」「客厅电视 在线 · 可投屏」「iPhone 同步中 62%」；
- 点设备卡 → 设备详情 / 投屏 / 断开。

### 8.4 影院七分类

`全部 / 电影 / 电视剧 / 综艺 / 纪录片 / 演唱会 / 动漫 / 动画片`；没有内容的分类显示空态「用技能码添加源」，不隐藏。

### 8.5 筛选（对齐 Mac / 芝杜）

类型、年份、地区、语言、分辨率、动态范围、音轨、片长、评分、观看状态、来源、排序；工具栏一行胶囊 + 右侧筛选栏。

---

## 9. 原型设计规格

### 9.1 视觉

- 1440×900 桌面窗口；浅色纯白 `#FFFFFF`（次级面 `#F4F5F7`），深色 `#0B0C10`；
- 标题栏磨砂；侧栏 234px；主区海报墙 7 列；
- 中文标题衬线；正文系统无衬线；数字 tabular；
- 焦点 / hover：卡片上浮 2–3px，金色描边用于选中；
- 动效：0.16–0.25s；详情背景视差 0.2。

### 9.2 原型页面

1. 首页：Hero + 继续观看 + 最近添加；
2. 电影 / 剧集：分类 + 筛选 + 海报墙；
3. 网络影院：来源 + 分类；
4. 电视：频道列表 + EPG；
5. 夜航：今晚 + 计划；
6. 图库：40 张真实照片网格 + 查看器；
7. 设置：主题、功能拾起、技能码、缓存与清理、语音操作、主机、设备状态、关于；
8. 详情：电影 14 / 剧集 10 区块；
9. 播放器：OSD、选集、字幕、音轨、倍速。

### 9.3 真实素材

`docs/design/assets/cinema/` 12 部影视；`docs/design/assets/photos/` 40 张照片；禁止占位图。

---

## 10. 分期

| 阶段 | 范围 | 交付 | 验收 |
| --- | --- | --- | --- |
| **P0（已落地）** | WinUI 主机控制台 + 目录图库 + `info` / `pair` / `devices` / `query` / `thumb` | 可被客户端连上的主机骨架 | 配对后能拉到一页网格与缩略图 |
| **P1** | 原片直链 `asset` / `video` + 播放 | 局域网可观影 | 照片与 mp4 直连播放 |
| **P2** | HLS 转码 sidecar（ffmpeg） | 兼容 mkv / HEVC / 大码率 | 起播 < 2s |
| **P3** | 索引层：SQLite + 搜索 / 筛选 / 排序 | 大库可用 | 10 万张首屏 600 项 |
| **P4** | 源模型 + `skills/apply` + 来源管理 | 影院 / 电视可用 | 技能码添加来源后立即可浏览 |
| **P5** | 导入 / 去重 / 元数据写入 / 手机回传 | 主机完整 | 与 Mac 主机能力矩阵对齐 |
| **P6** | 本机 UI 复刻 Mac 三栏 + 影院详情 14 / 10 | 大屏主机 | 与原型一致 |

---

## 11. 风险

| 风险 | 对策 |
| --- | --- |
| WebView2 播放能力 | 客户端模式走主机 HLS；主机模式引入 libmpv / 系统播放器 |
| HDR / 杜比视界 | 明示 SDR 边界；主机模式按播放器能力透传 |
| 主机服务移植量大 | 先只读索引，再导入 / 转码；复用 SQLite schema 与 `/v1` |
| 双主机数据分裂 | 不做自动同步；主机切换分区缓存；显式「接入其他主机」 |
| 代码签名 / 更新 | 官网签名安装包 + 自动更新；企业环境提供 MSI |
| 技能码安全 | 不承诺绝对不可破解；设备绑定 + 短期 + 可撤销 + 内存解密 |
| 多端状态风暴 | WebSocket 合并推送 500ms 节流；离线降级轮询 |

---

## 12. 结论

1. **Windows 只做主机**：不提供「连接 Mac 主机」的客户端形态，被连的一方才是它的角色；
2. 已落地的是主机骨架：目录图库 + `info` / `pair` / `devices` / `query` / `thumb` + 令牌鉴权，客户端能配对、能拉网格；
3. 后续顺序明确：直链播放 → HLS 转码 → 索引与搜索 → 源模型与技能码 → 导入与回传 → 本机 UI 复刻；
4. 默认浅色、可切深色 / 跟随系统；Logo 统一用 Mac 图标；设备状态在客户端侧常驻；
5. 技能码、功能拾起、七分类、筛选与六端共用同一套规则，Windows 只负责「接收并落库」。