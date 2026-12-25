package ai.luma.android.core

import android.os.SystemClock
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.net.HttpURLConnection
import java.net.URL

/// 换台预热（手机端最小移植）：频道表就绪后，对前几个台提前握一次手、拉一小段。
///
/// 不参与解码，也不解析、不落盘：只做域名解析 + TCP/TLS 连接，再把开头几个字节读掉就断开。
/// 播放器用的 `DefaultHttpDataSource` 底层同样是 HttpURLConnection，
/// 进程内的连接池与 DNS 缓存共享，正式起播能省掉握手那一两百毫秒。
object TVChannelPrefetch {

    /// 每次最多预热 6 个台：只照顾「最可能马上点开」的前几行，不把带宽铺到整张频道表上。
    private const val MAX_CHANNELS = 6
    /// 同一个地址 20 秒内不重复握手：列表刷新 / 重组时来回经过同一台很常见。
    private const val RECENT_MS = 20_000L
    private const val READ_BYTES = 8 * 1024

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Any()
    private val lastWarm = mutableMapOf<String, Long>()

    fun warm(channels: List<TVChannelInfo>, headersFallback: Map<String, String> = emptyMap()) {
        if (channels.isEmpty()) return
        scope.launch {
            var count = 0
            for (channel in channels) {
                if (count >= MAX_CHANNELS) break
                val url = channel.streamURL.takeIf { it.isNotBlank() } ?: continue
                if (!markWarm(url)) continue
                count++
                // 失败静默：正式切过去时还有完整的换线 / 重试链路兜底。
                runCatching { fetch(url, headersOf(channel, headersFallback)) }
            }
        }
    }

    /// 记录本次预热时间；20 秒内已经预热过的地址直接跳过。
    private fun markWarm(url: String): Boolean {
        synchronized(lock) {
            val now = SystemClock.elapsedRealtime()
            val last = lastWarm[url]
            if (last != null && now - last < RECENT_MS) return false
            lastWarm[url] = now
            // 长时间运行后清掉过期的记录，避免这张表无限增长。
            if (lastWarm.size > 200) {
                lastWarm.entries.removeAll { now - it.value >= RECENT_MS }
            }
            return true
        }
    }

    /// 每条线路自己的头优先；没有就用频道主线路的头，再退回调用方的兜底头。
    private fun headersOf(
        channel: TVChannelInfo,
        headersFallback: Map<String, String>,
    ): Map<String, String> = channel.lineHeaders[channel.streamURL]?.takeIf { it.isNotEmpty() }
        ?: channel.headers.takeIf { it.isNotEmpty() }
        ?: headersFallback

    private fun fetch(url: String, headers: Map<String, String>) {
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 2_500
            readTimeout = 2_500
            instanceFollowRedirects = true
            requestMethod = "GET"
            setRequestProperty("Range", "bytes=0-65535")
            headers.forEach { (key, value) -> setRequestProperty(key, value) }
        }
        try {
            connection.connect()
            connection.inputStream.use { it.read(ByteArray(READ_BYTES)) }
        } finally {
            runCatching { connection.disconnect() }
        }
    }
}