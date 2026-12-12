package ai.luma.android.tv.cinema

import ai.luma.android.core.Net
import ai.luma.android.tv.data.TvPrefs
import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder

/// TMDB 的 network 名基本是英文台名（Tencent Video / Mango TV），hero 上要中文。
/// 只做常见平台的精确映射；表里没有的原样返回，不猜、不做模糊匹配。
private val TV_NETWORK_CN = mapOf(
    "Tencent Video" to "腾讯视频",
    "Mango TV" to "芒果TV",
    "iQIYI" to "爱奇艺",
    "Youku" to "优酷",
    "Bilibili" to "哔哩哔哩",
    "CCTV" to "央视",
    "Hunan TV" to "湖南卫视",
    "Zhejiang Television" to "浙江卫视",
    "Jiangsu TV" to "江苏卫视",
    "Dragon TV" to "东方卫视",
    "Beijing TV" to "北京卫视",
    "Anhui TV" to "安徽卫视",
    "Guangdong TV" to "广东卫视",
    "Shenzhen TV" to "深圳卫视",
    "Shandong TV" to "山东卫视",
    "Tianjin TV" to "天津卫视",
)

internal fun tvNetworkName(name: String): String = TV_NETWORK_CN[name] ?: name

/// TMDB 人物资料的最小客户端：只做「按姓名找头像 + 找作品」。
/// Key 在「我的 → 搜刮」里配；没配就返回空，界面用首字母圆片兜底，不阻塞详情页。
class TvTmdbPeople(context: Context) {

    data class Work(
        val title: String,
        val year: Int?,
        val poster: String?,
        val kind: String,
        val rating: Double?,
    )

    /// 「重新匹配」用：连同这部剧的分集资料一起作废。
    /// 只清标题缓存不够 —— 季资料按 TMDB id 存 7 天，换了匹配对象也照样会命中旧的那份。
    fun clearSeasonCache(tmdbId: Int) {
        if (tmdbId <= 0) return
        val prefix = "season:$tmdbId:"
        val editor = store.edit()
        store.all.keys.filter { it.startsWith(prefix) }.forEach { editor.remove(it) }
        editor.apply()
    }

    /// 「重新匹配」用：清掉这部片的标题缓存与负缓存，下一次进来会真的重新搜。
    fun clearMatch(title: String) {
        val needle = TvTitleMatch.clean(title)
        if (needle.isEmpty()) return
        val editor = store.edit()
        store.all.keys
            .filter { it.startsWith("titleAt:") || it.startsWith("missAt:") }
            .filter { it.contains(needle) }
            .forEach { key ->
                editor.remove(key)
                if (key.startsWith("titleAt:")) {
                    editor.remove(key.removePrefix("titleAt:"))
                } else {
                    editor.remove(key.removePrefix("missAt:"))
                }
            }
        editor.apply()
    }

    /// 详情页补充：横版剧照 / 简介 / 评分人数 / 类型 / 片长 / 预告片 / 主演。
    data class TitleInfo(
        val originalTitle: String = "",
        val backdrop: String? = null,
        val poster: String? = null,
        val overview: String = "",
        val score: Double? = null,
        val votes: Int? = null,
        val genres: List<String> = emptyList(),
        val runtime: Int? = null,
        val trailer: String? = null,
        val cast: List<Credit> = emptyList(),
        /// 导演 / 编剧：`credits.crew` 里带职务的那部分，比源站只有一串名字更好用。
        val crew: List<Credit> = emptyList(),
        val year: Int? = null,
        /// TMDB 的 tv / movie id 与默认季号：单集剧照和单集简介要用。
        val tmdbId: Int = 0,
        val defaultSeason: Int = 1,
        /// 电影才有：同系列（collection）的 id 与名称，用来做「同系列」栏。
        val isTV: Boolean = false,
        val collectionId: Int = 0,
        val collectionName: String = "",
        /// 集数校验与「季分割」判断要用：整部总集数、原始语言、各季季号。
        val totalEpisodes: Int = 0,
        val originalLanguage: String = "",
        val seasons: List<Int> = emptyList(),
        /// 播出平台（TMDB `networks`）：国产剧常见 Mango TV / Tencent Video，入库前先映射成中文。
        val networks: List<String> = emptyList(),
        /// 头图轮播：TMDB 的多张横版图（最多 6 张）。
        val backdrops: List<String> = emptyList(),
        /// 标题字（透明 PNG）：优先中文，其次英文，最后无字。没有就用文字标题。
        val logo: String? = null,
    )

    /// 单集资料：源站不提供，就用 TMDB 的 still_path / name / overview 补齐。
    data class EpisodeInfo(
        val name: String = "",
        val overview: String = "",
        val still: String? = null,
    )

    /// 演职人员：`credits.cast` 里本来就带头像，一次请求就能拿到全部，不必再逐人搜索。
    data class Credit(
        val name: String,
        val role: String = "",
        val profile: String? = null,
    )

    private val prefs = TvPrefs(context)
    private val store = context.getSharedPreferences("luma.tv.tmdb.people", Context.MODE_PRIVATE)
    // 一次会话内不再重复问：同一个人名在详情页和作品页都要用。
    private val lookups = mutableMapOf<String, Pair<Int, String?>?>()

    suspend fun photo(name: String): String? = withContext(Dispatchers.IO) {
        lookup(name)?.second
    }

    /// 按标题找片：多路召回（清洗名 / 去季号 / 副标题）+ 候选打分 + 集数校验。
    /// 集数对不上就换下一个候选，宁可没有资料，也不串到另一部片。
    ///
    /// `strictType`：调用方已经从源站分类树确认了电影 / 剧集。此时不再去另一种接口兜底——
    /// 同名电影版和剧版是两个条目，兜底只会把另一部的海报和简介贴过来。
    suspend fun title(
        name: String,
        year: Int?,
        preferTv: Boolean,
        episodeCount: Int = 0,
        strictType: Boolean = false,
        /// 用户点了「重新匹配」：正 / 负缓存都跳过，真的再搜一次。
        /// 不然刚修好的匹配规则要先等 10 分钟的失败缓存过期才生效。
        force: Boolean = false,
    ): TitleInfo? = withContext(Dispatchers.IO) {
        val raw = name.trim()
        if (raw.isEmpty()) return@withContext null
        val key = TmdbAuth.normalized(prefs.tmdbKey)
        if (key.isEmpty()) return@withContext null
        val query = TvTitleMatch.clean(raw)
        if (query.isEmpty()) return@withContext null
        val season = TvTitleMatch.seasonOf(raw)
        // 「同名 + 这一季确实存在」时，集数对不上也认：综艺源站常把正片 / 会员版各算一条，
        // 9 集的一季在源站会变成 18 条，这不该判成另一部片。
        fun trusted(obj: JSONObject, info: TitleInfo): Boolean {
            val name = obj.optString("name").ifBlank { obj.optString("title") }
            if (!TvTitleMatch.sameBaseTitle(name, raw)) return false
            val candidateYear = obj.optString("first_air_date").ifBlank {
                obj.optString("release_date")
            }.take(4).toIntOrNull()
            if (year != null && (candidateYear == null || kotlin.math.abs(candidateYear - year) > 1)) {
                return false
            }
            return season == null || info.seasons.isEmpty() || season in info.seasons
        }
        val cacheKey = "title3:${if (preferTv) "tv" else "movie"}:$query:${year ?: 0}"
        val cacheAt = store.getLong("titleAt:$cacheKey", 0L)
        if (!force && cacheAt > 0 && System.currentTimeMillis() - cacheAt < FIELD_TTL_MS) {
            store.getString(cacheKey, null)?.let { cached ->
                val obj = runCatching { JSONObject(cached) }.getOrNull() ?: return@let
                val cachedIsTV = obj.optBoolean("_luma_is_tv", preferTv)
                // 旧缓存可能是兜底搜到的另一类，严格模式下不能沿用。
                if (strictType && cachedIsTV != preferTv) return@let
                val info = runCatching { parseTitle(obj, isTV = cachedIsTV, preferredSeason = season) }.getOrNull() ?: return@let
                if (TvEpisodeCheck.ok(episodeCount, info.totalEpisodes, season, trusted(obj, info))) {
                    return@withContext info
                }
            }
        }
        // 10 分钟内同一部片不再重复等超时；过了窗口再给一次机会。
        val missAt = store.getLong("missAt:$cacheKey", 0L)
        if (!force && missAt > 0 && System.currentTimeMillis() - missAt < MISS_TTL_MS) return@withContext null

        var searchBudget = 6
        suspend fun search(q: String, type: String, withYear: Boolean): List<Scored> {
            if (searchBudget <= 0) return emptyList()
            searchBudget--
            val yearParam = if (withYear && year != null) {
                if (type == "tv") "&first_air_date_year=$year" else "&year=$year"
            } else {
                ""
            }
            val url = TmdbAuth.withKey(
                "https://api.tmdb.org/3/search/$type" +
                    "?language=${language()}&include_adult=false" +
                    "&query=${URLEncoder.encode(q, "UTF-8")}$yearParam",
                key,
            )
            val json = runCatching { Net.text(url, TmdbAuth.headers(key), 6_000) }.getOrNull()
                ?: return emptyList()
            val results = runCatching { JSONObject(json).optJSONArray("results") }.getOrNull()
                ?: return emptyList()
            return rank(results, raw, year, typeIsTV = type == "tv", wantTV = preferTv)
        }

        val primary = if (preferTv) "tv" else "movie"
        val secondary = if (preferTv) "movie" else "tv"
        val pool = mutableListOf<Scored>()
        pool += search(query, primary, withYear = true)
        if (pool.all { it.score < 10 } && year != null) pool += search(query, primary, withYear = false)
        // 类型已确认时不去另一种接口搜：同名电影 / 剧集不是同一部片。
        if (!strictType && pool.all { it.score < 10 }) pool += search(query, secondary, withYear = true)
        if (!strictType && pool.all { it.score < 10 } && year != null) {
            pool += search(query, secondary, withYear = false)
        }
        if (pool.all { it.score < 10 }) {
            val variants = listOf(
                TvTitleMatch.withoutSeason(raw),
                TvTitleMatch.beforeSubtitle(raw),
            ).filter { it.isNotBlank() && it != query }.distinct().take(2)
            for (variant in variants) {
                pool += search(variant, primary, withYear = true)
                // 片名里的季号不是 TMDB 的首播年：「前浪 第二季」2026 年播，整部剧 2024 年首播，
                // 带 first_air_date_year=2026 会把整部剧筛掉。带年份没命中时，去年份再问一次。
                if (pool.all { it.score < 10 } && year != null) {
                    pool += search(variant, primary, withYear = false)
                }
                if (pool.any { it.score >= 10 }) break
            }
        }
        val candidates = pool
            .sortedByDescending { it.score }
            .distinctBy { it.item.optInt("id", 0) }
            .take(2)
        if (candidates.isEmpty()) {
            store.edit().putLong("missAt:$cacheKey", System.currentTimeMillis()).apply()
            return@withContext null
        }
        for (candidate in candidates) {
            val id = candidate.item.optInt("id", 0).takeIf { it > 0 } ?: continue
            val detailUrl = TmdbAuth.withKey(
                "https://api.tmdb.org/3/${candidate.type}/$id" +
                    "?language=${language()}&append_to_response=credits,videos,images" +
                    // 只要中文、英文和无字图：少下几百张无关语言的图，响应也小一截。
                    "&include_image_language=zh,en,null",
                key,
            )
            val detailObj = runCatching { Net.text(detailUrl, TmdbAuth.headers(key), 6_000) }.getOrNull()
                ?.let { runCatching { JSONObject(it) }.getOrNull() }
                ?: continue
            val info = parseTitle(detailObj, isTV = candidate.type == "tv", preferredSeason = season)
            // 片名写了季号：这条候选必须真的有这一季，否则会把别的季的海报 / 简介贴过来。
            if (season != null && info.seasons.isNotEmpty() && season !in info.seasons) continue
            // 同名 + 年份对得上：集数差多少都认（短剧 7 集 vs 整部 24 集是同一部）。
            val ok = TvEpisodeCheck.ok(episodeCount, info.totalEpisodes, season, trusted(detailObj, info))
            if (!ok) continue
            store.edit()
                .putString(
                    cacheKey,
                    JSONObject(detailObj.toString()).put("_luma_is_tv", candidate.type == "tv").toString(),
                )
                .putLong("titleAt:$cacheKey", System.currentTimeMillis())
                .remove("missAt:$cacheKey")
                .apply()
            return@withContext info
        }
        // 全部候选集数都对不上：当没匹配，避免把别的季 / 别的片贴过来。
        store.edit().putLong("missAt:$cacheKey", System.currentTimeMillis()).apply()
        null
    }

    private class Scored(val score: Int, val item: JSONObject, val type: String)

    /// 搜索候选（TMDB 混合搜索）：给「搜索按源分栏」的 TMDB 栏用。
    /// 只留 movie / tv，按 TMDB 的相关度返回，不做二次打分；没配 Key 时直接空。
    suspend fun subjects(query: String, limit: Int = 10): List<TvMetaExtra> = withContext(Dispatchers.IO) {
        val raw = query.trim()
        if (raw.isEmpty()) return@withContext emptyList()
        val key = TmdbAuth.normalized(prefs.tmdbKey)
        if (key.isEmpty()) return@withContext emptyList()
        val cleaned = TvTitleMatch.clean(raw)
        if (cleaned.isEmpty()) return@withContext emptyList()
        val cacheKey = "subjects:${language()}:$cleaned:$limit"
        store.getString(cacheKey, null)?.let { cached ->
            runCatching { JSONArray(cached) }.getOrNull()?.let { array ->
                return@withContext parseSubjects(array).take(limit)
            }
        }
        val url = TmdbAuth.withKey(
            "https://api.tmdb.org/3/search/multi?language=${language()}&include_adult=false" +
                "&query=${URLEncoder.encode(cleaned, "UTF-8")}",
            key,
        )
        val json = runCatching { Net.text(url, TmdbAuth.headers(key), 6_000) }.getOrNull()
            ?: return@withContext emptyList()
        val results = runCatching { JSONObject(json).optJSONArray("results") }.getOrNull()
            ?: return@withContext emptyList()
        val out = parseSubjects(results).take(limit)
        if (out.isNotEmpty()) store.edit().putString(cacheKey, results.toString()).apply()
        out
    }

    private fun parseSubjects(results: JSONArray): List<TvMetaExtra> = buildList {
        for (index in 0 until results.length()) {
            val item = results.optJSONObject(index) ?: continue
            val media = item.optString("media_type")
            if (media != "movie" && media != "tv") continue
            val title = item.optString("title").ifBlank { item.optString("name") }.trim()
            if (title.isEmpty()) continue
            val date = item.optString("release_date").ifBlank { item.optString("first_air_date") }
            val poster = item.imagePath("poster_path")?.let { "https://image.tmdb.org/t/p/w342$it" }
            add(
                TvMetaExtra(
                    source = "TMDB",
                    title = title,
                    year = date.take(4).toIntOrNull()?.takeIf { it > 0 },
                    poster = poster,
                    score = item.optDouble("vote_average", 0.0).takeIf { it > 0.0 },
                    isTV = media == "tv",
                ),
            )
        }
    }

    /// 候选按片名 / 年份 / 季号打分：分数不够就当没匹配，不拿第一条硬顶。
    private fun rank(
        results: JSONArray,
        rawTitle: String,
        year: Int?,
        typeIsTV: Boolean,
        wantTV: Boolean,
    ): List<Scored> {
        val querySeason = TvTitleMatch.seasonOf(rawTitle)
        val out = mutableListOf<Scored>()
        for (index in 0 until results.length()) {
            val item = results.optJSONObject(index) ?: continue
            val name = item.optString("name").ifBlank { item.optString("title") }
            if (name.isBlank()) continue
            val original = item.optString("original_name").ifBlank { item.optString("original_title") }
            val date = item.optString("first_air_date").ifBlank { item.optString("release_date") }
            val itemYear = date.take(4).toIntOrNull()?.takeIf { it > 0 }
            val score = TvTitleMatch.score(
                candidate = name,
                originalCandidate = original,
                title = rawTitle,
                querySeason = querySeason,
                year = year,
                candidateYear = itemYear,
                candidateSeason = TvTitleMatch.seasonOf(name),
                candidateIsTV = typeIsTV,
                isTV = wantTV,
                votes = item.optInt("vote_count", 0),
            )
            if (score > 0) out += Scored(score, item, if (typeIsTV) "tv" else "movie")
        }
        return out
    }

    private fun parseTitle(obj: JSONObject, isTV: Boolean, preferredSeason: Int? = null): TitleInfo {
        val backdrop = obj.imagePath("backdrop_path").orEmpty()
        val poster = obj.imagePath("poster_path").orEmpty()
        val genres = buildList {
            val array = obj.optJSONArray("genres") ?: return@buildList
            for (index in 0 until array.length()) {
                array.optJSONObject(index)?.optString("name")?.takeIf { it.isNotBlank() }?.let(::add)
            }
        }
        val runtime = obj.optInt("runtime", 0).takeIf { it > 0 }
            ?: obj.optJSONArray("episode_run_time")?.let { array ->
                if (array.length() > 0) array.optInt(0, 0).takeIf { it > 0 } else null
            }
        val trailer = buildList {
            val videos = obj.optJSONObject("videos")?.optJSONArray("results") ?: return@buildList
            for (index in 0 until videos.length()) {
                val item = videos.optJSONObject(index) ?: continue
                if (item.optString("site") != "YouTube") continue
                val kind = item.optString("type")
                if (kind != "Trailer" && kind != "Teaser") continue
                item.optString("key").takeIf { it.isNotBlank() }?.let(::add)
            }
        }.firstOrNull()
        val cast = buildList {
            val credits = obj.optJSONObject("credits")?.optJSONArray("cast") ?: return@buildList
            for (index in 0 until minOf(credits.length(), 12)) {
                val item = credits.optJSONObject(index) ?: continue
                val name = item.optString("name").trim()
                if (name.isEmpty()) continue
                val profile = item.imagePath("profile_path")
                add(
                    Credit(
                        name = name,
                        role = item.optString("character").trim(),
                        profile = profile?.let { "https://image.tmdb.org/t/p/w185$it" },
                    ),
                )
            }
        }
        // 导演 / 编剧：只留带职务的关键岗位，别的工种不进 hero。
        val crew = buildList<Credit> {
            val credits = obj.optJSONObject("credits")?.optJSONArray("crew") ?: return@buildList
            for (index in 0 until credits.length()) {
                val item = credits.optJSONObject(index) ?: continue
                val name = item.optString("name").trim()
                if (name.isEmpty()) continue
                val role = when (item.optString("job")) {
                    "Director" -> "导演"
                    "Writer", "Screenplay", "Story" -> "编剧"
                    else -> continue
                }
                if (this.any { it.name == name }) continue
                val profile = item.imagePath("profile_path")
                add(
                    Credit(
                        name = name,
                        role = role,
                        profile = profile?.let { "https://image.tmdb.org/t/p/w185$it" },
                    ),
                )
                if (size >= 4) break
            }
        }
        val collection = obj.optJSONObject("belongs_to_collection")
        val releaseYear = obj.optString("release_date").ifBlank { obj.optString("first_air_date") }
            .take(4).toIntOrNull()
        val seasons = buildList {
            val array = obj.optJSONArray("seasons") ?: return@buildList
            for (index in 0 until array.length()) {
                val number = array.optJSONObject(index)?.optInt("season_number", 0) ?: 0
                if (number > 0 && number !in this) add(number)
            }
        }
        // 播出平台：TMDB 给的是英文台名，先查表转中文；查不到就保留原名，不做模糊匹配。
        val networks = buildList {
            val array = obj.optJSONArray("networks") ?: return@buildList
            for (index in 0 until array.length()) {
                val name = array.optJSONObject(index)?.optString("name")?.trim().orEmpty()
                if (name.isEmpty()) continue
                val cn = tvNetworkName(name)
                if (cn !in this) add(cn)
            }
        }
        val backdropList = buildList {
            val array = obj.optJSONObject("images")?.optJSONArray("backdrops") ?: return@buildList
            // 头图要的是「无字横图」：优先 iso_639_1 = null，其次中文、英文，最后其它语言；
            // 同语言内按 TMDB 的票数排。以前照接口原序取，常把带大字的海报图排在第一张。
            val entries = buildList {
                for (index in 0 until array.length()) {
                    val item = array.optJSONObject(index) ?: continue
                    val path = item.imagePath("file_path") ?: continue
                    add(
                        Triple(
                            item.optString("iso_639_1").trim(),
                            path,
                            item.optDouble("vote_average", 0.0),
                        ),
                    )
                }
            }.sortedWith(
                compareBy<Triple<String, String, Double>> {
                    when (it.first) {
                        "" -> 0
                        "zh" -> 1
                        "en" -> 2
                        else -> 3
                    }
                }.thenByDescending { it.third },
            )
            for ((_, path, _) in entries) {
                val url = "https://image.tmdb.org/t/p/w1280$path"
                if (url !in this) add(url)
                if (size >= 6) break
            }
        }
        // 标题字：中文 > 英文 > 无字；同语言取票数最高的一张。
        val logo = buildList {
            val array = obj.optJSONObject("images")?.optJSONArray("logos") ?: return@buildList
            for (index in 0 until array.length()) {
                val item = array.optJSONObject(index) ?: continue
                val path = item.imagePath("file_path") ?: continue
                add(
                    Triple(
                        item.optString("iso_639_1").trim(),
                        path,
                        item.optDouble("vote_average", 0.0),
                    ),
                )
            }
        }.sortedWith(
            compareBy<Triple<String, String, Double>> {
                when (it.first) {
                    "zh" -> 0
                    "en" -> 1
                    "" -> 2
                    else -> 3
                }
            }.thenByDescending { it.third },
        ).firstOrNull()?.second?.let { "https://image.tmdb.org/t/p/w500$it" }
        return TitleInfo(
            originalTitle = obj.optString("original_title").ifBlank { obj.optString("original_name") },
            backdrop = if (backdrop.isBlank()) null else "https://image.tmdb.org/t/p/w1280$backdrop",
            poster = if (poster.isBlank()) null else "https://image.tmdb.org/t/p/w500$poster",
            overview = obj.optString("overview"),
            score = obj.optDouble("vote_average", 0.0).takeIf { it > 0.0 },
            votes = obj.optInt("vote_count", 0).takeIf { it > 0 },
            genres = genres,
            runtime = runtime,
            trailer = trailer,
            cast = cast,
            crew = crew,
            year = releaseYear,
            tmdbId = obj.optInt("id", 0),
            defaultSeason = defaultSeasonOf(obj, preferredSeason),
            isTV = isTV,
            collectionId = collection?.optInt("id", 0) ?: 0,
            collectionName = collection?.optString("name").orEmpty(),
            totalEpisodes = obj.optInt("number_of_episodes", 0),
            originalLanguage = obj.optString("original_language"),
            seasons = seasons,
            networks = networks,
            backdrops = backdropList,
            logo = logo,
        )
    }

    /// 单季剧也可能不是第 1 季（部分日漫 / 动画）：优先第 1 季，否则取集数最多的正季。
    /// `preferred`：片名里写了季号（「前浪 第二季」）时，就按它定位 —— 否则会拿第 1 季的
    /// 集标题 / 剧照贴到第 2 季上。该季不存在时才退回默认判断。
    private fun defaultSeasonOf(obj: JSONObject, preferred: Int? = null): Int {
        val seasons = obj.optJSONArray("seasons") ?: return preferred ?: 1
        if (preferred != null) {
            for (index in 0 until seasons.length()) {
                val season = seasons.optJSONObject(index) ?: continue
                if (season.optInt("season_number", 0) == preferred && preferred > 0) return preferred
            }
        }
        var best = 1
        var bestCount = -1
        for (index in 0 until seasons.length()) {
            val season = seasons.optJSONObject(index) ?: continue
            val number = season.optInt("season_number", 0)
            if (number <= 0) continue
            if (number == 1) return 1
            val count = season.optInt("episode_count", 0)
            if (count > bestCount) {
                bestCount = count
                best = number
            }
        }
        return best
    }

    /// 某一季的单集资料：剧照 + 集名 + 单集简介，按集号索引。
    /// 结果落盘，同一季第二次进详情不再请求。
    suspend fun episodes(tmdbId: Int, season: Int): Map<Int, EpisodeInfo> = withContext(Dispatchers.IO) {
        if (tmdbId <= 0 || season < 0) return@withContext emptyMap()
        val key = TmdbAuth.normalized(prefs.tmdbKey)
        if (key.isEmpty()) return@withContext emptyMap()
        val cacheKey = "season:$tmdbId:$season"
        store.getString(cacheKey, null)?.let { raw ->
            runCatching { parseSeason(JSONObject(raw)) }.getOrNull()?.let { return@withContext it }
        }
        val url = TmdbAuth.withKey(
            "https://api.tmdb.org/3/tv/$tmdbId/season/$season?language=${language()}",
            key,
        )
        val json = runCatching { Net.text(url, TmdbAuth.headers(key), 6_000) }.getOrNull()
            ?: return@withContext emptyMap()
        val obj = runCatching { JSONObject(json) }.getOrNull() ?: return@withContext emptyMap()
        val parsed = parseSeason(obj)
        if (parsed.isNotEmpty()) store.edit().putString(cacheKey, obj.toString()).apply()
        parsed
    }

    private fun parseSeason(obj: JSONObject): Map<Int, EpisodeInfo> {
        val array = obj.optJSONArray("episodes") ?: return emptyMap()
        val out = LinkedHashMap<Int, EpisodeInfo>()
        for (index in 0 until array.length()) {
            val episode = array.optJSONObject(index) ?: continue
            val number = episode.optInt("episode_number", 0)
            if (number <= 0) continue
            val still = episode.imagePath("still_path")
            val name = episode.optString("name").trim()
            val overview = episode.optString("overview").trim()
            // TMDB 上大量新剧只建了「空壳分集」：集名就是「第 3 集」，没有简介也没有剧照
            // （实测《反诈对决》30 集全部如此）。这种条目不能算「有分集资料」——
            // 否则 episodeInfo 非空会把优酷 / B 站的分集标题与封面整块挡掉。
            if (overview.isEmpty() && still == null && isPlaceholderName(name)) continue
            out[number] = EpisodeInfo(
                name = name,
                overview = overview,
                // `still_path` 是 JSON null 时 optString 会给出字符串 "null"，
                // 直接拼会变成 `.../w780null`（404），还会挡住豆瓣剧照的回退。
                still = still?.let { "https://image.tmdb.org/t/p/w780$it" },
            )
        }
        return out
    }

    /// 占位集名：第 3 集 / 第 3 期 / Episode 3 / E03 / 3。
    private fun isPlaceholderName(raw: String): Boolean {
        if (raw.isEmpty()) return true
        return raw.matches(
            Regex("""(?i)(第\s*\d+\s*[集期话]|episode\s*\d+|ep\s*\d+|e\d{1,4}|\d{1,4})"""),
        )
    }

    /// 电影「同系列」：TMDB collection 里的全部作品（含本片）。
    suspend fun collection(collectionId: Int): List<Work> = withContext(Dispatchers.IO) {
        if (collectionId <= 0) return@withContext emptyList()
        val key = TmdbAuth.normalized(prefs.tmdbKey)
        if (key.isEmpty()) return@withContext emptyList()
        val cacheKey = "collection:$collectionId"
        store.getString(cacheKey, null)?.let { raw ->
            runCatching { parseWorks(JSONObject(raw).optJSONArray("parts")) }.getOrNull()
                ?.takeIf { it.isNotEmpty() }?.let { return@withContext it }
        }
        val url = TmdbAuth.withKey(
            "https://api.tmdb.org/3/collection/$collectionId?language=${language()}",
            key,
        )
        val json = runCatching { Net.text(url, TmdbAuth.headers(key), 6_000) }.getOrNull()
            ?: return@withContext emptyList()
        val obj = runCatching { JSONObject(json) }.getOrNull() ?: return@withContext emptyList()
        val works = parseWorks(obj.optJSONArray("parts"))
        if (works.isNotEmpty()) store.edit().putString(cacheKey, obj.toString()).apply()
        works
    }

    /// 没有同系列时的兜底：TMDB 相似推荐。
    suspend fun similar(tmdbId: Int, isTV: Boolean): List<Work> = withContext(Dispatchers.IO) {
        if (tmdbId <= 0) return@withContext emptyList()
        val key = TmdbAuth.normalized(prefs.tmdbKey)
        if (key.isEmpty()) return@withContext emptyList()
        val kind = if (isTV) "tv" else "movie"
        val cacheKey = "similar:$kind:$tmdbId"
        store.getString(cacheKey, null)?.let { raw ->
            runCatching { parseWorks(JSONObject(raw).optJSONArray("results")) }.getOrNull()
                ?.takeIf { it.isNotEmpty() }?.let { return@withContext it }
        }
        val url = TmdbAuth.withKey(
            "https://api.tmdb.org/3/$kind/$tmdbId/recommendations?language=${language()}&page=1",
            key,
        )
        val json = runCatching { Net.text(url, TmdbAuth.headers(key), 6_000) }.getOrNull()
            ?: return@withContext emptyList()
        val obj = runCatching { JSONObject(json) }.getOrNull() ?: return@withContext emptyList()
        val works = parseWorks(obj.optJSONArray("results"))
        if (works.isNotEmpty()) store.edit().putString(cacheKey, obj.toString()).apply()
        works
    }

    private fun parseWorks(array: JSONArray?): List<Work> {
        if (array == null) return emptyList()
        val out = mutableListOf<Work>()
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            val title = item.optString("title").ifBlank { item.optString("name") }.trim()
            if (title.isEmpty()) continue
            val date = item.optString("release_date").ifBlank { item.optString("first_air_date") }
            val poster = item.imagePath("poster_path")
            out += Work(
                title = title,
                year = date.take(4).toIntOrNull(),
                poster = poster?.let { "https://image.tmdb.org/t/p/w342$it" },
                kind = item.optString("media_type").ifBlank { if (item.has("title")) "movie" else "tv" },
                rating = item.optDouble("vote_average", 0.0).takeIf { it > 0.0 },
            )
        }
        return out
    }

    suspend fun works(name: String, limit: Int = 24): List<Work> = withContext(Dispatchers.IO) {
        val key = TmdbAuth.normalized(prefs.tmdbKey)
        if (key.isEmpty()) return@withContext emptyList()
        val id = lookup(name)?.first ?: return@withContext emptyList()
        val url = TmdbAuth.withKey(
            "https://api.tmdb.org/3/person/$id/combined_credits?language=${language()}",
            key,
        )
        val json = runCatching { Net.text(url, TmdbAuth.headers(key), 8_000) }.getOrNull()
            ?: return@withContext emptyList()
        val cast = runCatching { JSONObject(json).optJSONArray("cast") }.getOrNull()
            ?: return@withContext emptyList()
        val out = mutableListOf<Work>()
        for (index in 0 until cast.length()) {
            val item = cast.optJSONObject(index) ?: continue
            val title = item.optString("title").ifBlank { item.optString("name") }.trim()
            if (title.isEmpty()) continue
            val date = item.optString("release_date").ifBlank { item.optString("first_air_date") }
            val poster = item.imagePath("poster_path")
            out += Work(
                title = title,
                year = date.take(4).toIntOrNull(),
                poster = poster?.let { "https://image.tmdb.org/t/p/w342$it" },
                kind = item.optString("media_type", "movie"),
                rating = item.optDouble("vote_average", 0.0).takeIf { it > 0.0 },
            )
        }
        out.distinctBy { it.title }
            .sortedWith(compareByDescending<Work> { it.poster != null }.thenByDescending { it.year ?: 0 })
            .take(limit)
    }

    /// 搜索人物：同名优先，其次取最热的那一位。结果（id + 头像）一起落盘，离线也能用。
    private suspend fun lookup(name: String): Pair<Int, String?>? {
        val query = name.trim()
        if (query.isEmpty()) return null
        lookups[query]?.let { return it }
        val key = TmdbAuth.normalized(prefs.tmdbKey)
        if (key.isEmpty()) return null
        val cachedId = store.getInt("id:$query", 0)
        if (cachedId > 0) {
            val value = cachedId to store.getString("photo:$query", null)?.ifBlank { null }
            lookups[query] = value
            return value
        }
        val url = TmdbAuth.withKey(
            "https://api.tmdb.org/3/search/person" +
                "?language=${language()}&include_adult=false" +
                "&query=${URLEncoder.encode(query, "UTF-8")}",
            key,
        )
        val json = runCatching { Net.text(url, TmdbAuth.headers(key), 8_000) }.getOrNull() ?: return null
        val results = runCatching { JSONObject(json).optJSONArray("results") }.getOrNull() ?: return null
        var hit: JSONObject? = null
        for (index in 0 until results.length()) {
            val item = results.optJSONObject(index) ?: continue
            if (item.optString("name").equals(query, ignoreCase = true)) {
                hit = item
                break
            }
        }
        // 只认名字完全一致的人：同名不同人时宁可没有头像，也不能贴错脸。
        val picked = hit ?: return null
        val id = picked.optInt("id", 0).takeIf { it > 0 } ?: return null
        val path = picked.imagePath("profile_path")
        val photo = path?.let { "https://image.tmdb.org/t/p/w185$it" }.orEmpty()
        store.edit().putInt("id:$query", id).putString("photo:$query", photo).apply()
        val value = id to photo.ifBlank { null }
        lookups[query] = value
        return value
    }

    private fun language(): String = prefs.tmdbLanguage.ifBlank { "zh-CN" }

    private companion object {
        /// 没匹配到的片 10 分钟内不再重复请求：既不让用户每次进页面都等超时，也留了重试窗口。
        const val MISS_TTL_MS = 10 * 60 * 1000L
        /// 身份与字段缓存 7 天。
        const val FIELD_TTL_MS = 7L * 24 * 60 * 60 * 1000
    }
}

/// TMDB 的图片字段是 JSON null 时 `optString` 会给出字符串 "null"，
/// 直接拼会变成 `.../w780null`（404），还会挡住其它来源的回退。统一在这里判空。
private fun JSONObject.imagePath(name: String): String? =
    optString(name).trim().takeIf { it.isNotEmpty() && it != "null" }

/// TMDB 鉴权：v3 Key 走 `api_key` 查询参数，v4 Read Access Token（JWT）走 Authorization 头。
/// 这两种凭据长得完全不一样，用户很容易贴反；两边都认，省得「配了 Key 却一条都搜不到」。
internal object TmdbAuth {

    fun normalized(raw: String): String = raw.filterNot { it.isWhitespace() }

    fun isBearer(key: String): Boolean = key.startsWith("eyJ")

    fun withKey(url: String, key: String): String =
        if (isBearer(key)) {
            url
        } else {
            url + (if (url.contains('?')) "&" else "?") + "api_key=$key"
        }

    fun headers(key: String): Map<String, String> =
        if (isBearer(key)) {
            mapOf("Accept" to "application/json", "Authorization" to "Bearer $key")
        } else {
            mapOf("Accept" to "application/json")
        }
}