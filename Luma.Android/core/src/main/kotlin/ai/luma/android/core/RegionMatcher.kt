package ai.luma.android.core

import java.util.Locale

/// 地区归一与匹配。
///
/// 源站给的是自由文本：`中国大陆` / `大陆` / `内地`、`美国 / 日本`、`法国,比利时`、
/// `韩国 \/ 日本`、`United States of America`。这里只做两件事：
/// 1. 把一条条目的地区原文拆成规范地区集合（`tags`）；
/// 2. 判断某个条目是否属于用户选中的地区（`matches`）。
///
/// 集合词（`欧美` / `日韩` / `港台`）按成员展开——源站把地区做成粗标签，
/// 选「美国」时「欧美」条目应当命中；`海外` 不展开，它在条目级没有确定含义。
object RegionMatcher {

    const val ALL = "全部"

    /// 界面上地区的固定顺序。`海外` / `日韩` / `港台` 不作为独立选项出现；
    /// 「其他 / 其它」也不作为选项——它没有确定含义，做兜底桶只会让用户选中一个
    /// 什么都可能有的列表，条目级的「其他」一律按无地区处理。
    val canonicalOrder: List<String> = listOf(
        "大陆", "香港", "台湾", "日本", "韩国", "欧美", "美国", "英国",
        "法国", "德国", "意大利", "西班牙", "泰国", "印度", "俄罗斯",
        "加拿大", "澳大利亚", "新加坡",
    )

    /// 集合词展开。`海外` 明确为空：不能拿它做条目级严格匹配。
    private val groupMembers: Map<String, List<String>> = mapOf(
        "欧美" to listOf(
            "美国", "英国", "法国", "德国", "意大利", "西班牙", "葡萄牙", "荷兰",
            "比利时", "瑞士", "奥地利", "瑞典", "挪威", "丹麦", "芬兰", "波兰",
            "爱尔兰", "希腊", "加拿大", "澳大利亚", "新西兰",
        ),
        "日韩" to listOf("日本", "韩国"),
        "港台" to listOf("香港", "台湾"),
        "海外" to emptyList(),
    )

    /// 别名表。键是「繁转简 + 小写 + 去标点空格」后的串。
    private val aliases: Map<String, String> = buildMap {
        listOf("中国大陆", "大陆", "内地", "国产", "国产剧", "大陆剧", "中国").forEach { put(it, "大陆") }
        listOf("中国香港", "香港", "港剧", "港片", "香港剧").forEach { put(it, "香港") }
        listOf("中国台湾", "台湾", "台剧", "台片", "台湾剧").forEach { put(it, "台湾") }
        listOf("韩国", "南韩", "韩剧", "韩国剧", "韩影", "韩片").forEach { put(it, "韩国") }
        listOf("日本", "日剧", "日本剧", "日影", "日片", "日漫").forEach { put(it, "日本") }
        listOf("美国", "美剧", "美国剧", "美影", "美片", "好莱坞").forEach { put(it, "美国") }
        listOf("英国", "英剧").forEach { put(it, "英国") }
        listOf("法国", "法剧").forEach { put(it, "法国") }
        listOf("德国", "德剧").forEach { put(it, "德国") }
        listOf("意大利", "意剧").forEach { put(it, "意大利") }
        listOf("西班牙", "西剧").forEach { put(it, "西班牙") }
        listOf("泰国", "泰剧", "泰片").forEach { put(it, "泰国") }
        listOf("印度", "印剧", "宝莱坞").forEach { put(it, "印度") }
        listOf("俄罗斯", "俄剧", "俄片").forEach { put(it, "俄罗斯") }
        listOf("加拿大", "加剧").forEach { put(it, "加拿大") }
        listOf("澳大利亚", "澳洲", "澳剧").forEach { put(it, "澳大利亚") }
        listOf("新加坡", "新剧", "新片").forEach { put(it, "新加坡") }
        // 「其他 / 其它」刻意不进词表：它没有确定含义，认出来只会变成一个万能兜底桶。

        // iKanPP 会混英文值：`United States of America`。
        put("unitedstates", "美国")
        put("unitedstatesofamerica", "美国")
        put("usa", "美国")
        put("us", "美国")
        put("america", "美国")
        put("uk", "英国")
        put("unitedkingdom", "英国")
        put("england", "英国")
        put("britain", "英国")
        put("japan", "日本")
        put("southkorea", "韩国")
        put("korea", "韩国")
        put("china", "大陆")
        put("mainlandchina", "大陆")
        put("hongkong", "香港")
        put("taiwan", "台湾")
        put("thailand", "泰国")
        put("india", "印度")
        put("russia", "俄罗斯")
        put("france", "法国")
        put("germany", "德国")
        put("italy", "意大利")
        put("spain", "西班牙")
        put("canada", "加拿大")
        put("australia", "澳大利亚")
        put("singapore", "新加坡")
    }

    private val separators = charArrayOf('/', '／', ',', '，', '、', '|', '\\', ';', '；', '\n', '\t', ' ')

    /// 一条条目的地区原文 → 规范地区集合。认不出来的值直接丢弃。
    fun tags(raw: String?): Set<String> {
        val text = unescape(raw)
        if (text.isEmpty()) return emptySet()
        // 整体先试一次：英文长值（`United States of America`）里带空格，不能先拆。
        canonical(text)?.let { return expand(it) }
        val result = LinkedHashSet<String>()
        for (part in text.split(*separators)) {
            val value = canonical(part) ?: continue
            result += expand(value)
        }
        return result
    }

    /// 用户选中的地区 → 可命中的地区集合。`全部` 与无法识别的值返回空集，由调用方处置。
    fun target(selected: String): Set<String> {
        if (selected.isBlank() || selected == ALL) return emptySet()
        val key = canonical(selected) ?: selected.trim()
        return expand(key)
    }

    /// 严格匹配：条目地区集合与目标集合有交集才算命中；地区为空的条目不显示。
    fun matches(area: String?, selected: String): Boolean {
        if (selected.isBlank() || selected == ALL) return true
        val wanted = target(selected)
        if (wanted.isEmpty()) return false
        return tags(area).any { it in wanted }
    }

    /// 把一批地区原文归并成界面可用的选项：只保留规范词，按 `canonicalOrder` 排序。
    fun options(rawAreas: Iterable<String>): List<String> {
        val seen = rawAreas.flatMap { tags(it) }.toSet()
        return canonicalOrder.filter { it in seen }
    }

    /// 分类节点标题里的地区词（包含式，不是整词）。
    ///
    /// 源站的地区节点长这样：`国产剧` / `韩剧` / `美国剧` / `日韩综艺` / `港台动漫`。
    /// 用整词归一认不出来，必须按「标题里出现了哪个地区词」扫，集合词再展开成成员。
    fun tagsIn(text: String): Set<String> {
        val title = ChineseNames.toSimplified(text)
        if (title.isEmpty()) return emptySet()
        val result = LinkedHashSet<String>()
        if (title.contains("日韩")) result += listOf("日本", "韩国")
        if (title.contains("港台")) result += listOf("香港", "台湾")
        if (title.contains("欧美")) result += groupMembers["欧美"].orEmpty()
        for ((alias, region) in titleAliases) {
            if (title.contains(alias)) result += region
        }
        return result
    }

    /// 节点标题用的中文地区词。长词在前，避免短词先命中造成歧义。
    private val titleAliases: List<Pair<String, String>> = listOf(
        "中国大陆" to "大陆", "大陆" to "大陆", "内地" to "大陆", "国产" to "大陆",
        "中国香港" to "香港", "香港" to "香港", "港剧" to "香港", "港片" to "香港",
        "中国台湾" to "台湾", "台湾" to "台湾", "台剧" to "台湾", "台片" to "台湾",
        "韩国" to "韩国", "韩剧" to "韩国", "南韩" to "韩国",
        "日本" to "日本", "日剧" to "日本", "日影" to "日本",
        "美国" to "美国", "美剧" to "美国", "好莱坞" to "美国",
        "英国" to "英国", "英剧" to "英国",
        "法国" to "法国", "德国" to "德国", "意大利" to "意大利", "西班牙" to "西班牙",
        "泰国" to "泰国", "印度" to "印度", "俄罗斯" to "俄罗斯",
        "加拿大" to "加拿大", "澳大利亚" to "澳大利亚", "澳洲" to "澳大利亚",
        "新加坡" to "新加坡",
    ).sortedByDescending { it.first.length }

    /// 把规范地区映射成站点筛选值。
    ///
    /// 站点只提供粗粒度值（爱看片片 / Kubb 都只有 9 个：大陆 / 香港 / 台湾 / 日本 /
    /// 韩国 / 欧美 / 英国 / 泰国 / 其它）时向上归并：选「美国」发 `欧美`，回来后再用
    /// 条目的 `area` 字段剔掉英国、法国。没有对应值就返回 `null`，调用方别发参数。
    fun siteValue(selected: String, supported: Collection<String>): String? {
        val key = canonical(selected) ?: selected.trim()
        if (key in supported) return key
        for (candidate in supported) {
            val members = groupMembers[candidate] ?: continue
            if (key in members) return candidate
        }
        return null
    }

    private fun expand(key: String): Set<String> {
        groupMembers[key]?.let { return it.toSet() }
        return setOf(key)
    }

    /// JSON 里的 `\/` 先还原成 `/`，否则转义斜杠会把「韩国 \/ 日本」当成一个值。
    private fun unescape(raw: String?): String = raw
        ?.replace("\\/", "/")
        ?.replace("\\\\", "\\")
        ?.trim()
        .orEmpty()

    private fun canonical(raw: String): String? {
        val simplified = ChineseNames.toSimplified(raw).trim()
        if (simplified.isEmpty()) return null
        val compact = buildString(simplified.length) {
            for (c in simplified.lowercase(Locale.ROOT)) {
                if (c.isLetterOrDigit()) append(c)
            }
        }
        if (compact.isEmpty()) return null
        aliases[compact]?.let { return it }
        // 集合词（日韩 / 港台 / 欧美 / 海外）本身也是合法的「源站值」，
        // 不认出来的话 tags("日韩") 会是空集，选韩国就永远不命中。
        groupMembers.keys.firstOrNull { it.lowercase(Locale.ROOT) == compact }?.let { return it }
        return canonicalOrder.firstOrNull { it.lowercase(Locale.ROOT) == compact }
    }
}