# debug-tv-vod-cache-evict

- 现象：Z9X（192.168.0.91:5555）在线影院点播持续卡顿；19:37 起从 300s 续播，6 分钟只前进约 15 秒，期间反复 BUFFERING。
- 采集：`adb logcat`（tag `LumaPlay` / `LumaDiag`），2026-12-12 19:18–19:43。
- 设备：Z9X（thor32），app `ai.luma.android.tv` pid 18705，当前只有 1 个 relay 端口 39113 在监听。

## 假设

| # | 假设 | 判定 |
|---|------|------|
| H1 | `VodPrefetchRelay` 按「预取游标 - 8」淘汰分片，把播放器还没读的片删了，播放器只能回头按需重下（1.5–2.4s/片） | CONFIRMED |
| H2 | `demand(index)` 在播放器回头要旧片时把 `nextFetch` 拉回去，导致同一批片被反复重下，`已下 N/总` 超过总片数 | CONFIRMED |
| H3 | 存在泄漏的多个 relay 实例同时跑，互相删对方缓存目录 | REJECTED（`netstat` 只有 39113 一个监听端口） |
| H4 | 上游源站本身限速到不可用 | REJECTED（同一批分片命中缓存时 20–90ms，源站单连接慢但不是根因） |
| H5 | 盒子整机过载 / 固件异常导致解码卡死 | REJECTED（`top`：475% idle，275 任务；卡顿全部伴随 relay 慢分片） |

## 关键证据

1. `[预取] 已下 300/285 片`、`390/285`、`540/288` —— 单实例下已下载数超过总片数，只能是同一批分片被反复重下（H2）。
2. `已下` 稳定以 +30/20~40s 增长且永不停止，说明"下载→删→再下载"成闭环（H1）。
3. 同一轮里 `load 89ms / 29ms / 38ms`（命中缓存）与 `load 2254ms / 2390ms / 1924ms`（现下）交替出现，且慢的那些片在 `已下` 计数里早已算过一次（H1）。
4. 代码口径：`LOOKAHEAD=48`（≈141s，按播放头算），播放器 `maxBuffer=40s`，`KEEP_BEHIND=8`（≈23s）按**预取游标**淘汰 → 预取游标领先播放头 40~140s 时，淘汰线正好落在播放还没读到的区间里。
5. 起播后立刻 `卡顿 #2 · 24750ms`：起播在 0s 时预取一口气下到第 48 片，随后从第 48 片开始回删 0–39，播放器接着要读的正好是被删掉的那批。

## 根因

`VodPrefetchRelay.download()` 的淘汰基准是「刚下完的预取索引」，而不是「播放器最近要过的索引」。预取窗口（48 片）远深于播放器缓冲（≈14 片），所以每次预取推进都会把播放器缓冲里的片删掉；`demand()` 又把游标拉回去重下，形成"下载—删除—重下"死循环，单连接上游被这条循环占满，播放器每片都要等 1.5–2.4s，缓冲永远攒不起来。

## 修复

- `VodPrefetchRelay` 增加 `playIndex`（最近一次 `demand` 的片），淘汰只删 `< playIndex - KEEP_BEHIND`，与预取游标无关。
- `demand()` 去掉回头拉 `nextFetch` 的逻辑（回头要的片由 `awaitSegment` 单独补，不再让所有 worker 回扫）。
- `horizon` 改为跟随播放头（`index + LOOKAHEAD`），暂停/回退后不再保留旧的深窗口。

## 验证

- `:tv:assembleRelease` 通过，产物已覆盖 `dist/Luma-TV-0.1-release.apk` 并 `adb install -r` 到 Z9X（19:53，数据保留）。
- Z9X 实测（非加密，400 片）：`已下 60/400 · 播放头 15`，分片全部 15–37ms，0 卡顿。
- 日志入口：`adb logcat | grep -E "LumaPlay|LumaDiag"`，关键词 `已下`、`卡顿`、`load `、`起播`。

## 追加：AES-128 源接管（2026-12-13）

- 旧口径遇到 `#EXT-X-KEY` 一律不接管，`hn.bfvvs.com` 这类加密点播只能直连：单片 3–28s，90 秒卡 6 次。
- 现在按密文并发预取，`EXT-X-KEY` 的 URI 改写成本机 `/key/N`，密钥代取（校验 16 字节），解密仍由播放器做。
- 原清单按行保留（`MEDIA-SEQUENCE` / `IV` / `EXTINF` 不重算），密文跳过 0x47 校验、只拦 HTML/JSON 错误页；SAMPLE-AES / fMP4 / BYTERANGE 仍不接管。

## 追加：Sony 解码器被无效 Surface 毒化（2026-12-13）

- 现象：`两京十五日` 六条源全部在解码器创建后 ~1.6s 报 `Codec reported err 0x80001000`，`video 0x0`。
- 关键行：`ACodec: setPortMode on output to DynamicANWBuffer failed w/ err -1010`（配置输出端口失败）。
- 根因：Compose `AndroidView.update` 在 SurfaceView 还没 `surfaceCreated` 时就把 Surface 交给播放器；Realtek 容忍，MTK 直接毒化解码器。
- 修复：仅在 `holder.surface.isValid` 时显式绑定，正常时序交回 PlayerView；`DECODING_FAILED` 归入解码器故障（清 Surface + 重建播放器）。
- 验证（Sony，701 片 810p）：`surface 未就绪 · 交给 PlayerView 绑定` 仅 1 次，`video 1440x810 first=true`，`起播 4899ms`，分片 p50 22ms，0 卡顿。

## 追加：直播（CCTV）单连接带宽不足（2026-12-13）

### 证据

1. 线路分片 5 秒 / 5.49MB ≈ **8.8Mbps**。
2. App 内 `load` 稳定 5.9–6.1s/片 → 0.82× 实时；`line=0` 与 `line=1` 同样卡，60 秒 58 次。
3. 同一分片从 Sony 单连接：1.2–4.4s；拆 3 段 Range 并发：**2017ms**（≈2.7MB/s）。
4. 上游支持 Range（206 + Content-Range），窗口仅 5 片（≈25s），过期很快。

### 修复（新增 `player/LiveHlsRelay.kt`）

- 直播清单换本机地址：序号自增映射，保留 `DISCONTINUITY` / `PROGRAM-DATE-TIME`，不重算 `MEDIA-SEQUENCE`
- 分片按 Range 拆 3 段并发下载后拼装，不支持 206 时退回单连接
- 只留最近 3 片；每次清单刷新清空失败标记
- `ENDLIST`（点播冒充直播）/ `EXT-X-MAP` / `BYTERANGE` / 加密清单一律退回直连
- 本机 relay 读超时放宽到 20s，其余仍 6s

### 验证

- 待 Sony 真机复测：切到 CCTV，检查 `接管直播 · 5 片窗 · 3 段并发`、`卡顿` 次数与 `load` 是否降到 1–2s。

## 追加：快速切台互相影响（relay 泄漏，2026-12-13）

### 证据（Sony，13:31–13:35）

1. `ps -T`：**25 个 `LiveRelayAccept` 线程**；`netstat`：96 个 127.0.0.1 连接；4 分钟内「接管直播」69 次。
2. 每 5 秒一轮重试都新建 relay，旧的没死：`stop()` 是 `if (!running.getAndSet(false)) return`，
   **启动中**（拉清单 / 开端口）的实例收到 stop 被直接丢弃，随后 start() 把 socket 和线程建起来。
3. 新 relay 启动时会 `cacheRoot.listFiles()` 删掉其它 relay 目录 → 正在播的台已下分片被删，只能重下。
4. 死源 `38.75.136.137:98`（Mac 侧同样空清单 / 分片 404）每轮 502 → 换线 → 整轮重试，期间不停建 relay。
5. `live.php?id=浙江卫视` 这类非 `.m3u8` 直播线被当 Progressive 播，报
   `None of the available extractors`；实际是 302 到 HLS。

### 修复

- 新增 `player/Relay.kt` 统一接口；`VodPrefetchRelay` / `LiveHlsRelay` 增加 `stopped` 标记与 `localUrl`，
  `stop()` 无条件关 socket，`start()` 开端口后自检 `stopped`
- 播放层改为 relay 注册表：`dropRelays()` 在切台 / 换线 / 退出统一停干净；同 `(url,line,isLive,forceHLS)`
  重试复用同一 relay，不重建
- relay 目录清理改为只删 30 分钟以上的（不再互相删缓存）
- 分片 3 段失败回退整片下载；失败原因写入 `[直播分片]` 诊断
- 本机 relay 连续 502 ×3：直接判该线路失效（`advanceLine(dead=true)`），不再跑满三轮
- `.php` 直播线先嗅探重定向 / Content-Type / 首字节，是 HLS 就按 HLS 走

### 验证

- Sony 重装后 adb 连按 8 次换台：`LiveRelay` 线程 **0**、127.0.0.1 LISTEN **0**（改前 25 / 96）
- 广东卫视 `live.php` → `直播线嗅探=HLS .../index.m3u8`，`起播 1097ms`，`运行 30s · 卡顿 0 次`
- Z9X 同版本已安装