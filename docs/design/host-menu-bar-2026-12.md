# 多端访问 · 菜单栏常驻与审批设计（2026-12）

开启「多端访问」后，关闭主窗口不退出进程，服务继续监听；菜单栏承担状态、统计、审批与退出的全部职责。本文定义这套常驻形态的边界、界面与实现改动。

配套界面稿：[host-menu-bar-2026-12.html](host-menu-bar-2026-12.html)

## 1. 结论与边界

- **关窗 ≠ 退出**：最后一个窗口关闭时，若主服务在跑则保留进程；退出只由菜单栏的「退出拾光」或显式 ⌘Q 触发。**未开启多端访问时不驻留**：关掉最后一个窗口即彻底退出。
- **Dock 图标默认保留**：不切 `NSApplication.setActivationPolicy(.accessory)`。SwiftUI 下切换策略会重建窗口与菜单，稳定性风险大于收益；点 Dock 恢复主窗口即可。
- **可选「仅保留菜单栏」**：面板里提供开关（`luma.host.menubar.only`）。开启且多端访问在跑时，关掉主窗口后切到 `.accessory`，Dock 里不留图标；打开拾光或关掉多端访问时切回 `.regular`。仅在「多端访问开启」时生效，避免出现既无窗口又无菜单栏入口的隐形进程。
- **主窗口仍是唯一图库界面**：菜单栏只做控制面，不做浏览、不做缩略图、不做播放。
- **无人值守默认拒绝**：没有人在电脑前时，任何连接请求都不得自动放行。

## 2. 现状盘点

| 能力 | 现状 | 位置 | 结论 |
| --- | --- | --- | --- |
| 关窗不退出 | 已实现，条件为 `aiBusy || hostOn` | `Sources/Luma/App/LumaApp.swift` `applicationShouldTerminateAfterLastWindowClosed` | 沿用，补「⌘Q 确认」 |
| 菜单栏面板 | 已实现：开关 / 地址 / 配对码 / 待审批 / 登录项 | `Sources/Luma/Features/Host/HostMenuBarView.swift` | 重构信息架构 |
| 连接审批 | `NSAlert.runModal()` 弹窗 | `HostServerController.presentPairApproval` | 改为非激活浮窗 + 队列 + 超时 |
| 待审批队列 | 数组保留，但无超时、无上限 | `HostAuthService.pendingApprovals` | 补超时与丢弃策略 |
| 在线设备 | 只有 `lastSeen`，无在线判定 | `HostDeviceStore` | 用 60 秒窗口推导，不新增长连接 |
| 请求与流量统计 | 无 | — | 新增内存计数器 |
| 端口冲突 | 静默改用新端口 | `HostServerController.start` | 改为状态上报 |
| 睡眠 / 换网 | 仅 15 秒 TXT 对账 | `HostServerController.startAdvertising` | 补唤醒与网络变化处理 |

## 3. 生命周期三态

<svg width="100%" viewBox="0 0 880 250" role="img" aria-label="生命周期状态机">
  <defs>
    <marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
      <path d="M 0 0 L 10 5 L 0 10 z" fill="#8B8379"/>
    </marker>
  </defs>
  <g font-family="-apple-system, PingFang SC, sans-serif">
    <rect x="20" y="46" width="210" height="92" rx="14" fill="#FFFFFF" stroke="#E0DBD3"/>
    <text x="40" y="76" font-size="13" font-weight="600" fill="#1B1815">前台</text>
    <text x="40" y="98" font-size="11" fill="#605952">主窗口可见，服务运行</text>
    <text x="40" y="116" font-size="11" fill="#8B8379">菜单栏图标同步状态</text>

    <rect x="334" y="46" width="226" height="92" rx="14" fill="#FFFDF9" stroke="#C9A46B" stroke-width="1.4"/>
    <text x="354" y="76" font-size="13" font-weight="600" fill="#1B1815">驻留</text>
    <text x="354" y="98" font-size="11" fill="#605952">窗口关闭，进程保留</text>
    <text x="354" y="116" font-size="11" fill="#8B8379">服务、广播、审批、统计在线</text>

    <rect x="664" y="46" width="196" height="92" rx="14" fill="#FFFFFF" stroke="#E0DBD3"/>
    <text x="684" y="76" font-size="13" font-weight="600" fill="#1B1815">退出</text>
    <text x="684" y="98" font-size="11" fill="#605952">停止监听与广播</text>
    <text x="684" y="116" font-size="11" fill="#8B8379">释放进程，令牌保留</text>

    <path d="M230 92 H326" stroke="#8B8379" stroke-width="1.3" marker-end="url(#arrow)"/>
    <text x="238" y="82" font-size="10" fill="#8B8379">关闭最后一个窗口</text>

    <path d="M560 76 C610 76 610 58 656 58" stroke="#8B8379" stroke-width="1.3" fill="none" marker-end="url(#arrow)"/>
    <text x="566" y="48" font-size="10" fill="#8B8379">菜单栏「退出拾光」</text>

    <path d="M560 110 C610 110 612 128 656 128" stroke="#8B8379" stroke-width="1.3" fill="none" marker-end="url(#arrow)"/>
    <text x="566" y="148" font-size="10" fill="#8B8379">⌘Q（有在线设备时确认）</text>

    <path d="M326 76 C276 76 276 58 230 58" stroke="#8B8379" stroke-width="1.3" fill="none" marker-end="url(#arrow)"/>
    <text x="226" y="38" font-size="10" fill="#8B8379">点 Dock / 打开拾光</text>

    <path d="M120 138 V180 H780 V138" stroke="#C9A46B" stroke-width="1.2" fill="none" stroke-dasharray="4 4" marker-end="url(#arrow)"/>
    <text x="336" y="200" font-size="10.5" fill="#8B6654">「退出」必须停监听、停广播、关闭端口；「暂停」只停监听，配对令牌与设备表全部保留</text>
  </g>
</svg>

| 状态 | 主窗口 | 监听端口 | Bonjour | 已配对令牌 | 进入方式 |
| --- | --- | --- | --- | --- | --- |
| 前台 | 可见 | 开 | 广播 | 有效 | 正常启动 |
| 驻留 | 已关闭 | 开 | 广播 | 有效 | 关闭最后一个窗口 |
| 暂停 | 任意 | 关 | 停 | 有效 | 菜单栏「暂停服务」 |
| 退出 | — | 关 | 停 | 有效（落盘） | 菜单栏退出 / ⌘Q |

## 4. 菜单栏面板

### 4.1 信息架构

面板宽度 336pt（现有 330pt 同量级，便于放下统计三列），视觉沿用现有 `HostMenuBarView` 的圆角卡片语言，只重排信息优先级。**配色只用系统语义色**：文字取 `labelColor / secondaryLabelColor / tertiaryLabelColor / quaternaryLabelColor`，分隔取 `separatorColor`，强调取系统强调色 `Color.accentColor`，状态取 `systemGreen / systemOrange / systemRed`，磨砂底是 `ultraThinMaterial` + `windowBackgroundColor` 半透明。不写死任何色相，深浅色、高对比度与自定义强调色都由系统负责。

| 区块 | 内容 | 数据来源 | 刷新 |
| --- | --- | --- | --- |
| 状态头 | 图标、标题、状态胶囊、主开关 | `isRunning` + 新增 `serviceState` | 事件驱动 |
| 统计条 | 在线设备、待审批、今日请求、上行速率与累计 | 新增 `HostMetrics` | 2 秒轮询 |
| 待审批 | 设备名、IP、验证码、倒计时、允许/拒绝 | `pendingApprovals` | 1 秒倒计时 |
| 在线设备 | 设备名、当前动作、最近活跃 | `pairedDevices` + `lastSeen ≤ 60s` | 5 秒 |
| 连接地址 | 局域网地址 + 复制 | `connectionAddress` | 网络变化时 |
| 配对码 | 二维码（`luma://pair?addr=…&code=…`）+ 6 位数字码 + 倒计时 + 复制码 / 复制链接 | `pairingCode` | 1 秒倒计时 |
| 快捷动作 | 生成配对码、暂停服务 | 现有方法 | — |
| 最近事件 | 配对成功/拒绝、端口冲突、客户端报错，保留 20 条 | 新增 `HostEventLog` | 事件驱动 |
| 底部 | 登录时自动启动、仅保留菜单栏、打开拾光、主机设置 | 现有 | — |
| 退出 | 页脚右侧红色胶囊按钮（有在线设备时二次确认） | 现有 | — |

### 4.2 统计口径

统计只服务于「有没有人在看我的图库」，不做运营报表，因此全部内存计算、不落库、不跨天持久化。

- **在线**：`lastSeen` 在 60 秒内即视为在线。现有请求驱动的时间戳够用，不引入 WebSocket / SSE。
- **今日请求**：`/v1` 全路由计数，按本地日 00:00 清零，保留最近 24 小时的分钟桶用于画趋势线。
- **上行流量**：响应体字节累加，分「元数据 / 缩略图 / 原片」三类展示，避免把缩略图的流量误读成有人在下载原片。
- **待审批**：`pendingApprovals.count`，同时驱动图标红点。

### 4.3 图标与红点

- 图标用品牌小标「外环 + 六边形光瞳」的矢量 template（18pt），不再直接缩放 App 图标：1024 的彩色圆盘缩到状态栏只会糊成一团，template 还能跟随菜单栏明暗自动着色。
- 待审批时在图标右上角叠一枚红点，这是后台唯一能主动打断注意力的信号。
- 不切 SF Symbol：图形本身已是品牌标记，避免每次换图标都要重新对形状。
- `accessibilityLabel` 同步播报「正在广播 / 有 1 个待确认」，VoiceOver 与自动化测试都依赖它。

### 4.4 动作语义

| 动作 | 影响 | 是否需要确认 |
| --- | --- | --- |
| 暂停服务 | 停监听、停广播；令牌与设备表保留 | 否 |
| 关闭多端访问 | 同上，并记住偏好不自动启动 | 否 |
| 撤销某台设备 | 该设备令牌作废，其余不受影响 | 否 |
| 退出拾光 | 停服务并终止进程 | 仅当有设备在线 |

### 4.5 图标位置与显示策略

图标落在系统菜单栏**右侧状态区**，与 Wi-Fi、电池、输入法同列，不占左侧应用菜单；顺序由系统接管，用户可按住 ⌘ 拖动，App 不指定像素位置。**图标只在多端访问开启后出现**：关闭多端访问时图标消失、进程退出，不保留任何后台常驻。

状态区通常已经很挤（输入法、网速、聊天工具、电池），因此开启期间也允许把图标藏起来：

| 策略 | 行为 | 适用 |
| --- | --- | --- |
| 开启时显示（默认） | 多端访问开启期间常驻菜单栏；关闭后图标与进程一起退出 | 大多数用户 |
| 不显示 | 开启期间也不占状态区，审批改走系统通知；需要打开主窗口才能配置 | 不想占用状态区 |

兜底规则：选择「不显示」时必须保留系统通知，审批改由通知承接；若通知权限被拒绝，该选项在设置里直接禁用并说明原因，避免请求没有入口。隐藏图标不影响「关窗驻留」。

三个概念相互独立，界面上不能混为一谈：

| 用户动作 | 图标 | 服务 | 审批入口 |
| --- | --- | --- | --- |
| 关闭多端访问 | 消失 | 停；没有主窗口时进程一并退出 | 无（服务已停） |
| 暂停服务 | 保留 | 停监听，令牌保留 | 无（服务已停） |
| 隐藏图标 | 消失 | 照常运行 | 系统通知 |
| 退出拾光 | 消失 | 停 | 无 |

面板收起：点击面板外、按 Esc、或再点一次图标，不设「关闭按钮」，避免与「关闭服务」混淆。

## 5. 连接审批：非激活浮窗

### 5.1 呈现分级

| 场景 | 呈现 | 说明 |
| --- | --- | --- |
| 主窗口在前台 | 设置页内联卡片 + 菜单栏红点 | 不重复出现第二份 |
| 主窗口已关闭 | 非激活浮窗卡片 | 不抢焦点、不切 Space |
| 菜单栏被隐藏 / 人在别处 | 系统通知（通知中心） | 通知里带设备名、IP、验证码，并附「允许 / 拒绝」动作；App 在前台也照常显示 |
| 30 秒无人处理 | 自动拒绝 | 浮窗与通知一起撤掉 |

### 5.2 浮窗参数

| 项 | 取值 | 理由 |
| --- | --- | --- |
| 类型 | `NSPanel` | 独立于主窗口生命周期 |
| styleMask | `.nonactivatingPanel` + `.borderless` | 点击按钮不激活 App |
| level | `.statusBar` | 浮于普通窗口之上，不遮挡全屏视频的播放控制条 |
| collectionBehavior | `.canJoinAllSpaces`、`.fullScreenAuxiliary`、`.stationary` | 全屏 Space 也能看见，不随切换桌面移动 |
| 位置 | 主屏右上角，菜单栏下方 12pt | 与状态项同一视觉动线 |
| 尺寸 | 宽 360pt，高随内容 | 与菜单栏面板同宽级 |
| 并发 | 同时最多 1 张，其余进队列 | 避免叠窗 |
| 队列上限 | 3，超出丢弃最早并记事件 | 防止异常设备刷请求 |

### 5.3 交互与安全

- 展示字段：设备名、来源 IP、6 位验证码、剩余秒数。**允许按钮只在验证码可见时出现**，因为批准的判据是「与设备端显示的数字一致」，这是防中间人的唯一环节。
- 倒计时结束自动调用拒绝，浮窗收起，事件记为「超时拒绝」。
- 允许 / 拒绝都不激活 App，不触发主窗口补开。
- 同一设备 10 秒内重复请求折叠为一条，验证码取最新。
- 锁屏状态下不弹浮窗（系统会遮挡），直接进入排队，超时拒绝。
- 通知动作走同一套审批方法：允许 / 拒绝后立即撤掉浮窗与通知；请求超时、服务停止时也一并清除，避免通知中心留下失效请求。

## 6. 驻留期的系统行为

- **防止被系统回收**：服务运行期间持有 `ProcessInfo.beginActivity(options: [.automaticTerminationDisabled, .suddenTerminationDisabled])`，退出时配对 `endActivity`。
- **App Nap**：15 秒 TXT 对账定时器在后台会被节流，导致换网后手机仍拿到旧 IP。驻留态需要显式声明活动，或改为网络变化驱动而非纯定时。
- **睡眠与唤醒**：监听 `NSWorkspace.willSleepNotification` / `didWakeNotification`，唤醒后重建 Bonjour 广播、复核端口是否仍被占用、刷新 TXT。
- **网络切换**：用 `NWPathMonitor` 替代纯轮询，网络变化时立刻重发广播，秒级生效。
- **端口冲突**：不再静默换端口。记录旧端口、新端口与时间，状态胶囊切到「端口冲突」，面板给出「客户端需重新填写地址」的提示。
- **缓存降级**：关窗 60 秒后释放缩略图解码缓存与预取队列。`store.photos` 不能释放，`/v1` 分页依赖它；数据连接保持打开。
- **窗口补开抑制**：审批、通知、系统激活期间不得自动补开主窗口，见下一节。

## 7. 必须修正的既有问题

1. **审批会连带弹出主窗口**：`presentPairApproval` 调用 `NSApp.activate`，0.4 秒后 `applicationDidBecomeActive` 判断「没有可见窗口」并补开主窗口，后台审批必然把整个图库拽到前台。修法：增加 `suppressAutoReopen` 标志，或把自动补窗收敛为只响应 Dock reopen 与首次启动。
2. **端口冲突静默换端口**：用户与客户端都不知道地址变了。改为状态上报 + 事件记录。
3. **待审批无超时无上限**：服务线程回调可以无限堆积，浮窗只处理一个，其余永远挂着。改为 30 秒超时 + 队列上限。

## 8. 代码改动清单

| 文件 | 改动 | 阶段 |
| --- | --- | --- |
| `Sources/Luma/Services/Host/HostServerController.swift` | 审批队列与超时、`serviceState`、activity token、睡眠唤醒、网络监听、端口冲突上报 | P0 |
| `Sources/Luma/Features/Host/HostApprovalPanel.swift`（新增） | 非激活浮窗与倒计时 | P0 |
| `Sources/Luma/Services/Host/HostNotificationRelay.swift`（新增） | 通知权限、审批通知与「允许 / 拒绝」动作回调 | P0 |
| `Sources/Luma/App/LumaApp.swift` | 补窗抑制、⌘Q 确认、菜单栏品牌小标与红点 | P0 |
| `Sources/LumaHostCore/HostHTTPServer.swift` | 路由计数与字节统计钩子 | P1 |
| `Sources/Luma/Services/Host/HostMetrics.swift`（新增） | 分钟桶计数、24 小时滚动、按类别拆分 | P1 |
| `Sources/Luma/Services/Host/HostEventLog.swift`（新增） | 环形事件缓冲，保留 50 条 | P1 |
| `Sources/Luma/Features/Host/HostMenuBarView.swift` | 面板重排、统计条、在线设备、事件、暂停与退出 | P1 |

## 9. 分期与验收

### P0：正确性

- 窗口关闭后服务不中断，Dock 与菜单栏图标都在。
- 主窗口关闭时发来连接请求：只出现非激活浮窗，主窗口不被拉起，30 秒后自动拒绝。
- 请求同时出现在 macOS 通知中心，通知里带验证码与「允许 / 拒绝」；处理完通知立即消失。
- 系统切换深色 / 浅色后，面板、浮窗、验证码与按钮的对比度都正常，没有固定白底或看不见的文字。
- 端口被占用：菜单栏与面板都能看到「端口冲突」，事件里写明旧/新端口。
- Mac 睡眠再唤醒、切换 Wi-Fi 后，客户端仍能用旧地址连上（广播已刷新）。

### P1：可观测

- 面板能读出在线设备数、今日请求数、上行流量与最近事件。
- 有待审批时图标右上角出现红点，VoiceOver 播报正确。
- 暂停后端口确实关闭，恢复后令牌仍有效，无需重新配对。
- 设置里切换两档显示策略，图标即时出现或消失；「不显示」且通知权限被拒时，该选项禁用并说明原因。
- 关闭多端访问后：图标消失，关掉主窗口即彻底退出进程；重新开启前不残留任何后台服务。

### P2：体验

- ⌘Q 在有在线设备时给一次确认；无设备时直接退出。
- 长时间驻留（关窗 30 分钟以上）内存回落到接近启动后的基线。
- 事件日志可复制导出，便于用户反馈「谁连过我」。