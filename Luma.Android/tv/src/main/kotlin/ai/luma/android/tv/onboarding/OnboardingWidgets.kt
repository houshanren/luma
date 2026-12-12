package ai.luma.android.tv.onboarding

import ai.luma.android.tv.theme.TvPalette
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/// 引导里所有「可选卡片」共用的一层皮，三种状态各自有明确长相：
/// - 已选（光标不在上面）：淡强调底色 + 2dp 强调描边 + 右上角实心点
/// - 选择中（光标在上面）：强调底更浓 + **3dp 实心强调描边** + 放大 + 文字变强调色
/// - 都没选中：普通面色 + 1dp 分隔线
internal fun Modifier.optionSurface(
    palette: TvPalette,
    selected: Boolean,
    focused: Boolean,
    shape: androidx.compose.ui.graphics.Shape,
): Modifier = this
    .graphicsLayer {
        // 光标落上来再放大一点点：和「已选」的淡底 + 小圆点又拉开一层。
        val s = if (focused) 1.03f else 1f
        scaleX = s
        scaleY = s
    }
    .clip(shape)
    .background(
        when {
            focused -> palette.accent.copy(alpha = 0.22f)
            selected -> palette.accent.copy(alpha = 0.12f)
            else -> palette.surface
        },
    )
    .border(
        width = when {
            focused -> 3.dp
            selected -> 2.dp
            else -> 1.dp
        },
        color = when {
            focused -> palette.accent
            selected -> palette.accent.copy(alpha = 0.8f)
            else -> palette.line
        },
        shape = shape,
    )

/// 已选标记：一个实心小圆点，不用打勾（用户要求：勾只属于单选以外的语义，选项本身用点）。
/// 只在「已选但光标不在」时出现——光标在时靠更粗的描边 + 放大来区分「正在选」。
@Composable
internal fun SelectedBadge(
    palette: TvPalette,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier
            .size(9.dp)
            .clip(androidx.compose.foundation.shape.CircleShape)
            .background(palette.accent),
    )
}

/// 引导里的两个基础按钮：实心主按钮与描边次按钮。
@Composable
internal fun PrimaryButton(
    label: String,
    palette: TvPalette,
    focusRequester: FocusRequester,
    onUp: (() -> Unit)? = null,
    onLeft: (() -> Unit)? = null,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    // 「下一步」永远是实心块：和选项的「描边 / 淡底」分得很开；
    // 光标落上来时再厚一圈深色描边并放大，和「已选」不会混。
    val scale by androidx.compose.animation.core.animateFloatAsState(
        targetValue = if (focused) 1.03f else 1f,
        animationSpec = androidx.compose.animation.core.tween(110),
        label = "nextScale",
    )
    Box(
        Modifier
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .focusRequester(focusRequester)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when {
                    // 这台遥控器的 OK 不进 clickable：和 MeWidgets.meClickable 一样自己认。
                    event.key == Key.DirectionCenter || event.key == Key.Enter -> {
                        onClick()
                        true
                    }

                    event.key == Key.DirectionUp && onUp != null -> {
                        onUp()
                        true
                    }

                    event.key == Key.DirectionLeft && onLeft != null -> {
                        onLeft()
                        true
                    }

                    else -> false
                }
            }
            .onFocusChanged { focused = it.isFocused }
            .clip(RoundedCornerShape(12.dp))
            .background(palette.accent)
            .border(
                width = if (focused) 2.5.dp else 0.dp,
                color = if (focused) palette.text.copy(alpha = 0.9f) else Color.Transparent,
                shape = RoundedCornerShape(12.dp),
            )
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
                onClick = onClick,
            )
            .padding(horizontal = 34.dp, vertical = 12.dp),
    ) {
        Text(label, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = palette.accentInk)
    }
}

@Composable
internal fun GhostButton(
    label: String,
    palette: TvPalette,
    focusRequester: FocusRequester,
    onLeft: () -> Unit,
    onRight: () -> Unit,
    onDown: () -> Unit,
    onUp: (() -> Unit)? = null,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box(
        Modifier
            .focusRequester(focusRequester)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    // 同上：OK 自己认，别指望 clickable。
                    Key.DirectionCenter, Key.Enter -> { onClick(); true }
                    Key.DirectionLeft -> { onLeft(); true }
                    Key.DirectionRight -> { onRight(); true }
                    Key.DirectionUp -> { onUp?.invoke() ?: return@onPreviewKeyEvent false; true }
                    Key.DirectionDown -> { onDown(); true }
                    else -> false
                }
            }
            .onFocusChanged { focused = it.isFocused }
            .clip(RoundedCornerShape(12.dp))
            .background(palette.surface)
            .border(
                width = if (focused) 2.dp else 1.dp,
                color = if (focused) palette.accent else palette.line,
                shape = RoundedCornerShape(12.dp),
            )
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
                onClick = onClick,
            )
            .padding(horizontal = 20.dp, vertical = 11.dp),
    ) {
        Text(label, fontSize = 13.sp, color = if (focused) palette.accent else palette.text2)
    }
}