package ai.luma.android.core

import android.content.Context
import android.util.Base64
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserFactory
import java.net.HttpURLConnection
import java.net.URL

/// 网盘账户：WebDAV（群晖 / 威联通 / 坚果云 / Alist 都能接）。
@Serializable
data class CloudAccount(
    val id: String,
    val name: String,
    val baseURL: String,
    val username: String = "",
    val password: String = "",
) {
    val domain: String get() = runCatching { java.net.URI(baseURL).host ?: baseURL }.getOrDefault(baseURL)
}

/// 网盘里的一条：目录或文件。
data class CloudEntry(
    val name: String,
    val path: String,
    val isDirectory: Boolean,
    val size: Long,
    val contentType: String?,
) {
    val isImage: Boolean get() = contentType?.startsWith("image/") == true ||
        name.lowercase().let { it.endsWith(".jpg") || it.endsWith(".jpeg") || it.endsWith(".png") ||
            it.endsWith(".webp") || it.endsWith(".heic") || it.endsWith(".gif") }

    val isVideo: Boolean get() = contentType?.startsWith("video/") == true ||
        name.lowercase().let { it.endsWith(".mp4") || it.endsWith(".mov") || it.endsWith(".m4v") ||
            it.endsWith(".mkv") || it.endsWith(".ts") || it.endsWith(".m3u8") }
}

class CloudStore(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("luma.cloud", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    fun accounts(): List<CloudAccount> {
        val raw = prefs.getString("accounts", null) ?: return emptyList()
        return runCatching {
            json.decodeFromString(ListSerializer(CloudAccount.serializer()), raw)
        }.getOrDefault(emptyList())
    }

    fun add(account: CloudAccount) {
        val next = accounts().filterNot { it.id == account.id } + account
        prefs.edit()
            .putString("accounts", json.encodeToString(ListSerializer(CloudAccount.serializer()), next))
            .apply()
    }

    fun remove(id: String) {
        val next = accounts().filterNot { it.id == id }
        prefs.edit()
            .putString("accounts", json.encodeToString(ListSerializer(CloudAccount.serializer()), next))
            .apply()
    }
}

/// 最小 WebDAV 客户端：列目录 + 拼文件地址，够「网盘 › 浏览 › 看图片 / 放视频」这一条链。
object WebDAV {

    private const val PROPFIND_BODY = """<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:"><d:prop>
<d:displayname/><d:getcontentlength/><d:getcontenttype/><d:getlastmodified/><d:resourcetype/>
</d:prop></d:propfind>"""

    fun authHeaders(account: CloudAccount): Map<String, String> =
        if (account.username.isBlank()) emptyMap()
        else mapOf(
            "Authorization" to "Basic " + Base64.encodeToString(
                "${account.username}:${account.password}".toByteArray(), Base64.NO_WRAP,
            ),
        )

    fun normalizeBase(raw: String): String {
        var text = raw.trim()
        if (!text.startsWith("http://") && !text.startsWith("https://")) text = "https://$text"
        return text.trimEnd('/')
    }

    fun fileURL(account: CloudAccount, path: String): String =
        account.baseURL.trimEnd('/') + path.split('/').filter { it.isNotEmpty() }
            .joinToString("/", prefix = "/") { encode(it) }

    fun list(account: CloudAccount, path: String): List<CloudEntry> {
        val url = URL(fileURL(account, path))
        val connection = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 10_000
            readTimeout = 20_000
            requestMethod = "PROPFIND"
            doOutput = true
            setRequestProperty("Depth", "1")
            setRequestProperty("Content-Type", "application/xml; charset=utf-8")
            authHeaders(account).forEach { (key, value) -> setRequestProperty(key, value) }
        }
        try {
            connection.outputStream.use { it.write(PROPFIND_BODY.toByteArray()) }
            val code = connection.responseCode
            val body = (if (code in 200..299) connection.inputStream else connection.errorStream)
                ?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
            if (code == 401) throw LumaApiException.Transport("网盘账号或密码不对")
            if (code !in 200..299) throw LumaApiException.Http(code, body)
            return parse(body, account, path)
        } finally {
            connection.disconnect()
        }
    }

    private fun parse(xml: String, account: CloudAccount, parent: String): List<CloudEntry> {
        val parser = XmlPullParserFactory.newInstance().newPullParser()
        parser.setInput(xml.reader())
        val entries = mutableListOf<CloudEntry>()
        var href: String? = null
        var isDirectory = false
        var size = 0L
        var contentType: String? = null
        var inResponse = false
        var event = parser.eventType
        while (event != XmlPullParser.END_DOCUMENT) {
            when (event) {
                XmlPullParser.START_TAG -> when (parser.name.lowercase()) {
                    "response" -> {
                        inResponse = true
                        href = null
                        isDirectory = false
                        size = 0L
                        contentType = null
                    }
                    "href" -> if (inResponse) href = parser.nextText().trim()
                    "collection" -> if (inResponse) isDirectory = true
                    "getcontentlength" -> if (inResponse) size = parser.nextText().trim().toLongOrNull() ?: 0L
                    "getcontenttype" -> if (inResponse) contentType = parser.nextText().trim()
                }
                XmlPullParser.END_TAG -> if (parser.name.equals("response", true) && inResponse) {
                    inResponse = false
                    href?.let { raw ->
                        val decoded = runCatching { java.net.URLDecoder.decode(raw, "UTF-8") }.getOrDefault(raw)
                        val absolutePath = if (decoded.startsWith("http")) {
                            runCatching { java.net.URI(decoded).path }.getOrNull() ?: decoded
                        } else {
                            decoded
                        }
                        // 账户地址带子路径（如 /dav）时剥掉，剩下的才是网盘内的路径。
                        val basePath = runCatching { java.net.URI(account.baseURL).path.orEmpty() }.getOrDefault("")
                            .trimEnd('/')
                        val relative = if (basePath.isNotEmpty() && absolutePath.startsWith(basePath)) {
                            absolutePath.removePrefix(basePath)
                        } else {
                            absolutePath
                        }
                        val cleaned = "/" + relative.split('/').filter { it.isNotEmpty() }.joinToString("/")
                        val parentClean = "/" + parent.split('/').filter { it.isNotEmpty() }.joinToString("/")
                        val name = cleaned.trimEnd('/').substringAfterLast('/')
                        if (cleaned.trimEnd('/') != parentClean.trimEnd('/') && name.isNotEmpty()) {
                            entries += CloudEntry(name, cleaned, isDirectory, size, contentType)
                        }
                    }
                }
            }
            event = parser.next()
        }
        return entries.sortedWith(compareByDescending<CloudEntry> { it.isDirectory }.thenBy { it.name.lowercase() })
    }

    private fun encode(value: String): String =
        java.net.URLEncoder.encode(value, "UTF-8").replace("+", "%20")
}