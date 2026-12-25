package ai.luma.android.mobile

import ai.luma.android.core.CatalogItem
import ai.luma.android.core.Net
import ai.luma.android.core.TMDb
import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

// 豆瓣 / TMDB 榜单：先出缓存再后台换新，6 小时一轮。
// 榜单只有片名、海报与评分，点开去跨源聚合页找片源；接口被拦就安静地隐藏这一档。

internal data class CinemaHeatData(
    val douban: List<CinemaHotItem> = emptyList(),
    val tmdb: List<CinemaHotItem> = emptyList(),
    val doubanTop: List<CinemaHotItem> = emptyList(),
    val tmdbTop: List<CinemaHotItem> = emptyList(),
) {
    val isEmpty: Boolean
        get() = douban.isEmpty() && tmdb.isEmpty() && doubanTop.isEmpty() && tmdbTop.isEmpty()
}

internal class CinemaHeatStore(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("luma.cinema.heat", Context.MODE_PRIVATE)
    private val ttl = 6 * 3_600_000L

    fun cached(): CinemaHeatData {
        val raw = prefs.getString("payload", null) ?: return CinemaHeatData()
        return runCatching { decode(JSONObject(raw)) }.getOrDefault(CinemaHeatData())
    }

    suspend fun load(apiKey: String, doubanCookie: String, force: Boolean = false): CinemaHeatData {
        val cachedData = cached()
        val savedAt = prefs.getLong("savedAt", 0L)
        if (!force && !cachedData.isEmpty && System.currentTimeMillis() - savedAt < ttl) return cachedData

        val data = withContext(Dispatchers.IO) {
            coroutineScope {
                val douban = async { doubanHot(doubanCookie, tag = "热门", sort = "recommend", note = "豆瓣热门") }
                val doubanTop = async { doubanHot(doubanCookie, tag = "豆瓣高分", sort = "rank", note = "豆瓣高分") }
                val tmdb = async { tmdbHot(apiKey, top = false) }
                val tmdbTop = async { tmdbHot(apiKey, top = true) }
                CinemaHeatData(
                    douban = douban.await(),
                    tmdb = tmdb.await(),
                    doubanTop = doubanTop.await(),
                    tmdbTop = tmdbTop.await(),
                )
            }
        }
        // 全空说明这次网络都失败了：保留旧缓存，别把已有榜单清掉。
        if (data.isEmpty) return cachedData
        prefs.edit()
            .putLong("savedAt", System.currentTimeMillis())
            .putString("payload", encode(data).toString())
            .apply()
        return data
    }

    // MARK: 豆瓣

    private suspend fun doubanHot(cookie: String, tag: String, sort: String, note: String): List<CinemaHotItem> {
        val movies = doubanList(cookie, isTV = false, tag = tag, sort = sort, note = note)
        val shows = doubanList(cookie, isTV = true, tag = tag, sort = sort, note = note)
        // 两条榜交替排：剧和影各占一半，不做人为的「谁更热」比较。
        val merged = mutableListOf<CinemaHotItem>()
        for (index in 0 until maxOf(movies.size, shows.size)) {
            movies.getOrNull(index)?.let { merged += it }
            shows.getOrNull(index)?.let { merged += it }
            if (merged.size >= 20) break
        }
        return merged
    }

    private suspend fun doubanList(
        cookie: String,
        isTV: Boolean,
        tag: String,
        sort: String,
        note: String,
    ): List<CinemaHotItem> {
        val type = if (isTV) "tv" else "movie"
        val encodedTag = java.net.URLEncoder.encode(tag, "UTF-8")
        val url = "https://movie.douban.com/j/search_subjects?type=$type" +
            "&tag=$encodedTag&sort=$sort&page_limit=20&page_start=0"
        val headers = buildMap {
            put("Accept", "application/json, text/plain, */*")
            put("Referer", "https://movie.douban.com/")
            put("User-Agent", DOUBAN_UA)
            cookie.trim().takeIf { it.isNotEmpty() }?.let { put("Cookie", it) }
        }
        val body = runCatching { Net.text(url, headers, timeoutMs = 12_000) }.getOrNull() ?: return emptyList()
        val subjects = runCatching {
            JSONObject(body).optJSONArray("subjects") ?: JSONArray()
        }.getOrNull() ?: return emptyList()
        val list = mutableListOf<CinemaHotItem>()
        for (index in 0 until subjects.length()) {
            val item = subjects.optJSONObject(index) ?: continue
            val id = item.optString("id").trim()
            val title = item.optString("title").trim()
            if (id.isEmpty() || title.isEmpty()) continue
            val rating = item.optString("rate").trim().takeIf { it.isNotEmpty() && it != "null" }
            list += CinemaHotItem(
                id = "douban|$id",
                title = title,
                posterURL = doubanPoster(item.optString("cover")),
                rating = rating,
                isTV = isTV,
                note = note,
            )
        }
        return list
    }

    private fun doubanPoster(raw: String?): String {
        var value = raw.orEmpty().trim()
        if (value.isEmpty()) return ""
        value = value.replace("/s_ratio_poster/", "/l_ratio_poster/")
        if (value.startsWith("//")) value = "https:$value"
        return value
    }

    // MARK: TMDB

    private suspend fun tmdbHot(apiKey: String, top: Boolean): List<CinemaHotItem> {
        if (apiKey.isBlank()) return emptyList()
        val movies = if (top) TMDb.topRated(apiKey, false) else TMDb.trending(apiKey, false)
        val shows = if (top) TMDb.topRated(apiKey, true) else TMDb.trending(apiKey, true)
        val merged = (movies + shows)
            .sortedWith(
                if (top) compareByDescending { it.rating ?: 0.0 }
                else compareByDescending { it.popularity },
            )
            .take(20)
        return merged.map { item ->
            CinemaHotItem(
                id = "tmdb|${CinemaKey.of(item.title)}",
                title = item.title,
                posterURL = TMDb.image(item.posterPath, "w342").orEmpty(),
                rating = item.rating?.let { String.format(java.util.Locale.US, "%.1f", it) },
                isTV = item.isTV,
                note = if (top) "TMDB 高分" else if (item.isTV) "剧集热播" else "电影热播",
            )
        }
    }

    // MARK: 缓存

    private fun encode(data: CinemaHeatData): JSONObject = JSONObject().apply {
        put("douban", items(data.douban))
        put("tmdb", items(data.tmdb))
        put("doubanTop", items(data.doubanTop))
        put("tmdbTop", items(data.tmdbTop))
    }

    private fun items(list: List<CinemaHotItem>): JSONArray = JSONArray().apply {
        list.forEach { item ->
            put(JSONObject().apply {
                put("id", item.id)
                put("title", item.title)
                put("poster", item.posterURL)
                item.rating?.let { put("rating", it) }
                put("note", item.note)
                item.isTV?.let { put("isTV", it) }
            })
        }
    }

    private fun decode(json: JSONObject): CinemaHeatData = CinemaHeatData(
        douban = items(json.optJSONArray("douban")),
        tmdb = items(json.optJSONArray("tmdb")),
        doubanTop = items(json.optJSONArray("doubanTop")),
        tmdbTop = items(json.optJSONArray("tmdbTop")),
    )

    private fun items(array: JSONArray?): List<CinemaHotItem> {
        if (array == null) return emptyList()
        val list = mutableListOf<CinemaHotItem>()
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            val id = item.optString("id")
            val title = item.optString("title")
            if (id.isEmpty() || title.isEmpty()) continue
            list += CinemaHotItem(
                id = id,
                title = title,
                posterURL = item.optString("poster"),
                rating = item.optString("rating").takeIf { it.isNotEmpty() && it != "null" },
                isTV = if (item.has("isTV")) item.optBoolean("isTV") else null,
                note = item.optString("note"),
            )
        }
        return list
    }

    private companion object {
        const val DOUBAN_UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
            "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36"
    }
}

/// 上映 / 首播日期缓存：只在「按上映」排序时按需补，命中的记住日期，
/// 没命中的也记一笔 0，避免同一部片反复请求。
internal class CinemaReleaseDates(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("luma.cinema.release", Context.MODE_PRIVATE)
    private val cache = mutableMapOf<String, Long>()

    init {
        val raw = prefs.getString("dates", null)
        if (!raw.isNullOrBlank()) {
            runCatching {
                val json = JSONObject(raw)
                json.keys().forEach { key -> cache[key] = json.optLong(key, 0L) }
            }
        }
    }

    fun dateFor(title: String): Long? = cache[CinemaKey.of(title)]?.takeIf { it > 0 }

    /// 用户切到「按上映」后调用：一次最多补 24 条，4 路并发。
    suspend fun enrich(apiKey: String, items: List<CatalogItem>) {
        if (apiKey.isBlank()) return
        val seen = mutableSetOf<String>()
        val pending = items.mapNotNull { item ->
            val key = CinemaKey.of(item.title)
            if (key.isEmpty() || cache.containsKey(key) || !seen.add(key)) null else item
        }.take(24)
        if (pending.isEmpty()) return
        pending.chunked(4).forEach { chunk ->
            coroutineScope {
                chunk.map { item ->
                    async {
                        val key = CinemaKey.of(item.title)
                        key to TMDb.releaseDate(apiKey, item.title)
                    }
                }.awaitAll().forEach { (key, date) ->
                    cache[key] = date ?: 0L
                }
            }
        }
        persist()
    }

    private fun persist() {
        runCatching {
            val json = JSONObject()
            cache.forEach { (key, value) -> json.put(key, value) }
            prefs.edit().putString("dates", json.toString()).apply()
        }
    }
}