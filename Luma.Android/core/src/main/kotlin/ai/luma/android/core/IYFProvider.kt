package ai.luma.android.core

import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

/// 爱壹帆（iyf.tv / kubb.tv 镜像）影院适配器，移植自 iOS `IYFCatalogProvider`。
///
/// 站点是 Angular 应用，数据有两层来源：
/// - 首页 / 频道页的服务端渲染里带 `var injectJson = {...}`，有海报与频道条目；
/// - 列表分页、搜索、详情、分集与播放都走 `m10.<host>` 的 JSON 接口。
///
/// 接口签名是明文可移植的 MD5：`vv = md5(publicKey + "&" + 小写查询串 + "&" + privateKey)`，
/// `pub = publicKey`。签名材料从页面 `injectJson.config[0].pConfig` 读取，读不到时用内置兜底。
/// TV 端不执行 JS，`injectJson` 直接按 JSON 字面量解析，不依赖页面里的任何函数。
class IYFProvider(
    private val declaredCategories: List<CatalogCategory> = emptyList(),
) : CatalogProvider {

    private val userAgent = WebSupport.userAgent

    /// 频道页路径：服务端渲染的海报比列表接口里的动图更清晰。
    private val landingPaths = mapOf(
        "0,1,3" to "movie",
        "0,1,4" to "drama",
        "0,1,5" to "variety",
        "0,1,6" to "anime",
        "0,1,7" to "documentary",
        "0,1,8" to "short",
    )

    // MARK: - 分类

    /// 站点导航是 Angular 内联配置里的固定分类，没有可解析的分类页，回退直接用内置的一份。
    override suspend fun categories(source: CatalogSource): List<CatalogCategory> =
        if (declaredCategories.isEmpty()) defaultCategories() else declaredCategories

    private fun defaultCategories(): List<CatalogCategory> {
        fun genreChildren(top: String, genres: List<Pair<String, String>>): List<CatalogCategory> =
            genres.map { (title, id) -> CatalogCategory(id = "$top,$id", title = title) }

        fun group(cid: String, title: String, genres: List<Pair<String, String>>) = CatalogCategory(
            id = cid,
            title = title,
            children = genreChildren(cid, genres),
            isGroup = true,
        )

        // 电视剧的二级是「地区」与「类型」两类，地区直接用查询参数挂在 cid 后面。
        val dramaChildren = dramaRegions.map { region ->
            CatalogCategory(id = "0,1,4?region=" + CatalogHtml.encode(region), title = region)
        } + genreChildren("0,1,4", dramaGenres)

        return listOf(
            group("0,1,3", "电影", movieGenres),
            CatalogCategory("0,1,4", "电视剧", dramaChildren, isGroup = true),
            group("0,1,5", "综艺", varietyGenres),
            group("0,1,6", "动漫", animeGenres),
            group("0,1,7", "纪录片", documentaryGenres),
            group("0,1,8", "短剧", shortGenres),
        )
    }

    // MARK: - CatalogProvider

    override suspend fun home(source: CatalogSource, page: Int): CatalogPage {
        if (page > 1) {
            val listed = runCatching { searchList(source, "0", null, page) }.getOrNull()
            if (listed != null) return CatalogPage(listed.items, page, listed.hasMore)
            val api = apiList("0", page, source)
            return CatalogPage(api.items, page, api.hasMore)
        }
        var items: List<CatalogItem> = emptyList()
        var hasMore = false
        var failure: Exception? = null
        val ssr = runCatching { ssrItems(source, "/") }
        if (ssr.isSuccess) {
            items = ssr.getOrNull().orEmpty()
        } else {
            failure = Exception("首页没有解析到内容")
        }
        // 首选 `/api/list/Search`：Kubb 等站点会关掉 `/api/list/index` 的签名校验，
        // 但 Search 接口仍然可用；首页优先走它，避免整站被判成 404。
        val searched = runCatching { searchList(source, "0", null, 1) }.getOrNull()
        if (searched != null) {
            items = merge(items, searched.items)
            hasMore = searched.hasMore
        } else {
            val api = runCatching { apiList("0", 1, source) }.getOrNull()
            if (api != null) {
                items = merge(items, api.items)
                hasMore = api.hasMore
            } else {
                failure = Exception("列表接口暂时不可用")
            }
        }
        if (items.isEmpty()) throw failure ?: Exception("暂时没有内容")
        return CatalogPage(items, 1, hasMore)
    }

    override suspend fun category(source: CatalogSource, category: CatalogCategory, page: Int): CatalogPage {
        val query = parseCategoryQuery(category.targetId)
        val label = zoneLabel(query.cid)
        var ssr: List<CatalogItem> = emptyList()
        if (page <= 1 && query.region == null) {
            landingPaths[query.cid]?.let { path ->
                ssr = runCatching { ssrItems(source, "/$path") }.getOrNull().orEmpty()
                    .map { item -> item.withType(label) }
            }
        }
        return try {
            val listed = searchList(source, query.cid, query.region, page)
            CatalogPage(merge(ssr, listed.items), page, listed.hasMore)
        } catch (error: Exception) {
            if (ssr.isEmpty()) throw error
            CatalogPage(ssr, page, false)
        }
    }

    /// 地区筛选：`/api/list/Search` 原生支持 `region=`，值域与爱看片片相同（9 个）。
    /// Kubb 的返回体没有地区字段，本地无法二次校验，只能信服务端。
    override suspend fun filtered(
        source: CatalogSource,
        category: CatalogCategory,
        page: Int,
        filter: CatalogFilter,
    ): CatalogPage {
        val area = filter.area?.takeIf { it.isNotBlank() } ?: return category(source, category, page)
        val site = RegionMatcher.siteValue(area, SITE_REGIONS) ?: return category(source, category, page)
        val query = parseCategoryQuery(category.targetId)
        val label = zoneLabel(query.cid)
        return try {
            val listed = searchList(source, query.cid, site, page)
            CatalogPage(listed.items.map { it.withType(label) }, page, listed.hasMore)
        } catch (error: Exception) {
            CatalogPage(emptyList(), page, false)
        }
    }

    override suspend fun search(source: CatalogSource, keyword: String, page: Int): CatalogPage {
        val trimmed = keyword.trim()
        if (trimmed.isEmpty()) return CatalogPage(emptyList(), page, false)
        // 站点真实搜索：`/api/list/Search` 用 `tags` 传关键词，返回结构与分类列表一致。
        val query = "cinema=1&page=${maxOf(1, page)}&size=24&orderby=0&desc=1" +
            "&isserial=-1&isIndex=-1&isfree=-1&isVertical=-1&v=1&tags=" + CatalogHtml.encode(trimmed)
        val object0 = apiGet(apiHost(source) + "/api/list/Search", query, source)
        val first = infoArray(object0).firstOrNull() ?: return CatalogPage(emptyList(), page, false)
        val rawList = first.optJSONArray("result") ?: JSONArray()
        // 搜索接口没有单条类型字段，但每条都带 `isFilm / isDocumentry / isSerial`：
        // 逐条定类型，同名的电影版 / 剧版才不会被按片名并成一张卡。
        val items = (0 until rawList.length()).mapNotNull { index ->
            val raw = rawList.optJSONObject(index) ?: return@mapNotNull null
            itemFromList(raw)?.withType(fieldLabel(raw))
        }
        val maxPage = intValue(first.opt("maxpage")) ?: 0
        val total = intValue(first.opt("recordcount")) ?: 0
        val hasMore = if (maxPage > 0) page < maxPage else total > page * items.size
        return CatalogPage(items, page, hasMore)
    }

    override suspend fun detail(source: CatalogSource, itemID: String): CatalogDetail {
        val key = CatalogHtml.encode(itemID)
        val query = "ispath=false&cinema=1&id=$key&device=desktop&player=CkPlayer" +
            "&tech=HLS&country=HU&lang=cns&v=1"
        val raw = infoArray(apiGet(apiV3(source) + "/video/detail", query, source)).firstOrNull()
            ?: throw Exception("没有找到条目资料")

        val title = text(raw, "title").orEmpty()
        require(title.isNotEmpty()) { "没有找到条目标题" }
        val cover = CatalogHtml.fixURL(text(raw, "imgPath"), source.baseURL)
        val channel = text(raw, "channel").orEmpty()
        val genre = text(raw, "videoType").orEmpty()
        val region = text(raw, "regional").orEmpty()
        val language = text(raw, "language").orEmpty()
        val score = text(raw, "score").orEmpty()
        val directors = text(raw, "directors").orEmpty()
        val stars = text(raw, "stars").orEmpty()
        val synopsis = CatalogHtml.stripTags(text(raw, "contxt").orEmpty())
        val cid = text(raw, "cid").orEmpty()
        val isSerial = boolValue(raw.opt("isSerial"))
        val serialCount = intValue(raw.opt("serialCount")) ?: 0

        val facts = mutableListOf<CatalogFact>()
        if (channel.isNotEmpty()) facts += CatalogFact("频道", channel)
        if (genre.isNotEmpty()) facts += CatalogFact("类型", genre)
        if (region.isNotEmpty()) facts += CatalogFact("地区", region)
        if (language.isNotEmpty()) facts += CatalogFact("语言", language)
        if (directors.isNotEmpty()) facts += CatalogFact("导演", directors)
        if (stars.isNotEmpty()) facts += CatalogFact("主演", stars)
        if (score.isNotEmpty()) facts += CatalogFact("评分", score)
        if (isSerial && serialCount > 0) facts += CatalogFact("集数", "$serialCount 集")

        val episodes = mutableListOf<CatalogEpisode>()
        if (isSerial) {
            val listQuery = "cinema=1&vid=$key&lsk=1&taxis=0&cid=$cid&v=1"
            val playList = runCatching {
                infoArray(apiGet(apiV3(source) + "/video/languagesplaylist", listQuery, source))
                    .firstOrNull()?.optJSONArray("playList")
            }.getOrNull()
            if (playList != null) {
                for (index in 0 until playList.length()) {
                    val entry = playList.optJSONObject(index) ?: continue
                    val episodeKey = text(entry, "key") ?: continue
                    // `iyf://ep/<key>`：播放 key 编码进 url，stream() 里拆回来再请求真实地址。
                    episodes += CatalogEpisode(
                        index = index + 1,
                        name = text(entry, "name") ?: "第 ${index + 1} 集",
                        url = "iyf://ep/$episodeKey",
                    )
                }
            }
        }
        if (episodes.isEmpty()) {
            // `iyf://movie/<key>`：单片没有分集，播放接口用 `a=1` 请求。
            episodes += CatalogEpisode(index = 1, name = "正片", url = "iyf://movie/$key")
        }

        return CatalogDetail(
            item = CatalogItem(id = itemID, title = title, coverURL = cover, remark = ""),
            episodes = episodes,
            synopsis = synopsis,
            facts = facts,
        )
    }

    override suspend fun stream(source: CatalogSource, episode: CatalogEpisode): CatalogStreamInfo {
        val address = episode.url
        val key: String
        val isEpisode: Boolean
        when {
            address.startsWith("iyf://ep/") -> {
                key = address.removePrefix("iyf://ep/")
                isEpisode = true
            }
            address.startsWith("iyf://movie/") -> {
                key = address.removePrefix("iyf://movie/")
                isEpisode = false
            }
            else -> throw Exception("播放地址无效")
        }
        require(key.isNotEmpty()) { "播放地址无效" }
        val query = "cinema=1&id=" + CatalogHtml.encode(key) + "&a=" + (if (isEpisode) 0 else 1) +
            "&usersign=1&region=GL.&device=1&isMasterSupport=1&v=1"
        val info = infoArray(apiGet(apiV3(source) + "/video/play", query, source)).firstOrNull()
            ?: throw Exception("暂时没有可用的播放线路")
        val paths = info.optJSONArray("flvPathList") ?: throw Exception("暂时没有可用的播放线路")
        val entries = (0 until paths.length()).mapNotNull { paths.optJSONObject(it) }
        val hls = entries.firstOrNull {
            boolValue(it.opt("isHls")) && text(it, "result").orEmpty().contains(".m3u8")
        }
        // `flvPathList` 的第一条常是 20 秒广告（mp4）；没有正片 HLS 时不要把它当成播放地址。
        val fallback = entries.firstOrNull {
            val result = text(it, "result").orEmpty()
            if (!result.lowercase().startsWith("http")) return@firstOrNull false
            val duration = intValue(it.opt("duration")) ?: 0
            duration == 0 || duration > 30
        }
        val url = text(hls ?: fallback ?: throw Exception("该片可能需要会员，或暂时没有可用线路"), "result")
            ?: throw Exception("该片可能需要会员，或暂时没有可用线路")
        return CatalogStreamInfo(
            url = url,
            headers = mapOf(
                "User-Agent" to source.userAgent.ifBlank { userAgent },
                "Referer" to source.referer,
            ),
            isHLS = url.lowercase().contains(".m3u8"),
        )
    }

    // MARK: - 服务端渲染的频道条目

    private suspend fun ssrItems(source: CatalogSource, path: String): List<CatalogItem> {
        val html = Net.text(root(source) + path, headers(source))
        val json = injectJSON(html) ?: throw Exception("页面数据解析失败")
        signatureFrom(json)?.let { signatureCache[domain(source)] = it }
        val seen = mutableSetOf<String>()
        val items = mutableListOf<CatalogItem>()
        // injectJson 的每个数组值都是一组卡片（推荐 / 最新 / 热播），逐个展开去重。
        for (key in json.keys()) {
            val list = json.optJSONArray(key) ?: continue
            for (index in 0 until list.length()) {
                val raw = list.optJSONObject(index) ?: continue
                val id = text(raw, "listPath") ?: text(raw, "key") ?: continue
                if (id.isEmpty() || !seen.add(id)) continue
                val title = text(raw, "title") ?: continue
                if (title.isEmpty() || boolValue(raw.opt("external"))) continue
                val cover = text(raw, "img") ?: text(raw, "image") ?: ""
                items += CatalogItem(
                    id = id,
                    title = title,
                    coverURL = CatalogHtml.fixURL(cover, source.baseURL),
                    remark = text(raw, "subTitle") ?: "",
                    publishedAtMs = publishDateMs(text(raw, "addTime")),
                )
            }
        }
        return items
    }

    // MARK: - 列表接口

    private suspend fun apiList(cid: String, page: Int, source: CatalogSource): PageResult {
        val query = "cinema=1&page=${maxOf(1, page)}&cid=$cid&size=$PAGE_SIZE&isn=0&isfree=-1&v=1"
        val object0 = apiGet(apiHost(source) + "/api/list/index", query, source)
        val label = zoneLabel(cid)
        val items = infoArray(object0).mapNotNull { raw ->
            itemFromList(raw)?.withType(label.ifBlank { fieldLabel(raw) })
        }
        return PageResult(items, items.size >= PAGE_SIZE)
    }

    /// 站内筛选列表：`/api/list/Search` 支持一级 cid、二级 cid 与地区参数，并返回总页数。
    private suspend fun searchList(
        source: CatalogSource,
        cid: String,
        region: String?,
        page: Int,
    ): PageResult {
        var query = "cinema=1&page=${maxOf(1, page)}&size=$PAGE_SIZE&orderby=0&desc=1" +
            "&cid=$cid&isserial=-1&isIndex=-1&isfree=-1&isVertical=-1&v=1"
        if (region != null) query += "&region=" + CatalogHtml.encode(region)
        val object0 = apiGet(apiHost(source) + "/api/list/Search", query, source)
        val first = infoArray(object0).firstOrNull() ?: return PageResult(emptyList(), false)
        val rawList = first.optJSONArray("result") ?: JSONArray()
        val label = zoneLabel(cid)
        val items = (0 until rawList.length()).mapNotNull { index ->
            val raw = rawList.optJSONObject(index) ?: return@mapNotNull null
            itemFromList(raw)?.withType(label.ifBlank { fieldLabel(raw) })
        }
        val maxPage = intValue(first.opt("maxpage")) ?: 0
        val total = intValue(first.opt("recordcount")) ?: 0
        val hasMore = if (maxPage > 0) page < maxPage else total > page * items.size
        return PageResult(items, hasMore)
    }

    /// 站内地区筛选的 9 个值（与爱看片片一致，来自剧集页面的地区筛选条）。
    private val SITE_REGIONS = listOf(
        "大陆", "香港", "台湾", "日本", "韩国", "欧美", "英国", "泰国", "其它",
    )

    /// 一级 cid → 站内分类名。列表接口的 `cid` 是我们自己带的，比逐条猜可靠。
    private fun zoneLabel(cid: String): String = when {
        cid == "0,1,3" || cid.startsWith("0,1,3,") -> "电影"
        cid == "0,1,4" || cid.startsWith("0,1,4,") -> "电视剧"
        cid == "0,1,5" || cid.startsWith("0,1,5,") -> "综艺"
        cid == "0,1,6" || cid.startsWith("0,1,6,") -> "动漫"
        cid == "0,1,7" || cid.startsWith("0,1,7,") -> "纪录片"
        cid == "0,1,8" || cid.startsWith("0,1,8,") -> "短剧"
        else -> ""
    }

    private fun CatalogItem.withType(label: String): CatalogItem =
        if (typeName.isBlank() && label.isNotBlank()) copy(typeName = label) else this

    /// 列表条目自带的类型信号：电影 / 纪录片 / 短剧 / 站内分类名。
    /// 只作兜底——频道页有 `cid` 推出来的站内分类名时以那个为准。
    /// 连载条目不能一律写成「电视剧」：动漫 / 综艺 / 短剧也是连载，
    /// 那样会把它们判成剧集、从各自的频道里挤出去。有 `atypeName` 就用源站分类名，
    /// 没有就留空交给后续证据。
    private fun fieldLabel(raw: JSONObject): String = when {
        boolValue(raw.opt("isFilm")) -> "电影"
        boolValue(raw.opt("isDocumentry")) -> "纪录片"
        boolValue(raw.opt("isVertical")) -> "短剧"
        boolValue(raw.opt("isSerial")) -> text(raw, "atypeName")?.trim().orEmpty()
        else -> ""
    }

    private fun itemFromList(raw: JSONObject): CatalogItem? {
        val id = text(raw, "key")?.takeIf { it.isNotEmpty() } ?: return null
        val title = text(raw, "title")?.takeIf { it.isNotEmpty() } ?: return null
        val remark = if (boolValue(raw.opt("isSerial"))) {
            val last = text(raw, "lastName").orEmpty()
            val total = intValue(raw.opt("serialCount")) ?: 0
            val number = last.toIntOrNull() ?: 0
            when {
                number <= 0 -> last
                total == number -> "全${total}集"
                else -> "更新至${number}集"
            }
        } else {
            text(raw, "vipResource") ?: text(raw, "score") ?: text(raw, "rating") ?: ""
        }
        return CatalogItem(
            id = id,
            title = title,
            coverURL = CatalogHtml.fixURL(text(raw, "image"), ""),
            remark = remark,
            publishedAtMs = publishDateMs(text(raw, "addTime")),
        )
    }

    /// `0,1,3,19`（类型）或 `0,1,4?region=大陆`（地区）。
    private fun parseCategoryQuery(id: String): CategoryQuery {
        val parts = id.split('?', limit = 2)
        if (parts.size < 2) return CategoryQuery(parts[0], null)
        var region: String? = null
        for (pair in parts[1].split('&')) {
            val kv = pair.split('=', limit = 2)
            if (kv.size != 2 || kv[0] != "region") continue
            region = runCatching { java.net.URLDecoder.decode(kv[1], "UTF-8") }.getOrDefault(kv[1])
        }
        return CategoryQuery(parts[0], region)
    }

    /// 站点 `addTime` 形如「2026年11月24日」：取出年月日落到当天中午，供日历落位。
    private fun publishDateMs(raw: String?): Long? {
        val value = raw?.trim().orEmpty()
        if (value.isEmpty()) return null
        val numbers = Regex("""\d+""").findAll(value).mapNotNull { it.value.toIntOrNull() }.toList()
        if (numbers.size < 3) return null
        val year = numbers[0]
        val month = numbers[1]
        val day = numbers[2]
        if (year !in 1900..2100 || month !in 1..12 || day !in 1..31) return null
        return runCatching {
            java.util.Calendar.getInstance().apply {
                clear()
                isLenient = false
                set(year, month - 1, day, 12, 0, 0)
            }.timeInMillis
        }.getOrNull()
    }

    // MARK: - 签名与请求

    private data class Signature(val publicKey: String, val privateKey: String)

    private data class PageResult(val items: List<CatalogItem>, val hasMore: Boolean)

    /// 列表一次要几条：实测 `size` 上限 48，取 40（延迟与候选量的平衡见文档 §11）。
    private val PAGE_SIZE = 40

    private data class CategoryQuery(val cid: String, val region: String?)

    /// 站点 `pConfig` 读不到时的兜底（与页面内联配置一致）。
    private val fallbackSignature = Signature(
        publicKey = "CJSvDJGuD3KtE2utCLya9QzCZGmC3erDc4mEZXZCZevCp5cEcKrPcCwP3GmC3fYPMOqEcCqOpbVCJWtDpCpCs8rPJOrD64rDpbbOcCoCcPXCZ4tOM8vE3DVOJGvCp4rCJGuEJ8nPZOtDpSsOJTcDZPcC38pEJOmCp3",
        privateKey = "SvDJJSvDJGuD3KtE2utC",
    )

    private val signatureCache = ConcurrentHashMap<String, Signature>()

    private suspend fun signature(source: CatalogSource): Signature {
        val host = domain(source)
        signatureCache[host]?.let { return it }
        val fromPage = runCatching {
            signatureFrom(injectJSON(Net.text(root(source) + "/", headers(source))))
        }.getOrNull()
        val parsed = fromPage ?: fallbackSignature
        signatureCache[host] = parsed
        return parsed
    }

    private fun signatureFrom(json: JSONObject?): Signature? {
        val configs = json?.optJSONArray("config") ?: return null
        val pConfig = configs.optJSONObject(0)?.optJSONObject("pConfig") ?: return null
        val publicKey = text(pConfig, "publicKey")?.takeIf { it.isNotEmpty() } ?: return null
        val list = pConfig.optJSONArray("privateKey") ?: return null
        val privateKey = (0 until list.length())
            .mapNotNull { textValue(list.opt(it)) }
            .firstOrNull { it.isNotEmpty() } ?: return null
        return Signature(publicKey, privateKey)
    }

    private fun signedURL(base: String, query: String, signature: Signature): String {
        val digest = md5(signature.publicKey + "&" + query.lowercase() + "&" + signature.privateKey)
        return base + "?" + query + "&vv=" + digest + "&pub=" + signature.publicKey
    }

    private suspend fun apiGet(base: String, query: String, source: CatalogSource): JSONObject {
        val host = domain(source)
        var signature = signature(source)
        var object0 = sendGet(base, query, signature, source)
        if (isSignatureError(object0)) {
            // 兜底签名过期时忘掉缓存，重新从首页抓一次 pConfig。
            signatureCache.remove(host)
            signature = signature(source)
            object0 = sendGet(base, query, signature, source)
        }
        return object0
    }

    private suspend fun sendGet(
        base: String,
        query: String,
        signature: Signature,
        source: CatalogSource,
    ): JSONObject {
        val body = Net.text(signedURL(base, query, signature), headers(source))
        return runCatching { JSONObject(body) }.getOrElse { throw Exception("接口返回的不是 JSON") }
    }

    private fun isSignatureError(object0: JSONObject): Boolean {
        val data = object0.optJSONObject("data") ?: return false
        val message = data.opt("msg")?.toString().orEmpty()
        return intValue(data.opt("code")) == 1 && message.contains("签名")
    }

    private fun infoArray(object0: JSONObject): List<JSONObject> {
        val info = object0.optJSONObject("data")?.optJSONArray("info") ?: return emptyList()
        return (0 until info.length()).mapNotNull { info.optJSONObject(it) }
    }

    private fun md5(value: String): String {
        val bytes = java.security.MessageDigest.getInstance("MD5").digest(value.toByteArray(Charsets.UTF_8))
        return bytes.joinToString("") { (it.toInt() and 0xFF).toString(16).padStart(2, '0') }
    }

    // MARK: - 站点内联数据

    /// `var injectJson = {...}` 是一个带嵌套与字符串的 JSON 字面量：找到起点后按括号配平截取。
    private fun injectJSON(html: String): JSONObject? {
        val marker = "var injectJson = "
        val start = html.indexOf(marker)
        if (start < 0) return null
        val begin = start + marker.length
        val end = matchingBrace(html, begin) ?: return null
        if (end <= begin) return null
        return runCatching { JSONObject(html.substring(begin, end + 1)) }.getOrNull()
    }

    private fun matchingBrace(text: String, start: Int): Int? {
        var depth = 0
        var index = start
        var inString = false
        var escaped = false
        while (index < text.length) {
            val ch = text[index]
            if (inString) {
                when {
                    escaped -> escaped = false
                    ch == '\\' -> escaped = true
                    ch == '"' -> inString = false
                }
            } else if (ch == '"') {
                inString = true
            } else if (ch == '{') {
                depth += 1
            } else if (ch == '}') {
                depth -= 1
                if (depth == 0) return index
            }
            index += 1
        }
        return null
    }

    // MARK: - 合并与小工具

    private fun merge(ssr: List<CatalogItem>, api: List<CatalogItem>): List<CatalogItem> {
        // 两边的条目 id 不一定一致（页面链接 vs 播放 key），再按标题补一次上架日期。
        val apiDates = mutableMapOf<String, Long>()
        for (item in api) {
            val key = normalizedTitle(item.title)
            val date = item.publishedAtMs
            if (key.isNotEmpty() && date != null) apiDates[key] = date
        }
        val byID = mutableMapOf<String, CatalogItem>()
        val order = mutableListOf<String>()
        for (item in ssr) {
            if (byID.containsKey(item.id)) continue
            val copy = item.copy(publishedAtMs = item.publishedAtMs ?: apiDates[normalizedTitle(item.title)])
            order += copy.id
            byID[copy.id] = copy
        }
        for (item in api) {
            val existing = byID[item.id]
            if (existing == null) {
                order += item.id
                byID[item.id] = item
            } else {
                byID[item.id] = existing.copy(
                    publishedAtMs = existing.publishedAtMs ?: item.publishedAtMs,
                    remark = if (existing.remark.isEmpty()) item.remark else existing.remark,
                )
            }
        }
        return order.mapNotNull { byID[it] }
    }

    /// 只保留字母与数字：同名条目的空格、标点不参与比较。
    private fun normalizedTitle(raw: String): String = raw.lowercase().filter { it.isLetterOrDigit() }

    private fun root(source: CatalogSource): String = source.baseURL.trimEnd('/')

    private fun domain(source: CatalogSource): String {
        var host = runCatching { java.net.URI(source.baseURL).host }
            .getOrNull()?.takeIf { it.isNotBlank() } ?: source.host
        host = host.lowercase()
        if (host.startsWith("www.")) host = host.drop(4)
        return host
    }

    private fun apiHost(source: CatalogSource): String = "https://m10." + domain(source)

    private fun apiV3(source: CatalogSource): String = apiHost(source) + "/v3"

    private fun headers(source: CatalogSource): Map<String, String> = buildMap {
        put("User-Agent", source.userAgent.ifBlank { userAgent })
        put("Referer", source.referer.ifBlank { root(source) + "/" })
        put("Accept", "text/html,application/json,application/xhtml+xml,*/*;q=0.8")
        put("Accept-Language", "zh-CN,zh;q=0.9")
        source.cookie?.takeIf { it.isNotBlank() }?.let { put("Cookie", it) }
    }

    private fun text(object0: JSONObject, key: String): String? {
        if (!object0.has(key) || object0.isNull(key)) return null
        return textValue(object0.opt(key))
    }

    private fun textValue(value: Any?): String? = when (value) {
        null, JSONObject.NULL -> null
        is String -> value.trim().takeIf { it.isNotEmpty() }
        is Number -> value.toString()
        is JSONArray -> (0 until value.length())
            .mapNotNull { textValue(value.opt(it)) }
            .takeIf { it.isNotEmpty() }?.joinToString("、")
        else -> null
    }

    private fun boolValue(value: Any?): Boolean = when (value) {
        is Boolean -> value
        is Number -> value.toInt() != 0
        is String -> value == "true" || value == "1"
        else -> false
    }

    private fun intValue(value: Any?): Int? = when (value) {
        is Number -> value.toInt()
        is String -> value.trim().toIntOrNull()
        else -> null
    }

    // MARK: - 站点内置分类

    /// 站点导航里的二级：cid 直接用「一级 cid + 站点类型 id」。
    private val movieGenres: List<Pair<String, String>> = listOf(
        "喜剧" to "19", "爱情" to "20", "动作" to "21", "犯罪" to "22", "科幻" to "23",
        "奇幻" to "24", "冒险" to "25", "灾难" to "26", "恐怖" to "123", "惊悚" to "27",
        "剧情" to "28", "战争" to "29", "歌舞" to "30", "经典" to "31", "悬疑" to "32",
        "动画" to "113", "同性" to "124", "网络电影" to "125",
    )

    private val dramaRegions = listOf("大陆", "香港", "台湾", "日本", "韩国", "欧美", "英国", "泰国", "其它")

    private val dramaGenres: List<Pair<String, String>> = listOf(
        "偶像" to "129", "言情" to "127", "爱情" to "146", "古装" to "126", "历史" to "141",
        "玄幻" to "142", "谍战" to "136", "都市" to "132", "历险" to "143", "科幻" to "144",
        "军旅" to "135", "喜剧" to "133", "武侠" to "128", "江湖" to "145", "罪案" to "138",
        "青春" to "131", "家庭" to "130", "战争" to "134", "悬疑" to "137", "穿越" to "139",
        "宫廷" to "140", "神话" to "147", "商战" to "148", "警匪" to "149", "动作" to "150",
        "惊悚" to "151", "剧情" to "152", "同性" to "153", "奇幻" to "154",
    )

    private val varietyGenres: List<Pair<String, String>> = listOf(
        "真人秀" to "39", "选秀" to "38", "网综" to "94", "脱口秀" to "43", "搞笑" to "40",
        "竞技" to "91", "情感" to "33", "访谈" to "34", "演唱会" to "44", "晚会" to "92",
        "其它" to "45",
    )

    private val animeGenres: List<Pair<String, String>> = listOf(
        "热血" to "46", "格斗" to "47", "机战" to "48", "少女" to "49", "竞技" to "51",
        "科幻" to "52", "魔幻" to "53", "爆笑" to "54", "推理" to "55", "冒险" to "121",
        "恋爱" to "120", "校园" to "119", "治愈" to "118", "泡面" to "117", "穿越" to "116",
        "灵异" to "56", "耽美" to "122", "剧场版" to "57", "其它" to "58",
    )

    private val documentaryGenres: List<Pair<String, String>> = listOf(
        "文化" to "50", "探索" to "59", "军事" to "60", "解密" to "61", "科技" to "62",
        "历史" to "63", "人物" to "64", "自然" to "66", "其它" to "67",
    )

    private val shortGenres: List<Pair<String, String>> = listOf(
        "偶像" to "68", "爱情" to "69", "言情" to "72", "古装" to "70", "历史" to "141",
        "玄幻" to "73", "谍战" to "74", "都市" to "158", "历险" to "159", "科幻" to "160",
        "军旅" to "161", "喜剧" to "162", "武侠" to "163", "江湖" to "164", "罪案" to "165",
        "青春" to "166", "家庭" to "167", "战争" to "168", "悬疑" to "169", "穿越" to "170",
        "宫廷" to "171", "神话" to "172", "商战" to "175", "警匪" to "176", "动作" to "177",
        "惊悚" to "178", "剧情" to "179", "同性" to "180", "奇幻" to "181",
    )
}