package ai.luma.android.tv.data

import android.content.Context
import org.json.JSONObject

/// 回看能力档案：每条频道「源到底认不认 playseek」真机验证一次就记住。
///
/// 之前节目单对任何 .m3u8 都显示「回看」，点下去要等 4 秒才知道不行，
/// 用户看到的就是「点了很多都没反应」。现在：
/// - 已知支持 → 直接进回看，不再探测；
/// - 已知不支持 → 面板显示「已播」，点击立刻说明原因，不耗 4 秒；
/// - 未知 → 第一次点的时候探测一次，结果落盘。
class TvCatchUpMemory(context: Context) {

    private val prefs = TvPrefs(context)
    private val records: MutableMap<String, Boolean> = read()

    /// true = 已确认支持回看；false = 已确认不支持；null = 还没验证过。
    fun state(channelId: String): Boolean? = records[channelId]

    fun remember(channelId: String, works: Boolean) {
        if (channelId.isBlank()) return
        if (records[channelId] == works) return
        records[channelId] = works
        write()
    }

    /// 线路换了（源更新 / 换了播放地址）：旧的结论不再可信，重新验证一次。
    fun forget(channelId: String) {
        if (records.remove(channelId) != null) write()
    }

    /// 已记住多少条频道的回看能力（数据页显示条数用）。
    fun count(): Int = records.size

    fun clear() {
        records.clear()
        prefs.catchUpMemory = ""
    }

    private fun read(): MutableMap<String, Boolean> = runCatching {
        val raw = prefs.catchUpMemory
        if (raw.isBlank()) return@runCatching mutableMapOf()
        val json = JSONObject(raw)
        val result = mutableMapOf<String, Boolean>()
        json.keys().forEach { key -> result[key] = json.optBoolean(key, false) }
        result
    }.getOrDefault(mutableMapOf())

    private fun write() {
        runCatching {
            val json = JSONObject()
            records.forEach { (id, works) -> json.put(id, works) }
            prefs.catchUpMemory = json.toString()
        }
    }
}