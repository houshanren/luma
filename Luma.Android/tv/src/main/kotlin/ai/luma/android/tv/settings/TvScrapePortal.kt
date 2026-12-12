package ai.luma.android.tv.settings

/// 手机扫码配置：电视起一个只读局域网页，手机扫码打开后把 TMDB / 豆瓣 的配置填进去，
/// 提交即写入电视本机偏好。电视上打字太难，这条路比遥控器输入快一个数量级。
///
/// 说明（也写在手机页面上）：
/// - TMDB 的 API Key 只能本人到 themoviedb.org 申请，任何工具都「自动生成」不了；
///   但扫码后手机会直接给出申请入口，复制粘贴即可，不用在电视上敲。
/// - 豆瓣没有开放 API，Cookie 只能从浏览器登录态里拿；手机浏览器也无法跨域读豆瓣的 Cookie，
///   所以仍是「复制 → 粘贴」，只是粘贴发生在手机上。

import ai.luma.android.tv.data.TvPrefs
import android.graphics.Bitmap
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.BufferedReader
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import kotlin.concurrent.thread

class TvScrapePortal(
    private val prefs: TvPrefs,
) {

    @Volatile
    private var server: ServerSocket? = null

    @Volatile
    var port: Int = 0
        private set

    @Volatile
    var savedCount: Int = 0
        private set

    /// 整个进程共用一枚令牌：页面和二维码可能由不同实例生成，令牌必须一致。
    val token: String get() = TOKEN

    val running: Boolean get() = server != null

    fun start(): String? {
        if (server != null) return url()
        val socket = runCatching { ServerSocket(0) }.getOrNull() ?: return null
        port = socket.localPort
        server = socket
        thread(name = "TvScrapePortal", isDaemon = true) {
            while (server != null) {
                val client = runCatching { socket.accept() }.getOrNull() ?: break
                runCatching { handle(client) }
                runCatching { client.close() }
            }
        }
        return url()
    }

    fun stop() {
        val current = server ?: return
        server = null
        runCatching { current.close() }
    }

    fun url(): String? {
        val ip = localIpv4() ?: return null
        return "http://$ip:$port/t?k=$token"
    }

    private fun handle(client: Socket) {
        client.soTimeout = 6_000
        val input = client.getInputStream().bufferedReader()
        val requestLine = input.readLine().orEmpty()
        if (requestLine.isEmpty()) return
        val parts = requestLine.split(' ')
        if (parts.size < 2) return
        val method = parts[0]
        val path = parts[1]
        var contentLength = 0
        while (true) {
            val line = input.readLine() ?: break
            if (line.isEmpty()) break
            if (line.startsWith("Content-Length:", ignoreCase = true)) {
                contentLength = line.substringAfter(':').trim().toIntOrNull() ?: 0
            }
        }
        val query = path.substringAfter('?', "")
        val params = parseForm(query)
        ai.luma.android.tv.data.TvDiag.add("扫码配置", "${method} $path token=$token")
        if (params["k"] != token) {
            respond(client, 403, "配置链接已失效，请在电视上重新打开扫码页。")
            return
        }
        when {
            method == "GET" && path.startsWith("/t") -> respond(client, 200, formHtml())
            method == "POST" && path.startsWith("/save") -> {
                val body = CharArray(contentLength).let { buffer ->
                    val read = input.read(buffer)
                    if (read <= 0) "" else String(buffer, 0, read)
                }
                val form = parseForm(body)
                save(form)
                savedCount += 1
                respond(client, 200, doneHtml())
            }

            else -> respond(client, 404, "没有这个页面")
        }
    }

    private fun save(form: Map<String, String>) {
        form["tmdbKey"]?.let { prefs.tmdbKey = it.trim() }
        form["doubanCookie"]?.let { prefs.doubanCookie = it.trim() }
        form["enabled"]?.let { prefs.scrapeEnabled = it == "1" }
    }

    private fun respond(client: Socket, status: Int, body: String) {
        val bytes = body.toByteArray(Charsets.UTF_8)
        val header = buildString {
            append("HTTP/1.1 $status OK\r\n")
            append("Content-Type: text/html; charset=utf-8\r\n")
            append("Content-Length: ${bytes.size}\r\n")
            append("Cache-Control: no-store\r\n")
            append("Connection: close\r\n\r\n")
        }
        client.getOutputStream().apply {
            write(header.toByteArray(Charsets.UTF_8))
            write(bytes)
            flush()
        }
    }

    private fun parseForm(raw: String): Map<String, String> {
        if (raw.isBlank()) return emptyMap()
        return raw.split('&').mapNotNull { pair ->
            val index = pair.indexOf('=')
            if (index <= 0) return@mapNotNull null
            val key = URLDecoder.decode(pair.substring(0, index), "UTF-8")
            val value = URLDecoder.decode(pair.substring(index + 1), "UTF-8")
            key to value
        }.toMap()
    }

    private fun formHtml(): String = """
<!doctype html><html lang="zh-CN"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>拾光 TV · 搜刮配置</title>
<style>
body{margin:0;background:#0f1115;color:#e8eaf0;font:15px/1.6 -apple-system,system-ui,sans-serif}
main{max-width:520px;margin:0 auto;padding:20px 18px 48px}
h1{font-size:19px;margin:6px 0 2px}p.sub{color:#8b93a7;font-size:12px;margin:0 0 18px}
label{display:block;font-size:12px;color:#aab2c4;margin:14px 0 6px}
input,textarea{width:100%;box-sizing:border-box;background:#171a21;border:1px solid #2a2f3a;border-radius:10px;color:#e8eaf0;padding:11px 12px;font-size:14px}
textarea{min-height:88px;resize:vertical}
button{width:100%;margin-top:22px;background:#3d7bff;border:0;color:#fff;font-size:16px;font-weight:600;padding:14px;border-radius:12px}
.hint{background:#151922;border:1px solid #232936;border-radius:10px;padding:10px 12px;font-size:12px;color:#98a1b5;margin-top:14px}
a{color:#7aa7ff}
img{display:block;margin:14px auto 0;width:150px}
</style></head><body><main>
<h1>拾光 TV · 搜刮配置</h1>
<p class="sub">填完点保存，电视上会立刻生效，不用在电视上打字。</p>
<form method="post" action="/save?k=${token}">
  <label>TMDB API Key</label>
  <input name="tmdbKey" value="${escape(prefs.tmdbKey)}" placeholder="32 位 Key 或 Read Access Token" autocomplete="off">
  <div class="hint">没有 Key？打开 <a href="https://www.themoviedb.org/settings/api" target="_blank">themoviedb.org/settings/api</a> 申请。v3 的「API Key」和 v4 的「Read Access Token」都能直接粘贴，电视上会自动识别。</div>

  <label>豆瓣 Cookie（可不填）</label>
  <textarea name="doubanCookie" placeholder="bid=...; dbcl2=...">${escape(prefs.doubanCookie)}</textarea>
  <div class="hint">不填也能用：详情页走手机端接口，不需要登录态。只有旧接口兜底时才读这里的 Cookie。</div>

  <label>搜刮总开关</label>
  <input name="enabled" value="1" type="checkbox" ${if (prefs.scrapeEnabled) "checked" else ""} style="width:auto">

  <button type="submit">保存到电视</button>
</form>
<p class="sub" style="margin-top:26px">只在本机保存，不上传、不同步。配置页只在电视打开时可用。</p>
</main></body></html>
""".trimIndent()

    private fun doneHtml(): String = """
<!doctype html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>已保存</title>
<style>body{margin:0;background:#0f1115;color:#e8eaf0;font:16px/1.7 -apple-system,system-ui,sans-serif;display:flex;min-height:100vh;align-items:center;justify-content:center}
main{text-align:center;padding:24px}h1{font-size:20px;margin:0 0 8px;color:#6ee7a8}p{color:#98a1b5;font-size:13px;margin:0}</style>
</head><body><main><h1>已保存到电视</h1><p>可以关闭这个页面，回到电视继续。</p></main></body></html>
""".trimIndent()

    private fun escape(value: String): String = value
        .replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace("\"", "&quot;")

    private fun localIpv4(): String? = runCatching {
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback }
            .flatMap { it.inetAddresses.toList() }
            .filterIsInstance<Inet4Address>()
            .firstOrNull { it.isSiteLocalAddress }
            ?.hostAddress
    }.getOrNull()

    private companion object {
        const val ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"
        val TOKEN: String = (1..6).map { ALPHABET.random() }.joinToString("")
    }
}

/// 把一段文本画成二维码（TV 上显示，手机扫）。
suspend fun qrBitmap(text: String, size: Int = 560): Bitmap? = withContext(Dispatchers.Default) {
    runCatching {
        val matrix = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, size, size)
        val width = matrix.width
        val height = matrix.height
        val pixels = IntArray(width * height)
        for (y in 0 until height) {
            for (x in 0 until width) {
                pixels[y * width + x] = if (matrix.get(x, y)) 0xFF101218.toInt() else 0xFFFFFFFF.toInt()
            }
        }
        Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply {
            setPixels(pixels, 0, width, 0, 0, width, height)
        }
    }.getOrNull()
}

/// 进程内单例：`ScrapePage` 进出组合不会把正在监听的端口一起带走，
/// 手机上打开的页面永远是电视上那张二维码指向的那一个。
internal object TvScrapePortalHolder {
    @Volatile
    private var instance: TvScrapePortal? = null

    fun get(prefs: TvPrefs): TvScrapePortal =
        instance ?: synchronized(this) {
            instance ?: TvScrapePortal(prefs).also { instance = it }
        }
}
