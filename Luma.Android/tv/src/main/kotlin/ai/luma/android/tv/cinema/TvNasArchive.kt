package ai.luma.android.tv.cinema

import ai.luma.android.tv.SmbAccess
import ai.luma.android.tv.data.TvDiag
import ai.luma.android.tv.data.TvPrefs
import ai.luma.android.tv.local.LocalSecretStore
import ai.luma.android.tv.local.LocalSource
import ai.luma.android.tv.local.LocalSourceKind
import ai.luma.android.tv.local.LocalSourceStore
import android.content.Context
import coil.Coil
import coil.EventListener
import coil.request.ImageRequest
import coil.request.SuccessResult
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import java.security.MessageDigest

/// 图片冷归档：本机 Coil 缓存负责热图，NAS（SMB）负责冷图。
///
/// - 每张图第一次加载成功 / 预取完成后，后台写一份到 `共享/Luma/Images`；
/// - 本机缓存被 LRU 淘汰后，下次再要这张图时先查 NAS 索引，命中就直接从 NAS 读，不再走公网；
/// - 索引只记「哪些 URL 已归档」，NAS 离线时不会每张图都去撞一次连接。
object TvNasArchive {

    private const val ARCHIVE_DIR = "Luma/Images"
    private const val PREFS = "luma.tv.image.archive"
    private const val INDEX_PREFIX = "i:"
    private const val FAILURE_COOLDOWN_MS = 60_000L
    private const val SUCCESS_LOG_GAP_MS = 10 * 60_000L

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val lock = Any()
    /// 最多同时开 2 个归档任务：避免一屏几十张图同时打开 SMB 连接 / 本地快照。
    private val archiveGate = Semaphore(2)

    private var access: SmbAccess? = null
    private var accessKey: String = ""
    private var lastFailureAt = 0L
    private var lastSuccessLogAt = 0L
    private var archivedSinceLog = 0
    private var index: MutableMap<String, Long>? = null

    /// 可用的网络存储来源：只列 SMB（NAS）。WebDAV 目前只有移动端，电视端不混进来。
    fun sources(context: Context): List<LocalSource> =
        runCatching {
            LocalSourceStore(context).all().filter {
                it.kind == LocalSourceKind.SMB &&
                    it.enabled &&
                    it.host.isNotBlank() &&
                    it.share.isNotBlank()
            }
        }.getOrDefault(emptyList())

    fun selectedSource(context: Context): LocalSource? {
        val id = TvPrefs(context).imageNasSourceId
        return sources(context).firstOrNull { it.id == id } ?: sources(context).firstOrNull()
    }

    fun enabled(context: Context): Boolean {
        val prefs = TvPrefs(context)
        return prefs.imageNasEnabled && prefs.imageNasSourceId.isNotBlank()
    }

    fun count(context: Context): Int = readIndex(context).size

    fun bytes(context: Context): Long = readIndex(context).values.sum()

    fun clearIndex(context: Context) {
        synchronized(lock) {
            index = mutableMapOf()
            context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit().clear().apply()
        }
    }

    /// 这张图是否已经在 NAS 上（索引命中，不发起网络请求）。
    fun archived(context: Context, url: String): Boolean =
        readIndex(context).containsKey(hash(url))

    /// 从 NAS 读原图；索引没有、NAS 不可用、或命中失败都返回 null，让调用方回退到网络。
    fun read(context: Context, url: String): ByteArray? {
        if (!enabled(context)) return null
        if (!archived(context, url)) return null
        if (coolingDown()) return null
        val source = selectedSource(context) ?: return null
        val access = accessOrNull(context, source) ?: return null
        return synchronized(lock) {
            val result = runCatching { access.read(pathFor(source, url)) }
            val bytes = result.getOrNull()
            if (bytes == null || bytes.isEmpty()) {
                markFailure(access, "从 NAS 读回失败：${reasonOf(result)}")
                null
            } else {
                bytes
            }
        }
    }

    /// 后台归档：不阻塞当前图片显示。已经在索引里的直接跳过。
    fun archiveAsync(context: Context, url: String, bytes: ByteArray) {
        if (bytes.isEmpty() || !enabled(context) || archived(context, url)) return
        val app = context.applicationContext
        scope.launch { archiveGate.withPermit { archiveNow(app, url, bytes) } }
    }

    /// Coil 加载成功后从本地磁盘缓存拿原图再归档，避免为了归档再走一遍公网。
    fun archiveFromCoil(context: Context, url: String, diskCacheKey: String?) {
        if (diskCacheKey.isNullOrBlank() || !enabled(context) || archived(context, url)) return
        val app = context.applicationContext
        scope.launch {
            archiveGate.withPermit {
                val loader = runCatching { Coil.imageLoader(app) }.getOrNull() ?: return@withPermit
                val snapshot = runCatching { loader.diskCache?.openSnapshot(diskCacheKey) }.getOrNull()
                    ?: return@withPermit
                val bytes = runCatching {
                    snapshot.data.toFile().readBytes()
                }.getOrNull() ?: run {
                    runCatching { snapshot.close() }
                    return@withPermit
                }
                runCatching { snapshot.close() }
                archiveNow(app, url, bytes)
            }
        }
    }

    private fun archiveNow(context: Context, url: String, bytes: ByteArray) {
        if (bytes.size < 1024 || archived(context, url) || coolingDown()) return
        val source = selectedSource(context) ?: return
        val access = accessOrNull(context, source) ?: return
        synchronized(lock) {
            if (archived(context, url)) return
            val result = runCatching { access.write(pathFor(source, url), bytes) }
            if (result.isSuccess) {
                val next = readIndex(context).toMutableMap()
                next[hash(url)] = bytes.size.toLong()
                index = next
                val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                prefs.edit().putLong(INDEX_PREFIX + hash(url), bytes.size.toLong()).apply()
                noteArchived(bytes.size)
            } else {
                markFailure(access, "写入 ${source.name} 失败：${reasonOf(result)}")
            }
        }
    }

    private fun accessOrNull(context: Context, source: LocalSource): SmbAccess? {
        if (coolingDown()) return null
        val password = runCatching {
            LocalSecretStore(context).get(source.id, "password").orEmpty()
        }.getOrDefault("")
        val key = listOf(source.id, source.host, source.share, source.user, password).joinToString("|")
        access?.takeIf { accessKey == key }?.let { return it }
        runCatching { access?.close() }
        access = null
        accessKey = key
        return runCatching {
            SmbAccess(source.host, source.share, source.user, password, timeoutSeconds = 6)
                .also { access = it }
        }.onFailure {
            lastFailureAt = System.currentTimeMillis()
            TvDiag.add(
                "图片归档",
                "连不上 ${source.name}（${source.host}/${source.share}）：${reasonOf(it)}；" +
                    "60 秒内图片走公网",
            )
        }.getOrNull()
    }

    private fun markFailure(access: SmbAccess, reason: String) {
        lastFailureAt = System.currentTimeMillis()
        runCatching { access.close() }
        if (this.access === access) {
            this.access = null
            accessKey = ""
        }
        TvDiag.add("图片归档", "$reason；60 秒内不再试，期间图片走公网")
    }

    /// 成功后按 10 分钟节流记一条，避免一屏几十张图把诊断日志刷满。
    private fun noteArchived(size: Int) {
        archivedSinceLog += 1
        val now = System.currentTimeMillis()
        if (now - lastSuccessLogAt < SUCCESS_LOG_GAP_MS) return
        lastSuccessLogAt = now
        TvDiag.add("图片归档", "已归档 $archivedSinceLog 张（最新 ${size / 1024} KB）")
        archivedSinceLog = 0
    }

    private fun reasonOf(error: Throwable): String =
        error.message?.takeIf { it.isNotBlank() } ?: error.javaClass.simpleName

    private fun reasonOf(result: Result<*>): String {
        val error = result.exceptionOrNull() ?: return "文件为空"
        return reasonOf(error)
    }

    private fun coolingDown(): Boolean =
        System.currentTimeMillis() - lastFailureAt < FAILURE_COOLDOWN_MS

    private fun pathFor(source: LocalSource, url: String): String {
        val root = source.rootPath.trim().trim('/')
        val dir = if (root.isEmpty()) ARCHIVE_DIR else "$root/$ARCHIVE_DIR"
        return "$dir/${hash(url)}.img"
    }

    private fun readIndex(context: Context): Map<String, Long> {
        index?.let { return it }
        synchronized(lock) {
            index?.let { return it }
            val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val map = mutableMapOf<String, Long>()
            prefs.all.forEach { (key, value) ->
                if (!key.startsWith(INDEX_PREFIX)) return@forEach
                val size = (value as? Long) ?: return@forEach
                if (size > 0) map[key.removePrefix(INDEX_PREFIX)] = size
            }
            index = map
            return map
        }
    }

    private fun hash(url: String): String = runCatching {
        MessageDigest.getInstance("SHA-1").digest(url.toByteArray())
            .joinToString("") { "%02x".format(it.toInt() and 0xFF) }
    }.getOrDefault(url.hashCode().toUInt().toString(16))

    /// Coil 每张图加载成功后触发：把原图归档到 NAS。File（豆瓣已落盘）不在这里处理。
    fun eventListener(context: Context): EventListener {
        val app = context.applicationContext
        return object : EventListener {
            override fun onSuccess(request: ImageRequest, result: SuccessResult) {
                val url = request.data as? String ?: return
                if (!url.startsWith("http://", true) && !url.startsWith("https://", true)) return
                archiveFromCoil(app, url, request.diskCacheKey)
            }
        }
    }
}