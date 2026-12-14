# Android TV 本地影院实现方案

> 对标 Mac 影院，但**不复制 Mac 的实现路径**：Mac 有内置 ffmpeg 兜底，电视只能靠芯片硬解；因此本文按「端侧直读 + 能力探测 + 明确降级」设计，而不是把 Mac 的转码链路搬到电视上。
>
> 范围：`Luma.Android/tv` 的 `TvMode.Local`（当前是占位页）。
> 关联：[TV 直播与在线影院能力盘点](tv-live-online-cinema-inventory-2026-12.md)、[影院元数据管线](tv-cinema-metadata-2026-12.md)、[Android TV 实现方案](luma-android-tv-implementation-2026-11.md)、[离线优先](../product/luma-offline-network-sources-2026-12.md)。
> 状态：方案稿，未改代码。

| 版本 | 日期 | 状态 |
|---|---|---|
| v1.0 | 2026-12-09 | 方案稿，待确认后实施 |

---

## 1. 目标与边界

### 1.1 一句话

**把 NAS、硬盘、SMB / WebDAV 与网盘里的片子，变成一面能自动认片、自动配海报、能直读播放、能把 5.1 / 7.1 送进功放的电视海报墙。**

### 1.2 与 Mac 影院对齐的能力

| Mac 影院能力 | 电视目标 | 说明 |
|---|---|---|
| 本地 / 网盘 / NAS 接入 | SMB、WebDAV、USB、主机片库、四家网盘扫码 | 网盘按 Mac 的扫码流程直接做到 TV 端，不做「必须连 Mac」的假设 |
| 文件名 / 文件夹解析 | 同一套规则移植 | 剧集、季、集、年份、中英混排、发行标签 |
| TMDB / 豆瓣 / TVDB 刮削 | TMDB、豆瓣；TVDB 后置 | 直接复用在线影院的匹配与缓存，不写第二套 |
| NFO（Kodi / Jellyfin） | 读 NFO 优先；写 NFO 后置 | 已有媒体库的用户不用重新刮 |
| 海报墙 / 书架 / 卡片 / 列表 | 海报墙、书架为主 | 10-foot 只保留两种视图，卡片 / 列表后置 |
| 筛选 / 排序 / 合集 / 多版本 | 全量对齐 | 规格、分辨率、音轨、观看状态、年代 |
| 详情页 14 / 10 区块 | 10-foot 转译 | 复用在线影院详情组件，不重画一套 |
| 直读 / remux / 转码 | 硬解直读；remux 不需要；转码后置 | TV 能直接播 MKV，只有编码不支持时才需要主机 |
| HDR / 杜比视界 | 设备能力透传 + 明确提示 | 不做端侧色调映射 |
| 音频直通 | 5.1 / 7.1 直通、解码、降混三级 | 本文 §6 单独设计 |
| 字幕：内嵌 / 外挂 / 在线 | 内嵌文本 + 同目录外挂 + PGS | Media3 1.5.1 自带 PGS 解析；VobSub 等 DVD 位图不支持；在线字幕后置 |
| 蓝光原盘 | 不做导航；可选 m2ts 直读 | Android 没有 libbluray / UDF |
| 片头尾 / 续看 / 多版本 | 对齐 | 片头尾按剧标记，不猜 100 秒 |
| 家长控制 / 通知 / AI | 后置 | 不影响主闭环 |

### 1.3 明确不做

- 不在电视上做视频软解 / 转码（4K 软解不现实，APK 也不该塞 ffmpeg 视频链路）。
- 不申请 `MANAGE_EXTERNAL_STORAGE`；本机文件只走 SAF 授权目录。
- 不做删除、重命名、移动、编辑；电视是消费端，写入只发生在「续看进度 / 收藏 / 忽略 / 手动匹配」。
- 不做公网 SMB 直连；远程观影走主机桥接，不把 NAS 暴露到公网。
- 不做弹窗式交互；所有详情、匹配、来源管理都用页面或当前页分栏。

### 1.4 本轮范围：先只做「接入」

2026-12-09 决定把第一阶段收窄为「接入闭环」，不把扫描、刮削、海报墙一起铺：

- 空库第一次进入，用户看到的应该是「把片子接进来」，而不是空海报墙或占位文案。
- 接入是外部不确定性最高的一段：SMB 权限、WebDAV 自签、网盘风控、115 设备绑定，任何一个都可能推翻假设；先用最小页面把每条链路验证通。
- 「接入」必须包含目录浏览与试播，否则无法证明真的接上了；但可以不做命名解析、匹配与片库。
- 片库化（扫描 / 刮削 / 海报墙 / 详情）整体后移到 P1，能力目标不变，只改顺序。

这样第一阶段交付的是一个「能连、能看、能播、能管」的接入层，第二阶段再接上「认片」。

---

## 2. 总体架构

```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 980 520" width="100%" role="img" aria-label="本地影院总体架构">
  <defs>
    <linearGradient id="bg2" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#0f172a"/><stop offset="1" stop-color="#0a0f1c"/>
    </linearGradient>
    <linearGradient id="src" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#0e7490"/><stop offset="1" stop-color="#0891b2"/>
    </linearGradient>
    <linearGradient id="core" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#6d28d9"/><stop offset="1" stop-color="#8b5cf6"/>
    </linearGradient>
    <linearGradient id="ui" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#b45309"/><stop offset="1" stop-color="#f59e0b"/>
    </linearGradient>
  </defs>
  <rect width="980" height="520" rx="16" fill="url(#bg2)"/>

  <text x="24" y="34" fill="#f3f4f6" font-size="15" font-family="system-ui" font-weight="600">L1 接入层（统一虚拟文件系统）</text>
  <rect x="24" y="50" width="210" height="54" rx="9" fill="url(#src)" opacity="0.28" stroke="#22d3ee"/>
  <text x="42" y="72" fill="#cffafe" font-size="12.5" font-family="system-ui">SMB2/3（smbj）</text>
  <text x="42" y="90" fill="#a5f3fc" font-size="11" font-family="system-ui">已有 SmbDataSource</text>
  <rect x="250" y="50" width="180" height="54" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="268" y="72" fill="#e5e7eb" font-size="12.5" font-family="system-ui">WebDAV</text>
  <text x="268" y="90" fill="#9ca3af" font-size="11" font-family="system-ui">PROPFIND + Range</text>
  <rect x="446" y="50" width="180" height="54" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="464" y="72" fill="#e5e7eb" font-size="12.5" font-family="system-ui">USB / 本机（SAF）</text>
  <text x="464" y="90" fill="#9ca3af" font-size="11" font-family="system-ui">DocumentFile / content://</text>
  <rect x="642" y="50" width="150" height="54" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="660" y="72" fill="#e5e7eb" font-size="12.5" font-family="system-ui">主机片库</text>
  <text x="660" y="90" fill="#9ca3af" font-size="11" font-family="system-ui">/v1/query + /v1/video</text>
  <rect x="808" y="50" width="148" height="54" rx="9" fill="#0e7490" opacity="0.22" stroke="#22d3ee"/>
  <text x="826" y="72" fill="#cffafe" font-size="12.5" font-family="system-ui">网盘扫码</text>
  <text x="826" y="90" fill="#a5f3fc" font-size="11" font-family="system-ui">阿里 / 夸克 / 115 / 百度</text>

  <text x="24" y="146" fill="#f3f4f6" font-size="15" font-family="system-ui" font-weight="600">L2 索引与识别</text>
  <rect x="24" y="162" width="220" height="76" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="42" y="184" fill="#e5e7eb" font-size="12.5" font-family="system-ui">扫描器</text>
  <text x="42" y="202" fill="#9ca3af" font-size="11" font-family="system-ui">增量 · 断点续扫 · 排除目录</text>
  <text x="42" y="220" fill="#9ca3af" font-size="11" font-family="system-ui">播放时暂停 · 2 并发</text>

  <rect x="260" y="162" width="220" height="76" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="278" y="184" fill="#e5e7eb" font-size="12.5" font-family="system-ui">命名解析</text>
  <text x="278" y="202" fill="#9ca3af" font-size="11" font-family="system-ui">SxxExx · 第 N 集 · 季 · 年份</text>
  <text x="278" y="220" fill="#9ca3af" font-size="11" font-family="system-ui">中英混排 · 发行标签剥离</text>

  <rect x="496" y="162" width="220" height="76" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="514" y="184" fill="#e5e7eb" font-size="12.5" font-family="system-ui">NFO 优先</text>
  <text x="514" y="202" fill="#9ca3af" font-size="11" font-family="system-ui">movie.nfo / tvshow.nfo</text>
  <text x="514" y="220" fill="#9ca3af" font-size="11" font-family="system-ui">有 tmdbid 直接取详情</text>

  <rect x="732" y="162" width="224" height="76" rx="9" fill="url(#core)" opacity="0.26" stroke="#a78bfa"/>
  <text x="750" y="184" fill="#ede9fe" font-size="12.5" font-family="system-ui">公用搜刮</text>
  <text x="750" y="202" fill="#ddd6fe" font-size="11" font-family="system-ui">TMDB / 豆瓣 / 补充源</text>
  <text x="750" y="220" fill="#c4b5fd" font-size="11" font-family="system-ui">同名复用在线影院匹配</text>

  <text x="24" y="274" fill="#f3f4f6" font-size="15" font-family="system-ui" font-weight="600">L3 本地索引库（SQLite，单库多表）</text>
  <rect x="24" y="290" width="932" height="46" rx="9" fill="#0b1220" stroke="#334155"/>
  <text x="44" y="318" fill="#cbd5e1" font-size="12" font-family="system-ui">local_source · local_file · local_entry · local_series · local_progress · local_kv</text>

  <text x="24" y="372" fill="#f3f4f6" font-size="15" font-family="system-ui" font-weight="600">L4 展示层（10-foot，复用在线影院组件）</text>
  <rect x="24" y="388" width="240" height="52" rx="9" fill="url(#ui)" opacity="0.24" stroke="#fbbf24"/>
  <text x="42" y="410" fill="#fde68a" font-size="12.5" font-family="system-ui">首页：继续看 + 最近入库</text>
  <text x="42" y="428" fill="#fcd34d" font-size="11" font-family="system-ui">类型 / 合集 / 4K / 未识别</text>
  <rect x="280" y="388" width="240" height="52" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="298" y="410" fill="#e5e7eb" font-size="12.5" font-family="system-ui">海报墙 + 筛选抽屉</text>
  <text x="298" y="428" fill="#9ca3af" font-size="11" font-family="system-ui">规格 / 来源 / 观看状态</text>
  <rect x="536" y="388" width="200" height="52" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="554" y="410" fill="#e5e7eb" font-size="12.5" font-family="system-ui">详情页</text>
  <text x="554" y="428" fill="#9ca3af" font-size="11" font-family="system-ui">播放 / 选集 / 换版本</text>
  <rect x="752" y="388" width="204" height="52" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="770" y="410" fill="#e5e7eb" font-size="12.5" font-family="system-ui">搜索 / 手动匹配</text>
  <text x="770" y="428" fill="#9ca3af" font-size="11" font-family="system-ui">T9 · 拼音 · 语音</text>

  <rect x="24" y="462" width="932" height="38" rx="9" fill="#0f766e" opacity="0.22" stroke="#2dd4bf"/>
  <text x="44" y="486" fill="#ccfbf1" font-size="12" font-family="system-ui">L5 播放：TvPlayer（Media3）→ 能力探测 → 直通 / 解码 5.1·7.1 / 降混 → HDMI eARC / 电视扬声器</text>
</svg>
```

### 2.1 为什么不用「Mac 主机出片」

- 主机目前只提供图库接口（`/v1/query`、`/v1/video` 等），没有影院索引、没有刮削、没有转码接口。
- 把电视变成纯客户端会让「Mac 关机就什么都看不了」，与离线优先原则冲突。
- 因此：**电视端自己扫描、自己刮削、自己播；网盘也直接在电视上扫码登录；主机只作为可选来源和后续转码兜底。**

### 2.2 模块划分

```text
Luma.Android/tv/src/main/kotlin/ai/luma/android/tv/local/
├─ LocalModels.kt          来源 / 文件 / 条目 / 剧集 / 进度 / 播放决策
├─ LocalVfs.kt             统一接口：list / stat / open / read / streamURL
├─ SmbVfs.kt               包装现有 SmbAccess（TvSmb.kt）
├─ WebDavVfs.kt            PROPFIND + Range
├─ SafVfs.kt               SAF 目录树
├─ CloudVfs.kt             阿里 / 夸克 / 115 / 百度：分页列目录 + 取流
├─ HostVfs.kt              主机 /v1 片库（可选来源）
├─ LocalSourceStore.kt     来源落盘（凭据加密引用）
├─ LocalAccessWizard.kt    首次接入向导（四类来源，P0）
├─ LocalSourceDrawer.kt    源面板（网盘 / 网络存储 / 本机 / 主机 四组，P0）
├─ LocalBrowser.kt         目录浏览 / 选目录 / 试播（P0）
├─ LocalScanner.kt         全量 / 增量 / 单目录扫描，断点续扫（P1）
├─ LocalNameParser.kt      文件名 + 目录链解析（P1）
├─ LocalNfo.kt             NFO 读取（P1）
├─ LocalMatcher.kt         复用 TvTitleMatch / TvEpisodeCheck（P1）
├─ LocalArtwork.kt         本地图优先 + 远程图落盘 + 缓存（P1）
├─ LocalLibraryStore.kt    SQLite 索引与查询（P1）
├─ LocalPlaybackPlan.kt    直读 / 不支持判定 / 音轨字幕 / HDR
├─ LocalCinemaHome.kt      首页栏目编排（纯计算，P1）
├─ LocalCinemaShelf.kt     海报墙 + 筛选（P1）
├─ LocalCinemaDetail.kt    详情（复用在线影院区块，P1）
└─ LocalCinemaSettings.kt  来源 / 扫描 / 刮削 / 播放设置
```

原则：
1. **VFS 只做文件语义**，不知道海报与刮削；扫描器只产 `LocalFile`。
2. **匹配器不认识 UI**，输入是 `ScrapeTarget`，输出是 `MatchResult`，在线影院与本地影院共用。
3. **播放决策是纯函数**：输入文件探测 + 设备能力，输出可播放 / 原因 / 音频模式；UI 只读结果。

---

## 3. 接入能力

### 3.1 来源类型与优先级

| 来源 | 协议 / 实现 | 凭据 | 浏览 | 播放 | 扫描 | 阶段 |
|---|---|---|---|---|---|---|
| SMB | SMB2/3，`smbj 0.13.0`；已有 `SmbDataSource` | 用户名 / 密码 / 域（可选）/ 端口 | 列共享、列目录 | Media3 自定义 `DataSource`，Range 读 | 支持 | P0 |
| WebDAV | HTTP `PROPFIND` Depth 1 + `Range` | Basic / Digest；HTTPS 可自签 | 列目录 | `DefaultHttpDataSource` + headers | 支持 | P1 |
| USB / 本机 | SAF `ACTION_OPEN_DOCUMENT_TREE` + 持久授权 | 无（系统授权） | `DocumentFile` / `DocumentsContract` | `content://` 直读 | 支持 | P1 |
| 主机片库 | `/v1/query?scope=videos` + `/v1/video` | 配对令牌 | 分页列表 | 主机 Range | 只读索引 | P1 |
| 网盘 | 四家都走手机扫码（百度走 passport 扫码换 BDUSS） | 扫码换 refresh_token / Cookie | 分页列目录 | 各家直链 + 每源 headers | 支持（分页 + 限速） | 阿里 / 夸克 / 115 / 百度 已接入 |
| DLNA / UPnP | 可选 | 无 | SSDP + ContentDirectory | HTTP | 支持 | P3 |

选择理由：
- SMB 是 NAS 的事实标准，且代码已经写好（`TvSmb.kt` 550 行、`SmbDataSource` 可直接给 Media3）；先把它接线，投入最小、收益最大。
- WebDAV 覆盖群晖 / 威联通 / Alist / 坚果云，协议简单，不需要额外原生库。
- SAF 覆盖 U 盘与移动硬盘，不需要存储权限，符合电视端权限最小化。
- 网盘放 P2：四家授权方式各异，TV 端扫码授权体验差；更合理的是复用 Mac 已有的网盘客户端，通过主机桥接。
- DLNA 放 P3：多数电视自带，重复造轮子收益低。

### 3.2 SMB 接入细节

现有 `TvSmb.kt` 已经具备：
- `SmbAccess`：连接、认证、列目录、打开文件、关闭；
- `SmbDataSource`：把 `DiskShare.openFile` 包装成 Media3 `DataSource`，支持 `open / read / close`；
- `SmbDataSourceFactory`：按 Uri 建数据源；
- 超时：连接 15s、读 30s。

要补的部分：
1. **共享枚举**：`SMBClient.connect(host).session.share` 之后列共享名；没有权限的共享要跳过而不是整次失败。
2. **路径编码**：SMB 路径用 `/` 分隔，中文 / 空格 / `#` 要统一转义；不要用 `URLEncoder` 把 `/` 也编码掉。
3. **读放大**：Media3 会按小块读，SMB 每次往返有固定开销；`SmbDataSource.read` 内部按 1–4 MB 预读并缓存一段，避免 64KB 级往返。
4. **断线重连**：`SmbAccess` 检测到 `TransportException` / `SMBApiException` 时重建连接一次；播放中重连成功则从当前位置继续，失败则交给播放器错误态。
5. **并发**：一个来源最多 2 条连接（扫描 1 条 + 播放 1 条），避免把 NAS 连接数打满。
6. **凭据**：不落明文；见 §9。

### 3.3 WebDAV 接入细节

- `PROPFIND` Depth 1，解析 `d:response/d:href`、`getcontentlength`、`getlastmodified`、`resourcetype/collection`。
- 认证：Basic（`Authorization: Basic`）；Digest 仅在服务器强制时实现，P1 先做 Basic + 明确提示。
- HTTPS：默认校验证书；用户勾选「信任自签」后允许，但必须显示指纹，不做全局 `trustAll`。
- 播放：`DefaultHttpDataSource.Factory().setDefaultRequestProperties(headers)`，Range 由 Media3 自动发。
- 大小写与编码：WebDAV 的 href 是 URL 编码的，解析后要 decode 一次；中文路径不要二次编码。

### 3.4 USB / 本机（SAF）

- `ACTION_OPEN_DOCUMENT_TREE` 选目录，`takePersistableUriPermission` 持久化。
- 遍历优先用 `DocumentsContract.buildChildDocumentsUriUsingTree` + `ContentResolver.query`（一次拿一批），不要 `DocumentFile.listFiles()` 递归（慢）。
- 播放用 `content://` URI，Media3 `DefaultDataSource` 自带 `ContentDataSource`。
- 拔盘 / 权限失效：捕获 `SecurityException`，把来源标为「需要重新授权」，不要整库清空。

### 3.5 主机片库（可选）

- 只用 `/v1/query?scope=videos` 取视频分页，详情用 `/v1/asset/detail`，播放用 `/v1/video`（Range）。
- 主机没有影院刮削，所以这条来源默认命名为「主机片库（无刮削）」，本地仍可再刮一次。
- 主机不可达时不影响其它来源；不阻塞启动。

### 3.6 网盘扫码登录（TV 端直接做）

Mac 已经把「生成二维码 → 轮询 → 确认 → 落凭据」做成统一状态机：`Sources/LumaContentCore/Access/QRLogin.swift` 的 `runQRLogin`，三个扫码 Provider 在 `Sources/LumaSourceKit/Cloud/`。TV 端直接移植这套状态机与 Provider，不新设计协议，也不把网盘留给主机桥接。

#### 3.6.1 四家网盘的真实授权方式

| 网盘 | Mac 现状 | TV 方案 | 拿到的凭据 | 备注 |
|---|---|---|---|---|
| 阿里云盘 | 扫码（`AliyunQRLogin`）或粘贴令牌 | 扫码 | refresh_token + access_token | 网页登录令牌，续期必须带网页端公开 client_id；refresh_token 会轮换，必须写回 |
| 夸克 | 扫码（`QuarkQRLogin`）或 Cookie 粘贴 | 扫码 | Cookie | 扫码后用 service_ticket 换 Cookie |
| 115 | 扫码（`Pan115QRLogin`）或 Cookie 粘贴 | 扫码，绑定 `tv` 端 | Cookie（UID / CID / SEID / KID） | 绑定 tv 不会挤掉手机 / 网页登录 |
| 百度网盘 | 官方 OAuth（要 AppKey / SecretKey / AppID，浏览器授权 + 本机回环回调） | passport 扫码换 BDUSS（不需要 AppKey）；有应用凭证时才走 OAuth | BDUSS / STOKEN Cookie + bdstoken | **Mac 上没有百度扫码实现**；TV 端补的是 passport 的 `getqrcode` + `channel/unicast`，实测可用 |

结论：四家都能在 TV 上做纯扫码，不要求用户输入账号密码，也不需要内置任何应用密钥；百度的 OAuth 路径保留给后续「有凭证时更稳」的场景。

#### 3.6.2 统一状态机（移植 `runQRLogin`）

| 阶段 | 界面 | 行为 |
|---|---|---|
| Loading | 「正在生成登录二维码」 | 请求生成接口 |
| Waiting | 显示二维码 + 倒计时 | 按策略轮询 |
| Scanned | 「已扫码，请在手机上确认」 | 继续轮询 |
| Confirming | 「已确认，正在获取凭据」 | 换取并保存 token / cookie |
| Success | 「登录成功」+ 账号名 | 进入「选择要接入的目录」 |
| Expired | 「二维码已过期」 | 停留片刻后自动换一张 |
| Failed | 具体原因 | 重试 / 改用手机配置页粘贴 |

统一参数（与 Mac 对齐）：

| 参数 | 阿里 | 夸克 | 115 |
|---|---|---|---|
| 轮询间隔 | 1.6s | 1.6s | 1.8s |
| 二维码有效期 | 约 120s（服务端给时长则取 60–300s） | 约 120s | 约 120s |
| 已确认但无凭据 | 最多再问 6 次 | 无此状态 | 无此状态 |
| 连续轮询失败 | 1 次即失败 | 1 次即失败 | 3 次才失败 |
| 过期处理 | 自动换新码 | 自动换新码 | 自动换新码 |

实现要求：
- 离开页面立即取消轮询，不允许后台继续打接口。
- 同一网盘同一时间只允许一个登录会话（single-flight）。
- 轮询失败与「等待扫码」分开处理，网络抖动不能直接判成失败。
- 全程页面化，不用弹窗。

#### 3.6.3 Provider 对照

| 项 | 阿里云盘 | 夸克 | 115 |
|---|---|---|---|
| 生成 | `GET passport.aliyundrive.com/newlogin/qrcode/generate.do` | `GET uop.quark.cn/cas/ajax/getTokenForQrcodeLogin` | `GET qrcodeapi.115.com/api/1.0/web/1.0/token/` |
| 二维码内容 | 响应 `data.codeContent` | `https://su.quark.cn/4_eMHBJ?token=…` | 响应 `data.qrcode` |
| 轮询 | `POST /newlogin/qrcode/query.do`（必须 POST 表单，GET 会直接 EXPIRED） | `GET /cas/ajax/getServiceTicketByQrcodeToken` | `GET /get/status/` |
| 状态码 | NEW / SCANED / CONFIRMED / EXPIRED / CANCELED | 2000000 确认；50004001 等待 | 0 未扫 / 1 已扫 / 2 已登录 / -1 过期 / -2 取消 |
| 换取凭据 | 从 CONFIRMED 响应里取 refresh_token / access_token | `pan.quark.cn/account/info?st=…` 取 Set-Cookie | `POST passportapi.115.com/app/1.0/{app}/1.0/login/qrcode/` 取 `data.cookie` |
| 绑定端 | 无需 | 无需 | `app=tv`；不要用 web / 手机端，避免把已登录设备挤下线 |
| 请求头 | UA + `Referer: https://www.aliyundrive.com/` + Origin | UA + `Referer: https://pan.quark.cn` | UA + `Referer: https://115.com` |

百度 OAuth：
- 授权页：`openapi.baidu.com/oauth/2.0/authorize`，`response_type=code`，`scope=basic,netdisk`。
- TV 端跑一个一次性局域网回调服务（可复用扫码配置页的服务器），`redirect_uri` 指向 `http://<TV 局域网 IP>:<端口>/oauth/baidu`。
- 用户用手机扫二维码打开授权页，登录后回调落到电视；电视用 `code` 换 token。
- 没有应用凭证时，不硬编码 secret：改为二维码打开手机配置页，粘贴浏览器 Cookie / access_token。

#### 3.6.4 电视端交互

```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 960 220" width="100%" role="img" aria-label="电视端网盘扫码登录流程">
  <defs>
    <linearGradient id="qbg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#0f172a"/><stop offset="1" stop-color="#0a0f1c"/>
    </linearGradient>
    <linearGradient id="q1" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#0e7490"/><stop offset="1" stop-color="#06b6d4"/>
    </linearGradient>
    <marker id="qarrow" viewBox="0 0 8 8" refX="7" refY="4" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
      <path d="M0 0 L8 4 L0 8 z" fill="#64748b"/>
    </marker>
  </defs>
  <rect width="960" height="220" rx="14" fill="url(#qbg)"/>
  <g font-family="system-ui" stroke="#475569" stroke-width="1.4" fill="none" marker-end="url(#qarrow)">
    <path d="M262 100 H360"/>
    <path d="M602 100 H700"/>
  </g>
  <g font-family="system-ui">
    <rect x="40" y="40" width="222" height="120" rx="10" fill="url(#q1)" opacity="0.22" stroke="#22d3ee"/>
    <text x="60" y="68" fill="#cffafe" font-size="13">电视：生成二维码</text>
    <text x="60" y="90" fill="#a5f3fc" font-size="11">阿里 / 夸克 / 115 / 百度</text>
    <text x="60" y="110" fill="#a5f3fc" font-size="11">120 秒有效 · 过期自动换码</text>
    <text x="60" y="132" fill="#67e8f9" font-size="11">不弹窗，整页展示</text>

    <rect x="360" y="40" width="242" height="120" rx="10" fill="#1f2937" stroke="#374151"/>
    <text x="380" y="68" fill="#e5e7eb" font-size="13">手机：扫一扫并确认</text>
    <text x="380" y="90" fill="#9ca3af" font-size="11">用对应网盘 App 扫码</text>
    <text x="380" y="110" fill="#9ca3af" font-size="11">电视切到「已扫码」</text>
    <text x="380" y="132" fill="#9ca3af" font-size="11">确认后自动回调</text>

    <rect x="700" y="40" width="220" height="120" rx="10" fill="#0f766e" opacity="0.2" stroke="#2dd4bf"/>
    <text x="720" y="68" fill="#ccfbf1" font-size="13">电视：保存凭据</text>
    <text x="720" y="90" fill="#99f6e4" font-size="11">Keystore 加密落盘</text>
    <text x="720" y="110" fill="#99f6e4" font-size="11">立即写回轮换 token</text>
    <text x="720" y="132" fill="#5eead4" font-size="11">进入选盘 / 选目录</text>

    <rect x="40" y="176" width="880" height="30" rx="8" fill="#0b1220" stroke="#334155"/>
    <text x="60" y="196" fill="#94a3b8" font-size="11.5">离开页面立即取消轮询；同一网盘只允许一个登录会话；四家都是手机扫码，百度用 passport 换 BDUSS。</text>
  </g>
</svg>
```

- 整页展示，不做弹窗：左侧二维码（建议 520dp），右侧品牌、状态文案、倒计时、操作提示。
- 手机扫码后电视立即从「等待」切到「已扫码」，再切「正在获取凭据」，不允许停在旧画面。
- 成功后：阿里云盘先列「默认盘 / 资源库 / 备份盘」让用户选盘与目录；夸克 / 115 / 百度直接选目录。
- 目录选择复用同一套双栏浏览：左列目录树，右列当前层；OK 进入，长按「接入此目录」。
- 失败态给出「重新生成二维码 / 改用手机粘贴」两个出口，不把用户困在页面里。
- 二维码过期时保留 1 秒提示再自动换码，避免画面无提示地闪一下。

#### 3.6.5 凭据与续期

| 项 | 做法 |
|---|---|
| 存储 | Android Keystore 生成 AES-GCM 主密钥；token / cookie 加密后写 `EncryptedSharedPreferences`；索引库只存凭据引用 |
| 阿里续期 | 每次 `refresh_token` 续期都可能返回新的 refresh_token，必须立刻写回；续期 single-flight，避免并发把 token 轮换坏 |
| 夸克 / 115 | Cookie 过期或 401 / 403 时标记「需要重新授权」，不无限重试 |
| 百度 | access_token 过期用 refresh_token 续期；refresh_token 失效则重新授权 |
| 日志 | 不打印 token、cookie、完整直链；只打印来源 id 与错误码 |
| 退出登录 | 清凭据 + 标来源停用；索引保留 30 天，重新授权后可直接复用 |

#### 3.6.6 取流与播放

| 网盘 | 列目录 | 取播放地址 | 播放请求头 |
|---|---|---|---|
| 阿里云盘 | `POST /adrive/v3/file/list` | `POST /v2/file/get_download_url`；预览可走 `/v2/file/get_video_preview_play_info` | UA + Referer + `x-canary` 客户端标识（按现有网页接口口径） |
| 夸克 | `GET /1/clouddrive/file/sort` | `POST /1/clouddrive/file/v2/play/project`（视频）/ `POST /1/clouddrive/file/download` | Cookie + UA + Referer |
| 115 | `GET webapi.115.com/files` | `POST proapi.115.com/app/chrome/downurl`（表单 data 需要 115 编码），按 pickcode 取 | Cookie + 专用 UA |
| 百度 | `GET pan.baidu.com/api/list`（Cookie + bdstoken） | `GET pan.baidu.com/api/filemetas?dlink=1` | Cookie + `User-Agent: pan.baidu.com` |

共同规则：
- 直链短时效，不落库；每次播放 / 续播重新解析。
- 403 / 401 先续期再重试一次，仍失败就提示「重新授权」，不循环。
- 播放器用 `DefaultHttpDataSource` 带 headers；直链是 HLS 时按 HLS 处理。
- 网盘视频可能被转码成 HLS / 低码率预览，详情页要标「网盘转码流」还是「原片直链」。

#### 3.6.7 CloudVfs 与扫描

网盘不是文件系统路径，`LocalVfs` 需要一层 `CloudVfs`：

```kotlin
interface LocalVfs {
    suspend fun list(remoteID: String, page: Int): List<VfsEntry>
    suspend fun stat(remoteID: String): VfsStat
    suspend fun streamURL(remoteID: String): VfsStream   // 直链 + headers + 是否 HLS
}
```

- 索引里存 `remoteID`（阿里 file_id / 夸克 fid / 115 pickcode / 百度 fs_id），不存直链。
- 扫描按分页拉目录（各接口页大小不同，常见 100–1000 条/页）；百度在 Mac 实现里单目录最多翻 5000 条，TV 端按同样口径分页。
- 限速：阿里列目录相邻请求至少 200ms（Mac 现状），TV 端保守取 250ms；遇 429（BlockException）指数退避。夸克 / 115 同样按错误码退避。扫描遇到连续 429 就暂停，不硬冲。
- 不下载整片做探测：优先用列表里的 size / 修改时间 / 文件名；时长与编码在打开详情或首次播放时惰性探测。
- 缩略图用各家 thumbnail 接口（或列表里的缩略图字段），落本地缓存，不把原图拉下来。
- 增量：按目录 `modified_at` + 子项签名判断，避免每次全量翻页。

#### 3.6.8 与主机的取舍

- 直连为主：Mac 关机也能看，符合离线优先。
- 主机只作为「备用授权源」：如果后续主机暴露网盘 token / 直链（当前 `/v1` 没有），电视可以在扫码失败时借用；不把它当唯一路径。
- 不在 TV 内置任何 client_secret；百度这类需要应用凭证的，走用户自己填或 Cookie 方案。

---

## 4. 扫描、解析与索引

### 4.1 扫描流程

```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 960 300" width="100%" role="img" aria-label="扫描与刮削流水线">
  <defs>
    <linearGradient id="sbg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#0f172a"/><stop offset="1" stop-color="#0a0f1c"/>
    </linearGradient>
    <linearGradient id="s1" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#0e7490"/><stop offset="1" stop-color="#06b6d4"/>
    </linearGradient>
    <marker id="sarrow" viewBox="0 0 8 8" refX="7" refY="4" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
      <path d="M0 0 L8 4 L0 8 z" fill="#64748b"/>
    </marker>
  </defs>
  <rect width="960" height="300" rx="14" fill="url(#sbg)"/>
  <g stroke="#475569" stroke-width="1.4" fill="none" marker-end="url(#sarrow)">
    <path d="M188 59 H206"/>
    <path d="M376 59 H394"/>
    <path d="M564 59 H582"/>
    <path d="M752 59 H770"/>
    <path d="M376 157 H394"/>
    <path d="M564 157 H582"/>
    <path d="M752 157 H770"/>
    <path d="M856 88 V110 H292 V126"/>
  </g>
  <g font-family="system-ui">
    <rect x="20" y="30" width="168" height="58" rx="9" fill="url(#s1)" opacity="0.26" stroke="#22d3ee"/>
    <text x="38" y="54" fill="#cffafe" font-size="12.5">1 枚举目录</text>
    <text x="38" y="72" fill="#a5f3fc" font-size="11">深度 / 排除 / 断点</text>

    <rect x="208" y="30" width="168" height="58" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="226" y="54" fill="#e5e7eb" font-size="12.5">2 识别视频</text>
    <text x="226" y="72" fill="#9ca3af" font-size="11">扩展名 / 时长 / 大小</text>

    <rect x="396" y="30" width="168" height="58" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="414" y="54" fill="#e5e7eb" font-size="12.5">3 探测元数据</text>
    <text x="414" y="72" fill="#9ca3af" font-size="11">时长 / 宽高 / 编码</text>

    <rect x="584" y="30" width="168" height="58" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="602" y="54" fill="#e5e7eb" font-size="12.5">4 解析文件名</text>
    <text x="602" y="72" fill="#9ca3af" font-size="11">片名 / 年份 / 季 / 集</text>

    <rect x="772" y="30" width="168" height="58" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="790" y="54" fill="#e5e7eb" font-size="12.5">5 先写索引</text>
    <text x="790" y="72" fill="#9ca3af" font-size="11">未识别也能先出现</text>

    <rect x="208" y="128" width="168" height="58" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="226" y="152" fill="#e5e7eb" font-size="12.5">6 读 NFO</text>
    <text x="226" y="170" fill="#9ca3af" font-size="11">有 tmdbid 直接取</text>

    <rect x="396" y="128" width="168" height="58" rx="9" fill="#6d28d9" opacity="0.24" stroke="#a78bfa"/>
    <text x="414" y="152" fill="#ede9fe" font-size="12.5">7 匹配</text>
    <text x="414" y="170" fill="#c4b5fd" font-size="11">TMDB / 豆瓣 / 补充源</text>

    <rect x="584" y="128" width="168" height="58" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="602" y="152" fill="#e5e7eb" font-size="12.5">8 下载图片</text>
    <text x="602" y="170" fill="#9ca3af" font-size="11">海报 / 背景 / 演职员</text>

    <rect x="772" y="128" width="168" height="58" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="790" y="152" fill="#e5e7eb" font-size="12.5">9 更新条目</text>
    <text x="790" y="170" fill="#9ca3af" font-size="11">流式刷新海报墙</text>

    <rect x="20" y="226" width="920" height="48" rx="9" fill="#0b1220" stroke="#334155"/>
    <text x="40" y="255" fill="#cbd5e1" font-size="12">任何一步失败都不阻塞整次扫描；第 5 步保证「先能看见」，第 7–9 步后台补全，失败进「未识别」而不是消失。</text>
  </g>
</svg>
```

### 4.2 枚举与过滤

| 规则 | 值 |
|---|---|
| 视频扩展名 | mkv / mp4 / m4v / mov / ts / m2ts / mts / webm / avi / wmv / flv / rmvb；iso 单独识别为光盘条目，不混进普通视频（能否播由 §5 判定） |
| 默认深度 | 4 层（可调到 8） |
| 排除目录 | `@eaDir`、`.Trash`、`#recycle`、`$RECYCLE.BIN`、`System Volume Information`、`lost+found`、`.` 开头 |
| 样本过滤 | 文件名含 `sample` / `trailer` / `预告`；或时长 < 60 秒（探测成功时） |
| 蓝光 | `BDMV/STREAM/00000.m2ts` 折叠成盘根，避免一碟几十个片段入库 |
| 去重 | 同一来源同一路径唯一；不同来源同路径视为不同版本 |
| 忽略 | 用户可「从库中移除」；忽略清单按来源保存，不删文件 |

### 4.3 命名解析（移植 Mac `CinemaScraper.parse`）

按以下顺序执行，命中即截断：

1. 去扩展名，`.` `_` `　` 统一成空格。
2. 剧集标记：
   - `S01E02`、`S01E02-E03`、`S01E02E03`、`S01E02-03`
   - `1x02`
   - `EP02`、`E02-E03`、`E02-03`
   - `第 2 集` / `第 2 话`
3. 季标记：`S01`、`Season 1`、`第一季`；文件名没有时用目录里的 `Season 02` / `第二季` 补。
4. 纯数字文件名（`03.mkv`）：只有在剧集目录（含季标记或已识别为剧集）时才当集号。
5. 年份：标题里最后一个 `19xx / 20xx` 优先，其次目录名。
6. 清洗：
   - 分辨率：`4K / 2160P / 1080P / 720P / UHD / 8K`
   - 来源：`WEB-DL / WEBRip / BluRay / BDRip / HDTV / REMUX`
   - 编码：`x264 / x265 / H.264 / H.265 / HEVC / AV1`
   - 音频：`AAC / AC3 / DDP / DTS / DTS-HD / TrueHD / Atmos`
   - 语言与版本：`国语 / 粤语 / 中字 / 双语 / 高清 / 蓝光 / 未删减 / 导演剪辑版 / TV版`
   - 更新进度：`更新至 N 集 / 全 N 集 / 共 N 集`
   - 压制组：`[Group]`、`-GROUP`
7. 中英混排：主名取中文，英文名留作备选检索词。
8. 目录链参与识别：`剧名 (2024)/Season 01/xxx.mkv` → 剧名、季、年份。

### 4.4 NFO

- 支持 `movie.nfo`、`tvshow.nfo`、`season.nfo`、`<视频名>.nfo`（电影或单集）。
- 读取字段：`title / originaltitle / year / season / episode / tmdbid / imdbid / plot / runtime / rating / genre / poster / fanart`。
- 有 `tmdbid` 时直接 `TMDB /movie|tv/{id}` 取详情，跳过搜索与打分，匹配置信度记为高。
- NFO 里的本地图片路径（`poster.jpg`、`fanart.jpg`）优先于远程图。
- 写入 NFO 放 P2（电视是只读消费端，写文件需要额外权限与冲突处理）。

### 4.5 探测

- 优先 `MediaMetadataRetriever`（API 26 可用）取时长、宽高、旋转、MIME；失败再试 `MediaExtractor` 读轨道。
- 只读头部，不读全片；SMB 上尤其重要。
- 探测失败不丢弃文件：时长记 0、宽高记 0，仍入库，详情页标注「元数据缺失」。
- 编码 / 声道：`MediaExtractor` 的 `MediaFormat` 取 `mime`、`channel-count`、`sample-rate`；取不到就留给播放时的 `Tracks` 信息回填。

### 4.6 索引库

用 Android 框架 `SQLiteOpenHelper`（不引 Room / KSP，避免给 TV 模块加注解处理器）：

```sql
CREATE TABLE local_source (
  id TEXT PRIMARY KEY, kind TEXT NOT NULL, name TEXT NOT NULL,
  host TEXT, share TEXT, root TEXT, extra TEXT,
  user_ref TEXT, pass_ref TEXT,
  enabled INTEGER NOT NULL DEFAULT 1,
  last_scan_at INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE local_file (
  id TEXT PRIMARY KEY, source_id TEXT NOT NULL,
  path TEXT NOT NULL, name TEXT NOT NULL, parent TEXT NOT NULL,
  size INTEGER NOT NULL, mtime INTEGER NOT NULL,
  duration_ms INTEGER, width INTEGER, height INTEGER,
  vcodec TEXT, acodec TEXT, channels INTEGER, container TEXT,
  is_disc INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  UNIQUE(source_id, path)
);
CREATE INDEX idx_file_parent ON local_file(source_id, parent);

CREATE TABLE local_entry (
  id TEXT PRIMARY KEY, file_id TEXT NOT NULL,
  kind TEXT NOT NULL, title TEXT NOT NULL, title_key TEXT NOT NULL,
  original_title TEXT, year INTEGER, season INTEGER,
  episode INTEGER, episode_end INTEGER,
  tmdb_id INTEGER, douban_id TEXT,
  matched INTEGER NOT NULL DEFAULT 0, confidence TEXT,
  provider TEXT, poster TEXT, backdrop TEXT,
  overview TEXT, rating REAL, runtime INTEGER,
  genres TEXT, certification TEXT,
  locked INTEGER NOT NULL DEFAULT 0,
  ignored INTEGER NOT NULL DEFAULT 0,
  scraped_at INTEGER NOT NULL DEFAULT 0,
  UNIQUE(file_id)
);
CREATE INDEX idx_entry_title ON local_entry(title_key);
CREATE INDEX idx_entry_tmdb ON local_entry(tmdb_id);

CREATE TABLE local_series (
  id TEXT PRIMARY KEY, title_key TEXT NOT NULL,
  title TEXT NOT NULL, year INTEGER, tmdb_id INTEGER,
  poster TEXT, backdrop TEXT,
  season_count INTEGER, episode_count INTEGER
);

CREATE TABLE local_progress (
  key TEXT PRIMARY KEY,
  position_ms INTEGER NOT NULL, duration_ms INTEGER NOT NULL,
  updated_at INTEGER NOT NULL, finished INTEGER NOT NULL DEFAULT 0
);
```

写入策略：
- 扫描按 200 条一批事务提交，避免每文件一次 fsync。
- WAL 模式；播放中不写大量数据。
- 删除来源时级联清 `local_file` / `local_entry` / `local_series`，`local_progress` 保留 30 天（用户可能重新挂载）。
- 数据库版本迁移只做加法，不删列。

### 4.7 增量与断点

- 每个目录记录 `last_scan_at` 与子项数量；文件按 `mtime + size` 判断是否变化。
- 扫描任务持久化 `source_id + 当前目录 + 进度`；应用被杀后下次从断点继续。
- 全量重扫只清「本次没再出现」的条目，不整库清空。
- 播放开始 → 扫描自动降为 0 并发并挂起；播放结束 30 秒后恢复。

---

## 5. 视频解码与播放能力

### 5.1 播放决策

```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 980 420" width="100%" role="img" aria-label="本地片源播放决策">
  <defs>
    <linearGradient id="pbg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#0f172a"/><stop offset="1" stop-color="#0a0f1c"/>
    </linearGradient>
    <linearGradient id="ok" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#047857"/><stop offset="1" stop-color="#10b981"/>
    </linearGradient>
    <linearGradient id="warn" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#b45309"/><stop offset="1" stop-color="#f59e0b"/>
    </linearGradient>
  </defs>
  <rect width="980" height="420" rx="16" fill="url(#pbg)"/>
  <g font-family="system-ui">
    <rect x="400" y="18" width="180" height="48" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="424" y="48" fill="#e5e7eb" font-size="13">打开本地片源</text>

    <path d="M490 66 V96" stroke="#475569" stroke-width="1.5" fill="none"/>
    <rect x="360" y="96" width="260" height="46" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="382" y="124" fill="#e5e7eb" font-size="12.5">容器 / 视频编码能硬解？</text>

    <path d="M360 119 H240 V170" stroke="#475569" stroke-width="1.5" fill="none"/>
    <path d="M620 119 H740 V170" stroke="#475569" stroke-width="1.5" fill="none"/>

    <rect x="120" y="170" width="240" height="62" rx="9" fill="url(#ok)" opacity="0.22" stroke="#34d399"/>
    <text x="140" y="194" fill="#d1fae5" font-size="12.5">音频决策</text>
    <text x="140" y="214" fill="#a7f3d0" font-size="11">直通 &gt; 解码 5.1/7.1 &gt; 降混 2.0</text>

    <rect x="620" y="170" width="240" height="62" rx="9" fill="url(#warn)" opacity="0.2" stroke="#fbbf24"/>
    <text x="640" y="194" fill="#fde68a" font-size="12.5">不支持直读</text>
    <text x="640" y="214" fill="#fcd34d" font-size="11">给出原因 + 可选主机转码</text>

    <path d="M240 232 V272" stroke="#475569" stroke-width="1.5" fill="none"/>
    <path d="M740 232 V272" stroke="#475569" stroke-width="1.5" fill="none"/>

    <rect x="120" y="272" width="240" height="58" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="140" y="296" fill="#e5e7eb" font-size="12.5">字幕</text>
    <text x="140" y="314" fill="#9ca3af" font-size="11">内嵌文本 → 同目录外挂 → 无</text>

    <rect x="620" y="272" width="240" height="58" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="640" y="296" fill="#e5e7eb" font-size="12.5">错误态</text>
    <text x="640" y="314" fill="#9ca3af" font-size="11">列出编码 / 容器 / 建议，不转圈</text>

    <rect x="200" y="356" width="580" height="44" rx="9" fill="#0b1220" stroke="#334155"/>
    <text x="222" y="383" fill="#cbd5e1" font-size="12">最终判定以设备 MediaCodecList 与 AudioTrack.isDirectPlaybackSupported 的实测结果为准，不写死机型清单。</text>
  </g>
</svg>
```

`LocalPlaybackPlan` 输出：

```kotlin
data class LocalPlayDecision(
    val playable: Boolean,
    val reason: String? = null,
    val videoMode: VideoMode,          // Direct / Unsupported
    val audioMode: AudioMode,          // Passthrough(codec) / Decode(channels) / Downmix
    val subtitle: SubtitlePlan,        // Embedded(trackId) / External(uri) / None
    val hdr: HdrKind,                  // SDR / HDR10 / HLG / DolbyVision
    val frameRate: Double?,            // 23.976 / 24 / 25 / 30 / 50 / 60
    val warnings: List<String>         // 「设备不支持杜比视界，将无法正确显示」
)
```

### 5.2 容器与编码支持面

> 这是设计口径，不是机型结论。最终以 `MediaCodecList` 与 `MediaExtractor` 探测为准。

| 维度 | 端侧直读 | 条件 / 降级 |
|---|---|---|
| 容器 MKV | 支持 | Media3 `MatroskaExtractor`；内嵌字幕 / 多音轨可读；章节不通过 Media3 暴露（需自解析，P2） |
| 容器 MP4 / MOV / M4V | 支持 | `Mp4Extractor` |
| 容器 TS / M2TS / MTS | 支持 | `TsExtractor`；蓝光 m2ts 当普通 TS 播，无菜单 |
| 容器 WebM | 支持 | VP8 / VP9 / Opus |
| 容器 FLV | 支持 | `FlvExtractor` |
| 容器 AVI / WMV / RMVB | 不支持 | Media3 无对应提取器；不承诺「装个解码器就能播」 |
| 视频 H.264 | 支持 | 硬解 |
| 视频 HEVC 8/10bit | 支持 | 硬解；4K 高码率看 SoC 与散热 |
| 视频 AV1 / VP9 | 视设备 | 有硬解才行；软解不接 |
| 视频 MPEG-2 / VC-1 / MPEG-4 Part 2 | 视设备 | 老片常见；设备不支持时走主机转码（P2） |
| 音频 AAC / MP3 / FLAC / Vorbis / Opus | 支持 | 解码为 PCM |
| 音频 AC3 / EAC3 | 支持 | 解码 5.1 PCM，或直通（见 §6） |
| 音频 DTS / DTS-HD / TrueHD | 依赖直通 | 平台一般不解码；不支持直通的设备需要 FFmpeg 音频扩展或主机转码 |
| 字幕 SRT / SSA / ASS / WebVTT / TTML | 支持 | 文本轨；ASS 特效只保留基础样式 |
| 字幕 PGS | 支持（需验证） | Media3 1.5.1 自带 `PgsParser`，按 `Cue.bitmap` 渲染；定位 / 尺寸 / 多行效果依设备与片源而定，真机跑通前按「可尝试」对待 |
| 字幕 VobSub / DVD 位图 | 不支持 | Media3 无对应解析器；提示用户外挂文本字幕 |
| HDR10 / HLG | 支持 | 设备与面板支持时透传；不做色调映射 |
| 杜比视界 | 视设备 | 需要 DV 授权解码器；不支持时明确提示，不能装作正常 |
| HDR10+ | 视设备 | 多数电视只按 HDR10 处理 |

补充约束：
- **不做视频软解**：4K HEVC 软解在电视 SoC 上不可用，且会让 APK 体积与功耗失控。
- **不做端侧 remux**：Media3 直接读 MKV，Mac 的 fMP4 转封装在电视上没有必要。
- **转码只作为主机能力**：Mac 已有 ffmpeg 与 HLS 生成；电视需要时向主机请求（P2，需要新增主机路由）。

### 5.3 播放器复用与改造

直接复用 `TvPlayer` 的点播壳：
- 进度条 + 帧预览、选集、倍速、字幕轨、音轨、画面比例、音效、详情、切源（本地无「切源」，替换为「换版本」）。
- 需要改的：
  1. `onPickSource` 在本地影院改成 `onPickVersion`（同一集多个文件）。
  2. 片头 / 片尾改成读 `LocalIntroMark`（按剧保存），不再固定 100 秒。
  3. 音轨默认策略：中文 > 原声 > 第一条；字幕默认：中文 > 关闭（可设）。
  4. 进度写入 `local_progress`，键为 `tmdbId|season|episode`（未匹配时用 `sourceId|path`）。
  5. 播放失败时给出「容器 / 编码 / 音轨」三类原因，而不是统一「片源不通」。

### 5.4 缓冲与网络

- SMB / WebDAV：`DefaultLoadControl` 起播 400ms、缓冲 30–40 秒（与当前点播一致），按实测吞吐再调。
- 本地 `content://`：默认缓冲即可，不需要厚缓冲。
- 播放中来源断开：先暂停并提示「来源已断开，正在重连」，重连成功续播；连续失败 3 次进入错误态，保留「重试 / 换来源」。
- 4K 高码率：详情页显示文件码率估算与「建议有线千兆」提示；不阻止播放。

---

## 6. 音频：5.1 / 7.1 直通

### 6.1 现状与目标

- 现状：`TvRenderersFactory` 用 `DefaultAudioSink`，但没有设置 `AudioCapabilities`；上混处理器只接受 16bit 双声道并强制输出 6 声道。结果：
  - AC3 / EAC3 走平台解码成 PCM，而不是以码流送进功放；
  - DTS / TrueHD 在平台没有解码器时直接没声音或报错；
  - Atmos / DTS:X 的元数据在解码后丢失。
- 目标：**直通优先，解码兜底，降混保底**，并在界面上明确告诉用户当前是哪一种。

### 6.2 三级策略

| 级别 | 条件 | 行为 | UI 文案 |
|---|---|---|---|
| 直通 | 设备 / HDMI 支持该编码 & 声道数 | 原始码流交给 `AudioTrack`，不挂任何 PCM 处理器 | 「直通 · Dolby Atmos」/「直通 · DTS-HD MA 7.1」 |
| 解码 | 设备能解该编码，但不支持直通 | 解码成 5.1 / 7.1 PCM，按源声道输出 | 「解码 · 5.1 PCM」 |
| 降混 | 用户强制立体声，或设备只支持 2 声道 | 下混 2.0 | 「降混 · 2.0」 |

### 6.3 能力探测

```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 960 300" width="100%" role="img" aria-label="音频直通探测与输出链路">
  <defs>
    <linearGradient id="abg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#0f172a"/><stop offset="1" stop-color="#0a0f1c"/>
    </linearGradient>
    <linearGradient id="hdmi" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#0f766e"/><stop offset="1" stop-color="#14b8a6"/>
    </linearGradient>
  </defs>
  <rect width="960" height="300" rx="14" fill="url(#abg)"/>
  <g font-family="system-ui">
    <rect x="20" y="34" width="200" height="66" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="38" y="58" fill="#e5e7eb" font-size="12.5">HDMI 插入广播</text>
    <text x="38" y="76" fill="#9ca3af" font-size="11">ACTION_HDMI_AUDIO_PLUG</text>
    <text x="38" y="92" fill="#9ca3af" font-size="11">EXTRA_ENCODINGS</text>

    <rect x="250" y="34" width="200" height="66" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="268" y="58" fill="#e5e7eb" font-size="12.5">AudioTrack 探测</text>
    <text x="268" y="76" fill="#9ca3af" font-size="11">isDirectPlaybackSupported</text>
    <text x="268" y="92" fill="#9ca3af" font-size="11">按编码 / 声道 / 采样率</text>

    <rect x="480" y="34" width="200" height="66" rx="9" fill="#1f2937" stroke="#374151"/>
    <text x="498" y="58" fill="#e5e7eb" font-size="12.5">AudioCapabilities</text>
    <text x="498" y="76" fill="#9ca3af" font-size="11">构造支持的编码集合</text>
    <text x="498" y="92" fill="#9ca3af" font-size="11">交给 DefaultAudioSink</text>

    <rect x="710" y="34" width="230" height="66" rx="9" fill="url(#hdmi)" opacity="0.22" stroke="#2dd4bf"/>
    <text x="728" y="58" fill="#ccfbf1" font-size="12.5">输出链路</text>
    <text x="728" y="76" fill="#99f6e4" font-size="11">直通码流 / PCM 5.1·7.1 / 2.0</text>
    <text x="728" y="92" fill="#5eead4" font-size="11">HDMI eARC → 功放 / 回音壁</text>

    <path d="M220 67 H250" stroke="#475569" stroke-width="1.5"/>
    <path d="M450 67 H480" stroke="#475569" stroke-width="1.5"/>
    <path d="M680 67 H710" stroke="#475569" stroke-width="1.5"/>

    <rect x="20" y="140" width="440" height="120" rx="9" fill="#0b1220" stroke="#334155"/>
    <text x="40" y="166" fill="#e5e7eb" font-size="12.5">探测结果（示例结构）</text>
    <text x="40" y="190" fill="#94a3b8" font-size="11.5">ac3 / eac3 / eac3-joc / dts / dts-hd / truehd</text>
    <text x="40" y="210" fill="#94a3b8" font-size="11.5">maxChannels = 6 或 8</text>
    <text x="40" y="230" fill="#94a3b8" font-size="11.5">maxSampleRate = 48000</text>
    <text x="40" y="250" fill="#64748b" font-size="11">设备不支持时该编码不入集合，自动落到解码</text>

    <rect x="480" y="140" width="460" height="120" rx="9" fill="#0b1220" stroke="#334155"/>
    <text x="500" y="166" fill="#e5e7eb" font-size="12.5">重探测时机</text>
    <text x="500" y="190" fill="#94a3b8" font-size="11.5">开机 / HDMI 插拔 / 音频设备变化 / 设置里点「重新检测」</text>
    <text x="500" y="210" fill="#94a3b8" font-size="11.5">切到电视扬声器 → 直通能力立即失效</text>
    <text x="500" y="230" fill="#94a3b8" font-size="11.5">功放关机 / 待机 → 重新按 2.0 处理</text>
    <text x="500" y="250" fill="#64748b" font-size="11">不要在播放中途反复重建 AudioSink；只在设备变化时重建</text>
  </g>
</svg>
```

具体做法：

1. 监听 `AudioManager.ACTION_HDMI_AUDIO_PLUG`：`EXTRA_AUDIO_PLUG_STATE`、`EXTRA_ENCODINGS`、`EXTRA_MAX_CHANNEL_COUNT`。
2. API 29+ 逐编码探测：分别按 5.1 与 7.1 声道掩码调用 `AudioTrack.isDirectPlaybackSupported(AudioFormat.Builder().setEncoding(...).setSampleRate(48000).setChannelMask(...).build(), AudioAttributes(USAGE_MEDIA, CONTENT_TYPE_MOVIE))`，两次都通过才算该编码可用。
3. API 26–28：优先读 HDMI 广播的 `EXTRA_ENCODINGS`；没有就只按「PCM 多声道 + 平台解码」处理，不猜直通。
4. 结果存 `TvAudioCapabilities`（内存 + prefs），设置页显示「直通：AC3 / EAC3 / DTS-HD；最大 8 声道」。

### 6.4 AudioSink 与处理器

```kotlin
val sink = DefaultAudioSink.Builder(context)
    .setAudioCapabilities(capabilities)          // 由探测结果构造
    .setEnableFloatOutput(enableFloatOutput)
    .setEnableAudioTrackPlaybackParams(false)    // 直通时禁用变速
    .setAudioProcessors(
        if (passthrough) emptyArray()            // 直通时不挂任何 PCM 处理器
        else arrayOf(TvToneProcessor(context), upmixIfNeeded)
    )
    .build()
```

要点：
- **直通时绝对不能挂上混 / 响度 / 对白增强**：它们会把码流变成 PCM，直通就失效了。设置页要联动禁用这些开关，并给出说明。
- **倍速与直通互斥**：直通下不允许 0.5×–2×；用户调倍速时自动切「解码」并提示一次。
- **音画延迟**：直通模式不做延迟微调；需要微调时切解码。不要用假的「延迟」开关。
- **声道布局**：解码时按源 `channelCount` 输出（6 → 5.1，8 → 7.1）；只有用户选「立体声」才降混。
- **DTS / TrueHD**：设备支持直通 → 直通；不支持 → 可选 `media3-decoder-ffmpeg` 音频扩展解码（只解音频，不做视频软解）。扩展会增加 APK 体积，按 ABI 打包，设置里说明。

### 6.5 帧率与 HDR

- **匹配帧率**：23.976 / 24 / 25 / 30 / 50 / 60 的片源，尝试切到最接近的显示模式：
  - API 30+：`Surface.setFrameRate(frameRate, FRAME_RATE_COMPATIBILITY_FIXED_SOURCE)`；
  - API 26–29：`WindowManager.LayoutParams.preferredDisplayModeId` 尽力而为。
  - 电视盒子可能忽略，忽略时不报错，只在详情页标注「当前输出 60Hz」。
- **HDR 提示**：播放前读 `Display.hdrCapabilities` 与 `MediaCodecList`：
  - 片源 HDR10 / HLG 且设备支持 → 直接透传；
  - 片源杜比视界且设备不支持 → 播放前警告「此设备无法正确显示杜比视界」，提供「仍然播放 / 返回」；
  - 不做端侧色调映射；需要 SDR 版本时走主机转码（P2）。

---

## 7. 公用搜刮能力

### 7.1 不写第二套

在线影院已经有一整套可复用的资产：

| 资产 | 位置 | 复用方式 |
|---|---|---|
| 片名清洗 / 季号 / 副标题 | `TvTitleMatch.clean / seasonOf / withoutSeason / beforeSubtitle` | 直接调用 |
| 候选打分 | `TvTitleMatch.score` | 直接调用 |
| 集数校验 | `TvEpisodeCheck.ok` | 直接调用 |
| TMDB | `TvTmdbPeople`（搜索 / 详情 / 分集 / 人物 / 作品） | 直接调用 |
| 豆瓣 | `TvDouban`（条目 / 评分 / credits / photos / 推荐 / 人物作品） | 直接调用 |
| 补充源调度 | `TvMetaSupplement`（按类型只调一个） | 直接调用 |
| 缓存 | `TvCinemaDetailCache` / `TvMetaCache` | 复用 TTL 与负缓存 |
| 搜刮配置 | `TvScrapePortal`（扫码填 TMDB Key / 豆瓣 Cookie / 总开关） | 复用同一入口 |

本地影院只新增两件事：
1. **`ScrapeTarget` 适配器**：把本地文件转成 `(title, year, isTV, season, episode, episodeCount)`，喂给现有匹配器。
2. **NFO 直连**：有 `tmdbid` 时跳过搜索，直接取详情。

### 7.2 匹配流程

1. NFO 命中 → 直接用 NFO + TMDB 详情，置信度高。
2. 无 NFO → 文件名 / 目录解析出 `title / altTitle / year / season / episode / isTV`。
3. TMDB（有 Key）与豆瓣并行；按「只调一个补充源」的规则，类型补充源最后兜底。
4. 打分与否决：
   - 片名完全一致 +8；包含 +4；季号一致 +3；类型一致 +3；年份一致 +3；有评分人数 +2；最低通过 6。
   - 季号都存在且不一致 → 否决；片名带季号且年份对不上 → 否决；包含关系且年份差 2 年以上 → 否决。
   - 集数校验：`|候选集数 − 本地集数| ≤ max(2, 本地集数 × 5%)`；动漫季分割按季号 + 年份放行。
5. 置信度：
   - 高：片名完全一致 + 至少两项对齐 + 集数校验通过；
   - 中：包含关系 + 年份或季号对齐 + 集数校验通过；
   - 低：不覆盖本地信息，进「未识别」。
6. 落库：先写 `matched=0`，匹配成功再更新；失败进未识别，10 分钟后可重试。

### 7.3 图片

优先级：
1. 本地 `poster.jpg` / `folder.jpg` / `fanart.jpg` / `backdrop.jpg` / `<视频名>-poster.jpg`；
2. NFO 里的 `poster` / `fanart` 路径；
3. TMDB 海报 / 背景（`image.tmdb.org` 直连）；
4. 豆瓣图片（带 `Referer`，先落盘再给 Coil）；
5. 视频首帧（`MediaMetadataRetriever`）作为最后兜底，只用于卡片，不用于详情头图。

缓存：
- 目录 `cacheDir/local-art/`，按 `poster / backdrop / cast` 分桶；
- 上限 1GB、30 天未访问清理，每 6 小时最多扫一次（沿用 `chart-covers` 的策略）；
- 扫描时就把海报下到本地，海报墙滚动不碰 SMB（SMB 只用于本地图，且同样预拷到缓存）。

### 7.4 手动匹配

- 详情页「资料不对？」→ 进入匹配页（页面，不是弹窗）。
- 三栏候选：TMDB / 豆瓣 / 本地同名（来自已匹配条目）。
- 每张候选显示海报、年份、类型、简介首行、集数；OK 选中后写 `locked=1`，后续重刮不覆盖。
- 支持「清空资料重新匹配」与「忽略此文件」。

### 7.5 刮削节流

- 同时最多 2 个刮削任务；每部片单源超时 6 秒；
- 播放开始暂停刮削，播放结束 30 秒后恢复；
- 负缓存 10 分钟，避免反复撞同一个失败源；
- 设置里显示「已匹配 / 未识别 / 待刮」计数。

---

## 8. 展示效果

> 可交互原型：[Android TV 本地影院接入原型](../design/ui/luma-android-tv-local-access/index.html)。覆盖空库接入 → 网盘扫码 → 选盘选目录 → 目录浏览与试播 → 建库 → 四入口（源 / 栏目 / 筛选 / 搜索）。

### 8.1 三个状态

`TvMode.Local` 不是一进来就海报墙。空库时的第一屏是**接入**，不是「还在打磨」的占位文案。

| 状态 | 触发 | 第一屏 |
|---|---|---|
| 空库 | 一个来源都没有 | 首次接入向导（整页） |
| 已接入、未建库 | 有来源，但没扫描 / 扫描没完成 | 目录浏览 + 「开始建库」；可以先试播一个文件 |
| 已建库 | 有索引条目 | 影院首页（海报墙） |

已建库后的信息架构：

| 区域 | 内容 |
|---|---|
| 顶栏 | 本地影院 / 搜索 / 来源 / 筛选 / 扫描状态 |
| Hero | 最近入库或继续观看（16:9 背景 + 标题 + 规格徽标 + 进度） |
| 继续观看 | 最多 8 条，显示剧集 / 进度 / 剩余时长 |
| 最近添加 | 12 条 |
| 电影 | 按最近添加排序，横向轨道 |
| 剧集 | 按最近更新排序，卡片显示「更新至第 N 集 / 全 N 集」 |
| 合集 | 同 TMDB collection / 同系列 |
| 4K / HDR | 按规格自动聚合 |
| 未识别 | 只在有内容时出现，提示「手动匹配」 |
| 底部 | 来源健康、片数、总时长、扫描状态 |

### 8.2 首次接入向导

目标：用户第一次进本地影院，3 分钟内完成「接入一个来源 → 看见文件 → 播一个」。

- 整页，不用弹窗。标题「把片子接进来」，副标题「本地影院只读，不会改动你的文件」。
- 四张入口卡（按接入类型分；源面板里也按这四组展示）：

| 卡片 | 一句话 | 进入后 |
|---|---|---|
| 网盘 | 阿里 / 夸克 / 115 / 百度，手机扫码 | 选网盘 → 扫码 → 选目录 |
| 网络存储 | NAS、电脑共享、WebDAV | 填地址 / 账号，或手机扫码填写 |
| 本机 | U 盘、移动硬盘 | 系统目录授权（SAF） |
| 主机 | 家里 Mac 上的片库 | 扫描主机 / 配对 |

- 流程固定为五步：**选类型 → 授权或填地址 → 测试连接 → 选目录 → 完成**。
- 「测试连接」必须是真连接（列一次根目录），不是只校验格式。
- 选目录用双栏：左列目录树，右列当前层；OK 进入，长按「接入此目录」。
- 完成后不直接跳海报墙：先给「目录浏览 + 试播一个文件」的机会，用户确认能播，再点「开始建库」。
- 支持「稍后再说」：回到空库页，保留一张常驻的「+ 接入来源」卡，不做死路。
- 局域网 NAS 可在 P1 增加 mDNS `_smb._tcp` 自动发现；P0 先手动填地址 + 手机扫码填写。
- 密码 / Key 一律不在电视上用遥控器敲：跳到手机配置页输入，电视轮询回写。

### 8.3 四个切换入口（对齐在线影院）

顶栏四个入口，位置与焦点规则直接对齐在线影院：**源 / 栏目 / 筛选 / 搜索**。源只是其中一个，不是把四个来源类型做成四个入口。

| 入口 | 面板内容 | 本地影院特有 |
|---|---|---|
| 源 | 来源列表，按 网盘 / 网络存储 / 本机 / 主机 四组展示；添加、测试、重新授权、停用、删除、置顶 | 「扫描 / 重建库」入口、来源健康、最近错误 |
| 栏目 | 首页 / 继续观看 / 最近添加 / 电影 / 剧集 / 动漫 / 综艺 / 纪录片 / 合集 / 4K HDR / 未识别 / 按来源 | 不是网络频道，而是本地库的分段；「未识别」只在有内容时出现 |
| 筛选 | 类型 / 年份 / 地区 / 分辨率 / 规格（HDR / DV / Atmos / DTS-HD）/ 音轨 / 观看状态 / 时长 / 评分 / 来源 | 规格与音轨筛选是本地新增；按栏目记忆 |
| 搜索 | 片名 / 拼音 / T9 / 语音；范围锁「本地影院」 | 无结果时给「去源里扫一遍」，不是只显示空白 |

规则：

- 四个入口互斥：打开一个，其它三个自动收起（复用现有 `dismissSignal` 的做法）。
- 焦点顺序：源 → 栏目 → 筛选 → 搜索，左右移动；下键进面板，返回先收面板。
- 不放第五个常驻入口。扫描进度做成顶栏一枚状态胶囊（未扫描 / 扫描中 N / 上次扫描），点它进源面板的扫描区。
- 视图切换（海报墙 / 书架 / 列表）放在搜索右侧一枚图标，不占四个入口位；排序放筛选面板底部。
- 清单 / 合集 / 播放列表先做成「栏目」，数量多了再收进栏目面板的二级分组，不新开入口。

源面板内部：

- 左侧四组只是**分组**，不是四个常驻入口：网盘 / 网络存储 / 本机 / 主机。
- 每行一张来源卡：类型图标 + 状态点（在线 / 离线 / 需重新授权 / 限速中）、名称、副行（域名 / 共享路径 / 账号）、条目数（未扫描显示「未扫描」）、最近扫描时间。
- OK 展开动作条：`开始扫描 / 重新扫描`、`编辑`、`重新授权`、`停用 / 启用`、`置顶`、`删除`；网盘另有 `退出登录`，与删除分开。
- 顶部 `+ 添加` 属于当前分组；从「网盘」组添加时直接进网盘选择，不再让用户重选类型。
- 空组不写「暂无数据」：一句「这一组还没有来源」+ 添加按钮 + 一句示例。

本地影院特性放在哪里：

| 特性 | 位置 |
|---|---|
| 扫描 / 重建库 | 源面板顶部 + 顶栏状态胶囊 |
| 来源健康 / 最近错误 | 源面板行内 |
| 排除目录 / 扫描深度 | 源面板 › 编辑 |
| 未识别 / 待匹配 | 栏目 |
| 合集 / 多版本 | 栏目 + 详情 |
| 视图 / 密度 / 排序 | 顶栏视图图标 + 筛选面板底部 |
| 片头尾 / 音轨字幕记忆 | 设置 › 播放 |
| 家长锁 / 分级 | 设置 › 本地影院（P2） |
| 存储占用 / 缓存 | 设置 › 数据 |

### 8.4 海报墙

- 7 列（1080p）/ 5 列（720p 设备），按屏幕宽度自适应；卡片 2:3，圆角 10dp。
- 角标：左上「4K / 1080P」，右上「HDR10 / DV / Atmos / DTS-HD」，右下「N 版本」。
- 底部：进度条（未看隐藏）、已看淡出、未识别用胶片占位图。
- 焦点：1.06 倍 + 白色 2dp 描边 + 阴影，160ms；横向记住列、纵向记住行；返回详情回到原卡。
- 滚动：`LazyVerticalGrid` + 稳定 key（`entry.id`），封面全部走本地缓存，避免滚动时发网络。
- 密度：紧凑 / 标准 / 大图三档，落盘到 `TvPrefs`。

### 8.5 详情页

复用在线影院详情的版式与组件，数据换成 `LocalEntry`：

- 头图：本地 backdrop → TMDB backdrop → 海报模糊铺底（不做 16:9 拉伸）。
- 海报卡：2:3，按真实比例，不裁切。
- 标题区：片名 / 原名 / 年份 / 片长 / 分级 / 评分（TMDB / 豆瓣分开标）。
- 规格 chips：4K / HDR10 / DV / 10bit / Atmos / DTS-HD / 码率 / 文件大小 / 容器。
- 简介：本地 NFO → TMDB → 豆瓣，标来源。
- 演职员：TMDB / 豆瓣头像；没有就首字圆片。
- 剧集：7×3 分页；每集显示「文件版本 / 时长 / 已看」；多版本同一集用「换版本」入口。
- 操作条：播放 / 续看 / 换版本 / 资料不对 / 重新刮削 / 从库中移除。
- 来源信息：当前文件路径、来源名、可达状态；路径可折叠，不做全屏文件浏览器。
- 推荐：同系列 / 同导演 / 同演员 / 同类型（本地优先，TMDB 补）。

### 8.6 状态与空态

| 状态 | 表现 |
|---|---|
| 没有任何来源 | 首次接入向导：网盘 / 网络存储 / 本机 / 主机 四张卡；可「稍后再说」回到空库页 |
| 已接入、未扫描 | 目录浏览 + 试播 + 「开始建库」；不显示空海报墙 |
| 授权过期 | 来源卡标「需要重新授权」；OK 进扫码 / 配置页，不循环请求 |
| 空栏 | 「这一栏还没有来源」+ 添加按钮 + 一句示例，不写「暂无数据」 |
| 扫描中 | 顶栏进度 + 已发现数量；可取消；不遮挡海报墙 |
| 来源离线 | 卡片保留，播放时提示「来源离线」并给「重试 / 换来源」，不显示无限转圈 |
| 未识别 | 胶片占位 + 「未识别」角标；详情页给「手动匹配」 |
| 权限失效（SAF） | 「需要重新授权」+ 一键重新选目录 |
| 文件缺失 | 条目保留 30 天，标「文件不存在」，可移除 |
| 无字幕 | 播放器字幕面板显示「没有字幕」，不自动去网上搜（P2 再做） |

### 8.7 视觉规则

- 沿用现有 TV 主题：深色为主、强调色跟随设置、玻璃磨砂只用于浮层。
- 不使用 Sheet / Dialog；来源管理、匹配、筛选都是整页或当前页抽屉（复用 `TvCinemaShelf` 的筛选抽屉）。
- 动效：hero 400ms 淡入、卡片 160ms 缩放、行切换 220ms；不做无意义的呼吸光。
- 文字：标题 17sp、副行 11.5sp、详情简介 13sp；字号跟随「界面字号」设置。

---

## 9. 安全、权限与凭据

| 项 | 方案 |
|---|---|
| SMB / WebDAV 密码 | 用 Android Keystore 生成 AES-GCM 主密钥，密码加密后存 `EncryptedSharedPreferences`（或自管 Keystore 封装）；索引库只存 `user_ref / pass_ref` |
| 电视输入 | 复用扫码配置模式：电视起一个一次性局域网页面，手机填写主机 / 共享 / 账号 / 密码，保存后页面关闭；不在电视上用遥控器敲密码 |
| 网络 | 默认只允许局域网私网地址；公网地址需要显式确认并提示风险；不内置公网 SMB 转发 |
| WebDAV HTTPS | 默认严格校验；自签证书需用户确认并显示指纹；不做全局 `trustAll` |
| 本机文件 | 只用 SAF，不申请 `MANAGE_EXTERNAL_STORAGE`；持久授权可撤销 |
| 日志 | 不打印密码、Cookie、完整路径；只打印来源 id + 文件名 |
| 索引数据 | 只存元数据与图片缓存，不复制原片 |
| 权限 | INTERNET / ACCESS_NETWORK_STATE / ACCESS_WIFI_STATE；不新增存储权限 |

---

## 10. 设置项

放在「我的 › 本地影院」与现有「搜刮 / 播放 / 数据」页，不新造一套全局设置。

| 分组 | 项 | 默认 |
|---|---|---|
| 来源 | 添加 SMB / WebDAV / U 盘 / 主机片库 / 阿里云盘 / 夸克 / 115 / 百度（扫码） | 空 |
| 来源 | 测试连接、启用 / 停用、重新授权、退出登录（清凭据）、删除（含索引） | — |
| 扫描 | 自动扫描（启动时 / 每天 / 手动） | 启动时 |
| 扫描 | 扫描深度（4 / 6 / 8 层）、排除目录 | 4 层 |
| 扫描 | 只扫新增、全量重扫 | 只扫新增 |
| 刮削 | 总开关、TMDB Key、豆瓣 Cookie、补充源开关 | 复用在线影院 |
| 刮削 | NFO 优先、写入 NFO（P2） | 开 / 关 |
| 刮削 | 重新匹配全部、清除资料缓存 | — |
| 播放 | 音频策略（自动 / 强制直通 / 强制解码 / 强制立体声） | 自动 |
| 播放 | 直通编码勾选（AC3 / EAC3 / DTS / DTS-HD / TrueHD） | 设备支持的全开 |
| 播放 | 默认音轨（中文 / 原声 / 第一条）、默认字幕（中文 / 关闭） | 中文 / 中文 |
| 播放 | 匹配帧率、HDR 不支持时提示 | 开 / 开 |
| 播放 | 缓冲档位、字幕字号 / 位置 / 描边 | 跟随公共设置 |
| 显示 | 视图（海报墙 / 书架）、密度、排序 | 海报墙 / 标准 / 最近添加 |
| 显示 | 是否显示未识别、是否合并同名版本 | 显示 / 合并 |
| 数据 | 索引体积、图片缓存、清除图片缓存、导出诊断 | — |

---

## 11. 实施分期

### P0 · 接入闭环（本轮只做这一层）

目标：**空系统 → 接一个来源 → 看见文件 → 播一个 → 源管理能管住它。** 不做扫描、不做刮削、不做海报墙。

1. 首次接入向导：四张卡、五步流程、「稍后再说」。
2. 四个切换入口：源 / 栏目 / 筛选 / 搜索；源面板内按 网盘 / 网络存储 / 本机 / 主机 分组，支持添加 / 测试 / 启停 / 重新授权 / 退出登录 / 删除 / 置顶。
3. `LocalVfs` + `SmbVfs` + `WebDavVfs` + `SafVfs` + `CloudVfs`；网盘四家（阿里 / 夸克 / 115 / 百度 全部扫码）。
4. 目录浏览：双栏、面包屑、文件大小 / 修改时间、只读。
5. 试播：Media3 直读 + 外挂字幕 + 音轨选择；只验证「能出画面、能出声」，不做片库详情与直通策略。
6. 凭据加密、手机配置页、错误态（密码错 / 自签 / 授权过期 / U 盘拔出）。
7. 来源状态与「未扫描」占位；不显示空海报墙。

验收：四类来源各接入一个，能浏览、能播；重启后凭据与来源还在；每种失败都有明确提示。

### P1 · 片库化（把文件变成海报墙）

1. 扫描器：全量 + 增量 + 断点；排除目录；样本过滤。
2. `LocalNameParser` + 探测 + SQLite 索引。
3. 匹配：`ScrapeTarget` + `TvTitleMatch` / `TvEpisodeCheck` + TMDB / 豆瓣；NFO 读取。
4. 首页 + 海报墙 + 详情 + 筛选 / 排序 / 合集 / 多版本。
5. 音频：解码 5.1 / 7.1 + AC3 / EAC3 直通 + 设置页能力展示。
6. 图片缓存、扫描与播放互斥、缓存预算。
7. 未识别手动匹配、重新刮削、忽略。
8. 片头尾按剧标记；音轨 / 字幕记忆。

验收：同一批已接入来源，扫描后出海报墙；1000 条索引不卡首屏。

### P2 · 影院级

1. DTS / DTS-HD / TrueHD / Atmos 直通（含 FFmpeg 音频扩展兜底）。
2. 匹配帧率、HDR / 杜比视界提示。
3. 主机桥接：主机转码（不支持编码时）；如果主机后续暴露网盘 token / 直链，再做扫码失败时的备用授权源。
4. 蓝光 m2ts 直读（无菜单 / 无导航）。
5. 在线字幕（Assrt / OpenSubtitles）。
6. 跨源续看（本地与在线影院共用 `tmdbId|season|episode`）。
7. 家长控制 / 分级过滤。
8. 写 NFO、批量修复资料。

### P3 · 探索

多用户 / 口味推荐 / AI 找片 / DLNA / 弹幕。

---

## 12. 验收用例

### 12.1 接入期验收（P0）

1. **空库首次进入**：直接进接入向导，不出现海报墙、不出现「还在打磨」的占位页。
2. **四类入口**：网盘（阿里扫码）、SMB、WebDAV、U 盘各接入一个，都能完成「连接 → 选目录 → 目录浏览 → 试播」。
3. **四个切换入口**：源 / 栏目 / 筛选 / 搜索 互斥；源面板内四组（网盘 / 网络存储 / 本机 / 主机）切换不丢焦点；每组空态有「添加」。
4. **源卡动作**：编辑、停用 / 启用、置顶、重新授权、删除、网盘「退出登录」都可用；删除与退出登录分开。
5. **错误态**：SMB 密码错、WebDAV 自签证书、网盘授权过期、U 盘拔出，各有明确文案，不卡死、不循环重试。
6. **重启**：来源与凭据保留；阿里 token 自动续期；115 绑定 `tv` 后手机端不被挤下线。
7. **只读**：目录浏览不能删除 / 重命名 / 上传；电视不申请存储权限。
8. **手机配置页**：SMB / WebDAV 地址与密码、网盘 Cookie 都能在手机上填，电视轮询回写成功。

### 12.2 片库期验收（P1 以后）

1. **SMB 添加**：局域网 NAS，输入主机 / 共享 / 账号 / 密码 → 能列目录；错误密码给出明确提示，不卡死。
2. **命名解析**：`流浪地球2.2023.2160p.HDR.mkv`、`三体 S01E05.mkv`、`庆余年 第二季/第08集.mp4`、`[Group] Frieren - 12 [1080p].mkv` 分别解析出正确的片名 / 年份 / 季 / 集。
3. **防串片**：《斗罗大陆》2018 动画与 2021 真人版不会互相覆盖资料。
4. **NFO**：有 `movie.nfo` + `tmdbid` 时跳过搜索，直接显示正确海报与简介。
5. **未识别**：无资料的片仍出现在「未识别」，可手动匹配并锁定。
6. **播放直读**：4K HEVC MKV + AAC 能起播、能拖、能续看。
7. **音频直通**：AC3 5.1 片源在支持直通的设备上，功放显示 Dolby Digital；不支持时解码 5.1 PCM，不静音、不崩溃。
8. **DTS-HD 7.1**：支持直通的设备出声；不支持时给「此设备无法直通 DTS-HD」提示，并提供解码 / 返回，不假装播放。
9. **PGS 字幕**：能正常显示则通过；若定位 / 尺寸异常，记录设备型号，允许关闭位图字幕并改外挂 SRT / ASS。
10. **断线**：播放中拔网线，3 秒内提示重连；恢复后继续；连续失败给「重试 / 换来源」。
11. **扫描中断**：扫描中杀进程，重进后从断点继续，不重复刮削已完成条目。
12. **焦点**：从详情返回海报墙回到原卡片；横滑到行尾再回来，焦点不丢。
13. **HDR**：HDR10 片源在支持设备上正常；杜比视界在不支持设备上播放前有提示。
14. **性能**：1000 条索引冷启动先出海报墙，不因刮削阻塞首屏。
15. **阿里扫码**：电视显示二维码，手机阿里云盘 App 扫码确认 → 自动进入选盘 / 选目录；重启电视后仍是登录态。
16. **阿里续期**：token 过期后自动续期成功；连续扫描 10 分钟不出现「登录失效」假死。
17. **夸克 / 115 扫码**：扫码拿到 Cookie 后能列目录、能起播；Cookie 失效时提示「重新授权」，不无限重试。
18. **115 绑定端**：扫码绑定 `tv` 后，手机与网页端不被挤下线（真机验证）。
19. **百度**：电视显示 passport 二维码（服务端 PNG），手机百度 App 扫码确认后拿到 BDUSS，能列目录、能起播。
20. **网盘限速**：阿里连续翻 20 页目录不触发 429 封禁；遇到 429 会退避并暂停扫描，不把失败当空目录。
21. **直链过期**：播放中途直链失效，重新解析一次即可续播；不把过期直链写进索引。

> 以上为验收条件，不是已测结果；真机（Z9X / 低端盒子各一台）跑完后把实际结论回填到本文与能力盘点。

---

## 13. 已知边界

| 边界 | 原因 | 处理 |
|---|---|---|
| 不支持 AVI / WMV / RMVB | Media3 无提取器 | 详情页明确标注「此设备不支持该容器」；主机转码 P2 |
| PGS 字幕效果不稳定 | Media3 能解析，但位图定位 / 尺寸依设备与片源 | 提供「关闭位图字幕」开关；异常时改外挂 SRT / ASS |
| 不支持 VobSub / DVD 位图 | Media3 无解析器 | 提示外挂文本字幕 |
| 杜比视界视设备 | 需要授权解码器 | 播放前提示；不做端侧映射 |
| DTS / TrueHD 依赖直通或扩展 | 平台一般不解码 | 直通优先；不支持时明确提示 |
| 蓝光无菜单 / 无章节导航 | Android 无 libbluray | 只把 m2ts 当普通视频；原盘导航不做 |
| SMB 吞吐受网络限制 | 电视多为百兆口 / Wi-Fi | 显示码率与「建议有线」提示；不承诺 4K 原盘流畅 |
| 网盘接口为非官方 Web API | 阿里 / 夸克 / 115 均非公开开放平台接口，随时可能变更 | 每家一个独立 Provider，解析失败只影响该来源；不阻塞本地与其它来源 |
| 阿里 refresh_token 轮换 | 每次续期都可能换新 refresh_token | 续期后立即写回；续期 single-flight；写回失败就当次提示重新授权 |
| 115 绑定端 | 绑 web / 手机端会挤掉已登录设备 | 固定 `app=tv`，并在设置页说明 |
| 百度需要应用凭证 | 官方 OAuth 要 AppKey / SecretKey / AppID | 不内置 secret；无凭证时走手机配置页粘贴 Cookie |
| 网盘限速与风控 | 阿里列目录过快会 429，B 站式风控同样存在 | 请求间隔 ≥250ms、429 指数退避、扫描可暂停续扫；页面标「限速中」而不是空态 |
| 网盘直链短时效 | 各家直链几分钟到几十分钟失效 | 不落库；播放 / 续播前重新解析；403 续期后重试一次 |
| 刮削依赖第三方接口 | TMDB / 豆瓣可能变更 | 失败降级到未识别，不阻塞播放 |

---

## 14. 附录：共用清单（在线影院 / 本地影院 / 网盘）

| 共用项 | 做法 |
|---|---|
| 播放入口 | 统一 `TvPlayer`，用 `LocalPlaybackTarget` 适配本地文件 |
| 详情组件 | 抽 `CinemaDetailHero` / `CinemaCastRail` / `CinemaEpisodeGrid` / `CinemaRecommendRail` 四个纯展示组件，在线与本地共用 |
| 筛选组件 | 复用 `CinemaFilter` 的数据结构与抽屉样式，本地增加「来源 / 规格 / 观看状态」 |
| 匹配 | `TvTitleMatch` / `TvEpisodeCheck` / `TvTmdbPeople` / `TvDouban` / `TvMetaSupplement` |
| 搜刮配置 | `TvScrapePortal` 同一入口、同一套 Key / Cookie / 总开关 |
| 图片缓存 | 同一套「1GB + 30 天 LRU」策略，分目录 |
| 网盘扫码 | 移植 Mac 的 `runQRLogin` 状态机与阿里 / 夸克 / 115 Provider；百度补 passport 扫码（`getqrcode` + `channel/unicast`） |
| 凭据 | Keystore 加密的 `CloudCredentialStore`，SMB / WebDAV / 网盘共用一套 |
| 网盘取流 | `CloudVfs.streamURL` 统一产出「直链 + headers + 是否 HLS」 |
| 续看 | 在线用 `cinema:{mergeKey}`；本地优先 `tmdbId / season / episode`，未匹配再用 `sourceId / path`；P2 打通两侧 |
| 足迹 | 复用 `TrailStore`，本地条目记进度与集号，点开回到本地详情 |
| 语音 | 复用 `TvAssistant`，把「找本地片」映射到本地索引搜索 |