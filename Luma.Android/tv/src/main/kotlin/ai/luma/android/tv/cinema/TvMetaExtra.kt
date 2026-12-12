package ai.luma.android.tv.cinema

import android.content.Context

/// 补充源返回的统一资料结构。字段缺哪项就留空，不做默认值猜测。
data class TvMetaExtra(
    val source: String,
    val title: String,
    val year: Int? = null,
    val episodes: Int = 0,
    val poster: String? = null,
    val overview: String = "",
    val genres: List<String> = emptyList(),
    val region: String = "",
    val directors: List<String> = emptyList(),
    val actors: List<String> = emptyList(),
    val platforms: List<String> = emptyList(),
    val score: Double? = null,
    /// 集号 → 单集标题；只在集数校验通过后才会被上层使用。
    val episodeTitles: Map<Int, String> = emptyMap(),
    /// 集号 → 16:9 单集封面。
    val episodeStills: Map<Int, String> = emptyMap(),
    val isMiniDrama: Boolean = false,
    /// 搜索分组里用来标「剧 / 影」；资料源自己也说不清时留 null，不做猜测。
    val isTV: Boolean? = null,
)

/// 补充源结果的落盘缓存：值 + 写入时间，按 TTL 失效。
internal class TvMetaCache(context: Context, name: String) {

    private val store = context.getSharedPreferences(name, Context.MODE_PRIVATE)

    fun get(key: String, ttlMs: Long): String? {
        val at = store.getLong("t:$key", 0L)
        if (at <= 0 || System.currentTimeMillis() - at > ttlMs) return null
        return store.getString("v:$key", null)
    }

    fun put(key: String, value: String) {
        store.edit()
            .putLong("t:$key", System.currentTimeMillis())
            .putString("v:$key", value)
            .apply()
    }
}

/// 候选挑选：复用与 TMDB / 豆瓣相同的打分与集数校验。
internal object TvMetaPick {

    fun best(
        candidates: List<TvMetaExtra>,
        title: String,
        year: Int?,
        isTV: Boolean?,
        episodeCount: Int,
    ): TvMetaExtra? {
        val season = TvTitleMatch.seasonOf(title)
        return candidates
            .mapNotNull { candidate ->
                val score = TvTitleMatch.score(
                    candidate = candidate.title,
                    originalCandidate = "",
                    title = title,
                    querySeason = season,
                    year = year,
                    candidateYear = candidate.year,
                    candidateSeason = TvTitleMatch.seasonOf(candidate.title),
                    candidateIsTV = isTV,
                    isTV = isTV ?: true,
                    votes = 0,
                )
                if (score > 0 && TvEpisodeCheck.ok(episodeCount, candidate.episodes, season)) {
                    score to candidate
                } else {
                    null
                }
            }
            .maxByOrNull { it.first }
            ?.second
    }
}