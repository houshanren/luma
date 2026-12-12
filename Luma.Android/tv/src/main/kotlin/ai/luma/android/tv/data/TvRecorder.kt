package ai.luma.android.tv.data

import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/// 直播录制：把正在播的这条线路落到本地。
///
/// - HLS（.m3u8）：按分片落成一个文件夹（`index.m3u8` + `seg_00001.ts`），
///   收尾时补上 `#EXT-X-ENDLIST`，任何播放器都能当普通 HLS 点播拖动；
/// - `EXT-X-MAP`（fMP4）：先把 init 段写成 `init.mp4`，分片落 `.m4s`，
///   `index.m3u8` 里声明 `#EXT-X-MAP`，录出来才播得动；
/// - `EXT-X-KEY: METHOD=AES-128`：按 key 解一次密再落盘，输出是明流；
///   SAMPLE-AES 这类需要重新封装的加密方式不支持，会停下并写诊断；
/// - 连续流（.ts / .flv）：直接流拷贝成单文件。
///
/// 落盘目录固定在 App 外部私有目录 `Records/`（不用申请存储权限，卸载即清）。
class TvRecorder(private val context: Context) {

    /// 一段已落盘的分片：文件名 + 时长（写 index.m3u8 用）。
    private class Segment(val name: String, val duration: Double)

    /// 一次 HLS 录制的收尾信息：清单版本、目标时长、init 段。
    private class HlsIndex {
        var target = 6
        var version = 3
        var mapName: String? = null
        val segments = mutableListOf<Segment>()
    }

    /// 分片级加密参数：AES-128 支持，其余只用来判「不支持」。
    private class SegmentKey(val method: String, val uri: String?, val iv: ByteArray?)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var job: Job? = null
    private var out: FileOutputStream? = null

    @Volatile
    var recording: Boolean = false
        private set

    /// HLS 录制是目录，连续流是文件。
    @Volatile
    var target: File? = null
        private set

    val directory: File
        get() = (context.getExternalFilesDir(null) ?: context.filesDir).resolve("Records")

    fun recordings(): List<File> = directory.listFiles()
        ?.filter { it.isFile || (it.isDirectory && File(it, "index.m3u8").exists()) }
        ?.sortedByDescending { it.lastModified() }
        .orEmpty()

    /// 一段录制占多少字节：目录要递归算分片。
    fun sizeOf(file: File): Long =
        if (file.isDirectory) file.listFiles()?.sumOf { it.length() } ?: 0L else file.length()

    /// 开始录制。返回目标（HLS 是目录）；已经在录时返回当前目标。
    fun start(channelName: String, url: String, headers: Map<String, String>): File? {
        if (recording) return target
        if (url.isBlank()) return null
        val dir = directory.apply { mkdirs() }
        val stamp = SimpleDateFormat("yyyyMMdd_HHmm", Locale.CHINA).format(Date())
        val base = "拾光_${safe(channelName)}_$stamp"
        val isHls = url.contains(".m3u8", true)
        val file = if (isHls) {
            File(dir, base).apply { mkdirs() }
        } else {
            File(dir, "$base." + if (url.contains(".flv", true)) "flv" else "ts")
        }
        target = file
        recording = true
        android.util.Log.i("LumaRec", "开始录制 ${file.name} ← ${url.take(90)}")
        TvDiag.add("录制", "开始 ${file.name}")
        job = scope.launch {
            try {
                if (isHls) {
                    val index = HlsIndex()
                    try {
                        copyHls(url, headers, file, index)
                    } finally {
                        // 中途停也要把已经落下的分片收成可播放的清单，不然前半段等于白录。
                        if (index.segments.isNotEmpty()) writeIndex(file, index)
                    }
                } else {
                    FileOutputStream(file, true).use { stream ->
                        out = stream
                        copyStream(url, headers, stream)
                    }
                }
            } catch (error: kotlinx.coroutines.CancellationException) {
                android.util.Log.i("LumaRec", "录制被用户停止")
                throw error
            } catch (error: Exception) {
                android.util.Log.w("LumaRec", "录制中断 ${error.javaClass.simpleName}: ${error.message}")
            } finally {
                out = null
                recording = false
                val bytes = sizeOf(file)
                android.util.Log.i("LumaRec", "录制结束 $bytes 字节")
                TvDiag.add("录制", "结束 ${file.name} $bytes 字节")
            }
        }
        return file
    }

    /// 停止录制，返回目标与大小（字节）；没在录返回 null。
    fun stop(): Pair<File, Long>? {
        val file = target ?: return null
        job?.cancel()
        job = null
        runCatching { out?.flush() }
        recording = false
        return file.takeIf { it.exists() }?.let { it to sizeOf(it) }
    }

    private suspend fun copyHls(url: String, headers: Map<String, String>, dir: File, index: HlsIndex) {
        val seen = LinkedHashSet<String>()
        val keyCache = mutableMapOf<String, ByteArray>()
        var playlist = url
        var retry = 0
        var counter = 0
        var unsupported: String? = null
        while (currentCoroutineContext().isActive && unsupported == null) {
            // 清单经常先 302 到另一个带 token 的地址，分片相对路径必须按**最终地址**去拼，
            // 否则会拼回原始 host（实测就是 404）。
            val fetched = runCatching { fetchText(playlist, headers) }.getOrNull()
            if (fetched == null) {
                retry += 1
                android.util.Log.w("LumaRec", "清单拉取失败 $retry/6")
                if (retry > 6) return
                delay(2_000)
                continue
            }
            retry = 0
            val (text, finalUrl) = fetched
            val base = runCatching { URI(finalUrl) }.getOrNull()

            // master 清单里的第一个非注释行是「子清单」，不是分片。
            val variant = text.lineSequence().map { it.trim() }
                .firstOrNull { it.isNotEmpty() && !it.startsWith("#") && it.contains(".m3u8", true) }
            if (variant != null) {
                playlist = absolute(base, variant)
                continue
            }

            // 逐行解析：EXTINF 只对紧跟的那一行地址生效；KEY / MAP 会一直生效到下一次声明。
            var duration = 0.0
            var sequence = 0L
            var key: SegmentKey? = null
            var mapURI: String? = null
            val entries = mutableListOf<Pair<String, Double>>()
            text.lineSequence().forEach { raw ->
                val line = raw.trim()
                when {
                    line.isEmpty() -> Unit
                    line.startsWith("#EXT-X-TARGETDURATION:") ->
                        index.target = line.substringAfter(':').trim().toIntOrNull() ?: index.target

                    line.startsWith("#EXT-X-VERSION:") ->
                        index.version = line.substringAfter(':').trim().toIntOrNull() ?: index.version

                    line.startsWith("#EXT-X-MEDIA-SEQUENCE:") ->
                        sequence = line.substringAfter(':').trim().toLongOrNull() ?: 0L

                    line.startsWith("#EXT-X-KEY:") -> key = parseKey(line.substringAfter(':'), base)

                    line.startsWith("#EXT-X-MAP:") ->
                        mapURI = attributes(line.substringAfter(':'))["URI"]?.let { absolute(base, it) }

                    line.startsWith("#EXTINF:") ->
                        duration = line.substringAfter(':').substringBefore(',').trim().toDoubleOrNull() ?: 0.0

                    line.startsWith("#") -> Unit
                    else -> {
                        entries += absolute(base, line) to duration
                        duration = 0.0
                    }
                }
            }

            // init 段（fMP4）只写一次，index.m3u8 里要声明它，否则后半段解不出来。
            if (mapURI != null && index.mapName == null) {
                val init = runCatching { bytes(mapURI, headers) }.getOrNull()
                if (init != null) {
                    File(dir, "init.mp4").outputStream().use { it.write(init) }
                    index.mapName = "init.mp4"
                }
            }
            val extension = if (index.mapName != null) "m4s" else "ts"

            for ((position, entry) in entries.withIndex()) {
                if (!currentCoroutineContext().isActive) return
                val (segmentUrl, seconds) = entry
                // 清单滚动后同一分片会重复出现，靠 seen 去重；表太大就清一次，宁可重复写一点。
                if (seen.size > 4_000) seen.clear()
                if (segmentUrl in seen) continue
                val raw = runCatching { bytes(segmentUrl, headers) }.getOrNull()
                if (raw == null) {
                    // 失败的先不记，下一轮清单里还在就再试一次。
                    android.util.Log.w("LumaRec", "分片失败 ${segmentUrl.take(90)}")
                    continue
                }
                val current = key
                val plain = if (current == null) {
                    raw
                } else {
                    if (!current.method.equals("AES-128", true)) {
                        unsupported = current.method
                        break
                    }
                    val keyURL = current.uri
                    if (keyURL.isNullOrBlank()) {
                        unsupported = "AES-128 缺 key 地址"
                        break
                    }
                    val keyBytes = keyCache.getOrPut(keyURL) {
                        runCatching { bytes(keyURL, headers) }.getOrNull() ?: ByteArray(0)
                    }
                    if (keyBytes.size != 16) {
                        unsupported = "AES-128 key 长度不对"
                        break
                    }
                    val iv = current.iv ?: ivOfSequence(sequence + position)
                    val decrypted = decrypt(raw, keyBytes, iv)
                    if (decrypted == null) {
                        android.util.Log.w("LumaRec", "分片解密失败 ${segmentUrl.take(90)}")
                        continue
                    }
                    decrypted
                }
                val name = String.format(Locale.US, "seg_%05d.%s", counter++, extension)
                File(dir, name).outputStream().use { it.write(plain) }
                index.segments += Segment(name, seconds)
                seen += segmentUrl
            }
            if (unsupported != null) break
            delay((index.target * 500L).coerceIn(1_500L, 6_000L))
        }
        if (unsupported != null) {
            android.util.Log.w("LumaRec", "这个台的分片加密不支持：$unsupported")
            TvDiag.add("录制", "不支持的分片加密 $unsupported")
        }
    }

    /// 收尾：把分片拼成一份可拖动的 HLS 点播清单。
    private fun writeIndex(dir: File, index: HlsIndex) {
        val maxDuration = index.segments.maxOfOrNull { it.duration } ?: index.target.toDouble()
        val builder = StringBuilder()
        builder.append("#EXTM3U\n")
        // fMP4 要求 VERSION >= 6；纯 TS 用 3 就够，兼容性最好。
        builder.append("#EXT-X-VERSION:").append(if (index.mapName != null) maxOf(index.version, 6) else maxOf(index.version, 3)).append('\n')
        builder.append("#EXT-X-PLAYLIST-TYPE:VOD\n")
        builder.append("#EXT-X-MEDIA-SEQUENCE:0\n")
        builder.append("#EXT-X-TARGETDURATION:")
            .append(kotlin.math.ceil(maxDuration).toInt().coerceAtLeast(1))
            .append('\n')
        index.mapName?.let { builder.append("#EXT-X-MAP:URI=\"").append(it).append("\"\n") }
        index.segments.forEach {
            builder.append(String.format(Locale.US, "#EXTINF:%.3f,\n", it.duration))
            builder.append(it.name).append('\n')
        }
        builder.append("#EXT-X-ENDLIST\n")
        runCatching { File(dir, "index.m3u8").writeText(builder.toString()) }
    }

    /// `METHOD=AES-128,URI="…",IV=0x…` → 结构体；`METHOD=NONE` 返回 null。
    private fun parseKey(text: String, base: URI?): SegmentKey? {
        val attrs = attributes(text)
        val method = attrs["METHOD"] ?: return null
        if (method.equals("NONE", true)) return null
        val uri = attrs["URI"]?.let { absolute(base, it) }
        val iv = attrs["IV"]?.takeIf { it.startsWith("0x", true) }?.substring(2)?.let { hex ->
            val padded = hex.padStart(32, '0').takeLast(32)
            ByteArray(16) { i ->
                padded.substring(i * 2, i * 2 + 2).toIntOrNull(16)?.toByte() ?: 0
            }
        }
        return SegmentKey(method, uri, iv)
    }

    /// 属性表：逗号分隔，值可能带引号（里面还能有逗号，比如带 query 的 key 地址）。
    private fun attributes(text: String): Map<String, String> {
        val result = mutableMapOf<String, String>()
        var cursor = 0
        while (cursor < text.length) {
            val equals = text.indexOf('=', cursor)
            if (equals <= cursor) break
            val name = text.substring(cursor, equals).trim().trimStart(',')
            var next: Int
            val value: String
            if (equals + 1 < text.length && text[equals + 1] == '"') {
                val end = text.indexOf('"', equals + 2).takeIf { it > 0 } ?: text.length
                value = text.substring(equals + 2, end)
                next = end + 1
            } else {
                val comma = text.indexOf(',', equals + 1).takeIf { it > 0 } ?: text.length
                value = text.substring(equals + 1, comma)
                next = comma
            }
            if (name.isNotEmpty()) result[name] = value.trim()
            var after = next
            while (after < text.length && (text[after] == ',' || text[after] == ' ')) after += 1
            if (after <= cursor) break
            cursor = after
        }
        return result
    }

    /// 没写 IV 时按规范用分片序号推一个 128 位大端 IV。
    private fun ivOfSequence(sequence: Long): ByteArray {
        val iv = ByteArray(16)
        for (i in 0 until 8) iv[15 - i] = ((sequence shr (8 * i)) and 0xFF).toByte()
        return iv
    }

    /// AES-128-CBC 解密：规范要求 PKCS7 填充，个别源补零，两种都认。
    private fun decrypt(data: ByteArray, key: ByteArray, iv: ByteArray): ByteArray? {
        if (data.isEmpty() || data.size % 16 != 0) return null
        val spec = SecretKeySpec(key, "AES")
        val padded = runCatching {
            val cipher = Cipher.getInstance("AES/CBC/PKCS5Padding")
            cipher.init(Cipher.DECRYPT_MODE, spec, IvParameterSpec(iv))
            cipher.doFinal(data)
        }.getOrNull()
        if (padded != null) return padded
        // 补零的源用 PKCS5 解会抛，退回 NoPadding 再把尾部 0 去掉。
        return runCatching {
            val cipher = Cipher.getInstance("AES/CBC/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, spec, IvParameterSpec(iv))
            val plain = cipher.doFinal(data)
            var end = plain.size
            while (end > 0 && plain[end - 1].toInt() == 0) end -= 1
            plain.copyOf(end)
        }.getOrNull()
    }

    private suspend fun copyStream(url: String, headers: Map<String, String>, stream: FileOutputStream) {
        val connection = (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 8_000
            readTimeout = 12_000
            headers.forEach { (key, value) -> setRequestProperty(key, value) }
        }
        try {
            connection.inputStream.use { input ->
                val buffer = ByteArray(64 * 1024)
                while (currentCoroutineContext().isActive) {
                    val read = input.read(buffer)
                    if (read <= 0) break
                    stream.write(buffer, 0, read)
                    stream.flush()
                }
            }
        } finally {
            runCatching { connection.disconnect() }
        }
    }

    private fun open(url: String, headers: Map<String, String>): HttpURLConnection =
        (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 8_000
            readTimeout = 12_000
            instanceFollowRedirects = true
            // 不少源会挑 UA，缺省 Java/1.8 直接被 403：带一个播放器 UA。
            if (headers.keys.none { it.equals("User-Agent", true) }) {
                setRequestProperty("User-Agent", "LumaTV/1.0 (Android)")
            }
            headers.forEach { (key, value) -> setRequestProperty(key, value) }
        }

    /// 拉文本，同时返回**重定向后的最终地址**：HLS 分片的相对路径要按它来拼。
    private fun fetchText(url: String, headers: Map<String, String>): Pair<String, String> {
        val connection = open(url, headers)
        try {
            val body = connection.inputStream.bufferedReader().use { it.readText() }
            return body to (connection.url?.toString() ?: url)
        } finally {
            runCatching { connection.disconnect() }
        }
    }

    private fun bytes(url: String, headers: Map<String, String>): ByteArray {
        val connection = open(url, headers)
        try {
            return connection.inputStream.use { it.readBytes() }
        } finally {
            runCatching { connection.disconnect() }
        }
    }

    private fun absolute(base: URI?, line: String): String = runCatching {
        if (line.startsWith("http", true)) line else base?.resolve(line)?.toString() ?: line
    }.getOrDefault(line)

    private fun safe(name: String): String =
        name.replace(Regex("[\\\\/:*?\"<>|\\s]+"), "-").take(24).ifBlank { "频道" }
}