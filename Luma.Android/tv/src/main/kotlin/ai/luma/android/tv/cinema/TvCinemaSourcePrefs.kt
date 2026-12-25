package ai.luma.android.tv.cinema

import ai.luma.android.core.HostCatalogSource
import android.content.Context

/// 源 key：主机下发的才有 id，内置源只有地址，统一回落到 baseURL。
internal val HostCatalogSource.key: String get() = id.ifBlank { baseURL }

/// 源管理页的一行。地址不下发到界面：电视上看域名对「这条源现在好不好用」没有帮助。
data class CinemaManagedSource(
    val id: String,
    val name: String,
    val baseUrl: String,
    val kind: String,
    val enabled: Boolean,
    val removed: Boolean,
    val latencyMs: Long?,
)

/// 一键自愈的结果：让源管理页能说清「查了几条、救回几条、换址几条、摘掉几条、首选换成了谁」。
data class CinemaHealReport(
    val checked: Int,
    val revived: Int,
    val disabled: Int,
    val pinned: String?,
    val retargeted: Int = 0,
)

/// 影院源的本地覆盖层：只记「哪个源被停用 / 被删掉 / 上次测速多少 / 自愈修好的接口地址」，
/// 主机下发的配置一个字都不改，清掉这份偏好就等于恢复默认。
class TvCinemaSourcePrefs(context: Context) {

    private val prefs = context.getSharedPreferences("luma.tv.cinema.sources", Context.MODE_PRIVATE)

    fun isDisabled(key: String): Boolean = disabled().contains(key)

    fun isRemoved(key: String): Boolean = removed().contains(key)

    fun setDisabled(key: String, disabled: Boolean) {
        val next = disabled().toMutableSet()
        if (disabled) next += key else next -= key
        prefs.edit().putStringSet(KEY_DISABLED, next).apply()
    }

    fun setRemoved(key: String, removed: Boolean) {
        val next = removed().toMutableSet()
        if (removed) next += key else next -= key
        prefs.edit().putStringSet(KEY_REMOVED, next).apply()
    }

    fun latency(key: String): Long? =
        prefs.getLong("$PREFIX_LATENCY$key", 0L).takeIf { it > 0L }

    fun setLatency(key: String, ms: Long?) {
        val editor = prefs.edit()
        if (ms == null) editor.remove("$PREFIX_LATENCY$key") else editor.putLong("$PREFIX_LATENCY$key", ms)
        editor.apply()
    }

    /// 详情实测耗时：竞速排序用，和首页测速分开，避免把整页详情解析时间
    /// 混进「源站延迟」的展示口径。
    fun detailLatency(key: String): Long? =
        prefs.getLong("$PREFIX_DETAIL_LATENCY$key", 0L).takeIf { it > 0L }

    fun setDetailLatency(key: String, ms: Long?) {
        val editor = prefs.edit()
        if (ms == null) editor.remove("$PREFIX_DETAIL_LATENCY$key")
        else editor.putLong("$PREFIX_DETAIL_LATENCY$key", ms)
        editor.apply()
    }

    /// 最近一次请求失败的时间：冷却期内把这个源排到最后，别让它继续占交互名额。
    /// 按用途分开记：首页成功不该把「详情一直失败」的源重新提上来。
    fun markFailure(key: String, scope: String = SCOPE_DETAIL, at: Long = System.currentTimeMillis()) {
        prefs.edit().putLong(failureKey(key, scope), at).apply()
        noteResult(key, ok = false, scope = scope)
    }

    fun clearFailure(key: String, scope: String = SCOPE_DETAIL) {
        prefs.edit().remove(failureKey(key, scope)).apply()
        noteResult(key, ok = true, scope = scope)
    }

    /// 最近若干次请求的结果，'0' 成功 / '1' 失败，越靠右越新。
    /// 只记「冷却中」看不出这条线长期稳不稳，换源面板要靠这串样本算失败率。
    fun recent(key: String, scope: String = SCOPE_DETAIL): String =
        prefs.getString("$PREFIX_RECENT$scope$key", "").orEmpty()

    /// 近期失败次数 / 样本数；还没有样本时返回 null（界面据此不加标签）。
    fun recentFailures(key: String, scope: String = SCOPE_DETAIL): Pair<Int, Int>? {
        val sample = recent(key, scope)
        if (sample.isEmpty()) return null
        return sample.count { it == '1' } to sample.length
    }

    private fun noteResult(key: String, ok: Boolean, scope: String) {
        val next = (recent(key, scope) + if (ok) "0" else "1").takeLast(RECENT_LIMIT)
        prefs.edit().putString("$PREFIX_RECENT$scope$key", next).apply()
    }

    /// 首页抓取的失败与恢复：和详情失败分开记，互不清除。
    fun markHomeFailure(key: String, at: Long = System.currentTimeMillis()) =
        markFailure(key, SCOPE_HOME, at)

    fun clearHomeFailure(key: String) = clearFailure(key, SCOPE_HOME)

    fun isCoolingDown(key: String, now: Long = System.currentTimeMillis()): Boolean =
        FAILURE_SCOPES.any { scope ->
            now - prefs.getLong(failureKey(key, scope), 0L) in 1 until FAILURE_COOLDOWN_MS
        }

    /// 当前冷却中的源集合：排序时一次算好，避免比较器里反复读偏好。
    fun coolingSources(now: Long = System.currentTimeMillis()): Set<String> =
        prefs.all.keys
            .asSequence()
            .filter { it.startsWith(PREFIX_FAILED) }
            .mapNotNull { stored ->
                val scope = FAILURE_SCOPES.firstOrNull { stored.startsWith(PREFIX_FAILED + it) }
                scope?.let { stored.removePrefix(PREFIX_FAILED + it) }
            }
            .filter { isCoolingDown(it, now) }
            .toSet()

    private fun failureKey(key: String, scope: String): String = "$PREFIX_FAILED$scope$key"

    /// 恢复默认：停用、删除、测速结果、改名改址、置顶全清。
    fun clear() {
        val editor = prefs.edit()
        prefs.all.keys.forEach { key ->
            if (key.startsWith(PREFIX_LATENCY) || key.startsWith(PREFIX_NAME) ||
                key.startsWith(PREFIX_BASE) || key.startsWith(PREFIX_API) ||
                key.startsWith(PREFIX_FAILED) || key.startsWith(PREFIX_RECENT) ||
                key.startsWith(PREFIX_DETAIL_LATENCY) ||
                key == KEY_DISABLED || key == KEY_REMOVED || key == KEY_PINNED
            ) {
                editor.remove(key)
            }
        }
        editor.apply()
    }

    /// 编辑源：只覆盖名字与地址，主机下发的配置不动。
    fun nameOverride(key: String): String? = prefs.getString("$PREFIX_NAME$key", null)

    fun baseOverride(key: String): String? = prefs.getString("$PREFIX_BASE$key", null)

    /// 自愈换址：某个源在别的接口地址上测通了，把可用接口记下来，下次直接走它。
    fun apiOverride(key: String): String? = prefs.getString("$PREFIX_API$key", null)

    fun setApiOverride(key: String, apiBase: String?) {
        val editor = prefs.edit()
        if (apiBase.isNullOrBlank()) editor.remove("$PREFIX_API$key") else editor.putString("$PREFIX_API$key", apiBase)
        editor.apply()
    }

    fun setOverride(key: String, name: String?, baseURL: String?) {
        val editor = prefs.edit()
        if (name.isNullOrBlank()) editor.remove("$PREFIX_NAME$key") else editor.putString("$PREFIX_NAME$key", name)
        if (baseURL.isNullOrBlank()) editor.remove("$PREFIX_BASE$key") else editor.putString("$PREFIX_BASE$key", baseURL)
        editor.apply()
    }

    /// 置顶：优先参与解析的源。
    fun pinned(): String? = prefs.getString(KEY_PINNED, null)

    fun setPinned(key: String?) {
        val editor = prefs.edit()
        if (key.isNullOrBlank()) editor.remove(KEY_PINNED) else editor.putString(KEY_PINNED, key)
        editor.apply()
    }

    private fun disabled(): Set<String> = prefs.getStringSet(KEY_DISABLED, emptySet()).orEmpty()

    private fun removed(): Set<String> = prefs.getStringSet(KEY_REMOVED, emptySet()).orEmpty()

    private companion object {
        const val KEY_DISABLED = "disabled"
        const val KEY_REMOVED = "removed"
        const val KEY_PINNED = "pinned"
        const val PREFIX_LATENCY = "latency."
        const val PREFIX_DETAIL_LATENCY = "detailLatency."
        const val PREFIX_NAME = "name."
        const val PREFIX_BASE = "base."
        const val PREFIX_API = "api."
        const val PREFIX_FAILED = "failed."
        const val PREFIX_RECENT = "recent."
        /// 失败率只看最近 10 次：再往前的结果对「现在这条线还稳不稳」没有参考价值。
        const val RECENT_LIMIT = 10
        const val SCOPE_DETAIL = "detail."
        const val SCOPE_HOME = "home."
        val FAILURE_SCOPES = listOf(SCOPE_DETAIL, SCOPE_HOME)
        const val FAILURE_COOLDOWN_MS = 10 * 60 * 1000L
    }
}