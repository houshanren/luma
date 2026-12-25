package ai.luma.android.mobile

import android.content.Context
import android.util.Log
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/// 播放诊断：起播、卡顿、换线、失败写一行本机日志。
/// 只保留最近 300 条在内存、文件超过 512KB 时自动清空重来；
/// 不依赖 adb，用户可在排查时把日志读出来。
object PlaybackDiag {

    private const val MAX_LINES = 300
    private const val MAX_BYTES = 512 * 1024
    private val lines = ArrayDeque<String>()
    private val clock = SimpleDateFormat("MM-dd HH:mm:ss", Locale.CHINA)
    private var file: File? = null

    fun attach(context: Context) {
        if (file != null) return
        file = File(context.applicationContext.filesDir, "playback.log")
        runCatching {
            if ((file?.length() ?: 0) > MAX_BYTES) file?.delete()
        }
    }

    @Synchronized
    fun log(event: String, detail: String = "") {
        val text = "${clock.format(Date())}  $event" + if (detail.isBlank()) "" else "  $detail"
        lines.addLast(text)
        while (lines.size > MAX_LINES) lines.removeFirst()
        runCatching { Log.i("LumaPlay", text) }
        runCatching {
            file?.appendText(text + "\n")
            if ((file?.length() ?: 0) > MAX_BYTES) {
                val keep = lines.takeLast(80).joinToString("\n")
                file?.writeText(keep + "\n")
            }
        }
    }

    @Synchronized
    fun recent(count: Int = 80): List<String> = lines.takeLast(count)

    @Synchronized
    fun clear() {
        lines.clear()
        runCatching { file?.delete() }
    }
}