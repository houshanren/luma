package ai.luma.android.tv.data

import ai.luma.android.core.EPGProgram
import ai.luma.android.core.Net
import ai.luma.android.core.TVChannelInfo
import org.json.JSONObject
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.concurrent.ConcurrentHashMap

/// 央视官方回看：按「频道 + 日期」取央视节目单，找到对应节目的 `vid`，
/// 再用央视播放器接口换成官方 VOD 地址。只处理央视 1-17 / 5+；卫视 EPG 里没有 vid。
///
/// 注意：接口里的 `hls_enc_url / hls_enc2_url / hls_h5e_url` 是 720p，但码流是打散的
/// （官网播放器自己解），第三方播放器只能解出花屏；真正能播的是未加密的 `hls_url`，
/// 官方最高只到 640x360（master 里只列了 480x270，850 那档要直接换地址）。
object CntvCatchUp {

    private const val EPG_URL = "https://api.cntv.cn/epg/epginfo?serviceId=tvcctv"
    private const val VIDEO_URL = "https://vdn.apps.cntv.cn/api/getHttpVideoInfo.do?pid="

    private val epgCache = ConcurrentHashMap<String, List<JSONObject>>()
    private val urlCache = ConcurrentHashMap<String, String>()

    /// 央视 VOD 有防盗链：清单能直连，但 `.ts` 分段不带 Referer 会回 `NoSuchKey`（黑屏）。
    /// 播放这条地址时必须把这两个头一起交给播放器，分段请求也要带。
    fun headers(): Map<String, String> = mapOf(
        "Referer" to "https://tv.cctv.com/",
        "User-Agent" to "Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
    )

    /// 频道对应的央视频道参数：cctv1 … cctv17 / cctv5plus。
    fun channelKey(channel: TVChannelInfo): String? {
        val s = (channel.tvgID.orEmpty() + " " + channel.name).uppercase()
        if (Regex("CCTV[-_ ]?(4K|8K)").containsMatchIn(s)) return null
        if (Regex("CCTV[-_ ]?5\\+|CCTV5PLUS|体育赛事").containsMatchIn(s)) return "cctv5plus"
        val m = Regex("CCTV[-_ ]?(\\d{1,2})(?![0-9])").find(s) ?: return null
        val n = m.groupValues[1].toIntOrNull() ?: return null
        // 央视接口里这两台不用数字：9 = cctvjilu（纪录），14 = cctvchild（少儿）。
        // 用 cctv9 / cctv14 会拿到空节目表或直接 params error。
        return when (n) {
            9 -> "cctvjilu"
            14 -> "cctvchild"
            in 1..17 -> "cctv$n"
            else -> null
        }
    }

    fun supports(channel: TVChannelInfo): Boolean = channelKey(channel) != null

    /// 该频道某天「确实有官方回看」的节目起始秒：
    /// 节目单只给这些档亮「回看」，没有 vid 的节目老老实实显示已播。
    suspend fun vodStarts(channel: TVChannelInfo, dateMs: Long): Set<Long> {
        val key = channelKey(channel) ?: return emptySet()
        return runCatching { dayPrograms(key, dateOf(dateMs)) }.getOrDefault(emptyList())
            .filter { it.optString("vid").isNotBlank() }
            .mapTo(HashSet()) { it.optLong("st") }
    }

    /// 返回官方 VOD 地址；没有 vid 或接口失败返回 null。
    suspend fun resolve(channel: TVChannelInfo, program: EPGProgram): String? {
        val key = channelKey(channel) ?: return null
        val programs = runCatching { dayPrograms(key, dateOf(program.startMs)) }
            .getOrDefault(emptyList())
        if (programs.isEmpty()) return null

        // 两套节目单的起始时间一般完全对齐；个别节目有几分钟偏差，给 10 分钟容差。
        val startSec = program.startMs / 1000
        val match = programs
            .filter { it.optString("vid").isNotBlank() && it.optLong("st") > 0 }
            .minByOrNull { kotlin.math.abs(it.optLong("st") - startSec) }
            ?: return null
        if (kotlin.math.abs(match.optLong("st") - startSec) > 600) return null

        val vid = match.optString("vid")
        urlCache[vid]?.let { return it }
        val text = runCatching { Net.text(VIDEO_URL + vid, emptyMap(), 8_000) }.getOrNull() ?: return null
        val root = runCatching { JSONObject(text) }.getOrNull() ?: return null
        if (root.optString("ack") != "yes") return null
        val plain = root.optString("hls_url").takeIf { it.isNotBlank() } ?: return null
        val url = highVariant(plain)
        urlCache[vid] = url
        return url
    }

    /// 某天的央视节目单；同一天重复点节目只请求一次。
    private suspend fun dayPrograms(key: String, date: String): List<JSONObject> {
        val cacheKey = "$key|$date"
        epgCache[cacheKey]?.let { return it }
        val text = Net.text("$EPG_URL&c=$key&d=$date", emptyMap(), 8_000)
        val root = JSONObject(text).optJSONObject(key) ?: return emptyList()
        val array = root.optJSONArray("program") ?: return emptyList()
        val list = buildList {
            for (i in 0 until array.length()) {
                array.optJSONObject(i)?.let { add(it) }
            }
        }
        if (list.isNotEmpty()) epgCache[cacheKey] = list
        return list
    }

    private fun dateOf(ms: Long): String =
        Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault())
            .toLocalDate().format(DateTimeFormatter.BASIC_ISO_DATE)

    /// `…/asp/hls/main/<…>/main.m3u8` → `…/asp/hls/850/<…>/850.m3u8`（官方未加密的最高一档）。
    private fun highVariant(url: String): String =
        if (url.contains("/hls/main/") && url.contains("/main.m3u8")) {
            url.replace("/hls/main/", "/hls/850/").replace("/main.m3u8", "/850.m3u8")
        } else {
            url
        }
}