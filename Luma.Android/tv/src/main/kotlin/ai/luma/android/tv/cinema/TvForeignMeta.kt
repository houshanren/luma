package ai.luma.android.tv.cinema

import ai.luma.android.core.Net
import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/// AniList：番剧兜底，用豆瓣 `aka` 的罗马音 / 英文名查询。
/// 中文名直接搜不到，所以只在 B 站无结果时使用。
internal class TvAniList(context: Context) {

    private val cache = TvMetaCache(context, "luma.tv.meta.anilist")

    suspend fun search(aliases: List<String>, episodeCount: Int): TvMetaExtra? = withContext(Dispatchers.IO) {
        val alias = aliases.firstOrNull { it.isNotBlank() && it.any(Char::isLetter) } ?: return@withContext null
        val key = TvTitleMatch.clean(alias).lowercase()
        cache.get(key, TTL_MS)?.let { cached ->
            return@withContext runCatching { decode(cached) }.getOrNull()
                ?.let { TvMetaPick.best(listOf(it), alias, null, isTV = true, episodeCount = episodeCount) }
        }
        val body = """
            {"query":"{ Page(perPage:5){ media(search:\"${escape(alias)}\", type:ANIME){ id title{native romaji english} synonyms episodes averageScore coverImage{large} startDate{year} } } }"}
        """.trimIndent()
        val json = runCatching { postJson("https://graphql.anilist.co", body, 6_000) }.getOrNull()
            ?: return@withContext null
        val media = runCatching {
            JSONObject(json).optJSONObject("data")?.optJSONObject("Page")?.optJSONArray("media")
        }.getOrNull() ?: return@withContext null
        val candidates = buildList {
            for (index in 0 until media.length()) {
                parse(media.optJSONObject(index))?.let(::add)
            }
        }
        val best = TvMetaPick.best(candidates, alias, null, isTV = true, episodeCount = episodeCount)
            ?: return@withContext null
        runCatching { cache.put(key, encode(best)) }
        best
    }

    private fun parse(item: JSONObject?): TvMetaExtra? {
        item ?: return null
        val titles = item.optJSONObject("title")
        val name = listOf(
            titles?.optString("english"),
            titles?.optString("romaji"),
            titles?.optString("native"),
        ).firstOrNull { !it.isNullOrBlank() } ?: return null
        val score = item.optInt("averageScore", 0).takeIf { it > 0 }?.let { it / 10.0 }
        return TvMetaExtra(
            source = "AniList",
            title = name,
            year = item.optJSONObject("startDate")?.optInt("year", 0)?.takeIf { it > 0 },
            episodes = item.optInt("episodes", 0),
            poster = item.optJSONObject("coverImage")?.optString("large")?.takeIf { it.isNotBlank() },
            score = score,
        )
    }

    private fun encode(extra: TvMetaExtra): String =
        listOf(extra.title, extra.year?.toString().orEmpty(), extra.episodes.toString(), extra.poster.orEmpty(), extra.score?.toString().orEmpty())
            .joinToString("\u0001")

    private fun decode(raw: String): TvMetaExtra? {
        val parts = raw.split('\u0001')
        if (parts.size < 5) return null
        return TvMetaExtra(
            source = "AniList",
            title = parts[0],
            year = parts[1].toIntOrNull(),
            episodes = parts[2].toIntOrNull() ?: 0,
            poster = parts[3].ifBlank { null },
            score = parts[4].toDoubleOrNull(),
        )
    }

    /// AniList 只有 GraphQL，`Net` 只覆盖 GET / 表单，这里单独发一次 JSON POST。
    private fun postJson(url: String, body: String, timeoutMs: Int): String {
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = timeoutMs
            readTimeout = timeoutMs
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("Accept", "application/json")
            setRequestProperty("User-Agent", UA)
        }
        return try {
            connection.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            val code = connection.responseCode
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() } ?: ""
            if (code !in 200..299) throw Exception("AniList HTTP $code")
            text
        } finally {
            connection.disconnect()
        }
    }

    private fun escape(raw: String): String =
        raw.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", " ")

    private companion object {
        const val TTL_MS = 24 * 60 * 60 * 1000L
        const val UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
    }
}

/// TVmaze：欧美剧兜底，用豆瓣 `aka` 的英文名查询；分集标题与剧照需要再拉一次。
internal class TvTvmaze(context: Context) {

    private val cache = TvMetaCache(context, "luma.tv.meta.tvmaze")

    suspend fun search(aliases: List<String>, episodeCount: Int): TvMetaExtra? = withContext(Dispatchers.IO) {
        val alias = aliases.firstOrNull { it.isNotBlank() && it.all { ch -> ch.code < 128 } }
            ?: return@withContext null
        val key = TvTitleMatch.clean(alias).lowercase()
        cache.get(key, TTL_MS)?.let { cached ->
            return@withContext runCatching { decode(cached) }.getOrNull()
                ?.let { TvMetaPick.best(listOf(it), alias, null, isTV = true, episodeCount = episodeCount) }
        }
        val json = runCatching {
            Net.text(
                "https://api.tvmaze.com/search/shows?q=${URLEncoder.encode(alias, "UTF-8")}",
                mapOf("User-Agent" to UA),
                6_000,
            )
        }.getOrNull() ?: return@withContext null
        val list = runCatching { JSONArray(json) }.getOrNull() ?: return@withContext null
        val candidates = buildList {
            for (index in 0 until list.length()) {
                val show = list.optJSONObject(index)?.optJSONObject("show") ?: continue
                val name = show.optString("name").trim()
                if (name.isEmpty()) continue
                add(
                    TvMetaExtra(
                        source = "TVmaze",
                        title = name,
                        year = show.optString("premiered").take(4).toIntOrNull(),
                        poster = show.optJSONObject("image")?.optString("original")
                            ?.takeIf { it.isNotBlank() },
                        overview = stripHtml(show.optString("summary")),
                    ),
                )
            }
        }
        val picked = TvMetaPick.best(candidates, alias, null, isTV = true, episodeCount = episodeCount)
            ?: return@withContext null
        val showId = findShowId(list, picked.title)
        val withEpisodes = if (showId > 0) loadEpisodes(showId, picked) else picked
        runCatching { cache.put(key, encode(withEpisodes)) }
        withEpisodes
    }

    private fun findShowId(list: JSONArray, name: String): Int {
        for (index in 0 until list.length()) {
            val show = list.optJSONObject(index)?.optJSONObject("show") ?: continue
            if (show.optString("name").trim() == name) return show.optInt("id", 0)
        }
        return 0
    }

    private suspend fun loadEpisodes(showId: Int, base: TvMetaExtra): TvMetaExtra {
        val json = runCatching {
            Net.text(
                "https://api.tvmaze.com/shows/$showId/episodes",
                mapOf("User-Agent" to UA),
                6_000,
            )
        }.getOrNull() ?: return base
        val list = runCatching { JSONArray(json) }.getOrNull() ?: return base
        val titles = linkedMapOf<Int, String>()
        val stills = linkedMapOf<Int, String>()
        for (index in 0 until list.length()) {
            val ep = list.optJSONObject(index) ?: continue
            val number = ep.optInt("number", 0).takeIf { it > 0 } ?: continue
            ep.optString("name").trim().takeIf { it.isNotEmpty() }?.let { titles[number] = it }
            ep.optJSONObject("image")?.optString("medium")?.takeIf { it.isNotBlank() }?.let {
                stills[number] = it
            }
        }
        return base.copy(episodes = list.length(), episodeTitles = titles, episodeStills = stills)
    }

    private fun stripHtml(raw: String): String =
        raw.replace(Regex("<[^>]+>"), "").replace("&amp;", "&").trim()

    private fun encode(extra: TvMetaExtra): String {
        val titles = extra.episodeTitles.entries.take(200).joinToString("\u0002") { "${it.key}=${it.value}" }
        val stills = extra.episodeStills.entries.take(200).joinToString("\u0002") { "${it.key}=${it.value}" }
        return listOf(
            extra.title,
            extra.year?.toString().orEmpty(),
            extra.episodes.toString(),
            extra.poster.orEmpty(),
            extra.overview,
            titles,
            stills,
        ).joinToString("\u0001")
    }

    private fun decode(raw: String): TvMetaExtra? {
        val parts = raw.split('\u0001')
        if (parts.size < 7) return null
        fun pairs(value: String) = value.split('\u0002').mapNotNull { item ->
            val number = item.substringBefore('=').toIntOrNull() ?: return@mapNotNull null
            val text = item.substringAfter('=', "")
            if (text.isBlank()) null else number to text
        }.toMap()
        return TvMetaExtra(
            source = "TVmaze",
            title = parts[0],
            year = parts[1].toIntOrNull(),
            episodes = parts[2].toIntOrNull() ?: 0,
            poster = parts[3].ifBlank { null },
            overview = parts[4],
            episodeTitles = pairs(parts[5]),
            episodeStills = pairs(parts[6]),
        )
    }

    private companion object {
        const val TTL_MS = 24 * 60 * 60 * 1000L
        const val UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
    }
}