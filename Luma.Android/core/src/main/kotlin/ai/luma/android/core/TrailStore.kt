package ai.luma.android.core

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json

/// 一条观看足迹：影视（影院 / 资源）或电视。
///
/// 与 iOS `WatchTrailEntry` 同一个用途：续看不铺在首页，收进「我的 › 观看足迹」；
/// 影视记进度与剧集，直播只记最后看过哪个台、什么时候。
@Serializable
data class TrailEntry(
    val key: String,
    val kind: String,
    val sourceID: String = "",
    val sourceName: String = "",
    /// 源站里的条目 id：影院续播要靠它回查详情与选集。
    val itemID: String = "",
    val title: String,
    val subtitle: String? = null,
    val coverURL: String = "",
    val url: String = "",
    val headers: Map<String, String> = emptyMap(),
    val episodes: List<TrailEpisode> = emptyList(),
    val index: Int = 0,
    val positionMs: Long = 0,
    val durationMs: Long = 0,
    val isLive: Boolean = false,
    val updatedAt: Long = 0,
) {
    val isFinished: Boolean
        get() = !isLive && durationMs > 0 && positionMs >= durationMs * 0.95
}

@Serializable
data class TrailEpisode(val title: String, val url: String)

/// 足迹的落盘：按 `key` 覆盖，最多留 200 条，最近的在前。
class TrailStore(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("luma.trail", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    fun all(): List<TrailEntry> {
        val raw = prefs.getString("entries", null) ?: return emptyList()
        return runCatching {
            json.decodeFromString(ListSerializer(TrailEntry.serializer()), raw)
        }.getOrDefault(emptyList()).sortedByDescending { it.updatedAt }
    }

    fun record(entry: TrailEntry) {
        val existing = all().filterNot { it.key == entry.key }
        val next = (listOf(entry) + existing).take(200)
        prefs.edit()
            .putString("entries", json.encodeToString(ListSerializer(TrailEntry.serializer()), next))
            .apply()
    }

    fun remove(key: String) {
        val next = all().filterNot { it.key == key }
        prefs.edit()
            .putString("entries", json.encodeToString(ListSerializer(TrailEntry.serializer()), next))
            .apply()
    }

    fun clear() {
        prefs.edit().remove("entries").apply()
    }
}