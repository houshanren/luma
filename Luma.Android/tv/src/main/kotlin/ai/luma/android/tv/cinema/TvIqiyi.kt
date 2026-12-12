package ai.luma.android.tv.cinema

import ai.luma.android.core.Net
import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder

/// 爱奇艺搜索：只作为优酷的兜底，补国产剧 / 综艺的集数、分集标题与简介。
///
/// 海报只有 120×160 / 260×360，不参与头图；也不提供评分。
internal class TvIqiyi(context: Context) {

    private val cache = TvMetaCache(context, "luma.tv.meta.iqiyi")

    suspend fun search(title: String, year: Int?, episodeCount: Int): TvMetaExtra? =
        withContext(Dispatchers.IO) {
            val query = title.trim()
            if (query.isEmpty()) return@withContext null
            val key = "${TvTitleMatch.clean(query)}|${year ?: 0}"
            cache.get(key, TTL_MS)?.let { cached ->
                return@withContext runCatching { decode(cached) }.getOrNull()
                    ?.let { TvMetaPick.best(listOf(it), title, year, isTV = null, episodeCount = episodeCount) }
            }
            val json = runCatching {
                Net.text(
                    "https://mesh.if.iqiyi.com/portal/lw/search/homePageV3" +
                        "?key=${URLEncoder.encode(query, "UTF-8")}",
                    mapOf("User-Agent" to UA),
                    6_000,
                )
            }.getOrNull() ?: return@withContext null
            val root = runCatching { JSONObject(json) }.getOrNull() ?: return@withContext null
            val candidates = mutableListOf<TvMetaExtra>()
            collect(root, candidates)
            val best = TvMetaPick.best(candidates, title, year, isTV = null, episodeCount = episodeCount)
                ?: return@withContext null
            runCatching { cache.put(key, encode(best)) }
            best
        }

    /// 响应是多层模板，`albumInfo` 可能出现在任意一层，递归找齐。
    private fun collect(node: Any?, out: MutableList<TvMetaExtra>) {
        when (node) {
            is JSONObject -> {
                node.optJSONObject("albumInfo")?.let { album -> parse(album)?.let(out::add) }
                val keys = node.keys()
                while (keys.hasNext()) {
                    collect(node.opt(keys.next()), out)
                }
            }
            is JSONArray -> {
                for (index in 0 until node.length()) collect(node.opt(index), out)
            }
        }
    }

    private fun parse(album: JSONObject): TvMetaExtra? {
        val title = album.optString("title").trim()
        if (title.isEmpty()) return null
        val channel = album.optString("channel")
        // 片花 / 花絮 / 游戏不参与匹配。
        if (channel.contains("片花") || channel.contains("游戏")) return null
        val kind = channel.substringBefore(',').trim()
        val total = album.optInt("totalNumber", 0).takeIf { it > 0 } ?: 0
        if (total <= 0) return null
        val year = keyValue(album.opt("year"))?.toIntOrNull()
        val brief = keyValue(album.opt("brief"))
            ?: album.optString("introduction").takeIf { it.isNotBlank() }
        val episodes = linkedMapOf<Int, String>()
        album.optJSONArray("videos")?.let { videos ->
            for (index in 0 until videos.length()) {
                val video = videos.optJSONObject(index) ?: continue
                val number = video.optString("number").toIntOrNull() ?: continue
                val name = video.optString("title").trim()
                if (name.isNotEmpty()) episodes[number] = name
            }
        }
        return TvMetaExtra(
            source = "爱奇艺",
            title = title,
            year = year,
            episodes = total,
            poster = album.optString("img").takeIf { it.isNotBlank() },
            overview = brief.orEmpty(),
            genres = listOfNotNull(kind.takeIf { it.isNotBlank() }),
            directors = names(keyValue(album.opt("directors"))),
            actors = names(keyValue(album.opt("actors"))),
            episodeTitles = episodes,
            isMiniDrama = album.optBoolean("isMiniDrama", false),
        )
    }

    /// `{"key":"年份","value":"2019"}` 这种结构取 value；普通字符串原样返回。
    private fun keyValue(raw: Any?): String? = when (raw) {
        is JSONObject -> raw.optString("value").trim().takeIf { it.isNotEmpty() }
        is String -> raw.trim().takeIf { it.isNotEmpty() }
        else -> null
    }

    private fun names(raw: String?): List<String> =
        raw.orEmpty()
            .split(' ', '、', '，', ',', '/')
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
            .take(12)

    private fun encode(extra: TvMetaExtra): String {
        val titles = extra.episodeTitles.entries.joinToString("\u0002") { "${it.key}=${it.value}" }
        return listOf(
            extra.title,
            extra.year?.toString().orEmpty(),
            extra.episodes.toString(),
            extra.poster.orEmpty(),
            extra.overview,
            extra.genres.joinToString("\u0003"),
            extra.directors.joinToString("\u0003"),
            extra.actors.joinToString("\u0003"),
            titles,
        ).joinToString("\u0001")
    }

    private fun decode(raw: String): TvMetaExtra? {
        val parts = raw.split('\u0001')
        if (parts.size < 9) return null
        fun list(value: String) = value.split('\u0003').filter { it.isNotBlank() }
        val titles = parts[8].split('\u0002').mapNotNull { item ->
            val number = item.substringBefore('=').toIntOrNull() ?: return@mapNotNull null
            val name = item.substringAfter('=', "")
            if (name.isBlank()) null else number to name
        }.toMap()
        return TvMetaExtra(
            source = "爱奇艺",
            title = parts[0],
            year = parts[1].toIntOrNull(),
            episodes = parts[2].toIntOrNull() ?: 0,
            poster = parts[3].ifBlank { null },
            overview = parts[4],
            genres = list(parts[5]),
            directors = list(parts[6]),
            actors = list(parts[7]),
            episodeTitles = titles,
        )
    }

    private companion object {
        const val TTL_MS = 24 * 60 * 60 * 1000L
        const val UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
    }
}