package ai.luma.android.tv.cinema

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/// 影院聚合结果的磁盘缓存：首页与各栏目第一页各存一份。
///
/// 这台机器冷启动要十几秒，十个源又不可能同时在线；先把上次的片单铺出来，
/// 再后台刷新，用户看到的就不是「正在合并…」而是一屏能点的海报。
/// 卡片按 key 去重存一份，栏目只存 key 列表，避免同一个片子重复占磁盘。
class TvCinemaCacheStore(context: Context) {

    private val prefs = context.getSharedPreferences("luma.tv.cinema", Context.MODE_PRIVATE)

    fun saveHome(home: CinemaHome) {
        val json = JSONObject()
            .put("at", System.currentTimeMillis())
            .put("failed", home.failedSources)
            .put("hero", JSONArray(home.hero.map { it.key }))
            .put("cards", cardsJson(home.hero + home.rails.flatMap { it.cards }))
            .put(
                "rails",
                JSONArray().apply {
                    home.rails.forEach { rail ->
                        put(
                            JSONObject()
                                .put("kind", rail.kind.name)
                                .put("subtitle", rail.subtitle)
                                .put("keys", JSONArray(rail.cards.map { it.key })),
                        )
                    }
                },
            )
        prefs.edit().putString(KEY_HOME, json.toString()).apply()
    }

    fun loadHome(): CinemaHome? = runCatching {
        val raw = prefs.getString(KEY_HOME, null) ?: return null
        val json = JSONObject(raw)
        val cards = readCards(json.optJSONArray("cards"))
        val hero = readKeys(json.optJSONArray("hero")).mapNotNull { cards[it] }
        val rails = mutableListOf<CinemaRail>()
        val array = json.optJSONArray("rails") ?: JSONArray()
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            val kind = CinemaRailKind.entries.firstOrNull { it.name == item.optString("kind") } ?: continue
            val list = readKeys(item.optJSONArray("keys")).mapNotNull { cards[it] }
            if (list.isNotEmpty()) rails += CinemaRail(kind, item.optString("subtitle"), list)
        }
        if (hero.isEmpty() && rails.isEmpty()) null
        else CinemaHome(hero, rails, json.optInt("failed"))
    }.getOrNull()

    fun saveChannel(channel: CinemaChannel, cards: List<CinemaCard>) {
        if (cards.isEmpty()) return
        prefs.edit()
            .putString(keyChannel(channel), cardsJson(cards).toString())
            .apply()
    }

    fun loadChannel(channel: CinemaChannel): List<CinemaCard>? = runCatching {
        val raw = prefs.getString(keyChannel(channel), null) ?: return null
        val map = readCards(JSONArray(raw))
        map.values.toList().takeIf { it.isNotEmpty() }
    }.getOrNull()

    /// 冷启动落点：上次退出时正停在详情页的那部片。
    /// 只留一张卡（详情栈最底层那部），退回片单就清掉 —— 下次才不会莫名打开一部老片。
    data class Spot(val section: String, val card: CinemaCard)

    fun saveSpot(section: String, card: CinemaCard) {
        prefs.edit()
            .putString(
                KEY_SPOT,
                JSONObject()
                    .put("section", section)
                    .put("cards", cardsJson(listOf(card)))
                    .toString(),
            )
            .apply()
    }

    fun loadSpot(): Spot? = runCatching {
        val raw = prefs.getString(KEY_SPOT, null) ?: return null
        val json = JSONObject(raw)
        val card = readCards(json.optJSONArray("cards")).values.firstOrNull() ?: return null
        Spot(json.optString("section"), card)
    }.getOrNull()

    fun clearSpot() {
        prefs.edit().remove(KEY_SPOT).apply()
    }

    /// 「我的 › 播放与缓存」里要显示占用与条数。
    fun sizeBytes(): Long = listOf(KEY_HOME) .plus(CinemaChannel.entries.map { keyChannel(it) })
        .sumOf { key -> prefs.getString(key, null)?.toByteArray()?.size?.toLong() ?: 0L }

    fun entryCount(): Int = CinemaChannel.entries.count { prefs.contains(keyChannel(it)) } +
        if (prefs.contains(KEY_HOME)) 1 else 0

    fun clear(): Long {
        val before = sizeBytes()
        prefs.edit().apply {
            remove(KEY_HOME)
            remove(KEY_SPOT)
            CinemaChannel.entries.forEach { remove(keyChannel(it)) }
        }.apply()
        return before
    }

    private fun cardsJson(cards: List<CinemaCard>): JSONArray {
        val seen = LinkedHashSet<String>()
        val array = JSONArray()
        cards.forEach { card ->
            if (!seen.add(card.key)) return@forEach
            array.put(
                JSONObject()
                    .put("key", card.key)
                    .put("title", card.title)
                    .put("cover", card.cover)
                    .put("remark", card.remark)
                    .put("rating", card.rating ?: JSONObject.NULL)
                    .put("updatedAt", card.updatedAt ?: 0L)
                    .put("score", card.score)
                    .put("typeName", card.typeName)
                    .put("kind", card.kind.name)
                    .put("metaOnly", card.metaOnly)
                    .put("externalRating", card.externalRating ?: JSONObject.NULL)
                    .put("externalSource", card.externalSource)
                    .put(
                        "hits",
                        JSONArray().apply {
                            card.hits.forEach { hit ->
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
                    ),
            )
        }
        return array
    }

    private fun readCards(array: JSONArray?): Map<String, CinemaCard> {
        if (array == null) return emptyMap()
        val map = LinkedHashMap<String, CinemaCard>()
        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            val key = item.optString("key")
            if (key.isEmpty()) continue
            val hits = mutableListOf<CinemaHit>()
            val hitArray = item.optJSONArray("hits") ?: JSONArray()
            for (h in 0 until hitArray.length()) {
                val hit = hitArray.optJSONObject(h) ?: continue
                hits += CinemaHit(
                    sourceId = hit.optString("sourceId"),
                    sourceName = hit.optString("sourceName"),
                    itemId = hit.optString("itemId"),
                    title = hit.optString("title"),
                    cover = hit.optString("cover"),
                    remark = hit.optString("remark"),
                    episodeCount = hit.optInt("episodeCount").takeIf { it > 0 },
                    latencyMs = hit.optLong("latencyMs").takeIf { it > 0 },
                )
            }
            if (hits.isEmpty()) continue
            val typeName = item.optString("typeName")
            map[key] = CinemaCard(
                key = key,
                title = item.optString("title"),
                cover = item.optString("cover"),
                remark = item.optString("remark"),
                rating = item.optDouble("rating").takeIf { !item.isNull("rating") && it > 0 },
                updatedAt = item.optLong("updatedAt").takeIf { it > 0 },
                hits = hits,
                score = item.optDouble("score"),
                typeName = typeName,
                // 旧缓存没有 kind：按类型名补一次，不让升级后的第一次启动把电影当剧集。
                kind = CinemaKind.entries.firstOrNull { it.name == item.optString("kind") }
                    ?: CinemaKinds.ofTypeName(typeName),
                metaOnly = item.optBoolean("metaOnly"),
                externalRating = item.optDouble("externalRating")
                    .takeIf { !item.isNull("externalRating") && it > 0 },
                externalSource = item.optString("externalSource"),
            )
        }
        return map
    }

    private fun readKeys(array: JSONArray?): List<String> {
        if (array == null) return emptyList()
        return (0 until array.length()).mapNotNull { array.optString(it).takeIf { key -> key.isNotBlank() } }
    }

    private fun keyChannel(channel: CinemaChannel) = "channel.${channel.name}"

    private companion object {
        const val KEY_HOME = "cache.home"
        const val KEY_SPOT = "cache.spot"
    }
}