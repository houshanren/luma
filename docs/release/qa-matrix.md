# 多端 QA 矩阵

> 一句话口径：**门禁自动化，端上靠冒烟，界面靠人工**。
> 端多了以后最容易出的事不是「功能不对」，而是「这一端没编过 / 装的是旧包 / 台号对不上」，所以下面每一层都对着这类事故。

## 1. 测试层级

| 层 | 命令 | 覆盖 | 频率 | 依赖 |
| --- | --- | --- | --- | --- |
| L0 门禁 | `make gates` | 版本号、电视清单（301 台 / 台号唯一）、共享包边界、文档口径、契约生成物 | 每次提交 / CI | Python 3 |
| L1 共享层断言 | `make verify` | L0 + Mac 编译 + `LumaCoreChecks` / `LumaContentChecks` / `LumaDataChecks` | 每次提交 / CI | Xcode 27+ |
| L2 全端编译 | `make verify-full` | L1 + Android debug 两端 + `:core` 单测 + iOS 两 scheme | 发版前 / 改共享层 | JDK 17、Android SDK 35、XcodeGen |
| L3 端上冒烟 | `make smoke-all` | 接口 → Android 手机 → Android TV → iOS 模拟器 | 发版前 / 改宿主或播放 | 模拟器、已配对主机、TV 设备 |
| L4 人工验收 | 本文 §5 | 界面、焦点、播放、安装包 | 发版前 | 真机 / 模拟器 |

CI 目前只跑 L0 与 L1（`.github/workflows/verify.yml`）；L2 及以上在本机执行。

## 2. 按端

| 端 | 编译 | 单测 / 断言 | 冒烟 | 人工重点 |
| --- | --- | --- | --- | --- |
| macOS | `swift build --product Luma`（`make mac-build` 出包） | 三组 `swift run *Checks` + `swift run LumaAIChecks` | `make smoke-api`（`/v1` 链路） | Gatekeeper 放行、ffmpeg 内置、直播 9s 延迟 |
| iPhone | `make ios`（`LumaMobile` scheme） | 共享层断言已覆盖 | `make smoke-ios` | 底部五标签、导入分享包、回看 / 节目单 |
| iPad | `make ios`（`LumaPad` scheme） | 同上 | 无独立脚本：`simctl install` 后手动验收（`smoke_ios.sh` 只装 iPhone 包） | 三栏、侧栏 14 项、分栏宽度 |
| Android 手机 | `make android` / `make android-release` | `make android-test`（`:core` JVM 单测） | `make smoke-android` | 覆盖安装、Material You、后台播放 |
| Android TV | `make android` | 同上 | `make smoke-android-tv`（默认 `192.168.0.91:5555`） | D-pad 焦点、台号面板、直播卡顿计数、5.1 直通 |
| Windows | `make windows`（win-arm64 主机命令行） | `dotnet run --project ...Checks` 在 Mac 上跑同一套断言 | 无 | 主机：`serve` 可访问、`/v1` 正常 |

**模拟器口径**（本机实测，写死在 Makefile）：

| 端 | 机型 | runtime |
| --- | --- | --- |
| iPhone | `iPhone 18 Pro Max` | iOS 27.2 |
| iPad | `iPad Pro 13-inch (M5)` | iOS 26.4（27.2 上没有 Pro） |
| Android 手机 | AVD `luma-phone` | — |
| Android TV | 芝杜 Z9X 真机 / TV AVD | — |

同机型存在多个 runtime 时必须写 OS，否则 `xcodebuild` 的 `latest` 会解析到没有该机型的版本；`Tools/dev/sim.sh` 会在模拟器被重置后按名字自建。

## 3. 「增量」在这里指什么

用户问到的「增量」在仓库里有两层意思，别混：

| 说法 | 指什么 | 怎么做 |
| --- | --- | --- |
| 增量编译 | 日常开发只重编改动的部分 | Mac：`make mac-run`（`build.sh preview`）；Xcode / Gradle 自带增量；不清理 `.build` / `build/` |
| 增量分发 | 差量更新包 | **不做**。所有端都是全量包覆盖安装，靠 build 号单调递增判断新旧（见 [distribution.md](distribution.md#5-更新检查与增量)） |

「单端测试」= 只跑该端的编译与冒烟，不要求其它端在场；但改了共享层（`Sources/LumaDomain` / `LumaContentCore` / `PlaybackCore` / `Contract`）必须回到 L2 全端编译。

## 4. 数据一致性验收（电视）

三端吃同一份清单，验收只需要三步：

```sh
make gates        # 301 台 / 台号唯一 / 首台 01 / EPG 有地址
python3 Tools/tv-playlist/export_source.py   # 导出 Apple 分享包（本机，不入库）
make smoke-android-tv
```

导入后逐项核对：

- [ ] 频道墙首台是 `01 央视一套`，台号与「中央 / 卫视 / 地方」顺序一致；
- [ ] 台号在面板上显示为两位数，`05+` 与 `05` 不撞号；
- [ ] 节目单按台号对应，`tvg-shift` 的频道节目时间对得上；
- [ ] 回看（`catchup-*`）能进到过去时段；
- [ ] 同一个台的多线路在「线路」菜单里可切，卡顿 3 次自动换线。

## 5. 发版前人工清单

**通用**

- [ ] `make version-check` 通过，README 下载区版本正确
- [ ] `dist/<版本>/` 里 5 个产物 + `SHA256SUMS` + `release.json` 齐全
- [ ] `shasum -a 256 -c SHA256SUMS` 全 OK

**macOS**

- [ ] 全新机器（或删掉 `~/Library` 下的 App 数据）能建库、导入分享包、播放直播
- [ ] 被 Gatekeeper 拦时右键「打开」可放行
- [ ] 更新检查能读到 GitHub Releases

**iPhone / iPad**

- [ ] TestFlight / 侧载包能装、能启动，设置里版本号正确
- [ ] 局域网发现主机；主机离线时本机内容照常可用
- [ ] 直播：目标延迟约 9s、落后 20s 自动追、断网恢复后自动重连

**Android 手机 / TV**

- [ ] `adb install -r` 覆盖安装成功（versionCode 更大）
- [ ] 手机：五标签、回传、后台播放
- [ ] TV：D-pad 全路径可达，遥控器返回不丢焦点，直播频道舱显示台号与卡顿次数

**Windows**

- [ ] VM 内 `Checks` 全过，主机 `/v1` 可访问（无 App 客户端，不作为发版阻塞项）

## 6. 发布后验收

下载 Release 里每个附件 → 校验 sha256 → 装一台 → 打开看版本号 → 与 `release.json` 的 `builds` 对照。任何一项对不上，按 [release-runbook.md](release-runbook.md#7-回滚) 处理。