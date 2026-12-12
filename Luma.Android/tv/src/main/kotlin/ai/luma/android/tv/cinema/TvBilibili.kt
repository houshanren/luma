package ai.luma.android.tv.cinema

import ai.luma.android.core.Net
import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder

/// 哔哩哔哩资料：中文名、评分、分集标题与 16:9 分集封面。
///
/// B 站有 412 风控，搜索前先取一次 `buvid`，缓存 24 小时。
/// 两个入口：
/// - `media_bangumi` 番剧 / 国创，覆盖全；
/// - `media_ft` 影视（B 站自有版权的剧 / 综艺 / 纪录片）。实测《甄嬛传》《庆余年》这类采买剧
///   搜不到，所以只当国产剧 / 综艺的第三顺位兜底，补优酷 / 爱奇艺没有的 B 站自制内容。
internal class TvBilibili(context: Context) {

    private val cache = TvMetaCache(context, "luma.tv.meta.bili")
    private val store = context.getSharedPreferences("luma.tv.bili", Context.MODE_PRIVATE)

    suspend fun search(title: String, episodeCount: Int): TvMetaExtra? =
        searchOf(title, null, episodeCount, TYPE_BANGUMI)

    /// 影视（电视剧 / 综艺 / 纪录片）：库小，但 B 站自制内容只有它有分集资料。
    suspend fun searchFt(title: String, year: Int?, episodeCount: Int): TvMetaExtra? =
        searchOf(title, year, episodeCount, TYPE_FT)

    private suspend fun searchOf(
        title: String,
        year: Int?,
        episodeCount: Int,
        type: String,
    ): TvMetaExtra? = withContext(Dispatchers.IO) {
        val query = title.trim()
        if (query.isEmpty()) return@withContext null
        // 两类结果的缓存必须分开：番剧和影视可能同名。
        val key = "$type:${TvTitleMatch.clean(query)}"
        cache.get(key, TTL_MS)?.let { cached ->
            return@withContext runCatching { decode(cached) }.getOrNull()
                ?.let { TvMetaPick.best(listOf(it), title, year, isTV = true, episodeCount = episodeCount) }
        }
        val candidates = fetch(query, type)
        val best = TvMetaPick.best(candidates, title, year, isTV = true, episodeCount = episodeCount)
            ?: return@withContext null
        runCatching { cache.put(key, encode(best)) }
        best
    }

    /// 搜索候选：给「搜索按源分栏」的 B 站栏直接铺一条条结果，不做打分与集数校验。
    /// 番剧 + 影视一起查，栏里既能搜到番，也能搜到 B 站版权的剧 / 综艺。
    suspend fun subjects(query: String, limit: Int = 12): List<TvMetaExtra> = withContext(Dispatchers.IO) {
        val keyword = query.trim()
        if (keyword.isEmpty()) return@withContext emptyList()
        (fetch(keyword, TYPE_BANGUMI) + fetch(keyword, TYPE_FT))
            .distinctBy { it.title.trim() }
            .take(limit)
    }

    private suspend fun fetch(query: String, type: String): List<TvMetaExtra> {
        if (query.isEmpty()) return emptyList()
        val cookie = buvidCookie() ?: return emptyList()
        val json = runCatching {
            Net.text(
                "https://api.bilibili.com/x/web-interface/search/type" +
                    "?search_type=$type&keyword=${URLEncoder.encode(query, "UTF-8")}&page=1",
                mapOf(
                    "User-Agent" to UA,
                    "Cookie" to cookie,
                    "Referer" to "https://search.bilibili.com/",
                ),
                6_000,
            )
        }.getOrNull() ?: return emptyList()
        val root = runCatching { JSONObject(json) }.getOrNull() ?: return emptyList()
        val result = root.optJSONObject("data")?.optJSONArray("result") ?: return emptyList()
        return buildList {
            for (index in 0 until result.length()) {
                parse(result.optJSONObject(index))?.let(::add)
            }
        }
    }

    /// B 站番剧榜：番剧 + 国创两个榜轮转取，作为「动漫」频道的第一条榜单。
    /// 结果缓存 24 小时，不跟详情页的搜索缓存混用。
    suspend fun rank(limit: Int = 12): CinemaChart? = withContext(Dispatchers.IO) {
        cache.get("rank", TTL_MS)?.let { raw ->
            return@withContext decodeChart(raw)?.takeIf { it.items.isNotEmpty() }
        }
        val cookie = buvidCookie() ?: return@withContext null
        val perType = mutableListOf<List<CinemaChartItem>>()
        for (seasonType in listOf(1, 4)) {
            val json = runCatching {
                Net.text(
                    "https://api.bilibili.com/pgc/web/rank/list?day=3&season_type=$seasonType",
                    mapOf(
                        "User-Agent" to UA,
                        "Cookie" to cookie,
                        "Referer" to "https://www.bilibili.com/",
                    ),
                    6_000,
                )
            }.getOrNull() ?: continue
            val list = runCatching {
                JSONObject(json).optJSONObject("result")?.optJSONArray("list")
            }.getOrNull() ?: continue
            val parsed = buildList {
                for (index in 0 until list.length()) {
                    val item = list.optJSONObject(index) ?: continue
                    val title = item.optString("title").trim()
                    if (title.isEmpty()) continue
                    add(
                        CinemaChartItem(
                            rank = index + 1,
                            title = title,
                            meta = item.optJSONObject("new_ep")?.optString("index_show").orEmpty(),
                            cover = fixedUrl(item.optString("cover")).orEmpty(),
                            rating = item.optString("rating").removeSuffix("分").toDoubleOrNull()
                                ?.takeIf { it > 0.0 },
                            badge = "B站",
                            isTV = true,
                        ),
                    )
                }
            }
            if (parsed.isNotEmpty()) perType += parsed
        }
        if (perType.isEmpty()) return@withContext null
        // 两个榜轮转，避免 12 个位置全被番剧占满、国创一个不露。
        val merged = mutableListOf<CinemaChartItem>()
        for (round in 0 until limit) {
            for (list in perType) {
                val item = list.getOrNull(round) ?: continue
                merged += item
                if (merged.size >= limit) break
            }
            if (merged.size >= limit) break
        }
        val chart = CinemaChart(
            id = "bili-rank",
            title = "B站番剧榜",
            source = "哔哩哔哩",
            items = merged.mapIndexed { index, item -> item.copy(rank = index + 1) },
        )
        runCatching { cache.put("rank", encodeChart(chart)) }
        chart
    }

    private fun encodeChart(chart: CinemaChart): String =
        chart.items.joinToString("\u0001") { item ->
            listOf(
                item.rank.toString(),
                item.title,
                item.meta,
                item.cover,
                item.rating?.toString().orEmpty(),
                item.badge,
            ).joinToString("\u0002")
        }

    private fun decodeChart(raw: String): CinemaChart? {
        val items = raw.split('\u0001').mapNotNull { line ->
            val parts = line.split('\u0002')
            if (parts.size < 6 || parts[1].isBlank()) return@mapNotNull null
            CinemaChartItem(
                rank = parts[0].toIntOrNull() ?: 0,
                title = parts[1],
                meta = parts[2],
                cover = parts[3],
                rating = parts[4].toDoubleOrNull(),
                badge = parts[5],
                // B站榜只有番剧 / 国创，缓存里不必再存类型。
                isTV = true,
            )
        }
        if (items.isEmpty()) return null
        return CinemaChart("bili-rank", "B站番剧榜", "哔哩哔哩", items)
    }

    private fun parse(item: JSONObject?): TvMetaExtra? {
        item ?: return null
        val title = item.optString("title").replace(Regex("<[^>]+>"), "").trim()
        if (title.isEmpty()) return null
        val eps = item.optJSONArray("eps")
        val titles = linkedMapOf<Int, String>()
        val stills = linkedMapOf<Int, String>()
        if (eps != null) {
            for (index in 0 until eps.length()) {
                val ep = eps.optJSONObject(index) ?: continue
                val number = ep.optString("index_title").toIntOrNull() ?: continue
                val name = ep.optString("long_title").trim()
                if (name.isNotEmpty()) titles[number] = name
                fixedUrl(ep.optString("cover"))?.let { stills[number] = it }
            }
        }
        val score = item.optJSONObject("media_score")?.optString("score")?.toDoubleOrNull()
            ?.takeIf { it > 0.0 }
        // 影视结果多给几个字段：pubtime（秒）、areas、styles、desc。番剧没有，留空。
        val year = item.optLong("pubtime").takeIf { it > 0 }?.let { at ->
            java.util.Calendar.getInstance().apply { timeInMillis = at * 1000L }
                .get(java.util.Calendar.YEAR)
        }?.takeIf { it in 1900..2100 }
        val genres = item.optString("styles").split('/').map { it.trim() }.filter { it.isNotEmpty() }
        val region = item.optString("areas").trim()
        val overview = item.optString("desc").replace(Regex("<[^>]+>"), "").trim()
        val typeName = item.optString("season_type_name").trim()
        return TvMetaExtra(
            source = "哔哩哔哩",
            title = title,
            year = year,
            episodes = eps?.length() ?: 0,
            poster = fixedUrl(item.optString("cover")),
            overview = overview,
            genres = genres,
            region = region,
            score = score,
            episodeTitles = titles,
            episodeStills = stills,
            // 剧场版是电影；番剧 / 国创 / 电视剧 / 综艺 / 纪录片都按剧集处理。
            isTV = typeName != "电影",
        )
    }

    /// B 站给的是 `//i0.hdslb.com/...`，补上 https。
    private fun fixedUrl(raw: String): String? {
        val text = raw.trim()
        if (text.isEmpty()) return null
        return when {
            text.startsWith("//") -> "https:$text"
            text.startsWith("http://") -> "https://" + text.removePrefix("http://")
            else -> text
        }
    }

    /// 取一次 buvid3 / buvid4，24 小时内复用；失败就放弃本次请求。
    private suspend fun buvidCookie(): String? {
        val at = store.getLong("buvidAt", 0L)
        val cached = store.getString("buvid", null)
        if (cached != null && System.currentTimeMillis() - at < TTL_MS) return cached
        val json = runCatching {
            Net.text(
                "https://api.bilibili.com/x/frontend/finger/spi",
                mapOf("User-Agent" to UA),
                5_000,
            )
        }.getOrNull() ?: return cached
        val data = runCatching { JSONObject(json).optJSONObject("data") }.getOrNull() ?: return cached
        val b3 = data.optString("b_3").takeIf { it.isNotBlank() } ?: return cached
        val b4 = data.optString("b_4").takeIf { it.isNotBlank() }.orEmpty()
        val cookie = "buvid3=$b3; buvid4=$b4"
        store.edit()
            .putLong("buvidAt", System.currentTimeMillis())
            .putString("buvid", cookie)
            .apply()
        return cookie
    }

    /// 落盘用 JSON：影视结果多了年份 / 地区 / 类型 / 简介，原来的分隔符格式装不下。
    /// `v=2` 是格式标记，旧缓存（没有这个字段）会被直接当过期重新拉一次。
    private fun encode(extra: TvMetaExtra): String = JSONObject().apply {
        put("v", 2)
        put("t", extra.title)
        put("y", extra.year ?: 0)
        put("e", extra.episodes)
        put("p", extra.poster.orEmpty())
        put("s", extra.score ?: 0.0)
        put("o", extra.overview)
        put("r", extra.region)
        put("g", JSONArray(extra.genres))
        put("tv", extra.isTV ?: true)
        put("et", JSONObject().apply { extra.episodeTitles.forEach { (k, v) -> put(k.toString(), v) } })
        put("es", JSONObject().apply { extra.episodeStills.forEach { (k, v) -> put(k.toString(), v) } })
    }.toString()

    private fun decode(raw: String): TvMetaExtra? = runCatching {
        val root = JSONObject(raw)
        if (root.optInt("v", 0) != 2) return null
        val title = root.optString("t").trim().takeIf { it.isNotEmpty() } ?: return null
        fun pairs(key: String): Map<Int, String> {
            val obj = root.optJSONObject(key) ?: return emptyMap()
            return buildMap {
                obj.keys().forEach { name ->
                    val number = name.toIntOrNull() ?: return@forEach
                    val text = obj.optString(name)
                    if (text.isNotBlank()) put(number, text)
                }
            }
        }
        TvMetaExtra(
            source = "哔哩哔哩",
            title = title,
            year = root.optInt("y", 0).takeIf { it in 1900..2100 },
            episodes = root.optInt("e", 0),
            poster = root.optString("p").ifBlank { null },
            overview = root.optString("o"),
            genres = buildList {
                val array = root.optJSONArray("g") ?: return@buildList
                for (index in 0 until array.length()) {
                    array.optString(index).takeIf { it.isNotBlank() }?.let(::add)
                }
            },
            region = root.optString("r"),
            score = root.optDouble("s", 0.0).takeIf { it > 0.0 },
            episodeTitles = pairs("et"),
            episodeStills = pairs("es"),
            isTV = root.optBoolean("tv", true),
        )
    }.getOrNull()

    private companion object {
        const val TTL_MS = 24 * 60 * 60 * 1000L
        const val TYPE_BANGUMI = "media_bangumi"
        const val TYPE_FT = "media_ft"
        const val UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
    }
}