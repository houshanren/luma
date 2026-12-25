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

    /// 每个匹配的完整文本（第 0 组），对应 iOS `CatalogHTML.fullMatches`。
    fun fullMatches(pattern: String, html: String): List<String> =
        regex(pattern).findAll(html).map { it.value }.toList()

    /// 从每个匹配的「标签结尾」切到下一个匹配起点：图集站卡片常把 `<a>` 开标签
    /// 与内容分开写，先按开标签切片再取内部字段最稳。对应 iOS `blocks` 的语义。
    fun blocksAfter(openPattern: String, html: String): List<String> {
        val matches = regex(openPattern).findAll(html).toList()
        if (matches.isEmpty()) return emptyList()
        return matches.mapIndexed { index, match ->
            val start = match.range.last + 1
            val end = matches.getOrNull(index + 1)?.range?.first ?: html.length
            if (end <= start) "" else html.substring(start, end)
        }
    }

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

    /// 从单个 `<img …>` 标签里挑「最大的一张」：`srcset` 最大宽度项 >
    /// `data-original` / `data-src` / `data-lazy-src` / `data-echo` / `data-url` > `src`。
    /// 图集站正文常把缩略图放在 `src`，原图只在懒加载属性或 `srcset` 里。
    /// 对应 iOS `CatalogHTML.bestImageURL`。
    fun bestImageURL(tag: String, base: String): String? {
        first("""srcset="([^"]+)"""", tag)?.let { largestFromSrcset(it) }?.let {
            return fixURL(it, base)
        }
        for (attribute in listOf("data-original", "data-src", "data-lazy-src", "data-echo", "data-url")) {
            val raw = first("""$attribute="([^"]+)"""", tag)?.trim().orEmpty()
            if (raw.isNotEmpty() && !raw.startsWith("data:")) return fixURL(raw, base)
        }
        val src = first("""<img[^>]+src="([^"]+)"""", tag)?.trim().orEmpty()
        if (src.isNotEmpty() && !src.startsWith("data:")) return fixURL(src, base)
        return null
    }

    /// `srcset` 里挑宽度最大的一项；`2x` 这类倍率按 2000w 量级折算，便于统一比较。
    private fun largestFromSrcset(srcset: String): String? {
        var bestURL: String? = null
        var bestWeight = 0.0
        for (part in srcset.split(',')) {
            val pieces = part.trim().split(Regex("[ \\t]+")).filter { it.isNotEmpty() }
            val url = pieces.firstOrNull() ?: continue
            if (url.isEmpty()) continue
            var weight = 1.0
            pieces.getOrNull(1)?.lowercase()?.let { descriptor ->
                when {
                    descriptor.endsWith("w") -> descriptor.dropLast(1).toDoubleOrNull()?.let { weight = it }
                    descriptor.endsWith("x") -> descriptor.dropLast(1).toDoubleOrNull()?.let { weight = it * 1000 }
                }
            }
            if (bestURL == null || weight > bestWeight) {
                bestURL = url
                bestWeight = weight
            }
        }
        return bestURL
    }
}