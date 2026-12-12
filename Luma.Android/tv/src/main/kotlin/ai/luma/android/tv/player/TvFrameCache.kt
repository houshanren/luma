package ai.luma.android.tv.player

import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.SurfaceView
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/// 「观感」页要看的必须是**正在播的那一帧**，不是画出来的样张。
///
/// 播放层每隔一会儿检查一次 `wanted`：有请求就从 SurfaceView 抓一帧（PixelCopy，API 24+），
/// 缩到 1280 宽存起来；观感页拿到它再用同一套调色矩阵分屏对比。
object TvFrameCache {

    /// 用 Compose 状态存：抓到之后观感页会自动重画，不用自己轮询。
    var frame: Bitmap? by mutableStateOf(null)
        private set

    var capturing: Boolean by mutableStateOf(false)
        private set

    @Volatile
    private var wanted: Boolean = false

    fun request() {
        wanted = true
    }

    fun consumeRequest(): Boolean {
        if (!wanted) return false
        wanted = false
        return true
    }

    fun publish(bitmap: Bitmap) {
        frame = bitmap
        capturing = false
        android.util.Log.i("LumaPlay", "抓帧 ${bitmap.width}x${bitmap.height}")
    }

    fun markCapturing() {
        capturing = true
    }

    /// 抓一帧并按 `maxWidth` 缩小，交给调用方自己保存。
    /// 进度条拖动的帧预览用它：不进全局缓存，也不会触发观感页重画。
    fun captureScaled(surfaceView: SurfaceView, maxWidth: Int, onDone: (Bitmap?) -> Unit) {
        val width = surfaceView.width
        val height = surfaceView.height
        if (width <= 0 || height <= 0) {
            onDone(null)
            return
        }
        val outW = minOf(width, maxWidth)
        val outH = (height * (outW.toFloat() / width)).toInt().coerceAtLeast(1)
        val bitmap = runCatching { Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888) }.getOrNull()
        if (bitmap == null) {
            onDone(null)
            return
        }
        runCatching {
            PixelCopy.request(
                surfaceView,
                bitmap,
                { result -> onDone(if (result == PixelCopy.SUCCESS) bitmap else null) },
                Handler(Looper.getMainLooper()),
            )
        }.onFailure { onDone(null) }
    }

    /// 从 SurfaceView 抓一帧。回调在主线程，结果直接进缓存。
    fun capture(surfaceView: SurfaceView, onDone: (Boolean) -> Unit = {}) {
        val width = surfaceView.width
        val height = surfaceView.height
        if (width <= 0 || height <= 0) {
            capturing = false
            onDone(false)
            return
        }
        // 缩到 1280 宽：观感页的预览最大也就这么大，省一半内存。
        val scale = 1280f / width
        val outW = if (scale < 1f) 1280 else width
        val outH = (height * (outW.toFloat() / width)).toInt().coerceAtLeast(1)
        val bitmap = runCatching {
            Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
        }.getOrNull() ?: run {
            capturing = false
            onDone(false)
            return
        }
        markCapturing()
        runCatching {
            PixelCopy.request(
                surfaceView,
                bitmap,
                { result ->
                    if (result == PixelCopy.SUCCESS) {
                        publish(bitmap)
                        onDone(true)
                    } else {
                        capturing = false
                        onDone(false)
                    }
                },
                Handler(Looper.getMainLooper()),
            )
        }.onFailure {
            capturing = false
            onDone(false)
        }
    }
}