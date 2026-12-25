package ai.luma.android.mobile

import java.io.File
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URI
import java.net.URL
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/// 直播慢线自救（移植自 TV 端）：把 HLS 直播清单换成本机地址，分片按 HTTP Range 拆成 3 段并发下。
///
/// 依据（TV 端 Sony BRAVIA 实测，2026-12-13）：CCTV 这条 IPTV 线是 5 秒 / 5.5MB 分片（≈8.8Mbps），
/// 单连接实测只有 0.9~1.4MB/s（7~11Mbps），刚好卡在码率上下——缓冲永远攒不起来，几秒一卡；
/// 同一分片拆 3 段并发实测 2.0s 下完（≈2.7MB/s），缓冲才开始增长。手机网络同理。
///
/// 只接管「未加密、未分片（无 EXT-X-MAP / BYTERANGE）的直播 HLS」；其余 `start()` 返回 null，
/// 调用方按原地址直连。
class LiveHlsRelay(
    private val cacheRoot: File,
    private val sourceUrl: String,
    private val headers: Map<String, String>,
) : Relay {

    private val lock = Any()
    private val running = java.util.concurrent.atomic.AtomicBoolean(false)
    /// 启动途中就被切台停掉：start() 开端口后再自检一次，避免留下孤儿 socket / 线程。
    private val stopped = java.util.concurrent.atomic.AtomicBoolean(false)
    override var localUrl: String? = null
        private set
    private val files = HashMap<Long, File>()
    private val jobs = HashSet<Long>()
    private val failed = HashSet<Long>()
    /// 分片 URL → 全局序号。序号单调递增，播放器看到的 EXT-X-MEDIA-SEQUENCE 才不会倒退。
    private val seqOf = HashMap<String, Long>()
    private val urlOf = HashMap<Long, String>()
    private var nextSeq = 0L
    private var targetDuration = 6
    private var playlistBytes: ByteArray = ByteArray(0)
    private var windowCount = 0
    private var lastRefreshAt = 0L
    private var server: ServerSocket? = null
    private val dir = File(cacheRoot, "live-" + System.nanoTime())

    /// 起成功后返回本机清单地址；不满足接管条件时返回 null。
    fun start(): String? {
        if (!refresh()) return null
        if (stopped.get()) return null
        runCatching {
            dir.mkdirs()
            cacheRoot.listFiles()?.forEach { old ->
                val born = old.name.substringAfter('-').toLongOrNull() ?: 0L
                if (old != dir && System.nanoTime() - born > 30L * 60 * 1_000_000_000L) {
                    old.deleteRecursively()
                }
            }
        }
        val socket = runCatching { ServerSocket(0, 16, InetAddress.getByName("127.0.0.1")) }.getOrNull() ?: return null
        server = socket
        if (stopped.get()) {
            runCatching { socket.close() }
            server = null
            return null
        }
        running.set(true)
        thread(name = "LiveRelayAccept", isDaemon = true) { acceptLoop(socket) }
        localUrl = "http://127.0.0.1:${socket.localPort}/live.m3u8"
        relayLog("直播接管 · ${playlistSegments()} 片窗 · 3 段并发 · port=${socket.localPort}")
        return localUrl
    }

    override fun stop() {
        stopped.set(true)
        running.set(false)
        localUrl = null
        runCatching { server?.close() }
        server = null
        runCatching {
            thread(name = "LiveRelayCleanup", isDaemon = true) { dir.deleteRecursively() }
        }
    }

    private fun playlistSegments(): Int = synchronized(lock) { windowCount }

    // ---- 清单 ----

    private data class Entry(val url: String, val dur: Double, val tags: List<String>)

    private fun refresh(): Boolean {
        val text = runCatching { fetchText(sourceUrl) }.getOrNull() ?: return false
        // 带 ENDLIST 的其实是点播录像伪装成直播：改写后会让播放器一直在「直播」里循环，
        // 直接放回原地址（播放器自己会按 VOD 处理）。
        if (text.contains("#EXT-X-ENDLIST")) return false
        if (text.contains("#EXT-X-MAP") || text.contains("#EXT-X-BYTERANGE")) return false
        if (text.contains("#EXT-X-KEY") && !text.contains("#EXT-X-KEY:METHOD=NONE")) return false
        val entries = parse(text) ?: return false
        if (entries.isEmpty()) return false
        synchronized(lock) {
            val seqs = entries.map { entry ->
                val seq = seqOf.getOrPut(entry.url) {
                    val fresh = nextSeq
                    nextSeq += 1
                    urlOf[fresh] = entry.url
                    fresh
                }
                Triple(entry, seq, entry.tags)
            }
            targetDuration = parseTarget(text)
            windowCount = seqs.size
            playlistBytes = buildPlaylist(seqs).toByteArray(Charsets.UTF_8)
            lastRefreshAt = android.os.SystemClock.elapsedRealtime()
            // 上游偶发掐连接会让某片失败；每次刷新清单都给一次重试机会，别把分片做成永久 502。
            failed.clear()
            // 只留最近 3 个分片：一场直播几小时，不能攒满手机存储。
            val first = seqs.first().second
            files.keys.filter { it < first - 3 }.forEach { old ->
                files.remove(old)?.delete()
            }
            failed.removeAll { it < first - 3 }
            urlOf.keys.filter { it < first - 12 }.forEach { urlOf.remove(it) }
        }
        return true
    }

    private fun parse(text: String): List<Entry>? {
        val out = mutableListOf<Entry>()
        val pendingTags = mutableListOf<String>()
        var dur = -1.0
        for (raw in text.lineSequence()) {
            val line = raw.trim()
            if (line.isEmpty()) continue
            when {
                line.startsWith("#EXTINF:") -> {
                    dur = line.removePrefix("#EXTINF:").substringBefore(',').toDoubleOrNull() ?: -1.0
                }

                line.startsWith("#EXT-X-DISCONTINUITY") -> pendingTags.add(line)

                line.startsWith("#EXT-X-PROGRAM-DATE-TIME") -> pendingTags.add(line)

                line.startsWith("#") -> Unit

                else -> {
                    if (dur < 0.0) return null
                    val url = runCatching { URI(sourceUrl).resolve(line).toString() }.getOrDefault(line)
                    out.add(Entry(url, dur, pendingTags.toList()))
                    pendingTags.clear()
                    dur = -1.0
                }
            }
        }
        return out
    }

    private fun parseTarget(text: String): Int =
        TARGET.find(text)?.groupValues?.get(1)?.toIntOrNull()?.coerceIn(1, 30) ?: 6

    private fun buildPlaylist(seqs: List<Triple<Entry, Long, List<String>>>): String = buildString {
        append("#EXTM3U\n#EXT-X-VERSION:3\n")
        append("#EXT-X-TARGETDURATION:").append(targetDuration).append('\n')
        append("#EXT-X-MEDIA-SEQUENCE:").append(seqs.first().second).append('\n')
        for ((entry, seq, tags) in seqs) {
            tags.forEach { append(it).append('\n') }
            append("#EXTINF:").append(String.format(java.util.Locale.US, "%.3f", entry.dur)).append(",\n")
            append("/seg/").append(seq).append(".ts\n")
        }
    }

    // ---- 分片 ----

    /// 本机取第 seq 片：有就直出，没有就现下（3 段并发 Range）。
    private fun awaitSegment(seq: Long): File? {
        synchronized(lock) {
            files[seq]?.takeIf { it.exists() }?.let { return it }
            if (failed.contains(seq) || jobs.contains(seq)) return null
            jobs.add(seq)
        }
        val file = try {
            download(seq)
        } finally {
            synchronized(lock) { jobs.remove(seq) }
        }
        if (file == null) synchronized(lock) { failed.add(seq) }
        return file
    }

    private fun download(seq: Long): File? {
        val url = synchronized(lock) { urlOf[seq] } ?: run {
            relayLog("直播分片 $seq 失败 · 清单里没有这个序号")
            return null
        }
        dir.mkdirs()
        val target = File(dir, "$seq.ts")
        val total = probeLength(url)
        var why = ""
        val splitError = if (total != null && total > MIN_SPLIT_BYTES) downloadSplit(url, total, target, seq) else null
        val ok = when {
            splitError == null && total != null && total > MIN_SPLIT_BYTES -> true
            // 拆段失败（服务器不支持 Range / 单段 404）：整片直下一次再判。
            else -> runCatching { downloadWhole(url, target) }
                .onFailure { why = it.message.orEmpty().take(60) }
                .isSuccess
        }
        if (!ok) {
            // 502 之前是哑的：把原因落到日志里，下次一眼能看出是源失效还是 Range 不支持。
            val detail = listOfNotNull(splitError?.let { "拆段: $it" }, why.ifEmpty { null }).joinToString(" / ")
            relayLog("直播分片 $seq 失败 · ${detail.ifEmpty { "取不到分片" }}")
            runCatching { target.delete() }
            return null
        }
        if (!target.exists() || target.length() <= 0L) {
            runCatching { target.delete() }
            relayLog("直播分片 $seq 失败 · 落盘为空")
            return null
        }
        synchronized(lock) {
            files[seq] = target
            failed.remove(seq)
        }
        return target
    }

    private fun downloadWhole(url: String, target: File) {
        val connection = open(url)
        try {
            if (connection.responseCode !in 200..299) error("HTTP ${connection.responseCode}")
            connection.inputStream.use { input ->
                target.outputStream().use { output -> input.copyTo(output, COPY_BUFFER) }
            }
        } finally {
            runCatching { connection.disconnect() }
        }
    }

    /// 成功返回 null，失败返回原因（用于回退整片下载 + 日志）。
    private fun downloadSplit(url: String, total: Long, target: File, seq: Long): String? {
        val count = PARTS
        val step = (total + count - 1) / count
        val partFiles = (0 until count).map { File(dir, "$seq.$it.part") }
        val latch = CountDownLatch(count)
        val errors = arrayOfNulls<String>(count)
        for (i in 0 until count) {
            val from = i * step
            val to = minOf(from + step - 1, total - 1)
            thread(name = "LiveRelayPart$i", isDaemon = true) {
                errors[i] = runCatching { fetchRange(url, from, to, partFiles[i]) }
                    .fold({ null }, { it.message.orEmpty().take(40) })
                latch.countDown()
            }
        }
        runCatching { latch.await(SEGMENT_WAIT_SECONDS, TimeUnit.SECONDS) }
        val failure = errors.filterNotNull().firstOrNull()
        if (failure != null) {
            partFiles.forEach { runCatching { it.delete() } }
            return failure
        }
        val joined = runCatching {
            target.outputStream().use { output ->
                partFiles.forEach { part ->
                    part.inputStream().use { it.copyTo(output, COPY_BUFFER) }
                }
            }
            target.length() == total
        }.getOrDefault(false)
        partFiles.forEach { runCatching { it.delete() } }
        return if (joined) null else "拼装长度不符"
    }

    private fun fetchRange(url: String, from: Long, to: Long, target: File) {
        val connection = open(url)
        try {
            connection.setRequestProperty("Range", "bytes=$from-$to")
            val code = connection.responseCode
            if (code != 206) error("HTTP $code 不支持 Range")
            target.outputStream().use { output ->
                connection.inputStream.use { it.copyTo(output, COPY_BUFFER) }
            }
        } finally {
            runCatching { connection.disconnect() }
        }
        if (target.length() != (to - from + 1)) error("分块长度不符")
    }

    /// 用 `Range: bytes=0-1` 探总长度（Content-Range）。不支持 Range 时返回 null。
    private fun probeLength(url: String): Long? = runCatching {
        val connection = open(url)
        try {
            connection.setRequestProperty("Range", "bytes=0-1")
            if (connection.responseCode != 206) return null
            val range = connection.getHeaderField("Content-Range").orEmpty()
            RANGE_TOTAL.find(range)?.groupValues?.get(1)?.toLongOrNull()
        } finally {
            runCatching { connection.disconnect() }
        }
    }.getOrNull()

    // ---- 本机 HTTP ----

    private fun acceptLoop(socket: ServerSocket) {
        while (running.get()) {
            val client = runCatching { socket.accept() }.getOrNull() ?: break
            thread(name = "LiveRelayServe", isDaemon = true) {
                runCatching { serve(client) }
                runCatching { client.close() }
            }
        }
    }

    private fun serve(client: Socket) {
        client.soTimeout = 30_000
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
            path.startsWith("/live.m3u8") -> {
                // 清单过期才回源：播放器每 target/2 秒来一次，别每次都打到上游。
                val stale = synchronized(lock) {
                    android.os.SystemClock.elapsedRealtime() - lastRefreshAt >= REFRESH_MIN_MS
                }
                if (stale) refresh()
                val body = synchronized(lock) { playlistBytes }
                writeHead(out, 200, "application/vnd.apple.mpegurl", body.size.toLong())
                if (method != "HEAD") out.write(body)
            }

            path.startsWith("/seg/") -> {
                val seq = path.removePrefix("/seg/").substringBefore('.').toLongOrNull()
                val file = if (seq == null) null else awaitSegment(seq)
                if (file == null) {
                    writeHead(out, 502, "text/plain; charset=utf-8", 0)
                } else {
                    writeHead(out, 200, "video/mp2t", file.length())
                    if (method != "HEAD") {
                        file.inputStream().use { it.copyTo(out, COPY_BUFFER) }
                    }
                }
            }

            else -> writeHead(out, 404, "text/plain; charset=utf-8", 0)
        }
        out.flush()
    }

    private fun writeHead(out: OutputStream, status: Int, type: String, length: Long) {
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
            readTimeout = 12_000
            instanceFollowRedirects = true
            setRequestProperty("Accept-Encoding", "identity")
            headers.forEach { (key, value) ->
                if (!RESTRICTED_HEADERS.any { it.equals(key, ignoreCase = true) }) {
                    runCatching { setRequestProperty(key, value) }
                }
            }
        }

    private companion object {
        const val PARTS = 3
        /// 小于 1.5MB 的分片不值得拆：探测 + 拼装的开销盖过收益。
        const val MIN_SPLIT_BYTES = 1_500_000L
        const val SEGMENT_WAIT_SECONDS = 20L
        const val REFRESH_MIN_MS = 800L
        const val COPY_BUFFER = 64 * 1024
        val TARGET = Regex("EXT-X-TARGETDURATION:\\s*(\\d+)")
        val RANGE_TOTAL = Regex("/(\\d+)\\s*$")
        val RESTRICTED_HEADERS = listOf("Host", "Content-Length", "Connection", "Accept-Encoding", "Range")
    }
}

/// 手机端没有 TV 的诊断面板：统一走 Logcat，tag 固定便于 adb 过滤。
private fun relayLog(message: String) {
    android.util.Log.i("LumaRelay", message)
}