package ai.luma.android.mobile

import ai.luma.android.core.CatalogCategory
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogSource
import ai.luma.android.core.Pinyin
import android.content.Context

// 在线资源的数据层：站别 / 分桶 / 形状 / 分类归一 / 聚合索引。
// 与 iOS `PhoneResourceStudio` + `ResourceAggregateTaxonomy` 同一套口径，只做「怎么看」，不碰解析。

/// 综合流的一条：站点 + 条目。
internal data class ResourceEntry(val source: CatalogSource, val item: CatalogItem) {
    val id: String get() = "${source.id}|${item.id}"
    val isGallery: Boolean get() = item.isGalleryItem()
}

/// 资源页的频道。
internal enum class ResourceChannel(val key: String, val keyword: String?) {
    Home("首页", null),
    Live("直播流", null),
    Recommend("推荐", null),
    Huangguo("黄果", null),
    Gallery("图集", null),
    Studio("厂商", null),
    Actress("女优", null),
    Fukuri("福利姬", "福利姬"),
    Picks("精选集", null),
    Tanhua("探花", "探花"),
    Contest("每日大赛", "每日大赛"),
    Gossip("今日吃瓜", "吃瓜"),
    AiStar("明星AI", "AI");

    companion object {
        fun of(raw: String): ResourceChannel? = entries.firstOrNull { it.key == raw }
    }
}

/// 内容范围：图集与影视混排时按需只看一类。
internal enum class ResourceKindFilter(val label: String) {
    All("全部"), Gallery("图集"), Video("影视");

    companion object {
        fun of(raw: String): ResourceKindFilter = entries.firstOrNull { it.label == raw } ?: All
    }
}

/// 分类桶：只用于分类树分组，不改变站点数据。
internal enum class ResourceBucket(val label: String) {
    Topic("题材"), Person("人物"), Studio("厂商"), Attribute("属性"), Nav("栏目");

    companion object {
        private val navWords = listOf(
            "最新", "首頁", "首页", "专题", "主題", "主題系列", "排行", "榜", "标签", "標籤",
            "热门", "熱門", "全部", "目录", "目錄", "精选", "精選", "分类", "分類",
            "推荐", "推薦", "搜索", "搜尋", "归档", "歸檔", "投稿", "论坛", "論壇",
        )
        private val personWords = listOf("人物", "模特", "创作者", "創作者", "出镜", "出鏡", "秀人", "角色", "女优", "女優", "演员", "演員")
        private val studioWords = listOf("片商", "厂商", "廠商", "制作", "製作", "发布", "發佈", "出品", "工作室")
        private val attributeWords = listOf(
            "黑丝", "黑絲", "白丝", "丝袜", "絲襪", "大尺度", "无圣光", "無聖光",
            "服饰", "服飾", "身材", "玩法", "系列", "合集", "标签", "標籤",
        )

        fun of(category: CatalogCategory): ResourceBucket {
            val id = category.id.lowercase()
            val title = category.title
            if (id.startsWith("search") || id.startsWith("sort") || id.startsWith("rank") || id.contains("/rank")) {
                return Nav
            }
            if (id.startsWith("model") || id.startsWith("entities") || id.startsWith("models")) return Person
            if (id.startsWith("studio")) return Studio
            if (id.startsWith("tag") || id.startsWith("t/") || id.startsWith("tags")) return Attribute
            if (navWords.any { title.contains(it) }) return Nav
            if (personWords.any { title.contains(it) }) return Person
            if (studioWords.any { title.contains(it) }) return Studio
            if (attributeWords.any { title.contains(it) }) return Attribute
            return Topic
        }
    }
}

/// 站点分类树的形状：决定「进站第一屏」怎么铺。
internal enum class ResourceSiteShape(val label: String) {
    Empty("无分类"), Flat("单层"), Directory("目录"), Index("索引"), TagWall("标签"), HotSearch("热词");

    companion object {
        fun detect(categories: List<CatalogCategory>): ResourceSiteShape {
            if (categories.isEmpty()) return Empty
            if (categories.any { it.isGroup && it.children.size > 0 && ResourceBucket.of(it) == ResourceBucket.Attribute }) return TagWall
            if (categories.any { it.id.lowercase().startsWith("search") }) return HotSearch
            if (categories.any { it.children.size > 30 }) return Index
            if (categories.any { it.children.isNotEmpty() }) return Directory
            return Flat
        }
    }
}

/// 厂商 / 精选集频道的一块磁贴。
internal data class ResourceChannelTile(val title: String, val siteCount: Int, val detail: String)

/// 聚合索引的一项：词 + 多少个站有它。
internal data class ResourceTaxonomyItem(val title: String, val siteCount: Int)

/// 全站聚合的筛选面。
internal data class ResourceAggregateTaxonomy(
    val level1: List<ResourceTaxonomyItem> = emptyList(),
    val level2: List<ResourceTaxonomyItem> = emptyList(),
    val tags: List<ResourceTaxonomyItem> = emptyList(),
    val persons: List<ResourceTaxonomyItem> = emptyList(),
    val studios: List<ResourceTaxonomyItem> = emptyList(),
    val regions: List<ResourceTaxonomyItem> = emptyList(),
) {
    val isEmpty: Boolean
        get() = level1.isEmpty() && level2.isEmpty() && tags.isEmpty() && persons.isEmpty() &&
            studios.isEmpty() && regions.isEmpty()

    val allItems: List<ResourceTaxonomyItem>
        get() {
            val seen = mutableSetOf<String>()
            return (level1 + level2 + tags + persons + studios + regions).filter { seen.add(it.title) }
        }

    /// 与某个词相关的聚合项：关键词频道用它提示「站里还有这些分类 / 标签」。
    fun related(term: String): List<ResourceTaxonomyItem> {
        val key = term.trim()
        if (key.isEmpty()) return emptyList()
        val keys = ResourceTaxonomyTools.matchKeys(key)
        val seen = mutableSetOf<String>()
        val result = mutableListOf<ResourceTaxonomyItem>()
        (level1 + level2 + tags + persons + studios).forEach { item ->
            val normalized = ResourceTaxonomyTools.normalizedTag(item.title)
            val hit = item.title.contains(key, ignoreCase = true) || keys.any { normalized.contains(it) }
            if (hit && seen.add(item.title)) result += item
        }
        return result.take(12)
    }
}

/// 人物索引的一位。
internal data class ResourcePersonEntry(
    val name: String,
    val siteCount: Int,
    val sourceIds: Set<String>,
) {
    val initial: String get() = ResourceTaxonomyTools.initial(name)
}

/// 分类 / 标签的归一与聚合工具。
internal object ResourceTaxonomyTools {

    private val synonyms = mapOf(
        "cos" to "Cosplay",
        "cosplay" to "Cosplay",
        "角色扮演" to "Cosplay",
        "制服诱惑" to "制服",
        "中字" to "中文字幕",
        "字幕" to "中文字幕",
        "无码流出" to "无码流出",
        "無碼流出" to "无码流出",
        "无修正" to "无码",
        "無修正" to "无码",
        "4k超清" to "4K",
        "写真集" to "写真",
        "精选合集" to "合集",
        "合辑" to "合集",
        "素人系列" to "素人",
        "福利" to "福利姬",
        "flj" to "福利姬",
        "网黄" to "福利姬",
        "偷拍" to "探花",
        "国产偷拍" to "探花",
        "大赛" to "每日大赛",
        "每日大賽" to "每日大赛",
        "吃瓜爆料" to "今日吃瓜",
        "黑料" to "今日吃瓜",
        "爆料" to "今日吃瓜",
    )

    private val traditionalMap = mapOf(
        '無' to '无', '碼' to '码', '誘' to '诱', '絲' to '丝', '襪' to '袜', '聖' to '圣',
        '製' to '制', '廠' to '厂', '髮' to '发', '臺' to '台', '灣' to '湾', '國' to '国',
        '產' to '产', '亞' to '亚', '線' to '线', '點' to '点', '級' to '级',
        '選' to '选', '專' to '专', '題' to '题', '熱' to '热', '門' to '门', '標' to '标',
        '籤' to '签', '錄' to '录', '歸' to '归', '檔' to '档', '圖' to '图', '書' to '书',
        '動' to '动', '畫' to '画', '劇' to '剧', '綜' to '综', '藝' to '艺', '紀' to '纪',
    )

    private val channelAliases = mapOf(
        "福利姬" to listOf("福利", "网黄", "外围"),
        "探花" to listOf("偷拍", "自拍", "真实自拍"),
        "每日大赛" to listOf("大赛", "挑战", "比赛"),
        "今日吃瓜" to listOf("吃瓜", "爆料", "黑料"),
        "明星AI" to listOf("明星", "AI换脸", "AI"),
    )

    private val genericWords = setOf(
        "全部", "热门", "最新", "更多", "厂商", "片商", "工作室",
        "全部厂商", "热门厂商", "厂商列表", "首页", "推荐", "排行", "分类", "标签",
    )

    private val regionWords = listOf("日本", "国产", "國產", "欧美", "歐美", "韩国", "韓國",
        "台湾", "台灣", "香港", "大陆", "大陸", "港台")
    private val regionAliases = mapOf(
        "國產" to "国产", "歐美" to "欧美", "韓國" to "韩国", "台灣" to "台湾",
        "大陸" to "大陆",
    )

    fun toSimplified(text: String): String = buildString {
        text.forEach { append(traditionalMap[it] ?: it) }
    }

    fun normalizedTag(raw: String): String {
        var text = raw.trim()
        text = toSimplified(text).replace(" ", "").replace("　", "")
        val key = text.lowercase()
        return synonyms[key] ?: synonyms[text] ?: text
    }

    fun matchKeys(keyword: String): List<String> {
        val key = normalizedTag(keyword)
        val keys = mutableListOf(key)
        channelAliases[key].orEmpty().forEach { alias ->
            val normalized = normalizedTag(alias)
            if (normalized.isNotEmpty() && normalized !in keys) keys += normalized
        }
        return keys
    }

    fun initial(name: String): String {
        val first = name.trim().firstOrNull() ?: return "#"
        if (first.isLetter() && first.code < 0x2E80) return first.uppercaseChar().toString()
        val initials = Pinyin.initials(name)
        return initials.firstOrNull()?.uppercaseChar()?.toString() ?: "#"
    }

    fun flatten(list: List<CatalogCategory>): List<CatalogCategory> =
        list.flatMap { listOf(it) + flatten(it.children) }

    fun isStudio(node: CatalogCategory): Boolean {
        val id = node.id.lowercase()
        if (id.startsWith("studio") || id.startsWith("maker")) return true
        val words = listOf("厂商", "廠商", "片商", "工作室", "制作商", "製作商", "出品方")
        return words.any { node.title.contains(it) }
    }

    fun isGenericStudio(title: String): Boolean = normalizedTag(title) in genericWords

    fun isPickCategory(node: CatalogCategory): Boolean {
        val key = normalizedTag(node.title)
        val words = listOf("精选", "专题", "合集", "片单", "专栏")
        return words.any { key.contains(it) } && key !in setOf("全部", "首页", "推荐", "最新")
    }

    fun isTagNode(node: CatalogCategory): Boolean =
        ResourceBucket.of(node) == ResourceBucket.Attribute

    // MARK: 分类树聚合

    fun aggregate(tree: Map<String, List<CatalogCategory>>): ResourceAggregateTaxonomy {
        val level1 = linkedMapOf<String, MutableSet<String>>()
        val level2 = linkedMapOf<String, MutableSet<String>>()
        val studios = linkedMapOf<String, MutableSet<String>>()
        val regions = linkedMapOf<String, MutableSet<String>>()

        fun add(map: MutableMap<String, MutableSet<String>>, title: String, site: String) {
            val key = normalizedTag(title)
            if (key.length <= 1 || key in genericWords) return
            map.getOrPut(key) { mutableSetOf() }.add(site)
        }

        tree.forEach { (siteId, list) ->
            list.filter { ResourceBucket.of(it) != ResourceBucket.Nav }.forEach { node ->
                add(level1, node.title, siteId)
                node.children.filter { ResourceBucket.of(it) != ResourceBucket.Nav }.forEach { child ->
                    add(level2, child.title, siteId)
                }
                if (isStudio(node)) {
                    val children = node.children
                    if (children.isEmpty()) {
                        if (!isGenericStudio(node.title)) add(studios, node.title, siteId)
                    } else {
                        children.filterNot { isGenericStudio(it.title) }.forEach { add(studios, it.title, siteId) }
                    }
                }
            }
            flatten(list).forEach { node ->
                regionWords.forEach { word ->
                    if (node.title.contains(word)) {
                        val normalized = regionAliases[word] ?: word
                        regions.getOrPut(normalized) { mutableSetOf() }.add(siteId)
                    }
                }
            }
        }

        return ResourceAggregateTaxonomy(
            level1 = sortedItems(level1),
            level2 = sortedItems(level2),
            tags = tagStats(tree).take(40),
            persons = personEntries(tree).take(40).map { ResourceTaxonomyItem(it.name, it.siteCount) },
            studios = sortedItems(studios),
            regions = sortedItems(regions),
        )
    }

    private fun sortedItems(map: Map<String, Set<String>>): List<ResourceTaxonomyItem> =
        map.map { (title, sites) -> ResourceTaxonomyItem(title, sites.size) }
            .sortedWith(compareByDescending<ResourceTaxonomyItem> { it.siteCount }.thenBy { it.title })
            .take(40)

    fun tagStats(tree: Map<String, List<CatalogCategory>>): List<ResourceTaxonomyItem> {
        val sites = linkedMapOf<String, MutableSet<String>>()
        tree.forEach { (siteId, list) ->
            flatten(list).forEach { node ->
                if (!isTagNode(node)) return@forEach
                val key = normalizedTag(node.title)
                if (key.isNotEmpty()) sites.getOrPut(key) { mutableSetOf() }.add(siteId)
            }
        }
        return sites.map { (title, ids) -> ResourceTaxonomyItem(title, ids.size) }
            .sortedWith(compareByDescending<ResourceTaxonomyItem> { it.siteCount }.thenBy { it.title })
    }

    fun personEntries(tree: Map<String, List<CatalogCategory>>): List<ResourcePersonEntry> {
        val map = linkedMapOf<String, MutableSet<String>>()
        tree.forEach { (siteId, list) ->
            flatten(list).filter { ResourceBucket.of(it) == ResourceBucket.Person }.forEach { node ->
                node.children.forEach { child ->
                    val name = normalizedTag(child.title)
                    if (name.length > 1) map.getOrPut(name) { mutableSetOf() }.add(siteId)
                }
            }
        }
        return map.map { (name, ids) -> ResourcePersonEntry(name, ids.size, ids) }
            .sortedWith(compareByDescending<ResourcePersonEntry> { it.siteCount }.thenBy { it.name })
    }

    fun studioTiles(tree: Map<String, List<CatalogCategory>>): List<ResourceChannelTile> {
        val sites = linkedMapOf<String, MutableSet<String>>()
        tree.forEach { (siteId, list) ->
            flatten(list).filter { isStudio(it) }.forEach { node ->
                val children = node.children
                if (children.isEmpty()) {
                    if (!isGenericStudio(node.title)) sites.getOrPut(node.title) { mutableSetOf() }.add(siteId)
                } else {
                    children.filterNot { isGenericStudio(it.title) }.forEach { child ->
                        sites.getOrPut(child.title) { mutableSetOf() }.add(siteId)
                    }
                }
            }
        }
        return sites.map { (title, ids) -> ResourceChannelTile(title, ids.size, "${ids.size} 个站有收录") }
            .sortedWith(compareByDescending<ResourceChannelTile> { it.siteCount }.thenBy { it.title })
    }

    fun pickTiles(tree: Map<String, List<CatalogCategory>>): List<ResourceChannelTile> {
        data class Stat(val sites: MutableSet<String> = mutableSetOf(), var children: Int = 0)
        val stats = linkedMapOf<String, Stat>()
        tree.forEach { (siteId, list) ->
            flatten(list).filter { isPickCategory(it) }.forEach { node ->
                val stat = stats.getOrPut(node.title) { Stat() }
                stat.sites.add(siteId)
                if (node.children.size > stat.children) stat.children = node.children.size
            }
        }
        return stats.map { (title, stat) ->
            ResourceChannelTile(title, stat.sites.size, "${stat.sites.size} 个站 · ${stat.children} 个子分类")
        }.sortedWith(compareByDescending<ResourceChannelTile> { it.siteCount }.thenBy { it.title })
    }

    /// 分类命中：同名 / 相关的分类排前面，取前两条分类的这一页。
    fun matchCategories(categories: List<CatalogCategory>, term: String): List<CatalogCategory> {
        val keys = matchKeys(term)
        return flatten(categories)
            .filter { node -> keys.any { normalizedTag(node.title).contains(it) } }
            .sortedWith(
                compareByDescending<CatalogCategory> { keys.contains(normalizedTag(it.title)) }
                    .thenByDescending { it.children.size },
            )
            .take(2)
    }

    fun merged(entries: List<ResourceEntry>): List<ResourceEntry> {
        val seen = mutableSetOf<String>()
        return entries
            .filter { seen.add(CinemaKey.of(it.item.title)) }
            .sortedByDescending { it.item.publishedAtMs ?: 0L }
    }
}

/// 站点的展示分组：Android 只落地苹果 CMS 与三种网页源。
internal fun resourceSiteGroup(kind: String): String = when (kind) {
    "maccms", "" -> "苹果 CMS"
    "fofo" -> "FoFo"
    "ikanpp", "9fa9fa" -> "iKanPP"
    "iyf" -> "爱壹帆"
    else -> kind.ifBlank { "其它" }
}

/// 本机偏好：栏目条、内容范围、上次选的站点。
internal class ResourcePrefs(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("luma.resource", Context.MODE_PRIVATE)

    val customPrefix = "kw:"
    val explorePrefix = "ex:"

    fun savedChannelKeys(): List<String> {
        val raw = prefs.getString("channels", "") ?: ""
        val parts = raw.split("|").map { it.trim() }.filter { key ->
            ResourceChannel.of(key) != null ||
                (key.startsWith(customPrefix) && key.length > customPrefix.length) ||
                (key.startsWith(explorePrefix) && key.length > explorePrefix.length)
        }
        return parts.ifEmpty { defaultChannelKeys() }
    }

    fun defaultChannelKeys(): List<String> = ResourceChannel.entries.map { it.key }

    fun saveChannels(keys: List<String>) {
        prefs.edit().putString("channels", keys.joinToString("|")).apply()
    }

    var kind: String
        get() = prefs.getString("kind", ResourceKindFilter.All.label) ?: ResourceKindFilter.All.label
        set(value) = prefs.edit().putString("kind", value).apply()

    var selectedSourceID: String
        get() = prefs.getString("selectedSource", "") ?: ""
        set(value) = prefs.edit().putString("selectedSource", value).apply()
}