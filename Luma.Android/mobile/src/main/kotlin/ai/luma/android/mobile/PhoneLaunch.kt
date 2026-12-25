package ai.luma.android.mobile

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathMeasure
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/// 冷启动开屏：与 TV 端 `TvLaunchCurtain` 同一套叙事、同一套几何，
/// 只是把舞台从 16:9 横屏换到竖屏，并把停留时间压短。
///
/// 叙事：碎片从四周沿弧线被「拾」进来 → 落成相纸 / 墨框 / 播放键 → 信号波发散、
/// 光带沿边框绕行 → 「拾光 / 拾起每一段时光」浮出。
///
/// 手机端主壳从第一帧就在下面组装（数据同时在跑），开屏只负责把这一层盖住，
/// 所以不需要像 TV 那样「等主壳画出来再淡出」。
private val LaunchBg = Color(0xFF0B0C10)
private val LaunchText = Color(0xFFF3EFE6)
private val LaunchOrange = Color(0xFFFF6B35)
private val LaunchRose = Color(0xFFE93BAE)
private val LaunchInk = Color(0xFF232430)
private val LaunchPaper = Color(0xFFF6F3EC)

/// 时间轴（秒）与 TV 端逐条对齐：同一段动画，只是竖屏舞台上图标占比更大。
private const val T_FLY_END = 1.60f
private const val T_TILE_IN = 1.15f
private const val T_PAPER_IN = 1.45f
private const val T_FRAME_IN = 1.82f
private const val T_PLAY_IN = 2.16f
private const val T_FLASH = 2.52f
private const val T_ARC_IN = 2.42f
private const val T_BAND_IN = 2.72f
private const val T_LINE_IN = 2.10f
private const val T_TITLE_IN = 2.62f
private const val T_SUB_IN = 2.92f

/// TV 是 3.2 秒讲完再停 2.8 秒（客厅里坐着看，不急着抢）；
/// 手机是拿起就看，故事讲完留半秒就走，点屏幕还能立刻跳过。
private const val T_TOTAL = 3_900L

/// 开屏门禁：内容照常在下面组装，动画走完淡出。
@Composable
fun PhoneLaunchGate(content: @Composable () -> Unit) {
    var launching by rememberSaveable { mutableStateOf(true) }
    var revealed by rememberSaveable { mutableStateOf(false) }
    var shellReady by remember { mutableStateOf(false) }

    // 动画到点后等两帧再淡出：保证下面那一层已经真的在画，不会露出一帧空白。
    LaunchedEffect(revealed) {
        if (revealed) {
            withFrameNanos { }
            withFrameNanos { }
            shellReady = true
        }
    }

    Box(Modifier.fillMaxSize()) {
        content()
        if (launching) {
            PhoneLaunchCurtain(
                dismiss = revealed && shellReady,
                onReveal = { revealed = true },
                onFinish = { launching = false },
            )
        }
    }
}

@Composable
private fun PhoneLaunchCurtain(
    dismiss: Boolean = false,
    onReveal: () -> Unit = {},
    onFinish: () -> Unit,
) {
    // 全部动画由这一个秒表驱动：换帧只改一个 Float，读发生在绘制阶段，
    // 不触发重组 / 重新测量。
    var clock by remember { mutableFloatStateOf(0f) }
    val fade = remember { Animatable(1f) }
    val skip = remember { MutableInteractionSource() }

    LaunchedEffect(Unit) {
        val start = withFrameNanos { it }
        while (true) {
            withFrameNanos { now -> clock = (now - start) / 1_000_000_000f }
        }
    }

    LaunchedEffect(Unit) {
        while (clock < T_TOTAL / 1000f) withFrameNanos { }
        onReveal()
    }

    LaunchedEffect(dismiss) {
        if (dismiss) {
            fade.animateTo(0f, tween(durationMillis = 320, easing = LinearEasing))
            onFinish()
        }
    }

    BoxWithConstraints(
        Modifier
            .fillMaxSize()
            .graphicsLayer { alpha = fade.value }
            .background(LaunchBg)
            .clickable(indication = null, interactionSource = skip) { onReveal() },
    ) {
        val box = minOf(maxWidth, maxHeight) * 0.42f
        val iconCenter = -maxHeight * 0.055f

        // 底光单独一层：不随时间变化，画一次就够。
        Canvas(Modifier.fillMaxSize()) {
            val glow = Offset(size.width / 2f, size.height * 0.94f)
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(LaunchOrange.copy(alpha = 0.13f), Color.Transparent),
                    center = glow,
                    radius = min(size.width, size.height) * 0.62f,
                ),
                radius = min(size.width, size.height) * 0.62f,
                center = glow,
            )
        }

        Canvas(Modifier.fillMaxSize()) {
            val t = clock
            val cx = size.width / 2f
            val cy = size.height / 2f - size.height * 0.055f
            val side = min(size.width, size.height) * 0.42f
            val k = side / 120f
            val center = Offset(cx, cy)

            drawChips(center, t, side)
            drawMark(center, k, t)
        }

        Column(
            Modifier
                .align(Alignment.Center)
                .offset(y = iconCenter + box / 2f + 26.dp + 38.dp)
                .graphicsLayer {
                    val t = clock
                    val titleIn = smooth((t - T_TITLE_IN) / 0.46f)
                    alpha = titleIn
                    translationY = (1f - titleIn) * 10.dp.toPx()
                },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Text(
                "拾光",
                fontSize = 30.sp,
                fontWeight = FontWeight.SemiBold,
                letterSpacing = 10.sp,
                color = LaunchText,
            )
            Spacer(Modifier.height(10.dp))
            Box(
                Modifier
                    .width(58.dp)
                    .height(1.5.dp)
                    .graphicsLayer {
                        scaleX = smooth((clock - T_SUB_IN) / 0.44f)
                    }
                    .background(
                        Brush.horizontalGradient(
                            listOf(Color.Transparent, LaunchOrange, LaunchRose, Color.Transparent),
                        ),
                    ),
            )
            Spacer(Modifier.height(11.dp))
            Text(
                "拾起每一段时光",
                fontSize = 11.sp,
                letterSpacing = 3.4.sp,
                color = LaunchText.copy(alpha = 0.55f),
                modifier = Modifier.graphicsLayer {
                    alpha = smooth((clock - T_SUB_IN - 0.10f) / 0.42f)
                },
            )
        }
    }
}

// MARK: - 飞进来的碎片

/// 四类碎片各来几片：照片 / 视频 / 胶片 / 电视——最后长成的那枚图标，就是它们拼起来的。
private enum class ChipKind { Photo, Video, Film, Tv }

private fun DrawScope.drawChips(center: Offset, t: Float, box: Float) {
    if (t > T_FLY_END + 0.2f) return
    val count = 12
    val reach = min(size.width, size.height) * 0.58f
    val chip = box * 0.145f
    val kinds = ChipKind.entries

    for (index in 0 until count) {
        val delay = (index % 6) * 0.075f
        val span = 1.05f
        val raw = (t - delay) / span
        if (raw <= 0f || raw >= 1f) continue
        // 越接近中心越快：像被「拾」进去，而不是匀速飘。
        val u = raw * raw
        val alpha = if (raw < 0.12f) raw / 0.12f else 1f - smooth((raw - 0.72f) / 0.28f)
        if (alpha <= 0.02f) continue

        val angle = (index * 360f / count + (index % 3) * 11f) * (Math.PI / 180.0)
        val startRadius = reach * (0.92f + (index % 4) * 0.14f)
        val start = Offset(
            center.x + cos(angle).toFloat() * startRadius,
            center.y + sin(angle).toFloat() * startRadius * 0.82f,
        )
        // 控制点把轨迹掰成一道弧，收进中心时正好旋转归正。
        val v = start - center
        val rot = 0.55f
        val control = center + Offset(
            (v.x * cos(rot) - v.y * sin(rot)) * 0.56f,
            (v.x * sin(rot) + v.y * cos(rot)) * 0.56f,
        )
        val pos = quad(start, control, center, u)
        val prev = quad(start, control, center, max(0f, u - 0.09f))
        val spin = (1f - u) * (if (index % 2 == 0) 160f else -160f)

        // 拖尾：一条渐隐的短线，说明它从哪来。
        drawLine(
            color = LaunchText.copy(alpha = 0.16f * alpha),
            start = prev,
            end = pos,
            strokeWidth = chip * 0.09f,
            cap = StrokeCap.Round,
        )
        drawChipGlyph(kinds[index % kinds.size], pos, chip * (0.55f + 0.45f * (1f - u)), spin, alpha)
    }
}

private fun quad(p0: Offset, c: Offset, p1: Offset, u: Float): Offset {
    val m = 1f - u
    return Offset(
        m * m * p0.x + 2f * m * u * c.x + u * u * p1.x,
        m * m * p0.y + 2f * m * u * c.y + u * u * p1.y,
    )
}

private fun DrawScope.drawChipGlyph(
    kind: ChipKind,
    position: Offset,
    size: Float,
    spin: Float,
    alpha: Float,
) {
    val half = size / 2f
    rotate(spin, pivot = position) {
        val topLeft = Offset(position.x - half, position.y - half)
        val rounding = CornerRadius(size * 0.24f, size * 0.24f)
        when (kind) {
            ChipKind.Photo -> {
                drawRoundRect(LaunchPaper.copy(alpha = alpha), topLeft, Size(size, size), rounding)
                drawRoundRect(
                    Color(0xFFDCD6C8).copy(alpha = alpha),
                    Offset(topLeft.x + size * 0.14f, topLeft.y + size * 0.42f),
                    Size(size * 0.72f, size * 0.40f),
                    CornerRadius(size * 0.1f, size * 0.1f),
                )
            }
            ChipKind.Video -> {
                drawRoundRect(LaunchPaper.copy(alpha = alpha), topLeft, Size(size, size), rounding)
                val p = Path().apply {
                    moveTo(position.x - size * 0.14f, position.y - size * 0.20f)
                    lineTo(position.x - size * 0.14f, position.y + size * 0.20f)
                    lineTo(position.x + size * 0.22f, position.y)
                    close()
                }
                drawPath(p, LaunchOrange.copy(alpha = alpha))
            }
            ChipKind.Film -> {
                drawRoundRect(LaunchInk.copy(alpha = alpha), topLeft, Size(size, size), rounding)
                for (row in 0..1) {
                    for (col in 0..1) {
                        drawRoundRect(
                            LaunchPaper.copy(alpha = alpha * 0.85f),
                            Offset(
                                topLeft.x + size * (0.14f + col * 0.44f),
                                topLeft.y + size * (0.14f + row * 0.44f),
                            ),
                            Size(size * 0.28f, size * 0.28f),
                            CornerRadius(size * 0.07f, size * 0.07f),
                        )
                    }
                }
            }
            ChipKind.Tv -> {
                drawRoundRect(LaunchInk.copy(alpha = alpha), topLeft, Size(size, size), rounding)
                val p = Path().apply {
                    moveTo(position.x - size * 0.08f, position.y - size * 0.16f)
                    lineTo(position.x - size * 0.08f, position.y + size * 0.16f)
                    lineTo(position.x + size * 0.20f, position.y)
                    close()
                }
                drawPath(p, LaunchRose.copy(alpha = alpha))
            }
        }
    }
}

// MARK: - 落成的图标

private fun DrawScope.drawMark(center: Offset, k: Float, t: Float) {
    fun pt(x: Float, y: Float) = Offset(center.x + (x - 60f) * k, center.y + (y - 60f) * k)
    fun sz(w: Float, h: Float) = Size(w * k, h * k)
    fun rad(r: Float) = CornerRadius(r * k, r * k)

    // 1. 浅色底板：作为「相纸」最后被铺上，scale 略微回弹
    val tileIn = smooth((t - T_TILE_IN) / 0.55f)
    if (tileIn <= 0f) return
    val tileScale = 0.90f + 0.10f * overshoot(tileIn)
    val gl = pt(6f, 6f)
    val gs = sz(108f, 108f)
    drawRoundRect(
        brush = Brush.linearGradient(
            listOf(Color(0xFFFCFBF8), Color(0xFFF1EFE9), Color(0xFFDFDCD4)),
            start = Offset(gl.x, gl.y),
            end = Offset(gl.x + gs.width * 0.6f, gl.y + gs.height),
        ),
        topLeft = Offset(
            center.x + (gl.x - center.x) * tileScale,
            center.y + (gl.y - center.y) * tileScale,
        ),
        size = Size(gs.width * tileScale, gs.height * tileScale),
        cornerRadius = rad(26f),
        alpha = tileIn,
    )

    // 2. 叠相纸：三张一张压一张，彼此错开一点，右下角露出一摞厚度
    val far = smooth((t - T_PAPER_IN - 0.06f) / 0.5f)
    if (far > 0f) {
        drawRoundRect(
            color = Color(0xFFE2DCCE).copy(alpha = far * 0.95f),
            topLeft = pt(23f, 23f + (1f - far) * 4f),
            size = sz(58f, 58f), cornerRadius = rad(15f),
        )
    }
    val back = smooth((t - T_PAPER_IN) / 0.5f)
    if (back > 0f) {
        drawRoundRect(
            brush = Brush.linearGradient(
                listOf(Color(0xFFEDE9DF), Color(0xFFD6D1C3)),
                start = pt(27f, 27f), end = pt(85f, 85f),
            ),
            topLeft = pt(27f, 27f + (1f - back) * 4f),
            size = sz(58f, 58f), cornerRadius = rad(15f), alpha = back,
        )
    }
    val front = smooth((t - T_PAPER_IN - 0.10f) / 0.5f)
    if (front > 0f) {
        drawRoundRect(
            brush = Brush.linearGradient(
                listOf(Color(0xFFFFFDF7), Color(0xFFEFEBE1)),
                start = pt(31f, 32f), end = pt(89f, 90f),
            ),
            topLeft = pt(31f, 32f + (1f - front) * 5f),
            size = sz(58f, 58f), cornerRadius = rad(15f), alpha = front,
        )
    }

    // 3. 墨框：从上方落下来，落定时微微压过再回来
    val frameIn = smooth((t - T_FRAME_IN) / 0.52f)
    if (frameIn > 0f) {
        val drop = (1f - overshoot(frameIn)) * -18f
        drawRoundRect(
            brush = Brush.linearGradient(
                listOf(Color(0xFF565A70), Color(0xFF2C2D3A), Color(0xFF101119)),
                start = pt(38f, 34f), end = pt(82f, 78f),
            ),
            topLeft = pt(38f, 34f + drop), size = sz(44f, 44f),
            cornerRadius = rad(11f), alpha = frameIn,
        )
        drawRoundRect(
            color = Color(0xFFFCFBF8).copy(alpha = frameIn),
            topLeft = pt(41.5f, 37.5f + drop), size = sz(37f, 37f),
            cornerRadius = rad(8.5f),
        )
    }

    // 4. 播放键：从一点弹出，之后一直轻轻呼吸
    val playIn = smooth((t - T_PLAY_IN) / 0.34f)
    if (playIn > 0f) {
        val breathe = 1f + 0.045f * sin(max(0f, t - T_PLAY_IN - 0.4f) * 2.1f) *
            smooth((t - T_PLAY_IN - 0.4f) / 0.6f)
        val s = (0.35f + 0.65f * overshoot(playIn)) * breathe
        val path = Path().apply {
            fun tri(x: Float, y: Float) = Offset(
                center.x + (x - 60f) * k * s,
                center.y + (y - 60f) * k * s,
            )
            val a = tri(52.5f, 45.5f)
            val b = tri(52.5f, 66.5f)
            val c = tri(69.5f, 56f)
            moveTo(a.x, a.y); lineTo(b.x, b.y); lineTo(c.x, c.y); close()
        }
        drawPath(
            path,
            Brush.linearGradient(
                listOf(Color(0xFFFF8055), Color(0xFFE5551F)),
                start = pt(52f, 45f), end = pt(70f, 67f),
            ),
            alpha = playIn,
        )
    }

    // 5. 左下那道橙光带：从细线拉开
    val lineIn = smooth((t - T_LINE_IN) / 0.38f)
    if (lineIn > 0f) {
        val from = pt(17f, 97f)
        val to = pt(17f + 18f * lineIn, 97f - 8f * lineIn)
        drawLine(
            color = LaunchOrange, start = from, end = to,
            strokeWidth = 4f * k, cap = StrokeCap.Round, alpha = lineIn,
        )
    }

    // 6. 信号波：两道路玫红弧，一圈接一圈向外送
    drawSignalArcs(center, k, t)

    // 7. 光带沿圆角边框绕行
    drawTravelBand(center, k, t)

    // 8. 落定那一记「曝光」：极短的一下白闪
    val flash = 1f - ((t - T_FLASH) / 0.42f)
    if (flash > 0f && t >= T_FLASH) {
        drawCircle(
            brush = Brush.radialGradient(
                listOf(Color.White.copy(alpha = 0.20f * flash * flash), Color.Transparent),
                center = center,
                radius = 86f * k,
            ),
            radius = 86f * k,
            center = center,
        )
    }
}

private fun DrawScope.drawSignalArcs(center: Offset, k: Float, t: Float) {
    if (t < T_ARC_IN) return
    val period = 1.7f
    val specs = listOf(13.5f to 3.1f, 19f to 2.1f)
    specs.forEachIndexed { index, (baseRadius, width) ->
        val phase = ((t - T_ARC_IN - index * 0.26f) / period).mod(period) / period
        val r = baseRadius * k * (0.94f + 0.13f * phase)
        val alpha = (1f - phase) * (if (index == 0) 1f else 0.8f)
        val cx = center.x + (84f + index * 7f - 60f) * k
        val cy = center.y + (56f - 60f) * k
        drawArc(
            color = LaunchRose.copy(alpha = alpha),
            startAngle = -78f,
            sweepAngle = 156f,
            useCenter = false,
            topLeft = Offset(cx - r, cy - r),
            size = Size(r * 2f, r * 2f),
            style = Stroke(width = width * k, cap = StrokeCap.Round),
        )
    }
}

private fun DrawScope.drawTravelBand(center: Offset, k: Float, t: Float) {
    if (t < T_BAND_IN) return
    val fadeIn = smooth((t - T_BAND_IN) / 0.4f)
    // 光带贴着边框内侧跑：路径往里收半个线宽，免得一半漏到图标外面去。
    val inset = 1.0f
    val outline = Path().apply {
        addRoundRect(
            RoundRect(
                left = center.x + (6f + inset - 60f) * k,
                top = center.y + (6f + inset - 60f) * k,
                right = center.x + (114f - inset - 60f) * k,
                bottom = center.y + (114f - inset - 60f) * k,
                cornerRadius = CornerRadius(26f * k, 26f * k),
            ),
        )
    }
    val measure = PathMeasure().apply { setPath(outline, false) }
    val length = measure.length
    if (length <= 0f) return

    val phase = ((t - T_BAND_IN) / 3.4f).mod(1f)
    val segment = length * 0.15f
    val startAt = phase * length
    val brush = Brush.linearGradient(
        listOf(LaunchOrange, LaunchRose),
        start = Offset(center.x - 60f * k, center.y - 60f * k),
        end = Offset(center.x + 60f * k, center.y + 60f * k),
    )
    val piece = Path()
    measure.getSegment(startAt, min(startAt + segment, length), piece, true)
    drawPath(piece, brush, style = Stroke(width = 2.4f * k, cap = StrokeCap.Round), alpha = fadeIn)
    if (startAt + segment > length) {
        val tail = Path()
        measure.getSegment(0f, (startAt + segment) - length, tail, true)
        drawPath(tail, brush, style = Stroke(width = 2.4f * k, cap = StrokeCap.Round), alpha = fadeIn)
    }
}

/// 0→1 之间的平滑过渡。
private fun smooth(value: Float): Float {
    val t = value.coerceIn(0f, 1f)
    return t * t * (3f - 2f * t)
}

/// 带一点过冲的缓动：落定不是硬停，而是轻微压过再回。
private fun overshoot(value: Float): Float {
    val t = value.coerceIn(0f, 1f)
    val c = 1.70158f
    val u = t - 1f
    return 1f + (c + 1f) * u * u * u + c * u * u
}