package ai.luma.android.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/// 人物搜索命中：影院搜索页「人物」分区用。
data class TMDbPerson(
    val id: Int,
    val name: String,
    val profilePath: String?,
    val knownFor: String?,
)

/// 人物作品：combined_credits.cast 里的一条（电影 / 剧集混排）。
data class TMDbCredit(
    val id: Int,
    val title: String,
    val posterPath: String?,
    val year: String?,
    val character: String?,
    val mediaType: String,
)

/// 人物页资料：简介与全部作品一次请求取回。
data class TMDbPersonDetail(
    val id: Int,
    val name: String,
    val profilePath: String?,
    val biography: String,
    val birthday: String?,
    val deathday: String?,
    val placeOfBirth: String?,
    val knownFor: String?,
    val credits: List<TMDbCredit>,
)

/// 影片 / 剧集的 TMDB 命中：详情页用它补演职员。
data class TMDbTitle(
    val id: Int,
    val title: String,
    val mediaType: String,
    val year: String?,
)

/// 榜单条目：热播 / 高分榜共用，海报与评分都从这里出。
data class TMDbHot(
    val id: Int,
    val title: String,
    val posterPath: String?,
    val rating: Double?,
    val isTV: Boolean,
    val popularity: Double,
)

/// 演职员：只取 cast 的姓名、角色与头像。
data class TMDbCast(
    val id: Int,
    val name: String,
    val character: String?,
    val profilePath: String?,
)

/// TMDB 人物只读客户端：搜索演员、读人物资料与作品。
///
/// 和 iOS 的 `MobileTMDB` 对齐，但只保留手机影院需要的两个接口：
/// Key 由调用方传入，没配 Key 的调用方直接跳过；任何网络 / 解析失败都返回空，
/// 不把异常抛给界面——人物资料只是补全，不能挡住搜索与浏览。
object TMDb {

    private const val HOST = "https://api.themoviedb.org/3"
    private const val IMAGE_HOST = "https://image.tmdb.org/t/p"

    /// 按姓名搜人：返回 TMDB 的相关度顺序，最多 20 条。
    suspend fun searchPeople(apiKey: String, query: String): List<TMDbPerson> {
        val keyword = query.trim()
        if (apiKey.isBlank() || keyword.isEmpty()) return emptyList()
        val url = "$HOST/search/person?api_key=$apiKey&language=zh-CN" +
            "&query=${URLEncoder.encode(keyword, "UTF-8")}&include_adult=false"
        val json = getJson(url) ?: return emptyList()
        val results = json.optJSONArray("results") ?: return emptyList()
        return buildList {
            for (index in 0 until results.length()) {
                val item = results.optJSONObject(index) ?: continue
                val id = item.optInt("id", 0)
                val name = text(item, "name").orEmpty()
                if (id <= 0 || name.isEmpty()) continue
                add(
                    TMDbPerson(
                        id = id,
                        name = name,
                        profilePath = imagePath(item, "profile_path"),
                        knownFor = knownForOf(item),
                    ),
                )
            }
        }
    }

    /// 人物详情：资料 + `combined_credits.cast`；作品按热度 / 上映日期倒序，最多 60 条。
    suspend fun person(apiKey: String, id: Int): TMDbPersonDetail? {
        if (apiKey.isBlank() || id <= 0) return null
        val url = "$HOST/person/$id?api_key=$apiKey&language=zh-CN" +
            "&append_to_response=combined_credits"
        val json = getJson(url) ?: return null
        val name = text(json, "name").orEmpty()
        if (name.isEmpty()) return null
        val cast = json.optJSONObject("combined_credits")?.optJSONArray("cast")
        return TMDbPersonDetail(
            id = json.optInt("id", id),
            name = name,
            profilePath = imagePath(json, "profile_path"),
            biography = text(json, "biography").orEmpty(),
            birthday = text(json, "birthday"),
            deathday = text(json, "deathday"),
            placeOfBirth = text(json, "place_of_birth"),
            knownFor = departmentLabel(text(json, "known_for_department").orEmpty()),
            credits = parseCredits(cast),
        )
    }

    /// 按片名找 TMDB 条目：优先电影 / 剧集，其次年份匹配。
    suspend fun searchTitle(apiKey: String, query: String, year: String? = null): TMDbTitle? {
        val keyword = query.trim()
        if (apiKey.isBlank() || keyword.isEmpty()) return null
        val url = "$HOST/search/multi?api_key=$apiKey&language=zh-CN" +
            "&query=${URLEncoder.encode(keyword, "UTF-8")}&include_adult=false"
        val json = getJson(url) ?: return null
        val results = json.optJSONArray("results") ?: return null
        val candidates = buildList {
            for (index in 0 until results.length()) {
                val item = results.optJSONObject(index) ?: continue
                val mediaType = text(item, "media_type").orEmpty()
                if (mediaType != "movie" && mediaType != "tv") continue
                val id = item.optInt("id", 0)
                val title = text(item, "title") ?: text(item, "name") ?: continue
                if (id <= 0) continue
                add(
                    TMDbTitle(
                        id = id,
                        title = title,
                        mediaType = mediaType,
                        year = (text(item, "release_date") ?: text(item, "first_air_date"))
                            ?.take(4),
                    ),
                )
            }
        }
        if (candidates.isEmpty()) return null
        return candidates.firstOrNull { year != null && it.year == year } ?: candidates.first()
    }

    /// 周热播：`/trending/{movie|tv}/week`，最多 20 条。
    suspend fun trending(apiKey: String, isTV: Boolean): List<TMDbHot> {
        if (apiKey.isBlank()) return emptyList()
        val type = if (isTV) "tv" else "movie"
        return parseHot(getJson("$HOST/trending/$type/week?api_key=$apiKey&language=zh-CN"), isTV)
    }

    /// 高分榜：`/movie|tv/top_rated`，最多 20 条。
    suspend fun topRated(apiKey: String, isTV: Boolean): List<TMDbHot> {
        if (apiKey.isBlank()) return emptyList()
        val type = if (isTV) "tv" else "movie"
        return parseHot(getJson("$HOST/$type/top_rated?api_key=$apiKey&language=zh-CN&page=1"), isTV)
    }

    /// 按片名补一个上映 / 首播日期：只认搜索命中里的 `release_date` / `first_air_date`。
    suspend fun releaseDate(apiKey: String, title: String): Long? {
        val keyword = title.trim()
        if (apiKey.isBlank() || keyword.isEmpty()) return null
        val url = "$HOST/search/multi?api_key=$apiKey&language=zh-CN" +
            "&query=${URLEncoder.encode(keyword, "UTF-8")}&include_adult=false"
        val results = getJson(url)?.optJSONArray("results") ?: return null
        for (index in 0 until results.length()) {
            val item = results.optJSONObject(index) ?: continue
            val mediaType = text(item, "media_type").orEmpty()
            if (mediaType != "movie" && mediaType != "tv") continue
            val raw = text(item, "release_date") ?: text(item, "first_air_date") ?: continue
            if (raw.length < 10) continue
            val parsed = runCatching {
                java.time.LocalDate.parse(raw.take(10))
                    .atStartOfDay(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli()
            }.getOrNull()
            if (parsed != null) return parsed
        }
        return null
    }

    private fun parseHot(json: JSONObject?, isTV: Boolean): List<TMDbHot> {
        val results = json?.optJSONArray("results") ?: return emptyList()
        val list = mutableListOf<TMDbHot>()
        for (index in 0 until results.length()) {
            if (list.size >= 20) break
            val item = results.optJSONObject(index) ?: continue
            val id = item.optInt("id", 0)
            val title = text(item, "title") ?: text(item, "name") ?: continue
            if (id <= 0 || title.isEmpty()) continue
            list += TMDbHot(
                id = id,
                title = title,
                posterPath = imagePath(item, "poster_path"),
                rating = item.optDouble("vote_average", 0.0).takeIf { it > 0 },
                isTV = isTV,
                popularity = item.optDouble("popularity", 0.0),
            )
        }
        return list
    }

    /// 详情页演职员：`/movie|tv/{id}/credits` 的前 20 位有姓名的演员。
    suspend fun cast(apiKey: String, id: Int, mediaType: String): List<TMDbCast> {
        if (apiKey.isBlank() || id <= 0) return emptyList()
        val type = if (mediaType == "tv") "tv" else "movie"
        val json = getJson("$HOST/$type/$id/credits?api_key=$apiKey&language=zh-CN") ?: return emptyList()
        val cast = json.optJSONArray("cast") ?: return emptyList()
        val result = mutableListOf<TMDbCast>()
        for (index in 0 until cast.length()) {
            if (result.size >= 20) break
            val item = cast.optJSONObject(index) ?: continue
            val personID = item.optInt("id", 0)
            val name = text(item, "name") ?: continue
            if (personID <= 0) continue
            result += TMDbCast(
                id = personID,
                name = name,
                character = text(item, "character"),
                profilePath = imagePath(item, "profile_path"),
            )
        }
        return result
    }

    /// TMDB 图片地址：`path` 是接口里的相对路径，`size` 与 iOS 用同一档位。
    fun image(path: String?, size: String = "w185"): String? =
        path?.trim()?.takeIf { it.isNotEmpty() && it != "null" }?.let { "$IMAGE_HOST/$size$it" }

    /// 作品排序：热度优先，其次上映 / 首播日期；没有标题的条目直接丢掉。
    private fun parseCredits(cast: JSONArray?): List<TMDbCredit> {
        if (cast == null) return emptyList()
        val ranked = mutableListOf<RankedCredit>()
        for (index in 0 until cast.length()) {
            val item = cast.optJSONObject(index) ?: continue
            val title = text(item, "title") ?: text(item, "name").orEmpty()
            if (title.isEmpty()) continue
            val date = text(item, "release_date") ?: text(item, "first_air_date").orEmpty()
            val mediaType = text(item, "media_type") ?: if (item.has("title")) "movie" else "tv"
            ranked += RankedCredit(
                popularity = item.optDouble("popularity", 0.0),
                date = date,
                credit = TMDbCredit(
                    id = item.optInt("id", 0),
                    title = title,
                    posterPath = imagePath(item, "poster_path"),
                    year = date.take(4).takeIf { it.length == 4 && it.all { char -> char.isDigit() } },
                    character = text(item, "character"),
                    mediaType = mediaType,
                ),
            )
        }
        return ranked
            .sortedWith(
                compareByDescending<RankedCredit> { it.popularity }
                    .thenByDescending { it.date },
            )
            .take(60)
            .map { it.credit }
    }

    private class RankedCredit(
        val popularity: Double,
        val date: String,
        val credit: TMDbCredit,
    )

    /// `known_for` 里的代表作名：最多两条，用「 / 」连起来。
    private fun knownForOf(item: JSONObject): String? {
        val array = item.optJSONArray("known_for") ?: return null
        val names = buildList {
            for (index in 0 until array.length()) {
                val entry = array.optJSONObject(index) ?: continue
                val title = text(entry, "title") ?: text(entry, "name").orEmpty()
                if (title.isNotEmpty()) add(title)
                if (size >= 2) break
            }
        }
        return names.takeIf { it.isNotEmpty() }?.joinToString(" / ")
    }

    /// TMDB 的部门英文名 → 中文身份；没见过的原样返回。
    private fun departmentLabel(raw: String): String? {
        val value = raw.trim()
        if (value.isEmpty()) return null
        return when (value) {
            "Acting" -> "演员"
            "Directing" -> "导演"
            "Writing" -> "编剧"
            "Production" -> "制片"
            "Sound" -> "配音"
            "Camera" -> "摄影"
            "Art" -> "美术"
            "Editing" -> "剪辑"
            else -> value
        }
    }

    /// JSON 里的图片字段是 null 时 `optString` 会给出字符串 "null"，统一在这里判空。
    private fun imagePath(obj: JSONObject, name: String): String? =
        obj.optString(name).trim().takeIf { it.isNotEmpty() && it != "null" }

    /// 文本字段：JSON null / 空串都当没有，避免把字符串 "null" 显示到界面上。
    private fun text(obj: JSONObject, name: String): String? =
        obj.optString(name).trim().takeIf { it.isNotEmpty() && it != "null" }

    /// GET 一份 JSON：10 秒连接、15 秒读取；非 2xx 或任何异常都返回 null。
    private suspend fun getJson(url: String): JSONObject? = withContext(Dispatchers.IO) {
        var connection: HttpURLConnection? = null
        try {
            connection = (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 10_000
                readTimeout = 15_000
                setRequestProperty("Accept", "application/json")
            }
            if (connection.responseCode !in 200..299) return@withContext null
            val body = connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            JSONObject(body)
        } catch (_: Exception) {
            null
        } finally {
            connection?.disconnect()
        }
    }
}