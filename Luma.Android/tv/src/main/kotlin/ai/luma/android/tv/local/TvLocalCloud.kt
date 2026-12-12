package ai.luma.android.tv.local

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.math.BigInteger
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.KeyFactory
import java.security.SecureRandom
import java.security.interfaces.RSAPublicKey
import java.security.spec.RSAPublicKeySpec
import java.util.UUID
import javax.crypto.Cipher

/// 网盘目录里的一条条目。夸克 / 115 / 百度共用。
data class LocalNode(
    val id: String,
    val name: String,
    val isDir: Boolean,
    val size: Long,
    /// 取流时需要的附加标识：115 是 pickcode，百度是完整路径，夸克是 fid。
    val mark: String = "",
    val isVideo: Boolean = false,
    val updatedAt: Long = 0,
)

/// 扫码状态：三家都只有「等待 / 已扫 / 确认 / 过期」四态。
sealed class CookieQrEvent {
    data object Waiting : CookieQrEvent()
    data object Scanned : CookieQrEvent()
    data class Confirmed(val cookie: String, val account: String = "", val token: String = "") : CookieQrEvent()
    data object Expired : CookieQrEvent()
    data object Canceled : CookieQrEvent()
}

/// 三家网盘的公共 HTTP：HttpURLConnection 包一层，统一超时、头、错误提示。
internal object LocalHttp {
    class Response(
        val code: Int,
        val body: String,
        val bytes: ByteArray,
        val headers: Map<String, List<String>>,
    ) {
        fun json(): JSONObject = JSONObject(body)

        /// Set-Cookie 可能有多条，HttpURLConnection 会把同名头合并成列表。
        fun cookies(): List<String> = headers.entries
            .filter { it.key.equals("Set-Cookie", ignoreCase = true) }
            .flatMap { it.value }
    }

    fun request(
        url: String,
        method: String = "GET",
        headers: Map<String, String> = emptyMap(),
        body: ByteArray? = null,
        contentType: String? = null,
        readTimeoutMs: Int = 20_000,
        followRedirects: Boolean = true,
    ): Response {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 15_000
            readTimeout = readTimeoutMs
            instanceFollowRedirects = followRedirects
            headers.forEach { (k, v) -> setRequestProperty(k, v) }
            if (contentType != null) setRequestProperty("Content-Type", contentType)
            if (body != null) {
                doOutput = true
                setRequestProperty("Content-Length", body.size.toString())
            }
        }
        return try {
            if (body != null) conn.outputStream.use { it.write(body) }
            val code = conn.responseCode
            val raw = (if (code in 200..299) conn.inputStream else conn.errorStream)
                ?.use { it.readBytes() } ?: ByteArray(0)
            Response(
                code = code,
                body = raw.toString(Charsets.UTF_8),
                bytes = raw,
                headers = conn.headerFields ?: emptyMap(),
            )
        } finally {
            conn.disconnect()
        }
    }

    fun formBody(fields: Map<String, String>): ByteArray =
        fields.entries.joinToString("&") { (k, v) -> "$k=${enc(v)}" }.toByteArray(Charsets.UTF_8)

    fun enc(value: String): String = URLEncoder.encode(value, "UTF-8")

    fun requireOk(response: Response, site: String): JSONObject {
        if (response.code == 401 || response.code == 403) {
            throw IllegalStateException("$site 授权已过期，请重新扫码")
        }
        if (response.code !in 200..299) {
            throw IllegalStateException("$site 返回 HTTP ${response.code}")
        }
        return runCatching { response.json() }
            .getOrElse { throw IllegalStateException("$site 返回内容无法解析") }
    }
}

// ------------------------------------------------------------
// 夸克网盘：扫码直接换 Cookie，列目录 / 取播放地址都带同一个 Cookie
// ------------------------------------------------------------

object LocalQuark {
    private const val CLIENT_ID = "532"
    const val UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 " +
        "(KHTML, like Gecko) quark-cloud-drive/2.5.20 Chrome/100.0.4896.160 " +
        "Electron/18.3.5.4-b478491100 Safari/537.36 Channel/pckk_other_ch"
    private const val REFERER = "https://pan.quark.cn"
    private const val QR_BASE = "https://uop.quark.cn"
    private const val API_BASE = "https://drive.quark.cn"

    data class Session(val token: String, val code: String, val expiresAt: Long)

    fun headers(cookie: String): Map<String, String> = mapOf(
        "Cookie" to cookie,
        "User-Agent" to UA,
        "Referer" to REFERER,
    )

    suspend fun generate(): Session = withContext(Dispatchers.IO) {
        val url = "$QR_BASE/cas/ajax/getTokenForQrcodeLogin?client_id=$CLIENT_ID&v=1.2" +
            "&request_id=${UUID.randomUUID()}"
        val json = LocalHttp.requireOk(LocalHttp.request(url, headers = browserHeaders()), "夸克网盘")
        val token = json.optJSONObject("data")
            ?.optJSONObject("members")
            ?.optString("token")
            .orEmpty()
        if (token.isBlank()) {
            throw IllegalStateException(json.optString("message").ifBlank { "二维码生成失败，请稍后重试" })
        }
        val code = "https://su.quark.cn/4_eMHBJ?token=$token&client_id=$CLIENT_ID&ssb=weblogin" +
            "&uc_param_str=&uc_biz_str=S:custom|OPT:SAREA@0|OPT:IMMERSIVE@1|OPT:BACK_BTN_STYLE@0"
        Session(token, code, System.currentTimeMillis() + 120_000)
    }

    suspend fun poll(token: String): CookieQrEvent = withContext(Dispatchers.IO) {
        val url = "$QR_BASE/cas/ajax/getServiceTicketByQrcodeToken?client_id=$CLIENT_ID&v=1.2" +
            "&token=${LocalHttp.enc(token)}&request_id=${UUID.randomUUID()}"
        val json = LocalHttp.requireOk(LocalHttp.request(url, headers = browserHeaders()), "夸克网盘")
        val ticket = json.optJSONObject("data")
            ?.optJSONObject("members")
            ?.optString("service_ticket")
            .orEmpty()
        // 2000000 = 已确认；50004001 = 还没扫码。
        if (json.optInt("status") == 2000000 && ticket.isNotBlank()) {
            val cookie = exchange(ticket)
            return@withContext CookieQrEvent.Confirmed(cookie)
        }
        CookieQrEvent.Waiting
    }

    /// service_ticket → 完整登录 Cookie：登录接口把 Cookie 放在 Set-Cookie 里。
    private fun exchange(serviceTicket: String): String {
        val response = LocalHttp.request(
            "https://pan.quark.cn/account/info?st=${LocalHttp.enc(serviceTicket)}&lw=scan",
            headers = browserHeaders(),
            followRedirects = false,
        )
        val pairs = response.cookies().mapNotNull { raw ->
            raw.substringBefore(';').takeIf { it.contains('=') }
        }.distinct()
        if (pairs.isEmpty()) throw IllegalStateException("登录响应未包含 Cookie，请重试")
        return pairs.joinToString("; ")
    }

    suspend fun list(cookie: String, folderId: String): List<LocalNode> = withContext(Dispatchers.IO) {
        val out = mutableListOf<LocalNode>()
        var page = 1
        while (page <= 10) {
            val url = "$API_BASE/1/clouddrive/file/sort?pr=ucpro&fr=pc&uc_param_str=" +
                "&pdir_fid=${if (folderId.isBlank()) "0" else folderId}" +
                "&_page=$page&_size=200&_fetch_total=1&_fetch_sub_dirs=0" +
                "&_sort=file_type:asc,updated_at:desc"
            val json = LocalHttp.requireOk(LocalHttp.request(url, headers = headers(cookie)), "夸克网盘")
            val data = json.optJSONObject("data") ?: break
            val list = data.optJSONArray("list") ?: break
            for (i in 0 until list.length()) {
                val item = list.optJSONObject(i) ?: continue
                val fid = item.optString("fid")
                val name = item.optString("file_name")
                if (fid.isBlank() || name.isBlank()) continue
                val isDir = item.optInt("file_type", 1) == 0
                out += LocalNode(
                    id = fid,
                    name = name,
                    isDir = isDir,
                    size = item.optLong("size"),
                    mark = fid,
                    isVideo = !isDir && (item.optInt("category") == 1 ||
                        item.optString("obj_category").equals("video", true)),
                    updatedAt = item.optLong("updated_at"),
                )
            }
            val total = data.optJSONObject("metadata")?.optInt("_total") ?: out.size
            if (list.length() < 200 || out.size >= total) break
            page += 1
        }
        out.sortedWith(compareByDescending<LocalNode> { it.isDir }.thenBy { it.name.lowercase() })
    }

    /// 播放地址走转码接口；受限内容（risk_type ≠ 0）拿不到地址。
    suspend fun playUrl(cookie: String, fid: String): String = withContext(Dispatchers.IO) {
        val url = "$API_BASE/1/clouddrive/file/v2/play/project?pr=ucpro&fr=pc"
        val body = JSONObject()
            .put("fid", fid)
            .put("resolutions", "low,normal,high,super,2k,4k")
            .put("supports", "fmp4_av,m3u8,dolby_vision")
            .toString().toByteArray(Charsets.UTF_8)
        val json = LocalHttp.requireOk(
            LocalHttp.request(
                url,
                method = "POST",
                headers = headers(cookie) + ("Accept" to "application/json, text/plain, */*"),
                body = body,
                contentType = "application/json",
            ),
            "夸克网盘",
        )
        val videos = json.optJSONObject("data")?.optJSONArray("video_list")
        if (videos != null) {
            for (i in 0 until videos.length()) {
                val link = videos.optJSONObject(i)
                    ?.optJSONObject("video_info")
                    ?.optString("url")
                    .orEmpty()
                if (link.isNotBlank()) return@withContext link
            }
        }
        val message = json.optString("message")
        throw IllegalStateException(
            if (message.isNotBlank()) message else "夸克没有返回可播放地址（可能是受限内容）"
        )
    }

    private fun browserHeaders(): Map<String, String> = mapOf(
        "User-Agent" to "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36",
        "Referer" to REFERER,
        "Origin" to "https://pan.quark.cn",
        "Accept" to "application/json, text/plain, */*",
    )
}

// ------------------------------------------------------------
// 115：扫码三步（token → status → cookie），直链要 RSA + XOR 编码
// ------------------------------------------------------------

object LocalPan115 {
    private const val BIND_APP = "tv"
    private const val QR_BASE = "https://qrcodeapi.115.com"
    private const val PASSPORT = "https://passportapi.115.com"
    private const val API_BASE = "https://webapi.115.com"
    private const val DOWNLOAD_BASE = "https://proapi.115.com"
    private const val BROWSER_UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) " +
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
    private const val DOWNLOAD_UA = "Mozilla/5.0 115Browser/36.0.1"
    private const val REFERER = "https://115.com/"

    data class Session(val uid: String, val time: Long, val sign: String, val code: String, val expiresAt: Long)

    fun headers(cookie: String): Map<String, String> = mapOf(
        "Cookie" to cookie,
        "User-Agent" to DOWNLOAD_UA,
        "Accept" to "*/*",
    )

    suspend fun generate(): Session = withContext(Dispatchers.IO) {
        val json = LocalHttp.requireOk(
            LocalHttp.request("$QR_BASE/api/1.0/web/1.0/token/", headers = baseHeaders()),
            "115 网盘",
        )
        val data = json.optJSONObject("data")
            ?: throw IllegalStateException("115 二维码生成失败，请稍后重试")
        val uid = data.optString("uid")
        val sign = data.optString("sign")
        val code = data.optString("qrcode")
        if (uid.isBlank() || sign.isBlank() || code.isBlank()) {
            throw IllegalStateException("115 二维码内容为空")
        }
        Session(
            uid = uid,
            time = data.optLong("time", System.currentTimeMillis() / 1000),
            sign = sign,
            code = code,
            expiresAt = System.currentTimeMillis() + 120_000,
        )
    }

    suspend fun poll(session: Session): CookieQrEvent = withContext(Dispatchers.IO) {
        val url = "$QR_BASE/get/status/?uid=${LocalHttp.enc(session.uid)}" +
            "&time=${session.time}&sign=${LocalHttp.enc(session.sign)}"
        val json = LocalHttp.requireOk(LocalHttp.request(url, headers = baseHeaders()), "115 网盘")
        when (json.optJSONObject("data")?.optInt("status")) {
            2 -> CookieQrEvent.Confirmed(fetchCookie(session.uid))
            1 -> CookieQrEvent.Scanned
            -1, -2 -> CookieQrEvent.Expired
            else -> CookieQrEvent.Waiting
        }
    }

    /// uid → Cookie。UIQ / CID / SEID / KID 是后续接口依赖的四个字段。
    private fun fetchCookie(uid: String): String {
        val body = LocalHttp.formBody(mapOf("app" to BIND_APP, "account" to uid))
        val json = LocalHttp.requireOk(
            LocalHttp.request(
                "$PASSPORT/app/1.0/$BIND_APP/1.0/login/qrcode/",
                method = "POST",
                headers = baseHeaders(),
                body = body,
                contentType = "application/x-www-form-urlencoded",
            ),
            "115 网盘",
        )
        val cookies = json.optJSONObject("data")?.optJSONObject("cookie")
            ?: throw IllegalStateException("登录成功但未获取到 Cookie")
        val ordered = listOf("UID", "CID", "SEID", "KID")
        val parts = ordered.mapNotNull { name ->
            cookies.optString(name).takeIf { it.isNotBlank() }?.let { "$name=$it" }
        }.toMutableList()
        val keys = cookies.keys()
        while (keys.hasNext()) {
            val name = keys.next()
            if (name in ordered) continue
            val value = cookies.optString(name)
            if (value.isNotBlank()) parts += "$name=$value"
        }
        if (parts.isEmpty()) throw IllegalStateException("Cookie 内容为空，请重试")
        return parts.joinToString("; ")
    }

    suspend fun list(cookie: String, folderId: String): List<LocalNode> = withContext(Dispatchers.IO) {
        val out = mutableListOf<LocalNode>()
        var offset = 0
        while (offset <= 800) {
            val url = "$API_BASE/files?aid=1&cid=${if (folderId.isBlank()) "0" else folderId}" +
                "&o=user_ptime&asc=0&offset=$offset&show_dir=1&limit=200&snap=0&natsort=0" +
                "&record_open_time=1&format=json&fc_mix=0&source="
            val json = LocalHttp.requireOk(LocalHttp.request(url, headers = webHeaders(cookie)), "115 网盘")
            checkState(json)
            val list = json.optJSONArray("data") ?: break
            for (i in 0 until list.length()) {
                val item = list.optJSONObject(i) ?: continue
                val name = item.optString("n")
                if (name.isBlank()) continue
                val fid = text(item.opt("fid"))
                val cid = text(item.opt("cid"))
                val isDir = fid.isBlank() || fid == "0" || item.optString("ico") == "folder"
                val id = if (isDir) cid else fid
                if (id.isBlank()) continue
                out += LocalNode(
                    id = id,
                    name = name,
                    isDir = isDir,
                    size = item.optLong("s"),
                    mark = if (isDir) cid else item.optString("pc"),
                    isVideo = !isDir,
                    updatedAt = item.optLong("t"),
                )
            }
            val total = json.optInt("count", out.size)
            offset += list.length()
            if (list.length() < 200 || offset >= total) break
        }
        out.sortedWith(compareByDescending<LocalNode> { it.isDir }.thenBy { it.name.lowercase() })
    }

    /// 直链：参数要先用内置公钥做 RSA 原始运算，响应再用同一把公钥还原。
    suspend fun playUrl(cookie: String, pickCode: String): String = withContext(Dispatchers.IO) {
        if (pickCode.isBlank()) throw IllegalStateException("缺少 115 文件标识，请刷新目录")
        val key = ByteArray(16).also { SecureRandom().nextBytes(it) }
        val payload = JSONObject().put("pickcode", pickCode).toString().toByteArray(Charsets.UTF_8)
        val encoded = Pan115Crypto.encode(payload, key)
            ?: throw IllegalStateException("115 直链参数编码失败")
        val url = "$DOWNLOAD_BASE/app/chrome/downurl?t=${System.currentTimeMillis()}"
        val json = LocalHttp.requireOk(
            LocalHttp.request(
                url,
                method = "POST",
                headers = mapOf(
                    "Cookie" to cookie,
                    "User-Agent" to DOWNLOAD_UA,
                    "Referer" to REFERER,
                    "Accept" to "application/json, text/plain, */*",
                ),
                body = LocalHttp.formBody(mapOf("data" to encoded)),
                contentType = "application/x-www-form-urlencoded",
            ),
            "115 网盘",
        )
        val dataString = json.optString("data")
        val decoded = Pan115Crypto.decode(dataString, key)
            ?: throw IllegalStateException("115 直链响应解析失败")
        val text = decoded.toString(Charsets.UTF_8)
        val root = JSONObject(text)
        val keys = root.keys()
        while (keys.hasNext()) {
            val item = root.optJSONObject(keys.next()) ?: continue
            val link = item.optJSONObject("url")?.optString("url").orEmpty()
            if (link.isNotBlank()) return@withContext link
        }
        throw IllegalStateException("未获取到 115 播放地址")
    }

    private fun baseHeaders(): Map<String, String> = mapOf(
        "User-Agent" to BROWSER_UA,
        "Referer" to REFERER,
        "Accept" to "application/json, text/plain, */*",
    )

    private fun webHeaders(cookie: String): Map<String, String> = baseHeaders() + ("Cookie" to cookie)

    private fun checkState(json: JSONObject) {
        val state = json.optBoolean("state", true)
        if (state) return
        val message = json.optString("error").ifBlank { json.optString("msg") }
        if (message.contains("登录") || message.contains("登陆") || message.contains("超时")) {
            throw IllegalStateException("115 授权已过期，请重新扫码")
        }
        throw IllegalStateException(message.ifBlank { "115 接口返回失败" })
    }

    private fun text(value: Any?): String = when (value) {
        null, JSONObject.NULL -> ""
        is String -> value
        is Number -> value.toLong().toString()
        else -> value.toString()
    }
}

/// 115 直链编码：RSA 原始运算 + 双向 XOR + 尾部反转，算法与 AList / 115driver 一致。
internal object Pan115Crypto {
    private const val MODULUS_HEX =
        "8686980c0f5a24c4b9d43020cd2c22703ff3f450756529058b1cf88f09b86021" +
            "36477198a6e2683149659bd122c33592fdb5ad47944ad1ea4d36c6b172aad633" +
            "8c3bb6ac6227502d010993ac967d1aef00f0c8e038de2e4d3bc2ec368af2e9f1" +
            "0a6f1eda4f7262f136420c07c331b871bf139f74f3010e3c4fe57df3afb71683"
    private const val BLOCK_SIZE = 128
    private const val KEY_LENGTH = 16

    private val xorKeySeed = intArrayOf(
        0xf0, 0xe5, 0x69, 0xae, 0xbf, 0xdc, 0xbf, 0x8a,
        0x1a, 0x45, 0xe8, 0xbe, 0x7d, 0xa6, 0x73, 0xb8,
        0xde, 0x8f, 0xe7, 0xc4, 0x45, 0xda, 0x86, 0xc4,
        0x9b, 0x64, 0x8b, 0x14, 0x6a, 0xb4, 0xf1, 0xaa,
        0x38, 0x01, 0x35, 0x9e, 0x26, 0x69, 0x2c, 0x86,
        0x00, 0x6b, 0x4f, 0xa5, 0x36, 0x34, 0x62, 0xa6,
        0x2a, 0x96, 0x68, 0x18, 0xf2, 0x4a, 0xfd, 0xbd,
        0x6b, 0x97, 0x8f, 0x4d, 0x8f, 0x89, 0x13, 0xb7,
        0x6c, 0x8e, 0x93, 0xed, 0x0e, 0x0d, 0x48, 0x3e,
        0xd7, 0x2f, 0x88, 0xd8, 0xfe, 0xfe, 0x7e, 0x86,
        0x50, 0x95, 0x4f, 0xd1, 0xeb, 0x83, 0x26, 0x34,
        0xdb, 0x66, 0x7b, 0x9c, 0x7e, 0x9d, 0x7a, 0x81,
        0x32, 0xea, 0xb6, 0x33, 0xde, 0x3a, 0xa9, 0x59,
        0x34, 0x66, 0x3b, 0xaa, 0xba, 0x81, 0x60, 0x48,
        0xb9, 0xd5, 0x81, 0x9c, 0xf8, 0x6c, 0x84, 0x77,
        0xff, 0x54, 0x78, 0x26, 0x5f, 0xbe, 0xe8, 0x1e,
        0x36, 0x9f, 0x34, 0x80, 0x5c, 0x45, 0x2c, 0x9b,
        0x76, 0xd5, 0x1b, 0x8f, 0xcc, 0xc3, 0xb8, 0xf5,
    )
    private val xorClientKey = intArrayOf(0x78, 0x06, 0xad, 0x4c, 0x33, 0x86, 0x5d, 0x18, 0x4c, 0x01, 0x3f, 0x46)

    private val rsaKey: RSAPublicKey by lazy {
        KeyFactory.getInstance("RSA").generatePublic(
            RSAPublicKeySpec(BigInteger(MODULUS_HEX, 16), BigInteger.valueOf(65537))
        ) as RSAPublicKey
    }

    fun encode(input: ByteArray, key: ByteArray): String? {
        if (key.size != KEY_LENGTH) return null
        var buffer = key + input
        xorTransform(buffer, deriveKey(key, 4), KEY_LENGTH)
        reverseTail(buffer, KEY_LENGTH)
        xorTransform(buffer, xorClientKey, KEY_LENGTH)
        return android.util.Base64.encodeToString(rsaEncrypt(buffer) ?: return null, android.util.Base64.NO_WRAP)
    }

    fun decode(base64: String, key: ByteArray): ByteArray? {
        if (key.size != KEY_LENGTH) return null
        val data = runCatching { android.util.Base64.decode(base64, android.util.Base64.NO_WRAP) }.getOrNull() ?: return null
        val decrypted = rsaDecrypt(data) ?: return null
        if (decrypted.size <= KEY_LENGTH) return null
        val seed = decrypted.copyOfRange(0, KEY_LENGTH)
        var output = decrypted.copyOfRange(KEY_LENGTH, decrypted.size)
        xorTransform(output, deriveKey(seed, 12), 0)
        reverseTail(output, 0)
        xorTransform(output, deriveKey(key, 4), 0)
        return output
    }

    /// 原始 RSA（无填充）：公钥做 x^e mod n，输入不足 128 字节时前面补 0。
    private fun rawRsa(block: ByteArray): ByteArray? = runCatching {
        val cipher = Cipher.getInstance("RSA/ECB/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, rsaKey)
        val out = cipher.doFinal(block)
        if (out.size == BLOCK_SIZE) out else ByteArray(BLOCK_SIZE - out.size) + out
    }.getOrNull()

    /// 请求方向：按 PKCS#1 v1.5 的填充结构逐段做原始 RSA。
    private fun rsaEncrypt(input: ByteArray): ByteArray? {
        val sliceSize = BLOCK_SIZE - 11
        val out = ByteArray(((input.size + sliceSize - 1) / sliceSize) * BLOCK_SIZE)
        var offset = 0
        var position = 0
        while (position < input.size) {
            val size = minOf(sliceSize, input.size - position)
            val block = ByteArray(BLOCK_SIZE)
            block[0] = 0x00
            block[1] = 0x02
            val paddingSize = BLOCK_SIZE - size - 3
            if (paddingSize > 0) {
                val padding = ByteArray(paddingSize).also { SecureRandom().nextBytes(it) }
                for (index in 0 until paddingSize) {
                    block[2 + index] = ((padding[index].toInt() and 0xff) % 0xff + 0x01).toByte()
                }
            }
            block[2 + paddingSize] = 0x00
            System.arraycopy(input, position, block, 3 + paddingSize, size)
            val encrypted = rawRsa(block) ?: return null
            System.arraycopy(encrypted, 0, out, offset, BLOCK_SIZE)
            offset += BLOCK_SIZE
            position += size
        }
        return out
    }

    /// 响应方向：服务器用私钥签名，这里用公钥还原后去掉填充头。
    private fun rsaDecrypt(input: ByteArray): ByteArray? {
        if (input.isEmpty() || input.size % BLOCK_SIZE != 0) return null
        val out = java.io.ByteArrayOutputStream()
        var index = 0
        while (index < input.size) {
            val block = input.copyOfRange(index, index + BLOCK_SIZE)
            val plain = rawRsa(block) ?: return null
            val separator = (1 until plain.size).firstOrNull { plain[it] == 0.toByte() }
            if (separator != null) out.write(plain, separator + 1, plain.size - separator - 1)
            index += BLOCK_SIZE
        }
        return out.toByteArray()
    }

    private fun deriveKey(seed: ByteArray, size: Int): IntArray {
        val key = IntArray(size)
        if (seed.size < size) return key
        for (index in 0 until size) {
            var value = ((seed[index].toInt() and 0xff) + xorKeySeed[size * index]) and 0xff
            value = value xor xorKeySeed[size * (size - index - 1)]
            key[index] = value
        }
        return key
    }

    private fun xorTransform(data: ByteArray, key: IntArray, offset: Int) {
        if (key.isEmpty()) return
        val count = data.size - offset
        if (count <= 0) return
        val remainder = count % 4
        for (index in 0 until remainder) {
            data[offset + index] = (data[offset + index].toInt() xor key[index % key.size]).toByte()
        }
        var index = remainder
        while (index < count) {
            data[offset + index] = (data[offset + index].toInt() xor key[(index - remainder) % key.size]).toByte()
            index += 1
        }
    }

    private fun reverseTail(data: ByteArray, start: Int) {
        var left = start
        var right = data.size - 1
        while (left < right) {
            val tmp = data[left]
            data[left] = data[right]
            data[right] = tmp
            left += 1
            right -= 1
        }
    }
}

// ------------------------------------------------------------
// 百度网盘：手机扫码换 BDUSS（不需要 AppKey），再用网页接口列目录 / 取直链
// ------------------------------------------------------------

object LocalBaidu {
    private const val PASSPORT = "https://passport.baidu.com"
    private const val PAN = "https://pan.baidu.com"
    private const val UA = "pan.baidu.com"
    private const val APP_ID = "250528"

    data class Session(val sign: String, val imageUrl: String, val expiresAt: Long)

    fun headers(cookie: String): Map<String, String> = mapOf(
        "Cookie" to cookie,
        "User-Agent" to UA,
        "Referer" to "https://pan.baidu.com/",
    )

    suspend fun generate(): Session = withContext(Dispatchers.IO) {
        val now = System.currentTimeMillis()
        val gid = UUID.randomUUID().toString().replace("-", "")
        val url = "$PASSPORT/v2/api/getqrcode?lp=pc&qrloginfrom=pc&gid=$gid" +
            "&callback=&apiver=v3&tt=$now&_=$now"
        val json = LocalHttp.requireOk(LocalHttp.request(url, headers = webHeaders()), "百度网盘")
        val sign = json.optString("sign")
        val imgurl = json.optString("imgurl")
        if (sign.isBlank() || imgurl.isBlank()) {
            throw IllegalStateException("百度二维码生成失败，请稍后重试")
        }
        val imageUrl = if (imgurl.startsWith("http")) imgurl else "https://$imgurl"
        Session(sign, imageUrl, now + 120_000)
    }

    /// 百度的二维码是服务端生成的 PNG，不是二维码文本，直接取图片。
    suspend fun image(session: Session): ByteArray = withContext(Dispatchers.IO) {
        val response = LocalHttp.request(session.imageUrl, headers = webHeaders())
        if (response.code !in 200..299 || response.bytes.isEmpty()) {
            throw IllegalStateException("百度二维码图片下载失败")
        }
        response.bytes
    }

    /// 长轮询：服务端会挂起请求直到状态变化，超时按「还在等」处理。
    suspend fun poll(session: Session): CookieQrEvent = withContext(Dispatchers.IO) {
        val now = System.currentTimeMillis()
        val url = "$PASSPORT/channel/unicast?channel_id=${LocalHttp.enc(session.sign)}" +
            "&tpl=netdisk&apiver=v3&tt=$now&_=$now&callback="
        val response = runCatching {
            LocalHttp.request(url, headers = webHeaders(), readTimeoutMs = 25_000)
        }.getOrElse { return@withContext CookieQrEvent.Waiting }
        if (response.code !in 200..299) return@withContext CookieQrEvent.Waiting
        val text = response.body.trim()
        if (text.isBlank() || !text.contains("channel_status")) return@withContext CookieQrEvent.Waiting
        val json = runCatching { JSONObject(text) }.getOrNull() ?: return@withContext CookieQrEvent.Waiting
        when (json.optInt("channel_status")) {
            1 -> CookieQrEvent.Scanned
            2 -> {
                val data = json.optJSONObject("data")
                    ?: return@withContext CookieQrEvent.Waiting
                val parts = mutableListOf<String>()
                val bduss = data.optString("v")
                if (bduss.isNotBlank()) parts += "BDUSS=$bduss"
                val keys = data.keys()
                while (keys.hasNext()) {
                    val name = keys.next()
                    if (name == "v") continue
                    val value = data.optString(name)
                    if (name.matches(Regex("[A-Za-z0-9_]+")) && value.isNotBlank()) {
                        parts += "${name.uppercase()}=$value"
                    }
                }
                if (parts.isEmpty()) CookieQrEvent.Waiting
                else CookieQrEvent.Confirmed(parts.joinToString("; "), data.optString("u"))
            }
            else -> CookieQrEvent.Waiting
        }
    }

    /// 取 bdstoken（写操作与部分列表接口要带），顺带拿用户名。
    suspend fun identity(cookie: String): Pair<String, String> = withContext(Dispatchers.IO) {
        val url = "$PAN/api/loginStatus?clienttype=0&app_id=$APP_ID&web=1"
        val json = runCatching {
            LocalHttp.requireOk(LocalHttp.request(url, headers = headers(cookie)), "百度网盘")
        }.getOrNull()
        val info = json?.optJSONObject("data")?.optJSONObject("login_info")
        val token = info?.optString("bdstoken").orEmpty()
        val name = info?.optString("uname").orEmpty()
        token to name
    }

    suspend fun list(cookie: String, token: String, dir: String): List<LocalNode> = withContext(Dispatchers.IO) {
        val folder = if (dir.isBlank()) "/" else dir
        val out = mutableListOf<LocalNode>()
        var page = 1
        while (page <= 10) {
            val url = "$PAN/api/list?dir=${LocalHttp.enc(folder)}&order=time&desc=1&showempty=0" +
                "&web=1&page=$page&num=300&channel=chunlei&clienttype=0&app_id=$APP_ID" +
                if (token.isBlank()) "" else "&bdstoken=${LocalHttp.enc(token)}"
            val json = LocalHttp.requireOk(LocalHttp.request(url, headers = headers(cookie)), "百度网盘")
            val errno = json.optInt("errno")
            if (errno == -6 || errno == 2 && token.isBlank()) {
                throw IllegalStateException("百度授权已过期，请重新扫码")
            }
            if (errno != 0) {
                throw IllegalStateException(json.optString("errmsg").ifBlank { "百度返回 errno $errno" })
            }
            val list = json.optJSONArray("list") ?: break
            for (i in 0 until list.length()) {
                val item = list.optJSONObject(i) ?: continue
                val path = item.optString("path")
                val name = item.optString("server_filename").ifBlank { path.substringAfterLast('/') }
                val fsId = item.optLong("fs_id").toString()
                if (path.isBlank() || name.isBlank()) continue
                val isDir = item.optInt("isdir") == 1
                out += LocalNode(
                    id = if (isDir) path else fsId,
                    name = name,
                    isDir = isDir,
                    size = item.optLong("size"),
                    mark = path,
                    isVideo = !isDir && item.optInt("category") == 1,
                    updatedAt = item.optLong("server_mtime") * 1000,
                )
            }
            if (list.length() < 300) break
            page += 1
        }
        out.sortedWith(compareByDescending<LocalNode> { it.isDir }.thenBy { it.name.lowercase() })
    }

    /// 直链：dlink 有效期 8 小时，播放时要带 pan.baidu.com 的 UA。
    suspend fun playUrl(cookie: String, token: String, fsId: String): String = withContext(Dispatchers.IO) {
        val url = "$PAN/api/filemetas?dlink=1&fsids=[$fsId]&target=&channel=chunlei&web=1" +
            "&app_id=$APP_ID&clienttype=0" + if (token.isBlank()) "" else "&bdstoken=${LocalHttp.enc(token)}"
        val json = LocalHttp.requireOk(LocalHttp.request(url, headers = headers(cookie)), "百度网盘")
        val errno = json.optInt("errno")
        if (errno != 0) {
            throw IllegalStateException(json.optString("errmsg").ifBlank { "百度返回 errno $errno" })
        }
        val list = json.optJSONArray("info") ?: json.optJSONArray("list")
        if (list != null) {
            for (i in 0 until list.length()) {
                val link = list.optJSONObject(i)?.optString("dlink").orEmpty()
                if (link.isNotBlank()) return@withContext link
            }
        }
        throw IllegalStateException("百度没有返回可播放地址（大文件需会员提速）")
    }

    private fun webHeaders(): Map<String, String> = mapOf(
        "User-Agent" to "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " +
            "(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36",
        "Referer" to "https://pan.baidu.com/",
        "Accept" to "application/json, text/plain, */*",
    )
}