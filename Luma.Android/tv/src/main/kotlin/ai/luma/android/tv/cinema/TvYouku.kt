package ai.luma.android.tv.cinema

import ai.luma.android.core.Net
import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.URLEncoder

/// 优酷搜索：国产剧 / 短剧 / 综艺 / 国漫的集数、年份、类型、地区、演员导演。
///
/// 只解析 `pageComponentList[].commonData`；片花、游戏、UGC 条目一律丢掉。
/// 不提供横图与评分，海报只有 448×598。
internal class TvYouku(context: Context) {

    private val cache = TvMetaCache(context, "luma.tv.meta.youku")

    suspend fun search(title: String, year: Int?, episodeCount: Int): TvMetaExtra? =
        withContext(Dispatchers.IO) {
            val query = title.trim()
            if (query.isEmpty()) return@withContext null
            val key = "${TvTitleMatch.clean(query)}|${year ?: 0}"
            cache.get(key, TTL_MS)?.let { cached ->
                return@withContext runCatching { decode(cached) }.getOrNull()
                    ?.let { TvMetaPick.best(listOf(it), title, year, isTV = null, episodeCount = episodeCount) }
            }
            val candidates = fetch(query)
            val best = TvMetaPick.best(candidates, title, year, isTV = null, episodeCount = episodeCount)
                ?: return@withContext null
            runCatching { cache.put(key, encode(best)) }
            best
        }

    /// 搜索候选：给「搜索按源分栏」的优酷栏直接铺一条条结果，不做打分与集数校验。
    suspend fun subjects(query: String, limit: Int = 12): List<TvMetaExtra> =
        withContext(Dispatchers.IO) { fetch(query.trim()).take(limit) }

    private suspend fun fetch(query: String): List<TvMetaExtra> {
        if (query.isEmpty()) return emptyList()
        val json = runCatching {
            Net.text(
                "https://search.youku.com/api/search?keyword=${URLEncoder.encode(query, "UTF-8")}",
                mapOf("User-Agent" to UA),
                6_000,
            )
        }.getOrNull() ?: return emptyList()
        val root = runCatching { JSONObject(json) }.getOrNull() ?: return emptyList()
        val components = root.optJSONArray("pageComponentList") ?: return emptyList()
        return buildList {
            for (index in 0 until components.length()) {
                parse(components.optJSONObject(index))?.let(::add)
            }
        }
    }

    private fun parse(component: JSONObject?): TvMetaExtra? {
        val data = component?.optJSONObject("commonData") ?: return null
        val title = displayName(data.opt("titleDTO")) ?: return null
        val feature = data.optString("feature").trim()
        // 只要影视类：片花 / 游戏 / UGC / 原创都不参与匹配。
        val kind = feature.split('·').getOrNull(1)?.trim().orEmpty()
        if (kind.isNotEmpty() && listOf("电视剧", "电影", "动漫", "综艺", "纪录片").none { kind.contains(it) }) {
            return null
        }
        val total = data.optInt("episodeTotal", 0).takeIf { it > 0 } ?: 0
        val poster = thumbUrl(data.opt("posterDTO")).orEmpty()
        val parts = feature.split('·').map { it.trim() }.filter { it.isNotEmpty() }
        val year = parts.firstOrNull { it.length == 4 && it.all(Char::isDigit) }?.toIntOrNull()
        val region = parts.getOrNull(2).orEmpty()
        val director = names(data.optString("director"), "导演")
        val actors = names(data.optString("notice"), "演员")
        val platform = data.optString("sourceName").trim()
        val isTV = when {
            kind.contains("电视剧") -> true
            kind.contains("电影") -> false
            else -> null
        }
        return TvMetaExtra(
            source = "优酷",
            title = title,
            year = year,
            episodes = total,
            poster = poster.ifBlank { null },
            overview = "",
            genres = listOfNotNull(kind.takeIf { it.isNotBlank() }),
            region = region,
            directors = director,
            actors = actors,
            platforms = listOfNotNull(platform.takeIf { it.isNotBlank() }),
            isMiniDrama = kind.contains("电视剧") && total in 21..120 && feature.contains("短剧"),
            isTV = isTV,
        )
    }

    /// `titleDTO` / `posterDTO` 是「字符串里再套一层对象」的写法，单引号不是合法 JSON。
    private fun displayName(raw: Any?): String? {
        val text = raw?.toString().orEmpty()
        if (text.isBlank()) return null
        if (text.startsWith("{")) {
            runCatching { JSONObject(text) }.getOrNull()?.optString("displayName")?.let {
                if (it.isNotBlank()) return it
            }
        }
        return Regex("""displayName['"]?\s*:\s*['"]([^'"]+)""").find(text)?.groupValues?.getOrNull(1)
            ?.trim()?.takeIf { it.isNotEmpty() }
    }

    private fun thumbUrl(raw: Any?): String? {
        val text = raw?.toString().orEmpty()
        if (text.isBlank()) return null
        if (text.startsWith("{")) {
            runCatching { JSONObject(text) }.getOrNull()?.optString("vThumbUrl")?.let {
                if (it.isNotBlank()) return it
            }
        }
        return Regex("""vThumbUrl['"]?\s*:\s*['"]([^'"]+)""").find(text)?.groupValues?.getOrNull(1)
            ?.takeIf { it.isNotBlank() }
    }

    private fun names(raw: String, label: String): List<String> =
        raw.substringAfter("$label：", raw.substringAfter("$label:", ""))
            .split(' ', '、', '，', ',', '/')
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
            .take(12)

    private fun encode(extra: TvMetaExtra): String = listOf(
        extra.title,
        extra.year?.toString().orEmpty(),
        extra.episodes.toString(),
        extra.poster.orEmpty(),
        extra.overview,
        extra.genres.joinToString("\u0002"),
        extra.region,
        extra.directors.joinToString("\u0002"),
        extra.actors.joinToString("\u0002"),
        extra.platforms.joinToString("\u0002"),
    ).joinToString("\u0001")

    private fun decode(raw: String): TvMetaExtra? {
        val parts = raw.split('\u0001')
        if (parts.size < 10) return null
        fun list(value: String) = value.split('\u0002').filter { it.isNotBlank() }
        return TvMetaExtra(
            source = "优酷",
            title = parts[0],
            year = parts[1].toIntOrNull(),
            episodes = parts[2].toIntOrNull() ?: 0,
            poster = parts[3].ifBlank { null },
            overview = parts[4],
            genres = list(parts[5]),
            region = parts[6],
            directors = list(parts[7]),
            actors = list(parts[8]),
            platforms = list(parts[9]),
        )
    }

    private companion object {
        const val TTL_MS = 24 * 60 * 60 * 1000L
        const val UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
    }
}