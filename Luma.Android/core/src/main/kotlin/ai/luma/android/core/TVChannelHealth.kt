package ai.luma.android.core

import android.content.Context
import android.content.SharedPreferences
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import org.json.JSONArray
import org.json.JSONObject

/// 频道健康档案（手机端最小移植）：记录每条频道连续起播失败次数，
/// 连续失败到 `HIDE_AFTER` 次就从频道列表里自动隐藏，成功出画一次即清零。
/// 本机断网时所有台都会失败，那种情况不记失败，避免把整张列表误伤成「全部失效」。
///
/// 与 TV 端 `TvChannelHealth` 语义一致；这里用单例 + `ready(context)` 注入上下文，
/// 因为手机端调用点（Compose 界面 / 播放器）不各自持有实例。
object TVChannelHealth {

    const val HIDE_AFTER = 3
    private const val MAX_RECORDS = 1200
    private const val PREFS = "luma.tv.health"
    private const val KEY_FAILURES = "failures"

    private val lock = Any()
    private var appContext: Context? = null
    private var store: SharedPreferences? = null
    private val failures: MutableMap<String, Int> = mutableMapOf()
    private val hidden: MutableSet<String> = mutableSetOf()

    /// 绑定应用上下文并从磁盘载入档案；重复调用无副作用。
    fun ready(context: Context) {
        synchronized(lock) {
            if (store != null) return
            val application = context.applicationContext
            appContext = application
            store = application.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            read()
        }
    }

    fun isHidden(id: String): Boolean = synchronized(lock) { id.isNotBlank() && id in hidden }

    fun failures(id: String): Int = synchronized(lock) { failures[id] ?: 0 }

    /// 记一次失败；本次刚好越过阈值、频道被隐藏时返回 true。
    fun recordFailure(id: String): Boolean {
        if (id.isBlank()) return false
        // 本机断网时所有台都会失败：这种情况不能把频道当成失效源从列表里删掉。
        if (!networkAvailable()) return false
        synchronized(lock) {
            val next = (failures[id] ?: 0) + 1
            failures[id] = next
            val newlyHidden = next >= HIDE_AFTER && hidden.add(id)
            trim()
            write()
            return newlyHidden
        }
    }

    /// 成功出画一次：失败计数与隐藏状态一起清零。
    fun recordSuccess(id: String) {
        if (id.isBlank()) return
        synchronized(lock) {
            // 已经因失败隐藏的台：只有重试成功才算恢复，这里一并清掉。
            if (failures.remove(id) != null || hidden.remove(id)) write()
        }
    }

    fun hiddenCount(): Int = synchronized(lock) { hidden.size }

    fun hiddenIDs(): Set<String> = synchronized(lock) { hidden.toSet() }

    /// 恢复单个频道：清掉失败计数与隐藏标记，下次刷新就回到列表里。
    fun restore(id: String) {
        if (id.isBlank()) return
        synchronized(lock) {
            failures.remove(id)
            hidden.remove(id)
            write()
        }
    }

    /// 全部恢复：档案整份清空。
    fun restoreAll() {
        synchronized(lock) {
            failures.clear()
            hidden.clear()
            write()
        }
    }

    private fun networkAvailable(): Boolean {
        val manager = appContext?.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return true
        val network = manager.activeNetwork ?: return false
        val caps = manager.getNetworkCapabilities(network) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }

    /// 档案最多保留 1200 条：超出时先丢失败次数最少的（最不可能被隐藏的）。
    private fun trim() {
        if (failures.size <= MAX_RECORDS) return
        failures.entries.sortedBy { it.value }.take(failures.size - MAX_RECORDS)
            .forEach { failures.remove(it.key) }
    }

    private fun read() {
        val raw = runCatching { store?.getString(KEY_FAILURES, "") }.getOrNull().orEmpty()
        if (raw.isBlank()) return
        runCatching {
            val json = JSONObject(raw)
            failures.clear()
            json.keys().forEach { key -> failures[key] = json.optInt(key, 0) }
            // 隐藏状态由失败次数推导（与 TV 端一致），恢复时两边一起清空即可。
            hidden.clear()
            hidden += failures.filterValues { it >= HIDE_AFTER }.keys
        }
    }

    private fun write() {
        runCatching {
            val json = JSONObject()
            failures.forEach { (id, count) -> json.put(id, count) }
            store?.edit()?.putString(KEY_FAILURES, json.toString())?.apply()
        }
    }
}

/// 线路记忆（最小移植）：每条频道记住上次用的那条线路与耗时，换台直接用它起播。
/// 「用户手选 / 测速结论」都走同一条记录；手机端目前只在起播时读取，暂不区分 pinned。
object TVLineMemory {

    private const val PREFS = "luma.tv.lines"
    private const val KEY_MEMORY = "memory"
    private const val MAX_RECORDS = 400

    private data class Record(val url: String, val latencyMs: Int, val at: Long)

    private val lock = Any()
    private var store: SharedPreferences? = null
    private val records: MutableMap<String, Record> = mutableMapOf()

    fun ready(context: Context) {
        synchronized(lock) {
            if (store != null) return
            store = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            read()
        }
    }

    /// 记住一条频道刚用过 / 测速选出的线路；`latencyMs <= 0` 表示耗时未知。
    fun record(channelID: String, url: String, latencyMs: Int) {
        if (channelID.isBlank() || url.isBlank()) return
        synchronized(lock) {
            records[channelID] = Record(
                url = url,
                latencyMs = latencyMs.takeIf { it > 0 } ?: -1,
                at = System.currentTimeMillis(),
            )
            trim()
            write()
        }
    }

    /// 返回可用的记忆线路：只有记忆里的那条仍在候选线路里才采用，
    /// 线路被源移除后自然回落到主线路（返回 null）。
    fun best(channelID: String, urls: List<String>): String? {
        synchronized(lock) {
            val saved = records[channelID]?.url ?: return null
            return if (urls.isEmpty() || saved in urls) saved else null
        }
    }

    /// 某条线路被标记成错台时只清掉指向它的记忆，下次进台不再落回这条线。
    fun forgetLine(channelID: String, url: String) {
        if (channelID.isBlank() || url.isBlank()) return
        synchronized(lock) {
            if (records[channelID]?.url == url) {
                records.remove(channelID)
                write()
            }
        }
    }

    private fun trim() {
        if (records.size <= MAX_RECORDS) return
        records.entries.sortedBy { it.value.at }.take(records.size - MAX_RECORDS)
            .forEach { records.remove(it.key) }
    }

    private fun read() {
        val raw = runCatching { store?.getString(KEY_MEMORY, "") }.getOrNull().orEmpty()
        if (raw.isBlank()) return
        runCatching {
            val json = JSONObject(raw)
            records.clear()
            json.keys().forEach { key ->
                val entry = json.optJSONObject(key) ?: return@forEach
                val url = entry.optString("url")
                if (url.isBlank()) return@forEach
                records[key] = Record(
                    url = url,
                    latencyMs = entry.optInt("ms", -1),
                    at = entry.optLong("at", 0L),
                )
            }
        }
    }

    private fun write() {
        runCatching {
            val json = JSONObject()
            records.forEach { (id, record) ->
                json.put(
                    id,
                    JSONObject()
                        .put("url", record.url)
                        .put("ms", record.latencyMs)
                        .put("at", record.at),
                )
            }
            store?.edit()?.putString(KEY_MEMORY, json.toString())?.apply()
        }
    }
}

/// 用户标记「错台」的线路黑名单（最小移植）：只锁这一条台的这一条线路，不动整份源。
/// 手机端当前只负责落盘与查询，屏蔽后的线路仍会留在信号源面板里，可随时解封。
object TVLineBlocklist {

    private const val PREFS = "luma.tv.lines"
    private const val KEY_BLOCKLIST = "blocklist"

    private val lock = Any()
    private var store: SharedPreferences? = null
    private val records: MutableMap<String, MutableSet<String>> = mutableMapOf()

    fun ready(context: Context) {
        synchronized(lock) {
            if (store != null) return
            store = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            read()
        }
    }

    fun isBlocked(channelID: String, url: String): Boolean = synchronized(lock) {
        channelID.isNotBlank() && url.isNotBlank() && records[channelID]?.contains(url) == true
    }

    fun block(channelID: String, url: String) {
        if (channelID.isBlank() || url.isBlank()) return
        synchronized(lock) {
            if (records.getOrPut(channelID) { mutableSetOf() }.add(url)) write()
        }
    }

    fun unblock(channelID: String, url: String) {
        if (channelID.isBlank() || url.isBlank()) return
        synchronized(lock) {
            val set = records[channelID] ?: return
            if (set.remove(url)) {
                if (set.isEmpty()) records.remove(channelID)
                write()
            }
        }
    }

    private fun read() {
        val raw = runCatching { store?.getString(KEY_BLOCKLIST, "") }.getOrNull().orEmpty()
        if (raw.isBlank()) return
        runCatching {
            val json = JSONObject(raw)
            records.clear()
            json.keys().forEach { key ->
                val array = json.optJSONArray(key) ?: return@forEach
                val set = mutableSetOf<String>()
                for (index in 0 until array.length()) {
                    array.optString(index).takeIf { it.isNotBlank() }?.let { set += it }
                }
                if (set.isNotEmpty()) records[key] = set
            }
        }
    }

    private fun write() {
        runCatching {
            val json = JSONObject()
            records.forEach { (id, urls) -> json.put(id, JSONArray(urls.toList())) }
            store?.edit()?.putString(KEY_BLOCKLIST, json.toString())?.apply()
        }
    }
}