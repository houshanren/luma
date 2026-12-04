import Foundation

/// 设置的键名单一来源：Mac 端 `AppSettings` 与客户端（iPhone / iPad）都从这里取。
///
/// 两端的存储后端不同（Mac 用 `UserDefaults` + SQLite，客户端用 `UserDefaults` + 文件），
/// 但键名与默认值只在这张表里声明一次，读写适配留在各自那一侧。
public enum SettingsKeys {
    /// 设置窗口当前停留的分页：其它入口可以先写入目标页再打开设置。
    public static let selectedTab = "settings.selectedTab"
    /// 启动时恢复上次停留的页面；关闭后固定在「图库」首页。
    public static let startupRestoreLastPage = "settings.startup.restoreLastPage"
    /// 启动时打开最近使用的图库；关闭后先进入图库选择。
    public static let openRecentLibrary = "settings.startup.openRecentLibrary"
    /// 导入 / 刮削 / 识别等长任务完成后发系统通知。
    public static let taskCompletionNotifications = "settings.notifications.taskCompletion"
    /// 启动后自动检查更新。
    public static let autoCheckUpdates = "settings.update.autoCheck"
    /// 是否在侧边栏显示「网络电视」：关闭后整个入口隐藏，频道也不参与搜索。
    /// 这一项同时也是「网络电视」模块的总开关（`AppModule.television`）。
    public static let showTelevision = "settings.modules.television"
    /// 其余模块开关：图库（始终开启，仅占位）/ 网络存储 / 本地存储 / 网络资源 / 网络影院。
    public static let moduleLibraries = "settings.modules.library"
    public static let moduleCloud = "settings.modules.cloud"
    public static let moduleLocal = "settings.modules.local"
    public static let moduleCatalog = "settings.modules.catalog"
    public static let moduleCinema = "settings.modules.cinema"
    public static let appearance = "settings.appearance"
    public static let accent = "settings.accent"
    /// 自定义强调色（`#RRGGBB`）：`accent == .custom` 时生效。
    public static let customAccent = "settings.customAccent"
    public static let photoOpenMode = "settings.photoOpenMode"
    public static let viewerLayout = "settings.viewerLayout"
    public static let showInfoOnOpen = "settings.showInfoOnOpen"
    public static let viewerFilmstrip = "settings.viewerFilmstrip"
    /// 查看器是否用当前照片的模糊影像铺满舞台背景。
    public static let viewerBackdrop = "settings.viewerBackdrop"
    /// 查看器手势：捏合缩放、拖动平移。
    public static let viewerGestures = "settings.viewerGestures"
    public static let grouping = "settings.grouping"
    public static let thumbSize = "settings.thumbSize"
    /// 网络影院海报每行张数（默认 8）。
    public static let cinemaGridColumns = "settings.cinemaGridColumns"
    /// 新打开的侧边栏页面（媒体类型 / 相簿 / 文件夹…）图片列表默认每行张数。
    public static let defaultGridColumns = "settings.defaultGridColumns"
    /// 相簿 / 媒体类型 / 场景 / 更多项目等卡片墙默认每行张数。
    public static let defaultCardColumns = "settings.defaultCardColumns"
    /// 每个侧边栏页面各自的卡片墙每行张数，JSON 字典。
    public static let cardColumns = "settings.cardColumns"
    /// 旧版按 pt 记录页面尺寸；改为按「每行张数」后每个图库执行一次清理。
    public static let gridColumnsMigration = "settings.gridColumnsMigration"
    /// 每个侧边栏页面各自的缩略图尺寸（滑杆位置），JSON 字典。
    public static let thumbSizes = "settings.thumbSizes"
    public static let thumbnailAspect = "settings.thumbnailAspect"
    public static let albumDisplayStyle = "settings.albumDisplayStyle"
    public static let sortKey = "settings.sortKey"
    /// 「位置」页的地点聚合层级（省 / 市 / 区县 / 街道）。
    public static let placeGranularity = "settings.placeGranularity"
    /// 「人物」页的聚合筛选（全部 / 已命名 / 待命名 / 宠物）。
    public static let peopleFilter = "settings.peopleFilter"
    /// 「人物」总览的头像形状（圆形 / 圆角方形）。
    public static let peopleDisplayStyle = "settings.peopleDisplayStyle"
    /// 「整理工作室」的浏览维度（评分 / 旗标 / 色标 / 关键词）。
    public static let organizeDimension = "settings.organizeDimension"
    /// 「个人收藏」的浏览方式（全部 / 年 / 类型 / 地点 / 相机 / 人物）。
    public static let favoritesViewMode = "settings.favoritesViewMode"
    /// 侧边栏当前停留的页面：下次打开从这个页面继续。
    public static let sidebarItem = "settings.sidebarItem"
    /// 侧边栏的分组视角：按来源 / 按内容类型聚合。
    public static let sidebarLayoutMode = "settings.sidebarLayoutMode"
    public static let motion = "settings.motion"
    public static let cardCornerRadius = "settings.cardCornerRadius"
    public static let hoverLift = "settings.hoverLift"
    public static let metadata = "settings.metadata"
    public static let sortAscending = "settings.sortAscending"
    public static let autoPlayVideo = "settings.autoPlayVideo"
    public static let autoPlayNextVideo = "settings.autoPlayNextVideo"
    public static let viewFullHDR = "settings.viewFullHDR"
    public static let videoMuted = "settings.video.mutedByDefault"
    public static let videoLoop = "settings.video.loopByDefault"
    /// 视频快进 / 快退的步长（秒）：图库视频用 ↑ / ↓，网络资源用 ← / →。
    public static let videoSeekStep = "settings.video.seekStep"
    /// 电视直播：数字键拼频道号时的等待时间（秒）。
    public static let tvDigitBufferSeconds = "settings.tv.digitBufferSeconds"
    /// 电视直播：默认按画质自动挑最优源（同名频道跨源时不再固定用本来源线路）。
    public static let tvPreferBestSource = "settings.tv.preferBestSource"
    /// 视频控制条的位置：底部悬浮 / 顶栏融合。
    public static let videoControlPlacement = "settings.video.controlPlacement"
    /// HDR / 杜比视界片源的播放策略：自动 / 映射到 SDR / 保持原样。
    public static let videoHDRMode = "settings.video.hdrMode"
    /// 网络缓冲档位：省流 / 均衡 / 流畅。
    public static let videoBufferProfile = "settings.video.bufferProfile"
    /// 远端弱网自适应：网络变慢时临时降档，恢复后回到所选档位。
    public static let videoAdaptiveBuffering = "settings.video.adaptiveBuffering"
    /// 视频转码 / 边下边播缓存的总容量上限（GB）。
    public static let videoCacheLimitGB = "settings.video.cacheLimitGB"
    /// 按片源帧率切换显示器刷新率（24p → 24Hz）。
    public static let videoMatchDisplayRate = "settings.video.matchDisplayRate"
    /// 高倍速播放时保持音调不变。
    public static let videoPreservePitch = "settings.video.preservePitch"
    /// 音轨在一次 HLS 会话里全部装好，切换时不重启转码。
    public static let videoInstantAudioSwitch = "settings.video.instantAudioSwitch"
    /// 多声道输出：自动保留源声道 / 强制立体声。
    public static let audioDownmix = "settings.video.audioDownmix"
    /// 重编码目标编码：兼容 H.264 / 高效 HEVC / 低功耗 HEVC。
    public static let videoTranscodeMode = "settings.video.transcodeMode"
    /// 画面显示方式：适应 / 填充 / 拉伸 / 原始像素。
    public static let videoFramingMode = "settings.video.framingMode"
    /// 显示层比例预设：源比例 / 16:9 / 4:3 / 2.35:1 / 1:1。
    public static let videoAspectPreset = "settings.video.aspectPreset"
    /// 比例裁剪后的平移（-1...1）。
    public static let videoPanX = "settings.video.panX"
    public static let videoPanY = "settings.video.panY"
    /// 每部影片记住的手动字幕选择。
    public static func rememberedSubtitle(_ photoID: String) -> String {
        "settings.video.subtitleMemory.\(photoID)"
    }
    /// 本地 / SMB 视频自动挂载内嵌字幕轨。
    public static let videoAutoEmbeddedSubtitles = "settings.video.autoEmbeddedSubtitles"
    /// 自动挂载视频同目录下的同名外挂字幕。
    public static let videoAutoSiblingSubtitles = "settings.video.autoSiblingSubtitles"
    /// 播放后自动在线搜索并匹配一条字幕。
    public static let videoAutoOnlineSubtitles = "settings.video.autoOnlineSubtitles"
    /// 把播放状态交给系统「正在播放」，支持控制中心与键盘媒体键。
    public static let videoSystemMediaIntegration = "settings.video.systemMediaIntegration"
    /// 进度条悬停 / 拖动时显示该时间点的画面预览。
    public static let videoScrubPreview = "settings.video.scrubPreview"
    /// 网络资源海报缓存上限（GB）。
    public static let posterCacheLimitGB = "settings.catalog.posterCacheLimitGB"
    /// 缓存上限默认值迁移标记（海报 10 GB / 视频 50 GB）。
    public static let cacheLimitDefaultsVersion = "settings.cacheLimitDefaults.v2"
    /// 外挂字幕字号。
    public static let subtitleFontSize = "settings.video.subtitleFontSize"
    /// 默认音轨偏好：original（原声）/ zh / en。
    public static let videoPreferredAudio = "settings.video.preferredAudio"
    /// 默认字幕策略：auto（自动挂载）/ off（不自动挂）。
    public static let videoPreferredSubtitle = "settings.video.preferredSubtitle"
    /// 退出时记住倍速。
    public static let videoRememberSpeed = "settings.video.rememberSpeed"
    /// 上次使用的倍速。
    public static let videoLastSpeed = "settings.video.lastSpeed"
    /// 优先系统硬解：关闭后强制走转封装 / 软解路径。
    public static let videoPreferHardwareDecoding = "settings.video.preferHardwareDecoding"
    /// 是否允许画中画。
    public static let videoPiPEnabled = "settings.video.pipEnabled"
    /// 全局跳过片头秒数：剧集没有单独设置时用它兜底。
    public static let cinemaSkipIntroSeconds = "settings.cinema.skipIntroSeconds"
    /// 全局跳过片尾秒数。
    public static let cinemaSkipOutroSeconds = "settings.cinema.skipOutroSeconds"
    /// 刮削请求超时（秒）。
    public static let cinemaRequestTimeout = "settings.cinema.requestTimeout"
    /// 日志详细程度：important / standard / verbose。
    public static let cinemaLogLevel = "settings.cinema.logLevel"
    /// 刮削成功后导出 NFO 到同目录（默认关）。
    public static let cinemaExportNFO = "settings.cinema.exportNFO"
    /// 外挂字幕是否显示半透明底色。
    public static let subtitleBackground = "settings.video.subtitleBackground"
    /// 外挂字幕颜色：white / yellow / cyan / green。
    public static let subtitleColor = "settings.video.subtitleColor"
    /// 外挂字幕位置：bottom / lower / middle。
    public static let subtitlePosition = "settings.video.subtitlePosition"
    public static let trashRetentionDays = "settings.trash.retentionDays"
    public static let importCreateAlbums = "settings.import.createAlbums"
    public static let importPreserveStructure = "settings.import.preserveStructure"
    public static let importSkipDuplicates = "settings.import.skipDuplicates"
    public static let importVerifyCopies = "settings.import.verifyCopies"
    /// 旧版全局设置已迁入当前图库的一次性标记（仅 UserDefaults）。
    public static let libraryScopeMigrationDone = "settings.libraryScopeMigrationDone"
    /// 搜索结果的展示布局：列表 / 格子 / 画廊。
    public static let searchResultsLayout = "settings.searchResultsLayout"
    /// 本地模型清单地址（可替换为私有镜像或测试源）。
    public static let modelManifestURL = "settings.model.manifestURL"

    // MARK: 图像理解（端侧识别）

    public static let visionScene = "settings.vision.scene"
    public static let visionOCR = "settings.vision.ocr"
    public static let visionBarcode = "settings.vision.barcode"
    public static let visionPeople = "settings.vision.people"
    public static let visionObjects = "settings.vision.objects"
    public static let visionDocuments = "settings.vision.documents"
    public static let visionColors = "settings.vision.colors"
    public static let visionEmbedding = "settings.vision.embedding"
    /// OCR 语言，逗号分隔的 Vision 语言代码。
    public static let visionOCRLanguages = "settings.vision.ocrLanguages"
    /// 分析图的长边像素：800 / 1200 / 1600。
    public static let visionAnalysisPixel = "settings.vision.analysisPixel"
    /// Vision 分类置信度下限。
    public static let visionConfidence = "settings.vision.confidence"
    /// 每张照片最多保留多少个标签。
    public static let visionMaxTags = "settings.vision.maxTags"
    /// 文档区域最小占比（0–1），低于它就不裁剪。
    public static let visionDocumentMinRatio = "settings.vision.documentMinRatio"
    /// 自动把白名单标签写进关键词。
    public static let visionAutoKeywords = "settings.vision.autoKeywords"
    /// 每张照片自动写入的关键词上限。
    public static let visionAutoKeywordLimit = "settings.vision.autoKeywordLimit"
    /// 语义搜索参与统一搜索。
    public static let visionSemanticSearch = "settings.vision.semanticSearch"
    /// 相似照片阈值（0.80–0.98）与一次返回数量。
    public static let visionSimilarThreshold = "settings.vision.similarThreshold"
    public static let visionSimilarCount = "settings.vision.similarCount"
    /// 把 OCR 文本也写进关键词。
    public static let visionOCRToKeywords = "settings.vision.ocrToKeywords"
    /// 只给还没有标签的照片补标签。
    public static let visionOnlyUnlabeled = "settings.vision.onlyUnlabeled"

    // MARK: 影院刮削

    public static let cinemaProvider = "settings.cinema.provider"
    /// 刮削源尝试顺序（rawValue 数组），第一位即首选源。
    public static let cinemaSourceOrder = "settings.cinema.sourceOrder"
    // 以下 5 个敏感键只用于把旧版 `UserDefaults` 明文迁移进统一凭据保险库；
    // 新代码通过 `CinemaKeychain` 读写，不再访问这些键。
    public static let cinemaAPIKey = "settings.cinema.apiKey"
    public static let cinemaLanguage = "settings.cinema.language"
    public static let cinemaAPIBase = "settings.cinema.apiBase"
    public static let cinemaImageBase = "settings.cinema.imageBase"
    public static let cinemaAutoScrape = "settings.cinema.autoScrape"
    public static let cinemaDoubanBase = "settings.cinema.doubanBase"
    public static let cinemaDoubanCookie = "settings.cinema.doubanCookie"
    public static let cinemaTVDBKey = "settings.cinema.tvdbKey"
    public static let cinemaTVDBPin = "settings.cinema.tvdbPin"
    public static let cinemaSubtitleAPIKey = "settings.cinema.subtitleAPIKey"
    /// 在线字幕来源开关：OpenSubtitles / Assrt（伪射手）。
    public static let subtitleProviderOpenSubtitles = "settings.subtitle.provider.openSubtitles"
    public static let subtitleProviderAssrt = "settings.subtitle.provider.assrt"
    public static let cinemaParentalLevel = "settings.cinema.parentalLevel"
    /// 刮削并发数：同时处理多少个视频，默认 3。
    public static let cinemaScrapeConcurrency = "settings.cinema.scrapeConcurrency"

    /// 单个本地能力是否启用。模型文件存放在本机 Application Support，开关只表示用不用。
    public static func modelEnabled(_ id: String) -> String {
        "settings.model.\(id).enabled"
    }

    // MARK: 本机语言模型（采样与服务参数）

    /// 上下文窗口 num_ctx（token）。
    public static let llmNumCtx = "settings.llm.numCtx"
    /// 最大输出 num_predict（token）。
    public static let llmNumPredict = "settings.llm.numPredict"
    /// 采样温度。
    public static let llmTemperature = "settings.llm.temperature"

    // MARK: 客户端本机（iPhone / iPad）
    //
    // 这一组是 `luma.*` 前缀，与 Mac 的 `settings.*` 并存：
    // Mac 与客户端的 UserDefaults 各自独立，改键名只会丢用户已有的值，没有收益，
    // 所以字符串保持原样，只把「声明」收到这一处。
    // 其中 `mobileTV*` 三项与 Mac 的电视模块字面量相同，本来就跨端共用。

    /// 客户端外观：`PhoneAppearance` 的 rawValue（light / dark / system）。
    public static let mobileAppearance = "luma.appearance"
    /// 动效总开关。
    public static let mobileMotion = "luma.motion"
    /// 夜览：整页压一层暖色。
    public static let mobileNight = "luma.night"
    /// 降低透明度（毛玻璃改用实色底）。
    public static let mobileReduceTransparency = "luma.reduceTransparency"
    /// 画中画。
    public static let mobilePiP = "luma.pip"
    /// 进入 App 后自动回传新照片。
    public static let mobileAutoUpload = "luma.autoUpload"
    /// 只在 Wi-Fi 下回传与播放。
    public static let mobileWiFiOnly = "luma.wifiOnly"
    /// 手动填写的主机地址（扫码之外的兜底）。
    public static let mobileManualAddress = "luma.manual.address"
    /// 缓存超限自动清理。
    public static let mobileCacheAutoTrim = "luma.cache.autoTrim"

    /// 问 AI 光球：是否显示、上次停留的位置。
    public static let mobileAssistantOrb = "luma.assistant.orb"
    public static let mobileOrbDX = "luma.orb.dx"
    public static let mobileOrbDY = "luma.orb.dy"

    /// 功能拾起：关掉的页签不再出现（数据不删）。
    public static let mobileFeatureLibrary = "luma.feature.library"
    public static let mobileFeatureTV = "luma.feature.tv"
    public static let mobileFeatureCinema = "luma.feature.cinema"
    public static let mobileFeatureResource = "luma.feature.resource"

    /// 通知开关：新片上架 / 回传完成 / 分享 / 深链唤回。
    public static let mobileNotifyPremiere = "luma.notify.premiere"
    public static let mobileNotifyTransfer = "luma.notify.transfer"
    public static let mobileNotifyShare = "luma.notify.share"
    public static let mobileNotifyDeeplink = "luma.notify.deeplink"

    /// 客户端图库网格：每行张数、视频角标、已回传角标。
    public static let mobileLibraryColumns = "luma.library.columns"
    public static let mobileLibraryVideoBadge = "luma.library.videoBadge"
    public static let mobileLibrarySyncedBadge = "luma.library.syncedBadge"

    /// 电视：当前分段 / 当前源 / 当前分组 / 是否优先最优源。
    /// 前三项与 Mac 电视模块同名，跨端共用。
    public static let mobileTVSegment = "luma.tv.segment"
    public static let mobileTVSource = "luma.tv.source"
    public static let mobileTVGroup = "luma.tv.group"
    /// 分组方式：按类型 / 按省份 / 按国家，与 mac 的频道墙一致。
    public static let mobileTVGroupMode = "luma.tv.groupMode"
    public static let mobileTVPreferBestSource = "luma.tv.preferBestSource"

    /// 影院：当前分类 / 当前来源 / 排序。
    public static let mobileCinemaCategory = "luma.cinema.category"
    public static let mobileCinemaSource = "luma.cinema.source"
    public static let mobileCinemaSort = "luma.cinema.sort"
    /// 影院首页排版：compact（默认，卡片几乎挨着）/ roomy（留白）。
    public static let mobileCinemaDensity = "luma.cinema.density"

    /// 网络资源：当前站点 / 当前分组 / 排序 / 每行张数。
    public static let mobileResourceSource = "luma.resource.source"
    public static let mobileResourceGroup = "luma.resource.group"
    public static let mobileCatalogSort = "luma.catalog.sort"
    public static let mobileCatalogColumns = "luma.catalog.columns"

    /// 每个资源站各自记住的分类与分组位置。
    public static func mobileCatalogCategory(_ siteID: String) -> String {
        "luma.catalog.\(siteID).category"
    }

    public static func mobileCatalogGroup(_ siteID: String) -> String {
        "luma.catalog.\(siteID).group"
    }

    /// 弹幕：开关、字号、不透明度、显示区域、速度。
    public static let mobileDanmakuEnabled = "luma.danmaku.enabled"
    public static let mobileDanmakuSize = "luma.danmaku.size"
    public static let mobileDanmakuOpacity = "luma.danmaku.opacity"
    public static let mobileDanmakuArea = "luma.danmaku.area"
    public static let mobileDanmakuSpeed = "luma.danmaku.speed"

    // MARK: 电视库（Mac 与客户端共用 luma.tv.* 前缀）

    /// 电视源清单（JSON）与总开关、上次刷新时间、上次停留的分栏。
    public static let tvPlaylists = "luma.tv.playlists"
    public static let tvEnabled = "luma.tv.enabled"
    public static let tvRefreshedAt = "luma.tv.refreshedAt"
    public static let tvHubTab = "luma.tv.hubTab.v1"
    /// 频道墙密度。
    public static let tvChannelDensity = "luma.tv.channelDensity"
}