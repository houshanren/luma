# Z9X 真机测试环境与 Android TV 端准备

| 项目 | 内容 |
| --- | --- |
| 版本 | v3.8 |
| 日期 | 2026-12-06 |
| 状态 | v3.8：文案去直播化（退出 / 引导 / 设置通用到电视·影院·本地·图库四形态）、顶栏「频道/筛选/搜索」三图标胶囊组与焦点链重排、演职员头像 + 人物作品页 + 多层返回栈、影院环境光与强调色融合、频道扩充（6 个策展频道 + 站点真实分类）、筛选面板拟物化为「放映机推子台」，见 §32；v3.7：影院空态根治（骨架屏 + 合并进度 + 失败源补拉）、顶栏收口（去品牌 / 高度压缩 / 真实微数据）、多源与状态角标、已看进度、频道与筛选入口上移到 tab 两端（右侧抽屉），见 §31；v3.5：影院八项收口（影院与电视/图库分栏、聚合缓存与清理、栏目自定义、首页加栏、搜刮配置、播放进历史、顶栏⇄内容、速度优化、点播播放器独立调优、「我的」改覆盖层），见 §29；v3.4：iPhone/iPad 影院能力代码级盘点 + TV 端影院方案拍板（Hero+横排 / 多源聚合换源 / 分段选集 / 自动下一集 / 内置 10 源），见 §28；v3.3：预约落盘 + 到点提醒、关于·诊断页（播放日志落盘可查），见 §27；v3.2：开屏动画完整播完不再硬切、线路优选真正落盘（真实播放优先于测速）、回看能力打标、录制落盘、观感用实拍帧，见 §26；v3.1：返回键与四宫格解耦、试听跟随页面停止、夜间护眼默认关、回看即时反馈、卡顿埋点、原始 CCTV 源全量恢复，见 §25；v3.0：频道收口与源清单（CCTV5/6/5+ 回归、CCTV4K 抢号导致的错台、坏源内置排除 + 实测补线、回看诚实化、四入口浮层、眼感三态），见 §24；v2.9 的性能收口见 §23；v2.8 的接入页改版与三态视觉、v2.7 的默认焦点与整页自适应、v2.6 的回看跨源继承 / 五天节目单 / 观看记录 / 入口四卡见 §21 |
| 设备 | 芝杜 Z9X（RTD1619DR），局域网地址 192.168.0.91 |
| 关联 | [Android TV 实现方案](luma-android-tv-implementation-2026-11.md)、[六端跨端规则](luma-cross-platform-rules-2026-11.md) |

---

## 0. 结论摘要

1. **ADB 已通**。完成电视端授权后 `192.168.0.91:5555` 为 `device` 状态，`adb root` 直接成功（`uid=0`）。**不需要刷 Magisk**。
2. 设备为 **userdebug + test-keys** 工程固件（v6.4.65），`ro.debuggable=1`，这是 root 可用的根本原因。
3. **ABI 只有 `armeabi-v7a`（32 位）**。所有 native 库（ffmpeg、解码器封装）必须提供 armv7 版本，不能只出 arm64。
4. **系统未声明 `android.software.leanback`**。这台机器是 AOSP 手机框架 + 遥控器，不是标准 Android TV 框架，不能依赖 Leanback 库与 Android TV 系统 UI 行为。
5. 渲染面 **1920×1080 / 240dpi**，UI 按 1080p 出图，不存在 4K Compose 渲染压力。
6. **Dolby Vision 解码器对第三方可见**（`OMX.dolby.vision.*`），但设备当前 **DV 输出开关是关闭的**（`persist.zidoo.dv.on=0`），需要在芝杜设置里打开后才有意义。
7. HDR10 与 HLG 已开启；**HDR10+ 当前为关闭/不支持**（`zidoo.tv.hdr10plus=0`）。
8. 音频策略层声明 HDMI 支持 **5.1 / 7.1 PCM**，且格式为 dynamic；但当前只有一个 PCM MIXER 输出线程，**AC3/EAC3 直通能否真正建立，需要在真实播放时验证**。
9. 电视为 SONY，链路 `Z9X → 电视 → eARC → 功放`。5.1 的正解仍是电视透传 + 功放解码；立体声由功放 Dolby Surround / Neural:X 上混。

---

## 1. 接入过程

### 1.1 网络

| 检查 | 结果 |
| --- | --- |
| `ping 192.168.0.91` | 通，0 丢包，RTT 4–8ms |
| ARP 对应 | 有线网口 MAC `80:0a:80:57:82:**`（已脱敏），说明当前走有线 |
| WLAN MAC | `b8:4d:43:c8:7b:**`（未承载调试流量） |
| 电视 | SONY |
| 音频链路 | Z9X → 电视 → eARC → 功放 |

### 1.2 端口

| 时间点 | 5555 | 其余开放端口 |
| --- | --- | --- |
| 首次扫描（重启前） | 未监听 | 1394、9528、9529、9530、9531、9581、9590、18888、44093 |
| 二次扫描（重启后） | 未监听 | 1718、9528、9529、9530、9531、9581、9590、18888、33043 |
| 授权完成后 | **监听** | 同上 |

端口用途：

| 端口 | 用途 | 验证 |
| --- | --- | --- |
| 9528 | 芝杜 Home Theater 网页控制台 | `GET /` 返回 200 |
| 9529 | 芝杜海报墙 API | `GET /ZidooPoster/getFilters` 返回字典 |
| 9530 / 9531 / 9581 / 9590 | 芝杜控制协议 | 仅确认 TCP 可连 |

海报墙库为空：

```
GET /ZidooPoster/getVideoList -> {"status":200,"page":1,"pagesize":2,"size":0,"data":[]}
```

### 1.3 ADB 状态时间线

| 阶段 | 现象 | 处理 |
| --- | --- | --- |
| 初始 | `No route to host` / `Connection refused` | 确认设备在线，但 5555 未监听 |
| 开启 USB 调试并重启 | 仍 `Connection refused` | 芝杜的 USB 调试开关不等于网络 ADB |
| 再次连接 | `failed to authenticate` | 端口已监听，缺密钥授权 |
| 电视端确认授权 | `unauthorized` → `device` | 在电视上勾选「一律允许」并确认 |
| `adb root` | `restarting adbd as root` | `id` 返回 `uid=0(root)` |

结论：网络 ADB 已在运行（`service.adb.tcp.port=5555`、`adb_enabled=1`）。`persist.adb.tcp.port` 与 `persist.service.adb.enable` 为空，**重启后是否自动恢复需要再验证一次**。

### 1.4 Root

`ro.build.type=userdebug`、`ro.build.tags=test-keys`、`ro.debuggable=1`，因此 `adb root` 直接生效，无需社区 Magisk 方案。

Magisk 方案（v23 via LAN）仅在需要持久修改 system 分区时才有意义；当前场景不需要。

---

## 2. 设备实测档案

### 2.1 系统

| 属性 | 实测值 |
| --- | --- |
| `ro.product.model` | Z9X |
| `ro.product.device` | thor32 |
| `ro.product.board` | mjolnir |
| `ro.hardware` | thor |
| `ro.build.version.release` | 9 |
| `ro.build.version.sdk` | 28 |
| `ro.product.cpu.abi` | **armeabi-v7a（仅 32 位）** |
| `ro.build.display.id` | `thor32-userdebug 9 PPR1.180610.011 eng.jiangb.20231121.113522 test-keys` |
| `ro.build.type` | userdebug |
| `ro.build.tags` | test-keys |
| `ro.build.fingerprint` | `rtk/thor32/thor32:9/PPR1.180610.011/jiangbo11211414:userdebug/test-keys` |
| `ro.debuggable` | 1 |
| `ro.secure` | 1 |
| `ro.adb.secure` | 1 |
| 固件版本 | v6.4.65 |
| 内存 / 闪存 | 2.0G / 16.0G |

### 2.2 显示

| 项 | 实测值 |
| --- | --- |
| 物理分辨率 | 1920×1080 |
| 密度 | 240dpi（density 1.5） |
| 支持模式 | 60 / 50 / 30 / 25 / **24** fps |
| HdrCapabilities | 对象存在（`Display$HdrCapabilities`），具体类型需 App 内读取 |
| `persist.zidoo.deep.color_1080` | 12（12bit 色深） |

### 2.3 HDR / 杜比视界

| 属性 | 值 | 含义 |
| --- | --- | --- |
| `zidoo.tv.dv` | 1 | 硬件支持 Dolby Vision |
| `persist.zidoo.dv.on` | **0** | **DV 输出当前关闭** |
| `persist.zidoo.dv.custom` | 0 | 未自定义 DV 模式 |
| `persist.zidoo.dv.audoflag` | 0 | 自动标记关闭 |
| `zidoo.tv.hdr10` | 1 | HDR10 开启 |
| `zidoo.tv.hlg` | 1 | HLG 开启 |
| `zidoo.tv.hdr10plus` | **0** | HDR10+ 关闭或不支持 |

### 2.4 视频解码器

来自 `/vendor/etc/media_codecs_rtk_video*.xml`：

| 类型 | 解码器 |
| --- | --- |
| Dolby Vision | `OMX.dolby.vision.dvhe.st`、`dvhe.dtr`、`dvav.se`，以及对应的 `.secure` 变体 |
| HEVC | `OMX.realtek.video.dec.hevc`、`OMX.google.hevc.decoder` |
| AV1 | `OMX.realtek.video.dec.av1`（含 secure） |

DV 解码器**不是 secure 独占**，普通 `MediaCodec` 通道存在可用实现。实际能否起播取决于 profile 与码流封装，需要真实片源验证。

### 2.5 音频

系统解码器（`media_codecs_rtk_audio.xml`）声明了：

```
audio/ac3
audio/eac3
audio/dts
audio/dts-hd
```

音频策略（`audio_policy_configuration.xml`）：

- HDMI 端口为 `AUDIO_DEVICE_OUT_HDMI`，role sink
- Hdmi 的 Profile 0–7 均为 `[dynamic format][dynamic channels][dynamic rates]`
- 通道掩码包含 `0x0003`（立体声）、`0x003f`（5.1）、`0x063f`（7.1）
- 全局 profile 只显式写了 PCM（16 / 24 / 8_24 bit），**没有显式声明 AC3/EAC3 encoded 格式**

运行时（`dumpsys media.audio_flinger`）：

```
Output thread ... type 0 (MIXER)
  HAL format: 0x1 (AUDIO_FORMAT_PCM_16_BIT)
  Channel count: 2
  Channel mask: 0x3 (front-left, front-right)
  flags 0x2 (AUDIO_OUTPUT_FLAG_PRIMARY)
  Standby: yes
```

当前只有一条 PCM MIXER 线程，没有 DIRECT / ENCODED 输出线程。判断：

- **多声道 PCM 输出在策略层是允许的**（5.1 / 7.1 掩码存在）
- **AC3/EAC3 直通需要在有音轨播放时动态创建 encoded 输出**，静态配置看不到，必须实测

其他音频相关属性：

| 属性 | 值 | 备注 |
| --- | --- | --- |
| `persist.zidoo.hdmi.audio.mode` | 1 | 疑似源码/自动模式，待与设置页对照 |
| `persist.zidoo.hdmi.24bit` | 1 | 24bit 输出开启 |
| `persist.zidoo.spdifdop` | 0 | DSD over PCM 关闭 |

### 2.6 系统特性与电源

| 项 | 实测 |
| --- | --- |
| `android.software.leanback` | **未声明** |
| `android.hardware.touchscreen` | 声明（AOSP 通用配置残留） |
| `android.hardware.hdmi.cec` | 声明 |
| `stay_on_while_plugged_in` | 1（保持唤醒） |
| `persist.zidoo.hd_autosleep` | 20（20 分钟自动休眠，长时间调试需注意） |
| `persist.zidoo.cec.enable` | 0（CEC 已关） |

### 2.7 输入与遥控

| 项 | 实测 |
| --- | --- |
| 遥控器 | 红外，输入设备 `venus_IR_input`（`/dev/input/event0`） |
| 机身按键 | `gpio-keys`（`/dev/input/event1`） |
| 虚拟输入 | `Android Virtual input`（`/dev/input/event2`） |
| 方向键与返回 | 用户现场确认正常 |
| `getevent` 抓取 | 未产出可用记录（输出为空，疑似缓冲），精确 keycode 待补 |
| `adb input keyevent 23` | 注入不稳定，不能代表真实遥控的 OK 键；验证交互优先用真实遥控或点击 |

结论：方向与返回的键值可以按标准 `DPAD_*` / `BACK` 处理；OK 键的最终确认以真实遥控为准。

---

## 3. 对技术选型的硬约束

| 实测事实 | 影响 |
| --- | --- |
| 仅 `armeabi-v7a` | native 依赖只能出 armv7；Media3 纯 Java 不受影响；自研 so 要 32 位 |
| 无 `leanback` 声明 | 不用 `androidx.leanback`；焦点、导航、卡片全部用 Compose 自绘 |
| Android 9 / API 28 | 避开 API 29+ 的媒体与存储特性；HDR 相关 API 24+ 可用 |
| 1920×1080 / 240dpi | UI 基准直接按 1080p / 1.5x 设计，不需要 4K 适配层 |
| DV 输出开关为 0 | 测试 DV 片源前先在芝杜设置里打开，否则会静默回落 |
| HDR10+ 为 0 | 不要承诺 HDR10+ 能力 |
| 单一 PCM MIXER 线程 | 直通必须实测；不能只按 `media_codecs` 的声明做设计 |
| 2GB 内存 | 缩略图与封面缓存要设上限，避免与播放器抢内存 |

---

## 4. 音频策略（eARC 链路）

### 4.1 链路拓扑

```svg
<svg xmlns="http://www.w3.org/2000/svg" width="900" height="220" viewBox="0 0 900 220" font-family="-apple-system, 'PingFang SC', sans-serif">
  <defs>
    <marker id="arrow" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
      <path d="M 0 0 L 10 5 L 0 10 z" fill="#5B6472"/>
    </marker>
  </defs>

  <rect x="30" y="60" width="200" height="100" rx="12" fill="#F5F7FA" stroke="#C9D0DA"/>
  <text x="130" y="98" text-anchor="middle" font-size="17" font-weight="600" fill="#1B1F27">芝杜 Z9X</text>
  <text x="130" y="124" text-anchor="middle" font-size="12" fill="#5B6472">RTD1619DR · Android 9</text>
  <text x="130" y="144" text-anchor="middle" font-size="12" fill="#5B6472">App 输出</text>

  <rect x="350" y="60" width="200" height="100" rx="12" fill="#F5F7FA" stroke="#C9D0DA"/>
  <text x="450" y="98" text-anchor="middle" font-size="17" font-weight="600" fill="#1B1F27">SONY 电视</text>
  <text x="450" y="124" text-anchor="middle" font-size="12" fill="#5B6472">eARC 开启</text>
  <text x="450" y="144" text-anchor="middle" font-size="12" fill="#5B6472">数字音频输出：自动</text>

  <rect x="670" y="60" width="200" height="100" rx="12" fill="#FDF6EA" stroke="#E8B467"/>
  <text x="770" y="98" text-anchor="middle" font-size="17" font-weight="600" fill="#1B1F27">功放</text>
  <text x="770" y="124" text-anchor="middle" font-size="12" fill="#5B6472">Dolby Surround</text>
  <text x="770" y="144" text-anchor="middle" font-size="12" fill="#5B6472">DTS Neural:X</text>

  <line x1="232" y1="110" x2="346" y2="110" stroke="#5B6472" stroke-width="1.5" marker-end="url(#arrow)"/>
  <text x="289" y="98" text-anchor="middle" font-size="11" fill="#5B6472">HDMI 视频 + 音频</text>

  <line x1="552" y1="110" x2="666" y2="110" stroke="#5B6472" stroke-width="1.5" marker-end="url(#arrow)"/>
  <text x="609" y="98" text-anchor="middle" font-size="11" fill="#5B6472">eARC 回传</text>

  <text x="450" y="196" text-anchor="middle" font-size="11" fill="#8A929E">能力瓶颈在电视：Z9X 只看到电视上报的 HDMI sink 能力，不一定能得知 eARC 后方的功放能力</text>
</svg>
```

### 4.2 三条路径

| 源音频 | 正确做法 | 前提 | 结果 |
| --- | --- | --- | --- |
| AC3 / EAC3 5.1 | App 不解码，码流直通，功放解码 | 电视数字音频输出设为「自动」，且 encoded 输出能建立 | 真 5.1，无损 |
| 立体声 AAC | App 输出 2.0 PCM，功放 Dolby Surround / Neural:X 上混 | 功放支持上混（已确认） | 上混 5.1 / 7.1，最稳 |
| DTS 5.1 | 视电视而定 | SONY 多数型号支持 DTS，需按具体型号确认 | 可能可用 |

### 4.3 播放器降级链

```
起播
 ├─ 尝试建立 encoded（AC3/EAC3）输出
 │    ├─ 成功 → 码流直通，功放解码
 │    └─ 失败 → 解码为 PCM 2.0，交给功放上混
 └─ 换台时音频格式变化 → 重建音频通道，接受 0.5–1s 静音
```

明确不做：**不把 5.1 解码成多声道 PCM 再送电视**。电视 eARC 回传多声道 PCM 的概率低，7.1 PCM 基本不可行。

### 4.4 电视侧设置

- eARC：开启
- 数字音频输出：**自动**（不要选 PCM）
- 若 SONY 有「Dolby Digital Plus 输出」开关：开启

### 4.5 现实约束

- 7.1 直播源几乎不存在，5.1 上混到 7.1 只是矩阵扩展，信息量很低。
- 换台时 AC3 5.1 与 AAC 2.0 来回切换，必然出现短暂静音。
- Mac 端实时上混只在功放不支持上混时才考虑，代价是增加延迟与 CPU 占用；当前不需要。

---

## 5. ADB 日常流程

### 5.1 连接

```sh
ADB=/usr/local/share/android-commandlinetools/platform-tools/adb
$ADB connect 192.168.0.91:5555
$ADB devices -l
```

设备重启后若 `Connection refused`，需要在电视端重新触发网络 ADB（`service.adb.tcp.port` 为运行时属性，不保证持久）。

### 5.2 安装与启动

```sh
$ADB install -r Luma.Android/tv/build/outputs/apk/debug/tv-debug.apk
$ADB shell am force-stop ai.luma.android.tv
$ADB shell am start -n ai.luma.android.tv/.MainActivity
$ADB logcat -s LumaTv:V AndroidRuntime:E
```

### 5.3 当前构建产物

```sh
cd Luma.Android && ./gradlew :tv:assembleDebug
```

输出：`Luma.Android/tv/build/outputs/apk/debug/tv-debug.apk`（尚未在本轮安装验证）。

---

## 6. Android TV 端现状与缺口

### 6.1 已有

- 工程骨架：`Luma.Android`（`:core` / `:mobile` / `:tv`）
- TV 壳：`Luma.Android/tv/src/main/kotlin/ai/luma/android/tv/TvApp.kt`
  - 顶部 10 项 D-pad 焦点菜单
  - 7 列图库网格（只读）
  - 配对对话框
- 契约：`:core` 直接编译 `Contract/kotlin` 生成物
- 构建入口：`make android`

### 6.2 缺口

| 缺口 | 现状 |
| --- | --- |
| 播放内核 | `:tv` 无 Media3 / ExoPlayer 依赖 |
| HDR / DV 能力探测 | 无。需读 `Display.HdrCapabilities` 与 `MediaCodecList` |
| 音频路由 | 无。需实现 §4.3 降级链 |
| 焦点系统 | 只有 `focusable()` + `onFocusChanged`，无记忆、回收与加速滚动 |
| Launcher 图标 | Manifest 缺 `android:banner` |
| 播放保活 | 缺 `WAKE_LOCK` 与前台服务 |
| TV 冒烟 | `Tools/dev/smoke_android.sh` 只测手机包名 |
| 打包闭环 | Makefile 只有 assembleDebug，无 install / launch / logcat |

### 6.3 首轮界面实测与修复

在 Z9X 上安装 `tv-debug.apk` 后，用遥控与 adb 注入逐一走查，发现并修复以下问题。

| # | 现象 | 根因 | 修复 |
| --- | --- | --- | --- |
| 1 | 从「首页」连按右键，中途弹出配对框，焦点序不可预期 | 顶栏最右侧放了 Material `Button`，Compose 默认焦点搜索会把焦点带过去 | 顶栏改为自己维护 `FocusRequester` 数组，左右键由 `onPreviewKeyEvent` 接管，不再走默认搜索；配对入口从顶栏移到内容区 |
| 2 | 配对对话框打开后没有任何可见焦点，D-pad 无响应 | `AlertDialog` 内部没有显式焦点序 | 配对改为全屏内联页（`TvPairingPage`），不用弹窗 |
| 3 | 返回键一次就把应用退回芝杜系统设置 | 没有接管 `BackHandler` | 三段式返回：配对页 → 主界面 → 3 秒内二次返回退出 |
| 4 | 配对页按 DOWN 仍停在地址输入框 | `BasicTextField` 会消费方向键 | 在输入框外层的 `onPreviewKeyEvent` 拦截上下键，显式 `requestFocus` 到相邻字段 |
| 5 | 配对码按 DOWN 到不了「连接」按钮 | 按钮 `clickable(enabled=false)` 时不可聚焦 | 按钮始终可聚焦，禁用状态在点击回调里判断，按 OK 无效果 |
| 6 | 冷启动 `Displayed +9s501ms` | 首次 dex 编译 + Compose 初始化 + A55 性能 | 未优化，列为已知问题 |

修复后的回归结果：

| 用例 | 结果 |
| --- | --- |
| 顶栏连按 12 次右键 | 焦点停在「图库」，不弹窗、不越界 |
| 空态按 DOWN | 焦点进入「连接主机」按钮 |
| 进入配对页 | 地址输入框默认聚焦，金色描边可见 |
| 地址 → 配对码 → 连接按钮 | 逐级 DOWN 正常，焦点可见 |
| 配对页按 BACK | 回到主界面，不退出应用 |
| 主界面连按两次 BACK | 第一次 Toast「再按一次返回退出」，第二次退出到芝杜桌面 |

### 6.4 构建与冒烟

```sh
make android           # :mobile + :tv 的 debug APK
make smoke-android-tv  # 连 192.168.0.91:5555，装包、启动、断言进程与前台窗口
```

`Tools/dev/smoke_android_tv.sh` 的断言口径：

1. 设备可连接（否则提示先在电视上授权）；
2. 安装并启动后 `pidof ai.luma.android.tv` 有输出；
3. `dumpsys window` 的 `mCurrentFocus` 指向本应用；
4. `uiautomator dump` 成功时附加检查主导航文本，失败只告警不阻断（部分国产固件上 uiautomator 会偶发崩溃）。

---

## 7. 下一步

| 顺序 | 事项 | 前置 | 验收 |
| --- | --- | --- | --- |
| 1 | 图库有内容时的网格焦点与缩略图加载 | 主机配对 | 7 列网格可横向、纵向移动，焦点可见 |
| 2 | 真实遥控 OK 键与长按行为 | 现场操作 | 键值表补进 §2.7 |
| 3 | 冷启动优化（release 构建 + baseline profile） | 无 | 冷启动进入 4 秒内 |
| 4 | Media3 骨架 + 音频能力探测 + 降级链 | 无 | 起播并打印实际音频路径 |
| 5 | 打开 DV 输出，用 DV 片源验证解码 | 芝杜设置 | 确认第三方 App 能否 DV 起播 |
| 6 | 焦点系统（记忆 / 回收 / 加速滚动） | 无 | 详情返回后焦点回原卡片 |

---

## 8. 待确认清单

| 项 | 需要的信息 | 影响 |
| --- | --- | --- |
| SONY 型号 | 具体型号 | 决定 eARC 是否透传 DTS、是否上报多声道 PCM |
| 电视音频设置 | 当前数字音频输出档位 | 决定 AC3 直通是否可行 |
| DV 开关 | 芝杜设置中是否已打开杜比视界 | 决定 DV 片源测试是否有意义 |
| 真实播放能力 | 播放时 `dumpsys media.audio_flinger`（操作见 §12.5） | 决定降级链实际分支 |
| ADB 持久性 | 设备重启后再连一次 | 决定是否要写开机自启脚本 |
| 遥控键值 | `getevent` 抓取 | 决定焦点与返回逻辑 |

---

## 9. TV 端首轮体验实现

### 9.1 需求与落地

| # | 需求 | 实现 | 状态 |
| --- | --- | --- | --- |
| 1 | 进场动画 | `TvLaunch.kt`：碎光汇入光圈、叶片张开、核心亮起、文字淡入，1.7s，可点击跳过；固定暗房配色，不跟随深浅 | 已实现 |
| 2 | 打开性能极致优化 | release 构建开启 R8 + 资源压缩；启动窗口底色改为开屏色；主机数据请求移到首帧之后 | 已实现 |
| 3 | 输入框打不开键盘 | 弃用系统 IME，改为自绘 TV 键盘（字母 + 数字两套，D-pad 可操作） | 已实现 |
| 4 | 右上角「我的」像 Pad | 右侧 392dp 面板滑入，左侧内容同步收窄，不是新窗口；含主机、技能码、浏览记录、功能、外观 | 已实现 |
| 5 | 首次进场三选一 | 电视 / 在线影院 / 本地影院，卡片各自主题色、聚焦放大、选中提亮；存 `luma.tv`，之后在「我的」里切换 | 已实现 |
| 6 | 深浅 + 强调色 | 浅色 / 深色 / 跟随系统；强调色暮金、星蓝、暮紫、珊瑚、薄荷 | 已实现 |
| 7 | 记录并决定后续开发 | 本文档 §9 | 已记录 |

### 9.2 新增文件

| 文件 | 职责 |
| --- | --- |
| `TvPrefs.kt` | 功能域、外观、强调色、浏览记录的持久化，独立于手机端 `ClientPrefs` |
| `TvTheme.kt` | `TvPalette` 与 `LocalTvPalette`；深浅两套底色 + 五种强调色 |
| `TvLaunch.kt` | 冷启动开屏，单 Canvas + `Animatable`，每帧只重绘必要图层 |
| `TvOnboarding.kt` | 三选一卡片，焦点放大 + 选中提亮 + 其余退场 |
| `TvMePanel.kt` | 右侧「我的」面板，含主题、强调色、功能切换 |
| `TvApp.kt` | 根组合、顶栏焦点序、挤压布局、配对页与自绘键盘 |

### 9.3 关键决策

**为什么自绘键盘。** 系统里已启用 `com.baidu.input_baidutv/.ImeService`，`dumpsys input_method` 显示 `mShowRequested=true`、`mShowForced=true`、`mInputShown=true`，`mServedView` 也正确指向 `AndroidComposeView`，但输入法窗口始终不绘制。同一次会话里用 `adb shell input keyevent` 注入数字可以正常写入输入框，说明输入链路本身没问题，缺的是可视键盘。TV 端因此改为自绘：地址用字母键盘（含数字与 `.:-`），配对码用数字键盘，遥控方向键 + OK 输入。

**为什么开屏固定深色。** iOS 的开屏是暗房叙事，浅色主题下若跟随系统会变成白底金环，失去「光被拾起」的对比。开屏与本机主题解耦。

**为什么「我的」用挤压而非覆盖。** 与 iPad 的 392pt 详情栏同一套做法：左侧内容收窄但仍可操作，用户不会丢失上下文。顶栏在面板打开时切到紧凑档（隐藏品牌与状态文字、缩小字号与内距），避免 10 个分类溢出。

**模式切换的落点。** 三个功能域是入口语义，不虚构数据：电视对应「电视」分组、在线影院对应「电影」、本地影院对应「首页」。真实片库与直播源接入后再填内容。

### 9.4 性能数据

| 构建 | 冷启动 `TotalTime` | 包体 |
| --- | --- | --- |
| debug | 8722 ms | — |
| release（R8 + shrinkResources） | **494 ms / 445 ms**（两次） | **1.0 MB** |

release 使用 debug 签名仅便于本地真机安装验证，正式分发前需替换为发布签名。

### 9.5 已验证交互

| 用例 | 结果 |
| --- | --- |
| 冷启动开屏 | 暗房底、光圈、碎光、文字依次出现，1 秒时可见文字淡入 |
| 首次进场 | 三张卡片横排，聚焦放大 1.055，选中放大 1.10，其余降到 28% |
| 选中「在线影院」 | 进入主页，默认落在「电影」分组 |
| 打开「我的」 | 右侧 392dp 面板滑入，左侧顶栏切紧凑档，焦点进入面板第一项 |
| 深色切换 | 立即变为暗房配色，选择持久化 |
| 强调色切换 | 暮金 → 薄荷，主界面按钮与图标同步变色 |
| 强调色行焦点 | 左右在 5 个色点内移动，不再跳到关闭按钮 |
| 配对页键盘 | 地址聚焦自动出字母键盘，输入 `12w` 正常 |
| 字段切换 | 「完成」后进入配对码，键盘切为数字，输入 6 位后「连接」变为可用 |
| 返回键 | 面板 → 配对页 → 主界面 → 二次确认退出，逐层正确 |

### 9.6 未做与下一步

| 事项 | 说明 |
| --- | --- |
| 电视模块真实内容 | 直播源接入已在 §10 完成，回看依赖源的 catchup 模板与 EPG |
| 模式专属首页 | 三个功能域的主页目前共用 10 个分类，后续按模式裁剪 |
| 面板滚动提示 | 内容超出屏幕时可滚动，但没有滚动指示条 |
| 开屏与首帧衔接 | release 已很快，debug 下开屏会被主线程初始化拖慢 |
| 焦点记忆 | 从面板或配对页返回后焦点回到首屏，未恢复到原元素 |

---

## 10. 电视直播模块（v1.4）

### 10.1 目标与形态

进入「电视」即全屏直播，不再经过二级页面：顶栏让位给画面，遥控器上所有键都服务于「看」和「换」。

| 场景 | 键位 | 行为 |
| --- | --- | --- |
| 直播中 | 上 / 下 | 上一个 / 下一个频道（循环），控制条自动浮出 6.5s |
| 直播中 | 数字键 0–9 | 1.6s 内累积输入，直选第 N 台，顶部浮出「换台 N」 |
| 直播中 | OK | 呼出控制条（暂停 / 音量 / 频道 / 画面 / 节目单） |
| 直播中 | 返回 | 先收起控制条；再按退出直播，回到主界面「首页」 |
| 控制条 | 左 / 右 | 在按钮间移动；任何按键都重置自动收起计时 |
| 频道抽屉 | 上 / 下 / OK / 左右或返回 | 移动光标 / 切台 / 收起 |
| 节目单 | 上 / 下 / OK | 选节目 / 已播节目回看；顶部再按上或返回关闭 |
| 回看中 | 左 / 右 | ±10s；控制条出现「回到直播」 |

直播与点播用两套键位：`isLive=true` 时左右不抢（留给控制条导航），`false` 时左右直接 ±10s。

### 10.2 代码结构

| 文件 | 职责 |
| --- | --- |
| `tv/TvLive.kt` | 直播业务：加载源 → 自动播第一台 → 换台 / 直选 / 抽屉 / 节目单 / 回看 |
| `tv/TvPlayer.kt` | 播放层 `TvPlayerSurface`：ExoPlayer + 自绘控制条 + 画面比例 |
| `tv/TvApp.kt` | `tvOpen` 全屏分支；顶栏「电视」项直接进直播 |
| `res/xml/network_security_config.xml` | 放开用户 CA 与明文（原因见 10.5） |

复用的 core 能力（零改动）：`IPTVClient.channels/merge/epg`、`XMLParser`、`TVChannelInfo`、`EPGProgram/EPGData`、`HostSourcesPayload.television`。

播放器：Media3 1.5.1，`.m3u8` 或直播走 `HlsMediaSource`，其余走 `ProgressiveMediaSource`；`DefaultHttpDataSource` 注入源的 headers、允许跨协议重定向、连接 8s / 读 12s。

### 10.3 真机验证结果（Z9X 192.168.0.91）

| 项 | 结果 |
| --- | --- |
| 进入「电视」即播 | ✅ 首帧后控制条自动浮出，6.5s 收起 |
| 上下换台 | ✅ 标题与节目名同步更新 |
| 数字键直选 | ✅ 按 4 直接跳到第 4 台 |
| 频道抽屉 | ✅ 光标跟随、当前台高亮、OK 切台、收起后焦点回到播放层 |
| 节目单 | ✅ 当前节目高亮「直播中」，时间轴 30 分钟一档 |
| 回看 | ✅ 选已播节目进入 `回看 · 第 N 档`，进度条可 ±10s，可「回到直播」 |
| 画面比例 | ✅ 适应 / 铺满 / 拉伸 三档循环，实测 2.39:1 与 4:3 片源都正常 |
| 退出直播 | ✅ 返回回到主界面，进程存活无崩溃 |
| HLS + 4K 切片 | ✅ 单码率与多码率 master 均可播 |

### 10.4 这一轮修掉的坑

| 现象 | 根因 | 处理 |
| --- | --- | --- |
| 控制条收起后遥控全失效 | `focusManager.clearFocus()` 让 Compose 没有任何焦点节点，按键事件无处可去 | 播放层根节点自己 `focusable()`，收起时把焦点交给它 |
| 上层弹层关掉后按键失灵 | 弹层卸载后焦点悬空 | 用 `inputEnabled` 驱动重新抢焦点，并在弹层打开时自动收起控制条 |
| 切台后仍显示上一台的「播放失败」 | `error` 状态没随 URL 变化重置 | URL 变化时清 error / buffering / 进度 |
| 退出直播直接退出 App 并崩溃 | `contentFocus.requestFocus()` 在 shell 未挂载时抛出 `IllegalStateException` | 去掉这次请求，交给顶栏重组合时自己取焦点 |
| 退出直播这一下算进「再按两次退出」 | 同一次返回同时被播放层和 shell 消费 | 退出时把 `lastBackAt` 归零 |
| LazyColumn 里的频道项拿不到焦点请求 | 未组合的 item 没有挂载 FocusRequester | 抽屉与节目单改成自管光标 + 手动滚动，焦点在容器上 |

### 10.5 设备侧限制：系统 CA 太旧

Z9X 固件是 2019 年的，`/system/etc/security/cacerts` 只有 **137** 个根证书。实测：

| 源 | 结果 |
| --- | --- |
| `https://test-streams.mux.dev/...` | ❌ `Unacceptable certificate: Certainly Intermediate R1` |
| `https://devstreaming-cdn.apple.com/...` | ❌ `Unacceptable certificate: Apple Public Server RSA CA 11 - G1` |
| `https://d2zihajmogu5jn.cloudfront.net/...` | ❌ 握手失败（新根缺失） |
| `http://playertest.longtailvideo.com/...` | ✅ |
| `http://devimages.apple.com/...` | ✅ |
| `http://sample.vodobox.net/...` | ✅ |

处理：新增 `network_security_config.xml`，在系统根之外放开**用户证书**与明文。已装新 CA 的设备可直接用；没装的仍会失败，这是设备固件层面的限制，不是播放器问题。**结论：做国内直播源时优先 HTTP，或用老根证书的 CDN；要支持新根 HTTPS，需要在设备侧补 CA。**

### 10.6 演示源

未接入主机直播源时，`TvLive` 用内置 4 条公开测试流跑通全链路（全部为 HTTP，避开 10.5 的证书问题），并生成一份 30 分钟一档的假节目单，用来验证节目单 / 回看交互。主机配对且 `/v1/sources` 有 `television` 后自动改用真实源，右上角「演示源」角标消失。

---

## 11. 在线影院与本地影院（v1.5）

### 11.1 在线影院：书架骨架

按 Mac / iOS 的「横向片单 + 2:3 海报」形态先把版式立住，数据留空：

| 项 | 现状 |
| --- | --- |
| 书架行 | 多源精选 / 专属推荐 / 最近热播，每行 8 个海报位，横向可滚 |
| 海报 | 104dp 宽、2:3，圆角 10dp + 1dp 描边，占位用低透明度胶片图标 |
| 头部 | 分类名 + 一句状态说明；未配对时提示「未连接主机 · 连上后自动填满封面与片单」 |
| 焦点 | 顶栏「下」键落到第一行（`contentFocus` 复用），保证顶栏→内容焦点链不断 |
| 视觉校验 | 1080p 下三行完整落在首屏，无裁切 |

数据接入点：`TvCinemaShelf.kt` 里的 `SHELVES` 换成真实片单即可，卡片替换成海报 + 标题 + 评分，不需要改布局。

### 11.2 本地影院：SMB 只读片库

`TvMode.Local` 时内容区换成 `TvLocal`，两条路径：

**A. 首次进入 → 连接页**

| 控件 | 行为 |
| --- | --- |
| 扫描局域网 | 并发扫本机所在 /24 网段的 445 端口（350ms 超时），实测 2s 内扫到 2 台 |
| 主机 / 共享名 / 用户名 / 密码 | 四项都是自绘键盘输入，OK 打开、返回关闭；地址支持 `192.168.1.20` 这类裸 IP |
| 连接并保存 | 真连一次根目录，成功才落盘到 `TvPrefs`，失败在页面内显示原因 |
| 凭据存放 | App 私有 `SharedPreferences`（`luma.tv`），明文，仅局域网 NAS 用途 |

**B. 连上之后 → 浏览页**

| 项 | 行为 |
| --- | --- |
| 列表 | 文件夹在前、文件在后，显示大小；方向键移动光标，OK 进目录或起播 |
| 返回 | 上一级目录；回到根目录后再返回交给主界面 |
| 右方向键 | 回到连接页换共享 / 改凭据 |
| 播放 | `TvPlayerSurface` + 自研 `SmbDataSource`：按 DataSpec 的 offset 直接随机读 SMB，不落地、不建本地代理端口 |
| 支持格式 | mp4 / mkv / avi / ts / m2ts / mov / wmv / flv / webm / m4v / mpg / mpeg / rmvb |

### 11.3 这一轮修掉的坑

| 现象 | 根因 | 处理 |
| --- | --- | --- |
| 本地影院页一按键就崩 `FocusRequester is not initialized` | 顶栏「下」键指向的 `contentFocus` 在内容区没有挂载点 | 把 `contentFocus` 传给 `TvLocal` 作为列表焦点；顶栏所有 `requestFocus` 加上保护 |
| 电影分类在未配对时只剩「配对」空态 | `when` 里 `!paired` 排在内容分支前 | 电影类分类优先渲染书架，配对状态降级成头部提示 |
| 自绘键盘打开后返回键直接退出 App | 键盘没有返回处理 | 连接页加 `BackHandler(enabled = keyboard != null)` |
| 书架三行被裁掉 | 海报尺寸与行距超出 1080p 可用高度 | 收窄到 104dp、行距 10dp，实测首屏完整 |

### 11.4 还没验证的部分

SMB 的**浏览与播放**链路需要真实账号才能跑通。当前已在真机验证：局域网扫描、四项输入、自绘键盘、连接失败的错误提示与状态恢复。填入一台可用的 NAS 账号后即可验证列表与播放。

---

## 12. v1.6：根证书、三步向导与音效（2026-12-05）

### 12.1 补齐 77 张根证书

| 项 | 内容 |
| --- | --- |
| 问题 | 设备 `/system/etc/security/cacerts` 只有 137 张，新根签发的直播源一律 `Unacceptable certificate` |
| 取差集 | macOS 根证书库 + `/etc/ssl/cert.pem` 共 274 张，去重后 184 张（按 `subject_hash_old`），与设备比对差 77 张 |
| 落地 | 77 张证书按 `ca_<subject_hash_old>.pem` 放进 `tv/src/main/res/raw/`，共 308KB |
| 引用 | `network_security_config.xml` 的 `trust-anchors` 里逐条 `<certificates src="@raw/ca_xxx" />`，`aapt2 dump` 确认 77 个资源引用全部生效 |

**仍然握手失败的那个坑**：证书补完、引用确认无误后，同一个 URL 依旧报 `Unacceptable certificate`。真因是**设备系统时间停在 2018-04-09**（`settings get global auto_time` = 0，时间同步从没开过），2020 年后的根证书全部被判定「尚未生效」。

```sh
adb shell date 120510302026.00          # 先手动对时
adb shell settings put global auto_time 1
```

对时后同一 URL 立刻 `200`。这件事排在所有网络问题排查的第一位：**先看设备时间**。

### 12.2 接入第一个测试源

- 源文件 `StreamSource/Luma-网络电视.json` 复制为 `tv/src/main/assets/luma_tv.json`。
- `TvBundledSources.kt` 解析 `items[]` 为 `HostTVPlaylist`，字段与主机端一致（id/name/url/region/epgURLString/inlinePlaylist/isPreferred）。
- 8 条源里第 1 条携带 349 个频道的 inline 清单（71KB），其余 7 条是远端 URL；电视端这轮只用 inline 那条，避免首屏依赖公网。
- `TvLive.load()` 的优先级：**主机下发的源 → 内置源 → 演示源**。
- 节目单 5.7MB，开局不拉：`ensureEpg()` 在第一次打开节目单时才请求，配合 `largeHeap`。之前开局拉 EPG 会让进程被系统直接杀掉（`has died: fore TOP`，无 FATAL）。
- 实测：进入电视模块自动起播 CCTV-1，右上角角标显示完整源名。

已知源问题：清单里 CCTV-1 第一条（`liveplay-srs.voc.com.cn/hls/tv/134_180adf.m3u8`）现在实际播出的是「花垣综合」，是源方频道映射漂移，不是播放器选错 URL（标题与 URL 取自同一个 channel 对象）。后续靠「线路」切换绕过。

### 12.3 三步欢迎向导

顺序按「先设置、再连接、最后选入口」：

| 步 | 内容 | 交互 |
| --- | --- | --- |
| 1 眼感 | 主题（浅色 / 深色 / 跟随系统）+ 5 个强调色 | 即时生效，改完全界面换色 |
| 2 连接 | 技能码占位卡片（说明可稍后补） | 只有「稍后设置」一个按钮 |
| 3 入口 | 电视 / 在线影院 / 本地影院三张卡 | 错峰入场动画 + 选中放大 + 520ms 后进入 |

动画与焦点：

- 步骤切换用 `AnimatedContent`：横向滑动 + 淡入淡出（320/260ms）。
- 三张卡入场用 `Animatable` 错峰 0/110/220ms，位移 46px、缩放 0.94→1、透明度 0→1。
- 每步的焦点链全部显式 `requestFocus()`：主题 chips ↔ 强调色点 ↔ 下一步。

**本轮修掉的误确认**：在第 2 步按 OK 切到第 3 步时，同一次按键的「松键」事件会落到新步骤已获焦的卡片上，直接把「电视」选中并进入。修法是每步入场 280ms 的 `rememberArmed()` 空窗，期间忽略确认。

### 12.4 音效与 5.1 上混

| 模式 | key | 行为 |
| --- | --- | --- |
| 原声 | native | 不挂处理器，多声道直通 |
| 转 5.1 | up51 | 立体声矩阵上混到 6 声道 |
| 对白增强 | dialogue | 同上并把中置抬高，环绕收一点 |

- `SurroundUpmixProcessor`（`BaseAudioProcessor`）：只接管 16bit / 双声道；`L'=L*0.86`、`R'=R*0.86`、`C=(L+R)/2*gain`、`LFE=一阶低通*0.55`、`SL=(L-R)*gain`、`SR=(R-L)*gain`。
- `TvRenderersFactory` 覆写 `buildAudioSink`：非原声时用 `DefaultAudioSink.Builder.setAudioProcessors(...)`。因为换 `AudioSink` 必须换播放器，切模式会重建 player 并重连一次流。
- 入口有两个：播放控制条「音效」右侧面板（含片源音轨列表，可切音轨），以及「我的 → 声音」（持久化到 `luma.tv.xml` 的 `sound`）。
- 面板里写明前提：**盒子必须用 HDMI 输出多声道 PCM**（芝杜：设置 → 音频 → HDMI 输出），否则功放不会亮 5.1。

真机数据（Z9X）：

```
# 我们的 AudioTrack：6 声道、44100、持续写入、0 underrun
T Name Active Client ... Format Chn mask  SRate
1    yes    7454      ... 00000001 0000003F  44100

# 但平台只有一条混音线程，仍是立体声
Output thread AudioOut_D, type 0 (MIXER)
  Sample rate: 48000 Hz
  Channel mask: 0x00000003 (front-left, front-right)
```

即：**上混链路本身是通的**（6ch 轨确实建立并跑满），但 AudioFlinger 把它 downmix 回了立体声。`audio_policy` 里 HDMI 设备是声明了 `0x003f / 0x063f` 的，说明能力在，差的是设备侧输出配置（`persist.zidoo.hdmi.audio.mode=1`）。下一步两条路：

1. 用户侧把芝杜 HDMI 输出改成多声道 PCM / 源码，再看 `dumpsys media.audio_flinger` 的线程 mask 是否变 6/8 声道（操作见 §12.5）；
2. 应用侧后续加「声道测试」（逐声道粉噪）与「音量归一 / 夜间模式」，把可感知的东西做出来。

### 12.5 验证：芝杜 HDMI 多声道 PCM / 源码输出（待真机执行）

目标：分清「平台 downmix」到底是设备侧输出配置造成，还是 App 上混链路本身没通。三种观察结果分别对应三条结论：

| 观察到的输出线程 | 结论 |
| --- | --- |
| `type 0 (MIXER)` + `Channel mask 0x3f / 0x63f` + `Channel count 6 / 8` | 多声道 PCM 已打通，5.1 上混能直接听到 |
| `type 1 (DIRECT)` + `HAL format` 为 encoded（AC3 / EAC3，常见 `0x09000000` / `0x0A000000`，以设备实际输出为准）+ `flags` 带 DIRECT | 源码直通已建立。此时 `Channel count` 通常仍是 2（IEC61937 封装），**不能按 mask 判定** |
| 仍是 `Channel mask 0x3` / `Channel count 2` | 设备侧还在 downmix，继续查芝杜与电视设置，不要先改 App |

**源码透传 ≠ 多声道 PCM，两条路不能混用判据。** 透传只对 encoded 码流（AC3 / EAC3 / DTS）生效；听感里「转 5.1」输出的是 6ch **PCM**，在「源码透传」档位下仍然走 PCM 混音，被压回 2ch 属正常，此时看 mask 没有意义。

- 验证透传：播带 AC3 / EAC3 音轨的本地片源（本地影院 SMB），播放中抓 dump，看是否出现 `type 1 (DIRECT)` + encoded `HAL format`，同时看功放是否点亮 Dolby Digital / DTS。
- 验证多声道 PCM：档位必须选「多声道 PCM」（不是源码 / 透传），再用听感样本，看 mask 是否 `0x3f / 0x63f`。
- 若 PCM 档下仍是 `0x3`，大概率是电视 EDID 只上报 2ch LPCM，PCM 路走不通：回到 §4.2 的「2.0 PCM + 功放上混」，或让 App 侧直接输出 EAC3 码流。

前置：ADB 可用（§5.1）；电视 eARC 开、数字音频输出「自动」（§4.4）；先记下改动前的属性值，便于回滚。

**步骤**

1. 改芝杜输出：主界面 → 设置 → 音频（部分固件叫「声音」或「播放设置」）→ HDMI 输出，从当前档位切到 **多声道 PCM** 或 **源码 / 透传**。记下菜单原文名称，后面回填记录表。
2. 用属性对照档位：

   ```sh
   ADB=/usr/local/share/android-commandlinetools/platform-tools/adb
   $ADB shell 'getprop | grep -i zidoo.hdmi'
   $ADB shell getprop persist.zidoo.hdmi.audio.mode
   ```

   重点看 `persist.zidoo.hdmi.audio.mode` / `persist.zidoo.hdmi.24bit` 是否随档位变化。**值不变不代表没生效**，这几支属性不一定覆盖所有档位，以菜单显示为准；反过来，属性变了也要靠第 4 步的线程输出确认。
3. 让 App 持续输出 6 声道：Luma TV →「我的 → 听感」选「转 5.1」或「对白增强」，或直接播原生 5.1 片源。**必须在出声时抓 dumpsys**——静默时线程会 `Standby: yes`，甚至整条 HDMI 输出线程都不存在。
4. 抓改动前后两份，并只看关键行：

   ```sh
   $ADB connect 192.168.0.91:5555
   $ADB shell 'dumpsys media.audio_flinger' > /tmp/af_before.txt   # 改设置前，播放中
   $ADB shell 'dumpsys media.audio_flinger' > /tmp/af_after.txt    # 改设置后，播放中
   $ADB shell 'dumpsys media.audio_flinger | grep -nE "Output thread|type [0-9]|HAL format|Channel count|Channel mask|flags|Standby"'
   $ADB shell 'dumpsys media.audio_flinger | grep -nE "^ *[0-9]+ +yes"'   # 我们那条 6ch AudioTrack
   ```

   判读顺序：线程 `type`（0 MIXER / 1 DIRECT）→ `HAL format`（`0x1` 是 PCM_16_BIT，encoded 才会是 AC3/EAC3 段）→ `Channel count` 与 `Channel mask` → `flags`（PRIMARY / DIRECT / OFFLOAD）。
5. 交叉核对 HDMI 当前被识别成什么 sink：

   ```sh
   $ADB shell 'dumpsys media.audio_policy | grep -iE "hdmi|encoded|dynamic|channel" | head -n 60'
   $ADB shell 'dumpsys audio | grep -iE "hdmi|device" | head -n 40'
   ```
6. 每改一次档位都按「停播 → 改设置 → 重进播放」走一遍，切完等 1–2 秒再抓：HDMI 输出线程是随输出动态建立的，切换瞬间抓到的是旧线程。

**记录表（真机执行后回填）**

| 芝杜档位（菜单原文） | `audio.mode` | 线程 type | HAL format | Channel count | Channel mask | 功放实际表现 |
| --- | --- | --- | --- | --- | --- | --- |
| 自动（2026-12-06 实测） | 1 | 0 MIXER | 0x1 PCM_16_BIT | 2 | 0x3 | 无多声道，功放没亮 5.1 |

**2026-12-06 实测记录（自动档）**

- 6ch AudioTrack 确实在跑：`mask 0x3F / 44100`，但同一时刻 `AudioOut_D` 仍是 `PCM_16 / 2ch / 0x3`。
- ALSA 侧同样只有立体声：`/proc/asound/card0/pcm0p/sub0/hw_params` → `S16_LE / channels 2 / 48000`。
- `stop audioserver && start audioserver` 后重放样本，结果不变，排除「旧输出线程残留」。
- 同一时刻电视 EDID（`/sys/devices/platform/9800d000.hdmitx/raw_edid`）的 SAD：LPCM 6ch、AC3 6ch、DTS 6ch、EAC3 8ch、MLP(TrueHD) 8ch；`dumpsys media.audio_policy` 里 HDMI 的 PCM profile 也写了 `0x3/0x3f`。
- 结论：**电视支持 6ch LPCM，卡在盒子这一侧**——自动档下 Realtek HAL 仍以 2ch 打开 PCM。下一步要么在芝杜菜单里找到显式的「多声道 PCM」档再试，要么只走源码（片源带 AC3/EAC3 时透传，或 App 侧编码成 EAC3），不要再在 App 侧加 PCM 5.1 的期待。

**若仍停 0x3**，按这个顺序排查：电视数字音频输出被改成 PCM、eARC 回落成 ARC、芝杜开了「音频降混 / 夜间模式 / 动态范围压缩」、听感停在「原声」（原声不产生 6 声道）。四项都排除后仍是 2 声道，再回到 §12.4 第 2 条做 App 侧声道测试。

### 12.6 本轮文件

| 文件 | 变更 |
| --- | --- |
| `res/raw/ca_*.pem`（77 个） | 新增缺失根证书 |
| `res/xml/network_security_config.xml` | 逐条内联 77 个 trust-anchor |
| `assets/luma_tv.json` | 用户给的测试源 |
| `TvBundledSources.kt` | 新增，解析内置源 |
| `TvLive.kt` | 源三级回落、EPG 懒加载、角标显示源名 |
| `TvOnboarding.kt` | 重写为三步向导 + 卡片错峰入场 + 280ms 防误确认 |
| `TvAudio.kt` | 新增，音效模式、5.1 上混处理器、渲染工厂、音效面板 |
| `TvPlayer.kt` | 音效入口、音轨列表与切换、模式切换重建播放器 |
| `TvMePanel.kt` / `TvApp.kt` | 「我的」新增「声音」分区，状态与预置同步 |
| `TvPrefs.kt` | 新增 `onboarded`、`sound` |
| `AndroidManifest.xml` | `largeHeap` |

---

## 13. v1.7：节目单、遥控键位、全新导览与窗口排布（2026-12-05）

### 13.1 节目单：缓存 + 自动拉 + 定时更新 + 手动刷新

`TvEpg.kt` 新增 `TvEpgCache`，把每一份 XMLTV 源落成 App 私有目录：

```
files/epg/feed_<sha1(前16位)>.xml.gz   # 原始 XML 的 gzip
files/epg/meta.json                    # 每个源的 lastSync / url / 上次成功时间
```

- **解析必须流式**：`android.util.Xml.newPullParser()`，边读边丢。Z9X 只有 2GB 内存，
  5.7MB 的 e.xml 用正则 `findAll` 会产生大量中间字符串，实测会把进程直接拖死（无 FATAL）。
- **只留有用的节目**：`Filter` 同时限制频道（本机频道表）与时间窗（-24h ~ +72h）。
  36122 条节目进、约 4800 条留下，内存从数百 MB 降到几 MB。
- **刷新节奏**：
  - 进电视先 `loadCached()` 铺磁盘缓存，打开即有节目单；
  - 缓存缺失或超过 `epgRefreshHours`（默认 6 小时，可在 1–48 之间调）时，首屏出画面后延迟 6 秒后台刷新；
  - `LaunchedEffect` 每 30 分钟巡检一次，过期才拉，不反复下载；
  - 节目单面板内 **菜单键（MENU）强制刷新**，状态行显示「N 档 · 更新于 HH:mm · 每 6 小时自动更新」。
- 已播完的节目在源提供 `catchup-source` 时可直接回看，未播的按 OK 记「预约」，面板里带「直播中 / 预约 / 已预约」角标。

**这一轮修掉的两个真机 bug**

| 现象 | 根因 | 修法 |
| --- | --- | --- |
| 面板显示「暂无节目单」，但缓存里有 11551 档 | `refresh()` 把下载字节 `save()` 成 gzip，随后又用 `fileFor(...).inputStream()` 当 XML 解析，读到的是 gzip 头，解析必失败 | 改为直接解析内存里的原始 `bytes`；gzip 只用于落盘缓存 |
| 打开节目单即崩溃 `Key "CCTV1|…" was already used` | 同一份 XML 里存在重复的「同频道 + 同开播时间」节目，`LazyColumn` 的 key 冲突 | `parseFeed` 末尾 `distinctBy { it.id }`；`merge()` 对单份 feed 也去重 |

**频道 ID 归一化（关键）**

EPG 用 `CCTV5`，直播源的 `tvg-id` 是 `CCTV-5`，只差一根横线就会把整个央视的节目单丢掉。
`core/M3U.kt` 新增 `epgKey()` / `epgLoose()`：

- `epgKey`：去掉 `-`、空格、点等分隔符并转小写，保留字母数字与 `+`（区分 `CCTV5` 与 `CCTV5+`）；
- `epgLoose`：只允许「频道名是前缀、余下全是中文」的宽松匹配（`CCTV5体育` → `CCTV5`），
  避免 `CCTV5+` 误配到 `CCTV-5`；
- `EPGData.programsFor()` 与 `TvEpgCache.Filter` 都走同一套归一化，Android TV 与手机端同时受益。

### 13.2 遥控器播放键位

`TvPlayer` 的 `onPreviewKeyEvent` 先于 `focusable()` 处理，直播与点播分开：

| 按键 | keyCode | 直播 | 点播 |
| --- | --- | --- | --- |
| CH- / CH+ | 166/87、167/88 | 上一台 / 下一台 | — |
| 播放暂停 | 85 / 126 / 127 | 暂停/继续 | 同左 |
| 停止 | 86 | 呼出控制条 | 回到直播 |
| INFO / GUIDE | 165 / 172 | 节目单 | 节目单 |
| MENU | 82 | 我的（右侧挤入，不中断播放） | 同左 |
| 音效 | 175 | 音效面板 | 同左 |
| 录制 | 130 | 录制占位 | — |
| 快退 / 快进 | 89 / 90 | — | ±10s |
| 语音 | 84 / 219 / 231 | Toast「语音助手稍后接入」 | 同左 |
| 数字键 | 7–16 | 直接输入频道号换台 | — |

控制条在直播时额外提供「上一台 / 下一台」，末尾固定「录制」「设置」两个入口。

### 13.3 欢迎导览：满屏、居中、可重来

`TvOnboarding.kt` 整体重写，仍是三步（眼感 → 主机 → 入口），但形态从「一块设置」变成整屏叙事：

- **极光背景**：三团径向渐变分别以 26s 往返漂移，叠 80px 细网格，随强调色变化；
- **12 档强调色与 Mac 一一对应**：系统、星蓝、靛蓝、暮紫、桃粉、落日、暮金、松绿、薄荷、青碧、石墨、自定义；
  「自定义」按一次选中、再按一次在 6 个精调色相里轮换；
- **窗口排布形象化**：顶栏 / 侧栏 / 沉浸三张 148×84 的线框图，直接用方块画出顶栏、左侧竖排、满屏网格；
- **入口页文案重写**：
  - 电视：「央视、卫视、港澳台与地方台，打开就是画面。节目单自动订阅，7 天回看，到点预约录制。」标签：直播 / 回看 / 预约录制；
  - 在线影院：「把全网电影、剧集、综艺、动漫聚到一页。豆瓣高分、多源热榜，想看什么直接搜。」标签：聚合 / 追剧 / 高分；
  - 本地影院：「NAS、SMB、WebDAV，加上百度 / 阿里 / 夸克 / 115 网盘，合成一座私人影院。」标签：杜比视界 / HDR10+ / 源码直通；
- **入场动画**：三张卡按 0 / 110 / 220ms 错峰，位移 44px、缩放 .95→1，配发光边框；
- **动画吸睛但不误触**：每步入场 280ms 内忽略确认（`rememberArmed`），焦点用 `FocusOnEnter(requester, 140~220ms)`
  在 `AnimatedContent` 挂载后延后再请求，解决过「刚启动白屏/焦点丢失」。
- 导览结束后「我的」里保留「重新走一遍设置引导」，外观、主机、入口都能重选。

### 13.4 主机与技能码融合：局域网自动发现 + 免验证码

`TvHostLink.kt` 新增 `TvHostLinkState`，欢迎页与「我的」共用同一份状态：

1. `HostDiscovery`（NSD/mDNS）扫局域网，回调 `onHosts`；
2. 发现第一台可用主机就**自动发起 `requestPair`**，不需要用户填地址；
3. 电视上显示主机给的 6 位确认码，Mac 端点「允许」即完成；
4. 轮询 `pairStatus`（1.2s）拿到 `APPROVED` 后 `session.adopt(...)` 落地令牌；
5. 卡片用 `AnimatedContent` 在「已连接 / 请求中 / 扫描中」三态间切换，扫描态画两圈呼吸雷达。

「技能码」退化成兜底入口（手动输地址 + 6 位码），不再是必经步骤。

### 13.5 「我的」面板：具象化、拟物化

`TvMePanel.kt` 重写为分区卡片：主机 / 我的 / 功能 / 声音 / 画质 / 外观 / 强调色 / 窗口排布 / 节目单 / 引导。

- 卡片浅色投 6dp 阴影，深色靠描边；
- 选中项左侧 3dp 内嵌凹槽色条 + 右侧 ✓，模拟实体开关指示灯；
- 外观与排布都用小窗线框预览，选哪个一眼能看出差别；
- 电视直播时按 MENU 直接打开，面板从右侧挤入，左侧画面继续播放。

### 13.6 三种窗口排布（真机截图确认）

| 排布 | 形态 | 真机结果 |
| --- | --- | --- |
| 顶栏 | 品牌 + 分类横排在顶部，内容满宽 | 正常，分类 10 项可横向走焦点 |
| 侧栏 | 左侧竖排（拾光 / 首页 / 电影 / … / 图库，底部头像） | 正常，内容区更宽 |
| 沉浸 | 平时无 chrome，按上键呼出顶栏覆盖，6 秒自动收 | 正常，呼出/收起不挤压内容 |

### 13.7 性能与已知问题

- **debug 冷启动约 10.5s**（`Displayed +10596ms`），期间主线程 CPU 100%，是类加载 + Compose debug 组合的锅；
  v1.3 曾测得 release 冷启动 445ms。要改善需出 release / 加 baseline profile，暂不在本轮范围。
- 未配置 release 前，冷启动的 10s 里系统显示的是 `Theme.LumaTv` 的品牌底色（`tv_launch_bg`），不是纯黑闪屏。
- 在线影院仍是 UI 骨架（「待接入 1..8」占位），按约定只做书架与版式；
- 画质三档（原画 / 影院 / 鲜艳）只落存储与文案，调色引擎下一版接入；
- 5.1 上混仍受平台 AudioFlinger downmix 限制，需要盒子侧把 HDMI 音频设为多声道 PCM。

### 13.8 本轮文件

| 文件 | 变更 |
| --- | --- |
| `TvEpg.kt` | 新增。节目单 gzip 缓存、流式解析、频道/时间窗过滤、自动与手动刷新 |
| `TvHostLink.kt` | 新增。局域网自动发现、自动申请配对、三态主机卡、助手占位卡 |
| `TvOnboarding.kt` | 重写。满屏极光导览、12 强调色、三排布线框、入口文案与错峰入场 |
| `TvMePanel.kt` | 重写。分区拟物面板、外观/排布预览、重新走引导 |
| `TvApp.kt` | 三种排布、直播内设置面板、导览重放、语音键提示 |
| `TvLive.kt` | 接入 EPG 缓存与刷新、预约角标、首屏只吃 inline 清单、加载超时兜底 |
| `TvPlayer.kt` | 遥控器全键位、上一台/下一台、录制与设置入口 |
| `TvPrefs.kt` | 12 档强调色、3 种排布、画质、EPG 周期、旧 key 迁移 |
| `TvTheme.kt` | 12 档强调色深/浅两套取值、自定义色、浅色默认 |
| `core/M3U.kt` | `epgKey` / `epgLoose` 归一化匹配，`programsFor` 重写 |
| `AndroidManifest.xml` | 新增 `ACCESS_NETWORK_STATE`、`ACCESS_WIFI_STATE` |

---

## 14. v1.8：五段引导与「我的」同构、节目单分组、正在播放条（2026-12-05）

这一轮把「设置」和「引导」收成同一套骨架：眼感 / 观感 / 听感 / 主机·智能与接入 / 入口。

### 14.1 五段式引导（TvOnboarding.kt）

旧版三步（眼感 → 技能码 → 三选一）里「技能码」被误读成「连设备」，与真实用途（导入电视台 / 在线影院资源）不符，本轮按用户口径重排：

| 步骤 | 内容 | 形态 |
| --- | --- | --- |
| 眼感 | 深浅 + 12 档强调色 + 三种窗口排布 | 排布预览从 148×84 放大到 **210×120**，直接画出顶栏、左侧竖排、满屏网格，选哪个一眼可辨 |
| 观感 | 原画 / 影院 / 鲜艳 | 三张 300dp 宽画面卡，灰度蓝、深蓝压暗 + 上下黑边、橙粉光斑 |
| 听感 | 标准 / 影院 / 夜间 | 左侧三档 420dp 声音卡，右侧 **430×300 俯视客厅图**：屏、C、L、R、LFE、RL、RR 七个位置，选中时逐点亮起 + 中心呼吸光圈 |
| 主机·接入 | 局域网主机 + 技能码 | 沿用 v1.7 的自动发现 / 自动配对三态卡；技能码退为兜底入口 |
| 入口 | 电视台 / 在线影院 / 本地影院 | 三卡；已连主机时额外提示「入口里会多一个『主机图库』」 |

- 技能码定位改写：**导入电视台 / 在线影院资源**，不再出现在引导的必经路径上；
- 文案「共 12 档，和 Mac 的强调色一一对应」删除，改为「选中即生效，之后在『我的 → 眼感』里也能改」；
- 整屏左右留白 64dp → **40dp**，内容更宽；
- 引导结束后进入**真正的入场动画**（`launching = true`），落进上次的入口；每个入口之后还会自查是否有资源，没有才进各自的资源导入页；
- 步骤切换加 700ms 节流（`lastStepAt` / `advance()`），解决 `AnimatedContent` 交接期同一次 OK 被两步同时接住导致「观感」被跳过；
- 每一段都可以「稍后设置」，AI 助手不再单独占一步。

### 14.2 「我的」：六卡横排 + 二级页（TvMePanel.kt）

`TvMePanel.kt` 完全重写（约 1140 行），结构与引导一一对应：

- 首页 `MeHome` 六张卡按 `chunked(3)` 排两行：**眼感 / 观感 / 听感 / 主机·智能与接入 / 入口 / 遥控器快捷键**；
- 点进去是二级页，`AnimatedContent` 左右 1/4 滑入滑出，`BackHandler` 在二级页回首页、在首页才关闭面板；
- 面板宽 408dp → **620dp**，从右侧挤入，左侧画面继续播放；
- **历史播放不进「我的」**（按用户要求移出设置）；
- 底部说明：「引导里出现过的每一项，都能在这里改；历史播放不放在设置里。」

二级页：

| 页面 | 内容 |
| --- | --- |
| 眼感 | 深浅、12 档强调色、三种窗口排布（带真实小窗预览） |
| 观感 | 画质三档 |
| 听感 | 轻声也听得清 / 响度均衡 / 低音增强·环绕宽度 / 夜间模式 四个开关（当前只落 `TvPrefs`） |
| 主机·智能与接入 | 主机连接与断开、技能码、AI 助手 |
| 入口 | 四个常待入口的开关 |
| 遥控器快捷键 | 16 个键位卡两列排布，按一下遥控器对应卡亮起（`onPreviewKeyEvent` 取 `nativeKeyCode`，`animateColorAsState`）；底部提示将来支持长按 OK 改动作 |

### 14.3 节目单分组（core/TVGuideTaxonomy.kt）

新增 17 个分组：全部 / 央视 / 卫视 / 地方 / 港澳 / 台湾 / 日本 / 韩国 / 美国 / 海外 / 新闻 / 体育 / 电影 / 少儿 / 纪实 / 音乐 / 其他。

- 一个频道可同属多组（例如 `CCTV-13` 既是「央视」又是「新闻」），`groupsOf()` 返回 `Set`；
- 关键字表覆盖台名与 tvg-id 常见别名（凤凰/tvb/翡翠、台视/中视/华视/民视/公视、nhk、kbs/mbc/sbs/tvn/jtbc、cnn/nbc/fox/bloomberg、bbc/sky/rai…）；
- `tabs()` 只输出有频道的分组，顺序固定，空组不占位；
- 真机底部菜单 Tab 实测：全部 / 央视 / 卫视 / 地方 / 新闻 / 体育 / 电影 / 少儿 / 纪实 / 音乐。

### 14.4 正在播放条 + 底部频道菜单（TvLiveOverlay.kt）

直播界面按用户的遥控器习惯重做，删掉 v1.4 的左侧频道抽屉：

| 按键 | 行为 |
| --- | --- |
| 左 / 右 | 上一台 / 下一台 |
| 下 | 弹出**底部菜单** |
| 上 | 弹出节目单 |
| OK | 呼出控制条 |

- **正在播放条** `TvNowPlayingBar`：两位数台号 + 首字台标方块 + 台名 + 「直播 / 回看」胶囊 + 当前节目名 + 起止时间与进度条 + 右上角源标签；
  进台或换台后出现 6 秒自动收，打开节目单或底部菜单时让位；
- **底部菜单** `TvChannelMenu`：330dp 高，第一行类型 Tab（`LazyRow`），第二行频道横滑（168dp 卡，带节目名）；
  上键从频道行回 Tab 行、再上关闭；下键从 Tab 行下到频道行；Back / MENU 关闭；`AnimatedVisibility` 竖向滑入；
- 键位可在「我的 → 遥控器快捷键」查看，后续开放自定义。

### 14.5 节目单匹配收口 core（core/TVEPGMatching.kt）

从 iOS `Sources/LumaDomain/TV/TVEPGMatching.swift` 移植，三端共用同一套口径，修掉 **CCTV1 匹配错** 的根本问题：

- `key()` 去 `@语言` 标注、去两位国家后缀、只留字母数字小写；`nameKey()` 去括号说明 / 空白 / 连接符 / 高清|超清|标清|hd|sd；
- `cctvNumber()` 把 `CCTV-1` / `CCTV1` / `央视一套` / `中央八台` 统一折成台号；
- `isSafePrefix()` 要求短名之后紧跟非 ASCII 字符，避免 `CCTV5+`、`CCTV4K` 误配到 `CCTV-5`；
- `isSeparateVariant()` 维护独立频道黑名单（plus / 4k / 8k / 高尔夫 / 网球 / 风云 / 怀旧 / 戏曲 / 女性 / 时装 / 购物 / 证券 / 剧场 / 测试 …）；
- `channelIDs()` 四级：① tvg-id 归一命中 → ② 台名精确同名 → ③ 折成 CCTV 台号 + 打分（裸 `cctvN` 得 1000 分，否则取 key 长度，越小越优先，让 `CCTV-1 综合` 压过 `CCTV1`）→ ④ 前三级全空时才做互相包含兜底；
- `add()` 只接受节目单里真有排期的 id；
- `core/M3U.kt` 的 `programsFor()` 改为委托 `TVEPGMatching.programs()`，删除自写的 `epgKey` / `epgLoose`。

### 14.6 图标与 banner

之前只有应用名没有图标。本轮从 `Resources/icon_1024.png` 用 `sips` 生成 5 档 mipmap：

```
mipmap-mdpi/ic_launcher.png    48
mipmap-hdpi/ic_launcher.png    72
mipmap-xhdpi/ic_launcher.png   96
mipmap-xxhdpi/ic_launcher.png  144
mipmap-xxxhdpi/ic_launcher.png 192
drawable/tv_banner.png         320×180（深底，Leanback 桌面用）
```

`AndroidManifest.xml` 补 `android:icon` / `android:roundIcon` / `android:banner`。真机 `pm dump` 已显示 `icon=0x7f020078`。

> 坑：zsh 下 `set -- $spec` 不做分词，`sips -z` 会报 `missing parameters`。改用
> `for pair in mdpi:48 hdpi:72 …; do d=${pair%%:*}; n=${pair##*:}; done`。

### 14.7 开机自启动

`TvPrefs.autoStart`（`boot.autostart`）+ 新增 `TvBootReceiver`：

```kotlin
if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
if (!TvPrefs(context).autoStart) return
context.startActivity(Intent(context, MainActivity::class.java)
    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
```

`AndroidManifest.xml` 加 `RECEIVE_BOOT_COMPLETED` 权限与 receiver 声明。

### 14.8 其它修正

- **浅色焦点框**：`MeSelectable` / `MeOption` / `MeToggle` / `MeWideAction` 只在 `focused` 时画 **2dp** 描边，
  未选中不再叠第二层，修掉「像被多层包裹」的观感；
- **退出即退出**：`TvApp.onExit` 直接 `Activity.finish()` 收回到桌面，不再跳到别的模块；
- **首页卡片**：`MeHomeCard` 用 `animateFloatAsState(1.02f)` 缩放 + `animateColorAsState` 变色；
- **`Luma.Android/core` 已真正用上**：`TVEPGMatching`、`TVGuideTaxonomy` 都落在 core，
  TV / mobile / 后续 Mac 走同一份逻辑，改一处三端生效。

### 14.9 启动与起播提速

**冷启动：Release 包从 10.5s 降到 0.6s**

之前一直装的是 debug 包，`Displayed +10596ms` 全部来自 debug 下的类加载与 Compose 运行时校验。
release 的 R8 配置其实**从来没编译通过过**（smbj 依赖的 `javax.security.auth` / `javax.el` / `org.ietf.jgss`
在 Android 上不存在，R8 直接报 Missing class）。补齐 `-dontwarn` 与 smbj / BouncyCastle 的 keep 规则后：

| 场景 | 结果 |
| --- | --- |
| 安装后首次冷启动（`am start -W`） | 577ms |
| force-stop 后冷启动 | 580 ~ 600ms |
| 二次拉起（热） | 204ms |
| 对比 debug | 10 596ms |

**起播：先出画面，测速放到后台**

实测换台的耗时几乎都在源侧，且不在清单本身：

```
清单 40ms  + 首个分片 711ms   → 首帧 1008ms     （优选源）
清单 1398ms + 分片 4072ms     → 首帧 3036ms     （第三方 IP 源）
```

因此做了四件事，均落在 `core` 与 `TvPlayer`：

1. **不让测速挡起播**：进台立刻用首选线路 `prepare()`；多线路的频道在首帧之后 3 秒才在后台并发测速，
   结果按频道 id 记在内存里，下次进这个台直接命中最快线路。
2. **测速要测到分片**（`core/TVStreamProbe.kt`）：只测 m3u8 会得出「40ms 很快」的假象，真正慢的是
   清单指向的另一台主机。探针沿用 `Range: bytes=0-1023` 取清单前 64KB + 首个分片前 1KB，按
   「清单 + 分片」总耗时排序；两条都是 HLS 时比耗时，HLS 与 FLV/TS 混合时 HLS 优先，500ms 内就收工。
3. **失败与卡住自动顺延**：`alternates` 进播放层，`onPlayerError` 与「缓冲超过 6 秒」都会换下一条线路重试，
   不再需要退回菜单手动切。
4. **缓冲按场景分开**：直播 `min 1.5s / max 6s / 起播 300ms / 重缓冲 800ms`，点播 `5s / 30s / 800ms / 1.5s`，
   并开 `prioritizeTimeOverSizeThresholds`；只有 `.m3u8` 走 HLS，直播的 `.ts/.flv` 交给 Progressive。

**埋点**：`LumaPlay` 标签下会打 `首帧 xxxms · line=n · <url>` 与每次 `load xxxms <uri>`，
换台慢时能直接看出是清单、分片还是播放器初始化。

**顺手修掉的交互**：直播进入时不再默认弹出控制条（否则左右键变成在「暂停 / 上一台 / 下一台」之间挪焦点）；
现在进台就是画面，左右直接换台，上下开节目单与频道菜单。

### 14.10 仍未做（下一轮）

- 听感四个开关只落存储，**AudioProcessor 尚未实现**（需 `BaseAudioProcessor` + `DefaultAudioSink.Builder.setAudioProcessors`）；
- AI 助手仍是 `TvAssistantCard` 占位；
- 「主机图库」还没做成独立入口（当前只在入口页给提示）；
- 遥控器快捷键**还不能真正改绑定**（长按 OK 改动作待做）；
- 第三方源自身的清单/分片延迟（1.4s + 4s）没法在客户端消除，只能靠测速择优与顺延；
- `TvApp.kt`（约 1400 行）、`TvOnboarding.kt`、`TvLive.kt`、`TvLocal.kt` 仍需按职责拆分。

### 14.11 本轮文件

| 文件 | 变更 |
| --- | --- |
| `core/TVEPGMatching.kt` | 新增。三端共用节目单匹配：key/nameKey/cctvNumber/黑名单/打分四级匹配 |
| `core/TVGuideTaxonomy.kt` | 新增。17 个节目单分组与 Tab 生成 |
| `core/TVStreamProbe.kt` | 新增。多线路测速：并发、HLS 优先、顺着清单测首个分片 |
| `tv/TvLiveOverlay.kt` | 新增。正在播放条、底部类型 Tab 频道菜单、滑入宿主 |
| `tv/TvBootReceiver.kt` | 新增。开机自启动广播接收 |
| `tv/TvMePanel.kt` | 重写。六卡首页 + 二级页、遥控器快捷键交互页、浅色焦点框修正 |
| `tv/TvOnboarding.kt` | 三步 → 五步；听感 5.1 客厅图、观感画面卡、排布预览 210×120、进步节流 |
| `tv/TvLive.kt` | 去左侧抽屉，改底部菜单；正在播放条 6 秒自动收；上键节目单；后台测速与线路记忆 |
| `tv/TvPlayer.kt` | 直播/点播按键分流；缓冲分场景；多线路失败/卡顿顺延；首帧与分片埋点 |
| `tv/TvEpg.kt` | 改为解析内存 bytes；改用 `TVEPGMatching`；单份 feed 也去重 |
| `tv/TvPrefs.kt` | 新增 soundSpeechBoost / soundLoudness / soundBass / soundNight / autoStart |
| `tv/TvApp.kt` | 退出直接 finish；引导结束进真正的入场动画；删掉 recent 参数 |
| `core/M3U.kt` | `programsFor()` 委托 `TVEPGMatching`，删除自写归一化 |
| `tv/proguard-rules.pro` | 补齐 smbj / BouncyCastle 的 dontwarn 与 keep，release 首次可编译 |
| `AndroidManifest.xml` | 图标 / roundIcon / banner、开机广播权限与 receiver |
| `res/mipmap-*`、`res/drawable/tv_banner.png` | 新增。5 档启动图标与 TV banner |

---

## 15. v1.9：直播键位重排、直播中心、我的改版与真实样本（2026-12-05）

这一轮把「直播怎么按」和「设置怎么改」收成一条线：直播只保留四个动作，其余全部进一个五栏的直播中心；设置里的每一项都能在播放中立刻生效，不再有只写存储不生效的项。

### 15.1 直播键位：只保留四个动作

上一版把左右给了换台、上下给了两层浮层，实际用起来是：想换台要记住左右，想找台要记住下、再下、再右；节目单、线路、回看各是一套独立按键。本轮改为「方向键就是换台，面板键就是找台」：

| 按键 | 行为 |
| --- | --- |
| 上 / 下 | 上一台 / 下一台（循环） |
| CH+ / CH- | 同上，和方向键同义 |
| 左 | 直接回看刚播完的一档；该台没有 catchup-source 时打开节目单并提示 |
| 右 | 打开直播中心（落在「频道」） |
| OK | 打开直播中心（落在上次用的栏目） |
| 信息 / GUIDE | 打开直播中心（落在「节目单」） |
| 菜单 | 打开「我的」；再按一次关闭 |
| 音效 | 音效面板 |
| 语音 / 搜索 | 全屏搜索（AI 助手入口也在这里） |
| 数字键 | 1.6s 内累积输入直选台号 |
| 返回 | 逐层关面板；无面板时退出直播 |

直播不再有第二层控制条：暂停/音量/画面这些低频操作放进直播中心的「更多」，避免「OK 到底开的是控制条还是频道列表」这种二义。点播仍保留控制条与左右 ±10s。

进台后底部浮出 9 秒的键位教练条，把上面这套教一遍就退场；换台不会再触发它。

### 15.2 直播中心（TvLiveOverlay.kt）

底部整块滑入，560dp 高，左中右三列，方向键语义统一为「上下选、左右进出列」：

```
┌ 直播中心   当前 CCTV-11 戏曲 · 台号 12        5737 档 · 更新于 22:01 ┐
│ 频道 1134 │ 全部 1134 │ 01 CCTV-1 综合   正在播                    │
│ 节目单 25 │ 央视   95 │ 02 CCTV-2 财经   典籍里的中国             │
│ 回看   20 │ 卫视   73 │ …                                          │
│ 线路    3 │ 地方  966 │                                            │
│ 更多   10 │ 港澳   17 │                                            │
│ ↑↓ 选台 · OK 播放 · ← 回分组 · 返回 关闭                            │
└────────────────────────────────────────────────────────────────────┘
```

| 栏目 | 内容 | OK |
| --- | --- | --- |
| 频道 | 17 个分组 + 频道列表（台号 / 台标 / 当前节目） | 切台并关闭 |
| 节目单 | 当前台 -6h ~ +24h 排期，直播中高亮 | 已播回看、未播预约、正在播提示 |
| 回看 | 当前台刚播完的 20 档 | 直接进回看 |
| 线路 | 当前台全部线路（协议 / 地址 / 正在用） | 换源重播 |
| 更多 | 画面比例 3 档、音效 3 档、搜索、刷新节目单、录制占位、我的设置 | 选中即生效 |

焦点模型：`pane = Rail | Groups | Items`。栏目列上下只切栏目、不跳进列表；→ / OK 才进入下一列；← 逐列退回。打开时自动把光标落在正在播的台上（等 120ms 让列表完成测量再滚动）。

节目单的「菜单键刷新」保留；回看与节目单共用同一套 `onPickProgram`，并且**修掉了「没有 catchup 模板也进回看导致 playURL 为空、一直转圈」**的路径。

### 15.3 「我的」：460dp、常用横排 + 设置列表

| 项 | 之前 | 现在 |
| --- | --- | --- |
| 宽度 | 620dp | **460dp**，左侧画面留得更多 |
| 首页 | 六张卡 3×2 | 上排 3 张「常用」横卡（眼感 / 听感 / 观感）+ 下方 4 条设置行（主机·智能与接入 / 入口 / 遥控器快捷键 / 搜索） |
| 关闭 | 右上角「关闭」按钮 | **去掉**；菜单键再按一次即关，返回键逐级退 |
| 二级页 | 左右 1/4 滑入 | 不变 |

「搜索」放进「我的」是兜底入口：点了会收起面板、切到电视并打开全屏搜索。

### 15.4 听感 / 观感：先听到、先看到，再决定

**听感样本（TvPreview.kt）。** 用 `AudioTrack` 实时合成 3 秒「客厅片段」：人声（168Hz 基频 + 两个共振峰 + 四音节包络）、左右分开的音乐床、轻环境噪声。三种音效按与播放端一致的矩阵处理：

| 模式 | 处理 | 听觉结果 |
| --- | --- | --- |
| 原声 | 中置为主，几乎无侧向信息 | 声音集中在电视中间 |
| 转 5.1 | 中置 + 侧向差 + 低通低频折回左右 | 明显更宽、更厚 |
| 对白增强 | 中置抬高、环绕收窄 | 人声贴脸，背景退后 |

真机验证（`dumpsys media.audio_flinger`）：试听时出现一条 `44100 / Chn mask 00000003` 的 active track，与播放器的 6ch 轨同时存在，说明样本通道独立且实际出声。

入口：
- 引导「听感」：切档位即自动播一遍；另有「试听 / 重放样本」与电平条；
- 「我的 → 听感」：先听一段 + 四个听感开关（开关仍只落存储，AudioProcessor 已存在，逐帧生效）。

**观感样本。** 新增一幅固定的日光海边试片（天空、太阳、远山、海面反光、沙滩、肤色人物、红伞与青绿躺椅、暗部台阶），用与设置同一套 `ColorMatrix` 实时调色：

| 档位 | 矩阵 |
| --- | --- |
| 原画 | 恒等 |
| 影院 | 饱和 0.86、对比 1.14、轻微暖调 |
| 鲜艳 | 饱和 1.42、对比 1.05、亮度 +4% |

引导「观感」与「我的 → 观感」都改为**左原画 / 右当前档位**并排对比，换档立刻能看出肤色、暗部与红伞饱和的差别。播放器本体仍走 `SurfaceView`，Android 9 没有 `RenderEffect`，所以调色矩阵目前只用于试片与设置预览，片源调色留给下一版（文案已如实说明）。

### 15.5 设置闭环：改了就生效

| 之前 | 现在 |
| --- | --- |
| 「我的」里改音效只写 `TvPrefs`，直播间里的播放器不会重建 | `TvApp.soundMode` → `TvShell` → `TvLive` → `TvPlayerSurface(soundModeOverride)`，改完立即重建播放器并重连一次流 |
| 画面比例只在控制条里循环，直播没有入口 | `TvLive` 持有 `pictureFit`，直播中心「更多」三档可选，播放器同步 `resizeMode` 并回写 `TvPrefs` |
| 直播中心里没有音效 / 画面 / 搜索 / 设置 | 「更多」一栏全给齐，且不需要退出直播 |

### 15.6 全局搜索与 AI 助手

**搜索（已落地，TvSearch.kt）。** 全屏一页，输入框 + 结果列表，遥控数字键可以直接拼台号：

| 范围 | 规则 | 选中后 |
| --- | --- | --- |
| 频道 | 台名 / tvg-id / 分组包含关键词，或台号前缀命中；空查询列前 24 台 | 切台并关闭 |
| 节目 | EPG 全频道标题匹配，时间窗 -6h ~ +24h，按开播倒序 | 切台；已播直接回看，未播提示开播时间 |
| 其它 | AI 助手占位行，写明将来能做什么 | 静态说明，不做假结果 |

输入用自绘键盘（复用 `TvKeyboardPanel`），只支持字母与数字；中文节目名走「直播中心 → 节目单」浏览。入口三个：语音/搜索键、直播中心「更多 → 搜索」、「我的 → 搜索」。电影与本地片库还没有可检索数据源，结果里不出现假条目。

**AI 助手（设计，未接线）。** 目标不是再做一个聊天框，而是把「换台、回看、找片」变成一句话：

| 层 | 设计 |
| --- | --- |
| 入口 | 语音键长按 / 搜索页「AI 助手」行 / 我的 → 主机·智能与接入 |
| 能力 | ① 换台：「换到 CCTV5」「上一个台」；② 回看：「看昨天新闻联播」；③ 找片：「找个 9 分以上的悬疑片」；④ 设置：「声音小一点」「画面铺满」 |
| 落地方式 | 复用 iOS 的 `AICapabilityTools` 口径：意图 → 本机能力（`TvLive` 频道表、EPG、播放器）→ 执行；不经过云端也能跑规则类意图，云端只负责自然语言与片库检索 |
| 交互 | 识别中显示波形；命中直接执行并在顶部条回显「已换到 CCTV-5」；歧义时候选 3 条，方向键选 |
| 边界 | 不做无源承诺：片库没接入时只说「本地片库还没有内容」；AI 不直接改系统设置，只改 App 内偏好 |

这一版先把入口、搜索与占位文案摆好，等模型接入后替换 `tv/assistant` 的执行层即可，不需要改直播中心与搜索的交互。

### 15.7 真机验证（Z9X 192.168.0.91）

| 用例 | 结果 |
| --- | --- |
| 进入电视即播 | ✅ CCTV-9 起播，顶部条与键位教练条浮出 |
| 直播中心（右键 / OK） | ✅ 五栏与分组计数正确（频道 1134 / 节目单 25 / 回看 20 / 线路 3 / 更多 10），频道行带台号、台标、当前节目 |
| 我的（菜单键） | ✅ 460dp 面板，上排三张常用卡 + 四条设置行，无关闭叉，底部提示「菜单键再按一次就能关掉」 |
| 听感试听 | ✅ 按钮变「正在试听 · 再按一次重放」，电平条随样本跳动；`audio_flinger` 出现 44100 / 2ch active track |
| 观感对比 | ✅ 左右两幅同一试片，鲜艳档的红伞、绿植与肤色明显更饱和 |
| 搜索页 | ✅ 全屏搜索，输入行 + 频道结果（台号 / 分组 / 换台），底部键位提示 |
| 设置闭环 | ✅ 直播中心「更多」改画面/音效后播放器即时响应（代码路径 + 重连日志） |

> 注：`adb shell input` 在这台 2019 固件上会偶发 `FORTIFY: pthread_mutex_destroy` 并以 134 退出，按键注入不稳定（与 §2.7 的结论一致），本轮界面走查以点击 + 真实遥控为主。

### 15.8 本轮文件

| 文件 | 变更 |
| --- | --- |
| `live/TvLive.kt` | 键位重排；直播中心状态机；回看模板守卫；键位教练条；搜索接入 |
| `live/TvLiveOverlay.kt` | 重写：五栏直播中心、三列焦点模型、分组/频道/节目/回看/线路/更多 |
| `live/TvSearch.kt` | 新增：全屏搜索（频道 + 节目 + AI 占位）、自绘键盘、数字键直选 |
| `player/TvPlayer.kt` | 直播去掉第二层控制条；音效/画面支持外部受控；`fitResizeMode` 工具 |
| `player/TvPreview.kt` | 新增：观感试片与 ColorMatrix、听感样本合成与 AudioTrack 播放、电平条 |
| `settings/TvMePanel.kt` | 460dp；常用横排 + 设置列表；去关闭按钮；菜单键开关；听感试听；观感对比 |
| `settings/TvKeysPage.kt` | 键位表同步 |
| `onboarding/TvOnboarding.kt` | 观感并排试片；听感自动试听 + 重放按钮 + 电平条 |
| `TvApp.kt` | 搜索请求与入口（顶栏 / 侧栏 / 菜单键）；音效、画面偏好下发直播；菜单键开关「我的」 |

---

## 16. v2.0：左侧双面板、观感增强、30 秒样本、退出页与全局搜索（2026-12-05）

v1.9 的「底部五栏直播中心」在真机上仍然有两次进入成本：找台要点下、再点右；换源要先进「线路」栏。这一轮按实际遥控习惯重排：**左右各一块贴左侧的独立面板，互斥、和「我的」同高**，把「找台 + 换源」和「节目单 + 回看 + 预约」拆成两件互不打扰的事。

### 16.1 键位与左侧双面板（supersedes §15.1 / §15.2）

| 按键 | 行为 |
| --- | --- |
| 上 / 下（CH±） | 上一台 / 下一台 |
| 左 | **频道面板**：分组 → 频道 → 线路，三列同时可见，贴左侧 |
| 右 | **节目单面板**：节目单 / 回看 / 预约，三栏共用一块，贴左侧 |
| OK | 频道面板（和左键同义，给习惯用 OK 的人） |
| 信息 | 节目单面板 |
| 菜单 | 我的（再按一次关闭）；在左侧面板里按菜单会直接切到我的 |
| 快退 | 回看刚播完的一档（原来左键的能力挪到这里） |
| 语音 / 搜索 | 全局搜索 |
| 数字 | 直选台号 |

两块面板互斥，宽度 520dp、`fillMaxHeight()`，和右侧 460dp 的「我的」同高；打开一块时另一块自动收起，打开我的也会先收起左侧面板，避免三块一起把画面挤没。

**频道面板**把线路真正合进找台流程：三列 `分组 126 / 频道 自适应 / 线路 128`，光标停在哪个台，右列就是那个台的线路；OK 换源会立刻用该线路重播，不用退回菜单。频道行右侧标「N 线路」，正在播的行带高亮。

**节目单面板**把节目单 / 回看 / 预约收进同一块：左栏三选一（带条数），右栏是列表；已播 OK 回看、未播 OK 预约、预约栏 OK 取消预约，信息键刷新。两块面板都不再提供「画面 / 音效」入口，这些统一回到「我的」。

**去阴影**：正在播放条与键位提示都改成纯文字 + 一条强调色短线，没有卡片、渐变或阴影；进台 5 秒后只留画面。

### 16.2 我的：播放与开机 + 观感增强

首页设置列表新增 **播放与开机**：

| 项 | 作用 |
| --- | --- |
| 开机自启动 | 写入 `boot.autostart`，配合 `TvBootReceiver`，开机直接进拾光 |
| 启动直接进电视 | 回到上次的台，而不是上次的模块 |
| 记住上次的台 | 关掉后每次从第一台开始 |
| 退出时清理封面缓存 | 退出页会真的清掉 Coil 内存缓存 |
| 录制下一档（占位） | 录制入口先落在设置里，存储与预约队列下一版接 |

**观感**从「三档画质 + 预览」扩成能真正改变画面的六组：

| 组 | 选项 | 是否即时生效 |
| --- | --- | --- |
| 画质 | 原画 / 影院 / 鲜艳 | 试片与设置预览（片源调色下一版） |
| 画面比例 | 等比 / 铺满 / 裁切 | ✅ 播放器 resizeMode |
| 画面缩放 | 100% / 97% / 94% | ✅ 直接缩 View，专治电视过扫描切边 |
| 夜间护眼 | 关 / 暖光 / 柔暗 | ✅ 画面上一层 20% 暖色 / 35% 黑纱 |
| 字幕 | 小 / 标准 / 大 | ✅ `CaptionStyleCompat` + 字号，本地文字字幕 |
| 设备能力 | 读取 `Display.HdrCapabilities` | 只读：列出 HDR10 / HLG / 杜比视界支持情况 |

因为「我的」只占右侧 460dp，左侧画面一直在播，所以改比例、缩放、护眼时**左边画面立刻变**，这就是「点了要有反馈」的落点。本地影院播放也读取同一组偏好。

### 16.3 听感：30 秒流式样本

3 秒太短，听不出声场扫动，也不像一段真实的片子。新版 `TvSoundPreview` 改成 30 秒、边算边写 `AudioTrack`（4096 帧一块，内存只占一块缓冲区）：

| 时间 | 内容 |
| --- | --- |
| 0–6s | pad 和弦（Am → F），两句人声短句 |
| 4–30s | 八分音符琶音，左右交替；最后 8 秒做正弦声场扫动 |
| 10–29s | 低音与鼓点进来，厚度与低频差异明显 |
| 16–22s | 人声段落，用来听「原声 / 5.1 / 对白增强」的中置差别 |

三种模式仍走与播放端一致的矩阵；对白增强会把背景压到 58%、人声抬到 112%。UI 增加准备态、30 秒进度条与「正在播放 · N / 30 秒」。真机 `audio_flinger` 能看到独立的 `44100 / 2ch` active track 与播放器的 6ch 轨并存。

> 没有外链版权音频，样本是程序化合成；胜在可复现、可循环、三种模式的差异与真实处理一致，不依赖网络。

### 16.4 退出页：把灯留在这一台

退出不再是「再按一次返回」的 Toast：

- 第一次返回（或直播里返回）弹出收尾页：40sp「把灯留在这一台」、6 秒倒计时、任意其它键留下；
- 页面上逐条写清楚：**记住**哪一台、**保留**节目单缓存到几点、**清理**封面/台标内存缓存与试听音频；
- 返回 / OK 立刻退出；
- `performExit()` 真正执行：停试听、按开关清空上次频道、按开关清 Coil 内存缓存、`finish()`；
- 电视 / 非电视两种界面共用同一块退出页。

### 16.5 全局搜索：一份索引，所有模块

搜索从直播模块搬到主壳，新增 `TvSearchIndex`：

- 直播模块把 `channels` / `epg` 同步进索引；主壳把主机图库的 `assets`（id + 文件名）同步进去；
- 搜索页只读索引，不反向依赖任何页面；入口统一为：语音/搜索键、顶栏搜索、侧栏搜索、我的 → 搜索；
- 结果分区：频道（名称 / tvg-id / 分组 / 台号）、节目（全频道 -6h ~ +24h）、图库（文件名）、其它模块；
- 选中频道：主壳写入 `pendingChannelId` 并切到电视，直播模块消费后换台；带节目的，已播直接回看、未播预约；
- 选中照片：切到图库；本地影院 / 在线影院当前给出明确的「接入后可按文件名 / 片名搜」状态，不返回假结果。

限制：索引依赖直播模块启动过一次（默认开机进电视，通常成立）；中文片名仍靠节目单浏览，拼音搜索下一版。

### 16.6 引导：重进时聚焦到已选项

- 眼感：初始焦点 = 当前主题（而不是第一个）；
- 观感 / 听感：初始焦点 = 当前档位；
- 入口：初始焦点 = 上次选的入口；
- 开关格 280ms 防误确认保留。

### 16.7 `Luma.Android/core` 到底用上了没有

用上了，而且这轮搜索与面板都继续复用它：

| core | 电视端用法 |
| --- | --- |
| `TVEPGMatching` | 频道 ↔ 节目单匹配（CCTV1 错配修复） |
| `TVGuideTaxonomy` | 频道面板的 17 个分组与计数 |
| `TVStreamProbe` | 多线路后台测速与择优 |
| `M3U` / `IPTVClient` | 清单解析、频道并线、EPG 匹配入口 |
| `HostSession` / `SkillCode` / `LocalSourceStore` | 主机配对、技能码导入、本机源 |
| `EPGData/EPGProgram` | 节目单模型 |

仍未共享的是播放器与 UI；`core` 只放跨端业务，播放器各自适配是刻意保留的。

### 16.8 真机验证（Z9X 192.168.0.91）

| 用例 | 结果 |
| --- | --- |
| 左键频道面板 | ✅ 三列同屏，分组计数正确，频道行标「N 线路」，当前台高亮，线路列可直接换源 |
| 右键节目单面板 | ✅ 节目单 55 / 回看 20 / 预约 0，直播中高亮，信息键刷新，菜单键切我的 |
| 两面板互斥 / 与我的同高 | ✅ 打开一块另一块收起；打开我的会先收左侧面板 |
| 正在播放条 | ✅ 纯文字 + 强调色短线，无阴影；5 秒后自动让位 |
| 我的 → 播放与开机 | ✅ 开机自启、启动进电视、退出记忆、退出清理、录制占位均在 |
| 观感 | ✅ 实拍对比左右两幅；比例 / 缩放 / 护眼 / 字幕与 HDR 能力齐全，护眼与缩放改完立即作用到左侧直播画面 |
| 听感 30 秒 | ✅ 试听按钮 → 电平条 + 进度条 + 「N / 30 秒」；`audio_flinger` 出现独立 44100/2ch active track |
| 退出页 | ✅ 返回弹出「把灯留在这一台」，6 秒倒计时，记住/保留/清理三行说明 |
| 全局搜索 | ✅ 频道 + 节目 + 图库同页；数字键直输台号；主壳入口可用 |
| 搜索选中即切台 | ✅ 输「12」→ 16 个台，选中 CCTV-11 后直播切过去（首轮发现不切台，见下） |
| 节目单预约 / 取消 | ✅ 预约后计数 1、行标「已预约」；预约栏 OK 取消回到空态并提示 |
| 退出后重开 | ✅ 退出页 OK 立即退出；再次打开回到上次的 CCTV-11（记住上次的台生效） |
| 线路列换源 | ✅ 线路列可直接改源并重载，播放不退出面板 |

> 注：`adb shell input` 在这台 2019 固件上会偶发 `FORTIFY` 崩溃并重复派发按键，本轮同样以点击 + 真实遥控走查为主。
>
> 回归中修掉一个真 bug：搜索页选中频道后不切台。原因是消费 `TvSearchIndex.pendingChannelId` 的 `LaunchedEffect` 只以 `channels.size, epg` 为 key，写入 pending 不会重跑；已把 `pendingChannelId` 加进 key。

### 16.9 本轮文件

| 文件 | 变更 |
| --- | --- |
| `live/TvLiveOverlay.kt` | 重写：频道面板（分组 / 频道 / 线路三列）、节目单面板（节目单 / 回看 / 预约）、平板正在播放条与提示 |
| `live/TvLive.kt` | 左右面板互斥状态；打开我的先收面板；快退接回看；搜索索引同步与消费 |
| `player/TvPlayer.kt` | 左/右分别开频道 / 节目单面板；画面缩放、夜间护眼、字幕字号；失败与卡住的重试入口 |
| `player/TvPreview.kt` | 30 秒流式合成样本（四段结构）、准备态与进度；观感试片保持不变 |
| `search/TvGlobalSearch.kt` | 新增：主壳级全局搜索（频道 / 节目 / 图库 / 其它模块） |
| `data/TvSearchIndex.kt` | 新增：跨模块搜索索引与待切频道 |
| `data/TvPrefs.kt` | 新增画面缩放、夜间护眼、字幕字号、退出记忆与清理 |
| `settings/TvMePanel.kt` | 新增播放与开机页；观感六组；去关闭按钮后的菜单键开关保留 |
| `TvApp.kt` | 退出页与 performExit；全局搜索迁到主壳；画面/音频偏好下发；菜单键开关我的 |
| `TvLocal.kt` | 本地播放读取观感偏好 |
| `onboarding/TvOnboarding.kt` | 初始焦点回到已选项；30 秒样本文案 |

---

## 17. v2.2：代码拆分、引导与「我的」收口、直播启动与失败治理（2026-12-06）

### 17.1 代码拆分（只做搬迁与去重，不改行为）

| 原文件 | 拆分后 | 行数（前 → 后） |
| --- | --- | --- |
| `onboarding/TvOnboarding.kt` | `TvOnboarding`（流程 / 步骤轨 / 极光）、`OnboardingLookStep`、`OnboardingSenseSteps`、`OnboardingAccessStep`、`OnboardingEntries`、`OnboardingWidgets` | 2046 → 6 个文件，最大 620 |
| `TvApp.kt` | `TvApp`、`TvChrome`（顶栏 / 侧栏）、`TvPairingPage`（配对 + 自绘键盘）、`TvExitCurtain` | 1873 → 896 / 650 / 340 / 80 |
| `settings/TvMePanel.kt` | `TvMePanel`（首页与接入页）、`MeSensePages`（眼感 / 观感）、`MeSoundPage`（听感）、`MeWidgets`（通用行） | 1576 → 802 / 350 / 130 / 210 |
| `live/TvLiveOverlay.kt` | `TvLiveOverlay`（正在播放条 / 键位提示）、`LiveChannelPanel`、`LiveGuidePanel` | 1146 → 247 / 360 / 539 |

拆完删掉三个已无引用的死组件（`EnhancePill`、`entryIcon`、`HueChip`），每步都过 `:tv:compileDebugKotlin`。

### 17.2 本轮 7 条需求

| # | 需求 | 落地 |
| --- | --- | --- |
| 1 | 字体偏大、要可调 | 自适应基准从 1280dp 调到 1344dp、上限收到 1.0；「我的 → 眼感」新增「界面字号」紧凑 / 标准 / 大，只影响界面不动字幕 |
| 2 | OK 与左键是否重复 | 实测重复的是 OK 与信息键。按选择定稿：OK = 节目单，信息键 = 信号源（同一面板默认落在信号源页），← 仍是频道、→ 仍是信号源快捷键 |
| 3 | 退出要有确定 / 返回；二级返回一级要回到选中项 | 退出页固定「返回 / 确定退出」两个按钮，默认落在返回；「我的」二级页返回时焦点回到刚才那一行（`itemFocus` 按页挂 FocusRequester） |
| 4 | 四个常驻入口排两排 | 入口改 2×2 四宫格，卡片 196dp，左右行内循环、上下跨行；只有三个入口时第二排留空对齐 |
| 5 | 接入改一列往下排 | 主机 → 重试 / 删除 / 手填 → 技能码 → AI → 说明单列 860dp，焦点一条线走 |
| 6 | 引导要很方便下一步 | 遥控「快进 / 下一首」= 下一步、「快退 / 上一首」= 上一步，不必再挪到底部按钮；底部保留按钮与提示 |
| 7 | 5.1 用英文标位置、去掉场地线与说明、要客厅真实布置 | 重画为客厅俯视：墙 / 地板 / 地毯 / 电视柜 / 沙发 / 茶几，FL / FR / C / SW / SL / SR 六只不同形态音箱（落地箱、横放中置、大口径低音炮、环绕箱），只保留英文标签；删掉电视内场地图、赛事徽标与底部说明 |

### 17.3 直播启动与失败治理（真机定位）

| 现象 | 根因 | 处理 |
| --- | --- | --- |
| 冷启动 10s+ 无响应、`am start -W` 超时 | 时间提示用了 `Dialog` 盖在 `SurfaceView` 上，旧固件合成连续掉帧（Davey 2.6s、丢 69 帧），最终 ANR | 改为同窗口覆盖层；直播层在提示期间 `inputEnabled = false`，按键不再漏下去。冷启动回到 **615ms** |
| 打开直播先卡「正在加载直播源」约 12s | `load()` 第一步先等主机 `sources()` 4s，再读缓存 | 先算本机 / 内置源 → 铺磁盘缓存 → 解析内嵌清单 → 最后才等主机（最多 4s）。有缓存时进台即播 |
| 播着播着失败 | 分片服务器 503 / 掐连接只重试 3 次；HLS 直播窗口过期被当成致命错误；换台时保留上一帧导致「看错台」 | 自定义 `LoadErrorHandlingPolicy`（6 次、0.5s 起指数退避到 6s）；`BehindLiveWindow` 先回直播边缘，45s 内连续 3 次就换源；直播换台不保留上一帧，起播前显示台名封面 |
| 设备时间反复退回 2023 | Z9X RTC 不保电 / 固件校时 | 时间提示页给出「打开时间设置」与 adb 命令；实测打开「自动确定日期和时间」后恢复 2026-12-06，HTTPS 源恢复 |

### 17.4 本轮真机验证

| 项 | 结果 |
| --- | --- |
| 引导 2×2 入口、单列接入、快进下一步 | ✅ 截图确认 |
| 5.1 客厅图英文标签 | ✅ FL / C / SW / SL / SR 位置与形态正确，无场地线 |
| 我的行高压缩、字号三档 | ✅ 设置行单行显示，字号切换即时生效 |
| 我的二级返回一级聚焦 | ✅ 进「入口」再返回，焦点落在「入口」行 |
| 退出页按钮 | ✅ 默认落在返回，确定退出才 finish |
| 信息键 → 信号源 | ✅ 打开「信号源 · 节目单」并停在信号源页，5 条线路自动测速 |
| 冷启动 | ✅ 615ms；ANR 消失 |
| 频道加载 | ✅ 有缓存时直接出画面（CCTV-3），不再等 4s 主机应答 |
| 时间校准 | ✅ 打开自动校时后设备时间恢复正常，HTTPS 源可播 |

### 17.5 仍待办

- v2.1 §12.5 的 HDMI 多声道上混真机验证（需要切换芝杜音频输出档位）。
- 录制仍是入口占位，定时 / 立即录制未接存储。
- AI 助手接的是主机模型链路，未接端侧兜底。

---

## 18. v2.3：信号源与节目单彻底分离（2026-12-06）

### 18.1 为什么拆

v2.2 的右侧面板把「信号源 / 节目单 / 回看 / 预约」做成四个 Tab，问题有两个：

1. 信号源是「播不动时按一下换线」的应急操作，被埋在节目单面板的第一栏里，多一次焦点移动；
2. 节目单 / 回看 / 预约本质是同一个时间轴上的三种状态（已播、正在播、待播），拆成三栏等于让用户自己在脑子里排序。

### 18.2 现在的结构

| 面板 | 打开方式 | 内容 | 宽度 |
| --- | --- | --- | --- |
| 频道 | ← 左键 | 分组 → 频道两列，可直接换台 | 贴左 |
| 信号源 | → 右键 / 信息键 | 只做换线：进来自动测速，↑↓ 选，OK 切，信息键重测，末尾「重新测速全部线路」 | 430dp |
| 节目单 | OK | 一条时间线：已播（回看）→ **现在** 分界线 → 直播中 → 待播（预约） | 520dp |

- 没有 Tab，也没有第二层菜单。光标进入节目单时直接落在「直播中」那一档，向上就是刚播完的可回看节目，向下就是可预约的待播。
- 节目行右侧直接写状态：`直播中` / `可回看` / `已播` / `预约` / `已预约 · OK 取消`。OK 按状态分派——已播进回看，待播预约或取消预约，正在播给提示。
- 录制键（keycode 130）在节目单里对光标那一档排录；存储还没接，先落到预约队列并明确提示「录制还没接存储 · 已先预约」。
- 三个面板互斥，都能用 ← / 返回收起（频道面板在最右列按 → 也收起）。

### 18.3 顺带修掉

| 项 | 处理 |
| --- | --- |
| 信号源里测速完仍显示「未测速」的线路 | 测过一轮无结果改显示「无响应」（实测 CCTV-3 的 5 条线路只有 01 通，729ms，其余 4 条全「无响应」） |
| 信号源行字号偏小 | 序号 10→11sp、协议 9→10sp、耗时 9→9.5sp、URL 8.5→9sp |
| 键位文案不同步 | 键位教练条去掉重复的「信息 信号源」；`TvKeysPage` 的 OK / 录制两条改写成合并后的说法 |
| 死注释 | 删掉 `LiveChannelPanel.kt` 末尾「右侧面板：信号源 / 节目单 / 回看 / 预约」 |

### 18.4 真机验证（Z9X）

| 项 | 结果 |
| --- | --- |
| → 打开信号源 | ✅ 独立窄面板滑入，自动测速，01 线路 729ms / 正在用，其余 4 条「无响应」 |
| 信号源里 OK | ✅ 切到该线路并收起面板，提示「已切换线路」 |
| OK 打开节目单 | ✅ 单列时间线，「现在 04:34」分界线把 02:31 已播与 04:14 直播中切开 |
| 待播按 OK | ✅ 变「已预约 · OK 取消」，抬头「已预约 1」；再按 OK 取消 |
| 录制键 | ✅ 提示「录制还没接存储 · 已先预约《…》」，行状态同步 |
| ← / 返回 | ✅ 两个面板都收起回直播 |

---

## 19. v2.4：面板秒开、引导复位与文案收口（2026-12-06）

### 19.1 面板打开「慢 + 残影」的四个真因

| 现象 | 真因 | 处理 |
| --- | --- | --- |
| 打开像拖了一条残影 | `AnimatedVisibility` 的 180ms 滑入在这台机器上只画出 **2 帧**，中途被打断就成了半透明拖影 | 频道 / 信号源 / 节目单三个面板全部改成**瞬时出现、瞬时收起**，不再有过渡帧 |
| 打开慢半拍 | 面板组合完还要 `delay(16)` 才要焦点，等于白等一帧（这台机器一帧 130ms+） | 焦点在 `LaunchedEffect(Unit)` 里立刻申请 |
| 节目单慢（实测 669ms → 68ms） | ① `clockText` 每行都 `DateTimeFormatter.ofPattern` 新建一次；② 每行「正在播什么」都要全表扫节目 + 逐条正则归一 | ① 改成纯算术格式 `HH:mm`；② 新增 `EPGIndex`（见 19.2） |
| 切分组时列表先停在旧行再跳 | 游标靠 effect 在下一帧才归位 | `selectGroup()` 里同步把游标落到新分组中正在播的那一行 |

### 19.2 `EPGIndex`：节目单从「每题现算」到「查表」

新文件逻辑（`core/TVEPGMatching.kt` 内 `EPGIndex`）：

- 节目按 `channelID` 分组，只记真排期的 id，省掉「这个 id 有没有节目」的全表扫描；
- 台名只归一一次：`idsByKey`（归一 channel id）、`idsByName`（归一台名）、`byAlias`（`cctv5` / `cctv5plus` / 归一全名 → 带打分的候选）；
- 兜底包含匹配改用预归一后的 `nameKey` 比较，不再逐条跑正则；
- 每台的结果按 `channelID + 台名` 缓存，`ConcurrentHashMap` 保证后台建、前台读。

调用方：`EPGData.index`（`lazy(SYNCHRONIZED)`）+ `warmIndex()`；`TvEpgCache.loadCached / refresh` 在 IO 线程读完就预热，`TvLive` 再在 `channels / epg` 变化时把 `TVGuideTaxonomy.sections` 一并预热——打开面板时只查表。

### 19.3 真机实测（Z9X，1080p / 当前 30Hz 输出）

用 `dumpsys gfxinfo … framestats` 取 `HandleInputStart → FrameCompleted`：

| 场景 | 改前 | 改后 |
| --- | --- | --- |
| 节目单（热开） | 669ms（recomposition 55ms + 布局绘制 584ms） | **68ms**（recomposition 42ms + 布局绘制 10ms） |
| 频道面板（热开） | 2 帧，含 180ms 滑入 | 2 帧，**无滑入**，首帧即最终位置 |
| 冷启后首次打开 | — | 519ms（debug 版首次执行要做校验 + JIT，release 明显更低） |

### 19.4 同步修掉

| 项 | 处理 |
| --- | --- |
| 「我的」二级页按返回后焦点丢失 | 一级页第一张卡（眼感）挂的是 `homeFocus` 而不是 `itemFocus[Look]`，`requestFocus` 找不到节点被 `runCatching` 吞掉；改成每张卡都用 `itemFocus[page]`，默认落「眼感」 |
| 频道行每行都建一层描边 | 描边只在光标行 / 正在播那一行用 `then(...)` 挂上，不再给整屏十几行都建 `border` |
| 直播卡在「正在加载直播源」 | 不是应用逻辑：`logcat` 里 `Audioserver died` 每 500ms 循环，`audioserver` 起不来时 `AudioCapabilities.getCapabilities → AudioManager.listAudioDevicePorts` 会把主线程挂死。**重启设备即恢复**（本次已复验出画面） |
| media3 1.5.1 的 `setAudioCapabilities` 不生效 | 反编译确认 `DefaultAudioSink.Builder.build()` 在 `context != null` 时**永远**用 `AudioCapabilities.getCapabilities(context)`，builder 里声明的能力被丢弃；这条绕行方案作废，靠上面的设备侧结论治理 |

---

## 20. v2.5：退出与后台、切天节目单、快切源、省份、回看与去重、音响图、入口页重构（2026-12-06）

### 20.0 选型（已与用户确认）

| 页面 | 选定形态 | 放弃的备选 |
| --- | --- | --- |
| 引导 · 常驻入口 | **2×2 实景大卡**：四张等大卡各是一幅会呼吸的房间实景（电视墙 / 影院座椅 / NAS 灯阵 / 相册摊开），选中整卡推近 + 光扫过 + 其余压暗后退 | 主舞台 + 竖排缩略 / 四扇门纵向分屏 |
| 我的 · 观感 | **左预览 + 右设置**：左边「正在播的画面」实时预览，改比例 / 缩放 / 护眼 / 字幕立刻反映 | 卡片矩阵 / 取景器滑杆 |
| 引导 · 接入 | **雷达扫描主界面**：居中主机剪影 + 波纹外扫，扫到即亮并浮出卡片，OK 接入 / 菜单重试，技能码挪到底部一行 | 设备卡 + 状态环 / 左雷达右操作 |
| 节目单 · 切天 | **顶部星期胶囊**：今天 周六 / 明天 周日 / 后天 周一，选中填充 + 短横线滑动，默认停在今天 | 左侧竖排日期 / 整页横向翻页 |

### 20.1 退出与后台（用户反馈：按主页键后直播声音还在放）

| 问题 | 处理 |
| --- | --- |
| 按芝杜遥控器主页键，APP 不知退没退出，声音继续 | `TvPlayer` 挂 `LifecycleEventObserver`：`ON_STOP` 立即 `pause()` + `stop()`，释放解码器与音频焦点；`ON_START` 若之前在播则恢复 |
| 连按两次 / 断电也要清理 | 退出统一走一条 `releasePlayback()`：试听音频、播放器、封面缓存（按「清理」开关）；`onDestroy` 兜底再调一次 |
| 退出页文字太多 | 三行「记住 / 保留 / 清理」压成一行短提示，标题改问句 |
| 按钮选中要方便 | 按钮加宽到 190×52dp、焦点环 3dp，默认落「返回」，左右键切换 |

### 20.2 节目单切天

- 顶部三个胶囊 `今天 周六 / 明天 周日 / 后天 周一`，默认今天，选中填充 + 底部短横线滑动。
- 时间线按天过滤（当天 00:00–24:00）；今天画「现在」分界线并落到直播中，明天 / 后天不画分界线。
- EPG 缓存本就是 `now-24h ~ now+72h`，切天只做内存过滤，不发新请求。

### 20.3 切源改快速小窗

- 从左侧 430dp 面板改成**右下角快速小窗**（约 360dp）：一行一条线路，`1 2 3` 编号 + 协议 + 延迟 + 「正在用」，最快那条加角标。
- 数字键 1–9 直接切；↑↓ 选、OK 切、信息键重测、返回 / ← 收起。

### 20.4 地方台省份二级

- 一级只留「地方」；进入后右列先列**省份**（带台数），OK 进省 → 左列换成该省（顶部「← 地方」），右列是该省频道；返回逐级回退。
- 省份判定沿用 `TVGuideTaxonomy.provinceKeys`，认不出落「其他」。

### 20.5 回看与频道去重（数据层）

| 问题 | 处理 |
| --- | --- |
| 回看看不了 | `buildCatchUpURL` 支持完整 URL 模板、`?playseek=` 这类 query-only（拼在直播地址后）、`{utc}/{lutc}`；`catchup="append"/"shift"/"default"` 不再被丢弃；拼不出合法地址时面板直接标「不可回看」。**当时的快照**：内置 `luma_tv.json` 是 349 条、没有一条带 `catchup-source`，默认源 100% 无回看。**已于 2026-12-12 更新**：清单 466 条，其中 22 台带显式回看模板（咪咕），其余台走 `defaultCatchUpTemplate()` 的 `?playseek=` 兜底（见同目录 `tv-live-package-report-2026-12-12.md` §5） |
| 回看窗口固定 6 小时 | 有 `catchup-days` 按天算，没有才退回 6 小时 |
| 1000 多个台有重复 | 各源写法不一（`CCTV 2` / `CCTV-2` / `CCTV2.cn@SD` / 无 id），改用**并查集 + 两把钥匙**：台名归一（`channelKey`，去掉画质与分隔符）+ 规范化 `tvg-id`（去 `.cn@SD` 域名后缀与分隔符，中文 / 纯数字占位丢弃）。任一钥匙撞上即并成一条，画质最高作主线路，其余进备用线路。真机合并结果 **1245 → 1108**（减少 137 条），央视 1–17 与各省卫视不再成对出现 |

### 20.6 音响图重绘

按真实客厅比例重画：电视严格 16:9 挂墙；电视柜落地（四个矮脚踩地板）、只比电视宽 20%；中置**横放**塞在电视下沿与柜面之间（标签挪到右侧，不压柜面）；低音炮**正方形**站在柜子右侧地面；FL / FR / SL / SR 四只都是同款书架箱，前置两只配细杆落地脚架；补了踢脚线、地板缝、柜门拉手、落地灯（梯形灯罩 + 暖光）、绿植与地毯。

### 20.7 字体与「我的」

- 默认字号档位改 `Compact`（0.88），仍可在「我的 → 显示」切换。
- 「我的」标题一行：`我的 · MacBook Pro`，删掉「五组设置，和引导是同一套逻辑」这类说明。

### 20.8 真机复验（2026-12-06）

| # | 项 | 判定 |
| --- | --- | --- |
| 1 | 主页键 | ✅ `dumpsys audio` 里 `AudioTrack state:started` 消失，回前台恢复 |
| 2 | 退出页 | ✅ 标题「退出拾光？」+ 一行提示，默认「继续看」，← → 切换 |
| 3 | 切天 | ✅ 今天 / 明天都能出节目，切回今天仍落直播中 |
| 4 | 快切源 | ✅ 右下 376dp 小窗，1–9 编号对应遥控数字键 |
| 5 | 省份 | ✅ 地方 → 30 个省 → 北京 5 个台，返回逐级替换左列 |
| 6 | 回看 | ⚠️ 代码侧已支持，但默认源无 `catchup-source`，需换源才能实测 |
| 7 | 去重 | ✅ 频道总数 1245 → 1108，面板抬头同步显示 |
| 8 | 音响图 | ✅ 电视不变形、中置横放、低音炮方形落地、四只书架箱 + 前置脚架 |
| 9 | 入口 / 观感 / 接入 | ✅ 2×2 实景大卡（电视里有画面、相册里有照片）、观感左预览右设置、接入雷达页 |
| 10 | 默认紧凑字号 | ✅ 偏好 `ui.fontSize` 默认 `compact`；旧安装需在「我的 → 显示」改一次或清数据 |

---

## 21. v2.6：回看跨源继承、节目单加历史、真实效果、观看记录、入口视觉与自适应（2026-12-06）

### 21.0 选型（已与用户确认）

| 项 | 选定 | 放弃的备选 |
| --- | --- | --- |
| 节目单日期 | **过去 3 天 + 今天 + 明天**（5 个胶囊，默认今天，左键翻历史） | 过去 7 天（要横向滚动）/ 只 昨天·今天·明天 |
| 回看匹配 | **跨源继承**：同一个台只要任一源带回看模板就借来用，节目单也跨源补齐，抬头标来源 | 同源优先 + 跨源兜底 / 只用同源 |
| 观感·听感「实际效果」 | **真实直播画面做预览**：左预览就是当前这台，改哪项当场变；听感对真实直播音频做 A/B | 内置样片 / 插画预览 + 实时作用 |
| 观看记录 | **继续看大卡 + 时间轴**：顶部 3 张带进度的大卡，下面按 今天 / 昨天 / 更早 分组 | 全屏时间轴 / 海报墙 |

### 21.1 回看跨源继承（现状：模板只认自己那条）

调研结论（`core/M3U.kt`、`live/TvLive.kt`）：

| 现状 | 问题 |
| --- | --- |
| `M3U.merge` 只把「画质最高那条」当 best 并 `copy`，`catchUpSource` 没跨条目取 | 同台 3 条线路里只有 1 条带回看模板时，合并后可能正好丢掉 |
| `enterCatchUp` / 面板 `canCatchUp` / 搜索跳转都只读 `info.catchUpSource` | 台自己没模板就一路「这个台没有回看」，不做任何借用 |
| EPG 已经跨源（`TvEpg.merge` 最多 3 份 feed，`EPGIndex` 四级匹配） | 有排期但没模板 → 能看见节目却点不动 |

做法：

1. `M3U.merge` 在 `copy` 时补一步：best 没有模板时，从同一组其它条目里取 `catchUpSource` 非空且 `catchUpDays` 最大的那条借过来；记 `catchUpFrom`（借自哪条线路）供面板显示。
2. 新增 `CatchUpIndex`（内存，随频道表一起构建）：key = 归一 tvg-id + 台名归一，双钥匙命中即借用，覆盖「两家是不同的台名写法」的情况。
3. 统一出口 `TVChannelInfo.effectiveCatchUpSource`：自带 → 索引 → 空；`enterCatchUp`、面板、搜索跳转三处都改走它。
4. 回看地址拼不出来时不再直接 Toast，先换下一条备用线路再试一次。

### 21.2 节目单加历史（-3 ~ +1）

- 五个胶囊：`3 天前 / 前天 / 昨天 / 今天 周日 / 明天 周一`；默认今天；← → 移动，最早一天再按 ← 收起面板。
- 历史日：行状态直接是「回看」，OK 就播（走 21.1 的继承模板）；今天：已播可回看、直播中、待播可预约；明天：只能预约。
- EPG 缓存窗口从 `now-24h ~ now+72h` 扩到 `now-96h ~ now+72h`（`TvEpg`），否则历史三天全是空的。
- 某天没有任何排期的台/天，胶囊置灰不响应。

### 21.3 观感 / 听感的「真实效果」

调研结论：真正作用到播放链路的只有 画面比例、缩放、夜间护眼、字幕字号；**画质档（原画/影院/鲜艳）根本没进播放器**，只喂了预览的 ColorMatrix；HDR 只是能力展示。听感的「试听 30 秒」是 `TvSoundPreview` 用 AudioTrack **合成**的样音，和直播音频完全无关（两路会叠着响）。

做法：

| 页面 | 目标 | 实现 |
| --- | --- | --- |
| 观感 | 左预览 = 真实直播画面 | 主播放器每秒抓 2 帧（`PixelCopy`）推到预览，比例 / 缩放 / 护眼 / 字幕改动当场可见；抓帧失败退回插画并标「预览离线」 |
| 观感 | 画质档真的改画面 | `ExoPlayer.setVideoEffects`（media3-effect 的 `RgbAdjustment` 调亮度/对比/饱和）；实测掉帧则退化为「暖冷叠加层」近似，并在行尾标「近似」 |
| 听感 | 试听 = 真实直播音频 | 停用合成样音；页面打开即对当前台做 A/B：四个增强（轻声/响度/低音/夜间）热切换不断流，三个模式切换会重连一次并提示「正在切换音轨」；无直播时退回合成样音 |
| 接入 | 真状态 | 抬头显示真实主机名、IP、已导入源数量、最近一次握手耗时；连不上给具体原因（超时 / 鉴权 / 端口）与「重试」 |

### 21.4 引导的焦点模型

- 每页默认落「下一步」；↑ 才进入本页选项，选项区内部 ← → ↑ ↓ 正常走；选完按 ↓ 回「下一步」。
- 快进键仍直达下一步（跳过本页）；欢迎导览底部提示改成「↑ 改这一页 · OK 下一步 · 快进键直接跳过」。
- 从「我的」进来回看某一项时，焦点仍落在该项（不强制回下一步）。

### 21.5 观看记录（现在完全没有）

调研结论：TV 端只有「上次看的台 + 最近功能域」，没有观看记录；core 里已有可复用的 `TrailStore`（`luma.trail`，JSON，200 条，含 `positionMs / durationMs / isLive / episodes`），手机端在用，TV 端一行都没接；`TvPlayerSurface` 也没有位置回调。

做法：

1. `TvPlayerSurface` 加 `onProgress(positionMs, durationMs)`（每 5 秒一次，暂停/退出时补一次）。
2. 直播切台（含回看）写一条 `isLive=true` 的记录；本地影院按播放位置写 `positionMs`。
3. 「我的」新增 `TvMePage.History`：顶部 3 张「继续看」大卡（封面 / 台标 + 进度条 + 剩余时间），下面按 今天 / 昨天 / 更早 分组的时间轴；OK 续播，菜单键移除单条，长按清空当天。
4. Home 设置区上方加一行「观看记录 · 最近 12 条」，副标题显示「今天 3 条 · 昨天 5 条」。

### 21.6 入口四卡的视觉

| 卡 | 目标 | 具体 |
| --- | --- | --- |
| 电视 | 直播画面感 | 画面里补台标角标、底部滚动字幕条、右上 LIVE 呼吸点、底部一条新闻跑马灯；不再是一张静物图 |
| 在线影院 | 聚合感 | 背景改海报墙（9 张不同色块海报，缓慢横向漂移）+ 一道幕布光；前排座椅保留 |
| 本地影院 | 影院感 | 补银幕边框 + 两侧音响 + 放映光锥 + 前排座椅剪影（对齐 5.1 客厅图的语言） |
| 主机图库 | 不空图、更小更多 | 从 5 张改成 8 张更小的照片，每张有内容：4 张风景（山 / 海 / 城 / 星）+ 4 张人物剪影（大人小孩 / 合影），倾斜角度更小 |
| 全部 | 深 / 浅色都成立 | 两套配色：深色沿用现在的暗房间，浅色改「米白墙 + 木色地板 + 深灰家具」；文字区加底部渐变 + 1dp 描边兜底 |

### 21.7 引导自适应（现在几乎全是硬 dp）

现状：入口卡高 214dp、雷达 268dp、排布预览 210×120dp、观感档位条 112dp、色点 28dp 都是绝对值，只有字号乘了 `adaptiveFontScale`（0.88–1.06）。1080p（约 960×540dp）竖直最挤，4K 上相对缩小一半。

做法：新增 `LocalTvUiScale`（按屏宽 dp 派生 0.82–1.18），引导内所有 dp 走 `s(x)`；卡片高度改成「可用高度 × 比例」而不是常数；步骤条 / 抬头 / 底部提示三段用 `weight` 分配，不再靠固定 30/26dp 留白。1280×720 / 1920×1080 / 4K 三档截图走查。

### 21.8 性能巡检（这台一帧 130ms+）

| 嫌疑点 | 处理 |
| --- | --- |
| 入口四卡各 1 个 `infiniteRepeatable` + 外层极光，5 个动画同时跑 | 只让「选中那张」跑动画，其余三张静止（`phase` 传常量），极光在引导入口页降为静态渐变 |
| 观感抓帧 2fps | 只在观感页且面板可见时抓，离开即停；抓帧用 `PixelCopy` 复用同一张 Bitmap |
| 观看记录页 | `LazyColumn` + 稳定 key；时间轴按天分组只算一次 |
| 复核 | `dumpsys gfxinfo ai.luma.android.tv` 的 janky% + 各面板打开耗时 |

### 21.9 执行顺序

1. 数据层：跨源回看继承 + EPG 窗口扩到 -96h（先保证有得看）
2. 节目单五个胶囊 + 历史行状态
3. 观看记录：播放器位置回调 + TrailStore 接线 + 新页面
4. 入口四卡重画 + 深色/浅色两套 + 全局 `LocalTvUiScale`
5. 观感真实抓帧 + 画质档进播放器
6. 听感对直播音频 A/B
7. 性能巡检与文档回填

### 21.10 本轮落地情况（2026-12-06 夜）

| 项 | 状态 | 说明 |
| --- | --- | --- |
| 跨源回看继承 | ✅ 已上机 | `M3U.parse` / `M3U.merge` 都会从同组其它线路借 `catchUpSource`（取天数最长那条）；合并后的台自带模板，`canCatchUp` 全线通过 |
| EPG 历史窗口 | ✅ | `PAST_WINDOW_MS` 24h → 96h |
| 节目单五天 | ✅ 已上机 | 3 天前 / 前天 / 昨天 / 今天 / 明天，默认今天；没排期的那天置灰并自动跳过；最早一天再按 ← 收起 |
| 观看记录 | ✅ 已上机 | 直播出首帧即写 `TrailStore`（`tv:<channelId>`）；「我的」新增「观看记录」页 = 3 张继续看大卡 + 今天/昨天/日期 时间轴；OK 经 `TvSearchIndex.requestChannel` 切回该台，菜单键删单条。真机用注入数据验过版式 |
| 入口四卡视觉 | ✅ 已上机 | 电视卡有台标 / LIVE 呼吸点 / 滚动新闻条；在线影院改海报墙漂移 + 银幕 + 两侧音响 + 放映光；本地影院 = 发光银幕 + NAS 机柜 + 放映光 + 播放三角；图库改 9 张小照片（山 / 海 / 城 / 星 + 人物剪影）。深浅两套配色，浅色是「米白墙 + 木地板」 |
| 入口性能 | ✅ | 只有选中那张跑动画，其余三张静止（原来四张各一个 infinite transition） |
| 观感真实抓帧 | ⏳ 未做 | 仍用插画预览；`PixelCopy` 抓主播放器帧要把 SurfaceView 句柄从 `TvLive` 一路传到 `我的 → 观感`，放下一轮 |
| 画质档进播放器 | ✅ 已上机（v3.0） | 原画 / 影院 / 鲜艳走 `media3-effect` 的 `RgbAdjustment` + `Contrast` + `HslAdjustment`，挂在 `TvRenderersFactory.buildVideoRenderers` 的视频特效链上；`picture=vivid effects=2 renderers=1`，连播 95s 无掉帧，保留全画面调色（见 §24.7） |
| 听感真实 A/B | ✅ 已上机 | 听感页主按钮改回**「试听赛事样本」**（App 内 AudioTrack 实时合成的赛事声场，不走系统播放器，也不要求直播在播）；四个增强（轻声 / 响度 / 低音 / 夜间）与三档音效都在这段样本上真处理，切档立刻按新档位重放。「对直播 A/B 8 秒」降为次要按钮：直接改 `TvToneProcessor` 读的开关（每 24 个 buffer 热加载），对正在播的直播生效 |
| 听感增强是否真生效 | ✅ 双实现对齐 | 直播链路：`TvAudio.TvToneProcessor` 逐帧改 PCM（RMS 压扩 / 120Hz 低通 / 阈值软压缩）；样本链路：`TvPreview.Synth` 按同一套参数改（`tweaks.speech/bass/loudness/night` 四处都在波形上生效）。5.1 是 2→6 声道真矩阵（`SurroundUpmixProcessor`），不是画图 |
| 引导默认焦点「下一步」 | ✅ 已上机 | 眼感 / 观感 / 听感 / 接入四页 `FocusOnEnter(nextFocus)`，↑ 才回到本页第一组；底部提示改成「↑ 改这一页 · OK 下一步 · 快进键 直接跳过」 |
| 引导全局自适应 | ✅ 已上机 | 整页用 `LocalDensity` 按屏宽缩放（1280dp 为 1.0，夹在 0.86–1.20）：dp 与 sp 一起等比，214dp 卡片 / 268dp 雷达 / 30sp 标题不用逐个改成变量；本机 1280dp 宽 = 1.0，观感与之前一致 |

### 21.11 接入页改版与「三态」视觉语言（2026-12-06 夜，用户反馈）

**接入页：左主机 / 右技能码**

| 位置 | 内容 |
| --- | --- |
| 左卡「主机」 | 抬头（状态灯 + 已连接 · MacBook Pro）→ 雷达撑满卡片剩余高度 → 重新探测 / 删除主机 / 手动填地址 → **AI 助手开关并入这张卡**（AI 是主机能力，不再单开一张） |
| 右卡「技能码」 | 抬头 + 码入口（OK 输入 5 位码，填满自动校验）+ 三步说明（手机端打开 → 输入码 → 直播与影院源自动导入）+ 底部一句「不连主机也能看直播与本地片库」 |
| 底部 | 一行提示 + 「下一步」；两卡高度撑满，不再是半屏空白 |

**三态视觉语言（之前已选 / 选择中 / 下一步混在一起）**

| 状态 | 长相 |
| --- | --- |
| 都没选中 | 面色底 + 1dp 分隔线 + 次要文字 |
| 已选（光标不在） | 强调底 9% + **1.5dp 淡强调描边** + 文字强调色 + **右上角实心圆勾**（14dp） |
| 选择中（光标在） | 强调底 20% + **3dp 实心强调描边** + 放大 1.02 + 文字强调色（**不画勾**） |
| 下一步（主按钮） | 永远实心强调块 + 反色字；光标落上来再加 **2.5dp 深色描边 + 放大 1.03** |

实现：`OnboardingWidgets.optionSurface()` 一个 Modifier 统一底/边/缩放，`SelectedBadge()` 统一勾；已接到 8 个可选组件（主题 / 强调色 / 字号 / 排布 / 画质 / 档位胶囊 / 音效模式 / 增强）。**开关类（四个增强、AI、开机自启）不画勾**，只看胶囊开关；强调色色点用「圈内勾 + 1.5dp/3dp 描边差」区分。

**听感页顺序调整（用户：别拉系统播放器，用你合成的赛事声）**

主按钮恢复为「试听赛事样本」（App 内 AudioTrack 实时合成，30 秒，不走系统播放器、不要求直播在播），「对直播 A/B 8 秒」降为次要；副标题与说明写明「5.1 与四个增强都在这段上真处理」「切档会立刻按新档位重放」。

---

## 22. 变更记录

| 日期 | 版本 | 变更 |
| --- | --- | --- |
| 2026-12-05 | v1.0 | 初始调研：网络、端口、ADB 阻塞、Root 前置、音频路径 |
| 2026-12-05 | v1.1 | ADB 打通并 root 成功；补全系统、HDR、解码器、音频策略实测；修正「需要 Magisk」的结论 |
| 2026-12-05 | v1.2 | 首轮真机界面走查：记录 6 个问题并全部修复；新增 `make smoke-android-tv`；补遥控与输入设备实测 |
| 2026-12-05 | v1.3 | 首轮体验实现：开屏动画、三选一、深浅与强调色、右侧「我的」挤压、自绘键盘；release 冷启动 8722ms → 445ms |
| 2026-12-05 | v1.4 | 电视直播模块：进入即播、上下换台、数字直选、频道抽屉、节目单、回看、画面比例；修复 6 个焦点/状态问题；记录设备 CA 太旧导致的 HTTPS 不可用 |
| 2026-12-05 | v1.5 | 在线影院书架骨架；本地影院 SMB（局域网扫描、自绘键盘连接页、只读浏览、随机读 DataSource 直接播放）；修复 4 个焦点/版式问题 |
| 2026-12-05 | v1.6 | 补齐 77 张根证书并查出设备时钟停在 2018 导致证书失效；接入内置测试源并真机起播；欢迎向导改成三步（眼感 → 技能码 → 三选一）并补入场动画、修掉松键误确认；新增音效三档与 5.1 上混，播放控制条与「我的」双入口；记录平台混音器仍 downmix 立体声的现状 |
| 2026-12-05 | v1.7 | 节目单改为 gzip 缓存 + 流式解析 + 频道/时间窗过滤，自动/手动刷新均跑通；修掉「gzip 当 XML 解析」与「LazyColumn key 重复」两个真机 bug；频道 ID 归一化（CCTV-5 ↔ CCTV5）；遥控器补齐全键位（CH±、播放暂停、INFO/GUIDE、MENU、音效、录制、快进退、语音）；欢迎导览重写为满屏极光 + 12 档强调色 + 三排布线框 + 创意入口文案；主机改为局域网自动发现并免验证码配对；「我的」面板拟物化重做并支持重放导览；三种窗口排布真机验证 |
| 2026-12-05 | v1.8 | 引导三步 → 五步（眼感/观感/听感/主机·接入/入口）并与「我的」同构，每步可稍后设置、技能码改为导入资源用途、听感补 5.1 俯视客厅具象图、排布预览放大到 210×120、引导后进真正的入场动画；「我的」重写为六卡横排 + 二级页（含遥控器快捷键交互页），历史播放移出设置，修掉浅色焦点框多层包裹；节目单新增 17 分组 Tab（央视/地方/港澳台/日韩美/新闻/体育…）；直播改为左右换台、下弹底部菜单、上弹节目单，新增正在播放条；节目单匹配收口 `core/TVEPGMatching` 修掉 CCTV1 错配；补应用图标 / banner；新增开机自启动；退出直接 finish；补齐 R8 规则让 release 首次可编译，冷启动 10.5s → 0.6s；起播改为先出画面、后台测速 + 失败/卡顿自动顺延线路 |
| 2026-12-05 | v1.9 | 直播键位重排（上下换台、左回看、右/OK 直播中心、去掉直播第二层控制条）；新增五栏直播中心（频道/节目单/回看/线路/更多，三列焦点模型）；「我的」620 → 460dp，六宫格改常用横排 + 设置列表，去掉关闭按钮、菜单键同键开关；听感改为 AudioTrack 实时合成 3 秒样本（原声/5.1/对白增强可直接听差别），观感改为同一试片左右对比（ColorMatrix）；全屏搜索落地（频道 + 节目 + 数字键直选），AI 助手入口与设计定稿；修复音效/画面设置在直播中不生效、无 catchup 模板回看空转两个闭环问题 |
| 2026-12-05 | v2.0 | 直播改为左右两块贴左侧的独立面板：左键频道（分组 / 频道 / 线路三列同时可见，可直接换源）、右键节目单（节目单 / 回看 / 预约三栏），互斥、与「我的」同高，打开我的先收左侧；正在播放条与键位提示去阴影改纯文字；「我的」新增播放与开机（开机自启、启动进电视、退出记忆、退出清理、录制占位）；观感补画面比例 / 缩放 / 夜间护眼 / 字幕 / HDR 能力，缩放与护眼在播放中即时生效；听感样本 3 秒 → 30 秒流式合成（四段结构 + 进度条）；退出改为「把灯留在这一台」收尾页并执行记住/清理；搜索升级为主壳级全局搜索（频道 + 节目 + 图库，跨模块索引）；引导初始焦点回到已选项；播放失败 / 长时间卡住给出 OK 重试与换源入口 |
| 2026-12-06 | v2.1 | 新增 §12.5：芝杜 HDMI 切多声道 PCM / 源码后的真机验证步骤——含档位切换、`persist.zidoo.hdmi.*` 属性对照、播放中抓 `dumpsys media.audio_flinger` 的判读口径（MIXER 多声道 vs DIRECT encoded）、记录表与排查顺序；§8 与 §12.4 补交叉引用。步骤待真机执行后回填数据 |
| 2026-12-06 | v2.2 | 代码拆分：TvOnboarding 2046 行拆 6 个文件、TvApp 拆 4 个、TvMePanel 拆 4 个、TvLiveOverlay 拆 3 个；引导入口改 2×2、接入改单列、快进键直达下一步；5.1 图改客厅布置 + 英文摆位（FL/FR/C/SW/SL/SR）并删场地线与说明；字号新增三档且整体收小；退出页补「返回 / 确定退出」；「我的」二级返回聚焦回原行；直播键位定稿（OK 节目单、信息信号源）；修掉 Dialog 导致的冷启动 ANR（10s+ → 615ms）、频道加载先等主机 4s、HLS 分片重试不足与直播窗口过期、换台保留旧帧看错台；定位并记录设备时间回退 2023 导致 HTTPS 源失败 |
| 2026-12-06 | v2.3 | 信号源与节目单彻底分离：信号源独立成 430dp 窄面板（→ / 信息键打开、进来自动测速、OK 换线、信息键重测，已测无结果标「无响应」）；节目单去掉四栏 Tab，改单列时间线（已播可回看 → 现在分界线 → 直播中 → 待播可预约），待播 OK 预约 / 取消预约，录制键对着一档排录（存储未接先落预约）；键位教练条与快捷键页文案同步；真机走查六个动作全通过 |
| 2026-12-06 | v2.4 | 面板「秒开」：三个左侧面板去掉滑入动画改瞬时出现（这台机器一帧 130ms+，180ms 滑入只画得出 2 帧，正是用户说的残影）、去掉焦点前 `delay(16)`、切分组时游标同步归位；新增 `EPGIndex`（节目按频道分组 + 台名一次归一 + 结果缓存）并由 `TvEpgCache` / `TvLive` 在后台预热，`clockText` 不再新建 `DateTimeFormatter`，节目单热开 669ms → 68ms；修「我的」二级页返回后焦点丢失（首卡用 `homeFocus` 导致 `requestFocus` 落空）；频道行描边按需挂载；复核引导入口四行 / 观感四组 / 接入四块 / 字号三档；记录 Z9X `audioserver` 循环崩溃导致起播挂死（重启恢复）与 media3 1.5.1 `setAudioCapabilities` 被 `context != null` 忽略 |
| 2026-12-06 | v2.5 | 退出与后台：播放器挂生命周期观察者，主页键即停（`dumpsys audio` 复验）；退出页压成一行提示、默认「继续看」；节目单顶部星期胶囊切天（默认今天、EPG 只做内存过滤）；切源改右下 376dp 小窗 + 数字键 1–9 直选；地方台加省份二级（30 省 → 省内频道，左列逐级替换）；回看 URL 支持完整模板 / `?playseek=` / `{utc}{lutc}`，并前置 `canCatchUp`；频道去重改并查集（台名归一 + 规范化 tvg-id）1245 → 1108；音响图按真实客厅重绘（电视挂墙 16:9、柜子落地、中置横放、低音炮方形落地、四只书架箱 + 前置脚架）；默认字号紧凑、「我的 · 设备名」并一行；引导入口 2×2 实景大卡（电视里有画面、相册里有照片）、观感左预览右设置、接入雷达扫描页；起播缓冲下调（3000/1500 → 2500/1200） |
| 2026-12-06 | v2.6 | 回看跨源继承（`M3U.parse` / `merge` 从同组线路借 `catchUpSource`，EPG 历史窗口 24h → 96h）；节目单五天胶囊（3 天前 / 前天 / 昨天 / 今天 / 明天，无排期置灰跳过）；「我的」新增观看记录页（继续看 3 张大卡 + 今天/昨天/日期 时间轴，直播出首帧写 `TrailStore`，OK 经 `TvSearchIndex` 切回该台）；入口四卡重画（电视卡台标/LIVE/滚动字幕、在线影院海报墙漂移、本地影院银幕+机柜+放映光、图库 9 张带内容的照片）并做深浅两套配色；入口只让选中卡跑动画。观感抓帧、画质档进播放器、听感真实 A/B、引导默认焦点与自适应仍待下一轮（见 §21.10） |
| 2026-12-06 | v2.7 | 引导四页默认焦点改落「下一步」，↑ 才进本页选项；引导整页改 `LocalDensity` 按屏宽等比缩放（1280dp = 1.0，夹 0.86–1.20），硬 dp 不再逐个改；「听感」页的试听改成**对直播音频做真 A/B**（4 秒全关 / 4 秒全开，直接改 `TvToneProcessor` 的开关，热加载不断流），合成样片降级为兜底 |
| 2026-12-06 | v2.8 | 接入页改「左主机 / 右技能码」：雷达撑满左卡、AI 开关并入主机卡、右卡加法显示三步说明；引导建立三态视觉语言（已选 = 淡底 + 1.5dp 边 + 勾；选择中 = 浓底 + 3dp 实心边 + 放大；下一步 = 实心块 + 深色环；其中「勾」已在 v3.0 去掉，见 §24.6），8 个可选组件统一走 `optionSurface`，开关类不再画勾；听感页主按钮改回「试听赛事样本」（App 内合成、不拉系统播放器），A/B 降为次要 |
| 2026-12-06 | v3.0 | 频道收口与源清单（见 §24）：修 `CCTV 6 50 FPS` 被解析成台号 65 导致的重复台、`autoRemoveDeadChannels` 默认关（CCTV5/6/5+ 不再悄悄消失）；错台真因是 **CCTV4K 抢走「04」**、重复台号回落成列表下标（按 14 会落到 CCTV-4），4K/8K 改显示 `4K`、5+ 不再抢 `05`；设备侧逐条探活后把 CCTV1–15/17 默认线路换成实测能出画的 `tsfile/live/00NN_1` 双机互补源，新增 `TvFallbackLines`（补线排在原线路前）并扩充 `TvSourceBlocklist`（107.150.60.122 / 192.151.150.154 / 198.204.228.26 / 204.12.221.218 / 38.75 dsdqpub / 111.13.111.x / 69.30.245.50 / 101.35.240.114 / cmvideo / hbtv jishi 测试卡）；回看诚实化（点之前比对清单，源忽略 `playseek` 就保持直播），节目单过去时段统一显示「回看」并铺 3 天；四入口「长按返回 550ms → 居中四宫格」（短按仍走各面板 BackHandler）；眼感三态去勾（强调色已选=色环、正在选=1.06 放大 + 3dp；深浅/排布已选=8% 强调底、正在选=1.02 + 2dp）；画质档 `vivid` 连播 95s **0 掉帧** |

---

## 23. 性能收口：启动 / 直播链路 / 节目单（2026-12-06，全部真机实测）

环境：Zidoo Z9X（Android 9 / API 28，4 核，一帧 130ms+），`release` 包（R8，5.8MB），
`adb logcat -c` 后冷启动，指标全部来自 `am start -W` 与 App 自己的 `LumaPlay` / `LumaEpg` 埋点。

### 23.1 结论先看

| 项目 | 改前（实测） | 改后（实测） |
| --- | --- | --- |
| 冷启动到首屏 | `am start -W` 570ms，但开屏动画固定 **1700ms**，用户实际约 2.3s | `am start -W` **732 / 756ms**，开屏 **700ms** 且与主界面并行组合 → 约 **0.8–1.2s** 看到直播 |
| 直播起播 | 所有线路判「无响应」，黑屏 + 转圈，20–30s 后仍在重连 | **1415 / 1875 / 1891 / 2106 / 2124 / 2613ms**（含测速换线路）；慢源 5233ms |
| 换台成功率 | 反复「正在自动重连」 | 连续换 4 台 **4/4 出画**，`换线` 日志 0 次 |
| 节目单 | 进电视就解析 XMLTV，**6378–7961ms CPU**（还会再解析一次），和起播抢帧 | 启动 **0 次解析**；点开面板时才读已解析缓存 **939ms**（首次安装后仍需解析一次 6.4s，落盘后不再发生） |

### 23.2 根因与改法

**① 启动慢**
- 开屏 `TvLaunchCurtain` 写死 1700ms，且它和主界面是 `when` 的互斥分支：开屏结束直播才开始 `load()`。
- 改为 700ms，并把主界面与开屏**同时组合**（开屏只做覆盖层，`inputBlocked = launching` 期间不吃键），直播在开屏期间就把频道铺好、首帧准备好。
- 另：debug 包无 AOT 会让冷启动 10s+，交付统一用 release；必要时 `cmd package compile -m speed -f ai.luma.android.tv`。

**② 直播慢 / 卡死 / 反复重连（整条链路）**

| 位置 | 改前 | 改后 |
| --- | --- | --- |
| 失败退避 | `DefaultLoadErrorHandlingPolicy(6)` + `500ms<<n` 到 6s，单线路要 20–30s 才判失败 | 重试 2 次、间隔固定 300ms |
| 连接 / 读超时 | 6000 / 10000ms | 3000 / 6000ms |
| 直播窗口偏移 | 默认「落后 3 个分片」（这些源分片 8–17s，等于先补 2 段） | `LiveConfiguration.targetOffsetMs = 3000` |
| 重连驱动 | 两个看门狗互相打架（6s 换线 + 10s 退避重试 3 次 + 错误回调再换线） | **只留一个**：连清单都拉不到 3.5s 换线；有请求在飞 / 有进度就等；6s 无进度换线；整台 24s 兜底；全部线路试完只允许整体再来一轮，仍不行才报失败 |
| 测速 | 1.4s 超时 → 10 条线路全判「无响应」，`lineMemory` 永远为空 | 超时 3s / 预算 2.6s；**全失败返回 null**（不再把死线路记成最快）；起播后 800ms 就在后台测，首帧还没出来且测出更快线路就直接切过去 |
| 缓冲 | 直播 max 20s，分片边界反复「缓冲中」 | `min 3s / max 30s / 出画 200ms / 重缓 700ms` |
| 监听器 | `DisposableEffect(player)` 只建一次，抓的是**第一台**的 `firstFrameShown / lineIndex` 状态对象 → 换台后起播不被记录、看门狗误判 | 监听器按 `(player, url)` 重建；播放器的 `release()` 单独挂在 `DisposableEffect(player)` 上（否则换台会把播放器释放掉） |
| 起播判定 | 只认 `onRenderedFirstFrame`，某些片源不重复触发 | `frame / ready / playing` 三者任一即算起播 |

**③ 节目单慢**
- 根因不是面板渲染（`remember` 后是查表），而是**进电视就解析 XMLTV**：`TvEpgCache.loadCached` 实测 6378–7961ms，
  且 `activePlaylists` 变化会再解析一遍（又 5525ms）。这台机器上 6–8 秒满核 CPU，起播 / 换台自然慢、卡。
- 改为：`guideOpen`（面板真的打开）才加载；出画 2.5s 后只读「已解析缓存」（939ms，IO 线程，不抢帧）；
  解析结果落盘成一行一条的 gzip 文本（`parsed_<sig>.txt.gz`），下次启动直接读；频道表变化时用最近一份缓存按当前频道表过滤，避免重新解析。
- `Filter.keep()` 加 channel id 记忆化（XMLTV 按频道分块，命中率接近 100%）。

### 23.3 现场事故记录（对用户「卡死」的解释之一）

测试中遇到一次**播放线程永久卡在 `MediaCodec.init`**（`/data/anr` 栈：`MediaCodec::init → IOMX allocateNode`），
表现是状态一直 `BUFFERING`、`bufferedPosition` 不动、也没有任何 `load` 请求；重启盒子后同一线路 2.8s 出画。
触发条件是短时间内反复 `setMediaSource + prepare`（旧逻辑每台要试 10 条线路）。
因此「减少换线次数、失败才换、只重连一轮」不只是体验问题，也是避免把厂商 OMX 服务顶死的必要手段。

---

## 24. v3.0：频道收口、源清单与四入口浮层（2026-12-06，真机实测）

环境同 §23（Z9X / iOS 9 内核的 Android 9 / 1080p 30Hz 输出），release 包，逐台按数字键切换后截图确认内容。

### 24.1 结论先看

| 用户反馈 | 真因 | 结果 |
| --- | --- | --- |
| CCTV5 / 6 / 5+「咋弄没了」 | ① `channelKey` 把 `CCTV 6 50 FPS` 里的 `50` 当台号（解析成 65），同一台以多条出现又把真台挤到后面；② `autoRemoveDeadChannels` 默认开，连续失败的台被自动移出列表 | 合并后 CCTV5 / 6 / 5+ 均在（台号 05 / 06 / 05+），`50 FPS` 重复条目消失；自动移除默认关 |
| CCTV1/9 错台、CCTV14 少儿 / 音乐 / 戏曲 全错 | 不是 EPG：**CCTV4K 按 `^CCTV\d` 被读成 4**，抢走「04」；重复台号回落成列表下标，按 14 正好落到 CCTV-4 | 4K/8K 改显示 `4K` 且不占号，5+ 不再抢 `05`；按 14 = CCTV-14（实测《熊熊帮帮团》），按 10 = CCTV-10（《自然传奇》），按 6 = CCTV-6（《射雕》），按 5 = CCTV-5（NBA） |
| CCTV10 以后很慢 / 播不出 | 默认清单线路大半已死：清单 200 但分片 404，或主线路本身是测试卡 | 设备侧逐条探活后替换 + 内置补线，CCTV-10 起播 **1046ms** |
| 节目单里「已播」 | 源不写 `catchup-source` 时一律按「已播」 | 过去时段统一显示「回看」，历史铺 3 天；点之前先验证，源不认 `playseek` 就保持直播并提示 |
| 主题 / 强调色 / 字号打勾 | 单选误用勾 | 去掉勾：已选与正在选各有一套静态 / 动态标记（§24.6） |
| 「确定退出」没效果 | 这台遥控器 OK 不进 `clickable` | 自己认 `DirectionCenter / Enter`（§23 前一轮已修，v3.0 回归通过） |
| 「我的」上下按着按着焦点没了 | 面板未锁焦点，方向键走到背后播放层 | `focusGroup()` + 面板打开时播放层不挂 `focusable()`（v2.9 前已修，回归通过） |

### 24.2 重复台与台号映射（core）

- `TVEPGMatching.cctvNumber`：先剥掉 `数字+FPS`，再用 `CCTV[-_－]?(\d{1,2})(?![0-9KP])`——`CCTV4K`、`CCTV5PLUS` 不再被读成 4 / 5。
- `M3UPlaylist.channelKey`：央视台统一折成 `cctv{台号}[plus]`，地区版 / 4K / 8K 仍独立；同一台多写法只保留一条。
- `TvLive.numberById`：4K / 8K 显示 `4K` / `8K` 且不占号；`5+` 显示 `05+`；重复台号显示 `--`，不再拿列表下标冒充台号（这就是「按 14 跳到 CCTV-4」的直接原因）。
- 旧 `merged.json` 在启动时按新 `channelKey` 再合一次，不用等网络重拉就生效。

### 24.3 源清单：设备侧逐条探活

在盒子上用 `busybox wget` 拉清单 + 首片（不看 Mac 侧结果，避免出口网络差异），结论：

| 线路 | 结果 |
| --- | --- |
| `107.150.60.122/live/`、`192.151.150.154/live/`、`198.204.228.26/live/` | 清单 200，分片 404 |
| `204.12.221.218:8181/3m1080p/` | 分片 404 |
| `38.75.136.137:98/gslb/dsdqpub/` | 跳 `byt`，分片 404 |
| `111.13.111.242/.167` 北京移动 | 连接超时 |
| `69.30.245.50/live/` | 拒绝连接 |
| `101.35.240.114:88/live.php` | 404 |
| `gslbserv.itv.cmvideo.cn` | 本机 DNS 解析失败；跳转后 403 |
| `event.pull.hebtv.com/jishi/cp1 / cp2` | 能出画，但是 **TVU 测试卡**（cp2 曾被当作 CCTV-14） |
| `222.169.85.8:9901/tsfile/live/00NN_1.m3u8` | 1/2/3/8/9/10/12/13/14/15/17 首片可下载 |
| `124.165.251.82:85/tsfile/live/00NN_1.m3u8?key=txiptv…` | 4/5/6/7/11/15 首片可下载（与上一条互补） |
| `38.75.136.137:98/gslb/dsdqbv/` | CCTV1 跳 `192.151.152.210` 后 1.8s 出画 |
| `74.91.26.218:82/live/cctv14hd.m3u8` | CCTV-14 实测可播（2833ms） |

落地：
- `TvFallbackLines`（新文件）：按台号内置上面实测可播的补线，**排在原线路之前**，原线路还能用不受影响；`4K/8K/5+/地区版` 不套母台补线。
- `TvSourceBlocklist`：把上表里确认 404 / 超时 / DNS 失败 / 测试卡的线路内置排除，起播不再先白撞两三次。
- `assets/luma_tv.json`：**不改用户原有线路**。上一版曾用 15 条实测源覆盖 CCTV 段（把用户手里的高清线路一起删掉了），v3.1 已从设备侧 `merged.json` 原样恢复 22 个央视台 / 117 条线路；实测补线只走 `TvFallbackLines` 前置，失败时才顺延到用户线路。

### 24.4 回看：宁可不播，也不假装

- `defaultCatchUpTemplate()`：源没写 `catchup-source` 时用 `?playseek=${(b)…}-${(e)…}` 兜底（URL 已有 `?` 时改拼 `&`）。
- `enterCatchUp()`：点回看先各拉一次直播清单与回看清单，**媒体序列一致就判定源忽略了 playseek**，提示「这个台暂时没有回看 · 已保持直播」；只有真返回时间平移清单才切过去。
- `LiveGuidePanel`：过去时段一律「回看」，摘要行 `回看 N`；`catchUpHours` 未声明天数时按 72 小时铺。
- 实测结论：`74.91.26.218`、`124.165.251.82`、`222.169.85.8` 三批线路都会忽略 `playseek`（原样返回直播清单），所以现在点回看会**明确提示没有回看**，不再播一段直播冒充回看。

### 24.5 四入口浮层：长按菜单键（v3.1 起；v3.0 的长按返回已废弃）

- v3.0 用「长按返回 550ms」呼出浮层，和「短按返回逐层收起」共用同一个键：浮层开着再按返回会被长按计时吞掉，收不起来。**v3.1 彻底解耦**。
- 菜单键 **长按 550ms** → 四宫格；**短按** → 原「我的」面板。返回键完全不参与浮层。
- 浮层开着时：返回 / 菜单 = 收起，`←/→` 移动高亮，`OK` 直达；方向与 OK 由 `TvShell` 顶层 `onPreviewKeyEvent` 按自己记的下标处理（这台遥控器 OK 不进 `clickable`，Compose 焦点请求也不稳）。
- 四个入口：电视 / 在线影院 / 本地影院 / 图库，当前项带「已在这里」；选电视回到直播，其余走 `onMode()`。
- 调试入口：`adb shell am start -n ai.luma.android.tv/.MainActivity --ez quick_switch true`。

### 24.6 眼感三态（无勾）

| 组件 | 已选（未聚焦） | 正在选（聚焦） |
| --- | --- | --- |
| 强调色色块 | 1.5dp 本色描边 + `surface2` 底 | 1.06 放大 + 3dp 强调描边 + 18% 强调底 |
| 深浅 / 窗口排布卡 | 1.5dp 强调边（55%）+ 8% 强调底 | 1.02 放大 + 2dp 强调边 + `surface2` 底 |
| 字号 / 列表型单选 | 左侧强调竖条 + 「已选」字 | 2dp 强调边 + `surface2` 底 |

开关类（如「开机自启」）继续用开关本体，不再画勾。

### 24.7 实测数据

| 项目 | 数值 |
| --- | --- |
| 频道表 | 1102 → **1097** 条，无 `CCTV x 50 FPS` 重复，05 / 05+ / 06 均在 |
| 起播 | CCTV-10 **1046ms**、CCTV-1 **1809ms**、CCTV-14 **2833ms**、CCTV-5 **3538ms**、CCTV-6 **6338ms**（CCTV-6 首个分片拉得慢） |
| 画质档 | `--es picture vivid`，`picture=vivid effects=2 renderers=1`，连播 **95s 无掉帧日志** → 保留全画面 GL 调色 |
| 回看 | 节目单过去时段显示「回看」，历史铺 3 天；点选后按 §24.4 判定，不支持的台提示并保持直播 |

### 24.8 待复测与限制

- 长按菜单键 550ms 呼出四宫格、`→ 本地影院 OK 直达`、返回键逐层收起：v3.1 真机已验证（见 §25.2）。
- CCTV-6/9/15 的首片仍偏慢（6.3s / 5s+），属于源侧；若要更快，需要再换一批带本地缓存节点的源。
- 「播一下卡一下」：v3.1 已抓日志定量（§25.3），确认是线路本身吐分片慢；已加「太慢自动换线」，实测换线后 60 秒 0 卡顿。

---

## 25. v3.1：返回键解耦、源恢复与卡顿定量（2026-12-06，真机实测）

环境同 §23 / §24（Z9X / Android 9 / 1080p），release 包，adb 直连 192.168.0.91。

### 25.1 七条反馈 → 处理

| 反馈 | 做法 | 状态 |
| --- | --- | --- |
| 长按返回与「返回逐层收起」打架，浮层开着按返回收不起来 | 浮层改由**长按菜单键 550ms** 唤起，短按菜单键 = 原「我的」；返回键完全还给各页面的 `BackHandler`；浮层内返回 / 菜单 = 收起 | ✅ 真机验证 |
| 上一版把 CCTV 好用的高清源删了 | 从设备侧 `merged.json` 原样恢复 22 个央视台 / 117 条线路；`TvSourceBlocklist` 精简到「换网络也不会变好」的三类（错台 / 整站 404 / 占位地址） | ✅ |
| 回看点了没反应 | 点击立即 Toast「正在检查这个台的回忆…」，先比对直播与回看清单再决定；不支持就明说「暂时没有回看 · 已保持直播」，面板不再直接消失 | ✅ |
| 引导页 / 我的里的 5.1 试听，切页或停止不停止播放 | `TvPreview.stop()` 统一复位 UI + 停音频；主按钮改「播放 / 停止试听」toggle；`DisposableEffect` 与 `MainActivity.onStop` 都会停 | ✅ |
| 初始化参数里夜间护眼要关 | 首次初始化（`!prefs.onboarded`）强制 `TvNightMode.Off` | ✅ |
| 其它盒子 / 电视支持吗 | 见 §25.4 | 结论已给 |
| 很多台播一会卡一下 | 加卡顿埋点并抓日志定量（§25.3），确认是**源侧吐分片慢**；新增「线路太慢自动换线」+ 401/403 直接换线 | ✅ 修复并实测 |

### 25.2 返回与四宫格（真机三条链路）

1. `am start --ez quick_switch true` 呼出浮层 → `→ →` 高亮移到「本地影院」；
2. `OK` 直达本地影院页（SMB 192.168.0.10 / media / guest）；
3. `返回` 出现「退出拾光？」确认页 —— 返回键恢复逐层语义，不再被浮层计时吞掉。

菜单键：短按 = 我的（面板挤入、播放不断），长按 550ms = 四宫格；浮层开着时返回 / 菜单都可收起。

### 25.3 卡顿定量（这就是「播一会卡一下」）

两段实测（`adb logcat -s LumaPlay`）：

| 线路 | 现象 | 结论 |
| --- | --- | --- |
| `74.91.26.218:82/live/cctv2hd.m3u8`（CCTV-2 第 0 条） | 60 秒内 **7 次**重缓（53ms / 208ms / 867ms / 976ms / 1082ms …），其中一条分片 `load 23022ms`；随后上游 `cache.ott.bestlive.itv.cmvideo.cn` 连续 **403**，整台黑屏进入「线路都不通」 | 代理型源，分片吞吐远低于码率，最后上游鉴权失效 |
| `124.165.251.82:85/tsfile/live/0004_1.m3u8`（CCTV-4 第 0 条） | 10 秒内 5 次重缓（1133 / 509 / 638 / 1813 / 1145ms） | 分片间隔与拉取时间对不上 |
| 自动换到 `107.150.60.122/live/cctv4hd.m3u8`（第 1 条） | 起播 2926ms，**60 秒 0 次卡顿** | **同台同机，只是换了源** → 卡顿是源，不是解码器 / 盒子 |

代码侧对策（`TvPlayer`）：
- 播着播着卡：2 分钟内单次 ≥800ms 的重缓累计 3 次 → 自动换下一条线，每台只换一次（日志 `线路太慢（2 分钟内卡 N 次）→ 换线 0→1`）；
- 401 / 403 / 404 视为「这条线没了」，不再同线重连 2 次，直接顺延；
- 全部线路都不通时提示「这个台的线路暂时都不通 · 按 OK 重试」，不再抛英文 `Response code: 403`。

### 25.4 非 Z9X 设备能不能用

| 维度 | 要求 / 现状 |
| --- | --- |
| 系统 | Android 8.0（API 26）及以上；Z9X 是 Android 9 |
| 架构 | armv7 与 arm64 均可（当前 Z9X 跑 armv7） |
| 框架 | 普通 `ComponentActivity` + Compose 自绘焦点，**不依赖 `android.software.leanback`**，电视 / 盒子 / 平板都能装 |
| 硬解 | 需要 H.264 1080p 硬解；HEVC 频道在只支持 H.264 的老盒子上会失败（会自动顺延线路） |
| 键位 | OK 键在不同固件上或走 `clickable`、或走 `Enter`；四宫格已改用自记下标 + 顶层按键，**不依赖 Compose 焦点**，适配面更大 |
| 已知限制 | 需要遥控器有**菜单键**（`KEYCODE_MENU`）才能呼出四宫格；没有菜单键的极简遥控器只能走页面内入口。未在非 Z9X 机器上做过完整回归 |

### 25.5 尚未完成 / 做到一半

- 观感「真实抓帧」、听感「真实 A/B」：v3.2 已用实拍帧（§26.5）；听感 A/B 本来就是对正在播的直播热改四个增强开关。
- 节目单历史目前铺 3 天，源侧 `catchup-days` 更大的台没有继续往前铺。
- 录制：落盘已做（§26.4），预约队列与存储位置选择仍未做。
- 非 Z9X 机器（小米 / 当贝 / 索尼电视）未做真机回归。

### 25.6 开发在线影院前的盘点（2026-12-06）

| 模块 | 已收尾 | 还缺 |
| --- | --- | --- |
| 引导 | 自适应、默认焦点、三态、试听可停、快进跳过 | 没有「电视源」一步（无主机的人只能看内置源）；结束无收尾反馈；观感仍是样张 |
| 我的 | 9 页、焦点锁、OK 统一、观看记录、缓存、线路记忆、录制目录 | 影视续播（等影院）、录制存储位置与排录、影院源管理 |
| 电视直播 | 频道/信号面板、节目单、回看打标、录制、多音轨、搜索、线路记忆 | 时移没做（文案却写着）、频道收藏与排序、REC 屏上指示、地方台 EPG、回看源覆盖 |
| 在线影院 | core 的 `CatalogProviders / MaccmsProvider / LocalSourceStore.cinema`、`TvPlayerSurface(isLive=false)` 可直接复用 | TV 端只有 `TvCinemaShelf` 三排占位：缺数据层、首页、分类、详情、播放与续播、源管理 |

---

## 26. v3.2：开屏、线路优选、回看打标、录制落盘、观感实拍帧（2026-12-06，真机实测）

### 26.1 开屏动画：不再硬切、不再卡一下

| 现象 | 真因 | 修复 |
| --- | --- | --- |
| 进场动画没播完就结束 | 画面按 1.7 个时间单位写，但 `animateTo` 只有 **700ms**，等于 2.4 倍速；标题（t=0.90）刚浮现、光圈还没张开就被移除 | 改 **1900ms** 匀速走完，末尾 **260ms** 淡出后才移除 |
| 结束那一下卡 | 每帧 18 条渐变笔刷 + 文案每帧重组（重新测量文本） | 碎光改 14 条纯色双层线；底光单独一层只画一次；文案改 `graphicsLayer`（读 state 在绘制阶段，不触发重组） |

### 26.2 ① 线路优选持久化：真实播放优先

- 原来 `TvLineMemory` 只记「测速最快」，且起播 800ms 后的测速会把它**再覆盖一次**：刚因为卡顿换掉慢线，下次打开又回到那条。
- 现在：
  - 出画 / 自动换线 / 慢线换线后通过 `onLinePicked` 写入记忆；
  - 已有记忆时**锁定**这条线起播，测速不再覆盖（记忆里的地址若已不在线路表里才失效重测）。
- 实测：CCTV-4 冷启动日志 `选线 … 记忆=http://107.150.60.122/live/cctv4hd.m3u8 · 实选=同一条`，不再回到会连卡 5 次的 `124.165.251.82`。

### 26.3 ② 回看能力打标

- 新增 `TvCatchUpMemory`（频道 id → 是否支持 `playseek`），验证一次就落盘：
  - 已验证支持 → 点回看直接进，不再探测；
  - 已验证不支持 → 节目单显示「已播 N · 源不支持回看」，点击立刻说明原因，不再白等 4 秒；
  - 未知 → 探测一次并记录结果。

### 26.4 ③ 录制落盘

- 新增 `TvRecorder`：HLS 跟清单只下新分片按序追加；连续流（.ts/.flv）直接流拷贝；落盘在 `Android/data/ai.luma.android.tv/files/Records/`，文件名带频道与开始时间。
- 踩到的三个坑（都已修）：
  1. 清单先 **302** 到带 token 的地址，分片相对路径必须按**最终地址**拼，否则一律 404；
  2. master 清单的第一个非注释行是「子清单」不是分片，要先跟过去；
  3. 下载失败的分片不再记进去重表，下一轮清单里还在就重试。
- 实测：CCTV-4 录制 41 秒 → **7,536,732 字节**，`拾光_CCTV-4-中文国际-(1080p)_20261206_1217.ts`；「我的 → 播放与缓存」里显示文件数与总大小及目录。

### 26.5 ④ 观感：真的用正在播的那一帧

- `TvFrameCache` + `PixelCopy`：出画 1.2 秒后抓一帧（缩到 1280 宽），观感页直接用它做底图，角标标明「实拍帧 / 样例画面」；画质档、比例、缩放、护眼、字幕仍按原逻辑叠在这张真实帧上。
- 实测日志：`抓帧 1280x720`。

### 26.6 「我的」里的 OK 键统一

- 面板里的行、卡片、开关、按钮、返回箭头全部换成 `MeWidgets.meClickable`（`clickable` + 显式认 `DirectionCenter / Enter`），不再依赖各固件对 OK 的分发方式。

---

## 27. v3.3：预约落盘与到点提醒、关于·诊断页（2026-12-06，真机实测）

### 27.1 预约：从「内存里的假预约」到「落盘 + 到点提醒」

- 以前 `bookings` 是 `remember`，退出即丢，也没有任何提醒。
- 新增 `TvBookingStore`（`data/TvBookings.kt`）：`prefs "tv.bookings"` 里存 JSON 数组，字段 = 节目 id / 频道 id / 台名 / 标题 / 起止 / 已提醒时间；超过 60 条或结束 12 小时后自动清。
- 节目单里的「预约」「取消预约」「录制（先落预约）」都走同一份存储，面板上的「已预约 N」实时刷新。
- 到点提醒（`TvLive`）：每 10 秒检查一次，开播前 30 秒到开播后 10 分钟内触发一次；顶部浮出横幅「预约提醒 · 还有 N 秒开始 / 《节目》/ 台名」，**OK 切台、返回稍后**；提醒期间播放层不接收按键，避免误触。
- 限制（也写进了「关于」页）：只在拾光运行时提醒；应用被彻底关掉不做后台唤醒。
- 实测（root 直改 prefs 造一条 40 秒后开播的预约 → 冷启动）：

```
12:43:22 [预约] 载入 1 条
12:43:32 [预约] 提醒《测试预约节目》CCTV-2 财经
```

### 27.2 关于·诊断页

- 新增 `TvDiag`（`data/TvDiag.kt`）：内存环形 300 行 + 按天落盘 `files/diag/luma-yyyyMMdd.log`，只留 3 天。
- 已接入的埋点：`起播`（耗时/线路）、`卡顿`（第几次/时长/线路）、`看门狗`（换线）、`换线`（太慢导致）、`请求失败`（状态码/DNS/超时）、`录制`（开始/结束/字节）、`预约`（新增/载入/提醒）。
- 「我的 → 关于」：版本 / 系统 / 设备 / 架构 / 屏幕、日志文件数与大小、目录路径、最近 40 行（等宽字体）、刷新 / 清空。
- 这样以后「某个台卡」，用户自己打开这一页就能看到是分片慢、403 还是换过线，不必再连 adb。

### 27.3 实测

- 安装后冷启动：`[预约] 载入 0 条`、`[起播] 4489ms line=1 …` 正常写入。
- 造预约后冷启动：`载入 1 条` → 10 秒后 `提醒…`，只提醒一次（`notifiedAt` 已落盘）。
- 日志文件：`/data/data/ai.luma.android.tv/files/diag/luma-20261206.log`。

---

## 28. v3.4：iPhone 影院能力盘点与 TV 端影院方案（2026-12-06，待拍板）

> 本章是「照着手机端做 TV 端影院」的决策底稿。盘点结论全部来自代码核对（不是设计稿），
> 每条都标了落点文件；§28.4 是给产品拍板的多选项，选定后把结论补进 §28.5 再开工。

### 28.1 iPhone / iPad 影院：代码级盘点

**信息架构（iPhone）** — `Sources/LumaMobileUI/PhoneCinemaView.swift`

| 层 | 实现 |
| --- | --- |
| 顶部频道条 | `推荐 / 电视剧 / 电影 / 短剧 / 综艺`（`pinnedChannels`，第 159 行）+ 额外频道 |
| 默认落地页 | 竖滑流「首页」（内部键 `__feed`，第 153 行），不是「推荐」 |
| 频道页 | 一个频道 = 一份配方（列数、卡片比例、排序），不是简单列表 |
| 筛选 | 抽屉（644–1262 行）：地区 / 类型 / 年份 / 必看 / 来源 / 排序 |
| 源页 | 站点浏览 + 详情 + 播放（`MobileSourceViews.swift`） |

**推荐页编排（纯本地规则，无 AI）** — `Sources/LumaMobileKit/MobileCinemaHome.swift`

- 入口 `build`（121 行），Hero 8 张；下面 9 个横排，顺序固定：
  `热搜 → 豆瓣榜 → 多源精选 → 专属推荐 → 猜你喜欢 → 热播榜 → 最新榜 → 高分榜 → TMDB 高分`（`buildSections` 308–408 行）。
- 聚合键：`MobileHotKey.normalize` 把跨源同名片子并成一条；`score = (源数-1)×30 + rankBonus(≤12) + 新鲜度(1 天 12 / 3 天 8 / 7 天 4)`（171–222 行）。
- 每栏 `railMinimum = 6`：全页不重复优先，凑不够 6 条才允许跨栏复用，避免出现「只剩两张卡」的残栏（324–346 行）。
- 「专属推荐 / 猜你喜欢」是口味分：多源重合 +6、搜索词命中 +8-0.8×序、看过该源 +1.5、看过该片 -4，再叠 `score×0.01 + 评分×0.05`（434–476 行）。

**频道页配方** — `Sources/LumaMobileKit/MobileChannelHome.swift`

- 每个频道一套 Recipe（455–478 行）：电视剧 3 列竖版、电影 2 列横版、纪录片单列大图、短剧竖屏双列。
- 排序按频道内 `score`（278–285 行），不是全局一个序。

**详情与多源聚合** — `Sources/LumaMobileUI/MobileSourceViews.swift`

- 详情页头部：剧照轮播 + facts chips + 评分（豆瓣 > TMDB > 站点）。
- 多源栏（1563–1615 / 3139–3255 行）：最多再问 **9 个源**（`maxForeignSources=9`），两段式（先并发搜索出片名对上的 + 记实测延迟，再补集数），给每个源打「**最全 / 最快**」。
- `switchTo` 原地换源（1748–1764 行）；`foreignEpisodes` 补齐其它源的集数（944–948 行）。
- 明确没有：收藏 / 想看、相关推荐、演职员可点进、评论。

**播放** — `Sources/LumaMobileUI/MobilePlayer.swift`

- HLS 走本机回环中继 `HLSRelay` 补 UA/Referer（`makeItem` 361–393 行）；仅内嵌字幕轨；0.5×–2×；仅 AirPlay；PiP。
- 进度每 15 秒写一次 `MobileProgressStore`（585–592 行）；**进度只在本机**，没有跨端同步。
- `AVPlayerItemDidPlayToEndTime`（488–498 行）只做收尾，**不自动下一集**；`advanceToNextLine` 只服务直播。
- **VOD 播放失败不自动换源**。

**源管理与缓存**

- 源：导入 JSON / 技能码 / 启停 / 删除。**没有测速、没有排序、没有编辑**。
- 缓存 `MobileCache`：封面 400MB/60 天、目录 80MB/14 天、EPG 60MB/7 天，过期按龄裁；`MobileCatalogCache` 空页不缓存、详情内存 5 分钟。

**一句话结论**：手机端影院 = 「多源聚合 + 规则编排的推荐页 + 频道配方 + 分段选集」，强在**内容发现与聚合**，弱在**播放容错**（不换源、不自动连播）与**个人化**（无收藏、无同步）。

### 28.2 TV 端现状差距

- [TvCinemaShelf.kt](file:///Users/lijialong/Documents/gitlab/photos/Luma.Android/tv/src/main/kotlin/ai/luma/android/tv/TvCinemaShelf.kt) 只是骨架：3 排写死「待接入 N」，只有一个 `focusable` 锚点，`PosterSlot` 无点击、无焦点态。
- [TvApp.kt](file:///Users/lijialong/Documents/gitlab/photos/Luma.Android/tv/src/main/kotlin/ai/luma/android/tv/TvApp.kt#L123-L142) 已有 8 个影视分类（Movies/Series/Variety/Documentary/Concert/Anime/Animation），但全部落到同一个 `TvCinemaShelf`，没有频道配方。
- 播放侧已具备点播能力：[TvPlayer.kt](file:///Users/lijialong/Documents/gitlab/photos/Luma.Android/tv/src/main/kotlin/ai/luma/android/tv/player/TvPlayer.kt) 的 `isLive=false` 已支持左右 ±10s、进度、字幕、倍速、换线。
- 遥控器约束仍在：Z9X 的 OK 不进 `clickable`，影院卡片必须走 `Modifier.meClickable`。

### 28.3 可直接复用的 core 能力（不用重写）

| 能力 | 落点 |
| --- | --- |
| 源模型（UA/Referer/Cookie/海报比例/headers） | [Catalog.kt](file:///Users/lijialong/Documents/gitlab/photos/Luma.Android/core/src/main/kotlin/ai/luma/android/core/Catalog.kt#L61-L97) `CatalogSource.fromHost` |
| 苹果 CMS V10 适配（分类/列表/搜索/详情/选集） | [Catalog.kt](file:///Users/lijialong/Documents/gitlab/photos/Luma.Android/core/src/main/kotlin/ai/luma/android/core/Catalog.kt#L127-L180) `MaccmsProvider` |
| 局域网下发的影院源清单 | [LocalSourceStore.kt](file:///Users/lijialong/Documents/gitlab/photos/Luma.Android/core/src/main/kotlin/ai/luma/android/core/LocalSourceStore.kt#L12) `cinema` |
| 播放器（点播/直播双模、换线、看门狗、埋点） | `TvPlayerSurface(isLive=false)` |
| 诊断日志 | `data/TvDiag.kt`（本轮已接起播/卡顿/换线/请求失败） |

差距主要在**编排层**（跨源归并、栏目配方、推荐打分）、**展示层**（海报墙 + 详情 + 选集）与**续播**。

### 28.4 待拍板选项（拍板后填 §28.5）

| # | 决策点 | A | B | C |
| --- | --- | --- | --- | --- |
| 1 | 首页形态 | Hero + 横向片单（贴手机推荐页） | 竖滑流单列大卡（贴手机「首页」） | 左侧分类栏 + 右侧内容栅格（贴 iPad 三栏） |
| 2 | 多源聚合强度 | 单源直连，选源进 | 跨源归并 + 「最全/最快」标 + 原地换源（对齐手机） | 在 B 上再加播放失败自动换源 |
| 3 | 详情与选集 | 简版：简介 + 一条选集条 | 分段 tab（正倒序/跳集）+ 补集（对齐手机） | 再加「继续看到第 N 集」定位 |
| 4 | 超越手机端补齐 | VOD 自动换源 | 自动下一集 | 收藏 / 想看 |
| 5 | 源管理 | 只启停 / 删除 | 加测速与排序 | 全量：编辑、导入 JSON、技能码 |
| 6 | 分类筛选维度 | 只按分类 | + 年份 / 地区 | + 类型 / 评分类徽章 / 排序 |

### 28.5 拍板结论（2026-12-06 用户多选确认）

| # | 决策点 | 结论 |
| --- | --- | --- |
| 1 | 首页形态 | **Hero + 横向片单**：顶部大图轮播（8 张），下面横排；遥控器左右横扫，不做 iPad 三栏、不做竖滑流 |
| 2 | 多源聚合 | **聚合 + 「最全/最快」标 + 原地换源**（对齐手机，`maxForeignSources=9` 两段式） |
| 3 | 详情与选集 | **分段 tab + 补集 + 跳集**，并加「继续看到第 N 集」定位 |
| 4 | 超越手机端 | **自动下一集 + VOD 播放失败自动换源 + 收藏/想看**（三项全做） |
| 5 | 搜索与筛选 | **搜索 + 完整筛选**：地区 / 年份 / 类型 / 排序；地区只列源里真实存在的 |
| 6 | 内置影院源 | **StreamSource/Luma-网络影院.json 的 10 个源全上**（含 FoFo / 爱看片片 / Kubb 三个非 maccms，需要移植 iOS 的 `FoFoCatalogProvider` / `IKanPPCatalogProvider` / `IYFCatalogProvider`） |
| 7 | 源管理 | 与电视源同构：内置随包、设置里可启停 / 删除 / 恢复默认 / 测速排序（用户授权「创意实现」，按此做，可再改） |

用户补充原话：「针对 TV 端的各种补充可以继续，然后栏目啥的、筛选啥的都创意实现，然后可以用 StreamSource 这里的影院像电视那样先内置进去」。

### 28.6 下一阶段实现拆解（待开工）

**阶段 1：能出片单（数据打通）**

1. `Luma.Android/tv/src/main/assets/luma_cinema.json` ← 复制 `StreamSource/Luma-网络影院.json`（10 项，scope=networkCinema）。
2. `tv/data/TvBundledCinema.kt`：仿 [TvBundledSources.kt](file:///Users/lijialong/Documents/gitlab/photos/Luma.Android/tv/src/main/kotlin/ai/luma/android/tv/data/TvBundledSources.kt) 用 org.json 读出 `HostCatalogSource` 列表（`kind` 保留 maccms/fofo/ikanpp/iyf）。
3. `core` 补三个适配器：把 iOS 的 `FoFoCatalogProvider` / `IKanPPCatalogProvider` / `IYFCatalogProvider` 按 `MaccmsProvider` 的接口移植到 `core/catalog/`。
4. `tv/cinema/TvCinemaRepository.kt`：合并顺序 = 主机下发源 > 内置源 + 本机导入源，按 baseURL 去重；`ProviderRegistry` 按 `kind` 分发；统一超时与失败降级（单源失败不影响整页）。

**阶段 2：能看（版面与详情）**

5. 重写 [TvCinemaShelf.kt](file:///Users/lijialong/Documents/gitlab/photos/Luma.Android/tv/src/main/kotlin/ai/luma/android/tv/TvCinemaShelf.kt)：Hero 轮播 + 横排海报，`Modifier.meClickable` 处理 OK 键；列表页按 §30.1 / §30.2 的海报网格实现（角标 + 激活圈 + 可设列数）。
6. 栏目：不照搬手机 9 栏，TV 端收敛为「继续观看 / 多源精选 / 热播 / 最新 / 高分 / 收藏 / 按频道」；打分沿用手机公式 `(源数-1)×30 + 排名加成 + 新鲜度`。
7. 详情页：按 §30.3 的「图2 + 图3 整合」布局实现（左海报与进度、中信息与演职员、右选集与选中集详情卡、来源卡带最全/最快）。
8. 筛选抽屉 + 搜索页：地区/年份/类型/排序（客户端过滤），跨源搜索按片名归并。

**阶段 3：看得顺（播放容错与个人化）**

9. 自动下一集：`TvPlayerSurface` 播完回调 → 找下一集（优先当前源，失败换源）。
10. VOD 失败自动换源：起播超时 / 连续卡顿 → 按「最快」顺序切下一个源，复用现有看门狗与 `TvDiag` 埋点。
11. 收藏/想看：`TvCinemaFavoriteStore`（prefs JSON），首页给「我的收藏」一排，详情页可收藏。
12. 播放进度：`TvCinemaProgressStore` 按「源 id + 条目 id」记集号与秒数，进详情自动定位。**不做跨端同步**（手机端也没有）。

**验收标准**

- 冷启动进「电影」能出真实海报墙，不再是「待接入 N」。
- 任一影片详情能看到 ≥2 个源，标出最全/最快，可原地换源起播。
- 播完自动进下一集；人为断源能自动切到另一源。
- 收藏后回到首页能在「我的收藏」看到；重进详情能定位到上次那集。
- 遥控器全流程不出现「按了没反应」（OK / 返回 / 上下左右都能走）。

## 29. v3.5：影院八项体验收口与播放器解耦（2026-12-06，真机实测）

> 承接 §28 的拍板结论，这一轮把「影院」从骨架做成可用：缓存、栏目自定义、搜索筛选、历史、我的浮层、点播播放器独立调优。

### 29.1 影院与电视/图库彻底分开

- 顶栏改为「按模式给栏目」：影院模式下只有 `推荐 / 电影 / 剧集 / 综艺 / 纪录片 / 演唱会 / 动漫 / 动画片 / 短剧 / 体育`，
  **不再出现电视、图库、本地、网盘**；本地影院与图库仍走各自独立入口。
- 新增 `TvSection.Short / Sports` 两个影院栏目，图标与频道映射同步补齐。
- 从影院顶栏点「电视」以外的项会主动关掉直播层，避免「选了栏目还停在直播」。

### 29.2 聚合缓存（内存 + 磁盘）与清理

- 新增 `cinema/TvCinemaCache.kt`：首页与各栏目第一页落盘（卡片按 key 去重、栏目只存 key 列表），
  冷启动先铺上次的片单，再后台刷新。
- 新增 `TvCinemaMemory`：进程内按栏目记住上一次结果，切走再切回是**瞬时**的。
- 「我的 → 播放与缓存 → 影院片单」显示「N 份 · x.x MB」，可一键清空（同时清内存）；
  台标与封面仍在同一页的「台标与封面」里清 Coil 两级缓存。

### 29.3 栏目自定义（参考 iOS）

- 「我的 → 影院栏目」：OK 显示/隐藏，左右调整顺序，「恢复默认栏目」一键还原。
- 结果写 `cinema.tabs`（`TvSection.name` 逗号串），顶栏**立即**生效；正停在被隐藏的栏目上时自动落回第一个可见栏目。
- 实测：隐藏「体育」后顶栏立刻少一项，重启后仍保持。

### 29.4 首页更丰富（不自动播放）

- 在原有「继续观看 / 我的收藏 / 多源精选 / 热播 / 最新 / 高分」之外，新增三栏：
  `刚刚上新（3 天内）`、`冷门高口碑（单源且 ≥7 分）`、`多集连看（有集数的片）`。
- 这三栏全部从已拿到的聚合结果里本地挑，**不增加任何请求**，不影响首屏速度。
- 不做抖音式自动播放：TV 端保持「静止片单 + 遥控器选择」。

### 29.5 搜刮源配置（TMDB / 豆包）

- 「我的 → 搜刮与智能」：TMDB（API Key / 语言 / 地区）+ 豆包（API Key / 模型），
  单行输入弹层（BasicTextField），Key 打码显示、只存本机。
- 现阶段是**配置层**：字段已落 `TvPrefs`，请求侧尚未接（下一轮接 TMDB 海报/评分与豆包补全）。

### 29.6 播放进入观看记录

- 点播播放时同时写两份：`TvCinemaProgressStore`（影院续播）+ core `TrailStore`（观看记录）。
- `TrailEntry` 新增 `itemID`，历史条目能回查详情；「观看记录 → 点一条」会切到在线影院并直接打开那部片的详情，
  选集光标落在**上次那一集**，按 OK 即从原进度续播。

### 29.7 顶栏与内容双向切换

- 内容区在「头部动作条」上再按一次上 → 焦点交回顶栏（`focusTabSignal` 计数，由顶栏自己 requestFocus，
  避免跨组件共享 FocusRequester 的静默失败）；顶栏按↓回到内容。
- 影院栅格页同样支持：筛选条再按上 → 顶栏。

### 29.8 展示速度优化

- 归并 / 打分 / 排栏从主线程移到 `Dispatchers.Default`；缓存读写走 `Dispatchers.IO`。
  之前一次冷启动在主线程序列化几万条字段直接 ANR，现已消除。
- 修掉「频道页只有 1 部片」：苹果 CMS 的分组节点 `t=组id` 在多数站只返回 1 条（实测量子资源），
  改为**翻混合首页按 `type_name` 分流**；实测量子「电影」从 1 部变成 450 部。
- 栅格从 6 列 118dp 固定宽改为 8 列自适应铺满，1280dp 屏不再右侧留一大片空白。

### 29.9 点播播放器独立调优

- 缓冲与失败判定与直播分开：点播 `4s / 40s / 400ms / 900ms`，起播更快、抗抖更厚；
  点播全部线路失败的判定从 60 秒缩到 **12 秒**，交外层换源。
- 音频按「电影」声明 `AudioAttributes`，AC3/EAC3 解码成 5.1 PCM 时按多声道输出。
- 新增点播专属控制：**倍速 0.5×–2×**（1 → 1.25 → 1.5 → 2 → 0.75 → 0.5 循环）、**内嵌字幕开关**。
- 原有：左右 ±10s、进度条、音轨、画面比例、自动下一集、失败自动换源、15 秒落盘进度。

### 29.10 「我的」改成覆盖层

- 去掉内容区的 `padding(end = panelWidth)`：设置面板现在**盖在**影院/图库之上（带遮罩），
  不再挤压片单，也不会因为宽度变化整屏重排。

### 29.11 实测记录

| 项 | 结果 |
| --- | --- |
| 推荐页 | 57 部、9 个源全在线，Hero + 继续观看 + 多源精选 |
| 电影频道 | 450 部，8 列铺满，筛选条 `类型 / 年份 / 排序` |
| 栏目自定义 | 隐藏「体育」→ 顶栏即时少一项，重启保持 |
| 我的浮层 | 内容不再被挤压，`影院栏目 / 搜刮与智能` 两行已在首页 |
| 观看记录 | 24 条（含影院续播），可回详情并定位上次那一集 |
| 缓存清理 | 「影院片单 N 份 · x.x MB」可清空 |

### 29.12 尚未完成

- 点播起播与「失败自动换源」的真机长测（本轮测的那条 CDN 自身超时，判定逻辑已收紧到 12 秒）。
- TMDB / 豆包只做了配置，搜索请求与元数据合并还没接。
- 搜索页的中文输入（Z9X 输入法）需要再走一遍。
- 频道页可以再做「相邻栏目预取」，进一步把切 tab 压到 0 等待。

## 30. v3.6：影院列表角标 / 激活圈 / 列数 与详情三栏（2026-12-06，真机验证）

> 按用户给的三张参考图落地：列表要自动角标 + 选中激活圈 + 可设列数；详情页按「图2 桌面版 + 图3 手机版」整合。

### 30.1 海报卡片与自动角标（图1）

| 区域 | 规则 |
| --- | --- |
| 卡面 | 2:3 竖版海报，圆角 12dp，底部 45° 渐变（透明 → 黑 78%）压住文字 |
| 左上角标组 | 小胶囊横排，间距 4dp，11sp 白字 + 黑 55% 底，**自动出、提不到就不显示**：画质标 `4K / 1080P / HDR / DV / 60fps / 50fps`；载体标 `多盘 / 本地`（在线源一般不显示） |
| 角标优先级 | 位置只有两个时取 `4K > DV > HDR > 60fps`；超过两个折叠成 `…`（对齐图1 的「D…」「1…盘」） |
| 右上角 | `★ 7.1`，一位小数；优先级 豆瓣 > TMDB > 站点 `vod_score`；都没有则整块不画 |
| 底部两行 | 第一行标题 14sp SemiBold 白，单行省略；第二行 11sp 白 70%：剧集 `年份 · N 集 · 最新 SxxExx`，电影 `年份 · 时长 · 已完结` |

角标来源说明：maccms 的 `vod_remarks` 里确实带 `HD / 更新至 / 完结 / 60fps` 这类字样，画质 `4K/HDR/DV` 多数源不给，需要从 remark 与片名正则提取；**提不到就不显示，不猜**。

#### 30.2 网格、激活圈与列数设置

- **选中激活圈**：外扩 2dp 主题色环 + 外发光，卡片放大 1.06，底部信息行提亮到 100%；未选中不加任何描边（图1 是未选中态，选中态按这个补）。
- **列数可设**：默认 **6 列**（1920 宽、边距 48、间距 16，单卡约 272×408），可选 `4 / 5 / 6 / 7`；落 `prefs "tv.cinema.columns"`，改列数时按当前选中项索引重算位置，焦点不丢、不跳回顶部。
- 列表整体纵向滚动 + 分页加载，不是一排一个 `LazyRow`；顶部保留图1 那种统计条（`4K / 1080P / 已看 / 未识别`），在线源只保留能算出来的项。
- 遥控器：左右换卡、上下换行、到边界自动翻页；OK 进详情；返回退上一级。

#### 30.3 详情页（图2 桌面版 + 图3 手机版整合）

TV 16:9 三栏：

| 区域 | 内容 |
| --- | --- |
| 左栏（约 380dp） | 大竖版海报（带左上角标）+ 剧照轮播圆点 `1/5` + 「已看 X / N 集」进度条 |
| 中栏（弹性） | 类型标签 + `2026 · 1 季 · 40 集`；大标题；按钮组「继续播放 S01E01 / 预告片 / 跳过片头 114s」；简介（3 行 + 展开）；元信息两行网格（首播 / 季数 / 集数 / 画质 · 帧率 / 类型 / 语言 / 国家 · 平台）；演职员（导演 + 5 个圆头像 + 名字，`点头像看作品`） |
| 右栏（约 520dp） | 选集网格（16:9 剧照 + 角标 `第 N 集 / 上次看到 73% / 未看 / 播放 S01E02`）+ 选中集详情卡 |

- 右上角：`TMDB 6.9 · 5 人评分` + `已完结` 徽章。
- 来源条（图3）：`来源 4 个站点` + `用最全的 量子资源 →`；源卡显示 `名称 / N 集 / 267 ms / ✓`，并打 `最全` `最快` 徽章。
- 剧集头：`共 28 集 · 看到第 1 集 · 补 1 集` + `↑ 从第 1 集` + `定位到 1 集`。
- 选中集详情卡（图2 浮层）：`第 2 集` + `上次看到 41%`；集标题；已看进度条 + `剩余 17 分钟`；简介；`HDR` / `1.77 GB · 网盘`；底部提示「点一下选中，再点一下播放」。
- 焦点：首焦点落在「继续播放」；上下顺序 `按钮组 → 简介 → 元信息 → 演职员 → 来源 → 选集`；左右在容器内走；返回先收详情卡再退详情。
- 「点一下选中、再点一下播放」在 TV 上等于：第一次 OK 显示集详情卡，第二次 OK 起播。

### 30.4 实现（本轮已落地）

| 项 | 落点 | 做法 |
| --- | --- | --- |
| 角标数据 | `cinema/TvCinemaModels.kt` | `CinemaCard` 加 `qualities / year / episodeCount / metaLine`，全部由 `remark + updatedAt + hits.episodeCount` 推导，**不改缓存格式**；`CinemaBadges` 正则认 `4K / 2160P / DV / HDR / 60fps / 50fps / 蓝光` |
| 海报卡 | `TvCinemaShelf.kt` `PosterCard` | 左上角标组（源数用强调色）、右上评分、底部渐变里两行（片名 + `年份 · N 集 · remark`），卡片改用 `PosterBadge` |
| 激活圈 | 同上 | 选中时 1.06 倍缩放 + 外扩 2dp 强调色圈（`animateFloatAsState` 过渡），未选中留透明占位，切换不跳动 |
| 列数可设 | `TvPrefs.cinemaColumns` + `CinemaGridScreen` | 默认 6 列，可选 4/5/6/7/8；筛选栏新增「列数」chip，改完落 `prefs "cinema.columns"`，光标索引保持不变 |
| 详情三栏 | `TvCinemaDetail.kt` | 左栏海报 + 22sp 标题 + 评分/年份/集数/源数 + 「已看 X / N 集」进度条 + 「继续播放 · 第 N 集 / 收藏 / 跳集」；右栏「来源 N 个站点 · 可补 X 集」+ 源卡 + 选集头 + 选中集信息条 + 16:9 选集卡（带「看到 x%」角标） |
| 焦点模型 | 同上 | 改为三段：`0 按钮 → 1 来源 → 2 选集`，上下跨段、左右段内；选集列数 10 → 6，格子更大更好像素 |

### 30.5 顺带修掉的问题

- **网络返回空会把缓存片单清空**：频道页/推荐页拉回空结果时不再覆盖已有缓存，至少留一屏可看。
- **影院源失败没有证据**：`TvCinemaRepository` 在首页与栏目失败时写 `TvDiag`（`[影院失败] 首页 · 量子资源 · …`），以后「影院没片」可自证。
- **点播长按左右加速没有 repeatCount**：`TvPlayer` 原来引用的 `nativeKeyEvent` 在本机 Compose 版本里不存在（编译不过），改成按 400ms 间隔自己数连按次数，10→20→40→80 秒阶梯仍然保留。

### 30.6 实测与已知问题

- 编译通过：`./gradlew :tv:compileDebugKotlin`、`:tv:assembleDebug`。安装到 Z9X（192.168.0.91）后：
  - 电影频道 6 列满屏，左上角标（60fps/HDR/4K/50fps/蓝光）与右上评分位置正确，片名与 `2026 · 40 集` 压在渐变上；选中卡有蓝色激活圈。
  - 详情页左栏标题/按钮/来源卡/选集头排版正常，首焦点落在「播放」。
- **本机网络环境限制**：这台 Z9X 走了 Clash 代理，10 个影院源全部 TLS 被重置（`Connection closed by peer` / `SSL handshake aborted`），所以线上的真实海报与剧集没法在这次验证；上面的截图是用本地构造的缓存数据验证版式，验证后已删除该缓存。
- 待复查：从详情按一次返回时出现过一次直接回到芝杜桌面（预期是回片单），需要再复现确认是按键时序还是 `BackHandler` 重复消费。
- 尚未做：剧照轮播（源里没有剧照）、演职员头像（只有 `导演/主演` 文本）、跳过片头（源不提供片头时长）。

## 31. v3.7：空态根治、顶栏收口、频道/筛选入口上移（2026-12-06，真机验证）

### 31.1 为什么「明明有片却显示还没有影片」

| 原因 | 说明 |
| --- | --- |
| 空态没区分「还没回来」与「确实没有」 | `CinemaGridScreen` 只要 `cards.isEmpty()` 就画「电影还没有片」，而首次进入、换筛选、换频道时这一瞬间必然为空 |
| 首源未回也照样判空 | 任意一个源返回局部结果就 `loading=false`，其余 9 个源还在路上 |
| 单源超时 8–12 秒 + 只 2 个并发 | 10 个源最坏要 40–60 秒才收完，期间空态文字一直挂着 |
| 搜刮与内容抢资源 | `filters()` 与 `channelPage()` 各自打一次 `sources()` 主机会话（4 秒超时），筛选 chip 比片单还慢 |

### 31.2 这一轮的修法

- **骨架屏**（`CinemaSkeleton`）：占位卡 + 呼吸动画，标题写「正在合并 X 片单」和「3/10 个源 · 先回来的先铺」；不再用整页转圈。
- **合并进度**：`home()/channelPage()` 新增 `onProgress(done,total)`，每回来一个源就推一次。
- **已有片单不被覆盖**：网络返回空时保留缓存/上一次结果；已铺满时头部只加「正在补充 x/y 个源」。
- **失败源补拉一次**：首轮失败的源在后台按顺序再试一次，成功就增量并入并刷新（不阻塞首屏）。
- **搜索 chip 移除**：顶栏右侧本来就有放大镜，筛选条从「源管理」开始。
- **诊断**：`[影院失败] 首页 · 量子资源 · Connection closed by peer`，以后「影院没片」能自证。

### 31.3 角标与已看

- 多源角标：左上第一枚「N 源」，强调色（和参考图「3 源可播」同位置）。
- 状态角标：`完结`（remark 含「全 N 集/完结」）/`新`（3 天内更新）/`连载`，与画质角标同排。
- 已看：卡片底部一条 2dp 进度条，第二行前缀「看到 x%」（数据来自 `TvCinemaProgressStore`，按归并 key 匹配）。
- 4K 专区：新增 rail，只收 remark 里真写了 `4K/2160P` 的片。

### 31.4 顶栏收口 + 两个面板

- 顶栏：纵向内边距 14→8dp，去掉左侧「拾光」品牌字；右上角改为 `主机名 + 🎬影院源数 + 📺电视列表数 + 🖼图库条目`，为 0 的项不占位；主机没报数时用内置清单兜底（实机显示 🎬10 📺8），不再出现「0 项」。
- 入口上移：tab 行最左「频道」、最右「筛选」（`TvTopBar` 新增 `onChannels/onFilters`，焦点链 `频道 → tabs → 筛选 → 搜索 → 我的`）。
- 频道面板（`TvCinemaPanels.kt`）：我的频道（OK 置顶 / 菜单键 隐藏 / 恢复默认）、精选频道（OK 加入）、首页排版（紧凑·留白）。
- 筛选面板：地区 / 类型 / 年份 / 排序，点一下立即生效，底部「重置 / 完成」；组多时可滚动（焦点走到哪组就滚到哪组）。
- 「我的 → 影院栏目」已删除，`TvMePanel` 不再有重复入口；内容区与顶栏的栏目列表共用同一份 `cinemaTabs`。

### 31.5 实测

- 冷启动进影院：顶栏变矮、无「拾光」、右上 `MacBook Pro 🎬10 📺8`；推荐 57 部，Hero 蓝色激活圈在第一张。
- 切「电视剧」时出现骨架屏「正在合并 电视剧 片单 · 正在连接影院源…」。
- 「频道」面板：我的频道 10 项、首页排版紧凑/留白、恢复默认/完成均正常。
- 电影频道栅格显示「完结」角标与 `列数 5 列`（可调 4–8 生效）。
- 待实测：筛选面板的遥控器走位（面板结构已编译通过，实机只验证到打开/关闭）。

### 31.6 尚未完成

- **精选频道现在是空的**：栏目池只有 `TvSection` 那 10 个，已经全在「我的频道」里。要像参考图那样有「少儿 / 知识 / 音乐 / 资讯 / 游戏 / AI 短剧 / 电影解说 / AI 漫剧」等，需要引入「站点真实分类频道」这一新类型（`TvSection` 枚举表达不了），这是下一步。
- **自由拖拽排序**：现在是「OK 置顶 + 菜单键隐藏」，没有图2 那种拖拽换位（遥控器拖拽体验差，暂时这样）。
- **系列片**：`mergeKey` 已经把「第 N 季」并进同一条，但没有保留原始片名做「系列聚合」，所以暂未做系列片频道。
- 演职员头像、剧照轮播、跳过片头仍缺数据源。

---

## 32. v3.8：文案通用化、三入口图标组、演职员作品页、频道扩充与拟物筛选（2026-12-06，编译通过，待真机）

### 32.1 文案去直播化

电视只是四种形态之一（电视 / 影院 / 本地影院 / 图库），退出页与引导不再只讲直播：

| 位置 | 旧 | 新 |
| --- | --- | --- |
| `TvExitCurtain` 标题 | 退出拾光？ | 现在退出吗？ |
| 退出页副标题 | 下次从首页开始 | 下次从入口页开始 |
| 退出页参数 | `channelLabel` | `resumeLabel`，按形态传台名 / 栏目名 / 本地影院 / 图库 |
| 引导·技能码 | 直播源与影院源就导进来了 | 电视频道与影院片源就导进来了 |
| 引导·第三步 | 直播源与影院源自动导入 | 电视频道与影院片源自动导入 |
| 引导·副说明 | 不连主机也能看直播与本地片库 | 不连主机也能看电视、影院与本地片库 |
| 我的·开机 | 电视上通常希望一开机就是直播 | 一开机就落回上次看到的地方 |
| 我的·退出 | 记住上次的台 / 下次打开回到这一台 | 记住上次的位置 / 回到这一台、这一栏 |
| 关于·空日志 | 去看一会儿直播 | 看电视或影院跑一会儿 |
| 主机同步提示 | 图库、片库与直播源都已同步 | 图库、电视频道与影院片源都已同步 |

### 32.2 顶栏三入口：图标胶囊组 + 焦点链

- 原「频道」「筛选」是两段文字、搜索在右侧，三个入口分散且与「我的」争焦点。
- 现在合成一个图标胶囊（`TopEntryCluster`）：频道＝四宫格、筛选＝推子、搜索＝放大镜；聚焦项强调色填充 + 图标反色，整组只有焦点环。
- 焦点链：`胶囊组 → tabs → 我的`；从左端第一个 tab 按左回到胶囊，从「我的」按左回到最后一个 tab，中间不再有第二个搜索按钮抢位。
- 关掉「我的」/ 搜索时把焦点还给发起它的位置（`meOpen/searchOpen` 的 `LaunchedEffect`），不再飘到最近持有焦点的栏目上。
- 非影院形态没有频道/筛选，胶囊里只剩搜索，位置保持一致。

### 32.3 演职员：真头像 + 作品列表 + 多层返回

- 详情 facts 里的「主演 / 导演 / 编剧」拆成 `CastMember`，详情左栏新增一排头像；焦点分区扩为 `0 按钮 / 3 演职员 / 1 来源 / 2 选集`，上下串起来，走到演职员时左栏自动下滚。
- 头像：`TvTmdbPeople` 用「我的 → 搜刮」里的 TMDB Key 按姓名搜人，取 `profile_path` 并落盘（`luma.tv.tmdb.people`）；没 Key / 搜不到时用姓名派生的色相 + 首字圆片，不阻塞详情。
- 点头像进「人物作品页」：
  - 先站内多源搜索演员名，找到的片**能直接点开详情、能播**；
  - 站内没有才退到 TMDB `combined_credits`，点某部片时再按片名搜站内，找到就开详情，找不到明说「影院源里暂时没有《…》」。
- 页面栈（`TvCinemaRoute`）：`详情 → 人物作品 → 作品详情`，返回逐层退（作品详情 → 人物作品 → 原详情 → 片单），每层都保留原状态。

### 32.4 影院背景与强调色融合

`CinemaAmbient`：左上角强调色散光（径向渐变）、一道斜向「放映光」、底部再压一层同色。全部由 `palette.accent` 派生，换强调色时整块背景跟着换；用在影院片单、详情、人物作品三处。

### 32.5 频道扩充：策展 + 站点真实分类

- 策展频道：新增 `演唱会 / 少儿 / 音乐 / 资讯 / 游戏 / 解说`，`CinemaChannel` 与 `TvSection` 同步扩，`sectionIcon` 各自配图标（QueueMusic / ChildFriendly / MusicNote / Newspaper / SportsEsports / RecordVoiceOver）；默认顶栏不动，全部进「精选频道」等用户自己加。
- 站点分类：`TvCinemaRepository.siteCategories()` 合并各源分类树叶子标题（去重、去掉「电影/电视剧/综艺」这类泛化名），频道面板新增第三组「站点分类」；点一个即按该分类跨源取片（`typePage`），临时频道不占顶栏 tab，换栏目自动退出。
- 频道面板现在是四组：我的频道 / 精选频道 / 站点分类 / 首页排版，焦点走到哪组滚到哪组。

### 32.6 筛选面板：放映机推子台

- 标题改「放映机 · 筛选台」，底部实时显示「放映参数 · 内地 / 科幻 / 2020 年 / 最热」。
- 地区 / 类型：竖直推子（`FaderBank`），每档一根带刻度的槽，选中的滑块压到底部。
- 年份：胶片卷轴（`ReelRow`），上下齿孔由 Canvas 画。
- 排序：三档机械拨杆（`LeverRow`），杆头停在当前挡位。

### 32.7 待真机确认

- 顶栏胶囊组在 960dp 下的宽度与 tab 起点的视觉衔接。
- 演职员头像在有 TMDB Key 时的真实加载速度（10 个并发、单个 6 秒超时）；没 Key 时的首字圆片观感。
- 站点分类的实际条目质量（不同站点同名分类的合并是否符合预期）。
- 推子/胶片/拨杆在真实遥控器上的走位与焦点环是否清楚。

---

## 33. v3.9：点播慢源并行预取 + 换线不丢进度（2026-12-12，真机验证）

### 33.1 现场与定量（同一部片，同一台 Z9X）

`女子奇袭队` 第 01 集（无水印源，`v15.*.m3u8`，1080p）：

| 观测项 | 数值 | 来源 |
| --- | --- | --- |
| 片源码率 | 2 秒/片、454KB ≈ 1.82Mbps，清单只有一档 `2000k_1080` | 拉清单实测 |
| 单连接下分片耗时 | 59 片，中位 1756ms，25 片 >2s，7 片 >3s，最长 3694ms | `logcat -s LumaPlay` 的 `load …ms type=1` |
| 播放结果 | 00:14:41–00:16:20 卡顿 #1–#10，触发「太慢：60 秒内卡 2 次」 | `luma-20261212.log` |
| 同批 6 片串行 / 6 路并行 | 16.3s / **3.2s**（≈2.0Mbps → 6.8Mbps） | 同出口 curl 实测 |
| Mac 单连接拉单片 | 1813ms，250KB/s | 同上（排除盒子网络问题） |

结论：源站按**单连接**限速在 2Mbps 左右，而内容码率 1.82Mbps，顺序拉分片永远贴着欠载线。加并发才是解，换解码器/调缓冲都无效。

### 33.2 改动

| 文件 | 改动 |
| --- | --- |
| `tv/player/VodPrefetchRelay.kt`（新增） | 点播 HLS 起本机回环 relay：改写清单为 `127.0.0.1`，5 路并发预取 48 片（≈96s）窗口；播放器顺序读本机分片。只接管「未加密 TS 的 HLS 点播」，AES-128 / `EXT-X-MAP` / `BYTERANGE` / 直播清单 / 非 m3u8 一律返回 null 退回直连 |
| `tv/player/TvPlayer.kt` | 点播 HLS 优先用 relay 地址；`resumeTarget` 在每次重装播放器前记录当前位置，READY 后续接（原来只有首次 `startPositionMs` 会恢复，换线必回 0）；单线路点播卡顿不再原地重播，改为提示切源，60 秒内卡满 6 次交外层自动换源 |
| `tv/TvCinemaDetail.kt` | 记录最近一次播放位置，`switchToNextSource()` 用它续接（原来用 `current.startMs`）；`onSlowLine` 弹「这条片源偏慢，可在换源里换一条」 |

### 33.3 真机验证（2026-12-12 01:18 与 01:34，重启设备后复测）

- `[预取] 接管 1368 片 / 710 片 · 并发 5 · port=…`，播放器后续 `load start type=4 http://127.0.0.1:PORT/p.m3u8` —— relay 生效。
- 预取速率：起播后 9 秒下完 30 片（3.3 片/秒），复测时 5 秒再下 30 片（6 片/秒）；单连接时是 0.57 片/秒。
- 连续播放 3 分 30 秒（01:34:24「续接 482969ms」起）：**卡顿只有 1 次、3619ms，且发生在起播 4 秒内**（预热还没下完第一片），之后 0 次。改前同一片源 2 分钟卡 10 次。
- 起播：4265ms / 6610ms / 6851ms（改前同片 10951ms），其中约 1–2 秒是 relay 拉主清单 + 子清单。
- 续接：上一段 90 秒播放停在 8:03，重进从 8:03 起播（`续接 482969ms`），进度保存与续接正常。
- 环境提示：第一轮测试时 `uiautomator` 与 `input` 被固件 FORTIFY 问题反复打崩、`com.zidoo.vfdservice` 每 20 秒 ANR，导致 `loadavg` 冲到 47、App 主线程 148%（栈在 Compose 重组）；`/data/anr` 中另有一次是装包后 dex 校验占主线程。**重启设备后** `loadavg` 1.8–2.8、App 主线程 3.2%，同一条片即稳定。与本改动无关。
- 验证用包：`:tv:assembleRelease` 已更新到 `dist/Luma-TV-0.1-release.apk` 并装回 Z9X。

### 33.4 待观察

- 断网/源站换域名后 relay 的失败回退（当前是 502 → 走播放器既有重试，重试会重建 relay 并重新拉清单）。
- 拖动到很远处时的按需下载（`demand()` 会把取片游标直接跳到目标片，中间不补）。

---

## 34. v3.10：点播 P0 参数收口（2026-12-12，真机验证）

依据 [电视端播放参数对照与合理性审计](../playback/tv-playback-parameters-2026-12.md) 的 P0 三项：

| 改动 | 原值 | 新值 | 落点 |
| --- | --- | --- | --- |
| 点播出画所需缓冲 | 400ms | **3.9s**（2 秒分片攒两片）；回看 `forceHLS` 仍 400ms | `TvPlayer.kt` LoadControl（`remember` 键加入 `forceHLS`） |
| relay 等分片上限 | 25s | **10s**；上游 connect 8s→6s、read 20s→10s | `VodPrefetchRelay.kt` |
| 分片失败重试 | 无（一次失败永久标死） | **2 次、间隔 1 秒**，仍失败才标死并记 `[预取] 分片 N 重试 i/2` | 同上 `download()` |

实测（release 包，Z9X，`bdzybf22` 源 1279 片）：

- `[预取] 接管` 后起播 `3832ms`（换掉“出画 400ms”后起播略增，属预期）。
- 连续播放 3 分 35 秒：**卡顿 0 次**。改前同条件每次起播 4 秒内必有一次 3.6–5.6s 卡顿。
- 预取 480 片时 `loadavg` 2.47，主线程无堆积。
- 失败重试与等待上限属故障路径，本轮未构造 5xx 场景，仅代码级验证。

---

## 35. v3.11：点播 P1 参数收紧 + 续播起播点（2026-12-12，部分真机验证）

依据同一份参数对照文档的 P1 四项，以及 P1 联调中暴露的两处续播损耗：

| 改动 | 原值 | 新值 | 落点 |
| --- | --- | --- | --- |
| 点播播放器重试 | 2 次 / 300ms（与直播共用） | **1 次 / 800ms**；直播仍 2 次 / 300ms | `TvPlayer.kt` `DefaultLoadErrorHandlingPolicy` + `getRetryDelayMsFor` |
| 点播判死窗口（整轮重试） | 12s | **20s** | `TvPlayer.kt` `recoveryWindow` |
| 点播慢线阈值 | 800ms / 60s | **1500ms / 90s**（日志文案改成动态秒数） | `TvPlayer.kt` `slowCostMs` / `slowWindowMs` |
| 变体选择依据 | 码率区间 | **先按 `RESOLUTION` 高度 ≤1080，再取码率最高**；全 4K 才退最低码率 | `VodPrefetchRelay.kt` `pickVariant` |
| relay 起播点 | 固定从第 0 片预取 | **`startAt(positionMs)`** 从续播目标分片开始 | `VodPrefetchRelay.kt` / `TvPlayer.kt` |
| 续播起播方式 | 从头 READY 后 `seekTo` | **`setMediaSource(source, resumeTarget)`** 直接以目标秒数起播 | `TvPlayer.kt` |

真机观测（debug 包，Z9X）：

- 变体日志按分辨率选档生效：`[预取] 接管 928 片 · 800p/1211kbps · 并发 5 · port=40789`、`[预取] 接管 1380 片 · 1080p · 并发 5`。
- 源站 200 + HTML 错误页被 TS 同步字节校验拦下，出现 `[预取] 分片 N 重试 1/2 · 不是 TS`，不再污染整条流。
- 续播旧路径实测仍有一次二次缓冲：起播 6345ms 之后 4.6s 卡顿 → 已改成 `setMediaSource(source, resumeTarget)`。
- **干净复测（12:31，重启盒子后只走一次续播，无其他注入）**：`多喜一家人` 第01集（魔都资源）按跨源进度 1089.5s 起播，日志为
  `[预取] 接管 953 片 · 1080p/1560kbps · 并发 5 · port=33289` → `[起播] 8068ms` → 之后 45 秒内只有 `[卡顿] #1 11ms`、`#2 17ms`（毫秒级抖动，非秒级卡顿）。
  退出后进度落盘 1116620ms（起播点 + 实际播放约 27s），确认是从目标分片一次性起播，不是从头 READY 再 seek。**二次缓冲消失**。
- 复测遗留：起播 8068ms 仍偏慢，时间花在 relay 拉清单 + 从目标分片首片下载 + 播放器解码初始化，属于首次起播成本，不是二次缓冲。
- 另一处待优化：`云初令` 的魔都 800p 变体（1377 片）整条清单的分片都不是 TS（首字节 `0xFF`/`0xCE`/`0xD5`），relay 按设计逐片重试 2 次再放弃，播放器拿到 `502` 后连环换源（百度 → 鸭鸭），约 30 秒才落到可用源。TS 校验与换源兜底都正确，缺的是「连续 N 片判非 TS 就整条放弃 relay」的快速失败。
- 待复测项：①~~续播起播是否只剩一次缓冲~~（已验证）；②4K 片源的多档清单是否稳定选到 1080p；③`[源太慢]` 与 `[卡顿]` 条数变化。

---

## 36. v3.12：离开播放层释放播放器（2026-12-12，真机验证）

现象：从「电视」直播用四宫格切到「在线影院」，影院界面上来了，直播声音还在后面继续放。

根因：`TvPlayerSurface` 的播放器是 `remember(playerGen, soundMode, isLive, forceHLS, pictureMode)` 建的，只有这几个键变化时才 release 旧的；**整个播放层被移除（切模式、退出详情页）时，最后那只 ExoPlayer 没人 release**。原来的 `DisposableEffect(Unit)` 只 `shutdownNow()` 了异步 release 的线程池，播放器本身还活着，音频继续输出。

| 改动 | 落点 |
| --- | --- |
| 离开播放层时释放最后一只播放器：`onDispose` 先同步 `pause()` 立刻止声，再把 `release()` 交给后台线程 | `TvPlayer.kt` 播放器创建段 |
| 线程池 `shutdownNow()` → `shutdown()`，让刚提交的 release 跑完再退出；release 仍不在主线程等，避免 AudioTrack 卡死时 ANR | 同上 |
| 诊断日志：`离开播放层，释放播放器 id=… live=…` / `已释放播放器 id=…`，与已有的 `新建播放器 id=…` 配对 | 同上 |

真机验证（debug 包，Z9X）：

- 直播 → 在线影院：`新建播放器 id=89320781 live=true` → `离开播放层，释放播放器 id=89320781` → `已释放播放器 id=89320781`（约 7ms）；`dumpsys audio` 里该音轨停在 `paused`，之后没有新的 `started`。
- 点播播放中连按两次返回退出详情页：`新建播放器 id=243192944 live=false` → 同样打印释放两行，音轨停止。
- 冷启动重新进入电视层会按原来的逻辑新建播放器并正常起播。

---

## 37. v3.13：菜单键语义统一（2026-12-12，真机验证短按路径）

两个现象都出在同一个快捷键上：影院模式下长按菜单键开不出四宫格；详情页按菜单键弹出来的不是「我的」，而是「跳集」数字键盘。

根因：

- 影院 / 本地 / 图库共用的根节点，只在「没有抽屉、没有面板、**没有详情页**」时才把菜单键交给 `onMenuKey`（短按我的 / 长按四宫格），详情页一开整条被跳过。
- 详情页自己又把菜单键接成了「跳集」。

改法：

| 改动 | 落点 |
| --- | --- |
| 详情页打开时菜单键仍归主壳：短按开「我的」、长按开四宫格 | `TvApp.kt` 根节点按键分发（去掉 `!detailOpen` 条件） |
| 详情页不再占用菜单键；「跳集」保留在操作条与季 / 分段旁的胶囊里 | `TvCinemaDetail.kt` 去掉 `Key.Menu → jumpOpen` |
| 详情页上关掉「我的」后把焦点还给详情页：顶栏（含头像）被详情页藏了，没有入口可还 | 新增 `detailRefocus` 信号：`TvApp.kt` → `TvCinemaShelf` → `TvCinemaDetail.kt` 复用原来的抢焦点循环 |

验证（Z9X，debug 包）：

- 影院详情页按菜单键：右侧「我的」停靠栏打开，不再出现跳集键盘。
- 关掉「我的」后按上下键，详情页焦点与滚动正常响应（焦点没有掉到背后的片单上）。
- 长按 550ms 的四宫格与电视 / 片单页共用同一套 `onMenuKey`，未单独复测（adb `input keyevent --longpress` 只能按住 500ms，压不到阈值）。

## 38. v3.14：冷启动深链修复 + 「我的」首页去噪（2026-12-12，按用户要求未上真机）

### 38.1 冷启动深链 `luma://watchnext?key=…` 不生效

现象：`launch.tv=false`、`mode=cinema` 时，带深链参数冷启动仍落回直播层。

根因在 `TvApp.kt`：

```kotlin
val watchNextKey = TvWatchNextDeepLink.pendingKey
LaunchedEffect(watchNextKey) {
    val key = TvWatchNextDeepLink.consume() ?: return@LaunchedEffect   // consume 把 pendingKey 置空
    ...
}
```

`consume()` 一执行，`pendingKey` 从字符串变成 `null`，`LaunchedEffect` 的 key 随之变化，**协程在 `resumeTrail()` 之前就被取消**。所以只有「key 已经存在、启动时又恰好是第一帧之外」的偶发路径能生效。

改法（`TvApp.kt`）：key 固定为 `Unit`，用 `snapshotFlow` 盯住 `pendingKey`，拿到值再 `consume()`，协程不再因为清空被打断。

```kotlin
LaunchedEffect(Unit) {
    snapshotFlow { TvWatchNextDeepLink.pendingKey }
        .filterNotNull()
        .collect { key ->
            TvWatchNextDeepLink.consume()
            val entry = withContext(Dispatchers.IO) {
                runCatching { TrailStore(context).all().firstOrNull { it.key == key } }.getOrNull()
            }
            if (entry == null) TvDiag.add("深链", "找不到足迹 · $key")
            else { TvDiag.add("深链", "${entry.kind} · ${entry.title}"); resumeTrail(entry) }
        }
}
```

顺带加了 `[深链]` 诊断行（`files/diag/luma-yyyyMMdd.log`），下次排查一眼能看出是「没收到 key」还是「收到但找不到足迹」。

### 38.2 「我的」首页去掉所有二级标题与说明文字

用户反馈一屏十行、灰字把标题挤小，全删：

| 位置 | 处理 |
| --- | --- |
| 各页页头副标题 | `TvMePage` 枚举删掉 `subtitle` 字段，页头只画标题 |
| 「继续观看 / 视听偏好」分组说明 | 去掉常驻 hint，只在继续观看为空时留一句「还没有进度记录」 |
| 「接入与设置」一级分组标题 | 整条删除，行直接排在分隔线下面 |
| 行内说明（主机 · 技术扫码 · 网盘… 等） | `MeListRow` 删掉 `detail` 参数，只留图标 + 标题 + `›` |

### 38.3 新手引导改成横条

「关于」之后追加一条同款 `MeListRow(title = "新手引导", icon = AutoAwesome)`，点进去重播引导；仍走原来的 `onReplayOnboarding()`，不动已有设置。

### 38.4 「继续观看」卡片：图内文字移除 + 类型胶囊

- 图里不再画剧集名 / 电视台名，无封面时只留一枚 22% 透明度的淡图标（直播 `LiveTv` / 影视 `Movie`）。
- 名字与集名移到图下方小字（`title · subtitle`），原本就是这个位置，保持不变。
- 左上角新增半透明胶囊，取值规则（`trailBadge()`）：
  - `kind=live` → 正在播「直播」（带红点），否则「回看」
  - `kind=cinema` → 集名含「期」＝「综艺」；多集＝「电视剧」；其余＝「电影」

### 38.5 构建

- `:tv:assembleDebug` / `:tv:assembleRelease` 均通过，仅有修改前就存在的两条 Coil `ExperimentalCoilApi` opt-in 警告。
- 产物已更新：`dist/Luma-TV-0.1-release.apk`。
- 按用户要求本轮未上 Z9X 验证，深链与「我的」首页改动待下一轮真机确认。

---

## 附录 A：本次实测命令

```sh
ADB=/usr/local/share/android-commandlinetools/platform-tools/adb

# 连接与授权
$ADB connect 192.168.0.91:5555
$ADB devices -l
$ADB root
$ADB shell id

# 系统
$ADB shell 'getprop | grep -i zidoo'
$ADB shell 'getprop | grep -iE "hdr|dolby|vision|atmos|dts"'
$ADB shell 'wm size; wm density'
$ADB shell 'pm list features'

# 显示与 HDR
$ADB shell 'dumpsys display' | grep -iE 'hdr|displayinfo|real |density|refresh'

# 解码器
$ADB shell 'ls -l /vendor/etc/media_codecs*'
$ADB shell 'cat /vendor/etc/media_codecs*.xml' | grep -iE 'dolby|ac3|eac3|dts|truehd|hevc|av1'

# 音频
$ADB shell 'dumpsys media.audio_policy' | grep -iE 'hdmi|encoded|formats|channel'
$ADB shell 'dumpsys media.audio_flinger'
$ADB shell 'grep -n -B8 -A14 "AUDIO_DEVICE_OUT_HDMI" /vendor/etc/audio_policy_configuration.xml'

# 电源
$ADB shell 'settings get global stay_on_while_plugged_in'

# 界面回归（Z9X）
$ADB shell input keyevent 20                    # DOWN
$ADB shell input keyevent 4                     # BACK
$ADB shell input tap 960 675                    # 点击「连接主机」
$ADB exec-out screencap -p > /tmp/tv.png
$ADB shell dumpsys window | grep mCurrentFocus
```

## 附录 B：关键原始输出

```
List of devices attached
192.168.0.91:5555      device product:thor32 model:Z9X device:thor32 transport_id:1

ro.product.cpu.abi=armeabi-v7a
ro.build.version.sdk=28
ro.build.type=userdebug
ro.build.tags=test-keys
ro.debuggable=1

Physical size: 1920x1080
Physical density: 240
supportedModes 60 / 50 / 30 / 25 / 24 fps

zidoo.tv.dv=1
persist.zidoo.dv.on=0
zidoo.tv.hdr10=1
zidoo.tv.hlg=1
zidoo.tv.hdr10plus=0

OMX.dolby.vision.dvhe.st  type=video/dolby-vision
OMX.dolby.vision.dvhe.dtr type=video/dolby-vision
OMX.dolby.vision.dvav.se  type=video/dolby-vision
OMX.realtek.video.dec.hevc
OMX.realtek.video.dec.av1

audio/ac3, audio/eac3, audio/dts, audio/dts-hd

Output thread ... type 0 (MIXER)
  HAL format: 0x1 (AUDIO_FORMAT_PCM_16_BIT)
  Channel count: 2
  flags 0x2 (AUDIO_OUTPUT_FLAG_PRIMARY)
  Standby: yes

uid=0(root) gid=0(root) context=u:r:su:s0
```

## 附录 C：外部参考

- [Guide: How to enable Developer options on RTD1619DR based Zidoo Player](https://www.mcbluna.net/wp/guides/guide-how-to-enable-developer-options-on-rtd1619dr-based-zidoo-player/)
- [Guide: How to root your RTD1619DR based Zidoo player](https://www.mcbluna.net/wp/guides/guide-how-to-root-your-rtd1619dr-based-zidoo-player/)
- [芝杜 ROOT 工具下载及使用教程](https://www.zidoo.tv/Support/support_guide/guide_target/uXoirEESmeVKKmVViAFMcQ==.html)
- [Z9X 产品页](https://www.zidoo.tv/Product/index/model/Z9X/target/1vhOLOoLZ3NKKmVViAFMcQ==.html)