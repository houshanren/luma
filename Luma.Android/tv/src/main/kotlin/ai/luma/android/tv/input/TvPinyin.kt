package ai.luma.android.tv.input

/// 汉字 → 拼音首字母 / 全拼：`流浪地球` → `lldq` / `liulangdiqiu`。
///
/// 用系统自带的 ICU 音译（API 24+，不引第三方拼音库），但**按单字音译**：
/// 整句音译对多音字只给一个读音，ICU 认为「长」读 zhang，`长安十二时辰` 就变成 `zasesc`，
/// 用户打 `casesc` 永远搜不到。这里给常见多音字补上第二读音，每条片名最多生成 8 组变体参与匹配。
/// 结果都带缓存：片名、频道名会被反复匹配，别每敲一个字母都重跑一遍音译。
internal object TvPinyin {

    private val transliterator: android.icu.text.Transliterator? by lazy {
        runCatching { android.icu.text.Transliterator.getInstance("Han-Latin") }.getOrNull()
    }

    /// 单条片名的拼音变体上限：够覆盖两三个多音字，再多只是徒增匹配噪音与耗时。
    private const val MAX_VARIANTS = 8

    /// 片名里最常见的多音字：第一个是 ICU 的常用读音，后面补备选读音。
    private val polyphones: Map<Char, List<String>> = mapOf(
        '长' to listOf("chang", "zhang"),
        '重' to listOf("chong", "zhong"),
        '行' to listOf("xing", "hang"),
        '乐' to listOf("le", "yue"),
        '还' to listOf("hai", "huan"),
        '调' to listOf("diao", "tiao"),
        '藏' to listOf("cang", "zang"),
        '曾' to listOf("ceng", "zeng"),
        '解' to listOf("jie", "xie"),
        '单' to listOf("dan", "shan"),
        '石' to listOf("shi", "dan"),
        '都' to listOf("dou", "du"),
        '会' to listOf("hui", "kuai"),
        '和' to listOf("he", "huo"),
        '了' to listOf("le", "liao"),
        '大' to listOf("da", "dai"),
        '传' to listOf("chuan", "zhuan"),
        '系' to listOf("xi", "ji"),
        '觉' to listOf("jue", "jiao"),
        '佛' to listOf("fo", "fu"),
        '强' to listOf("qiang", "jiang"),
        '参' to listOf("can", "shen"),
        '率' to listOf("lv", "shuai"),
        '说' to listOf("shuo", "shui"),
        '转' to listOf("zhuan", "zhuai"),
        '地' to listOf("di", "de"),
        '的' to listOf("de", "di"),
        '得' to listOf("de", "dei"),
        '着' to listOf("zhe", "zhuo", "zhao"),
        '落' to listOf("luo", "la"),
        '色' to listOf("se", "shai"),
        '血' to listOf("xue", "xie"),
        '薄' to listOf("bao", "bo"),
        '给' to listOf("gei", "ji"),
        '尾' to listOf("wei", "yi"),
        '卡' to listOf("ka", "qia"),
        '奇' to listOf("qi", "ji"),
        '氏' to listOf("shi", "zhi"),
        '秘' to listOf("mi", "bi"),
        '仇' to listOf("chou", "qiu"),
        '宿' to listOf("su", "xiu"),
        '盖' to listOf("gai", "ge"),
        '龟' to listOf("gui", "jun"),
        '巷' to listOf("xiang", "hang"),
        '恶' to listOf("e", "wu"),
        '堡' to listOf("bao", "bu"),
        '术' to listOf("shu", "zhu"),
        '朴' to listOf("pu", "piao"),
        '差' to listOf("cha", "chai"),
        '将' to listOf("jiang", "qiang"),
        '仔' to listOf("zai", "zi"),
    )

    private val syllableCache = object : LinkedHashMap<Char, List<String>>(1024, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Char, List<String>>?): Boolean =
            size > 6_000
    }

    private val initialsCache = object : LinkedHashMap<String, List<String>>(256, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, List<String>>?): Boolean =
            size > 2_000
    }

    /// 全拼也缓存：以前每次匹配都要再跑一遍 ICU 音译，几千条片名 × 每敲一个字母就是几万次音译。
    private val plainCache = object : LinkedHashMap<String, List<String>>(256, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, List<String>>?): Boolean =
            size > 2_000
    }

    /// ICU 给的是带声调的拼音（`cháng` / `zhǎng`），声调是组合符号。
    /// 必须先做 NFD 分解再去掉非字母：直接 `filter { it in 'a'..'z' }` 会把 `ǎ` 整个丢掉，
    /// `chang` 变成 `chng`，`an` 变成 `n`——`casesc` 就是这么失败的。
    private fun plain(raw: String): String =
        java.text.Normalizer.normalize(raw, java.text.Normalizer.Form.NFD)
            .lowercase()
            .filter { it in 'a'..'z' || it in '0'..'9' }

    /// 单个字可能的读音（小写、只留字母）。非汉字标点返回空，拼接时直接跳过。
    private fun syllables(ch: Char): List<String> {
        if (ch.code < 128) return if (ch.isLetterOrDigit()) listOf(ch.lowercaseChar().toString()) else emptyList()
        synchronized(syllableCache) { syllableCache[ch]?.let { return it } }
        val out = ArrayList<String>(3)
        runCatching { transliterator?.transliterate(ch.toString()) }.getOrNull()
            ?.let(::plain)
            ?.takeIf { it.isNotEmpty() }
            ?.let { out += it }
        polyphones[ch]?.forEach { if (it !in out) out += it }
        synchronized(syllableCache) { syllableCache[ch] = out }
        return out
    }

    private fun variants(text: String, initials: Boolean): List<String> {
        var acc = listOf("")
        for (ch in text) {
            val syl = syllables(ch)
            if (syl.isEmpty()) continue
            val next = ArrayList<String>(acc.size * 2)
            outer@ for (prefix in acc) {
                for (s in syl) {
                    val value = if (initials) prefix + s.first() else prefix + s
                    if (value !in next) next += value
                    if (next.size >= MAX_VARIANTS) break@outer
                }
            }
            acc = next
        }
        return acc.filter { it.isNotEmpty() }
    }

    /// 首字母的全部变体：`长安十二时辰` → `[casesc, zasesc]`。
    fun initialsVariants(text: String): List<String> {
        if (text.isBlank()) return emptyList()
        synchronized(initialsCache) { initialsCache[text]?.let { return it } }
        val result = variants(text, initials = true)
        synchronized(initialsCache) { initialsCache[text] = result }
        return result
    }

    /// 全拼的全部变体：`长安` → `[changan, zhangan]`。
    fun plainVariants(text: String): List<String> {
        if (text.isBlank()) return emptyList()
        synchronized(plainCache) { plainCache[text]?.let { return it } }
        val result = variants(text, initials = false)
        synchronized(plainCache) { plainCache[text] = result }
        return result
    }

    fun initials(text: String): String = initialsVariants(text).firstOrNull().orEmpty()

    /// 输入 `lldq` / `liu` 都能匹配「流浪地球」：首字母前缀 + 全拼前缀一起看。
    fun matches(title: String, typed: String): Boolean {
        val query = typed.trim().lowercase()
        if (query.isEmpty()) return false
        if (title.contains(query, ignoreCase = true)) return true
        if (initialsVariants(title).any { it.startsWith(query) }) return true
        return plainVariants(title).any { it.startsWith(query) }
    }
}