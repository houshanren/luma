package ai.luma.android.core

import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/// 一条 M3U 频道：地址 + 请求头 + 台标 + 分组。
/// 与 iOS `M3UPlaylist.Entry` 对齐，字段名保持同一套。
data class M3UEntry(
    val name: String,
    val url: String,
    val groupTitle: String,
    val logoURL: String?,
    val tvgID: String?,
    val headers: Map<String, String>,
    val isHLS: Boolean,
    val catchUpSource: String?,
    val catchUpDays: Int?,
    /// 回看请求自己的头（`catchup-user-agent` / `catchup-referrer`）。
    /// 回看模板常指向另一台服务器（例：直播走 txiptv 面板、回看走咪咕面板），
    /// 那边的 UA 要求跟直播线路不同——咪咕不带 `AptvPlayer-UA` 一律回 HTML 404，
    /// 表现就是「节目单里点了回看，一直转圈/黑屏」。
    val catchUpHeaders: Map<String, String> = emptyMap(),
    /// `tvg-shift`（单位：分钟）：源里的节目单与频道实际播出时间有时区差时，
    /// 解析节目单要按这个偏移落时间，否则整列节目都会错几个小时。
    val epgShiftMinutes: Int = 0,
    /// 清单里写死的台号（`tvg-chno`）：有就按它显示 / 直选，不再按列表顺序算。
    val number: String? = null,
)

data class M3UCandidate(
    val key: String,
    val name: String,
    val groupTitle: String,
    val entry: M3UEntry,
    val alternateEntries: List<M3UEntry>,
    val qualityLabel: String?,
    val lineCount: Int,
    val number: String? = null,
)

/// M3U 解析：只做「读到能播」这件事，解码 / 并线 / 分组在下面各自的方法里。
object M3UPlaylist {

    private val ATTR = Regex("([A-Za-z0-9_-]+)=\"([^\"]*)\"")
    // 少数源不写引号（`tvg-shift=-1`），属性正则抓不到，单独兜一次。
    private val SHIFT_ATTR = Regex("tvg-shift=\"?([-+]?[0-9]*\\.?[0-9]+)", RegexOption.IGNORE_CASE)

    fun parse(text: String): List<M3UEntry> {
        val lines = text.lineSequence().map { it.trim() }.filter { it.isNotEmpty() }.toList()
        val result = mutableListOf<M3UEntry>()
        var pending: Map<String, String>? = null
        var pendingName: String? = null
        var pendingGroup = ""
        var pendingHeaders = mutableMapOf<String, String>()
        var extGrp: String? = null
        // APTV / 酷9 这类列表把 catchup 写在 #EXTM3U 头部，作为所有频道的默认值。
        // 不认这行的话，一份「整份都能回看」的源在电视上就只剩零星几台有回看。
        var headerCatchUpSource: String? = null
        var headerCatchUpDays: Int? = null

        for (line in lines) {
            when {
                line.startsWith("#EXTM3U", ignoreCase = true) -> {
                    val attrs = ATTR.findAll(line).associate { it.groupValues[1].lowercase() to it.groupValues[2] }
                    headerCatchUpSource = attrs["catchup-source"]?.takeIf { it.isNotBlank() }
                    headerCatchUpDays = attrs["catchup-days"]?.toIntOrNull()
                        ?: attrs["catchup"]?.toIntOrNull()
                }
                line.startsWith("#EXTINF:", ignoreCase = true) -> {
                    // 属性与展示名之间是「第一个引号外的逗号」：catchup-source 里带逗号的模板
                    // （`?start={start},{end}` 这类）不能被截断，否则后面的属性全丢。
                    val (head, display) = splitOutsideQuotes(line)
                    val rawAttrs = ATTR.findAll(head).associate { it.groupValues[1].lowercase() to it.groupValues[2] }
                    // tvg-shift 的单位是小时，可带小数与正负号（`-1`、`+8`、`0.5`）。
                    // 少数源不写引号（`tvg-shift=-1`），属性正则抓不到，这里补一条规范化值。
                    val shift = rawAttrs["tvg-shift"]
                        ?: if (head.contains("tvg-shift", ignoreCase = true)) {
                            SHIFT_ATTR.find(head)?.groupValues?.get(1)
                        } else {
                            null
                        }
                    val attrs = if (shift != null) rawAttrs + ("tvg-shift" to shift) else rawAttrs
                    pending = attrs
                    pendingName = display ?: attrs["tvg-name"]
                    pendingGroup = attrs["group-title"].orEmpty()
                    pendingHeaders = mutableMapOf()
                    // 请求头也能直接写在 #EXTINF 属性里（APTV 的 `http-user-agent="AptvPlayer-UA"`）。
                    // 只认 #EXTVLCOPT 的话，这类源直播和回看都会被当成 404。
                    attrs["http-user-agent"]?.takeIf { it.isNotBlank() }?.let { pendingHeaders["User-Agent"] = it }
                    attrs["http-referrer"]?.takeIf { it.isNotBlank() }?.let { pendingHeaders["Referer"] = it }
                    extGrp = null
                }
                line.startsWith("#EXTGRP:", ignoreCase = true) -> {
                    extGrp = line.substringAfter(':').trim()
                }
                line.startsWith("#EXTVLCOPT:", ignoreCase = true) -> {
                    val body = line.substringAfter(':').trim()
                    val key = body.substringBefore('=').trim()
                    val value = body.substringAfter('=', "").trim()
                    if (key.isNotEmpty() && value.isNotEmpty()) pendingHeaders[key] = value
                }
                line.startsWith("#KODIPROP:", ignoreCase = true) -> {
                    val body = line.substringAfter(':').trim()
                    val key = body.substringBefore('=').trim()
                    val value = body.substringAfter('=', "").trim()
                    if (key.lowercase().endsWith("stream_headers")) {
                        value.split('&').forEach { pair ->
                            val k = pair.substringBefore('=', "").trim()
                            val v = pair.substringAfter('=', "").trim()
                            if (k.isNotEmpty() && v.isNotEmpty()) pendingHeaders[k] = v
                        }
                    }
                }
                line.startsWith("#") -> Unit
                else -> {
                    val attrs = pending
                    if (attrs != null) {
                        val name = pendingName?.takeIf { it.isNotBlank() }
                            ?: attrs["tvg-name"].orEmpty().ifBlank { "未命名频道" }
                        val group = pendingGroup.ifBlank { extGrp.orEmpty() }
                        val referer = pendingHeaders.remove("http-referrer")
                            ?: pendingHeaders.remove("referer")
                        if (!referer.isNullOrBlank()) pendingHeaders["Referer"] = referer
                        val ua = pendingHeaders.remove("http-user-agent") ?: pendingHeaders.remove("user-agent")
                        if (!ua.isNullOrBlank()) pendingHeaders["User-Agent"] = ua
                        result += M3UEntry(
                            name = name,
                            url = line,
                            groupTitle = group,
                            logoURL = attrs["tvg-logo"]?.takeIf { it.isNotBlank() },
                            tvgID = attrs["tvg-id"]?.takeIf { it.isNotBlank() && it != "null" },
                            headers = pendingHeaders.toMap(),
                            isHLS = line.contains(".m3u8", ignoreCase = true),
                            catchUpSource = attrs["catchup-source"]?.takeIf { it.isNotBlank() } ?: headerCatchUpSource,
                            catchUpDays = attrs["catchup-days"]?.toIntOrNull()
                                ?: attrs["catchup"]?.toIntOrNull()
                                ?: headerCatchUpDays,
                            // 回看请求自己的头：模板指向另一台服务器时，那台的 UA 要求常常
                            // 和直播线路不一样（咪咕面板不带 AptvPlayer-UA 就是 HTML 404）。
                            catchUpHeaders = buildMap {
                                attrs["catchup-user-agent"]?.takeIf { it.isNotBlank() }
                                    ?.let { put("User-Agent", it) }
                                attrs["catchup-referrer"]?.takeIf { it.isNotBlank() }
                                    ?.let { put("Referer", it) }
                            },
                            // tvg-shift 在上面已经规范化成「小时」字符串，这里统一换算成分钟。
                            epgShiftMinutes = attrs["tvg-shift"]?.trim()?.toDoubleOrNull()
                                ?.let { kotlin.math.round(it * 60).toInt() }
                                ?: 0,
                            // 台号写死在清单里（tvg-chno）：文档、App、台标文件名都用这一个号。
                            number = (attrs["tvg-chno"] ?: attrs["channel-number"])
                                ?.trim()?.takeIf { it.isNotEmpty() },
                        )
                    }
                    pending = null
                    pendingName = null
                    pendingGroup = ""
                    pendingHeaders = mutableMapOf()
                    extGrp = null
                }
            }
        }
        return result
    }

    /// 回看模板按「声明它的线路」展开：`?playseek=…` 这类相对写法必须以那条线路的
    /// 地址为基准；直接拼到另一条线路的地址上会丢查询参数，甚至指向别的频道。
    fun resolvedCatchUp(entry: M3UEntry): String? {
        val raw = entry.catchUpSource?.trim().takeUnless { it.isNullOrBlank() } ?: return null
        val resolved = if (raw.startsWith("http://", true) || raw.startsWith("https://", true)) {
            raw
        } else {
            val base = entry.url
            if (raw.startsWith("?")) {
                if (base.contains('?')) base + "&" + raw.drop(1) else base + raw
            } else {
                absoluteURL(raw, base) ?: raw
            }
        }
        // 源里不少地址带中文查询（`live.php?id=湖南卫视`）：原样交给播放器会收到一段
        // HTML 错误页（Unexpected status line: <html>），回看直接播不出来。这里统一转百分号编码。
        return encodeNonAscii(resolved)
    }

    /// 只转非 ASCII 字符（中文台名等），已有的 `%xx` 与 URL 结构保持不变。
    fun encodeNonAscii(url: String): String {
        if (url.all { it.code in 0x20..0x7E }) return url
        return buildString(url.length + 16) {
            for (ch in url) {
                if (ch.code in 0x20..0x7E) {
                    append(ch)
                } else {
                    ch.toString().toByteArray(Charsets.UTF_8).forEach { byte ->
                        append('%')
                        append("%02X".format(byte.toInt() and 0xFF))
                    }
                }
            }
        }
    }

    /// 属性与展示名之间以「第一个引号外的逗号」分隔。
    /// 带逗号的 catchup-source 模板（`?start={start},{end}` 这类）不能把后半段属性截掉。
    private fun splitOutsideQuotes(line: String): Pair<String, String?> {
        var quoted = false
        for (index in line.indices) {
            when (line[index]) {
                '"' -> quoted = !quoted
                ',' -> if (!quoted) return line.substring(0, index) to line.substring(index + 1).trim()
            }
        }
        return line to null
    }

    /// 台名归一：去掉画质、线路、括号后缀，用来把同名频道并成一条。
    fun channelKey(name: String): String {
        // 繁体台名先折成简体：`鳳凰衛視香港台` 与 `凤凰卫视香港台` 是同一台。
        val simplified = ChineseNames.toSimplified(name)
        var text = simplified.substringBefore("(").substringBefore("（").trim()
        listOf("超清", "高清", "标清", "蓝光", "HD", "hd", "HDTV", "4K", "8K", "1080P", "1080p",
            "720P", "720p", "FHD", "UHD", "HEVC", "H.265", "H264").forEach {
            text = text.replace(it, "")
        }
        text = text.replace(Regex("\\s+"), "").replace("-", "").replace("·", "").replace("_", "")
        // 「湖南卫视 50 FPS」和「湖南卫视」是同一台，别在末尾多排一条。
        text = text.replace(Regex("(?i)\\d{2,3}\\s*fps"), "")
        // 4K / 8K 也是独立频道：先按台名折成 cctv4k / cctv8k，
        // 否则「央视4K」和「CCTV-4K」会被当成两个台，各自排一条。
        cctvVariantKey(simplified)?.let { return it }
        // 「CCTV 1 50 FPS」「CCTV-1 综合」「CCTV1 高清」都是同一个台：直接折成 cctv{台号}。
        // 否则同一台会以 4 个不同名字出现在频道表里，其中有些源其实播的是别的台（用户说的「错配」）。
        cctvIdentity(simplified)?.let { return it }
        return ChineseNames.canonical(text.lowercase())
    }

    /// 央视 4K / 8K：源里写法五花八门（央视4K / CCTV-4K / CCTV4K 超高清），统一成 cctv4k。
    private fun cctvVariantKey(name: String): String? {
        val lower = name.lowercase()
        if (!(lower.contains("cctv") || name.contains("央视") || name.contains("中央"))) return null
        if (lower.contains("8k")) return "cctv8k"
        if (lower.contains("4k")) return "cctv4k"
        return null
    }

    /// 地区版 / 4K / 8K 是独立频道，不能并进母台。
    private val cctvVariants = listOf(
        "4k", "8k", "uhd", "america", "asia", "europe",
        "香港", "澳门", "美洲", "欧洲", "非洲", "亚洲",
    )

    private fun cctvIdentity(name: String): String? {
        val lower = name.lowercase()
        if (cctvVariants.any { lower.contains(it) }) return null
        val number = TVEPGMatching.cctvNumber(name) ?: return null
        val plus = name.uppercase().contains("PLUS") || name.contains("+")
        return "cctv$number" + if (plus) "plus" else ""
    }

    fun quality(name: String): String? = when {
        Regex("4K|2160", RegexOption.IGNORE_CASE).containsMatchIn(name) -> "4K"
        Regex("1080", RegexOption.IGNORE_CASE).containsMatchIn(name) -> "1080P"
        Regex("720", RegexOption.IGNORE_CASE).containsMatchIn(name) -> "720P"
        Regex("高清|HD|FHD", RegexOption.IGNORE_CASE).containsMatchIn(name) -> "高清"
        else -> null
    }

    private fun rank(quality: String?): Int = when (quality) {
        "4K" -> 4
        "1080P" -> 3
        "720P" -> 2
        "高清" -> 1
        else -> 0
    }

    /// 同名并线：保留画质最高的一条，其余地址进备用线路。
    fun bestChannels(entries: List<M3UEntry>): List<M3UCandidate> {
        val buckets = linkedMapOf<String, MutableList<M3UEntry>>()
        entries.forEach { buckets.getOrPut(channelKey(it.name)) { mutableListOf() }.add(it) }
        return buckets.map { (key, list) ->
            // 画质相同时优先用「干净」的台名：`CCTV-6 电影 (1080p)` 比 `CCTV 6 50 FPS` 更像台名。
            val sorted = list.sortedWith(
                compareByDescending<M3UEntry> { rank(quality(it.name)) }
                    .thenBy { if (Regex("\\d{2,3}\\s*FPS", RegexOption.IGNORE_CASE).containsMatchIn(it.name)) 1 else 0 }
                    .thenBy { it.name.length },
            )
            val best = sorted.first()
            M3UCandidate(
                key = key,
                name = best.name,
                groupTitle = best.groupTitle,
                entry = best,
                alternateEntries = sorted.drop(1),
                qualityLabel = quality(best.name),
                lineCount = list.size,
                // 清单写死的台号：同一台的多行里取第一条有值的。
                number = sorted.firstNotNullOfOrNull { it.number?.takeIf { n -> n.isNotBlank() } },
            )
        }
    }

    /// M3U 头部的节目单地址：`url-tvg="…"` / `x-tvg-url="…"`。
    fun epgURL(text: String): String? {
        val head = text.take(16_384)
        for (key in listOf("url-tvg", "x-tvg-url")) {
            val regex = Regex("$key\\s*=\\s*\"([^\"]+)\"", RegexOption.IGNORE_CASE)
            val value = regex.find(head)?.groupValues?.get(1)?.split(',')?.firstOrNull()?.trim()
            if (!value.isNullOrEmpty()) return value
        }
        return null
    }

    fun absoluteURL(raw: String?, base: String): String? {
        if (raw.isNullOrBlank()) return null
        if (raw.startsWith("http://", true) || raw.startsWith("https://", true)) return raw
        return try {
            java.net.URI(base).resolve(raw).toString()
        } catch (_: Exception) {
            raw
        }
    }

    /// 分组顺序：与 iOS `TVChannelWall` 同一套语言（央视 → 卫视 → 地方 → 其余）。
    fun groupName(raw: String, name: String): String {
        val text = raw.trim()
        if (text.isNotEmpty()) return text
        val channel = name
        return when {
            Regex("CCTV|央视|中央").containsMatchIn(channel) -> "央视"
            Regex("卫视").containsMatchIn(channel) -> "卫视"
            Regex("凤凰|凤凰卫视").containsMatchIn(channel) -> "港澳台"
            Regex("香港|澳门|台湾|TVB|翡翠").containsMatchIn(channel) -> "港澳台"
            else -> "其他"
        }
    }

    fun groupOrder(group: String): Int = when {
        group.contains("央视") || group.contains("中央") -> 0
        group.contains("卫视") -> 1
        group.contains("地方") -> 2
        group.contains("香港") || group.contains("澳门") || group.contains("港澳") -> 3
        group.contains("台湾") -> 4
        group.contains("日本") -> 5
        group.contains("韩国") -> 6
        // 清单里把日韩合成一个分组（「日韩」），不能落到最后的「其他」。
        group.contains("日韩") -> 6
        group.contains("欧美") || group.contains("美国") || group.contains("欧洲") -> 7
        group.contains("新加坡") -> 8
        group.contains("泰国") -> 9
        group.contains("体育") -> 10
        group.contains("新闻") || group.contains("财经") -> 11
        group.contains("影视") || group.contains("电影") || group.contains("剧场") -> 12
        group.contains("少儿") || group.contains("动漫") || group.contains("动画") -> 13
        group.contains("纪录") || group.contains("纪实") -> 14
        group.contains("音乐") -> 15
        group.contains("国际") || group.contains("海外") -> 16
        // 有的源直接把组名写成省名（「吉林」「浙江」），同样归到「地方」那一档。
        TVGuideTaxonomy.provinceNames.any { group.contains(it) } -> 2
        else -> 17
    }
}

// MARK: - 频道与加载

/// 一条可播放的电视频道：与 iOS `TVChannel` 对齐（只保留客户端要用的字段）。
data class TVChannelInfo(
    val id: String,
    val name: String,
    val group: String,
    val logoURL: String?,
    val streamURL: String,
    val headers: Map<String, String>,
    val qualityLabel: String?,
    val playlistID: String,
    val playlistName: String,
    val region: String,
    val tvgID: String?,
    val catchUpSource: String?,
    val catchUpDays: Int?,
    /// 回看请求要带的头：模板常常来自另一条线路（另一个 host），
    /// 它要的 UA / Referer 跟直播那条不一样（APTV 那类源不带 UA 直接 404）。
    val catchUpHeaders: Map<String, String> = emptyMap(),
    /// 每条线路自己的回看模板（url → 已展开的模板）。
    /// 一个台往往只有其中一条线路认 playseek（例：卫视里只有咪咕那条），
    /// 之前整台共用一份模板，回看地址会被拼到不认 playseek 的面板线路上、直接播不出来。
    /// 回看时先按这张表找出「真的声明了回看」的线路，再从它开始播。
    val lineCatchUp: Map<String, String> = emptyMap(),
    val lineCount: Int,
    val alternateStreamURLs: List<String>,
    /// 每条线路自己的请求头：跨源并线后 UA / Referer 可能各不相同，
    /// 换线时必须跟着线路走，不能整台共用主线路那一份。
    val lineHeaders: Map<String, Map<String, String>> = emptyMap(),
    /// 自动测速 / 自动选线可信的线路：只有「优选」源自己的线路进这里。
    /// 其它源的同名线路也会列进 `alternateStreamURLs` 供用户手选，但不会因为
    /// 「回清单更快」被自动选成默认——那些线路经常是错台或广告源。
    /// 空集合表示没有区分，全组线路都可信。
    val trustedStreamURLs: Set<String> = emptySet(),
    /// 在所属清单里出现的顺序：合并多源时按「优选源」的声明顺序排，
    /// 央视 1~17、卫视热度、地方省市顺序都写在清单里，不再靠台名猜。
    val order: Int = Int.MAX_VALUE,
    /// 是否来自「优选」源：台名 / 分类 / 顺序以它为准，画质更高的线路只借来播。
    val preferred: Boolean = false,
    /// `tvg-shift` 换算出的节目单偏移（分钟）：解析 EPG 时按它平移节目时间。
    val epgShiftMinutes: Int = 0,
    /// 清单里写死的台号（`tvg-chno`）：有就按它显示 / 直选，不再按列表顺序算。
    /// 这样「加台只追加号」，老台号不会因为合并 / 排序变化整体漂移。
    val number: String? = null,
) {
    val subtitle: String
        get() = buildList {
            qualityLabel?.takeIf { it.isNotEmpty() }?.let { add(it) }
            if (lineCount > 1) add("$lineCount 条线路")
            if (!catchUpSource.isNullOrEmpty()) add("可回看 ${catchUpDays ?: 3} 天")
        }.joinToString(" · ")
}

/// 播放列表加载：内嵌文本优先，其次网络地址；解析后按同名并线。
object IPTVClient {

    /// 最近一次拉到的播放列表文本：`channels()` 拉完留着，`epg()` 直接从头部读 `url-tvg`，
    /// 不再为了一个节目单地址把整份 M3U 重下一次。
    private val textCache = mutableMapOf<String, String>()

    suspend fun channels(playlist: HostTVPlaylist): List<TVChannelInfo> = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
        val text = runCatching { text(playlist) }.getOrNull() ?: return@withContext emptyList()
        textCache[playlist.id] = text
        parse(text, playlist)
    }

    private suspend fun text(playlist: HostTVPlaylist): String {
        val inline = playlist.inlinePlaylist?.trim().orEmpty()
        if (inline.isNotEmpty()) return inline
        val url = playlist.urlString.trim()
        // inline:// 是主机发的「分享包」，文本不在手机上：说清楚，别让它去联网白等。
        if (url.startsWith("inline://", ignoreCase = true)) {
            throw IllegalStateException("主机上这份播放列表没有文本，请在 Mac 上重新导入")
        }
        return Net.text(url, mapOf("User-Agent" to WebSupport.userAgent), timeoutMs = 25_000)
    }

    fun parse(text: String, playlist: HostTVPlaylist): List<TVChannelInfo> {
        val entries = M3UPlaylist.parse(text)
        if (entries.isEmpty()) return emptyList()
        return M3UPlaylist.bestChannels(entries).mapIndexed { index, candidate ->
            val group = M3UPlaylist.groupName(candidate.groupTitle, candidate.name)
            // 同名的几条线路里只要有一条写了 catchup-source，整台都能回看。
            // 同一条台可能同时有「湖南卫视」与「湖南卫视4K」两档回看，天数一样时优先非 4K：
            // 4K 线路的 playseek 参数常常不一样，拿 4K 模板去拼普通台会直接播不出来。
            val catchUp = (listOf(candidate.entry) + candidate.alternateEntries)
                .filter { !it.catchUpSource.isNullOrBlank() }
                .sortedWith(
                    compareByDescending<M3UEntry> { it.catchUpDays ?: 0 }
                        .thenBy { qualityRank(M3UPlaylist.quality(it.name)) },
                )
                .firstOrNull()
            // 模板在解析阶段就展开成绝对地址：`?playseek=…` 这类相对写法必须以「声明它的那条线路」
            // 为基准（Mac 端 `resolvedCatchUpTemplate` 同一套做法）。留到播放时再拼，
            // 一旦这条台的最优线路来自别的源，模板就会被拼到另一个 host 上，回看直接失效。
            val templateEntry = catchUp ?: candidate.entry
            val template = M3UPlaylist.resolvedCatchUp(templateEntry)?.let { it to templateEntry.catchUpDays }
            // 每条线路自己的请求头：换线后不能继续拿主线路的 UA / Referer。
            val lineHeaders = (listOf(candidate.entry) + candidate.alternateEntries)
                .filter { it.headers.isNotEmpty() }
                .associate { it.url to it.headers }
            // 每条线路自己的回看模板：一个台常常只有其中一条线路认 playseek
            // （卫视里只有咪咕那条），回看要从这条线路开始，不能拿面板线路去拼。
            val lineCatchUp = (listOf(candidate.entry) + candidate.alternateEntries)
                .filter { !it.catchUpSource.isNullOrBlank() }
                .mapNotNull { entry -> M3UPlaylist.resolvedCatchUp(entry)?.let { entry.url to it } }
                .toMap()
            TVChannelInfo(
                id = "${playlist.id}#${candidate.key}",
                name = candidate.name,
                group = group,
                logoURL = candidate.entry.logoURL,
                streamURL = candidate.entry.url,
                headers = candidate.entry.headers,
                qualityLabel = candidate.qualityLabel,
                playlistID = playlist.id,
                playlistName = playlist.name,
                region = playlist.region,
                tvgID = candidate.entry.tvgID,
                catchUpSource = template?.first,
                catchUpDays = template?.second ?: catchUp?.catchUpDays ?: candidate.entry.catchUpDays,
                catchUpHeaders = when {
                    template == null -> emptyMap()
                    // 模板自己声明了 UA / Referer 就优先用它：模板常常指向另一台服务器
                    // （直播走 txiptv、回看走咪咕），拿直播线路的头去请求会被回 HTML 404。
                    templateEntry.catchUpHeaders.isNotEmpty() -> templateEntry.catchUpHeaders
                    else -> templateEntry.headers
                },
                lineCatchUp = lineCatchUp,
                lineCount = candidate.lineCount,
                alternateStreamURLs = candidate.alternateEntries.map { it.url },
                lineHeaders = lineHeaders,
                order = index,
                preferred = playlist.isPreferred == true,
                // 同组线路里只有一条写了 tvg-shift 时也认它：偏移是「整台」的属性。
                epgShiftMinutes = listOf(candidate.entry, *candidate.alternateEntries.toTypedArray())
                    .firstNotNullOfOrNull { it.epgShiftMinutes.takeIf { shift -> shift != 0 } }
                    ?: 0,
                number = candidate.number,
            )
        }
    }

    /// 多源合并：同一个台并成一条。
    /// 两条线各源写法不一（CCTV 2 / CCTV-2 / CCTV2.cn@SD / 无 id），
    /// 所以同时用「台名归一」和「规范化 tvg-id」两把钥匙做并查集：
    /// 只要任一钥匙撞上就并成一条，保留画质最高的一条，其余地址进备用线路。
    fun merge(
        lists: List<List<TVChannelInfo>>,
        preferredPlaylistID: String? = null,
    ): List<TVChannelInfo> {
        // 本机选了优选源时覆盖主机配置：台名 / 分组 / 排序以这份源为准。
        val flat = lists.flatten().map { channel ->
            if (preferredPlaylistID.isNullOrBlank()) channel
            else channel.copy(preferred = channel.playlistID == preferredPlaylistID)
        }
        val parent = IntArray(flat.size) { it }
        fun root(index: Int): Int {
            var i = index
            while (parent[i] != i) {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }

        val seen = HashMap<String, Int>()
        flat.forEachIndexed { index, channel ->
            keysOf(channel).forEach { key ->
                val previous = seen[key]
                if (previous == null) seen[key] = index
                else {
                    val a = root(previous)
                    val b = root(index)
                    if (a != b) parent[b] = a
                }
            }
        }

        val buckets = linkedMapOf<Int, MutableList<TVChannelInfo>>()
        flat.forEachIndexed { index, channel ->
            buckets.getOrPut(root(index)) { mutableListOf() }.add(channel)
        }
        return buckets.values.map { list ->
            // 「优选」源只决定台名 / 分类 / 排序 / 默认画质，不再独占线路。
            // 线路是整组并集：以前优选源一命中就把别的源全丢掉，用户看到的是
            // 「同名台明明有 5 条线，信号源面板只列 1 条」。
            val pool = list.filter { it.preferred }.ifEmpty { list }
            val best = pool.maxByOrNull { qualityRank(it.qualityLabel) } ?: pool.first()
            // 「优选」源就是用户在 Mac 上排好的那一份：台名、分类、顺序一律以它为准。
            // 否则合并之后央视会被改叫「CCTV-1 HD (1080p)」、分组变成源里的英文 "General"、排序也跟着乱。
            val display = pool.filter { it.preferred }.minByOrNull { it.order } ?: best
            // 可播线路 = 这一组里每一条记录的「主线路 + 它自己带的备用线路」。
            // 同一条台的 3 条线常常写在同一份清单里，别的源又各带几条，全部列出来才叫「线路列全」。
            val lineURLs = buildList {
                list.forEach { channel ->
                    if (channel.streamURL.isNotBlank()) add(channel.streamURL)
                    addAll(channel.alternateStreamURLs.filter { it.isNotBlank() })
                }
            }.distinct()
            // 自动测速 / 自动选线只信优选源自己的线路：别的源同名台经常是错台或购物广告，
            // 不能让「回清单更快」把它们选成默认。用户仍可在信号源面板里手动选这些线。
            val trusted = if (list.any { it.preferred }) {
                buildList {
                    pool.forEach { channel ->
                        // 已经合并过一次的频道自带可信线路表：直接沿用，不能把并进来的
                        // 其它源线路重新算成「优选源线路」。
                        if (channel.trustedStreamURLs.isNotEmpty()) {
                            addAll(channel.trustedStreamURLs)
                        } else {
                            if (channel.streamURL.isNotBlank()) add(channel.streamURL)
                            addAll(channel.alternateStreamURLs.filter { it.isNotBlank() })
                        }
                    }
                }.distinct().toSet()
            } else {
                emptySet()
            }
            // 回看模板跨源继承：整组里任意一条线路声明过就借过来，不再只看优选源。
            // 内置优选清单没有 catchup-source，带回看的 APTV 源在另一个清单里；
            // 以前「优选源有的台只认优选源线路」会把回看整条丢掉，表现就是「Mac 能回看、电视不能」。
            // 同组里可能同时有「湖南卫视」与「湖南卫视4K」两档回看，优先选画质与展示台一致的那条：
            // 4K 线路的 playseek 参数常常不一样，拿错档会直接播不出来。
            val displayRank = qualityRank(display.qualityLabel)
            val catchUpEntry = list.filter { !it.catchUpSource.isNullOrBlank() }
                .sortedWith(
                    compareByDescending<TVChannelInfo> { it.catchUpDays ?: 0 }
                        .thenBy { kotlin.math.abs(qualityRank(it.qualityLabel) - displayRank) },
                )
                .firstOrNull()
            // 台标同理：只留画质最高那条时，一整组里只要有一条带 logo 就该留住，
            // 否则「高清线来自没写台标的源」会让这个台在面板里变成字牌。
            val logo = display.logoURL?.takeIf { it.isNotBlank() }
                ?: best.logoURL?.takeIf { it.isNotBlank() }
                ?: list.firstNotNullOfOrNull { it.logoURL?.takeIf { url -> url.isNotBlank() } }
            // 并线后每条线路的请求头都要留住：跨源镜像的 UA / Referer 往往不一样。
            val lineHeaders = buildMap {
                list.forEach { channel ->
                    putAll(channel.lineHeaders)
                    if (channel.headers.isNotEmpty()) put(channel.streamURL, channel.headers)
                }
            }
            best.copy(
                // id 跟着展示源走：源合并 / 增减时 id 不来回变，收藏、续看、台号记忆才稳。
                id = display.id,
                name = display.name,
                group = display.group,
                region = display.region,
                playlistID = display.playlistID,
                playlistName = display.playlistName,
                tvgID = display.tvgID ?: best.tvgID,
                order = display.order,
                preferred = display.preferred,
                // 线路数按整组并集算：面板上的 N 条线路要和实际能切的对得上。
                lineCount = lineURLs.size,
                alternateStreamURLs = lineURLs.filter { it != best.streamURL },
                trustedStreamURLs = trusted,
                lineHeaders = lineHeaders,
                catchUpSource = catchUpEntry?.catchUpSource ?: best.catchUpSource,
                catchUpDays = catchUpEntry?.catchUpDays ?: best.catchUpDays,
                catchUpHeaders = catchUpEntry?.catchUpHeaders?.takeIf { it.isNotEmpty() } ?: best.catchUpHeaders,
                logoURL = logo,
                // 节目单偏移以展示源为准；展示源没写就借同组里写过的那条。
                epgShiftMinutes = display.epgShiftMinutes.takeIf { it != 0 }
                    ?: list.firstNotNullOfOrNull { it.epgShiftMinutes.takeIf { shift -> shift != 0 } }
                    ?: 0,
                number = display.number ?: best.number,
            )
        // 排序：先按栏目（央视 → 卫视 → 地方 → …），再按「优选源」里的声明顺序——
        // 央视 01→17、05+ 紧跟 05、4K 在 1~17 之后；卫视热度、地方省市与省台在前
        // 全都写在那份清单里，不用台名再猜一遍。非优选源的台排在同栏末尾。
        }.sortedWith(
            compareBy(
                { M3UPlaylist.groupOrder(it.group) },
                { if (it.preferred) it.order else PREFERRED_LAST + it.order },
            ),
        )
    }

    /// 非优选源的台落位：给一个大于任何清单长度的偏移，排在同栏最后。
    private const val PREFERRED_LAST = 100_000

    /// 一条频道可能带几把钥匙：台名归一 + 规范化 tvg-id + 同栏目「去掉央视/省名前缀」。
    private fun keysOf(channel: TVChannelInfo): List<String> {
        val keys = mutableListOf<String>()
        val name = M3UPlaylist.channelKey(channel.name)
        if (name.isNotBlank()) keys += "n:$name"
        normalizedID(channel.tvgID)?.let { id ->
            // 有的源把五套+ 的 tvg-id 也写成 CCTV5，id 这把钥匙会把它并进五套本台，
            // 「05+」就凭空消失了。台名带 + / PLUS 时按 plus 处理。
            keys += "id:" + if (id == "cctv5" && isCctvPlusName(channel.name)) "cctv5plus" else id
        }
        val groups = TVGuideTaxonomy.groupsOf(channel)
        // 「央视世界地理」和「世界地理」是同一台。只在央视栏目内部比：
        // 「央视第一剧场」在央视、「第一剧场」在电影栏目，是清单里两条不同的台，不能并。
        if (TvGuideGroup.CCTV in groups) {
            val base = channel.name.removePrefix("央视").removePrefix("中央").trim().ifBlank { channel.name }
            val key = M3UPlaylist.channelKey(base)
            if (key.isNotBlank()) keys += "cv:$key"
        }
        // 卫视全国唯一：去掉省名前缀也能并（「福建海峡卫视」/「海峡卫视」）。
        // 去完只剩「卫视」两个字说明本来就是通用名，不能拿它当钥匙，否则所有卫视并成一条。
        if (TvGuideGroup.Satellite in groups) {
            val province = provincePrefixOf(channel.name)
            val base = province?.let { channel.name.removePrefix(it) }.orEmpty()
            if (base.length >= 3) {
                val key = M3UPlaylist.channelKey(base)
                if (key.isNotBlank() && key != "卫视") keys += "n:$key"
            }
        }
        // 地方台：group 里已经写着省份，台名有的源还多带一次省名
        // （「吉林四平新闻综合」/「四平新闻综合」）。键里带上省份，
        // 避免「新闻综合」这种通用名跨省误并。
        val province = provinceOfGroup(channel.group) ?: provincePrefixOf(channel.name)
        if (province != null) {
            val base = channel.name.removePrefix(province).trim().ifBlank { channel.name }
            val key = M3UPlaylist.channelKey(base)
            if (key.isNotBlank()) keys += "l:$province|$key"
        }
        return keys
    }

    /// 台名开头的省名（「河北邯郸公共」→ 河北）；没有返回 null。
    private fun provincePrefixOf(name: String): String? =
        TVGuideTaxonomy.provinceNames.firstOrNull { name.startsWith(it) }

    /// 台名是不是「五套+」：`CCTV-5+ (1080p)` / `央视五套+（体育赛事）` / `CCTV5PLUS`。
    private fun isCctvPlusName(name: String): Boolean =
        name.contains("+") || name.contains("＋") || name.contains("PLUS", true) || name.contains("五套+")

    /// 分组名 → 省份：内置清单写「地方·吉林」，别的源写「吉林」「☘️河北频道」。
    private fun provinceOfGroup(group: String): String? {
        val text = group.substringAfter("·").substringAfter("・").trim()
        if (text.isEmpty() || text == "地方") return null
        // 取最长匹配：「内蒙古」不能只认出「内蒙」。
        return TVGuideTaxonomy.provinceNames.filter { text.contains(it) }.maxByOrNull { it.length }
    }

    /// 各源 tvg-id 写法差别很大（CCTV2 / CCTV-2 / CCTV2.cn@SD / 1 这种占位），
    /// 去掉域名后缀与分隔符再比；中文 id 或纯数字占位不可信，直接丢弃。
    private fun normalizedID(raw: String?): String? {
        // CCTV5+ 的「+」必须留成 plus：直接剥掉非字母数字会让它变成 cctv5，
        // 被当成 CCTV-5 本台合并掉，五套+ 就凭空消失了。
        val text = raw?.trim()?.lowercase()?.replace("+", "plus").orEmpty()
        if (text.isEmpty()) return null
        val cleaned = text
            // 清单里的状态标注（`[Geoblocked]` / `[Not 24/7]`）不是台名的一部分；
            // 不去掉的话，所有带同一标注的台都会拿到同一把 id 钥匙，被并成一条。
            .replace(Regex("\\[[^\\]]*\\]"), "")
            .substringBefore('@').substringBefore('.')
            // 中文后缀是台名的一部分（CGTN纪录 / CGTN英语），不能跟着标点一起剥掉。
            .replace(Regex("[^a-z0-9\\u4e00-\\u9fff]"), "")
        return cleaned.takeIf { it.length >= 3 && !it.all { ch -> ch.isDigit() } }
    }

    private fun qualityRank(label: String?): Int = when (label) {
        "4K" -> 4
        "1080P" -> 3
        "720P" -> 2
        "高清" -> 1
        else -> 0
    }

    /// 分组排序：央视 → 卫视 → 地方 → 其余。
    fun grouped(channels: List<TVChannelInfo>): List<Pair<String, List<TVChannelInfo>>> =
        channels.groupBy { it.group }
            .toList()
            .sortedWith(compareBy({ M3UPlaylist.groupOrder(it.first) }, { it.first }))

    /// 节目单：优先源声明的地址，再从 M3U 头部补。
    /// 传了 `context` 就把结果落盘：冷启动与断网时先用上次的节目单。
    suspend fun epg(playlists: List<HostTVPlaylist>, context: android.content.Context? = null): EPGData {
        return kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
        val urls = mutableListOf<String>()
        playlists.forEach { playlist ->
            val declared = playlist.epgURLString?.trim().orEmpty()
            if (declared.isNotEmpty()) {
                // 一份源可以挂多个节目单（逗号分隔）：央视/卫视用 fanmingming，
                // 地方台用 epg.pw，两边覆盖的台不重叠，合并后「暂无节目单」少很多。
                urls += declared.split(',').map { it.trim() }.filter { it.isNotEmpty() }
            } else {
                val cached = textCache[playlist.id]
                val text = cached ?: runCatching { text(playlist) }.getOrNull()
                text?.let { textCache[playlist.id] = it }
                M3UPlaylist.epgURL(text.orEmpty())?.let { urls += it }
            }
        }
        val signature = TVEPGCache.signature(urls)
        if (context != null) {
            // 6 小时内的节目单直接吃缓存：夜航与「正在播」不用每次冷启动都等网络。
            TVEPGCache.load(context, signature)?.let { return@withContext it.warmIndex() }
        }
        val feeds = mutableListOf<EPGData>()
        urls.distinct().take(2).forEach { url ->
            val text = runCatching { Net.text(url, timeoutMs = 30_000) }.getOrNull() ?: return@forEach
            feeds += XMLTVParser.parse(text)
        }
        if (feeds.isEmpty()) {
            // 网络失败退回上次的节目单（最多一天），比一片空白有用。
            context?.let { TVEPGCache.fallback(it, signature) }?.let { return@withContext it.warmIndex() }
            EPGData(emptyList(), emptyMap())
        } else {
            val merged = feeds.reduce { left, right ->
                EPGData(
                    programs = (left.programs + right.programs).distinctBy { it.id }.sortedBy { it.startMs },
                    channelNames = right.channelNames + left.channelNames,
                )
            }
            context?.let { TVEPGCache.save(it, signature, merged) }
            merged
        }
        }
    }
}

// MARK: - 节目单

data class EPGProgram(
    val id: String,
    val channelID: String,
    val title: String,
    val desc: String?,
    val startMs: Long,
    val endMs: Long,
) {
    fun isLive(now: Long): Boolean = now in startMs until endMs
}

data class EPGData(
    val programs: List<EPGProgram>,
    val channelNames: Map<String, List<String>>,
) {
    /// 台名 / 节目索引：第一次用到时才建，建好后每个频道都是查表。
    val index: EPGIndex by lazy(LazyThreadSafetyMode.SYNCHRONIZED) { EPGIndex(programs, channelNames) }

    /// 预热索引：节目单读完就顺手建好，别等打开面板时才在界面线程建。
    fun warmIndex(): EPGData {
        index
        return this
    }

    fun programsFor(channelID: String?, channelName: String, now: Long): List<EPGProgram> =
        index.programsFor(channelID, channelName)
}

/// XMLTV 解析：只取 channel / programme，够夜航与回看排期用。
object XMLTVParser {
    private val CHANNEL = Regex("<channel\\s+id=\"([^\"]+)\"[^>]*>([\\s\\S]*?)</channel>")
    private val DISPLAY = Regex("<display-name[^>]*>([^<]+)</display-name>")
    private val PROGRAMME = Regex("<programme\\s+([^>]*)>([\\s\\S]*?)</programme>")
    private val ATTR = Regex("([a-zA-Z-]+)=\"([^\"]*)\"")
    private val TITLE = Regex("<title[^>]*>([^<]*)</title>")
    private val DESC = Regex("<desc[^>]*>([^<]*)</desc>")

    fun parse(text: String): EPGData {
        val names = mutableMapOf<String, List<String>>()
        CHANNEL.findAll(text).forEach { match ->
            val id = match.groupValues[1]
            val displays = DISPLAY.findAll(match.groupValues[2]).map { it.groupValues[1].trim() }.toList()
            if (displays.isNotEmpty()) names[id] = displays
        }
        val programs = mutableListOf<EPGProgram>()
        PROGRAMME.findAll(text).forEach { match ->
            val attrs = ATTR.findAll(match.groupValues[1]).associate { it.groupValues[1] to it.groupValues[2] }
            val channel = attrs["channel"] ?: return@forEach
            val start = parseTime(attrs["start"] ?: return@forEach) ?: return@forEach
            val stop = parseTime(attrs["stop"] ?: "") ?: (start + 3_600_000)
            val body = match.groupValues[2]
            val title = TITLE.find(body)?.groupValues?.get(1)?.trim().orEmpty()
            if (title.isEmpty()) return@forEach
            val desc = DESC.find(body)?.groupValues?.get(1)?.trim()
            programs += EPGProgram(
                id = "$channel|$start",
                channelID = channel,
                title = title,
                desc = desc?.takeIf { it.isNotBlank() },
                startMs = start,
                endMs = stop,
            )
        }
        return EPGData(programs.sortedBy { it.startMs }, names)
    }

    /// `20261203180000 +0800`；没有时区按东八区。
    private fun parseTime(raw: String): Long? {
        val text = raw.trim()
        if (text.length < 14) return null
        return runCatching {
            val date = text.substring(0, 8) + text.substring(8, 14)
            val local = LocalDateTime.parse(date, DateTimeFormatter.ofPattern("yyyyMMddHHmmss"))
            val zone = if (text.length > 15) {
                runCatching { ZoneId.of(text.substring(15).trim().replace(" ", "UTC")) }.getOrDefault(ZoneId.of("Asia/Shanghai"))
            } else {
                ZoneId.of("Asia/Shanghai")
            }
            local.atZone(zone).toInstant().toEpochMilli()
        }.getOrNull()
    }
}