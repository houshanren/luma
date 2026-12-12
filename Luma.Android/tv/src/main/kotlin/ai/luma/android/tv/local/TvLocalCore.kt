package ai.luma.android.tv.local

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/// 本地影院的一类来源。网盘 / SMB / WebDAV / 本机 / 主机共用一张表。
enum class LocalSourceKind(val label: String) {
    CLOUD("网盘"),
    SMB("网络存储"),
    WEBDAV("网络存储"),
    LOCAL("本机"),
    HOST("主机"),
}

/// 一条已接入来源。凭据不在这里，统一走 LocalSecretStore。
data class LocalSource(
    val id: String,
    val kind: LocalSourceKind,
    val name: String,
    val detail: String,
    val enabled: Boolean = true,
    val host: String = "",
    val share: String = "",
    val user: String = "",
    val rootPath: String = "",
    val rootUri: String = "",
    val driveId: String = "",
    val parentId: String = "root",
    val account: String = "",
)

/// 来源落盘：只存元数据，密码 / token 在 Keystore 加密的 LocalSecretStore。
class LocalSourceStore(context: Context) {
    private val prefs = context.applicationContext
        .getSharedPreferences("luma.local.sources.v1", Context.MODE_PRIVATE)

    fun all(): List<LocalSource> {
        val raw = prefs.getString("items", null) ?: return emptyList()
        return runCatching {
            val array = JSONArray(raw)
            (0 until array.length()).mapNotNull { index ->
                val o = array.optJSONObject(index) ?: return@mapNotNull null
                LocalSource(
                    id = o.optString("id"),
                    kind = runCatching {
                        LocalSourceKind.valueOf(o.optString("kind"))
                    }.getOrDefault(LocalSourceKind.SMB),
                    name = o.optString("name"),
                    detail = o.optString("detail"),
                    enabled = o.optBoolean("enabled", true),
                    host = o.optString("host"),
                    share = o.optString("share"),
                    user = o.optString("user"),
                    rootPath = o.optString("rootPath"),
                    rootUri = o.optString("rootUri"),
                    driveId = o.optString("driveId"),
                    parentId = o.optString("parentId", "root"),
                    account = o.optString("account"),
                )
            }
        }.getOrDefault(emptyList())
    }

    fun save(items: List<LocalSource>) {
        val array = JSONArray()
        items.forEach { s ->
            array.put(JSONObject().apply {
                put("id", s.id)
                put("kind", s.kind.name)
                put("name", s.name)
                put("detail", s.detail)
                put("enabled", s.enabled)
                put("host", s.host)
                put("share", s.share)
                put("user", s.user)
                put("rootPath", s.rootPath)
                put("rootUri", s.rootUri)
                put("driveId", s.driveId)
                put("parentId", s.parentId)
                put("account", s.account)
            })
        }
        prefs.edit().putString("items", array.toString()).apply()
    }

    fun add(source: LocalSource): List<LocalSource> {
        val next = all().filterNot { it.id == source.id } + source
        save(next)
        return next
    }

    fun remove(id: String): List<LocalSource> {
        val next = all().filterNot { it.id == id }
        save(next)
        return next
    }
}

/// 凭据：Android Keystore AES-GCM，不落明文。
class LocalSecretStore(context: Context) {
    private val prefs = context.applicationContext
        .getSharedPreferences("luma.local.secrets.v1", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry)?.secretKey?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        return generator.generateKey()
    }

    fun put(sourceId: String, field: String, value: String?) {
        val slot = "$sourceId:$field"
        if (value.isNullOrBlank()) {
            prefs.edit().remove(slot).apply()
            return
        }
        runCatching {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key())
            val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
            val packed = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) +
                ":" + Base64.encodeToString(encrypted, Base64.NO_WRAP)
            prefs.edit().putString(slot, packed).apply()
        }
    }

    fun get(sourceId: String, field: String): String? {
        val packed = prefs.getString("$sourceId:$field", null) ?: return null
        return runCatching {
            val parts = packed.split(":", limit = 2)
            if (parts.size != 2) return null
            val iv = Base64.decode(parts[0], Base64.NO_WRAP)
            val data = Base64.decode(parts[1], Base64.NO_WRAP)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(data), Charsets.UTF_8)
        }.getOrNull()
    }

    fun clear(sourceId: String) {
        val prefix = "$sourceId:"
        prefs.edit().also { editor ->
            prefs.all.keys.filter { it.startsWith(prefix) }.forEach { editor.remove(it) }
        }.apply()
    }

    private companion object {
        const val ALIAS = "luma.local.secret.v1"
    }
}

// ------------------------------------------------------------
// 阿里云盘扫码 + 列目录 + 取流
// ------------------------------------------------------------

data class AliyunQrSession(
    val ck: String,
    val t: String,
    val code: String,
    val expiresAt: Long,
)

sealed class AliyunQrEvent {
    data object Waiting : AliyunQrEvent()
    data object Scanned : AliyunQrEvent()
    data class Confirmed(val refreshToken: String, val accessToken: String?) : AliyunQrEvent()
    data object ConfirmedWithoutCredential : AliyunQrEvent()
    data object Expired : AliyunQrEvent()
    data object Canceled : AliyunQrEvent()
}

data class AliyunToken(
    val accessToken: String,
    val refreshToken: String,
    val driveId: String,
    val expiresAt: Long,
)

data class AliyunDrive(
    val id: String,
    val name: String,
)

data class AliyunEntry(
    val id: String,
    val name: String,
    val isDir: Boolean,
    val size: Long,
    val updatedAt: String,
    val category: String,
)

/// 阿里云盘网页登录：扫码拿 refresh_token，再刷成 access_token。
/// 只读：列目录、取播放直链，不删除、不上传。
object LocalAliyun {
    private const val APP_NAME = "aliyun_drive"
    private const val FROM_SITE = "52"
    private const val CLIENT_VERSION = "2.0.31"
    private const val PASSPORT = "https://passport.aliyundrive.com"
    private const val API = "https://api.aliyundrive.com"
    private const val WEB_CLIENT_ID = "25dzX3vbYqktVxyX"
    private const val UA =
        "Mozilla/5.0 (Linux; Android 12; Android TV) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
    private const val REFERER = "https://www.aliyundrive.com/"

    private fun headers(): Map<String, String> = mapOf(
        "User-Agent" to UA,
        "Referer" to REFERER,
        "Origin" to "https://www.aliyundrive.com",
        "Accept" to "application/json, text/plain, */*",
    )

    suspend fun generate(): AliyunQrSession = withContext(Dispatchers.IO) {
        val url = PASSPORT + "/newlogin/qrcode/generate.do?" +
            "appName=$APP_NAME&fromSite=$FROM_SITE&appEntrance=web" +
            "&isMobile=false&lang=zh_CN&returnUrl=&bizParams=&_bx-v=$CLIENT_VERSION"
        val json = JSONObject(httpGet(url))
        val data = json.optJSONObject("content")?.optJSONObject("data")
            ?: throw IllegalStateException(json.optString("message", "二维码生成失败"))
        val ck = data.optString("ck")
        val t = data.optString("t")
        val code = data.optString("codeContent")
        if (ck.isBlank() || t.isBlank() || code.isBlank()) {
            throw IllegalStateException("二维码内容为空")
        }
        val ttl = data.optDouble("expiresIn", 120.0).coerceIn(60.0, 300.0)
        AliyunQrSession(
            ck = ck,
            t = t,
            code = code,
            expiresAt = System.currentTimeMillis() + (ttl * 1000).toLong(),
        )
    }

    suspend fun poll(session: AliyunQrSession): AliyunQrEvent = withContext(Dispatchers.IO) {
        val url = PASSPORT + "/newlogin/qrcode/query.do?appName=$APP_NAME&fromSite=$FROM_SITE&_bx-v=$CLIENT_VERSION"
        val form = listOf(
            "t" to session.t,
            "ck" to session.ck,
            "appName" to APP_NAME,
            "appEntrance" to "web",
            "isMobile" to "false",
            "lang" to "zh_CN",
            "returnUrl" to "",
            "fromSite" to FROM_SITE,
            "bizParams" to "",
            "navlanguage" to "zh-CN",
            "navPlatform" to "MacIntel",
        ).joinToString("&") { (k, v) -> "$k=${URLEncoder.encode(v, "UTF-8")}" }

        val json = JSONObject(httpPostForm(url, form))
        val content = json.optJSONObject("content")
        val data = content?.optJSONObject("data")
        if (data == null) return@withContext AliyunQrEvent.Waiting
        when (data.optString("qrCodeStatus").uppercase()) {
            "NEW" -> AliyunQrEvent.Waiting
            "SCANED" -> AliyunQrEvent.Scanned
            "CONFIRMED" -> {
                val refresh = findString(data, "refresh_token")
                    ?: findString(content, "refresh_token")
                    ?: findString(json, "refresh_token")
                    ?: findString(data, "refreshToken")
                if (refresh.isNullOrBlank()) {
                    AliyunQrEvent.ConfirmedWithoutCredential
                } else {
                    AliyunQrEvent.Confirmed(
                        refreshToken = refresh,
                        accessToken = findString(content, "access_token"),
                    )
                }
            }
            "EXPIRED" -> AliyunQrEvent.Expired
            "CANCELED", "CANCELLED" -> AliyunQrEvent.Canceled
            else -> AliyunQrEvent.Waiting
        }
    }

    suspend fun refresh(refreshToken: String): AliyunToken = withContext(Dispatchers.IO) {
        val body = JSONObject()
            .put("grant_type", "refresh_token")
            .put("refresh_token", refreshToken)
            .put("client_id", WEB_CLIENT_ID)
        val json = JSONObject(httpPostJson(API + "/v2/account/token", body))
        val access = json.optString("access_token")
        if (access.isBlank()) throw IllegalStateException("阿里云盘登录已失效")
        val ttl = json.optLong("expires_in", 7200L)
        AliyunToken(
            accessToken = access,
            refreshToken = json.optString("refresh_token", refreshToken),
            driveId = json.optString("default_drive_id"),
            expiresAt = System.currentTimeMillis() + (ttl - 120).coerceAtLeast(300) * 1000,
        )
    }

    suspend fun drives(token: AliyunToken): List<AliyunDrive> = withContext(Dispatchers.IO) {
        val json = JSONObject(httpPostJson(API + "/v2/user/get", JSONObject(), token.accessToken))
        val out = mutableListOf<AliyunDrive>()
        fun add(id: String, name: String) {
            if (id.isNotBlank() && out.none { it.id == id }) out += AliyunDrive(id, name)
        }
        add(json.optString("default_drive_id"), "默认盘")
        add(json.optString("resource_drive_id"), "资源库")
        add(json.optString("backup_drive_id"), "备份盘")
        if (out.isEmpty() && token.driveId.isNotBlank()) add(token.driveId, "默认盘")
        out
    }

    suspend fun list(
        driveId: String,
        parentId: String,
        token: AliyunToken,
        limit: Int = 200,
    ): List<AliyunEntry> = withContext(Dispatchers.IO) {
        val body = JSONObject()
            .put("drive_id", driveId)
            .put("parent_file_id", parentId)
            .put("limit", limit)
            .put("order_by", "name")
            .put("order_direction", "ASC")
        val json = JSONObject(httpPostJson(API + "/adrive/v3/file/list", body, token.accessToken))
        val items = json.optJSONArray("items") ?: JSONArray()
        (0 until items.length()).mapNotNull { index ->
            val o = items.optJSONObject(index) ?: return@mapNotNull null
            val type = o.optString("type")
            AliyunEntry(
                id = o.optString("file_id"),
                name = o.optString("name"),
                isDir = type == "folder",
                size = o.optLong("size", 0L),
                updatedAt = o.optString("updated_at"),
                category = o.optString("category"),
            )
        }
    }

    suspend fun downloadUrl(driveId: String, fileId: String, token: AliyunToken): String =
        withContext(Dispatchers.IO) {
            val body = JSONObject()
                .put("drive_id", driveId)
                .put("file_id", fileId)
                .put("expire_sec", 14400)
            val json = JSONObject(httpPostJson(API + "/v2/file/get_download_url", body, token.accessToken))
            json.optString("url").takeIf { it.isNotBlank() }
                ?: throw IllegalStateException("未获取到播放地址")
        }

    /// 直链播放所需的请求头。阿里云盘网页直链带时效，播放前现取。
    fun playbackHeaders(): Map<String, String> = mapOf(
        "User-Agent" to UA,
        "Referer" to REFERER,
    )

    // ---- HTTP ----

    private fun httpGet(url: String): String {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 20_000
            readTimeout = 20_000
            instanceFollowRedirects = true
            headers().forEach { (k, v) -> setRequestProperty(k, v) }
        }
        return try {
            val code = conn.responseCode
            val text = (if (code in 200..299) conn.inputStream else conn.errorStream)
                ?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
            if (code !in 200..299) throw IllegalStateException("阿里云盘返回 HTTP $code")
            text
        } finally {
            conn.disconnect()
        }
    }

    private fun httpPostForm(url: String, form: String): String {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 20_000
            readTimeout = 20_000
            doOutput = true
            instanceFollowRedirects = true
            headers().forEach { (k, v) -> setRequestProperty(k, v) }
            setRequestProperty("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
        }
        return try {
            conn.outputStream.use { it.write(form.toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            val text = (if (code in 200..299) conn.inputStream else conn.errorStream)
                ?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
            if (code !in 200..299) throw IllegalStateException("阿里云盘返回 HTTP $code")
            text
        } finally {
            conn.disconnect()
        }
    }

    private fun httpPostJson(url: String, body: JSONObject, accessToken: String? = null): String {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 20_000
            readTimeout = 20_000
            doOutput = true
            instanceFollowRedirects = true
            headers().forEach { (k, v) -> setRequestProperty(k, v) }
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("x-canary", "client=web,app=adrive,version=v4.5.0")
            if (!accessToken.isNullOrBlank()) {
                setRequestProperty("Authorization", "Bearer $accessToken")
            }
        }
        return try {
            conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            val text = (if (code in 200..299) conn.inputStream else conn.errorStream)
                ?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
            if (code == 429) throw IllegalStateException("阿里云盘限速，请稍后再试")
            if (code == 401 || code == 403) throw IllegalStateException("阿里云盘授权已过期")
            if (code !in 200..299) {
                val message = runCatching { JSONObject(text).optString("message") }.getOrNull()
                throw IllegalStateException(
                    message?.takeIf { it.isNotBlank() } ?: "阿里云盘返回 HTTP $code"
                )
            }
            text
        } finally {
            conn.disconnect()
        }
    }

    private fun findString(obj: JSONObject?, key: String): String? {
        if (obj == null) return null
        val direct = obj.optString(key)
        if (direct.isNotBlank()) return direct
        val keys = obj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val value = obj.opt(k)
            if (value is JSONObject) findString(value, key)?.let { return it }
        }
        return null
    }

    @Suppress("unused")
    private fun readAll(input: java.io.InputStream): ByteArray {
        val out = ByteArrayOutputStream()
        input.copyTo(out)
        return out.toByteArray()
    }
}

// ------------------------------------------------------------
// SAF（U 盘 / 本机目录）
// ------------------------------------------------------------

data class SafEntry(
    val uri: Uri,
    val name: String,
    val isDir: Boolean,
    val size: Long,
)

/// 用 DocumentsContract 直接列目录，避免为 documentfile 再加一个依赖。
fun listSaf(context: Context, treeUri: Uri, parentDocId: String?): List<SafEntry> {
    val rootId = parentDocId ?: DocumentsContract.getTreeDocumentId(treeUri)
    val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, rootId)
    val columns = arrayOf(
        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
        DocumentsContract.Document.COLUMN_DISPLAY_NAME,
        DocumentsContract.Document.COLUMN_MIME_TYPE,
        DocumentsContract.Document.COLUMN_SIZE,
    )
    val out = mutableListOf<SafEntry>()
    context.contentResolver.query(childrenUri, columns, null, null, null)?.use { cursor ->
        val idIndex = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
        val nameIndex = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
        val mimeIndex = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
        val sizeIndex = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
        while (cursor.moveToNext()) {
            val id = (if (idIndex >= 0) cursor.getString(idIndex) else null) ?: continue
            val name = if (nameIndex >= 0) cursor.getString(nameIndex) else id
            val mime = if (mimeIndex >= 0) cursor.getString(mimeIndex).orEmpty() else ""
            val size = if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) cursor.getLong(sizeIndex) else 0L
            out += SafEntry(
                uri = DocumentsContract.buildDocumentUriUsingTree(treeUri, id),
                name = name.orEmpty().ifBlank { id },
                isDir = mime == DocumentsContract.Document.MIME_TYPE_DIR,
                size = size,
            )
        }
    }
    return out.sortedWith(compareByDescending<SafEntry> { it.isDir }.thenBy { it.name.lowercase() })
}