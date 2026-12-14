# 分发渠道

> 唯一台账是 GitHub Releases；各端只解决「怎么装上去」。所有包都是**全量包**，不做差量更新。

## 0. 总表

| 端 | 渠道 | 产物 | 签名 | 更新方式 |
| --- | --- | --- | --- | --- |
| macOS | GitHub Releases 直接下载 | `Luma-<版本>-macOS.zip` | 本地自签（可换 Developer ID + 公证） | 下载新 zip 覆盖安装 |
| iPhone | TestFlight / 未签名 ipa 侧载 | `Luma-<版本>-iPhone-unsigned.ipa` | TestFlight 由 Apple 签名；侧载由用户自己的 Apple ID 重签 | TestFlight 自动更新；侧载 7 天重签 |
| iPad | TestFlight / 未签名 ipa 侧载 | `Luma-<版本>-iPad-unsigned.ipa` | 同上 | 同上 |
| Android 手机 | GitHub Releases + 侧载 | `android-phone.apk` | debug keystore（侧载可用，不可上架） | 覆盖安装，`versionCode` 单调 |
| Android TV | GitHub Releases + U 盘 / `adb` | `android-tv.apk` | debug keystore | 覆盖安装，`versionCode` 单调 |
| Windows | GitHub Releases（主机命令行） | `windows-arm64.zip` | 未签名 | 解压覆盖，见 §4 |

## 1. macOS

**安装**：解压 → 把 `Luma.app` 拖进「应用程序」→ 打开。首次打开若被 Gatekeeper 拦截：

- 右键 →「打开」→ 再点「打开」；或
- `xattr -dr com.apple.quarantine /Applications/Luma.app`。

包内附 `Install-README.txt`，改打包方式时同步更新（见 AGENTS.md §2）。

**签名现状**：

| 条件 | 签名 |
| --- | --- |
| 设置 `CODESIGN_IDENTITY` | 开发者证书 + hardened runtime + entitlements |
| 未设置，本机有 `Luma Local Dev` | 固定本地自签（重编译不重复弹钥匙串） |
| 都不可用 | ad-hoc |

**公证**：`NOTARIZE=1` + `APPLE_ID` / `TEAM_ID` / `APP_PASSWORD` 才走 `notarytool` + `stapler`。当前发布包**未公证**，README 与安装说明里必须保留右键打开的提示。

**系统要求**：macOS 14+，通用二进制（arm64 + x86_64）。

## 2. iPhone / iPad

两条路，按对象选：

### 2.1 TestFlight（正式内测）

- 需要付费 Apple Developer 账号与 App Store Connect 记录（bundle id：`ai.luma.LumaMobile` / iPad 壳 `ai.luma.LumaPad`）。
- 步骤：Xcode 打开 `Apps/Luma.xcodeproj` → Archive（Release）→ 上传 App Store Connect → TestFlight 分发给内部测试员。
- build 号必须单调递增（`make bump` 管）；同一 build 上传第二次会被拒。
- 有效期：每个 build 90 天；到期前重新上传。

### 2.2 未签名 ipa（无账号旁路）

```sh
make ios-ipa   # → build/Luma-<版本>-iPhone-unsigned.ipa / Luma-<版本>-iPad-unsigned.ipa
```

- 两个 scheme 各出一份：`LumaMobile` → `iPhone-unsigned.ipa`，`LumaPad` → `iPad-unsigned.ipa`。
- 对方用 Sideloadly / AltStore，以**他自己的免费 Apple ID** 重签后安装；免费账号 7 天到期，重签一次即可。
- 不做半签名：半签名的包换机器就装不上，不如明确「未签名 + 自行重签」。
- 不提供企业证书分发（违规且证书随时失效）。

## 3. Android 手机 / TV

**签名口径**：两端 release 都沿用 debug keystore（`mobile/build.gradle.kts`、`tv/build.gradle.kts`），
目的是「`make android-release` 出来的包能直接装」。这条口径**只适用于侧载**：

- 不能上 Google Play / 国内应用商店（需要正式 keystore + 应用备案）。
- 同一台设备上，debug 包与 release 包签名相同，可以互相覆盖安装。
- 换正式 keystore 时，必须卸载旧包再装（签名不同不能覆盖），并在此文档记录切换版本。

**手机安装**：

1. 允许「安装未知来源应用」；
2. 点开 `android-phone.apk` 安装；
3. 覆盖升级直接装，`versionCode` 必须更大（`version check` 保证）。

**TV 安装**：

- U 盘：拷 `android-tv.apk` 到 U 盘 → 电视文件管理器安装；
- 或 `adb connect <电视IP>:5555 && adb install -r android-tv.apk`；
- 电视上首次安装需要允许「未知来源」。

**最低系统**：Android 8.0（API 26），targetSdk 35。

## 4. Windows（主机命令行）

仓库里没有 `Luma.Windows.App`（图形客户端尚未恢复），可分发的是**主机命令行**：

- `Luma.Windows.Core`：契约 DTO + 主机（目录图库 / 设备表 / HTTP / 鉴权）；
- `Luma.Windows.Checks`：同一个可执行文件既是断言工具（`self`），也是主机入口（`serve <图库目录> [端口]`）。

产物：

```sh
make windows    # → build/Luma-<版本>-windows-arm64.zip
```

解压后（Windows 11 ARM64）：

```bat
Luma.Windows.Checks.exe self
Luma.Windows.Checks.exe serve D:\Photos 8790
```

- 需要目标机装 .NET 9 运行时（发布用 `--self-contained false`）；要免安装改成 `--self-contained true`，包会大很多。
- **不要**把 zip 说成「Windows 客户端」：它是主机 + 命令行，没有界面。
- 开发期也可以直接 `dotnet run --project Luma.Windows/Luma.Windows.Checks -- serve <目录>`。

## 5. 更新检查与「增量」

- **不做差量包**：APK / ipa / zip 都是整包。Android 的「增量」只在测试阶段指**增量编译**（Gradle / Xcode 增量），不是增量分发。
- **版本检查**：App 内更新检查只访问 GitHub Releases（隐私口径见 README）；`release.json` 提供各端版本与产物信息，可离线核对。
- **安装包对比**：`SHA256SUMS` 给用户校验下载完整性。
- **多端一致性**：同一 `marketing` 版本的六端产物必须来自同一个提交；不允许「Mac 是 2.4.0，Android 还是 2.4.0 的旧提交」。

## 6. 凭据与密钥清单

| 用途 | 需要什么 | 现在有没有 | 存在哪 |
| --- | --- | --- | --- |
| macOS 正式签名 | Developer ID Application 证书 | 可选 | 本机钥匙串 |
| macOS 公证 | Apple ID / Team ID / App 专用密码 | 未配置 | 环境变量，不写仓库 |
| iOS TestFlight | Apple Developer 付费账号 + App Store Connect | 未配置 | Apple 后台 |
| Android 正式上架 | release keystore（.jks + 口令） | 未创建 | 不应进仓库；创建后另行约定保管 |
| GitHub Release 上传 | `gh auth login` 的 token | 本机 | `gh` 配置 |

**红线**：任何证书、口令、keystore、API Key 都不进仓库、不进文档、不进 Release 附件。