package ai.luma.android.tv.data

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import org.json.JSONObject

/// 频道健康档案：记录每条频道连续起播失败次数；到阈值就从列表里自动移除，
/// 避免「一换台就撞死台」。成功出画一次就清零。
class TvChannelHealth(context: Context) {

    companion object {
        const val HIDE_AFTER = 3
        private const val MAX_RECORDS = 1200
    }

    private val appContext = context.applicationContext
    private val prefs = TvPrefs(context)
    private val failures: MutableMap<String, Int> = read()
    private val hidden: MutableSet<String> = failures.filterValues { it >= HIDE_AFTER }.keys.toMutableSet()
    /// 用户在「频道清理」里手动移走的台：与失败自动移除分开，关掉自动移除也仍然生效。
    private val manualHidden: MutableSet<String> = readManualHidden()

    val autoRemove: Boolean get() = prefs.autoRemoveDeadChannels

    fun isHidden(id: String): Boolean = id in manualHidden || (autoRemove && id in hidden)

    fun failures(id: String): Int = failures[id] ?: 0

    /// 记一次失败；如果这次刚好越过阈值，返回 true（调用方据此把频道从列表里移走）。
    fun recordFailure(id: String): Boolean {
        if (id.isBlank()) return false
        // 本机断网时所有台都会失败：这种情况不能把频道当成失效源从列表里删掉。
        if (!networkAvailable()) return false
        val next = (failures[id] ?: 0) + 1
        failures[id] = next
        val newlyHidden = next >= HIDE_AFTER && hidden.add(id)
        trim()
        write()
        return newlyHidden && autoRemove
    }

    fun recordSuccess(id: String) {
        if (failures.remove(id) != null) {
            hidden.remove(id)
            write()
        }
    }

    fun hiddenCount(): Int = (manualHidden + hidden).size

    fun hiddenIDs(): Set<String> = (manualHidden + hidden).toSet()

    /// 用户手动移除一个台：只从列表里拿掉，不动源文件，也不影响同源其它台。
    fun hide(id: String) {
        if (id.isBlank()) return
        failures.remove(id)
        hidden.remove(id)
        if (manualHidden.add(id)) write()
    }

    /// 恢复一个手动移除的台。
    fun unhide(id: String) {
        if (manualHidden.remove(id)) write()
    }

    fun clearAll() {
        failures.clear()
        hidden.clear()
        manualHidden.clear()
        write()
    }

    /// 恢复全部被移走的频道（自动移除 + 手动清理）。
    fun restore() {
        hidden.clear()
        failures.clear()
        manualHidden.clear()
        prefs.channelHealth = ""
        prefs.hiddenChannels = ""
    }

    private fun networkAvailable(): Boolean {
        val manager = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return true
        val network = manager.activeNetwork ?: return false
        val caps = manager.getNetworkCapabilities(network) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }

    private fun trim() {
        if (failures.size <= MAX_RECORDS) return
        failures.entries.sortedBy { it.value }.take(failures.size - MAX_RECORDS)
            .forEach { failures.remove(it.key) }
    }

    private fun read(): MutableMap<String, Int> = runCatching {
        val raw = prefs.channelHealth
        if (raw.isBlank()) return@runCatching mutableMapOf()
        val json = JSONObject(raw)
        val result = mutableMapOf<String, Int>()
        json.keys().forEach { key -> result[key] = json.optInt(key, 0) }
        result
    }.getOrDefault(mutableMapOf())

    private fun write() {
        runCatching {
            val json = JSONObject()
            failures.forEach { (id, count) -> json.put(id, count) }
            prefs.channelHealth = json.toString()
            prefs.hiddenChannels = org.json.JSONArray(manualHidden.toList()).toString()
        }
    }

    private fun readManualHidden(): MutableSet<String> = runCatching {
        val raw = prefs.hiddenChannels
        if (raw.isBlank()) return@runCatching mutableSetOf()
        val array = org.json.JSONArray(raw)
        buildSet {
            for (index in 0 until array.length()) {
                array.optString(index).takeIf { it.isNotBlank() }?.let { add(it) }
            }
        }.toMutableSet()
    }.getOrDefault(mutableSetOf())
}

/// 用户手动标记为「错台」的线路：只锁「这一条台的这一条线路」，不动整份源。
///
/// 内置 `TvSourceBlocklist` 收的是实测确认、换网络也不会变好的坏源；
/// 这里是用户自己看到的错台（标着 CCTV-1、实际在放购物广告），随遥控器长按即时落盘。
/// 屏蔽后的线路仍留在信号源面板末尾（带「已标记错台」），长按就能恢复。
class TvLineBlocklist(context: Context) {

    private val prefs = TvPrefs(context)
    private val records: MutableMap<String, MutableSet<String>> = read()

    fun all(): Map<String, Set<String>> = records.mapValues { it.value.toSet() }

    fun blocked(channelId: String): Set<String> = records[channelId]?.toSet().orEmpty()

    fun isBlocked(channelId: String, url: String): Boolean = records[channelId]?.contains(url) == true

    /// 返回操作后是否处于「已屏蔽」状态。
    fun toggle(channelId: String, url: String): Boolean {
        if (channelId.isBlank() || url.isBlank()) return false
        val set = records.getOrPut(channelId) { mutableSetOf() }
        val nowBlocked = if (set.remove(url)) {
            false
        } else {
            set.add(url)
            true
        }
        if (set.isEmpty()) records.remove(channelId)
        write()
        return nowBlocked
    }

    fun clear() {
        records.clear()
        prefs.lineBlocklist = ""
    }

    fun count(): Int = records.values.sumOf { it.size }

    private fun read(): MutableMap<String, MutableSet<String>> = runCatching {
        val raw = prefs.lineBlocklist
        if (raw.isBlank()) return@runCatching mutableMapOf()
        val json = JSONObject(raw)
        val result = mutableMapOf<String, MutableSet<String>>()
        json.keys().forEach { key ->
            val array = json.optJSONArray(key) ?: return@forEach
            val set = mutableSetOf<String>()
            for (index in 0 until array.length()) {
                array.optString(index).takeIf { it.isNotBlank() }?.let { set += it }
            }
            if (set.isNotEmpty()) result[key] = set
        }
        result
    }.getOrDefault(mutableMapOf())

    private fun write() {
        runCatching {
            val json = JSONObject()
            records.forEach { (id, urls) -> json.put(id, org.json.JSONArray(urls.toList())) }
            prefs.lineBlocklist = json.toString()
        }
    }
}

/// 线路记忆：每条频道记住上次用的那条线路与耗时，换台直接用它起播。
/// 「用户手选」和「测速选出来的」分开记：前者叫 pinned，测速不许覆盖它，
/// 否则用户手动换到正确的那条线，下次进台又被测速结果换回原来那条错台。
class TvLineMemory(context: Context) {

    private val prefs = TvPrefs(context)
    private val records: MutableMap<String, Record> = read()

    data class Record(val url: String, val latencyMs: Int, val at: Long, val pinned: Boolean = false)

    fun best(channelId: String): String? = records[channelId]?.url

    /// 这条台的线路是用户自己选的。
    fun isPinned(channelId: String): Boolean = records[channelId]?.pinned == true

    fun latency(channelId: String, url: String): Int? =
        records[channelId]?.takeIf { it.url == url }?.latencyMs?.takeIf { it > 0 }

    fun remember(channelId: String, url: String, latencyMs: Int = -1, pinned: Boolean = false) {
        if (channelId.isBlank() || url.isBlank()) return
        val old = records[channelId]
        // 已经记了用户手选的线：自动测速的结论一律忽略（耗时也不改）。
        if (old != null && old.pinned && !pinned) return
        records[channelId] = Record(
            url = url,
            latencyMs = latencyMs.takeIf { it > 0 } ?: old?.latencyMs ?: -1,
            at = System.currentTimeMillis(),
            // 再按一次同一条线不该把「手选」降级成自动。
            pinned = pinned || (old?.pinned == true && old.url == url),
        )
        trim()
        write()
        android.util.Log.i("LumaPlay", "记住线路 ${channelId.take(18)} → ${url.take(70)}${if (pinned) " · 手选" else ""}")
    }

    /// 用户点「重新测速」：把这条台交回自动选线，测速结论才写得进来。
    fun unpin(channelId: String) {
        val old = records[channelId] ?: return
        if (!old.pinned) return
        records[channelId] = old.copy(pinned = false)
        write()
    }

    fun clear() {
        records.clear()
        prefs.lineMemory = ""
    }

    /// 整台都播不出来时清掉这条记忆：下次重试重新按首选 / 测速起播，
    /// 不要又拿上次那条「看起来最快、其实已经死了」的线路去撞。
    fun forget(channelId: String) {
        if (records.remove(channelId) != null) write()
    }

    /// 某条线路被用户标记成错台：只清掉指向它的记忆，别让下次进台又落回这条线。
    fun forgetLine(channelId: String, url: String) {
        if (records[channelId]?.url == url) forget(channelId)
    }

    fun count(): Int = records.size

    private fun trim() {
        if (records.size <= 400) return
        records.entries.sortedBy { it.value.at }.take(records.size - 400)
            .forEach { records.remove(it.key) }
    }

    private fun read(): MutableMap<String, Record> = runCatching {
        val raw = prefs.lineMemory
        if (raw.isBlank()) return@runCatching mutableMapOf()
        val json = JSONObject(raw)
        val result = mutableMapOf<String, Record>()
        json.keys().forEach { key ->
            val entry = json.optJSONObject(key) ?: return@forEach
            val url = entry.optString("url")
            if (url.isBlank()) return@forEach
            result[key] = Record(
                url = url,
                latencyMs = entry.optInt("ms", -1),
                at = entry.optLong("at", 0L),
                pinned = entry.optBoolean("pin", false),
            )
        }
        result
    }.getOrDefault(mutableMapOf())

    private fun write() {
        runCatching {
            val json = JSONObject()
            records.forEach { (id, record) ->
                json.put(
                    id,
                    JSONObject()
                        .put("url", record.url)
                        .put("ms", record.latencyMs)
                        .put("at", record.at)
                        .put("pin", record.pinned),
                )
            }
            prefs.lineMemory = json.toString()
        }
    }
}