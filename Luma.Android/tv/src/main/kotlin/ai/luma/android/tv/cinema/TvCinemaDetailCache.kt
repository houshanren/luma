package ai.luma.android.tv.cinema

import android.content.Context
import ai.luma.android.core.CatalogDetail
import ai.luma.android.core.CatalogEpisode
import ai.luma.android.core.CatalogFact
import ai.luma.android.core.CatalogItem
import org.json.JSONArray
import org.json.JSONObject

/// 详情页缓存：同一部片反复进出详情、或者多源竞速时，不必每次重抓同一份 HTML。
/// 内存 LRU 先命中；落盘 20 分钟过期，重启后最近看过的片仍能秒开。
class TvCinemaDetailCache(context: Context) {

    private data class Entry(val detail: CatalogDetail, val at: Long)

    private val prefs = context.getSharedPreferences("luma.tv.cinema.detail", Context.MODE_PRIVATE)
    private val memory = object : LinkedHashMap<String, Entry>(MAX_MEMORY, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Entry>?): Boolean =
            size > MAX_MEMORY
    }

    fun get(sourceId: String, itemId: String): CatalogDetail? {
        val key = keyOf(sourceId, itemId)
        val now = System.currentTimeMillis()
        synchronized(memory) {
            memory[key]?.let { entry ->
                if (now - entry.at <= TTL_MS) return entry.detail
                // 过期但还没到「旧数据」上限：留在内存里给 peek 用。
                if (now - entry.at > MAX_STALE_MS) memory.remove(key)
            }
        }
        val raw = prefs.getString(key, null) ?: return null
        val json = runCatching { JSONObject(raw) }.getOrNull() ?: return null
        val at = json.optLong("at")
        // 过期不删盘：详情页还可以先用旧数据渲染，再后台刷新。
        if (now - at > TTL_MS) return null
        val detail = runCatching { readDetail(json.optJSONObject("detail")) }.getOrNull() ?: return null
        synchronized(memory) { memory[key] = Entry(detail, at) }
        return detail
    }

    /// 旧缓存：渲染不等刷新。过期不代表不能看，12 小时内先铺出来，
    /// 真正的网络刷新由详情页在后台完成。
    fun peek(sourceId: String, itemId: String): CatalogDetail? {
        val key = keyOf(sourceId, itemId)
        val now = System.currentTimeMillis()
        synchronized(memory) {
            memory[key]?.let { entry ->
                if (now - entry.at <= MAX_STALE_MS) return entry.detail
            }
        }
        val raw = prefs.getString(key, null) ?: return null
        val json = runCatching { JSONObject(raw) }.getOrNull() ?: return null
        val at = json.optLong("at")
        if (now - at > MAX_STALE_MS) return null
        val detail = runCatching { readDetail(json.optJSONObject("detail")) }.getOrNull() ?: return null
        synchronized(memory) { memory[key] = Entry(detail, at) }
        return detail
    }

    /// 缓存年龄（毫秒）：没有缓存或已超出旧快照上限时返回 null。
    /// 详情页用它给「已显示上次详情」标一句「数据来自 N 天前」。
    fun ageMs(sourceId: String, itemId: String): Long? {
        val key = keyOf(sourceId, itemId)
        val now = System.currentTimeMillis()
        synchronized(memory) {
            memory[key]?.let { entry ->
                if (now - entry.at <= MAX_STALE_MS) return now - entry.at
            }
        }
        val raw = prefs.getString(key, null) ?: return null
        val at = runCatching { JSONObject(raw).optLong("at") }.getOrDefault(0L)
        if (at <= 0L || now - at > MAX_STALE_MS) return null
        return now - at
    }

    fun put(sourceId: String, itemId: String, detail: CatalogDetail) {
        val key = keyOf(sourceId, itemId)
        val now = System.currentTimeMillis()
        synchronized(memory) { memory[key] = Entry(detail, now) }
        val json = JSONObject()
            .put("at", now)
            .put("detail", writeDetail(detail))
        prefs.edit().putString(key, json.toString()).apply()
        prune(now)
    }

    fun clear() {
        synchronized(memory) { memory.clear() }
        prefs.edit().clear().apply()
    }

    /// 丢掉单条缓存：源站详情「有页面但没片源」时不能把它当有效数据留着，
    /// 否则一次偶发的空结果会被当成 20 分钟内的新数据，怎么重进都还是 0 集。
    fun remove(sourceId: String, itemId: String) {
        val key = keyOf(sourceId, itemId)
        synchronized(memory) { memory.remove(key) }
        prefs.edit().remove(key).apply()
    }

    /// 过期 + 超量一起清：这台机器只有 2G 内存，SharedPreferences 不能无限长大。
    private fun prune(now: Long) {
        val all = prefs.all
        val alive = mutableListOf<Pair<String, Long>>()
        var editor = prefs.edit()
        var changed = false
        all.forEach { (key, value) ->
            if (!key.startsWith(PREFIX)) return@forEach
            val at = runCatching { JSONObject(value as? String ?: "").optLong("at") }.getOrDefault(0L)
            if (now - at > MAX_STALE_MS) {
                editor.remove(key)
                changed = true
            } else {
                alive += key to at
            }
        }
        alive.sortedByDescending { it.second }.drop(MAX_DISK).forEach { (key, _) ->
            editor.remove(key)
            changed = true
        }
        if (changed) editor.apply()
    }

    private fun writeDetail(detail: CatalogDetail): JSONObject = JSONObject()
        .put(
            "item",
            JSONObject()
                .put("id", detail.item.id)
                .put("title", detail.item.title)
                .put("coverURL", detail.item.coverURL)
                .put("remark", detail.item.remark)
                .put("publishedAtMs", detail.item.publishedAtMs ?: JSONObject.NULL)
                .put("typeName", detail.item.typeName)
                .put("area", detail.item.area),
        )
        .put(
            "episodes",
            JSONArray().apply {
                detail.episodes.forEach { episode ->
                    put(
                        JSONObject()
                            .put("index", episode.index)
                            .put("name", episode.name ?: JSONObject.NULL)
                            .put("url", episode.url),
                    )
                }
            },
        )
        .put("synopsis", detail.synopsis)
        .put(
            "facts",
            JSONArray().apply {
                detail.facts.forEach { fact ->
                    put(JSONObject().put("label", fact.label).put("value", fact.value))
                }
            },
        )
        .put("aka", detail.aka)
        .put("blurb", detail.blurb)
        .put("rating", detail.rating ?: JSONObject.NULL)
        .put("ratingCount", detail.ratingCount ?: JSONObject.NULL)
        .put("duration", detail.duration)
        .put("releaseDate", detail.releaseDate)
        .put("totalEpisodes", detail.totalEpisodes ?: JSONObject.NULL)
        .put("isEnd", detail.isEnd ?: JSONObject.NULL)
        .put("updateWeekday", detail.updateWeekday)
        .put("backdropURL", detail.backdropURL)
        .put("stills", JSONArray(detail.stills))
        .put("doubanId", detail.doubanId)
        .put("doubanScore", detail.doubanScore ?: JSONObject.NULL)
        .put("tags", JSONArray(detail.tags))

    private fun readDetail(json: JSONObject?): CatalogDetail? {
        val itemJson = json?.optJSONObject("item") ?: return null
        val item = CatalogItem(
            id = itemJson.optString("id"),
            title = itemJson.optString("title"),
            coverURL = itemJson.optString("coverURL"),
            remark = itemJson.optString("remark"),
            publishedAtMs = itemJson.optLong("publishedAtMs").takeIf { it > 0 && !itemJson.isNull("publishedAtMs") },
            typeName = itemJson.optString("typeName"),
            area = itemJson.optString("area"),
        )
        val episodes = mutableListOf<CatalogEpisode>()
        val episodeArray = json.optJSONArray("episodes") ?: JSONArray()
        for (index in 0 until episodeArray.length()) {
            val episode = episodeArray.optJSONObject(index) ?: continue
            episodes += CatalogEpisode(
                index = episode.optInt("index"),
                name = if (episode.isNull("name")) null else episode.optString("name"),
                url = episode.optString("url"),
            )
        }
        val facts = mutableListOf<CatalogFact>()
        val factArray = json.optJSONArray("facts") ?: JSONArray()
        for (index in 0 until factArray.length()) {
            val fact = factArray.optJSONObject(index) ?: continue
            facts += CatalogFact(fact.optString("label"), fact.optString("value"))
        }
        if (item.id.isBlank()) return null
        return CatalogDetail(
            item = item,
            episodes = episodes,
            synopsis = json.optString("synopsis"),
            facts = facts,
            aka = json.optString("aka"),
            blurb = json.optString("blurb"),
            rating = if (json.isNull("rating")) null else json.optDouble("rating").takeIf { it > 0 },
            ratingCount = if (json.isNull("ratingCount")) null else json.optInt("ratingCount").takeIf { it > 0 },
            duration = json.optString("duration"),
            releaseDate = json.optString("releaseDate"),
            totalEpisodes = if (json.isNull("totalEpisodes")) null else json.optInt("totalEpisodes").takeIf { it > 0 },
            isEnd = if (json.isNull("isEnd")) null else json.optBoolean("isEnd"),
            updateWeekday = json.optString("updateWeekday"),
            backdropURL = json.optString("backdropURL"),
            stills = strings(json.optJSONArray("stills")),
            doubanId = json.optString("doubanId"),
            doubanScore = if (json.isNull("doubanScore")) null else json.optDouble("doubanScore").takeIf { it > 0 },
            tags = strings(json.optJSONArray("tags")),
        )
    }

    private fun strings(array: JSONArray?): List<String> {
        if (array == null) return emptyList()
        return (0 until array.length()).mapNotNull { array.optString(it).takeIf { value -> value.isNotBlank() } }
    }

    private fun keyOf(sourceId: String, itemId: String): String = PREFIX + fnv1a64("$sourceId|$itemId")

    private fun fnv1a64(value: String): String {
        var hash = -0x340d631b7bdddcdbL
        value.toByteArray().forEach { byte ->
            hash = hash xor (byte.toLong() and 0xff)
            hash *= 0x100000001b3L
        }
        return java.lang.Long.toHexString(hash)
    }

    private companion object {
        const val PREFIX = "d."
        const val MAX_MEMORY = 16
        const val MAX_DISK = 40
        /// 20 分钟内的详情直接当「新数据」用，不再发请求。
        const val TTL_MS = 20 * 60 * 1000L
        /// 旧详情 7 天内都还能「先铺出来再后台刷新」：这就是详情快照，
        /// 进详情不用再对着骨架等，也不用额外存一份结构。
        const val MAX_STALE_MS = 7L * 24 * 60 * 60 * 1000
    }
}