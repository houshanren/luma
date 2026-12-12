package ai.luma.android.core

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.withContext
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.GZIPInputStream
import kotlin.coroutines.coroutineContext

/// 抓取用的最小 HTTP 层：只发 GET，处理 gzip 与 3xx，超时与 UA 由调用方给。
/// iOS 侧对应 `LumaContentCore/HTTPSourceTransport` + `WebCatalogSupport`。
object Net {

    class HttpError(val code: Int, val body: String) : Exception("站点返回 $code")

    suspend fun text(url: String, headers: Map<String, String> = emptyMap(), timeoutMs: Int = 20_000): String =
        requestAsync(url, "GET", null, headers, timeoutMs).toString(Charsets.UTF_8)

    /// 表单 POST：FoFo 的 `/source/`、IKanPP 的播放接口都要 POST 才给地址。
    suspend fun postForm(
        url: String,
        body: String,
        headers: Map<String, String> = emptyMap(),
        timeoutMs: Int = 20_000,
    ): String = requestAsync(url, "POST", body.toByteArray(), headers, timeoutMs).toString(Charsets.UTF_8)

    /// 可取消的请求：协程被取消（比如用户从 C 栏目切到 D）时立刻 `disconnect()`，
    /// 不等 `readTimeout` 跑完 —— 否则切走后那个 socket 还会白占最多 20 秒。
    private suspend fun requestAsync(
        url: String,
        method: String,
        body: ByteArray?,
        headers: Map<String, String>,
        timeoutMs: Int,
    ): ByteArray {
        val caller = coroutineContext[Job]
        return withContext(Dispatchers.IO) {
            val live = AtomicReference<HttpURLConnection?>(null)
            val watcher = caller?.invokeOnCompletion {
                live.get()?.let { runCatching { it.disconnect() } }
            }
            try {
                request(url, method, body, headers, timeoutMs) { live.set(it) }
            } finally {
                watcher?.dispose()
                live.get()?.let { runCatching { it.disconnect() } }
            }
        }
    }

    fun bytes(url: String, headers: Map<String, String> = emptyMap(), timeoutMs: Int = 20_000): ByteArray =
        request(url, "GET", null, headers, timeoutMs)

    /// 条件请求的结果：`notModified` 为 true 时正文为空，调用方继续用本地缓存。
    class Conditional(val code: Int, val body: String, val etag: String?, val lastModified: String?) {
        val notModified: Boolean get() = code == 304
    }

    /// 带 `If-None-Match` / `If-Modified-Since` 的 GET：清单没变时只回 304，省一次整份下载。
    fun conditionalText(
        url: String,
        headers: Map<String, String> = emptyMap(),
        timeoutMs: Int = 20_000,
        etag: String? = null,
        lastModified: String? = null,
    ): Conditional {
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = timeoutMs
            readTimeout = timeoutMs
            instanceFollowRedirects = true
            setRequestProperty("Accept", "*/*")
            setRequestProperty("Accept-Encoding", "gzip")
            if (!etag.isNullOrBlank()) setRequestProperty("If-None-Match", etag)
            if (!lastModified.isNullOrBlank()) setRequestProperty("If-Modified-Since", lastModified)
            headers.forEach { (key, value) -> setRequestProperty(key, value) }
        }
        try {
            val code = connection.responseCode
            val newEtag = connection.getHeaderField("ETag")
            val newModified = connection.getHeaderField("Last-Modified")
            if (code == 304) {
                return Conditional(code, "", newEtag ?: etag, newModified ?: lastModified)
            }
            val stream = if (code in 200..299) connection.inputStream else connection.errorStream
            val payload = stream?.use { input ->
                val decoded = if (connection.contentEncoding?.contains("gzip") == true) {
                    GZIPInputStream(input)
                } else {
                    input
                }
                val out = ByteArrayOutputStream()
                decoded.copyTo(out)
                out.toByteArray()
            } ?: ByteArray(0)
            if (code !in 200..299) throw HttpError(code, payload.toString(Charsets.UTF_8).take(200))
            return Conditional(code, payload.toString(Charsets.UTF_8), newEtag, newModified)
        } finally {
            connection.disconnect()
        }
    }

    private fun request(
        url: String,
        method: String,
        body: ByteArray?,
        headers: Map<String, String>,
        timeoutMs: Int,
        onOpen: (HttpURLConnection) -> Unit = {},
    ): ByteArray {
        var current = url
        repeat(4) {
            val connection = (URL(current).openConnection() as HttpURLConnection).apply {
                requestMethod = method
                connectTimeout = timeoutMs
                readTimeout = timeoutMs
                instanceFollowRedirects = false
                setRequestProperty("Accept", "*/*")
                setRequestProperty("Accept-Encoding", "gzip")
                headers.forEach { (key, value) -> setRequestProperty(key, value) }
                if (body != null) {
                    doOutput = true
                    if (headers.keys.none { it.equals("Content-Type", ignoreCase = true) }) {
                        setRequestProperty("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
                    }
                }
            }
            onOpen(connection)
            try {
                if (body != null) connection.outputStream.use { it.write(body) }
                val code = connection.responseCode
                if (code in 300..399) {
                    val location = connection.getHeaderField("Location")
                    if (location != null) {
                        current = java.net.URI(current).resolve(location).toString()
                        return@repeat
                    }
                }
                val stream = if (code in 200..299) connection.inputStream else connection.errorStream
                val payload = stream?.use { input ->
                    val stream2 = if (connection.contentEncoding?.contains("gzip") == true) {
                        GZIPInputStream(input)
                    } else {
                        input
                    }
                    val out = ByteArrayOutputStream()
                    stream2.copyTo(out)
                    out.toByteArray()
                } ?: ByteArray(0)
                if (code !in 200..299) throw HttpError(code, payload.toString(Charsets.UTF_8).take(200))
                return payload
            } finally {
                connection.disconnect()
            }
        }
        throw Exception("重定向次数过多")
    }
}