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
data class HostCategory(
    val id: String = "",
    val title: String = "",
    val isGroup: Boolean = false,
    val children: List<HostCategory> = emptyList(),
) {
    fun toCatalog(): CatalogCategory = CatalogCategory(
        id = id,
        title = title,
        isGroup = isGroup || children.isNotEmpty(),
        children = children.map { it.toCatalog() },
    )
}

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
    /// 是否支持关键词搜索。个别苹果 CMS 站点忽略 `wd` 参数（永远返回最新一页），
    /// 这种源参与搜索只会白占并发名额，内置源里显式标 false 跳过。
    val searchable: Boolean = true,
    /// 站点自带分类：导出的 `luma.sources` 里就带着，TV 端直接拿来铺频道，不用先联网问一遍。
    val categories: List<HostCategory> = emptyList(),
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
    /// 主机侧上一次拉取失败的原文：手机空列表时直接说原因，而不是只说「没有读到频道」。
    val lastError: String? = null,
)

object HostSourcesCodec {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true; encodeDefaults = true }

    fun decode(raw: String): HostSourcesPayload? = runCatching {
        json.decodeFromString(HostSourcesPayload.serializer(), raw)
    }.getOrNull()
}