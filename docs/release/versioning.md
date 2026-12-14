# 版本号与发版策略

> 这套规则只有一个目的：**六端（Mac / iPhone / iPad / Android 手机 / Android TV / Windows）永远说同一个版本号**，
> 而各端的 build 号各自单调递增。所有版本号都由脚本写入，不手改工程文件。

## 1. 唯一真源：`version.json`

```json
{
  "marketing": "2.3.0",
  "builds": { "macos": 11, "ios": 3, "androidPhone": 1, "androidTV": 1, "windows": 1 }
}
```

| 字段 | 含义 | 谁读它 |
| --- | --- | --- |
| `marketing` | 产品版本（对外展示、Release tag、CHANGELOG 标题） | `version.py` 写入各端；`Makefile` 的 `VERSION` 默认值 |
| `builds.*` | 每端构建号，**只增不减** | iOS `CFBundleVersion`、Android `versionCode`、macOS `CFBundleVersion` |

版本号散落在这些文件里，`make bump` 会一次改完：

| 端 | 文件 | 字段 |
| --- | --- | --- |
| macOS | `Resources/Info.plist` | `CFBundleShortVersionString` / `CFBundleVersion` |
| iPhone / iPad / 两个 Widget | `Apps/project.yml`（4 处） | 同上 |
| Android 手机 | `Luma.Android/mobile/build.gradle.kts` | `versionName` / `versionCode` |
| Android TV | `Luma.Android/tv/build.gradle.kts` | `versionName` / `versionCode` |
| Windows | `Luma.Windows/Directory.Build.props` | `<Version>` |
| README | 「支持的端」下载区 | `Luma-<版本>-macOS.zip` 链接 |

## 2. 版本语义

- **`marketing` 是产品版本，不是某一端的版本**：2.3.0 表示「这一批六端产物属于同一个产品版本」。
  即使本次只有 Android 改了代码，对外也发 2.3.0 的这一批产物（其它端可以复用上次的包，见 §5）。
- **`build` 是本端构建号**：App Store / TestFlight / 侧载的「覆盖安装」判断都看它，必须单调递增。
  默认每次 `make bump` 全部 +1；单独发某端时用 `--build` 显式指定。
- 不维护「主版本 / 次版本」的自动推导：升 2.3.0 → 2.4.0 还是 2.3.1 由人决定，脚本只负责一致落地。

## 3. 命令

```sh
make version-check                              # 逐端比对 version.json，不一致退出 1（CI 也跑）
make bump VERSION=2.4.0                         # 六端版本一起改，build 各 +1
make bump VERSION=2.4.0 --build ios=5           # 只把 iOS 的 build 指到 5，其余保持
python3 Tools/release/version.py check          # 等价于 make version-check
```

`make version-check` 的检查项：

1. 五端工程文件里的版本 == `version.json.marketing`；
2. 五端 build 号 == `version.json.builds.*`；
3. README 下载区的 `Luma-<版本>-macOS.zip` == `marketing`；
4. `CHANGELOG.md` 存在 `## <marketing>` 小节。

任一项不满足都会打印实际值 / 期望值并退出 1。

## 4. 一次版本变更的完整顺序

```sh
# 1) 先把功能做完并提交，工作区干净
git status

# 2) 定版本号（build 自动 +1）
make bump VERSION=2.4.0

# 3) 补 CHANGELOG：新增 `## 2.4.0` 小节（version-check 会检查）
$EDITOR CHANGELOG.md

# 4) 门禁 + 全端编译
make verify-full

# 5) 提交版本变更（与功能提交分开，便于回溯）
git add version.json Resources/Info.plist Apps/project.yml \
        Luma.Android/mobile/build.gradle.kts Luma.Android/tv/build.gradle.kts \
        Luma.Windows/Directory.Build.props README.md CHANGELOG.md
git commit -m "发版：2.4.0"
```

> `Apps/Luma.xcodeproj` 是生成物，不要手改；`make ios-project` 会从 `project.yml` 重建。

## 5. 只发某一端

场景：2.3.0 已发，Mac 修了一个崩溃，其它端不动。

```sh
make bump VERSION=2.3.1 --build macos=12   # 产品版本仍要前进：2.3.1
```

- **不要**把「只发 Mac」做成 marketing 不变的构建号递增：用户看到两个都叫 2.3.0 的包会分不清谁新。
- 其它端的产物可以直接复用上一批（`dist/2.3.0/` 里的文件），发布页说明「本次仅 macOS 更新」。
- 同一 marketing 版本内**不允许**改已经上传的产物；要改就再发一个版本。

## 6. CHANGELOG 规则

- 一个 `marketing` 版本一个 `## x.y.z` 小节，按版本倒序排列。
- 每小节按端分组（macOS / iOS / Android / TV / Windows / 共享层），只写用户能感知的变化。
- `version.py check` 只验证「有没有这一节」，不校验内容；内容质量靠评审。

## 7. 常见错误

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| `iOS 版本 2.3.0/2.3.0` 看起来一样却报不一致 | `project.yml` 里 4 处版本被手改得不一致 | 重跑 `make bump` 同一版本号，脚本会把 4 处一起写 |
| TestFlight 说 build 号已存在 | 复用了旧 build | `make bump VERSION=<同版本> --build ios=<更大的数>` |
| Android 覆盖安装失败 | `versionCode` 没增 | 同上，改 `--build androidPhone=N` |
| README 版本检查失败 | 下载区只写了「全部版本」没写具体 zip 链接 | 保留一行 `.../v<版本>/Luma-<版本>-macOS.zip` |