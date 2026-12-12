package ai.luma.android.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale

/// 爱看片片（ikanpp）适配器，移植自 iOS `IKanPPCatalogProvider`。
///
/// 站点是 Next.js 应用：列表 / 搜索 / 详情的数据全在 `self.__next_f.push([1,"…"])`
/// 的 RSC 负载里，服务端渲染的 DOM 反而是空的；分集走 `/api/lines`，多数线路直接给 m3u8。
/// TV 端不能执行 JS，这里只做「把负载字符串拼回来 + 花括号配对取 JSON 对象」，不需要浏览器环境。
class IKanPPProvider(
    private val declaredCategories: List<CatalogCategory> = emptyList(),
) : CatalogProvider {

    private val userAgent = WebSupport.userAgent

    override suspend fun categories(source: CatalogSource): List<CatalogCategory> =
        if (declaredCategories.isEmpty()) defaultCategories else declaredCategories

    override suspend fun home(source: CatalogSource, page: Int): CatalogPage {
        val html = fetchHtml(source, "/")
        return CatalogPage(parseItems(html, source), 1, false)
    }

    override suspend fun category(source: CatalogSource, category: CatalogCategory, page: Int): CatalogPage {
        // 列表接口同时支持专区与类型筛选，还带总数 / 总页数，优先走它。
        runCatching { browse(source, category.id, page) }.getOrNull()?.let { return it }
        // 接口不可用时退回页面解析：只保证第一页，和 iOS 行为一致。
        if (page > 1) return CatalogPage(emptyList(), page, false)
        val html = fetchHtml(source, "/" + category.id)
        val zone = zoneLabel(category.id.substringBefore('?'))
        val items = parseItems(html, source).map { item ->
            if (item.typeName.isBlank() && zone.isNotBlank()) item.copy(typeName = zone) else item
        }
        return CatalogPage(items, page, false)
    }

    override suspend fun search(source: CatalogSource, keyword: String, page: Int): CatalogPage {
        if (page > 1) return CatalogPage(emptyList(), page, false)
        val query = CatalogHtml.encode(keyword)
        // 站内搜索页已改成前端渲染，HTML 里没有条目；改用 `/api/suggest` 拿规范条目。
        runCatching { suggest(source, query) }.getOrNull()?.let { return it }
        val html = fetchHtml(source, "/search?q=" + query)
        return CatalogPage(parseItems(html, source), page, false)
    }

    /// 地区筛选：站内接口原生支持 `area=`，值域只有 9 个，按 `RegionMatcher.siteValue` 归并。
    /// 站点没有的值（印度 / 俄罗斯 / 新加坡）不发参数，交回普通分类页，由上层用条目 `area` 字段过滤。
    override suspend fun filtered(
        source: CatalogSource,
        category: CatalogCategory,
        page: Int,
        filter: CatalogFilter,
    ): CatalogPage {
        val area = filter.area?.takeIf { it.isNotBlank() } ?: return category(source, category, page)
        val site = RegionMatcher.siteValue(area, SITE_REGIONS) ?: return category(source, category, page)
        val separator = if (category.id.contains('?')) '&' else '?'
        return browse(source, category.id + separator + "area=" + WebSupport.encode(site), page)
    }

    override suspend fun detail(source: CatalogSource, itemID: String): CatalogDetail {
        val titlePath = root(source) + "/title/" + itemID
        val html = fetchHtml(source, "/title/" + itemID)
        val payload = rscText(html)
        // 站点会按标题重排条目 ID：旧 ID 请求会 308 跳到新 ID 的页面，负载里只有新 ID。
        // 以 canonical 里的 ID 为准取 entity；取不到时再退回请求时的 ID。
        val entityID = CatalogHtml.first("""<link[^>]+rel="canonical"[^>]+href="[^"]*/title/(ik\d+)"""", html)
            ?: itemID
        val objects = jsonObjects("\"entityId\":\"$entityID\"", payload)
        val entity = objects.firstOrNull {
            text(it.opt("cover")) != null && text(it.opt("description")) != null
        } ?: objects.firstOrNull() ?: JSONObject()

        val title = text(entity.opt("title")).orEmpty()
        require(title.isNotEmpty()) { "没有找到条目资料" }

        val cover = CatalogHtml.fixURL(text(entity.opt("cover")), source.baseURL)
        val year = text(entity.opt("year")).orEmpty()
        val description = text(entity.opt("description")).orEmpty()
        val genres = strings(entity.optJSONArray("genres"))
        val directors = strings(entity.optJSONArray("directors"))
        val actors = strings(entity.optJSONArray("actors"))
        val region = text(entity.opt("region")).orEmpty()
        val status = text(entity.opt("status")).orEmpty()

        val facts = mutableListOf<CatalogFact>()
        if (genres.isNotEmpty()) facts += CatalogFact("类型", genres.joinToString(" / "))
        if (year.isNotEmpty()) facts += CatalogFact("年份", year)
        if (region.isNotEmpty()) facts += CatalogFact("地区", region)
        if (directors.isNotEmpty()) facts += CatalogFact("导演", directors.joinToString("、"))
        if (actors.isNotEmpty()) facts += CatalogFact("主演", actors.joinToString("、"))
        if (status.isNotEmpty()) facts += CatalogFact("状态", status)

        val episodes = lines(source, itemID, titlePath, declaredEpisodeCount(status))
        // 页面里的 JSON-LD 比 RSC entity 多：又名、w1280 横图、语言、首播、集数、季数。逐项补，缺了不影响。
        val ld = jsonLd(html)
        val ldImages = strings(ld?.optJSONArray("image")).ifEmpty { listOfNotNull(text(ld?.opt("image"))) }
        val backdrop = ldImages.firstOrNull { it.contains("/w1280/") || it.contains("/w1920/") }.orEmpty()
        val stills = ldImages.filter { it != backdrop }
        val language = text(ld?.opt("inLanguage")).orEmpty()
        val published = text(ld?.opt("datePublished")).orEmpty()
        val ldEpisodes = int(ld?.opt("numberOfEpisodes"))
        val seasons = int(ld?.opt("numberOfSeasons"))
        val aka = text(ld?.opt("alternateName")).orEmpty()
        if (language.isNotEmpty()) facts += CatalogFact("语言", language)
        if (published.isNotEmpty()) facts += CatalogFact("首播", published)
        if (ldEpisodes != null && ldEpisodes > 0) facts += CatalogFact("集数", "全 $ldEpisodes 集")
        if (seasons != null && seasons > 1) facts += CatalogFact("季数", seasons.toString())
        return CatalogDetail(
            item = CatalogItem(id = itemID, title = title, coverURL = cover, remark = status),
            episodes = episodes,
            synopsis = description,
            facts = facts,
            aka = aka,
            releaseDate = published,
            totalEpisodes = ldEpisodes?.takeIf { it > 0 },
            backdropURL = CatalogHtml.fixURL(backdrop, source.baseURL),
            stills = stills.map { CatalogHtml.fixURL(it, source.baseURL) },
        )
    }

    /// 取页面里第一个影视类的 JSON-LD（可能是对象也可能是数组）。
    private fun jsonLd(html: String): JSONObject? {
        val script = Regex("""<script[^>]+application/ld\+json[^>]*>([\s\S]*?)</script>""")
            .findAll(html)
            .map { it.groupValues[1].trim() }
            .firstOrNull { it.contains("TVSeries") || it.contains("TVSeason") || it.contains("\"Movie\"") }
            ?: return null
        val parsed = runCatching { JSONObject(script) }.getOrNull()
        if (parsed != null) return parsed
        val array = runCatching { JSONArray(script) }.getOrNull() ?: return null
        return (0 until array.length()).mapNotNull { array.optJSONObject(it) }.firstOrNull {
            text(it.opt("@type"))?.contains("TV") == true || text(it.opt("@type")) == "Movie"
        }
    }

    override suspend fun stream(source: CatalogSource, episode: CatalogEpisode): CatalogStreamInfo {
        // 分集的 url 存的就是站点给的播放地址（对应 iOS 的 pageURL），不需要额外的 token scheme：
        // 多数是 m3u8 直链，少数是还要设备再 GET 一次的 `/api/play?…`，两种都交给播放器取。
        val url = CatalogHtml.fixURL(episode.url, source.baseURL)
        require(url.isNotEmpty()) { "播放地址无效" }
        return CatalogStreamInfo(
            url = url,
            headers = headers(source, accept = "*/*"),
            isHLS = url.lowercase().contains(".m3u8") || url.contains("/api/play"),
        )
    }

    // MARK: 请求

    private fun root(source: CatalogSource): String = source.baseURL.trimEnd('/')

    private fun headers(
        source: CatalogSource,
        referer: String? = null,
        accept: String = "text/html,application/xhtml+xml,*/*;q=0.8",
    ): Map<String, String> = buildMap {
        put("User-Agent", source.userAgent.ifBlank { userAgent })
        put("Referer", referer ?: source.referer.ifBlank { root(source) + "/" })
        put("Accept", accept)
        put("Accept-Language", "zh-CN,zh;q=0.9")
        source.cookie?.takeIf { it.isNotBlank() }?.let { put("Cookie", it) }
    }

    private suspend fun fetchHtml(source: CatalogSource, path: String): String {
        val html = Net.text(root(source) + path, headers(source))
        // 站点被限制访问时会用 200 返回引导页（提到回家TV / 最新直连地址），
        // 这种情况不是「这页没内容」，要给出可操作的提示。
        if (html.contains("回家TV") || html.contains("Unavailable For Legal Reasons")) {
            throw Net.HttpError(403, "站点返回了访问限制页，请先打开原站完成验证，或稍后重试。")
        }
        return html
    }

    // MARK: 列表 / 搜索接口

    /// 站内列表接口 `/api/library/browse`：`type` 是专区，`genre` 是类型筛选。
    private suspend fun browse(source: CatalogSource, categoryID: String, page: Int): CatalogPage {
        val parts = categoryID.split("?", limit = 2)
        val zone = parts[0]
        val query = StringBuilder("type=").append(zone)
            .append("&page=").append(page.coerceAtLeast(1))
            .append("&limit=40&sort=time_added")
        if (parts.size > 1) {
            for (pair in parts[1].split("&")) {
                // 分类 id 里可以带 `genre=` 与 `area=`，两者都是站内接口的原生筛选。
                if (pair.startsWith("genre=") || pair.startsWith("area=")) query.append('&').append(pair)
            }
        }
        val body = Net.text(
            root(source) + "/api/library/browse?" + query,
            headers(source, root(source) + "/", "application/json"),
        )
        val object0 = JSONObject(body)
        val list = object0.optJSONArray("list") ?: throw Exception("列表接口返回的不是 JSON")
        val items = (0 until list.length()).mapNotNull { index ->
            val raw = list.optJSONObject(index) ?: return@mapNotNull null
            val id = text(raw.opt("id"))?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val title = text(raw.opt("title"))?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            CatalogItem(
                id = id,
                title = title,
                coverURL = CatalogHtml.fixURL(text(raw.opt("cover")), source.baseURL),
                remark = remark(raw, text(raw.opt("remarks"))),
                publishedAtMs = publishDate(raw),
                // 列表接口按「专区」取，专区名就是最可靠的电影 / 剧集标记。
                typeName = zoneLabel(zone),
                area = text(raw.opt("area")).orEmpty(),
            )
        }
        val pageCount = int(object0.opt("pagecount")) ?: 1
        return CatalogPage(items, page, page < pageCount)
    }

    /// `/api/suggest?q=`：站内搜索下拉与「搜片名」共用，返回规范条目而不是外部聚合线路。
    private suspend fun suggest(source: CatalogSource, query: String): CatalogPage {
        val body = Net.text(
            root(source) + "/api/suggest?q=" + query + "&limit=24",
            headers(source, root(source) + "/search", "application/json"),
        )
        val object0 = JSONObject(body)
        val list = object0.optJSONArray("items") ?: throw Exception("搜索接口返回的不是 JSON")
        val seen = mutableSetOf<String>()
        val items = mutableListOf<CatalogItem>()
        for (index in 0 until list.length()) {
            val raw = list.optJSONObject(index) ?: continue
            val id = text(raw.opt("id"))?.takeIf { it.isNotEmpty() } ?: continue
            val title = text(raw.opt("title"))?.takeIf { it.isNotEmpty() } ?: continue
            val cover = text(raw.opt("poster")).orEmpty()
            val year = text(raw.opt("year")).orEmpty()
            // 站点会给同一部片留新旧两个条目（同海报、同年份）：合并成一条，避免搜出来重复。
            val key = (if (cover.isEmpty()) title else cover) + "#" + year
            if (!seen.add(key)) continue
            items += CatalogItem(
                id = id,
                title = title,
                coverURL = CatalogHtml.fixURL(cover, source.baseURL),
                remark = remark(raw, text(raw.opt("status"))),
                // suggest 返回 `type: movie / tv / anime …`，同名片（电影版与剧版）靠它区分。
                typeName = text(raw.opt("typeLabel")).orEmpty()
                    .ifBlank { zoneLabel(text(raw.opt("type")).orEmpty()) },
                area = text(raw.opt("area")).orEmpty(),
            )
        }
        return CatalogPage(items, 1, false)
    }

    // MARK: 列表解析

    private fun parseItems(html: String, source: CatalogSource): List<CatalogItem> {
        val payload = rscText(html)
        if (payload.isEmpty()) return emptyList()
        val seen = mutableSetOf<String>()
        val items = mutableListOf<CatalogItem>()
        for (object0 in jsonObjects("\"entityId\":\"ik", payload)) {
            val id = text(object0.opt("entityId")) ?: continue
            if (!id.startsWith("ik")) continue
            val title = text(object0.opt("title"))?.takeIf { it.isNotEmpty() } ?: continue
            if (!seen.add(id)) continue
            var note = text(object0.opt("updateBadge")).orEmpty()
            if (note.isEmpty()) note = text(object0.opt("episodes_info")).orEmpty()
            if (note.isEmpty()) note = text(object0.opt("remarks")).orEmpty()
            items += CatalogItem(
                id = id,
                title = title,
                coverURL = CatalogHtml.fixURL(text(object0.opt("cover")), source.baseURL),
                remark = remark(object0, note),
                area = text(object0.opt("area")).orEmpty(),
            )
            if (items.size >= 240) break
        }
        return items
    }

    // MARK: 分集

    /// 专区 id（`movie` / `tv` / `anime` …）→ 站内分类名。认不出来返回空，不硬塞类型。
    private fun zoneLabel(zone: String): String = when (zone.trim().lowercase(Locale.ROOT)) {
        "movie" -> "电影"
        "tv" -> "电视剧"
        "anime" -> "动漫"
        "variety" -> "综艺"
        "documentary" -> "纪录片"
        "short" -> "短剧"
        else -> ""
    }

    /// `/api/lines` 返回多条线路；优先挑「直链 m3u8 最多」的那条，
    /// 避开需要再跳一次 `/api/play` 的线路。
    private suspend fun lines(
        source: CatalogSource,
        itemID: String,
        referer: String,
        expectedCount: Int?,
    ): List<CatalogEpisode> {
        val response = runCatching {
            Net.text(
                root(source) + "/api/lines?title=" + CatalogHtml.encode(itemID),
                buildMap {
                    putAll(headers(source, referer, "*/*"))
                    put("Sec-Fetch-Site", "same-origin")
                    put("Sec-Fetch-Mode", "cors")
                    put("Sec-Fetch-Dest", "empty")
                },
            )
        }.getOrNull() ?: return emptyList()
        val object0 = runCatching { JSONObject(response) }.getOrNull() ?: return emptyList()
        val lines = object0.optJSONArray("lines") ?: return emptyList()

        val lineList = mutableListOf<JSONArray>()
        for (index in 0 until lines.length()) {
            val episodes = lines.optJSONObject(index)?.optJSONArray("episodes")
            if (episodes != null && episodes.length() > 0) lineList += episodes
        }
        if (lineList.isEmpty()) return emptyList()

        // 站点自己写了「全 26 集」就按它来；没写再用「出现次数最多的集数」当基准。
        // （「巨量」这类线路会多出番外 / 加更，26 集变 28 集，按最大集数选就会多两集。）
        var expected = expectedCount ?: 0
        if (expected == 0) {
            val frequency = mutableMapOf<Int, Int>()
            for (episodes in lineList) {
                val count = episodes.length()
                frequency[count] = (frequency[count] ?: 0) + 1
            }
            expected = frequency.entries.maxWithOrNull(compareBy({ it.value }, { it.key }))?.key ?: 0
        }

        fun score(episodes: JSONArray): Int {
            var direct = 0
            for (index in 0 until episodes.length()) {
                val raw = text(episodes.optJSONObject(index)?.opt("url")).orEmpty()
                if (raw.startsWith("http", ignoreCase = true) && !raw.contains("/api/play")) direct += 1
            }
            return direct * 1000 + episodes.length()
        }

        var best: JSONArray? = null
        var bestScore = -1
        for (episodes in lineList) {
            if (expected != 0 && episodes.length() != expected) continue
            val value = score(episodes)
            if (value > bestScore) {
                bestScore = value
                best = episodes
            }
        }
        // 所有线路集数都不相同时基准命不中，再退回原有的「直链最多 + 集数最多」。
        if (best == null) {
            for (episodes in lineList) {
                val value = score(episodes)
                if (value > bestScore) {
                    bestScore = value
                    best = episodes
                }
            }
        }

        val result = mutableListOf<CatalogEpisode>()
        val episodes = best ?: return emptyList()
        for (index in 0 until episodes.length()) {
            val raw = episodes.optJSONObject(index) ?: continue
            val address = CatalogHtml.fixURL(text(raw.opt("url")), source.baseURL)
            if (address.isEmpty()) continue
            result += CatalogEpisode(
                index = index + 1,
                name = text(raw.opt("name")) ?: "第 ${index + 1} 集",
                url = address,
            )
        }
        return result
    }

    // MARK: RSC 负载

    /// 把 HTML 里所有 `self.__next_f.push([1,"…"])` 的字符串解码后拼接起来。
    private fun rscText(html: String): String {
        val pattern = Regex("""(?:self\.__next_f\.push\(\[1,"((?:[^"\\]|\\.)*)"\]\))""")
        val output = StringBuilder()
        for (match in pattern.findAll(html)) {
            val body = match.groupValues[1]
            output.append(runCatching { JSONArray("[\"" + body + "\"]").getString(0) }.getOrDefault(""))
        }
        return output.toString()
    }

    /// 找出负载里所有包含指定片段的 JSON 对象（按花括号配对，跳过字符串内部）。
    private fun jsonObjects(needle: String, text: String): List<JSONObject> {
        val results = mutableListOf<JSONObject>()
        var cursor = 0
        while (cursor < text.length) {
            val hit = text.indexOf(needle, cursor)
            if (hit < 0) break
            val open = text.lastIndexOf('{', hit)
            if (open >= 0) {
                val end = matchingBrace(text, open)
                if (end != null && end > open) {
                    runCatching { JSONObject(text.substring(open, end + 1)) }.getOrNull()?.let { results += it }
                }
            }
            cursor = hit + needle.length
        }
        return results
    }

    private fun matchingBrace(text: String, start: Int): Int? {
        var depth = 0
        var inString = false
        var escaped = false
        var index = start
        while (index < text.length) {
            val code = text[index]
            if (inString) {
                when {
                    escaped -> escaped = false
                    code == '\\' -> escaped = true
                    code == '"' -> inString = false
                }
            } else when (code) {
                '"' -> inString = true
                '{' -> depth += 1
                '}' -> {
                    depth -= 1
                    if (depth == 0) return index
                }
            }
            index += 1
        }
        return null
    }

    // MARK: 详情字段

    /// 「全26集」「更新至第25集」里声明的集数：站点自己给的基准最准。
    private fun declaredEpisodeCount(status: String): Int? {
        val match = Regex("""(?:全|更新至第|更新至|第)\s*\d{1,4}\s*集""").find(status) ?: return null
        return match.value.filter { it.isDigit() }.toIntOrNull()
    }

    /// 卡片角标：站点状态（正片 / 更新至第 N 集）在前，站内评分并到后面。
    private fun remark(raw: JSONObject, note: String?): String {
        val parts = mutableListOf<String>()
        note?.takeIf { it.isNotEmpty() }?.let { parts += it }
        text(raw.opt("rate"))?.toDoubleOrNull()?.takeIf { it > 0 }?.let {
            parts += String.format(Locale.US, "%.1f 分", it)
        }
        return parts.joinToString(" · ")
    }

    /// 列表条目的上架 / 更新时间：字段名随站点版本变化，按常见键名依次尝试。
    private fun publishDate(raw: JSONObject): Long? {
        for (key in dateKeys) {
            if (!raw.has(key) || raw.isNull(key)) continue
            val value = raw.opt(key)
            if (value is Number) {
                val seconds = value.toDouble()
                if (seconds > 1_000_000_000) return (seconds * 1000).toLong()
                continue
            }
            text(value)?.let { parseDate(it) }?.let { return it }
        }
        return null
    }

    /// 「2026-11-24」「2026年11月24日」这类写法：取出年月日落到当天中午。
    private fun parseDate(raw: String): Long? {
        val numbers = Regex("""\d+""").findAll(raw).mapNotNull { it.value.toIntOrNull() }.take(3).toList()
        if (numbers.size < 3) return null
        val year = numbers[0]
        val month = numbers[1]
        val day = numbers[2]
        if (year !in 1900..2100 || month !in 1..12 || day !in 1..31) return null
        return Calendar.getInstance().apply {
            clear()
            set(year, month - 1, day, 12, 0, 0)
        }.timeInMillis
    }

    private fun strings(array: JSONArray?): List<String> {
        if (array == null) return emptyList()
        return (0 until array.length()).mapNotNull { text(array.opt(it)) }
    }

    private fun text(value: Any?): String? {
        if (value == null || value == JSONObject.NULL) return null
        val raw = when (value) {
            is String -> value
            is Number, is Boolean -> value.toString()
            else -> return null
        }.trim()
        // Next.js RSC 用 "$undefined" / "$null" / "$NaN" 表示缺省值，不能当成真实资料展示。
        if (raw.isEmpty() || raw == "\$undefined" || raw == "\$null" || raw == "\$NaN") return null
        return raw
    }

    private fun int(value: Any?): Int? {
        if (value == null || value == JSONObject.NULL) return null
        return when (value) {
            is Int -> value
            is Number -> value.toInt()
            is String -> value.toIntOrNull()
            else -> null
        }
    }

    companion object {
        /// 站内「类型」筛选：所有专区共用同一组 22 个类型。
        private val genres = listOf(
            "动作", "喜剧", "爱情", "科幻", "悬疑", "犯罪", "警匪", "枪战", "谍战", "惊悚",
            "恐怖", "战争", "灾难", "冒险", "奇幻", "魔幻", "武侠", "历史", "剧情", "传记",
            "动画", "歌舞",
        )

        /// 二级分类的 id 用 `movie?genre=动作` 记下「专区 + 类型」，取内容时再拆开。
        private fun genreChildren(top: String): List<CatalogCategory> = genres.map { title ->
            CatalogCategory(id = "$top?genre=${CatalogHtml.encode(title)}", title = title)
        }

        /// 站内「地区」筛选只有这 9 个值（来自 `/movie` 页面的筛选条）。
        private val SITE_REGIONS = listOf(
            "大陆", "香港", "台湾", "日本", "韩国", "欧美", "英国", "泰国", "其它",
        )

        val defaultCategories: List<CatalogCategory> = listOf(
            CatalogCategory(id = "movie", title = "电影", children = genreChildren("movie")),
            CatalogCategory(id = "tv", title = "电视剧", children = genreChildren("tv")),
            CatalogCategory(id = "anime", title = "动漫", children = genreChildren("anime")),
            CatalogCategory(id = "variety", title = "综艺", children = genreChildren("variety")),
            CatalogCategory(id = "documentary", title = "纪录片", children = genreChildren("documentary")),
            CatalogCategory(id = "short", title = "短剧", children = genreChildren("short")),
        )

        private val dateKeys = listOf(
            "updated_at", "created_at", "time_added", "add_time", "addTime",
            "publish_time", "release_date", "update_time", "updatedAt", "createdAt",
        )
    }
}