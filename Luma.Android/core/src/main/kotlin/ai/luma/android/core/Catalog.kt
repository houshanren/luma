package ai.luma.android.core

import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.text.SimpleDateFormat
import java.util.Locale

// 影院 / 资源共用的站点模型：与 iOS `CatalogModels.swift` 保持同一套字段语义，
// 但只保留 Android 端真正会渲染的部分。

data class CatalogCategory(
    val id: String,
    val title: String,
    val children: List<CatalogCategory> = emptyList(),
    val isGroup: Boolean = false,
    /// 标签墙节点：自身不是列表页，选中后在频道页展开「全部分类」标签墙。
    val isTagWall: Boolean = false,
    /// 归档节点：自身不是列表页，选中后按日期分组展示（图集站的「全部文章」）。
    val isArchive: Boolean = false,
) {
    /// 分组节点自身没有列表页，点它等于打开第一个子分类。
    val targetId: String get() = if (isGroup && children.isNotEmpty()) children.first().id else id
}

/// 站点标签（`CatalogTag`）：标签墙与筛选面板共用，`count` 是站点给出的条目数。
data class CatalogTag(
    val id: String,
    val title: String,
    val count: Int? = null,
)

data class CatalogItem(
    val id: String,
    val title: String,
    val coverURL: String,
    val remark: String,
    val publishedAtMs: Long? = null,
    /// 源站分类名（`type_name`）：TV 端的频道页靠它把首页混合列表分到各栏目。
    val typeName: String = "",
    /// 源站分类 id（`type_id`）：同名分类（电影「剧情」/ 剧集「剧情」）只能靠它回到分类树里
    /// 找父级，判断这条到底是电影还是剧集。非苹果 CMS 源没有这个字段，留空。
    val typeId: String = "",
    /// 条目自带的地区原文（maccms `vod_area`、iKanPP `area`）。
    /// 可能是多值写法（`美国 / 日本`、`法国,比利时`），归一化交给 `RegionMatcher`。
    val area: String = "",
)

data class CatalogPage(
    val items: List<CatalogItem>,
    val page: Int,
    val hasMore: Boolean,
)

data class CatalogEpisode(
    val index: Int,
    val name: String?,
    val url: String,
) {
    val title: String get() = name ?: "第 $index 集"
}

data class CatalogFact(val label: String, val value: String)

/// 详情正文块：图集站只有图片，影视站只有段落；界面按 kind 分别渲染。
enum class CatalogBlockKind { Paragraph, Image }

data class CatalogBlock(val kind: CatalogBlockKind, val text: String)

data class CatalogDetail(
    val item: CatalogItem,
    val episodes: List<CatalogEpisode>,
    val synopsis: String,
    val facts: List<CatalogFact>,
    /// 又名 / 别名（苹果 CMS `vod_sub`、iKanPP `alternateName`）。
    val aka: String = "",
    /// 一句话简介（`vod_blurb`），比长简介更适合放在头图下方。
    val blurb: String = "",
    /// 站点评分与评分人数（`vod_score` / `vod_score_num`、FoFo `rate`）。
    val rating: Double? = null,
    val ratingCount: Int? = null,
    /// 片长（`vod_duration`）。
    val duration: String = "",
    /// 首播日期（`vod_pubdate` / `datePublished`）。
    val releaseDate: String = "",
    /// 总集数 / 是否完结 / 更新日（`vod_total` / `vod_isend` / `vod_weekday`）。
    val totalEpisodes: Int? = null,
    val isEnd: Boolean? = null,
    val updateWeekday: String = "",
    /// 横版图与剧照组（`vod_pic_slide` / `vod_pic_screenshot`、iKanPP 多图）。
    val backdropURL: String = "",
    val stills: List<String> = emptyList(),
    /// 站点自带的豆瓣 id / 分（`vod_douban_id` / `vod_douban_score`）。
    val doubanId: String = "",
    val doubanScore: Double? = null,
    /// 标签（`vod_tag` / `vod_class`）。
    val tags: List<String> = emptyList(),
    /// 正文块：图集条目在 `blocks` 里放全部大图，影视条目放简介段落。
    val blocks: List<CatalogBlock> = emptyList(),
) {
    /// 图集正文里的全部图片地址（顺序即站点顺序）。
    val articleImages: List<String>
        get() = blocks.filter { it.kind == CatalogBlockKind.Image }.map { it.text }
}

/// 分类页的筛选条件。苹果 CMS 的 `ac=detail` 原生支持 `area / year / by`，
/// 网页类源没有这些参数，`filtered` 的默认实现会退回到普通分类页。
data class CatalogFilter(
    val area: String? = null,
    val year: String? = null,
    /// `by` 的取值：time（最新）/ hits（最热）/ score（评分）。
    val order: String? = null,
)

interface CatalogProvider {
    suspend fun categories(source: CatalogSource): List<CatalogCategory>
    suspend fun home(source: CatalogSource, page: Int): CatalogPage
    suspend fun category(source: CatalogSource, category: CatalogCategory, page: Int): CatalogPage
    suspend fun search(source: CatalogSource, keyword: String, page: Int): CatalogPage
    suspend fun detail(source: CatalogSource, itemID: String): CatalogDetail

    /// 带筛选的分类页。默认不认筛选参数，直接走普通分类 —— 源站支不支持由实现方决定。
    suspend fun filtered(
        source: CatalogSource,
        category: CatalogCategory,
        page: Int,
        filter: CatalogFilter,
    ): CatalogPage = category(source, category, page)

    /// 取真实播放地址：苹果 CMS 直接把选集里的 url 补成绝对地址，
    /// 网页类站点（FoFo / IKanPP / Kubb）要再打一次接口才拿得到。
    suspend fun stream(source: CatalogSource, episode: CatalogEpisode): CatalogStreamInfo

    /// 「全部分类」标签墙：标签非常多时由适配器内部翻页取全量。
    /// 默认站点没有标签墙，返回空列表。
    suspend fun allTags(source: CatalogSource): List<CatalogTag> = emptyList()

    /// 站点侧栏标签（跨分类筛选）。默认没有。
    suspend fun tags(source: CatalogSource): List<CatalogCategory> = emptyList()
}

data class CatalogSource(
    val id: String,
    val name: String,
    val kind: String,
    val baseURL: String,
    val apiBase: String?,
    val userAgent: String,
    val referer: String,
    val cookie: String?,
    val posterAspect: Double?,
) {
    val host: String
        get() = runCatching { java.net.URI(baseURL).host ?: baseURL }.getOrDefault(baseURL).lowercase()

    val posterRatio: Double get() = posterAspect?.takeIf { it > 0 } ?: (2.0 / 3.0)

    val headers: Map<String, String>
        get() = buildMap {
            if (userAgent.isNotBlank()) put("User-Agent", userAgent)
            if (referer.isNotBlank()) put("Referer", referer)
            cookie?.takeIf { it.isNotBlank() }?.let { put("Cookie", it) }
        }

    companion object {
        fun fromHost(wire: HostCatalogSource) = CatalogSource(
            id = wire.id,
            name = wire.name,
            kind = wire.kind,
            baseURL = wire.baseURL,
            apiBase = wire.apiBase,
            userAgent = wire.userAgent.ifBlank { WebSupport.userAgent },
            referer = wire.referer.ifBlank { wire.baseURL.trimEnd('/') + "/" },
            cookie = wire.cookie,
            posterAspect = wire.posterAspect,
        )
    }
}

object WebSupport {
    const val userAgent =
        "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36"

    /// 站点的封面常是相对路径，统一补成绝对地址。
    fun fixURL(raw: String?, base: String): String {
        val value = raw?.trim().orEmpty()
        if (value.isEmpty()) return ""
        if (value.startsWith("http://", true) || value.startsWith("https://", true)) return value
        if (value.startsWith("//")) return "https:" + value
        return runCatching { java.net.URI(base).resolve(value).toString() }.getOrDefault(value)
    }

    fun stripTags(html: String): String = html
        .replace(Regex("<br\\s*/?>", RegexOption.IGNORE_CASE), "\n")
        .replace(Regex("<[^>]+>"), "")
        .replace("&nbsp;", " ")
        .replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .trim()

    fun encode(value: String): String = URLEncoder.encode(value, "UTF-8")
}

/// 苹果 CMS（V10）通用适配器：`ac=list` 取分类，`ac=detail` 取列表 / 搜索 / 详情。
/// 仅这一种适配器在 Android 端落地；其余站点类型会明确提示「暂未适配」。
class MaccmsProvider : CatalogProvider {

    private fun apiURL(source: CatalogSource, query: Map<String, String>): String {
        val raw = source.apiBase?.takeIf { it.isNotBlank() }
            ?: (source.baseURL.trimEnd('/') + "/api.php/provide/vod/")
        val separator = if (raw.contains('?')) "&" else "?"
        val joined = query.entries.joinToString("&") { "${it.key}=${WebSupport.encode(it.value)}" }
        return raw + separator + joined
    }

    private suspend fun fetch(source: CatalogSource, query: Map<String, String>): JSONObject {
        val body = Net.text(apiURL(source, query), source.headers)
        return parseObject(body)
    }

    /// 兼容 JSONP：部分站点把 JSON 包在 `callback({...})` 里。
    private fun parseObject(body: String): JSONObject {
        runCatching { return JSONObject(body) }
        val start = body.indexOf('{')
        val end = body.lastIndexOf('}')
        if (start in 0 until end) {
            runCatching { return JSONObject(body.substring(start, end + 1)) }
        }
        throw Exception("接口未返回 JSON，站点可能改版或需要验证")
    }

    override suspend fun categories(source: CatalogSource): List<CatalogCategory> {
        val json = fetch(source, mapOf("ac" to "list"))
        return parseCategories(json)
    }

    override suspend fun home(source: CatalogSource, page: Int): CatalogPage {
        val json = fetch(source, mapOf("ac" to "detail", "pg" to page.toString()))
        return page(from = json, page = page, source = source)
    }

    override suspend fun category(source: CatalogSource, category: CatalogCategory, page: Int): CatalogPage {
        val json = fetch(source, mapOf("ac" to "detail", "t" to category.targetId, "pg" to page.toString()))
        return page(from = json, page = page, source = source)
    }

    /// 苹果 CMS 的筛选就是分类接口多带三个参数：`area`（地区）、`year`（年份）、`by`（排序）。
    /// `area` 只有部分源真的认（量子），其它源传了等于没传，还会让人误以为筛过了——
    /// 所以只对能力表里声明了 `area` 的源发送。
    override suspend fun filtered(
        source: CatalogSource,
        category: CatalogCategory,
        page: Int,
        filter: CatalogFilter,
    ): CatalogPage {
        val query = linkedMapOf(
            "ac" to "detail",
            "t" to category.targetId,
            "pg" to page.toString(),
        )
        val capability = RegionCapabilities.of(source)
        if (capability.parameter == "area") {
            filter.area?.takeIf { it.isNotBlank() }?.let { query["area"] = it }
        }
        filter.year?.takeIf { it.isNotBlank() }?.let { query["year"] = it }
        filter.order?.takeIf { it.isNotBlank() }?.let { query["by"] = it }
        // 认 pagesize 的站一次给 40 条：地区筛选靠「多拉候选再本地剔除」，
        // 每页 20 → 40 等于同样请求数下候选翻倍（实测与延迟见文档 §11）。
        val wanted = capability.pageSize.takeIf { it > 0 && capability.pageParam != null }
        if (wanted != null) query[capability.pageParam!!] = wanted.toString()
        val json = fetch(source, query)
        return page(from = json, page = page, source = source, pageSize = wanted ?: 20)
    }

    override suspend fun search(source: CatalogSource, keyword: String, page: Int): CatalogPage {
        val json = fetch(source, mapOf("ac" to "detail", "wd" to keyword, "pg" to page.toString()))
        return page(from = json, page = page, source = source)
    }

    override suspend fun detail(source: CatalogSource, itemID: String): CatalogDetail {
        val json = fetch(source, mapOf("ac" to "detail", "ids" to itemID))
        val list = json.optJSONArray("list") ?: JSONArray()
        val raw = list.optJSONObject(0) ?: throw Exception("没有找到这一条内容")
        val item = parseItem(raw, source) ?: throw Exception("没有找到这一条内容")
        val episodes = parseEpisodes(raw.optString("vod_play_url"), source)
        val synopsis = WebSupport.stripTags(raw.optString("vod_content"))
        val facts = mutableListOf<CatalogFact>()
        listOf(
            "类型" to "type_name",
            "年份" to "vod_year",
            "地区" to "vod_area",
            "语言" to "vod_lang",
            "片长" to "vod_duration",
            "首播" to "vod_pubdate",
            "又名" to "vod_sub",
            "导演" to "vod_director",
            "编剧" to "vod_writer",
            "主演" to "vod_actor",
        ).forEach { (label, key) ->
            text(raw, key)?.let { facts += CatalogFact(label, it) }
        }
        text(raw, "vod_remarks")?.let { facts += CatalogFact("备注", it) }
        text(raw, "vod_weekday")?.let { facts += CatalogFact("更新", "每周 $it") }
        val total = text(raw, "vod_total")?.toIntOrNull()?.takeIf { it > 0 }
        val serial = text(raw, "vod_serial")?.toIntOrNull()?.takeIf { it > 0 }
        (total ?: serial)?.let { facts += CatalogFact("集数", if (total != null) "全 $it 集" else "已更新 $it 集") }
        text(raw, "vod_hits")?.toLongOrNull()?.takeIf { it > 0 }?.let {
            facts += CatalogFact("热度", compactNumber(it))
        }
        return CatalogDetail(
            item = item,
            episodes = episodes,
            synopsis = synopsis,
            facts = facts,
            aka = text(raw, "vod_sub").orEmpty(),
            blurb = WebSupport.stripTags(raw.optString("vod_blurb")),
            rating = text(raw, "vod_score")?.toDoubleOrNull()?.takeIf { it > 0 },
            ratingCount = text(raw, "vod_score_num")?.toIntOrNull()?.takeIf { it > 0 },
            duration = text(raw, "vod_duration").orEmpty(),
            releaseDate = text(raw, "vod_pubdate").orEmpty(),
            totalEpisodes = total,
            isEnd = text(raw, "vod_isend")?.let { it == "1" },
            updateWeekday = text(raw, "vod_weekday").orEmpty(),
            backdropURL = WebSupport.fixURL(text(raw, "vod_pic_slide"), source.baseURL),
            stills = splitShots(raw.optString("vod_pic_screenshot"), source),
            doubanId = text(raw, "vod_douban_id").orEmpty(),
            doubanScore = text(raw, "vod_douban_score")?.toDoubleOrNull()?.takeIf { it > 0 },
            tags = text(raw, "vod_tag")?.split(',', '/', '，')
                ?.map { it.trim() }?.filter { it.isNotEmpty() }.orEmpty(),
        )
    }

    /// `vod_pic_screenshot`：`$` 分隔，偶见 `#` 或换行，全部按分隔符拆开只留 http 地址。
    private fun splitShots(raw: String?, source: CatalogSource): List<String> {
        if (raw.isNullOrBlank()) return emptyList()
        return raw.split('$', '#', '\n', '|')
            .map { it.trim() }
            .filter { it.startsWith("http") }
            .distinct()
            .map { WebSupport.fixURL(it, source.baseURL) }
    }

    private fun compactNumber(value: Long): String = when {
        value >= 100_000_000 -> String.format(Locale.US, "%.1f亿", value / 100_000_000.0)
        value >= 10_000 -> String.format(Locale.US, "%.1f万", value / 10_000.0)
        else -> value.toString()
    }

    override suspend fun stream(source: CatalogSource, episode: CatalogEpisode): CatalogStreamInfo {
        val url = WebSupport.fixURL(episode.url, source.baseURL)
        return CatalogStreamInfo(
            url = url,
            headers = source.headers,
            isHLS = url.contains(".m3u8", ignoreCase = true),
        )
    }

    private fun parseCategories(json: JSONObject): List<CatalogCategory> {
        val classes = json.optJSONArray("class") ?: return emptyList()
        val tops = mutableListOf<CatalogCategory>()
        val children = mutableMapOf<String, MutableList<CatalogCategory>>()
        val seen = mutableSetOf<String>()
        for (index in 0 until classes.length()) {
            val item = classes.optJSONObject(index) ?: continue
            val id = text(item, "type_id") ?: continue
            val name = text(item, "type_name") ?: continue
            if (name.isEmpty() || !seen.add(id)) continue
            val parent = text(item, "type_pid") ?: "0"
            val category = CatalogCategory(id = id, title = name)
            if (parent == "0" || parent.isEmpty()) tops += category
            else children.getOrPut(parent) { mutableListOf() } += category
        }
        if (tops.isEmpty()) return children.values.flatten()
        val known = tops.map { it.id }.toSet()
        val result = tops.map { top ->
            val kids = children[top.id]
            if (kids.isNullOrEmpty()) top else top.copy(children = kids, isGroup = true)
        }.toMutableList()
        children.forEach { (parent, kids) -> if (parent !in known) result += kids }
        return result
    }

    private fun page(from: JSONObject, page: Int, source: CatalogSource, pageSize: Int = 20): CatalogPage {
        val list = from.optJSONArray("list") ?: JSONArray()
        val items = (0 until list.length()).mapNotNull { parseItem(list.optJSONObject(it) ?: return@mapNotNull null, source) }
        val totalPages = from.optInt("pagecount", 0)
        val hasMore = if (totalPages > 0) page < totalPages else items.size >= pageSize
        return CatalogPage(items = items, page = page, hasMore = hasMore)
    }

    private fun parseItem(raw: JSONObject, source: CatalogSource): CatalogItem? {
        val id = text(raw, "vod_id") ?: return null
        val name = text(raw, "vod_name")?.takeIf { it.isNotEmpty() } ?: return null
        return CatalogItem(
            id = id,
            title = name,
            coverURL = WebSupport.fixURL(text(raw, "vod_pic"), source.baseURL),
            remark = text(raw, "vod_remarks").orEmpty(),
            publishedAtMs = parseDate(text(raw, "vod_time") ?: text(raw, "vod_time_add")),
            typeName = text(raw, "type_name").orEmpty(),
            typeId = text(raw, "type_id").orEmpty(),
            area = text(raw, "vod_area").orEmpty(),
        )
    }

    /// `vod_play_url`：`第1集$url#第2集$url`，多线路用 `$$$` 分隔；选 m3u8 最多的那条线路。
    private fun parseEpisodes(raw: String?, source: CatalogSource): List<CatalogEpisode> {
        if (raw.isNullOrBlank()) return emptyList()
        val chosen = raw.split("$$$").maxByOrNull { it.split(".m3u8").size }.orEmpty()
        val result = mutableListOf<CatalogEpisode>()
        chosen.split('#').forEach { chunk ->
            val trimmed = chunk.trim()
            if (trimmed.isEmpty()) return@forEach
            val parts = trimmed.split('$', limit = 2)
            val name = if (parts.size > 1) parts[0].trim().takeIf { it.isNotEmpty() } else null
            val address = if (parts.size > 1) parts[1] else parts[0]
            val url = WebSupport.fixURL(address, source.baseURL)
            if (!url.startsWith("http")) return@forEach
            result += CatalogEpisode(index = result.size + 1, name = name, url = url)
        }
        return result
    }

    private fun text(object0: JSONObject, key: String): String? {
        if (!object0.has(key) || object0.isNull(key)) return null
        val value = object0.opt(key)
        val text = when (value) {
            is String -> value
            is Number -> value.toString()
            else -> return null
        }.trim()
        return text.takeIf { it.isNotEmpty() && it != "null" }
    }

    private fun parseDate(raw: String?): Long? {
        val value = raw?.trim().orEmpty()
        if (value.isEmpty()) return null
        val patterns = listOf("yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd", "yyyy/MM/dd HH:mm:ss")
        for (pattern in patterns) {
            runCatching {
                val format = SimpleDateFormat(pattern, Locale.CHINA).apply { isLenient = true }
                return format.parse(value)?.time
            }
        }
        return null
    }
}

data class CatalogStreamInfo(
    val url: String,
    val headers: Map<String, String>,
    val isHLS: Boolean,
)

object CatalogProviders {
    /// 内置影院源里出现的站点类型：maccms 走 JSON 接口，其余三种是网页站点。
    /// 未知类型返回 null，由界面显示「暂未适配」，不要静默当成 maccms。
    fun provider(kind: String, categories: List<CatalogCategory> = emptyList()): CatalogProvider? = when (kind) {
        "maccms", "" -> MaccmsProvider()
        "fofo" -> FoFoProvider(categories)
        "ikanpp", "9fa9fa" -> IKanPPProvider(categories)
        "iyf" -> IYFProvider(categories)
        else -> null
    }
}