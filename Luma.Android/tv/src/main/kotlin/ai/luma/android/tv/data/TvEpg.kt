package ai.luma.android.tv.data

import android.content.Context
import ai.luma.android.core.EPGData
import ai.luma.android.core.EPGProgram
import ai.luma.android.core.HostTVPlaylist
import ai.luma.android.core.M3UPlaylist
import ai.luma.android.core.Net
import ai.luma.android.core.TVChannelInfo
import ai.luma.android.core.TVEPGMatching
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject
import org.xmlpull.v1.XmlPullParser
import java.io.File
import java.io.InputStream
import java.security.MessageDigest
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.zip.GZIPInputStream
import java.util.zip.GZIPOutputStream

/// 节目单缓存：每个 EPG 地址一份 gzip XML + 一份 meta，落 App 私有目录。
///
/// 关键点：**不用正则整份解析**。Z9X 只有 2GB 内存，5.7MB 的 XML 用正则 findAll
/// 会产生大量中间字符串，主线程被 GC 拖到 ANR、进程被系统回收。这里改成
/// XmlPullParser 流式读取，并且只保留「本机频道表里有的频道 + 前后四天」的节目。
object TvEpgCache {

    private const val DIR = "epg"
    private const val META = "meta.json"
    /// 内置源声明 2 份（fanmingming / epg.pw），港台频道再补 2 份（FEED_HK_*），
    /// 用户自己接的源也会进这个列表：上限留 6 份，否则末尾的港台两份会被 take 掉。
    private const val MAX_FEEDS = 6
    private const val FETCH_TIMEOUT_MS = 20_000
    // 节目单要能往前翻 3 天（配合回看），往后留 3 天够预约。
    private const val PAST_WINDOW_MS = 96 * 3_600_000L
    private const val FUTURE_WINDOW_MS = 72 * 3_600_000L

    /// 港台补充节目单：内地那份 `fanmingming/e.xml` 只有 123 个台，
    /// 翡翠台 / 明珠台 / 港台电视 31-35 / ViuTV / HOY 全都没有。
    /// 两份都是实测可用的公开源，只有当前频道表里真的出现港台频道时才拉：
    /// - epg.pw：TVB 系 + 港台电视 + ViuTV（1.76MB gz / 230 台 / 4.8 万档）
    /// - litiande03：HOY 76/77/78 + TVB 系（2.07MB gz / 477 台 / 14.8 万档）
    private const val FEED_HK_TVB = "https://epg.pw/xmltv/epg_HK.xml"
    private const val FEED_HK_HOY = "https://cdn.jsdelivr.net/gh/litiande03/epg@master/pl.xml.gz"

    /// 台名 / 栏目 / tvg-id 里出现这些词，就认为这台需要对应的港台节目单。
    private val HK_TVB_HINTS = listOf("翡翠", "明珠", "港台电视", "viutv", "now tv", "无线新闻", "無綫")
    private val HK_ID_HINTS = listOf(".hk", "hk-", "_hk", "hongkong")

    // 解析结果在内存里留一份：关掉节目单再打开，不用再把 gzip 解一遍。
    @Volatile private var memory: EPGData? = null
    @Volatile private var memoryKey: String = ""

    // 读缓存的互斥：预热（进电视时）与打开节目导航可能同时触发，
    // 不加锁会把同一份 777KB 解析文件读两遍、索引建两遍（盒子上一共要三秒）。
    private val loadLock = Mutex()

    // 解析结果的落盘放到独立低优先级线程：写 777KB gzip 要几百毫秒，
    // 不能挂在「打开节目导航」的路径上等它写完。
    private val writer = java.util.concurrent.Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "luma-epg-write").apply {
            isDaemon = true
            priority = Thread.MIN_PRIORITY
        }
    }

    /// 缓存签名只认「内容」，不认顺序与对象哈希。
    /// 以前用 `channels.hashCode()`：多源合并后每次启动的频道顺序都可能不同，
    /// 签名就天天变 → 每次冷启动都判定缓存失效 → 重新下载 + 解整份 XML（最慢几十秒），
    /// 这正是「第一次点节目导航很慢」的主因。
    /// 现在按「频道身份（tvg-id / 归一后的台名）排序集合」算：顺序无关，加台删台照样能感知。
    private fun signature(playlists: List<HostTVPlaylist>, channels: List<TVChannelInfo>): String {
        val feeds = playlists.joinToString("|") {
            it.id + ":" + it.urlString + ":" + it.inlinePlaylist.hashCode()
        }
        val identities = channels.map { channel ->
            channel.tvgID?.trim()?.takeIf { it.isNotEmpty() }?.let(TVEPGMatching::key)
                ?: TVEPGMatching.nameKey(channel.name)
        }.filter { it.isNotEmpty() }.distinct().sorted().joinToString(",")
        // 归一算法升级（繁体 / 别名）时改版本号：旧已解析缓存整份失效，避免继续缺台。
        return feeds + "#" + identities.hashCode() + "#v3"
    }

    data class Status(
        val lastSync: Long = 0L,
        val feeds: Int = 0,
        val programs: Int = 0,
        val fromCache: Boolean = false,
        val error: String? = null,
    )

    data class Result(val data: EPGData?, val status: Status)

    /// 从播放列表里收集 EPG 地址：源声明的优先，其次读 M3U 头部 `x-tvg-url`。
    /// 频道表里出现港台频道时，再补两份港台源（见 `FEED_HK_*`）。
    fun urls(playlists: List<HostTVPlaylist>, channels: List<TVChannelInfo>): List<String> = buildList {
        playlists.forEach { playlist ->
            playlist.epgURLString?.trim()?.takeIf { it.isNotEmpty() }
                ?.split(',')?.map { it.trim() }?.filter { it.isNotEmpty() }?.let { addAll(it) }
            playlist.inlinePlaylist?.let { inline ->
                M3UPlaylist.epgURL(inline)?.takeIf { it.isNotBlank() }?.let { add(it) }
            }
        }
        val hk = needsHkFeeds(channels)
        if (hk.tvb) add(FEED_HK_TVB)
        if (hk.hoy) add(FEED_HK_HOY)
    }.distinct().take(MAX_FEEDS)

    private data class HkNeeds(val tvb: Boolean, val hoy: Boolean)

    /// 只有频道表里真的存在对应港台频道时才拉那一份：
    /// 内地频道用户不增加流量与解析耗时；只有 HOY 的用户不必下 epg.pw。
    private fun needsHkFeeds(channels: List<TVChannelInfo>): HkNeeds {
        var tvb = false
        var hoy = false
        channels.forEach { channel ->
            val name = channel.name.lowercase()
            val tvg = channel.tvgID.orEmpty().lowercase()
            val group = channel.group.lowercase()
            // 栏目直接写着香港 / 港澳时不知道具体是哪几台，两份都拉。
            val hkGroup = group.contains("香港") || group.contains("港澳")
            if (hkGroup) {
                tvb = true
                hoy = true
            }
            if (HK_TVB_HINTS.any { name.contains(it) }) tvb = true
            // TVBS 是台湾台，不能因为含 TVB 就把整份港台节目单拉下来。
            if (name.contains("tvb") && !name.contains("tvbs")) tvb = true
            if (name.contains("hoy")) hoy = true
            if (HK_ID_HINTS.any { tvg.contains(it) }) tvb = true
        }
        return HkNeeds(tvb, hoy)
    }

    fun lastSync(context: Context): Long = meta(context).optLong("last", 0L)

    /// 当前频道表是否已经有精确签名的已解析缓存。
    /// 没有就说明频道表变过（新加了卫视 / 港澳台），旧缓存里可能整台缺失，
    /// 不能因为「节目单文件还年轻」就一直拿旧结果顶着。
    fun hasParsed(context: Context,
                  playlists: List<HostTVPlaylist>,
                  channels: List<TVChannelInfo>): Boolean {
        val key = signature(playlists, channels)
        if (memoryKey == key) return true
        if (parsedFile(context, key).exists()) return true
        // 签名变了但目录里还有一份已解析缓存：loadCached 会用 readAnyParsed 立刻铺上，
        // 不该判成「没有缓存」去强制联网重算 —— 那会把首次打开拖到几十秒。
        return anyParsedExists(context)
    }

    private fun anyParsedExists(context: Context): Boolean = runCatching {
        directory(context).listFiles()
            ?.any { it.name.startsWith("parsed_") && it.name.endsWith(".txt.gz") } == true
    }.getOrDefault(false)

    fun ageMs(context: Context, url: String): Long {
        val at = meta(context).optJSONObject("feeds")?.optJSONObject(key(url))?.optLong("at", 0L) ?: 0L
        return if (at <= 0L) Long.MAX_VALUE else System.currentTimeMillis() - at
    }

    /// 只读「已解析」缓存，绝不解析 XML、不联网：出画后在后台补一份，
    /// 让「正在播」那一行有节目名，同时不占启动时的 CPU。
    suspend fun loadParsed(
        context: Context,
        playlists: List<HostTVPlaylist>,
        channels: List<TVChannelInfo>,
    ): EPGData? = withContext(Dispatchers.IO) {
        loadLock.withLock {
            val key = signature(playlists, channels)
            memory?.takeIf { memoryKey == key }?.let { return@withLock it }
            val started = System.currentTimeMillis()
            val hit = readParsed(context, key) ?: readAnyParsed(context, channels)
            android.util.Log.i(
                "LumaEpg",
                "loadParsed ${System.currentTimeMillis() - started}ms hit=${hit != null} programs=${hit?.programs?.size ?: 0}",
            )
            hit?.also {
                memory = it
                memoryKey = key
            }
        }
    }

    /// 只读缓存，不碰网络：进电视时先把已有的节目单铺上。
    suspend fun loadCached(
        context: Context,
        playlists: List<HostTVPlaylist>,
        channels: List<TVChannelInfo>,
    ): EPGData? = withContext(Dispatchers.IO) {
        loadLock.withLock {
            val started = System.currentTimeMillis()
            val key = signature(playlists, channels)
            memory?.takeIf { memoryKey == key }?.let { return@withLock it }
            // 先读「已解析」缓存：省掉压缩包里几 MB XML 的流式解析（实测这一步要 5~8 秒）。
            val exact = readParsed(context, key)
            val parsedCache = exact ?: readAnyParsed(context, channels)
            if (parsedCache != null) {
                memory = parsedCache
                memoryKey = key
                // 用的是「别的签名」的缓存（频道表变过）：按当前频道表过滤后存成精确签名，
                // 下次启动直接命中，不必再整份过滤一遍（这一步要一两秒）。
                if (exact == null) {
                    val app = context.applicationContext
                    writer.execute { runCatching { writeParsed(app, key, parsedCache) } }
                }
                android.util.Log.i(
                    "LumaEpg",
                    "loadCached(parsed) ${System.currentTimeMillis() - started}ms programs=${parsedCache.programs.size} " +
                        "exact=${exact != null}",
                )
                return@withLock parsedCache
            }
            val filter = Filter.of(channels)
            val feeds = urls(playlists, channels).mapNotNull { url -> readCached(context, url, filter) }
            val merged = merge(feeds)?.warmIndex()
            if (merged != null) {
                memory = merged
                memoryKey = key
                writeParsed(context, key, merged)
            }
            // 节目单加载慢的时候，用这行日志判断是「解压 + 解析」慢还是「根本没缓存」。
            android.util.Log.i(
                "LumaEpg",
                "loadCached ${System.currentTimeMillis() - started}ms feeds=${feeds.size} programs=${merged?.programs?.size ?: 0}",
            )
            merged
        }
    }

    /// 拉取：缓存还新鲜就跳过；`force = true` 时全部重拉（手动刷新）。
    suspend fun refresh(
        context: Context,
        playlists: List<HostTVPlaylist>,
        channels: List<TVChannelInfo>,
        force: Boolean,
        hours: Int = 6,
    ): Result = withContext(Dispatchers.IO) {
        val started = System.currentTimeMillis()
        val targets = urls(playlists, channels)
        if (targets.isEmpty()) {
            return@withContext Result(null, Status(error = "播放列表里没有节目单地址"))
        }
        val sig = signature(playlists, channels)
        val mem = memory?.takeIf { memoryKey == sig }
        val young = { url: String -> ageMs(context, url) in 0 until hours * 3_600_000L }
        // 内存里已经是这份频道表的成品、而且所有源都还新鲜：直接交回去。
        // 既不下载，也不把磁盘上的 XML 再解一遍（单份解析就要 5~8 秒）。
        if (!force && mem != null && targets.all(young)) {
            return@withContext Result(
                mem,
                Status(lastSync(context), targets.size, mem.programs.size, fromCache = true),
            )
        }
        val filter = Filter.of(channels)
        val feeds = mutableListOf<EPGData>()
        var cachedOnly = true
        var error: String? = null
        // 只把「这次真的拿到并解析成功」的源记成已同步：港台源偶发 403 / 超时时，
        // 不能因为内地那份成功就把它也标成新鲜，否则 6 小时内都不会再补拉。
        val synced = mutableListOf<String>()
        // 只重下拉过期的源，并且并发下载：六份源串行 × 20 秒超时，一次刷新能拖到两分钟；
        // 下载阶段是纯 IO 等待，叠起来不占 CPU。解析仍串行，别在 2G 盒子上同时啃六份 XML。
        val stale = targets.filter { force || !young(it) }
        // 每批最多 3 个同时下：一次把 6 份 × 2MB 全压上去，会把正在播的直播流挤到卡。
        val downloaded = stale.chunked(3).flatMap { batch ->
            coroutineScope {
                batch.map { url ->
                    async { url to runCatching { Net.bytes(url, timeoutMs = FETCH_TIMEOUT_MS) }.getOrNull() }
                }.awaitAll()
            }
        }
        downloaded.forEach { (url, bytes) ->
            if (bytes == null || bytes.isEmpty()) {
                error = "节目单下载失败，先看缓存"
                if (mem == null) readCached(context, url, filter)?.let { feeds += it }
                return@forEach
            }
            save(context, url, bytes)
            // 注意：save() 落盘的是 gzip，这里必须解析内存里的原始字节，
            // 不能用 fileFor(...).inputStream() 去读（会拿到 gzip 头，解析必失败）。
            val parsed = runCatching {
                maybeGunzip(bytes).use { parseFeed(it, filter) }
            }.getOrNull()
            if (parsed == null || parsed.programs.isEmpty()) {
                error = "节目单里没有匹配到的频道"
                return@forEach
            }
            feeds += parsed
            cachedOnly = false
            synced += url
        }
        // 没重下的源（还新鲜）已经在内存成品里，直接并回来，不必再从磁盘解 XML。
        if (mem != null && !force) {
            feeds += mem
        } else {
            targets.filter { it !in stale }.forEach { url ->
                readCached(context, url, filter)?.let { feeds += it }
            }
        }
        if (synced.isNotEmpty()) markSync(context, synced)
        val merged = merge(feeds)?.warmIndex()
        if (merged != null) {
            memory = merged
            memoryKey = sig
            writeParsed(context, memoryKey, merged)
        }
        android.util.Log.i(
            "LumaEpg",
            "refresh ${System.currentTimeMillis() - started}ms feeds=${synced.size}/${targets.size} " +
                "stale=${stale.size} programs=${merged?.programs?.size ?: 0}",
        )
        Result(
            merged,
            Status(
                lastSync = lastSync(context),
                feeds = targets.size,
                programs = merged?.programs?.size ?: 0,
                fromCache = cachedOnly,
                error = if (merged == null) error else null,
            ),
        )
    }

    fun clear(context: Context) {
        memory = null
        memoryKey = ""
        runCatching { directory(context).listFiles()?.forEach { it.delete() } }
    }

    /// 「数据与缓存」页用的概览：占用体积 / 源数 / 上次同步时间。
    /// meta.json 只有几十字节，读它不会像读频道表那样把主线程拖住。
    data class Usage(val bytes: Long = 0L, val feeds: Int = 0, val lastSync: Long = 0L)

    fun usage(context: Context): Usage = runCatching {
        val bytes = directory(context).listFiles()?.sumOf { it.length() } ?: 0L
        val meta = meta(context)
        Usage(
            bytes = bytes,
            feeds = meta.optJSONObject("feeds")?.length() ?: 0,
            lastSync = meta.optLong("last", 0L),
        )
    }.getOrDefault(Usage())

    // MARK: - 解析（流式 + 过滤）

    /// 只留本机频道表里的频道，时间窗也只留前后几天，内存从数百 MB 降到几 MB。
    ///
    /// 匹配必须先归一化：EPG 用 `CCTV5`，直播源用 `tvg-id="CCTV-5"`，差一个横线就会把
    /// 整个央视的节目单丢掉。归一化只去掉分隔符、保留字母数字与 `+`（区分 CCTV5 与 CCTV5+）。
    private class Filter(
        val ids: Map<String, Long>,
        val names: Map<String, Long>,
        val now: Long,
    ) {
        // XMLTV 是按频道分块排列的，同一个 channel id 会连续出现几千次：
        // 记住第一次的匹配结果，解析成本从「每条节目都归一化 + 前缀匹配」降到一次查表。
        private val keepCache = HashMap<String, Long?>(1024)
        // epg.pw 这类源用数字 id（`<channel id="368366">` + `display-name 翡翠台`），
        // 节目行的 channel 属性对不上任何台名，只能靠 <channel> 里登记的台名兜底。
        private val displayById = HashMap<String, List<String>>()

        fun register(id: String, displays: List<String>) {
            if (id.isNotBlank() && displays.isNotEmpty()) displayById[id] = displays
        }

        /// 命中返回该台的节目单偏移（毫秒，可能为 0），不命中返回 null。
        fun shiftFor(channelID: String): Long? {
            if (keepCache.containsKey(channelID)) return keepCache[channelID]
            val result = match(channelID)
                ?: displayById[channelID]?.firstNotNullOfOrNull { shiftForName(it) }
            if (keepCache.size < 8192) keepCache[channelID] = result
            return result
        }

        /// 按 XMLTV display-name 反查本机频道：精确名 → 别名 → 唯一包含。
        private fun shiftForName(display: String): Long? {
            val key = TVEPGMatching.nameKey(display)
            if (key.isNotEmpty()) names[key]?.let { return it }
            TVEPGMatching.aliasKeys(display).firstNotNullOfOrNull { names[it] ?: ids[it] }
                ?.let { return it }
            if (key.length < 2) return null
            // 互相包含只认唯一候选：「翡翠台」不会把「黃金翡翠台」也算进来。
            val matched = LinkedHashMap<String, Long>()
            names.forEach { (name, shift) ->
                if (name.contains(key) || key.contains(name)) matched[name] = shift
            }
            return matched.values.singleOrNull()
        }

        private fun match(channelID: String): Long? {
            if (ids.isEmpty() && names.isEmpty()) return 0L
            val key = TVEPGMatching.key(channelID)
            if (key.isEmpty()) return null
            ids[key]?.let { return it }
            names[key]?.let { return it }
            // 别名 / 繁体：XMLTV 写「凤凰中文」，直播源写「凤凰卫视中文台」，归一后是同一台。
            val nameKey = TVEPGMatching.nameKey(channelID)
            if (nameKey.isNotEmpty()) names[nameKey]?.let { return it }
            // 前缀式宽松匹配：EPG 写长名（CCTV5体育），余下必须是中文；频道 ID 很短，逐个前缀查表即可。
            for (i in 1..key.length) {
                val head = key.substring(0, i)
                val shift = names[head] ?: continue
                if (i == key.length || key.substring(i).all { it.code > 0x2E80 }) return shift
            }
            return null
        }

        fun inWindow(start: Long, stop: Long): Boolean =
            stop >= now - PAST_WINDOW_MS && start <= now + FUTURE_WINDOW_MS

        companion object {
            fun of(channels: List<TVChannelInfo>): Filter {
                val ids = LinkedHashMap<String, Long>()
                val names = LinkedHashMap<String, Long>()
                channels.forEach { channel ->
                    // tvg-shift 以小时写在源里，这里换成毫秒；同台多条线路取先出现的那条。
                    val shift = channel.epgShiftMinutes.toLong() * 60_000L
                    channel.tvgID?.trim()?.takeIf { it.isNotEmpty() }
                        ?.let(TVEPGMatching::key)?.takeIf { it.isNotEmpty() }
                        ?.let { ids.putIfAbsent(it, shift) }
                    channel.name.trim().takeIf { it.isNotEmpty() }
                        ?.let(TVEPGMatching::nameKey)?.takeIf { it.isNotEmpty() }
                        ?.let { names.putIfAbsent(it, shift) }
                }
                return Filter(ids, names, System.currentTimeMillis())
            }
        }
    }

    /// 源的压缩格式不固定：有的直接给明文 XML，有的给 `.xml.gz`（按魔数判断），
    /// 这里统一成一条流交给 parseFeed，避免把 gzip 头当成 XML 去解析。
    private fun maybeGunzip(bytes: ByteArray): InputStream {
        val gzipped = bytes.size >= 2 &&
            bytes[0] == 0x1F.toByte() && bytes[1] == 0x8B.toByte()
        return if (gzipped) {
            GZIPInputStream(bytes.inputStream().buffered())
        } else {
            bytes.inputStream()
        }
    }

    private fun parseFeed(stream: InputStream, filter: Filter): EPGData {
        val parser = android.util.Xml.newPullParser()
        parser.setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, false)
        parser.setInput(stream, null)

        val channelNames = mutableMapOf<String, List<String>>()
        val programs = mutableListOf<EPGProgram>()

        var currentChannel: String? = null
        var currentDisplays: MutableList<String>? = null
        var inProgramme = false
        var progChannel: String? = null
        var progStart = 0L
        var progStop = 0L
        var textField: String? = null
        val textBuffer = StringBuilder()

        var event = parser.eventType
        while (event != XmlPullParser.END_DOCUMENT) {
            when (event) {
                XmlPullParser.START_TAG -> when (parser.name) {
                    "channel" -> {
                        currentChannel = parser.getAttributeValue(null, "id")
                        currentDisplays = mutableListOf()
                    }
                    "display-name" -> {
                        textField = "display"
                        textBuffer.setLength(0)
                    }
                    "programme" -> {
                        val channel = parser.getAttributeValue(null, "channel").orEmpty()
                        val start = parseXmltvTime(parser.getAttributeValue(null, "start"))
                        val stop = parseXmltvTime(parser.getAttributeValue(null, "stop"))
                            ?: start?.plus(3_600_000)
                        // 源的 tvg-shift：节目单时间整体平移，避免整列节目错几个小时。
                        val shift = filter.shiftFor(channel)
                        val keep = start != null && stop != null && shift != null &&
                            filter.inWindow(start + shift, stop + shift)
                        inProgramme = keep
                        if (keep) {
                            progChannel = channel
                            progStart = start!! + shift!!
                            progStop = stop!! + shift!!
                        }
                    }
                    "title" -> if (inProgramme) {
                        textField = "title"
                        textBuffer.setLength(0)
                    }
                    "desc" -> if (inProgramme) {
                        textField = "desc"
                        textBuffer.setLength(0)
                    }
                }
                XmlPullParser.TEXT -> if (textField != null) textBuffer.append(parser.text.orEmpty())
                XmlPullParser.END_TAG -> when (parser.name) {
                    "display-name" -> {
                        if (textField == "display" && textBuffer.isNotBlank()) {
                            currentDisplays?.add(textBuffer.toString().trim())
                        }
                        textField = null
                    }
                    "channel" -> {
                        val id = currentChannel
                        if (!id.isNullOrBlank()) {
                            val displays = currentDisplays?.toList().orEmpty()
                            channelNames[id] = displays
                            // 数字 id 的源（epg.pw）只能靠这里的台名把 id 和本机频道对上。
                            filter.register(id, displays)
                        }
                        currentChannel = null
                        currentDisplays = null
                    }
                    "title" -> {
                        if (inProgramme && textField == "title") {
                            collectProgram(programs, progChannel, progStart, progStop, textBuffer.toString(), null)
                        }
                        textField = null
                    }
                    "desc" -> {
                        if (inProgramme && textField == "desc") {
                            val desc = textBuffer.toString().trim().takeIf { it.isNotEmpty() }
                            if (desc != null) {
                                // 描述通常跟标题同一段，回填到刚才那条节目上。
                                val last = programs.lastOrNull()
                                if (last != null && last.channelID == progChannel && last.startMs == progStart) {
                                    programs[programs.lastIndex] = last.copy(desc = desc)
                                }
                            }
                        }
                        textField = null
                    }
                    "programme" -> {
                        inProgramme = false
                        progChannel = null
                    }
                }
            }
            event = parser.next()
        }
        // 同一份 XML 里会重复出现同频道同开播时间的节目（源本身有重复），
        // 不去重会让 Compose LazyColumn 的 key 冲突直接崩溃。
        return EPGData(programs.distinctBy { it.id }.sortedBy { it.startMs }, channelNames)
    }

    private fun collectProgram(
        into: MutableList<EPGProgram>,
        channel: String?,
        start: Long,
        stop: Long,
        title: String,
        desc: String?,
    ) {
        val name = title.trim()
        if (channel.isNullOrBlank() || name.isEmpty()) return
        into += EPGProgram(
            id = "$channel|$start",
            channelID = channel,
            title = name,
            desc = desc,
            startMs = start,
            endMs = stop,
        )
    }

    /// `20261203180000 +0800`；没有时区按东八区。
    private fun parseXmltvTime(raw: String?): Long? {
        val text = raw?.trim().orEmpty()
        if (text.length < 14) return null
        return runCatching {
            val date = text.substring(0, 8) + text.substring(8, 14)
            val local = LocalDateTime.parse(date, DateTimeFormatter.ofPattern("yyyyMMddHHmmss"))
            val zone = if (text.length > 15) {
                runCatching { ZoneId.of(text.substring(15).trim().replace(" ", "UTC")) }
                    .getOrDefault(ZoneId.of("Asia/Shanghai"))
            } else {
                ZoneId.of("Asia/Shanghai")
            }
            local.atZone(zone).toInstant().toEpochMilli()
        }.getOrNull()
    }

    // MARK: - 文件

    private fun directory(context: Context): File =
        File(context.filesDir, DIR).apply { if (!exists()) mkdirs() }

    private fun fileFor(context: Context, url: String): File =
        File(directory(context), "feed_${key(url)}.xml.gz")

    private fun meta(context: Context): JSONObject = runCatching {
        val file = File(directory(context), META)
        if (file.exists()) JSONObject(file.readText()) else JSONObject()
    }.getOrDefault(JSONObject())

    private fun writeMeta(context: Context, json: JSONObject) {
        runCatching { File(directory(context), META).writeText(json.toString()) }
    }

    private fun markSync(context: Context, urls: List<String>) {
        val json = meta(context)
        val now = System.currentTimeMillis()
        json.put("last", now)
        val feeds = json.optJSONObject("feeds") ?: JSONObject().also { json.put("feeds", it) }
        urls.forEach { url ->
            val entry = feeds.optJSONObject(key(url)) ?: JSONObject()
            entry.put("at", now)
            entry.put("url", url)
            feeds.put(key(url), entry)
        }
        writeMeta(context, json)
    }

    private fun save(context: Context, url: String, bytes: ByteArray) {
        runCatching {
            // 源的响应可能是明文 XML，也可能本身就是 `.xml.gz`（litiande03）。
            // 已经是 gzip 的就原样落盘，别再套一层，否则 readCached 解一次还是压缩流。
            val gzipped = bytes.size >= 2 &&
                bytes[0] == 0x1F.toByte() && bytes[1] == 0x8B.toByte()
            val out = fileFor(context, url).outputStream().buffered()
            if (gzipped) {
                out.use { it.write(bytes) }
            } else {
                GZIPOutputStream(out).use { it.write(bytes) }
            }
        }
    }

    private fun readCached(context: Context, url: String, filter: Filter): EPGData? = runCatching {
        val file = fileFor(context, url)
        if (!file.exists()) return@runCatching null
        val parsed = GZIPInputStream(file.inputStream().buffered()).use { parseFeed(it, filter) }
        parsed.takeIf { it.programs.isNotEmpty() }
    }.getOrNull()

    // MARK: - 已解析缓存（打开节目单不再重新解析 XML）

    private fun parsedFile(context: Context, sig: String): File =
        File(directory(context), "parsed_${key(sig)}.txt.gz")

    private fun escape(text: String): String =
        text.replace('\t', ' ').replace('\n', ' ').replace('\r', ' ')

    /// 把过滤后的节目写成一行一条的纯文本（gzip）：几万行也只是一次顺序读，
    /// 比再解一遍 XML 快一个数量级，节目单可以做到「进电视就有」。
    private fun writeParsed(context: Context, sig: String, data: EPGData) {
        if (data.programs.isEmpty()) return
        runCatching {
            val target = parsedFile(context, sig)
            GZIPOutputStream(target.outputStream().buffered()).bufferedWriter().use { out ->
                // v3：台名归一加入繁体 / 别名；节目时间按 tvg-shift 平移；旧缓存直接作废重算一次。
                out.write("v3\n")
                data.channelNames.forEach { (id, names) ->
                    out.write("N\t")
                    out.write(escape(id))
                    out.write('\t'.code)
                    out.write(escape(names.joinToString("\u001F")))
                    out.write('\n'.code)
                }
                data.programs.forEach { program ->
                    out.write("P\t")
                    out.write(escape(program.channelID))
                    out.write('\t'.code)
                    out.write(program.startMs.toString())
                    out.write('\t'.code)
                    out.write(program.endMs.toString())
                    out.write('\t'.code)
                    out.write(escape(program.title))
                    out.write('\t'.code)
                    out.write(escape(program.desc.orEmpty()))
                    out.write('\n'.code)
                }
            }
            // 只留当前这一份，别让旧版本的几 MB 文件堆在私有目录里。
            directory(context).listFiles()?.forEach { file ->
                if (file.name.startsWith("parsed_") && file.name != target.name) file.delete()
            }
        }
    }

    private fun readParsed(context: Context, sig: String): EPGData? =
        readParsedFile(parsedFile(context, sig))

    /// 频道表变了（远程源上下线 / 新增频道）时，精确签名的缓存会失效。
    /// 这时不要傻等 6 秒重新解析 XML：先拿最近一份已解析缓存，按当前频道表过一遍，
    /// 打开节目单立刻有内容；真正的补全交给后台刷新。
    private fun readAnyParsed(context: Context, channels: List<TVChannelInfo>): EPGData? {
        val started = System.currentTimeMillis()
        val newest = runCatching {
            directory(context).listFiles()
                ?.filter { it.name.startsWith("parsed_") && it.name.endsWith(".txt.gz") }
                ?.maxByOrNull { it.lastModified() }
        }.getOrNull() ?: return null
        val readAt = System.currentTimeMillis()
        val all = readParsedFile(newest) ?: return null
        val readMs = System.currentTimeMillis() - readAt
        val result = runCatching {
            val wanted = channels
                .flatMap { all.index.channelIDs(it.tvgID, it.name) }
                .toSet()
            val programs = if (wanted.isEmpty()) emptyList() else all.programs.filter { it.channelID in wanted }
            if (programs.isEmpty()) null else EPGData(programs, all.channelNames)
        }.getOrNull()
        android.util.Log.i(
            "LumaEpg",
            "anyParsed ${System.currentTimeMillis() - started}ms read=${readMs}ms programs=${result?.programs?.size ?: 0}",
        )
        return result
    }

    private fun readParsedFile(file: File): EPGData? = runCatching {
        if (!file.exists()) return@runCatching null
        val started = System.currentTimeMillis()
        val programs = ArrayList<EPGProgram>(16_384)
        val names = LinkedHashMap<String, List<String>>()
        java.io.BufferedReader(
            java.io.InputStreamReader(GZIPInputStream(file.inputStream().buffered(1 shl 18)), Charsets.UTF_8),
            1 shl 18,
        ).use { reader ->
            if (reader.readLine() != "v3") return@runCatching null
            var line = reader.readLine()
            while (line != null) {
                when {
                    line.startsWith("N\t") -> {
                        val parts = line.substring(2).split('\t', limit = 2)
                        if (parts.size == 2 && parts[0].isNotEmpty()) {
                            names[parts[0]] = parts[1].split('\u001F').filter { it.isNotEmpty() }
                        }
                    }
                    line.startsWith("P\t") -> {
                        val parts = line.split('\t', limit = 6)
                        if (parts.size >= 5) {
                            val start = parts[2].toLongOrNull() ?: 0L
                            val end = parts[3].toLongOrNull() ?: 0L
                            if (start > 0L && end > start && parts[1].isNotEmpty()) {
                                programs += EPGProgram(
                                    id = parts[1] + "|" + start,
                                    channelID = parts[1],
                                    title = parts[4],
                                    desc = parts.getOrNull(5)?.takeIf { it.isNotBlank() },
                                    startMs = start,
                                    endMs = end,
                                )
                            }
                        }
                    }
                }
                line = reader.readLine()
            }
        }
        if (programs.isEmpty()) {
            null
        } else {
            val data = EPGData(programs, names).warmIndex()
            android.util.Log.i(
                "LumaEpg",
                "readParsedFile ${System.currentTimeMillis() - started}ms programs=${programs.size}",
            )
            data
        }
    }.getOrNull()

    private fun merge(feeds: List<EPGData>): EPGData? {
        if (feeds.isEmpty()) return null
        // 单份 feed 也要走一次去重，避免各源之间的同 id 节目重复。
        val programs = feeds.flatMap { it.programs }.distinctBy { it.id }.sortedBy { it.startMs }
        val names = linkedMapOf<String, List<String>>()
        feeds.forEach { names.putAll(it.channelNames) }
        return EPGData(programs, names)
    }

    private fun key(url: String): String = runCatching {
        val digest = MessageDigest.getInstance("SHA-1").digest(url.toByteArray())
        digest.joinToString("") { "%02x".format(it) }.take(16)
    }.getOrDefault(url.hashCode().toString())
}