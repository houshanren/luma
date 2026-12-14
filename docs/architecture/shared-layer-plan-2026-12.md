# 三端共享层改造清单（iOS / macOS / iPad 优先）

| 项目 | 内容 |
| --- | --- |
| 版本 | v0.1 |
| 日期 | 2026-12-02 |
| 状态 | 方案稿，不改代码 |
| 第一优先级 | **iOS / macOS / iPad 三端共用** |
| 第二优先级 | **iPhone ↔ iPad 前端共用**：组件级共享 +「侧栏 + 主区（可选右详情栏）」 |
| 后置 | Android 手机 / TV、Windows |
| 度量口径 | 同一文件被 ≥2 个 target 实际链接，才算共用 |
| 前置文档 | [iOS / iPad 实现方案](../product/luma-ios-ipad-implementation-2026-11.md)、[六端跨端规则](../product/luma-cross-platform-rules-2026-11.md)、[模块化与公共抽象](modularization-abstraction-2026-11.md) |

> 行数均为 2026-12-02 在仓库内实测，不是估算。

---

## 0. 结论

1. **三端目前真正共用的只有 5 个 Swift 包**：`LumaDomain`（15,225 行）、`LumaCore`（1,644）、`LumaContentCore`（3,625）、`LumaSourceKit`（19,628）、`LumaRemoteClient`（629，仅移动端）。它们构成现有复用上限。
2. **iOS 端内代码 22,976 行**（W0 基线 26,828 行；搬出 `LumaMobileKit` 5,752 行纯逻辑，W4 又新增 291 行共用界面）。搬进独立包后，iPhone 与 iPad 可以 100% 共用，不动业务行为。
3. **三端最优先的四刀**：`LumaMobileKit`、元数据客户端下沉、`PlaybackCore` 接入 iOS、`LumaUI` 去 AppKit。做完后逻辑层共享约 90%，视图组件约 60–70%。
4. **页面上限不高，也不要追 100%**：App 外壳、权限、PhotoKit/NSImage、AVPlayer/ffmpeg、Tab vs 三栏，这几处必须分叉，强行统一会把简单问题做成框架问题。
5. **Android 不进第一目标**。它与 iOS 只能共享 `/v1` 契约（已有代码生成）与主机侧行为，Swift 代码复用率为 0；把它拉进来会改变本轮的验收标准。
6. **第二优先级是 iPhone ↔ iPad 前端共用**。按 `luma-ipad-prototype` 实测，正确形态是「侧栏 218 + 主区」，主区在影院 / 网盘 / 资源里再切出 392 右栏，并不是三块等权的三栏；共享单位是组件（海报卡、导轨、详情区块、上传条），不是整页。

---

## 1. 判定标准

| 档位 | 定义 | 本轮处理 |
| --- | --- | --- |
| 已共用 | 同一文件被 Mac App、LumaMobile、LumaPad 中 ≥2 个 target 链接 | 保持，只做边界治理 |
| 可共用未共用 | 纯逻辑、无平台 UI 依赖，但写在端内 | **本轮迁移重点** |
| 只能分叉 | 依赖 AppKit / UIKit / PhotoKit / AVPlayer / 权限 | 明确白名单，不强推 |

配套门禁（建议写成 CI 检查）：

- 共享包 import 白名单：`LumaMobileKit` 只允许 `Foundation` / `Observation` / `UIKit` / `Photos` / `Security` / `UserNotifications` / `Combine`；禁止 `SwiftUI` / `AppKit`。
- 新文件进共享包前，必须回答“第二个链接它的 target 是谁”；答不出就留在端内。

---

## 2. 现状盘点

### 2.1 分层现状

| 层 | 现有载体 | Mac | iOS | iPad | 判定 |
| --- | --- | --- | --- | --- | --- |
| L0 接口契约 | `Sources/LumaDomain/RemoteContract/*.swift`（833 行）→ 生成 Kotlin 229 行 / C# 361 行 | ✅ | ✅ | ✅ | 已共用，且 Swift 是唯一源 |
| L1 领域模型 | `LumaDomain` | ✅ | ✅ | ✅ | 已共用 |
| L1 算法 | `LumaCore`（布局、档位、导入规则、感知哈希） | ✅ | ✅ | ✅ | 已共用 |
| L2 源解析 | `LumaSourceKit`（27 个站点 Provider、网盘、IPTV、封面解密） | ✅ | ✅ | ✅ | 已共用；4 个文件按 `canImport(AppKit)` 降级 |
| L2 内容契约 | `LumaContentCore`（源 / 内容 / 播放 / 任务） | ✅ | ✅ | ✅ | 已共用 |
| L3 刮削元数据 | `LumaSourceKit/Metadata`（`TMDBAPI` / `TMDBClient` / `DoubanClient` / `TVDBClient` / `DoubanTrailerClient`）<br>iOS：`LumaMobileKit/MobileTMDB`（只剩字段挑选） | ✅ 已下沉 | 复用同一份 `TMDBAPI` | 复用手机 | TMDB 请求与标题归一化已单点 |
| L4 播放决策 | `PlaybackCore` 7,675 行（时间轴 / 字幕 / 轨道 / 缓冲 / 起流） | ✅ | ⚠️ `swiftc -typecheck` 0 error，但 `LumaMobileUI` 还没依赖它 | 复用手机 | `MobilePlayer` 还没换成它的类型 |
| L5 持久化 | Mac `LumaPersistence`（SQLite）<br>iPhone / iPad：JSON 文件 + `UserDefaults` + Keychain | SQLite | 文件 | 复用手机 | 存储后端按设计不同；键名与进度合并规则已共用 |
| L6 视图组件 | `LumaDesign`（798）+ `LumaGrid`（1,564，跨平台，`LumaImage` 抽象位图）<br>`LumaDesktopUI`（1,623，AppKit 画布）<br>iOS `LumaMobileUI` 22,685 行 | ✅ | ✅ 已链接并实测出图 | 复用手机 | 设计基座与网格已共用；iPad 图库已改用 `LumaGrid`，iPhone 仍用自有网格 |
| L7 外壳 | `LumaApp` / `LumaMobileApp` / `LumaPadApp` | — | — | — | 本应分叉 |

### 2.2 行数基线

| 目录 | 行数 | 三端可见性 |
| --- | ---: | --- |
| `Sources/Luma`（Mac App） | 233,631 | 仅 Mac |
| `Sources/LumaMobileUI` | 22,685 | iPhone / iPad |
| `Sources/LumaMobileKit` | 5,660 | iPhone / iPad |
| `Sources/LumaSourceKit` | 19,628 | 三端 |
| `Sources/LumaDomain` | 15,225 | 三端 |
| `Sources/LumaPersistence` | 11,241 | 仅 Mac |
| `Sources/PlaybackCore` | 7,675 | Mac（iOS 已通过 `swiftc -typecheck`，未链接进 LumaMobileUI） |
| `Sources/LumaAI` | 5,894 | Mac（iOS 未链接） |
| `Sources/LumaDesign` | 798 | 三端 |
| `Sources/LumaGrid` | 1,564 | 三端 |
| `Sources/LumaDesktopUI` | 1,623 | 仅 Mac（`LumaUI` 只剩 4 行 `@_exported` 兼容入口） |
| `Sources/LumaContentCore` | 3,625 | 三端 |
| `Sources/LumaCore` | 1,644 | 三端 |
| `Sources/LumaRemoteClient` | 629 | iPhone / iPad |
| `Luma.Android`（core + mobile + tv） | 1,600 | Android |

---

## 3. 目标结构

```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1120 720" width="100%" role="img" aria-label="三端共享层目标结构">
  <defs>
    <marker id="arrow" markerWidth="10" markerHeight="10" refX="8" refY="3" orient="auto">
      <path d="M0,0 L0,6 L9,3 z" fill="#8a8f98"/>
    </marker>
    <marker id="arrowPlan" markerWidth="10" markerHeight="10" refX="8" refY="3" orient="auto">
      <path d="M0,0 L0,6 L9,3 z" fill="#c4552f"/>
    </marker>
  </defs>

  <rect x="0" y="0" width="1120" height="720" fill="#ffffff"/>

  <text x="24" y="34" font-family="-apple-system, PingFang SC, sans-serif" font-size="16" font-weight="600" fill="#1f2329">第一优先级：三端共用层</text>

  <rect x="24" y="52" width="1072" height="300" rx="12" fill="#f7f8fa" stroke="#d9dde5"/>
  <text x="44" y="78" font-family="-apple-system, PingFang SC, sans-serif" font-size="12" fill="#5c6370">共享包（同一文件被 ≥2 个 target 链接）</text>

  <rect x="44" y="94" width="240" height="64" rx="8" fill="#ffffff" stroke="#8a8f98"/>
  <text x="60" y="120" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">L0 契约 DTO</text>
  <text x="60" y="140" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">RemoteContract → Kotlin / C#</text>

  <rect x="300" y="94" width="240" height="64" rx="8" fill="#ffffff" stroke="#8a8f98"/>
  <text x="316" y="120" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">LumaDomain</text>
  <text x="316" y="140" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">模型 · 设置键（本轮新增）</text>

  <rect x="556" y="94" width="240" height="64" rx="8" fill="#ffffff" stroke="#8a8f98"/>
  <text x="572" y="120" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">LumaCore</text>
  <text x="572" y="140" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">布局 · 档位 · 导入规则</text>

  <rect x="812" y="94" width="264" height="64" rx="8" fill="#ffffff" stroke="#8a8f98"/>
  <text x="828" y="120" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">LumaSourceKit</text>
  <text x="828" y="140" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">27 站点 · 网盘 · IPTV · 元数据（本轮新增）</text>

  <rect x="44" y="174" width="240" height="64" rx="8" fill="#ffffff" stroke="#8a8f98"/>
  <text x="60" y="200" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">LumaContentCore</text>
  <text x="60" y="220" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">源 / 内容 / 播放 / 任务契约</text>

  <rect x="300" y="174" width="240" height="64" rx="8" fill="#ffffff" stroke="#8a8f98"/>
  <text x="316" y="200" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">PlaybackCore（决策层）</text>
  <text x="316" y="220" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">时间轴 · 字幕 · 轨道 · 缓冲（iOS 接入）</text>

  <rect x="556" y="174" width="240" height="64" rx="8" fill="#ffffff" stroke="#8a8f98"/>
  <text x="572" y="200" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">LumaRemoteClient</text>
  <text x="572" y="220" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">/v1 · 配对 · 发现 · 令牌</text>

  <rect x="812" y="174" width="264" height="64" rx="8" fill="#fff8f4" stroke="#c4552f" stroke-dasharray="5 4"/>
  <text x="828" y="200" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#c4552f">LumaMobileKit（待建）</text>
  <text x="828" y="220" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#8a5a44">Host · 源 · 回传 · 缓存 · 足迹 · 提醒</text>

  <rect x="44" y="254" width="502" height="78" rx="8" fill="#ffffff" stroke="#d9dde5"/>
  <text x="60" y="278" font-family="-apple-system, PingFang SC, sans-serif" font-size="12" font-weight="600" fill="#1f2329">macOS-only（保持隔离）</text>
  <text x="60" y="300" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">PlaybackSession · VideoStreamSession · LocalHLSServer · ffmpeg</text>
  <text x="60" y="318" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">LumaPersistence（SQLite）· LumaUI 的 AppKit 胶水</text>

  <rect x="556" y="254" width="520" height="78" rx="8" fill="#ffffff" stroke="#d9dde5"/>
  <text x="572" y="278" font-family="-apple-system, PingFang SC, sans-serif" font-size="12" font-weight="600" fill="#1f2329">iPaaS / iOS 共用（本轮新增）</text>
  <text x="572" y="300" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">LumaDesign（token / 表面）· LumaGrid（网格 / 单元格）</text>
  <text x="572" y="318" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">由 LumaUI 拆出，去掉 AppKit 后 iPhone / iPad 可链接</text>

  <text x="24" y="392" font-family="-apple-system, PingFang SC, sans-serif" font-size="16" font-weight="600" fill="#1f2329">端私有层（必须分叉）</text>

  <rect x="44" y="414" width="320" height="150" rx="10" fill="#ffffff" stroke="#d9dde5"/>
  <text x="64" y="442" font-family="-apple-system, PingFang SC, sans-serif" font-size="14" font-weight="600" fill="#1f2329">Mac App（235k 行）</text>
  <text x="64" y="466" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">Store / Services / Features</text>
  <text x="64" y="486" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">AppKit 视图 · SQLite · ffmpeg</text>
  <text x="64" y="506" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">窗口 / 菜单栏 / 快捷键</text>

  <rect x="388" y="414" width="320" height="150" rx="10" fill="#ffffff" stroke="#d9dde5"/>
  <text x="408" y="442" font-family="-apple-system, PingFang SC, sans-serif" font-size="14" font-weight="600" fill="#1f2329">iPhone（PhoneUI）</text>
  <text x="408" y="466" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">五 Tab 外壳 · 手机布局</text>
  <text x="408" y="486" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">PhotoKit 回传 · AVPlayer 编排</text>
  <text x="408" y="506" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">权限串 · 光球助手</text>

  <rect x="732" y="414" width="344" height="150" rx="10" fill="#ffffff" stroke="#d9dde5"/>
  <text x="752" y="442" font-family="-apple-system, PingFang SC, sans-serif" font-size="14" font-weight="600" fill="#1f2329">iPad（PadUI）</text>
  <text x="752" y="466" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">侧栏 + 详情栏外壳</text>
  <text x="752" y="486" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">指针 / 键盘 / 多任务</text>
  <text x="752" y="506" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">与 iPhone 共用 Kit 与视图组件</text>

  <line x1="204" y1="414" x2="204" y2="360" stroke="#8a8f98" stroke-width="1.5" marker-end="url(#arrow)"/>
  <line x1="548" y1="414" x2="548" y2="360" stroke="#8a8f98" stroke-width="1.5" marker-end="url(#arrow)"/>
  <line x1="904" y1="414" x2="904" y2="360" stroke="#c4552f" stroke-width="1.5" stroke-dasharray="5 4" marker-end="url(#arrowPlan)"/>

  <rect x="44" y="596" width="1032" height="96" rx="10" fill="#fafafa" stroke="#d9dde5" stroke-dasharray="4 4"/>
  <text x="64" y="622" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#5c6370">Android 手机 / TV · Windows（后置）</text>
  <text x="64" y="646" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">只共享 /v1 契约（Swift 生成 Kotlin / C#）与主机行为；不共享 Swift 代码、视图与播放内核。</text>
  <text x="64" y="668" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">验收从“代码行复用”改为“契约覆盖率 + 主机接口覆盖率”。</text>

  <line x1="44" y1="548" x2="120" y2="548" stroke="#8a8f98" stroke-width="1.5" marker-end="url(#arrow)"/>
  <text x="128" y="552" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">已链接</text>
  <line x1="204" y1="548" x2="280" y2="548" stroke="#c4552f" stroke-width="1.5" stroke-dasharray="5 4" marker-end="url(#arrowPlan)"/>
  <text x="288" y="552" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#c4552f">本轮计划</text>
</svg>
```

---

## 4. 改造清单

### P0 工程基座

| 动作 | 位置 | 说明 |
| --- | --- | --- |
| 新增 `LumaMobileKit` target | `Package.swift`、`Sources/LumaMobileKit/` | 依赖 `LumaDomain`、`LumaCore`、`LumaContentCore`、`LumaSourceKit`、`LumaRemoteClient`、`PlaybackCore` |
| `LumaMobileUI` 改为依赖 `LumaMobileKit` | `Package.swift` | 两个 App 壳不动，仍只依赖 `LumaMobileUI` |
| 新增 import 门禁脚本 | `Tools/dev/check_shared_imports.sh` | 共享包禁止 `SwiftUI` / `AppKit`；`LumaMobileUI` 除外 |

验收：`swift build --product Luma`、`make ios` 均通过，iPhone 行为不变。

### P1 移动端纯逻辑下沉（解锁 iPhone ↔ iPad 100% 共用）

| 文件 | 行数 | 处置 | 备注 |
| --- | ---: | --- | --- |
| `MobileProgress.swift` | 88 | 迁移 | 续看记录，纯 Foundation |
| `MobileTVReminders.swift` | 280 | 迁移 | 依赖 `UserNotifications` |
| `MobileKeychainVault.swift` | 139 | 迁移 | 依赖 `Security` |
| `MobileSources.swift` | 363 | 迁移 | 主机源 + 本机源合并 |
| `MobileCloud.swift` | 194 | 迁移 | 网盘账号与钥匙串 |
| `MobileCache.swift` | 407 | 迁移 | `MobileCacheKind.color` 留在 UI 层 |
| `MobileScrape.swift` | 237 | 拆分 | 凭据逻辑进 Kit，`MobileScrapeSettingsPage` 留 UI |
| `MobileSkillCode.swift` | 190 | 迁移 | 技能码解析与应用 |
| `MobileCatalog.swift` | 355 | 已拆分（§13.15） | `MobileCatalogClient` / `MobileArtworkCache` / `CinemaRail` 进 Kit，封面视图留 UI |
| `MobileUpload.swift` | 508 | 拆分 | 队列进 Kit，`PhoneUploadSheet` 留 UI |
| `MobileLocalPhotos.swift` | 686 | 迁移 | 依赖 `Photos` / `UIKit`；已含本机视频播放与最近删除 |
| `PhoneLibraryInsights.swift` | 699 | 拆分 | `MobileMemoryBuilder` / `MobileHealthScanner` 进 Kit；回忆、体检、最近删除、设置视图留 UI |
| `PhoneLibraryVision.swift` | 492 | 拆分 | `MobileVisionIndex` / `MobileVisionKind` 进 Kit；`PhoneVisionView` 留 UI |
| `MobileIPTV.swift` | 659 | 已拆分（§13.15） | 合流 / 排序 / EPG 数据 / 回看模板进 Kit，节目单视图留 UI |
| `MobileHostModel.swift` | 514 | 迁移 | **缩略图从 `SwiftUI.Image` 改为 `Data`**，由视图层解码 |

合计约 5.8k 行，其中可先进 Kit 的是状态、缓存、回忆 / 体检 / 视觉索引的生成逻辑。最大改动仍是 `MobileHostModel` 的图像类型，会影响图库、查看器、Pad 图库三处读取；单独一个提交便于回滚。

验收：`make ios`；`make smoke-ios` 四个主页截图与改造前一致。

### P2 元数据下沉（消除两套刮削）

| 动作 | 位置 | 说明 |
| --- | --- | --- |
| 下沉协议与三个客户端 | `Sources/Luma/Services/Cinema/{CinemaMetadataSource,TMDBClient,DoubanClient,TVDBClient}.swift` → `Sources/LumaSourceKit/Metadata/` | 四个文件均只 `import Foundation`；协议需提升为 `package` 可见 |
| 合并移动端元数据 | `MobileTMDB.swift`（393 行）、`MobileHot.swift` 内的豆瓣部分 | 人物、热播榜、横图端点并入同一客户端；`MobileReleaseDates` 缓存逻辑进 Kit |
| 凭据注入 | Mac `CinemaKeychain`、iOS `MobileScrapeConfig` | 保持各自钥匙串，客户端只收 `apiKey` / `cookie` 参数 |

验收：`rg "api.themoviedb.org" Sources` 只命中 `LumaSourceKit/Metadata/TMDBAPI.swift` 一处（✅ §13.16）；Mac 与 iPhone 的海报、评分结果一致（⚠️ 本机访问不到 TMDB，待有网络时补测）。

### P3 播放决策接入（消除第二套播放器规则）

| 动作 | 说明 |
| --- | --- |
| iOS 采用 `PlaybackCore` 的决策类型（✅ 已接入可用部分，见 §13.20） | `PlaybackTimeline`（seek 夹取）、`VideoFramingMode`（适应 / 填充与重力映射）、`BufferProfile`（与 Mac 共用 `SettingsKeys.videoBufferProfile`，写 `preferredForwardBufferDuration`）；`AudioTrackInfo` / `SubtitleTrackInfo` / `SubtitleParser` / `SeekPlanner` 属 ffmpeg / HLS 重建路径，手机端用 `AVMediaSelectionGroup` 与直连 AVPlayer，无对应重复逻辑 |
| 下沉字幕加载 ✅ §13.16 | 发现规则进了 `PlaybackCore/SubtitleLocator.swift`，内嵌提取进了 `PlaybackCore/EmbeddedSubtitleExtractor.swift`；Mac 两个文件缩成薄壳 |
| 保持隔离 | `PlaybackSession`、`VideoStreamSession`、`LocalHLSServer` 继续 `#if os(macOS)`，iOS 不引入 ffmpeg 子进程 |
| `MobilePlayer` 只保留 | AVPlayer 编排、请求头注入、HLS 降级、PiP、AirPlay、手势、取帧、队列 |

验收：`MobilePlayer.swift` 不再包含字幕解析与时间轴计算；`swift run LumaCoreChecks` 覆盖新增的共享逻辑。

### P4 设置键与进度合并规则

| 动作 | 位置 | 说明 |
| --- | --- | --- |
| 设置键单一来源 | `Sources/Luma/Features/Settings/SettingsKeys.swift` + iOS 各处 `@AppStorage("luma.*")` → `Sources/LumaDomain/Settings/SettingsKeys.swift` | 键名与默认值只写一次，两端各自适配读写 |
| 进度合并规则 | 新增 `LumaDomain` 纯函数 | 按 `updatedAt` 取更靠前的一份，与跨端规则文档一致 |
| 持久化口径 | 文档修正 | 定为「Mac 用 SQLite（`LumaPersistence`），iPhone / iPad 用 JSON 文件（`progress.json` 等）+ `UserDefaults` + Keychain」；不追求存储层共用，只共用键名与合并规则（见 §13.13） |

验收：两端键名字面量一致；新增用例覆盖默认值与合并冲突。

### P5 视图层去 AppKit（iPad 复用前置）

| 动作 | 位置 | 说明 |
| --- | --- | --- |
| 拆 `LumaDesign` | `LumaUI/LumaDesign.swift` | 该文件声明了 AppKit import，但未查到 `NS*` 类型引用，先尝试直接移除 |
| 拆 `LumaGrid` | `LumaUI/PhotoGrids.swift`、`PhotoCell.swift`、`PhotoWallView.swift`、`PhotoThumbnailView.swift` | 主要阻塞是 `NSImage`；需要跨平台图像抽象或改为 `Data` / `CGImage` |
| 保留 `LumaDesktopUI` | `KeyboardMonitor.swift`、`WindowAccessor.swift`、`DragSupport.swift`、`PersonAvatarRegistry.swift` | 键盘、窗口、拖放、头像缓存属桌面能力 |
| 一处颜色替换 | `LumaUI/LumaSurfaces.swift` | 唯一 `NSColor` 用法，改为 SwiftUI `Color` 解析 |

验收：iPhone / iPad 能链接 `LumaDesign` + `LumaGrid` 并渲染主机图库；Mac 无回归。

### P6 iPhone ↔ iPad 前端共用（第二优先级）

**已确认的四个决策（2026-12-02）**

| 项 | 结论 |
| --- | --- |
| 页面形态 | 侧栏 + 内容 + 右详情栏；播放、演员、聚合仍走 push |
| 共享粒度 | 组件级共享，两侧页面外壳各自组装 |
| 首版输入 | 触控优先；键盘快捷键、指针悬停、拖放、Pencil 后置 |
| 多窗口 | 单窗口 |

**原型核对（`docs/design/ui/luma-ipad-prototype/index.html`，1194×834）**

| 模块 | 原型结构 | 与 iPhone 的关系 |
| --- | --- | --- |
| 全局外壳 | 218 侧栏（图库 10 项 / 影院 4 项 / 电视 2 项 / 设备 2 项）+ 顶栏（标题、副标题、搜索 186、网格、时间、筛选、夜览、助手、头像） | 手机是五 Tab + 分段头；外壳不共享 |
| 图库 | 单栏 4 列、按日期分组；顶部有「本机 12 项 · 还未同步到 Mac · 去同步」一行 | 手机 2–3 列；网格与上传条共享 |
| 本地影院 / 网盘影院 / 网络资源 / 网络影院 | 分类胶囊（全部 / 电影 / 电视剧 / 综艺 / 纪录片 / 演唱会 / 动漫 / 动画片）+ 筛选 / 海报墙 + 继续观看、最近添加、资源推荐等导轨 + 3 列海报 + 392 右栏 | 手机把详情 push 成整页；导轨、海报卡、详情区块共享 |
| 电视 | 频道列 + 19:00–21:30 时间列 EPG 网格，LIVE 角标与当前时段高亮 | 手机是频道列表；EPG 网格为 Pad 专属 |
| 右详情栏 | 背景图 + 海报 + 三源评分 + 状态 / 规格胶囊 + 简介 + 主按钮 + 资料网格 + 演职员 | 与手机 `MobileCatalogDetailView` 同构，可抽同一组 section |

**结构修正：2 + 1，而不是等权三栏**

原型不是三块等宽分栏：侧栏固定 218，主区占满剩余宽度；只有影院 / 网盘 / 资源 / 网络影院在主区右侧再切出 392。因此实现按：

- 外壳层：`PadSidebar` + `PadToolbar`（Pad 专属）
- 主区：`MediaHubPage`（iPhone / iPad 共享）
- 右栏：`MediaDetailRail`（共享；iPhone 上以 push 页面复用同一组 section）

**共享组件清单**

| 组件 | 现状 | 处置 |
| --- | --- | --- |
| 海报卡 | `MobilePosterCard`（`PhoneCinemaView.swift`） | 提到 Shared，尺寸由容器注入 |
| 横向导轨 | `CinemaRailSection`、`PhoneHotRail` | 抽 rail 容器，去掉手机固定间距 |
| 详情区块 | 内嵌在 `MobileCatalogDetailView` | 拆成头图 / 评分 / 动作 / 资料网格 / 演职员五段 |
| 分类与来源轨 | `PhoneCinemaView`、`PhoneResourceView` 各一份 | 合并为 `MediaHubChrome`（分类胶囊 + 来源胶囊 + 筛选条） |
| 本机回传条 | `PhoneLibraryView` 顶部卡 | 抽 `UploadStatusRow`，图库与「我的」共用 |
| 回忆 / 体检 / 最近删除 / 图库设置 | `PhoneLibraryInsights.swift` | 生成与扫描逻辑进 Kit，页面组件两端共用 |
| 人物 / 场景 / 地点 / 关键词 | `PhoneLibraryVision.swift` | 索引与聚合逻辑进 Kit；聚合页两端共用 |
| 照片编辑 | `PhonePhotoEditor.swift` | 本机照片可用，另存副本；iPhone / iPad 共用同一编辑器 |
| 播放器 | `MobilePlayer` | 直接复用，按窗口尺寸调整控制层 |
| EPG 网格 | 无 | 新增 Pad 专属，数据复用 `MobileIPTV` |

**断点与尺寸**

- 基准 1194×834：侧栏 218、右栏 392、内容最小 560。
- 可用宽度 < 980：收起右栏，详情回到 push。
- 可用宽度 < 760：侧栏折叠为图标或抽屉；再窄按单栏处理。
- 判定用可用宽度，不按设备 idiom 分支，保证 Stage Manager 窄窗不破版。

**导航与状态**

- 统一沿用 `MobileSourceRoute`；Pad 额外维护一个选中态驱动右栏，切片不 push、不打断列表。
- 播放、演员页、作品聚合仍 push；设置沿用头像入口。
- 继续执行既有约束：详情不使用 Sheet。

**验收**

- 两端使用同一组件渲染：海报卡、导轨、详情五段、回传条、回忆与体检页。
- 两端读取同一份 `MobileCapability` 清单，不出现“iPhone 有入口、iPad 没有”的偏差。
- 按原型逐张比对五个视图：图库、本地影院、网盘影院、网络资源、直播与节目单。
- `make ios` 通过；`make smoke-ios` 的 iPhone 截图无回归。

**P6 不做**

- 不复制 `PadCinemaView` / `PadTVView` 这类页面。
- 首版不实现只在 hover 下可见的交互（原型中的悬停操作条、悬停显示「全部」）；触控下必须有常驻或点按入口。
- 不做多窗口与多导航栈。

**iPhone 能力补齐进度（2026-12-02 复核）**

| 能力 | 状态 | 依据 |
| --- | --- | --- |
| 回忆 | 已实现 | `MobileMemoryBuilder`：往年今天 / 去年同月 / 收藏 / 一年影像 / 最近时光 |
| 最近删除 | 已实现 | 本机照片经 PhotoKit 删除；App 留缩略图与 30 天记录；主机条目仍不可删 |
| 图库体检 | 已实现 | `MobileHealthScanner`：疑似重复 / 缺日期 / 缺地点 / 截图 / 大视频，只提示不改图 |
| 图库设置 | 已实现 | 列数、视频角标、已回传云勾、本机 / 主机 / 最近删除读数 |
| 本机视频播放 | 已实现 | `MobileLocalLibrary.playerItem` + `PhoneLocalViewer` |
| 人物 / 场景 / 地点 / 关键词 | 已实现 | `MobileVisionIndex`：Vision 分类 + 人脸计数 + GPS 反查 + 关键词；结果落盘，单次最多 800 张 |
| 照片编辑 | 本机已实现 | `PhonePhotoEditor`：裁剪比例、滤镜、亮度，另存副本；主机条目仍走提示 |
| AI 助手 | 部分实现 | 真实调用主机 `askAssistant`；只回文本，无计划审批与执行 |
| 保险库 | 仍占位 | 「Face ID 隐藏相册（待接入）」，仍在规划 |
| 分享 / 导出 / 存储到文件 | 仍占位 | 全仓无 `ShareLink` / `UIActivityViewController`，仍为提示 |
| 电视遥控 / 小组件 | 仍占位 | 「先配对电视」「还没有添加小组件」 |

**iPad 现状（同日复核）**：`PadRootView` 963 行；已接入「整理」四页（直接复用 iPhone 页面）与 `PadMemoriesView`；这四页目前以 sheet 呈现，后续按 P6 约束改为 push 或容器承载。影院、电视仍是空态；图库仍只显示主机镜像，未合并本机相册、未接入回传与视觉聚合页。

**结论**：iPad 侧栏不再按原型硬编码 10 项，也不按“实现没实现”各写一套。两端共用一份 `MobileCapability` 清单（id / 标题 / 图标 / 状态 / 入口），状态为 `ready | building | planned`：已实现直接进；正在实现的显示「识别中」类标签；planned 的（保险库）默认隐藏。原型的 10 项是目标形态，不是首版清单。

---

## 5. 必须分叉的白名单

| 能力 | 原因 |
| --- | --- |
| App 入口 / Scene / 路由外壳 | 生命周期与窗口模型不同 |
| Info.plist 权限、URL scheme、后台模式 | 每个 App 独立声明 |
| PhotoKit / NSImage | 平台图像管线不同 |
| AVPlayer 编排 / ffmpeg 子进程 | 解码与转码能力不同 |
| Keychain / Keystore 访问控制 | 安全模型不同 |
| Tab 导航 vs 三栏导航 | 交互密度不同 |
| TV 焦点体系 / EPG 呈现 | 十英尺交互，独立设计 |

---

## 6. 验收命令与门禁

```bash
# Mac 编译
swift build --product Luma

# 共享层断言
swift run LumaCoreChecks
swift run LumaContentChecks
swift run LumaDataChecks

# 两端编译（xcodegen + iPhone / iPad scheme）
make ios

# 契约 + Mac + Android 生成物一致性
make verify-contract

# 联调主机冒烟
make smoke-api
make smoke-ios
```

门禁规则：

1. 共享包 import 白名单不通过则拒绝合入。
2. 新文件必须写明“第二个链接它的 target”。
3. 改动 `Sources/LumaDomain/RemoteContract/` 必须跑 `make gates`（含契约生成物 `--check`）。
4. 每个阶段结束记录一次“解锁的 target 数”，作为复用率的唯一进度指标。

---

## 7. Android 手机 / TV 与 Windows 的位置

现状：Android 共 1,600 行（`core` 340、`mobile` 750、`tv` 455），已有配对、`/v1` 调用与两个 Compose 骨架。

可共享的只有三样：

| 资产 | 载体 | 状态 |
| --- | --- | --- |
| `/v1` 契约 | `Sources/LumaDomain/RemoteContract/` → `Tools/contract/gen_kotlin.py`、`gen_csharp.py` | 已落地，六端唯一零重复 |
| 主机侧业务行为 | Mac / Windows 主机 | 已有，客户端只调用 |
| 设计 token / 图标 / 测试用例 | 资源与脚本 | 可用生成或手工对齐，不算代码复用 |

三条路线：

| 路线 | 做法 | 代价 |
| --- | --- | --- |
| A 薄客户端 | Android 只做主机客户端 + 播放，规则全在 `/v1` | Android 代码量可控；离线与本端源弱 |
| C 中间态 | A + 少量本端源（IPTV、SMB） | 中等，需 Kotlin 重写对应解析 |
| B 能力对等 | Android 也本端直连全部源 | 等于把 `LumaSourceKit` 重写一遍，成本最高 |

本轮不选路线，只锁定一条原则：**不为 Android 打断三端共享层的改造**。Android 的验收指标是契约覆盖率与主机接口覆盖率，不是 Swift 代码复用率。

---

## 8. 不做清单

1. 不为“看起来共用”创建只有一个使用者的包。
2. 不把 Swift 层改造成 KMP / Rust 跨语言框架，除非确定长期维护 Android 对等能力。
3. 不复制一份 `PadCinemaView` / `PadTVView`；iPad 靠尺寸与容器适配。
4. 不把 `LumaPersistence` 强行塞给 iOS，除非先决定换存储方案。
5. 不把 ffmpeg 引入 iOS 客户端。
6. 不在 P0–P5 阶段动 iPad 前端页面；iPad 与 iPhone 的组件化共用排在第二优先级（见 P6）。

---

## 9. 风险

| 风险 | 影响 | 对策 |
| --- | --- | --- |
| `MobileHostModel` 图像类型改造 | 图库、查看器、Pad 图库三处读取 | 单独提交，先加 `Data` 通道再删 `Image` 字段 |
| `LumaUI` 的 `NSImage` 抽象 | P5 工作量最大 | 先只抽 `LumaDesign`，`LumaGrid` 等 iPad 前端口径确定后再动 |
| 元数据客户端合并 | 匹配打分与缓存行为变化 | 先双跑对比同一批片名，再删旧实现 |
| 过度抽包 | 空抽象、public 泛滥 | 严格执行“≥2 target 链接”门禁 |
| 文档与代码继续漂移 | 后人按错误文档施工 | 本轮同步修正能力矩阵与持久化表述 |

---

## 10. 执行顺序（一步步操作）

每个步骤独立提交，提交信息写明“解锁的 target 数”。任一步失败只回滚该步，不带后续步骤。

### 阶段 A 基线（不改业务代码）

| # | 操作 | 完成判定 |
| --- | --- | --- |
| A1 | 跑一遍 `swift build --product Luma`、`make ios`、`make smoke-ios`，保存 iPhone 五个主页截图 | 三条命令通过，截图留档 |
| A2 | 给 `LumaMobileUI` 每个文件标注归属：`Kit` / `SharedUI` / `PhoneUI` | 产出文件归属表，作为后续拆分的依据 |
| A3 | 新增 `Tools/dev/check_shared_imports.sh`，先只检查 `LumaMobileKit`（未建包时跳过） | 脚本可运行，退出码 0 |

### 阶段 B 立包

| # | 操作 | 完成判定 |
| --- | --- | --- |
| B1 | `Package.swift` 新增 `LumaMobileKit`，`LumaMobileUI` 依赖它 | `swift build --product Luma` 通过 |
| B2 | 搬 `MobileProgress`、`MobileTVReminders`、`MobileKeychainVault`，可见性调为 `package` | 三端编译通过 |
| B3 | 跑 iPhone 冒烟 | 行为与 A1 截图一致 |

### 阶段 C 状态与存储下沉

| # | 操作 | 完成判定 |
| --- | --- | --- |
| C1 | 搬 `MobileSources`、`MobileCloud`、`MobileCache`（`MobileCacheKind.color` 留 UI） | iPhone/iPad 编译通过 |
| C2 | `MobileScrape` 拆成凭据逻辑（Kit）+ 设置页（UI） | 设置页读写正常 |
| C3 | 搬 `MobileSkillCode`；`MobileUpload` 拆队列（Kit）+ 面板（UI） | 技能码、回传面板可用 |
| C4 | 搬 `MobileLocalPhotos`（679 行，含最近删除与本机视频） | 相册、删除、视频播放回归 |
| C5 | `PhoneLibraryInsights` 拆出 `MobileMemoryBuilder` / `MobileHealthScanner` 进 Kit | 回忆、体检结果与拆分前一致 |
| C6 | 搬 `MobileHostModel`，缩略图 `Image` → `Data` | 图库、查看器、Pad 图库三处正常 |
| C7 | 全量回归：图库、相簿、回传、最近删除、体检、回忆 | 与 A1 截图一致 |

### 阶段 D 元数据下沉

| # | 操作 | 完成判定 |
| --- | --- | --- |
| D1 | 迁 `CinemaMetadataSource` + `TMDBClient` + `DoubanClient` + `TVDBClient` 到 `LumaSourceKit/Metadata`，协议改 `package` | Mac 与 iOS 编译通过 |
| D2 | `MobileTMDB` 端点并入共享客户端；`MobileDouban` 归一；`MobileReleaseDates` 进 Kit | iOS 不再单独拼 TMDB 请求 |
| D3 | 同一批片名双跑比对（标题、评分、海报、上映日期） | 结果一致，无回归 |
| D4 | 删除旧实现 | `rg "api.themoviedb.org" Sources` 只命中一处 |

### 阶段 E 播放接入

| # | 操作 | 完成判定 |
| --- | --- | --- |
| E1 | 先验证 `PlaybackCore` 能在 iOS 编译：`LocalHLSServer` / `RemoteRangeSource` 直接 `import Darwin` 且未加平台条件 | 加依赖后 `make ios` 能过；过不了先补 `#if os(macOS)` 或降级实现 |
| E2 | `MobilePlayerModel` 换用 `PlaybackTimeline` / `VideoFramingMode` / `BufferProfile`（✅ §13.20；音轨 / 字幕轨模型与 `SubtitleParser` 属 ffmpeg 路径，不适用） | 播放器行为不变 |
| E3 | 下沉 `SubtitleLoader` / `EmbeddedSubtitleLoader` 到 `PlaybackCore`（✅ §13.16） | Mac 字幕回归通过 |
| E4 | 播放回归：直链、HLS、回看、字幕、音轨、PiP、横竖屏、续播 | 逐项通过 |

### 阶段 F 设置键与进度

| # | 操作 | 完成判定 |
| --- | --- | --- |
| F1 | `SettingsKeys` 下沉 `LumaDomain`，两端只做读写适配 | 键名与默认值一致 |
| F2 | 进度合并规则写成纯函数并加检查用例 | `swift run LumaDataChecks` 通过 |
| F3 | 修正持久化表述（Mac SQLite / iOS 文件） | 文档与 `Package.swift` 一致 |

### 阶段 G LumaUI 平台化

| # | 操作 | 完成判定 |
| --- | --- | --- |
| G1 | `LumaDesign` 先移除 AppKit import 验证是否真的不需要 | Mac 编译通过 |
| G2 | 引入跨平台图像抽象，把 `NSImage` 从网格层剥离 | Mac 图库渲染不变 |
| G3 | 拆 `LumaDesign` + `LumaGrid` + `LumaDesktopUI` 三个包/目录 | 依赖方向只向下 |
| G4 | iOS 侧加一个临时页面链接 `LumaDesign` + `LumaGrid` 渲染主机图库 | iPhone 能编译并渲染 |

### 阶段 H iPad 前端（第二优先级）

| # | 操作 | 完成判定 | 状态 |
| --- | --- | --- | --- |
| H1 | 定义 `MobileCapability`（`ready` / `building` / `planned`），两端共用 | 入口清单一致 | ✅ §13.16 |
| H2 | `PadShell`：侧栏 218 + 顶栏 + 主区容器 + 断点（<980 收右栏、<760 折叠侧栏） | 五种窗口宽度不破版 | ✅ 断点已接，窄窗未逐档截图 |
| H3 | 抽 `MediaHubChrome`：分类胶囊 + 来源胶囊 + 筛选条 | 影院与资源共用一套 | ✅ `MediaBigTabRail` 收口三处，见 §13.18 |
| H4 | 抽 `MediaDetailRail` 五段，iPhone push 复用同一组 section | 两端详情内容一致 | ✅ 不另抽：`MobileCatalogDetailView` 是唯一实现，两端共用，见 §13.18 |
| H5 | 图库页：网格 + `UploadStatusRow` + 回忆 / 体检 / 最近删除 / 设置改为 push | 与原型图库一致 | 网格已换 `LumaGrid`；整理四页已改 push（四页支持 `embedded`，见 §13.17） |
| H6 | 电视 EPG 网格（Pad 专属，数据复用 `MobileIPTV`） | 与原型直播页一致 | ✅ `PadEPGGrid` 时间网格，见 §13.18 |
| H7 | iPad `Info.plist` 补 `NSPhotoLibraryUsageDescription` 与 `luma` URL scheme | 相册授权、扫码配对可用 | ✅ §13.16 |
| H8 | 按原型逐张比对五个视图 | 图库、本地影院、网盘影院、网络资源、直播全部对上 | 图库 / 影院 / 直播 / 整理四页已截图；资源页内容不便归档，未比对 |

### 阶段 I 收尾

| # | 操作 | 完成判定 |
| --- | --- | --- |
| I1 | 更新 `luma-capability-matrix-2026-12.md` 的 iPad 列与持久化表述 | 与代码事实一致 |
| I2 | Android / Windows 只记录契约路线，不启动改造 | 不新增 Swift 跨语言依赖 |

**当前起点：A1。** A1–A3 不改任何业务代码，先拿到基线、归属表和门禁，再动第一个文件。

---

## 11. 下一步线路图

```svg
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1120 300" width="100%" role="img" aria-label="共享层改造线路图">
  <defs>
    <marker id="rw" markerWidth="9" markerHeight="9" refX="7" refY="3" orient="auto">
      <path d="M0,0 L0,6 L8,3 z" fill="#8a8f98"/>
    </marker>
  </defs>
  <rect x="0" y="0" width="1120" height="300" fill="#ffffff"/>
  <text x="24" y="32" font-family="-apple-system, PingFang SC, sans-serif" font-size="15" font-weight="600" fill="#1f2329">执行线路：每一波都有独立出口，不通过不进下一波</text>

  <rect x="24" y="58" width="160" height="74" rx="10" fill="#f7f8fa" stroke="#8a8f98"/>
  <text x="40" y="84" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">W0 基线</text>
  <text x="40" y="105" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">构建 / 截图 / 门禁</text>
  <text x="40" y="121" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#8a8f98">不改业务代码</text>

  <rect x="204" y="58" width="160" height="74" rx="10" fill="#f7f8fa" stroke="#8a8f98"/>
  <text x="220" y="84" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">W1 移动内核</text>
  <text x="220" y="105" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">LumaMobileKit</text>
  <text x="220" y="121" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#8a8f98">状态 / 缓存 / 回传 / 索引</text>

  <rect x="384" y="58" width="160" height="74" rx="10" fill="#f7f8fa" stroke="#8a8f98"/>
  <text x="400" y="84" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">W2 内容与播放</text>
  <text x="400" y="105" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">元数据 + PlaybackCore</text>
  <text x="400" y="121" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#8a8f98">消除两套实现</text>

  <rect x="564" y="58" width="160" height="74" rx="10" fill="#f7f8fa" stroke="#8a8f98"/>
  <text x="580" y="84" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">W3 三端收口</text>
  <text x="580" y="105" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">设置键 / 进度 / LumaUI</text>
  <text x="580" y="121" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#8a8f98">拆 Design / Grid</text>

  <rect x="744" y="58" width="160" height="74" rx="10" fill="#fff8f4" stroke="#c4552f" stroke-dasharray="5 4"/>
  <text x="760" y="84" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#c4552f">W4 iPad 前端</text>
  <text x="760" y="105" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#8a5a44">2+1 布局 / 组件级复用</text>
  <text x="760" y="121" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#8a5a44">五视图对照原型</text>

  <rect x="924" y="58" width="172" height="74" rx="10" fill="#f7f8fa" stroke="#8a8f98"/>
  <text x="940" y="84" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#1f2329">W5 收尾</text>
  <text x="940" y="105" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">能力矩阵 / 口径</text>
  <text x="940" y="121" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#8a8f98">Android 只记录路线</text>

  <line x1="184" y1="95" x2="200" y2="95" stroke="#8a8f98" stroke-width="1.5" marker-end="url(#rw)"/>
  <line x1="364" y1="95" x2="380" y2="95" stroke="#8a8f98" stroke-width="1.5" marker-end="url(#rw)"/>
  <line x1="544" y1="95" x2="560" y2="95" stroke="#8a8f98" stroke-width="1.5" marker-end="url(#rw)"/>
  <line x1="724" y1="95" x2="740" y2="95" stroke="#c4552f" stroke-width="1.5" stroke-dasharray="5 4" marker-end="url(#rw)"/>
  <line x1="904" y1="95" x2="920" y2="95" stroke="#8a8f98" stroke-width="1.5" marker-end="url(#rw)"/>

  <rect x="24" y="168" width="1072" height="104" rx="10" fill="#fafafa" stroke="#d9dde5"/>
  <text x="44" y="194" font-family="-apple-system, PingFang SC, sans-serif" font-size="12" font-weight="600" fill="#1f2329">四道闸门</text>
  <text x="44" y="218" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">Q1：swift build + make ios + make smoke-ios 全绿，才进 W1。</text>
  <text x="44" y="238" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">Q2：iPhone 与 iPad 都能 import LumaMobileKit，才进 W2。</text>
  <text x="44" y="258" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5c6370">Q3：PlaybackCore 在 iOS 编译通过，才进 E2；Q4：LumaDesign / LumaGrid 可被 iOS 链接，才进 W4。</text>
</svg>
```

| 波次 | 包含步骤 | 目标 | 进入条件 | 出口 |
| --- | --- | --- | --- | --- |
| W0 基线 | A1–A3 | 拿到基线、文件归属表、import 门禁 | 无 | 三条命令通过，截图留档 |
| W1 移动内核 | B1–B3、C1–C7 | iPhone / iPad 共用同一套逻辑 | Q1 | iPhone 无回归；Kit 被两个 App 链接 |
| W2 内容与播放 | D1–D4、E1–E4 | TMDB / 豆瓣 / 播放规则只剩一套 | Q2 | TMDB 单实现；播放八项回归全过 |
| W3 三端收口 | F1–F3、G1–G4 | 设置键、进度、视图层收口 | W2 | `LumaDesign` / `LumaGrid` 可被 iOS 链接 |
| W4 iPad 前端 | H1–H8 | 组件级复用，按原型 2+1 落地 | Q4 | 五个视图逐张对上原型 |
| W5 收尾 | I1–I2 | 文档口径与代码一致 | W4 | 能力矩阵、跨端规则同步完成 |

波次规则：

1. **每波只做本波清单**，出现跨波改动先回到本文档调整顺序。
2. 每波结束更新三处：本文件的状态、[能力矩阵](../product/luma-capability-matrix-2026-12.md)、项目记忆里的现状快照。
3. W2 的 E1 是可行性闸门；Q3 不过就先修平台条件，不允许把 `PlaybackCore` 半接进来。
4. W4 只能在 W1 与 W3 都完成后开始，避免 iPad 再次长出一套私有实现。

**现在只做 W0。**

---

## 12. 文件归属表（A2 产出）

口径：`Kit` 直接进 `LumaMobileKit`；`拆分` 表示逻辑进 Kit、视图留 UI；`SharedUI` 是 iPhone / iPad 共用视图；`PhoneUI` / `PadUI` 是页面外壳。共 50 个文件：Kit 10、拆分 8、SharedUI 25、PhoneUI 6、PadUI 1。

### 12.1 直接进 Kit（10）

| 文件 | 依据 |
| --- | --- |
| `MobileProgress.swift` | 续看记录，纯 Foundation |
| `MobileTVReminders.swift` | 预约 / 追剧 / 赛事，`UserNotifications` |
| `MobileKeychainVault.swift` | 钥匙串读写，`Security` |
| `MobileSources.swift` | 主机源 + 本机源合并 |
| `MobileCloud.swift` | 网盘账号与凭据 |
| `MobileCache.swift` | 文件缓存与快照；`MobileCacheKind.color` 留 UI |
| `MobileSkillCode.swift` | 技能码解析与应用 |
| `MobileHostModel.swift` | 连接 / 分页 / 缩略图；图像类型需改 `Data` |
| `MobileLocalPhotos.swift` | PhotoKit 读、原片导出、最近删除 |
| `MobileTMDB.swift` | TMDB 请求；P2 再并入 `LumaSourceKit` |

### 12.2 需要拆分（8）

| 文件 | 进 Kit | 留 UI | 状态 |
| --- | --- | --- | --- |
| `MobileScrape.swift` | 凭据读写与迁移 | `MobileScrapeSettingsPage` | 待做 |
| `MobileCatalog.swift` | `MobileCatalogClient`、`MobileArtworkCache`、`CinemaRail` | 封面视图与缓存视图 | ✅ §13.15 |
| `MobileUpload.swift` | `MobileUploadQueue` | `PhoneUploadSheet` | 待做 |
| `MobileHot.swift` | 全网算分、榜单缓存、`MobileReleaseDates` | `PhoneHotRail`、`DoubanPoster` | ✅ §13.15 |
| `MobileIPTV.swift` | 合流 / 排序 / EPG 数据 / 回看模板 | 节目单与频道视图 | ✅ §13.15 |
| `PhoneLibraryInsights.swift` | `MobileMemoryBuilder`、`MobileHealthScanner` | 回忆 / 体检 / 最近删除 / 设置页面 | 待做 |
| `PhoneLibraryVision.swift` | `MobileVisionIndex`、`MobileVisionKind` | `PhoneVisionView` | 待做 |
| `PhoneDanmaku.swift` | `MobileDanmakuStore` | `DanmakuOverlay` | 待做 |

### 12.3 SharedUI（25）

`MobilePlayer`、`PhoneViewer`、`PhoneLocalViewer`、`PhonePhotoEditor`、`PhoneAssistantView`、`MobileSourceViews`、`PhoneWatchTrail`、`PhoneAlbumView`、`PhoneCacheSheet`、`PhoneComponents`、`PhoneTheme`、`PhoneLoading`、`PhoneBrand`、`MobileTokens`、`MobilePaging`、`MobilePhotoPager`、`MobilePerson`、`MobileGlobalSearchView`、`MobileCloudViews`、`MobileSourceHub`、`MobileResourceSiteLibrary`、`MobileSkillCodeSheet`、`MobileTVReminderSheet`、`PairingSheet`、`LumaLaunch`。

### 12.4 PhoneUI / PadUI（7）

| 文件 | 归属 |
| --- | --- |
| `PhoneRootView.swift` | PhoneUI，五 Tab 外壳 |
| `PhoneLibraryView.swift` | PhoneUI，照片 / 相簿 / 搜索三段 |
| `PhoneCinemaView.swift` | PhoneUI，手机分类导轨 |
| `PhoneResourceView.swift` | PhoneUI，两级选择器 |
| `PhoneTVView.swift` | PhoneUI，直播 / 夜航 / 回看 |
| `PhoneMeView.swift` | PhoneUI，设置分组 |
| `PadRootView.swift` | PadUI，侧栏 + 主区外壳 |

---

## 13. W0 执行记录（2026-12-02）

### 13.1 结果

| 项 | 结果 | 说明 |
| --- | --- | --- |
| Mac 编译 | ✅ | `swift build --product Luma` 通过 |
| iPhone / iPad 编译 | ✅ | `make ios` 两个 scheme 均通过 |
| iOS 联调冒烟 | ✅ | `make smoke-ios` 配对成功（127.0.0.1:8790） |
| 五张基线截图 | ✅ | `build/baseline-ios-2026-12-02/{library,cinema,tv,resource,me}.png`（`/build/` 已 gitignore） |
| 文件归属表 | ✅ | 见 §12，共 50 个文件 |
| import 门禁 | ✅ | `Tools/dev/check_shared_imports.sh` 已新增并执行通过 |
| 检查用例 | 待补 | A1 只跑构建与冒烟；`LumaCoreChecks` 等留到 W1 结束时一起跑 |

### 13.2 本轮环境修正

1. `make ios` 原命令只写 `name=iPhone 17`，xcodebuild 的 `latest` 会解析到没有该机型的 27.2 运行时，直接报“找不到设备”。已在 `Makefile` 与 `Tools/dev/smoke_ios.sh` 固定 `SIM_OS=26.0`。
2. 模拟器首次访问相册会弹「完全访问照片图库」；只执行 `simctl privacy grant photos` 不够，需授权后重启模拟器，否则五张截图都会被系统弹窗覆盖。后续重拍按「grant → shutdown → boot → 启动截图」执行。

### 13.3 基线口径

- 截图时主机为 `LumaHostDev`，图库 60 项、0 段视频；影院 / 资源 / 电视均为空态（开发主机没有配源）。
- 图库首屏显示 60 项缓存，视觉四类导轨尚未跑出结果（首次索引在后台）。
- 因此基线比对只覆盖“连接正常 + 空态/首屏”这一层；等 W1 结束时再用同一套截图比对回归。

### 13.4 下一步

W0 已完成，可以进入 **W1 移动内核**：B1 建 `LumaMobileKit`，B2 搬三个零依赖文件，B3 冒烟对比本轮截图。

### 13.5 W1 进展：B1–B3 完成（2026-12-02）

| 步骤 | 结果 |
| --- | --- |
| B1 建包 | `Package.swift` 新增 `LumaMobileKit`（依赖 Core / ContentCore / Domain / RemoteClient / SourceKit / PlaybackCore）；`LumaMobileUI` 改为依赖它 |
| B2 搬文件 | `MobileProgress`、`MobileTVReminders`、`MobileKeychainVault` 移入 `Sources/LumaMobileKit/`；可见性改 `package`；9 个引用方补 `import LumaMobileKit` |
| B3 回归 | `make ios` 双 scheme、`make smoke-ios`、`check_shared_imports.sh` 全过；`library-after-w1.png` 与基线一致 |

踩到的两个点：

1. struct 的 memberwise init 是 `internal`，跨模块必须显式写 `package init`（本次是 `MobileTVProgramRef`）。
2. `smoke-ios` 会 uninstall / install，TCC 权限随之重置；截图前仍需「grant → shutdown → boot」，否则会被相册弹窗盖住。

下一步：C1，搬 `MobileSources` / `MobileCloud` / `MobileCache`。

### 13.6 W1 进展：C1 完成（2026-12-02）

| 项 | 结果 |
| --- | --- |
| 搬迁 | `MobileSources`、`MobileCloud`、`MobileCache` 移入 `Sources/LumaMobileKit/`，Kit 现有 6 个文件 |
| 可见性 | 顶层声明与 depth-1 成员统一 `package`（Sources 29 处 / Cloud 26 处 / Cache 45 处） |
| 减依赖 | `MobileCache.swift` 去掉 `import SwiftUI`；`MobileCloud.swift` 去掉多余的自我 import |
| 补 init | `MobileCloudAccount`、`MobileHostSnapshot` 显式 `package init` |
| 留 UI | `MobileCacheKind.tint` 作为 `private extension` 留在 `PhoneCacheSheet.swift` |
| 引用方 | 17 个 UI 文件补 `import LumaMobileKit`（补漏 `MobileIPTV.swift`） |
| 回归 | `make ios` 双 scheme、`make smoke-ios`、`check_shared_imports.sh`、`swift build --product Luma` 全过 |

C1 的边界确认：`MobileCache` 是纯文件层（`nonisolated`），可以放心进 Kit；配色、图标、文案这类只服务界面的东西一律不上移。

下一步：C2，`MobileScrape` 拆成凭据逻辑（Kit）+ 设置页（UI）。

### 13.7 W1 进展：C2 完成（2026-12-02）

| 项 | 结果 |
| --- | --- |
| 新增 | `Sources/LumaMobileKit/MobileScrapeConfig.swift`：TMDB Key / 豆瓣 Cookie 的钥匙串读写、旧键迁移、主机配置采纳、连通性测试，全 `package`，不依赖 SwiftUI |
| 瘦身 | `Sources/LumaMobileUI/MobileScrape.swift` 只剩 `MobileScrapeSettingsPage`，238 行 → 129 行 |
| 引用方 | `MobileTMDB.swift` 补 `import LumaMobileKit`（其余三处已在） |
| 回归 | `make ios` 双 scheme、`make smoke-ios`、`check_shared_imports.sh` 全过 |

拆分的界线：凭据的读写与校验属于「本机持有的事实」，进 Kit；`List` / `SecureField` / 提示文案留在 UI。这样 iPad 的设置页只要复用同一个 `MobileScrapeConfig`，不必再抄一份钥匙串逻辑。

下一步：C3，`MobileSkillCode` 与回传队列下沉。

### 13.8 W1 进展：C3 / C4 完成（2026-12-02）

| 步骤 | 结果 |
| --- | --- |
| C3 技能码 | `MobileSkillCode`（含 `MobileSkillCodeError`、`Resolved`、`HistoryEntry`）整体移入 `Sources/LumaMobileKit/`，全 `package`，只有 `MobileSkillCodeSheet` 一个调用方 |
| C3 回传队列 | **暂缓**：`MobileUploadQueue` 依赖 `MobileHostModel` 与 `MobileLocalLibrary`，顺序上要等 C7 把 `MobileHostModel` 的 SwiftUI 耦合去掉，随 C7 一起搬 |
| C4 本机相册 | `MobileLocalPhotos.swift` 拆成 Kit 的 `MobileLocalPhotos.swift`（模型 + `MobileLocalLibrary` + `MobileOriginalExport`，664 行）与 UI 的 `MobileLocalThumb.swift`（27 行缩略图视图） |
| C4 依赖口径 | Kit 里保留 UIKit（`UIImage` / `UIApplication`），只禁 SwiftUI；iPhone 与 iPad 都能用 UIKit，`Image` 视图仍在 UI 层组装 |
| 引用方 | `PhonePhotoEditor` / `PhoneAlbumView` / `PhoneLibraryInsights` / `PhoneLocalViewer` / `PhoneLibraryVision` / `PadRootView` 补 `import LumaMobileKit` |
| 回归 | `make ios` 双 scheme、`make smoke-ios`、`check_shared_imports.sh`、`swift build --product Luma` 全过 |

自动批改可见性的教训：用脚本给整个文件加 `package` 时，函数体里的局部 `let`、以及 `guard` / `if` 多行条件的续行都会被误加，编译器报「Attribute 'package' can only be used in a non-local scope」。做法是先按报错行号精确回退，再人工确认多行条件续行，最后靠编译收敛。

下一步：C5，`PhoneLibraryInsights` 拆出 `MobileMemoryBuilder` 与 `MobileHealthScanner`。

### 13.9 W1 进展：C5 / C6 / C7a 完成（2026-12-02）

| 步骤 | 结果 |
| --- | --- |
| C5 回忆与体检 | `MobileMemory`、`MobileMemoryBuilder`、`MobileHealthIssue`、`MobileHealthScanner` 移入 Kit 的 `MobileLibraryInsights.swift`；`PhoneLibraryInsights.swift` 只剩视图（699 → 533 行） |
| C6 本机识别 | `MobileVisionKind`、`MobileVisionGroup`、`MobileVisionSummary`、`MobileVisionIndex` 移入 Kit 的 `MobileVisionIndex.swift`；`PhoneLibraryVision.swift` 只剩 `PhoneVisionView` |
| C7a 弹幕 | `MobileDanmakuStore` 移入 Kit 的 `MobileDanmaku.swift`；`DanmakuOverlay` 留在 UI |
| Kit 现状 | 12 个文件：Cache / Cloud / Danmaku / KeychainVault / LibraryInsights / LocalPhotos / Progress / ScrapeConfig / SkillCode / Sources / TVReminders / VisionIndex |
| 回归 | `make ios` 双 scheme、`make smoke-ios`、`check_shared_imports.sh`、`swift build --product Luma` 全过 |

两处需要补 `package init`：`@Observable` 的类（`MobileDanmakuStore`）与只有默认值的 struct，隐式 init 都是 `internal`。

批处理脚本的三条硬规则（这轮踩全了）：
1. `case` 不能带 `package`；
2. 收尾的 `}`、`]`、`)` 行不能带 `package`；
3. 别把原文件的 `import` 行一起复制进 Kit，否则会与手写 import 重复并触发「ambiguous implicit access level」。

下一步：C7b，`MobileHostModel` 的缩略图从 `Image` 改 `Data`，然后把 `MobileUploadQueue` 一起搬进 Kit。

### 13.10 W1 进展：C7b 完成，W1 收口（2026-12-02）

| 步骤 | 结果 |
| --- | --- |
| 缩略图去 SwiftUI | `MobileHostModel.thumbnails` 由 `[String: Image]` 改为 `[String: UIImage]`，解码改 `UIImage(data:)`；`MobileHostModel.swift` 不再 `import SwiftUI` |
| 错误翻译下沉 | `PhoneFriendlyError` → Kit 的 `MobileFriendlyError`（纯字符串映射），主机状态文案与 iPad 共用 |
| 主机模型下沉 | `MobileHostModel`（含 `MobileDeviceName`、`Stage`、`PairingPrompt`、`HostNotice`）整体进 Kit；对外保留 `public`，因为两个 App 外壳要自己构造 |
| 回传队列下沉 | `MobileUploadQueue` 进 Kit；`PhoneUploadSheet` 留在 UI |
| 产品与外壳 | `Package.swift` 新增 `LumaMobileKit` library product；`Apps/project.yml` 两个 target 加该依赖；两个 `App.swift` 补 `import LumaMobileKit` |
| 视图改造 | 4 处缩略图消费点改 `Image(uiImage:)`（图库网格、列表行、iPad 网格、查看器） |
| Kit 现状 | 15 个文件：Cache / Cloud / Danmaku / FriendlyError / HostModel / KeychainVault / LibraryInsights / LocalPhotos / Progress / ScrapeConfig / SkillCode / Sources / TVReminders / Upload / VisionIndex |
| 回归 | `make ios` 双 scheme、`make smoke-ios`、`check_shared_imports.sh`、`swift build --product Luma` 全过 |

**W1 到此收口**：连接、源、缓存、回传、足迹、提醒、凭据、技能码、本机相册、识别、弹幕、回忆/体检全部在 `LumaMobileKit`，UI 层只剩视图与配色。iPad 只要复用同一套 Kit，界面另写即可。

> 补记（§13.15）：当时 §4 P1 / §12.2 还列了 `MobileCatalog` / `MobileIPTV` / `MobileHot` 三份逻辑，实际到 §13.15 才搬完。上文「W1 收口」只对已列清单成立，不是对 §12.2 全部条目成立。

下一步进 W2：TMDB / 豆瓣 / TVDB 下沉 `LumaSourceKit`，并验证 `PlaybackCore` 接 iOS（闸门 Q3）。

### 13.11 W2a 完成：刮削客户端下沉（2026-12-02）

先把「遗留问题」清掉，再动 W2。

| 项 | 结果 |
| --- | --- |
| 模拟器自愈 | 本机 `iPhone 17` 被删过，`make ios` 直接失败。新增 `Tools/dev/sim.sh`：按「机型名 + iOS 版本」解析 UDID，找不到就现建；`Makefile` 与 `smoke_ios.sh` 全部改用 UDID，机型名只当标签 |
| 超时可注入 | `TMDBClient` / `DoubanClient` 原本读 App 的 `AppSettings.shared.cinemaRequestTimeout`，下沉后改成自带 `timeout`（默认 20 秒） |
| 下沉范围 | `CinemaMetadataSource`（协议）、`TMDBClient`、`DoubanClient`、`TVDBClient`、`DoubanTrailerClient` 五个文件 → `Sources/LumaSourceKit/Metadata/`，可见性统一 `package` |
| 引用方 | 6 个 App 文件补 `import LumaSourceKit`；`LibraryStore+CinemaFiles` 的构造点不变 |
| 回归 | `swift build --product Luma`、`make ios` 双 scheme、`make smoke-ios`、`check_shared_imports.sh` 全过 |

`package` 可见性的三条硬规则（这轮又踩到）：
1. `package protocol` 里的要求不能写 `package`；
2. `LocalizedError.errorDescription`、`Identifiable.id` 这类协议见证，可见性必须与类型同级（`package`）；
3. 局部 `let` / 多行条件续行不能加 `package`。

**仍未收口**：`Sources/LumaMobileUI/MobileTMDB.swift`（394 行）还是自己一套 JSON 解析。要与共享客户端合并，得先给 `TMDBClient` 补上 iOS 用到的能力——榜单 `trending`、上映日期、背景图、人物作品列表、季列表——否则只能半迁移。这一步放在 W2b，单独做。

下一步：W2b 补共享能力 + 收掉 `MobileTMDB`。

### 13.12 W2b + 模拟器基线（2026-12-02）

| 项 | 结果 |
| --- | --- |
| 网络小工具 | `MobileHTTP`（轻量外链请求）从 `MobileCatalog.swift` 移到 Kit 的 `MobileHTTP.swift`，依赖 `LumaContentCore` 的 transport |
| TMDB 客户端 | `MobileTMDB`（394 行，搜索 / 详情 / 分集 / 人物 / 榜单 / 背景图 / 作品列表）整体移入 Kit，iPhone 与 iPad 共用一份；`MobileScrapeConfig` 仍在 Kit，钥匙串读取不变 |
| Kit 现状 | 17 个文件、4360 行 |
| 引用方 | `PhoneComponents`、`MobilePerson` 补 `import LumaMobileKit` |
| 回归 | `make ios` 双 scheme、`make smoke-ios`、`check_shared_imports.sh` 全过 |

**模拟器基线改为最新机型**（机器上被重置过，且 `sim.sh` 早期版本按标识串硬猜版本，导致每次调用都新建一台，误建了 6 台 iPhone / 5 台 iPad）：

| 角色 | 机型 | OS |
| --- | --- | --- |
| iPhone | iPhone 18 Pro Max | 27.2 |
| iPad | iPad Pro 13-inch (M5) | 26.4（27.2 上没有 iPad Pro） |

`sim.sh` 已改为用 `simctl list runtimes -j` 的「标识 → 版本」映射来匹配，同名多台时固定取第一台；重复设备已清理，现在只留一台 iPhone、一台 iPad。

**真机测试记录（iPhone 18 Pro Max / iOS 27.2）**：

| 页面 | 结果 |
| --- | --- |
| 图库（已配对主机） | 草甸 / 瀑布 / 花丛缩略图按日期分组正常渲染，验证 `thumbnails: [String: UIImage]` → `Image(uiImage:)` 这条链路 |
| 我的 › 刮削与资料 | 页面正常，显示「未配置」，`MobileScrapeConfig` 迁移后回填与文案无异常 |
| 影院源 | 网盘 / 在线影院两张卡与「怎么把 mac 的源带过来」正常 |
| iPad（iPad Pro 13-inch / iOS 26.4） | 2+1 布局成立：左侧 218pt 侧栏（图库 / 影院 / 电视 / 设备 / 整理），主区为「主机与设备」；配对弹层正常弹出 |

**没能验证的部分**：本机没有 TMDB API Key，`MobileTMDB` 的搜索、详情、分集、人物、榜单全部走「未配置 → 直接返回 nil」的快速通道，深路径没有真实数据可跑。要闭环这段，需要一个 Key（或一个可用的镜像地址）。

### 13.13 Q3 闸门 + W3 F1–F3 完成（2026-12-02）

**Q3（E1 可行性闸门）：`PlaybackCore` 能在 iOS 编译——通过**

```
xcrun --sdk iphonesimulator swiftc -typecheck -target arm64-apple-ios18.0-simulator Sources/PlaybackCore/*.swift
→ 0 error
```

`LocalHLSServer` / `RemoteRangeSource` / `HLSRelay` 的 `import Darwin` 在 iOS 上本来就有，不需要 `#if os(macOS)` 也不需要降级实现。只剩 3 类 Swift 6 模式警告（`StreamPlanner` 没显式 `import CoreGraphics`、`VideoPlayerModel` 在 actor 外读 `item.asset`），当前语言模式不影响构建。

**F1：`SettingsKeys` 下沉 `LumaDomain`**

| 项 | 结果 |
| --- | --- |
| 新位置 | `Sources/LumaDomain/Settings/SettingsKeys.swift`，`public enum SettingsKeys`；App target 下的旧文件已删除 |
| 客户端键 | 新增 `mobile*` 一组（`luma.*` 前缀）。**字符串保持原样不重命名**：Mac 与客户端的 `UserDefaults` 各自独立，改键名只会丢掉用户已有的值 |
| 跨端键 | `mobileTVSegment` / `mobileTVSource` / `mobileTVGroup` / `tvPlaylists` / `tvEnabled` / `tvRefreshedAt` / `tvHubTab` / `tvChannelDensity` 与 Mac 电视模块字面量相同，本来就共用 |
| 字面量替换 | `@AppStorage("luma.*")` 53 处、`forKey: "luma.*"` 29 处全部改为引用常量 |
| 重复声明收敛 | `MobileCache.autoTrimKey`、`IPTVBrowserModel.Keys` 前四项、`TVDatabase` 的四个电视键改为指向同一常量 |
| 默认值 | 逐处核对过：同一键在各处的默认值没有分歧（`wifiOnly`/`pip`/`motion`/`feature.*`/`library.*` 均为一致值），因此默认值仍留在 `@AppStorage` 声明处 |

**F2：进度合并规则抽成纯函数**

| 项 | 结果 |
| --- | --- |
| 纯函数 | `Sources/LumaDomain/Playback/PlaybackProgressMerge.swift`：`preferred(firstUpdatedAt:firstPosition:secondUpdatedAt:secondPosition:)` → `.first` / `.second`。`updatedAt` 更新的胜出；时间戳相同时取位置更靠前的一份；都相同则稳定取第一份 |
| 记录合并 | `CinemaProgressRecord.merged(with:)`、`CatalogProgress.merged(with:)`（`package`），整条记录跟着胜出的一份走 |
| 接入 | `SourcePlaybackProgressStore.upsertCinema` / `upsertCatalog` 改为「既有记录与本次写入合并」，乱序写入不会把进度回退；`persistProgress` 落的是胜出的那份 |
| 用例 | `Tests/LumaDataChecks` 新增 `runPlaybackProgressMergeChecks()`，9 条断言覆盖时间戳胜出、时间相同取靠前、完全相同时的稳定性、两种记录类型的整条合并 |

**F3：持久化口径修正**

- §2.1 的 L3 / L4 / L5 三行按代码事实重写（刮削客户端已下沉、`PlaybackCore` 已链接 iOS、持久化后端按端不同）。
- P4 的「持久化口径」一行定为：**Mac 用 SQLite（`LumaPersistence`），iPhone / iPad 用 JSON 文件 + `UserDefaults` + Keychain**。不追求存储层共用，只共用键名、默认值与合并规则。

**回归**

| 命令 | 结果 |
| --- | --- |
| `swift build` | 通过 |
| `make ios`（LumaMobile + LumaPad） | 通过，0 error |
| `Tools/dev/check_shared_imports.sh` | 通过 |
| `swift run LumaDataChecks` / `LumaCoreChecks` / `LumaContentChecks` | 全部检查通过 |

**下一步**：W3 还剩 G1–G4（视图层拆分），见下节。W2 剩下的两块（E2 播放器接 `PlaybackCore`、D2–D4 两份 TMDB 合并）按用户要求先放着。

### 13.14 W3 G1–G4 完成：视图层拆三块，iPhone 上跑通（2026-12-02）

**G1：`LumaDesign` 真的不需要 AppKit**

`LumaDesign.swift` 里的 `import AppKit` 是纯遗留：全文没有任何 `NS*` 类型。删掉后 Mac 照常编译。

**G2：跨平台图像抽象**

| 新增 | 位置 | 作用 |
| --- | --- | --- |
| `LumaImage` | `LumaDesign/LumaImage.swift` | `NSImage` / `UIImage` 的平台别名；网格层不再出现 `NSImage` |
| `Image(lumaImage:)` | 同上 | 省掉调用方写 `nsImage:` / `uiImage:` 的分支 |
| `Color.lumaQuaternaryLabel` / `Color.lumaWindowBackground` | 同上 | 占位底色与页面底色，两端各取系统语义色 |
| `LumaImage.lumaPixelSize` | 同上 | 实际像素尺寸（`NSImage.representations` / `UIImage.cgImage`） |
| `LumaColorMath.rgb(of:)` | 同上 | `LumaSurfaces.onTint` 的亮度判断不再依赖 `NSColor` |
| `LumaPlatform` | `LumaGrid/LumaPlatform.swift` | 多选修饰键、连击次数、双击间隔；触屏端给出等价默认值 |

改动面：`PhotoThumbnailView`、`PhotoCell`、`PhotoGrids`、`PhotoMarqueeSelection`、`PersonAvatarRegistry`、`DragSupport`、`LumaSurfaces` 全部去掉 `import AppKit`。`NSImage` 现在只剩 `PhotoWallView`（桌面画布）在用。

**G3：拆成三个 target**

| target | 内容 | 平台 |
| --- | --- | --- |
| `LumaDesign` | `LumaDesign` / `LumaSurfaces` / `LumaImage` / `ViewSupport` | 跨平台 |
| `LumaGrid` | `PhotoCell` / `PhotoGrids` / `PhotoThumbnailView` / `PhotoGridHost` / `PhotoMarqueeSelection` / `PersonAvatarRegistry` / `DragSupport` / `LumaPlatform` | 跨平台 |
| `LumaDesktopUI` | `PhotoWallView` / `WindowAccessor` / `KeyboardMonitor` | 仅 macOS |
| `LumaUI` | 只剩一个 `@_exported` 文件 | 兼容入口，Mac App 的 6 处 `import LumaUI` 不用改 |

`package` 可见性在同一条 `Package.swift` 里跨 target 依然成立，所以拆包没有改任何访问级别。`LumaMobileUI` 增加了 `LumaDesign` / `LumaGrid` 依赖——这就是 Q4 的验证方式：两个跨平台包被 iOS 编进来。

`Tools/dev/check_shared_imports.sh` 加了一条：`LumaDesign` / `LumaGrid` 里的 `import AppKit` 必须紧跟在 `#if canImport(AppKit)` 后面。

**G4：iPhone 上真的渲染出来了**

新增临时探针 `Sources/LumaMobileUI/PhoneGridProbe.swift`，用 `SIMCTL_CHILD_LUMA_DEV_GRID=1` 打开：把主机图库映射成 `PhotoItem`、注入 `ThumbnailLoaderRegistry`（主机缩略图是快照后批量预取的，探针里轮询等待），再用 `SquarePhotoGrid` 铺满整屏。

实测（iPhone 18 Pro Max / iOS 27.2，主机 `LumaHostDev` 60 项）：

| 检查 | 结果 |
| --- | --- |
| `LumaGrid` 渲染 | 3 列满宽网格，60 张全部出图 |
| 缩略图管线 | `ThumbnailLoaderRegistry` 注入生效，`PhotoCell` 的快速层与目标档位逻辑原样复用 |
| 设计基底 | 页面底色、圆角、间距与 Mac 一致 |

探针里踩到的两个坑（都只在探针，不影响正式实现）：`PhotoItem` 的 id 是 UUID，映射表必须放在引用类型里，否则注入的闭包读到的是旧快照；格子的 `.task(id:)` 不会因为缩略图后到而重跑，所以加载器要等而不是立刻返回 nil。

**回归**

| 命令 | 结果 |
| --- | --- |
| `swift build`（含 `Luma` 可执行产物） | 通过 |
| `make ios`（LumaMobile + LumaPad） | 通过，0 error |
| `Tools/dev/check_shared_imports.sh` | 通过 |
| `swift run LumaDataChecks` / `LumaCoreChecks` / `LumaContentChecks` | 全部检查通过 |

顺带修好 `make ios-run`：它还在用已不存在的 `iPhone 17`，现在和其它入口一样走 `Tools/dev/sim.sh` 取 UDID。

**W3 收口。** 下一步进 W4（iPad 前端）：`MobileCapability`、`PadShell` 2+1 布局、`MediaHubChrome` / `MediaDetailRail`、图库页换成 `LumaGrid`、EPG 网格、iPad `Info.plist` 权限与 `luma` scheme。

### 13.15 补 §12.2 三笔欠账：Catalog / IPTV / Hot 进 Kit（2026-12-02）

审计文档与代码时发现 §13.10 的「W1 收口」只覆盖了当时的清单，§4 P1 / §12.2 列的三份逻辑一直留在 UI：

| 文件 | 搬进 Kit 的部分 | 留在 UI 的部分 |
| --- | --- | --- |
| `MobileCatalog.swift` | `MobileCatalogClient`（provider / 分类 / 首页 / 列表 / 搜索 / 详情 / 剧集 / 播放地址 / 封面取流）、`MobileArtworkCache`（内存 + 磁盘、in-flight 去重、降采样）、`CinemaRail`（影院首屏一轨模型） | `CatalogArtwork` / `RemoteArtwork` 两个视图 |
| `MobileIPTV.swift` | `MobileChannel` / `MobileChannelGroup` / `MobileIPTVClient` / `MobileEPG` / `MobileCatchupURL` / 私有 `XMLTVParser` | 频道网格、详情、EPG 时间轴等视图 |
| `MobileHot.swift` | `MobileHotItem` / `MobileHotKey`（片名归一化 + 全网算分）/ `MobileDouban` / `MobileHotStore`（6 小时 TTL 快照）/ `MobileReleaseDates` | `PhoneHotRail` / `DoubanPoster` |

`CinemaRail` 原本是 `PhoneCinemaView.swift` 里的内部结构，`MobileHotKey.network(rails:)` 要用它才算得出全网热度，所以一并搬进 Kit 并显式写出了 `package init`。

`package` 这轮又踩到三条：

- `private(set) var` 跨模块要写成 `package private(set) var`，否则 UI 读不到 `store.tmdb`；
- `@MainActor` 不能和 `package` 挤在一起写成 `package @MainActor`（单独一行时编译报 `Expected declaration`）；
- 拆分脚本按 `// MARK:` 切口时容易漏掉文件末尾的 `#endif`。

**Kit 现状**：20 个文件 / 5,777 行（此前 17 个 / 4,361 行）。`LumaMobileUI` 从 23,686 降到 22,295 行。

**回归**：`swift build`、`make ios`、`Tools/dev/check_shared_imports.sh` 全过。

下一步：EPG 的 XMLTV 解析还两份（`Luma/Services/TV/TVEPGService.swift` 的 `XMLTVParserDelegate` vs Kit 内的 `XMLTVParser`），这是下一个三端重复点。
### 13.16 三个重复点收口 + W4 第一刀（2026-12-02）

**一、XMLTV 解析只剩一份**

新增 `Sources/LumaDomain/XMLTVParser.swift`：`XMLTVParser.parse(Data/String)` + `filtered(_:days:bufferDays:)` + `XMLTVDate`。
放在 `LumaDomain` 而不是 `LumaContentCore`，原因是 `TVEPGProgram` / `TVEPGData` 就在 `LumaDomain`，且 `LumaContentCore` 不能反向依赖它。

- Mac `TVEPGService.parse` 改成「共享解析 + ±3.5 天窗口过滤」，`XMLTVParserDelegate` / `XMLTVDate` 删除；
- iPhone / iPad `MobileEPG` 直接用共享解析（不过滤，保持原行为），Kit 里的私有 `XMLTVParser` 删除；
- 顺带修好两处旧问题：时间解析不再每条节目都新建 `DateFormatter`（9 MB 节目单上是明显开销）；`mobile` 的 id 由 `channel-rawStart` 统一为 `channel#epoch`，多份节目单合并去重更稳。

`Tests/LumaDataChecks` 新增 `runXMLTVChecks()`（11 条）：零时长 / 空标题不入库、台名去重、`+0800` 时区解析、窗口过滤与 `days: nil` 直通、非法 XML 返回 nil。

**二、字幕加载下沉 `PlaybackCore`（E3）**

| 新增 | 内容 |
| --- | --- |
| `PlaybackCore/SubtitleLocator.swift` | 同目录外挂字幕发现 + 语言偏好排序；图库根目录用 `ignoredRoot:` 参数传入，不再依赖 `LibraryPaths` |
| `PlaybackCore/EmbeddedSubtitleExtractor.swift` | ffmpeg 抽内嵌字幕轨；ffmpeg 路径由调用方注入。整类型 `#if os(macOS)`——iOS 不能起子进程 |

Mac 的 `SubtitleLoader` / `EmbeddedSubtitleLoader` 缩成薄壳（各自 30 行），只注入 `LibraryPaths.root` 与 `FFmpeg.executable`，调用点一处没改。

**三、TMDB 只剩一套请求（D2/D3）**

新增 `Sources/LumaSourceKit/Metadata/TMDBAPI.swift`：`defaultAPIBase` / `defaultImageBase`、`request(path:items:)`、`object(path:items:)`（宽松版）、`imageURL(path:size:)`、`cleanedTitle` / `normalizedTitle` / `year(from:)`、`bestMatch(in:query:isTV:year:requirePath:)`，以及文件级 `TMDBError`。

- `TMDBClient` 内部的 `request` / `imageURL` / `session` 全部改为委托 `TMDBAPI`，对外 API 不变；
- `MobileTMDB` 删掉自己的 `apiBase` / `imageBase` / `request` / `clean` / `normalize` / `parseYear`，改为「挑字段 → 调 `TMDBAPI`」；`backdrop` 与 `search` 的打分统一走 `bestMatch`；
- `MobileScrapeConfig.testTMDB`、`AppSettings` 的两个默认值、`CinemaSettingsSection` 的两个占位符都改引用常量。

验收口径：`rg "api.themoviedb.org|image.tmdb.org" Sources` 只剩 `TMDBAPI.swift`（另有一句注释提到 image.tmdb.org，不含 URL）。

> **D3 的双跑比对没做成**：本机访问不到 `api.themoviedb.org`（`curl` 返回 000，而 example.com 正常），用户给的 Key 无法在线验证。**合并是结构性完成，线上结果一致性待有网络的环境补测。**

**四、W4 第一刀：iPad 前端**

| 项 | 结果 |
| --- | --- |
| `MobileCapability` | 新增 `LumaMobileKit/MobileCapability.swift`：12 个入口（`ready` / `building` / `planned`），iPad 侧栏的「图库 / 影院 / 电视 / 设备 / 整理」四项全部改成从它取标题与图标 |
| 断点 | `PadRootView` 改用 `GeometryReader`：可用宽度 < 760 侧栏折叠成 64pt 图标栏，< 980 收起影院右栏 |
| 图库 | 新增 `MobileHostGridBridge`（主机资产 ↔ `PhotoItem` 映射 + 缩略图注入），`PadGalleryView` 的网格换成 `SquarePhotoGrid`；iPhone 探针也改用同一个桥，去掉重复映射代码 |
| 影院 | 删掉硬编码分类与假筛选条：按 `MobileSourceStore.cinemaSources` 拉首页导轨，海报墙 + 右栏详情（直接复用 `MobileCatalogDetailView`）；`PadRootView` 补上 `phoneTheme` / `PhoneToast` / `MobilePlaybackCenter` 三个环境与 `PlayerWindowPresenter`，iPad 上点播放能用同一套播放器 |
| 电视 | 删掉空态占位：`MobileIPTVClient.stream` 拉频道（左列）+ `MobileEPG.feedURLs` / `refreshIfNeeded` / `merge` 拉节目单（右侧按频道列节目，直播中高亮） |
| Info.plist | iPad 补 `NSPhotoLibraryUsageDescription` 与 `luma` URL scheme |
| 截图钩子 | `SIMCTL_CHILD_LUMA_DEV_PAD_SECTION=cinema / tv / devices` 直接落在指定页 |

实测（iPad Pro 13-inch (M5) / iOS 26.4，主机 `LumaHostDev` 60 项）：图库 8 列满宽、60 张全部出图；影院页导轨区 + 392 右栏布局正确（主机没配影院源，走空态）；直播页频道列 236 + 节目单区正确（没有直播源，走空态）。

**回归**：`swift build`、`make ios`（双 scheme）、`make smoke-ios`、`check_shared_imports.sh`、`LumaDataChecks` / `LumaCoreChecks` / `LumaContentChecks` 全过。

**还没做**：H8 五视图逐张比对（资源页内容不便归档，其余四页已截图）；影院 / 直播的真实数据路径仍只有缓存列表与演示数据验证（主机没有对应源）。

### 13.17 详情页「慢 / 点两次」修复（2026-12-02）

用户反馈：iOS 点开影片详情要等很久，有的要点两次才出内容。排查出四个原因，逐一修掉：

| 原因 | 证据 | 修法 |
| --- | --- | --- |
| TMDB 补全串在站点详情之后 | `loadDetail` 里 `detail = result` 之后紧接着 `await MobileTMDB.enrich(...)`，而 enrich 是「搜索 → 详情 → 可能分季」3 次串行请求，超时 20 秒 | 拆成 `loadTMDBAdditions(for:)`：站点详情一到就 `isLoading = false` 并上屏，TMDB 结果随后补 |
| TMDB 超时过长 | `TMDBAPI` 默认 20 秒，国内直连常超时，最坏 60 秒 | `MobileTMDB` 内部把超时压到 8 秒 |
| 每次进详情都重查 TMDB | 无线缓存 | `MobileTMDB.MetaCache`：按「电影/剧集 + 年份 + 归一化片名」缓存，**失败也记 miss**，避免反复等超时 |
| 站点详情每次都重抓 HTML | `MobileCatalogClient.detail` 直接透传 provider | `MobileCatalogCache` 加 5 分钟内存详情缓存；请求失败时回退旧缓存，不让页面变空白 |

「点两次」的直接原因：整屏骨架的条件是 `detail == nil && isLoading`，而 `.task` 在 push 动画或页面被临时移除时可能被取消——取消后 `detail` 仍为 nil、`isLoading` 被复位，页面停在「头图 + 空白」，不会自动重试。

- `.task` 改为 `.task(id: item.id)`；
- 补 `.onAppear` 兜底：`detail == nil && errorText == nil` 时再拉一次；`loadDetail` 用 `isLoading` 守卫防并发；
- 取消分支再补一次 150ms 延迟重试（`scheduleRetry`）：如果 `.task` 先占了 `isLoading`、`.onAppear` 兜底被守卫挡回，随后 `.task` 才被取消，页面仍会停在空白——延迟重试把这个顺序漏洞补上；
- 头图改为**永远先按列表数据渲染**（封面 + 标题 + 集数角标），详情未到时只有下半部分显示 `PhoneDetailSectionsSkeleton`，不再是整屏骨架。

**未验证**：本机没有可用的资源站源，详情页的真实链路（站点抓取 + TMDB）无法端到端跑；以上为代码路径修正，需在配了源的环境复测。

**补充（同日晚间有源环境实测）**：iPhone 模拟器上的「影院」Tab 有磁盘缓存的站点列表（FoFo 影院 / 爱看影片 / Kubb 主机），用 `LUMA_DEV_CINEMA_ITEM=冷宴` 直接进详情，实测到：

| 时间点 | 画面 |
| --- | --- |
| 3 秒 | 头图已经用列表数据渲染（封面 + 片名 + 正片角标 + 「第 2 集 · 19:15」续看进度），下半部分仍是骨架 |
| 7 秒 | 骨架下方出现「站点响应有点慢，还在解析…」 |
| 约 20 秒 | 站点正文全部到位（类型 / 年份 / 地区、简介、主演、剧集列表），没有出现「需要点两次」 |

据此再加一个**等待提示与兜底（watchdog）**：6 秒给一句提示，20 秒收掉骨架换成带「重试」的错误块；但**不取消底层请求**——请求晚到仍会把内容补上，避免用户被迫再点一次。取消分支的 150ms 延迟重试（`scheduleRetry`）保留，用于 push 动画打断 `.task` 的情况。

**H5 已完成**：上一轮把「整理」四页从 sheet 改 push 时，是直接往 `PhoneLibrarySettingsView` 外面套 `NavigationStack(path:)`，两层导航栈叠加导致页面状态错乱，已回退。这次先把四页改成「可嵌入」：

- 新增 `PhoneEmbeddedPage`（`PhoneLibraryInsights.swift`）：`embedded` 为 true 时不带 `NavigationStack`，由外层提供；
- `PhoneRecentlyDeletedView` / `PhoneHealthView` / `PhoneLibrarySettingsView` / `PadMemoriesView` 各加 `var embedded = false`，`body` 拆成 `PhoneEmbeddedPage(embedded:) { page }`，`完成` 按钮在嵌入时隐藏，改用导航栈自带的返回；
- `PadRootView` 的内容区包一层 `NavigationStack(path: $organizePath)`，`organizeRow` 改成 `organizePath = [item]`，切主分区时 `removeAll()`；sheet 与 `organize` 状态删除；
- 截图钩子 `LUMA_DEV_PAD_ORGANIZE` 改为写入初始 path。

实测（iPad Pro 13-inch (M5) / 26.4）：图库设置 / 图库体检 / 回忆三页都能从侧栏 push 进内容区，返回箭头在左上角，侧栏选中态保持「所有照片」，影院页在导航栈内布局未变。

**回归**：`make ios` 通过；iPad 上整理四页 push、图库、影院三页截图正常。

### 13.18 H3 筛选条收口 + H6 节目单网格（2026-12-02）

**H3 `MediaHubChrome`**：抽了 `MediaBigTabRail`（`Sources/LumaMobileUI/MediaHubChrome.swift`）——大字号标签 + 下划线、选中项自动滚回窗口中间、可选右侧搜索入口、可选末尾跳转入口。三处近乎一样的实现全部替换：

| 调用点 | 替换前 | 替换后 |
| --- | --- | --- |
| `PhoneCinemaView.categoryRail` | 自写 `ScrollViewReader` + 标签 + 搜索按钮 | `MediaBigTabRail(tabs:selectedID:onSelect:onSearch:)` |
| `PhoneResourceView.groupRail` | 自写 `groupTab(_:)` + 滚动同步 | 同一组件；选中 id 取 `selectedGroup?.rawValue ?? "all"`（`groupRaw` 为空时跟随上次站点） |
| `PhoneResourceView.siteBigRail` | 自写站点大轨 + 「全部站点 ›」 | 同一组件，用 `footerTitle` / `onFooter` 承载跳转；选中 id 取解析后的站点 |

删掉不再使用的 `groupTab(_:)`。一级筛选条现在只有一份实现，影院与资源的行为不会再各改各的。

**H6 节目单网格**：新增 `Sources/LumaMobileUI/PadEPGGrid.swift`，替换原来「频道列 + 单频道竖排列表」：

- 左侧 148pt 频道列固定，右侧时间轴每分钟 3pt（每小时 180pt），窗口 = 上一个整点起 7 小时；
- 所有频道铺成同一张网格：节目块按时长铺开、跨窗口的按边界裁掉、直播中的块用强调色；整点竖线 + 「现在」竖线穿过所有行；
- 表头刻度用 `onScrollGeometryChange` 跟随正文横向偏移，滚动时刻度不会错位；
- 纵向滚动用外层 `ScrollView`，频道列与节目行一起走，横向只滚节目区。

**H4 结论**：不再单独抽 `MediaDetailRail`。`MobileCatalogDetailView` 本来就是唯一实现，iPhone 的 push、iPad 影院右栏、全库搜索、资源页用的是同一个视图，五段内容天然一致；再拆一层只会多一层壳。

**验证**：`make ios` EXIT=0。iPad 用 `LUMA_DEV_PAD_TV_DEMO=1` 造 6 个频道 / 整点节目截图：网格铺开、直播块高亮、频道列与行对齐；iPhone 影院页截图确认新筛选条（综合加粗 + 下划线、右侧搜索）无回归。

**仍未闭环**：H8 五视图逐张比对（资源页截图涉及不合适内容，未纳入归档）；H3 只收口了一级筛选条，来源胶囊行仍由 `PhoneChip` 承担（本来就是共用组件）。

### 13.19 进度盘点（2026-12-02 收口）

**一、行数（今天实测，递归统计）**

| 目录 | 行数 | 与 W0 基线比 |
| --- | ---: | --- |
| `Luma`（Mac App） | 233,631 | 未动 |
| `LumaMobileUI` | 22,976 | +291（W4 新增 `MediaHubChrome` / `PadEPGGrid` / `PhoneEmbeddedPage` 等） |
| `LumaMobileKit` | 5,752 | +92（`MobileCapability` / `MobileDanmaku` / `MobileHTTP` / `MobileFriendlyError`） |
| `LumaDomain` | 15,225 | 未变 |
| `LumaSourceKit` | 19,628 | 未变；`Metadata/TMDBAPI.swift` 是 TMDB 唯一入口 |
| `LumaContentCore` | 3,625 | 未变 |
| `PlaybackCore` | 7,675 | 未变；iOS 已链接它，字幕发现 / 内嵌提取已复用 |
| `LumaDesign` / `LumaGrid` | 798 / 1,564 | 未变；两端都在用 |
| `LumaDesktopUI` | 1,623 | 仅 Mac |

**二、阶段状态**

| 阶段 | 状态 | 依据 |
| --- | --- | --- |
| A 基线 | ✅ | 基线命令、归属表、import 门禁都在 |
| B 立包 | ✅ | `LumaMobileKit` 已建，两个 App 都链接 |
| C 状态与存储下沉 | ✅ | C1–C7 全部完成，`MobileHostModel` 缩略图走 `UIImage`（UIKit 在门禁白名单内） |
| D 元数据下沉 | ✅ 结构 / ⚠️ 线上 | `rg "api.themoviedb.org|image.tmdb.org" Sources` 只命中 `TMDBAPI.swift`（另有一句注释）；本机访问不到 TMDB，双跑比对未做 |
| E 播放接入 | ✅ | E1 编译通过、E3 字幕下沉、E2 接入 `PlaybackTimeline` / `VideoFramingMode` / `BufferProfile`（§13.20）；ffmpeg 专属类型按原因不适用 |
| F 设置键与进度 | ✅ | `LumaDomain/Settings/SettingsKeys.swift` 单一来源；进度合并纯函数 + 用例 |
| G LumaUI 平台化 | ✅ | `LumaDesign` / `LumaGrid` / `LumaDesktopUI` 三块拆开，iPhone / iPad 已链接并出图 |
| H iPad 前端 | ✅ | H1/H3/H4/H5/H6/H7 完成，H8 主体页面齐全；入口对齐与 iPad 特有布局见 §13.21；窄窗逐档截图仍未做（H2） |
| I 收尾 | ◐ | I1 本轮更新了能力矩阵的 iPad 事实；I2 Android / Windows 未动（按计划不启动） |

**三、还没做的（按优先级）**

1. **iPad 前端剩余**：H2 窄窗（<760 / <980）逐档截图、H8 五视图像素比对；入口与能力已在 §13.21 对齐 iPhone。
2. **D3**：TMDB 线上一致性需要能访问 `api.themoviedb.org` 的网络环境补测。
3. **能力占位**：保险库、分享 / 导出、电视遥控与小组件仍是提示状态（见能力矩阵 §2）。

**结论**：三端逻辑共享已经收口（XMLTV、字幕、TMDB、设置键、进度合并、播放缓冲都只剩一处实现），播放决策也接进了 `PlaybackCore` 的可用部分（§13.20）。剩下的基本是 iPad 侧收尾与两个需要外部环境的验证项（窄窗截图、TMDB 线上比对）。

### 13.20 E2：手机播放器接入共享决策类型（2026-12-02）

用户决定：E2 单独做；iPad 界面全部留到最后统一补，本轮不动 iPad 页面。

**接入的三类（都在 `MobilePlayer.swift`）**

| 共享类型 | 接入点 | 行为 |
| --- | --- | --- |
| `PlaybackTimeline` | `seek(to:)` | 用 `clamp` 替代手写 `max/min`：NaN / 无穷大与越界统一夹住 |
| `VideoFramingMode` | `PlayerLayerView` + 浮层「铺满 / 适应」按钮 | `isFit` 映射成 `.fill` / `.fit`，重力走 `mode.gravity`，按钮标题走 `mode.title`；原来两处三元判断收成一处 |
| `BufferProfile` | `load` / 投屏重装 + 「我的 › 播放与投屏」 | 读 `SettingsKeys.videoBufferProfile`（与 Mac 同一个键），写 `item.preferredForwardBufferDuration`；设置页新增「播放缓冲」一行，点按循环省流 / 均衡 / 流畅 |

**没接入的四类（附原因）**

- `AudioTrackInfo` / `SubtitleTrackInfo`：手机用 `AVMediaSelectionGroup` / `AVMediaSelectionOption` 直接列音轨与内嵌字幕轨，不走 ffmpeg 的 ordinal / `-map` 语义，字段模型对不上；
- `SubtitleParser`：手机端没有外挂字幕解析（只有内嵌 legible 轨），没有可替换的重复实现；
- `SeekPlanner`：决策依赖「HLS 已生成 / 已保留区间」，手机端直连 AVPlayer、没有 ffmpeg 重建会话；
- `PlaybackSession` / `VideoStreamSession` / `LocalHLSServer`：继续 `#if os(macOS)`，iOS 不引 ffmpeg 子进程。

**验证**：`make ios`、`xcodebuild -scheme LumaMobile` 均 EXIT=0；`swift build` + `LumaCoreChecks` 全过；iPhone 模拟器截图确认「我的 › 播放与投屏」出现「播放缓冲 · 流畅」一行；用 `LUMA_DEV_PLAY_URL` 播 Apple bipbop 测试流，画面正常起播、时间码在走，缓冲配置与重力映射没有破坏播放。

**下一步**：iPad 前端剩余项（H2 窄窗逐档、H5 回传条、H8 五视图）按用户要求留到最后统一补；在此之前只做共享层与 iPhone 侧。

### 13.21 iPad 正式开工：入口 100% 对齐 iPhone（2026-12-03）

用户要求：iPad 必须 100% 覆盖 iPhone 能力，同时利用「接近 Mac 的尺寸 + 手机级触控」做 iPad 特有设计。本轮按 `docs/design/ui/luma-ipad-prototype/index.html` 把侧栏从 5 项扩到 14 项，并把 iPhone 的整套页面嵌进来。

**一、入口对齐（iPhone → iPad）**

| iPhone | iPad 侧栏入口 | 复用方式 |
| --- | --- | --- |
| 图库（照片 / 视频 / 相簿 / 人物 / 地点 / 场景 / 关键词） | 图库组 8 项 | 图库网格走 `LumaGrid`；相簿新做 `PadAlbumsView`（自适应 4 列 + 拼图封面）；人物 / 地点 / 场景 / 关键词直接 `PhoneVisionView(embedded:)` |
| 图库「收藏」 | 图库 › 收藏 | 新增 `PadFavoritesView`：本机 PhotoKit 收藏铺网格，点开进 `PhoneLocalViewer` |
| 图库顶部回传 | 顶栏「回传」 | 复用 `PhoneUploadSheet`（sheet 内重新注入主题） |
| 影院（分类 + 跨源搜索） | 影院 › 本地影院 | `PadCinemaView` 导轨墙 + 392pt 详情栏（iPad 特有布局） |
| 影院 › 网盘 | 影院 › 网盘影院 | 复用 `MobileCloudLibraryView(embedded:)`，账号列表与目录浏览同一套 |
| 资源 | 影院 › 网络资源 | 复用 `PhoneResourceView`，页面自带导航栈 |
| 影院 › 网络影院 | 影院 › 网络影院 | 复用 `PhoneCinemaView`，分类轨与跨源搜索与手机一致 |
| 电视（直播 / 夜间 / 回看） | 电视 › 直播与节目单 | `PadTelevisionView` + `PadEPGGrid`；本轮补上节目块点击播放：直播直连、过去节目走 `MobileCatchupURL` 回看 |
| 电视 › 直播源 | 电视 › 直播源 | 新增 `PadTVSourcesView` 包 `TVSourcesPage`，导入 / 试听 / 进频道页都可用 |
| 我的 › 主机 / 源 / 播放 / 回传 / 外观 / 缓存 / 诊断 | 顶栏头像 | 直接 `PhoneMeView`（上一轮已换），设置项与手机完全一致 |
| 我的 › 技能码 | 设备 › 技能码添加源 | `MobileSkillCodePage(autoFocus: false)`，作为内容页展示时不抢键盘 |
| AI 助手 | 顶栏「助手」 | `PhoneAILayer`，上下文按当前分区映射到 `PhoneTab` |
| 夜览 | 顶栏「夜览」 | 与 iPhone 共用 `SettingsKeys.mobileNight`，同一层暖色 |
| 本地视频播放 | 图库查看器 | `PadAssetViewer` 补播放键：向主机换票据 → 携带 Bearer → `MobilePlaybackCenter` |

**二、iPad 特有的部分（不是把手机页拉宽）**

- **侧栏分组**：图库 / 影院 / 电视 / 设备 / 整理五组，宽度 < 760pt 时收成 64pt 图标栏；标题与图标统一来自 `MobileCapability`，不再两端各写一份。
- **EPG 时间网格**：频道列固定 148pt，时间轴 3pt/分钟、7 小时窗口，表头刻度跟随横向滚动，一条「现在」竖线穿所有频道。
- **影院右栏**：可用宽度 ≥ 980pt 时固定 392pt 详情栏；窄窗收起，点选改为列表内选中。
- **相簿拼图**：2 张以上拼 2×2，1 张铺满，0 张占位，和系统相簿封面一致。
- **导航栈分层**：资源 / 网络影院 / 直播源自带 `NavigationStack`（站内二级页要 push），其余页面共用外层栈承载「整理」四页与相簿详情，避免两层栈叠加。

**三、验证**

- `make ios` EXIT=0；iPad Pro 13-inch 模拟器逐页截图：收藏、网盘影院（6 个账号）、直播源（8 个源）、技能码（无键盘、无重复标题）、助手光幕、侧栏五组全部就位。
- 「我的」sheet、全屏查看器都是独立 host，主题 / Toast / 播放器已显式再注入，无崩溃报告。
- 网络资源页因测试源海报触发了截图内容审核，未做像素级比对；该页与 iPhone 是同一份 `PhoneResourceView`，以 iPhone 侧既有验证为准。

**四、尚未收口**

1. 窄窗（< 760 / < 980）逐档截图仍未做（H2）。
2. 收藏已覆盖主机与本机两侧（主机按 `HostAssetSummary.isFavorite`，本机按 PhotoKit），但没有跨设备同步的新收藏动作。
3. 「本地影院」已改为主机视频墙（§13.22）；网络影院仍是源导轨墙，等主机侧电影库接口就绪后再统一。
4. H8 五视图像素比对、iPad 相册授权下的真实相簿列表仍需人工点一次权限。

### 13.22 iPad 侧栏改两级：功能区 + 对应二级切换（2026-12-03）

用户给出参考图：左栏上段是五个功能区，下段是当前功能区的二级列表；设置不要弹窗，改为把内容区挤到左边。本轮按此重做导航。

**一、两级侧栏**

| 一级（浏览） | 二级切换 |
| --- | --- |
| 图库 | 所有照片 / 视频 / 相簿 / 人物 / 地点 / 场景 / 关键词 / 收藏 / 回忆 / 最近删除 / 图库体检 / 图库设置 |
| 电视 | 直播与节目单 / 直播源 |
| 影院 | 本地影院 / 网盘影院 / 网络影院 |
| 资源 | 网络资源 / 技能码添加源 |
| 我的 | 直接开右侧设置面板（不占二级） |

- `PadPrimary` 只负责五个功能区的标题、图标与二级清单；`PadSection` 仍承载具体页面，文案与图标继续取 `MobileCapability`。
- 侧栏底部固定「相册回传 / 设置」两个快捷入口 + 主机连接状态；设置与「我的」同一面板。
- 窄窗（< 760pt）只留一级图标，二级列表收起，点击一级直接落到它的第一项。

**二、导航与详情的连带调整**

- 去掉原「设备」一级：主机管理、配对、断连都在「我的」面板里（`PhoneMeView`），不再单独维护 `PadDevicesView`。
- 回忆 / 最近删除 / 体检 / 图库设置不再是临时 push，而是图库的二级页面，直接铺在内容区。
- 本地影院改成真实的主机视频墙（`PadLocalCinemaView`，16:9 卡片 + 时长角标），点开走全屏查看器换票据播放。
- 网络影院详情按 Mac 影院重排为全宽大屏档案（`MobileCatalogDetailView` 在 regular 宽度下走 `wideBody`）：全宽虚化背景 + 标题/播放、左海报右资料、剧集网格、剧照四列。
- 修复大屏头图 overlay 被裁掉的问题：先给背景定高（310pt），再挂渐变与标题 overlay，避免 overlay 按 0 高度排版。

**三、验证**

- `make ios` EXIT=0，`check_shared_imports` 通过，无新的 iPad 崩溃报告。
- 截图确认：图库二级 12 项、电视二级、影院二级、设置面板右滑挤压内容（工具条自动退成图标条）、网络影院大屏详情头图与剧照正常。

**下一步**：参考图里的「左侧海报网格 + 右侧常驻详情栏」尚未落地；当前详情是铺满内容区，等大屏宽度下再评估常驻右栏。

### 13.23 侧栏去掉「我的」、放大字号、电视提速（2026-12-03）

**一、一级功能区收成四项**

「我的」没有二级内容，放在一级里没有意义，已从 `PadPrimary` 移除；设置统一走右上角头像与侧栏底部「设置」，仍然是右侧面板挤内容区，不弹窗。

**二、侧栏排版重做**

- 一级行：14.5pt、36pt 高、图标 14.5pt；二级行：13.5pt、34pt 高，左侧 4pt 圆点。
- 分组标题 11pt、字距 1.4；侧栏宽度 218 → 228pt。
- 品牌区、底部「相册回传 / 设置」与主机状态同步放大，避免原来 10–12pt 偏小。

**三、电视页速度**

原实现进入电视页时在主线程 `cachedMerge` 同步解析多个 M3U，源多时直接卡住；网络与节目单又串行等待。现在：

1. **共享 feed**：新增 `PadTVFeed`，频道与节目单不再跟着页面重建，切走再回来直接复用。
2. **主线程零解析**：M3U 缓存解析放进 `TaskGroup` 后台线程，哪个源先解析完就先并进频道墙。
3. **启动预热**：`PadRootView` 启动时即 `prepare` 电视数据，用户点「电视」时频道墙通常已就绪。
4. **节目单并行**：本地快照与网络 XMLTV 都用并行任务，读到一份先排一份；坏源超时不再拖住好源。
5. **节流**：频道 10 分钟、节目单 30 分钟内不重复联网；切页取消拉取但保留已得结果。

实测（iPad Pro 13 模拟器，8 个直播源）：冷启动直接进电视，2 秒内频道墙已出现；此前同条件 2 秒仍是空白，8 秒才有频道。节目单随后异步补齐。

### 13.24 相册分类对齐 Mac：场景 / 派生分类 / 微信按月（2026-12-03）

**一、主机多出四类口径**

`/v1/query?scope=` 以前只认媒体形态与少量系统范围。现在凡是有分析结果或派生结果的分类，主机直接复用 Mac 侧栏那份查询：

| scope | 主机实现 | 说明 |
| --- | --- | --- |
| `scene:<id>` | `SidebarItem.systemScene / .scene` | 22 类中文场景，判定走 `SceneCatalog.matches`；索引没有识别结果，只走 Store |
| `ocr` | `.systemOcrTexts / .ocrTexts` | 包含文字，来自分析结果的 text；同上只走 Store |
| `revisit` | 官方图库走索引 `.revisit`，本地库 `.revisit` | 值得重看，阈值与 Mac 一致 |
| `duplicates` | 官方图库走索引 `.duplicates`，本地库 `.duplicates` | 重复项目，判重规则不变 |
| `map` | `.withLocation` | 有坐标的条目 |

`HostServerController.sidebarItem(for:store:)` 把 scope 换成 `SidebarItem`：识别类（场景 / 包含文字）只能问 Store 的已分析数据；值得重看 / 重复项目 / 地图在官方图库里仍走索引分页，口径与 `/v1/query` 首页一致；本地图库才退回 Store 的内存计算。`/v1/library/counts` 同步输出这些键的计数，场景计数直接取 `store.sceneCounts`（已有缓存），不额外扫库。

**二、iPad 侧栏补齐 Mac 结构**

`PadSection` 增加 `collections / revisit / duplicates / ocr`。侧栏「更多项目」按 Mac 顺序排：个人收藏、精选集、值得重看、重复项目、包含文字、最近编辑、最近查看、最近保存、最近删除、导入项目、已隐藏、图库体检、回忆、图库设置。一级分组仍是 4 项，二级 30 项左右，切换时自动把选中行滚进视野。

**三、两个「分类太多」的收纳**

- **场景**：22 类不直接铺侧栏，做成 `HostSceneCatalogView` 目录页，按主机识别结果只显示有内容的类，点进去是同一套分页网格。
- **微信按月**：月份不占侧栏，收在分类页顶部的一条横向胶囊（`全部 / 2025-08 / …`），和 Mac 的「聊天图片 · 按月」同一份 `wechatMonths`。

**四、通用网格收口**

`PadScopedLibraryView` 改为 `HostScopedLibraryView`，iPad 与 iPhone 共用：分页 120、滚到底续页、方形卡片（`Color.clear.aspectRatio(1, .fit)` + `GeometryReader` 铺满裁切，修掉了竖屏截图把卡片撑大导致互相重叠的问题）、微信月份胶囊。

**五、iPhone 的分类入口**

手机没有侧栏，不能照搬 30 项。做法是图库「⋯」里加一条「全部分类」，打开一张分组清单（媒体类型 / 更多项目 / 智能分类 / 本地存储），每行带主机计数，点进去同样是 `HostScopedLibraryView`，只是打开方式换成整组翻页（`onOpenList`），复用 `PhoneViewer`。

分类键的唯一来源是 `MobileCapability.Entry.hostScope`，iPad 的 `PadSection.scopeKey` 也改成用它，避免两端各维护一份映射。

**六、分类目录改由主机下发（同日追加）**

分类清单不再写死在客户端。新增 `GET /v1/library/categories` → `HostCategoryCatalog`：

```swift
HostCategoryCatalog { groups: [HostCategoryGroup], scenes: [HostCategoryItem] }
HostCategoryGroup  { id, title, items }
HostCategoryItem   { id, title, icon, scope?, count? }
```

- **分组、顺序、标题、图标、计数全在主机**：`HostServerController.hostCategoryCatalog` 组装，计数复用 `/v1/library/counts` 那一份。
- **为 0 不展示**：主机侧直接过滤掉 `count == 0` 的条目（视频 / 截屏 / 人像 / 收藏 / 值得重看 / 重复项目 / 包含文字 / 微信各来源）；`count == nil` 的是工具页（相簿 / 精选集 / 回忆 / 体检 / 设置 / 人物 / 地点 / 场景 / 关键词），始终下发。
- **场景子项**：`scenes` 只含有识别结果的类，`scope` 为 `scene:<id>`，场景目录页直接用它，客户端不再自己过滤共享词表。
- **兼容旧主机**：接口 404 时客户端退回本地结构（`PadPrimary.library.secondaryGroups`），并用 `/v1/library/counts` 隐藏已知为 0 的项；两端的兜底共用 `HostLibraryCatalog.sidebarGroups()`。
- **生成器补两处**：`gen_kotlin.py` / `gen_csharp.py` 支持 `[String: Int]` → `Map` / `Dictionary`，并跳过 `@wire` struct 里的计算属性（`var id: String { month }`）。

**七、计数与分页同源、查看器翻页、主机相簿（同日追加）**

- **计数 = 分页**：新增 `hostScopeTotal(store:scope:)`，与 `hostScopedPage` 走同一条分支（微信 → 识别类 → 无索引 → 系统索引），`/v1/library/counts` 全部改用它。此前「值得重看 / 重复项目」的计数来自本地影子库（837），分页却走另一条路，出现「有数字、点进去空」。
- **识别类优先系统库**：`sidebarItem(for:store:)` 在系统索引存在时一律取 `.system*`，避免影子库的本地分析冒充系统库结果。
- **查看器翻页**：iPad 的 `PadAssetViewer` 改为整组（`assets + startIndex`），支持左右滑动与顶栏箭头 / `当前/总数`；网格、收藏、影院、相簿统一走 `showViewer(assets, index)`。
- **相簿下发**：新增 `GET /v1/library/albums` → `HostAlbumCatalog { nodes }`，节点 `id` 即分页 scope（`systemAlbum-123` / `systemFolder-45` / `album-<uuid>`），带 `count`、`coverID`、`parentID`、`isFolder`。iPad 相簿页分成「主机相簿 / 主机文件夹 / 本机相簿」三块，iPhone 相簿段也接了主机相簿（封面 + 数量），点开是按相簿 scope 的分页网格。侧栏「相簿」条目的数字就是主机相簿数量。
