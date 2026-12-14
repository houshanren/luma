# 五端开发前期准备盘点（2026-12-01）

> 范围：要新开发的 **5 个端** —— Windows（主机）、iPhone、iPad、Android 手机、Android TV。
> Mac 是现有基线，不在本次盘点内，但它是全部端的主机与协议真源。
>
> 结论先行：**协议层已经够用，缺的是「每端能不能在 5 分钟内改一行代码并看到结果」的那套东西。**
> 5 个端在工程上只需 3 套脚手架：Windows（已有）、iOS（含 iPhone + iPad 一个 target）、Android（含手机 + TV 两个 module）。

---

## 1. 现状盘点

| 端 | 工程目录 | 构建产物 | 能否跑起来 | 状态 |
| --- | --- | --- | --- | --- |
| Mac（基线） | `Package.swift` + `Sources/Luma` | `Luma.app` | 可以 | ✅ |
| Windows（主机） | `Luma.Windows/{Core,App,Checks}` | `Luma.exe`（ARM64 / x64） | 可编译、可启动、`/v1` 可访问 | ✅ 骨架 |
| iPhone / iPad | `Apps/Luma.xcodeproj` + `Sources/LumaMobile` | `LumaMobile.app` | 只有占位 `LumaMobileApp.swift`，无界面 | ⚠️ 空壳 |
| Android 手机 | — | — | — | ❌ 不存在 |
| Android TV | — | — | — | ❌ 不存在 |

> **这份表是 2026-12-01 的起点快照，已过时。** 当前事实见 [§9.3 现状校正（2026-12-13）](#93-现状校正2026-12-13)：五端工程都在仓库里，`Apps/` 已入库，CI 已建立（`.github/workflows/verify.yml`），版本与发版入口见 `version.json` / `Makefile` / `docs/release/`。

另外两处硬缺口（均已在 2026-12-13 解决，保留记录）：

- **`Apps/` 整个目录未纳入 git**（`git status` 显示 `?? Apps/`），iOS 工程随时可能丢；
- **没有 CI**（`.github/`、`.gitlab-ci.yml` 都没有），所有验证靠手动。

---

## 2. 代码目录与脚手架

### 2.1 各端应有的最小目录

```text
Windows（已具备）
Luma.Windows/
├─ Luma.Windows.Core/       契约 + 主机（目录图库 / 设备表 / HTTP / 鉴权）
├─ Luma.Windows.App/        主机控制台（WinUI 3）
└─ Luma.Windows.Checks/     命令行断言

iOS（建设中）
Apps/
├─ project.yml              XcodeGen 真源（现在有，但没提交、也没装 xcodegen）
└─ Luma.xcodeproj           生成物
Sources/LumaMobile/
├─ App/                     入口 + 路由
├─ Features/Library/        图库（iPhone 单列 / iPad 三栏）
├─ Features/Cinema/
├─ Features/Settings/
├─ Client/                  ⚠️ 缺：/v1 客户端、配对、令牌（Keychain）
├─ Design/                  ⚠️ 缺：颜色 / 字号 / 间距 token
└─ Resources/               ⚠️ 缺：AppIcon、启动页、示例数据

Android（从零开始）
Luma.Android/
├─ settings.gradle.kts
├─ gradle/libs.versions.toml
├─ core/                    契约 DTO（生成）+ 网络 + 令牌 + 数据层
├─ mobile/                  手机（Compose + Media3）
├─ tv/                      TV（Compose for TV + D-pad 焦点）
└─ design/                  主题 / 排版 / 组件（两端共用）
```

### 2.2 需要补的公共层

| 层 | 现状 | 要做 |
| --- | --- | --- |
| Swift 客户端层 | `LumaHostCore` 是主机实现，iOS 不能复用 | 新建 `LumaRemoteClient`（Package target）：`/v1` 调用、配对、令牌存 Keychain、分页游标 |
| Kotlin 客户端层 | 无 | `Luma.Android/core`：生成的 DTO + OkHttp/Ktor + 令牌存储 + 分页 |
| C# | 主机侧已有 | 无 |
| 契约生成 | Swift → Kotlin / C# 已通（22 类型） | 补 `gen_kotlin.py --check` 进 CI；新增字段时跑三端编译 |

### 2.3 契约还缺的类型

已具备：`HostInfoResponse`、`HostPairRequest/Response`、`HostDeviceInfo/List`、`HostQueryResponse`、`HostAssetSummary`。

还缺（做「图库 + 影院 + 播放」时必然要用，建议在写界面之前先冻结）：

| 类型 | 用途 | 优先级 |
| --- | --- | --- |
| `HostAssetDetail` | 单张详情：EXIF、关键词、收藏、评分 | P0 |
| `HostPlaybackTicket` | 取流地址 + 过期时间 + 是否转码 | P0（没有它播放只能拼 URL） |
| `HostChangeBatch` + `rev` | 增量对账（离线恢复、缩略图失效） | P1 |
| `HostDeviceStatus` / 事件 | 设备状态卡、投屏 | P1 |
| `HostCinemaItem` / `HostCinemaSection` | 影院海报墙 | P1 |
| `HostSourceSummary` | 源列表（网盘 / 资源站 / 电视） | P2 |

---

## 3. 编译工具：全量 / 分别 / 增量 / 调试 / 快速验证

### 3.1 各端命令矩阵

| 端 | 全量 | 只编一个 target | 增量 | 调试 | 快速验证 |
| --- | --- | --- | --- | --- | --- |
| Mac | `swift build --product Luma` | `swift build --product LumaHostDev` | 同上（SwiftPM 自带） | `./build.sh preview`（增量 + 重启 App） | `swift run LumaDataChecks` |
| Windows | `dotnet build Luma.Windows/Luma.Windows.App -p:Platform=ARM64` | `dotnet build ...Checks.csproj` | 同上（增量） | VM 内 `Luma.exe`（计划任务 + 用户会话） | `dotnet run -- self` / `-- serve <目录>` |
| iOS | `xcodebuild -project Apps/Luma.xcodeproj -scheme LumaMobile -destination 'platform=iOS Simulator,name=iPhone 17' build` | 同上 + `-only-testing` / 单 target | Xcode 增量（DerivedData） | Xcode / `simctl launch` | `simctl install + launch` → 跑一遍配对 |
| Android 手机 | `./gradlew :mobile:assembleDebug` | `./gradlew :core:compileDebugKotlin` | Gradle 增量 + 构建缓存 | `./gradlew :mobile:installDebug` + Logcat | `./gradlew :core:test` |
| Android TV | `./gradlew :tv:assembleDebug` | 同上 | 同上 | 模拟器 / 真机 `adb` | 同上 + D-pad 冒烟 |

### 3.2 工具链缺口（本机实测）

| 工具 | 现状 | 缺口 |
| --- | --- | --- |
| Xcode | 27.2，iPhone 17 / iPad Pro 模拟器齐全 | ✅ |
| XcodeGen | ✅ 2.43（`~/tools/xcodegen/bin/xcodegen`） | 未进 PATH，`Apps/project.yml` 改动后用它重建工程 |
| Java | 17.0.1 | ✅（AGP 8.x 要求 17） |
| Android SDK | ✅ `~/Library/Android/sdk`：cmdline-tools 19.0 + platform 35 + build-tools 35.0.0 + platform-tools | AVD 见下行 |
| Gradle | ✅ wrapper 8.13（`Luma.Android/gradlew`），发行包已预热到 `~/.gradle/wrapper/dists` | 不依赖系统 gradle |
| Android 模拟器 | 系统镜像下载中（`system-images;android-35;google_apis;arm64-v8a`） | 建 `luma-phone` 与 `luma-tv`（Android TV 镜像）两个 AVD |
| 代理 | `127.0.0.1:7890`（HTTP/HTTPS/SOCKS）；Gradle 走 `~/.gradle/gradle.properties` 的 `systemProp.*` | sdkmanager 需显式 `--proxy` |
| .NET SDK（Mac） | 未装 | 装一份，让 `Luma.Windows.Core` / `Checks` 在 Mac 上也能编译（跨端改契约时立刻能验） |
| Python | 有 | ✅（契约生成、testkit） |
| Windows 构建 | VM 内 SDK 9.0.321 + WindowsAppSDK 1.8 | ✅（App 必须 `-p:Platform=ARM64`） |
| CI | **无** | 至少一条「契约 check + Mac build + Checks」流水线 |

### 3.3 建议补齐的三条基础命令

| 命令 | 作用 | 备注 |
| --- | --- | --- |
| `make verify-contract` | 两个生成器 `--check` + Mac 编译 + Android 两端 `assembleDebug` | 已落地，防「改了 Swift 忘同步」 |
| `make host-dev` | 起 `LumaHostDev --library docs/design/assets/photos` 并打印配对码 | 已落地，各端联调统一入口 |
| `make smoke-api` / `make smoke-android` / `make smoke-ios` | 配对 → `/v1/query` → 一张缩略图 → 断言 401 / 手机端读到条目 / iOS 自动配对落盘 | 已落地，失败即红 |
| `make ios` | XcodeGen 重建工程 + iPhone / iPad 两个 scheme 编译 | 已落地，需要 `~/tools/xcodegen` |

---

## 4. 调试与联调准备

| 项 | 现状 | 要做 |
| --- | --- | --- |
| 联调主机 | `swift run LumaHostDev --port 8790 --issue`，打印 6 位配对码 + 技能码 | 固定一份「联调图库」目录（20 张照片 + 2 个视频 + 1 个 HEIC） |
| 局域网互通 | 真机需同一 Wi-Fi；Windows VM 用 `10.211.55.2` | 文档写清三端各自的「主机地址」写法（含 Android 模拟器 `10.0.2.2`） |
| 日志 | Mac `Diagnostics`，Windows `%LOCALAPPDATA%\Luma\app.log` | iOS 用 `os.Logger` + Console.app；Android 用 Logcat tag `Luma` |
| UI 自动化 | Mac 有 `Tools/testkit`（真实界面截图） | iOS 用 XCUITest 冒烟；Android 用 Compose UI Test；TV 用 `uiautomator` |
| 抓包/弱网 | 无 | iOS 用 Network Link Conditioner；Android 用模拟器网络延迟；至少覆盖「主机离线」一种 |

---

## 5. 文档与设计资产

| 项 | 现状 | 缺口 |
| --- | --- | --- |
| 六端原型 | `docs/design/luma-{iphone,ipad,android-phone,android-tv,windows}-prototype` 全部存在 | 原型是 HTML 静态页，缺「可点交互说明」与状态清单（空态 / 错误 / 离线） |
| 跨端规则 | `luma-cross-platform-rules-2026-11.md` | 已覆盖角色、技能码、主机、设备状态、缓存 |
| 多端方案 | `luma-multi-platform-plan-2026-11.md` | Windows 段落已改为「只做主机」 |
| 各端实现方案 | Windows 有；iOS / TV / 手机 有产品级文档 | 缺**每端一页的「怎么编译 + 怎么跑 + 怎么验证」**（README 级） |
| 设计 token | Mac 有 `docs/ui-design-system.md` | 未导出成 iOS / Android / WinUI 可用的常量（颜色 / 字号 / 圆角 / 间距） |
| 接口清单 | 分散在 3 份文档 | 需要一张总表：路由 / 鉴权 / 返回 / 实现状态（Mac ✅ | Windows ✅ | 客户端 ⏳） |
| 文案与空态 | 原型里有 | 未抽成可复用文案表（多端统一用词） |

---

## 6. 资源与签名

| 项 | 现状 | 缺口 |
| --- | --- | --- |
| App 图标 | Mac 有 `Resources/icon_1024.png`；Windows 未配 | iOS `AppIcon` 全套；Android adaptive icon；Windows `.ico` / MSIX 资产 |
| 启动页 / 首屏 | Mac 有 | iOS LaunchScreen；Android splash（12+ 用 SplashScreen API） |
| 示例素材 | `docs/design/assets/`（40 张照片 + 12 部影视海报） | 可直接复用，但需整理成「联调图库」目录 |
| iOS 签名 | 未配置 | Team ID + 真机调试证书；模拟器不需要 |
| Android 签名 | 无 | debug keystore 自动生成即可；release 需 keystore + 版本号注入 |
| Windows 打包 | 非打包运行（`WindowsPackageType=None`） | MSIX / 安装包 + 代码签名（可后置） |
| 版本号 | Mac 走 Bundle 版本；Windows 固定 `0.1.0` | 统一「主版本.月.构建号」注入三端 |

---

## 7. 建议的补齐顺序

**P0：不清完这些，写界面会反复返工**

1. ✅ `Apps/` 工程已建（XcodeGen），`xcodebuild` 在 iPhone 17 / iPad Pro 两个模拟器上跑通；
2. ◐ `Luma.Android` 三 module（`:core` / `:mobile` / `:tv`）已建并 `assembleDebug` 通过；AVD 待建；
3. ✅ `LumaRemoteClient`（Swift）与 `:core`（Kotlin）网络层：配对 + 令牌 + `query` + `thumb`；
4. ✅ 契约冻结：`HostAssetDetail` + `HostPlaybackTicket`，三端重新生成并编译通过；
5. ◐ 联调图库已固定为 `docs/design/assets/photos`（60 张）；三端地址写法写在 §9，还缺一页独立联调说明。

**P1：让日常开发不痛**

6. ✅ `make` 四条命令（verify-contract / host-dev / smoke-api / smoke-android）已落地，见根目录 `Makefile`；
7. ✅ 设计 token 导出：`docs/design/mobile-design-tokens-2026-12.md` + `MobileTokens.swift` / `Theme.kt` / `TvColors`；
8. ◐ 每端一页 README：iPhone / iPad 界面已落地，Android 编译跑通；文档化的「怎么编、怎么跑、怎么验」仍缺；
9. ⏳ 接口总表（含每端实现状态）；
10. ⏳ CI 第一条流水线：契约 check + Mac build + 三套 Checks。

**P2：发布前**

11. ⏳ 图标 / 启动页 / 空态文案表（空态文案已进 token 文档 §5）；
12. ⏳ iOS 真机签名、Android release keystore、Windows MSIX；
13. ⏳ UI 自动化冒烟（XCUITest / Compose UI Test）。

---

## 8. 已拍板的点（2026-12-01）

1. **iOS 拆两个 target**：`LumaMobile`（`TARGETED_DEVICE_FAMILY: "1"`）与 `LumaPad`（`"2"`），各自入口与界面（`PhoneRootView` / `PadRootView`），只共用 `LumaMobileUI` 的令牌与网络层。
2. **Android 手机与 TV 复用边界**：共用 `:core`（契约 + 网络 + 令牌 + 缩略图缓存）；主题层不共用（手机浅色蓝、TV 深色金），焦点态只在 TV。
3. **Windows 主机首版本机看图**：已做（`/v1/asset` · `/v1/video` 直链 + Range 206）。
4. **目录命名**：Android 用 `Luma.Android/`；iOS 保留 `Sources/LumaMobile` / `Sources/LumaPad`，暂不并成 `Luma.iOS/`。
5. **联调数据**：小样进仓库，大文件走脚本下载。

---

## 9. 执行状态与后续计划（2026-12-01 收口）

### 9.1 五端现状

| 端 | 界面代码 | 编译 | 运行验证 | 主要缺口 |
| --- | --- | --- | --- | --- |
| iPhone | `Sources/LumaMobileUI/Phone{Theme,Components,RootView,LibraryView,Viewer,CinemaView,TVView,AssistantView,MeView}.swift` | `xcodebuild -scheme LumaMobile` ✅ | iPhone 17 模拟器：五 Tab 逐页截图 ✅，配对后读到 60 项真实照片 | 相簿/人物/场景/地点/关键词的聚合接口未接；影院与电视内容依赖主机数据；播放器未接 |
| iPad | `Sources/LumaMobileUI/PadRootView.swift` | `xcodebuild -scheme LumaPad` ✅ | iPad Pro 11 模拟器启动截图 ✅ | 影院详情栏是空壳；查看器无手势与编辑 |
| Windows | `Luma.Windows/Luma.Windows.App`（主机控制台） | `dotnet build -p:Platform=ARM64` ✅ | VM 内 `/v1/info` 返回 ✅ | 按「只做主机」不再补客户端界面 |
| Android 手机 | `Luma.Android/mobile`（底部 5 Tab + 胶囊 + FAB + 手势条） | `./gradlew :mobile:assembleDebug` ✅ | `luma-phone` 模拟器：配对 → `/v1/info` → `/v1/query` → 缩略图全通（60 项真实照片） | 分页只取首屏 60；电视/助手占位；缩略图仅内存缓存 |
| Android TV | `Luma.Android/tv`（顶部 10 项 D-pad 菜单 + 7 列网格） | `./gradlew :tv:assembleDebug` ✅ | `luma-tv` 模拟器启动截图 ✅（首页默认焦点在「首页」） | 只读图库；影院/电视为空态；D-pad 逐项冒烟待做 |

工具链：XcodeGen 2.43（`~/tools/xcodegen/bin/xcodegen`）、Gradle wrapper 8.13、Android SDK（platform 35 / build-tools 35.0.0 / platform-tools / cmdline-tools 19.0）、AVD `luma-phone`（API 35 pixel_7）与 `luma-tv`（Android TV API 34 tv_1080p）、代理 `127.0.0.1:7890`。

iOS 构建注意：**不要加 `CODE_SIGNING_ALLOWED=NO`**。未签名的模拟器包拿不到钥匙串权限，配对令牌无法跨启动保留，表现为每次启动都回到「还没有配对主机」。`make ios` / `make ios-run` / `make smoke-ios` 已按签名构建。

### 9.2 下一步（按依赖顺序）

**P0 · 让 Android 两端真正跑起来**

1. ✅ AVD 已建并跑起来：`luma-phone`（API 35 pixel_7）、`luma-tv`（Android TV API 34 tv_1080p），两端启动截图存证；
2. ✅ `LumaHostDev` 已注册 `/v1/query` 与 `/v1/thumb`（`Sources/LumaHostDev/DevLibrary.swift`，ImageIO 现场生成 JPEG），配对 → info → query → thumb 全通；
3. ✅ 联调图库固定为 `docs/design/assets/photos`（60 张），`--library <目录>` 可换；Android 模拟器地址用 `10.0.2.2:8790`；
4. ✅ `make verify-contract` / `make host-dev` / `make smoke-api` / `make smoke-android` / `make smoke-ios` 已落地（根目录 `Makefile` + `Tools/dev/`）；联调细节见 `luma-host-client-joint-debug-2026-12.md`。

**P1 · 让日常开发不痛**

5. 接口总表：路由 × 5 端实现状态（`/v1/info` · `pair` · `devices` · `query` · `thumb` · `asset` · `video` · `detail` · `playback`）；
6. 每端一页构建手册（全量 / 单 target / 增量 / 调试 / 验证）；
7. Android 手机补分页滚动加载、TV 补海报焦点环与横向 rail，手机影院接 `query` 过滤；
8. 离线缓存落盘 + 三种模式（独立 / 已连接 / 离线）切换。

**P2 · 发布前**

9. 播放器：`/v1/playback` 票据 → Android `ExoPlayer` / iOS `AVPlayer`；
10. 图标 / 启动页 / Android release keystore / iOS 真机签名 / Windows MSIX；
11. CI 第一条流水线 + UI 自动化冒烟（XCUITest / Compose UI Test）。

---

### 9.3 现状校正（2026-12-13）

上面的 §9.1 / §9.2 是 2026-12-01 的收口记录，保留作为过程档案；**当前事实以本节为准**。

| 端 | 现在的事实 | 入口 |
| --- | --- | --- |
| macOS | 完整主机与客户端；直播调教（9s 目标延迟、连续卡顿换线、断网恢复、落后自动追帧）已与 TV 对齐 | `make mac-build` |
| iPhone / iPad | `LumaMobile` / `LumaPad` 已接播放、影院、电视、资源与回传；`Apps/` 与 `project.yml` 均已入库 | `make ios` / `make ios-ipa` |
| Android 手机 | `:mobile` 已有影院 / IPTV / 回传 / 遥控；release 与 TV 一样沿用 debug 签名，可直接侧载 | `make android-release` |
| Android TV | `:tv` 已归档直播 / 影院 / EPG / 播放器与本地台标；清单 301 台 | `make smoke-android-tv` |
| Windows | **仓库里只有 `Luma.Windows.Core` 与 `Luma.Windows.Checks`**；`Luma.Windows.App` 已不存在，文档不再承诺客户端 | VM 内 `dotnet build` |

工程化层面新增（本次收口）：

- `version.json` + `Tools/release/version.py`：六端版本唯一真源（当前 2.3.0）；
- `Makefile`：`gates` / `verify` / `verify-full` / `build-all` / `release` / `smoke-all` 一条线；
- `Tools/release/package.py`：`dist/<版本>/` + `SHA256SUMS` + `release.json`；
- `Tools/dev/check_tv_source.py`：电视清单一致性门禁（301 台 / 台号唯一 / 首台 01）；
- `.github/workflows/verify.yml` 与 PR 模板：门禁自动化；
- 发版与分发的四份手册：`docs/release/`。

§9.2 里「接口总表 / 每端构建手册 / CI 第一条流水线」三项的落点：构建手册见 `docs/development.md` §18.2，CI 见 `.github/workflows/verify.yml`，端上验收见 `docs/release/qa-matrix.md`。