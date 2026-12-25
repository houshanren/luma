package ai.luma.android.core

/// 节目单与频道的匹配（对齐 iOS `TVEPGMatching`）。
///
/// 手机端展示的是中文台名（`CCTV1` → 「央视一套（综合）」），XMLTV 常写成
/// 「CCTV-1 综合」「CCTV1」，直接比字符串永远对不上。这里先把双方折成
/// 「CCTV 台号」再比，最后才退回保守的包含匹配，并拦掉「CCTV1 香港」「CCTV5+」
/// 这类只是前缀相同的另一个频道。
object TVEPGMatching {

    /// 频道 id / tvg-id 的归一键：去 `@` 语言标注、去 iptv-org 两位国家后缀、只留字母数字。
    fun key(raw: String): String {
        var base = raw.substringBefore('@')
        val dot = base.lastIndexOf('.')
        if (dot in 0 until base.lastIndex) {
            val suffix = base.substring(dot + 1)
            if (suffix.length == 2 && suffix.all { it.isLetter() }) base = base.substring(0, dot)
        }
        return buildString { for (c in base) if (c.isLetterOrDigit()) append(c.lowercaseChar()) }
    }

    /// 台名归一：去括号说明、空白、连接符、画质后缀与「XX电视台 / XX频道」这类机构后缀。
    /// 地市台的节目单几乎都写成全称（`长沙电视台新闻综合频道`），而 M3U 里是简称（`长沙新闻综合`），
    /// 不把机构后缀去掉就永远对不上，这也是「地市台大量暂无节目单」的主因。
    fun nameKey(raw: String): String {
        // 繁体台名与简体台名先折成同一套写法：`鳳凰衛視` 与 `凤凰卫视` 是同一台。
        var value = ChineseNames.toSimplified(raw).lowercase()
        value = value.replace(Regex("[（(][^）)]*[）)]"), "")
        // 先去掉长后缀再去掉短后缀，否则「广播电视台」会被拆成「广播」+ 残留。
        for (token in listOf("广播电视台", "广播电台", "电视台", "电视", "频道", "广播", "有线", "数字")) {
            value = value.replace(token, "")
        }
        // 「长沙市新闻综合」→「长沙新闻综合」：只处理开头的市名，避免把「都市」「城市」削掉。
        value = Regex("^(.{2,6}?)市").replace(value) { it.groupValues[1] }
        for (token in listOf(" ", "-", "_", "　", "·", "高清", "超清", "标清", "hd", "sd")) {
            value = value.replace(token, "")
        }
        return ChineseNames.canonical(value)
    }

    /// `short` 是 `long` 的前缀，且后面紧跟中文（`CCTV1` → `CCTV1综合`）。
    /// `CCTV4` 与 `CCTV4K`、`CCTV5` 与 `CCTV5PLUS` 是不同频道。
    fun isSafePrefix(short: String, long: String): Boolean {
        if (long.length <= short.length || !long.startsWith(short)) return false
        return !long[short.length].isAscii()
    }

    private fun Char.isAscii(): Boolean = code < 0x80

    /// 明显是另一个频道的后缀：地区版 / 付费频道 / 独立子台。
    private val separateMarkers = listOf(
        "香港", "澳门", "美洲", "欧洲", "非洲", "亚洲",
        "plus", "4k", "8k", "uhd",
        "高尔夫", "网球", "风云", "怀旧", "戏曲", "女性", "时装",
        "购物", "证券", "中学生", "发现之旅", "老故事", "新科动漫",
        "资讯", "中文台", "剧场", "测试",
    )

    fun isSeparateVariant(display: String, channelName: String): Boolean {
        val displayKey = key(display)
        val baseKey = key(channelName)
        if (displayKey.length <= baseKey.length || !displayKey.startsWith(baseKey)) return false
        val extra = displayKey.substring(baseKey.length)
        return separateMarkers.any { extra.contains(it) }
    }

    /// 一个台名的别名集合：归一全名 + `cctv{台号}[plus]`。
    fun aliasKeys(raw: String): Set<String> = buildSet {
        val normalized = nameKey(raw)
        if (normalized.isNotEmpty()) add(normalized)
        val plus = raw.uppercase().contains("PLUS") || raw.contains("+")
        // CCTV5PLUS 这种写法走不到 cctvNumber（K/P 会被排除），单独补一次台号。
        val number = cctvNumber(raw)
            ?: if (plus) {
                Regex("CCTV[-_－]?(\\d{1,2})", RegexOption.IGNORE_CASE)
                    .find(raw.replace(" ", ""))?.groupValues?.get(1)?.toIntOrNull()
            } else {
                null
            }
        number?.let { add("cctv$it" + if (plus) "plus" else "") }
    }

    /// 从各种写法解析 CCTV 台号：CCTV-1 / CCTV1 / 央视一套 / 中央八台。
    fun cctvNumber(raw: String): Int? {
        // 「CCTV 6 50 FPS」里的 50 是帧率不是台号：不去掉会被解析成 CCTV65。
        val value = raw.uppercase().replace(Regex("\\d{2,3}\\s*FPS"), "").replace(" ", "")
        // 后面紧跟 K / P 的不是台号：CCTV4K 是 4K 频道，CCTV5PLUS 是 5+，都不能并进母台。
        Regex("CCTV[-_－]?(\\d{1,2})(?![0-9KP])").find(value)?.let { match ->
            match.groupValues[1].toIntOrNull()?.let { return it }
        }
        for (prefix in listOf("央视", "中央")) {
            val at = value.indexOf(prefix)
            if (at < 0) continue
            val digits = mutableListOf<Int>()
            for (c in value.substring(at + prefix.length)) {
                when {
                    c.isDigit() -> digits += c - '0'
                    chineseDigits.containsKey(c) -> digits += chineseDigits.getValue(c)
                    else -> break
                }
            }
            val first = digits.firstOrNull() ?: continue
            if (first == 10) return 10 + (digits.getOrNull(1) ?: 0)
            if (digits.size > 1 && first < 10) return first * 10 + digits[1]
            return first
        }
        return null
    }

    private val chineseDigits = mapOf(
        '零' to 0, '一' to 1, '二' to 2, '三' to 3, '四' to 4, '五' to 5,
        '六' to 6, '七' to 7, '八' to 8, '九' to 9, '十' to 10,
    )

    fun similar(lhs: String, rhs: String): Boolean =
        similarKeys(nameKey(lhs), nameKey(rhs))

    internal fun similarKeys(left: String, right: String): Boolean {
        if (left.length < 2 || right.length < 2) return false
        return left.contains(right) || right.contains(left)
    }

    /// 频道在节目单里对应的所有 channel id，按可信度排序。
    /// 规则实现在 `EPGIndex`：台名只归一一次，之后每行都是查表。
    fun channelIDs(channelID: String?, channelName: String, data: EPGData): List<String> =
        data.index.channelIDs(channelID, channelName)

    /// 频道对应的节目，同一档在多份节目单里重复时按「开始时间 + 时长」去重。
    fun programs(channelID: String?, channelName: String, data: EPGData): List<EPGProgram> =
        data.index.programsFor(channelID, channelName)

    fun dedupe(programs: List<EPGProgram>): List<EPGProgram> {
        val seen = HashSet<String>()
        val result = ArrayList<EPGProgram>(programs.size)
        for (program in programs.sortedBy { it.startMs }) {
            val key = "${program.startMs / 1000}-${program.endMs - program.startMs}"
            if (!seen.add(key)) continue
            val last = result.lastOrNull()
            if (last != null && program.startMs - last.startMs < 120_000 &&
                program.endMs - program.startMs >= (last.endMs - last.startMs) / 2
            ) continue
            result += program
        }
        return result
    }
}

/// 节目单索引：频道面板一打开要同时给十几行算「正在播什么」，
/// 原来每个台都要扫一遍全量节目、再逐条正则归一，盒子上一屏就要几百毫秒。
/// 这里把节目按频道分组、台名一次归一，之后每行都是查表。
class EPGIndex(
    programs: List<EPGProgram>,
    private val channelNames: Map<String, List<String>>,
) {

    /// 一个节目单里的台名条目：归一后的写法、打分、原始台名都备好，查的时候不再跑正则。
    private class Entry(
        val id: String,
        val display: String,
        val nameKey: String,
        val keyLen: Int,
        val score: Int,
    )

    /// channelID → 这一台的节目；只记真有排期的 id，省掉「这个 id 有没有节目」的全表扫描。
    private val byChannel: Map<String, List<EPGProgram>> = programs.groupBy { it.channelID }
    private val idsWithPrograms: Set<String> = byChannel.keys

    /// 归一化 channel id → 原始 id。
    private val idsByKey: Map<String, List<String>> =
        channelNames.keys.groupBy { TVEPGMatching.key(it) }

    private val entries: List<Entry> = channelNames.flatMap { (id, names) ->
        names.map { display ->
            val key = TVEPGMatching.key(display)
            val bare = if (TVEPGMatching.cctvNumber(display)?.let { number -> "cctv$number" } == key) 1000 else 0
            Entry(id, display, TVEPGMatching.nameKey(display), key.length, bare + key.length)
        }
    }

    /// 归一化台名 → 原始 id。
    private val idsByName: Map<String, List<String>> = buildMap<String, MutableList<String>> {
        this@EPGIndex.entries.forEach { entry ->
            val list = getOrPut(entry.nameKey) { mutableListOf() }
            if (entry.id !in list) list += entry.id
        }
    }

    /// 别名（归一全名 / cctv5 / cctv5plus）→ 可能命中的台。
    private val byAlias: Map<String, List<Entry>> = buildMap<String, MutableList<Entry>> {
        this@EPGIndex.entries.forEach { entry ->
            TVEPGMatching.aliasKeys(entry.display).forEach { alias ->
                getOrPut(alias) { mutableListOf() } += entry
            }
        }
    }

    private val idCache = java.util.concurrent.ConcurrentHashMap<String, List<String>>()
    private val programCache = java.util.concurrent.ConcurrentHashMap<String, List<EPGProgram>>()

    fun channelIDs(channelID: String?, channelName: String): List<String> =
        idCache.getOrPut(cacheKey(channelID, channelName)) { match(channelID, channelName) }

    fun programsFor(channelID: String?, channelName: String): List<EPGProgram> {
        val key = cacheKey(channelID, channelName)
        programCache[key]?.let { return it }
        val ids = channelIDs(channelID, channelName)
        val merged = if (ids.isEmpty()) {
            emptyList()
        } else if (ids.size == 1) {
            // 只命中一个 channel id（绝大多数台）：解析 / 合并时已经按开始时间排好序，
            // 直接交出去。以前每次都再 sortedBy + 去重一遍，330 个台就多花一秒多，
            // 节目导航首屏一直卡在这一步。
            byChannel[ids[0]].orEmpty()
        } else {
            TVEPGMatching.dedupe(ids.flatMap { byChannel[it].orEmpty() })
        }
        programCache[key] = merged
        return merged
    }

    private fun cacheKey(channelID: String?, channelName: String): String =
        channelID.orEmpty() + '\u0001' + channelName

    private fun match(channelID: String?, channelName: String): List<String> {
        val ids = mutableListOf<String>()
        fun add(id: String) {
            if (id in ids) return
            // 只有排期里真有节目的频道才值得记。
            if (id !in idsWithPrograms) return
            ids += id
        }

        // 1. tvg-id 本身就是 XMLTV 的 channel id。
        if (!channelID.isNullOrEmpty()) {
            idsByKey[TVEPGMatching.key(channelID)]?.forEach { add(it) }
            add(channelID)
        }

        // 2. 台名精确同名。
        idsByName[TVEPGMatching.nameKey(channelName)]?.forEach { add(it) }

        // 3. 折成 CCTV 台号再比，带打分：纯台号条目（CCTV1）让位给完整排期（CCTV-1 综合）。
        val aliases = buildSet {
            addAll(TVEPGMatching.aliasKeys(channelName))
            if (!channelID.isNullOrEmpty()) addAll(TVEPGMatching.aliasKeys(channelID))
        }
        if (aliases.isNotEmpty()) {
            val best = LinkedHashMap<String, Int>()
            aliases.forEach { alias ->
                byAlias[alias]?.forEach { entry ->
                    if (TVEPGMatching.isSeparateVariant(entry.display, channelName)) return@forEach
                    val current = best[entry.id]
                    if (current == null || entry.score < current) best[entry.id] = entry.score
                }
            }
            best.entries.sortedBy { it.value }.forEach { (id, _) -> add(id) }
        }

        // 4. 兜底：台名互相包含，且只在上面全没命中时用；多个候选时宁可不要。
        if (ids.isEmpty()) {
            val name = TVEPGMatching.nameKey(channelName)
            val matched = LinkedHashMap<String, Int>()
            entries.forEach { entry ->
                if (!TVEPGMatching.similarKeys(entry.nameKey, name)) return@forEach
                if (TVEPGMatching.isSeparateVariant(entry.display, channelName)) return@forEach
                val current = matched[entry.id]
                if (current == null || entry.keyLen < current) matched[entry.id] = entry.keyLen
            }
            val sorted = matched.entries.sortedBy { it.value }
            val best = sorted.firstOrNull()
            if (best != null && (sorted.size == 1 || sorted[1].value > best.value)) add(best.key)
        }
        return ids
    }
}