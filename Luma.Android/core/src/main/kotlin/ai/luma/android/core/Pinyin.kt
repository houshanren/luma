package ai.luma.android.core

import android.icu.text.Transliterator
import android.util.LruCache
import java.util.Locale

/// 拼音首字母：`流浪地球 → lldq`。
/// 用系统 ICU 音译，不引第三方词库；结果做 LRU 缓存，列表滚动时不会反复音译。
object Pinyin {

    private val cache = LruCache<String, String>(300)
    private val transliterator: Transliterator? by lazy {
        runCatching { Transliterator.getInstance("Han-Latin; Latin-ASCII") }.getOrNull()
    }

    fun initials(text: String): String {
        if (text.isBlank()) return ""
        cache.get(text)?.let { return it }
        val engine = transliterator ?: return ""
        val latin = runCatching { engine.transliterate(text).lowercase(Locale.ROOT) }
            .getOrDefault("")
        val result = latin.split(Regex("[^a-z]+"))
            .filter { it.isNotEmpty() }
            .mapNotNull { it.firstOrNull() }
            .joinToString("")
        cache.put(text, result)
        return result
    }

    /// 名称或拼音首字母命中即算匹配；查询里的空格与标点先忽略。
    fun matches(text: String, query: String): Boolean {
        val keyword = query.trim()
        if (keyword.isEmpty()) return true
        if (text.contains(keyword, ignoreCase = true)) return true
        val initials = initials(text)
        val normalized = keyword.lowercase(Locale.ROOT).filter { it.isLetterOrDigit() }
        return normalized.isNotEmpty() && initials.contains(normalized)
    }
}