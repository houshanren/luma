package ai.luma.android.mobile

import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.provider.Settings
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import org.json.JSONObject
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserFactory
import java.io.StringReader
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.SocketTimeoutException
import java.net.URL
import java.util.Locale

/// 一台可投屏的电视 / 盒子：名字 + AVTransport 控制地址。
data class CastDevice(
    val id: String,
    val name: String,
    val controlURL: String,
    val serviceType: String,
    val location: String,
)

/// 口播投屏（DLNA / UPnP AVTransport）：在局域网里找 MediaRenderer，
/// 把片源地址交给电视自己拉，手机这边只留一块控制条。
/// 不依赖 Google Cast SDK，国内电视 / 盒子基本都吃这一套。
object DlnaCaster {
    private const val SSDP_ADDR = "239.255.255.250"
    private const val SSDP_PORT = 1900
    private const val SEARCH_TARGET = "urn:schemas-upnp-org:device:MediaRenderer:1"

    /// 搜索附近的电视：组播 M-SEARCH + 拉设备描述，只留带 AVTransport 的。
    suspend fun discover(context: Context, timeoutMs: Long = 2600): List<CastDevice> =
        withContext(Dispatchers.IO) {
            // 部分机型不拿组播锁收不到回包，拿不到就算了，不阻塞搜索。
            val wifi = context.applicationContext
                .getSystemService(Context.WIFI_SERVICE) as? WifiManager
            val lock = runCatching {
                wifi?.createMulticastLock("luma-cast")?.apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }.getOrNull()

            val locations = LinkedHashMap<String, String>()
            runCatching {
                DatagramSocket().use { socket ->
                    socket.soTimeout = 350
                    val group = InetAddress.getByName(SSDP_ADDR)
                    listOf(SEARCH_TARGET, "ssdp:all").forEach { target ->
                        val request = buildString {
                            append("M-SEARCH * HTTP/1.1\r\n")
                            append("HOST: $SSDP_ADDR:$SSDP_PORT\r\n")
                            append("MAN: \"ssdp:discover\"\r\n")
                            append("MX: 2\r\n")
                            append("ST: $target\r\n")
                            append("\r\n")
                        }
                        val bytes = request.toByteArray()
                        runCatching { socket.send(DatagramPacket(bytes, bytes.size, group, SSDP_PORT)) }
                    }
                    val deadline = System.currentTimeMillis() + timeoutMs
                    val buffer = ByteArray(8192)
                    while (System.currentTimeMillis() < deadline) {
                        val packet = DatagramPacket(buffer, buffer.size)
                        try {
                            socket.receive(packet)
                        } catch (_: SocketTimeoutException) {
                            continue
                        }
                        val text = String(packet.data, 0, packet.length, Charsets.UTF_8)
                        val location = header(text, "LOCATION") ?: continue
                        locations[location] = header(text, "USN").orEmpty()
                    }
                }
            }

            coroutineScope {
                locations.keys.take(12).map { location ->
                    async { runCatching { describe(location) }.getOrNull() }
                }.awaitAll()
            }.filterNotNull()
                .distinctBy { it.id }
                .sortedBy { it.name.lowercase(Locale.ROOT) }
                .also { runCatching { lock?.release() } }
        }

    /// 投屏：设地址 → Play → 需要的话跳到当前进度。返回 null 表示成功。
    suspend fun cast(device: CastDevice, url: String, title: String, startMs: Long): String? =
        withContext(Dispatchers.IO) {
            if (!url.startsWith("http", ignoreCase = true)) {
                return@withContext "这条片源不是网络地址，投不过去"
            }
            val metadata = didl(title, url, mimeOf(url))
            val setCode = runCatching {
                soap(
                    device, "SetAVTransportURI",
                    "<InstanceID>0</InstanceID>" +
                        "<CurrentURI>${xmlEscape(url)}</CurrentURI>" +
                        "<CurrentURIMetaData>${xmlEscape(metadata)}</CurrentURIMetaData>",
                )
            }.getOrElse { return@withContext it.message ?: "连不上这台电视" }
            if (setCode !in 200..299) {
                return@withContext "电视拒绝了这条片源（HTTP $setCode）"
            }
            runCatching {
                soap(device, "Play", "<InstanceID>0</InstanceID><Speed>1</Speed>")
                if (startMs > 5_000) {
                    soap(
                        device, "Seek",
                        "<InstanceID>0</InstanceID><Unit>REL_TIME</Unit>" +
                            "<Target>${clockText(startMs)}</Target>",
                    )
                }
            }.getOrElse { return@withContext it.message ?: "电视没开始播放" }
            null
        }

    suspend fun stop(device: CastDevice) = withContext(Dispatchers.IO) {
        runCatching { soap(device, "Stop", "<InstanceID>0</InstanceID>") }
        Unit
    }

    suspend fun setPaused(device: CastDevice, paused: Boolean) = withContext(Dispatchers.IO) {
        runCatching {
            if (paused) {
                soap(device, "Pause", "<InstanceID>0</InstanceID>")
            } else {
                soap(device, "Play", "<InstanceID>0</InstanceID><Speed>1</Speed>")
            }
        }
        Unit
    }

    suspend fun seek(device: CastDevice, ms: Long) = withContext(Dispatchers.IO) {
        runCatching {
            soap(
                device, "Seek",
                "<InstanceID>0</InstanceID><Unit>REL_TIME</Unit>" +
                    "<Target>${clockText(ms)}</Target>",
            )
        }
        Unit
    }

    // MARK: - 设备描述

    /// 拉 LOCATION 指向的描述文件，解析名字与 AVTransport 控制地址。
    private fun describe(location: String): CastDevice? {
        val connection = URL(location).openConnection() as HttpURLConnection
        connection.connectTimeout = 2500
        connection.readTimeout = 2500
        val xml = connection.inputStream.bufferedReader().use { it.readText() }
        connection.disconnect()

        val parser = XmlPullParserFactory.newInstance().newPullParser()
        parser.setInput(StringReader(xml))
        var name: String? = null
        var serviceType: String? = null
        var controlURL: String? = null
        var inService = false
        var pendingType: String? = null
        var pendingControl: String? = null
        var event = parser.eventType
        while (event != XmlPullParser.END_DOCUMENT) {
            when (event) {
                XmlPullParser.START_TAG -> when (parser.name.lowercase(Locale.ROOT)) {
                    "service" -> {
                        inService = true
                        pendingType = null
                        pendingControl = null
                    }
                    "friendlyname" -> if (name == null) name = parser.nextText().trim()
                    "servicetype" -> if (inService) pendingType = parser.nextText().trim()
                    "controlurl" -> if (inService) pendingControl = parser.nextText().trim()
                }
                XmlPullParser.END_TAG -> if (parser.name.equals("service", true)) {
                    // 一台设备可能带多个服务，优先 AVTransport。
                    if (serviceType == null && pendingType != null &&
                        pendingControl != null && pendingType.contains("AVTransport")
                    ) {
                        serviceType = pendingType
                        controlURL = resolve(location, pendingControl)
                    }
                    inService = false
                }
            }
            event = parser.next()
        }
        val type = serviceType ?: return null
        val control = controlURL ?: return null
        val label = name?.takeIf { it.isNotBlank() } ?: runCatching { URL(location).host }.getOrDefault("电视")
        return CastDevice(
            id = location,
            name = label,
            controlURL = control,
            serviceType = type,
            location = location,
        )
    }

    // MARK: - SOAP

    private fun soap(device: CastDevice, action: String, body: String): Int {
        val connection = URL(device.controlURL).openConnection() as HttpURLConnection
        connection.requestMethod = "POST"
        connection.connectTimeout = 4000
        connection.readTimeout = 8000
        connection.doOutput = true
        connection.setRequestProperty("Content-Type", "text/xml; charset=\"utf-8\"")
        connection.setRequestProperty("SOAPACTION", "\"${device.serviceType}#$action\"")
        val envelope = buildString {
            append("<?xml version=\"1.0\" encoding=\"utf-8\"?>")
            append("<s:Envelope s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\" ")
            append("xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\">")
            append("<s:Body><u:").append(action).append(" xmlns:u=\"").append(device.serviceType).append("\">")
            append(body)
            append("</u:").append(action).append("></s:Body></s:Envelope>")
        }
        connection.outputStream.use { it.write(envelope.toByteArray(Charsets.UTF_8)) }
        val code = connection.responseCode
        runCatching {
            (if (code in 200..299) connection.inputStream else connection.errorStream)?.close()
        }
        connection.disconnect()
        return code
    }

    private fun didl(title: String, url: String, mime: String): String = buildString {
        append("<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" ")
        append("xmlns:dc=\"http://purl.org/dc/elements/1.1/\" ")
        append("xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\">")
        append("<item id=\"0\" parentID=\"-1\" restricted=\"1\">")
        append("<dc:title>").append(xmlEscape(title)).append("</dc:title>")
        append("<upnp:class>object.item.videoItem</upnp:class>")
        append("<res protocolInfo=\"http-get:*:").append(mime).append(":*\">")
        append(xmlEscape(url)).append("</res>")
        append("</item></DIDL-Lite>")
    }

    // MARK: - 小工具

    private fun header(text: String, name: String): String? = text.lineSequence()
        .firstOrNull { it.startsWith("$name:", ignoreCase = true) }
        ?.substringAfter(':')
        ?.trim()

    private fun resolve(base: String, path: String): String =
        runCatching { URL(URL(base), path.trim()).toString() }.getOrDefault(path.trim())

    private fun xmlEscape(value: String): String = value
        .replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace("\"", "&quot;")
        .replace("'", "&apos;")

    /// 接收端靠扩展名 / mime 判断能不能播：先按地址猜，猜不到按 mp4。
    private fun mimeOf(url: String): String = when {
        url.contains(".m3u8", ignoreCase = true) -> "application/vnd.apple.mpegurl"
        url.contains(".mpd", ignoreCase = true) -> "application/dash+xml"
        url.contains(".webm", ignoreCase = true) -> "video/webm"
        url.contains(".mkv", ignoreCase = true) -> "video/x-matroska"
        url.contains(".flv", ignoreCase = true) -> "video/x-flv"
        else -> "video/mp4"
    }

    /// DLNA 的 Seek 用 `hh:mm:ss`。
    private fun clockText(ms: Long): String {
        val total = (ms / 1000).coerceAtLeast(0)
        return String.format(Locale.US, "%02d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
    }
}

/// 上次投屏的设备：面板打开时先给一条「再投一次」，不用等搜索。
object CastStore {
    private const val FILE = "luma.cast"

    fun last(context: Context): CastDevice? {
        val raw = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            .getString("last", null) ?: return null
        return runCatching {
            val json = JSONObject(raw)
            CastDevice(
                id = json.getString("id"),
                name = json.getString("name"),
                controlURL = json.getString("controlURL"),
                serviceType = json.getString("serviceType"),
                location = json.getString("location"),
            )
        }.getOrNull()
    }

    fun remember(context: Context, device: CastDevice) {
        val json = JSONObject()
            .put("id", device.id)
            .put("name", device.name)
            .put("controlURL", device.controlURL)
            .put("serviceType", device.serviceType)
            .put("location", device.location)
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE)
            .edit().putString("last", json.toString()).apply()
    }
}

/// 系统「无线投屏 / 屏幕镜像」：DLNA 只投片源，镜像整屏要靠系统设置。
fun openSystemMirror(context: Context) {
    val candidates = listOf(
        Intent("android.settings.CAST_SETTINGS"),
        Intent(Settings.ACTION_WIRELESS_SETTINGS),
        Intent(Settings.ACTION_SETTINGS),
    )
    val intent = candidates.firstOrNull {
        it.resolveActivity(context.packageManager) != null
    } ?: return
    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    runCatching { context.startActivity(intent) }
}