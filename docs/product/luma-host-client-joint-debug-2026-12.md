# 主机 / 客户端联调说明（2026-12）

一页讲清：联调主机怎么起、五端地址怎么写、怎么判断通了、出错先看哪。

## 1. 起联调主机

```bash
make host-dev                 # 默认图库 docs/design/assets/photos，端口 8790
make host-dev HOST_LIB=~/Pictures HOST_PORT=8791
```

启动后会打印两行关键信息：

```
联调图库：/…/docs/design/assets/photos · 60 项（0 段视频）
LUMA_PAIR_CODE=134407
```

- 配对码 6 位、5 分钟有效、一次性；主机重启会换新码，但**已配对设备的令牌仍然有效**（落在临时目录 `luma-hostdev-devices.json`）。
- 联调主机注册的路由：`/v1/info`、`/v1/pair`、`/v1/pair/revoke`、`/v1/query`、`/v1/thumb`，其余路由由正式主机（Mac App / Windows 主机）提供。

## 2. 各端填什么地址

| 端 | 地址 | 说明 |
| --- | --- | --- |
| Mac App / curl / 浏览器 | `127.0.0.1:8790` | 同机 |
| iOS 模拟器 | `127.0.0.1:8790` | 模拟器共享宿主网络 |
| iPhone / iPad 真机 | Mac 的局域网 IP + `:8790` | `ipconfig getifaddr en0` 取 IP，需同一 Wi-Fi |
| Android 模拟器（手机 / TV） | `10.0.2.2:8790` | 模拟器里的宿主别名，不是 127.0.0.1 |
| Android 真机 / 电视盒子 | 局域网 IP + `:8790` | 与主机同一网段 |
| Windows 主机访问 Mac 主机 | `10.211.55.2:8790` | Parallels 共享网络下 Mac 的地址 |

## 3. 三条验证命令

```bash
make verify-contract     # 契约生成物 check + Mac 编译 + Android 两端编译
make smoke-api           # 配对 → info → query → thumb → 断言 401
make smoke-android       # 装包启动，断言手机端读到了主机条目
```

`make smoke-api` 走真实 HTTP，是「主机与契约是否自洽」的最快判断；`make smoke-android` 依赖模拟器已启动、App 已配对过。

## 4. 排障

| 现象 | 先看这里 |
| --- | --- |
| 手机端「连不上主机」 | 地址是否是 `10.0.2.2`（模拟器）或局域网 IP（真机）；主机是否在跑：`curl 127.0.0.1:8790/v1/info` |
| 「主机返回 401」 | 令牌失效或被撤销：在主机「多端访问」页重新生成配对码，客户端「重新配对」 |
| 「主机返回 404：no route for GET /v1/query」 | 连的是没有注册图库的主机：用 `make host-dev`，或正式主机开启「多端访问」 |
| 配对码一直报错 | 码过期（5 分钟）或已用过；重新生成 |
| Android 明文 HTTP 被拒 | manifest 已开 `usesCleartextTraffic`；真机若仍失败，检查是否连到 https 端口 |
| 端口占用 | `lsof -nP -iTCP:8790 -sTCP:LISTEN`，或 `HOST_PORT=8791 make host-dev` |
| Windows 构建出的 exe 起不来 | VM 是 ARM64，必须 `dotnet build -p:Platform=ARM64` |

## 5. 代码位置

- 契约真源：`Sources/LumaDomain/RemoteContract/HostContract.swift`（`// @wire` 标记的类型由 `Tools/contract/gen_kotlin.py` / `gen_csharp.py` 生成到 Android / Windows）。
- 主机路由装配：`HostAuthService` / `HostLibraryService` / `HostInfoService`（`Sources/LumaHostCore/`）。
- 联调主机图库：`Sources/LumaHostDev/DevLibrary.swift`。
- 客户端网络层：`Sources/LumaRemoteClient/`（Swift）、`Luma.Android/core/.../HostApi.kt`（Kotlin）。