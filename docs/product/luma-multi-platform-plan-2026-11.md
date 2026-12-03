# 拾光多端适配方案（iOS / iPad · 安卓电视 · 安卓手机 · Windows）

> 结论先行：**六端没有一个能「零成本复刻」，但可以「一套服务端 + 多个场景化客户端」**。Mac 图库主机与 `/v1` API（见 [iOS 版可行性报告](luma-ios-feasibility.md)）是全部六端的公共底座，只需建一次；客户端按「iOS / iPad → 安卓电视 → 安卓手机 → Windows」的顺序排队。
>
> 复刻度分四档结论：
>
> | 端 | 优先级 | 复刻度 | 一句话结论 |
> |---|---|---|---|
> | **iOS / iPad** | P1 | 约 90% | **接近完美复刻**——四端中唯一能共享 Swift 代码（LumaCore / Domain / Persistence / AI 四个纯逻辑 target），不是「重写」而是「抽平台条件」 |
> | **安卓电视** | P2 | 观看类约 95%，整理类约 30% | **场景化完美**——砍掉整理与编辑，全力做「海报墙 + 直播 + 网盘观影」，恰是拾光网络模块的最佳载体 |
> | **安卓手机** | P3 | 约 80% | **功能对齐、代码零复用**——Kotlin 全重写；与 iPhone 场景完全重叠，属「覆盖增量用户」而非「覆盖增量场景」，排第三 |
> | **Windows** | P4 | — | **只做主机**——WinUI 3 + C# 实现，不合用 PWA / Tauri 客户端；首版只到「目录图库 + `/v1` 读接口 + 配对」 |
>
> 本文是 [iOS 版可行性报告](luma-ios-feasibility.md)的**扩展而非替代**：该文档论证的 Mac 主机架构、接口草案（§5.2）、配对与安全设计（§5.1、§7.5）全部沿用，本文不再重复，只回答四端之间的排序、矩阵与取舍。
>
> 范围说明（2026-12-01 调整）：本次交付覆盖 **Mac、Windows、iPhone、iPad、Android TV、Android 手机** 六端。Mac 与 Windows 都可作为主机；**Windows 只做主机，不提供客户端形态**；iPhone / iPad / Android TV / Android 手机是客户端。跨端规则见 [六端跨端规则](luma-cross-platform-rules-2026-11.md)。

---

## 1. 需求与优先级

### 1.1 多端排序依据

| 顺序 | 端 | 为什么排这里 |
|---|---|---|
| 1 | **iOS / iPad** | ① 现有工程就是 Swift + SwiftUI，`Package.swift` 加 `.iOS("18.0")` 即可让 LumaCore / LumaDomain / LumaPersistence / LumaAI 四个纯逻辑 target 直接跨平台——四端中唯一的「代码复用」而非「协议复用」；② 苹果生态内 Vision / Core ML / AVPlayer / Keychain 全部同名可用；③ 手机相册回传（R4）只有 iOS 端与 Mac 端管线天然衔接（PhotoKit → 上传 → ImportService）；④ iPad 大屏可完整承载「侧栏 + 网格 + 查看器」三栏桌面心智 |
| 2 | **安卓电视** | ① 拾光的网络影院 / 网络电视 / 网络存储三个模块本质是**家庭观影场景**，10-foot 大屏是它们的最佳载体，甚至比 Mac 更贴合；② 电视交互面极窄（D-pad 焦点 + 确认 + 返回），界面形态收敛为「海报墙 + 播放器」，重写成本在四端客户端中最低；③ Media3 / ExoPlayer 对 HLS、外挂字幕、多音轨、倍速的支持是四端播放器中最成熟的；④ 中国家庭电视多为定制安卓（TCL / 小米 / 海信），侧载分发无审核成本 |
| 3 | **安卓手机** | ① 与 iPhone 场景 100% 重叠（随身浏览 + 回传），不提供增量**场景**，只提供增量**用户**；② 触控重交互 + 相册同步 + 通知进度全套要 Kotlin 重写，成本与 iOS 原生相当但没有代码复用红利；③ 协议与交互范式先在 iOS 上验证成熟再移植，可避免两端返工 |
| 4 | **Windows** | ① macOS 版已完整覆盖桌面生产力场景（打印、多窗口、全局快捷键、文件系统），Windows 是「同场景换机器」，边际收益四端最低；② Swift on Windows 生态不成熟（无 SwiftUI、Foundation 覆盖不全），原生移植等于重写；③ P0 阶段顺手产出的 PWA 已覆盖 Windows 浏览 / 播放的大头，P4 的 Tauri 壳只是补文件拖放与系统集成 |

### 1.2 一条总原则

**六端不做六份客户端，只做一份服务端 + 多个薄客户端。**

所有端的能力上限由服务端决定（查询、缩略图、转码、AI 分析、导入），客户端只做三件事：**渲染、交互、上传**。这直接决定了下文的取舍边界。

---

## 2. 复用底座：一套服务端，四个客户端

### 2.1 架构总览

```svg
<svg viewBox="0 0 960 700" width="100%" xmlns="http://www.w3.org/2000/svg" role="img" aria-label="拾光多端架构：一云四端">
  <defs>
    <linearGradient id="gBrand" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0%" stop-color="#F6B45A"/>
      <stop offset="55%" stop-color="#EF7C5B"/>
      <stop offset="100%" stop-color="#8C6BF2"/>
    </linearGradient>
    <filter id="soft" x="-20%" y="-20%" width="140%" height="140%">
      <feDropShadow dx="0" dy="6" stdDeviation="10" flood-color="#1B1B22" flood-opacity="0.10"/>
    </filter>
    <marker id="arw" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse">
      <path d="M0,0 L10,5 L0,10 z" fill="#6B6B76"/>
    </marker>
  </defs>
  <rect width="960" height="700" fill="#FCFBF8"/>

  <!-- 四个客户端 -->
  <rect x="24" y="40" width="286" height="120" rx="16" fill="#FFFFFF" stroke="#E7E2D9" filter="url(#soft)"/>
  <rect x="24" y="40" width="286" height="6" rx="3" fill="url(#gBrand)"/>
  <text x="44" y="72" font-family="-apple-system, PingFang SC, sans-serif" font-size="14" font-weight="600" fill="#23232B">P1 · iOS / iPad（SwiftUI）</text>
  <text x="44" y="94" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5C584E">复用 LumaCore / Domain / Persistence / AI</text>
  <text x="44" y="114" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5C584E">AVPlayer · PhotoKit 回传 · Keychain 令牌</text>
  <text x="44" y="134" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#9A927F">唯一有代码复用红利的一端</text>

  <rect x="24" y="180" width="286" height="120" rx="16" fill="#FFFFFF" stroke="#E7E2D9" filter="url(#soft)"/>
  <rect x="24" y="180" width="286" height="6" rx="3" fill="url(#gBrand)"/>
  <text x="44" y="212" font-family="-apple-system, PingFang SC, sans-serif" font-size="14" font-weight="600" fill="#23232B">P2 · 安卓电视（Kotlin + Compose TV）</text>
  <text x="44" y="234" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5C584E">D-pad 焦点导航 · 4K HDR 海报墙</text>
  <text x="44" y="254" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5C584E">Media3 / ExoPlayer：HLS · 字幕 · 音轨 · 倍速</text>
  <text x="44" y="274" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#9A927F">观看场景四端最佳；不设删除 / 编辑入口</text>

  <rect x="24" y="320" width="286" height="120" rx="16" fill="#FFFFFF" stroke="#E7E2D9" filter="url(#soft)"/>
  <rect x="24" y="320" width="286" height="6" rx="3" fill="url(#gBrand)"/>
  <text x="44" y="352" font-family="-apple-system, PingFang SC, sans-serif" font-size="14" font-weight="600" fill="#23232B">P3 · 安卓手机（Kotlin + Compose）</text>
  <text x="44" y="374" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5C584E">触控网格 / 查看器 · Coil 缩略图缓存</text>
  <text x="44" y="394" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5C584E">MediaStore / Photo Picker 相册回传</text>
  <text x="44" y="414" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#9A927F">与 iPhone 场景重叠，等 iOS 验证交互范式</text>

  <rect x="24" y="460" width="286" height="120" rx="16" fill="#FFFFFF" stroke="#E7E2D9" filter="url(#soft)"/>
  <rect x="24" y="460" width="286" height="6" rx="3" fill="url(#gBrand)"/>
  <text x="44" y="492" font-family="-apple-system, PingFang SC, sans-serif" font-size="14" font-weight="600" fill="#23232B">P4 · Windows（Tauri + Web）</text>
  <text x="44" y="514" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5C584E">复用 P0 的 PWA 前端 · 键鼠 / 拖放</text>
  <text x="44" y="534" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#5C584E">PWA 本身零成本覆盖 Windows 浏览</text>
  <text x="44" y="554" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#9A927F">HDR / 杜比视界降级 SDR；无原生播放内核</text>

  <rect x="24" y="600" width="286" height="70" rx="12" fill="#F7F5EF" stroke="#E7E2D9"/>
  <text x="44" y="626" font-family="-apple-system, PingFang SC, sans-serif" font-size="11.5" font-weight="600" fill="#23232B">客户端红线（四端一致）</text>
  <text x="44" y="646" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#5C584E">不直连 SQLite · 不挂载图库包 · 不做第二写入者</text>
  <text x="44" y="662" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#5C584E">离线一律「缓存只读副本」，不做离线写</text>

  <!-- 网络 -->
  <rect x="356" y="120" width="230" height="440" rx="16" fill="#FFFDF9" stroke="#E7E2D9" stroke-dasharray="6 5"/>
  <text x="376" y="150" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#23232B">同一协议层</text>
  <text x="376" y="176" font-family="-apple-system, PingFang SC, sans-serif" font-size="11.5" fill="#5C584E">局域网：Bonjour _luma._tcp</text>
  <text x="376" y="198" font-family="-apple-system, PingFang SC, sans-serif" font-size="11.5" fill="#5C584E">外网：Tailscale / Relay</text>
  <text x="376" y="220" font-family="-apple-system, PingFang SC, sans-serif" font-size="11.5" fill="#5C584E">TLS + Bearer Token + Range + ETag</text>
  <text x="376" y="252" font-family="-apple-system, PingFang SC, sans-serif" font-size="13" font-weight="600" fill="#23232B">/v1 接口</text>
  <text x="376" y="278" font-family="-apple-system, PingFang SC, sans-serif" font-size="11.5" fill="#5C584E">query / sidebar / search</text>
  <text x="376" y="300" font-family="-apple-system, PingFang SC, sans-serif" font-size="11.5" fill="#5C584E">thumb / asset / video / hls</text>
  <text x="376" y="322" font-family="-apple-system, PingFang SC, sans-serif" font-size="11.5" fill="#5C584E">PATCH / imports / jobs</text>
  <rect x="376" y="348" width="190" height="88" rx="10" fill="#F7F5EF" stroke="#E7E2D9"/>
  <text x="392" y="372" font-family="-apple-system, PingFang SC, sans-serif" font-size="11.5" font-weight="600" fill="#23232B">同一 PWA</text>
  <text x="392" y="392" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#5C584E">P0 顺手产出，Windows 与</text>
  <text x="392" y="408" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#5C584E">「任何带浏览器的设备」直接可用</text>
  <text x="392" y="424" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#5C584E">协议性能的最早验证场</text>

  <text x="471" y="470" text-anchor="middle" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#9A927F">P0 只服务当前打开的图库</text>
  <text x="471" y="488" text-anchor="middle" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#9A927F">多图库实例化 = P5</text>

  <!-- Mac -->
  <rect x="632" y="40" width="304" height="630" rx="18" fill="#FFFFFF" stroke="#E7E2D9" filter="url(#soft)"/>
  <rect x="632" y="40" width="304" height="6" rx="3" fill="url(#gBrand)"/>
  <text x="652" y="74" font-family="-apple-system, PingFang SC, sans-serif" font-size="15" font-weight="600" fill="#23232B">Mac · 拾光 1.x（图库主机）</text>
  <text x="652" y="96" font-family="-apple-system, PingFang SC, sans-serif" font-size="11" fill="#8A8578">唯一写入者 · 唯一数据源 · 建一次，四端共用</text>

  <rect x="652" y="112" width="264" height="34" rx="9" fill="#F4F1FB" stroke="#E2DCF4"/>
  <text x="664" y="134" font-family="-apple-system, PingFang SC, sans-serif" font-size="12" fill="#3A3A44">LAN Service（NWListener + /v1 路由）</text>

  <rect x="652" y="154" width="264" height="34" rx="9" fill="#FBF7F0" stroke="#EFE7DA"/>
  <text x="664" y="176" font-family="-apple-system, PingFang SC, sans-serif" font-size="12" fill="#3A3A44">LibraryStore / MetadataStore（SQLite）</text>

  <rect x="652" y="196" width="264" height="52" rx="9" fill="#FBF7F0" stroke="#EFE7DA"/>
  <text x="664" y="218" font-family="-apple-system, PingFang SC, sans-serif" font-size="12" fill="#3A3A44">.photoslibrary 图库包</text>
  <text x="664" y="236" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#8A8578">originals · Luma.sqlite · resources</text>

  <rect x="652" y="256" width="264" height="34" rx="9" fill="#FBF7F0" stroke="#EFE7DA"/>
  <text x="664" y="278" font-family="-apple-system, PingFang SC, sans-serif" font-size="12" fill="#3A3A44">ffmpeg 转码 → fMP4 HLS（自适应码率）</text>

  <rect x="652" y="298" width="264" height="34" rx="9" fill="#FBF7F0" stroke="#EFE7DA"/>
  <text x="664" y="320" font-family="-apple-system, PingFang SC, sans-serif" font-size="12" fill="#3A3A44">Vision / SigLIP2 / YOLO 端侧识别</text>

  <rect x="652" y="340" width="264" height="34" rx="9" fill="#FBF7F0" stroke="#EFE7DA"/>
  <text x="664" y="362" font-family="-apple-system, PingFang SC, sans-serif" font-size="12" fill="#3A3A44">ImportService（SHA-256 去重）</text>

  <rect x="652" y="382" width="264" height="34" rx="9" fill="#FBF7F0" stroke="#EFE7DA"/>
  <text x="664" y="404" font-family="-apple-system, PingFang SC, sans-serif" font-size="12" fill="#3A3A44">NetFS / Photos.sqlite（桌面专属，不出 Mac）</text>

  <rect x="652" y="436" width="264" height="120" rx="10" fill="#F7F5EF" stroke="#E7E2D9"/>
  <text x="668" y="460" font-family="-apple-system, PingFang SC, sans-serif" font-size="11.5" font-weight="600" fill="#23232B">服务端一份改动，四端同时受益</text>
  <text x="668" y="482" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#5C584E">· 新增 /v1 能力位 → 各端按需接入</text>
  <text x="668" y="500" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#5C584E">· revision + If-Match → 跨端写冲突统一 409</text>
  <text x="668" y="518" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#5C584E">· 令牌 / 设备白名单 / 限流统一在 Mac</text>
  <text x="668" y="536" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#5C584E">· IOPMAssertion 防睡眠（任一端播放中）</text>

  <text x="668" y="586" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#9A927F">Mac 必须在线：跨公网 WoL 基本不可用，</text>
  <text x="668" y="604" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#9A927F">这是四端共同的可用性前提，</text>
  <text x="668" y="622" font-family="-apple-system, PingFang SC, sans-serif" font-size="10.5" fill="#9A927F">详见 iOS 可行性报告 §7.6。</text>

  <!-- links -->
  <line x1="310" y1="100" x2="356" y2="100" stroke="#6B6B76" stroke-width="1.4" marker-end="url(#arw)"/>
  <line x1="310" y1="240" x2="356" y2="240" stroke="#6B6B76" stroke-width="1.4" marker-end="url(#arw)"/>
  <line x1="310" y1="380" x2="356" y2="380" stroke="#6B6B76" stroke-width="1.4" marker-end="url(#arw)"/>
  <line x1="310" y1="520" x2="356" y2="520" stroke="#6B6B76" stroke-width="1.4" marker-end="url(#arw)"/>
  <line x1="586" y1="240" x2="632" y2="240" stroke="#6B6B76" stroke-width="1.4" marker-end="url(#arw)"/>
</svg>
```

### 2.2 各端技术栈选型

| 端 | 技术栈 | 选型理由 | 被否掉的备选 |
|---|---|---|---|
| iOS / iPad | SwiftUI（与 Mac 同一 SwiftPM workspace），AVPlayer、PhotoKit、Keychain | 唯一能复用 LumaCore / LumaDomain / LumaPersistence / LumaAI 代码的路线；`Package.swift` 加 `.iOS("18.0")` 平台条件即可 | Flutter / RN：放弃全部 Swift 资产，否 |
| 安卓电视 | Kotlin + Jetpack Compose for TV，Media3 / ExoPlayer 播放 | Google 官方 10-foot UI 方案；ExoPlayer 对 HLS / 字幕 / 音轨 / 倍速 / CEA-608 的支持开箱即用 | Leanback（已停止演进）、WebView 套 PWA（D-pad 焦点不可控） |
| 安卓手机 | Kotlin + Jetpack Compose，Media3 + Coil | 与电视端共享 Kotlin 网络层 / DTO / 令牌管理，两端代码可复用约 40% | Flutter：与电视端技术栈分裂，否 |
| Windows | WinUI 3 + C#（.NET 9 + Windows App SDK），只做主机 | 原生系统集成、主机服务同栈、UI 后置不挡协议验证 | Tauri + WebView2 客户端（已废弃该路线）；Swift on Windows（无 SwiftUI）；Kotlin Multiplatform 桌面端（成熟度不足） |

> 共同点：**四个客户端都不包含业务规则**。排序、筛选、去重、转码、识别、导入规则全部留在 Mac 服务端，客户端只消费 `/v1` 结果。这是控制四端维护成本的关键——规则改一处，不用改四处。

### 2.3 与现有代码的复用边界（按端）

| 复用层 | iOS / iPad | 安卓电视 / 手机 | Windows |
|---|---|---|---|
| LumaCore（9 文件纯算法） | 直接复用（target 平台条件） | 重写或移植关键算法（D-pad 焦点序、瀑布流列宽） | PWA 内用 JS 重实现（仅布局类） |
| LumaDomain / PhotoQuery | 直接复用，DTO `Codable` 对齐 `/v1` JSON | Kotlin data class 手工对齐（DTO 先行，接口冻结后一次生成） | TypeScript 类型对齐（PWA 前端） |
| LumaPersistence（SQLite） | 仅 Mac 侧使用；iOS 不链接 | 不使用 | 不使用 |
| LumaAI（模型契约 / 工具定义） | 直接复用 | 只做对话 UI，工具执行全部回传 Mac | 同左（PWA 内嵌对话页） |
| 服务端（`Services/LAN/`、LocalHLSServer 演进） | — | — | — |

> 服务端是**所有端的第一公民**：`/v1` 接口一旦冻结，四端客户端可以并行开发，互不阻塞。

---

## 3. 各端方案

### 3.1 iOS / iPad（P1）

iPhone 与 iPad 共用一个 universal 工程，但交互形态分两套：

| 维度 | iPhone | iPad |
|---|---|---|
| 导航 | 单栏 push + 底部五标签（图库 / 影院 / 电视 / 助手 / 我的） | `NavigationSplitView` 三栏：侧栏 + 网格 + 查看器 + 右上角头像，对齐 Mac 桌面心智 |
| 网格 | 2–4 列自适应，捏合缩放档位 | 4–8 列，支持悬停预览（指针交互） |
| 查看器 | 全屏沉浸 + 上下滑切换信息 / 胶片条 | 浮动查看器或全屏二选一，支持 Stage Manager 多窗 |
| 回传 | PhotoKit 增量 + 后台 URLSession（见 iOS 报告 §6） | 同左（iPad 拍摄与导入诉求更低，共享实现） |
| 特有能力 | 分享扩展（从系统分享面板直接入库）、实况照片原生播放、Apple Pencil 标注（P3 以后） | 键盘快捷键 ⌘F / ⌘1…⌘5、Sidecar 副屏 |

能力对齐目标：iOS 可行性报告 §8 矩阵的 A/B 级全部落地；`D` 级（Photos.sqlite 解析、打印、壁纸、全局快捷键）明确不迁移。

### 3.2 安卓电视（P2）

**定位：家庭观影终点站。** 承载的是「网络影院 + 网络电视 + 网盘观影 + 图库投大屏」四件事，不是完整的图库管理器。

| 模块 | 电视端形态 |
|---|---|
| 网络影院 | 海报墙首页（横向焦点行：继续观看 / 更新日历 / 类型分类），详情页大图 + 剧集列表，选集即播 |
| 网络电视 | 频道墙（分组 + 收藏），EPG 上下文条（按上下键在频道详情与节目单间切换），回看入口 |
| 网络存储 | 目录浏览器收敛为「媒体墙」：只列视频与图片目录，选目录出缩略墙 |
| 图库 | 年份横行 + 人物墙 + 场景墙（焦点卡片大字），点击进全屏放映（幻灯片 + 音乐） |
| 搜索 | 首字母 T9 面板 + 语音输入（`RecognizerIntent`），结果列表 D-pad 导航 |

适配要点：

1. **D-pad 焦点是第一公民**：所有列表必须可聚焦、焦点放大有过渡、长列表支持按住方向键加速滚动；触屏事件只作辅助（部分电视支持触控遥控器）。
2. **发现机制双轨**：同网段用 NSD（mDNS）发现 `_luma._tcp`；**国产电视系统常禁用或限制 mDNS**，必须保留「Mac 上显示 6 位配对码 + IP / 二维码手动输入」路径，且后者是默认路径。
3. **无 GMS 交付**：中国主流电视（TCL / 小米 / 海信 / 创维定制系统）没有 Google Play，分发形态是 APK 侧载 + 官网下载页；不依赖任何 Google 服务（推送、登录、Play 更新）。
4. **播放器直连**：`/v1/hls` 与 `/v1/video` 直接交给 ExoPlayer；HDR（HDR10 / HLG）透传给电视面板，杜比视界 P5 由 Mac 转码时映射为 HDR10（沿用现有 VideoToolbox 管线决策）。
5. **明确不做**：删除 / 恢复入口（误触代价高且电视无「最近删除」心智）、编辑、压缩、导入、打印、人物命名（改为「在手机上命名，电视上浏览」的引导）。

### 3.3 安卓手机（P3）

交互形态与 iPhone 对齐（单栏 + 底部五标签），**首版只做影院 + IPTV 两条内容主线**；网盘与资源站先在影院聚合内消费，不拆独立模块：

| 项 | 安卓实现 |
|---|---|
| 首版模块 | 影院（四来源聚合 + 电影 / 剧集详情全量）、IPTV（直播 / EPG / 回看 / 提醒）、图库（回传 + 编辑副本）、我的 |
| 相册回传 | Photo Picker（`PickVisualMedia`）手动选 + `MediaStore` 增量扫描（READ_MEDIA_VISUAL_USER_SELECTED 权限模型，Android 14+ 分级授权）；大文件走 WorkManager + 前台服务上传（后台不保证执行，定位同 iOS：打开 App 即续传） |
| 电视遥控 | 配对码 + WebSocket D-pad / 键盘 / 语音 / 投屏 / 进度接力；与电视端共用 `/v1/remote` |
| 系统能力 | 开播提醒、画中画、MediaSession、分享入库、Glance 小组件、深链 |
| 外观 | Material You 动态取色 + 边到边 + 折叠屏双栏；影院深色仍用暖金强调 |
| 缩略图 | Coil 磁盘缓存（对齐 `/v1/thumb` 的 ETag / immutable 语义），默认 200 / 600 两档 |
| 播放 | Media3 + MediaSession（锁屏 / 耳机线控 / 车机投送） |
| 通知 | 同步与转码进度走 `jobs` 轮询 + 前台服务通知 |
| 令牌 | EncryptedSharedPreferences / Android Keystore |

详细取舍与详情页逐块规格见 [安卓手机子文档](luma-android-phone-implementation-2026-11.md)。

**排期逻辑**：等 iOS P1 验证完 `/v1` 协议的实战表现（分页性能、冲突频率、弱网行为）与触控交互范式（网格手势、查看器转场），安卓手机端一次做对，避免两端返工。

### 3.4 Windows（只做主机）

**Windows 不做客户端，只做第二台主机。** 详见 [Windows 子文档](luma-windows-implementation-2026-11.md)。

- 技术栈：WinUI 3 + C#（.NET 9 + Windows App SDK），不再走 Tauri / PWA 客户端路线；
- 已落地的主机骨架：目录图库 + `/v1/info` / `pair` / `devices` / `query` / `thumb` + 令牌鉴权；
- 后续顺序：原片直链 → HLS 转码（ffmpeg sidecar）→ 索引与搜索 → 源模型与技能码 → 导入与回传 → 本机 UI 复刻。

Windows 端**明确边界**：只提供 `/v1`，不连其他主机；HDR / 杜比视界取决于本机播放器。Mac 与 Windows 两台主机不自动互相同步图库。

---

## 4. 可行性矩阵

分级沿用 iOS 可行性报告：**A** 完全对齐；**B** 能力对齐、交互重写；**C** 只读或受限；**D** 该端不适用。

> 实施变更（2026-12-01）：下表「Windows」列按旧方案（PWA / Tauri 客户端）编写，**已作废**。Windows 现在只做主机，其能力范围以 [Windows 实现方案](luma-windows-implementation-2026-11.md) 为准；下表只用于 iOS / iPad、安卓电视、安卓手机三端对比。

| 功能域 | iOS / iPad | 安卓电视 | 安卓手机 | Windows（PWA/Tauri） |
|---|---|---|---|---|
| 图库浏览：时间轴 / 四种网格 / 缩放 | A | B（D-pad 焦点版网格） | A | B（Web 网格，无框选） |
| 查看器：渐进加载 / 胶片条 / 信息面板 | A | B（遥控翻页 + 元数据浮层） | A | B |
| 幻灯片 / 回忆放映 | A | A（电视最佳载体） | A | B |
| 搜索 / 筛选 / 排序 | A | C（T9 + 语音，弱筛选） | A | A |
| 相簿 / 文件夹组织 | B（写回传 Mac） | C（只读 + 收藏标记） | B | B |
| 元数据：收藏 / 评分 / 关键词 / 标题 | A | C（收藏 / 想看标记为主） | A | A |
| 删除 / 恢复 / 永久删除 | A | D（明确不设入口） | A | A |
| 撤销 / 重做 | C（本设备最近操作） | D | C | C |
| 视频播放：HLS / 字幕 / 音轨 / 倍速 | A（AVPlayer） | A（ExoPlayer，四端最强） | A（Media3） | B（Web 播放器，无杜比视界） |
| HDR / 杜比视界 | A（HEVC 直传 + 面板透传） | A（透传 + Mac 端 P5→HDR10 映射） | A（同左） | C（降级 SDR） |
| 实况照片 | B（配对视频播放） | B（同左） | B | C |
| 相册回传（手机 → Mac） | A（PhotoKit） | D（无相册场景） | A（MediaStore / Picker） | C（拖放文件夹导入） |
| 编辑 / 压缩 / 导出 | B（Core Image + 回传入库） | D | B | C（导出到下载目录） |
| 地图 / 足迹回放 | B（MapKit） | C（地图在 10-foot UI 弱场景） | B | B |
| 人物 / 场景 / 相似照片（识别结果） | A（读服务端结果） | B（人物墙 / 场景墙只读） | A | A |
| 端侧本地重算识别 | B（模型按 iOS 重打包） | C（不做，回传 Mac） | C | D |
| AI 助手（11 能力 / 45 动作） | A（工具执行回传 Mac） | B（语音输入天然适配遥控） | A | A |
| 网络存储：网盘 / NAS 浏览与播放 | B（走 Mac 代理） | A（大屏观影主场景） | B | B |
| 网络资源：站点海报墙 | B | A | B | B |
| 网络电视：直播 / EPG / 回看 | B | A | B | B |
| 网络影院：追剧 / 刮削 / 继续观看 | B | A | B | B |
| 桌面专属：打印 / 壁纸 / 全局快捷键 / 多窗口 | D | D | D | C（Tauri 壳补快捷键与拖放） |
| 电视专属：D-pad / 4K 海报墙 / 侧载分发 | D | A | D | D |

矩阵读法：**每端在自己的目标场景内做到 A/B 密集，而不是每端都追求全表 A**。安卓电视在「观看四模块」是四个 A——这正是它排第二的原因。

---

## 5. 五个模块 × 六端拆解

§4 的矩阵回答「能力能不能做」，本节换**模块视角**回答「每个模块在每端长什么样、服务端要新增什么、裁掉什么」。先给一条模块维度的总原则：

> **配置在 Mac，消费在全端。**
> 五个模块的「接入 / 配置」类操作——网盘连接向导、资源源导入、电视源添加、刮削设置、图库建库——全部留在 Mac 桌面（它们是键鼠 + 文件面板交互）；四端客户端只做「浏览 + 播放 + 轻整理」。唯一例外是手机 / 电视上的 AI 助手：可经 `/v1` 回传 Mac 执行 `cloud.connect` / `tv.source.add` 这类动作，这是「客户端发起配置」的唯一通道。
>
> 这条原则的直接推论：**五个模块里有四个（网盘 / 资源 / 电视 / 影院）是「纯消费型」模块**——挂载状态、海报缓存、EPG 库、刮削结果、观看状态全部已经在 Mac 的 SQLite 与缓存目录里，服务端要做的只是把查询暴露成 `/v1` 接口，四端的成本几乎全在交互层。唯一有端侧能力诉求的是**图库**（相册回传 + 编辑）。

### 5.1 模块 × 端总表

| 模块 | Mac（现状） | iOS / iPad | 安卓电视 | 安卓手机 | Windows（PWA/Tauri） |
|---|---|---|---|---|---|
| **图库** | 全功能 · 唯一写入者 | **A**：浏览 / 整理 / 回传 / 编辑闭环 | **B**：放映墙（年份 / 人物 / 场景 / 幻灯片），不设整理编辑 | **A**：与 iPhone 同形 | **B**：网格 + 查看器 + 轻整理 |
| **网络存储（网盘）** | 全功能 + 六网盘接入向导 | **B**：代理浏览 + 播放 + 网盘影院 | **A**：媒体墙观影（主场景） | **B**：同 iPhone | **B**：同 iPhone |
| **网络资源（CMS 源）** | 全功能 + 源导入 | **B**：海报墙 + 详情 + 演员页 | **A**：海报墙 + 详情 + 播放 | **B**：同 iPhone | **B**：同 iPhone |
| **网络电视（IPTV）** | 全功能 + M3U / EPG 管理 | **B**：直播 + EPG + 回看 + 开播提醒 | **A**：频道墙 + EPG + 回看（对标 TiviMate） | **B**：提醒通知是真价值 | **B**：直播兼容性看流格式 |
| **网络影院（追剧）** | 全功能 + 刮削 | **B**：追剧 + 继续观看 | **A**：客厅追剧主场景 | **B**：同 iPhone | **B**：同 iPhone |

读法与 §4 相同：图库在电视端降到 B（放映场景），四个网络模块在电视端反而升到 A——**优先级排序（§1.1）本质上就是这张表的转置**。

### 5.2 图库模块

四端差异最大的模块，因为它带两个端侧能力（相册回传、编辑）与一个桌面专属区（删除生命周期、打印壁纸）。

| 端 | 形态 | 保留 | 裁掉 / 降级 |
|---|---|---|---|
| iPhone | 五标签（图库 / 影院 / 电视 / 助手 / 我的）单栏导航 | 时间轴、四种网格、查看器、搜索、元数据写入、删除 / 恢复、**相册回传** | 撤销（本设备最近操作）、打印 / 壁纸（D） |
| iPad | `NavigationSplitView` 三栏 + 键盘快捷键 | 同上 + 人物 / 场景 / 地点 / 地图 / 回忆全量 | 同上 |
| 安卓电视 | **放映墙**：年份横行 / 人物墙 / 场景墙 / 相簿入口 → 全屏幻灯片 | 浏览、放映、收藏标记 | 整理、编辑、删除（红线）、导入、人物命名（空状态引导「请在手机上命名」） |
| 安卓手机 | 与 iPhone 同形（Compose 重写） | 同 iPhone + **相册回传**（MediaStore / Picker） | 同 iPhone |
| Windows | PWA 网格 + 查看器 + 信息面板 | 浏览、搜索、放映、轻整理 | 框选、拖放导入（Tauri 壳补）、编辑（C）、导出受限 |

服务端依赖：iOS 可行性报告 §5.2 的图库域接口（`query` / `sidebar` / `people` / `search` / `thumb` / `asset` / `video` / `hls` / `imports` / `PATCH`）已完整覆盖，本模块**无新增服务端需求**。

### 5.3 网络存储模块

关键设计：**四端一律不直连网盘**。凭据在 Mac 的 Keychain、挂载状态是 per-library 的运行态、EXIF 索引与缩略图缓存在包内——客户端经 `/v1/cloud/*` 代理消费。这条设计顺带抹平了差异：SMB（NetFS）在非 Mac 端本来就不可用，统一代理后**客户端只认识一种「远程目录树」**，六种网盘的接入差异全部被 Mac 吸收。

| 端 | 形态 |
|---|---|
| iPhone / iPad | 目录树 + 网格 + 播放（对齐现有「网盘自带影院」形态），网盘切换侧栏 |
| 安卓电视 | **媒体墙**：目录收敛为视频 / 图片封面墙，选片即播；支持继续播放（进度记忆） |
| 安卓手机 | 目录树 + 网格 + 播放 + 收藏（`cloud.favorite`） |
| Windows | PWA 同 iPhone；Tauri 壳可把播放交给系统播放器 |

模块级接口组（新增）：

| 接口 | 服务 | 备注 |
|---|---|---|
| `GET /v1/cloud/mounts` | 挂载清单（名称 / 类型 / 在线态） | 只读，配置在 Mac |
| `GET /v1/cloud/tree`、`GET /v1/cloud/assets` | 目录与资产分页 | 复用现有 EXIF 索引 |
| `GET /v1/cloud/thumb`、`GET /v1/cloud/stream` | 缩略图与播放 | stream 直接透传 Range |
| `PATCH /v1/cloud/favorites` | 收藏标记 | 唯一写操作 |

取舍：六网盘接入向导四端不做；网盘文件管理（上传 / 新建文件夹）四端不做（P5 再评估）；体检 / 重复 / 美化结果（已落 `derived_reports`）客户端只读展示，结论计算留在 Mac。

### 5.4 网络资源模块

数据全在 Mac：`CatalogDatabase`（站点 / 分类 / 影片 / 演员索引）+ 海报缓存目录。客户端是纯消费方，四端形态高度收敛，差异只在交互密度。

| 端 | 形态 |
|---|---|
| iPhone / iPad | 海报墙 + 分类 / 年份 / 地区筛选 + 详情页 + 演员作品页 + 站内搜索 + 播放 |
| 安卓电视 | 海报墙焦点行（分类横向滚动，焦点卡片放大 + 大字标题）+ 详情 + 选集即播 |
| 安卓手机 | 同 iPhone |
| Windows | PWA 同 iPhone |

模块级接口组（新增）：`GET /v1/catalog/sections`、`GET /v1/catalog/items`、`GET /v1/catalog/item/{id}`、`GET /v1/catalog/search`、`GET /v1/catalog/play`。

取舍：源导入（粘贴 CMS 接口 / 网页源配置）留 Mac 向导；**播放地址解析必须服务端做**——网页源需要抓取解析，客户端拿到的永远是可直接播放的 URL 或 302 到 HLS，解析逻辑不出 Mac（对应红线「不内置解析与转码」）；海报缓存由服务端按 ETag 透传，客户端复用图片缓存管线。

### 5.5 网络电视模块

唯一一个**服务端要做流媒体转发**的模块：M3U 里的地址可能是 rtp / rtsp / udp 组播（只有 Mac 所在网段可达）或 http / ts 直播流，移动端与电视端都不能假设直连可达。直播统一经 Mac 代理拉流转发（透传 http 或转 fMP4）。

| 端 | 形态 |
|---|---|
| iPhone / iPad | 频道墙 + 分组侧栏 + EPG + 回看 + 收藏 + **开播提醒**（本地通知） |
| 安卓电视 | 分组侧栏 + 频道网格 + **EPG 上下文条**（按上下键在频道详情与节目单间切换）+ 回看 + 收藏——客厅换台体验对标 TiviMate |
| 安卓手机 | 同 iPhone（提醒通知是本端真价值） |
| Windows | PWA 直播 + EPG；http/ts 流在 Web 播放器兼容性不一，兜底走 Mac 转封装后的 HLS |

模块级接口组（新增）：`GET /v1/tv/channels`、`GET /v1/tv/epg`、`GET /v1/tv/stream/{id}`（代理转发）、`GET /v1/tv/replay`、`PATCH /v1/tv/favorites`。

取舍：M3U / EPG 源添加留 Mac（或手机 AI 助手 `tv.source.add`）；频道路数多的卡顿问题用「分组 + 收置顶」解决而非客户端全量列表；录制（若 Mac 端未来提供）不在客户端做。EPG 数据已在 TVDatabase，客户端零解析成本。

### 5.6 网络影院模块

刮削（TMDB / 豆瓣，凭据在 Mac Keychain）、观看状态、更新日历、追剧足迹全部在 Mac 库中；四端共享同一份「继续观看」。

| 端 | 形态 |
|---|---|
| iPhone / iPad | 聚合海报墙 + 类型 / 年份筛选 + 继续观看 + 更新日历 + 追剧足迹 + 播放 |
| 安卓电视 | **首页 = 继续观看横行 + 今日更新 + 分类海报墙行**——电视端把「追剧」放在第一屏，选集即播，退出自动记进度 |
| 安卓手机 | 同 iPhone |
| Windows | PWA 同 iPhone |

模块级接口组（新增）：`GET /v1/cinema/shelves`（继续观看 / 更新日历 / 分类）、`GET /v1/cinema/series/{id}`、`GET /v1/cinema/play`（地址解析）、`PATCH /v1/cinema/progress`。

取舍：刮削与源管理留 Mac；播放地址解析服务端做（同 §5.4）；**观看进度上报是四个消费模块里唯一的高频写操作**（小粒度 PATCH、last-write-wins，不参与 revision 冲突协议——与元数据 PATCH 分开对待）。

### 5.7 服务端新增工作量汇总

| 模块 | 服务端现状 | `/v1` 需新增 | 性质 |
|---|---|---|---|
| 图库 | LibraryStore / PhotoQuery / LocalHLSServer 齐备 | 无（iOS 报告 §5.2 已覆盖） | 零 |
| 网络存储 | 挂载 / EXIF / 缩略图缓存齐备 | `cloud` 接口组（5 个） | 查询暴露 |
| 网络资源 | CatalogDatabase + 海报缓存齐备 | `catalog` 接口组（5 个） | 查询暴露 + 播放解析 |
| 网络电视 | TVDatabase + M3U 解析齐备 | `tv` 接口组（5 个）+ **直播代理转发** | 唯一新增流媒体工作 |
| 网络影院 | 刮削 / 状态库齐备 | `cinema` 接口组（4 个）+ 播放解析 | 查询暴露 |

四个网络模块的服务端增量都是「把已有 Store 的查询暴露成 HTTP」量级，真正的流媒体新增只有电视直播代理一项——这与 P0 一次建设、四端复用的总架构一致。

---

## 6. 「能否完美复刻」逐端结论

| 端 | 结论 | 论证 |
|---|---|---|
| iOS / iPad | **接近完美（约 90%），四端上限** | 数据、查询、导入、转码、AI、撤销生命周期全部原样复用（都在 Mac）；iPhone / iPad 只损失 `D` 级桌面专属项（打印、壁纸、Photos.sqlite 直读、全局快捷键）与 `C` 级撤销语义。剩余 10% 差距来自触控与键鼠的天然差异，任何跨端方案都无法消除 |
| 安卓电视 | **场景内完美，场景外主动放弃** | 「观看」场景（影院 / 电视 / 网盘 / 放映）可达 A 级且体验**优于** Mac（10-foot + 4K 面板 + 遥控）；整理 / 编辑 / 导入 / 删除全部降级或裁掉。不是「做不到」而是「不该做」——电视上做批量整理是反场景的 |
| 安卓手机 | **功能对齐约 80%，无代码复用** | 能力矩阵与 iPhone 几乎同形（A/B 为主），差距在三处：无 Swift 资产（全部 Kotlin 重写）、端侧识别不能本地重算（只能消费 Mac 结果）、实况照片 / 系统相册深度整合弱于 PhotoKit。「完美复刻」的成本等于重写一个 App，而收益人群与 iOS 重叠 |
| Windows | **保底可用约 70%，完美复刻技术上不成立** | SwiftUI 不出苹果生态，原生路线（C# / WinUI 或 Swift on Windows）都是零复用重写；PWA / Tauri 路线复刻度封顶在 Web 播放器与浏览器能力的边界（HDR、帧率匹配、多窗口、拖放批量导入受限）。**结论：不为 Windows 放弃 Swift 资产，用 Web 资产换覆盖面** |

> 一句话总评：**「完美复刻」只在 iOS / iPad 上接近成立；安卓电视靠「砍场景」达成场景完美；安卓手机靠「重写」达成功能对齐；Windows 靠「降级」达成保底可用。** 四端共用的是同一份数据与同一套规则，分裂的只是交互层——这正是单写者架构允许我们付出的最小代价。

---

## 7. 取舍策略

### 7.1 三条总原则

1. **数据与规则不出 Mac**：排序 / 筛选 / 去重 / 转码 / 识别 / 导入规则只在服务端实现一份。客户端出现任何业务规则副本，都是四端维护成本的开端。
2. **协议先行，端按需排队**：`/v1` 接口与 DTO 在 P0 冻结首版，之后只加不改（能力位向后兼容）。协议稳定后，四端客户端可并行、可外包、可暂停，互不阻塞。
3. **每端只做自己的场景**：不做「全功能复刻」的执念。电视不做整理，Windows 不做原生播放内核，手机不做本地识别重算——每个「不做」都是明确的成本边界，写进各端的空状态与引导文案（如电视端「请在手机上命名人物」）。

### 7.2 能力取舍清单（做 / 降级 / 不做）

| 能力 | iOS / iPad | 安卓电视 | 安卓手机 | Windows |
|---|---|---|---|---|
| 图库浏览 / 搜索 / 播放 | 做 | 做（焦点版） | 做 | 做（PWA） |
| 元数据写入（收藏 / 评分 / 关键词） | 做 | 降级：仅收藏 / 想看 | 做 | 做 |
| 相册回传 | 做（P2 阶段） | 不做 | 做（P3 主打） | 降级：拖放文件夹 |
| 编辑 / 压缩 / 导出 | 做（P3 阶段） | 不做 | 做（P3 后期） | 降级：仅导出 |
| 删除 / 恢复 | 做 | 不做（红线） | 做 | 做 |
| AI 助手 | 做 | 做（语音优先） | 做 | 做 |
| 端侧识别本地重算 | 延后（P5 后评估） | 不做 | 不做 | 不做 |
| 网盘直连（绕过 Mac） | 不做 | 不做 | 不做 | 不做 |
| 多图库选择 | 延后（P5 服务端实例化） | 延后 | 延后 | 延后 |
| 离线能力 | 降级：缓存只读副本 | 降级：本地缓存相簿放映 | 降级：缓存只读副本 | 降级：Tauri 缓存盘 |

### 7.3 不动摇的红线（与 iOS 报告 §9 对齐）

- 任何端**不直接打开 `.photoslibrary`、不直连 SQLite**（方案 C 禁止的理由在网络文件系统与多进程下同样成立，且四端全适用）。
- 任何端**不做第二写入者**：全部写操作经 `/v1` 回传 Mac 的 `LibraryStore` 执行并 `save()`。
- 任何端**不内置 ffmpeg / 不起子进程**：转码永远在 Mac。
- 凭据只进各端系统级安全存储（Keychain / Keystore / WebView 安全存储），不进数据库与配置文件。
- 服务端默认只监听内网；外网走覆盖网络或反向中继，不做公网端口映射。

---

## 8. 风险与对策

| 风险 | 影响 | 对策 |
|---|---|---|
| Mac 必须在线 | 四端共同的可用性上限 | 产品口径统一为「拾光主机」；长尾方案是离线只读副本（P5），不与远程访问混为一谈 |
| 四端 DTO 漂移 | 客户端与协议脱节、隐性 bug | DTO 一次定义（Swift `Codable` 为真源），生成 Kotlin / TS 类型；`/v1/info` 能力位协商，客户端按能力位降级 |
| 国产电视系统碎片化 | mDNS 受限、侧载被厂商拦截、遥控协议不一 | 配对码 + 手动 IP 为默认路径；适配清单锁定主流三家（TCL / 小米 / 海信）先跑通；D-pad 交互不依赖厂商私有按键 |
| ExoPlayer 与 AVPlayer 行为差异 | 同一 HLS 两端表现不一致（起播速度 / 字幕渲染） | 服务端转码输出固定 profile（fMP4 + WebVTT）；两端播放验收共用同一测试片源与口径（沿用 `Tools/testkit` 的 perf 基线方法） |
| Web 播放器能力天花板 | Windows 端 HDR / 帧率匹配永远差一档 | 明示边界（SDR 播放）；确有诉求再评估 Tauri 调用系统播放器的局部原生方案，不整体换技术栈 |
| 多端并发写 | revision 冲突频率上升 | 沿用 `If-Match` + 409 + 最新快照；移动端写操作集中在元数据小粒度 PATCH，冲突面天然小 |
| 安卓后台限制 | 相册同步不及时 | 与 iOS 同口径：前台续传 + WorkManager 尽力而为，产品文案明说 |
| 维护半径从 1 端扩到 5 端 | 服务端每次能力变更要考虑多端兼容 | 能力位 + 客户端按位降级；旧端不强制升级（接口只加不改）；每端只做场景内功能（§7.2）控制表面积 |
| App Store / 电视厂商审核 | iOS 上架不确定；电视端无 GMS 分发受限 | iOS 自用优先 TestFlight（同类 NAS 相册应用有先例）；电视端本来就是侧载分发，无审核依赖 |

---

## 9. 分期路线

沿 iOS 可行性报告 P0–P5 框架，把四端排进去。**接口组按模块解锁**：P0 只上图库域；网盘 / 资源 / 电视 / 影院四个消费模块的 `/v1` 接口组（§5.7）在 P1–P2 随 iOS 电视端一起落地，客户端哪个端先到就先接哪个组。

| 阶段 | 范围 | 交付物 | 验收口径 |
|---|---|---|---|
| **P0** | Mac 端服务：Bonjour、配对、`/v1/query` / `thumb` / `asset` / `video` / `hls`、imports；**PWA 一并交付**（Windows 当天获得客户端，任何浏览器可用） | 服务端 + PWA + 协议文档（DTO 冻结） | 10 万张图库首屏 600 项出图；4K 视频 1.5 秒起播；未配对设备拿不到数据 |
| **P1** | iOS / iPad 原生：网格、查看器、视频、相册导航、搜索、元数据写入（iPhone / iPad 双形态） | TestFlight 包 | 与 Mac 一致的分页与计数；写冲突 409 可恢复；iPad 三栏 + iPhone 单栏各自达标 |
| **P2** | 手机相册同步（iOS PhotoKit，增量 / 去重 / 分块 / 后台）+ **安卓电视 1.0**（配对、海报墙四模块、ExoPlayer 播放、D-pad 全焦点） | 同步页 + 电视 APK（侧载） | 电视端全程遥控可完成「配对 → 找到剧 → 播放 → 续看」；断网重连可用；同步零重复入库 |
| **P3** | iOS 编辑 / 压缩 / 地图 / 回忆 / AI 助手补齐；**安卓手机 1.0**（复用 P2 的 Kotlin 网络层） | 功能补齐 + 安卓手机包 | 编辑副本可回传入库；安卓端 AI 工具写操作仍走 Mac 审批 |
| **P4** | 远程访问（Tailscale 接入、LAN → Tailnet → Relay 回退、WAN 分页与自适应码率）；**Windows Tauri 壳**（拖放入库 / 系统集成） | 远程能力 + Windows 壳 | 4G 下 200/页流畅滚动；弱网自动降码率；Windows 拖放文件夹走 imports 入库 |
| **P5** | 多图库实例化（`LibraryPaths` 去全局化）、离线只读副本、端侧识别本地重算（仅 iOS 评估） | 稳定版 | 切换图库不影响 Mac 当前视图；离线可看已缓存相簿 |

排序说明：手机相册同步（P2）与安卓电视（P2）并列——同步是 iOS 用户的核心闭环必须早做，电视不依赖同步可并行推进；安卓手机排在 P3 是刻意的，见 §1.1。

**不建议提前做**：四端并行铺开（先冻结协议）、Windows 原生重写、安卓端本地识别、网盘直连绕过 Mac、任何端的离线写。

---

## 10. 结论与待拍板

**结论：**

1. 多端不是「移植一个 App」，而是**建一次服务端、按场景做四个薄客户端**。P0 的服务端 + PWA 一项投入，就同时解决了协议验证与 Windows 保底覆盖。
2. iOS / iPad 是唯一值得投入原生复刻的端（约 90% 复刻度 + Swift 资产复用）；安卓电视以最低的客户端成本拿下拾光网络模块的最佳体验场景；安卓手机覆盖增量用户；Windows 用 Web 资产换覆盖面、不追原生。
3. 「完美复刻」的正确目标不是功能全表 A，而是**每端在自己的场景内无明显短板**（§4 矩阵读法）；所有「不做」都有明确的产品理由并写进用户可见的引导文案。
4. 四端共用的红线（不直连库、单写者、转码不出 Mac、凭据进系统安全存储）与 iOS 报告完全一致，没有为任何端开例外。

**需要确认的决策点：**

- iOS 发行方式（TestFlight 自用 / App Store）是否影响 P1 排期？
- 安卓电视优先适配的品牌清单（TCL / 小米 / 海信之外是否加当贝盒子作为通用兜底）？
- Windows 是否止步于 PWA，P4 的 Tauri 壳做不做（取决于真实用户占比）？
- 安卓手机是否有可能降级为「PWA + 少量原生能力（相册回传）」的混合形态，把原生 Kotlin 推到 P5 之后？
- Mac「常开常驻」是否作为产品前提写进多端使用说明（四端可用性的共同上限）。

---

## 11. 四端子文档与已拍板记录

### 11.1 本次交付范围

本次交付覆盖 **Mac、Windows、iPhone、iPad、Android TV、Android 手机** 六端：

- **Mac**：主机与全功能桌面端，影院详情的展示基线；
- **Windows**：第二台主机（WinUI 3 / C#），只做主机、不做客户端；
- **iPhone / iPad / Android TV / Android 手机**：客户端；均可选择局域网内的 Mac / Windows 主机。

### 11.2 子文档索引

| 端 | 子文档 | 原型 | 覆盖重点 |
| --- | --- | --- | --- |
| 跨端规则 | [六端跨端规则](luma-cross-platform-rules-2026-11.md) | — | 功能拾起、技能码、双主机、设备状态、七分类、主题、Logo、iPad 侧栏 |
| iPhone + iPad | [iOS / iPad 实现方案](luma-ios-ipad-implementation-2026-11.md)、[iPhone 开发规格](luma-iphone-spec-2026-11.md) | [iPhone](file:///Users/lijialong/Documents/gitlab/photos/docs/design/ui/luma-iphone-prototype/index.html)、[iPad](file:///Users/lijialong/Documents/gitlab/photos/docs/design/ui/luma-ipad-prototype/index.html) | Swift 资产复用、五标签 / 三栏、相册回传、影院详情全量、回看与夜航 |
| Android TV | [Android TV 实现方案](luma-android-tv-implementation-2026-11.md) | [Android TV](file:///Users/lijialong/Documents/gitlab/photos/docs/design/ui/luma-android-tv-prototype/index.html) | 芝杜海报墙 + Infuse 播放器、筛选、D-pad 焦点、直播 / 回看 / 时移、只读放映墙 |
| Android 手机 | [Android 手机实现方案](luma-android-phone-implementation-2026-11.md) | [Android 手机](file:///Users/lijialong/Documents/gitlab/photos/docs/design/ui/luma-android-phone-prototype/index.html) | 首版影院 + IPTV、详情页对齐 iPhone 全量、相册回传与编辑、电视遥控、Material You |
| Windows | [Windows 实现方案](luma-windows-implementation-2026-11.md) | [Windows](file:///Users/lijialong/Documents/gitlab/photos/docs/design/ui/luma-windows-prototype/index.html) | **只做主机**：目录图库、`/v1` 读接口、配对鉴权；本机 UI 与影院详情后置 |
| Mac（基线） | [统一影院设计](../design/unified-cinema-design-2026-11.md) | 现有 Mac App | 影院详情 14 / 10 区块基线、数据与规则唯一来源 |

### 11.3 本轮已拍板

| 决策点 | 结论 |
| --- | --- |
| 安卓手机首版内容模块 | **影院 + 网络电视 IPTV**；网盘浏览、资源站不拆独立模块，影院聚合内按来源消费 |
| 安卓手机影院详情深度 | **对齐 iPhone 全量**：电影 14 区块、剧集 10 区块，不删块 |
| 安卓手机观看外能力 | **电视遥控器 + 相册回传与编辑 + 系统级能力 + Material You 外观** |
| 「我的」摆放 | **手机底部五标签 + 大屏头像**：iPhone / Android 手机第五个 Tab；iPad / TV / Windows 头像或设置页 |
| 主题 | **六端默认浅色**，我的 / 设置可切深色 / 跟随系统；播放器与影院详情保持暗场 |
| 功能拾起 | 六端共用功能注册表；支持全家桶 / 只看电影 / 只看图库 / 自定义 |
| 技能码 | 支持网络影院 / 网络资源 / 网络电视，批量或单选添加；密文 + 设备绑定 + 短期 + 可撤销 |
| 主机 | **Mac 与 Windows 都可作为主机**；客户端同一时刻只连一台，缓存与进度按主机分区 |
| 内容分类 | 全部 / 电影 / 电视剧 / 综艺 / 纪录片 / 演唱会 / 动漫 / 动画片 |
| Windows | **UI 原样复刻 Mac**；首版客户端模式，主机模式分阶段移植 |
| 补充信息 | 无 |

### 11.4 文档口径

- 能力数字统一为「11 个基础能力、32 类实体、37 + 8 个操作、0 个用户可见子代理」；旧数字不再手写；
- 四端影院详情页均以 Mac 为基线，只做交互转译，不虚构 Mac 没有的区块；
- 所有原型使用 `docs/design/assets/` 下的真实影视与照片素材，不使用占位图、渐变假海报或纯色块；
- 「我的」是四端设置的唯一入口；详情页与播放器只保留当前场景相关的快捷项。
