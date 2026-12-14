package ai.luma.android.tv.data

import ai.luma.android.core.Net
import android.content.Context

/// 用户所在地：按家里出口 IP 判断省份，给地方台排序用（所在地排第一）。
///
/// 只认「省份」，不认城市：地方台清单只按省分组，城市层级已经写在清单顺序里。
/// 结果缓存 7 天；探测失败就用缓存，再失败就返回 null（左栏保持行政顺序）。
object TvRegion {

    private const val STORE = "luma.tv"
    private const val KEY_PROVINCE = "tv.region.province"
    private const val KEY_AT = "tv.region.at"
    private const val TTL = 7L * 24 * 3_600_000

    /// 与 TVGuideTaxonomy.provinces 同一套名字。
    private val PROVINCES = listOf(
        "北京", "上海", "天津", "重庆",
        "河北", "山西", "内蒙古",
        "辽宁", "吉林", "黑龙江",
        "江苏", "浙江", "安徽", "福建", "江西", "山东",
        "河南", "湖北", "湖南",
        "广东", "广西", "海南",
        "四川", "贵州", "云南", "西藏",
        "陕西", "甘肃", "青海", "宁夏", "新疆",
    )

    private fun prefs(context: Context) =
        context.getSharedPreferences(STORE, Context.MODE_PRIVATE)

    fun cached(context: Context): String? =
        prefs(context).getString(KEY_PROVINCE, null)?.takeIf { it in PROVINCES }

    /// 缓存还新鲜就直接用，否则依次问几个 IP 归属地接口。
    suspend fun detect(context: Context): String? {
        val prefs = prefs(context)
        val cached = cached(context)
        val at = prefs.getLong(KEY_AT, 0L)
        if (cached != null && System.currentTimeMillis() - at < TTL) return cached
        val province = requests().firstNotNullOfOrNull { url ->
            runCatching { Net.text(url, mapOf("User-Agent" to UA), timeoutMs = 6_000) }
                .getOrNull()
                ?.let { provinceIn(it) }
        } ?: cached
        if (province != null) {
            prefs.edit().putString(KEY_PROVINCE, province).putLong(KEY_AT, System.currentTimeMillis()).apply()
        }
        return province
    }

    private const val UA = "Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 Chrome/120.0 Safari/537.36"

    /// 顺序按「本机实测可用」排：ipip 文本最干净，vore / ip-api 兜底。
    private fun requests(): List<String> = listOf(
        "https://myip.ipip.net",
        "https://api.vore.top/api/IPdata",
        "http://ip-api.com/json/?lang=zh-CN",
        "https://ip.zxinc.org/api.php?type=json",
    )

    /// 从任意一段返回文本里认出省份；认不出返回 null。
    private fun provinceIn(text: String): String? {
        if (text.isBlank()) return null
        return PROVINCES.firstOrNull { text.contains(it) }
    }
}