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
)

data class M3UCandidate(
    val key: String,
    val name: String,
    val groupTitle: String,
    val entry: M3UEntry,
    val alternateEntries: List<M3UEntry>,
    val qualityLabel: String?,
    val lineCount: Int,
)

/// M3U 解析：只做「读到能播」这件事，解码 / 并线 / 分组在下面各自的方法里。
object M3UPlaylist {

    private val ATTR = Regex("([A-Za-z0-9_-]+)=\"([^\"]*)\"")

    fun parse(text: String): List<M3UEntry> {
        val lines = text.lineSequence().map { it.trim() }.filter { it.isNotEmpty() }.toList()
        val result = mutableListOf<M3UEntry>()
        var pending: Map<String, String>? = null
        var pendingName: String? = null
        var pendingGroup = ""
        var pendingHeaders = mutableMapOf<String, String>()
        var extGrp: String? = null

        for (line in lines) {
            when {
                line.startsWith("#EXTINF:", ignoreCase = true) -> {
                    val comma = line.indexOf(',')
                    val head = if (comma >= 0) line.substring(0, comma) else line
                    val attrs = ATTR.findAll(head).associate { it.groupValues[1].lowercase() to it.groupValues[2] }
                    pending = attrs
                    pendingName = if (comma >= 0) line.substring(comma + 1).trim() else attrs["tvg-name"]
                    pendingGroup = attrs["group-title"].orEmpty()
                    pendingHeaders = mutableMapOf()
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
                            catchUpSource = attrs["catchup-source"]?.takeIf { it.isNotBlank() },
                            catchUpDays = attrs["catchup-days"]?.toIntOrNull()
                                ?: attrs["catchup"]?.toIntOrNull(),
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

    /// 台名归一：去掉画质、线路、括号后缀，用来把同名频道并成一条。
    fun channelKey(name: String): String {
        var text = name.substringBefore("(").substringBefore("（").trim()
        listOf("超清", "高清", "标清", "蓝光", "HD", "hd", "HDTV", "4K", "8K", "1080P", "1080p",
            "720P", "720p", "FHD", "UHD", "HEVC", "H.265", "H264").forEach {
            text = text.replace(it, "")
        }
        text = text.replace(Regex("\\s+"), "").replace("-", "").replace("·", "").replace("_", "")
        return text.lowercase()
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
            val sorted = list.sortedByDescending { rank(quality(it.name)) }
            val best = sorted.first()
            M3UCandidate(
                key = key,
                name = best.name,
                groupTitle = best.groupTitle,
                entry = best,
                alternateEntries = sorted.drop(1),
                qualityLabel = quality(best.name),
                lineCount = list.size,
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
        group.contains("影视") || group.contains("电影") -> 3
        group.contains("体育") -> 4
        group.contains("新闻") || group.contains("财经") -> 5
        group.contains("少儿") || group.contains("动漫") -> 6
        group.contains("纪录") -> 7
        group.contains("港澳台") -> 8
        group.contains("国际") || group.contains("海外") -> 9
        else -> 10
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
    val lineCount: Int,
    val alternateStreamURLs: List<String>,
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
        return Net.text(playlist.urlString, mapOf("User-Agent" to WebSupport.userAgent), timeoutMs = 25_000)
    }

    fun parse(text: String, playlist: HostTVPlaylist): List<TVChannelInfo> {
        val entries = M3UPlaylist.parse(text)
        if (entries.isEmpty()) return emptyList()
        return M3UPlaylist.bestChannels(entries).map { candidate ->
            val group = M3UPlaylist.groupName(candidate.groupTitle, candidate.name)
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
                catchUpSource = candidate.entry.catchUpSource,
                catchUpDays = candidate.entry.catchUpDays,
                lineCount = candidate.lineCount,
                alternateStreamURLs = candidate.alternateEntries.map { it.url },
            )
        }
    }

    /// 多源合并：同名频道并线，保留画质最高的一条，其余地址进备用线路。
    fun merge(lists: List<List<TVChannelInfo>>): List<TVChannelInfo> {
        val buckets = linkedMapOf<String, MutableList<TVChannelInfo>>()
        lists.flatten().forEach { channel ->
            buckets.getOrPut(M3UPlaylist.channelKey(channel.name)) { mutableListOf() }.add(channel)
        }
        return buckets.map { (_, list) ->
            val best = list.maxByOrNull { qualityRank(it.qualityLabel) } ?: list.first()
            val alternates = list.filter { it.streamURL != best.streamURL }.map { it.streamURL }
            best.copy(
                lineCount = list.size,
                alternateStreamURLs = (best.alternateStreamURLs + alternates).distinct(),
            )
        }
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
    suspend fun epg(playlists: List<HostTVPlaylist>): EPGData {
        return kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
        val urls = mutableListOf<String>()
        playlists.forEach { playlist ->
            val declared = playlist.epgURLString?.trim().orEmpty()
            if (declared.isNotEmpty()) {
                urls += declared
            } else {
                val cached = textCache[playlist.id]
                val text = cached ?: runCatching { text(playlist) }.getOrNull()
                text?.let { textCache[playlist.id] = it }
                M3UPlaylist.epgURL(text.orEmpty())?.let { urls += it }
            }
        }
        val feeds = mutableListOf<EPGData>()
        urls.distinct().take(2).forEach { url ->
            val text = runCatching { Net.text(url, timeoutMs = 30_000) }.getOrNull() ?: return@forEach
            feeds += XMLTVParser.parse(text)
        }
        if (feeds.isEmpty()) {
            EPGData(emptyList(), emptyMap())
        } else {
            feeds.reduce { left, right ->
                EPGData(
                    programs = (left.programs + right.programs).distinctBy { it.id }.sortedBy { it.startMs },
                    channelNames = right.channelNames + left.channelNames,
                )
            }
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
    fun programsFor(channelID: String?, channelName: String, now: Long): List<EPGProgram> {
        val byID = channelID?.let { id ->
            val names = channelNames[id].orEmpty()
            if (names.isEmpty() || names.any { it.contains(channelName) || channelName.contains(it) }) id else null
        }
        val key = byID ?: channelNames.entries.firstOrNull { (_, names) ->
            names.any { it.contains(channelName) || channelName.contains(it) }
        }?.key
        if (key == null) return emptyList()
        return programs.filter { it.channelID == key }.sortedBy { it.startMs }
    }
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