# Android TV 电视直播与在线影院能力盘点

> 范围：仅 `Luma.Android/tv`。本文回答两件事：**现在能做什么、还缺什么**。
> 口径：只写代码里有入口、能跑通的能力；设计稿里承诺但代码没有的，一律进缺口表。
> 依据：源码（2026-12-09 工作区）、[电视直播播放与换源策略](../playback/tv-live-playback-policy-2026-12.md)、[影院元数据管线](tv-cinema-metadata-2026-12.md)、[Android TV 设置盘点](luma-android-tv-settings-inventory-2026-12.md)。
> 说明：本文不做真机复测，凡未在设备上验证的条目会明确标注；不写没有实测来源的性能数字。

| 版本 | 日期 | 状态 |
|---|---|---|
| v1.0 | 2026-12-09 | 盘点稿，未改代码 |

---

## 0. 结论

1. **电视直播已经可用**：内置优选源 + 主机源 / 技能码 / 本机新增、频道合并、每线路独立请求头、测速与黑名单、三路 EPG、回看、预约、录制、四端统一的换线状态机都已落地。
2. **在线影院已经可用**：10 个站点聚合、15 个栏目、源站 82 字段 + TMDB / 豆瓣 / 优酷 / B站 / 爱奇艺 / AniList / TVmaze 资料补全、五栏搜索、详情与点播播放器齐全。
3. **剩下的是「影院级」而不是「能不能看」**：时移已主动撤掉；没有多画面、没有录制管理、没有下载离线、没有弹幕、没有音频直通；片头尾是固定秒数而不是按剧标记。
4. **本地影院仍是占位页**：`TvMode.Local` 直接走 `TvPlaceholder`；SMB 客户端（`TvSmb.kt`）已写好但没有任何调用方。这是下一份文档要解决的事。

---

## 1. 能力链路

```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 960 380" width="100%" role="img" aria-label="Android TV 直播与在线影院能力链路">
  <defs>
    <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#111827"/><stop offset="1" stop-color="#0b1220"/>
    </linearGradient>
    <linearGradient id="live" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#b45309"/><stop offset="1" stop-color="#f59e0b"/>
    </linearGradient>
    <linearGradient id="cine" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#1d4ed8"/><stop offset="1" stop-color="#6366f1"/>
    </linearGradient>
    <linearGradient id="play" x1="0" y1="0" x2="1" y2="0">
      <stop offset="0" stop-color="#0f766e"/><stop offset="1" stop-color="#22c55e"/>
    </linearGradient>
  </defs>
  <rect width="960" height="380" rx="16" fill="url(#bg)"/>

  <text x="24" y="32" fill="#f3f4f6" font-size="15" font-family="system-ui" font-weight="600">直播链路</text>
  <rect x="24" y="48" width="190" height="52" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="40" y="70" fill="#e5e7eb" font-size="12.5" font-family="system-ui">内置 8 条播放列表</text>
  <text x="40" y="88" fill="#9ca3af" font-size="11" font-family="system-ui">1 条优选 + 7 条备份兜底</text>

  <rect x="238" y="48" width="190" height="52" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="254" y="70" fill="#e5e7eb" font-size="12.5" font-family="system-ui">M3U 解析与频道合并</text>
  <text x="254" y="88" fill="#9ca3af" font-size="11" font-family="system-ui">跨源同名 · 每线路 headers</text>

  <rect x="452" y="48" width="190" height="52" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="468" y="70" fill="#e5e7eb" font-size="12.5" font-family="system-ui">线路目录与健康</text>
  <text x="468" y="88" fill="#9ca3af" font-size="11" font-family="system-ui">黑名单 · 测速 · 记忆</text>

  <rect x="666" y="48" width="270" height="52" rx="9" fill="url(#live)" opacity="0.24" stroke="#f59e0b"/>
  <text x="684" y="70" fill="#fde68a" font-size="12.5" font-family="system-ui">换线状态机（四端统一）</text>
  <text x="684" y="88" fill="#fcd34d" font-size="11" font-family="system-ui">3.5s / 24s / 6s / 8s / 3 轮 60s</text>

  <text x="24" y="140" fill="#f3f4f6" font-size="15" font-family="system-ui" font-weight="600">影院链路</text>
  <rect x="24" y="156" width="190" height="52" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="40" y="178" fill="#e5e7eb" font-size="12.5" font-family="system-ui">10 个站点聚合</text>
  <text x="40" y="196" fill="#9ca3af" font-size="11" font-family="system-ui">maccms / iKanPP / FoFo / Kubb</text>

  <rect x="238" y="156" width="190" height="52" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="254" y="178" fill="#e5e7eb" font-size="12.5" font-family="system-ui">首页与频道片单</text>
  <text x="254" y="196" fill="#9ca3af" font-size="11" font-family="system-ui">16 栏目 · 筛选 · 后台补齐</text>

  <rect x="452" y="156" width="190" height="52" rx="9" fill="#1f2937" stroke="#374151"/>
  <text x="468" y="178" fill="#e5e7eb" font-size="12.5" font-family="system-ui">详情与资料补全</text>
  <text x="468" y="196" fill="#9ca3af" font-size="11" font-family="system-ui">TMDB / 豆瓣 / 优酷 / B站 …</text>

  <rect x="666" y="156" width="270" height="52" rx="9" fill="url(#cine)" opacity="0.24" stroke="#818cf8"/>
  <text x="684" y="178" fill="#e0e7ff" font-size="12.5" font-family="system-ui">搜索 · 收藏 · 预约 · 足迹</text>
  <text x="684" y="196" fill="#c7d2fe" font-size="11" font-family="system-ui">五栏搜索 · 同名跨源归并</text>

  <rect x="24" y="252" width="912" height="46" rx="9" fill="url(#play)" opacity="0.18" stroke="#34d399"/>
  <text x="44" y="280" fill="#d1fae5" font-size="12.5" font-family="system-ui">播放层：TvPlayer（Media3 / ExoPlayer）· 直播换台与线路切换 · 点播选集 / 倍速 / 内嵌字幕 / 切源 / 帧预览 / 进度回报</text>

  <rect x="24" y="312" width="440" height="44" rx="9" fill="#0f172a" stroke="#334155"/>
  <text x="44" y="339" fill="#cbd5e1" font-size="12" font-family="system-ui">EPG：内地 e.xml + epg.pw 港台 + HOY，v2 签名缓存</text>
  <rect x="484" y="312" width="452" height="44" rx="9" fill="#0f172a" stroke="#334155"/>
  <text x="504" y="339" fill="#cbd5e1" font-size="12" font-family="system-ui">回看 / 预约 / 录制：模板回看 + 央视官方 VOD，录制落私有目录</text>
</svg>
```

两条链路共用同一个播放层与同一套遥控焦点体系，但**内容来源完全不同**：直播是 M3U 线路，影院是站点详情 + 解析出的直链。本地影院会复用影院的播放层与搜刮层，复用直播的「来源 + 线路」思路，但不复用 M3U 模型。

---

## 2. 电视直播现状

### 2.1 入口与信息架构

| 能力 | 现状 | 代码位置 |
|---|---|---|
| 一级入口 | `TvMode.Tv`，「电视」栏目 + 影院栏目并存 | `TvApp.kt`、`data/TvPrefs.kt` |
| 频道面板 | 左键呼出；分类 tab（央视 / 卫视 / 地方 / 港澳台等）、收藏 / 最近开关、全屏搜索；地方台再展开省份行 | `live/LiveChannelPanel.kt` |
| 节目单 | OK 呼出；已播 / 直播中 / 待播同一条时间线，回看与预约都在里面 | `live/LiveGuidePanel.kt` |
| 播放层 | 全屏播放，OSD 换台 / 节目单 / 线路 / 重试 | `player/TvPlayer.kt`、`live/TvLive.kt` |
| 换台 | 上下键换台、数字键直选、语音搜台 / 切台 | `player/TvPlayer.kt`、`TvAssistant.kt` |

### 2.2 源与频道

| 能力 | 现状 | 说明 |
|---|---|---|
| 内置源 | `assets/luma_tv.json` 共 8 条播放列表 | 1 条启用（名称标注「优选 · 中文 550 台（2026-12-07 实测）」），7 条备份默认不拉，只有优选源解析为空时兜底 |
| 源接入 | 主机源、技能码导入、本机新增、APTV / PHTV 公开源格式 | `data/TvBundledSources.kt`、`live/TvSkillCode.kt`、`TvCinemaSources.kt` |
| M3U 解析 | `tvg-id` / `tvg-logo` / `group-title`、`catchup-source`、`catchup-days`、头部 `x-tvg-url` | `core/M3U.kt` |
| 频道合并 | 跨源同名频道合并成一条，线路目录 = 当前线路 + 同源多地址 + 跨源同名 | `core/M3U.kt`、`data/TvChannelCache.kt` |
| 每线路请求头 | 每条线路独立 `headers`，跨源换线不会拿错 UA / Referer | 2026-12-08 已补齐 |
| 线路治理 | 硬黑名单 / 软黑名单、内置补线、线路记忆（只记真正出过画面的）、频道健康（连续 fatal 才计数，断网不计数） | `data/TvSourceBlocklist.kt`、`TvFallbackLines.kt`、`TvChannelHealth.kt` |
| 测速 | 清单 + 首个分片，只在首次打开频道时跑，且不再覆写状态机给的换线顺序 | `core/TVStreamProbe.kt` |

### 2.3 EPG（节目单）

- 三路 feed：内地 `fanmingming/e.xml`、港台 `epg.pw/xmltv/epg_HK.xml`、HOY `litiande03/epg`；源自身声明的 EPG 地址优先。
- 频道名归一：繁转简、HD / 高清后缀、常见别名（如「凤凰中文」→「凤凰卫视中文台」）；`TVEPGMatching` 与 `TvEpg` 共用同一套 key。
- 缓存：解析结果带 `#v2` 签名，频道表变化时整份重算；旧的、按更小频道表生成的缓存不会被复用。
- 覆盖边界：没有 EPG 的频道不编造排期，节目单只显示「暂无节目单」。

### 2.4 回看

- 主路径：源里的 `catchup-source` 模板（含 M3U 头部全局默认），按每条直播线路分别拼地址。
- 副路径：央视自有官方回看 VOD 接口，节目单里只给「确实有 VOD」的档亮回看。
- 回看复用直播的换线状态机：某条线路的回看地址失效，会继续试下一条线路的模板。
- 回看有独立续看进度（「回看 · 32:10」胶囊），与直播不共用。
- 源不支持回看时给明确提示（「这个台的源不认回看 / 没有回看」），不假装在加载。

### 2.5 预约与录制

| 能力 | 现状 | 边界 |
|---|---|---|
| 预约 | 落盘 `TvBookingStore`，最多 60 条；同一节目只留一条 | 只在拾光运行时提醒；应用被杀掉后不做后台唤醒，因此没有系统级提醒 |
| 提醒时机 | 开始前 30 秒到开始后 10 分钟窗口内提醒一次，`notifiedAt` 去重 | 没有推送、没有常驻服务 |
| 录制 | 按当前线路录制；HLS 落成目录（`index.m3u8` + 分片），`EXT-X-MAP` 写 init 段，AES-128 解密后落明流 | 落 App 外部私有目录 `Records/`，目前没有录制列表 / 回放 / 删除入口 |

### 2.6 播放与音画

- **换线状态机**：起播无数据 3.5s、有数据最多等 24s、播放中 6s 无数据、位置冻结 8s 先回直播边缘（第二次换线）、整轮 3 轮 / 60s、轮间 1.2s；4xx 直接换线；同线瞬时错误 2 次。参数与 [四端统一策略](../playback/tv-live-playback-policy-2026-12.md) 一致。
- **时移**：已主动移除。代码注释写得很清楚：暂停冻住画面后没有进度条 / 回直播按钮，用户会以为卡死。
- **音效**：原声 / 转 5.1 / 对白增强三档；另有「轻声也听得清 / 响度均衡 / 低音增强 / 夜间模式」四项，由 `TvToneProcessor` 每 24 个 buffer 热加载，直播中也生效；声道测试 30 秒。
- **画质**：原画 / 影院 / 鲜艳三档，通过 `MediaCodecVideoRenderer.setVideoEffects` 做 GL 调色；预览页与全屏共用同一套参数。
- **画面**：等比 / 铺满 / 拉伸，画面缩放 100 / 97 / 94%，夜间护眼，字幕字号。
- **音频输出**：Media3 默认解码成 PCM，`SurroundUpmixProcessor` 只处理 16bit 双声道并强制 6 声道；**没有压缩音频直通**（AC3 / EAC3 / DTS / TrueHD 不会以码流送进功放）。这是本地影院要补的核心能力之一。

---

## 3. 在线影院现状

### 3.1 源与聚合

- 内置 10 个站点（`assets/luma_cinema.json`）：量子、360、无尽、红牛、FoFo、爱看片片、魔都、无水印、鸭鸭、Kubb。
- 适配器：maccms（`provide/vod`）、iKanPP（JSON-LD `TVSeries`）、FoFo（服务端渲染）、Kubb；不同类型源分别补齐 `type_id` / `typeName` 与集数。
- 聚合：十源并发，同名归并成一张卡（`mergeKey`：去括号、去季数、去标点）；卡片保留各源 `hits`，可换源。
- 缓存：内存 + 磁盘片单缓存（`TvCinemaCacheStore`，单栏留 900 条），90 秒内不重复撞源；切走也继续补齐第 2–3 页。

### 3.2 首页与频道

- 首页是纵向「杂志页」（`CinemaMosaicScreen`）：16:9 主推 + 竖版次主推、精选条、榜单行、海报墙、竖排信息流、七列周历；每类栏目用不同板块组合。
- 15 个栏目：推荐、电影、电视剧、综艺、纪录片、演唱会、动漫、动画片、短剧、体育、少儿、音乐、资讯、游戏、解说；默认只放 9 个日常栏目，其余从「频道」面板自选。
- 频道页：源站真实分类树驱动的筛选（类型 / 地区 / 年份 / 排序），筛选按栏目独立记忆并落盘；「套用到全部」只同步地区 / 年份 / 排序。
- 长按「筛选」清空当前栏目筛选；顶栏筛选按钮带摘要角标。

### 3.3 详情与搜刮

| 层 | 现状 |
|---|---|
| 源站字段 | 苹果 CMS 82 字段里的 20+ 已映射（`vod_sub` / `vod_blurb` / `vod_score` / `vod_duration` / `vod_pubdate` / `vod_total` / `vod_isend` / `vod_weekday` / `vod_hits` / `vod_pic_slide` / `vod_pic_screenshot` / `vod_douban_id` / `vod_douban_score` / `vod_writer` 等） |
| 外部资料 | TMDB（`api.tmdb.org`）、豆瓣 rexxar（条目 / 评分 / credits / photos / 推荐 / 人物作品）、优酷搜索、爱奇艺搜索、B 站番剧、AniList、TVmaze |
| 匹配 | 片名清洗 + 多路召回 + 打分 + 否决规则 + 集数校验；低置信度整块不显示，宁缺勿滥 |
| 详情渲染 | 头图轮播（TMDB 横图 → 源站横图 / 剧照 → 豆瓣剧照 → 海报模糊铺底）、双评分、简介分层、演职员头像、分集标题与剧照、四级推荐、剧照墙、预告 / 花絮分组、重新匹配、资料出处标签 |
| 缓存 | 详情内存 16 / 磁盘 40 条，20 分钟内直读、7 天内先铺旧数据再后台刷新；豆瓣 / TMDB 7 天；补充源 24 小时；未匹配 10 分钟 |

### 3.4 搜索、收藏、预约与足迹

- 搜索是整屏五栏：站内 / 豆瓣 / TMDB / 优酷 / B站，五个源并行，谁先回先铺谁；每栏光标独立记忆。
- 站内搜索十源并发 + 同名归并；资料栏条目点开直接进详情，后台再找源（不再先等 9 秒）。
- 收藏 100 条、预约 40 条，分开淘汰；收藏页光标停到条目时后台回查可播性。
- 足迹走 `TrailStore`，按「片名归并键」记，同名跨源共享一条；影视记进度与集索引，直播只记台与时间。
- 预约巡检：进影院 8 秒后后台扫一遍预约条目（最多 8 部，12 小时最多一轮），找到可播弹一次 Toast；应用关闭时没有推送。

### 3.5 播放器

- 点播 OSD：进度条（帧预览 + 按住加速）、选集（7×3 分页）、倍速（0.5×–2×）、内嵌字幕轨面板、切源、详情、画面比例、音效面板、音轨面板。
- 片头 / 片尾：只在时间窗口出现「跳过片头 / 跳过片尾」；**片头固定跳到 100 秒，片尾在最后 150 秒出现**，不是按剧标记，也没有自动检测。
- 进度：每 15 秒回报一次；暂停 / 退出补报；自动下一集倒计时。
- 失败处理：起播 12 秒未起来交给外层换源；播放中卡住有重试与切源提示；不出现永久转圈。

---

## 4. 缺口清单

> 优先级按「影响观看闭环」排：P0 = 影响主路径；P1 = 影响日常体验；P2 = 锦上添花或依赖外部条件。

### 4.1 电视直播

| 优先级 | 缺口 | 代码事实 | 影响 | 建议 |
|---|---|---|---|---|
| P0 | 录制没有管理入口 | `TvRecorder` 只负责录；`TvMePanel` 只有一行说明，没有列表 / 回放 / 删除 | 录完找不回来，等于半成品 | 增加「我的 › 录制」页：列表、时长、体积、续播、删除、打开所在目录 |
| P0 | 预约只在应用内提醒 | `TvLive` 明确注释「应用被杀掉时不做后台唤醒」 | 电视休眠 / 退出后预约无意义 | 二选一：常驻前台服务 + 通知，或改成「到点自动切台」的应用内守护 |
| P1 | 无多画面 / 画中画 | 全仓无相关实现；频道面板只有单列 | 体育赛事 / 新闻场景弱于 TiviMate | 先做 2×2 多画面（4 路静音预览，OK 放大），再做画中画 |
| P1 | 时移缺失 | 已主动移除，无进度条 / 回直播按钮 | 直播暂停、回拖不可用 | 不做假暂停；若要时移，按「回看窗口 + 本地缓冲」单独设计，和回看共用一套 |
| P1 | 频道管理只有收藏 / 最近 | 无自定义排序、隐藏、重命名、自建分组 | 550 台里找台仍依赖分类 | 增加频道编辑：置顶、隐藏、自建分组、台号 |
| P1 | 回看依赖源模板 / 央视 | 源没声明 `catchup-source` 且非央视时只能提示「没有回看」 | 部分台永远没有回看 | 接入更多官方回看（卫视自有平台）或统一走「延时直播」 |
| P2 | 直播无音轨 / 字幕选择 | 点播有音轨 / 字幕面板，直播分支不显示这两项 | 多语种频道无法切音轨 | 直播也开音轨面板；内嵌字幕有就列出 |
| P2 | 直播无弹幕 | 无实现 | 与在线影院一致，不是直播刚需 | 与影院弹幕一起做，不单独铺 |
| P2 | 弱网 / 死线路未真机复测 | 策略文档明确「未验证」 | 参数是否合适缺少设备证据 | 在 Z9X + 弱网环境跑 §7 的 8 条验收用例并回填 |

### 4.2 在线影院

| 优先级 | 缺口 | 代码事实 | 影响 | 建议 |
|---|---|---|---|---|
| P0 | 没有下载 / 离线缓存 | 全仓无下载队列；只有直播录制 | 断网、夜间限速时看不了 | 先做「单集缓存到本机」（HLS 录制思路复用），再做整季队列 |
| P0 | 无音频直通 | `DefaultAudioSink` 未设置 `AudioCapabilities`；上混处理器强制 6ch PCM | 5.1 / 7.1 / Atmos 到不了功放 | 与本地影院共用一套直通链路（见本地影院文档 §6） |
| P1 | 片头尾是固定秒数 | `TvPlayer` 跳到 100 秒 / 最后 150 秒 | 不同剧片头长度不同，跳不准 | 按剧保存片头尾标记 + 首次播放时手动标一次；自动检测后置 |
| P1 | 榜单不判可播 | 混合榜只做同名去重，不判断站内有没有源 | 点进去可能是「仅资料」 | 榜单条目光标态回查（复用 `findCard(background=true)`），或加「只看站内可播」开关 |
| P1 | 跨源续看只按集索引 | `TrailEntry` 存 `index` + `positionMs`，同名归并但集序可能不同 | 换源后可能对到另一集 | 续看键改为「季 + 集号」优先，索引兜底 |
| P1 | 无自定义清单 / 播放列表 | 只有收藏与预约 | 无法按「周末片单」「陪孩子看」组织 | 增加轻量清单（名称 + 条目），复用收藏存储 |
| P1 | 无家长锁 / 分级过滤 | 有分级字符串，但没有过滤入口 | 儿童场景不可控 | 复用抓取到的 certification，做 4 档过滤 + PIN |
| P2 | 无弹幕 | 全仓无实现 | 与国内流媒体体验有差距 | 先接单一弹幕源，按片名 + 集号匹配，默认关闭 |
| P2 | 无投屏 / 手机推片 | TV 只做被控端，没有接收推片 | 手机选片后还要在电视上再找一次 | 手机端把 `cinema:{key}` 推给 TV，TV 直接进详情 |
| P2 | 无 AI 对话 | 只有语音指令（搜片 / 切台） | 找片仍靠关键词 | 接主机 `/v1` 助手，先做「一句话找片」 |
| P2 | 无观看统计 / 口味推荐 | 首页榜单是公共榜 | 千人一面 | 用足迹做本机口味加权，先在「猜你喜欢」试 |

### 4.3 横向（设置、数据、可观测）

| 项 | 现状 | 建议 |
|---|---|---|
| 隐藏设置 | 频道清单缓存开关、有效期、节目单有效期、影院片单缓存 4 项有存储无入口 | 在「我的 › 数据与缓存」补 4 行，别让用户只能忍 |
| 功能拾起开关 | 「网络资源 / 网络存储 / 遥控」关闭后不改变首页 | 要么接线过滤来源行，要么移除 |
| 录像 / 缓存体积 | 只显示部分体积 | 统一「存储」页：录制、片单、台标、EPG、图片缓存各一行 |
| 诊断 | `TvDiag` 有记录，但没有导出入口 | 设置里加「导出诊断」，排查换线 / 匹配问题 |

---

## 5. 与竞品、其它端的差距

| 维度 | TiviMate / 芝杜 | Mac 影院 | 本端现状 |
|---|---|---|---|
| 直播频道管理 | 分组、排序、隐藏、台号、多画面 | 不做直播为主 | 分类 + 收藏 / 最近，缺编辑与多画面 |
| 直播时移 | 支持 | 支持 | 已移除 |
| 回看 | 源模板 + 官方 | 源模板 | 源模板 + 央视官方 |
| EPG | 多源、可换、节目提醒 | 单源为主 | 三路 feed，已归一 |
| 本地影院 | 芝杜：海报墙 + NFO + 原盘 | 完整（扫描 / 刮削 / 播放 / 字幕 / 原盘） | 占位 |
| 点播播放器 | Infuse：直通、HDR、字幕、片头尾 | 直读 / remux / 转码 / DV 映射 | Media3 硬解，无直通、无原盘 |
| 刮削 | 芝杜：TMDB / TVDB / 本地 NFO | TMDB / 豆瓣 / TVDB + NFO | 在线影院已具备，本地未接 |

结论：**直播与在线影院的「广度」已经够了，接下来补「深度」；本地影院是唯一还空着的核心入口。**

---

## 6. 下一步

1. 按本文 §4.1 / §4.2 的 P0 先收口：录制管理、预约守护、下载缓存、音频直通。
2. 启动本地影院：第一阶段只做「接入闭环」——首次接入向导、四个切换入口（源 / 栏目 / 筛选 / 搜索）、目录浏览与试播；扫描、刮削、海报墙整体后移到第二阶段。源面板内部再按 网盘 / 网络存储 / 本机 / 主机 分组。网盘优先移植 Mac 已有的扫码流程：阿里 / 夸克 / 115 纯扫码，百度走 OAuth 或 Cookie。详见 [Android TV 本地影院实现方案](tv-local-cinema-implementation-2026-12.md)。
3. 本地影院落地后，把「在线影院 + 本地影院」统一成一个 `影院` 入口的两个来源：同一个详情页、同一套续看、同一套筛选，而不是两套界面。

---

## 附录：代码索引

| 主题 | 位置 |
|---|---|
| 模式与入口 | `Luma.Android/tv/src/main/kotlin/ai/luma/android/tv/TvApp.kt`、`data/TvPrefs.kt` |
| 直播主逻辑 | `live/TvLive.kt`、`live/LiveChannelPanel.kt`、`live/LiveGuidePanel.kt` |
| 直播播放器 | `player/TvPlayer.kt`、`player/TvPlayerOsd.kt`、`player/TvAudio.kt` |
| EPG | `data/TvEpg.kt`、`core/TVEPGMatching.kt`、`core/M3U.kt`（含 XMLTV 解析） |
| 播放列表 / 频道缓存 | `core/M3U.kt`、`data/TvChannelCache.kt` |
| 预约 / 录制 | `data/TvBookings.kt`、`data/TvRecorder.kt` |
| 影院聚合 | `cinema/TvCinemaRepository.kt`、`cinema/TvCinemaModels.kt` |
| 影院资料源 | `cinema/TvTmdbPeople.kt`、`TvDouban.kt`、`TvYouku.kt`、`TvIqiyi.kt`、`TvBilibili.kt`、`TvForeignMeta.kt`、`TvMetaSupplement.kt` |
| 影院首页 / 墙 / 详情 | `TvCinemaHome.kt`、`TvCinemaShelf.kt`、`TvCinemaDetail.kt`、`TvCinemaPanels.kt` |
| 搜索 / 人物 | `TvCinemaSearch.kt`、`TvCinemaCast.kt`、`search/TvGlobalSearch.kt` |
| 设置 | `settings/` 下 9 个页面、`data/TvPrefs.kt` |
| 已有 SMB 客户端（未接线） | `TvSmb.kt`（smbj + `SmbDataSource`） |