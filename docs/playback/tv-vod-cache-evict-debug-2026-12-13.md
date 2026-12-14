# debug-tv-vod-cache-evict

- 现象：Z9X / Sony 两台电视上的在线影院点播卡顿、起不来。
- 采集：`adb logcat`（`LumaPlay` / `LumaDiag` / `MediaCodec` / `ACodec`）。
- 设备：Z9X（192.168.0.91，Realtek）、Sony BRAVIA UR3（192.168.0.66，MTK）。

## 假设与判定

| # | 假设 | 判定 |
|---|------|------|
| H1 | `VodPrefetchRelay` 按「预取游标 - 8」淘汰分片，删掉播放器还没读的片，播放器只能回头按需重下 | CONFIRMED |
| H2 | `demand()` 回头拉 `nextFetch`，导致同一批片反复重下，`已下 N/总` 超过总片数 | CONFIRMED |
| H3 | 多个 relay 实例泄漏互相删缓存 | REJECTED（netstat 只有 1 个监听端口） |
| H4 | 上游源站限速不可用 | REJECTED（命中缓存 20–90ms，慢的是被删后现下） |
| H5 | Sony 卡在源或缓存 | REJECTED（relay 六条源全部接管成功，分片 16–50ms） |
| H6 | Sony 解码器被无效 Surface 毒化 | CONFIRMED |

## 证据

### Z9X：预取淘汰死循环
1. `[预取] 已下 300/285`、`390/285`、`540/288`，单实例超过总片数。
2. `已下` 每 20–40s 稳定 +30 且不停；`load 89ms` 与 `load 2254ms` 交替。
3. 19:37 从 300s 续播，6 分钟 pos 只到 314833（前进 15 秒）。
4. 代码：`LOOKAHEAD=48` ≈141s，播放器 `maxBuffer=40s`，`KEEP_BEHIND=8` 按预取游标淘汰。

### Sony：AVC 解码器 0x80001000
1. 六条源（1392/701/653 片，含 AES-128）全部在解码器创建后 ~1.6s 报
   `Codec reported err 0x80001000`、`video 0x0 first=false`。
2. 紧跟创建出现 `ACodec: setPortMode on output to DynamicANWBuffer failed w/ err -1010`。
3. `MediaCodecVideoDecoderException → ERROR_CODE_DECODING_FAILED`，随后 `[点播失败] 所有源都失败`。

## 根因与修复

1. 预取淘汰基准错误 → 改为按播放头 `playIndex` 淘汰；`demand()` 不再回拉 `nextFetch`；`horizon` 跟随播放头。
2. AES-128 源原先不接管 → 分片按密文并发预取、`EXT-X-KEY` URI 改写成本机 `/key/N`、原清单行保留（MEDIA-SEQUENCE/IV 不重算）、密文跳过 0x47 校验。
3. Compose `AndroidView.update` 在 `surfaceCreated` 之前把 Surface 交给播放器 → MTK 毒化解码器；改为仅在 `holder.surface.isValid` 时显式绑定，正常时序交回 PlayerView。
4. `ERROR_CODE_DECODING_FAILED` 归入解码器故障：清 Surface + 重建播放器，不再判整条源失败。

## 验证

- Z9X（非加密，400 片）：`已下 60/400 · 播放头 15`，分片全部 15–37ms，0 卡顿。
- Sony（两京十五日，701 片 810p）：
  - `surface 未就绪 · 交给 PlayerView 绑定`（仅 1 次）
  - `video 1440x810 first=true`、`起播 4899ms(frame)`
  - 30 个分片 p50 22ms / max 1891ms（首片）/ avg 147ms，0 卡顿
- 两端均已更新 `dist/Luma-TV-0.1-release.apk` 并 `install -r`。