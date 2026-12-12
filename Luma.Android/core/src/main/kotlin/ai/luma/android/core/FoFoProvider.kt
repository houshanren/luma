package ai.luma.android.core

import org.json.JSONArray
import org.json.JSONObject

/// FoFo 影院（fofo33 等镜像）适配器，移植自 iOS `FoFoCatalogProvider`。
///
/// 站点没有 JSON 接口：列表是服务端渲染的 `<li>` 卡片，详情里播放线路用
/// `var urlList = decryptDict({...})` 且键名字符 -1 位移编码，播放要 POST `/source/`。
/// TV 端没有隐藏 WebView，Cloudflare 验证页只能如实报错（返回 0 条时提示站点需要验证）。
class FoFoProvider(
    private val declaredCategories: List<CatalogCategory> = emptyList(),
) : CatalogProvider {

    private val userAgent = WebSupport.userAgent

    override suspend fun categories(source: CatalogSource): List<CatalogCategory> =
        if (declaredCategories.isEmpty()) defaultCategories() else declaredCategories

    override suspend fun home(source: CatalogSource, page: Int): CatalogPage {
        val html = fetchHtml(source, "/")
        return CatalogPage(parseList(html, source), 1, false)
    }

    override suspend fun category(source: CatalogSource, category: CatalogCategory, page: Int): CatalogPage {
        var path = "/" + category.targetId
        if (page > 1) path += "?page=$page"
        val html = fetchHtml(source, path)
        val items = parseList(html, source)
        return CatalogPage(items, page, items.isNotEmpty() && html.contains("page=${page + 1}"))
    }

    override suspend fun search(source: CatalogSource, keyword: String, page: Int): CatalogPage {
        var path = "/search?q=" + CatalogHtml.encode(keyword)
        if (page > 1) path += "&page=$page"
        val html = fetchHtml(source, path)
        val items = parseList(html, source)
        return CatalogPage(items, page, items.isNotEmpty() && html.contains("page=${page + 1}"))
    }

    override suspend fun detail(source: CatalogSource, itemID: String): CatalogDetail {
        val canonical = itemID.removePrefix("/")
        val html = fetchHtml(source, "/$canonical")

        val headingHtml = CatalogHtml.first("""<h[12][^>]*class="product-title"[^>]*>([\s\S]*?)</h[12]>""", html).orEmpty()
        val title = collapse(CatalogHtml.stripTags(headingHtml.substringBefore('<')))
        require(title.isNotEmpty()) { "没有找到条目标题" }

        val cover = CatalogHtml.first("""<img[^>]+src="([^"]+)"[^>]*class="thumb"""", html).orEmpty()
        val rating = CatalogHtml.first("""<span class="rate">\s*([\d.]+)\s*</span>""", html).orEmpty()
        val year = Regex("""(19|20)\d{2}""").find(CatalogHtml.stripTags(headingHtml))?.value

        val facts = mutableListOf<CatalogFact>()
        excerpt("又名", html).takeIf { it.isNotEmpty() }?.let { facts += CatalogFact("又名", it) }
        excerpt("类型", html).takeIf { it.isNotEmpty() }?.let { facts += CatalogFact("类型", it) }
        year?.let { facts += CatalogFact("年份", it) }
        excerpt("制片国家/地区", html).takeIf { it.isNotEmpty() }?.let { facts += CatalogFact("地区", it) }
        people("导演", html).takeIf { it.isNotEmpty() }?.let { facts += CatalogFact("导演", it) }
        people("主演", html).takeIf { it.isNotEmpty() }?.let { facts += CatalogFact("主演", it) }
        rating.toDoubleOrNull()?.takeIf { it > 0 }?.let { facts += CatalogFact("评分", String.format(java.util.Locale.US, "%.1f", it)) }

        val item = CatalogItem(
            id = canonical,
            title = title,
            coverURL = CatalogHtml.fixURL(cover, source.baseURL),
            remark = rating,
            typeName = sectionLabel(canonical),
        )
        // 详情页 OG 图通常是 16:9 大图，比列表缩略图更适合做头图。
        val ogImage = CatalogHtml.first("""<meta[^>]+property="og:image"[^>]+content="([^"]+)"""", html).orEmpty()
        return CatalogDetail(
            item = item,
            episodes = parsePlaylist(html),
            synopsis = excerpt("剧情简介", html),
            facts = facts,
            aka = excerpt("又名", html),
            rating = rating.toDoubleOrNull()?.takeIf { it > 0 },
            backdropURL = CatalogHtml.fixURL(ogImage, source.baseURL),
        )
    }

    override suspend fun stream(source: CatalogSource, episode: CatalogEpisode): CatalogStreamInfo {
        // `fofo://play/<sid>`：sid 只在本适配器内部使用，POST 之后站点直接回 m3u8。
        val sid = episode.url.substringAfterLast('/')
        require(sid.isNotEmpty()) { "播放地址无效" }
        val raw = Net.postForm(
            url = root(source) + "/source/",
            body = "id=$sid",
            headers = headers(source) + mapOf(
                "X-Requested-With" to "XMLHttpRequest",
                "Content-Type" to "application/x-www-form-urlencoded; charset=UTF-8",
            ),
        ).trim()
        require(raw.lowercase().startsWith("http")) { "站点没有返回可用的播放地址" }
        return CatalogStreamInfo(
            url = raw,
            headers = mapOf("User-Agent" to userAgent, "Referer" to source.referer),
            isHLS = raw.lowercase().contains(".m3u8"),
        )
    }

    // MARK: 请求

    private fun root(source: CatalogSource): String = source.baseURL.trimEnd('/')

    private fun headers(source: CatalogSource): Map<String, String> = buildMap {
        put("User-Agent", source.userAgent.ifBlank { userAgent })
        put("Referer", source.referer.ifBlank { root(source) + "/" })
        put("Accept", "text/html,application/xhtml+xml,application/json,*/*;q=0.8")
        put("Accept-Language", "zh-CN,zh;q=0.9")
        source.cookie?.takeIf { it.isNotBlank() }?.let { put("Cookie", it) }
    }

    private suspend fun fetchHtml(source: CatalogSource, path: String): String {
        val html = Net.text(root(source) + path, headers(source))
        // 验证页也会以 200 返回：解析出来 0 条时要说清是「站点要验证」而不是「这页没内容」。
        if (!html.contains("a.thumbnail") && looksLikeChallenge(html)) {
            throw Net.HttpError(403, "站点要求人机验证（Cloudflare）")
        }
        return html
    }

    private fun looksLikeChallenge(html: String): Boolean {
        val low = html.lowercase()
        return low.contains("just a moment") ||
            low.contains("challenge-platform") ||
            low.contains("cf-challenge") ||
            html.contains("请稍候") ||
            html.contains("安全验证")
    }

    // MARK: 列表解析

    private fun parseList(html: String, source: CatalogSource): List<CatalogItem> {
        val seen = mutableSetOf<String>()
        val items = mutableListOf<CatalogItem>()
        for (block in CatalogHtml.blocks("""<li(?:\s[^>]*)?>""", html)) {
            val href = CatalogHtml.first("""href="/((?:dianying|dianshiju|zongyi|dongman)/\d+)"""", block) ?: continue
            if (!seen.add(href)) continue
            val title = CatalogHtml.stripTags(
                CatalogHtml.first("""<h2><a[^>]*>([\s\S]*?)</a></h2>""", block).orEmpty(),
            )
            if (title.isEmpty()) continue
            val cover = CatalogHtml.first("""<img[^>]+src="([^"]+)"""", block).orEmpty()
            val note = CatalogHtml.stripTags(
                CatalogHtml.first("""<div class="note"><span>([\s\S]*?)</span>""", block).orEmpty(),
            )
            val area = CatalogHtml.stripTags(
                CatalogHtml.first("""<div class="countrie">([\s\S]*?)</div>""", block).orEmpty(),
            )
            val rate = CatalogHtml.first("""<span class="rate">\s*([\d.]+)\s*</span>""", block).orEmpty()
            var remark = note
            if (remark.isEmpty()) remark = collapse(area)
            if (remark.isEmpty()) {
                rate.toDoubleOrNull()?.takeIf { it > 0 }?.let {
                    remark = String.format(java.util.Locale.US, "%.1f 分", it)
                }
            }
            items += CatalogItem(
                id = href,
                title = title,
                coverURL = CatalogHtml.fixURL(cover, source.baseURL),
                remark = remark,
                // 条目链接自带一级栏目（dianying / dianshiju …），比类型名可靠：
                // TV 端拿它把电影和电视剧分开，不用再猜。
                typeName = sectionLabel(href),
            )
        }
        return items
    }

    /// `dianying/123` → 「电影」。认不出来返回空，不硬塞类型。
    private fun sectionLabel(href: String): String = when (href.substringBefore('/')) {
        "dianying" -> "电影"
        "dianshiju" -> "电视剧"
        "zongyi" -> "综艺"
        "dongman" -> "动漫"
        else -> ""
    }

    // MARK: 播放线路

    /// `urlList` 用「字符 -1 位移」藏键名与字符串值：`'vsm`mjtu'` → `url_list`。
    /// 把单引号串逐个还原成合法 JSON 再解析。
    private fun parsePlaylist(html: String): List<CatalogEpisode> {
        val literal = CatalogHtml.first("""decryptDict\((\{[\s\S]*?\})\)""", html) ?: return emptyList()
        val json = shiftedJson(literal) ?: return emptyList()
        val object0 = runCatching { JSONObject(json) }.getOrNull() ?: return emptyList()
        val linesArray = object0.optJSONArray("url_list") ?: return emptyList()
        var best = emptyList<JSONObject>()
        for (i in 0 until linesArray.length()) {
            val line = linesArray.optJSONArray(i) ?: continue
            val episodes = (0 until line.length()).mapNotNull { line.optJSONObject(it) }
            if (episodes.size > best.size) best = episodes
        }
        return best.mapIndexedNotNull { index, raw ->
            val sid = raw.optString("sid").trim()
            if (sid.isEmpty()) return@mapIndexedNotNull null
            val name = raw.optString("title").trim().ifEmpty { "第 ${index + 1} 集" }
            CatalogEpisode(index = index + 1, name = name, url = "fofo://play/$sid")
        }
    }

    private fun shiftedJson(literal: String): String? {
        val pattern = Regex("""'([^']*)'""")
        val matches = pattern.findAll(literal).toList()
        if (matches.isEmpty()) return null
        val out = StringBuilder()
        var cursor = 0
        for (match in matches) {
            if (match.range.first > cursor) out.append(literal, cursor, match.range.first)
            out.append('"').append(jsonEscape(decodeShifted(match.groupValues[1]))).append('"')
            cursor = match.range.last + 1
        }
        if (cursor < literal.length) out.append(literal, cursor, literal.length)
        return out.toString()
    }

    /// 逐字符 -1；还原出来若是 JSON 字符串字面量（`"\u5149\u901f"`）再解一次。
    private fun decodeShifted(raw: String): String {
        val shifted = buildString {
            for (ch in raw) {
                append(if (ch.code > 0) (ch.code - 1).toChar() else ch)
            }
        }
        if (shifted.startsWith("\"")) {
            runCatching { return JSONArray("[$shifted]").getString(0) }
        }
        return shifted
    }

    private fun jsonEscape(text: String): String = buildString {
        for (ch in text) {
            when (ch) {
                '"' -> append("\\\"")
                '\\' -> append("\\\\")
                '\n' -> append("\\n")
                '\r' -> append("\\r")
                '\t' -> append("\\t")
                else -> if (ch.code < 0x20) append(String.format("\\u%04x", ch.code)) else append(ch)
            }
        }
    }

    // MARK: 详情字段

    private fun excerpt(label: String, html: String): String {
        val pattern = """<div class="product-excerpt">$label：<span>([\s\S]*?)</span>"""
        val raw = CatalogHtml.first(pattern, html).orEmpty()
        return collapse(CatalogHtml.stripTags(raw))
    }

    /// 导演 / 主演是一串 `<a>`：直接 strip 会用空格连成一串，这里给每段补顿号再拆人。
    private fun people(label: String, html: String): String {
        val pattern = """<div class="product-excerpt">$label：<span>([\s\S]*?)</span>"""
        val raw = CatalogHtml.first(pattern, html).orEmpty()
        val separated = raw.replace("</a>", "、")
        return collapse(CatalogHtml.stripTags(separated)).trim(' ', '、', ',', '，', '/')
    }

    private fun collapse(text: String): String = CatalogHtml.collapse(text)

    private fun defaultCategories(): List<CatalogCategory> {
        val genres = listOf(
            "剧情", "喜剧", "动作", "爱情", "科幻", "悬疑", "惊悚", "恐怖", "犯罪", "同性", "音乐",
        )
        fun children(top: String) = genres.mapIndexed { index, title ->
            CatalogCategory(id = "$top/${index + 1}-0-0-0", title = title)
        }
        return listOf(
            CatalogCategory(id = "dianying", title = "电影", isGroup = true, children = children("dianying")),
            CatalogCategory(id = "dianshiju", title = "电视剧", isGroup = true, children = children("dianshiju")),
            CatalogCategory(id = "zongyi", title = "综艺", isGroup = true, children = children("zongyi")),
            CatalogCategory(id = "dongman", title = "动漫", isGroup = true, children = children("dongman")),
        )
    }
}