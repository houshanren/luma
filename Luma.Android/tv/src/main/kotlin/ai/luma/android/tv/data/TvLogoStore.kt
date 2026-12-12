package ai.luma.android.tv.data

import ai.luma.android.core.Net
import android.content.Context
import java.io.File
import java.net.URLEncoder
import java.security.MessageDigest

/// 台标本地仓库：一张台标只下一次，之后永远读本地。
///
/// 为什么不能只靠图片库的磁盘缓存：那个缓存有容量上限、会被系统清掉，
/// 键还是带查询串的长 URL；换台 / 换源 / 清缓存之后又得重下一遍。
/// 这里按「归一后的台名」存原图到 `files/logos/<哈希>.png`，
/// 命中就直接读文件，断网、换源、跑离线都不影响。
object TvLogoStore {

    /// 「数据与缓存」页用的概览：体积 + 张数。
    fun usage(context: Context): Pair<Long, Int> = runCatching {
        val files = dir(context).listFiles()?.filter { it.isFile }.orEmpty()
        files.sumOf { it.length() } to files.size
    }.getOrDefault(0L to 0)

    private fun dir(context: Context): File =
        File(context.filesDir, "logos").apply { if (!exists()) mkdirs() }

    /// 清掉已落盘的台标：下次换台会按需重下。
    fun clear(context: Context) {
        dir(context).listFiles()?.forEach { runCatching { it.delete() } }
    }

    private fun key(name: String): String {
        val digest = MessageDigest.getInstance("MD5").digest(name.toByteArray())
        return digest.joinToString("") { "%02x".format(it) }.take(20)
    }

    /// 已经落盘过的台标；文件太小说明上次写坏了，当作没有。
    fun cached(context: Context, name: String): File? =
        dir(context).resolve("${key(name)}.png").takeIf { it.length() > 512 }

    /// 内置台标索引：一行 `归一后的台名<TAB>assets 里的文件名`。
    /// 键用的是 [TvLogoKit.fileName] 的结果，所以「央视三套（综艺）」「CCTV-3」「CCTV3」都落到同一张图；
    /// 文件名按「台号-台名」存（`03-央视三套.png`、`100-湖南卫视.png`），打开 assets 一眼能对上频道表。
    private var index: Map<String, String>? = null

    private fun index(context: Context): Map<String, String> {
        index?.let { return it }
        val map = runCatching {
            context.assets.open("tvlogo/index.txt").bufferedReader().useLines { lines ->
                lines.mapNotNull { line ->
                    val tab = line.indexOf('\t')
                    if (tab <= 0) null else line.substring(0, tab) to line.substring(tab + 1)
                }.toMap()
            }
        }.getOrDefault(emptyMap())
        index = map
        return map
    }

    /// 内置台标：APK 里按「台号-台名」带了一份台标（央视全部 + 卫视 + 港澳台 + 能查到的地方台）。
    /// 第一次用到时复制进 `files/logos`，之后按普通缓存读——国内连不上 GitHub 时也照样有台标。
    /// 老版本是按纯台名存的文件，索引里没有时也还认。
    fun bundled(context: Context, name: String): File? {
        cached(context, name)?.let { return it }
        val key = TvLogoKit.fileName(name) ?: return null
        val asset = index(context)[key] ?: "$key.png"
        val bytes = runCatching {
            context.assets.open("tvlogo/$asset").use { it.readBytes() }
        }.getOrNull() ?: return null
        if (bytes.size < 512) return null
        val target = dir(context).resolve("${key(name)}.png")
        val ok = runCatching { target.writeBytes(bytes) }.isSuccess
        return target.takeIf { ok && it.length() > 512 }
    }

    /// 依次试这些地址，第一张能解码成图片的就落盘并返回。
    /// 全是 404 / 错误页时返回 null，调用方回落字牌。
    fun fetch(context: Context, name: String, urls: List<String>): File? {
        val target = dir(context).resolve("${key(name)}.png")
        urls.filter { it.isNotBlank() }.distinct().forEach { url ->
            val bytes = runCatching { Net.bytes(url, timeoutMs = 8_000) }.getOrNull() ?: return@forEach
            if (!looksLikeImage(bytes)) return@forEach
            val ok = runCatching {
                val temp = File(target.parentFile, "${target.name}.tmp")
                temp.writeBytes(bytes)
                temp.renameTo(target)
            }.getOrDefault(false)
            if (ok) return target
        }
        return null
    }

    /// 台标服务器 404 时常回一张 HTML；只认 PNG / JPEG / WEBP 的文件头。
    private fun looksLikeImage(bytes: ByteArray): Boolean {
        if (bytes.size < 512) return false
        val png = bytes[0] == 0x89.toByte() && bytes[1] == 0x50.toByte() && bytes[2] == 0x4E.toByte()
        val jpg = bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte()
        val riff = bytes[0] == 'R'.code.toByte() && bytes[8] == 'W'.code.toByte()
        return png || jpg || riff
    }
}

/// 源里没写 `tvg-logo` 时，按台名去公共台标库找一张。
///
/// 库是 CCSH/IPTV（GitHub Actions 每周更新，覆盖央视全频道 + 省级卫视 + 主流地方台），
/// 文件就是「台名.png」。国内直连 GitHub 常被墙，所以再挂一个 jsDelivr 镜像做备用。
internal object TvLogoKit {

    private const val BASE_RAW = "https://raw.githubusercontent.com/CCSH/IPTV/refs/heads/main/logo/"
    private const val BASE_CDN = "https://cdn.jsdelivr.net/gh/CCSH/IPTV@main/logo/"

    /// 央视的频道名 → 台标文件名（库里是 CCTV1.png 这种写法）。
    /// 顺序有讲究：「体育赛事」要排在「体育」前面，否则会先匹配到五套。
    private val CCTV_ALIASES = listOf(
        "体育赛事" to "5+",
        "中文国际" to "4",
        "国防军事" to "7",
        "社会与法" to "12",
        "综合" to "1",
        "财经" to "2",
        "综艺" to "3",
        "体育" to "5",
        "电影" to "6",
        "电视剧" to "8",
        "纪录" to "9",
        "科教" to "10",
        "戏曲" to "11",
        "新闻" to "13",
        "少儿" to "14",
        "音乐" to "15",
    )

    /// 台名 → 可能存在的两张地址（原站 + 镜像）；认不出来返回空。
    fun urlsFor(name: String): List<String> {
        val file = fileName(name) ?: return emptyList()
        val encoded = URLEncoder.encode(file, "UTF-8").replace("+", "%20")
        return listOf("$BASE_CDN$encoded.png", "$BASE_RAW$encoded.png")
    }

    /// 台名 → 内置 / 远程台标共用的文件名；认不出来返回 null。
    fun fileName(name: String): String? {
        val clean = name.substringBefore('(').substringBefore('（').replace(" ", "").trim()
        if (clean.isBlank()) return null
        cctvNumber(clean)?.let { return "CCTV$it" }
        // CCTV-1 / CCTV1 这类写法直接照搬，5+ 也认得出来。
        Regex("^CCTV[- ]?(\\d{1,2})(\\+)?", RegexOption.IGNORE_CASE).find(clean)?.let { match ->
            return "CCTV${match.groupValues[1]}${match.groupValues[2]}"
        }
        // 高清 / 超清 / 4K 后缀不是台名的一部分。
        val stripped = clean.removeSuffix("高清").removeSuffix("超清").removeSuffix("HD")
        return stripped.ifBlank { clean }
    }

    /// 「央视一套」「中央五套」「央视十三套」→ 台号；认不出返回 null。
    private fun cctvNumber(clean: String): String? {
        val match = Regex("^(?:央视|中央|CCTV)?([一二三四五六七八九十]{1,3})套(\\+)?")
            .find(clean) ?: return null
        val number = chineseNumber(match.groupValues[1]) ?: return null
        return "$number${match.groupValues[2]}"
    }

    private fun chineseNumber(text: String): Int? = when {
        text == "十" -> 10
        text.startsWith("十") -> chineseDigit(text.drop(1))?.plus(10)
        text.endsWith("十") -> chineseDigit(text.dropLast(1))?.times(10)
        text.contains("十") -> {
            val (tens, ones) = text.split("十")
            chineseDigit(tens)?.times(10)?.plus(chineseDigit(ones) ?: 0)
        }

        else -> chineseDigit(text)
    }

    private fun chineseDigit(text: String): Int? = when (text) {
        "一" -> 1
        "二" -> 2
        "三" -> 3
        "四" -> 4
        "五" -> 5
        "六" -> 6
        "七" -> 7
        "八" -> 8
        "九" -> 9
        else -> null
    }
}