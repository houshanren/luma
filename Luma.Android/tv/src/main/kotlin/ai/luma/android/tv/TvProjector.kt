package ai.luma.android.tv

import ai.luma.android.tv.theme.LocalTvPalette
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/// 加载 / 缓冲：放映机光束 + 转动的胶片盘。
/// 比一个转圈更能说明「正在取片」；播放层与详情页共用同一套动效。
/// `onDark = true` 时按视频画面压白字，否则跟随当前主题色。
@Composable
internal fun TvProjectorLoading(
    title: String?,
    subtitle: String?,
    retrying: Boolean,
    modifier: Modifier = Modifier,
    onDark: Boolean = true,
    hint: String? = null,
) {
    val palette = LocalTvPalette.current
    val motion = rememberInfiniteTransition(label = "projector")
    val spin by motion.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(2_800, easing = LinearEasing)),
        label = "reel-spin",
    )
    val breath by motion.animateFloat(
        initialValue = 0.55f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1_100, easing = LinearEasing), RepeatMode.Reverse),
        label = "beam-breath",
    )
    val primary = if (onDark) Color.White else palette.text
    val secondary = if (onDark) Color(0x99FFFFFF) else palette.text3
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        Box(Modifier.size(132.dp), contentAlignment = Alignment.Center) {
            // 光束：从片盘往右上打出去的一束渐隐三角。
            Canvas(Modifier.fillMaxSize()) {
                val origin = Offset(size.width * 0.34f, size.height * 0.5f)
                val top = Offset(size.width, 0f)
                val bottom = Offset(size.width, size.height * 0.86f)
                drawPath(
                    Path().apply {
                        moveTo(origin.x, origin.y)
                        lineTo(top.x, top.y)
                        lineTo(bottom.x, bottom.y)
                        close()
                    },
                    brush = Brush.linearGradient(
                        listOf(palette.accent.copy(alpha = 0.28f * breath), Color.Transparent),
                        start = origin,
                        end = bottom,
                    ),
                )
            }
            // 胶片盘：外圈 + 六个孔，整体缓慢自转。
            Canvas(
                Modifier
                    .size(64.dp)
                    .graphicsLayer { rotationZ = spin },
            ) {
                val radius = size.minDimension / 2f
                drawCircle(
                    color = palette.accent.copy(alpha = 0.9f),
                    radius = radius,
                    center = center,
                    style = Stroke(width = 3f),
                )
                val hole = radius * 0.18f
                repeat(6) { index ->
                    val angle = Math.toRadians(index * 60.0)
                    drawCircle(
                        color = palette.accent.copy(alpha = 0.7f),
                        radius = hole,
                        center = Offset(
                            center.x + (radius * 0.58f * kotlin.math.cos(angle)).toFloat(),
                            center.y + (radius * 0.58f * kotlin.math.sin(angle)).toFloat(),
                        ),
                    )
                }
                drawCircle(color = palette.accent, radius = radius * 0.12f, center = center)
            }
        }
        if (title != null) {
            Text(title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = primary)
            Text(subtitle ?: "正在起播", fontSize = 11.sp, color = secondary, modifier = Modifier.padding(top = 4.dp))
        }
        Text(
            if (retrying) "正在自动重连…" else "正在取片 · 缓冲中",
            fontSize = 11.sp,
            color = if (onDark) Color(0xCCFFFFFF) else palette.text2,
            modifier = Modifier.padding(top = if (title != null) 10.dp else 8.dp),
        )
        if (hint != null) {
            Text(hint, fontSize = 10.sp, color = secondary, modifier = Modifier.padding(top = 6.dp))
        }
    }
}

/// 已经出过画的直播又缓冲：不换画面、不黑屏，只在画面正中挂一颗「缓冲中」的小胶囊。
@Composable
internal fun TvBufferingPill(retrying: Boolean, modifier: Modifier = Modifier) {
    val palette = LocalTvPalette.current
    val motion = rememberInfiniteTransition(label = "buffering")
    val spin by motion.animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(1_100, easing = LinearEasing)),
        label = "buffering-spin",
    )
    Row(
        modifier
            .clip(CircleShape)
            .background(Color(0xB3101218))
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Canvas(
            Modifier
                .size(13.dp)
                .graphicsLayer { rotationZ = spin },
        ) {
            drawArc(
                color = palette.accent,
                startAngle = 20f,
                sweepAngle = 250f,
                useCenter = false,
                style = Stroke(width = 2.dp.toPx(), cap = StrokeCap.Round),
            )
        }
        Spacer(Modifier.width(8.dp))
        Text(
            if (retrying) "正在重连" else "缓冲中",
            fontSize = 11.sp,
            color = Color(0xE6FFFFFF),
            maxLines = 1,
        )
    }
}
