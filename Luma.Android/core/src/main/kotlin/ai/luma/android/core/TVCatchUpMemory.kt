package ai.luma.android.core

import android.content.Context
import org.json.JSONObject

/// 回看能力档案（从 TV 端移植）：每条频道「源到底认不认回看」验证一次就记住。
///
/// 之前节目单对任何有 catchup-source 的台都显示可点，点下去要等几秒才知道不行，
/// 用户看到的就是「点了很多都没反应」。现在：
/// - 已知支持 → 直接进回看，不再探测；
/// - 已知不支持 → 面板标注「已播」，点击立刻说明原因；
/// - 未知 → 第一次播放时按结果落盘。
object TVCatchUpMemory {

    private const val PREFS = "luma.tv.catchup"
    private const val KEY = "records"

    private val lock = Any()
    private var store: android.content.SharedPreferences? = null
    private val records: MutableMap<String, Boolean> = mutableMapOf()

    fun ready(context: Context) {
        synchronized(lock) {
            if (store != null) return
            store = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            read()
        }
    }

    /// true = 已确认支持回看；false = 已确认不支持；null = 还没验证过。
    fun state(channelID: String): Boolean? = synchronized(lock) {
        if (channelID.isBlank()) return null
        records[channelID]
    }

    fun remember(channelID: String, works: Boolean) {
        if (channelID.isBlank()) return
        synchronized(lock) {
            if (records[channelID] == works) return
            records[channelID] = works
            write()
        }
    }

    /// 线路换了（源更新 / 换了播放地址）：旧的结论不再可信，重新验证一次。
    fun forget(channelID: String) {
        if (channelID.isBlank()) return
        synchronized(lock) {
            if (records.remove(channelID) != null) write()
        }
    }

    private fun read() {
        val raw = runCatching { store?.getString(KEY, "") }.getOrNull().orEmpty()
        if (raw.isBlank()) return
        runCatching {
            val json = JSONObject(raw)
            records.clear()
            json.keys().forEach { id -> records[id] = json.optBoolean(id) }
        }
    }

    private fun write() {
        runCatching {
            val json = JSONObject()
            records.forEach { (id, works) -> json.put(id, works) }
            store?.edit()?.putString(KEY, json.toString())?.apply()
        }
    }
}