package ai.luma.android.tv.data

import ai.luma.android.tv.player.TvSoundMode

import android.content.Context

enum class TvMode(val key: String, val label: String, val detail: String) {
    Tv("tv", "电视", "直播、回看与节目单"),
    Cinema("cinema", "在线影院", "电影、电视剧与综艺"),
    Local("local", "本地影院", "NAS、网盘与本地片库"),
    Gallery("gallery", "主机图库", "家里的相册、回忆与体检"),
}

enum class TvAppearance(val key: String, val label: String) {
    Light("light", "浅色"),
    Dark("dark", "深色"),
    /// 日出浅色、日落深色：按当地日期推算日照区间（默认北纬 31°，无需定位权限）。
    System("system", "跟随日出日落"),
}

/// 日出日落：不申请定位权限，用太阳赤纬 + 默认纬度推算当天昼长。
/// 误差在半小时内，对「白天浅色 / 晚上深色」完全够用；跨时区/极昼极夜都有兜底。
object TvDaylight {

    fun isDarkNow(now: java.util.Calendar = java.util.Calendar.getInstance()): Boolean {
        val hour = now.get(java.util.Calendar.HOUR_OF_DAY) + now.get(java.util.Calendar.MINUTE) / 60.0
        val (sunrise, sunset) = window(now)
        return hour < sunrise || hour >= sunset
    }

    /// 当天日出 / 日落（本地时间，单位小时）。
    fun window(now: java.util.Calendar): Pair<Double, Double> {
        val dayOfYear = now.get(java.util.Calendar.DAY_OF_YEAR)
        // 太阳赤纬，单位弧度。
        val declination = Math.toRadians(23.44) *
            kotlin.math.sin(2 * Math.PI * (284 + dayOfYear) / 365.0)
        val latitude = Math.toRadians(31.0)
        val cosH = -kotlin.math.tan(latitude) * kotlin.math.tan(declination)
        // 极昼 / 极夜 / 数值越界：退回 6:30–18:30。
        if (cosH !in -1.0..1.0) return 6.5 to 18.5
        val dayLength = 2 * Math.toDegrees(kotlin.math.acos(cosH)) / 15.0
        // 中国统一东八区，正午按 12:00 近似即可。
        return (12.0 - dayLength / 2).coerceIn(4.0, 9.0) to (12.0 + dayLength / 2).coerceIn(15.0, 20.0)
    }
}

/// 与 Mac / iOS 的强调色**个数对齐**：石墨 + 10 个标准色 + 自定义，共 12 档。
/// 首档原来的「系统」只是个占位（颜色实际落在星蓝上，跟系统强调色无关），换成抹茶补齐黄绿色谱：
/// 色环上 35°（暮金）到 165°（薄荷）之间原本是空的，抹茶取 88°，离两边都远，跟谁都不撞。
enum class TvAccent(val key: String, val label: String) {
    Matcha("matcha", "抹茶"),
    Graphite("graphite", "石墨"),
    Blue("blue", "星蓝"),
    Indigo("indigo", "靛蓝"),
    Purple("purple", "暮紫"),
    Pink("pink", "桃粉"),
    Wine("wine", "酒红"),
    Orange("orange", "落日"),
    Gold("gold", "暮金"),
    Umber("umber", "赭石"),
    Mint("mint", "薄荷"),
    Custom("custom", "自定义"),
}

/// 主界面的「窗口排布」：三种都只是同一套内容的摆法，随时可换。
enum class TvLayout(val key: String, val label: String, val detail: String) {
    Top("top", "顶栏", "品牌与频道横排在顶部，最熟悉"),
    Side("side", "侧栏", "左侧竖排，画面更宽"),
    Immersive("immersive", "沉浸", "平时收起，按上键呼出"),
}

/// 画质增强：调色引擎下一版接入，这里先把选择记住。
enum class TvPictureMode(val key: String, val label: String, val detail: String) {
    Off("off", "原画", "按片源原样输出"),
    Cinema("cinema", "影院", "压高光、加对比，暗场更稳"),
    Vivid("vivid", "鲜艳", "提饱和与锐度，白天更通透"),
}

/// 默认画面比例：电视上片源比例五花八门，先把默认值定下来，播放时还能一键切换。
enum class TvPictureFit(val key: String, val label: String, val detail: String) {
    Fit("fit", "等比", "完整显示，两侧留黑边"),
    Fill("fill", "铺满", "拉满屏幕，比例会有轻微变化"),
    Zoom("zoom", "裁切", "切掉边缘铺满，人物更大"),
}

/// 夜间护眼：真实叠在画面上的一层，调完立刻能看见。
enum class TvNightMode(val key: String, val label: String, val detail: String) {
    Off("off", "关", "按片源原色显示"),
    Warm("warm", "暖光", "压蓝光、微微加暖，夜里不刺眼"),
    Dim("dim", "柔暗", "整体压暗一档，暗房看片更舒服"),
}

/// 字幕字号：本地片源的内嵌 / 外挂文字字幕会跟着变。
enum class TvSubtitleSize(val key: String, val label: String, val sp: Float) {
    Small("small", "小", 14f),
    Standard("standard", "标准", 18f),
    Large("large", "大", 24f),
}

/// 界面字号：电视看久了会觉得字大，给一档可调的整体缩放。
/// 只影响界面文字，不动视频字幕（字幕另有 TvSubtitleSize）。
enum class TvFontSize(val key: String, val label: String, val scale: Float) {
    Compact("compact", "紧凑", 0.88f),
    Standard("standard", "标准", 1f),
    Large("large", "大", 1.1f),
}

/// TV 本机偏好，与手机端的 `ClientPrefs` 独立，避免两台设备的主题互相覆盖。
class TvPrefs(context: Context) {

    private val appContext = context.applicationContext
    private val prefs = context.getSharedPreferences("luma.tv", Context.MODE_PRIVATE)

    init {
        // 字号默认从「紧凑」抬到「标准」：老用户没手动选过（或还是旧的默认紧凑）就跟着升级，
        // 手动选过「大」的保持不动。只跑一次，之后用户在「我的 → 眼感」里改的都不再覆盖。
        if (!prefs.getBoolean("ui.fontSize.migrated", false)) {
            val stored = prefs.getString("ui.fontSize", null)
            if (stored == null || stored == TvFontSize.Compact.key) {
                prefs.edit().putString("ui.fontSize", TvFontSize.Standard.key).apply()
            }
            prefs.edit().putBoolean("ui.fontSize.migrated", true).apply()
        }
    }

    var mode: TvMode?
        get() = prefs.getString("mode", null)?.let { key -> TvMode.entries.firstOrNull { it.key == key } }
        set(value) = prefs.edit().putString("mode", value?.key).apply()

    var appearance: TvAppearance
        get() = prefs.getString("appearance", null)?.let { key ->
            TvAppearance.entries.firstOrNull { it.key == key }
        } ?: TvAppearance.System
        set(value) = prefs.edit().putString("appearance", value.key).apply()

    var accent: TvAccent
        get() = prefs.getString("accent", null)?.let { key ->
            // 旧版本的 violet / coral / teal 键名映射到新枚举，避免升级后掉回默认色。
            when (key) {
                "violet" -> TvAccent.Purple
                "coral" -> TvAccent.Orange
                "teal" -> TvAccent.Wine
                "green" -> TvAccent.Umber
                "system" -> TvAccent.Matcha
                else -> TvAccent.entries.firstOrNull { it.key == key }
            }
        } ?: TvAccent.Blue
        set(value) = prefs.edit().putString("accent", value.key).apply()

    /// 自定义强调色（#RRGGBB）。默认取色相盘里的「石板」，保证一进自定义就有选中的那一枚；
    /// Mac 端默认 #5E5CE6，两边色相盘不同，各取自家盘里最稳的深色。
    var customAccent: String
        get() = prefs.getString("accent.custom", "#5E7290").orEmpty()
        set(value) = prefs.edit().putString("accent.custom", value).apply()

    var layout: TvLayout
        get() = prefs.getString("layout", null)?.let { key ->
            TvLayout.entries.firstOrNull { it.key == key }
        } ?: TvLayout.Top
        set(value) = prefs.edit().putString("layout", value.key).apply()

    /// 欢迎向导是否走完（眼感 → 主机 → 入口）。
    var onboarded: Boolean
        get() = prefs.getBoolean("onboarded", false)
        set(value) = prefs.edit().putBoolean("onboarded", value).apply()

    /// 浏览记录：最近进入的功能域，最多 5 条，最新的在前。
    var recentModes: List<TvMode>
        get() = prefs.getString("recent", "").orEmpty()
            .split(',')
            .mapNotNull { key -> TvMode.entries.firstOrNull { it.key == key } }
        set(value) = prefs.edit()
            .putString("recent", value.take(5).joinToString(",") { it.key })
            .apply()

    fun rememberMode(mode: TvMode) {
        recentModes = (listOf(mode) + recentModes.filter { it != mode }).take(5)
    }

    /// 音效模式：原声 / 5.1 上混 / 对白增强。
    var soundMode: TvSoundMode
        get() = prefs.getString("sound", null)?.let { key ->
            TvSoundMode.entries.firstOrNull { it.key == key }
        } ?: TvSoundMode.Native
        set(value) = prefs.edit().putString("sound", value.key).apply()

    var pictureMode: TvPictureMode
        get() = prefs.getString("picture", null)?.let { key ->
            TvPictureMode.entries.firstOrNull { it.key == key }
        } ?: TvPictureMode.Off
        set(value) = prefs.edit().putString("picture", value.key).apply()

    /// 默认画面比例，播放时还能在控制条里临时切换。
    var pictureFit: TvPictureFit
        get() = prefs.getString("picture.fit", null)?.let { key ->
            TvPictureFit.entries.firstOrNull { it.key == key }
        } ?: TvPictureFit.Fit
        set(value) = prefs.edit().putString("picture.fit", value.key).apply()

    /// 画面缩放（%）：电视的过扫描会吃掉边缘，留一档 94–100 可调。
    var pictureScale: Int
        get() = prefs.getInt("picture.scale", 100).coerceIn(90, 100)
        set(value) = prefs.edit().putInt("picture.scale", value.coerceIn(90, 100)).apply()

    /// 夜间护眼：直接叠在画面上的可见效果。
    var nightMode: TvNightMode
        get() = prefs.getString("picture.night", null)?.let { key ->
            TvNightMode.entries.firstOrNull { it.key == key }
        } ?: TvNightMode.Off
        set(value) = prefs.edit().putString("picture.night", value.key).apply()

    /// 字幕字号（本地片源的文字字幕）。
    var subtitleSize: TvSubtitleSize
        get() = prefs.getString("subtitle.size", null)?.let { key ->
            TvSubtitleSize.entries.firstOrNull { it.key == key }
        } ?: TvSubtitleSize.Standard
        set(value) = prefs.edit().putString("subtitle.size", value.key).apply()

    /// 界面字号：默认「标准」——1080p 客厅距离下紧凑档偏小，标准是最稳的一档。
    var fontSize: TvFontSize
        get() = prefs.getString("ui.fontSize", null)?.let { key ->
            TvFontSize.entries.firstOrNull { it.key == key }
        } ?: TvFontSize.Standard
        set(value) = prefs.edit().putString("ui.fontSize", value.key).apply()

    /// 退出时记住上次的台（默认开）；关掉就每次从第一台开始。
    var rememberOnExit: Boolean
        get() = prefs.getBoolean("exit.remember", true)
        set(value) = prefs.edit().putBoolean("exit.remember", value).apply()

    /// 听感增强：逐帧处理，切换不重建播放器。
    var soundSpeechBoost: Boolean
        get() = prefs.getBoolean("sound.speech", false)
        set(value) = prefs.edit().putBoolean("sound.speech", value).apply()

    var soundLoudness: Boolean
        get() = prefs.getBoolean("sound.loudness", false)
        set(value) = prefs.edit().putBoolean("sound.loudness", value).apply()

    var soundBass: Boolean
        get() = prefs.getBoolean("sound.bass", false)
        set(value) = prefs.edit().putBoolean("sound.bass", value).apply()

    var soundNight: Boolean
        get() = prefs.getBoolean("sound.night", false)
        set(value) = prefs.edit().putBoolean("sound.night", value).apply()

    /// 开机自启动（电视上通常希望直接进直播）。
    /// 默认关闭；关着时连广播组件都是 disabled，系统开机不会把它拉起来。
    var autoStart: Boolean
        get() = prefs.getBoolean("boot.autostart", false)
        set(value) {
            prefs.edit().putBoolean("boot.autostart", value).apply()
            syncBootReceiver()
        }

    /// 把「开机自启动」开关同步到 TvBootReceiver 组件状态：
    /// 关 = COMPONENT_DISABLED（manifest 默认也是 disabled），开 = enabled。
    /// 老版本把开关打开过的用户，启动时调一次即可迁移。
    fun syncBootReceiver() {
        runCatching {
            appContext.packageManager.setComponentEnabledSetting(
                android.content.ComponentName(appContext, ai.luma.android.tv.TvBootReceiver::class.java),
                if (autoStart) {
                    android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                } else {
                    android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                },
                android.content.pm.PackageManager.DONT_KILL_APP,
            )
        }
    }

    /// AI 助手总开关：接入页里就是一个开关，关了之后语音键只做搜索。
    var aiEnabled: Boolean
        get() = prefs.getBoolean("ai.enabled", true)
        set(value) = prefs.edit().putBoolean("ai.enabled", value).apply()

    /// 节目单缓存的有效期（小时）。超过就自动重拉。
    var epgRefreshHours: Int
        get() = prefs.getInt("epg.hours", 6).coerceIn(1, 48)
        set(value) = prefs.edit().putInt("epg.hours", value.coerceIn(1, 48)).apply()

    /// M3U 清单的有效期（小时）：这段时间内冷启动直接用本地缓存，不再整份重下。
    /// 换源 / 改了订阅地址时缓存键会变，自然失效，不用手动清。
    var channelRefreshHours: Int
        get() = prefs.getInt("channel.hours", 6).coerceIn(1, 168)
        set(value) = prefs.edit().putInt("channel.hours", value.coerceIn(1, 168)).apply()

    /// 上次看的台：换个台再回来、或者下次开机，直接落回这个台。
    /// 频道 id 带播放列表前缀，源换了就会变，所以同时存台名做兜底。
    var lastChannelId: String
        get() = prefs.getString("channel.last.id", "").orEmpty()
        set(value) = prefs.edit().putString("channel.last.id", value).apply()

    var lastChannelName: String
        get() = prefs.getString("channel.last.name", "").orEmpty()
        set(value) = prefs.edit().putString("channel.last.name", value).apply()

    fun rememberChannel(id: String, name: String) {
        prefs.edit().putString("channel.last.id", id).putString("channel.last.name", name).apply()
    }

    /// 节目单里被选中的「类型」Tab，下次打开菜单落回这里。
    var lastGuideGroup: String
        get() = prefs.getString("guide.group", "").orEmpty()
        set(value) = prefs.edit().putString("guide.group", value).apply()

    /// 栏目内的光标（第几张 / 第几块第几张）：关机或强杀进程后重启，落回上次停的位置。
    /// 按栏目各存一份，切栏目不会互相覆盖；值为空表示这个栏目还没记过。
    fun cinemaCursor(name: String): String =
        prefs.getString("cinema.cursor.$name", "").orEmpty()

    fun saveCinemaCursor(name: String, value: String) {
        prefs.edit().putString("cinema.cursor.$name", value).apply()
    }

    /// 打开就进电视（并回到上次那个台），而不是落回上次用的模块。
    /// 默认关：多数人打开拾光是想看片单，不是直接开台。
    var launchToTv: Boolean
        get() = prefs.getBoolean("launch.tv", false)
        set(value) = prefs.edit().putBoolean("launch.tv", value).apply()

    /// 连续起播失败的频道自动从列表里移走，避免每次换台都撞上死台。
    /// 默认关：源本身就不稳，自动移除会把「今天不通、明天能播」的台悄悄弄没
    /// （用户反馈 CCTV-5 / 6 / 5+ 不见了）。要清理由用户自己开。
    var autoRemoveDeadChannels: Boolean
        get() = prefs.getBoolean("tv.autoRemoveDead", false)
        set(value) = prefs.edit().putBoolean("tv.autoRemoveDead", value).apply()

    /// 失效频道档案（JSON：频道 id → 连续失败次数）。
    var channelHealth: String
        get() = prefs.getString("tv.channelHealth", "").orEmpty()
        set(value) = prefs.edit().putString("tv.channelHealth", value).apply()

    /// 用户手动从频道列表移走的台（JSON 数组）：与「连续失败自动移除」分开存，
    /// 这样换一份源、或者关掉自动移除，用户自己标记的错台仍然不出现。
    var hiddenChannels: String
        get() = prefs.getString("tv.hiddenChannels", "").orEmpty()
        set(value) = prefs.edit().putString("tv.hiddenChannels", value).apply()

    /// 用户标记为「错台」的线路（JSON：频道 id → [url…]）。
    /// 只影响这一条台的这几条线路，不动整份源，也不影响别的台。
    var lineBlocklist: String
        get() = prefs.getString("tv.lineBlocklist", "").orEmpty()
        set(value) = prefs.edit().putString("tv.lineBlocklist", value).apply()

    /// 线路记忆（JSON：频道 id → { url, ms, at }），换台直接落到上次测速最快的那条。
    var lineMemory: String
        get() = prefs.getString("tv.lineMemory", "").orEmpty()
        set(value) = prefs.edit().putString("tv.lineMemory", value).apply()

    /// 回看能力档案（JSON：频道 id → true/false），真机验证过之后就不再反复试。
    var catchUpMemory: String
        get() = prefs.getString("tv.catchUpMemory", "").orEmpty()
        set(value) = prefs.edit().putString("tv.catchUpMemory", value).apply()

    /// 图片缓存总预算（MB）：默认 4GB，设置里可选 1 / 2 / 4 / 8GB。
    /// Coil 磁盘缓存启动时读取，改完下次启动生效；豆瓣图目录按 1/4 预算分配。
    var imageCacheMb: Int
        get() = prefs.getInt("image.cacheMb", 4096).coerceIn(1024, 16384)
        set(value) = prefs.edit().putInt("image.cacheMb", value.coerceIn(1024, 16384)).apply()

    /// 图片冷归档到 NAS（SMB）：本机只留热图，旧图归档到 NAS。
    var imageNasEnabled: Boolean
        get() = prefs.getBoolean("image.nas.enabled", false)
        set(value) = prefs.edit().putBoolean("image.nas.enabled", value).apply()

    /// 归档使用的网络存储来源 id（LocalSourceKind.SMB）。
    var imageNasSourceId: String
        get() = prefs.getString("image.nas.sourceId", "").orEmpty()
        set(value) = prefs.edit().putString("image.nas.sourceId", value).apply()

    /// 节目预约（JSON 数组）：重启之后还在，到点才会提醒。
    var bookings: String
        get() = prefs.getString("tv.bookings", "").orEmpty()
        set(value) = prefs.edit().putString("tv.bookings", value).apply()

    /// 频道清单本地缓存：首次解析后落盘，下次冷启动秒开，再后台刷新。
    var channelCacheEnabled: Boolean
        get() = prefs.getBoolean("tv.channelCache", true)
        set(value) = prefs.edit().putBoolean("tv.channelCache", value).apply()

    /// 影院聚合结果缓存：先把上次的片单铺上，再后台刷新。
    var cinemaCacheEnabled: Boolean
        get() = prefs.getBoolean("cinema.cache", true)
        set(value) = prefs.edit().putBoolean("cinema.cache", value).apply()

    /// 影院海报栅格每行几列：默认 6 列，电视看久了可以换 4–8 列。
    var cinemaColumns: Int
        get() = prefs.getInt("cinema.columns", 6).coerceIn(4, 8)
        set(value) = prefs.edit().putInt("cinema.columns", value.coerceIn(4, 8)).apply()

    /// 首页排版：紧凑（卡片几乎挨着）/ 留白（多留缝）。
    var cinemaCompact: Boolean
        get() = prefs.getBoolean("cinema.compact", true)
        set(value) = prefs.edit().putBoolean("cinema.compact", value).apply()

    /// 首屏之后后台预热两条连接：只省下一次握手时间，不影响内容正确性。
    var cinemaWarmConnections: Boolean
        get() = prefs.getBoolean("cinema.warm", true)
        set(value) = prefs.edit().putBoolean("cinema.warm", value).apply()

    /// 顶部影院栏目（按 `TvSection.name` 存，逗号分隔）。空 = 用默认那一套。
    var cinemaTabsRaw: String
        get() = prefs.getString("cinema.tabs", "").orEmpty()
        set(value) = prefs.edit().putString("cinema.tabs", value).apply()

    /// 上次停在的影院栏目（`TvSection.name`）：下次冷启动直接落回这里。
    var cinemaSection: String
        get() = prefs.getString("cinema.section", "").orEmpty()
        set(value) = prefs.edit().putString("cinema.section", value).apply()

    /// 每栏目筛选（JSON：频道 key → {area,type,year,order}）：关掉 App 也还在。
    var cinemaFiltersRaw: String
        get() = prefs.getString("cinema.filters", "").orEmpty()
        set(value) = prefs.edit().putString("cinema.filters", value).apply()

    /// 某栏目某地区「怎么拉都很少」的标记（JSON：频道 key → [地区]）。
    /// 补齐跑完仍不足 4 部就记下来，下次不再把这个地区摆进选项里——
    /// 让用户选中一个注定只有一两条的地区，比不给这个选项更糟。
    var cinemaThinRegionsRaw: String
        get() = prefs.getString("cinema.thinRegions", "").orEmpty()
        set(value) = prefs.edit().putString("cinema.thinRegions", value).apply()

    /// 影院搜索最近搜过的词（换行分隔，最多 12 条，新的在前）。
    /// 搜索页空态与键盘候选都靠它，换台 / 关机后还在。
    var cinemaSearchRecent: String
        get() = prefs.getString("cinema.search.recent", "").orEmpty()
        set(value) = prefs.edit().putString("cinema.search.recent", value).apply()

    fun searchRecentList(): List<String> =
        cinemaSearchRecent.split('\n').map { it.trim() }.filter { it.isNotEmpty() }

    fun rememberSearch(word: String) {
        // 换行会把一条拆成两条，直接压成空格。
        val clean = word.trim().replace('\n', ' ')
        if (clean.isEmpty()) return
        cinemaSearchRecent = (listOf(clean) + searchRecentList().filter { it != clean })
            .take(12)
            .joinToString("\n")
    }

    /// 搜刮源：TMDB（海报、评分、简介）与豆瓣（口碑 / 榜单）。
    var tmdbKey: String
        get() = prefs.getString("scrape.tmdb.key", "").orEmpty()
        set(value) = prefs.edit().putString("scrape.tmdb.key", value).apply()

    var tmdbLanguage: String
        get() = prefs.getString("scrape.tmdb.lang", "zh-CN").orEmpty()
        set(value) = prefs.edit().putString("scrape.tmdb.lang", value).apply()

    var tmdbRegion: String
        get() = prefs.getString("scrape.tmdb.region", "CN").orEmpty()
        set(value) = prefs.edit().putString("scrape.tmdb.region", value).apply()

    /// 豆瓣：Cookie 与镜像地址（豆瓣 403/418 时换镜像）。
    var doubanCookie: String
        get() = prefs.getString("scrape.douban.cookie", "").orEmpty()
        set(value) = prefs.edit().putString("scrape.douban.cookie", value).apply()

    var doubanBase: String
        get() = prefs.getString("scrape.douban.base", "https://movie.douban.com").orEmpty()
        set(value) = prefs.edit().putString("scrape.douban.base", value).apply()

    var scrapeEnabled: Boolean
        get() = prefs.getBoolean("scrape.enabled", true)
        set(value) = prefs.edit().putBoolean("scrape.enabled", value).apply()
}