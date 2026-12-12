# 电视端播放参数对照与合理性审计（直播 / 影院点播）

- 版本：v1.0（2026-12-12）
- 适用：Android TV（Z9X / Android 9）；对照 macOS / iOS 同名策略
- 关联：[电视直播播放与换源策略](tv-live-playback-policy-2026-12.md)、[Z9X 真机实验记录](../product/luma-android-tv-z9x-lab-2026-12.md)、`Luma.Android/tv/src/main/kotlin/ai/luma/android/tv/player/TvPlayer.kt`、`Luma.Android/tv/src/main/kotlin/ai/luma/android/tv/player/VodPrefetchRelay.kt`

## 1. 结论先行

1. 直播与影院共用同一个播放层（`TvPlayerSurface`），但**参数按 `isLive` 分两套分支**，播放器实例也按 `isLive` 重建，所以数值不会互相覆盖。
2. 真正的共享只有三处：设备级偏好（音效 / 画幅 / 画质 / 夜间 / 字幕大小）、诊断日志、以及同一份恢复逻辑（`resumeTarget`）。前两者是有意为之，第三者对回看是净收益。
3. 现参数里 **有 3 处不合理、4 处需要收紧**，集中在点播：出画阈值太小、relay 分片等待与播放器读超时冲突、失败分片不重试。**这 3 项（P0）已于 2026-12-12 落地并在 Z9X 实测：连续 3 分 35 秒 0 次卡顿。** 点播侧另有 4 处收紧（P1）同日落地：播放器重试 1 次 / 800ms、判死窗口 20s、慢线 1500ms / 90s、变体先按分辨率再按码率。直播侧除了“两套慢速判定可能重复计数”，其余与四端统一策略一致，不建议动。
4. 需要新增的参数共 11 项，优先级最高的是“点播出画前先攒 2 片”和“relay 失败分片可重试”——这两项直接决定用户是否还会看到“点开先卡一下 / 卡在某分钟过不去”。

## 2. 两条链路

```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 980 430" width="100%" role="img" aria-label="直播与影院播放参数链路">
  <defs>
    <marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">
      <path d="M0,0 L10,5 L0,10 z" fill="#94a3b8"/>
    </marker>
  </defs>
  <rect x="0" y="0" width="980" height="430" fill="#0f1115"/>

  <text x="24" y="34" fill="#e8eaf0" font-size="15" font-weight="600">共用播放层 TvPlayerSurface</text>
  <rect x="24" y="46" width="932" height="34" rx="8" fill="#171a21" stroke="#2a2f3a"/>
  <text x="40" y="68" fill="#98a1b5" font-size="12">player = remember(soundMode, isLive, pictureMode) · 按 isLive 重建 · 计数全部 remember(url) 归零 · 元素级偏好共享</text>

  <!-- 直播 -->
  <text x="24" y="118" fill="#7dd3a8" font-size="13" font-weight="600">直播 / 回看（isLive=true）</text>
  <rect x="24" y="132" width="210" height="62" rx="8" fill="#13201a" stroke="#2f5a45"/>
  <text x="38" y="154" fill="#cfe9dc" font-size="11">缓冲 3s / 30s / 200ms / 700ms</text>
  <text x="38" y="172" fill="#8fb8a3" font-size="11">connect 3s · read 6s</text>
  <text x="38" y="188" fill="#8fb8a3" font-size="11">窗口偏移 9s</text>

  <rect x="258" y="132" width="230" height="62" rx="8" fill="#13201a" stroke="#2f5a45"/>
  <text x="272" y="154" fill="#cfe9dc" font-size="11">看门狗：3.5s 无请求 / 24s 未出画</text>
  <text x="272" y="172" fill="#8fb8a3" font-size="11">播放中 6s 无数据 · 冻结 8s 回边缘</text>
  <text x="272" y="188" fill="#8fb8a3" font-size="11">第二次冻结 → 换线</text>

  <rect x="512" y="132" width="220" height="62" rx="8" fill="#13201a" stroke="#2f5a45"/>
  <text x="526" y="154" fill="#cfe9dc" font-size="11">换线：下一条 → 3 轮 / 60s</text>
  <text x="526" y="172" fill="#8fb8a3" font-size="11">4xx 直接换 · 同线静默重试 2 次</text>
  <text x="526" y="188" fill="#8fb8a3" font-size="11">慢线：60s 内 2 次 ≥800ms</text>

  <rect x="756" y="132" width="200" height="62" rx="8" fill="#13201a" stroke="#2f5a45"/>
  <text x="770" y="154" fill="#cfe9dc" font-size="11">线路记忆 / 频道健康</text>
  <text x="770" y="172" fill="#8fb8a3" font-size="11">慢线屏蔽 · 连续 3 次失效移除</text>
  <text x="770" y="188" fill="#8fb8a3" font-size="11">回看：每线路拼模板</text>

  <line x1="234" y1="163" x2="256" y2="163" stroke="#94a3b8" stroke-width="1.4" marker-end="url(#a)"/>
  <line x1="488" y1="163" x2="510" y2="163" stroke="#94a3b8" stroke-width="1.4" marker-end="url(#a)"/>
  <line x1="732" y1="163" x2="754" y2="163" stroke="#94a3b8" stroke-width="1.4" marker-end="url(#a)"/>

  <!-- 影院 -->
  <text x="24" y="248" fill="#f2c07a" font-size="13" font-weight="600">影院点播（isLive=false）</text>
  <rect x="24" y="262" width="210" height="76" rx="8" fill="#211a12" stroke="#5a4526"/>
  <text x="38" y="284" fill="#f3e3c9" font-size="11">缓冲 4s / 40s / 400ms / 900ms</text>
  <text x="38" y="302" fill="#c9ac82" font-size="11">connect 5s · read 15s</text>
  <text x="38" y="320" fill="#c9ac82" font-size="11">判死 12s / 1 轮</text>

  <rect x="258" y="262" width="230" height="76" rx="8" fill="#211a12" stroke="#5a4526"/>
  <text x="272" y="284" fill="#f3e3c9" font-size="11">并行预取 relay（仅 .m3u8 + 未加密 TS）</text>
  <text x="272" y="302" fill="#c9ac82" font-size="11">5 路并发 · 窗口 48 片 ≈ 96s</text>
  <text x="272" y="320" fill="#c9ac82" font-size="11">本机 127.0.0.1 供片 · 分片等待 25s</text>

  <rect x="512" y="262" width="220" height="76" rx="8" fill="#211a12" stroke="#5a4526"/>
  <text x="526" y="284" fill="#f3e3c9" font-size="11">单线路：只提示切源，不重播</text>
  <text x="526" y="302" fill="#c9ac82" font-size="11">60s 内卡 6 次 → 交外层自动换源</text>
  <text x="526" y="320" fill="#c9ac82" font-size="11">续接 resumeTarget · 进度 15s 落盘</text>

  <rect x="756" y="262" width="200" height="76" rx="8" fill="#211a12" stroke="#5a4526"/>
  <text x="770" y="284" fill="#f3e3c9" font-size="11">多源面板 / 选集</text>
  <text x="770" y="302" fill="#c9ac82" font-size="11">换源带当前进度</text>
  <text x="770" y="320" fill="#c9ac82" font-size="11">播完 10s 倒计时下一集</text>

  <line x1="234" y1="300" x2="256" y2="300" stroke="#94a3b8" stroke-width="1.4" marker-end="url(#a)"/>
  <line x1="488" y1="300" x2="510" y2="300" stroke="#94a3b8" stroke-width="1.4" marker-end="url(#a)"/>
  <line x1="732" y1="300" x2="754" y2="300" stroke="#94a3b8" stroke-width="1.4" marker-end="url(#a)"/>

  <rect x="24" y="368" width="932" height="40" rx="8" fill="#141a24" stroke="#31405a"/>
  <text x="40" y="393" fill="#a9c1e0" font-size="11.5">交叉点：回看 isLive=false 会被 relay 接管；同一播放层切回直播时必须 stop()（已修）。设备级偏好与诊断日志本来就共享。</text>
</svg>
```

## 3. 参数现状与落点

| 维度 | 直播 / 回看 | 影院点播 | 落点 |
| --- | --- | --- | --- |
| 最小缓冲 / 上限 | 3s / 30s | 4s / 40s | `TvPlayer.kt` LoadControl |
| 出画所需缓冲 | 200ms | 400ms | 同上（第 3、4 参） |
| connect / read | 3s / 6s | 5s / 15s | `DefaultHttpDataSource.Factory` |
| 分片重试 | 2 次 / 300ms | 2 次 / 300ms | `DefaultLoadErrorHandlingPolicy(2)` |
| 起播看门狗 | 3.5s 无请求、24s 硬截止 | 无 | `LaunchedEffect(buffering,…)` 首行 `if (!isLive) return` |
| 播放中看门狗 | 6s 无数据 | 无 | 同上 |
| 位置冻结 | 8s → 回边缘；再冻结换线 | 无 | `LaunchedEffect(player, isLive, …)` |
| 直播窗口偏移 | 9s | — | `MediaItem.LiveConfiguration` |
| 空转判死 | 3 轮 / 60s，轮间 1.2s | 1 轮 / 12s | `advanceLine()` 与 `onPlayerError` |
| 慢线 | 60s 内 2 次 ≥800ms → 换线（每台 1 次） | 单线路：只提示；6 次 → 交外层换源 | `onPlaybackStateChanged` 卡顿块 |
| 换源/换线粒度 | 每线路 headers、跨源同名台 | 单线路为主，多源面板 | `lineUrls` / `headersByLine` / `vodSources` |
| 进度 | 直播无；回看有 | 15s 落盘 + 重装续接 | `startPositionMs` / `onProgress` / `resumeTarget` |
| 并行预取 | 不接管 | 仅 `.m3u8` + 未加密 TS | `VodPrefetchRelay.start()` 的 5 个门槛 |

## 4. 合理性判断

判定口径：**合理**＝有实测或明确机制支撑，建议保留；**偏紧/偏松**＝与已知实测不匹配，建议调整；**冲突**＝两处参数互相打架。

### 4.1 直播侧

| 项 | 判定 | 依据 |
| --- | --- | --- |
| 缓冲 3s / 30s | 合理 | 源分片 8~17s，30s 约两片；再大只增加换台延迟 |
| connect 3s / read 6s | 合理 | 死线路要 3 秒内暴露；实测断流均在此窗口内被看门狗抓到 |
| 3.5s / 24s / 6s / 12s 看门狗 | 合理 | 与《四端统一策略》一致，真机换台 4/4 出画、0 次换线；冻结判定 8s→12s（2026-12-12，电视上 8s 误判太多） |
| 9s 窗口偏移 | 合理 | 用 9s 换掉“贴着 edge 放”的欠载；4K 源沿用同一值，未单独实测 |
| 3 轮 / 60s | 合理 | 线路多的台不会被单条拖死 |
| 慢线 2s × 3 / 120s（45s 预热） | 合理 | 旧值 800ms × 2 / 60s 在电视上「卡两下就换台」，用户明确反馈太狠；2s 仍远大于正常抖动 |
| 回看也走同一套阈值 | 合理 | 回看是 VOD 清单但线路同源，超时与换线复用不会误伤 |
| 慢速判定双入口 | 偏松 | `loadDurationMs ≥ 15s`（连续两段）与“播放中 6s 无数据”可能对同一次故障各计一次；目前靠慢线一次性开关（每台只换一次）兜住 |

### 4.2 点播侧

| 项 | 判定 | 依据 / 后果 |
| --- | --- | --- |
| 缓冲 4s / 40s | 合理 | 按 2s 分片算 40s = 20 片；预取窗口 48 片，仍留 28s 提前量 |
| **出画 400ms** | **偏紧 → 已改 3.9s** | relay 下首片仍需 1.7–3.6s，实测起播 4 秒内必然先卡一次（3619ms / 5592ms）。改为攒两片再出画后复测：起播 3832ms、连续 3 分 35 秒 0 次卡顿 |
| **relay 分片等待 25s** | **冲突 → 已改 10s** | 播放器 read timeout 只有 15s，15s 就先报错重装 relay；上限定为 10s，连接/读超时同步收到 6s / 10s |
| **失败分片不重试** | **偏紧 → 已改 2 次** | 一个分片一失败就被 `failed` 永久标记，这一分钟直到重装 relay 都播不过去；现在同片重试 2 次（间隔 1s）仍失败才标死 |
| 分片重试 2 次 / 300ms | 偏紧 | 300ms 对本地 relay 的 502 是连撞三次；点播更适合 1 次 / 800ms |
| 判死 1 轮 / 12s | 偏紧 | relay 起播实测 4.3–6.9s（含 1–2s 拉清单），留 12s 余量太小 |
| 慢线 800ms × 2 / 60s | 偏紧（阈值） | relay 命中时本机读 30–80ms，>800ms 说明在等上游；但单次 800ms 抖动不该算“慢线”。建议 1500ms / 90s |
| 单线路不重播 + 6 次换源 | 合理 | 避免“从头再来”和无限重播 |
| 续接阈值 5s、上报 15s | 合理 | 最多丢 15s 进度；重装与换源都能续接 |
| 预取 5 路 / 48 片 | 合理 | 实测单连接 2Mbps → 5 路聚合 3.9–6.8Mbps；磁盘约 22MB |
| 变体选择 4.5Mbps 上限 | 偏松 | 清单里的 BANDWIDTH 常是假值（实测写 128），当前“区间内取最高，否则取最低”对只有 4K 档的片会选 4K。应按 RESOLUTION 高度 ≤1080 优先 |

### 4.3 交叉项

| 项 | 判定 | 说明 |
| --- | --- | --- |
| 播放器按 `isLive` 重建 | 合理 | 两套 LoadControl 不会同时存在；重建顺带释放旧 AudioSink，规避老固件端口死锁 |
| 计数器 `remember(url)` | 合理 | 换台 / 换片归零，不跨内容累计 |
| 设备级偏好共享 | 有意为之 | 音效 / 画幅 / 画质 / 夜间 / 字幕大小，改完两端同时生效 |
| 回看 → 直播时 relay 未停 | 已修 | 只在 VOD 分支 stop 会漏；现在 else 分支也会停，避免占端口与缓存 |
| 回看是否该走 relay | 待实测 | Referer/UA 已随 relay 转发；央视回看分片若需 Cookie 组合，需单独验证 |

## 5. 还缺哪些参数

按优先级排序；“现状”一列是当前写死的值。

| 优先级 | 参数 | 现状 | 建议 | 为什么需要 |
| --- | --- | --- | --- | --- |
| ~~P0~~ 已落地 | ~~点播出画所需缓冲~~ | ~~400ms~~ → **3.9s** | 攒两片再出画 | 消掉“点开先卡 3.6s”；实测改后起播 3832ms，3 分 35 秒 0 卡顿 |
| ~~P0~~ 已落地 | ~~relay 分片等待上限~~ | ~~25s~~ → **10s** | ≤ 播放器 read timeout − 5s | 与播放器超时对齐，不再出现“本机等 25s / 播放器 15s 已重装” | 
| ~~P0~~ 已落地 | ~~分片失败重试~~ | ~~无~~ → **2 次 / 1s** | 仍失败才标死 | 单次 5xx 不再让整分钟播不过去 |
| ~~P1~~ 已落地 | ~~点播分片重试策略~~ | ~~2 次 / 300ms~~ → **播放器 1 次 / 800ms**（relay 内部分片仍 2 次 / 1s） | 只补一次、退避等上游 | 本地 502 连撞三次没有意义，退避更能等上游恢复 |
| ~~P1~~ 已落地 | ~~点播判死窗口~~ | ~~1 轮 / 12s~~ → **1 轮 / 20s** | 1 轮 / 20s | 起播实测已占 4–7s |
| ~~P1~~ 已落地 | ~~点播慢线阈值~~ | ~~800ms / 60s~~ → **1500ms / 90s** | 1500ms / 90s | 本地读 30–80ms，800ms 属于误报区间 |
| ~~P1~~ 已落地 | ~~变体选择依据~~ | ~~码率区间~~ → **先按分辨率 ≤1080p，再按码率** | 分辨率优先 | 清单 BANDWIDTH 不可信，防止误选 4K |
| P2 | 预取并发 | 固定 5 | 按首 6 片实测吞吐在 4–6 之间取 | 不同 CDN 的“单连接限速”不同，固定值在弱源上偏慢、在强源上偏多 |
| P2 | 预取磁盘上限 | 逻辑上 48 片 | 显式上限（80 片 / 40MB） | 4K 分片体积大时，避免缓存目录超预期 |
| P3 | 点播预取开关 | 无 | 设置项“并行加速”，默认开 | 老机器 / 弱网下给用户一个关掉的出口 |
| P3 | 直播窗口偏移可配 | 固定 9s | 按清单 TARGETDURATION 自适应（2s 分片用 4s） | 低延迟源不必固定吃 9s 延迟；需先有 2s 分片的直播源实测 |

不建议增加（避免过度设计）：播放器内 ABR 重写清单、多 CDN 竞速、按片源记忆并发数、把每个阈值都做成用户可调。

## 6. 落地记录

1. **P0 已完成（2026-12-12）**：出画 3.9s、relay 等待 10s（connect/read 收到 6s/10s）、分片重试 2 次 / 1s。真机复测：relay 源起播 3832ms，连续 3 分 35 秒 0 次卡顿，预取 480 片时 `loadavg` 2.47。
2. **P1 已完成（2026-12-12）**：播放器重试点播 1 次 / 800ms（直播仍 2 次 / 300ms）、点播判死窗口 20s、点播慢线 1500ms / 90s、变体先按 `RESOLUTION` 高度 ≤1080 再取最高码率。同日顺手改掉两处续播损耗：relay 用 `startAt(positionMs)` 从目标分片开始预取；播放器改用 `setMediaSource(source, resumeTarget)` 直接以目标秒数起播，不再“先从头 READY 再 seek”二次缓冲。Z9X 干净复测（重启后只走一次续播）：起播 8068ms，之后 45 秒内只有 11ms / 17ms 两次毫秒级抖动，原先 4.6 秒的二次缓冲不再出现。
3. P2 / P3 等有 4K 片源与弱网样本后再动，避免凭猜测调参。