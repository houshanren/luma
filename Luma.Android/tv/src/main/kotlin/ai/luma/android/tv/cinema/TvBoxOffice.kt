package ai.luma.android.tv.cinema

import ai.luma.android.core.Net
import ai.luma.android.tv.data.TvPrefs
import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.time.LocalDate
import java.time.temporal.ChronoUnit

/// 一条「正在院线上映」。
///
/// 资源站的「最近上线」不是院线：刚上映的片没人转，站里上传的都是下映很久的。
/// 所以院线看板只认真实上映数据：豆瓣「正在热映」＋ TMDB 的 CN 地区 now_playing。
data class BoxOfficeItem(
    val title: String,
    /// 豆瓣条目 id：详情页核对资料用，比只按片名重新搜准。TMDB 来的条目为空。
    val doubanId: String,
    /// 封面：豆瓣的直接给落地文件 URI（图床没 Referer 回 418，宽卡走 Coil 带不了头），
    /// TMDB 的直接给 URL（图床不校验 Referer，而且 16:9 剧照比竖版海报更适合宽卡）。
    val cover: String,
    /// 上映日期：豆瓣是 `12.04`，TMDB 是 `2026-12-04`。
    val releaseDate: String,
    /// 已上映天数：0 = 今天上映。看板按它倒序，也就是新的在前。
    val days: Int,
    /// 出品年份，卡片的副行要用。
    val year: Int?,
    val rating: Double?,
    /// 评分出处：「豆瓣」或「TMDB」。
    val ratingSource: String = "豆瓣",
)

/// 院线看板数据层：豆瓣 rexxar `movie_showing` ＋ TMDB `movie/now_playing?region=CN`。
///
/// 实测（2026-12-10）：豆瓣 90 条里近 30 天只有 33 部；TMDB CN 四页 70 条，近 30 天 47 部；
/// 两源交集 27，合并去重 54 部——单源凑不到 50，所以两源都拉。
/// 没配 TMDB Key 时只剩豆瓣，窗口放宽到 60 天，否则三行拉不满。
/// 任何一路失败都只是少几条，不抛错、不假造。
class TvBoxOffice(context: Context) {

    private val appContext = context.applicationContext
    private val prefs = TvPrefs(context)
    private val store = context.getSharedPreferences("luma.tv.boxoffice", Context.MODE_PRIVATE)

    suspend fun showing(): List<BoxOfficeItem> = withContext(Dispatchers.IO) {
        // 搜刮总开关关掉时不发请求，和榜单口径一致。
        if (!prefs.scrapeEnabled) return@withContext emptyList()
        val today = LocalDate.now()
        val key = TmdbAuth.normalized(prefs.tmdbKey)
        val window = if (key.isEmpty()) FALLBACK_WINDOW_DAYS else WINDOW_DAYS
        val douban = doubanPages(today)
        val tmdb = if (key.isEmpty()) emptyList() else tmdbPages(key, today)
        val picked = merge(douban, tmdb)
            .filter { it.days in 0..window }
            .sortedBy { it.days }
            .take(MAX)
        prefetchCovers(picked)
    }

    // MARK: 豆瓣

    /// 豆瓣一页最多回 50 条（total 90），所以翻两页。
    private suspend fun doubanPages(today: LocalDate): List<BoxOfficeItem> {
        val out = mutableListOf<BoxOfficeItem>()
        for (start in listOf(0, 50)) {
            val raw = cache("db:$start") ?: fetchDouban(start)?.also { save("db:$start", it) } ?: continue
            out += parseDouban(raw, today)
        }
        return out.distinctBy { normalize(it.title) }
    }

    private suspend fun fetchDouban(start: Int): String? = runCatching {
        withTimeoutOrNull(8_000) {
            Net.text(
                "https://m.douban.com/rexxar/api/v2/subject_collection/movie_showing/items" +
                    "?start=$start&count=50&for_mobile=1",
                mapOf(
                    "Accept" to "application/json, text/plain, */*",
                    "Referer" to "https://m.douban.com/subject_collection/movie_showing/",
                    "User-Agent" to UA,
                ),
            )
        }
    }.getOrNull()

    private fun parseDouban(text: String, today: LocalDate): List<BoxOfficeItem> = runCatching {
        val items = JSONObject(text).optJSONArray("subject_collection_items")
            ?: return@runCatching emptyList()
        buildList {
            for (index in 0 until items.length()) {
                val obj = items.optJSONObject(index) ?: continue
                val title = obj.optString("title").trim()
                if (title.isEmpty()) continue
                val releaseDate = obj.optString("release_date").trim()
                val days = daysSince(releaseDate, today) ?: continue
                add(
                    BoxOfficeItem(
                        title = title,
                        doubanId = obj.optString("id"),
                        cover = obj.optJSONObject("cover")?.optString("url").orEmpty(),
                        releaseDate = releaseDate,
                        days = days,
                        year = obj.optString("year").toIntOrNull(),
                        rating = obj.optJSONObject("rating")?.optDouble("value", 0.0)
                            ?.takeIf { it > 0.0 },
                    ),
                )
            }
        }
    }.getOrDefault(emptyList())

    // MARK: TMDB

    /// TMDB 的 now_playing 只有 20 条一页，实测 CN 有 4 页；超过窗口的条目解析时就被丢掉。
    private suspend fun tmdbPages(key: String, today: LocalDate): List<BoxOfficeItem> = coroutineScope {
        (1..TMDB_PAGES).map { page ->
            async {
                val raw = cache("tmdb:$page")
                    ?: fetchTmdb(page, key)?.also { save("tmdb:$page", it) }
                    ?: return@async emptyList<BoxOfficeItem>()
                parseTmdb(raw, today)
            }
        }.awaitAll().flatten()
    }

    private suspend fun fetchTmdb(page: Int, key: String): String? = runCatching {
        withTimeoutOrNull(8_000) {
            val url = TmdbAuth.withKey(
                "https://api.tmdb.org/3/movie/now_playing?region=CN&language=zh-CN&page=$page",
                key,
            )
            Net.text(url, TmdbAuth.headers(key))
        }
    }.getOrNull()

    private fun parseTmdb(text: String, today: LocalDate): List<BoxOfficeItem> = runCatching {
        val results = JSONObject(text).optJSONArray("results") ?: return@runCatching emptyList()
        buildList {
            for (index in 0 until results.length()) {
                val obj = results.optJSONObject(index) ?: continue
                val title = obj.optString("title").trim()
                    .ifBlank { obj.optString("original_title").trim() }
                if (title.isEmpty()) continue
                val date = obj.optString("release_date").trim()
                val days = daysSinceIso(date, today) ?: continue
                val backdrop = obj.optString("backdrop_path").takeIf { it.isNotBlank() }
                val poster = obj.optString("poster_path").takeIf { it.isNotBlank() }
                add(
                    BoxOfficeItem(
                        title = title,
                        doubanId = "",
                        cover = when {
                            backdrop != null -> "https://image.tmdb.org/t/p/w780$backdrop"
                            poster != null -> "https://image.tmdb.org/t/p/w500$poster"
                            else -> ""
                        },
                        releaseDate = date,
                        days = days,
                        year = date.take(4).toIntOrNull(),
                        rating = obj.optDouble("vote_average", 0.0).takeIf { it > 0.0 },
                        ratingSource = "TMDB",
                    ),
                )
            }
        }
    }.getOrDefault(emptyList())

    // MARK: 合并

    /// 双源合并：豆瓣优先（中文片名、豆瓣评分、条目 id 都更全），
    /// 但封面优先用 TMDB 的 16:9 剧照——宽卡把竖版海报裁成 16:9 会切掉半张脸。
    private fun merge(douban: List<BoxOfficeItem>, tmdb: List<BoxOfficeItem>): List<BoxOfficeItem> {
        val wide = tmdb.associate { normalize(it.title) to it.cover }
        val out = douban.map { item ->
            val still = wide[normalize(item.title)].orEmpty()
            when {
                still.startsWith("https://image.tmdb.org") -> item.copy(cover = still)
                item.cover.isNotBlank() -> item
                else -> item.copy(cover = still)
            }
        }.toMutableList()
        val known = out.mapTo(HashSet()) { normalize(it.title) }
        tmdb.forEach { if (known.add(normalize(it.title))) out += it }
        return out
    }

    private fun normalize(title: String): String =
        title.lowercase()
            .replace(Regex("""[\s·:：,，.。\-—_()（）\[\]【】!！?？'"/、|+&…]"""), "")

    // MARK: 封面

    /// 豆瓣封面必须带 Referer 落盘（宽卡走 Coil 带不了头）；TMDB 直连，不用预取。
    /// 50 张一次全下会把这一行拖到十几秒，所以限并发 8。
    private suspend fun prefetchCovers(items: List<BoxOfficeItem>): List<BoxOfficeItem> = coroutineScope {
        val gate = Semaphore(8)
        items.map { item ->
            async {
                if (!item.cover.contains("doubanio")) return@async item
                val file = gate.withPermit { TvChartImage.cached(appContext, item.cover) }
                    ?: return@async item
                item.copy(cover = "file://" + file.absolutePath)
            }
        }.awaitAll()
    }

    // MARK: 日期

    /// `12.04` → 距今天数。豆瓣只给月日：今天已是 1 月而上映日期写 12 月时，往前退一年。
    private fun daysSince(monthDay: String, today: LocalDate): Int? {
        val parts = monthDay.split('.')
        if (parts.size != 2) return null
        val month = parts[0].toIntOrNull() ?: return null
        val day = parts[1].toIntOrNull() ?: return null
        val candidate = runCatching { LocalDate.of(today.year, month, day) }.getOrNull() ?: return null
        val date = if (candidate.isAfter(today)) candidate.minusYears(1) else candidate
        return ChronoUnit.DAYS.between(date, today).toInt()
    }

    /// `2026-12-04` → 距今天数；未来档期（TMDB 会带几天后的）返回负数，由窗口过滤掉。
    private fun daysSinceIso(iso: String, today: LocalDate): Int? {
        if (iso.length < 10) return null
        val date = runCatching { LocalDate.parse(iso.take(10)) }.getOrNull() ?: return null
        return ChronoUnit.DAYS.between(date, today).toInt()
    }

    // MARK: 缓存

    /// 院线按天在变，缓存不用久：3 小时够挡掉切 tab 的重复请求。
    private fun cache(key: String): String? {
        val at = store.getLong("$key.at", 0L)
        if (System.currentTimeMillis() - at > 3 * 3_600_000L) return null
        return store.getString("$key.json", null)
    }

    private fun save(key: String, json: String) {
        store.edit()
            .putString("$key.json", json)
            .putLong("$key.at", System.currentTimeMillis())
            .apply()
    }

    private companion object {
        /// 看板总量：豆瓣 33 ＋ TMDB 47 去重后实测 54，取前 50。
        const val MAX = 50
        /// 正常窗口：刚上映、还没下映。
        const val WINDOW_DAYS = 30
        /// 没配 TMDB Key 时只有豆瓣 33 部，放宽到两个月才够三行。
        const val FALLBACK_WINDOW_DAYS = 60
        const val TMDB_PAGES = 4
        const val UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) " +
            "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    }
}