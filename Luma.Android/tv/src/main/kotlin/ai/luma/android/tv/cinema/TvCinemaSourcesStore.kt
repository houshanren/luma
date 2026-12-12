package ai.luma.android.tv.cinema

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/// 详情页的多源列表快照：哪些源有这部片、各自多少集。
///
/// 以前每次进详情都要把全部源重新搜一遍（每源 6 秒、2 并发），结果其实和上次一样。
/// 这里按卡片 key 存一份，重开直接用；过期（7 天）或用户点「换源」才重新搜。
class TvCinemaSourcesStore(context: Context) {

    data class Entry(val hits: List<CinemaHit>, val at: Long)

    private val prefs = context.getSharedPreferences("luma.tv.cinema", Context.MODE_PRIVATE)

    fun load(key: String): Entry? = runCatching {
        if (key.isBlank()) return null
        val raw = prefs.getString(PREFIX + key, null) ?: return null
        val json = JSONObject(raw)
        val at = json.optLong("at")
        if (at <= 0L || System.currentTimeMillis() - at > TTL_MS) return null
        val hits = readHits(json.optJSONArray("hits"))
        if (hits.isEmpty()) null else Entry(hits, at)
    }.getOrNull()

    fun save(key: String, hits: List<CinemaHit>) {
        if (key.isBlank() || hits.isEmpty()) return
        val json = JSONObject()
            .put("at", System.currentTimeMillis())
            .put(
                "hits",
                JSONArray().apply {
                    hits.forEach { hit ->
                        put(
                            JSONObject()
                                .put("sourceId", hit.sourceId)
                                .put("sourceName", hit.sourceName)
                                .put("itemId", hit.itemId)
                                .put("title", hit.title)
                                .put("cover", hit.cover)
                                .put("remark", hit.remark)
                                .put("episodeCount", hit.episodeCount ?: 0)
                                .put("latencyMs", hit.latencyMs ?: 0L),
                        )
                    }
                },
            )
        prefs.edit().putString(PREFIX + key, json.toString()).apply()
        prune()
    }

    fun remove(key: String) {
        if (key.isBlank()) return
        prefs.edit().remove(PREFIX + key).apply()
    }

    private fun readHits(array: JSONArray?): List<CinemaHit> {
        if (array == null) return emptyList()
        val hits = mutableListOf<CinemaHit>()
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            val sourceId = item.optString("sourceId")
            if (sourceId.isBlank()) continue
            hits += CinemaHit(
                sourceId = sourceId,
                sourceName = item.optString("sourceName"),
                itemId = item.optString("itemId"),
                title = item.optString("title"),
                cover = item.optString("cover"),
                remark = item.optString("remark"),
                episodeCount = item.optInt("episodeCount").takeIf { count -> count > 0 },
                latencyMs = item.optLong("latencyMs").takeIf { value -> value > 0 },
            )
        }
        return hits
    }

    /// 和详情缓存一样受这台 2G 机器的限制：最多留 60 部，按最后写入时间裁。
    private fun prune() {
        val entries = prefs.all.filterKeys { it.startsWith(PREFIX) }
        if (entries.size <= MAX_DISK) return
        val editor = prefs.edit()
        entries
            .map { (key, value) ->
                key to runCatching { JSONObject(value as? String ?: "").optLong("at") }.getOrDefault(0L)
            }
            .sortedByDescending { it.second }
            .drop(MAX_DISK)
            .forEach { (key, _) -> editor.remove(key) }
        editor.apply()
    }

    private companion object {
        const val PREFIX = "detailSources."
        const val MAX_DISK = 60
        const val TTL_MS = 7L * 24 * 60 * 60 * 1000
    }
}