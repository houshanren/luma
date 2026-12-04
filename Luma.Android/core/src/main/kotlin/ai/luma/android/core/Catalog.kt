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
) {
    /// 分组节点自身没有列表页，点它等于打开第一个子分类。
    val targetId: String get() = if (isGroup && children.isNotEmpty()) children.first().id else id
}

data class CatalogItem(
    val id: String,
    val title: String,
    val coverURL: String,
    val remark: String,
    val publishedAtMs: Long? = null,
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

data class CatalogDetail(
    val item: CatalogItem,
    val episodes: List<CatalogEpisode>,
    val synopsis: String,
    val facts: List<CatalogFact>,
)

interface CatalogProvider {
    suspend fun categories(source: CatalogSource): List<CatalogCategory>
    suspend fun home(source: CatalogSource, page: Int): CatalogPage
    suspend fun category(source: CatalogSource, category: CatalogCategory, page: Int): CatalogPage
    suspend fun search(source: CatalogSource, keyword: String, page: Int): CatalogPage
    suspend fun detail(source: CatalogSource, itemID: String): CatalogDetail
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
            "导演" to "vod_director",
            "主演" to "vod_actor",
        ).forEach { (label, key) ->
            text(raw, key)?.let { facts += CatalogFact(label, it) }
        }
        text(raw, "vod_remarks")?.let { facts += CatalogFact("备注", it) }
        return CatalogDetail(item, episodes, synopsis, facts)
    }

    fun stream(source: CatalogSource, episode: CatalogEpisode): CatalogStreamInfo {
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

    private fun page(from: JSONObject, page: Int, source: CatalogSource): CatalogPage {
        val list = from.optJSONArray("list") ?: JSONArray()
        val items = (0 until list.length()).mapNotNull { parseItem(list.optJSONObject(it) ?: return@mapNotNull null, source) }
        val totalPages = from.optInt("pagecount", 0)
        val hasMore = if (totalPages > 0) page < totalPages else items.size >= 20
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
    /// Android 端只落地苹果 CMS；其它站点类型明确返回 null，由界面显示「暂未适配」。
    fun provider(kind: String): CatalogProvider? = when (kind) {
        "maccms", "" -> MaccmsProvider()
        else -> null
    }
}