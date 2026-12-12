package ai.luma.android.tv.data

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/// 一条节目预约：只存「什么时候、哪个台、什么节目」，不依赖节目单还能不能再拉到。
data class TvBooking(
    val programId: String,
    val channelId: String,
    val channelName: String,
    val title: String,
    val startMs: Long,
    val endMs: Long,
    /// 提醒弹过没有：弹过就不再重复打扰（重启后也不会再弹）。
    val notifiedAt: Long = 0L,
)

/// 预约落盘：之前只放在 `remember` 里，退出就没了，等于假预约。
class TvBookingStore(context: Context) {

    private val prefs = TvPrefs(context)

    fun all(): List<TvBooking> = read()

    /// 加一条预约；同一档只留一条。返回 true 表示是新加的。
    fun add(booking: TvBooking): Boolean {
        if (booking.programId.isBlank()) return false
        val current = read()
        val existed = current.any { it.programId == booking.programId }
        write((current.filterNot { it.programId == booking.programId } + booking).sortedBy { it.startMs }.take(60))
        return !existed
    }

    fun remove(programId: String) {
        write(read().filterNot { it.programId == programId })
    }

    fun markNotified(programId: String) {
        write(
            read().map {
                if (it.programId == programId) it.copy(notifiedAt = System.currentTimeMillis()) else it
            },
        )
    }

    /// 已经结束很久的预约顺手清掉，避免列表越攒越长。
    fun prune(now: Long = System.currentTimeMillis()) {
        write(read().filter { it.endMs + 12 * 3_600_000L > now })
    }

    fun clear() {
        prefs.bookings = ""
    }

    private fun read(): List<TvBooking> = runCatching {
        val raw = prefs.bookings
        if (raw.isBlank()) return@runCatching emptyList()
        val array = JSONArray(raw)
        (0 until array.length()).mapNotNull { index ->
            val item = array.optJSONObject(index) ?: return@mapNotNull null
            val start = item.optLong("start", 0L)
            val end = item.optLong("end", 0L)
            val title = item.optString("title")
            if (start <= 0L || title.isBlank()) return@mapNotNull null
            TvBooking(
                programId = item.optString("id"),
                channelId = item.optString("channelId"),
                channelName = item.optString("channelName"),
                title = title,
                startMs = start,
                endMs = end,
                notifiedAt = item.optLong("notifiedAt", 0L),
            )
        }
    }.getOrDefault(emptyList())

    private fun write(list: List<TvBooking>) {
        runCatching {
            val array = JSONArray()
            list.forEach { booking ->
                array.put(
                    JSONObject()
                        .put("id", booking.programId)
                        .put("channelId", booking.channelId)
                        .put("channelName", booking.channelName)
                        .put("title", booking.title)
                        .put("start", booking.startMs)
                        .put("end", booking.endMs)
                        .put("notifiedAt", booking.notifiedAt),
                )
            }
            prefs.bookings = array.toString()
        }
    }
}