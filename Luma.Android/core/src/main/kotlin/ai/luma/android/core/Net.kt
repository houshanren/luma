package ai.luma.android.core

import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.zip.GZIPInputStream

/// 抓取用的最小 HTTP 层：只发 GET，处理 gzip 与 3xx，超时与 UA 由调用方给。
/// iOS 侧对应 `LumaContentCore/HTTPSourceTransport` + `WebCatalogSupport`。
object Net {

    class HttpError(val code: Int, val body: String) : Exception("站点返回 $code")

    suspend fun text(url: String, headers: Map<String, String> = emptyMap(), timeoutMs: Int = 20_000): String =
        bytes(url, headers, timeoutMs).toString(Charsets.UTF_8)

    fun bytes(url: String, headers: Map<String, String> = emptyMap(), timeoutMs: Int = 20_000): ByteArray {
        var current = url
        repeat(4) {
            val connection = (URL(current).openConnection() as HttpURLConnection).apply {
                connectTimeout = timeoutMs
                readTimeout = timeoutMs
                instanceFollowRedirects = false
                setRequestProperty("Accept", "*/*")
                setRequestProperty("Accept-Encoding", "gzip")
                headers.forEach { (key, value) -> setRequestProperty(key, value) }
            }
            try {
                val code = connection.responseCode
                if (code in 300..399) {
                    val location = connection.getHeaderField("Location") ?: return@repeat
                    current = java.net.URI(current).resolve(location).toString()
                    return@repeat
                }
                val stream = if (code in 200..299) connection.inputStream else connection.errorStream
                val body = stream?.use { input ->
                    val stream2 = if (connection.contentEncoding?.contains("gzip") == true) {
                        GZIPInputStream(input)
                    } else {
                        input
                    }
                    val out = ByteArrayOutputStream()
                    stream2.copyTo(out)
                    out.toByteArray()
                } ?: ByteArray(0)
                if (code !in 200..299) throw HttpError(code, body.toString(Charsets.UTF_8).take(200))
                return body
            } finally {
                connection.disconnect()
            }
        }
        throw Exception("重定向次数过多")
    }
}