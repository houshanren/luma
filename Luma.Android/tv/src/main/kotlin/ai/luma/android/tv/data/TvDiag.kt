package ai.luma.android.tv.data

import android.content.Context
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/// 播放诊断日志：把「起播 / 卡顿 / 换线 / 抓帧 / 录制」写进本机文件，
/// 「我的 → 关于」里能直接看最近几十行、看路径、清空。
///
/// 不走 logcat 是因为电视上取日志必须连 adb；用户自己遇到卡的时候，
/// 打开「关于」就能把现场留下来。
object TvDiag {

    private const val KEEP_DAYS = 3
    private const val RECENT = 300

    private var dir: File? = null
    private val ring = ArrayDeque<String>()
    private val stamp = SimpleDateFormat("HH:mm:ss.SSS", Locale.CHINA)
    private val day = SimpleDateFormat("yyyyMMdd", Locale.CHINA)

    fun init(context: Context) {
        if (dir != null) return
        dir = File(context.filesDir, "diag").apply { mkdirs() }
        prune()
    }

    @Synchronized
    fun add(tag: String, message: String) {
        val line = "${stamp.format(Date())} [$tag] $message"
        ring.addLast(line)
        while (ring.size > RECENT) ring.removeFirst()
        android.util.Log.d("LumaDiag", line)
        val folder = dir ?: return
        runCatching {
            val file = File(folder, "luma-${day.format(Date())}.log")
            file.appendText(line + "\n")
        }
    }

    @Synchronized
    fun recent(count: Int = 40): List<String> = ring.takeLast(count)

    fun directory(context: Context): File = dir ?: File(context.filesDir, "diag").apply { mkdirs() }

    fun sizeBytes(context: Context): Long =
        directory(context).listFiles()?.filter { it.isFile }?.sumOf { it.length() } ?: 0L

    /// 「关于」页的故障概览：扫本机留的日志（最多 3 天），只统计最后 400 行。
    /// 不做正则全量解析，日志本来就小，读一遍比逐条正则便宜。
    data class Stats(
        val switches: Int = 0,
        val failures: Int = 0,
        val forbidden: Int = 0,
        val lastError: String? = null,
    )

    /// 今天的落盘日志最后若干行：心电图按「时:分:秒」分桶，混进昨天的行会错位，
    /// 所以只读最新那份文件（按日期命名，最新即今天）。
    fun history(context: Context, limit: Int = 400): List<String> = runCatching {
        directory(context).listFiles()
            ?.filter { it.isFile }
            ?.maxByOrNull { it.name }
            ?.readLines()
            ?.takeLast(limit)
            .orEmpty()
    }.getOrDefault(emptyList())

    fun stats(context: Context): Stats {
        val lines = readTail(context, 400)
        var switches = 0
        var failures = 0
        var forbidden = 0
        var lastError: String? = null
        lines.forEach { line ->
            when {
                line.contains("请求失败") -> {
                    failures += 1
                    lastError = line
                }

                line.contains("换线") -> switches += 1
            }
            if (line.contains("403")) forbidden += 1
        }
        return Stats(switches, failures, forbidden, lastError)
    }

    private fun readTail(context: Context, limit: Int): List<String> = runCatching {
        directory(context).listFiles()
            ?.filter { it.isFile }
            ?.sortedBy { it.name }
            ?.flatMap { it.readLines() }
            ?.takeLast(limit)
            .orEmpty()
    }.getOrDefault(emptyList())

    fun fileCount(context: Context): Int =
        directory(context).listFiles()?.count { it.isFile } ?: 0

    fun clear(context: Context) {
        ring.clear()
        directory(context).listFiles()?.forEach { runCatching { it.delete() } }
    }

    private fun prune() {
        val folder = dir ?: return
        val keep = KEEP_DAYS.toLong() * 24 * 3_600_000L
        val now = System.currentTimeMillis()
        folder.listFiles()?.forEach { file ->
            if (now - file.lastModified() > keep) runCatching { file.delete() }
        }
    }
}