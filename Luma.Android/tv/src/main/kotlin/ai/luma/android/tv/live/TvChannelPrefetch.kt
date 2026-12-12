package ai.luma.android.tv.live

import ai.luma.android.core.TVChannelInfo
import android.os.SystemClock
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.net.HttpURLConnection
import java.net.URL

/// 换台预热：面板里光标停在哪台、连续换台时的下一台，提前握一次手、拉一小段。
///
/// 不参与解码，只做三件事：解析域名、建立 TCP/TLS、把清单或首个分片的开头几个字节读掉。
/// ExoPlayer 侧用的是 `DefaultHttpDataSource`（底层同样是 HttpURLConnection），
/// 进程内的连接池与 DNS 缓存是共享的，所以正式起播能省掉握手这一两百到几百毫秒。
///
/// 只对「马上要看的台」生效：按键连发时后一次会取消前一次，不会把带宽铺到整张频道表上。
object TvChannelPrefetch {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var job: Job? = null
    private var lastUrl = ""
    private var lastAt = 0L
    @Volatile
    private var playingUrl = ""

    /// 正在播的台不用再预热：换台回来时对着自己再发一遍请求纯属浪费。
    fun markPlaying(url: String?) {
        playingUrl = url.orEmpty()
    }

    fun prefetch(channel: TVChannelInfo?, reason: String) {
        val info = channel ?: return
        val url = info.streamURL.takeIf { it.isNotBlank() } ?: return
        if (url == playingUrl) return
        val now = SystemClock.elapsedRealtime()
        // 同一个地址 20 秒内不重复握手：面板上下浏览时来回经过同一行很常见。
        if (url == lastUrl && now - lastAt < 20_000L) return
        lastUrl = url
        lastAt = now
        val headers = info.lineHeaders[url] ?: info.headers
        job?.cancel()
        job = scope.launch {
            // 方向键连按：停在哪台才预热哪台，中间经过的不算。
            delay(280)
            val started = SystemClock.elapsedRealtime()
            runCatching { warm(url, headers) }
                .onSuccess {
                    android.util.Log.i(
                        "LumaPlay",
                        "预热 ${info.name} ${SystemClock.elapsedRealtime() - started}ms ($reason) ${url.substringBefore('?').take(70)}",
                    )
                }
                .onFailure {
                    // 预热失败不打扰用户：正式切过去时还有完整的换线 / 重试链路兜底。
                    android.util.Log.d("LumaPlay", "预热失败 ${info.name} ${it.javaClass.simpleName} ($reason)")
                }
        }
    }

    private fun warm(url: String, headers: Map<String, String>) {
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 2_500
            readTimeout = 2_500
            instanceFollowRedirects = true
            requestMethod = "GET"
            headers.forEach { (key, value) -> setRequestProperty(key, value) }
            // 连续流（.ts / .flv）只取开头一小段就断开；m3u8 本身很小，整份都能读完。
            if (!url.contains(".m3u8", ignoreCase = true)) {
                setRequestProperty("Range", "bytes=0-65535")
            }
        }
        try {
            connection.connect()
            connection.inputStream.use { it.read(ByteArray(8 * 1024)) }
        } finally {
            runCatching { connection.disconnect() }
        }
    }
}