package ai.luma.android.mobile

import android.app.Application
import coil.ImageLoader
import coil.ImageLoaderFactory
import coil.disk.DiskCache
import java.io.File

/// 应用级图片加载器（从 TV 端缓存策略移植）：
/// - 磁盘缓存放 `noBackupFilesDir`，系统「清理缓存」不会整份清掉，卸载才消失；
/// - 不遵守源站的 `Cache-Control`：少数图床写 `no-cache`，默认策略下永远不进盘，
///   一断网海报和剧照就全空；
/// - 统一 120ms 淡入，与播放器 / 图库的观感一致。
class LumaApplication : Application(), ImageLoaderFactory {

    override fun newImageLoader(): ImageLoader = ImageLoader.Builder(this)
        .diskCache {
            DiskCache.Builder()
                .directory(File(noBackupFilesDir, "image_cache"))
                .maxSizePercent(0.03)
                .build()
        }
        .respectCacheHeaders(false)
        .crossfade(120)
        .build()
}