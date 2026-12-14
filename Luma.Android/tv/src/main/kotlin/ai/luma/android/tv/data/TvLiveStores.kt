package ai.luma.android.tv.data

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/// 与 TvPrefs 共用同一份 `luma.tv` 存储：这里只放直播模块新增的三类小状态，
/// 不改 TvPrefs 的既有结构，旧版本升级时读不到就当空。
private fun livePrefs(context: Context) = context.getSharedPreferences("luma.tv", Context.MODE_PRIVATE)

private fun readIds(raw: String?): List<String> = runCatching {
    val array = JSONArray(raw.orEmpty())
    (0 until array.length()).mapNotNull { index -> array.optString(index).takeIf { it.isNotBlank() } }
}.getOrDefault(emptyList())

private fun writeIds(context: Context, key: String, ids: List<String>) {
    runCatching {
        val array = JSONArray()
        ids.forEach { array.put(it) }
        livePrefs(context).edit().putString(key, array.toString()).apply()
    }
}

/// 频道收藏与最近观看：只存频道 id，顺序就是展示顺序。
/// 台被源删掉时由调用方按当前频道表过滤掉，这里不做清理，避免临时拉取失败把用户数据清空。
class TvChannelMarks(private val context: Context) {

    private val favoritesKey = "tv.favorites"
    private val recentsKey = "tv.recents"
    private val recentLimit = 12
    private val favoriteLimit = 60

    fun favorites(): List<String> = readIds(livePrefs(context).getString(favoritesKey, null))

    fun recents(): List<String> = readIds(livePrefs(context).getString(recentsKey, null))

    fun isFavorite(id: String): Boolean = id in favorites()

    /// 切换收藏，返回切换后的状态。
    fun toggleFavorite(id: String): Boolean {
        if (id.isBlank()) return false
        val current = favorites()
        val nowFavorite = id !in current
        val next = if (nowFavorite) {
            (listOf(id) + current).take(favoriteLimit)
        } else {
            current.filterNot { it == id }
        }
        writeIds(context, favoritesKey, next)
        return nowFavorite
    }

    /// 换台成功出画后记一笔「最近」。
    fun noteRecent(id: String) {
        if (id.isBlank()) return
        val next = (listOf(id) + recents().filterNot { it == id }).take(recentLimit)
        writeIds(context, recentsKey, next)
    }

    fun clearRecents() {
        writeIds(context, recentsKey, emptyList())
    }
}

/// 台号记忆：非央视台第一次出现时分配一个固定号，之后源合并 / 增减都不再漂。
/// 央视按台名自带号（CCTV-7 → 07），不参与分配。
class TvChannelNumbers(private val context: Context) {

    private val key = "tv.numbers"
    private val sigKey = "tv.numbers.sig"
    private val maxRecords = 2000

    /// 按清单指纹取台号：清单换版（删台 / 加线 / 改顺序）就重排一次。
    /// 台号本来是按清单顺序算出来的，沿用旧号会让电视上按数字键跳到的台和文档对不上。
    fun loadFor(signature: String): Map<String, Int> {
        val prefs = livePrefs(context)
        if (prefs.getString(sigKey, null) != signature) {
            prefs.edit().remove(key).putString(sigKey, signature).apply()
        }
        return load()
    }

    fun load(): Map<String, Int> = runCatching {
        val raw = livePrefs(context).getString(key, null)
        if (raw.isNullOrBlank()) return@runCatching emptyMap()
        val json = JSONObject(raw)
        buildMap {
            json.keys().forEach { id ->
                val number = json.optInt(id, 0)
                if (number > 0) put(id, number)
            }
        }
    }.getOrDefault(emptyMap())

    fun save(assignments: Map<String, Int>) {
        runCatching {
            val trimmed = if (assignments.size > maxRecords) {
                assignments.entries.sortedBy { it.value }.takeLast(maxRecords).associate { it.key to it.value }
            } else {
                assignments
            }
            val json = JSONObject()
            trimmed.forEach { (id, number) -> json.put(id, number) }
            livePrefs(context).edit().putString(key, json.toString()).apply()
        }
    }

    /// 源整体换过之后重排台号：否则新频道会捡旧号表里的空位，
    /// 同一组里出现 1212 / 1235 这种跳号。
    fun clear() {
        runCatching { livePrefs(context).edit().remove(key).apply() }
    }
}

/// 回看续看进度：按 programId 记播放位置，下一次点同一档直接接着看。
class TvCatchUpProgress(private val context: Context) {

    data class Mark(val positionMs: Long, val durationMs: Long, val at: Long)

    private val key = "tv.catchup.progress"
    private val keepDays = 14L * 24 * 3_600_000L
    private val maxRecords = 200

    fun get(programId: String): Mark? {
        if (programId.isBlank()) return null
        val json = read()
        val item = json.optJSONObject(programId) ?: return null
        val position = item.optLong("pos", 0L)
        val duration = item.optLong("dur", 0L)
        if (position <= 5_000L || duration <= 0L) return null
        return Mark(position, duration, item.optLong("at", 0L))
    }

    /// 一次读出所有续看位置（节目单打开时用）：逐行去问 prefs 会把 50 行变成 50 次 JSON 解析。
    fun all(): Map<String, Long> = runCatching {
        val json = read()
        buildMap {
            json.keys().forEach { id ->
                val position = json.optJSONObject(id)?.optLong("pos", 0L) ?: 0L
                if (position > 5_000L) put(id, position)
            }
        }
    }.getOrDefault(emptyMap())

    /// 记一次进度；看到片尾 30 秒内就当作看完，直接清掉。
    fun save(programId: String, positionMs: Long, durationMs: Long) {
        if (programId.isBlank() || durationMs <= 0L) return
        // 刚起播 / 换源时播放器还会报 0～几秒的位置：这时候写进去会把上次的续看位置抹成「从头」。
        if (positionMs <= 5_000L) return
        val completed = positionMs >= durationMs - 30_000L
        val json = read()
        runCatching {
            if (completed) {
                json.remove(programId)
            } else {
                json.put(
                    programId,
                    JSONObject()
                        .put("pos", positionMs.coerceAtLeast(0L))
                        .put("dur", durationMs)
                        .put("at", System.currentTimeMillis()),
                )
                prune(json)
            }
            livePrefs(context).edit().putString(key, json.toString()).apply()
        }
    }

    fun clear(programId: String) {
        if (programId.isBlank()) return
        val json = read()
        if (json.remove(programId) != null) {
            livePrefs(context).edit().putString(key, json.toString()).apply()
        }
    }

    /// 数据页：续看进度条数。
    fun count(): Int = runCatching { read().length() }.getOrDefault(0)

    /// 数据页「清空」：整份续看进度清掉。
    fun clearAll() {
        runCatching { livePrefs(context).edit().remove(key).apply() }
    }

    private fun read(): JSONObject = runCatching {
        JSONObject(livePrefs(context).getString(key, null).orEmpty())
    }.getOrDefault(JSONObject())

    private fun prune(json: JSONObject) {
        val now = System.currentTimeMillis()
        val expired = json.keys().asSequence().filter { id ->
            now - json.optJSONObject(id)?.optLong("at", 0L).orZero() > keepDays
        }.toList()
        expired.forEach { json.remove(it) }
        if (json.length() <= maxRecords) return
        json.keys().asSequence()
            .sortedBy { json.optJSONObject(it)?.optLong("at", 0L).orZero() }
            .take(json.length() - maxRecords)
            .toList()
            .forEach { json.remove(it) }
    }

    private fun Long?.orZero(): Long = this ?: 0L
}