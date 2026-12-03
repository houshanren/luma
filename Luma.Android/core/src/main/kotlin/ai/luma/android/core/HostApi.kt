package ai.luma.android.core

import ai.luma.contract.HostAssetSummary
import ai.luma.contract.HostDeviceKind
import ai.luma.contract.HostInfoResponse
import ai.luma.contract.HostPairRequest
import ai.luma.contract.HostPairResponse
import ai.luma.contract.HostQueryResponse
import kotlinx.serialization.json.Json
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
    const val revoke = "/v1/pair/revoke"
    const val devices = "/v1/devices"
    const val query = "/v1/query"
    const val thumb = "/v1/thumb"
    const val detail = "/v1/asset/detail"
    const val playback = "/v1/playback"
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

    fun query(offset: Int, limit: Int = 60): QueryPage {
        val body = getJson("${HostRoutes.query}?offset=$offset&limit=$limit")
        return parseBody("分页") { json.decodeFromString(HostQueryResponse.serializer(), body) }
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
            val connection = (URL(endpoint.base + HostRoutes.pair).openConnection() as HttpURLConnection).apply {
                connectTimeout = 8_000
                readTimeout = 15_000
                requestMethod = "POST"
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("Accept", "application/json")
            }
            try {
                connection.outputStream.use { it.write(payload.toByteArray()) }
                val code_ = connection.responseCode
                val body = (if (code_ in 200..299) connection.inputStream else connection.errorStream)
                    ?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
                if (code_ !in 200..299) throw LumaApiException.Http(code_, body)
                return decode(HostPairResponse.serializer(), body)
            } finally {
                connection.disconnect()
            }
        }
    }
}