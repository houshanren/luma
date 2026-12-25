package ai.luma.android.tv.cinema

import ai.luma.android.core.Net
import ai.luma.android.tv.data.TvPrefs
import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder

/// 豆瓣影视资料：评分 + 评分人数。
///
/// 豆瓣没有开放 API。主路径走移动端 rexxar 搜索接口（一次请求同时拿到 id / 评分 / 人数），
/// 失败再退回 `j/subject_suggest` + `j/subject_abstract`。任何一步失败都只降级，
/// 不阻塞详情页；没有评分时界面直接不显示豆瓣胶囊。
class TvDouban(context: Context) {

    data class Info(
        val score: Double? = null,
        val votes: Int? = null,
        val subjectId: String? = null,
        /// 以下来自条目详情页（第二次请求），只用于给 hero 补资料，缺哪项就整条不显示。
        val intro: String = "",
        val aka: List<String> = emptyList(),
        val languages: List<String> = emptyList(),
        val countries: List<String> = emptyList(),
        val durations: List<String> = emptyList(),
        val pubdate: String = "",
        /// 候选条目的片名：只用来判断「是不是同名」，不参与展示。
        val title: String = "",
        /// 豆瓣「在哪看」里的平台名，如「腾讯视频」。
        val platform: String = "",
        /// 平台给的状态，如「30集全 / 更新至第 20 集」。
        val episodeNote: String = "",
        val commentCount: Int = 0,
        /// 榜单，如「高分经典大陆剧榜 第 17 名」。
        val honor: String = "",
        val episodes: Int = 0,
        val year: Int = 0,
        /// 以下来自条目详情页：没有 TMDB Key 时用它们补海报 / 类型 / 主创。
        val poster: String = "",
        val genres: List<String> = emptyList(),
        val directors: List<String> = emptyList(),
        val actors: List<String> = emptyList(),
        /// 豆瓣预告片直链（mp4）：带时效，缓存超过 6 小时就不再使用。
        val trailer: String = "",
        /// 全部预告 / 花絮：第一条永远是主预告，其余按豆瓣返回顺序。
        val trailers: List<Trailer> = emptyList(),
    ) {
        val hasScore: Boolean get() = (score ?: 0.0) > 0.0
    }

    /// 单支预告片：`title` 形如「预告片：定档版 (中文字幕)」。
    data class Trailer(val title: String, val url: String) {
        val isFeaturette: Boolean
            get() = title.contains("花絮") || title.contains("特辑") || title.contains("幕后")
    }

    private val prefs = TvPrefs(context)
    private val store = context.getSharedPreferences("luma.tv.douban", Context.MODE_PRIVATE)

    suspend fun match(
        title: String,
        year: Int?,
        isTV: Boolean,
        episodeCount: Int = 0,
        /// 调用方已确认类型：站点自带的豆瓣 id 指向另一类时直接放弃，不贴错资料。
        strictType: Boolean = false,
    ): Info? = withContext(Dispatchers.IO) {
        val query = title.trim()
        if (query.isEmpty()) return@withContext null
        val season = TvTitleMatch.seasonOf(query)
        // 用清洗后的片名做缓存键：同一条目带不同的「国语 / 更新至」后缀也能复用。
        val cacheKey = "m3:${if (isTV) "tv" else "movie"}:${TvTitleMatch.clean(query)}:${year ?: 0}"
        val cacheAt = store.getLong("matchAt:$cacheKey", 0L)
        if (cacheAt > 0 && System.currentTimeMillis() - cacheAt < FIELD_TTL_MS) {
            store.getString(cacheKey, null)?.let { raw -> parseCached(raw) }?.let { cached ->
                val info = withDetail(cached, isTV, strictType)
                if (info != null && TvEpisodeCheck.ok(episodeCount, info.episodes, season)) {
                    return@withContext info
                }
            }
        }
        // 10 分钟内没匹配到的片不再重复搜：避免每次进详情都等一轮超时。
        val missAt = store.getLong("missAt:$cacheKey", 0L)
        if (missAt > 0 && System.currentTimeMillis() - missAt < MISS_TTL_MS) return@withContext null

        // 豆瓣只吃「原始标题」，而源站的标题常带「国语 / 更新至第 20 集 / 短剧」这类后缀，
        // 直接搜会 0 结果（短剧尤其明显）。这里按 TMDB 一样的顺序补几路召回。
        // 清洗后的标题排第一：源站片名带「国语 / 更新至第 20 集 / 4K」时，原串搜不到，
        // 先拿干净的名字去问，命中率最高、也最省请求。
        val queries = buildList {
            TvTitleMatch.clean(query).takeIf { it.isNotBlank() }?.let(::add)
            add(query)
            TvTitleMatch.withoutSeason(query).takeIf { it.isNotBlank() }?.let(::add)
            TvTitleMatch.beforeSubtitle(query).takeIf { it.isNotBlank() }?.let(::add)
        }.distinct()

        for (q in queries) {
            val candidates = runCatching { rexxarCandidates(q, year, isTV) }.getOrDefault(emptyList())
            for (candidate in candidates.take(4)) {
                val info = withDetail(candidate, isTV, strictType) ?: continue
                // 同名 + 年份对得上：集数差多少都认（短剧常见 7 集 vs 24 集）。
                val trusted = info.title.isNotBlank() && TvTitleMatch.sameTitle(info.title, q) &&
                    year != null && info.year > 0 && kotlin.math.abs(info.year - year) <= 1
                if (!TvEpisodeCheck.ok(episodeCount, info.episodes, season, trusted)) continue
                if (info.hasScore || info.votes != null) save(cacheKey, info)
                return@withContext info
            }
        }

        // 旧接口兜底：搜索只有条目 id，再补一次 abstract 拿评分。只跑第一路，避免请求翻倍。
        val legacy = runCatching { legacyCandidates(query, year, isTV) }.getOrDefault(emptyList())
        for (candidate in legacy.take(2)) {
            val info = withDetail(candidate, isTV, strictType) ?: continue
            val trusted = info.title.isNotBlank() && TvTitleMatch.sameTitle(info.title, query) &&
                year != null && info.year > 0 && kotlin.math.abs(info.year - year) <= 1
            if (!TvEpisodeCheck.ok(episodeCount, info.episodes, season, trusted)) continue
            if (info.hasScore || info.votes != null) save(cacheKey, info)
            return@withContext info
        }
        store.edit().putLong("missAt:$cacheKey", System.currentTimeMillis()).apply()
        null
    }

    /// 拿到条目 id 后再补一次详情：评分人数、短评数、语言、时长、平台、榜单。
    /// 详情失败只返回搜索那层，不影响详情页出图。
    private suspend fun withDetail(base: Info?, isTV: Boolean, strictType: Boolean): Info? {
        val id = base?.subjectId ?: return base
        val detail = runCatching { subjectDetail(id, isTV, strictType) }.getOrNull() ?: return base
        return base.copy(
            score = base.score ?: detail.score,
            votes = detail.votes ?: base.votes,
            intro = detail.intro,
            aka = detail.aka,
            languages = detail.languages,
            countries = detail.countries,
            durations = detail.durations,
            pubdate = detail.pubdate,
            platform = detail.platform,
            episodeNote = detail.episodeNote,
            commentCount = detail.commentCount,
            honor = detail.honor,
            episodes = detail.episodes,
            year = detail.year,
            poster = detail.poster,
            genres = detail.genres,
            directors = detail.directors,
            actors = detail.actors,
            trailer = detail.trailer,
            trailers = detail.trailers,
        )
    }

    private suspend fun subjectDetail(id: String, isTV: Boolean, strictType: Boolean = false): Info? {
        val cachedAt = store.getLong("dAt:$id", 0L)
        if (cachedAt > 0 && System.currentTimeMillis() - cachedAt < FIELD_TTL_MS) {
            store.getString("d:$id", null)?.let { raw ->
                val obj = runCatching { JSONObject(raw) }.getOrNull() ?: return@let
                val actual = obj.optString("type").ifBlank { if (obj.optBoolean("is_tv")) "tv" else "" }
                if (strictType && actual.isNotBlank() && actual != (if (isTV) "tv" else "movie")) return@let
                runCatching { parseDetail(obj, id) }.getOrNull()?.let { info ->
                    // 预告片直链有时效：缓存超过 6 小时就丢掉，避免点开是一个失效地址。
                    return if (System.currentTimeMillis() - cachedAt > TRAILER_TTL_MS) {
                        info.copy(trailer = "")
                    } else {
                        info
                    }
                }
            }
        }
        suspend fun fetch(kind: String): JSONObject? {
            val json = runCatching {
                Net.text(
                    "https://m.douban.com/rexxar/api/v2/$kind/$id?for_mobile=1",
                    mapOf(
                        "Accept" to "application/json, text/plain, */*",
                        "Referer" to "https://m.douban.com/$kind/subject/$id/",
                        "User-Agent" to MOBILE_UA,
                    ),
                    5_000,
                )
            }.getOrNull() ?: return null
            return runCatching { JSONObject(json) }.getOrNull()?.takeIf { it.optString("id").isNotBlank() }
        }
        val wanted = if (isTV) "tv" else "movie"
        val kinds = if (strictType) listOf(wanted) else listOf(wanted, if (isTV) "movie" else "tv")
        for (kind in kinds) {
            val obj = fetch(kind) ?: continue
            // 豆瓣详情自带 `type`：严格模式下只接受同一类型，避免把电影条目当剧集资料。
            val actual = obj.optString("type").ifBlank {
                if (obj.optBoolean("is_tv")) "tv" else ""
            }
            if (strictType && actual.isNotBlank() && actual != wanted) continue
            store.edit()
                .putString("d:$id", obj.toString())
                .putLong("dAt:$id", System.currentTimeMillis())
                .apply()
            return parseDetail(obj, id)
        }
        return null
    }

    private fun parseDetail(obj: JSONObject, id: String): Info {
        val rating = obj.optJSONObject("rating")
        fun strings(key: String): List<String> {
            val array = obj.optJSONArray(key) ?: return emptyList()
            return buildList {
                for (index in 0 until array.length()) {
                    array.optString(index).trim().takeIf { it.isNotBlank() }?.let(::add)
                }
            }
        }
        val vendor = obj.optJSONArray("vendors")?.optJSONObject(0)
        val honor = obj.optJSONArray("honor_infos")?.optJSONObject(0)
        fun people(key: String): List<String> {
            val array = obj.optJSONArray(key) ?: return emptyList()
            return buildList {
                for (index in 0 until array.length()) {
                    array.optJSONObject(index)?.optString("name")?.trim()
                        ?.takeIf { it.isNotBlank() }?.let(::add)
                }
            }
        }
        // 豆瓣条目详情自带海报（`pic.large`）：没有 TMDB Key 时这就是头图来源。
        val poster = obj.optJSONObject("pic")?.optString("large")?.takeIf { it.isNotBlank() }
            ?: obj.optString("cover_url").takeIf { it.isNotBlank() }
            ?: ""
        val trailer = obj.optJSONArray("trailers")?.optJSONObject(0)
            ?.optString("video_url")?.takeIf { it.isNotBlank() }.orEmpty()
        val trailers = buildList<Trailer> {
            val array = obj.optJSONArray("trailers") ?: return@buildList
            for (index in 0 until array.length()) {
                val item = array.optJSONObject(index) ?: continue
                val link = item.optString("video_url").trim().takeIf { it.startsWith("http") } ?: continue
                if (any { it.url == link }) continue
                add(Trailer(item.optString("title").trim().ifBlank { "预告片" }, link))
                if (size >= 6) break
            }
        }
        return Info(
            score = rating?.optDouble("value", 0.0)?.takeIf { it > 0.0 },
            votes = rating?.optInt("count", 0)?.takeIf { it > 0 },
            subjectId = id,
            intro = obj.optString("intro").trim(),
            aka = strings("aka").take(2),
            languages = strings("languages"),
            countries = strings("countries"),
            durations = strings("durations"),
            pubdate = strings("pubdate").firstOrNull().orEmpty(),
            platform = vendor?.optString("title").orEmpty(),
            episodeNote = vendor?.optString("episodes_info").orEmpty(),
            commentCount = obj.optInt("comment_count", 0).takeIf { it > 0 } ?: 0,
            honor = honor?.let { item ->
                item.optString("title").takeIf { it.isNotBlank() }?.let { title ->
                    val rank = item.optInt("rank", 0)
                    if (rank > 0) "$title 第 ${rank} 名" else title
                }
            }.orEmpty(),
            episodes = obj.optInt("episodes_count", 0).takeIf { it > 0 } ?: 0,
            year = obj.optInt("year", 0).takeIf { it > 0 }
                ?: strings("pubdate").firstOrNull()?.take(4)?.toIntOrNull() ?: 0,
            poster = poster,
            genres = strings("genres").take(6),
            directors = people("directors").take(6),
            actors = people("actors").take(12),
            trailer = trailer,
            trailers = trailers,
        )
    }

    /// 移动端搜索：`subjects.items[].target` 里直接带 rating.value / rating.count。
    /// 返回按分数排序的候选列表：集数校验不过时可以换下一个。
    private suspend fun rexxarCandidates(query: String, year: Int?, isTV: Boolean): List<Info> {
        val encoded = URLEncoder.encode(query, "UTF-8")
        val json = Net.text(
            "https://m.douban.com/rexxar/api/v2/search/subjects?q=$encoded&count=10",
            mapOf(
                "Accept" to "application/json, text/plain, */*",
                "Referer" to "https://m.douban.com/search/?query=$encoded",
                "User-Agent" to MOBILE_UA,
            ),
            5_000,
        )
        val items = JSONObject(json).optJSONObject("subjects")?.optJSONArray("items")
            ?: return emptyList()
        return pickRexxar(items, query, year, isTV).mapNotNull { pick ->
            val target = pick.optJSONObject("target") ?: return@mapNotNull null
            val rating = target.optJSONObject("rating")
            val score = rating?.optDouble("value", 0.0)?.takeIf { it > 0.0 }
            val votes = rating?.optInt("count", 0)?.takeIf { it > 0 }
            val id = target.optString("id").ifBlank { pick.optString("target_id") }
            Info(score, votes, id.takeIf { it.isNotBlank() }, title = target.optString("title"))
        }
    }

    private fun pickRexxar(items: JSONArray, title: String, year: Int?, isTV: Boolean): List<JSONObject> {
        val querySeason = TvTitleMatch.seasonOf(title)
        val scored = mutableListOf<Pair<Int, JSONObject>>()
        for (index in 0 until items.length()) {
            val item = items.optJSONObject(index) ?: continue
            val target = item.optJSONObject("target") ?: continue
            val name = target.optString("title").trim()
            if (name.isEmpty()) continue
            val kind = item.optString("target_type").ifBlank { target.optString("type") }
            // 书 / 音乐 / 舞台剧也会出现在搜索里：类型对不上就不要，别拿它们的评分和海报。
            if (kind.isNotBlank() && kind != "movie" && kind != "tv") continue
            if (kind == "tv" && !isTV) continue
            if (kind == "movie" && isTV) continue
            val itemYear = target.optString("year").take(4).toIntOrNull()?.takeIf { it > 0 }
            val votes = target.optJSONObject("rating")?.optInt("count", 0) ?: 0
            val score = TvTitleMatch.score(
                candidate = name,
                originalCandidate = target.optString("original_title"),
                title = title,
                querySeason = querySeason,
                year = year,
                candidateYear = itemYear,
                candidateSeason = TvTitleMatch.seasonOf(name),
                candidateIsTV = if (kind.isBlank()) null else kind == "tv",
                isTV = isTV,
                votes = votes,
            )
            if (score > 0) scored += score to item
        }
        return scored.sortedByDescending { it.first }.map { it.second }
    }

    /// 旧接口：suggest 找 id，abstract 拿评分。
    private suspend fun legacyCandidates(query: String, year: Int?, isTV: Boolean): List<Info> {
        val base = prefs.doubanBase.trim().trimEnd('/').ifBlank { "https://movie.douban.com" }
        val headers = buildMap {
            put("Accept", "application/json, text/plain, */*")
            put("Referer", "$base/")
            put("User-Agent", UA)
            prefs.doubanCookie.trim().takeIf { it.isNotEmpty() }?.let { put("Cookie", it) }
        }
        val suggest = Net.text(
            "$base/j/subject_suggest?q=${URLEncoder.encode(query, "UTF-8")}",
            headers,
            5_000,
        )
        val list = runCatching { JSONArray(suggest) }.getOrNull() ?: return emptyList()
        return pickSuggest(list, query, year, isTV).take(2).mapNotNull { pick ->
            val id = pick.optString("id").takeIf { it.isNotBlank() } ?: return@mapNotNull null
            val abstract = runCatching {
                Net.text("$base/j/subject_abstract?subject_id=$id", headers, 5_000)
            }.getOrNull() ?: return@mapNotNull null
            val subject = runCatching { JSONObject(abstract).optJSONObject("subject") }.getOrNull()
            val score = subject?.optString("rate")?.toDoubleOrNull()?.takeIf { it > 0.0 }
            Info(score, null, id, title = pick.optString("title"))
        }
    }

    private fun pickSuggest(list: JSONArray, title: String, year: Int?, isTV: Boolean): List<JSONObject> {
        val querySeason = TvTitleMatch.seasonOf(title)
        val scored = mutableListOf<Pair<Int, JSONObject>>()
        for (index in 0 until list.length()) {
            val item = list.optJSONObject(index) ?: continue
            val name = item.optString("title").trim()
            if (name.isEmpty()) continue
            val kind = item.optString("type")
            // 老接口会把书 / 音乐一起返回：这些类型没有影视资料，直接跳过。
            // 只拦已知的非影视类型，认不出来的标签仍参与匹配，避免接口换写法后整段失效。
            if (kind.equals("book", true) || kind.equals("music", true) ||
                kind.equals("game", true) || kind.equals("event", true) ||
                kind.equals("drama", true)
            ) {
                continue
            }
            if (kind == "tv" && !isTV) continue
            if (kind == "movie" && isTV) continue
            val itemYear = item.optString("year").take(4).toIntOrNull()?.takeIf { it > 0 }
            val score = TvTitleMatch.score(
                candidate = name,
                originalCandidate = "",
                title = title,
                querySeason = querySeason,
                year = year,
                candidateYear = itemYear,
                candidateSeason = TvTitleMatch.seasonOf(name),
                candidateIsTV = if (kind.isBlank()) null else kind == "tv",
                isTV = isTV,
                votes = 0,
            )
            if (score > 0) scored += score to item
        }
        return scored.sortedByDescending { it.first }.map { it.second }
    }

    /// 搜索候选（豆瓣条目）：给「搜索按源分栏」的豆瓣栏铺一条条结果。
    /// 只认 movie / tv，书 / 音乐 / 舞台剧直接跳过；不做打分，按豆瓣自己的排序返回。
    suspend fun subjects(query: String, limit: Int = 10): List<TvMetaExtra> = withContext(Dispatchers.IO) {
        val keyword = query.trim()
        if (keyword.isEmpty()) return@withContext emptyList()
        val key = "subjects:${TvTitleMatch.clean(keyword)}:$limit"
        val cachedAt = store.getLong("sAt:$key", 0L)
        if (cachedAt > 0 && System.currentTimeMillis() - cachedAt < FIELD_TTL_MS) {
            store.getString(key, null)?.let { raw ->
                runCatching { JSONArray(raw) }.getOrNull()?.let { array ->
                    return@withContext parseSubjects(array).take(limit)
                }
            }
        }
        val encoded = URLEncoder.encode(keyword, "UTF-8")
        val json = runCatching {
            Net.text(
                "https://m.douban.com/rexxar/api/v2/search/subjects?q=$encoded&count=${limit * 2}",
                mapOf(
                    "Accept" to "application/json, text/plain, */*",
                    "Referer" to "https://m.douban.com/search/?query=$encoded",
                    "User-Agent" to MOBILE_UA,
                ),
                6_000,
            )
        }.getOrNull() ?: return@withContext emptyList()
        val items = runCatching {
            JSONObject(json).optJSONObject("subjects")?.optJSONArray("items")
        }.getOrNull() ?: return@withContext emptyList()
        val out = parseSubjects(items).take(limit)
        if (out.isNotEmpty()) {
            store.edit()
                .putString(key, items.toString())
                .putLong("sAt:$key", System.currentTimeMillis())
                .apply()
        }
        out
    }

    private fun parseSubjects(items: JSONArray): List<TvMetaExtra> = buildList {
        for (index in 0 until items.length()) {
            val item = items.optJSONObject(index) ?: continue
            val target = item.optJSONObject("target") ?: continue
            val kind = item.optString("target_type").ifBlank { target.optString("type") }
            if (kind != "movie" && kind != "tv") continue
            val title = target.optString("title").trim()
            if (title.isEmpty()) continue
            val pic = target.optJSONObject("pic")
            val poster = pic?.optString("large")?.takeIf { it.isNotBlank() }
                ?: pic?.optString("normal")?.takeIf { it.isNotBlank() }
                ?: target.optString("cover_url").takeIf { it.isNotBlank() }
            val rating = target.optJSONObject("rating")
            add(
                TvMetaExtra(
                    source = "豆瓣",
                    title = title,
                    year = target.optString("year").take(4).toIntOrNull()?.takeIf { it > 0 },
                    poster = poster,
                    score = rating?.optDouble("value", 0.0)?.takeIf { it > 0.0 },
                    isTV = kind == "tv",
                ),
            )
        }
    }

    /// 「重新匹配」用：把这个条目按 id 存的东西全部作废（详情 / 剧照 / credits / 热评 / 推荐）。
    /// 之前只清匹配结果，条目资料仍走 7 天缓存，按了按钮页面一模一样，看起来像没生效。
    fun clearSubjectCache(subjectId: String) {
        val id = subjectId.trim()
        if (id.isEmpty()) return
        val editor = store.edit()
        listOf("dAt:$id", "d:$id", "cr:$id", "q2:$id", "qs:$id", "rec:tv:$id", "rec:movie:$id")
            .forEach { editor.remove(it) }
        store.all.keys
            .filter { it.startsWith("st:$id:") }
            .forEach { editor.remove(it) }
        editor.apply()
    }

    /// 「重新匹配」用：清掉这部片的匹配结果与负缓存，顺手把「剧集未匹配」窗口一起清掉。
    /// 条目详情（`d:$id`）与剧照 / credits 保留，那些是按 id 存的，本身没错。
    fun clearMatch(title: String) {
        val needle = TvTitleMatch.clean(title)
        if (needle.isEmpty()) return
        val editor = store.edit()
        store.all.keys
            .filter { it.startsWith("matchAt:") || it.startsWith("missAt:") }
            .filter { it.contains(needle) }
            .forEach { key ->
                editor.remove(key)
                editor.remove(
                    if (key.startsWith("matchAt:")) key.removePrefix("matchAt:")
                    else key.removePrefix("missAt:"),
                )
            }
        editor.apply()
    }

    /// 站点自带的豆瓣 id（苹果 CMS `vod_douban_id`）直连：跳过搜索，命中率最高。
    /// `strictType`：类型已确认时，站点填错的电影版 id 不会拿来当剧集资料。
    suspend fun byId(id: String, isTV: Boolean, strictType: Boolean = false): Info? = withContext(Dispatchers.IO) {
        val subject = id.trim().takeIf { it.isNotEmpty() } ?: return@withContext null
        val info = runCatching { subjectDetail(subject, isTV, strictType) }.getOrNull() ?: return@withContext null
        info.takeIf { it.hasScore || it.intro.isNotBlank() || it.poster.isNotBlank() }
    }

    /// 豆瓣「喜欢这部电影的人 also like」：没有 TMDB Key 时右栏推荐不再空着。
    /// 返回结构复用 TMDB 的 Work，前端不用区分是谁给的。
    suspend fun recommendations(
        subjectId: String,
        isTV: Boolean,
        count: Int = 12,
    ): List<TvTmdbPeople.Work> = withContext(Dispatchers.IO) {
        val subject = subjectId.trim().takeIf { it.isNotEmpty() } ?: return@withContext emptyList()
        val key = "rec:${if (isTV) "tv" else "movie"}:$subject"
        val cachedAt = store.getLong("recAt:$key", 0L)
        if (cachedAt > 0 && System.currentTimeMillis() - cachedAt < FIELD_TTL_MS) {
            store.getString(key, null)?.let { raw ->
                runCatching { JSONArray(raw) }.getOrNull()?.let { array -> return@withContext parseRecs(array) }
            }
        }
        val kind = if (isTV) "tv" else "movie"
        val raw = runCatching {
            Net.text(
                "https://m.douban.com/rexxar/api/v2/$kind/$subject/recommendations" +
                    "?start=0&count=$count&for_mobile=1",
                mapOf(
                    "Accept" to "application/json, text/plain, */*",
                    "Referer" to "https://m.douban.com/$kind/subject/$subject/",
                    "User-Agent" to MOBILE_UA,
                ),
                6_000,
            )
        }.getOrNull() ?: return@withContext emptyList()
        val array = runCatching { JSONArray(raw) }.getOrNull() ?: return@withContext emptyList()
        store.edit().putString(key, array.toString()).putLong("recAt:$key", System.currentTimeMillis()).apply()
        parseRecs(array)
    }

    private fun parseRecs(array: JSONArray): List<TvTmdbPeople.Work> = buildList {
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            val title = item.optString("title").trim().takeIf { it.isNotEmpty() } ?: continue
            val subtitle = item.optString("card_subtitle")
            val year = Regex("""(19|20)\d{2}""").find(subtitle)?.value?.toIntOrNull()
            add(
                TvTmdbPeople.Work(
                    title = title,
                    year = year,
                    poster = item.optJSONObject("pic")?.optString("large")?.takeIf { it.isNotBlank() },
                    kind = item.optString("type").ifBlank { "movie" },
                    rating = item.optJSONObject("rating")?.optDouble("value", 0.0)?.takeIf { it > 0.0 },
                ),
            )
        }
    }

    /// 演职员（豆瓣 credits）：名字 + 职务 + 头像 + 豆瓣人物 id（点进去看全部作品要用）。
    data class Credit(val name: String, val role: String, val avatar: String, val id: String = "")

    /// 剧照：`normal` 是 600×337（16:9，做缩略图），`large` 是 1280×720（做头图）。
    data class Photo(val normal: String, val large: String)

    /// 豆瓣演职员表：`/rexxar/api/v2/{tv|movie}/{id}/credits`，条目详情里的 actors 只有名字没有头像。
    suspend fun credits(subjectId: String, isTV: Boolean): List<Credit> = withContext(Dispatchers.IO) {
        val subject = subjectId.trim().takeIf { it.isNotEmpty() } ?: return@withContext emptyList()
        val key = "cr:$subject"
        val cachedAt = store.getLong("crAt:$key", 0L)
        if (cachedAt > 0 && System.currentTimeMillis() - cachedAt < FIELD_TTL_MS) {
            store.getString(key, null)?.let { raw ->
                runCatching { JSONArray(raw) }.getOrNull()?.let { array -> return@withContext parseCredits(array) }
            }
        }
        val kind = if (isTV) "tv" else "movie"
        suspend fun fetch(type: String): JSONArray? {
            val raw = runCatching {
                Net.text(
                    "https://m.douban.com/rexxar/api/v2/$type/$subject/credits?for_mobile=1",
                    mapOf(
                        "Accept" to "application/json, text/plain, */*",
                        "Referer" to "https://m.douban.com/$type/subject/$subject/",
                        "User-Agent" to MOBILE_UA,
                    ),
                    6_000,
                )
            }.getOrNull() ?: return null
            return runCatching { JSONObject(raw).optJSONArray("items") }.getOrNull()
        }
        // 剧 / 影判错时另一端会 404：换一种再试一次，成本只有一次请求。
        val array = fetch(kind) ?: fetch(if (isTV) "movie" else "tv") ?: JSONArray()
        if (array.length() == 0) return@withContext emptyList()
        store.edit().putString(key, array.toString()).putLong("crAt:$key", System.currentTimeMillis()).apply()
        parseCredits(array)
    }

    /// 豆瓣人物作品：`/celebrity/{id}/works`，按时间倒序、电影与剧集混排。
    /// 没配 TMDB Key 或中文片名在 TMDB 搜不到时，人物页靠它拿作品；
    /// 返回值复用 `TvTmdbPeople.Work`，上层「回站内匹配」的逻辑不用写两份。
    /// 支持翻页：先拉一页，光标滑到底再补下一页（Top 演员动辄两三百部作品）。
    /// 实测这个接口单页最多只认 20 条（`count` 传 60 反而只回 18 条），所以固定 20 一页，
    /// 并用响应里的 `total` 判断还剩多少 —— 光看「这一页有没有满」会把翻页提前掐断。
    data class WorkPage(val works: List<TvTmdbPeople.Work> = emptyList(), val total: Int = 0)

    suspend fun works(celebrityId: String, limit: Int = 20, start: Int = 0): WorkPage =
        withContext(Dispatchers.IO) {
            val id = celebrityId.trim().takeIf { it.isNotEmpty() } ?: return@withContext WorkPage()
            val key = "cw:$id:$start:$limit"
            val cachedAt = store.getLong("cwAt:$key", 0L)
            if (cachedAt > 0 && System.currentTimeMillis() - cachedAt < FIELD_TTL_MS) {
                store.getString(key, null)?.let { raw ->
                    runCatching { JSONArray(raw) }.getOrNull()?.let { array ->
                        return@withContext WorkPage(parseWorks(array), store.getInt("cwTotal:$key", 0))
                    }
                }
            }
            val raw = runCatching {
                Net.text(
                    "https://m.douban.com/rexxar/api/v2/celebrity/$id/works" +
                        "?start=$start&count=$limit&sortby=time&for_mobile=1",
                    mapOf(
                        "Accept" to "application/json, text/plain, */*",
                        "Referer" to "https://m.douban.com/celebrity/$id/",
                        "User-Agent" to MOBILE_UA,
                    ),
                    8_000,
                )
            }.getOrNull() ?: return@withContext WorkPage()
            val json = runCatching { JSONObject(raw) }.getOrNull() ?: return@withContext WorkPage()
            val total = json.optInt("total", 0)
            val array = json.optJSONArray("works") ?: return@withContext WorkPage(total = total)
            if (array.length() == 0) return@withContext WorkPage(total = total)
            store.edit()
                .putString(key, array.toString())
                .putInt("cwTotal:$key", total)
                .putLong("cwAt:$key", System.currentTimeMillis())
                .apply()
            WorkPage(parseWorks(array), total)
        }

    /// 豆瓣剧照：没有 TMDB 时用它填头图轮播与分集缩略图。
    suspend fun stills(subjectId: String, isTV: Boolean, count: Int = 20): List<Photo> =
        withContext(Dispatchers.IO) {
            val subject = subjectId.trim().takeIf { it.isNotEmpty() } ?: return@withContext emptyList()
            val key = "st:$subject:$count"
            val cachedAt = store.getLong("stAt:$key", 0L)
            if (cachedAt > 0 && System.currentTimeMillis() - cachedAt < FIELD_TTL_MS) {
                store.getString(key, null)?.let { raw ->
                    runCatching { JSONArray(raw) }.getOrNull()?.let { array -> return@withContext parsePhotos(array) }
                }
            }
            val kind = if (isTV) "tv" else "movie"
            suspend fun fetch(type: String): JSONArray? {
                val raw = runCatching {
                    Net.text(
                        "https://m.douban.com/rexxar/api/v2/$type/$subject/photos" +
                            "?type=S&start=0&count=$count&for_mobile=1",
                        mapOf(
                            "Accept" to "application/json, text/plain, */*",
                            "Referer" to "https://m.douban.com/$type/subject/$subject/",
                            "User-Agent" to MOBILE_UA,
                        ),
                        6_000,
                    )
                }.getOrNull() ?: return null
                return runCatching { JSONObject(raw).optJSONArray("photos") }.getOrNull()
            }
            val array = fetch(kind) ?: fetch(if (isTV) "movie" else "tv") ?: return@withContext emptyList()
            if (array.length() == 0) return@withContext emptyList()
            store.edit().putString(key, array.toString()).putLong("stAt:$key", System.currentTimeMillis()).apply()
            parsePhotos(array)
        }

    /// 一条热评：正文 + 作者。详情页 hero 用它在资料行上方放一句「网友怎么评」。
    data class Quote(val text: String, val author: String)

    /// 豆瓣热门短评：`/rexxar/api/v2/{tv|movie}/{id}/interests?order_by=hot`。
    /// 只挑一条适合放在一行里的（长度适中、不带换行）。失败静默返回 null，那一行整行不出现。
    suspend fun hotQuote(subjectId: String, isTV: Boolean): Quote? = withContext(Dispatchers.IO) {
        val subject = subjectId.trim().takeIf { it.isNotEmpty() } ?: return@withContext null
        val key = "q2:$subject"
        val cachedAt = store.getLong("qAt:$key", 0L)
        if (cachedAt > 0 && System.currentTimeMillis() - cachedAt < FIELD_TTL_MS) {
            store.getString(key, null)?.let { raw ->
                runCatching { JSONObject(raw) }.getOrNull()?.let { cached ->
                    val text = cached.optString("t").trim()
                    if (text.isNotEmpty()) {
                        return@withContext Quote(text, cached.optString("a").trim())
                    }
                }
            }
        }
        // 剧 / 影判错时另一端会返回 404：换一种再试一次，成本只有一次请求。
        val array = interests(subject, isTV) ?: return@withContext null
        val quote = parseQuote(array) ?: return@withContext null
        store.edit()
            .putString(key, JSONObject().put("t", quote.text).put("a", quote.author).toString())
            .putLong("qAt:$key", System.currentTimeMillis())
            .apply()
        quote
    }

    /// 详情页「评论」分区用：一次取回多条热评（最多 `limit` 条），带缓存。
    /// 与 `hotQuote` 共用同一个接口，只是不再只挑一条。
    suspend fun hotQuotes(subjectId: String, isTV: Boolean, limit: Int = 3): List<Quote> =
        withContext(Dispatchers.IO) {
            val subject = subjectId.trim().takeIf { it.isNotEmpty() } ?: return@withContext emptyList()
            val key = "qs:$subject"
            val cachedAt = store.getLong("qAt:$key", 0L)
            if (cachedAt > 0 && System.currentTimeMillis() - cachedAt < FIELD_TTL_MS) {
                store.getString(key, null)?.let { raw ->
                    val list = runCatching { JSONArray(raw) }.getOrNull()?.let { parseQuotes(it, limit) }.orEmpty()
                    if (list.isNotEmpty()) return@withContext list
                }
            }
            val array = interests(subject, isTV) ?: return@withContext emptyList()
            val list = parseQuotes(array, limit)
            if (list.isNotEmpty()) {
                val json = JSONArray().apply {
                    list.forEach { put(JSONObject().put("t", it.text).put("a", it.author)) }
                }
                store.edit().putString(key, json.toString())
                    .putLong("qAt:$key", System.currentTimeMillis()).apply()
            }
            list
        }

    /// `/interests?order_by=hot` 原始数组。剧 / 影判错时另一端 404，换一种再试一次。
    private suspend fun interests(subject: String, isTV: Boolean): JSONArray? {
        suspend fun fetch(type: String): JSONArray? {
            val result = runCatching {
                Net.text(
                    "https://m.douban.com/rexxar/api/v2/$type/$subject/interests" +
                        "?start=0&count=10&order_by=hot&for_mobile=1",
                    mapOf(
                        "Accept" to "application/json, text/plain, */*",
                        "Referer" to "https://m.douban.com/$type/subject/$subject/",
                        "User-Agent" to MOBILE_UA,
                    ),
                    6_000,
                )
            }
            val raw = result.getOrNull() ?: return null
            return runCatching { JSONObject(raw).optJSONArray("interests") }.getOrNull()
        }
        return fetch(if (isTV) "tv" else "movie") ?: fetch(if (isTV) "movie" else "tv")
    }

    /// 多条短评：四星以上优先，其次三星，最后接受没打分的；字数仍限制在能读的一行到三行之间。
    private fun parseQuotes(array: JSONArray, limit: Int): List<Quote> {
        fun quoteOf(item: JSONObject): Quote? {
            val text = item.optString("comment")
                .replace(Regex("\\s+"), " ")
                .trim()
                .takeIf { it.length in 8..80 } ?: return null
            val author = item.optJSONObject("user")?.optString("name").orEmpty().trim()
            return Quote(text, author)
        }
        fun stars(item: JSONObject): Int =
            item.optJSONObject("rating")?.optInt("value", 0) ?: 0
        val out = LinkedHashSet<Quote>()
        for (floor in intArrayOf(4, 3, 0)) {
            for (index in 0 until array.length()) {
                if (out.size >= limit) return out.toList()
                val item = array.optJSONObject(index) ?: continue
                val value = stars(item)
                if (floor == 0) {
                    if (value != 0) continue
                } else if (value < floor) {
                    continue
                }
                quoteOf(item)?.let { out += it }
            }
        }
        return out.toList()
    }

    /// 挑一条能放进单行的短评：优先 4 星以上（夸的），8–60 字、把换行压成空格。
    /// 低分热评常是吐槽（「这演技认真的？」），摆在 hero 上不合适。
    private fun parseQuote(array: JSONArray): Quote? {
        fun quoteOf(item: JSONObject): Quote? {
            val text = item.optString("comment")
                .replace(Regex("\\s+"), " ")
                .trim()
                .takeIf { it.length in 8..60 } ?: return null
            val author = item.optJSONObject("user")?.optString("name").orEmpty().trim()
            return Quote(text, author)
        }
        fun stars(item: JSONObject): Int =
            item.optJSONObject("rating")?.optInt("value", 0) ?: 0
        // 先找四星以上；没有就接受没打分的热评（很多人只写评论不打星）。
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            if (stars(item) < 4) continue
            quoteOf(item)?.let { return it }
        }
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            if (stars(item) != 0) continue
            quoteOf(item)?.let { return it }
        }
        return null
    }

    private fun parseCredits(array: JSONArray): List<Credit> = buildList {
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            val name = item.optString("name").trim().takeIf { it.isNotEmpty() } ?: continue
            val role = item.optJSONArray("roles")?.optString(0)?.takeIf { it.isNotBlank() }
                ?: item.optString("character").substringBefore(' ').takeIf { it.isNotBlank() }
                ?: ""
            val avatar = item.optJSONObject("avatar")?.optString("large")
                ?.takeIf { it.isNotBlank() }.orEmpty()
            val celebrityId = item.optString("id").trim()
            add(Credit(name, role, avatar, celebrityId))
        }
    }

    private fun parseWorks(array: JSONArray): List<TvTmdbPeople.Work> = buildList {
        for (index in 0 until array.length()) {
            val work = array.optJSONObject(index)?.optJSONObject("work") ?: continue
            val title = work.optString("title").trim().takeIf { it.isNotEmpty() } ?: continue
            add(
                TvTmdbPeople.Work(
                    title = title,
                    year = work.optInt("year", 0).takeIf { it in 1888..2100 },
                    poster = work.optJSONObject("pic")?.optString("large")
                        ?.takeIf { it.isNotBlank() },
                    kind = work.optString("type").ifBlank { "movie" },
                    rating = work.optJSONObject("rating")?.optDouble("value", 0.0)
                        ?.takeIf { it > 0.0 },
                ),
            )
        }
    }

    private fun parsePhotos(array: JSONArray): List<Photo> = buildList {
        for (index in 0 until array.length()) {
            val image = array.optJSONObject(index)?.optJSONObject("image") ?: continue
            val normal = image.optJSONObject("normal")?.optString("url").orEmpty()
            val large = image.optJSONObject("large")?.optString("url").orEmpty()
            if (normal.isBlank() && large.isBlank()) continue
            add(Photo(normal = normal.ifBlank { large }, large = large.ifBlank { normal }))
        }
    }

    private fun save(key: String, info: Info) {
        store.edit()
            .putString(key, "${info.score ?: ""}|${info.votes ?: ""}|${info.subjectId ?: ""}")
            .putLong("matchAt:$key", System.currentTimeMillis())
            .apply()
    }

    private fun parseCached(raw: String): Info? {
        val parts = raw.split('|')
        if (parts.size < 2) return null
        val score = parts[0].toDoubleOrNull()
        val votes = parts[1].toIntOrNull()
        val id = parts.getOrNull(2)?.takeIf { it.isNotBlank() }
        if (score == null && votes == null) return null
        return Info(score, votes, id)
    }

    private companion object {
        /// 未匹配到的条目 10 分钟内不重复请求。
        const val MISS_TTL_MS = 10 * 60 * 1000L
        /// 身份与字段缓存 7 天。
        const val FIELD_TTL_MS = 7L * 24 * 60 * 60 * 1000
        /// 预告片直链时效短：超过 6 小时不再复用。
        const val TRAILER_TTL_MS = 6L * 60 * 60 * 1000

        const val UA =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
        const val MOBILE_UA =
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) " +
                "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    }
}