package ai.luma.android.mobile

import java.io.File
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URI
import java.net.URL
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/// 点播慢源自救（移植自 TV 端）：把 HLS 清单换成本机回环地址，本机按 5 路并发预取分片，
/// 播放器只从 127.0.0.1 顺序读，不再被源站的「单连接限速」拖死。
///
/// 依据（TV 端 Z9X 实测，2026-12-12）：同一部片同一 CDN，单连接约 2Mbps，而内容码率
/// 1.82Mbps、分片只有 2 秒——每片要下 1.7~3.7 秒，缓冲永远攒不起来，必然反复卡；
/// 6 路并发实测 6.8Mbps，单片 0.4~0.6 秒，缓冲才追得上。手机端沿用同一套结论。
///
/// 接管范围：未加密 TS 的 HLS 点播，以及 AES-128 加密的 HLS 点播（只代理密文分片
/// 与密钥地址，解密仍由播放器做）。遇到 SAMPLE-AES / EXT-X-MAP（fMP4）/ BYTERANGE /
/// 直播清单 / 非 m3u8，`start()` 返回 null，调用方按原地址直连播放即可。
class VodPrefetchRelay(
    private val cacheRoot: File,
    private val sourceUrl: String,
    private val headers: Map<String, String>,
) : Relay {

    private val lock = Any()
    private val running = java.util.concurrent.atomic.AtomicBoolean(false)
    /// 启动途中就被切线路 / 换集停掉：start() 在开端口后再自检一次，避免留下孤儿 socket。
    private val stopped = java.util.concurrent.atomic.AtomicBoolean(false)
    override var localUrl: String? = null
        private set
    private val jobs = HashMap<Int, CountDownLatch>()
    private val files = HashMap<Int, File>()
    private val failed = HashSet<Int>()

    private var segments: List<String> = emptyList()
    private var durations: List<Double> = emptyList()
    /// AES-128 加密清单：只代理分片字节与密钥，解密仍由播放器做。
    /// SAMPLE-AES / 其他加密方式直接不接管（改写后播放器解不出来）。
    private var keys: List<String> = emptyList()
    private var encrypted = false
    private val keyCache = HashMap<Int, ByteArray>()
    private var playlistBytes: ByteArray = ByteArray(0)
    private var nextFetch = 0
    private var horizon = 0
    private var fetched = 0
    /// 播放器最近一次要的分片（≈ 播放头）。淘汰只能以它为基准：
    /// 以预取游标为基准会删掉播放器缓冲里还没读的片（窗口 48 片 > 缓冲 40s）。
    private var playIndex = 0
    private var server: ServerSocket? = null
    private val workers = mutableListOf<Thread>()
    /// 每条流一个独立目录：上一个 relay 的清理线程还在删盘时，不能连新流的分片一起删掉。
    private val dir = File(cacheRoot, "vod-" + System.nanoTime())

    /// 起成功后返回本机清单地址；不满足接管条件或清单拉不下来时返回 null。
    fun start(): String? {
        val master = runCatching { fetchText(sourceUrl) }.getOrNull() ?: return null
        val variant = pickVariant(master, sourceUrl) ?: return null
        val mediaUrl = variant.url
        val text = if (mediaUrl == sourceUrl) master else runCatching { fetchText(mediaUrl) }.getOrNull() ?: return null
        // 直播清单 / fMP4 / byte-range 不接管：改写后反而容易播坏。
        // AES-128 可以接管：分片按原样并发下载，密钥地址也改到本机，解密仍由播放器做。
        if (!text.contains("#EXT-X-ENDLIST")) return null
        val media = parseMedia(text, mediaUrl) ?: return null
        if (media.urls.size < 8) return null
        segments = media.urls
        durations = media.durations
        keys = media.keys
        encrypted = media.encrypted
        runCatching {
            dir.mkdirs()
            // 只清超过 30 分钟的老目录：正在播的 relay 目录不能被别人顺手删掉。
            cacheRoot.listFiles()?.forEach { old ->
                val born = old.name.substringAfter('-').toLongOrNull() ?: 0L
                if (old != dir && System.nanoTime() - born > 30L * 60 * 1_000_000_000L) {
                    old.deleteRecursively()
                }
            }
        }
        if (stopped.get()) return null
        val socket = runCatching { ServerSocket(0, 16, InetAddress.getByName("127.0.0.1")) }.getOrNull() ?: return null
        server = socket
        // 开端口期间被 stop 了：直接关掉，别留孤儿线程。
        if (stopped.get()) {
            runCatching { socket.close() }
            server = null
            return null
        }
        playlistBytes = buildPlaylist(media, "http://127.0.0.1:${socket.localPort}").toByteArray(Charsets.UTF_8)
        running.set(true)
        demand(0)
        thread(name = "VodRelayAccept", isDaemon = true) { acceptLoop(socket) }
        repeat(PARALLEL) { workerId ->
            val worker = thread(name = "VodRelayFetch$workerId", isDaemon = true) { fetchLoop() }
            workers.add(worker)
        }
        val profile = buildList {
            if (variant.height > 0) add("${variant.height}p")
            if (variant.bandwidth >= 1_000) add("${variant.bandwidth / 1000}kbps")
            if (encrypted) add("AES-128")
        }.joinToString("/").ifEmpty { "单码率" }
        relayLog("预取接管 ${segments.size} 片 · $profile · 并发 $PARALLEL · port=${socket.localPort}")
        localUrl = "http://127.0.0.1:${socket.localPort}/p.m3u8"
        return localUrl
    }

    /// 从指定播放位置开始预取：续播 / 换源续接时不能从第 0 片白下几十片，
    /// 否则播放器一到 READY 就 seek 到那一秒，还是一片都没下好（实测卡 3.4 秒）。
    fun startAt(positionMs: Long) {
        if (positionMs <= 0L) return
        val millis = durations.map { (it * 1000).toLong() }
        if (millis.isEmpty()) return
        var acc = 0L
        var index = 0
        for (i in millis.indices) {
            acc += millis[i]
            if (acc >= positionMs) {
                index = i
                break
            }
        }
        synchronized(lock) {
            nextFetch = index
            playIndex = index
            horizon = index + LOOKAHEAD
        }
    }

    override fun stop() {
        // 不管 running 与否都要标记：启动中的实例会在 start() 里自检 stopped 后自己退出。
        stopped.set(true)
        running.set(false)
        localUrl = null
        runCatching { server?.close() }
        server = null
        synchronized(lock) {
            jobs.values.forEach { it.countDown() }
            jobs.clear()
        }
        // 删盘放后台：stop() 由播放层在主线程调用，几十个分片不能卡 UI。
        runCatching {
            thread(name = "VodRelayCleanup", isDaemon = true) { dir.deleteRecursively() }
        }
    }

    // ---- 清单 ----

    /// 多码率清单里挑一条：先按分辨率挑 1080p 及以内（清单里的 BANDWIDTH 常写错，
    /// 实测有 1080p 档标成 BANDWIDTH=128），同档里再取码率最高的一条；
    /// 全都是 4K 等超规格时，才退回码率最低的一条，别一上来就拉 8Mbps。
    private fun pickVariant(text: String, baseUrl: String): Variant? {
        if (!text.contains("#EXT-X-STREAM-INF")) return Variant(baseUrl, 0, 0)
        var pending: Variant? = null
        val variants = mutableListOf<Variant>()
        for (raw in text.lineSequence()) {
            val line = raw.trim()
            if (line.isEmpty()) continue
            if (line.startsWith("#EXT-X-STREAM-INF:")) {
                pending = Variant(
                    url = "",
                    bandwidth = BANDWIDTH.find(line)?.groupValues?.get(1)?.toIntOrNull() ?: 0,
                    height = RESOLUTION.find(line)?.groupValues?.get(2)?.toIntOrNull() ?: 0,
                )
            } else if (!line.startsWith("#") && pending != null) {
                variants.add(pending.copy(url = resolve(baseUrl, line)))
                pending = null
            }
        }
        if (variants.isEmpty()) return null
        val within = variants.filter { it.height in 1..MAX_HEIGHT }
        if (within.isNotEmpty()) {
            val sane = within.filter { it.bandwidth in 1_000_000..MAX_BANDWIDTH }
            return (sane.ifEmpty { within }).maxByOrNull { it.bandwidth }
        }
        return variants.minByOrNull { it.bandwidth }
    }

    private data class Variant(val url: String, val bandwidth: Int, val height: Int)

    /// 原清单按行保留：`#EXT-X-MEDIA-SEQUENCE` / `IV` / `#EXTINF` 这些语义不能重算
    /// （缺 IV 的 AES-128 靠 media sequence 推 IV，重编号就会解错）。
    private data class MediaPlaylist(
        val baseUrl: String,
        val urls: List<String>,
        val durations: List<Double>,
        val keys: List<String>,
        val encrypted: Boolean,
        val lines: List<String>,
    )

    private fun parseMedia(text: String, baseUrl: String): MediaPlaylist? {
        if (text.contains("#EXT-X-MAP") || text.contains("#EXT-X-BYTERANGE")) return null
        val urls = mutableListOf<String>()
        val durs = mutableListOf<Double>()
        val keys = mutableListOf<String>()
        val lines = mutableListOf<String>()
        var pending = -1.0
        var encrypted = false
        for (raw in text.lineSequence()) {
            val line = raw.trim()
            if (line.isEmpty()) continue
            when {
                line.startsWith("#EXT-X-KEY:") -> {
                    val method = METHOD.find(line)?.groupValues?.get(1)?.uppercase() ?: return null
                    if (method != "NONE") {
                        // 只接 AES-128：分片按密文原样搬运，密钥也代理到本机。
                        if (method != "AES-128") return null
                        val uri = URI_ATTR.find(line)?.groupValues?.get(1) ?: return null
                        val upstream = resolve(baseUrl, uri)
                        if (upstream !in keys) keys.add(upstream)
                        encrypted = true
                    }
                    lines.add(line)
                }

                line.startsWith("#EXTINF:") -> {
                    pending = line.removePrefix("#EXTINF:").substringBefore(',').toDoubleOrNull() ?: -1.0
                    lines.add(line)
                }

                line.startsWith("#") -> lines.add(line)

                else -> {
                    if (pending < 0.0) return null
                    urls.add(resolve(baseUrl, line))
                    durs.add(pending)
                    pending = -1.0
                    lines.add(SEG_MARK)
                }
            }
        }
        if (urls.isEmpty() || urls.size != durs.size) return null
        return MediaPlaylist(baseUrl, urls, durs, keys, encrypted, lines)
    }

    private fun buildPlaylist(media: MediaPlaylist, localBase: String): String = buildString {
        append("#EXTM3U\n#EXT-X-VERSION:3\n")
        var index = 0
        for (line in media.lines) {
            when {
                line == SEG_MARK -> {
                    append("/seg/").append(index).append(".ts\n")
                    index += 1
                }

                line.startsWith("#EXTM3U") || line.startsWith("#EXT-X-VERSION:") -> Unit

                line.startsWith("#EXT-X-KEY:") -> append(localKeyLine(line, media, localBase)).append('\n')

                else -> append(line).append('\n')
            }
        }
    }

    private fun localKeyLine(line: String, media: MediaPlaylist, localBase: String): String {
        val method = METHOD.find(line)?.groupValues?.get(1)?.uppercase() ?: return line
        if (method != "AES-128") return line
        val match = URI_ATTR.find(line) ?: return line
        val upstream = resolve(media.baseUrl, match.groupValues[1])
        val keyIndex = media.keys.indexOf(upstream)
        if (keyIndex < 0) return line
        return line.replaceRange(match.range, "URI=\"$localBase/key/$keyIndex\"")
    }

    // ---- 分片 ----

    /// 播放器要第 index 片：定预取窗口；拖到远处时直接跳过去，不补中间那几百片。
    /// 播放器回头要一片被淘汰的旧片时，只由 `awaitSegment` 单独补这一片——
    /// 不能把 `nextFetch` 拉回去，否则 worker 会把刚删掉的整段重新下一遍，形成
    /// 「下载 → 淘汰 → 重下」的死循环，把上游单连接彻底占满。
    private fun demand(index: Int) {
        synchronized(lock) {
            playIndex = index
            horizon = index + LOOKAHEAD
            if (index > nextFetch + 4) nextFetch = index
        }
    }

    private fun fetchLoop() {
        while (running.get()) {
            val index = synchronized(lock) {
                if (!running.get()) return
                var i = nextFetch
                while (i < segments.size && (files.containsKey(i) || failed.contains(i) || jobs.containsKey(i))) i++
                nextFetch = i
                if (i >= segments.size || i > horizon) {
                    -1
                } else {
                    jobs[i] = CountDownLatch(1)
                    nextFetch = i + 1
                    i
                }
            }
            if (index < 0) {
                runCatching { Thread.sleep(200) }
                continue
            }
            download(index)
        }
    }

    private fun download(index: Int) {
        synchronized(lock) {
            if (files.containsKey(index) || failed.contains(index)) {
                jobs.remove(index)?.countDown()
                return
            }
        }
        val part = File(dir, "$index.part")
        val target = File(dir, "$index.ts")
        var attempt = 0
        var ok = false
        var why = ""
        // 源站偶发 5xx / 掐连接 / 返回一个 200 的错误页：整片就因为这一分钟播不过去不值得。
        // 同片重试 2 次（间隔 1 秒），仍失败才标死；标死后由播放器报错、外层重装 relay 时再整批重来。
        while (!ok && attempt <= SEGMENT_RETRIES && running.get()) {
            why = ""
            ok = runCatching {
                dir.mkdirs()
                val connection = open(segments[index])
                try {
                    if (connection.responseCode !in 200..299) error("HTTP ${connection.responseCode}")
                    connection.inputStream.use { raw ->
                        val input = raw.buffered(COPY_BUFFER)
                        // 先验一下是不是 TS：这些源在限流 / 防盗链时会给 200 + 一段 HTML，
                        // 直接落盘就会变成播放器的“Cannot find sync byte”并整只流重装。
                        // AES-128 的分片是密文，不能查 0x47 同步字节，只拦明显的 HTML 错误页。
                        val head = ByteArray(TS_PROBE_BYTES)
                        var read = 0
                        while (read < head.size) {
                            val got = input.read(head, read, head.size - read)
                            if (got <= 0) break
                            read += got
                        }
                        if (!looksLikePayload(head, read)) {
                            error(String.format(Locale.US, "不是 TS（首字节 0x%02X）", head[0].toInt() and 0xFF))
                        }
                        part.outputStream().use { output ->
                            output.write(head, 0, read)
                            input.copyTo(output, COPY_BUFFER)
                        }
                    }
                } finally {
                    runCatching { connection.disconnect() }
                }
                if (part.length() <= 0L) error("空分片")
                if (!part.renameTo(target)) error("落盘失败")
            }.onFailure { why = it.message.orEmpty().take(60) }.isSuccess
            if (!ok) {
                runCatching { part.delete() }
                attempt += 1
                if (attempt <= SEGMENT_RETRIES) {
                    relayLog("分片 $index 重试 $attempt/$SEGMENT_RETRIES · $why")
                    runCatching { Thread.sleep(1_000) }
                } else {
                    relayLog("分片 $index 放弃 · $why")
                }
            }
        }
        synchronized(lock) {
            if (ok) {
                files[index] = target
                failed.remove(index)
            } else {
                failed.add(index)
                runCatching { part.delete() }
            }
            jobs.remove(index)?.countDown()
            if (ok) {
                fetched += 1
                // 只留播放头附近：整片 1.3GB 全落盘没必要，也占手机存储。
                // 淘汰基准必须是播放头（playIndex），不是刚下完的预取游标：
                // 预取窗口 48 片（≈141s）比播放器缓冲（40s）深，按游标删就会把
                // 播放器马上要读的片删掉，播放器再按需重下 1.5~2.4s/片，缓冲永远攒不起来。
                val keepFrom = playIndex - KEEP_BEHIND
                files.keys.filter { it < keepFrom }.forEach { old ->
                    files.remove(old)?.delete()
                }
                if (fetched == 1 || fetched % 30 == 0) {
                    relayLog("已下 $fetched/${segments.size} 片 · 播放头 $playIndex")
                }
            }
        }
    }

    /// HLS 的 TS 分片每 188 字节一个同步字节 0x47；错位的（HTML 错误页 / 加密垃圾）一律判失败。
    /// 取 0/188/376 三个采样点，至少命中两个才算 TS，避免把偶然含 0x47 的错误页当成片子。
    private fun looksLikePayload(head: ByteArray, read: Int): Boolean {
        if (read <= 0) return false
        if (encrypted) {
            // 密文没有固定特征，只拦最常见的 200 + HTML / JSON 错误页。
            val ascii = String(head, 0, minOf(read, 16), Charsets.ISO_8859_1).trimStart()
            return !(ascii.startsWith("<") || ascii.startsWith("{"))
        }
        if (read < TS_SYNC_OFFSETS.last() + 1) return (head[0].toInt() and 0xFF) == 0x47
        return TS_SYNC_OFFSETS.count { (head[it].toInt() and 0xFF) == 0x47 } >= 2
    }

    /// AES-128 密钥：按需向上游取一次，16 字节以内不做缓存也不算命中。
    private fun keyBytes(index: Int): ByteArray? {
        synchronized(lock) { keyCache[index]?.let { return it } }
        val bytes = runCatching {
            val connection = open(keys[index])
            try {
                if (connection.responseCode !in 200..299) error("HTTP ${connection.responseCode}")
                connection.inputStream.use { it.readBytes() }
            } finally {
                runCatching { connection.disconnect() }
            }
        }.getOrNull() ?: return null
        if (bytes.size != 16) return null
        synchronized(lock) { keyCache[index] = bytes }
        return bytes
    }

    /// 本机取第 index 片：已下好直接给文件；正在下就等；没人下就当前线程下一片。
    private fun awaitSegment(index: Int): File? {
        var mine = false
        var latch: CountDownLatch? = null
        synchronized(lock) {
            files[index]?.takeIf { it.exists() }?.let { return it }
            if (failed.contains(index)) return null
            val existing = jobs[index]
            if (existing != null) {
                latch = existing
            } else {
                jobs[index] = CountDownLatch(1)
                mine = true
            }
        }
        if (mine) download(index) else runCatching { latch?.await(SEGMENT_WAIT_SECONDS, TimeUnit.SECONDS) }
        return synchronized(lock) { files[index]?.takeIf { it.exists() } }
    }

    // ---- 本机 HTTP ----

    private fun acceptLoop(socket: ServerSocket) {
        while (running.get()) {
            val client = runCatching { socket.accept() }.getOrNull() ?: break
            thread(name = "VodRelayServe", isDaemon = true) {
                runCatching { serve(client) }
                runCatching { client.close() }
            }
        }
    }

    private fun serve(client: Socket) {
        client.soTimeout = 8_000
        val input = client.getInputStream().bufferedReader()
        val requestLine = input.readLine().orEmpty()
        if (requestLine.isEmpty()) return
        while (true) {
            val line = input.readLine() ?: break
            if (line.isEmpty()) break
        }
        val parts = requestLine.split(' ')
        val method = parts.getOrNull(0).orEmpty()
        val path = parts.getOrNull(1).orEmpty()
        val out = client.getOutputStream()
        when {
            path.startsWith("/p.m3u8") -> {
                writeHead(out, 200, "application/vnd.apple.mpegurl", playlistBytes.size.toLong())
                if (method != "HEAD") out.write(playlistBytes)
            }

            path.startsWith("/seg/") -> {
                val index = path.removePrefix("/seg/").substringBefore('.').toIntOrNull()
                if (index == null || index !in segments.indices) {
                    writeHead(out, 404, "text/plain; charset=utf-8", 0)
                } else {
                    demand(index)
                    val file = awaitSegment(index)
                    if (file == null) {
                        writeHead(out, 502, "text/plain; charset=utf-8", 0)
                    } else {
                        writeHead(out, 200, "video/mp2t", file.length())
                        if (method != "HEAD") {
                            file.inputStream().use { it.copyTo(out, COPY_BUFFER) }
                        }
                    }
                }
            }

            path.startsWith("/key/") -> {
                // AES-128 的密钥也走本机，播放器按原逻辑解密，relay 不碰密钥内容。
                val index = path.removePrefix("/key/").substringBefore('?').toIntOrNull()
                val bytes = if (index == null || index !in keys.indices) null else keyBytes(index)
                if (bytes == null) {
                    writeHead(out, 502, "text/plain; charset=utf-8", 0)
                } else {
                    writeHead(out, 200, "application/octet-stream", bytes.size.toLong())
                    if (method != "HEAD") out.write(bytes)
                }
            }

            else -> writeHead(out, 404, "text/plain; charset=utf-8", 0)
        }
        out.flush()
    }

    private fun writeHead(out: java.io.OutputStream, status: Int, type: String, length: Long) {
        val head = "HTTP/1.1 $status OK\r\nContent-Type: $type\r\nContent-Length: $length\r\n" +
            "Connection: close\r\nAccept-Ranges: none\r\n\r\n"
        out.write(head.toByteArray(Charsets.UTF_8))
    }

    // ---- 上游 ----

    private fun fetchText(url: String): String {
        val connection = open(url)
        try {
            if (connection.responseCode !in 200..299) error("HTTP ${connection.responseCode}")
            return connection.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
        } finally {
            runCatching { connection.disconnect() }
        }
    }

    private fun open(url: String): HttpURLConnection =
        (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 6_000
            // 与播放器的点播 read timeout（15s）对齐：本机不能让播放器等 20 秒才拿到失败。
            readTimeout = 10_000
            instanceFollowRedirects = true
            setRequestProperty("Accept-Encoding", "identity")
            headers.forEach { (key, value) ->
                if (!RESTRICTED_HEADERS.any { it.equals(key, ignoreCase = true) }) {
                    runCatching { setRequestProperty(key, value) }
                }
            }
        }

    private fun resolve(base: String, reference: String): String =
        runCatching { URI(base).resolve(reference).toString() }.getOrDefault(reference)

    private companion object {
        const val PARALLEL = 5
        /// 预取窗口：约 48 片 ≈ 96 秒。播放器自身缓冲 40 秒，窗口必须比它更深，
        /// 否则每次都是「要用了才开始下」，本机读到的还是 1.7 秒一片的原始速度。
        const val LOOKAHEAD = 48
        const val KEEP_BEHIND = 8
        /// 分片失败重试 2 次（间隔 1 秒）；源站偶发 5xx 不该让整分钟播不过去。
        const val SEGMENT_RETRIES = 2
        /// 等别的线程下同一片的上限：必须小于播放器 read timeout（15s），否则等也是白等。
        const val SEGMENT_WAIT_SECONDS = 10L
        /// 校验 TS 同步字节时预读的字节数（3 个 188 字节包）。
        const val TS_PROBE_BYTES = 377
        val TS_SYNC_OFFSETS = intArrayOf(0, 188, 376)
        const val COPY_BUFFER = 64 * 1024
        const val MAX_BANDWIDTH = 4_500_000
        /// 手机屏通常 1080p：选档先看分辨率，超过这个高度的一律不选（除非整份清单只有 4K）。
        const val MAX_HEIGHT = 1080
        val BANDWIDTH = Regex("BANDWIDTH=(\\d+)")
        val RESOLUTION = Regex("RESOLUTION=(\\d+)x(\\d+)")
        val METHOD = Regex("METHOD=([A-Za-z0-9-]+)")
        val URI_ATTR = Regex("URI=\"([^\"]*)\"")
        /// 清单里被替换成分片占位符的标记：构建本机清单时按出现顺序换成 /seg/N.ts。
        const val SEG_MARK = "#__LUMA_SEG__"
        val RESTRICTED_HEADERS = listOf("Host", "Content-Length", "Connection", "Accept-Encoding")
    }
}

/// 手机端没有 TV 的诊断面板：统一走 Logcat，tag 固定便于 adb 过滤。
private fun relayLog(message: String) {
    android.util.Log.i("LumaRelay", message)
}