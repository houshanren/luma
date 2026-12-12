package ai.luma.android.tv.settings

/// 我的面板的通用行：分组、可选项、开关、整行按钮与滚动容器。

import ai.luma.android.tv.TvAssistantCard
import ai.luma.android.tv.TvHostCard
import ai.luma.android.tv.TvHostLinkState
import ai.luma.android.tv.data.*
import ai.luma.android.tv.player.*
import ai.luma.android.tv.theme.*
import ai.luma.android.tv.live.TvSkillCodeInline
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.PowerSettingsNew
import androidx.compose.material.icons.outlined.Router
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.SettingsRemote
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawOutline
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.HostSession

@Composable
internal fun MePageScroll(focus: FocusRequester, content: @Composable ColumnScope.() -> Unit) {
    val scroll = rememberScrollState()
    Column(
        Modifier
            .fillMaxSize()
            .focusRequester(focus)
            // focusGroup：这一列在焦点树上算「一个整体」，拿到焦点后会直接落到第一个可聚焦的子项。
            // 只用 focusable() 的话焦点会停在这层容器上，方向键在子项之间根本走不动。
            .focusGroup()
            .verticalScroll(scroll),
    ) {
        content()
    }
}

/// 顶部钉住一块、下面单独滚动：观感页用它把「正在播的画面」固定住，
/// 上下选框时预览不动，改完立刻能对上效果。
@Composable
internal fun MePageScrollWithHeader(
    focus: FocusRequester,
    header: @Composable ColumnScope.() -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    val scroll = rememberScrollState()
    Column(Modifier.fillMaxSize()) {
        // 固定区：不进滚动容器，方向键走到下面的选项时这块纹丝不动。
        Column(Modifier.fillMaxWidth()) { header() }
        // 焦点仍挂在滚动这一列上（和 MePageScroll 一致）：外面那层不可聚焦，
        // requester 挂在外层会导致初始 requestFocus 失败，整页被当成「焦点已走」直接关掉。
        Column(
            Modifier
                .fillMaxWidth()
                .weight(1f)
                .focusRequester(focus)
                .focusGroup()
                .verticalScroll(scroll),
        ) {
            content()
        }
    }
}

/// 「我的」里所有可点元素都走这一个入口。
///
/// 两件事必须自己保证，否则遥控器就是「方向键不走、OK 不响」：
/// 1. `clickable` 在这台机器上不一定会自己建出可聚焦节点，所以显式 `focusable()`；
/// 2. OK / Enter 的拦截器要放在 `focusable()` **前面** —— 键事件的 preview 是从根往下
///    走到当前焦点节点为止，放在后面就成了焦点节点的子节点，永远收不到。
@Composable
internal fun Modifier.meClickable(onClick: () -> Unit): Modifier {
    val source = remember { MutableInteractionSource() }
    return this
        .onPreviewKeyEvent { event ->
            if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
            when (event.key) {
                // 遥控器 OK、键盘 Enter / 小键盘 Enter / 空格都算「确定」：
                // 有些外接键盘只发 NumPadEnter，漏掉就会出现「按了没反应」。
                Key.DirectionCenter, Key.Enter, Key.NumPadEnter, Key.Spacebar -> {
                    onClick()
                    true
                }

                else -> false
            }
        }
        .focusable()
        .clickable(indication = null, interactionSource = source, onClick = onClick)
}

/// 「我的」里的焦点提示：双层框，卡片本身不缩放、不抬升、不位移。
///
/// 外圈 1dp 半透明 + 内圈 2dp 实色，中间留一道缝：远看是一块被「套住」的卡，
/// 近看有厚度，比单线描边明显，又不像放大那样让画面抖。
/// 两层都画在卡片自己的绘制层里，不吃布局、不改尺寸。
internal fun Modifier.meFocusFrame(
    focused: Boolean,
    palette: TvPalette,
    frame: Shape,
    gap: Dp = 2.dp,
    innerWidth: Dp = 2.dp,
): Modifier {
    if (!focused) return this
    return drawWithContent {
        drawContent()
        val outerInset = 0.5.dp.toPx()
        val outerStroke = 1.dp.toPx()
        // 缝宽从外圈内沿算起，所以内圈的起点要再退一个缝宽。
        val innerInset = outerInset + outerStroke + gap.toPx()
        val innerStroke = innerWidth.toPx()
        // 外圈压到 45%：只负责圈住这一整块，不跟内圈抢注意力。
        val outer = frame.createOutline(
            Size(size.width - outerInset * 2, size.height - outerInset * 2),
            layoutDirection,
            this,
        )
        translate(outerInset, outerInset) {
            drawOutline(outer, palette.accent.copy(alpha = 0.45f), style = Stroke(outerStroke))
        }
        val inner = frame.createOutline(
            Size(size.width - innerInset * 2, size.height - innerInset * 2),
            layoutDirection,
            this,
        )
        translate(innerInset, innerInset) {
            drawOutline(inner, palette.accent, style = Stroke(innerStroke))
        }
    }
}

@Composable
internal fun MeSection(
    palette: TvPalette,
    title: String,
    hint: String? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val fs = LocalTvFontScale.current
    Column(
        Modifier
            .fillMaxWidth()
            .padding(bottom = 14.dp),
    ) {
        Row(verticalAlignment = Alignment.Bottom) {
            Text(title, fontSize = (13.5 * fs).sp, fontWeight = FontWeight.Bold, color = palette.text)
            if (hint != null) {
                Spacer(Modifier.width(8.dp))
                Text(hint, fontSize = (8.5 * fs).sp, color = palette.text3, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Spacer(Modifier.height(8.dp))
        content()
    }
}

@Composable
internal fun MeSelectable(
    palette: TvPalette,
    selected: Boolean,
    modifier: Modifier,
    onClick: () -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Column(
        modifier
            // 正在选时轻微放大，和「已选」的静态描边区分开。
            .graphicsLayer {
                val scale = if (focused) 1.02f else 1f
                scaleX = scale
                scaleY = scale
            }
            .clip(RoundedCornerShape(14.dp))
            .background(
                when {
                    focused -> palette.surface2
                    selected -> palette.accent.copy(alpha = 0.08f)
                    else -> Color.Transparent
                },
            )
            .border(
                if (focused) 2.dp else 1.dp,
                when {
                    focused -> palette.accent
                    selected -> palette.accent.copy(alpha = 0.55f)
                    else -> palette.line
                },
                RoundedCornerShape(14.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = onClick),
        content = content,
    )
}

@Composable
internal fun MeOption(
    palette: TvPalette,
    label: String,
    detail: String,
    selected: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    Row(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(if (focused) palette.surface2 else palette.surface)
            .border(
                if (focused) 2.dp else 1.dp,
                when {
                    focused -> palette.accent
                    selected -> palette.accent.copy(alpha = 0.5f)
                    else -> palette.line
                },
                RoundedCornerShape(12.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (selected) {
            Box(
                Modifier
                    .width(3.dp)
                    .height(28.dp)
                    .clip(CircleShape)
                    .background(palette.accent),
            )
            Spacer(Modifier.width(10.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(label, fontSize = (12.5 * fs).sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            Text(detail, fontSize = (9 * fs).sp, color = palette.text3, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (selected) {
            // 单选不用勾：左侧已有强调色竖条，右侧再用「已选」两个字点明状态。
            Text("已选", fontSize = (9 * fs).sp, fontWeight = FontWeight.SemiBold, color = palette.accent)
        }
    }
}

/// 一张并排卡片的描述。和 MeOption 同一套语义，只是排成一行多个。
internal data class MeOptionItem(
    val label: String,
    val detail: String,
    val selected: Boolean,
    val onClick: () -> Unit,
)

/// 一组单选卡片的并排形态：一行放 columns 个，说明写得下就一行、写不下给两行再截断。
@Composable
internal fun MeOptionGrid(
    palette: TvPalette,
    items: List<MeOptionItem>,
    columns: Int = 3,
    cellHeight: Dp = 74.dp,
) {
    Column(Modifier.fillMaxWidth()) {
        items.chunked(columns).forEachIndexed { index, rowItems ->
            if (index > 0) Spacer(Modifier.height(8.dp))
            Row(
                Modifier.fillMaxWidth().height(cellHeight),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                rowItems.forEach { item ->
                    MeOptionCell(palette, item, Modifier.weight(1f).fillMaxHeight())
                }
                // 最后一行不满时补空位，卡片不会被拉宽成两倍。
                repeat(columns - rowItems.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun MeOptionCell(
    palette: TvPalette,
    item: MeOptionItem,
    modifier: Modifier,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    Row(
        modifier
            .clip(RoundedCornerShape(12.dp))
            .background(if (focused) palette.surface2 else palette.surface)
            .border(
                if (focused) 2.dp else 1.dp,
                when {
                    focused -> palette.accent
                    item.selected -> palette.accent.copy(alpha = 0.5f)
                    else -> palette.line
                },
                RoundedCornerShape(12.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = item.onClick)
            .padding(horizontal = 11.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (item.selected) {
            Box(
                Modifier
                    .width(3.dp)
                    .height(24.dp)
                    .clip(CircleShape)
                    .background(palette.accent),
            )
            Spacer(Modifier.width(8.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(
                item.label,
                fontSize = (12.5 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                item.detail,
                fontSize = (9 * fs).sp,
                lineHeight = (12 * fs).sp,
                color = palette.text3,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/// 首页这种一屏多段的组标题：比 MeSection 轻，不带底部留白，右侧可挂一个跳转。
@Composable
internal fun MeGroupHeader(
    palette: TvPalette,
    title: String,
    hint: String? = null,
    trailing: (@Composable () -> Unit)? = null,
) {
    val fs = LocalTvFontScale.current
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(title, fontSize = (13.5 * fs).sp, fontWeight = FontWeight.Bold, color = palette.text)
        if (hint != null) {
            Spacer(Modifier.width(8.dp))
            Text(hint, fontSize = (8.5 * fs).sp, color = palette.text3, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.weight(1f))
        trailing?.invoke()
    }
}

@Composable
internal fun MeToggle(
    palette: TvPalette,
    title: String,
    detail: String,
    checked: Boolean,
    modifier: Modifier = Modifier,
    /// 紧凑形态：标题在上、开关在下，一行能并排放三个，说明文字省略。
    compact: Boolean = false,
    onToggle: (Boolean) -> Unit,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    val base = modifier
        .fillMaxWidth()
        .clip(RoundedCornerShape(12.dp))
        .background(if (focused) palette.surface2 else palette.surface)
        .border(
            if (focused) 2.dp else 1.dp,
            if (focused) palette.accent else palette.line,
            RoundedCornerShape(12.dp),
        )
        .onFocusChanged { focused = it.isFocused }
        .meClickable { onToggle(!checked) }

    if (compact) {
        Column(
            base.padding(horizontal = 11.dp, vertical = 9.dp),
        ) {
            Text(
                title,
                fontSize = (11 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
                maxLines = 2,
                lineHeight = (14 * fs).sp,
            )
            Spacer(Modifier.height(7.dp))
            Box(
                Modifier
                    .size(width = 36.dp, height = 20.dp)
                    .clip(CircleShape)
                    .background(if (checked) palette.accent else palette.line),
                contentAlignment = if (checked) Alignment.CenterEnd else Alignment.CenterStart,
            ) {
                Box(
                    Modifier
                        .padding(2.5.dp)
                        .size(15.dp)
                        .clip(CircleShape)
                        .background(Color.White),
                )
            }
        }
        return
    }

    Row(
        base.padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, fontSize = (12.5 * fs).sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            Text(detail, fontSize = (9 * fs).sp, color = palette.text3, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Box(
            Modifier
                .size(width = 40.dp, height = 22.dp)
                .clip(CircleShape)
                .background(if (checked) palette.accent else palette.line),
            contentAlignment = if (checked) Alignment.CenterEnd else Alignment.CenterStart,
        ) {
            Box(
                Modifier
                    .padding(3.dp)
                    .size(16.dp)
                    .clip(CircleShape)
                    .background(Color.White),
            )
        }
    }
}

/// 单行开关：标题在左、说明紧随其后，开关在右。
/// 和档位条并排（说明留空）或整行一行说完时用，比 MeToggle 矮三分之一。
@Composable
internal fun MeToggleInline(
    palette: TvPalette,
    title: String,
    detail: String,
    checked: Boolean,
    modifier: Modifier = Modifier,
    onToggle: (Boolean) -> Unit,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    Row(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(if (focused) palette.surface2 else palette.surface)
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) palette.accent else palette.line,
                RoundedCornerShape(12.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .meClickable { onToggle(!checked) }
            .padding(horizontal = 12.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            title,
            fontSize = (11 * fs).sp,
            fontWeight = FontWeight.SemiBold,
            color = palette.text,
            maxLines = 1,
        )
        if (detail.isNotBlank()) {
            Spacer(Modifier.width(7.dp))
            Text(
                detail,
                fontSize = (8.5 * fs).sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
        } else {
            Spacer(Modifier.weight(1f))
        }
        Spacer(Modifier.width(8.dp))
        Box(
            Modifier
                .size(width = 36.dp, height = 20.dp)
                .clip(CircleShape)
                .background(if (checked) palette.accent else palette.line),
            contentAlignment = if (checked) Alignment.CenterEnd else Alignment.CenterStart,
        ) {
            Box(
                Modifier
                    .padding(2.5.dp)
                    .size(15.dp)
                    .clip(CircleShape)
                    .background(Color.White),
            )
        }
    }
}

@Composable
internal fun MeWideAction(
    palette: TvPalette,
    label: String,
    modifier: Modifier,
    hint: String? = null,
    /// 低调款：底色永远是普通卡片，选中只加深描边。给「不是重点、但要知道能点」的按钮用。
    quiet: Boolean = false,
    onClick: () -> Unit,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    val filled = focused && !quiet
    Box(
        modifier
            .clip(RoundedCornerShape(12.dp))
            .background(if (filled) palette.accent else palette.surface)
            .border(
                when {
                    filled -> 2.dp
                    focused -> 2.dp
                    else -> 1.dp
                },
                when {
                    filled -> palette.accent
                    focused -> palette.text2
                    else -> palette.line
                },
                RoundedCornerShape(12.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick = onClick)
            .padding(vertical = 11.dp),
        contentAlignment = Alignment.Center,
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                label,
                fontSize = (11.5 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = if (filled) palette.accentInk else palette.text,
            )
            // 小字放在按钮里：页面上不再需要额外的分组标题和脚注。
            if (hint != null) {
                Spacer(Modifier.height(2.dp))
                Text(
                    hint,
                    fontSize = (8.5 * fs).sp,
                    color = if (filled) palette.accentInk.copy(alpha = 0.78f) else palette.text3,
                    maxLines = 1,
                )
            }
        }
    }
}
