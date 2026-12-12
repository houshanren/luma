# 电视直播播放与换源策略（四端统一）

- 版本：v1.0（2026-12-08）
- 适用：macOS、iPhone、iPad、Android TV
- 关联：`docs/product/luma-android-tv-implementation-2026-11.md`、`Sources/PlaybackCore/PlaybackSession.swift`、`Luma.Android/tv/.../player/TvPlayer.kt`

## 1. 目标

直播“播不了”不能只依赖播放器抛错。统一为一条状态机：**连接超时、中途断流、画面卡死、HTTP 失效都算失败，进入同一条换线/重试链路**。

## 2. 状态机

```
Idle
 └─ 选线（记忆 > 用户选择 > 第一条）
     └─ Connecting
         ├─ 无请求/无数据 3.5s ───────────────→ Switching
         ├─ 有数据但 24s 未出画 ──────────────→ Switching
         └─ 出画 → Playing
Playing
 ├─ 6s 无数据增长（HLS 分片 / 连续流） ──────→ Switching
 ├─ 位置冻结 12s → 回直播边缘（给 2 次机会）
 │                └─ 第三次冻结 12s ─────────→ Switching
 └─ failedToPlayToEndTime / 4xx ─────────────→ Switching
Switching
 ├─ 还有未试线路 → 下一条（优先不同源）
 └─ 本轮试完 → 退避 1.2s 再整轮，最多 3 轮 / 60s
      └─ 仍失败 → Failed
Failed
 └─ 清线路记忆、记频道健康、展示逐线路原因；只保留手动重试
```

## 3. 统一参数

| 参数 | 值 | 说明 |
|---|---|---|
| connect timeout | 3s | 建连阶段；AVPlayer 端用看门狗等效实现 |
| read timeout | 6s | 直播连续流无新数据即断 |
| 起播无数据 | 3.5s | 没拉过清单且没有请求在飞，直接换线 |
| 起播硬截止 | 24s | 有数据在动也最多等 24s |
| 播放中无数据 | 6s | 出画后 6s 没有新数据 → 换线 |
| 位置冻结 | 12s | 先回直播边缘（旧值 8s，电视上误判太多） |
| 冻结升级 | 2 次 | 第 3 次仍冻结 → 换线 |
| 同线静默重试 | 2 次 | 只用于已出画后的瞬时错误，间隔 300ms |
| 稳定播放重置 | 60s | 稳定 60s 后重试额度归零 |
| 整轮重试 | 3 轮 / 60s | 轮间 1.2s |
| 4xx | 直接换线 | 401/403/404/410 不重试 |
| 慢线 | 2 分钟内单次卡 ≥2s 满三次（进台满 45s 起算） | 换下一条，每台只换一次 |
| 分片太慢 | 连续两段分片都 ≥15s 才下完（进台满 30s 起算） | 换下一条，每台只换一次 |
| BehindLiveWindow | 连续 3 次 / 45s | 换线；否则回直播边缘 |

> 落地状态：Android TV 已按上表（2026-12-12 把慢线/冻结放宽，见 `TvPlayer.kt`）；
> macOS / iOS 仍是「3.5s / 24s / 6s / 8s + 冻结一次」的旧值，待同步。

## 4. 数据契约

每条线路必须带自己的请求上下文，不能整台共用一份：

```text
Line {
  url: String
  headers: Map<String, String>
  isHLS: Bool
  sourceID: String
  sourceName: String
  quality: String?
}
```

- 线路目录 = 当前线路 + 同源多地址 + 跨源同名频道。
- 硬黑名单（错台/测试卡）永不参与起播与测速；软黑名单（DNS/404）排最后兜底。
- 线路记忆只记录“真正出过画面”的线路；整台失败时清除。
- 频道健康按连续 fatal 计；本机无网络时不计数、不移除。

## 5. 各端现状与差距

| 能力 | Mac | iOS/iPad | Android TV |
|---|---|---|---|
| 跨源线路目录 | 有 | 有 | 有 |
| 每线路 headers | 有 | 有 | 有（`lineHeaders`，2026-12-12 补齐） |
| 起播超时 | 无 | 无 | 有（3.5s / 24s） |
| 中途断流监听 | 无 | 无 | 有（onPlayerError） |
| 卡死判定 | 有但不换线 | 无 | 有（回边缘 2 次后换线） |
| 整轮重试 | 有（3 轮） | 无（只一轮） | 有（3 轮 / 60s） |
| 失败原因归类 | 有 | 无（系统文案） | 有（人话） |
| 回看换源 | 无 | 无 | 有（逐线路模板 `lineCatchUp`） |
| 测速口径 | 首字节，前 5 条 | 无 | 清单 + 首分片 |
| 测速覆写换线顺序 | 有（bug） | 无 | 无 |
| 失效频道自动移除 | 无 | 无 | 有 |

## 6. 逐端改造清单

### P0 · macOS

1. `Sources/Luma/Features/Viewer/VideoPlayerStage.swift`
   - 增加直播看门狗：按 `playbackReloadKey` 启停，轮询 `model.currentTime` / `model.isItemReady` / `model.bufferedEndTime`；3.5s / 24s / 6s / 8s 触发 `attemptTVLineFallback`。
2. `Sources/PlaybackCore/VideoPlayerModel.swift`
   - 监听 `AVPlayerItemFailedToPlayToEndTime`，转成 `PlaybackFailure`，让直播走换线。
3. `Sources/Luma/Store/TV/LibraryStore+TV.swift`
   - 换线后的重新装片跳过 `fastestTVLiveLine`，避免覆写状态机给的下一条并 `resetTVLiveRetry`。
4. `Sources/Luma/Features/Viewer/VideoPlayerStage+Loading.swift`
   - 直播 HLS 分支把 `playbackSession.playbackMode` 设为 `.live`。
5. `PlaybackSession.trackStall`
   - 直播模式下的卡死出口改为换线，不再只重装同一 URL。
6. `LibraryStore+TV.swift` 回看
   - 按每条直播线路各拼一份回看地址，写入线路目录；回看沿用同一套三轮换线。

### P0 · iPhone / iPad

1. `Sources/LumaMobileUI/MobilePlayer.swift`
   - 增加起播/播放看门狗（3.5s / 24s / 6s / 8s），未出画与冻结都要能推进到 `advanceToNextLine`。
   - 监听 `AVPlayerItemFailedToPlayToEndTime`。
   - `advanceToNextLine` 增加轮次与退避：一轮试完后最多 3 轮 / 60s。
   - 失败原因中文化（-1001 / -1004 / -1005 / -1009 / -11800 / -11828 / -12927、HTTP 状态）。
   - 手动 `switchLine` 保留失败线路记录，避免自动顺延回到刚失败的线路。
2. `Sources/LumaMobileKit/MobileIPTV.swift`
   - 线路条目已经带 headers，无需改；`MobilePlaybackTarget.tvCatchUp` 已按每条直播线路分别拼回看地址，作为回看备用线路。

### P0 · Android TV

1. `TvPlayer.kt`
   - 位置冻结第二次不再只 `seekToDefaultPosition`，升级为换线。
   - 看门狗与 `onPlayerError` 收敛为单入口：用当前尝试的 `lineIndex` 作为代次，旧代次回调直接忽略。
   - `lineRetries` 在稳定播放 60s 后归零。
2. `M3U.kt` / `TvChannelCache.kt`
   - `TVChannelInfo` 增加 `lineHeaders`，解析与合并时保留每条线路自己的 headers，落盘与回读同步。
3. `TvPlayer.kt` / `TVStreamProbe.kt`
   - 播放与测速都按线路取 headers，而不是整台共用。
4. `TvLive.kt`
   - 回看也传入备用线路（按模板逐条生成）。
   - `onFatalFailure` 在本机无网络时不记频道健康、不自动移除。
5. 共享数据
   - `TvFallbackLines` / `TvSourceBlocklist` 作为“实测数据”保留在 Android，后续以数据文件形式给其它端复用。

## 7. 验收用例

1. 死线路：首条线路 3.5s 内无任何响应 → 自动切下一条，用户不见错误卡片。
2. 慢线路：清单能下、分片很慢 → 24s 内未出画 → 换线。
3. 中途断流：播放 2 分钟后分片全部 404 → 6s 内换线或同线重连，不出现永久转圈。
4. 静默卡死：`status` 仍 ready 但位置不动 → 12s 回边缘（给两次机会），第三次换线。
5. 全部失效：3 轮 / 60s 后出失败卡片，列出每条线路原因；不再无限重连。
6. 跨源换线：线路 A 需要 Referer、线路 B 需要 UA → 两条都能播。
7. 回看：直播线路 A 失效时，回看仍能通过线路 B 的模板起播。
8. 断网：断网状态下连续失败不触发频道移除；恢复网络后当前线路自动重试一次。

## 8. 未决

- 线路黑名单/内置补线是否改为远端配置。
- iOS 回看多线路是否需要支持央视官方 VOD 与模板线路混排。
- 四端是否抽同一份状态机代码（Swift / Kotlin 各一份，参数与用例保持一致）。

## 9. 实施状态（2026-12-08）

- macOS：已完成起播看门狗、断流通知、卡死换线、测速覆写修复、直播模式修正、回看多线路；`swift build --product Luma` 通过。
- iPhone / iPad：已完成起播看门狗、断流通知、卡死换线、三轮重试、中文失败原因、手动换线保留失败记录、回看多线路；`make ios` 两端通过。
- Android TV：已完成冻结升级换线、单入口与代次防重、稳定播放重置重试额度、每线路 headers、回看备用线路、断网不误删频道；`:tv:assembleDebug` 通过。
- 附带修复：Android 手机模块 `CinemaScreen.kt` 的 `provider.stream` suspend 调用改为 `scope.launch`，`:mobile:assembleDebug` 恢复通过。
- 未验证：真机弱网 / 死线路场景（需要实际源与设备）。
- 2026-12-12 按真机反馈「卡两下就换台太狠」放宽 Android TV 阈值：慢线 2s×3 次 / 120s（进台 45s 起算）、
  位置冻结 12s 且给 2 次回边缘、连续两段分片都 ≥15s 才换线。数据与真机证据见
  `docs/product/tv-live-package-report-2026-12-12.md` §11.8。