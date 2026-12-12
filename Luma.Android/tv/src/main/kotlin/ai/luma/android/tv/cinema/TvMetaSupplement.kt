package ai.luma.android.tv.cinema

import ai.luma.android.core.CatalogFact
import android.content.Context
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/// 补充源调度：按内容类型选链，能并行的并行跑，先拿到结果的先用。
///
/// - 番剧：哔哩哔哩 → AniList
/// - 欧美剧：TVmaze
/// - 国产剧 / 短剧 / 综艺：优酷 ∥ 爱奇艺（并行）→ B 站影视库兜底
///
/// 不再要求「源站已解析出多集」：短剧常常只有一条线路源、集数一直解析不出来，
/// 卡在 episodes>1 上会让优酷 / 爱奇艺永远不发起请求。现在只要页面判定它是剧集
/// （分类树 / 总集数 / remark / 季号任一成立）就来补，集数未知时按「不校验」处理，
/// 拿到结果后再由调用方回填。
internal class TvMetaSupplement(context: Context) {

    private val youku = TvYouku(context)
    private val iqiyi = TvIqiyi(context)
    private val bilibili = TvBilibili(context)
    private val aniList = TvAniList(context)
    private val tvmaze = TvTvmaze(context)

    /// 进程内负缓存：同一部片 10 分钟内失败过就不再反复请求，避免元数据陆续到位时重复触发。
    private val misses = mutableMapOf<String, Long>()

    /// 「重新匹配」用：把负缓存清掉，下一次会真的再请求一遍。
    fun clearMisses() {
        misses.clear()
    }

    suspend fun resolve(
        card: CinemaCard,
        episodes: Int,
        facts: List<CatalogFact>,
        aliases: List<String>,
        originalLanguage: String,
        hasTmdbEpisodeTitles: Boolean,
    ): TvMetaExtra? {
        if (hasTmdbEpisodeTitles) return null
        val missKey = "${TvTitleMatch.clean(card.title)}|$episodes"
        val lastMiss = misses[missKey]
        if (lastMiss != null && System.currentTimeMillis() - lastMiss < MISS_TTL_MS) return null
        val genres = facts.firstOrNull { it.label == "类型" }?.value.orEmpty()
        val remark = card.remark
        val isAnime = genres.contains("动画") || genres.contains("动漫") || genres.contains("番剧") ||
            remark.contains("动漫") || remark.contains("动画") || remark.contains("番剧")
        val foreign = originalLanguage.isNotBlank() && !originalLanguage.startsWith("zh")
        val result = runCatching {
            when {
                isAnime -> bilibili.search(card.title, episodes)
                    ?: aniList.search(aliases, episodes)
                foreign -> tvmaze.search(aliases, episodes)
                // 国产剧 / 短剧：优酷和爱奇艺并行，谁先给出结果就用谁。
                // 以前是「优酷没有才问爱奇艺」，优酷超时 6s 的话用户要干等两轮。
                else -> firstOf(
                    { youku.search(card.title, card.year, episodes) },
                    { iqiyi.search(card.title, card.year, episodes) },
                )
                    // B 站影视库只覆盖自家版权的剧 / 综艺（实测采买剧搜不到），放最后兜底。
                    ?: bilibili.searchFt(card.title, card.year, episodes)
            }
        }.getOrNull()
        if (result == null) misses[missKey] = System.currentTimeMillis()
        return result
    }

    /// 两路并行：先完成且非空的那一路立即返回，另一路随作用域取消。
    private suspend fun firstOf(
        a: suspend () -> TvMetaExtra?,
        b: suspend () -> TvMetaExtra?,
    ): TvMetaExtra? = coroutineScope {
        val results = Channel<TvMetaExtra?>(2)
        launch { results.send(runCatching { a() }.getOrNull()) }
        launch { results.send(runCatching { b() }.getOrNull()) }
        var picked: TvMetaExtra? = null
        repeat(2) {
            if (picked != null) return@repeat
            val next = results.receiveCatching().getOrNull() ?: return@repeat
            if (next != null) picked = next
        }
        picked
    }

    private companion object {
        const val MISS_TTL_MS = 10 * 60 * 1000L
    }
}