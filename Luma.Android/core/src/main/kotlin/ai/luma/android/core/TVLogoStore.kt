package ai.luma.android.core

import android.content.Context
import java.io.File
import java.security.MessageDigest

/// 台标本地仓库（从 TV 端移植）：一张台标只下一次，之后一直读本地。
///
/// 为什么不能只靠图片库的磁盘缓存：那个缓存有容量上限、会被系统清掉，
/// 键还是带查询串的长 URL；换台 / 换源 / 清缓存之后又得重下一遍。
/// 这里按「归一后的台名」存原图到 `files/tv/logos/<哈希>.png`，
/// 命中就直接读文件，断网、换源都不影响。
object TVLogoStore {

    private const val DIR = "tv/logos"

    /// 「数据与缓存」页用的概览：体积 + 张数。
    fun usage(context: Context): Pair<Long, Int> = runCatching {
        val files = dir(context).listFiles()?.filter { it.isFile }.orEmpty()
        files.sumOf { it.length() } to files.size
    }.getOrDefault(0L to 0)

    fun clear(context: Context) {
        runCatching { dir(context).listFiles()?.forEach { it.delete() } }
    }

    /// 已经落盘过的台标；文件太小说明上次写坏了，当作没有。
    fun cached(context: Context, name: String): File? {
        val key = keyOf(name) ?: return null
        return dir(context).resolve("$key.png").takeIf { it.length() > 512 }
    }

    /// 依次试这些地址，第一张能解码成图片的就落盘并返回。
    /// 全是 404 / 错误页时返回 null，调用方回落字牌。
    fun fetch(context: Context, name: String, urls: List<String>): File? {
        val key = keyOf(name) ?: return null
        val target = dir(context).resolve("$key.png")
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

    /// 缓存键：台名去括号说明、去画质后缀、去空白后小写。
    /// 同一张台标在「CCTV-1」「CCTV1 高清」这些写法之间共用一份文件。
    private fun keyOf(name: String): String? {
        val clean = name.substringBefore('(')
            .substringBefore('（')
            .replace(" ", "")
            .removeSuffix("高清")
            .removeSuffix("超清")
            .removeSuffix("HD")
            .lowercase()
            .trim()
        if (clean.isBlank()) return null
        return MessageDigest.getInstance("MD5").digest(clean.toByteArray())
            .joinToString("") { "%02x".format(it) }
            .take(20)
    }

    /// 台标服务器 404 时常回一张 HTML；只认 PNG / JPEG / WEBP 的文件头。
    private fun looksLikeImage(bytes: ByteArray): Boolean {
        if (bytes.size < 512) return false
        val png = bytes[0] == 0x89.toByte() && bytes[1] == 0x50.toByte() && bytes[2] == 0x4E.toByte()
        val jpg = bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte()
        val riff = bytes[0] == 'R'.code.toByte() && bytes[8] == 'W'.code.toByte()
        return png || jpg || riff
    }

    private fun dir(context: Context): File =
        File(context.filesDir, DIR).apply { if (!exists()) mkdirs() }
}