package ai.luma.android.core

/// 一个源在地区筛选上的能力。各项互相独立：
/// - `parameter`：分类接口认哪个查询参数（`area` / `region`），`null` 表示不认；
/// - `regionNodes`：分类树里有没有按地区命名的子分类（`韩国剧` / `日韩综艺`）；
/// - `itemField`：列表条目带不带地区字段（`vod_area` / `area`），能不能本地二次校验；
/// - `pageParam` / `pageSize`：列表接口认不认「一次多给几条」，以及实测可用的条数。
///
/// 十源实测结论见 `docs/architecture/tv-region-filter-plan-2026-12.md` §2.6、§11。
data class RegionCapability(
    val parameter: String? = null,
    val regionNodes: Boolean = false,
    val itemField: Boolean = false,
    /// 每页条数的参数名：maccms 是 `pagesize`，爱看片片是 `limit`，Kubb 是 `size`。
    val pageParam: String? = null,
    /// 一次要几条。取 40：候选量翻倍，延迟仍在单源 8s 预算内（实测见文档 §11）。
    val pageSize: Int = 0,
) {
    /// 能不能做到「服务端就只返回这个地区」。
    val serverSide: Boolean get() = parameter != null || regionNodes

    /// 返回结果能不能在本地逐条校验。Kubb 是 false：只能信服务端。
    val verifiable: Boolean get() = itemField
}

object RegionCapabilities {

    /// 按站点类型 + 域名给出能力。
    ///
    /// 量子是唯一认 `area` 的 maccms 源，只能按域名识别——站点名用户可改，域名不会。
    fun of(kind: String, host: String = ""): RegionCapability {
        val normalized = host.lowercase()
        return when (kind.trim().lowercase()) {
            "maccms", "" -> {
                // 实测认 `pagesize` 的四个站（量子 / 红牛 / 魔都 / 360）；
                // 无尽 / 无水印 / 鸭鸭忽略该参数，固定 20 条，不能硬发。
                val page = when {
                    normalized.contains("lzzy") || normalized.contains("hongniuzy") ||
                        normalized.contains("moduapi") || normalized.contains("360zy") ||
                        normalized.contains("ffzy") -> 40
                    else -> 0
                }
                val sizeParam = "pagesize".takeIf { page > 0 }
                // 非凡：电影没有地区子节点，但认 `area` 参数（实测 动作片 4613 → 韩国 140）。
                if (normalized.contains("lzzy") || normalized.contains("ffzy")) {
                    RegionCapability("area", true, true, sizeParam, page)
                } else {
                    RegionCapability(null, true, true, sizeParam, page)
                }
            }

            // 爱看片片：接口认 area，分类树没有地区节点，列表带 area 字段。`limit` 实测上限 48。
            "ikanpp" -> RegionCapability("area", false, true, "limit", 40)

            // Kubb / IYF：region 参数生效，剧集有地区子分类，但返回体没有地区字段。`size` 实测上限 48。
            "iyf" -> RegionCapability("region", true, false, "size", 40)

            // FoFo：三样都没有，地区筛选时直接跳过。
            "fofo" -> RegionCapability()

            else -> RegionCapability()
        }
    }

    fun of(source: CatalogSource): RegionCapability = of(source.kind, source.host)

    /// 主机下发的源（TV / 手机都从这个结构转成 `CatalogSource`）。
    fun of(wire: HostCatalogSource): RegionCapability = of(
        wire.kind,
        runCatching { java.net.URI(wire.baseURL).host }.getOrNull().orEmpty(),
    )
}