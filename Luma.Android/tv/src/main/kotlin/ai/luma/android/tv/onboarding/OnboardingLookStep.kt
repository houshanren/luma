package ai.luma.android.tv.onboarding

import ai.luma.android.tv.data.TvAccent
import ai.luma.android.tv.data.TvAppearance
import ai.luma.android.tv.data.TvFontSize
import ai.luma.android.tv.data.TvLayout
import ai.luma.android.tv.theme.CUSTOM_ACCENT_HUES
import ai.luma.android.tv.theme.TvPalette
import ai.luma.android.tv.theme.accentSwatch
import ai.luma.android.tv.theme.parseHexColor
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

private val CUSTOM_HUES = CUSTOM_ACCENT_HUES

// MARK: - 第一步：眼感 + 排布

@Composable
internal fun LookStep(
    palette: TvPalette,
    appearance: TvAppearance,
    onAppearance: (TvAppearance) -> Unit,
    accent: TvAccent,
    onAccent: (TvAccent) -> Unit,
    customAccent: String,
    onCustomAccent: (String) -> Unit,
    layout: TvLayout,
    onLayout: (TvLayout) -> Unit,
    fontSize: TvFontSize,
    onFontSize: (TvFontSize) -> Unit,
    /// 壳层底栏「下一步」的焦点：本页最后一行往下就落到它。
    nextFocus: FocusRequester,
    /// 底栏按 ↑ 的信号：把焦点收回本页第一排。
    footerUp: Int,
) {
    val appearanceFocus = remember { List(TvAppearance.entries.size) { FocusRequester() } }
    val accentFocus = remember { List(TvAccent.entries.size) { FocusRequester() } }
    val fontFocus = remember { List(TvFontSize.entries.size) { FocusRequester() } }
    val layoutFocus = remember { List(TvLayout.entries.size) { FocusRequester() } }

    // 进页面默认停在底栏「下一步」（壳层负责），这里只留「底栏按 ↑ 回本页设置」的落点。
    val defaultFocus = appearanceFocus[appearance.ordinal.coerceIn(0, appearanceFocus.lastIndex)]
    // 底栏按 ↑：把焦点收回本页第一排（当前选中的那一项）。请求两遍，
    // 防第一次刚好撞上滚动 / 布局，焦点留在底栏上没回来。
    // 记住进入这一页时的计数：在别的页按过 ↑ 不能带进来，否则一翻页就把默认落点抢走。
    val enteredAtUp = remember { footerUp }
    LaunchedEffect(footerUp) {
        if (footerUp == enteredAtUp) return@LaunchedEffect
        repeat(2) {
            runCatching { defaultFocus.requestFocus() }
            kotlinx.coroutines.delay(60)
        }
    }

    // 焦点：主题 → 强调色两行 → 排布 → 下一步。
    fun toAccent(index: Int) = runCatching { accentFocus[index.coerceIn(0, accentFocus.lastIndex)].requestFocus() }

    Column(
        Modifier.fillMaxSize().padding(horizontal = 40.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        // 1080p 下这一页本来就比一屏高：内容自己滚动，别再把东西裁掉。
        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
        Spacer(Modifier.height(18.dp))
        Text(
            "先把眼睛伺候舒服",
            fontSize = 30.sp,
            fontWeight = FontWeight.Bold,
            letterSpacing = 1.sp,
            color = palette.text,
            textAlign = TextAlign.Center,
        )
        Text(
            "主题、强调色、窗口怎么排，三件小事定下整个客厅的气质。",
            fontSize = 13.sp,
            color = palette.text2,
            modifier = Modifier.padding(top = 6.dp),
        )

        Spacer(Modifier.height(26.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            TvAppearance.entries.forEachIndexed { index, option ->
                AppearanceChip(
                    option = option,
                    selected = option == appearance,
                    palette = palette,
                    focusRequester = appearanceFocus[index],
                    onLeft = { if (index > 0) appearanceFocus[index - 1].requestFocus() },
                    onRight = {
                        if (index < appearanceFocus.lastIndex) appearanceFocus[index + 1].requestFocus()
                        else toAccent(0)
                    },
                    onDown = { toAccent(if (option == appearance) accent.ordinal else index * 2) },
                    onClick = { onAppearance(option) },
                )
            }
        }

        Spacer(Modifier.height(20.dp))
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(0, 6).forEach { rowStart ->
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    (rowStart until rowStart + 6).forEach { index ->
                        val option = TvAccent.entries[index]
                        AccentDot(
                            option = option,
                            tint = accentSwatch(palette.dark, option, customAccent),
                            selected = option == accent,
                            palette = palette,
                            focusRequester = accentFocus[index],
                            onLeft = {
                                when {
                                    index > rowStart -> accentFocus[index - 1].requestFocus()
                                    index == 6 -> appearanceFocus[1].requestFocus()
                                    else -> nextFocus.requestFocus()
                                }
                            },
                            onRight = {
                                when {
                                    index < rowStart + 5 -> accentFocus[index + 1].requestFocus()
                                    index == 5 -> appearanceFocus[2].requestFocus()
                                    else -> nextFocus.requestFocus()
                                }
                            },
                            onUp = {
                                when {
                                    index >= 6 -> accentFocus[index - 6].requestFocus()
                                    else -> appearanceFocus[(index / 4).coerceIn(0, 2)].requestFocus()
                                }
                            },
                            onDown = {
                                when {
                                    index < 6 -> accentFocus[index + 6].requestFocus()
                                    else -> fontFocus[(index - 6).coerceIn(0, fontFocus.lastIndex)].requestFocus()
                                }
                            },
                            onClick = {
                                // 自定义：第一次点选中它，再点一次在 12 个色相里轮换。
                                if (option == TvAccent.Custom && accent == TvAccent.Custom) {
                                    val next = (CUSTOM_HUES.indexOfFirst { it.equals(customAccent, true) } + 1)
                                        .mod(CUSTOM_HUES.size)
                                    onCustomAccent(CUSTOM_HUES[next])
                                } else {
                                    onAccent(option)
                                }
                            },
                        )
                    }
                }
            }
        }
        if (accent == TvAccent.Custom) {
            Spacer(Modifier.height(9.dp))
            // 12 个色相直接铺出来：当前选中的那枚带白描边，再按 OK 顺时针轮换。
            Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                CUSTOM_HUES.forEach { hex ->
                    val picked = hex.equals(customAccent, ignoreCase = true)
                    Box(
                        Modifier
                            .size(if (picked) 20.dp else 14.dp)
                            .clip(CircleShape)
                            .background(parseHexColor(hex) ?: palette.accent)
                            .border(
                                if (picked) 2.dp else 0.dp,
                                if (picked) palette.text else Color.Transparent,
                                CircleShape,
                            ),
                    )
                }
            }
            Text(
                "自定义：再按一次 OK，在 12 个色相里轮换",
                fontSize = 9.sp,
                color = palette.text3,
                modifier = Modifier.padding(top = 6.dp),
            )
        }

        Spacer(Modifier.height(14.dp))
        // 字号：整台电视的界面字都在这一档上，引导里就该让人先调舒服。
        Text("界面字号", fontSize = 10.sp, letterSpacing = 2.sp, color = palette.text3)
        Spacer(Modifier.height(7.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            TvFontSize.entries.forEachIndexed { index, option ->
                FontChip(
                    option = option,
                    selected = option == fontSize,
                    palette = palette,
                    focusRequester = fontFocus[index],
                    onLeft = {
                        if (index > 0) fontFocus[index - 1].requestFocus() else accentFocus[6].requestFocus()
                    },
                    onRight = {
                        if (index < fontFocus.lastIndex) fontFocus[index + 1].requestFocus()
                        else nextFocus.requestFocus()
                    },
                    onUp = { accentFocus[6 + index.coerceIn(0, 5)].requestFocus() },
                    onDown = { layoutFocus[index.coerceIn(0, layoutFocus.lastIndex)].requestFocus() },
                    onClick = { onFontSize(option) },
                )
            }
        }

        Spacer(Modifier.height(14.dp))
        Text("窗口排布", fontSize = 10.sp, letterSpacing = 2.sp, color = palette.text3)
        Spacer(Modifier.height(8.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            TvLayout.entries.forEachIndexed { index, option ->
                LayoutPreview(
                    option = option,
                    selected = option == layout,
                    palette = palette,
                    focusRequester = layoutFocus[index],
                    onLeft = {
                        when {
                            index > 0 -> layoutFocus[index - 1].requestFocus()
                            else -> fontFocus[0].requestFocus()
                        }
                    },
                    onRight = {
                        if (index < layoutFocus.lastIndex) layoutFocus[index + 1].requestFocus()
                        else nextFocus.requestFocus()
                    },
                    onUp = { fontFocus[index.coerceIn(0, fontFocus.lastIndex)].requestFocus() },
                    onDown = { nextFocus.requestFocus() },
                    onClick = { onLayout(option) },
                )
            }
        }
        Spacer(Modifier.height(6.dp))
        }
    }
}

/// 字号三档：左边一个按档位缩放的「Aa」，选中的那档直接看得见大小差别。
@Composable
private fun FontChip(
    option: TvFontSize,
    selected: Boolean,
    palette: TvPalette,
    focusRequester: FocusRequester,
    onLeft: () -> Unit,
    onRight: () -> Unit,
    onUp: () -> Unit,
    onDown: () -> Unit,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier
                .focusRequester(focusRequester)
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        // 这台遥控器的 OK 不进 clickable：自绘选项都得自己认。
                        Key.DirectionCenter, Key.Enter -> { onClick(); true }
                        Key.DirectionLeft -> { onLeft(); true }
                        Key.DirectionRight -> { onRight(); true }
                        Key.DirectionUp -> { onUp(); true }
                        Key.DirectionDown -> { onDown(); true }
                        else -> false
                    }
                }
                .onFocusChanged { focused = it.isFocused }
                .optionSurface(palette = palette, selected = selected, focused = focused, shape = RoundedCornerShape(12.dp))
                .clickable(indication = null, interactionSource = remember { MutableInteractionSource() }) { onClick() }
                .padding(horizontal = 16.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                "Aa",
                fontSize = (11 * option.scale).sp,
                fontWeight = FontWeight.Bold,
                color = if (focused || selected) palette.accent else palette.text2,
            )
            Text(
                option.label,
                fontSize = 12.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = if (focused || selected) palette.accent else palette.text2,
                modifier = Modifier.padding(start = 8.dp),
            )
            // 字号是「单选设置」，不画勾：已选给一枚小字标签，正在选靠聚焦描边，两种状态一眼分得开。
            if (selected && !focused) {
                Text(
                    "已选",
                    fontSize = 9.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.accent,
                    modifier = Modifier.padding(start = 7.dp),
                )
            }
        }
    }
}

@Composable
private fun AppearanceChip(
    option: TvAppearance,
    selected: Boolean,
    palette: TvPalette,
    focusRequester: FocusRequester,
    onLeft: () -> Unit,
    onRight: () -> Unit,
    onDown: () -> Unit,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier
                .focusRequester(focusRequester)
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionCenter, Key.Enter -> { onClick(); true }
                        Key.DirectionLeft -> { onLeft(); true }
                        Key.DirectionRight -> { onRight(); true }
                        Key.DirectionDown -> { onDown(); true }
                        else -> false
                    }
                }
                .onFocusChanged { focused = it.isFocused }
                .optionSurface(palette = palette, selected = selected, focused = focused, shape = RoundedCornerShape(12.dp))
                .clickable(
                    indication = null,
                    interactionSource = remember { MutableInteractionSource() },
                    onClick = onClick,
                )
                .padding(horizontal = 16.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            // 三格小窗直接示意深浅：浅色白底、深色黑底、跟随系统一半一半。
            Box(
                Modifier
                    .size(width = 30.dp, height = 20.dp)
                    .clip(RoundedCornerShape(5.dp))
                    .border(1.dp, palette.lineStrong, RoundedCornerShape(5.dp)),
            ) {
                when (option) {
                    TvAppearance.Light -> Box(Modifier.fillMaxSize().background(Color(0xFFF7F7F8)))
                    TvAppearance.Dark -> Box(Modifier.fillMaxSize().background(Color(0xFF1B1D23)))
                    TvAppearance.System -> {
                        Row(Modifier.fillMaxSize()) {
                            Box(Modifier.weight(1f).fillMaxSize().background(Color(0xFFF7F7F8)))
                            Box(Modifier.weight(1f).fillMaxSize().background(Color(0xFF1B1D23)))
                        }
                    }
                }
            }
            Text(
                option.label,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (focused || selected) palette.accent else palette.text2,
                modifier = Modifier.padding(start = 9.dp),
            )
            // 主题：已选用「已选」两个字，不用勾；正在选仍靠 3dp 实心描边 + 放大。
            if (selected && !focused) {
                Text(
                    "已选",
                    fontSize = 9.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.accent,
                    modifier = Modifier.padding(start = 7.dp),
                )
            }
        }
    }
}

@Composable
private fun AccentDot(
    option: TvAccent,
    tint: Color,
    selected: Boolean,
    palette: TvPalette,
    focusRequester: FocusRequester,
    onLeft: () -> Unit,
    onRight: () -> Unit,
    onUp: () -> Unit,
    onDown: () -> Unit,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Column(
        Modifier
            .width(78.dp)
            .focusRequester(focusRequester)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionCenter, Key.Enter -> { onClick(); true }
                    Key.DirectionLeft -> { onLeft(); true }
                    Key.DirectionRight -> { onRight(); true }
                    Key.DirectionUp -> { onUp(); true }
                    Key.DirectionDown -> { onDown(); true }
                    else -> false
                }
            }
            .onFocusChanged { focused = it.isFocused }
            .optionSurface(palette = palette, selected = selected, focused = focused, shape = RoundedCornerShape(12.dp))
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
                onClick = onClick,
            )
            .padding(vertical = 7.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        // 强调色不画勾：已选在色点外面套一圈 2dp 强调环（勾会把色块本身盖住），
        // 正在选时由 optionSurface 的 3dp 实心描边 + 放大负责。
        Box(
            Modifier
                .size(34.dp),
            contentAlignment = Alignment.Center,
        ) {
            if (selected) {
                Box(
                    Modifier
                        .fillMaxSize()
                        .border(2.dp, palette.accent, CircleShape),
                )
            }
            Box(
                Modifier
                    .size(26.dp)
                    .optionSurface(palette = palette, selected = false, focused = focused, shape = CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Box(
                    Modifier
                        .fillMaxSize()
                        .clip(CircleShape)
                        .background(tint),
                )
            }
        }
        Text(
            option.label,
            fontSize = 9.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            color = if (focused || selected) palette.accent else palette.text2,
            modifier = Modifier.padding(top = 5.dp),
        )
    }
}

/// 排布预览里「选中」时的呼吸系数：未选中恒为 1，选中时在 0.35–1 之间来回。
@Composable
private fun SelectionPulse(selected: Boolean): Float {
    if (!selected) return 1f
    val transition = rememberInfiniteTransition(label = "layoutPulse")
    val value by transition.animateFloat(
        initialValue = 0.35f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            tween(1_500, easing = FastOutSlowInEasing),
            RepeatMode.Reverse,
        ),
        label = "layoutPulseValue",
    )
    return value
}

/// 排布预览：三张 16:9 的小窗，直接把顶栏 / 侧栏 / 沉浸画出来。
@Composable
private fun LayoutPreview(
    option: TvLayout,
    selected: Boolean,
    palette: TvPalette,
    focusRequester: FocusRequester,
    onLeft: () -> Unit,
    onRight: () -> Unit,
    onUp: () -> Unit,
    onDown: () -> Unit,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    // 选中的排布自己在动：顶栏导航块、侧栏高亮条、沉浸小圆点都会呼吸，
    // 「选中」不只是描边变色，而是把那种摆法演给你看。
    val pulse = SelectionPulse(selected)
    Box {
        Column(
            Modifier
                .focusRequester(focusRequester)
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionCenter, Key.Enter -> { onClick(); true }
                        Key.DirectionLeft -> { onLeft(); true }
                        Key.DirectionRight -> { onRight(); true }
                        Key.DirectionUp -> { onUp(); true }
                        Key.DirectionDown -> { onDown(); true }
                        else -> false
                    }
                }
                .onFocusChanged { focused = it.isFocused }
                .optionSurface(palette = palette, selected = selected, focused = focused, shape = RoundedCornerShape(14.dp))
                .clickable(
                    indication = null,
                    interactionSource = remember { MutableInteractionSource() },
                    onClick = onClick,
                )
                .padding(8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Box(
                Modifier
                    .size(width = 210.dp, height = 120.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(if (palette.dark) Color(0xFF11131A) else Color(0xFFF3F4F7)),
            ) {
                val bar = if (palette.dark) Color(0xFF262B36) else Color(0xFFE1E4EA)
                val tile = if (palette.dark) Color(0xFF1C2029) else Color(0xFFE9ECF1)
                when (option) {
                    TvLayout.Top -> {
                        Box(Modifier.fillMaxWidth().height(14.dp).background(bar))
                        // 顶栏里「当前页」那一段会亮起来
                        Box(
                            Modifier
                                .padding(start = 8.dp, top = 3.dp)
                                .size(width = 34.dp, height = 8.dp)
                                .clip(RoundedCornerShape(4.dp))
                                .background(palette.accent.copy(alpha = pulse)),
                        )
                        Column(Modifier.fillMaxSize().padding(top = 20.dp, start = 8.dp, end = 8.dp)) {
                            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                repeat(3) { Box(Modifier.size(24.dp, 18.dp).clip(RoundedCornerShape(3.dp)).background(tile)) }
                            }
                        }
                    }
                    TvLayout.Side -> {
                        Box(Modifier.fillMaxHeight().width(24.dp).background(bar))
                        Box(
                            Modifier
                                .padding(top = 10.dp)
                                .size(width = 24.dp, height = 22.dp)
                                .background(palette.accent.copy(alpha = pulse)),
                        )
                        Row(Modifier.fillMaxSize().padding(start = 30.dp, top = 10.dp, end = 8.dp)) {
                            repeat(3) { Box(Modifier.size(24.dp, 30.dp).clip(RoundedCornerShape(3.dp)).background(tile)) }
                        }
                    }
                    TvLayout.Immersive -> {
                        Column(Modifier.fillMaxSize().padding(8.dp)) {
                            repeat(2) {
                                Row(horizontalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.padding(bottom = 4.dp)) {
                                    repeat(4) { Box(Modifier.size(30.dp, 26.dp).clip(RoundedCornerShape(3.dp)).background(tile)) }
                                }
                            }
                        }
                        Box(
                            Modifier
                                .align(Alignment.TopEnd)
                                .padding(5.dp)
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(palette.accent.copy(alpha = 0.35f + 0.65f * pulse)),
                        )
                    }
                }
            }
            Text(
                option.label,
                fontSize = 11.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = if (focused || selected) palette.accent else palette.text2,
                modifier = Modifier.padding(top = 6.dp),
            )
        }
        if (selected && !focused) {
            SelectedBadge(palette, Modifier.align(Alignment.TopEnd).padding(8.dp))
        }
    }
}