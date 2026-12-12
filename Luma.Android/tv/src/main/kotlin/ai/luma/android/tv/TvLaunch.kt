package ai.luma.android.tv

import ai.luma.android.tv.data.*
import ai.luma.android.tv.theme.*
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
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

/// 开屏固定暗房配色，不跟随深浅模式——与 iOS 一致。
private val LaunchBg = Color(0xFF0B0C10)
private val LaunchAccent = Color(0xFFE8B467)
private val LaunchText = Color(0xFFF3EFE6)

/// 冷启动开屏：碎光从四周被拾起、汇成一粒光，光圈收拢又张开，然后让位给内容。
/// 与 iOS `LumaLaunchGate` 同一套叙事，但按电视 10-foot 尺寸重画。
/// 叙事长度是 1.7 个单位，按 1.9 秒匀速走完。
///
/// 这台机器第一次组装主壳要好几秒，所以**开屏期间不组装主壳**：
/// 动画先走完，主壳画出一帧后（`dismiss`）再淡出，用户不会看到动画卡住或黑屏。
@Composable
fun TvLaunchCurtain(
    dismiss: Boolean = false,
    onReveal: () -> Unit = {},
    onFinish: () -> Unit,
) {
    val progress = remember { Animatable(0f) }
    val fade = remember { Animatable(1f) }
    val skip = remember { MutableInteractionSource() }

    LaunchedEffect(Unit) {
        progress.animateTo(1f, tween(durationMillis = 1_900, easing = LinearEasing))
        onReveal()
    }

    LaunchedEffect(dismiss) {
        if (dismiss) {
            fade.animateTo(0f, tween(durationMillis = 260, easing = LinearEasing))
            onFinish()
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .graphicsLayer { alpha = fade.value }
            .background(LaunchBg)
            .clickable(indication = null, interactionSource = skip) { onReveal() },
    ) {
        // 静态底光单独一层：它不随动画变化，画一次就缓存，别每帧重画一个 340px 的径向渐变。
        Canvas(Modifier.fillMaxSize()) {
            val glowCenter = Offset(size.width / 2f, size.height * 0.92f)
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(LaunchAccent.copy(alpha = 0.16f), Color.Transparent),
                    center = glowCenter,
                    radius = 340f,
                ),
                radius = 340f,
                center = glowCenter,
            )
        }
        Canvas(Modifier.fillMaxSize()) {
            val t = progress.value * 1.7f
            val cx = size.width / 2f
            val cy = size.height / 2f - size.height * 0.045f
            val radius = min(size.width, size.height) * 0.155f
            val center = Offset(cx, cy)

            drawSpecks(center, radius, t)
            drawEcho(center, radius, t)
            drawAperture(center, radius, t)
            drawCore(center, radius, t)
        }

        // 文案只用 graphicsLayer 改透明度与位移：读 state 发生在绘制阶段，
        // 不触发每帧重组 / 重新测量文本（这台机器上一重组就掉到个位数帧率）。
        Column(
            Modifier
                .align(Alignment.Center)
                .offset(y = 150.dp)
                .graphicsLayer {
                    val t = progress.value * 1.7f
                    val titleIn = smooth((t - 0.90f) / 0.34f)
                    alpha = titleIn
                    translationY = (1f - titleIn) * 9.dp.toPx()
                },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Text(
                "拾光",
                fontSize = 31.sp,
                fontWeight = FontWeight.SemiBold,
                letterSpacing = 9.sp,
                color = LaunchAccent,
            )
            Spacer(Modifier.height(9.dp))
            Box(
                Modifier
                    .width(46.dp)
                    .height(1.dp)
                    .graphicsLayer {
                        val t = progress.value * 1.7f
                        scaleX = smooth((t - 0.95f) / 0.36f)
                    }
                    .background(
                        Brush.horizontalGradient(
                            listOf(Color.Transparent, LaunchAccent.copy(alpha = 0.75f), Color.Transparent),
                        ),
                    ),
            )
            Spacer(Modifier.height(9.dp))
            Text(
                "拾起每一段时光",
                fontSize = 11.sp,
                letterSpacing = 3.2.sp,
                color = LaunchAccent.copy(alpha = 0.62f),
                modifier = Modifier.graphicsLayer {
                    val t = progress.value * 1.7f
                    val subIn = smooth((t - 1.05f) / 0.30f)
                    alpha = subIn
                    translationY = (1f - subIn) * 5.dp.toPx()
                },
            )
        }
    }
}

private fun androidx.compose.ui.graphics.drawscope.DrawScope.drawSpecks(
    center: Offset,
    radius: Float,
    t: Float,
) {
    val count = 14
    for (index in 0 until count) {
        val angle = (index * 37f % 360f) * (Math.PI / 180.0)
        val delay = index * 0.021f
        val progress = (t - 0.10f - delay) / 0.72f
        if (progress <= 0f || progress >= 1f) continue
        val eased = progress * progress
        val alpha = (if (progress < 0.16f) progress / 0.16f else 1f) *
            (1f - smooth((progress - 0.72f) / 0.28f))
        if (alpha <= 0.01f) continue

        val direction = Offset(cos(angle).toFloat(), (sin(angle) * 0.86).toFloat())
        val startDistance = (1.55f + (index % 5) * 0.19f) * radius
        val distance = startDistance * (1f - eased)
        val bend = Offset(-direction.y, direction.x)
        val sway = sin(progress * Math.PI).toFloat() * 10f
        val point = center + direction * distance + bend * sway
        val tail = point + direction * ((9f + (index % 4) * 4f) * (1f - eased))

        // 每帧 14 条渐变笔刷在这台机器上就是「卡一下」的主因：改成纯色 + 双层线，观感不变。
        drawLine(
            color = LaunchText.copy(alpha = 0.55f * alpha),
            start = tail,
            end = point,
            strokeWidth = 2.4f,
            cap = StrokeCap.Round,
        )
        drawLine(
            color = LaunchText.copy(alpha = 0.85f * alpha),
            start = tail,
            end = point,
            strokeWidth = 1.1f,
            cap = StrokeCap.Round,
        )
        drawCircle(color = LaunchText.copy(alpha = alpha), radius = 1.2f, center = point)
    }
}

private fun androidx.compose.ui.graphics.drawscope.DrawScope.drawAperture(
    center: Offset,
    radius: Float,
    t: Float,
) {
    val ring = smooth((t - 0.40f) / 0.42f)
    if (ring <= 0f) return

    val r = radius * (0.92f + 0.08f * ring)
    drawArc(
        brush = Brush.linearGradient(
            listOf(LaunchAccent, LaunchAccent.copy(alpha = 0.55f)),
            start = Offset(center.x - r, center.y - r),
            end = Offset(center.x + r, center.y + r),
        ),
        startAngle = -90f,
        sweepAngle = 360f * ring,
        useCenter = false,
        topLeft = Offset(center.x - r, center.y - r),
        size = Size(r * 2f, r * 2f),
        style = Stroke(width = max(1.2f, r * 0.055f), cap = StrokeCap.Round),
    )

    val blades = smooth((t - 0.52f) / 0.44f)
    if (blades <= 0f) return
    val spin = (1f - ring) * -26f + max(0f, t - 1f) * 6f
    rotate(spin, pivot = center) {
        for (index in 0..2) {
            drawArc(
                color = LaunchText.copy(alpha = 0.86f),
                startAngle = index * 120f - 24f,
                sweepAngle = 54f * blades,
                useCenter = false,
                topLeft = Offset(center.x - r * 0.62f, center.y - r * 0.62f),
                size = Size(r * 1.24f, r * 1.24f),
                style = Stroke(width = max(1f, r * 0.045f), cap = StrokeCap.Round),
            )
        }
    }
}

private fun androidx.compose.ui.graphics.drawscope.DrawScope.drawCore(
    center: Offset,
    radius: Float,
    t: Float,
) {
    val rise = smooth((t - 0.72f) / 0.30f)
    if (rise <= 0f) return
    val pulse = 1f + 0.10f * sin(max(0f, t - 1f) * 7f) * if (t > 1f) 1f else 0f
    val coreRadius = radius * 0.11f * rise * pulse

    drawCircle(
        brush = Brush.radialGradient(
            listOf(LaunchAccent.copy(alpha = 0.42f * rise), Color.Transparent),
            center = center,
            radius = coreRadius * 3.4f,
        ),
        radius = coreRadius * 3.4f,
        center = center,
    )
    drawCircle(color = LaunchText, radius = coreRadius, center = center)
}

private fun androidx.compose.ui.graphics.drawscope.DrawScope.drawEcho(
    center: Offset,
    radius: Float,
    t: Float,
) {
    val progress = (t - 0.98f) / 0.80f
    if (progress <= 0f || progress >= 1f) return
    val r = radius * (1f + progress * 1.5f)
    drawCircle(
        color = LaunchAccent.copy(alpha = (1f - progress) * 0.28f),
        radius = r,
        center = center,
        style = Stroke(width = 1f),
    )
}

private fun smooth(value: Float): Float {
    val t = value.coerceIn(0f, 1f)
    return t * t * (3f - 2f * t)
}