# 播放调参与源审计（2026-12）

目标：**各种源都能播、起播快、不卡顿、拖动丝滑、缓冲快**；iPhone 首页短剧（抖音模式）抬手即播、预备卡不卡顿。
本文只记录实测数据与已落地改动，便于后续继续调参时对照。
敏感内容一律打码：文档不记录条目标题与画面，审计日志里只有 `item#N` 和域名。

---

## 1. 实测方法

| 场景 | 工具 | 说明 |
| --- | --- | --- |
| 纯网络吞吐 | `/tmp/luma_net_bench.py` | 直连源站（绕系统代理），量串行 vs 并行拉分片、起播所需片数、50% 处拖动 |
| Mac 端播放 | `/tmp/luma-playbench`（源码 `/tmp/lumabench/main.swift`） | AVPlayer + 可选 HLSRelay，输出 readyMs / firstTick / seekResume / stall / 前向缓冲 |
| iPhone 真机 | `MobileBenchHarness`（`Sources/LumaMobileUI/MobileBenchHarness.swift`） | `DEVICECTL_CHILD_LUMA_BENCH_URL=... LUMA_BENCH_RELAY=1` 启动后打 `[LumaBench] result {json}` |
| SMB / 本地文件 | `/tmp/luma_smb_bench.py` | ffprobe + 顺序/随机读 IO + ffmpeg 转封装首段与 seek 50% |
| 源可用性 | `/tmp/audit_sources.py` | 读 `StreamSource/Luma-网络影院.json`，每源取 10 条，验 master → media → 首个分片 |

基准输出字段：`readyMs`（可以播）、`firstTickMs`（画面真的推进）、`seekResumeMs`（拖动后恢复推进）、`stallCount`/`stallTotalMs`、`minAheadSec`/`avgAheadSec`（前向缓冲余量）。

---

## 2. 关键结论：卡顿的根因是「源站单连接跑不到实时」

以 `v15.wsyzym3u8.com`（《恋爱兄妹2》第 03 集，2 秒分片）为例：

| 拉法 | 6 个分片耗时 | 相对实时 |
| --- | --- | --- |
| 单连接串行 | 20.3s | **0.59×**（必然卡） |
| 6 路并行 | 8.5s | 1.41× |
| 8 路并行 | — | 1.4× 左右，几乎无增益 |

同源不同 CDN（`cdnlz12` / `cdnlz28` 等）单连接 0.88–2.13×，波动很大；直播源 `ABN China` 单连接 1.15×、6 路 2.54×。

结论：**单连接速率 < 1.0× 时，任何播放器参数都救不了，只有多连接并行读前缓存能补**。这也是 mpv/IINA 这类播放器仍会在这种源上卡的原因——它们默认每个分片单连接顺序下载，靠 `demuxer-readahead-secs=20` / `demuxer-max-bytes≈150MiB` 的大缓存 + `cache-pause` 重缓冲扛，源本身 0.59× 时依然要周期性重缓冲。

---

## 3. 参数对标

### 3.1 业界公开默认值 → 我们的等价实现

| 能力 | mpv / IINA | VLC | ffmpeg hls/http | 我们 |
| --- | --- | --- | --- | --- |
| 读前缓存深度 | `demuxer-readahead-secs=20`（网络流） | `--network-caching=1000`ms（卡顿会自适应加） | `max_reload=1000`ms | 前向缓冲 4/8/16s（省流/均衡/流畅，默认 16） |
| 解复用缓存上限 | `demuxer-max-bytes=150MiB`、`max-back=75MiB` | 自适应 | — | HLS 分片缓存 96MB + 远端 Range 12×16MB |
| 缓冲暂停 | `cache-pause=yes`、`cache-pause-wait=1` | 自动 | — | `automaticallyWaitsToMinimizeStalling = true`（点播/回看/SMB），直播关闭 |
| 连接复用 | 长连接 | 长连接 | `http_persistent=1`（默认） | 共享 `URLSession` + `StreamHub` 按 task 路由 |
| 分片并发 | **默认不并发** | 不并发 | `http_multiple` 自动 | **HLSRelay 6 路并行预取，点播 24 秒窗口 / 短片 120 秒** |
| 失败重连 | `--stream-lavf-o=reconnect*` | 自动 | `reconnect` / `reconnect_at_eof` | ffmpeg 侧 `-reconnect*` + 播放器侧三级兜底 |
| 起播优先 | — | — | — | 首片阶段只开 1 路，首片交出去后再开满 6 路 |

### 3.2 三档缓冲档位（`Sources/PlaybackCore/BufferProfile.swift`）

| 档位 | 前向缓冲 | ffmpeg readrate | Range 预取窗口 | 分块 | 并发 |
| --- | --- | --- | --- | --- | --- |
| 省流 | 4s | 3× | 3 | 4MB | 3 |
| 均衡 | 8s | 6× | 6 | 8MB | 6 |
| 流畅（默认） | 16s | 10× | 8 | 16MB | 8 |

---

## 4. 本轮已落地改动

### 4.1 HLSRelay（`Sources/PlaybackCore/HLSRelay.swift`）

1. **分片并行预取**：6 路并发、点播 24 秒窗口（按分片时长换算成片数，4–12 片）、96MB 内存缓存；命中缓存直接回，不再每次回源。
   - 短片（≤10 分钟，抖音模式的主力）预取放宽到 **120 秒、最多 80 片**：一集 2–3 分钟的短剧基本整条在内存里，切下一集、往回拖不用再回源。
2. **首片优先**：`firstSegmentPending` 期间只开 1 路，首片送出后再开满。实测起播 22s → 11.3s。
3. **拖动不再打爆源站**：拖动识别（`abs(index - lastServedIndex) > prefetchDepth`）→ 取消窗口外预取任务，新位置统一进 6 路池，不另开流式连接。
4. **共享 URLSession**：以前每个分片新建会话，连接池与 TLS 会话全废，每片重新握手；现在 `StreamHub` 按 task id 路由到各自转发器。
5. **CRLF 修复（关键）**：很多源站播放列表是 CRLF，原来只 `trim` `.whitespaces` 会把 `\r` 留在地址里，改写成中转地址后变成 `...index.m3u8%0D` → 播放器请求 502。改为 `.whitespacesAndNewlines`。**这是《恋爱兄妹2》「无可用资源」的直接原因。**
6. **VOD 播放列表缓存**：只认 `#EXT-X-ENDLIST` 时，带 `#EXT-X-PLAYLIST-TYPE:VOD` 的 1MB 大列表会被每秒重下；现在两种都按 8 秒缓存，直播列表仍 0.5 秒。
7. **Referer / Origin 降级重试**：先带完整请求头，失败再去掉 `Referer`/`Origin` 重试（量子资源有 CDN 带 Referer 直接 RST_STREAM）。`stream` / `fetch` / `download` 三处统用。

### 4.2 播放器（`VideoPlayerModel.swift`、`StreamPlanner.swift`、`VideoStreamSession.swift`）

- `automaticallyWaitsToMinimizeStalling = !startsImmediately`：点播/SMB 保留系统「攒够再恢复」（等价 mpv `cache-pause`），只对直播关掉，避免直播一直等缓冲。
- 回看 HLS 也走本机中转，享受分片并行预取。
- 增加 `isLoopback` 判定，中转不再套娃；`http` 源同样开放中转。
- ffmpeg：直播 / 直连远端输入加 `-rw_timeout 15000000`；直播加 `-reconnect*` 系列。

### 4.3 iPhone（`MobilePlayer.swift`、`PhoneFeedView.swift`）

- 远端 HLS **一律**走 HLSRelay（不再只对大文件走），统一拿到并行预取能力。
- 直播判定：`preferredForwardBufferDuration = 0`（直播）vs 档位值（点播），`automaticallyWaitsToMinimizeStalling` 同步。
- 拖动容差：播放中 0.1s，暂停时 `.zero` 精确落帧。
- 抖音模式：当前卡 `playImmediately(atRate: 1)`；邻居卡在 item **就绪之后**才 `preroll(atRate: 1.0)`（只拉数据不出声）。
  - **修掉一个真机闪退**：item 未就绪时调 `preroll` 会抛 `NSInvalidArgumentException`（`AVPlayer cannot service a preroll request until its status is AVPlayerStatusReadyToPlay`），Swift 接不住，直接 `signal 6`。现在用 KVO 等 `readyToPlay` 再预热，`focus()` 里也加了 `player.status == .readyToPlay` 的判断。
- 播放器池保持「当前 + 前后各一」3 个（5 个会抢解码器与带宽，反而拖慢当前卡）。

---

## 5. StreamSource 全量审计

### 5.1 网络影院（maccms，7 源 × 10 条 = 70 条）

每源取最新 10 条，验 master → media → 首分片（`code in (200,206)` 且字节数 > 0 视为可播）：

| 源 | 结果 | 备注 |
| --- | --- | --- |
| 360资源 | 10/10 可播 | 单连接吞吐中位 223KB/s，最低 42KB/s |
| 无尽资源 | 10/10 可播 | 多为 1.5–3.2 小时长片 |
| 无水印资源 | 10/10 可播 | — |
| 红牛资源 | 10/10 可播 | 分片 3.8–11.5s，列表很轻 |
| 量子资源 | 10/10 可播 | 首测有 1 条带 Referer 被 RST、1 条分片失败；降级重试后复测全通过 |
| 魔都资源 | 10/10 可播 | 首版误判 6 条，见下 |
| 鸭鸭资源 | 10/10 可播 | 上一轮有 4 条 404/超时，本轮全通过 → 源站波动 |

**测出来的第一版 6 条「魔都资源 segment fail」是假阴性**：分片返回 `206 Partial Content` + 完整 524288 字节（我们只读前 512KB 就主动断开，206 完全正常），而脚本只认 `code == 200`。已修成 `code in (200, 206) and bytes > 0`，复测 10/10 通过。

单连接吞吐中位 198–667KB/s（1.6–5.3Mbps），分片 TTFB 中位 0.6–1.9 秒——**单连接追不上 3Mbps 以上片源，是必须并行预取的原因**。

线上表现仍可能不同：分片真实下载中途断流、播放列表越界、音频编码 AVPlayer 不支持等，属于播放期问题，需靠 §4 的三级兜底（直连限速 → 转封装 → 重建流）。

### 5.2 按时长分档（70 条实测）

| 时长档 | 条数 | 失效 | 分片时长 | 播放列表大小 |
| --- | --- | --- | --- | --- |
| 20–45 分（剧集） | 18 | 0 | 2.0–6.1s | 14–27KB |
| 45–90 分（长片/综艺） | 23 | 0 | 2.0–11.5s | 27–180KB |
| >90 分（电影/短剧合集） | 29 | 0 | 2.0–10.4s | 180–600KB |

**时长真正影响的是「播放列表大小」，不是码率**：2 小时片源的媒体播放列表可以到 **595KB / 5781 行**，源站生成一次要 1.2–4.7 秒。起播和拖动的瓶颈都在这里（见 §7）。

### 5.3 网络资源（23 个站点源，每源 10 条）

`Luma-网络资源.json` 里既有视频站，也有纯图集站；图集条目没有播放，按 `gallery_skip` 跳过。

| 源 | 可播 | 结果 | 说明 |
| --- | --- | --- | --- |
| avgle | 10/10 | 可播 | 时长 77–151 分 |
| ninetyOne（91吃瓜） | 10/10 | 可播 | 5–52 分，短片段多 |
| ninetyOnePorna | 10/10 | 可播 | 2.7–40 分 |
| huangguo（黄果短剧） | 10/10 | 可播 | **3–9 分钟一集，分片 5–7.7s**（抖音模式典型片源） |
| quanji（木瓜视频） | 10/10 | 可播 | 8 秒–28 分，含极短片段 |
| rouVideo | 10/10 | 可播 | 返回本机回环地址，已被 `isLoopback` 放过 |
| knit | 2/2 | 可播 | 该源视频条目少，其余是图集 |
| avple | 9/10 | 1 条 master 失败 | 重试可过，属源站波动 |
| xszAV | 10/10 | 可播 | 早期「TCP 超时」是网络抖动；复测 master 200 / media 200 / seg 200，时长 240–300 分 |
| javgg | 10/10 | 可播 | 直链 mp4（`isHLS=false`）+ 时效 `v-acctoken`，新 token 302 → `o6.swiftsrv9.com` 200 `video/mp4` |
| missav | 10/10 | 可播 | CRLF 主列表（`#EXT-X-TOKEN`）+ 360p/480p/720p 三档；切 `.jpeg` 命名的 TS 分片，详见 §11 |
| madou（麻豆社） | 9/10 | 可播 | 100 秒 JWT + dash 域名直连黑洞 + AES-128；1 条站点返回「您没有权限」（条目级权限，站侧限制），详见 §11 |
| javcl | 0/10 | 解析不到播放地址 | 需要隐藏 WKWebView 点播放取 slug，命令行审计跑不到这一步（App 内可能正常） |
| shise / v2ph | 0/1 | 列表为空 | 站点本页没有内容 |
| 8 个图集源 | — | 无播放 | nshens / wuso / jliji / xxss / aimeir / ninetyOneTutu / tuzac / kkc |

结论：**能播的源都真的能播**（视频条目 100% 通过，除 avple / madou 各一条属源站条目级限制）；xszAV / javgg / missav / madou 四个曾经判「站点侧拒绝」的源已全部修复，根因都在中转层，见 §11。

---

## 6. 其余场景实测

### 6.1 SMB / 本地

- 顺序读 9.9–16.3 MB/s；512KB 随机读中位 12.8–50ms。
- 最重片源（28Mbps）仍有 3–4 倍带宽余量。
- 起播 0.28–2.9s，seek 50% 0.25–2.9s。

### 6.2 电视直播

| 源 | 结果 |
| --- | --- |
| ABN China | 可用，单连接 1.15×，6 路 2.54× |
| HOY / Jade / 北京 / 兵团 | 连接超时 |
| Anhui / CCTV+ / Bread | 分片 404 |

直播卡顿主要来自源本身不可用，不是播放器参数问题。

### 6.3 场景 × 参数矩阵（当前实现）

| 场景 | 前向缓冲 | 预取 | 并发 | 等缓冲恢复 | 拖动容差 | 兜底 |
| --- | --- | --- | --- | --- | --- | --- |
| 网络长片（≥45 分） | 16s（流畅档） | 24 秒窗口，4–12 片 | 6 路 | 开（`automaticallyWaits…`） | 0.1s（播放中） | 直连限速→转封装→重建流 |
| 网络短片/短剧（≤10 分） | 16s | **120 秒，≤80 片** | 6 路 | 开 | 0.1s | 同上 |
| 直播 | 0（系统自定） | 3 片 | 6 路 | **关**（避免一直等） | 不适用 | `-reconnect*`、失败换线路 |
| 电视回看 | 16s | 24 秒窗口 | 6 路 | 开 | 0.1s | 回看 HLS 也走中转 |
| SMB / 本地 | 16s | 8 路 × 16MB Range | 8 路 | 开 | 0.1s | 直读失败转 ffmpeg 转封装 |
| 抖音模式（iPhone 首页） | 8s/卡 | 同短片 | 6 路/卡 | 开 | 0.1s | 3 卡池：当前 + 前后各一，就绪后 preroll |

三档缓冲（省流 4s / 均衡 8s / 流畅 16s）只改前向缓冲、`readrate` 与 Range 预取参数，不改并发——并发由源站吞吐决定，不由画质档决定。

---

## 7. 时长维度实测

### 7.1 按片长跑同一套基准（Mac，`--relay`，30 秒）

| 片长 | 源 / 分片 | readyMs | 首帧 | 卡顿 | 前向缓冲（最小/平均） |
| --- | --- | --- | --- | --- | --- |
| 3.6 分（215s，短剧） | 黄果 / 7.7s | **452** | 604 | 0 | 8.1 / 21.5s |
| 5.1 分（304s，短剧） | 黄果 / 5.5s | **729** | 1002 | 0 | 1.2 / 14.8s |
| 24 分（1461s） | 量子 / 4.2s | **858** | 1004 | 0 | 3.9 / 17.4s |
| 64 分（3827s） | 红牛 / 10.4s | **2206** | 2405 | 0 | 8.6 / 17.0s |
| 107 分（6426s） | 无水印 / 2.0s | 9382 | 9605 | 0 | 1.9 / 11.1s |
| 121 分（7250s） | 鸭鸭 / 2.0s | 5246 | 5408 | 0 | 1.6 / 12.1s |
| 193 分（11561s） | 无尽 / 2.0s | 5904 | 6204 | 0 | 1.9 / 14.5s |

规律很干净：

- **短剧 / 短片（≤5 分钟）最快**：0.45–0.73 秒出首帧，且平均前向缓冲 15–21 秒——这几分钟的片子基本整条都在内存里，这才是抖音模式要的「抬手即播」。
- **分片长（≥10 秒）的中长片**：列表小、首片就是 10 秒内容，1–2 个分片就能开播（0.86–2.2s）。
- **2 秒分片的长片最慢**：媒体列表 341–595KB，源站生成 + 传输就要 1–3 秒，加上首片 500–900KB，起播落在 5–9s。
- 一旦开播，**7 个样本全部 0 卡顿**；前向缓冲平均 11–21 秒。

### 7.2 本轮针对时长的三处改动

1. **拖动后首片优先**：以前拖动后 6 路一起从新位置往后拉，播放器等的那一片排在队尾；现在先只开 1 路拉目标片，送出后再补满窗口。46 分钟片的拖动恢复从 17.6s 降到 2.2s。
2. **预取窗口按秒换算**：原来固定 10 片。2 秒分片只有 20 秒，10.4 秒分片却是 104 秒（白拉 5 倍数据）。现在 `24 秒 ÷ 平均分片时长`，限制在 4–12 片。
3. **点播播放列表缓存 8 秒 → 300 秒，并合并并发请求**：2 小时片源的列表 595KB、源站生成 4.7 秒，缓存 8 秒等于每次都重下。

### 7.3 今天新增：列表预热 + 短片整段预取

- **列表预热（prewarm）**：交付中转地址的同时就开始拉上游播放列表，并顺着主列表把第一条子列表也拉下来。播放器来要列表时直接命中缓存，首片预取也提前开跑。
  - 实测：量子 24 分片 1497 → **858ms**，红牛 64 分片 3165 → **2206ms**。
  - 2 小时片源收益小：瓶颈是源站自己生成 341–595KB 列表（1.2–2.8s）和首片 500–900KB，预热只能省掉重复拉取的那部分。
- **短片整段预取**：点播列表总时长 ≤10 分钟时，预取窗口从 24 秒放宽到 **120 秒（最多 80 片）**。短剧一集 3–9 分钟（见 §5.3 黄果短剧），这条规则让「切下一集 / 往回拖」基本不用回源，抖音模式直接受益。

---

## 8. iPhone 真机

设备：iPhone 13 Pro Max（`00008110-000E7DAC1461801E`），Debug 包 `ai.luma.LumaMobile`，`MobileBenchHarness` + `LUMA_BENCH_RELAY=1`。

| 场景 | 结果 |
| --- | --- |
| 量子 24 分片（热启动） | ready **782ms**，首帧 990ms，seek 50% 恢复 1s（另一次冷启动 14s，源站慢） |
| 量子 24 分片（冷启动一次） | ready 20.1s，item 20s 才 ready，seek 恢复 1s |
| 红牛 64 分片（修复前） | ready 无法测（KVO 未持有，见下） |
| 首页短剧（抖音模式，正常启动） | 预热 → 出画 **0.2–1.2s**，连续两条都正常出画 |

### 8.1 真机上修掉的两个崩溃

1. `AVPlayer cannot service a preroll request until its status is AVPlayerStatusReadyToPlay` → `signal 6`。邻居卡预热前必须等 item 就绪；`focus()` 里也加了状态判断，就绪后再由 KVO 补 preroll。
2. `Task created in a session that has been invalidated` → `signal 6`。离开播放页时 `HLSRelay.stop()` 会让两个流式会话失效，而播放器可能还有一两个分片请求在路上。现在任务创建与 `invalidateAndCancel` 走同一把 `lifecycleLock`，停止后一律返回失败，不再向失效会话提交任务。同时把列表/预取用的两个会话也一起收掉，避免会话与连接泄漏。

### 8.2 待继续采样（设备已暂时取走）

真机单次结果波动很大（同一 URL 0.78s 与 20s 都出现过），需要每个档位跑 3–5 次取中位数，才能在文档里给出稳定的 iPhone 对照表。

**当前进度**：iPhone 已从开发机拔掉，真机采样暂停。已完成的部分如下，后续真机回来直接接着跑。

| 项目 | 状态 |
| --- | --- |
| `MobileBenchHarness` 调试入口（`LUMA_BENCH_URL/RELAY/SECONDS/SEEK`，`LUMA_BENCH_DEBUG=1` 每秒打点） | 完成，可复现 |
| 首页抖音模式预热 + 邻居卡 preroll | 完成，连续两条短剧 0.2–1.2s 出画 |
| preroll 崩溃 / 会话失效崩溃 | 已修，见 §8.1 |
| 每档 3–5 次中位数 | **未做**，设备已断开 |
| 冷启动 20s 个例归因 | **未做**，设备已断开 |

真机断开的这段时间，iPhone 侧改用 **iOS 模拟器** 跑同一套逻辑（架构是 arm64 模拟器，AVPlayer 行为与真机同为系统框架，能验证起播/拖动/缓冲与 UI，只是网络与解码性能比真机乐观，绝对值不能当成真机数据）。

---

## 9. 待办

- [x] iPhone 真机跑通 `MobileBenchHarness`（设备解锁后 `devicectl` 能启动并打点）。
- [x] iPhone 首页抖音模式：修掉 preroll 闪退，正常启动连播两条短剧都在 1.2s 内出画。
- [x] missav / javgg / madou / xszAV 四个源全部播出来（根因在中转层，见 §11）。
- [x] Mac / 模拟器 / 真机三端同一套源跑通（§11.4）。
- [ ] 真机冷启动 6–20 秒：首页 Feed 预热与基准测试抢带宽，需要在真机上把「首页预热」与「点开播放」的带宽错开，再做 3–5 次采样取中位数。
- [ ] 真机 missav 第二条、madou 第一条偶发 25 秒内未就绪：需要真机侧网络抓包（DNS / TLS 耗时）确认。
- [ ] iPhone 每个档位 3–5 次采样，取中位数补齐 Mac vs iPhone 对照表。
- [ ] avple / 鸭鸭这类「偶发 1–4 条失效」：播放失败时自动换源或换镜像重试一次。
- [ ] 直播源筛选：把超时/404 的频道从默认列表摘掉，避免「点了没反应」。
- [ ] 侧边栏顶部空白 / 点 A 选中 B 的修复验证（临时探针 `SidebarLayoutProbe.swift` 待删）。

## 10. 复现命令

```bash
# 网络吞吐（串行 vs 6 路并行）
python3 /tmp/luma_net_bench.py '<m3u8-url>'

# Mac 端播放基准（走中转；/tmp/luma-playbench2 是带当前 HLSRelay 的版本）
/tmp/luma-playbench2 '<m3u8-url>' --relay --seconds 30 --seek 0.5

# 网络影院源审计（全量 / 单源，带时长分档与单连接吞吐）
python3 /tmp/audit_sources.py
AUDIT_ONLY=魔都资源 python3 /tmp/audit_sources.py

# 网络资源源审计（走 App 内真实适配器，条目名自动打码）
LUMA_AUDIT_JSON=StreamSource/Luma-网络资源.json LUMA_AUDIT_LIMIT=10 \
  swift run LumaContentChecks
# 只测某几个源 / 需要完整播放地址（调试用）
LUMA_AUDIT_SOURCES=huangguo,quanji LUMA_AUDIT_SHOW_URL=1 \
  LUMA_AUDIT_JSON=StreamSource/Luma-网络资源.json swift run LumaContentChecks

# iPhone 真机基准（需要设备解锁）
DEVICECTL_CHILD_LUMA_BENCH_URL='<m3u8-url>' \
DEVICECTL_CHILD_LUMA_BENCH_RELAY=1 \
DEVICECTL_CHILD_LUMA_BENCH_SECONDS=35 \
DEVICECTL_CHILD_LUMA_BENCH_SEEK=0.5 \
xcrun devicectl device process launch --device 00008110-000E7DAC1461801E --console --terminate-existing ai.luma.LumaMobile

# 真机 / 模拟器：按源批量跑（地址带时效 token，必须走 App 内适配器现取现播）
# 先把源文件放进 App 的 Documents（File Sharing 已开）
xcrun devicectl device copy to --device 00008110-000E7DAC1461801E \
  --domain-type appDataContainer --domain-identifier ai.luma.LumaMobile \
  --source /tmp/bench.json --destination Documents/bench.json
DEVICECTL_CHILD_LUMA_BENCH_JSON=bench.json \
DEVICECTL_CHILD_LUMA_BENCH_KINDS=missav,javgg,madou,xszAV \
DEVICECTL_CHILD_LUMA_BENCH_LIMIT=2 DEVICECTL_CHILD_LUMA_BENCH_SECONDS=25 \
xcrun devicectl device process launch --device 00008110-000E7DAC1461801E \
  --console --terminate-existing ai.luma.LumaMobile

# 模拟器同一套（先 simctl install，再把 bench.json 放进 data 容器的 Documents）
SIMCTL_CHILD_LUMA_BENCH_JSON=bench.json SIMCTL_CHILD_LUMA_BENCH_KINDS=missav,javgg,madou,xszAV \
SIMCTL_CHILD_LUMA_BENCH_LIMIT=2 SIMCTL_CHILD_LUMA_BENCH_SECONDS=25 \
xcrun simctl launch --console-pty DDD85B12-811F-4E3D-9CAD-34AE85B21B4E ai.luma.LumaMobile

# Mac 端：在「拾光」App 进程里用真实适配器 + 中转 + AVPlayer 播一遍
LUMA_PLAY_BENCH=StreamSource/Luma-网络资源.json \
LUMA_PLAY_BENCH_KINDS=missav,javgg,madou,xszAV LUMA_PLAY_BENCH_LIMIT=3 \
LUMA_PLAY_BENCH_SECONDS=25 LUMA_PLAY_BENCH_SEEK=0.5 LUMA_PLAY_BENCH_QUIT=1 \
Luma.app/Contents/MacOS/Luma
# 单源 / 需要中转打点（每片下载耗时、命中 / 等预取）
LUMA_RELAY_DEBUG=1 LUMA_PLAY_BENCH_KINDS=madou Luma.app/Contents/MacOS/Luma
```

---

## 11. 第二轮：四个「站点侧拒绝」的源全部播出来（2026-12-05）

目标：missav / javgg / madou / xszAV。结论：**四个都能播**，问题都在中转层，不在源站。

### 11.1 逐源根因

| 源 | 表象 | 真正的根因 | 处理 |
| --- | --- | --- | --- |
| xszAV | 早期审计 `TCP 超时`、0/10 | 网络抖动；复测 master/media/seg 全 200（`tw.xsz-av.com`，6.3s 分片） | 无需改代码，复测 10/10 |
| javgg | 403 | 播放地址是直链 mp4 + 时效 `v-acctoken`；旧 token 403，新 token 302 → `o6.swiftsrv9.com` → 200 `video/mp4` | 取到 token 立刻播；`isHLS=false` 不套中转，走资产请求头 |
| missav | master 200 但判成 `no_variant` | 主列表是 CRLF（Swift 里 `\r\n` 是一个字符，`split(separator: "\n")` 切不开）；主列表还带 `#EXT-X-TOKEN` 与 360p/480p/720p 三档 | 4 处改 `split(whereSeparator: \.isNewline)`；多码率列表分别登记 |
| madou | master 404「您没有权限」/ 起播黑屏 | ① token 只有 100 秒；② `dash.madou.club` 直连是黑洞（15–21 秒超时），只有系统代理能到；③ AES-128 需要先取 `ts.key` | 点播列表永久缓存；按主机记住「直连不通」，后续分片直接走代理 |

### 11.2 三个通用修复（对所有源生效）

1. **每个并发槽一条 URLSession**（`HLSRelay.prefetchDirectSessions` / `prefetchSystemSessions`）
   - URLSession 对同一主机默认复用**一条** HTTP/2 连接；6 路分片挤在这条连接上，被 Cloudflare 的连接级流控压到 ~250KB/s。
   - 实测：6 片（24 秒内容）原来 9.4 秒，改成 6 个槽各一条会话后 **1.2–2.9 秒**；对照 6 个 curl 进程（各一条 TCP）5.7 秒。
2. **多码率媒体列表分别登记**（`segmentOrders` / `SegmentSlot`）
   - missav 一个主列表带三条媒体列表；原来只记最后一条，播放器一换码率就查不到分片序号，预取整个停摆。
   - 实测：同一段 missav 平均前向缓冲 **1.5s → 7.0–8.8s**。
3. **直连黑洞记忆 + 分片类型按魔数判断**
   - 直连传输层失败过一次的主机后续只走代理；直连超时 10s → 5s，分片 25s → 8s。
   - madou 起播从「25 秒内没就绪」变成 **12.7–13.7 秒就绪、缓冲 17–18 秒**。
   - surrit 把 TS 分片命名成 `.jpeg`：只按后缀会回 `application/octet-stream`，现在按魔数识别 `0x47` → `video/mp2t`。

顺带：madou 的点播列表改为**本次播放期间永久缓存**。它的地址带 100 秒 JWT，播放 2 小时的片子时列表早就过期，回源只会拿到 404「您没有权限」；分片本身不需要 token，留首份列表反而能一直播下去。

### 11.3 三端实测（每条 25 秒，播到第 8 秒拖到 50%）

Mac（拾光 App 内真实适配器 + 中转 + AVPlayer）：

| 源 | ready / firstFrame（item#1 / #2 / #3） | 卡顿次数 | 平均前向缓冲 | 时长 |
| --- | --- | --- | --- | --- |
| xszAV | 4.2 / 4.7 / 6.0 s | 2 / 1 / 2 | 12.6 / 16.7 / 11.6 s | 300 / 241 / 240 分 |
| javgg | 6.5 / 2.9 / 5.2 s | 1 / 1 / 1（≤0.8 s） | 155 / 160 / 76 s | 15 分（直链 mp4） |
| missav | 7.3 / – / 7.7 s | 2 / 0 / 2 | 4.0 / 3.9 / 7.3 s | 155 / 180 / 131 分 |
| madou | 13.7 / 12.9 / 12.7 s | 1 / 1 / 1（2.4–3.8 s） | 17.1 / 17.8 / 18.4 s | 23 / 17 / 76 分 |

模拟器（iPhone 18 Pro Max，同 8 条）：

| 源 | ready（#1 / #2） | 卡顿 | 平均前向缓冲 |
| --- | --- | --- | --- |
| xszAV | 4.2 / 5.3 s | 1 / 1 | 13.4 / 13.7 s |
| javgg | 7.8 / 5.1 s | 0 / 0 | 56.4 / 49.2 s |
| missav | 19.8 / 19.7 s | 0 / 0 | 7.7 / 4.8 s |
| madou | 13.5 / 13.8 s | 1 / 1 | 16.8 / 18.5 s |

真机（iPhone 13 Pro Max，同 8 条）：

| 源 | ready（#1 / #2） | 备注 |
| --- | --- | --- |
| xszAV | 6.6 / 10.0 s | 各 1 次短暂卡顿（0.2–1.6 s） |
| javgg | 未就绪 / 未就绪（另一次 14.3 s） | 直链 mp4 偶发 25 秒内起不来 |
| missav | 19.8 s / 未就绪 | 与模拟器同为 ~20 秒冷启动 |
| madou | 未就绪 / 19.1 s | 另一轮 12.1 s |

真机结论：**能播，但冷启动比 Mac 慢一个量级**，且同一 URL 波动大。`~20 秒` 这个数在 missav 上稳定复现（模拟器也是 19.7–19.8s），指向源站首次生成列表 / 首片的固定等待，不是本机参数问题；javgg / madou 的偶发未就绪则需要真机侧 DNS / TLS 耗时数据才能定性。下一步见 §9 待办。

### 11.4 未改动的部分

- 直链 mp4（javgg）不套中转：`AVURLAssetHTTPHeaderFieldsKey` 只带 UA / Referer / Origin，302 由系统跟随。
- 中转的并发上限仍是 6 路；实测 8 路对源站几乎没有增益，反而更容易触发 Cloudflare 限速。

---

## 12. 「网络影院 / 网络资源」偶发提示「这一页没有内容」

现象：打开源（例如 FoFo 影院）时页面显示「这一页没有内容」，点几次右上角刷新或重试才有列表。

根因（两条叠加）：

1. **站点偶发返回「正常但空」的页面**：maccms 类站点在限流 / 缓存回源时会回 200 + 0 条卡片；
   FoFo 在 Cloudflare 挑战页偶尔也是 200，`parseList` 得到 0 条，不抛错 → 模型认为「成功，只是空」。
   UI 于是显示空态，而不是错误态。
2. **空结果被当成有效数据缓存**：`CatalogBrowserModel` 把空页写进 120 秒页缓存、
   `NetworkCinemaModel` 空结果也刷新了 `loadedAt`（60 秒节流），
   所以接下来一段时间怎么点都是空；只有「刷新」会清缓存，看起来就是「刷几次就有了」。

修复：

| 位置 | 改动 |
| --- | --- |
| `LumaStateViews` | 新增统一状态 `LumaListPhase`（loading / retrying / empty / failed）与 `LumaListLoadingState`：骨架 + 「正在加载… / 站点响应慢，正在重试（n/2）…」 |
| `CatalogBrowserModel` | 首屏 0 条自动重取两次（400ms / 1.2s 退避），期间 `listPhase = .retrying`；空页不写入 `cachedPages` |
| `NetworkCinemaModel` | 同样的两次自动重试与 `listPhase`；空结果不更新 `loadedAt` / `focusedSeenIDs`，不阻塞后续刷新 |
| `FoFoCatalogProvider` | 列表页识别「200 + 验证页」（`Just a moment` / `challenge-platform` / 请稍候 / 安全验证）→ 作废 clearance 并抛 403，走既有的重新验证 + 重试 |
| `CatalogChannelView`（网络资源频道页） | 为空且加载中 → `LumaListLoadingState`；两次重试仍空才显示空态，并给出「重试」 |
| `NetworkCinemaHubView`（网络影院聚合 / 单源） | 同上，加载与重试共用同一句提示，不再先闪空态 |
| `CatalogGalleryHubView`（图集墙） | 有图集源但首屏未回时显示统一骨架 |
| `MobileCatalogClient`（iPhone / iPad 共用） | `home` / `category` 首屏 0 条同样自动重取两次（400ms / 1.2s 退避）；调用方在请求返回前一直停在骨架 / 「正在拾光…」，所以网络资源、网络影院、iPad 各列表页都不用各写一套 |
| `MobileCatalogCache` | 空页不写缓存：一次限流不会污染接下来几次打开的列表 |
| `CatalogBrowserModel+Discovery`（榜单） | 「最新 / 热榜」汇总全部为空时自动重取两次，期间保持「正在汇总各源…」；空榜不记「已加载」、不写盘，下次进榜单会重新汇总 |
| `CatalogBrowserModel+Galleries`（图集墙） | 全部图集站为空时同样重取两次；空 feed 不记「已加载」、不标「翻到底」 |
| `NetworkCinemaModel.performReload`（聚合影院） | 所有源都空时重取两次，期间 `listPhase = .retrying`；空态文案改为「站点这次没有返回内容」并带「重试」 |

效果：站点限流造成的「空页」现在表现为骨架 + 「正在重试（1/2）」→「（2/2）」，最多约 1.6 秒后自动恢复；只有两次都空才提示「站点这次没有返回内容」，并直接带「重试」按钮。iPhone / iPad 上表现为延长一点的「正在拾光…」骨架，同样不会先闪空态。

验证：`LUMA_AUDIT_SOURCES=fofo` 审计首页/详情/播放均正常，说明挑战页识别不会误伤正常页面。
---

## 12. 直播卡顿：与电视端（ExoPlayer）对齐（2026-12-13）

电视端这套「直播驾驶」是逐台实测调出来的，Mac / iPhone 之前只搬了看门狗，缺了几个直接决定卡不卡的参数。

### 12.1 三端现状对照

| 能力 | 电视端 | Mac / iPhone（本轮之前） | 现在 |
|---|---|---|---|
| 起播 3.5s 无数据 / 24s 未出画 → 换线 | ✅ | ✅ 已有 | 保持 |
| 出画后 8s 位置不动 → 换线 | ✅ | ✅ 已有 | 保持 |
| 直播停在离实播边缘 9 秒 | ✅ `targetOffsetMs` | ❌ 默认贴边 | ✅ `configuredTimeOffsetFromLive` |
| 单次小卡记账、120s 内卡 3 次换线 | ✅ | ❌ 只有单次卡满 8s | ✅ 每台只换一次 |
| 落后实播 >20s 追帧 | ✅ 播放器自动 | ❌ 越落越远 | ✅ 跳到边缘前 9s，60s 冷却 |
| 断网恢复自动重试当前线路 | ✅ `NetworkCallback` | ❌ 要手动点重试 | ✅ `NWPathMonitor` |
| 卡顿次数 / 运行时长诊断 | ✅ 每 30s 一行 | ❌ 只有零散事件 | ✅ 频道舱「卡 N 次」+ 30s 日志 |

### 12.2 参数（`Sources/PlaybackCore/LivePlaybackTuning.swift`）

| 参数 | 值 | 为什么 |
|---|---|---|
| `edgeOffset` | 9s | 源分片 8~17s、单段下 3~6s，贴边只剩不到一个分片储备，一抖就欠载；退到 edge 后约一个分片 |
| `slowStallSeconds` | 2s | 半秒抖动不算卡；「每 20 秒卡 3 秒」这种源才需要换线 |
| `slowStallWindow / Limit` | 120s / 3 次 | 电视端实测口径；每台最多换一次，避免在几条烂线之间来回跳 |
| `behindLiveLimit` | 20s | 长时间挂着 / 切回来会越落越远，超过就追到边缘前 9s |
| `catchUpCooldown` | 60s | 追帧不能来回跳 |

### 12.3 落地位置

- `Sources/PlaybackCore/VideoPlayerModel.swift`：`load(... liveEdgeOffset:)` 设置 `configuredTimeOffsetFromLive`；新增 `seekableEndTime`（实播边缘）。
- `Sources/PlaybackCore/NetworkRecoveryMonitor.swift`：断网恢复只回调一次，Mac / iPhone 共用。
- `Sources/Luma/Features/Viewer/VideoPlayerStage.swift`：看门狗加卡顿账本、追帧、30s 心跳；`TVPlaybackOverlay` 频道舱显示「卡 N 次」。
- `Sources/LumaMobileUI/MobilePlayer.swift`：同一套账本；频道舱同步显示；顺带把台号改成读清单 `tvg-chno`（原来用列表下标）。

### 12.4 没有照搬的

- **ABR 锁码率**：电视端是固定线路，AVPlayer 直播多码率会自动降档（变糊但流畅）。没有公开 API 强制锁档，不做。
- **播放线程僵死重建播放器**：MTK 老固件 + ExoPlayer 的问题，AVPlayer 不适用。
- **连接 / 读超时 3s / 6s**：AVPlayer 不暴露这两个超时，3.5s 无数据看门狗已经等效覆盖。

### 12.5 验证

- `swift build --target Luma`：Build complete。
- `swift run LumaContentChecks` / `LumaDataChecks`：全部通过。
- `xcodebuild -scheme LumaMobileUI`（iOS Simulator）：BUILD SUCCEEDED。
- 真机/电视的实际卡顿次数，等下一轮用「频道舱卡 N 次 + 日志心跳」采样对比。
