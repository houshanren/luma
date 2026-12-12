package ai.luma.android.core

/// 抓页用的最小解析层：FoFo / IKanPP / Kubb 三个站点只给服务端渲染的 HTML，
/// 统一在这里做正则抽取，避免每个适配器各写一套。
/// 对应 iOS 侧 `CatalogHTML`（`LumaSourceKit/Catalog/CatalogHTML.swift`）。
object CatalogHtml {

    private fun regex(pattern: String): Regex = Regex(
        pattern,
        setOf(RegexOption.IGNORE_CASE, RegexOption.DOT_MATCHES_ALL),
    )

    /// 取第一个匹配的第 1 个捕获组。
    fun first(pattern: String, html: String): String? =
        regex(pattern).find(html)?.groupValues?.getOrNull(1)

    fun all(pattern: String, html: String): List<String> =
        regex(pattern).findAll(html).mapNotNull { it.groupValues.getOrNull(1) }.toList()

    /// 按「开标签」切片：每个匹配起点到下一个匹配起点之间就是一块卡片。
    /// 站点把卡片和导航都放在同一个标签里，切片后再用具体正则过滤，比整页匹配稳。
    fun blocks(openPattern: String, html: String): List<String> {
        val matches = regex(openPattern).findAll(html).toList()
        if (matches.isEmpty()) return emptyList()
        return matches.mapIndexed { index, match ->
            val end = matches.getOrNull(index + 1)?.range?.first ?: html.length
            html.substring(match.range.first, end)
        }
    }

    fun stripTags(html: String): String = WebSupport.stripTags(html)

    /// 连续空白压成一个空格。
    fun collapse(text: String): String = text.replace(Regex("\\s+"), " ").trim()

    fun fixURL(raw: String?, base: String): String = WebSupport.fixURL(raw, base)

    fun encode(value: String): String = WebSupport.encode(value)
}