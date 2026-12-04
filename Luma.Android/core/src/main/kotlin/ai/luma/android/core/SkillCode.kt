package ai.luma.android.core

import android.content.Context
import android.util.Base64
import ai.luma.contract.SkillCodeApplyRequest
import ai.luma.contract.SkillCodeResolveRequest
import ai.luma.contract.SkillCodeResolveResponse
import ai.luma.contract.SkillSourceConfig
import ai.luma.contract.SkillSourceKind
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import java.math.BigInteger
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.interfaces.ECPrivateKey
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPrivateKeySpec
import java.security.spec.ECPublicKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/// 技能码规则：5 位十进制数字，首位不为 0（与 iOS `SkillCodeRules` 同一口径）。
object SkillCodeRules {
    fun normalize(raw: String): String? {
        val trimmed = raw.trim()
        if (trimmed.length != 5) return null
        if (!trimmed.all { it.isDigit() }) return null
        if (trimmed.first() == '0') return null
        return trimmed
    }
}

/// 设备密钥：首次使用时生成 P-256 密钥对，私钥只留在本机私有偏好。
/// iOS 放钥匙串；Android 这一版用私有存储（不进云备份），与令牌同一档安全边界。
class SkillCodeVault(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("luma.skillcode", Context.MODE_PRIVATE)
    private val params: ECParameterSpec by lazy {
        AlgorithmParameters.getInstance("EC")
            .apply { init(ECGenParameterSpec("secp256r1")) }
            .getParameterSpec(ECParameterSpec::class.java)
    }

    /// 确保密钥对已生成：公钥与私钥一起落盘。
    fun ensureKeyPair() {
        if (prefs.getString("device.public", null) != null) return
        val pair = KeyPairGenerator.getInstance("EC")
            .apply { initialize(ECGenParameterSpec("secp256r1")) }
            .generateKeyPair()
        val privateRaw = (pair.private as ECPrivateKey).s.toByteArray().pad(32)
        val publicRaw = encodeUncompressed(pair.public as ECPublicKey)
        prefs.edit()
            .putString("device.key", Base64.encodeToString(privateRaw, Base64.NO_WRAP))
            .putString("device.public", Base64.encodeToString(publicRaw, Base64.NO_WRAP))
            .apply()
    }

    fun privateKey(): PrivateKey {
        ensureKeyPair()
        val raw = Base64.decode(prefs.getString("device.key", null) ?: error("私钥缺失"), Base64.NO_WRAP)
        return KeyFactory.getInstance("EC").generatePrivate(ECPrivateKeySpec(BigInteger(1, raw), params))
    }

    /// x963 未压缩公钥（65 字节）的 base64：服务端据此做 ECDH。
    fun publicKeyBase64(): String {
        ensureKeyPair()
        return prefs.getString("device.public", null) ?: error("公钥缺失")
    }

    private fun encodeUncompressed(key: ECPublicKey): ByteArray =
        byteArrayOf(0x04) + key.w.affineX.toByteArray().pad(32) + key.w.affineY.toByteArray().pad(32)

    private fun ByteArray.pad(size: Int): ByteArray =
        if (this.size >= size) copyOfRange(this.size - size, this.size)
        else ByteArray(size - this.size) + this
}

/// 技能码信封：ECDH(P-256) 派生包裹密钥 → AES-256-GCM 解内容密钥 → 再解源配置。
/// 布局与 iOS `SkillCodeEnvelope` 完全一致（version | ephemeralPub | wrapNonce | wrappedCK | wrapTag | payloadNonce | ciphertext | tag）。
object SkillCodeEnvelope {

    private const val VERSION: Byte = 1
    private const val PUBLIC_KEY_LENGTH = 65
    private const val NONCE_LENGTH = 12
    private const val WRAP_KEY_LENGTH = 32
    private const val TAG_LENGTH = 16
    private const val HEADER_LENGTH =
        1 + PUBLIC_KEY_LENGTH + NONCE_LENGTH + WRAP_KEY_LENGTH + TAG_LENGTH + NONCE_LENGTH
    private val WRAP_INFO = "LumaSkillCode/v1/wrap".toByteArray()

    private val params: ECParameterSpec by lazy {
        AlgorithmParameters.getInstance("EC")
            .apply { init(ECGenParameterSpec("secp256r1")) }
            .getParameterSpec(ECParameterSpec::class.java)
    }

    fun unseal(sealedBase64: String, privateKey: PrivateKey): List<SkillSourceConfig> {
        val data = Base64.decode(sealedBase64, Base64.NO_WRAP)
        if (data.size <= HEADER_LENGTH) throw SkillCodeException("这份技能码不完整")
        var offset = 0
        fun take(count: Int): ByteArray {
            if (offset + count > data.size) throw SkillCodeException("这份技能码不完整")
            val slice = data.copyOfRange(offset, offset + count)
            offset += count
            return slice
        }

        if (take(1)[0] != VERSION) throw SkillCodeException("这份技能码的版本不支持")
        val ephemeral = take(PUBLIC_KEY_LENGTH)
        val wrapNonce = take(NONCE_LENGTH)
        val wrappedCipher = take(WRAP_KEY_LENGTH)
        val wrappedTag = take(TAG_LENGTH)
        val payloadNonce = take(NONCE_LENGTH)
        val remaining = data.size - offset
        if (remaining <= TAG_LENGTH) throw SkillCodeException("这份技能码不完整")
        val payloadCipher = take(remaining - TAG_LENGTH)
        val payloadTag = take(TAG_LENGTH)

        val ephemeralKey = runCatching {
            KeyFactory.getInstance("EC").generatePublic(
                ECPublicKeySpec(
                    ECPoint(BigInteger(1, ephemeral.copyOfRange(1, 33)),
                        BigInteger(1, ephemeral.copyOfRange(33, 65))),
                    params,
                ),
            )
        }.getOrElse { throw SkillCodeException("这份技能码解不开：可能是发给别的设备的") }

        val shared = runCatching {
            KeyAgreement.getInstance("ECDH").apply {
                init(privateKey)
                doPhase(ephemeralKey, true)
            }.generateSecret()
        }.getOrElse { throw SkillCodeException("这份技能码解不开：可能是发给别的设备的") }

        val wrapKey = hkdfSha256(shared, wrapNonce, WRAP_INFO, WRAP_KEY_LENGTH)
        val contentKey = runCatching {
            aesGcm(false, wrapKey, wrapNonce, wrappedCipher + wrappedTag)
        }.getOrElse { throw SkillCodeException("这份技能码解不开：可能是发给别的设备的") }

        val plaintext = runCatching {
            aesGcm(false, contentKey, payloadNonce, payloadCipher + payloadTag)
        }.getOrElse { throw SkillCodeException("这份技能码解不开：内容校验失败") }

        return runCatching {
            Json { ignoreUnknownKeys = true }
                .decodeFromString(ListSerializer(SkillSourceConfig.serializer()), plaintext.toString(Charsets.UTF_8))
        }.getOrElse { throw SkillCodeException("这份技能码里没有可用的源配置") }
    }

    private fun hkdfSha256(ikm: ByteArray, salt: ByteArray, info: ByteArray, length: Int): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(salt, "HmacSHA256"))
        val prk = mac.doFinal(ikm)
        mac.init(SecretKeySpec(prk, "HmacSHA256"))
        mac.update(info)
        mac.update(1)
        val okm = mac.doFinal()
        return okm.copyOf(length)
    }

    private fun aesGcm(encrypt: Boolean, key: ByteArray, nonce: ByteArray, input: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            if (encrypt) Cipher.ENCRYPT_MODE else Cipher.DECRYPT_MODE,
            SecretKeySpec(key, "AES"),
            GCMParameterSpec(128, nonce),
        )
        return cipher.doFinal(input)
    }
}

class SkillCodeException(message: String) : Exception(message)

/// 兑换结果：服务端响应 + 解出来的配置。
data class SkillCodeResolved(
    val response: SkillCodeResolveResponse,
    val configs: List<SkillSourceConfig>,
)

@Serializable
data class SkillHistoryEntry(
    val code: String,
    val sourceNames: List<String> = emptyList(),
    val installedCount: Int = 0,
    val redeemedAt: Long = 0,
    val serviceName: String? = null,
)

/// 技能码兑换：解析走后端，解包与装源在本机，连着主机时再回写一份。
class SkillCodeClient(private val context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("luma.skillcode", Context.MODE_PRIVATE)
    private val vault = SkillCodeVault(context)
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    suspend fun resolve(
        code: String,
        host: HostClient?,
        serviceAddress: String,
        deviceID: String,
    ): SkillCodeResolved = withContext(Dispatchers.IO) {
        val normalized = SkillCodeRules.normalize(code)
            ?: throw SkillCodeException("技能码是 5 位数字，首位不为 0")
        val endpoint = host?.let { HostEndpoint.parse(it.baseURL) }
            ?: HostEndpoint.parse(serviceAddress)
            ?: throw SkillCodeException("还没有可用的发码服务：先连接主机，或填一个发码服务地址")
        vault.ensureKeyPair()
        val request = SkillCodeResolveRequest(
            code = normalized,
            deviceID = deviceID,
            devicePublicKey = vault.publicKeyBase64(),
        )
        val response = runCatching {
            HostClient.resolveSkill(endpoint, host?.let { tokenOf(it) }, request)
        }.getOrElse { error ->
            throw SkillCodeException(describe(error))
        }
        val configs = SkillCodeEnvelope.unseal(response.sealedPayload, vault.privateKey())
        if (configs.isEmpty()) throw SkillCodeException("这份技能码里没有可用的源配置")
        SkillCodeResolved(response, configs)
    }

    suspend fun applyToHost(host: HostClient?, codeID: String, deviceID: String, configs: List<SkillSourceConfig>) {
        if (host == null) return
        withContext(Dispatchers.IO) {
            val endpoint = HostEndpoint.parse(host.baseURL) ?: return@withContext
            runCatching {
                HostClient.applySkill(
                    endpoint,
                    tokenOf(host),
                    SkillCodeApplyRequest(codeID = codeID, deviceID = deviceID, sources = configs),
                )
            }
        }
    }

    fun history(): List<SkillHistoryEntry> {
        val raw = prefs.getString("history", null) ?: return emptyList()
        return runCatching {
            json.decodeFromString(ListSerializer(SkillHistoryEntry.serializer()), raw)
        }.getOrDefault(emptyList())
    }

    fun record(entry: SkillHistoryEntry) {
        val next = (listOf(entry) + history()).take(30)
        prefs.edit()
            .putString("history", json.encodeToString(ListSerializer(SkillHistoryEntry.serializer()), next))
            .apply()
    }

    private fun tokenOf(host: HostClient): String? =
        host.authorizedHeaders()["Authorization"]?.removePrefix("Bearer ")

    private fun describe(error: Throwable): String {
        val http = error as? LumaApiException.Http ?: return error.message ?: "兑换失败"
        val body = http.body
        return when {
            body.contains("expired") -> "技能码已过期，让发码方重新发一个"
            body.contains("alreadyUsed") -> "技能码已经用过了，一次性码不能重复兑换"
            body.contains("deviceMismatch") -> "这个码是发给别的设备的"
            body.contains("rateLimited") -> "试错次数太多，稍后再试"
            http.code == 401 -> "发码服务要求先连接主机"
            http.code == 404 -> "发码服务没有开启技能码能力"
            else -> "发码服务返回 ${http.code}"
        }
    }
}

/// 技能码装进本机源清单：三类源共用一种配置，由 `kind` 决定落到哪一栏。
fun LocalSourceStore.installSkill(config: SkillSourceConfig): Boolean {
    return when (config.kind) {
        SkillSourceKind.CINEMA, SkillSourceKind.CATALOG -> {
            val base = config.baseURL?.trim().orEmpty()
            if (base.isEmpty()) throw SkillCodeException("这份技能码里没有站点地址")
            val host = runCatching { java.net.URI(base).host?.lowercase() }.getOrNull() ?: base.lowercase()
            val kind = if (config.kind == SkillSourceKind.CINEMA) "cinema" else "catalog"
            val existing = if (kind == "cinema") payload.cinema else payload.catalog
            if (existing.any { source ->
                    runCatching { java.net.URI(source.baseURL).host?.lowercase() }.getOrNull()
                        ?.equals(host) == true && source.name == config.name
                }
            ) {
                return false
            }
            val source = HostCatalogSource(
                id = "skill-${config.id}",
                name = config.name,
                kind = config.provider?.takeIf { it.isNotBlank() } ?: "maccms",
                baseURL = base,
                apiBase = config.apiBase,
                userAgent = config.userAgent.orEmpty(),
                referer = config.referer.orEmpty(),
                cookie = config.cookie,
                allowsInsecureTLS = config.allowsInsecureTLS,
                addressPageURL = config.addressPageURL,
                artworkKey = config.artworkKey,
                artworkIV = config.artworkIV,
                posterAspect = null,
                isEnabled = config.isEnabled,
            )
            addSkillCatalog(kind, source)
            true
        }

        SkillSourceKind.TELEVISION -> {
            val urlString = config.playlistURL?.trim().orEmpty()
            val inline = config.inlinePlaylist?.trim().orEmpty()
            if (urlString.isEmpty() && inline.isEmpty()) {
                throw SkillCodeException("这份技能码里没有播放列表")
            }
            if (urlString.isNotEmpty() && payload.television.any { it.urlString == urlString }) return false
            addSkillTelevision(
                HostTVPlaylist(
                    id = "skill-${config.id}",
                    name = config.name,
                    urlString = urlString,
                    region = config.region ?: "mainland",
                    isEnabled = config.isEnabled,
                    epgURLString = config.epgURL,
                    inlinePlaylist = inline.ifEmpty { null },
                ),
            )
            true
        }
    }
}