package ai.luma.android.tv.cinema

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/// 影院续播：按「源 id + 条目 id」记集号与秒数，落在 `luma.tv.cinema` 里。
/// 与手机端一样只在本机保存，不做跨端同步。
class TvCinemaProgressStore(context: Context) {

    private val prefs = context.getSharedPreferences("luma.tv.cinema", Context.MODE_PRIVATE)

    data class Record(
        val sourceId: String,
        val sourceName: String,
        val itemId: String,
        val title: String,
        val cover: String,
        val remark: String,
        val episodeIndex: Int,
        val episodeName: String,
        val episodeUrl: String,
        val positionMs: Long,
        val durationMs: Long,
        val episodeCount: Int,
        val updatedAt: Long,
        /// 电影 / 剧集：同名片（电影版与剧版）各记各的进度，不互相续播。
        val kind: String = "",
    ) {
        val key: String get() = TvCinemaRepository.mergeKey(title)
        val percent: Float
            get() = if (durationMs <= 0) 0f else (positionMs.toFloat() / durationMs).coerceIn(0f, 1f)
        val caption: String
            get() = buildString {
                append(episodeName.ifBlank { "第 $episodeIndex 集" })
                if (durationMs > 0) {
                    append(" · 看到 ")
                    append(formatDuration(positionMs))
                }
            }

        fun toCard(): CinemaCard = CinemaCard(
            key = key,
            title = title,
            cover = cover,
            remark = remark,
            rating = null,
            updatedAt = updatedAt,
            hits = listOf(
                CinemaHit(
                    sourceId = sourceId,
                    sourceName = sourceName,
                    itemId = itemId,
                    title = title,
                    cover = cover,
                    remark = remark,
                    episodeCount = episodeCount,
                ),
            ),
            score = 1_000.0,
            kind = CinemaKind.entries.firstOrNull { it.name == kind } ?: CinemaKind.Unknown,
        )
    }

    fun recent(limit: Int = 12): List<Record> = read()
        .filter { it.positionMs > 30_000 && it.percent < 0.95f }
        .sortedByDescending { it.updatedAt }
        .take(limit)

    fun find(sourceId: String, itemId: String): Record? =
        read().firstOrNull { it.sourceId == sourceId && it.itemId == itemId }

    /// 换源后原源那条记录还在：按片名键取回，续播集号/秒数就不会因为换源丢。
    /// 同名的电影版与剧版是两部片：知道类型时只认同类型（或旧记录没标类型）的那条。
    fun findByTitle(title: String, kind: CinemaKind = CinemaKind.Unknown): Record? = read()
        .filter {
            it.key == TvCinemaRepository.mergeKey(title) &&
                (kind == CinemaKind.Unknown || it.kind.isBlank() || it.kind == kind.name)
        }
        .maxByOrNull { it.updatedAt }

    fun save(record: Record) {
        val list = read()
            .filterNot { it.sourceId == record.sourceId && it.itemId == record.itemId }
            .toMutableList()
        if (record.positionMs > 30_000 && record.percent < 0.95f) list += record
        write(list.sortedByDescending { it.updatedAt }.take(60))
    }

    fun remove(sourceId: String, itemId: String) {
        write(read().filterNot { it.sourceId == sourceId && it.itemId == itemId })
    }

    /// 数据页：一共记了多少部片的续看进度。
    fun count(): Int = read().size

    /// 数据页「清空」：只清续看进度，收藏不动。
    fun clear() {
        prefs.edit().remove(KEY).apply()
    }

    private fun read(): List<Record> {
        val raw = prefs.getString(KEY, null) ?: return emptyList()
        val array = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        return (0 until array.length()).mapNotNull { index ->
            val item = array.optJSONObject(index) ?: return@mapNotNull null
            Record(
                sourceId = item.optString("sourceId"),
                sourceName = item.optString("sourceName"),
                itemId = item.optString("itemId"),
                title = item.optString("title"),
                cover = item.optString("cover"),
                remark = item.optString("remark"),
                episodeIndex = item.optInt("episodeIndex", 1),
                episodeName = item.optString("episodeName"),
                episodeUrl = item.optString("episodeUrl"),
                positionMs = item.optLong("positionMs"),
                durationMs = item.optLong("durationMs"),
                episodeCount = item.optInt("episodeCount"),
                updatedAt = item.optLong("updatedAt"),
                kind = item.optString("kind"),
            )
        }
    }

    private fun write(list: List<Record>) {
        val array = JSONArray()
        list.forEach { record ->
            array.put(
                JSONObject().apply {
                    put("sourceId", record.sourceId)
                    put("sourceName", record.sourceName)
                    put("itemId", record.itemId)
                    put("title", record.title)
                    put("cover", record.cover)
                    put("remark", record.remark)
                    put("episodeIndex", record.episodeIndex)
                    put("episodeName", record.episodeName)
                    put("episodeUrl", record.episodeUrl)
                    put("positionMs", record.positionMs)
                    put("durationMs", record.durationMs)
                    put("episodeCount", record.episodeCount)
                    put("updatedAt", record.updatedAt)
                    put("kind", record.kind)
                },
            )
        }
        prefs.edit().putString(KEY, array.toString()).apply()
    }

    private companion object {
        const val KEY = "progress"
    }
}

/// 收藏 / 想看：同样落 prefs，首页与详情都能读。
class TvCinemaFavoriteStore(context: Context) {

    private val prefs = context.getSharedPreferences("luma.tv.cinema", Context.MODE_PRIVATE)

    data class Item(
        val sourceId: String,
        val sourceName: String,
        val itemId: String,
        val title: String,
        val cover: String,
        val remark: String,
        val savedAt: Long,
    ) {
        fun toCard(): CinemaCard = CinemaCard(
            key = TvCinemaRepository.mergeKey(title),
            title = title,
            cover = cover,
            remark = remark,
            rating = null,
            updatedAt = savedAt,
            hits = listOf(
                CinemaHit(
                    sourceId = sourceId,
                    sourceName = sourceName,
                    itemId = itemId,
                    title = title,
                    cover = cover,
                    remark = remark,
                ),
            ),
            score = 900.0,
        )
    }

    fun all(): List<Item> {
        val raw = prefs.getString(KEY, null) ?: return emptyList()
        val array = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        return (0 until array.length()).mapNotNull { index ->
            val item = array.optJSONObject(index) ?: return@mapNotNull null
            Item(
                sourceId = item.optString("sourceId"),
                sourceName = item.optString("sourceName"),
                itemId = item.optString("itemId"),
                title = item.optString("title"),
                cover = item.optString("cover"),
                remark = item.optString("remark"),
                savedAt = item.optLong("savedAt"),
            )
        }.sortedByDescending { it.savedAt }
    }

    fun contains(sourceId: String, itemId: String): Boolean =
        all().any { it.sourceId == sourceId && it.itemId == itemId }

    /// 清空收藏：我的-收藏页「长按菜单键」用。
    fun clear() {
        prefs.edit().remove(KEY).apply()
    }

    fun toggle(item: Item): Boolean {
        val list = all().toMutableList()
        val existed = list.removeAll { it.sourceId == item.sourceId && it.itemId == item.itemId }
        if (!existed) list += item
        // 收藏和预约各算各的额度：预约攒多了不该把老收藏挤掉。
        val wishes = list.filter { it.sourceId == WISH_SOURCE_ID }
            .sortedByDescending { it.savedAt }.take(WISH_LIMIT)
        val favorites = list.filter { it.sourceId != WISH_SOURCE_ID }
            .sortedByDescending { it.savedAt }.take(FAVORITE_LIMIT)
        val array = JSONArray()
        (favorites + wishes).sortedByDescending { it.savedAt }.forEach { record ->
            array.put(
                JSONObject().apply {
                    put("sourceId", record.sourceId)
                    put("sourceName", record.sourceName)
                    put("itemId", record.itemId)
                    put("title", record.title)
                    put("cover", record.cover)
                    put("remark", record.remark)
                    put("savedAt", record.savedAt)
                },
            )
        }
        prefs.edit().putString(KEY, array.toString()).apply()
        return !existed
    }

    private companion object {
        const val KEY = "favorites"
        const val WISH_SOURCE_ID = "wish"
        const val FAVORITE_LIMIT = 100
        const val WISH_LIMIT = 40
    }
}

/// 追剧更新：每部在追的剧记一条「上次已知的总集数」，巡检拿到最新集数后算出新增。
/// 只管「源站有没有多出来」，看到第几集仍然在 `TvCinemaProgressStore` 里。
class TvCinemaUpdateStore(context: Context) {

    private val prefs = context.getSharedPreferences("luma.tv.cinema", Context.MODE_PRIVATE)

    data class Item(
        val key: String,
        val title: String,
        val cover: String,
        val sourceId: String,
        val sourceName: String,
        val itemId: String,
        val remark: String,
        /// 用户已经看到 / 已知的总集数：进详情页、播到最新时都会推到这里。
        val knownCount: Int,
        /// 巡检拿到的最新总集数。
        val latestCount: Int,
        /// 上次打开详情页时看到的集数（不是「只增不减」的基线）：
        /// 详情页用它算「较上次打开新更了几集」。
        val seenCount: Int = 0,
        /// 上次打开详情页的时间。
        val seenAt: Long = 0L,
        /// 上次打开时停在哪条源：换了源、集数本来就更多时不算「新更」。
        val seenSourceId: String = "",
        val checkedAt: Long,
        /// 巡检是从哪个源看到这么多集的：那一行点进去直接落在这条源上，
        /// 不然会「提示有 15 集，点进去这个源只有 12 集」。
        val latestSourceId: String = "",
        val latestSourceName: String = "",
        val latestItemId: String = "",
    ) {
        val fresh: Int get() = (latestCount - knownCount).coerceAtLeast(0)

        /// 首页「追剧更新」那一行的卡片：带一条真源，点进去直接可用。
        /// 不带 updatedAt：这行的时间是我们巡检的时间，不是片子更新时间，别让角标写「刚刚更新」。
        fun toCard(): CinemaCard = CinemaCard(
            key = key,
            title = title,
            cover = cover,
            remark = if (latestCount > 0) "更新至${latestCount}集" else remark,
            rating = null,
            updatedAt = null,
            hits = listOf(
                CinemaHit(
                    sourceId = latestSourceId.ifBlank { sourceId },
                    sourceName = latestSourceName.ifBlank { sourceName },
                    itemId = latestItemId.ifBlank { itemId },
                    title = title,
                    cover = cover,
                    remark = remark,
                    episodeCount = latestCount.takeIf { it > 0 },
                ),
            ),
            score = 1_000.0,
            kind = CinemaKind.Series,
            freshEpisodes = fresh,
        )
    }

    /// 有更新的排前面，其次按最近一次巡检时间。
    fun all(): List<Item> = read()
        .sortedWith(compareByDescending<Item> { it.fresh }.thenByDescending { it.checkedAt })

    fun find(key: String): Item? = read().firstOrNull { it.key == key }

    /// 记 / 推进基线：用户已经知道「一共这么多集」时调用（进详情页、播到最新）。
    /// `knownCount` 只增不减；`seenCount` 是快照，每次打开详情页覆盖，
    /// 详情页据此算「较上次打开新更了几集」。
    fun note(
        key: String,
        title: String,
        cover: String,
        sourceId: String,
        sourceName: String,
        itemId: String,
        remark: String,
        count: Int,
    ) {
        if (key.isBlank() || count <= 0) return
        val now = System.currentTimeMillis()
        val list = read().toMutableList()
        val index = list.indexOfFirst { it.key == key }
        val old = list.getOrNull(index)
        val next = Item(
            key = key,
            title = title,
            cover = cover.ifBlank { old?.cover.orEmpty() },
            sourceId = sourceId.ifBlank { old?.sourceId.orEmpty() },
            sourceName = sourceName.ifBlank { old?.sourceName.orEmpty() },
            itemId = itemId.ifBlank { old?.itemId.orEmpty() },
            remark = remark.ifBlank { old?.remark.orEmpty() },
            // 基线只增不减：换到集数更少的源时，不能把已经知道的集数「退回去」。
            knownCount = maxOf(old?.knownCount ?: 0, count),
            latestCount = maxOf(old?.latestCount ?: 0, count),
            // 打开就算看过：新集提示从这次打开重新算。
            // 同一条源不往回退：源把集数改少再改回来时，不要凭空冒出一个「新更」。
            seenCount = if (old?.seenSourceId == sourceId) maxOf(old?.seenCount ?: 0, count) else count,
            seenAt = now,
            seenSourceId = sourceId,
            checkedAt = old?.checkedAt ?: 0L,
        )
        // seenAt 每次都变，所以不要再用 old == next 提前返回：详情页一次打开只写一次，成本可接受。
        if (index >= 0) list[index] = next else list += next
        write(list.sortedByDescending { it.checkedAt }.take(LIMIT))
    }

    /// 巡检结果：只有真变多才写；顺手记住是哪条源有这么多集。
    fun found(key: String, count: Int, hit: CinemaHit) {
        if (count <= 0) return
        val list = read()
        val item = list.firstOrNull { it.key == key } ?: return
        if (count <= item.latestCount) return
        write(
            list.map {
                if (it.key == key) {
                    it.copy(
                        latestCount = count,
                        checkedAt = System.currentTimeMillis(),
                        latestSourceId = hit.sourceId,
                        latestSourceName = hit.sourceName,
                        latestItemId = hit.itemId,
                    )
                } else {
                    it
                }
            },
        )
    }

    fun remove(key: String) {
        write(read().filterNot { it.key == key })
    }

    fun clear() {
        prefs.edit().remove(KEY).apply()
    }

    private fun read(): List<Item> {
        val raw = prefs.getString(KEY, null) ?: return emptyList()
        val array = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
        return (0 until array.length()).mapNotNull { index ->
            val item = array.optJSONObject(index) ?: return@mapNotNull null
            val key = item.optString("key")
            if (key.isBlank()) return@mapNotNull null
            Item(
                key = key,
                title = item.optString("title"),
                cover = item.optString("cover"),
                sourceId = item.optString("sourceId"),
                sourceName = item.optString("sourceName"),
                itemId = item.optString("itemId"),
                remark = item.optString("remark"),
                knownCount = item.optInt("knownCount"),
                latestCount = item.optInt("latestCount"),
                seenCount = item.optInt("seenCount"),
                seenAt = item.optLong("seenAt"),
                seenSourceId = item.optString("seenSourceId"),
                checkedAt = item.optLong("checkedAt"),
                latestSourceId = item.optString("latestSourceId"),
                latestSourceName = item.optString("latestSourceName"),
                latestItemId = item.optString("latestItemId"),
            )
        }
    }

    private fun write(list: List<Item>) {
        val array = JSONArray()
        list.forEach { item ->
            array.put(
                JSONObject().apply {
                    put("key", item.key)
                    put("title", item.title)
                    put("cover", item.cover)
                    put("sourceId", item.sourceId)
                    put("sourceName", item.sourceName)
                    put("itemId", item.itemId)
                    put("remark", item.remark)
                    put("knownCount", item.knownCount)
                    put("latestCount", item.latestCount)
                    put("seenCount", item.seenCount)
                    put("seenAt", item.seenAt)
                    put("seenSourceId", item.seenSourceId)
                    put("checkedAt", item.checkedAt)
                    put("latestSourceId", item.latestSourceId)
                    put("latestSourceName", item.latestSourceName)
                    put("latestItemId", item.latestItemId)
                },
            )
        }
        prefs.edit().putString(KEY, array.toString()).apply()
    }

    private companion object {
        const val KEY = "updates"
        /// 追剧记录上限：再多也没人翻，巡检一轮也查不完。
        const val LIMIT = 60
    }
}

/// 追剧巡检节流：和预约巡检同样的 12 小时节奏，但各记各的时间。
class TvCinemaUpdateWatch(context: Context) {

    private val prefs = context.getSharedPreferences("luma.tv.cinema", Context.MODE_PRIVATE)

    fun shouldCheck(now: Long = System.currentTimeMillis()): Boolean =
        now - prefs.getLong(KEY_AT, 0L) >= INTERVAL_MS

    fun markChecked(now: Long = System.currentTimeMillis()) {
        prefs.edit().putLong(KEY_AT, now).apply()
    }

    private companion object {
        const val KEY_AT = "updateCheckedAt"
        const val INTERVAL_MS = 12 * 60 * 60 * 1000L
    }
}

/// 预约巡检节流：影院打开后最多每 12 小时扫一次「预约」条目。
/// 找到可播就给一次 Toast 提醒（电视上不做常驻服务，应用不在时不会推送）。
class TvCinemaWishWatch(context: Context) {

    private val prefs = context.getSharedPreferences("luma.tv.cinema", Context.MODE_PRIVATE)

    fun shouldCheck(now: Long = System.currentTimeMillis()): Boolean =
        now - prefs.getLong(KEY_AT, 0L) >= INTERVAL_MS

    fun markChecked(now: Long = System.currentTimeMillis()) {
        prefs.edit().putLong(KEY_AT, now).apply()
    }

    private companion object {
        const val KEY_AT = "wishCheckedAt"
        const val INTERVAL_MS = 12 * 60 * 60 * 1000L
    }
}

internal fun formatDuration(ms: Long): String {
    val total = (ms / 1000).coerceAtLeast(0)
    val hours = total / 3600
    val minutes = (total % 3600) / 60
    val seconds = total % 60
    return if (hours > 0) {
        String.format(java.util.Locale.US, "%d:%02d:%02d", hours, minutes, seconds)
    } else {
        String.format(java.util.Locale.US, "%d:%02d", minutes, seconds)
    }
}