package ai.luma.android.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL

/// 起播前给同一频道的多条线路测速，挑最快的一条。
/// 与 iOS `LibraryStore+TV.fastestTVLiveLine` 同一口径：并发测、HLS 优先、够快就收工。
///
/// HLS 不能只测 m3u8 本身：清单经常只有几十毫秒，真正慢的是它指向的分片所在主机
/// （实测清单 40ms、分片 4000ms）。所以这里会顺着清单再取分片的前 1KB，
/// 用「清单 + 首个分片」的总耗时排序，才是用户真实的等画面时间。
object TVStreamProbe {

    data class Line(val url: String, val latencyMs: Int, val isHLS: Boolean)

    private const val PROBE_TIMEOUT_MS = 3_000
    private const val EARLY_HLS_MS = 800
    private const val BUDGET_MS = 2_600

    fun isHLS(url: String): Boolean = url.contains(".m3u8", ignoreCase = true)

    /// 只有一条线路时直接返回，不做任何网络请求。
    suspend fun fastest(
        urls: List<String>,
        headers: Map<String, String> = emptyMap(),
        scope: CoroutineScope,
        headersByURL: Map<String, Map<String, String>> = emptyMap(),
    ): String? {
        val lines = urls.filter { it.isNotBlank() }.distinct()
        if (lines.isEmpty()) return null
        if (lines.size == 1) return lines.first()

        val channel = Channel<Line>(lines.size)
        val jobs = lines.map { url ->
            scope.launch(Dispatchers.IO) {
                probe(url, headersByURL[url] ?: headers)?.let { channel.send(it) }
            }
        }
        val started = System.currentTimeMillis()
        var best: Line? = null
        try {
            while (true) {
                val remaining = BUDGET_MS - (System.currentTimeMillis() - started)
                if (remaining <= 0) break
                val line = withTimeoutOrNull(remaining) { channel.receive() } ?: break
                if (best == null || line.betterThan(best)) best = line
                if (line.isHLS && line.latencyMs <= EARLY_HLS_MS) break
                if (!line.isHLS && System.currentTimeMillis() - started >= EARLY_HLS_MS) break
            }
        } finally {
            jobs.forEach { it.cancel() }
        }
        // 没有任何一条线路回应时返回 null：调用方不能把「一条都没响应」误记成最快线路。
        return best?.url
    }

    private fun Line.betterThan(other: Line): Boolean = when {
        isHLS != other.isHLS -> isHLS
        else -> latencyMs < other.latencyMs
    }

    /// 一次测完所有线路，给「信号源」页显示每条线路的真实耗时（清单 + 首个分片）。
    suspend fun latencies(
        urls: List<String>,
        headers: Map<String, String> = emptyMap(),
        scope: CoroutineScope,
        timeoutMs: Int = 4_500,
        headersByURL: Map<String, Map<String, String>> = emptyMap(),
    ): Map<String, Int> {
        val lines = urls.filter { it.isNotBlank() }.distinct()
        if (lines.isEmpty()) return emptyMap()
        val channel = Channel<Line>(lines.size)
        val jobs = lines.map { url ->
            scope.launch(Dispatchers.IO) {
                probe(url, headersByURL[url] ?: headers)?.let { channel.send(it) }
            }
        }
        val started = System.currentTimeMillis()
        val result = linkedMapOf<String, Int>()
        try {
            while (true) {
                val remaining = timeoutMs - (System.currentTimeMillis() - started)
                if (remaining <= 0) break
                val line = withTimeoutOrNull(remaining) { channel.receive() } ?: break
                result[line.url] = line.latencyMs
                if (result.size >= lines.size) break
            }
        } finally {
            jobs.forEach { it.cancel() }
        }
        return result
    }

    private fun probe(url: String, headers: Map<String, String>): Line? {
        val started = System.nanoTime()
        if (!isHLS(url)) {
            val ok = readHead(url, headers, 256) { text ->
                !text.trimStart().startsWith("<") && !text.trimStart().startsWith("{")
            }
            return if (ok) Line(url, elapsedMs(started), false) else null
        }

        // 主清单 → 变体清单（可选）→ 首个分片，最多两跳。
        var playlistURL = url
        var body = readText(playlistURL, headers) ?: return null
        if (!body.text.contains("#EXTM3U")) return null
        // 清单拉到了不代表是这台：302 之后落到 applive 野源 / 别的台名，都是错台，直接判死。
        if (landsOnWrongChannel(url, body.url)) return null
        val variant = firstChildURI(body.text, playlistURL)
        if (variant != null && isHLS(variant)) {
            body = readText(variant, headers) ?: return null
            if (landsOnWrongChannel(url, body.url)) return null
            playlistURL = variant
        }
        val segment = firstChildURI(body.text, playlistURL) ?: return Line(url, elapsedMs(started), true)
        if (!readHead(segment, headers, 1024) { true }) return null
        return Line(url, elapsedMs(started), true)
    }

    /// 错台检测：这批海外 VPS 面板互相克隆，线路一失效就 302 到自家的野源
    /// （`applive/mkt` 购物广告、`applive/yss` / `applive/byt` / `applive/105` 之类）。
    /// 清单照样拉得下来、测速还很快，只比耗时就会被它骗成「最快线路」，
    /// 于是 CCTV1 点开是订购广告。所以落点必须还认得出这个台，且不能是 applive 那批。
    private fun landsOnWrongChannel(requested: String, landed: String): Boolean {
        if (landed.contains("/applive/", ignoreCase = true)) return true
        val token = channelToken(requested) ?: return false
        return !landed.lowercase().contains(token)
    }

    /// 从线路地址里取台名：`cctv1hd.m3u8` → `cctv1`、`ahwshd.m3u8` → `ahws`。
    /// 取不出来（`live.php?id=1`、纯数字文件名）就跳过这项判断，宁可放过也不误伤。
    private fun channelToken(url: String): String? {
        val name = url.substringBefore('?').substringBefore('#')
            .substringAfterLast('/').substringBeforeLast('.').lowercase()
        val token = name.replace(Regex("(fhd|uhd|hd|sd|hq|1080p|720p|4k|8k)$"), "")
        if (token.length < 4) return null
        if (token in setOf("live", "index", "play", "stream", "hls", "playlist")) return null
        return token
    }

    private fun elapsedMs(started: Long): Int = ((System.nanoTime() - started) / 1_000_000).toInt()

    private fun firstChildURI(text: String, base: String): String? =
        text.lineSequence()
            .map { it.trim() }
            .firstOrNull { it.isNotEmpty() && !it.startsWith("#") }
            ?.let { raw -> runCatching { URI(base).resolve(raw).toString() }.getOrNull() }

    /// 拉到的清单正文 + 跟随 302 之后的真实落点（错台检测要用落点判断）。
    private data class Body(val text: String, val url: String)

    private fun readText(url: String, headers: Map<String, String>): Body? =
        runCatching {
            val connection = open(url, headers)
            try {
                if (connection.responseCode !in 200..299) return null
                val buffer = ByteArray(64 * 1024)
                val read = connection.inputStream.use { stream ->
                    var total = 0
                    while (total < buffer.size) {
                        val n = stream.read(buffer, total, buffer.size - total)
                        if (n <= 0) break
                        total += n
                    }
                    total
                }
                if (read <= 0) null
                else Body(String(buffer, 0, read, Charsets.UTF_8), connection.url.toString())
            } finally {
                runCatching { connection.disconnect() }
            }
        }.getOrNull()

    private fun readHead(url: String, headers: Map<String, String>, size: Int, accept: (String) -> Boolean): Boolean =
        runCatching {
            val connection = open(url, headers)
            try {
                if (connection.responseCode !in 200..399) return false
                val buffer = ByteArray(size)
                val read = connection.inputStream.use { stream ->
                    runCatching { stream.read(buffer) }.getOrDefault(-1)
                }
                read > 0 && accept(String(buffer, 0, read, Charsets.UTF_8))
            } finally {
                runCatching { connection.disconnect() }
            }
        }.getOrDefault(false)

    private fun open(url: String, headers: Map<String, String>): HttpURLConnection =
        (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = PROBE_TIMEOUT_MS
            readTimeout = PROBE_TIMEOUT_MS
            instanceFollowRedirects = true
            setRequestProperty("Range", "bytes=0-1023")
            setRequestProperty("Accept", "*/*")
            headers.forEach { (key, value) -> setRequestProperty(key, value) }
        }
}