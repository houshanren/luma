package ai.luma.android.tv.cinema

import ai.luma.android.core.Net
import ai.luma.android.tv.data.TvPrefs
import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.util.Locale

/// 榜单条目：只留电视上真要画的那几项（名次、片名、年份/地区、海报、评分）。
data class CinemaChartItem(
    val rank: Int,
    val title: String,
    val meta: String,
    val cover: String,
    val rating: Double?,
    /// 混合榜单里标出这条来自哪个源（豆瓣 / TMDB / B站 / 本机）。
    val badge: String = "",
    /// 剧集 / 电影：榜单本身知道（豆瓣 tv_* 榜、B站番剧榜），
    /// 点进去补 TMDB / 豆瓣资料时用它选接口，别拿电影接口去搜剧。
    val isTV: Boolean = false,
)

/// 一个榜。豆瓣 / TMDB / 本机三种来源都用它表示，
/// `source` 是给用户看的出处（「豆瓣」「TMDB」「本机可播」）。
data class CinemaChart(
    val id: String,
    val title: String,
    val source: String,
    val items: List<CinemaChartItem>,
)

/// 榜单数据层：豆瓣 rexxar 榜单 + TMDB 榜 + 本机兜底。
///
/// 国内网络下豆瓣 / TMDB 经常整段不通，所以任何一路失败都只是跳过，不抛错；
/// 全空时由 `localCharts()` 拿已经聚合好的片单现算一个，榜位永远不空——
/// 用户看到的差异只是「出处」从豆瓣变成「本机可播」。
class TvCinemaCharts(context: Context) {

    private val prefs = TvPrefs(context)
    private val store = context.getSharedPreferences("luma.tv.charts", Context.MODE_PRIVATE)
    private val bilibili = TvBilibili(context)

    /// 一条豆瓣榜单：`collection` 是 rexxar 的榜单 id，`fallback` 是拉不到时的本机标题。
    private data class Spec(val id: String, val title: String, val collection: String)

    private val specs: Map<CinemaChannel, List<Spec>> = mapOf(
        CinemaChannel.Recommend to listOf(
            Spec("weekly", "本周口碑", "movie_weekly_best"),
            Spec("top250", "豆瓣电影 Top250", "movie_top250"),
            Spec("tvhot", "剧集热榜", "tv_real_time_hotest"),
            Spec("variety", "综艺热榜", "tv_variety_show"),
        ),
        CinemaChannel.Movie to listOf(
            Spec("top250", "豆瓣电影 Top250", "movie_top250"),
            Spec("moviehot", "实时热门电影", "movie_real_time_hotest"),
            Spec("weekly", "本周口碑", "movie_weekly_best"),
        ),
        CinemaChannel.Series to listOf(
            Spec("tvhot", "剧集热榜", "tv_real_time_hotest"),
            Spec("variety", "综艺热榜", "tv_variety_show"),
        ),
        CinemaChannel.Variety to listOf(
            Spec("variety", "综艺热榜", "tv_variety_show"),
        ),
        CinemaChannel.Anime to listOf(
            Spec("tvhot", "剧集热榜", "tv_real_time_hotest"),
        ),
    )

    /// 当前栏目能拿到的全部榜单：豆瓣优先，其次 TMDB，最后本机兜底。
    suspend fun charts(channel: CinemaChannel, cards: List<CinemaCard>): List<CinemaChart> =
        withContext(Dispatchers.IO) {
            // 搜刮总开关关掉时只留本机榜：不再发豆瓣 / TMDB 请求。
            if (!prefs.scrapeEnabled) return@withContext localCharts(channel, cards)
            val out = mutableListOf<CinemaChart>()
            // 番剧 / 短剧专区：先用对应的外部榜，保证栏目标题下第一眼就是它。
            if (channel == CinemaChannel.Anime) bilibili.rank()?.let { out += it }
            if (channel == CinemaChannel.Short) fetchDoubanShort()?.let { out += it }
            for (spec in specs[channel].orEmpty()) {
                fetchDouban(spec).let { if (it != null) out += it }
            }
            // TMDB 要用户配了 Key 才有，没配直接跳过。
            fetchTmdb(channel)?.let { out += it }
            // 多源混合榜：推荐页放第一，其它栏目插在专属榜之后。
            mixCharts(out)?.let { mixed ->
                out.add(if (channel == CinemaChannel.Recommend) 0 else minOf(1, out.size), mixed)
            }
            out + localCharts(channel, cards)
        }

    // MARK: 豆瓣

    /// 豆瓣榜单：Top250 要整份（250 条），其余热榜 30 条就够——
    /// 榜单行只摆 10 条，剩下的都在「查看全部」那一页，所以要按页把榜单拉全。
    private suspend fun fetchDouban(spec: Spec): CinemaChart? {
        val want = if (spec.collection.endsWith("top250")) 250 else 30
        val pageSize = 50
        val items = ArrayList<CinemaChartItem>(want)
        var start = 0
        while (start < want) {
            val key = "douban:${spec.id}:$start"
            var text = cache(key)
            if (text == null) {
                val url = "https://m.douban.com/rexxar/api/v2/subject_collection/${spec.collection}/items" +
                    "?start=$start&count=$pageSize&for_mobile=1"
                text = runCatching {
                    withTimeoutOrNull(7_000) {
                        Net.text(
                            url,
                            mapOf(
                                "Accept" to "application/json, text/plain, */*",
                                "Referer" to "https://m.douban.com/subject_collection/${spec.collection}/",
                                "User-Agent" to UA,
                            ),
                        )
                    }
                }.getOrNull() ?: break
                save(key, text)
            }
            val part = parseDouban(spec, text) ?: break
            val got = part.items
            if (got.isEmpty()) break
            items += got
            // 这一页没满就说明榜单到底了，不用再翻。
            if (got.size < pageSize) break
            start += pageSize
        }
        if (items.isEmpty()) return null
        // 跨页边界可能重复，按名次排好再去掉同名。
        val ordered = items.distinctBy { it.title }.sortedBy { it.rank }.take(want)
        return CinemaChart(spec.id, spec.title, "豆瓣", ordered)
    }

    private fun parseDouban(spec: Spec, text: String): CinemaChart? = runCatching {
        val items = JSONObject(text).optJSONArray("subject_collection_items") ?: return@runCatching null
        val list = (0 until items.length()).mapNotNull { index ->
            val obj = items.optJSONObject(index) ?: return@mapNotNull null
            val title = obj.optString("title").trim()
            if (title.isEmpty()) return@mapNotNull null
            CinemaChartItem(
                rank = obj.optInt("rank", index + 1).takeIf { it > 0 } ?: (index + 1),
                title = title,
                // 豆瓣只给「1994 / 美国 / 剧情 犯罪 / 导演 / 主演」，电视上留前两段就够认人。
                meta = obj.optString("card_subtitle").split('/')
                    .map { it.trim() }.filter { it.isNotEmpty() }
                    .take(2).joinToString(" · "),
                cover = coverOf(obj),
                rating = obj.optJSONObject("rating")?.optDouble("value", 0.0)?.takeIf { it > 0.0 },
                isTV = spec.collection.startsWith("tv"),
            )
        }
        if (list.isEmpty()) null else CinemaChart(spec.id, spec.title, "豆瓣", list)
    }.getOrNull()

    /// 榜单条目里海报字段有三种写法（Top250 用 `cover_url`，热榜用 `cover.large`，有的只给 `pic`）。
    private fun coverOf(obj: JSONObject): String {
        obj.optString("cover_url").takeIf { it.isNotBlank() }?.let { return it }
        obj.optJSONObject("cover")?.optString("large")?.takeIf { it.isNotBlank() }?.let { return it }
        obj.optJSONObject("pic")?.optString("large")?.takeIf { it.isNotBlank() }?.let { return it }
        return ""
    }

    // MARK: 短剧榜 / 混合榜

    /// 豆瓣官方「微短剧」榜：先按关键词找到榜单 id，再拉条目。
    /// 榜单 id 会随年份变化，所以不硬编码。
    private suspend fun fetchDoubanShort(): CinemaChart? {
        cache("short-items")?.let { raw ->
            return parseShort(raw)?.takeIf { it.items.isNotEmpty() }
        }
        val query = URLEncoder.encode("微短剧", "UTF-8")
        val searchText = runCatching {
            withTimeoutOrNull(7_000) {
                Net.text(
                    "https://m.douban.com/rexxar/api/v2/search/subjects?q=$query&count=10",
                    mapOf(
                        "Accept" to "application/json, text/plain, */*",
                        "Referer" to "https://m.douban.com/search/?query=$query",
                        "User-Agent" to UA,
                    ),
                )
            }
        }.getOrNull() ?: return null
        val id = findShortChartId(searchText) ?: return null
        val text = runCatching {
            withTimeoutOrNull(7_000) {
                Net.text(
                    "https://m.douban.com/rexxar/api/v2/subject_collection/$id/items" +
                        "?start=0&count=20&for_mobile=1",
                    mapOf(
                        "Accept" to "application/json, text/plain, */*",
                        "Referer" to "https://m.douban.com/subject_collection/$id/",
                        "User-Agent" to UA,
                    ),
                )
            }
        }.getOrNull() ?: return null
        val chart = parseShort(text) ?: return null
        if (chart.items.isEmpty()) return null
        save("short-items", text)
        return chart
    }

    private fun findShortChartId(text: String): String? = runCatching {
        val items = JSONObject(text).optJSONObject("subjects")?.optJSONArray("items")
            ?: return@runCatching null
        for (index in 0 until items.length()) {
            val item = items.optJSONObject(index) ?: continue
            if (item.optString("target_type") != "chart") continue
            val target = item.optJSONObject("target") ?: continue
            if (!target.optString("title").contains("微短剧")) continue
            return@runCatching target.optString("id").takeIf { it.isNotBlank() }
        }
        null
    }.getOrNull()

    private fun parseShort(text: String): CinemaChart? = runCatching {
        val items = JSONObject(text).optJSONArray("subject_collection_items")
            ?: return@runCatching null
        val list = buildList {
            for (index in 0 until items.length()) {
                val obj = items.optJSONObject(index) ?: continue
                val title = obj.optString("title").trim()
                if (title.isEmpty()) continue
                add(
                    CinemaChartItem(
                        rank = obj.optInt("rank", index + 1).takeIf { it > 0 } ?: (index + 1),
                        title = title,
                        meta = obj.optString("card_subtitle").split('/')
                            .map { it.trim() }.filter { it.isNotEmpty() }
                            .take(2).joinToString(" · "),
                        cover = obj.optString("cover_url").takeIf { it.isNotBlank() }
                            ?: obj.optJSONObject("pic")?.optString("large").orEmpty(),
                        rating = obj.optJSONObject("rating")?.optDouble("value", 0.0)
                            ?.takeIf { it > 0.0 },
                        badge = "豆瓣",
                        isTV = true,
                    ),
                )
            }
        }
        if (list.isEmpty()) null else CinemaChart("douban-short", "豆瓣微短剧榜", "豆瓣", list)
    }.getOrNull()

    /// 多源混合：每条榜轮转取前几名，同名只留一条；每张卡标出来源。
    private fun mixCharts(charts: List<CinemaChart>): CinemaChart? {
        val sources = charts.filter { it.items.isNotEmpty() }
        if (sources.size < 2) return null
        // 只有一个来源时不叫「混合」，直接用原榜更清楚。
        if (sources.map { shortSource(it.source) }.distinct().size < 2) return null
        val seen = mutableSetOf<String>()
        val items = mutableListOf<CinemaChartItem>()
        for (round in 0 until 4) {
            for (chart in sources) {
                val item = chart.items.getOrNull(round) ?: continue
                val key = TvTitleMatch.clean(item.title)
                if (key.isBlank() || !seen.add(key)) continue
                items += item.copy(
                    rank = items.size + 1,
                    badge = item.badge.ifBlank { shortSource(chart.source) },
                )
                if (items.size >= 10) break
            }
            if (items.size >= 10) break
        }
        if (items.size < 5) return null
        return CinemaChart("mixed", "全网热榜", "多源", items)
    }

    private fun shortSource(source: String): String = when {
        source.contains("哔哩") -> "B站"
        source.contains("豆瓣") -> "豆瓣"
        source.contains("TMDB") -> "TMDB"
        source.contains("本机") -> "本机"
        else -> source
    }

    // MARK: TMDB

    private suspend fun fetchTmdb(channel: CinemaChannel): CinemaChart? {
        val key = TmdbAuth.normalized(prefs.tmdbKey)
        if (key.isEmpty()) return null
        val (id, title, path) = when (channel) {
            CinemaChannel.Series -> Triple("tmdb-tv", "本周热门剧集", "trending/tv/week")
            CinemaChannel.Movie -> Triple("tmdb-movie", "本周热门电影", "trending/movie/week")
            CinemaChannel.Recommend -> Triple("tmdb-movie", "本周热门电影", "trending/movie/week")
            else -> return null
        }
        val cacheKey = "tmdb:$id"
        cache(cacheKey)?.let { cached -> parseTmdb(id, title, cached)?.takeIf { it.items.isNotEmpty() }?.let { return it } }
        val url = TmdbAuth.withKey(
            "https://api.tmdb.org/3/$path?language=${prefs.tmdbLanguage}",
            key,
        )
        val text = runCatching {
            withTimeoutOrNull(7_000) { Net.text(url, TmdbAuth.headers(key)) }
        }.getOrNull() ?: return null
        val chart = parseTmdb(id, title, text) ?: return null
        if (chart.items.isEmpty()) return null
        save(cacheKey, text)
        return chart
    }

    private fun parseTmdb(id: String, title: String, text: String): CinemaChart? = runCatching {
        val results = JSONObject(text).optJSONArray("results") ?: return@runCatching null
        val list = (0 until results.length()).take(20).mapNotNull { index ->
            val obj = results.optJSONObject(index) ?: return@mapNotNull null
            val name = (obj.optString("title").ifBlank { obj.optString("name") }).trim()
            if (name.isEmpty()) return@mapNotNull null
            val date = obj.optString("release_date").ifBlank { obj.optString("first_air_date") }
            CinemaChartItem(
                rank = index + 1,
                title = name,
                meta = date.take(4).takeIf { it.length == 4 }.orEmpty(),
                cover = obj.optString("poster_path").takeIf { it.isNotBlank() }
                    ?.let { "https://image.tmdb.org/t/p/w342$it" }.orEmpty(),
                rating = obj.optDouble("vote_average", 0.0).takeIf { it > 0.0 },
                isTV = id == "tmdb-tv",
            )
        }
        if (list.isEmpty()) null else CinemaChart(id, title, "TMDB", list)
    }.getOrNull()

    // MARK: 本机兜底

    /// 本机榜：全部由已经聚合好的片单算，不联网，所以永远有内容。
    /// 「能播」这件事只有本机能保证——豆瓣榜点进去还要再查一次片库。
    private fun localCharts(channel: CinemaChannel, cards: List<CinemaCard>): List<CinemaChart> {
        if (cards.isEmpty()) return emptyList()
        val out = mutableListOf<CinemaChart>()
        val hot = cards.sortedByDescending { it.score }.take(10)
        out += CinemaChart("local-hot", "本机热度榜", "本机可播", hot.mapIndexed { index, card -> item(index, card) })
        val rated = cards.filter { (it.rating ?: 0.0) >= 7.0 }
            .sortedByDescending { it.rating ?: 0.0 }.take(10)
        if (rated.size >= 5) {
            out += CinemaChart("local-rated", "本机口碑榜", "本机可播", rated.mapIndexed { index, card -> item(index, card) })
        }
        if (channel == CinemaChannel.Movie || channel == CinemaChannel.Series) {
            val multi = cards.filter { it.sourceCount >= 2 }.sortedByDescending { it.score }.take(10)
            if (multi.size >= 5) {
                out += CinemaChart("local-multi", "多源都能播", "本机可播", multi.mapIndexed { index, card -> item(index, card) })
            }
        }
        return out
    }

    private fun item(index: Int, card: CinemaCard) = CinemaChartItem(
        rank = index + 1,
        title = card.title,
        meta = card.metaLine,
        cover = card.cover,
        rating = card.rating,
        // 分类树已经标了类型就以它为准；只有类型不明时才看集数。
        isTV = card.kind == CinemaKind.Series ||
            (card.kind == CinemaKind.Unknown && (card.episodeCount ?: 0) > 1),
    )

    // MARK: 缓存

    /// 榜单一天里不会大变：缓存 6 小时，切 tab / 重启都不用重新撞豆瓣。
    private fun cache(key: String): String? {
        val at = store.getLong("$key.at", 0L)
        if (System.currentTimeMillis() - at > 6 * 3_600_000L) return null
        return store.getString("$key.json", null)
    }

    private fun save(key: String, json: String) {
        store.edit().putString("$key.json", json).putLong("$key.at", System.currentTimeMillis()).apply()
    }

    private companion object {
        const val UA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) " +
            "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    }
}

/// 榜单封面：豆瓣图床会拦「没有 Referer」的请求（实测直接回 418），
/// 而 Coil 的默认请求带不了自定义头，所以这里先用带 Referer 的请求把图落到缓存目录，
/// 界面再让 Coil 读本地文件。TMDB 的图床不需要 Referer，直连即可。
object TvChartImage {

    /// 与 Coil 图片缓存分开预算，豆瓣图拿总预算的 1/4（默认 4GB → 1GB），能放几千张图。
    private const val STALE_MS = 30L * 24 * 60 * 60 * 1000
    /// 目录扫描最多 6 小时一次：几千个文件逐个 stat 不能每次下发图都做。
    private var lastPruneAt = 0L

    /// 落到 noBackupFilesDir：系统清缓存不会动，卸载才消失。
    fun directory(context: Context): java.io.File =
        java.io.File(context.noBackupFilesDir, "chart-covers").apply { mkdirs() }

    fun sizeBytes(context: Context): Long = dirBytes(directory(context))

    fun clear(context: Context) {
        runCatching { directory(context).listFiles()?.forEach { it.deleteRecursively() } }
    }

    fun cached(context: Context, url: String): java.io.File? {
        if (url.isBlank()) return null
        val dir = directory(context)
        val file = java.io.File(dir, "${url.hashCode().toUInt().toString(16)}.img")
        if (file.length() > 1024) {
            file.setLastModified(System.currentTimeMillis())
            return file
        }
        val headers = if (url.contains("doubanio")) {
            mapOf(
                "Referer" to "https://m.douban.com/",
                "User-Agent" to DoubanUA,
                // 豆瓣图床对 Accept 挑剔：给图片类型，比 */* 稳。
                "Accept" to "image/avif,image/webp,image/apng,image/*,*/*;q=0.8",
            )
        } else {
            emptyMap()
        }
        // 本机没有：先听 NAS 冷归档，命中就不再走公网。
        val archived = TvNasArchive.read(context, url)
        if (archived != null && archived.size >= 1024) {
            val written = runCatching { file.writeBytes(archived); file }.getOrNull()
            if (written != null) {
                prune(dir, context)
                return written
            }
        }
        val bytes = fetch(url, headers) ?: return null
        if (bytes.size < 1024) return null
        // 后台归档到 NAS；本机仍先写，界面不等 NAS。
        TvNasArchive.archiveAsync(context, url, bytes)
        val written = runCatching { file.writeBytes(bytes); file }.getOrNull()
        prune(dir, context)
        return written
    }

    private fun dirBytes(file: java.io.File): Long =
        if (!file.isDirectory) file.length() else file.listFiles()?.sumOf { dirBytes(it) } ?: 0L

    /// 豆瓣图床按 IP 限流：一页详情会同时要十几张头像 / 剧照，全放出去会被判成爬虫
    /// （实测直接回 418），结果一张都拿不到。这里限 3 路并发，失败再给一次机会。
    private val netGate = java.util.concurrent.Semaphore(3)
    private var loggedFailures = 0

    private fun fetch(url: String, headers: Map<String, String>): ByteArray? {
        repeat(2) { attempt ->
            netGate.acquire()
            val outcome = try {
                runCatching { Net.bytes(url, headers, 12_000) }
            } finally {
                netGate.release()
            }
            val bytes = outcome.getOrNull()
            if (bytes != null && bytes.size >= 1024) return bytes
            if (attempt == 0) {
                // 让出一下再试：多半是瞬时限流，隔 250ms 往往就通了。
                runCatching { Thread.sleep(250) }
            } else {
                noteFailure(url, outcome.exceptionOrNull(), bytes?.size ?: 0)
            }
        }
        return null
    }

    /// 图片拉不下来时记一条：头像不出图是最难自己看出来的问题，留个现场。
    private fun noteFailure(url: String, error: Throwable?, size: Int) {
        if (loggedFailures >= 20) return
        loggedFailures += 1
        val reason = error?.message?.takeIf { it.isNotBlank() }
            ?: if (size > 0) "只回了 $size 字节" else "空响应"
        ai.luma.android.tv.data.TvDiag.add("图片", "下载失败（$reason）：${url.take(110)}")
    }

    /// 先清 30 天没读过的，再按最后访问时间从旧到新删到预算以内。
    private fun prune(dir: java.io.File, context: Context) {
        val now = System.currentTimeMillis()
        if (now - lastPruneAt < 6 * 60 * 60 * 1000) return
        lastPruneAt = now
        val budget = ai.luma.android.tv.cinema.TvImageStore.chartMaxBytes(context)
        val files = runCatching { dir.listFiles()?.filter { it.isFile } }.getOrNull() ?: return
        var total = 0L
        val alive = ArrayList<java.io.File>(files.size)
        files.forEach { file ->
            val at = file.lastModified()
            if (now - at > STALE_MS) {
                runCatching { file.delete() }
            } else {
                total += file.length()
                alive += file
            }
        }
        if (total <= budget) return
        alive.sortedBy { it.lastModified() }.forEach { file ->
            if (total <= budget) return@forEach
            total -= file.length()
            runCatching { file.delete() }
        }
    }

    private const val DoubanUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
}