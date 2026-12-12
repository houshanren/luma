package ai.luma.android.tv.player

import ai.luma.android.tv.data.TvPictureMode
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.graphics.Paint
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.delay
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

// ---------------------------------------------------------------- 观感样本

/// 与真实播放共用一套口径的画面调色矩阵：
/// - 原画：恒等
/// - 影院：略降饱和、抬对比、轻微暖调，暗场更沉
/// - 鲜艳：提饱和与亮度，日光场景更通透
private fun pictureMatrix(mode: TvPictureMode): ColorMatrix? = when (mode) {
    TvPictureMode.Off -> null
    TvPictureMode.Cinema -> gradeMatrix(saturation = 0.86f, contrast = 1.14f, rGain = 1.05f, gGain = 1.0f, bGain = 0.96f)
    TvPictureMode.Vivid -> gradeMatrix(saturation = 1.42f, contrast = 1.05f, rGain = 1.04f, gGain = 1.03f, bGain = 1.02f)
}

private fun gradeMatrix(
    saturation: Float,
    contrast: Float,
    rGain: Float,
    gGain: Float,
    bGain: Float,
): ColorMatrix {
    val s = saturation
    val c = contrast
    // 饱和度矩阵按 Rec.709 亮度权重展开，再乘对比与各通道增益。
    val sr = 0.213f
    val sg = 0.715f
    val sb = 0.072f
    val m = FloatArray(20)
    m[0] = (sr + s * (1f - sr)) * c * rGain
    m[1] = (sg - s * sg) * c * rGain
    m[2] = (sb - s * sb) * c * rGain
    m[5] = (sr - s * sr) * c * gGain
    m[6] = (sg + s * (1f - sg)) * c * gGain
    m[7] = (sb - s * sb) * c * gGain
    m[10] = (sr - s * sr) * c * bGain
    m[11] = (sg - s * sg) * c * bGain
    m[12] = (sb + s * (1f - sb)) * c * bGain
    m[15] = 1f
    m[18] = 1f
    // 对比以 0.5 为轴：bias 用 0..255 表示。
    val lift = (0.5f - 0.5f * c) * 255f
    m[4] = lift
    m[9] = lift
    m[14] = lift
    return ColorMatrix(m)
}

/// 给一段内容套上画质档位的调色。恒等档直接跳过，避免多一次离屏合成。
fun Modifier.pictureGrade(mode: TvPictureMode): Modifier {
    val matrix = pictureMatrix(mode) ?: return this
    return drawWithContent {
        val paint = Paint().apply { colorFilter = ColorFilter.colorMatrix(matrix) }
        drawContext.canvas.saveLayer(Rect(Offset.Zero, size), paint)
        drawContent()
        drawContext.canvas.restore()
    }
}

/// 观感试片：一幅固定的日光海边小景，肤色、天空、绿植、饱和道具都在里面，
/// 切档位时能直接看出饱和、对比与冷暖的差别。
@Composable
fun TvPictureSample(mode: TvPictureMode, modifier: Modifier = Modifier) {
    Canvas(modifier.pictureGrade(mode)) {
        drawSunsetScene()
    }
}

private fun DrawScope.drawSunsetScene() {
    val w = size.width
    val h = size.height
    // 天空
    drawRect(
        brush = Brush.verticalGradient(
            colors = listOf(Color(0xFF3D6FA8), Color(0xFFE9A26B), Color(0xFFF6D7A8)),
            startY = 0f,
            endY = h * 0.72f,
        ),
    )
    // 太阳
    drawCircle(Color(0xFFFFE7B8), radius = h * 0.09f, center = Offset(w * 0.68f, h * 0.52f))
    drawCircle(Color(0x33FFE7B8), radius = h * 0.17f, center = Offset(w * 0.68f, h * 0.52f))
    // 远山
    drawPath(
        Path().apply {
            moveTo(0f, h * 0.62f)
            lineTo(w * 0.22f, h * 0.44f)
            lineTo(w * 0.42f, h * 0.63f)
            lineTo(w * 0.6f, h * 0.5f)
            lineTo(w, h * 0.68f)
            lineTo(w, h * 0.72f)
            lineTo(0f, h * 0.72f)
            close()
        },
        color = Color(0xFF4A5C6B),
    )
    // 海面
    drawRect(
        brush = Brush.verticalGradient(
            colors = listOf(Color(0xFF6E93A8), Color(0xFF23394A)),
            startY = h * 0.7f,
            endY = h,
        ),
        topLeft = Offset(0f, h * 0.7f),
        size = Size(w, h * 0.3f),
    )
    // 水面反光
    repeat(5) { row ->
        val y = h * 0.75f + row * h * 0.045f
        val inset = w * (0.28f + row * 0.02f)
        drawLine(
            color = Color(0x66FFD9A0),
            start = Offset(inset, y),
            end = Offset(w - inset, y),
            strokeWidth = h * 0.012f,
        )
    }
    // 沙滩
    drawPath(
        Path().apply {
            moveTo(0f, h * 0.84f)
            quadraticBezierTo(w * 0.4f, h * 0.78f, w, h * 0.88f)
            lineTo(w, h)
            lineTo(0f, h)
            close()
        },
        color = Color(0xFFD8B98F),
    )
    // 绿植
    drawCircle(Color(0xFF3F7A52), radius = h * 0.1f, center = Offset(w * 0.1f, h * 0.74f))
    drawCircle(Color(0xFF58976A), radius = h * 0.07f, center = Offset(w * 0.18f, h * 0.79f))
    // 人物：肤色与深色剪影，用来观察对比与冷暖
    drawCircle(Color(0xFFEBC1A4), radius = h * 0.035f, center = Offset(w * 0.42f, h * 0.72f))
    drawRect(
        color = Color(0xFF2B3B4A),
        topLeft = Offset(w * 0.4f, h * 0.745f),
        size = Size(w * 0.045f, h * 0.13f),
    )
    drawCircle(Color(0xFFF3D2B4), radius = h * 0.03f, center = Offset(w * 0.5f, h * 0.75f))
    drawRect(
        color = Color(0xFFB33A3A),
        topLeft = Offset(w * 0.482f, h * 0.77f),
        size = Size(w * 0.036f, h * 0.11f),
    )
    // 饱和道具：红伞 + 青绿躺椅
    drawRect(
        color = Color(0xFFD94F4F),
        topLeft = Offset(w * 0.76f, h * 0.8f),
        size = Size(w * 0.1f, h * 0.02f),
    )
    drawRect(
        color = Color(0xFF2FA3A0),
        topLeft = Offset(w * 0.82f, h * 0.84f),
        size = Size(w * 0.1f, h * 0.03f),
    )
    // 暗部细节：阴影里的台阶
    drawRect(
        color = Color(0xFF3A2E28),
        topLeft = Offset(0f, h * 0.92f),
        size = Size(w * 0.3f, h * 0.08f),
    )
}

// ---------------------------------------------------------------- 听感样本

/// 试听时附加的听感增强开关，与「我的 → 听感」里的四项一一对应。
data class TvSoundTweaks(
    val speech: Boolean = false,
    val loudness: Boolean = false,
    val bass: Boolean = false,
    val night: Boolean = false,
) {
    val none: Boolean get() = !speech && !loudness && !bass && !night
}

/// 30 秒「客厅片段」样本：pad、琶音、低音、鼓点、人声短句，最后 8 秒做声场扫动。
/// 三种音效按播放端同一套矩阵处理，电视扬声器上也能听出宽窄、厚度与对白位置。
/// 边算边写 AudioTrack（4096 帧一块），不占内存，按下就能出声，不用等整段合成完。
object TvSoundPreview {

    private const val SAMPLE_RATE = 44_100
    private const val DURATION_SECONDS = 30
    private const val BLOCK = 4096

    private var track: AudioTrack? = null
    private var worker: Thread? = null
    @Volatile private var token = 0

    @Synchronized
    fun play(
        context: Context,
        mode: TvSoundMode,
        tweaks: TvSoundTweaks = TvSoundTweaks(),
        onStart: () -> Unit = {},
    ) {
        stop()
        val mine = ++token
        worker = Thread {
            val minBuffer = AudioTrack.getMinBufferSize(
                SAMPLE_RATE,
                AudioFormat.CHANNEL_OUT_STEREO,
                AudioFormat.ENCODING_PCM_16BIT,
            ).coerceAtLeast(4096)
            val audio = runCatching {
                AudioTrack.Builder()
                    .setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_MEDIA)
                            .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                            .build(),
                    )
                    .setAudioFormat(
                        AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(SAMPLE_RATE)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_STEREO)
                            .build(),
                    )
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .setBufferSizeInBytes(minBuffer * 2)
                    .build()
            }.getOrNull() ?: return@Thread
            if (mine != token) {
                runCatching { audio.release() }
                return@Thread
            }
            track = audio
            val synth = Synth(mode, tweaks)
            val totalFrames = SAMPLE_RATE * DURATION_SECONDS
            val buffer = ShortArray(BLOCK * 2)
            var frame = 0
            runCatching {
                audio.play()
                android.os.Handler(android.os.Looper.getMainLooper()).post(onStart)
                while (frame < totalFrames && mine == token) {
                    val count = minOf(BLOCK, totalFrames - frame)
                    synth.fill(frame, count, buffer)
                    var offset = 0
                    while (offset < count * 2 && mine == token) {
                        val written = audio.write(buffer, offset, count * 2 - offset, AudioTrack.WRITE_BLOCKING)
                        if (written <= 0) break
                        offset += written
                    }
                    frame += count
                }
            }
            runCatching { audio.stop() }
            runCatching { audio.release() }
            if (track === audio) track = null
        }.also { it.isDaemon = true; it.start() }
    }

    @Synchronized
    fun stop() {
        token++
        runCatching { track?.pause() }
        runCatching { track?.flush() }
        runCatching { track?.release() }
        track = null
        worker?.interrupt()
        worker = null
    }

    private class Synth(
        private val mode: TvSoundMode,
        private val tweaks: TvSoundTweaks,
    ) {
        // 噪声滤波器状态：一路宽底噪、一路去相关底噪、一路低频。
        private var bedLp = 0f
        private var bedLp2 = 0f
        private var lowLp = 0f
        private var nomLp = 0f
        private var nomLp2 = 0f
        // 每个采样都返回 Pair 会在一段里有上百万次分配，改成写两个字段。
        private var nomL = 0f
        private var nomR = 0f
        // 低频扫频要连续相位，不能直接用 sin(2πf·t)。
        private var sweepPhase = 0f

        // 前 12 秒逐声道报位（每段 1.2 秒），7.2 秒起是左右扫动；12 秒后是纯声道测试。
        private val channels = floatArrayOf(-0.85f, 0f, 0.85f, -0.95f, 0.95f, 0f)
        private val sceneStart = 12f

        fun fill(startFrame: Int, frames: Int, out: ShortArray) {
            val total = SAMPLE_RATE * DURATION_SECONDS
            for (i in 0 until frames) {
                val frame = startFrame + i
                val index = i * 2
                if (frame >= total) {
                    out[index] = 0
                    out[index + 1] = 0
                    continue
                }
                val t = frame / SAMPLE_RATE.toFloat()

                // 点名段单独成段：场景先静音，不然人声、欢呼会盖住报位。
                if (t < sceneStart) {
                    nomination(t, frame)
                    out[index] = toPcm(nomL * 0.62f)
                    out[index + 1] = toPcm(nomR * 0.62f)
                    continue
                }

                // ---- 12 s 之后：纯声道测试，不再扮演任何场景 ----
                // 两路独立噪声去相关，才有真正「宽」的立体声底噪。
                bedLp += 0.18f * (noise(frame) - bedLp)
                bedLp2 += 0.18f * (noise(frame + 7_919) - bedLp2)
                lowLp += 0.03f * (noise(frame + 3_311) - lowLp)

                val at = t - sceneStart

                // 12–18 s：低频从 25 Hz 扫到 120 Hz 再回来，测下潜与低音炮。
                var sweep = 0f
                if (at < 6f) {
                    val p = at / 6f
                    val tri = 1f - kotlin.math.abs(2f * p - 1f)
                    val freq = (25.0 * Math.pow(4.8, tri.toDouble())).toFloat()
                    sweepPhase += TWO_PI * freq / SAMPLE_RATE
                    sweep = sin(sweepPhase) * (0.25f + 0.75f * tri) * 0.5f *
                        (at / 0.3f).coerceIn(0f, 1f) *
                        ((6f - at) / 0.5f).coerceIn(0f, 1f)
                }

                // 18–25 s：全频底噪左右来回扫三趟，测立体声宽度。
                var wideL = 0f
                var wideR = 0f
                if (at in 6f..13f) {
                    val p = (at - 6f) / 7f
                    val pan = sin(p * TWO_PI * 1.5f)
                    val env = (p / 0.06f).coerceIn(0f, 1f) *
                        ((1f - p) / 0.06f).coerceIn(0f, 1f)
                    val angle = (pan + 1f) * 0.7853982f
                    wideL = bedLp * cos(angle) * env * 1.7f
                    wideR = bedLp2 * sin(angle) * env * 1.7f
                }

                // 25–30 s：中置参考电平，左右同源，用来对响度与相位。
                var refL = 0f
                var refR = 0f
                if (at >= 12.5f) {
                    val mid = (bedLp + bedLp2) * 0.5f * 1.5f *
                        ((at - 12.5f) / 0.6f).coerceIn(0f, 1f)
                    refL = mid
                    refR = mid
                }

                // 人声频段（≈210–1260 Hz）与低频各留一路，给增强开关用。
                val band = bedLp - lowLp
                val sub = lowLp
                val midBed = (bedLp + bedLp2) * 0.5f

                // 档位只改宽度与中置权重：原声几乎全挤在中间，上混铺到两边，对白再收回来。
                val width = when (mode) {
                    TvSoundMode.Native -> 0.3f
                    TvSoundMode.Upmix51 -> 1f
                    TvSoundMode.Dialogue -> 0.45f
                }
                var left = wideL * width + midBed * (1f - width) * 1.1f + sweep + sub * 0.8f + refL
                var right = wideR * width + midBed * (1f - width) * 1.1f + sweep + sub * 0.8f + refR
                if (mode == TvSoundMode.Dialogue) {
                    // 对白增强：人声频段贴到中间并抬起来，其余压窄。
                    left = left * 0.35f + band * 1.9f
                    right = right * 0.35f + band * 1.9f
                }

                val master = 0.62f * fadeIn(t, sceneStart, sceneStart + 0.35f) * fadeOut(t, 29.2f, 30f)
                // 听感增强：与播放端的 TvToneProcessor 对齐，让试听能听出开关差别。
                if (tweaks.speech) {
                    left = left * 0.88f + band * 0.8f
                    right = right * 0.88f + band * 0.8f
                }
                if (tweaks.bass) {
                    left += sub * 0.9f
                    right += sub * 0.9f
                }
                if (tweaks.loudness) {
                    left = softClip(left * 1.22f)
                    right = softClip(right * 1.22f)
                }
                if (tweaks.night) {
                    left = softClip(left * 0.9f) * 1.15f
                    right = softClip(right * 0.9f) * 1.15f
                }
                out[index] = toPcm(left * master)
                out[index + 1] = toPcm(right * master)
            }
        }

        /// 前 12 秒的点名测试：左 / 中 / 右 / 左环绕 / 右环绕 / 低音炮各 1.2 秒，
        /// 之后 4.8 秒做一次左右扫动。原声档会把这一切压回屏幕中间，
        /// 正好用来对比「上混到底多出了什么」。
        private fun nomination(t: Float, frame: Int) {
            // 噪声先过一次低通：够宽，又不至于像白噪那么刺。
            nomLp += 0.32f * (noise(frame) - nomLp)
            nomLp2 += 0.32f * (noise(frame + 5_003) - nomLp2)

            var pan = 0f
            var level = 0f
            var lowBand = 0f
            if (t < 7.2f) {
                val seg = (t / 1.2f).toInt().coerceIn(0, 5)
                val local = t - seg * 1.2f
                // 每段 80ms 淡入淡出，切段不出爆音。
                val env = (local / 0.08f).coerceIn(0f, 1f) *
                    ((1.2f - local) / 0.12f).coerceIn(0f, 1f)
                pan = channels[seg]
                if (seg == 5) {
                    // 低音炮：45Hz 基频 + 一点二次谐波，小喇叭上也能听出「往下沉」。
                    lowBand = (sin(TWO_PI * 45f * t) * 0.85f + sin(TWO_PI * 90f * t) * 0.15f) * env
                } else {
                    level = env
                }
            } else {
                // 8–12 秒：左右扫动，听「声音能不能真的从左边走到右边」。
                val p = (t - 7.2f) / (sceneStart - 7.2f)
                val env = (p / 0.08f).coerceIn(0f, 1f) * ((1f - p) / 0.08f).coerceIn(0f, 1f)
                pan = sin(p * TWO_PI * 0.85f)
                level = env * 0.85f
            }

            val noiseSig = (nomLp + nomLp2) * 0.5f * level
            // 原声：一切都从屏幕上那三只喇叭出来，压回中间。
            if (mode == TvSoundMode.Native) {
                val mid = noiseSig * 0.9f + lowBand * 0.7f
                nomL = mid
                nomR = mid
                return
            }
            // 对白增强：中置那一段抬起来、其余压下去，刚好演示「人声归中置」。
            val centre = mode == TvSoundMode.Dialogue && pan == 0f
            val boost = when {
                centre -> 1.6f
                mode == TvSoundMode.Dialogue -> 0.55f
                else -> 1f
            }
            val angle = (pan + 1f) * 0.7853982f
            var l = noiseSig * cos(angle) * 1.25f * boost + lowBand * 0.75f
            var r = noiseSig * sin(angle) * 1.25f * boost + lowBand * 0.75f

            if (tweaks.speech) { l *= 0.9f; r *= 0.9f }
            if (tweaks.bass) { l += lowBand * 0.5f; r += lowBand * 0.5f }
            if (tweaks.loudness) { l = softClip(l * 1.2f); r = softClip(r * 1.2f) }
            if (tweaks.night) { l = softClip(l * 0.85f) * 1.1f; r = softClip(r * 0.85f) * 1.1f }
            nomL = l
            nomR = r
        }

        private fun toPcm(value: Float): Short =
            (value.coerceIn(-1f, 1f) * 30_000f).toInt().toShort()

        /// 软限幅：抬增益后不出现硬削波的毛刺，听感更接近真实压缩。
        private fun softClip(value: Float): Float =
            kotlin.math.tanh((value * 1.1f).toDouble()).toFloat()

        private fun fadeIn(t: Float, from: Float, to: Float): Float =
            if (t <= from) 0f else ((t - from) / (to - from)).coerceIn(0f, 1f)

        private fun fadeOut(t: Float, from: Float, to: Float): Float =
            if (t <= from) 1f else (1f - (t - from) / (to - from)).coerceIn(0f, 1f)

        /// 确定性伪随机，保证每次样本一致。
        private fun noise(index: Int): Float {
            var x = index * 1_103_515_245 + 12_345
            x = (x xor (x shr 13)) * 1_274_126_177
            val v = ((x ushr 8) and 0xFFFF) / 32_767.5f - 1f
            return v
        }
    }

    private const val TWO_PI = 6.2831855f
}

/// 试听状态：谁在播、准备中、放到哪了。
class TvSoundPreviewState internal constructor() {
    var playing by mutableStateOf<TvSoundMode?>(null)
        internal set
    var preparing by mutableStateOf(false)
        internal set
    var progress by mutableStateOf(0f)
        internal set
    var tweaks by mutableStateOf(TvSoundTweaks())
        internal set
    internal var start: ((TvSoundMode, TvSoundTweaks) -> Unit)? = null

    fun play(mode: TvSoundMode, options: TvSoundTweaks = tweaks) {
        tweaks = options
        preparing = true
        progress = 0f
        playing = mode
        start?.invoke(mode, options)
    }

    /// 真正停掉音频并把状态复位：切页 / 关闭面板 / 用户点「停止试听」都走这里。
    fun stop() {
        playing = null
        preparing = false
        progress = 0f
        TvSoundPreview.stop()
    }
}

@Composable
fun rememberSoundPreview(): TvSoundPreviewState {
    val context = LocalContext.current
    val state = androidx.compose.runtime.remember { TvSoundPreviewState() }
    state.start = { mode, options ->
        TvSoundPreview.play(
            context,
            mode,
            options,
            onStart = {
                state.preparing = false
                state.progress = 0f
            },
        )
    }
    DisposableEffect(Unit) {
        onDispose { state.stop() }
    }
    LaunchedEffect(state.playing) {
        if (state.playing == null) {
            state.preparing = false
            state.progress = 0f
            return@LaunchedEffect
        }
        val startedAt = android.os.SystemClock.elapsedRealtime()
        while (state.playing != null) {
            val elapsed = android.os.SystemClock.elapsedRealtime() - startedAt
            state.progress = (elapsed / 30_000f).coerceIn(0f, 1f)
            if (elapsed >= 30_200) {
                state.playing = null
                break
            }
            delay(250)
        }
    }
    return state
}

/// 试听电平条：只是播放中的可视化，不代表真实声道。
@Composable
fun TvSoundLevelBars(color: Color, active: Boolean, modifier: Modifier = Modifier) {
    val transition = rememberInfiniteTransition(label = "level")
    val phase by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(900, easing = LinearEasing), RepeatMode.Restart),
        label = "phase",
    )
    Canvas(modifier) {
        val bars = 9
        val gap = size.width / (bars * 2f)
        repeat(bars) { index ->
            val wobble = sin((phase * 2f * PI.toFloat()) + index * 0.7f)
            val level = if (active) (0.28f + 0.55f * ((wobble + 1f) / 2f) * (0.6f + 0.4f * sin(index * 1.3f))) else 0.12f
            val barWidth = gap * 0.9f
            val barHeight = size.height * level.coerceIn(0.08f, 1f)
            drawRoundRect(
                color = color.copy(alpha = if (active) 0.85f else 0.25f),
                topLeft = Offset(index * gap * 2f, (size.height - barHeight) / 2f),
                size = Size(barWidth, barHeight),
                cornerRadius = androidx.compose.ui.geometry.CornerRadius(barWidth / 2f),
            )
        }
    }
}