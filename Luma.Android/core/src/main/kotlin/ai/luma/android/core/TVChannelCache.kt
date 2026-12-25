package ai.luma.android.core

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

/// 频道清单本地缓存（从 TV 端移植）：M3U 解析一次就落盘，
/// 冷启动先把这份铺上再后台刷新，直播不再等几十秒的清单下载。
///
/// - 每个播放列表一份，按 id + 地址 + 内联内容算键；
/// - 另存一份「合并后的整份清单」：换源 / 优选源变化后仍能先出画面；
/// - 版本号写进文件：字段含义变了就作废重算，不会读到半新半旧的频道。
object TVChannelCache {

    private const val DIR = "tv/channels"
    private const val MERGED = "merged.json"
    private const val VERSION = 3
    private const val MAX_AGE_MS = 7 * 24 * 3_600_000L

    /// 当前源清单的指纹：内置 / 本机源只要换了一份，旧合并缓存立刻作废。
    fun signature(playlists: List<HostTVPlaylist>): String {
        val text = playlists.sortedBy { it.id }
            .joinToString("|") { it.id + ":" + it.urlString + ":" + (it.inlinePlaylist?.hashCode() ?: 0) }
        return hash(text)
    }

    /// 所有来源合并后的频道表：冷启动第一帧就用它。
    fun loadMerged(context: Context, signature: String): List<TVChannelInfo>? = runCatching {
        val file = File(directory(context), MERGED)
        if (!file.exists()) return@runCatching null
        val root = JSONObject(file.readText())
        if (root.optInt("version", 0) != VERSION) return@runCatching null
        if (root.optString("sig") != signature) return@runCatching null
        if (System.currentTimeMillis() - root.optLong("at", 0L) > MAX_AGE_MS) return@runCatching null
        val array = root.optJSONArray("channels") ?: return@runCatching null
        decodeAll(array)
    }.getOrNull()

    fun saveMerged(context: Context, signature: String, channels: List<TVChannelInfo>) {
        if (channels.isEmpty()) return
        runCatching {
            val root = JSONObject()
                .put("version", VERSION)
                .put("sig", signature)
                .put("at", System.currentTimeMillis())
                .put("channels", JSONArray().apply { channels.forEach { put(encode(it)) } })
            File(directory(context), MERGED).writeText(root.toString())
        }
    }

    /// 单个播放列表：不看有效期地读一次，作为合并前的兜底。
    fun load(context: Context, playlist: HostTVPlaylist): List<TVChannelInfo>? = runCatching {
        val file = fileFor(context, playlist)
        if (!file.exists()) return@runCatching null
        val root = JSONObject(file.readText())
        if (root.optInt("version", 0) != VERSION) return@runCatching null
        if (root.optString("key") != playlistKey(playlist)) return@runCatching null
        if (System.currentTimeMillis() - root.optLong("at", 0L) > MAX_AGE_MS) return@runCatching null
        decodeAll(root.optJSONArray("channels") ?: return@runCatching null)
    }.getOrNull()

    fun save(context: Context, playlist: HostTVPlaylist, channels: List<TVChannelInfo>) {
        if (channels.isEmpty()) return
        runCatching {
            val root = JSONObject()
                .put("version", VERSION)
                .put("key", playlistKey(playlist))
                .put("at", System.currentTimeMillis())
                .put("channels", JSONArray().apply { channels.forEach { put(encode(it)) } })
            fileFor(context, playlist).writeText(root.toString())
        }
    }

    fun clear(context: Context) {
        runCatching { directory(context).listFiles()?.forEach { it.delete() } }
    }

    fun sizeBytes(context: Context): Long =
        runCatching { directory(context).listFiles()?.sumOf { it.length() } ?: 0L }.getOrDefault(0L)

    /// 合并缓存最后一次写入时间：缓存页显示「上次刷新」用。
    fun lastModified(context: Context): Long =
        runCatching { File(directory(context), MERGED).lastModified() }.getOrDefault(0L)

    private fun decodeAll(array: JSONArray): List<TVChannelInfo>? = buildList {
        for (index in 0 until array.length()) {
            decode(array.optJSONObject(index) ?: continue)?.let { add(it) }
        }
    }.takeIf { it.isNotEmpty() }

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
        put("order", channel.order)
        put("preferred", channel.preferred)
        put("epgShift", channel.epgShiftMinutes)
        put("no", channel.number ?: "")
        put("headers", JSONObject().apply { channel.headers.forEach { (k, v) -> put(k, v) } })
        put("catchUpHeaders", JSONObject().apply { channel.catchUpHeaders.forEach { (k, v) -> put(k, v) } })
        put("alternates", JSONArray(channel.alternateStreamURLs))
        put("trusted", JSONArray(channel.trustedStreamURLs.toList()))
        put("lineHeaders", JSONObject().apply {
            channel.lineHeaders.forEach { (url, map) ->
                put(url, JSONObject().apply { map.forEach { (k, v) -> put(k, v) } })
            }
        })
        put("lineCatchUp", JSONObject().apply {
            channel.lineCatchUp.forEach { (url, tmpl) -> put(url, tmpl) }
        })
    }

    private fun decode(json: JSONObject): TVChannelInfo? {
        val id = json.optString("id")
        val url = json.optString("url")
        if (id.isBlank() || url.isBlank()) return null
        fun headersOf(key: String): Map<String, String> {
            val result = mutableMapOf<String, String>()
            json.optJSONObject(key)?.let { object_ ->
                object_.keys().forEach { name -> result[name] = object_.optString(name) }
            }
            return result
        }
        val alternates = mutableListOf<String>()
        json.optJSONArray("alternates")?.let { array ->
            for (index in 0 until array.length()) {
                array.optString(index).takeIf { it.isNotBlank() }?.let { alternates += it }
            }
        }
        val trusted = mutableSetOf<String>()
        json.optJSONArray("trusted")?.let { array ->
            for (index in 0 until array.length()) {
                array.optString(index).takeIf { it.isNotBlank() }?.let { trusted += it }
            }
        }
        val lineHeaders = mutableMapOf<String, Map<String, String>>()
        json.optJSONObject("lineHeaders")?.let { root ->
            root.keys().forEach { lineURL ->
                val map = root.optJSONObject(lineURL) ?: return@forEach
                val value = mutableMapOf<String, String>()
                map.keys().forEach { name -> value[name] = map.optString(name) }
                if (value.isNotEmpty()) lineHeaders[lineURL] = value
            }
        }
        val lineCatchUp = mutableMapOf<String, String>()
        json.optJSONObject("lineCatchUp")?.let { root ->
            root.keys().forEach { lineURL ->
                root.optString(lineURL).takeIf { it.isNotBlank() }?.let { lineCatchUp[lineURL] = it }
            }
        }
        return TVChannelInfo(
            id = id,
            name = json.optString("name", id),
            group = json.optString("group"),
            logoURL = json.optString("logo").takeIf { it.isNotBlank() },
            streamURL = url,
            headers = headersOf("headers"),
            qualityLabel = json.optString("quality").takeIf { it.isNotBlank() },
            playlistID = json.optString("playlistID"),
            playlistName = json.optString("playlistName"),
            region = json.optString("region", "mainland"),
            tvgID = json.optString("tvgID").takeIf { it.isNotBlank() },
            catchUpSource = json.optString("catchUp").takeIf { it.isNotBlank() },
            catchUpDays = json.optInt("catchUpDays", 0).takeIf { it > 0 },
            catchUpHeaders = headersOf("catchUpHeaders"),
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