package ai.luma.android.tv.data

import ai.luma.android.core.HostTVPlaylist
import ai.luma.android.core.IPTVClient
import ai.luma.android.core.Net
import ai.luma.android.core.TVChannelInfo
import ai.luma.android.core.WebSupport
import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

/// 频道清单本地缓存：M3U 首次解析后落盘（含线路、台标、回看模板），
/// 下次冷启动先把这份铺上再后台刷新，直播不再等几十秒的清单下载。
object TvChannelCache {

    private const val DIR = "tv/channels"
    // v9：`#EXTINF` 里的 `http-user-agent` 现在会进请求头（APTV 那类源不带 UA 就 404），
    // 旧缓存没有这份头，直接作废重解析。
    // v10：频道表新增 `tvg-shift` 偏移；旧缓存没有这个字段，节目时间会错，整份重算。
    // v11：合并规则改成「优选源有的台不再并别的源线路」；旧缓存里还带着错台的线路，必须重算。
    // v16：回看地址里的中文查询（`live.php?id=湖南卫视`）改为百分号编码；
    // 旧缓存里的原始中文地址播放器会收到 HTML 错误页，必须重算。
    // v17：全新安装只启用「优选」源；旧合并缓存里混着三个订阅源的一千多台错台，必须重算。
    private const val VERSION = 17
    private const val MAX_AGE_MS = 7 * 24 * 3_600_000L
    // 合并后的整份清单：不认来源，冷启动先铺这一份，主机在不在线都不影响出画面。
    private const val MERGED = "merged.json"

    /// 当前源清单的指纹：内置 / 本机源只要换了一份，旧合并缓存立刻作废，
    /// 不会再出现「源里已经删掉的台还在面板里躺着」。
    fun signature(playlists: List<HostTVPlaylist>): String {
        val text = playlists.sortedBy { it.id }
            .joinToString("|") { it.id + ":" + it.urlString + ":" + (it.inlinePlaylist?.hashCode() ?: 0) }
        return hash(text)
    }

    /// 所有来源合并后的频道表：冷启动第一帧就用它，不必等主机应答或清单下载。
    fun loadMerged(context: Context, signature: String): List<TVChannelInfo>? = runCatching {
        val file = File(directory(context), MERGED)
        if (!file.exists()) return@runCatching null
        val root = JSONObject(file.readText())
        if (root.optInt("version", 0) != VERSION) return@runCatching null
        if (root.optString("sig") != signature) return@runCatching null
        if (System.currentTimeMillis() - root.optLong("at", 0L) > MAX_AGE_MS) return@runCatching null
        val array = root.optJSONArray("channels") ?: return@runCatching null
        buildList {
            for (index in 0 until array.length()) {
                decode(array.optJSONObject(index) ?: continue)?.let { add(it) }
            }
        }.takeIf { it.isNotEmpty() }
    }.getOrNull()

    fun saveMerged(context: Context, signature: String, channels: List<TVChannelInfo>) {
        if (channels.isEmpty()) return
        runCatching {
            val array = JSONArray()
            channels.forEach { array.put(encode(it)) }
            val root = JSONObject()
                .put("version", VERSION)
                .put("sig", signature)
                .put("at", System.currentTimeMillis())
                .put("channels", array)
            File(directory(context), MERGED).writeText(root.toString())
        }
    }

    fun load(context: Context, playlist: HostTVPlaylist): List<TVChannelInfo>? = runCatching {
        val file = fileFor(context, playlist)
        if (!file.exists()) return@runCatching null
        val root = JSONObject(file.readText())
        if (root.optInt("version", 0) != VERSION) return@runCatching null
        if (System.currentTimeMillis() - root.optLong("at", 0L) > MAX_AGE_MS) return@runCatching null
        if (root.optString("key") != playlistKey(playlist)) return@runCatching null
        val array = root.optJSONArray("channels") ?: return@runCatching null
        buildList {
            for (index in 0 until array.length()) {
                decode(array.optJSONObject(index) ?: continue)?.let { add(it) }
            }
        }.takeIf { it.isNotEmpty() }
    }.getOrNull()

    fun save(context: Context, playlist: HostTVPlaylist, channels: List<TVChannelInfo>) {
        if (channels.isEmpty()) return
        write(context, playlist, channels, etag = null, lastModified = null, at = System.currentTimeMillis())
    }

    /// 缓存时间 + 上次拿到的 ETag / Last-Modified，用来判断「还能不能直接用」和「能不能只问一句」。
    class Meta(val at: Long, val etag: String?, val lastModified: String?)

    fun meta(context: Context, playlist: HostTVPlaylist): Meta? = runCatching {
        val file = fileFor(context, playlist)
        if (!file.exists()) return@runCatching null
        val root = JSONObject(file.readText())
        if (root.optInt("version", 0) != VERSION) return@runCatching null
        Meta(
            at = root.optLong("at", 0L),
            etag = root.optString("etag").takeIf { it.isNotBlank() },
            lastModified = root.optString("modified").takeIf { it.isNotBlank() },
        )
    }.getOrNull()

    /// 取这台清单的频道：
    /// 1. TTL 内直接吃本地缓存，不发请求（冷启动就是靠这个不等网络）；
    /// 2. 过期了就带 ETag / Last-Modified 只问一句，304 就把缓存的「更新时间」往后推；
    /// 3. 真变了才重新解析并落盘。
    suspend fun channels(context: Context, playlist: HostTVPlaylist, ttlMs: Long): List<TVChannelInfo> =
        withContext(Dispatchers.IO) {
            val inline = playlist.inlinePlaylist?.trim().orEmpty()
            if (inline.isNotEmpty()) {
                val list = IPTVClient.parse(inline, playlist)
                if (list.isNotEmpty()) save(context, playlist, list)
                return@withContext list
            }
            val meta = meta(context, playlist)
            val cached = loadAnyAge(context, playlist)
            if (cached != null && meta != null && System.currentTimeMillis() - meta.at < ttlMs) {
                return@withContext cached
            }
            // 直连 GitHub 在国内经常超时（内置的 APTV 源就是 raw.githubusercontent），
            // 同一份 m3u 换几个镜像再兜一遍：哪个先通就用哪个，别让整份「直播 + 回看」源白丢。
            var conditional: Net.Conditional? = null
            var usedUrl: String? = null
            for (candidate in TvMirror.candidates(playlist.urlString)) {
                // ETag / Last-Modified 只对同一个 host 有意义，换镜像时不能带。
                val sameHost = candidate == playlist.urlString
                conditional = runCatching {
                    Net.conditionalText(
                        candidate,
                        mapOf("User-Agent" to WebSupport.userAgent),
                        timeoutMs = 25_000,
                        etag = meta?.etag.takeIf { sameHost },
                        lastModified = meta?.lastModified.takeIf { sameHost },
                    )
                }.getOrNull()
                if (conditional != null) {
                    usedUrl = candidate
                    break
                }
            }
            if (conditional == null) return@withContext cached.orEmpty()
            if (usedUrl != null && usedUrl != playlist.urlString) {
                android.util.Log.i("LumaTv", "清单走镜像：${playlist.name} → $usedUrl")
            }
            if (conditional.notModified && cached != null) {
                write(
                    context,
                    playlist,
                    cached,
                    etag = conditional.etag ?: meta?.etag,
                    lastModified = conditional.lastModified ?: meta?.lastModified,
                    at = System.currentTimeMillis(),
                )
                return@withContext cached
            }
            val list = IPTVClient.parse(conditional.body, playlist)
            if (list.isNotEmpty()) {
                write(context, playlist, list, conditional.etag, conditional.lastModified, System.currentTimeMillis())
                return@withContext list
            }
            cached.orEmpty()
        }

    /// 不看有效期地读一次：条件请求拿到 304 时还要用它。
    private fun loadAnyAge(context: Context, playlist: HostTVPlaylist): List<TVChannelInfo>? = runCatching {
        val file = fileFor(context, playlist)
        if (!file.exists()) return@runCatching null
        val root = JSONObject(file.readText())
        if (root.optInt("version", 0) != VERSION) return@runCatching null
        if (root.optString("key") != playlistKey(playlist)) return@runCatching null
        val array = root.optJSONArray("channels") ?: return@runCatching null
        buildList {
            for (index in 0 until array.length()) {
                decode(array.optJSONObject(index) ?: continue)?.let { add(it) }
            }
        }.takeIf { it.isNotEmpty() }
    }.getOrNull()

    private fun write(
        context: Context,
        playlist: HostTVPlaylist,
        channels: List<TVChannelInfo>,
        etag: String?,
        lastModified: String?,
        at: Long,
    ) {
        if (channels.isEmpty()) return
        runCatching {
            val array = JSONArray()
            channels.forEach { array.put(encode(it)) }
            val root = JSONObject()
                .put("version", VERSION)
                .put("key", playlistKey(playlist))
                .put("at", at)
                .put("etag", etag.orEmpty())
                .put("modified", lastModified.orEmpty())
                .put("channels", array)
            fileFor(context, playlist).writeText(root.toString())
        }
    }

    fun clear(context: Context) {
        runCatching { directory(context).listFiles()?.forEach { it.delete() } }
    }

    fun sizeBytes(context: Context): Long =
        runCatching { directory(context).listFiles()?.sumOf { it.length() } ?: 0L }.getOrDefault(0L)

    /// 合并缓存最后一次写入时间。只取文件时间戳，不去解析几 MB 的 JSON。
    fun lastModified(context: Context): Long =
        runCatching { File(directory(context), MERGED).lastModified() }.getOrDefault(0L)

    private fun encode(channel: TVChannelInfo): JSONObject = JSONObject().apply {
        put("id", channel.id)
        put("name", channel.name)
        put("group", channel.group)
        put("logo", channel.logoURL ?: "")
        put("url", channel.streamURL)
        put("quality", channel.qualityLabel ?: "")
        put("playlistID", channel.playlistID)
        put("playlistName", channel.playlistName)
        put("region", channel.region)
        put("tvgID", channel.tvgID ?: "")
        put("catchUp", channel.catchUpSource ?: "")
        put("catchUpDays", channel.catchUpDays ?: 0)
        put("lineCount", channel.lineCount)
        // 顺序与「优选源」标记：合并时台名 / 分类 / 排序都要靠它，缺了就只能退回按台名猜。
        put("order", channel.order)
        put("preferred", channel.preferred)
        put("epgShift", channel.epgShiftMinutes)
        // 台号写死在清单里：缓存重读后不能退回按列表顺序算，否则和文档又对不上。
        put("no", channel.number ?: "")
        val headerObject = JSONObject()
        channel.headers.forEach { (key, value) -> headerObject.put(key, value) }
        put("headers", headerObject)
        val catchUpObject = JSONObject()
        channel.catchUpHeaders.forEach { (key, value) -> catchUpObject.put(key, value) }
        put("catchUpHeaders", catchUpObject)
        put("alternates", JSONArray(channel.alternateStreamURLs))
        // 自动选线可信的线路：合并缓存重读后不能把「优选源线路」误当成全组线路。
        put("trusted", JSONArray(channel.trustedStreamURLs.toList()))
        val lineHeaderObject = JSONObject()
        channel.lineHeaders.forEach { (url, map) ->
            val entry = JSONObject()
            map.forEach { (key, value) -> entry.put(key, value) }
            lineHeaderObject.put(url, entry)
        }
        put("lineHeaders", lineHeaderObject)
        // 每条线路自己的回看模板：缓存重读后回看仍要从「认 playseek 的那条线」开始。
        val lineCatchUpObject = JSONObject()
        channel.lineCatchUp.forEach { (url, tmpl) -> lineCatchUpObject.put(url, tmpl) }
        put("lineCatchUp", lineCatchUpObject)
    }

    private fun decode(json: JSONObject): TVChannelInfo? {
        val id = json.optString("id")
        val url = json.optString("url")
        if (id.isBlank() || url.isBlank()) return null
        val headers = mutableMapOf<String, String>()
        json.optJSONObject("headers")?.let { object_ ->
            object_.keys().forEach { key -> headers[key] = object_.optString(key) }
        }
        val catchUpHeaders = mutableMapOf<String, String>()
        json.optJSONObject("catchUpHeaders")?.let { object_ ->
            object_.keys().forEach { key -> catchUpHeaders[key] = object_.optString(key) }
        }
        val alternates = mutableListOf<String>()
        json.optJSONArray("alternates")?.let { array ->
            for (index in 0 until array.length()) array.optString(index).takeIf { it.isNotBlank() }?.let { alternates += it }
        }
        val trusted = mutableSetOf<String>()
        json.optJSONArray("trusted")?.let { array ->
            for (index in 0 until array.length()) array.optString(index).takeIf { it.isNotBlank() }?.let { trusted += it }
        }
        val lineHeaders = mutableMapOf<String, Map<String, String>>()
        json.optJSONObject("lineHeaders")?.let { root ->
            root.keys().forEach { url ->
                val map = root.optJSONObject(url) ?: return@forEach
                val headers = mutableMapOf<String, String>()
                map.keys().forEach { key -> headers[key] = map.optString(key) }
                if (headers.isNotEmpty()) lineHeaders[url] = headers
            }
        }
        val lineCatchUp = mutableMapOf<String, String>()
        json.optJSONObject("lineCatchUp")?.let { root ->
            root.keys().forEach { url ->
                val tmpl = root.optString(url)
                if (tmpl.isNotBlank()) lineCatchUp[url] = tmpl
            }
        }
        return TVChannelInfo(
            id = id,
            name = json.optString("name", id),
            group = json.optString("group"),
            logoURL = json.optString("logo").takeIf { it.isNotBlank() },
            streamURL = url,
            headers = headers,
            qualityLabel = json.optString("quality").takeIf { it.isNotBlank() },
            playlistID = json.optString("playlistID"),
            playlistName = json.optString("playlistName"),
            region = json.optString("region", "mainland"),
            tvgID = json.optString("tvgID").takeIf { it.isNotBlank() },
            catchUpSource = json.optString("catchUp").takeIf { it.isNotBlank() },
            catchUpDays = json.optInt("catchUpDays", 0).takeIf { it > 0 },
            catchUpHeaders = catchUpHeaders,
            lineCatchUp = lineCatchUp,
            lineCount = json.optInt("lineCount", 1).coerceAtLeast(1),
            alternateStreamURLs = alternates,
            trustedStreamURLs = trusted,
            lineHeaders = lineHeaders,
            order = json.optInt("order", Int.MAX_VALUE),
            preferred = json.optBoolean("preferred", false),
            epgShiftMinutes = json.optInt("epgShift", 0),
            number = json.optString("no").takeIf { it.isNotBlank() },
        )
    }

    private fun directory(context: Context): File =
        File(context.filesDir, DIR).apply { if (!exists()) mkdirs() }

    private fun fileFor(context: Context, playlist: HostTVPlaylist): File =
        File(directory(context), "list_${hash(playlist.id + "|" + playlist.urlString)}.json")

    private fun playlistKey(playlist: HostTVPlaylist): String =
        hash(playlist.id + "|" + playlist.urlString + "|" + playlist.inlinePlaylist.hashCode())

    private fun hash(text: String): String = runCatching {
        MessageDigest.getInstance("SHA-1").digest(text.toByteArray())
            .joinToString("") { "%02x".format(it) }.take(16)
    }.getOrDefault(text.hashCode().toString())
}

/// GitHub 直链的镜像兜底：地址本身通不了的时候，同一份文件换几个常用镜像再试。
///
/// Mac 版一直能拿到「直播 + 回看」那份 APTV 源，安卓这边却常常空手而归，
/// 差别就在这里：raw.githubusercontent 在国内基本连不上，而源列表里的每条线路
/// （`catchup-source`）都藏在那份 m3u 里——拉不到它就等于整份源没有回看。
private object TvMirror {

    private const val RAW = "https://raw.githubusercontent.com/"
    private const val PROXY_A = "https://gh-proxy.org/"
    private const val PROXY_B = "https://ghfast.top/"

    fun candidates(url: String): List<String> {
        val raw = rawOf(url) ?: return listOf(url)
        val split = split(raw)
        return buildList {
            add(url)
            add(PROXY_A + raw)
            add(PROXY_B + raw)
            // jsDelivr 的写法是 /gh/<owner>/<repo>@<ref>/<path>，能走 CDN 的时候最稳。
            split?.let { (repo, ref, path) -> add("https://cdn.jsdelivr.net/gh/$repo@$ref/$path") }
            add(raw)
        }.distinct()
    }

    /// 把各种前缀（gh-proxy / ghfast / 裸链）统一还原成 raw.githubusercontent 的地址。
    private fun rawOf(url: String): String? {
        val at = url.indexOf("raw.githubusercontent.com/")
        if (at < 0) return null
        return RAW + url.substring(at + "raw.githubusercontent.com/".length)
    }

    /// owner/repo/ref/path —— 兼容 /refs/heads/<ref>/ 这种带 refs 的写法。
    private fun split(raw: String): Triple<String, String, String>? {
        val parts = raw.removePrefix(RAW).split('/')
        if (parts.size < 4) return null
        val owner = parts[0]
        val repo = parts[1]
        val ref: String
        val rest: List<String>
        if (parts[2] == "refs" && parts.size > 4) {
            ref = parts[4]
            rest = parts.drop(5)
        } else {
            ref = parts[2]
            rest = parts.drop(3)
        }
        if (rest.isEmpty()) return null
        return Triple("$owner/$repo", ref, rest.joinToString("/"))
    }
}