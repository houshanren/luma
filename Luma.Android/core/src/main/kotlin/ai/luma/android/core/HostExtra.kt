package ai.luma.android.core

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/// `/v1/sources` 的响应：主机上配好的影院 / 资源 / 电视源。
/// Swift 侧类型在 `LumaDomain/RemoteContract/HostSourcesContract.swift`，
/// 因为带嵌套的站点模型，没有进 `// @wire` 生成物，这里只保留客户端要用的字段。
@Serializable
data class HostSourcesPayload(
    val cinema: List<HostCatalogSource> = emptyList(),
    val catalog: List<HostCatalogSource> = emptyList(),
    val television: List<HostTVPlaylist> = emptyList(),
    val generatedAtEpoch: Int = 0,
)

@Serializable
data class HostCatalogSource(
    val id: String = "",
    val name: String = "",
    val kind: String = "",
    val baseURL: String = "",
    val apiBase: String? = null,
    val addressPageURL: String? = null,
    val userAgent: String = "",
    val referer: String = "",
    val cookie: String? = null,
    val artworkKey: String? = null,
    val artworkIV: String? = null,
    val allowsInsecureTLS: Boolean? = null,
    val posterAspect: Double? = null,
    val isEnabled: Boolean = false,
) {
    val domain: String get() = if (kind == "maccms" || kind == "quanji") "cinema" else "catalog"
}

@Serializable
data class HostTVPlaylist(
    val id: String = "",
    val name: String = "",
    val urlString: String = "",
    val region: String = "mainland",
    val isEnabled: Boolean = true,
    val epgURLString: String? = null,
    val inlinePlaylist: String? = null,
    val isPreferred: Boolean? = null,
)

object HostSourcesCodec {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true; encodeDefaults = true }

    fun decode(raw: String): HostSourcesPayload? = runCatching {
        json.decodeFromString(HostSourcesPayload.serializer(), raw)
    }.getOrNull()
}