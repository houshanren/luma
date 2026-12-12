package ai.luma.android.tv

import ai.luma.android.core.HostSession
import ai.luma.android.core.LumaApiException
import ai.luma.android.tv.theme.LocalTvPalette
import ai.luma.android.tv.theme.TvPalette
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/// 「接入」页里的 AI 助手：与主机、技能码并排的第三个入口。
///
/// 不弹窗、不带二级页：一张卡里选一句、问出去、答案就地回来。
/// 推理在主机上（模型与 Key 不出家门），电视只负责问与展示。
@Composable
fun TvAssistantCard(
    palette: TvPalette = LocalTvPalette.current,
    session: HostSession,
    compact: Boolean = false,
) {
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var answer by remember { mutableStateOf<String?>(null) }
    var engine by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var asked by remember { mutableStateOf("") }
    var hintIndex by remember { mutableIntStateOf(0) }

    val prompts = listOf(
        "今晚看什么？给三个不踩雷的选择",
        "帮我在节目单里找一场足球直播",
        "用一句话介绍这台电视能做什么",
        "推荐一部适合全家看的纪录片",
    )

    fun ask(question: String) {
        if (busy) return
        if (!session.isPaired) {
            error = "先在上面连上主机，AI 就能用你的片库与节目单回答"
            answer = null
            return
        }
        asked = question
        busy = true
        error = null
        answer = null
        scope.launch {
            runCatching { session.askAssistant(question, "拾光 Android TV · 接入页") }
                .onSuccess { result ->
                    if (result == null) {
                        error = "主机没有回应，检查是否还在同一 Wi-Fi"
                    } else {
                        answer = result.first
                        engine = result.second
                    }
                }
                .onFailure { failure ->
                    error = when (failure) {
                        is LumaApiException.Http -> failure.body.ifBlank { failure.message ?: "主机返回 ${failure.code}" }
                        is LumaApiException.Transport -> failure.message ?: "连不上主机"
                        else -> failure.message ?: "问失败了，过一会儿再试"
                    }
                }
            busy = false
        }
    }

    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(
                Brush.linearGradient(
                    listOf(
                        palette.accent.copy(alpha = if (palette.dark) 0.16f else 0.08f),
                        palette.surface,
                    ),
                ),
            )
            .border(1.dp, palette.line, RoundedCornerShape(16.dp))
            .padding(horizontal = if (compact) 14.dp else 18.dp, vertical = if (compact) 12.dp else 16.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            AssistantOrb(palette = palette, active = busy, size = if (compact) 34.dp else 42.dp)
            Spacer(Modifier.width(10.dp))
            Column(Modifier.weight(1f)) {
                Text("AI 助手", fontSize = if (compact) 12.sp else 14.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
                Text(
                    when {
                        busy -> "主机在想…本机模型可能要几十秒"
                        session.isPaired -> "推理在主机 · 模型与 Key 不出家门"
                        else -> "连上主机后可用，按语音键也能说话"
                    },
                    fontSize = 9.sp,
                    color = if (session.isPaired) palette.text3 else palette.accent,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        Spacer(Modifier.height(if (compact) 8.dp else 12.dp))

        // 两行问句胶囊：不用打字，遥控器两三下就能问出去。
        val visible = if (compact) prompts.take(2) else prompts
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            visible.chunked(2).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    row.forEach { prompt ->
                        PromptChip(
                            text = prompt,
                            palette = palette,
                            active = asked == prompt,
                            enabled = !busy,
                            modifier = Modifier.weight(1f),
                            onClick = { ask(prompt) },
                        )
                    }
                    if (row.size == 1) Spacer(Modifier.weight(1f))
                }
            }
        }

        // 换一题：只轮换顺序，不重复请求。
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                "语音键 · 直接说频道名或片名",
                fontSize = 8.sp,
                color = palette.text3,
                modifier = Modifier.weight(1f),
            )
            PromptChip(
                text = "换一题",
                palette = palette,
                active = false,
                enabled = !busy,
                modifier = Modifier.width(66.dp),
            ) {
                hintIndex = (hintIndex + 1) % prompts.size
                ask(prompts[hintIndex])
            }
        }

        // 答案就地出现，不遮画面。
        answer?.takeIf { it.isNotBlank() }?.let { text ->
            Spacer(Modifier.height(8.dp))
            Column(
                Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(11.dp))
                    .background(palette.surface2)
                    .padding(horizontal = 11.dp, vertical = 9.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("问：${asked.take(26)}", fontSize = 8.sp, color = palette.text3, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Spacer(Modifier.weight(1f))
                    if (engine.isNotBlank()) Text(engine, fontSize = 8.sp, color = palette.accent)
                }
                Spacer(Modifier.height(4.dp))
                Text(
                    text,
                    fontSize = if (compact) 10.sp else 11.sp,
                    lineHeight = if (compact) 15.sp else 17.sp,
                    color = palette.text2,
                    maxLines = if (compact) 3 else 5,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        error?.let {
            Spacer(Modifier.height(7.dp))
            Text(it, fontSize = 9.sp, color = palette.danger, maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        if (busy) {
            Spacer(Modifier.height(7.dp))
            ThinkingDots(palette)
        }
    }
}

@Composable
private fun PromptChip(
    text: String,
    palette: TvPalette,
    active: Boolean,
    enabled: Boolean,
    modifier: Modifier,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Text(
        text,
        fontSize = 9.sp,
        color = when {
            !enabled -> palette.text3
            focused || active -> palette.accentInk
            else -> palette.text2
        },
        maxLines = 2,
        lineHeight = 12.sp,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier
            .clip(RoundedCornerShape(10.dp))
            .background(
                when {
                    focused -> palette.accent
                    active -> palette.accentSoft
                    else -> palette.surface2
                },
            )
            .border(
                1.dp,
                when {
                    focused -> palette.accent
                    active -> palette.accent.copy(alpha = 0.5f)
                    else -> palette.line
                },
                RoundedCornerShape(10.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .focusable()
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
            ) { if (enabled) onClick() }
            .padding(horizontal = 9.dp, vertical = 7.dp),
    )
}

@Composable
private fun AssistantOrb(palette: TvPalette, active: Boolean, size: androidx.compose.ui.unit.Dp) {
    val transition = rememberInfiniteTransition(label = "orb")
    val spin by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(if (active) 1_600 else 6_000, easing = LinearEasing), RepeatMode.Restart),
        label = "orbSpin",
    )
    val breathe by transition.animateFloat(
        initialValue = 0.85f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1_800), RepeatMode.Reverse),
        label = "orbBreathe",
    )
    Canvas(Modifier.size(size)) {
        val center = Offset(this.size.width / 2f, this.size.height / 2f)
        val radius = this.size.minDimension / 2f
        drawCircle(
            brush = Brush.radialGradient(
                listOf(palette.accent.copy(alpha = 0.45f), Color.Transparent),
                center = center,
                radius = radius,
            ),
            radius = radius,
            center = center,
        )
        repeat(2) { index ->
            val angle = spin * 2f * PI.toFloat() + index * PI.toFloat()
            drawArc(
                color = palette.accent.copy(alpha = 0.55f - index * 0.15f),
                startAngle = angle * 180f / PI.toFloat(),
                sweepAngle = 120f,
                useCenter = false,
                topLeft = Offset(center.x - radius * 0.72f, center.y - radius * 0.72f),
                size = Size(radius * 1.44f, radius * 1.44f),
                style = Stroke(width = 1.4f, cap = StrokeCap.Round),
            )
        }
        drawCircle(
            color = palette.accent,
            radius = radius * 0.34f * (if (active) breathe else 1f),
            center = center,
        )
        drawCircle(
            color = palette.accentInk.copy(alpha = 0.75f),
            radius = radius * 0.10f,
            center = Offset(center.x + radius * 0.28f * cos(spin * 2f * PI.toFloat()), center.y + radius * 0.28f * sin(spin * 2f * PI.toFloat())),
        )
    }
}

@Composable
private fun ThinkingDots(palette: TvPalette) {
    val transition = rememberInfiniteTransition(label = "thinking")
    val phase by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1_000, easing = LinearEasing), RepeatMode.Restart),
        label = "thinkingPhase",
    )
    Row(verticalAlignment = Alignment.CenterVertically) {
        repeat(3) { index ->
            val alpha = (0.25f + 0.75f * ((sin((phase + index * 0.22f) * 2f * PI.toFloat()) + 1f) / 2f))
            Box(
                Modifier
                    .padding(end = 4.dp)
                    .size(6.dp)
                    .clip(CircleShape)
                    .background(palette.accent.copy(alpha = alpha)),
            )
        }
        Spacer(Modifier.width(4.dp))
        Text("主机正在组织回答", fontSize = 8.sp, color = palette.text3)
    }
}