package ai.luma.android.core

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest

/// 节目单落盘缓存（从 TV 端移植）：XMLTV 首次拉取后存本机，
/// 冷启动 / 断网时先把这份铺上，夜航、回看与「正在播」都不至于空白。
///
/// - 按节目单地址集合算键：源里换了 EPG 地址，旧缓存自动作废；
/// - 6 小时内直接当热缓存用；超过 24 小时且网络失败才彻底丢弃。
object TVEPGCache {

    private const val DIR = "tv/epg"
    private const val HOT_MS = 6 * 3_600_000L
    private const val MAX_AGE_MS = 24 * 3_600_000L

    /// 地址集合的指纹：顺序不同但内容一样时仍命中同一份缓存。
    fun signature(urls: List<String>): String =
        hash(urls.map { it.trim() }.filter { it.isNotEmpty() }.distinct().sorted().joinToString("|"))

    fun load(context: Context, signature: String, maxAgeMs: Long = HOT_MS): EPGData? =
        read(context, signature)?.takeIf { System.currentTimeMillis() - it.first <= maxAgeMs }?.second

    /// 网络失败时的兜底：只要没超过一天就先用旧节目单。
    fun fallback(context: Context, signature: String): EPGData? =
        read(context, signature)?.takeIf { System.currentTimeMillis() - it.first <= MAX_AGE_MS }?.second

    fun save(context: Context, signature: String, data: EPGData) {
        if (data.programs.isEmpty()) return
        runCatching {
            val programs = JSONArray()
            data.programs.forEach { program ->
                programs.put(
                    JSONObject()
                        .put("id", program.id)
                        .put("ch", program.channelID)
                        .put("title", program.title)
                        .put("desc", program.desc ?: "")
                        .put("start", program.startMs)
                        .put("end", program.endMs),
                )
            }
            val names = JSONObject()
            data.channelNames.forEach { (id, list) -> names.put(id, JSONArray(list)) }
            val root = JSONObject()
                .put("at", System.currentTimeMillis())
                .put("programs", programs)
                .put("names", names)
            fileFor(context, signature).writeText(root.toString())
        }
    }

    fun clear(context: Context) {
        runCatching { dir(context).listFiles()?.forEach { it.delete() } }
    }

    fun sizeBytes(context: Context): Long =
        runCatching { dir(context).listFiles()?.sumOf { it.length() } ?: 0L }.getOrDefault(0L)

    private fun read(context: Context, signature: String): Pair<Long, EPGData>? = runCatching {
        val file = fileFor(context, signature)
        if (!file.exists()) return@runCatching null
        val root = JSONObject(file.readText())
        val array = root.optJSONArray("programs") ?: return@runCatching null
        val programs = buildList {
            for (index in 0 until array.length()) {
                val item = array.optJSONObject(index) ?: continue
                val id = item.optString("id")
                val title = item.optString("title")
                if (id.isBlank() || title.isBlank()) continue
                add(
                    EPGProgram(
                        id = id,
                        channelID = item.optString("ch"),
                        title = title,
                        desc = item.optString("desc").takeIf { it.isNotBlank() },
                        startMs = item.optLong("start", 0L),
                        endMs = item.optLong("end", 0L),
                    ),
                )
            }
        }
        if (programs.isEmpty()) return@runCatching null
        val names = mutableMapOf<String, List<String>>()
        root.optJSONObject("names")?.let { object_ ->
            object_.keys().forEach { id ->
                val list = object_.optJSONArray(id) ?: return@forEach
                names[id] = buildList {
                    for (index in 0 until list.length()) {
                        list.optString(index).takeIf { it.isNotBlank() }?.let { add(it) }
                    }
                }
            }
        }
        root.optLong("at", 0L) to EPGData(programs = programs, channelNames = names)
    }.getOrNull()

    private fun dir(context: Context): File =
        File(context.filesDir, DIR).apply { if (!exists()) mkdirs() }

    private fun fileFor(context: Context, signature: String): File =
        File(dir(context), "$signature.json")

    private fun hash(text: String): String = runCatching {
        MessageDigest.getInstance("SHA-1").digest(text.toByteArray())
            .joinToString("") { "%02x".format(it) }.take(16)
    }.getOrDefault(text.hashCode().toString())
}