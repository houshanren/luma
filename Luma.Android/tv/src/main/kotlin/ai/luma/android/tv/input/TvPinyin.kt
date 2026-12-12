package ai.luma.android.tv.input

/// 汉字 → 拼音首字母：`流浪地球` → `lldq`。
///
/// 用系统自带的 ICU 音译（API 24+，不用引第三方拼音库）：
/// 一行汉字的罗马化结果按音节空格切开，取每个音节首字母即可。
/// 结果带缓存：片名、频道名会被反复匹配，别每次都跑一遍音译。
internal object TvPinyin {

    private val transliterator: android.icu.text.Transliterator? by lazy {
        runCatching { android.icu.text.Transliterator.getInstance("Han-Latin") }.getOrNull()
    }

    private val cache = object : LinkedHashMap<String, String>(256, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, String>?): Boolean = size > 2_000
    }

    fun initials(text: String): String {
        if (text.isBlank()) return ""
        synchronized(cache) { cache[text]?.let { return it } }
        val romanized = runCatching { transliterator?.transliterate(text) }.getOrNull() ?: text
        val result = buildString {
            var atWordStart = true
            romanized.forEach { ch ->
                when {
                    ch.isLetterOrDigit() -> {
                        if (atWordStart && ch.code < 128) append(ch.lowercaseChar())
                        atWordStart = false
                    }

                    else -> atWordStart = true
                }
            }
        }
        synchronized(cache) { cache[text] = result }
        return result
    }

    /// 输入 `lldq` / `liu` 都能匹配「流浪地球」：首字母前缀 + 全拼前缀一起看。
    fun matches(title: String, typed: String): Boolean {
        val query = typed.trim().lowercase()
        if (query.isEmpty()) return false
        if (initials(title).startsWith(query)) return true
        val romanized = runCatching { transliterator?.transliterate(title) }.getOrNull() ?: return false
        val plain = romanized.lowercase().filter { it in 'a'..'z' || it in '0'..'9' }
        return plain.startsWith(query) || title.contains(typed, ignoreCase = true)
    }
}