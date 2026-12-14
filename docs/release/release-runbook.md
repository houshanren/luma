# 发版 Runbook

> 一次发版 = 一次版本号变更 + 一次全端构建 + 一次归档 + 一次 GitHub Release。
> 台账只有一处：**GitHub Releases**。`dist/` 只在本地生成，不入库。

## 0. 前置条件

| 项 | 要求 |
| --- | --- |
| 工作区 | 干净（`git status` 无未提交改动），`main` 已是最新 |
| 门禁 | `make verify-full` 通过（版本 + 门禁 + Mac 编译 + 三组断言 + Android 两端 + iOS 两 scheme） |
| 工具链 | macOS 14+、Xcode 27+、XcodeGen（`~/tools/xcodegen/bin/xcodegen`）、JDK 17、Android SDK 35、`gh`（上传 Release） |
| Windows | 在 Windows VM 内能跑 `dotnet build`（产物拷回 Mac） |

## 1. 版本与 changelog

```sh
make bump VERSION=2.4.0
$EDITOR CHANGELOG.md      # 新增 `## 2.4.0` 小节，按端分组
make version-check        # 五端版本 + README 下载区 + CHANGELOG 小节都对
```

细节见 [versioning.md](versioning.md)。

## 2. 构建

```sh
make mac-build        # → build/Luma-2.4.0-macOS.zip
make ios-ipa          # → build/Luma-2.4.0-iPhone-unsigned.ipa / Luma-2.4.0-iPad-unsigned.ipa
make android-release  # → mobile-release.apk / tv-release.apk
make windows          # → build/Luma-2.4.0-windows-arm64.zip（主机命令行，Mac 上可直接 publish）
```

> Windows 也可以在 VM 内构建：`dotnet publish Luma.Windows/Luma.Windows.Checks -c Release -r win-arm64 -o build/windows-arm64`，再打成同名 zip。

**macOS 包体积口径**：App 约 425MB，zip 约 160MB。组成大致是主程序 112MB（`strip -x` 之后）+ 两套 ffmpeg 约 258MB（Apple 芯片 `bin`+`lib`，Intel `bin-x86_64`）+ rqbit 35MB + 轻量模型 6MB + 小组件 16MB。
如果 App 回到 600MB 以上，按顺序查三件事：

1. `build/Luma.app/Contents/Resources/build-info.json` 里的 `configuration` 是否为 `release`、`architectures` 是否为 `arm64 x86_64`——不是就是被 `build.sh debug` / `preview` 覆盖过（现在它们分别写 `build/debug/`、`build/preview/`，不会再碰发布目录）；
2. 主程序是否忘了 `strip -x`（未去符号的单架构切片约 280MB）；
3. `SigLIP2*` 是否被误打进包（目录名是 `SigLIP2Assets`，排除要用通配）。

各端产物与来源：

| 端 | 构建命令 | 产物 | 签名 |
| --- | --- | --- | --- |
| macOS | `make mac-build` | `build/Luma-<版本>-macOS.zip` | 本地自签 `Luma Local Dev`；设 `CODESIGN_IDENTITY` 用正式证书，`NOTARIZE=1` 走公证 |
| iPhone | `make ios-ipa` | `build/Luma-<版本>-iPhone-unsigned.ipa` | 不签名；正式内测走 TestFlight |
| iPad | `make ios-ipa` | `build/Luma-<版本>-iPad-unsigned.ipa` | 不签名；正式内测走 TestFlight |
| Android 手机 | `make android-release` | `mobile/build/outputs/apk/release/mobile-release.apk` | debug keystore（侧载用） |
| Android TV | `make android-release` | `tv/build/outputs/apk/release/tv-release.apk` | debug keystore（侧载用） |
| Windows | `make windows` | `build/Luma-<版本>-windows-arm64.zip` | 未签名；主机命令行（`Luma.Windows.Checks.exe serve`） |

## 3. 归档

```sh
make release                                   # 五端齐全
make release WINDOWS=/path/Luma-2.4.0-windows-arm64.zip
make release ALLOW_MISSING=1                   # 某些端本次不发
```

产物落在 `dist/2.4.0/`：

```text
dist/2.4.0/
├─ Luma-2.4.0-macOS.zip
├─ Luma-2.4.0-iPhone-unsigned.ipa
├─ Luma-2.4.0-iPad-unsigned.ipa
├─ Luma-2.4.0-android-phone.apk
├─ Luma-2.4.0-android-tv.apk
├─ Luma-2.4.0-windows-arm64.zip
├─ SHA256SUMS
└─ release.json
```

- `release.json` 是**更新检查与台账的统一格式**：版本、各端 build 号、每个产物的文件名 / 字节数 / sha256 / 安装说明 / 签名状态。
- 归档脚本只做「收集 + 统一改名 + 计算校验和」，不重新构建；缺产物会列出来并以退出码 1 结束（除非 `ALLOW_MISSING=1`）。
- `dist/` 已在 `.gitignore` 里，**不要**提交。

## 4. 校验

```sh
cd dist/2.4.0 && shasum -a 256 -c SHA256SUMS
```

再逐端做一次「下载 → 安装 → 启动 → 版本号正确」的验收，清单见 [qa-matrix.md](qa-matrix.md) 的「发布后验收」。

## 5. 上传 GitHub Release

```sh
# Release 正文直接用 CHANGELOG 对应小节，避免两处文案漂移
gh release create v2.4.0 \
  dist/2.4.0/Luma-2.4.0-macOS.zip \
  dist/2.4.0/Luma-2.4.0-iPhone-unsigned.ipa \
  dist/2.4.0/Luma-2.4.0-iPad-unsigned.ipa \
  dist/2.4.0/Luma-2.4.0-android-phone.apk \
  dist/2.4.0/Luma-2.4.0-android-tv.apk \
  dist/2.4.0/Luma-2.4.0-windows-arm64.zip \
  dist/2.4.0/SHA256SUMS \
  dist/2.4.0/release.json \
  --title "拾光 2.4.0" --notes-file /tmp/luma-2.4.0.md
```

- tag 固定 `v<marketing>`，与 README 下载链接、App 内更新检查一致。
- `release.json` 与 `SHA256SUMS` 一并上传：前者给更新检查与归档，后者给用户校验。
- 上传后**不再改产物**；发现问题就发下一个版本。

## 6. 发布后

1. 打开 Release 页，逐个点下载，确认文件大小与 `release.json` 一致。
2. `make version-check` 仍应通过（确认没有本地的临时改动被漏提交）。
3. 需要时在 README 的「下载与系统要求」只改版本链接（`make bump` 已自动改过，复核即可）。
4. 在 `CHANGELOG.md` 顶部确认没有「未发布」的残留条目。

## 7. 回滚

| 场景 | 处理 |
| --- | --- |
| 刚上传就发现包有问题 | `gh release delete v2.4.0 --yes` 后重发；已下载的用户数少时优先这样做 |
| 已有人下载 | **不回滚 Release**，发 2.4.1 修复；Release 正文标注 2.4.0 的已知问题 |
| TestFlight 包有问题 | App Store Connect 里停止测试，重新上传一个更大的 build 号 |
| Android APK 有问题 | 删掉 Release 里的 APK 重新上传同版本是不允许的，直接发新版本号 |

版本号只前进不后退：`version.json` 里不允许出现比已发布版本更小的 `marketing`。

## 8. 已知边界

- **没有 CI 自动发版**：构建在本机 / VM 完成，GitHub Release 由人上传。CI 目前只跑门禁（见 `.github/workflows/verify.yml`）。
- **iOS 没有 App Store 分发**：只有 TestFlight（需要开发者账号）与未签名 ipa 侧载两条路。
- **Windows 没有图形客户端**：可分发的是 `windows-arm64.zip`（`Luma.Windows.Checks.exe serve` 主机命令行）；`Luma.Windows.App` 尚未恢复，产物口径见 [distribution.md](distribution.md#4-windows主机命令行)。