# 本地存储分区设计：微信等本机媒体目录的三方案对比

| 项目 | 内容 |
| --- | --- |
| 版本 | v0.2 |
| 日期 | 2026-11-30 |
| 状态 | 第一期已落地（NEW-A）；本文其余规划项未实施 |
| 前置文档 | [AGENTS.md](../../AGENTS.md) §7/§10、[拾光屋架构](shiguang-house-2026-11.md)、[重构进度](refactor-status-2026-11.md) |
| 核心结论 | 推荐新增侧边栏顶层分区「**本地存储**」，与「网络存储」对仗；微信 / 钉钉 / 飞书等本机目录是它的**实例**而不是类型；机制上复用网盘管线（`CloudKind` 增加本地目录 case），呈现上必须独立分区 |

> **命名约定（2026-11-30 定稿）**：新概念定名「**本地存储**」，与既有「**网络存储**」对仗。此前讨论中出现的「本地资源」一律以「本地存储」为准。

> **落地核对（2026-11-30）**
>
> - 已实现（NEW-A）：`CloudKind.localDirectory`、`CloudWizardFlow.localDirectory`、`LocalDirectoryClient`（`FileManager` 只读）、`CloudService.list/stream/delete` 分派、`CloudWizard+Local`（选择目录 / 定位微信目录 / 完全磁盘访问检测 / 注册挂载）、侧边栏「本地存储」分区（`SidebarView+LocalStorage`）、独立模块开关 `AppModule.local`、总览页 `LocalStoragesHubView` 与 `SidebarItem.localStorages`。
> - 第一期未做：接入范围子目录多选（`supportsAccessScope` 对本地目录为 false，整目录扫描）；「导入到拾光」拷贝出口（当前只有只读浏览 / 播放）；微信文件名识别模式；`asset_sources(origin_kind=wechat)`（仍属拾光屋 P2，未开始）。
> - 微信容器内加密的 `.dat` 由 `CloudEntry.isMedia` 自动跳过，因此预设只对「能识别的图片 / 视频」有效。
>
> **第二批落地（2026-11-30，实机验证）**
>
> - 新增 `LocalMediaSniffer`：对微信目录里扩展名为 `.dat` 或空的文件读前 16 字节魔数，识别 JPEG / PNG / GIF / WEBP / BMP / HEIC / AVIF / MP4 / MOV。抽样本机 78,103 个 `.dat`，**5,608 个（7.2%）是明文图片**，可直接进入网格；其余 72,495 个（92.8%）是 `07 08 56 32 08 07` 开头的 V2 加密文件，不做任何解密。
> - 新增 `WeChatDirectoryLayout`：只对 `xwechat_files` / `com.tencent.xinWeChat` 生效，隐藏 `all_users` / `WMPF` / `Backup` / `temp` / `config` / `resource` / `apm_record` / 表情与网页资源目录；`msg` → 聊天、`msg/attach` → 聊天图片、`msg/video` → 聊天视频、`msg/file` → 聊天文件、`business/favorite` → 微信收藏；32 位会话 hash 显示为「会话 + 前 6 位」。只改展示名，`CloudEntry.path` 不变。
> - 同图多版本折叠：`NAME_h.dat`（原图）> `NAME.dat`（标准）> `NAME_t.dat`（缩略图），每个基名只保留可读版本里优先级最高的一条；整组都加密时不再参与扫描与索引。本机实测折叠掉 72,498 条重复 / 不可读条目，展示 5,608 条。视频按同目录同名配对（1,184 对），`_thumb.jpg` 不再单独占格子。
> - 扫描上限按来源区分：本机目录放宽到 20,000 个目录 / 60,000 个媒体（微信 2,040 个 `Img` 目录用默认 1,200 会在中途截断）；微信缓存里的 `Thumb` 目录不再按通用缩略图跳过。
> - 修复本机目录原图打开：`file://` 不能走 `URLSession`，`cloudDisplayImage` 增加 `LocalDirectoryClient.resolve` + `ImageLoader.fullImage(from:)` 分支。
>
> **第三批落地（2026-11-30，实机复算）**
>
> - 新增 `WeChatLocalCatalog` / `LibraryStore+WeChatLocal`：按路径把微信媒体归到 6 个来源——聊天图片、聊天视频、朋友圈、微信收藏、聊天缩略图、视频封面；`cloudModel.localFilter` 承载来源与「聊天图片 · 按月」两种虚拟相簿，与文件夹相簿互斥。
> - 侧边栏 `CloudMountDetailView` 为微信目录新增「微信」分区：全部内容 / 各来源计数 / 「聊天图片 · 按月」月份行；计数由已扫描清单缓存派生，不额外读盘。
> - 默认网格只展示用户内容（聊天图片 + 聊天视频 + 朋友圈 + 收藏），缓存缩略图与孤儿封面各有独立入口，不再混排。本机复算：内容 6,873（聊天图片 5,608 / 聊天视频 1,189 / 朋友圈 57 / 收藏 19），辅助素材 6,722（缩略图 1,951 / 孤儿封面 4,771）。
> - 聊天图片的可读部分集中在 2024-06 ~ 2025-08，共 15 个月；按月相簿按路径里的 `yyyy-MM` 分组，不依赖 EXIF。

---

## 0. 一句话

微信图片的本机端接入，不新增 `SourceKind`/`PhotoSource` 类型的前提下，答案不是「塞进某个现有分区」，而是给侧边栏补上缺失的另一半：**网络存储管云端目录，本地存储管本机目录**——微信容器只是本地存储下的第一个实例。

---

## 1. 现状事实（决策依据）

### 1.1 三层类型体系与「不能新增类型」的确切边界

| 层 | 位置 | 现有 case | 加 case 的代价 |
| --- | --- | --- | --- |
| `SourceKind`（应用级源类型） | [Source.swift](../../Sources/LumaContentCore/Source/Source.swift#L63-L100) | 5 个：`library` / `cloudMount` / `cinemaFeed` / `catalogSite` / `iptv` | 中心 switch 多处，**禁区** |
| `PhotoSource`（数据级来源） | [Models.swift](../../Sources/LumaDomain/Models.swift#L12-L16) | 3 个：`local` / `system` / `cloud` | Codable 持久化，旧库解码受影响，**不建议加** |
| `CloudKind`（网盘种类） | [CloudModels.swift](../../Sources/LumaDomain/CloudModels.swift) | 6 个：`webdav` / `smb` / `aliyun` / `baidu` / `quark` / `pan115` | AGENTS.md §10 规定的**标准扩展点** |

「不能新增类型」= 不动 `SourceKind` 与 `PhotoSource`。`CloudKind` 加 case 是规范允许的，但该枚举的语义是「网盘种类」，塞本地目录会撑大语义（见 §2.1）。

### 1.2 侧边栏结构（新分区的挂载点）

- 顶层分区键 `topLevelSectionKeys`：`library` / `cloud` / `catalog` / `netcinema` / `tv` / `atlas`，见 [SidebarView.swift](../../Sources/Luma/Features/Sidebar/SidebarView.swift#L660-L664)；分区可见性由模块开关驱动（`moduleCloud` 等，[AppSettings.swift](../../Sources/Luma/Features/Settings/AppSettings.swift#L851-L870)）。
- 「网络存储」分区头模板：`sectionHeader("网络存储", key: "cloud", topPadding: 8, isModule: true, navigateTo: .cloudStorages)` + 「网盘接入向导…」按钮，见 [SidebarView+Network.swift](../../Sources/Luma/Features/Sidebar/SidebarView+Network.swift#L24-L30)。「本地存储」照此对仗。
- 云盘行由**源注册表驱动**：`sourceRegistryState.sources(of: .cloudMount)`。网盘行不手写，注册表加源 UI 自动出现——这是「微信行」能否零成本出现的关键机制。
- 顶层分区手风琴（展开一个收起其它）只认 `topLevelSectionKeys`；新分区加 key 即自动参与。
- 挂载行形态参照 [CloudMountSidebarRow.swift](../../Sources/Luma/Features/Sidebar/CloudMountSidebarRow.swift)：点名称进入该存储的网格、点箭头展开目录树、行内重命名。

### 1.3 微信接入现状：零

- 代码唯一命中是 [AIWebMediaClassifier.swift](../../Sources/Luma/Features/AI/AIWebMediaClassifier.swift) 的 URL 域名归类（网络侧），本机侧**没有**任何实现。
- 拾光屋 P2 规划的 `WeChatTraceScanner` 与 `asset_sources(origin_kind=wechat)`：**尚未开始，表不存在**（见 [拾光屋](shiguang-house-2026-11.md) 落地核对）。
- README 承诺的边界：本地微信走**文件层只读扫描**，导入聊天里保存过的图片与视频；不解析聊天记录、不复原发送者、不回写微信。
- 容器路径 `~/Library/Containers/com.tencent.xinWeChat/`，需要**完全磁盘访问**（TCC 授权）。这是三个方案共同的前提，不是方案间差异。

### 1.4 已排除的死路（记录在案）

- **W1 挂「连接的系统图库」列表**：`SystemPhotosLibrary` 要求 `.photoslibrary` 包 + `database/Photos.sqlite`（`LibraryPaths.isNativeLibrary` 结构性判定），微信目录两者皆无，死路。
- **W2「第三种图库风味」**：图库风味不是类型字段而是结构判定（`.photoslibrary` + `Photos.sqlite` = 原生系统库，否则 = 拾光自建库）。要新增风味就得改 `SourceKind`，等于「新增类型」本身，违反硬约束。

---

## 2. 三方案定义与 UI 展现

### 2.1 方案 A：`CloudKind.wechat`，挂「网络存储」

**机制**：按 AGENTS.md §10 五步配方原样走——`CloudKind` 加 case → `title`/`supportsWrite`（= false）→ `CloudService.list/stream` 加本地目录分派（`FileManager` 读）→ `CloudWizard` 加「本机微信目录」flow（无凭据步骤）→ `CloudMountInfoView` 补充本地路径说明。

**UI**：「网络存储」分区出现「微信」行（品牌图标），点击进入媒体网格、展开目录树，与网盘行完全同构；挂载详情页展示本地路径而非服务器地址。

**优点**：
- 机制上最省：`CloudScanner`、`CloudIndex` 三表、`makeCloudPhoto`、`cloud_favorites`、`cloud_assets` 派生缓存整条链路直接复用。
- 侧边栏行经源注册表自动出现，几乎不新增 UI 代码。

**缺点**：
- **语义倒置**：本地文件挂在「网络存储」标题下，用户一眼看出名不副实；网络服务层（`CloudService`）托管本地 IO，分层直觉被打破。
- `CloudMount` 的 `baseURL` / `username` / `authMode` / `remoteDriveID` 字段对本地目录无意义；`usesOAuth` / `supportsAccessScope` 全为假，向导的凭据步骤形同虚设。
- 微信只是「又一个挂载」，回答不了「钉钉、飞书、任意目录怎么办」——每接一家 App 就要再加一个 `CloudKind` case，枚举膨胀成 App 清单。
- `CloudKind` 语义从「网盘种类」漂移成「存储种类」，违反 §10 对该枚举的定义。

### 2.2 方案 W3：微信目录做成普通图库实例

**机制**：用现有建库向导新建一个 `.photoslibrary`，把微信容器里的媒体按 §7「导入始终拷贝原文件」复制进 `Luma/originals`，库名起「微信图库」。

**UI**：「图库」分区多一个实例「微信图库」；互斥切换为当前图库后，走主图库全部能力（时间轴、相簿、AI 识别、体检、值得重看）。

**优点**：
- **今天零代码可用**：建库 + 导入即可，不新增任何类型与管线。
- 微信图片获得主时间轴的完整能力，且可被场景识别、人物聚类、地图等深度功能消费。

**缺点**：
- 本质是「**导入**」不是「接入」：拷贝完成即与微信容器断连，微信新收到的图片不会出现，需要反复手工导入（增量同步任务并不存在）。
- **双份存储**：微信容器一份 + 图库 `originals` 一份。
- 互斥切换：浏览「微信图库」时看不到主图库，反之亦然；两库内容永远进不了同一条时间轴。
- **无来源标记**：`asset_sources` 尚不存在，`assets` 表无法标记 origin=wechat，事后无法回答「哪些照片来自微信」。
- 「微信图库」只是用户起的普通库名，产品层面无法把它与普通库区分开做专门能力（如微信文件名识别、容器内增量）。

### 2.3 方案 NEW：新增「本地存储」顶层分区（推荐）

**定义**：侧边栏新增顶层分区「**本地存储**」，与「网络存储」对仗。用户把一个**本机目录**登记进来（微信容器、钉钉容器、飞书容器、或任意文件夹），给它起**自定义名字**（「微信图库」「钉钉图库」…）；应用对该目录做**只读文件层扫描**，媒体以网格呈现，交互形态与网盘挂载同构。

**对仗关系**：

| | 网络存储 | 本地存储 |
| --- | --- | --- |
| 内容 | 远端目录（网盘根 / SMB 共享） | 本机目录（微信容器 / 任意文件夹） |
| 形态 | 挂载 `CloudMount` | 登记（目录 + 自定义名字） |
| 通道 | 网络（WebDAV / SMB / OAuth） | 文件系统（只读枚举） |
| 权限 | 只读（WebDAV 额外可写） | 只读 |

**UI 展现**：
- 侧边栏顺序：图库 → **本地存储** → 网络存储 → 网络资源 → …（本地/网络紧邻对仗；先后属 UX 取舍，可再议）。
- 分区头：`sectionHeader("本地存储", key: "local", topPadding: 8, isModule: true, navigateTo: .localStorages)` + 「添加本地目录…」按钮；微信提供预设入口（一键定位微信容器），钉钉 / 飞书 / 自定义走 `NSOpenPanel`（经 `LibraryUserInteraction`，遵守 Store 层不碰面板的规则）。
- 行：自定义名字 + 来源图标（微信 / 钉钉 / 飞书预设品牌图标，自定义目录用通用文件夹图标）+ 数量；点名称进入该目录的网格、点箭头展开目录树——与 `CloudMountSidebarRow` 同构（含行内重命名）。
- 右键 / 详情：编辑接入范围（子目录多选，对应 `scopeRoots` / `excludedRoots` 语义）、「导入到拾光」（拷贝出口，走 `ImportService.importFile`，遵守 §7）、移除（确认卡片写明「不删除原始数据，只清理本机索引与缓存」）。
- 权限矩阵：与 SMB 同列——读取 ✅、写入 ❌；菜单项只读时 `disabled`。收藏走 `cloud_favorites` 同款方案（写当前图库 settings，键 `local_favorites`，不写源目录）。
- 微信文件名识别（`mmexport*` / `wx_camera*`）仿照 `CloudMediaNaming.looksLikeScreenshot`（[CloudInsight.swift](../../Sources/LumaDomain/CloudInsight.swift#L325)）加模式，用于截屏 / 相机拍摄归类与信息面板展示，不冒充相机元数据。
- 完全磁盘访问：添加微信目录时检测 TCC 授权，未授权给引导文案（打开系统设置面板）。

**机制上的两条子路线**：

- **NEW-A（复用网盘管线：机制与语义分离）**：`CloudKind` 加一个本地目录 case（如 `localDirectory`），`CloudService` 按 `mount.kind` 分派到 `FileManager`；`CloudIndex` 三表、扫描器、`makeCloudPhoto`、收藏全链路复用。**侧边栏按 kind 拆分两个分区**：源注册表分组——「网络存储」行过滤掉本地 case，「本地存储」行只取本地 case。改动集中：枚举 1 case + 分区拆分 + 向导一个无凭据 flow。
- **NEW-B（平行管线）**：独立 `LocalMount` 模型（`id` / `name` / `rootPath` / `originKind` 预设 / `createdAt` / `lastScanAt` / `scopeRoots` / `excludedRoots`，存当前图库 settings，键 `local_mounts`，与 `cloud_mounts` 同位同模式）+ `LocalScanner` + `local_index_*` 三表 + 呈现入口。语义最干净，但要重复建设一整套与网盘等价的机器（分页、索引失效签名、断开清理、缩略图门控）。

**推荐 NEW-A 起步**：`CloudKind` 的「网盘」语义确实被撑大，但换来整条成熟管线零成本复用。等拾光屋 P2 的 `asset_sources` 真正动工时，NEW-A / NEW-B 的差异会被统一的「来源出现表」吸收，届时再决定是否把本地 case 独立成 `LocalMount` 也不迟。

---

## 3. 三方案对比

| 维度 | A：网络存储挂微信 | W3：微信图库实例 | NEW：本地存储分区 |
| --- | --- | --- | --- |
| 新增类型 | `CloudKind` +1（允许但语义漂移） | 无 | NEW-A：`CloudKind` +1；NEW-B：新独立模型（非禁区） |
| 侧边栏呈现 | 「网络存储」下多一行 | 「图库」下多一个实例 | 新顶层分区，与「网络存储」对仗 |
| 与微信容器的连接 | 只读扫描，可增量 | 导入即断连，无增量 | 只读扫描，可增量 |
| 存储成本 | 索引 + 缩略图缓存 | **原图双份** | 索引 + 缩略图缓存 |
| 钉钉 / 飞书 / 自定义目录 | 每家再加一个 `CloudKind` case | 每家建一个库 | 同一分区下的实例，**零新类型** |
| 来源标记（衔接拾光屋 P2） | origin 可从 `mount.kind` 推出 | 无 | `originKind` 预设天生就有（NEW-B）或从 kind 推出（NEW-A） |
| 权限语义 | 只读挂在「存储」下，自洽 | 可写（它就是图库） | 只读，与 SMB 同列，自洽 |
| 改动面 | 小 | **零（纯用户操作）** | 中：分区 + 行 + 向导 flow + 扫描分派 |
| 用户心智 | 「网络存储里怎么有本地盘？」 | 「微信图片在我的库里（的一份拷贝）」 | 「本机的在这边，云上的在那边」 |

---

## 4. 方案 NEW 落地清单（NEW-A 版，供排期参考）

1. **枚举与分派**：`CloudKind` 加 `localDirectory` case；`title`「本地目录」、`supportsWrite` false、`symbolName` 走通用文件夹（品牌图标仅预设来源用）；`CloudService.list/stream` 按 kind 分派到 `FileManager`。本地路径拼接吸取 SMB「子路径只拼一次」的教训。
2. **侧边栏**：`topLevelSectionKeys` 加 `"local"`；新逻辑进新文件 `SidebarView+LocalStorage.swift`（[SidebarView.swift](../../Sources/Luma/Features/Sidebar/SidebarView.swift) 已 2230 行、超 2000 行硬上限，新增必须放新文件）；源注册表按 kind 分组出两列；参照 `CloudStoragesOverviewView` 补「本地存储」卡片墙总览（复用 `AlbumCoverImage`）。
3. **向导**：`CloudWizard` 加「本机目录 / 微信」入口；微信预设直接定位容器内媒体子目录；无凭据步骤，但要检测完全磁盘访问并给授权引导。
4. **扫描与索引**：复用 `CloudIndex` 三表（`mount_id` 即本地挂载 id）与 `CloudScanSnapshot.scopeSignature`（接入范围变化即失效）；扫描器按 kind 走 `FileManager` 目录枚举；微信文件名模式并入 `CloudMediaNaming`。
5. **呈现与权限**：复用 `makeCloudPhoto` 与 `cloudVisiblePhotos` 同一套网格链路；只读矩阵照 SMB；「导入到拾光」拷贝出口走 `ImportService.importFile`（同名同大小跳过，参照系统图库拷贝出口）。
6. **设置与文档**：`AppModule` 如需独立开关则加 case（`AppSettings` 模式，非禁区；默认 true）；README 把微信从「在路上」移入本分区交付项并写明只读边界；AGENTS.md §10 补一句「本地目录走本配方但省略凭据步骤，侧边栏挂『本地存储』分区」。

---

## 5. 与规范、远期规划的关系

### 5.1 「不能新增类型」再确认

NEW 不动 `SourceKind` / `PhotoSource`。呈现层若需区分本地挂载的网格行为，用 kind 判定 + 分区 key 表达；`makeCloudPhoto` 的 `source: .cloud` 字段语义暂不动，等拾光屋 `asset_sources` 落地时统一升级为显式来源记录。

### 5.2 与 §7 拷贝规则

「导入到拾光」出口严格拷贝；扫描与浏览本身零拷贝（只读 + 索引 / 缩略图缓存），与网盘行为一致。

### 5.3 与拾光屋 P2 的衔接

- `WeChatTraceScanner` 的宿主就是本地存储分区的扫描器：NEW 的挂载注册表是它的自然落点（P2 动工时直接在这条管线上写 trace 逻辑）。
- `asset_sources(origin_kind=wechat)` 落地后，NEW-A 的 kind 推导可平滑升级为显式 origin 记录；届时「同一张照片同时出现在微信与 NAS」的去重叙事（拾光屋 D 系列）才成立。
- 方案 A 在 `asset_sources` 落地时会变成历史包袱（网盘枚举里躺着本地 case）；方案 W3 完全不进该叙事。

---

## 6. 结论

- **推荐：方案 NEW（本地存储分区）**，起步用 NEW-A（复用网盘管线 + 独立分区呈现）；微信是第一个实例，钉钉 / 飞书 / 自定义目录后续零类型成本接入。
- **W3 保留为用户自助路径**：今天就可用（建库 + 导入），但文档需如实告知断连与双份存储的代价，不作为产品方案。
- **A 不采纳**：机制最省但语义倒置，且钉钉 / 飞书会把它逼成枚举膨胀。
