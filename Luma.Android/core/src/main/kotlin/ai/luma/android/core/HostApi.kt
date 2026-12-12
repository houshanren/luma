package ai.luma.android.core

import ai.luma.contract.HostAssetDetail
import ai.luma.contract.HostAssetSummary
import ai.luma.contract.HostDeviceKind
import ai.luma.contract.HostImportResult
import ai.luma.contract.HostInfoResponse
import ai.luma.contract.HostPairPending
import ai.luma.contract.HostPairRequest
import ai.luma.contract.HostPairRequestStart
import ai.luma.contract.HostPairResponse
import ai.luma.contract.HostPairStatusResponse
import ai.luma.contract.HostPlaybackTicket
import ai.luma.contract.HostQueryResponse
import ai.luma.contract.SkillCodeApplyRequest
import ai.luma.contract.SkillCodeApplyResponse
import ai.luma.contract.SkillCodeResolveRequest
import ai.luma.contract.SkillCodeResolveResponse
import kotlinx.serialization.json.Json
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/// `/v1` 契约的 Android 侧：DTO 全部来自 `Contract/kotlin/LumaContract.kt`
/// （由 `Tools/contract/gen_kotlin.py` 从 Swift 契约生成），这里只负责网络与错误映射。
/// 不再手写 `org.json` 解析——Swift 契约加字段时，这里的 DTO 跟着生成物一起变。

data class HostEndpoint(val host: String, val port: Int) {
    val base: String get() = "http://$host:$port"

    companion object {
        /// 接受 `192.168.1.20:8790`，省略端口时按 8790。
        fun parse(raw: String): HostEndpoint? {
            val text = raw.trim().removePrefix("http://").removePrefix("https://").trimEnd('/')
            if (text.isEmpty()) return null
            val parts = text.split(':')
            val host = parts.getOrNull(0)?.trim().orEmpty()
            if (host.isEmpty()) return null
            val port = parts.getOrNull(1)?.toIntOrNull() ?: 8790
            return HostEndpoint(host, port)
        }
    }
}

object HostRoutes {
    const val info = "/v1/info"
    const val pair = "/v1/pair"
    const val pairRequest = "/v1/pair/request"
    const val pairStatus = "/v1/pair/request/status"
    const val revoke = "/v1/pair/revoke"
    const val devices = "/v1/devices"
    const val query = "/v1/query"
    const val thumb = "/v1/thumb"
    const val detail = "/v1/asset/detail"
    const val playback = "/v1/playback"
    const val asset = "/v1/asset"
    const val imports = "/v1/imports"
    const val sources = "/v1/sources"
    const val libraryCounts = "/v1/library/counts"
    const val libraryAlbums = "/v1/library/albums"
    const val libraryCategories = "/v1/library/categories"
    const val assistant = "/v1/assistant"
    const val skillResolve = "/v1/skills/resolve"
    const val skillApply = "/v1/skills/apply"
}

enum class DeviceKind(val wire: String, val contract: HostDeviceKind) {
    AndroidPhone("androidPhone", HostDeviceKind.ANDROID_PHONE),
    AndroidTV("androidTV", HostDeviceKind.ANDROID_T_V),
}

// 界面层的旧名字保留为别名：DTO 形状统一由生成物决定，两个 App 模块不用跟着改。
typealias HostInfo = HostInfoResponse
typealias AssetSummary = HostAssetSummary
typealias QueryPage = HostQueryResponse
typealias PairResult = HostPairResponse

sealed class LumaApiException(message: String) : Exception(message) {
    data object Unauthorized : LumaApiException("令牌失效，请重新配对")
    class Http(val code: Int, val body: String) : LumaApiException("主机返回 $code：$body")
    class Transport(message: String) : LumaApiException(message)
}

/**
 * 一台已配对主机的轻客户端。只做网络与解析，不缓存内容。
 * 令牌由 [PairingStore] 保存，这里只在内存里带一次。
 */
class HostClient(private val endpoint: HostEndpoint, private val token: String?) {

    fun info(): HostInfo = decode(HostInfoResponse.serializer(), getJson(HostRoutes.info))

    /// 契约里没有单独生成 DTO 的接口（源清单、相簿、分类）：拿原始 JSON 交给上层解析。
    fun raw(path: String): String = getJson(path)

    val baseURL: String get() = endpoint.base

    fun authorizedHeaders(): Map<String, String> =
        if (token.isNullOrEmpty()) emptyMap() else mapOf("Authorization" to "Bearer $token")

    fun assetURL(id: String): String = "${endpoint.base}${HostRoutes.asset}?id=${escape(id)}"

    fun thumbURL(id: String, pixel: Int = 320): String =
        "${endpoint.base}${HostRoutes.thumb}?id=${escape(id)}&size=$pixel"

    fun playbackTicket(id: String): HostPlaybackTicket {
        val body = getJson("${HostRoutes.playback}?id=${escape(id)}")
        return parseBody("播放票据") { json.decodeFromString(HostPlaybackTicket.serializer(), body) }
    }

    fun assetDetail(id: String): HostAssetDetail {
        val body = getJson("${HostRoutes.detail}?id=${escape(id)}")
        return parseBody("详情") { json.decodeFromString(HostAssetDetail.serializer(), body) }
    }

    fun query(offset: Int, limit: Int = 60): QueryPage {
        val body = getJson("${HostRoutes.query}?offset=$offset&limit=$limit")
        return parseBody("分页") { json.decodeFromString(HostQueryResponse.serializer(), body) }
    }

    /// AI 助手：只做问答，模型与 Key 都留在主机。
    /// 问题 + 页面上下文 → (回答正文, 引擎描述)；主机没配模型时抛 503，正文就是原因。
    fun askAssistant(question: String, context: String = ""): Pair<String, String> {
        val payload = JSONObject()
            .put("question", question)
            .put("context", context)
            .toString()
        val connection = (URL(endpoint.base + HostRoutes.assistant).openConnection() as HttpURLConnection).apply {
            connectTimeout = 8_000
            // 本机模型冷启动 + 推理可能几十秒，给足时间；界面侧仍然可以随时返回。
            readTimeout = 180_000
            requestMethod = "POST"
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("Accept", "application/json")
            if (!token.isNullOrEmpty()) setRequestProperty("Authorization", "Bearer $token")
        }
        return try {
            connection.outputStream.use { it.write(payload.toByteArray()) }
            val code = connection.responseCode
            val body = (if (code in 200..299) connection.inputStream else connection.errorStream)
                ?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
            if (code !in 200..299) throw LumaApiException.Http(code, body)
            parseBody("助手回答") {
                val reply = JSONObject(body)
                reply.optString("answer") to reply.optString("engine")
            }
        } finally {
            connection.disconnect()
        }
    }

    /// 缩略图字节；主机回 404 时返回 null。
    fun thumbnail(id: String, pixel: Int = 320): ByteArray? {
        val url = URL("${endpoint.base}${HostRoutes.thumb}?id=${escape(id)}&size=$pixel")
        val connection = open(url)
        return try {
            val code = connection.responseCode
            when {
                code == 404 -> null
                code == 401 -> throw LumaApiException.Unauthorized
                code !in 200..299 -> throw LumaApiException.Http(code, readBody(connection))
                else -> connection.inputStream.use { it.readBytes() }
            }
        } finally {
            connection.disconnect()
        }
    }

    private fun getJson(path: String): String {
        val connection = open(URL(endpoint.base + path))
        return try {
            val code = connection.responseCode
            val body = readBody(connection)
            when {
                code == 401 -> throw LumaApiException.Unauthorized
                code !in 200..299 -> throw LumaApiException.Http(code, body)
                else -> body
            }
        } finally {
            connection.disconnect()
        }
    }

    private fun open(url: URL): HttpURLConnection =
        (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 8_000
            readTimeout = 15_000
            requestMethod = "GET"
            setRequestProperty("Accept", "application/json")
            if (!token.isNullOrEmpty()) {
                setRequestProperty("Authorization", "Bearer $token")
            }
        }

    private fun readBody(connection: HttpURLConnection): String {
        val stream = if (connection.responseCode in 200..299) connection.inputStream else connection.errorStream
        return stream?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
    }

    private fun escape(value: String): String =
        java.net.URLEncoder.encode(value, "UTF-8")

    companion object {
        /// 生成物里的 DTO 都带默认值语义的严格字段：多余的键忽略，缺字段视为契约不匹配。
        private val json = Json {
            ignoreUnknownKeys = true
            encodeDefaults = true
        }

        private inline fun <T> parseBody(label: String, block: () -> T): T = try {
            block()
        } catch (error: LumaApiException) {
            throw error
        } catch (error: Exception) {
            throw LumaApiException.Transport("${label}解析失败：${error.message}")
        }

        private inline fun <T> decode(serializer: kotlinx.serialization.DeserializationStrategy<T>,
                                      body: String): T = parseBody("响应") {
            json.decodeFromString(serializer, body)
        }

        /// 用 6 位配对码换令牌。令牌只在这一次返回。
        fun pair(
            endpoint: HostEndpoint,
            code: String,
            deviceID: String,
            deviceName: String,
            kind: DeviceKind,
        ): PairResult {
            val payload = json.encodeToString(
                HostPairRequest.serializer(),
                HostPairRequest(
                    code = code.trim(),
                    deviceID = deviceID,
                    deviceName = deviceName,
                    deviceKind = kind.contract,
                )
            )
            return decode(
                HostPairResponse.serializer(),
                postJson(endpoint.base + HostRoutes.pair, payload, token = null),
            )
        }

        /// 免输入配对第一步：主机登记请求并弹确认框，手机拿到两端同显的验证码。
        fun requestPair(
            endpoint: HostEndpoint,
            deviceID: String,
            deviceName: String,
            kind: DeviceKind,
            clientToken: String,
        ): HostPairPending {
            val payload = json.encodeToString(
                HostPairRequestStart.serializer(),
                HostPairRequestStart(
                    deviceID = deviceID,
                    deviceName = deviceName,
                    deviceKind = kind.contract,
                    clientToken = clientToken,
                ),
            )
            return decode(
                HostPairPending.serializer(),
                postJson(endpoint.base + HostRoutes.pairRequest, payload, token = null),
            )
        }

        /// 免输入配对第二步：轮询结果，`approved` 时带回令牌。
        fun pairStatus(
            endpoint: HostEndpoint,
            requestID: String,
            clientToken: String,
        ): HostPairStatusResponse = decode(
            HostPairStatusResponse.serializer(),
            getJson(
                endpoint.base + HostRoutes.pairStatus +
                    "?id=${escapeQuery(requestID)}&token=${escapeQuery(clientToken)}",
                token = null,
            ),
        )

        /// 配对前的体检：能读到主机名与版本，说明地址与端口是真通的。
        fun probe(endpoint: HostEndpoint): HostInfoResponse =
            decode(HostInfoResponse.serializer(), getJson(endpoint.base + HostRoutes.info, token = null))

        /// 相册回传：原图 / 原片按 octet-stream 直传，主机按内容哈希幂等入库。
        fun importFile(
            endpoint: HostEndpoint,
            token: String?,
            name: String,
            takenAtEpoch: Int,
            bytes: ByteArray,
            contentType: String,
        ): HostImportResult {
            val url = "${endpoint.base}${HostRoutes.imports}" +
                "?name=${escapeQuery(name)}&takenAt=$takenAtEpoch"
            val body = postBytes(url, bytes, contentType, token)
            return decode(HostImportResult.serializer(), body)
        }

        fun resolveSkill(
            endpoint: HostEndpoint,
            token: String?,
            request: SkillCodeResolveRequest,
        ): SkillCodeResolveResponse = decode(
            SkillCodeResolveResponse.serializer(),
            postJson(
                endpoint.base + HostRoutes.skillResolve,
                json.encodeToString(SkillCodeResolveRequest.serializer(), request),
                token,
            ),
        )

        fun applySkill(
            endpoint: HostEndpoint,
            token: String?,
            request: SkillCodeApplyRequest,
        ): SkillCodeApplyResponse = decode(
            SkillCodeApplyResponse.serializer(),
            postJson(
                endpoint.base + HostRoutes.skillApply,
                json.encodeToString(SkillCodeApplyRequest.serializer(), request),
                token,
            ),
        )

        private fun escapeQuery(value: String): String =
            java.net.URLEncoder.encode(value, "UTF-8")

        private fun getJson(url: String, token: String?): String {
            val connection = (URL(url).openConnection() as HttpURLConnection).apply {
                connectTimeout = 8_000
                readTimeout = 20_000
                requestMethod = "GET"
                setRequestProperty("Accept", "application/json")
                if (!token.isNullOrEmpty()) setRequestProperty("Authorization", "Bearer $token")
            }
            try {
                val code = connection.responseCode
                val body = (if (code in 200..299) connection.inputStream else connection.errorStream)
                    ?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
                if (code !in 200..299) throw LumaApiException.Http(code, body)
                return body
            } finally {
                connection.disconnect()
            }
        }

        private fun postJson(url: String, payload: String, token: String?): String {
            val connection = (URL(url).openConnection() as HttpURLConnection).apply {
                connectTimeout = 8_000
                readTimeout = 20_000
                requestMethod = "POST"
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("Accept", "application/json")
                if (!token.isNullOrEmpty()) setRequestProperty("Authorization", "Bearer $token")
            }
            try {
                connection.outputStream.use { it.write(payload.toByteArray()) }
                val code = connection.responseCode
                val body = (if (code in 200..299) connection.inputStream else connection.errorStream)
                    ?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
                if (code !in 200..299) throw LumaApiException.Http(code, body)
                return body
            } finally {
                connection.disconnect()
            }
        }

        private fun postBytes(url: String, bytes: ByteArray, contentType: String, token: String?): String {
            val connection = (URL(url).openConnection() as HttpURLConnection).apply {
                connectTimeout = 10_000
                readTimeout = 120_000
                requestMethod = "POST"
                doOutput = true
                setFixedLengthStreamingMode(bytes.size)
                setRequestProperty("Content-Type", contentType)
                setRequestProperty("Accept", "application/json")
                if (!token.isNullOrEmpty()) setRequestProperty("Authorization", "Bearer $token")
            }
            try {
                connection.outputStream.use { it.write(bytes) }
                val code = connection.responseCode
                val body = (if (code in 200..299) connection.inputStream else connection.errorStream)
                    ?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
                if (code !in 200..299) throw LumaApiException.Http(code, body)
                return body
            } finally {
                connection.disconnect()
            }
        }
    }
}