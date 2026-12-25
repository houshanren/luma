package ai.luma.android.mobile

import android.content.Context
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/// 影院源的本地覆盖层（从 TV 端移植）：只记「哪个源被停用 / 被删除 / 上次测速多少 / 连续失败几次」，
/// 主机下发的配置一个字都不改，清掉这份偏好就等于恢复默认。
class CinemaSourcePrefs(context: Context) {

    private val prefs = context.getSharedPreferences("luma.mobile.cinema.sources", Context.MODE_PRIVATE)

    /// 源 key：主机下发的有 id，本机添加的只有地址，统一回落到 baseURL。
    fun key(id: String, baseURL: String): String = id.ifBlank { baseURL }

    // MARK: - 启停 / 删除

    fun isDisabled(key: String): Boolean = prefs.getStringSet(KEY_DISABLED, emptySet()).orEmpty().contains(key)

    fun setDisabled(key: String, disabled: Boolean) {
        val set = prefs.getStringSet(KEY_DISABLED, emptySet()).orEmpty().toMutableSet()
        if (disabled) set += key else set -= key
        prefs.edit().putStringSet(KEY_DISABLED, set).apply()
    }

    fun isRemoved(key: String): Boolean = prefs.getStringSet(KEY_REMOVED, emptySet()).orEmpty().contains(key)

    fun setRemoved(key: String, removed: Boolean) {
        val set = prefs.getStringSet(KEY_REMOVED, emptySet()).orEmpty().toMutableSet()
        if (removed) set += key else set -= key
        prefs.edit().putStringSet(KEY_REMOVED, set).apply()
    }

    /// 是否从列表里彻底隐藏（停用或删除）。
    fun isHidden(key: String): Boolean = isDisabled(key) || isRemoved(key)

    // MARK: - 测速

    fun latency(key: String): Int? = runCatching {
        JSONObject(prefs.getString(KEY_LATENCY, "{}") ?: "{}").optInt(key, -1).takeIf { it >= 0 }
    }.getOrNull()

    fun setLatency(key: String, ms: Int) {
        runCatching {
            val json = JSONObject(prefs.getString(KEY_LATENCY, "{}") ?: "{}")
            json.put(key, ms)
            prefs.edit().putString(KEY_LATENCY, json.toString()).apply()
        }
    }

    // MARK: - 健康冷却

    /// 连续失败 2 次起冷却：5 分钟 × (次数 - 1)，最多 30 分钟；成功一次立刻清零。
    fun isCoolingDown(key: String): Boolean = cooldownRemaining(key) > 0

    fun cooldownRemaining(key: String): Long {
        val record = failureRecord(key) ?: return 0
        if (record.failures < 2) return 0
        val minutes = minOf(30, 5 * (record.failures - 1))
        val until = record.at + minutes * 60_000L
        return (until - System.currentTimeMillis()).coerceAtLeast(0)
    }

    fun failureCount(key: String): Int = failureRecord(key)?.failures ?: 0

    fun recordFailure(key: String) {
        runCatching {
            val json = failuresJson()
            val record = json.optJSONObject(key)
            val count = (record?.optInt("n", 0) ?: 0) + 1
            json.put(key, JSONObject().put("n", count).put("at", System.currentTimeMillis()))
            prefs.edit().putString(KEY_FAILURES, json.toString()).apply()
        }
    }

    fun recordSuccess(key: String) {
        runCatching {
            val json = failuresJson()
            if (json.has(key)) {
                json.remove(key)
                prefs.edit().putString(KEY_FAILURES, json.toString()).apply()
            }
        }
    }

    fun clearCooldown(key: String) = recordSuccess(key)

    private data class Failure(val failures: Int, val at: Long)

    private fun failureRecord(key: String): Failure? = runCatching {
        val record = failuresJson().optJSONObject(key) ?: return@runCatching null
        Failure(record.optInt("n", 0), record.optLong("at", 0L))
    }.getOrNull()

    private fun failuresJson(): JSONObject = runCatching {
        JSONObject(prefs.getString(KEY_FAILURES, "{}") ?: "{}")
    }.getOrDefault(JSONObject())

    private companion object {
        const val KEY_DISABLED = "disabled"
        const val KEY_REMOVED = "removed"
        const val KEY_LATENCY = "latency"
        const val KEY_FAILURES = "failures"
    }
}

/// 影院源测速：只发一次 HEAD，量一次连接 + 首包时间。
/// 和 TV 端同一口径——看的是「点开详情要等多久」，不是网站首页多大。
object CinemaSourceProbe {

    private const val USER_AGENT =
        "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/124.0 Mobile Safari/537.36"

    suspend fun measure(baseURL: String): Int? = withContext(Dispatchers.IO) {
        runCatching {
            val url = URL(baseURL)
            val connection = (url.openConnection() as HttpURLConnection).apply {
                connectTimeout = 4_000
                readTimeout = 4_000
                requestMethod = "HEAD"
                instanceFollowRedirects = true
                setRequestProperty("User-Agent", USER_AGENT)
            }
            try {
                val started = System.currentTimeMillis()
                val code = connection.responseCode
                val cost = (System.currentTimeMillis() - started).toInt()
                // 4xx 也说明主机活着（路径可能不对），只有连不上 / 5xx 才算失败。
                if (code in 200..499) cost else null
            } finally {
                connection.disconnect()
            }
        }.getOrNull()
    }
}