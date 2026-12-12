package ai.luma.android.tv.cinema

import android.content.Context
import coil.Coil
import coil.request.CachePolicy
import coil.request.ImageRequest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.io.File

/// 图片落盘：详情页头图 / 剧照 / 人物头像 / 分集图，以及首页栏目海报，
/// 统一走 Coil 的磁盘缓存；豆瓣图床额外带 Referer 落到 `TvChartImage`。
///
/// 之前 Coil 的磁盘缓存放在 `cacheDir`，系统清理缓存或用户点「清理缓存」就整份没了，
/// 而且默认尊重源站的 `Cache-Control`，少数图床写 `no-cache` 就永远不进盘。
/// 现在：
/// - 目录改到 `noBackupFilesDir`（系统不会自动清，卸载才消失）；
/// - `respectCacheHeaders(false)`，源站不让缓存也存；
/// - 打开详情页后主动预取本片所有图（含未滑到的分集剧照、人物头像、推荐海报）。
object TvImageStore {

    /// Coil 磁盘缓存预算由设置决定（默认 4GB）；豆瓣图目录拿总预算的 1/4。
    fun maxBytes(context: Context): Long =
        ai.luma.android.tv.data.TvPrefs(context).imageCacheMb * 1024L * 1024L

    fun chartMaxBytes(context: Context): Long = maxBytes(context) / 4

    /// 单次详情预取的上限：超长剧集（几百集）也不会一次打几千个请求。
    private const val MAX_PREFETCH = 200

    fun directory(context: Context): File =
        File(context.noBackupFilesDir, "images").apply { if (!exists()) mkdirs() }

    /// 老版本把图存在 `cacheDir`：升级后第一次启动把整份目录搬到新位置，
    /// 已经下过的海报 / 剧照不用重下一遍。
    fun migrateLegacy(context: Context) {
        migrate(File(context.cacheDir, "image_cache"), directory(context))
        migrate(File(context.cacheDir, "chart-covers"), TvChartImage.directory(context))
    }

    private fun migrate(from: File, to: File) {
        if (!from.isDirectory) return
        if (to.isDirectory && to.listFiles()?.isNotEmpty() == true) return
        runCatching {
            to.deleteRecursively()
            to.parentFile?.mkdirs()
            if (!from.renameTo(to)) from.copyRecursively(to, overwrite = true)
            from.deleteRecursively()
        }
    }

    fun sizeBytes(context: Context): Long = dirBytes(directory(context))

    fun clear(context: Context) {
        runCatching { Coil.imageLoader(context).diskCache?.clear() }
        runCatching { directory(context).listFiles()?.forEach { it.deleteRecursively() } }
    }

    /// 详情页打开后调用：把这一部片会用到的图一次性拉进磁盘缓存。
    /// 走低优先级，不抢当前可见图的带宽；已经在盘里的图 Coil / TvChartImage 会直接跳过。
    suspend fun prefetch(context: Context, urls: Collection<String>) {
        val unique = urls.asSequence()
            .filter { it.isNotBlank() }
            .distinct()
            .take(MAX_PREFETCH)
            .toList()
        if (unique.isEmpty()) return
        android.util.Log.i("LumaImage", "预取 ${unique.size} 张（豆瓣 ${unique.count { it.contains("doubanio", true) }}）")

        val douban = unique.filter { it.contains("doubanio", true) }
        val remote = unique.filterNot { it.contains("doubanio", true) }
        val appContext = context.applicationContext

        withContext(Dispatchers.IO) {
            val loader = Coil.imageLoader(appContext)
            // 一张一张来，最多只占一个下载名额：正在看的图不会排在这 200 张后面干等。
            remote.forEach { url ->
                val request = ImageRequest.Builder(appContext)
                    .data(url)
                    // 预取只负责把原始字节写进磁盘缓存：不解码到内存，也不顶掉正在看的图。
                    .size(960, 540)
                    .memoryCachePolicy(CachePolicy.DISABLED)
                    .build()
                runCatching { loader.execute(request) }
                delay(60)
            }

            // 豆瓣图床要 Referer，Coil 的默认请求带不了头，继续用现成的落盘通道。
            // 并发压到 2：详情页本身还在加载元数据，不能把网络全占满。
            val gate = Semaphore(2)
            coroutineScope {
                douban.map { url ->
                    async {
                        gate.withPermit {
                            runCatching { TvChartImage.cached(appContext, url) }
                        }
                    }
                }.awaitAll()
            }
        }
    }

    private fun dirBytes(file: File): Long =
        if (!file.isDirectory) file.length() else file.listFiles()?.sumOf { dirBytes(it) } ?: 0L
}