# 拾光 · 设计令牌与各端界面差异（2026-12）

本页是设计原型与代码之间的唯一对应表。取值来源于 `docs/design/assets/proto/base.css`，
代码落地在 `Sources/LumaMobileUI/MobileTokens.swift`（iOS / iPad），Android 与 TV 端按同一组数值复刻。

## 1. 颜色

| 令牌 | 值 | 用途 |
|---|---|---|
| `bg` | `#FFFFFF` | 页面底色 |
| `surface` | `#FFFFFF` | 卡片、侧栏、详情栏 |
| `surface2` | `#F4F5F7` | 次级块、chip、导轨卡、占位格 |
| `surface3` | `#E9EBF0` | 分隔块、进度底 |
| `text` | `#14171D` | 主文字 |
| `text2` | `#5D6472` | 正文、图标 |
| `text3` | `#8F97A5` | 说明、副标题 |
| `text4` | `#B3BAC6` | 计数、分组标题、占位 |
| `line` | `rgba(16,20,30,.08)` | 0.5px 分割线 |
| `line2` | `rgba(16,20,30,.15)` | 描边、输入框 |
| `accent` | `#2F6BFF` | 选中、链接、主按钮 |
| `accentSoft` | `#2F6BFF` @ 9% | 选中行底色 |
| `gold` | `#E8B467` | 深色层的强调（影院 / 播放 / 评分） |
| `goldDeep` | `#A2761F` | 浅色层的小标签 |
| `ok` | `#17976A` | 在线、已连接、已匹配 |
| `warn` | `#B8791A` | 需授权、待补全 |
| `danger` | `#D2453F` | 删除、断开 |
| `mediaBg` | `#0A0B0D` | 查看器 / 播放器 / 影院底 |
| `mediaBg2` | `#15171B` | 深色层卡片 |
| `mediaText` | `#F2F4F8` | 深色层文字 |

深色主题下 `accent` 整体换为 `#E8B467`，`text` 换为 `#F3EFE6`；媒体层（查看器 / 播放器）不随主题变化。

## 2. 字号

| 令牌 | 值 | 用途 |
|---|---|---|
| `pageTitle` | 29 / Bold | 手机页大标题 |
| `padTitle` | 21 / Bold | 平板顶栏标题 |
| `sectionTitle` | 14 / Semibold | 区块标题 |
| `cardTitle` | 13 / Medium | 卡片标题、chip |
| `body` | 13 | 正文 |
| `caption` | 11 | 说明、副标题 |
| `micro` | 9.5 / Semibold | 计数、分组标题（大写 + 0.9 字距） |
| `mono` | 15 / Monospaced | 配对码、地址、时间码 |

## 3. 间距与圆角

- 间距：`xs 4` / `s 8` / `m 12` / `l 16` / `xl 24` / `page 18`
- 圆角：`small 9`（chip、按钮）/ `card 13`（卡片）/ `large 18`（弹层分组）/ `sheet 24`（底部弹层）
- 照片格用 10（网格）/ 4（手机 3 列）；海报 11，宽高比 2:3。

## 4. 各端界面差异（不允许共用一个壳）

| 端 | 导航骨架 | 图库 | 影院 | 详情承载 |
|---|---|---|---|---|
| iPhone | 底部 5 Tab（图库 / 电视 / 影院 / 资源 / 我的）+ 全局 AI 光球 | 大标题 + 年 / 月 / 所有照片分段 + 聚合导轨（104×66）+ 3 列 gap 3 | 分类 chips（默认综合）+ 按源导轨 + 影院源入口，跟随深浅模式 | 查看器全屏深色浮层 |
| iPad | 左侧 218pt 侧栏（图库 / 影院 / 电视 / 设备四组）+ 顶栏工具 + 右上头像 | 4 列 gap 10 + 日期分组 + 列表模式 | 4 列海报墙 + 右侧 392pt 详情栏 | 右侧详情栏 + 查看器浮层 |
| Android 手机 | 底部 5 Tab + 胶囊指示器 + FAB + 手势条 | 3 列 gap 3 | chips 概览（无光箱） | 底部弹层 |
| Android TV | 顶部 10 项 D-pad 焦点菜单 | 7 列 gap 12 | 7 列海报墙 | 全屏详情页 |
| Windows（主机） | 234pt 侧栏 + 标题栏控制台 | 本机目录 8 列 + 缩略图 | 只提供数据，不做播放界面 | 应用内无客户端视图 |

落地状态（2026-12）：

- iPhone：`Sources/LumaMobileUI/PhoneRootView.swift`，已编译并在 iPhone 17 模拟器启动验证。
- iPad：`Sources/LumaMobileUI/PadRootView.swift`，已编译并在 iPad Pro 11 模拟器启动验证。
- Android 手机：`Luma.Android/mobile`（`PhoneApp.kt` + `Theme.kt`，浅色蓝强调），`:mobile:assembleDebug` 通过。
- Android TV：`Luma.Android/tv`（`TvApp.kt` + `TvColors`，深色金强调 + D-pad 焦点），`:tv:assembleDebug` 通过。
- Windows 主机控制台：`Luma.Windows/Luma.Windows.App/MainWindow.xaml`。
- 五端进度与后续计划：`docs/product/luma-5-end-preparation-inventory-2026-12.md` §9。

## 5. 空态与文案

| 场景 | 标题 | 说明 |
|---|---|---|
| 未配对 | 还没有配对主机 | 配对后这里显示主机图库。/ 点右上角头像 →「重新配对」 |
| 连不上 | 连不上主机 | 原样显示网络或鉴权错误 |
| 令牌失效 | 令牌失效，请重新配对 | 自动清除本机令牌 |
| 图库为空 | 图库还是空的 | 主机上添加照片后会出现在这里 |
| 搜索无结果 | 没有匹配项 | 换个关键词试试 |
| 影院为空 | 还没有影院内容 / 影院还没有内容 | 在主机设置里添加网盘 / SMB / 资源站后出现海报墙 |
| 电视为空 | 还没有直播源 | 直播源在主机端配置；接入后显示频道列 + 时段节目单 |