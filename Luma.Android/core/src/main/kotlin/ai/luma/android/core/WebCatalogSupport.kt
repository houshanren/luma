package ai.luma.android.core

/// 网页图集 / 综合站共用的小工具：取页、取 meta、拼播放地址、判断还有没有下一页。
/// 对应 iOS `LumaSourceKit/Catalog/WebCatalogSupport.swift`。
object WebCatalogSupport {

    const val userAgent = WebSupport.userAgent

    /// 站点根地址：去掉尾部斜杠、去掉路径与查询。
    fun root(source: CatalogSource): String {
        var text = source.baseURL.trim()
        while (text.endsWith("/")) text = text.dropLast(1)
        return text
    }

    /// 抓页面：带站点 UA / Referer / Cookie，遇到 Cloudflare 验证页直接报错。
    suspend fun fetchHtml(source: CatalogSource, address: String): String {
        val html = Net.text(address, pageHeaders(source), timeoutMs = 20_000)
        if (looksLikeChallenge(html)) {
            throw Net.HttpError(403, "站点要求人机验证（Cloudflare）")
        }
        return html
    }

    /// 用站点根地址拼路径后抓页面。
    suspend fun fetchHtml(source: CatalogSource, path: String, query: String? = null): String {
        val url = root(source) + path + (query?.let { if (it.startsWith("?")) it else "?$it" } ?: "")
        return fetchHtml(source, url)
    }

    fun pageHeaders(source: CatalogSource): Map<String, String> = buildMap {
        put("User-Agent", source.userAgent.ifBlank { userAgent })
        put("Referer", source.referer.ifBlank { root(source) + "/" })
        put("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
        put("Accept-Language", "zh-CN,zh;q=0.9")
        source.cookie?.takeIf { it.isNotBlank() }?.let { put("Cookie", it) }
    }

    fun imageHeaders(source: CatalogSource): Map<String, String> = buildMap {
        put("User-Agent", source.userAgent.ifBlank { userAgent })
        put("Referer", source.referer.ifBlank { root(source) + "/" })
        put("Accept", "image/avif,image/webp,image/*,*/*;q=0.8")
        source.cookie?.takeIf { it.isNotBlank() }?.let { put("Cookie", it) }
    }

    fun looksLikeChallenge(html: String): Boolean {
        val low = html.lowercase()
        return low.contains("just a moment") ||
            low.contains("challenge-platform") ||
            low.contains("cf-challenge") ||
            html.contains("请稍候") ||
            html.contains("安全验证")
    }

    /// `<meta property/name="key" content="…">`，两种属性顺序都认。
    fun meta(html: String, key: String): String =
        CatalogHtml.first("""<meta[^>]+(?:property|name)="$key"[^>]+content="([^"]+)"""", html)
            ?: CatalogHtml.first("""<meta[^>]+content="([^"]+)"[^>]+(?:property|name)="$key"""", html)
            ?: ""

    /// 详情页标题：`<h1>` → `og:title` → fallback。
    fun parseTitle(html: String, fallback: String, h1Pattern: String? = null): String {
        val heading = CatalogHtml.stripTags(
            CatalogHtml.first(h1Pattern ?: """<h1[^>]*>([\s\S]*?)</h1>""", html).orEmpty(),
        ).trim()
        if (heading.isNotEmpty()) return heading
        val og = meta(html, "og:title").trim()
        return og.ifEmpty { fallback }
    }

    /// 列表页是否还有下一页（`?page=N` 或 `/N` 两种写法）。
    fun hasNextPage(html: String, page: Int): Boolean =
        html.contains("page=${page + 1}") ||
            html.contains("/${page + 1}.html") ||
            html.contains("/${page + 1}/")

    /// 搜索词作为查询参数：`&` `=` `+` 这些必须转义，否则会把地址拆坏。
    fun queryEncoded(keyword: String): String =
        java.net.URLEncoder.encode(keyword, "UTF-8").replace("+", "%20")

    /// 搜索词作为路径分段：斜杠也要转义。
    fun pathEncoded(keyword: String): String =
        java.net.URLEncoder.encode(keyword, "UTF-8").replace("+", "%20").replace("%2F", "%252F")

    /// 这类站点没有正文章节，把标签整理成一段文字，详情页就不会空着。
    fun tagBlocks(tags: List<String>): List<CatalogBlock> {
        val cleaned = tags.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
        if (cleaned.isEmpty()) return emptyList()
        return listOf(CatalogBlock(CatalogBlockKind.Paragraph, "标签：" + cleaned.joinToString(" · ")))
    }

    fun unique(values: List<String>): List<String> = values.filter { it.isNotEmpty() }.distinct()
}