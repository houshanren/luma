package ai.luma.android.tv.onboarding

import ai.luma.android.tv.data.TvNightMode
import ai.luma.android.tv.data.TvPictureFit
import ai.luma.android.tv.data.TvPictureMode
import ai.luma.android.tv.data.TvPrefs
import ai.luma.android.tv.data.TvSubtitleSize
import ai.luma.android.tv.player.TvMatchSurroundStage
import ai.luma.android.tv.player.TvPicturePreview
import ai.luma.android.tv.player.TvPictureSample
import ai.luma.android.tv.player.TvSoundLevelBars
import ai.luma.android.tv.player.TvSoundMode
import ai.luma.android.tv.player.TvSoundTweaks
import ai.luma.android.tv.player.rememberSoundPreview
import ai.luma.android.tv.theme.TvPalette
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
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
import androidx.compose.foundation.layout.widthIn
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

// MARK: - 第二步：观感

@Composable
internal fun ViewStep(
    palette: TvPalette,
    pictureMode: TvPictureMode,
    onPictureMode: (TvPictureMode) -> Unit,
    pictureFit: TvPictureFit,
    onPictureFit: (TvPictureFit) -> Unit,
    pictureScale: Int,
    onPictureScale: (Int) -> Unit,
    nightMode: TvNightMode,
    onNightMode: (TvNightMode) -> Unit,
    subtitleSize: TvSubtitleSize,
    onSubtitleSize: (TvSubtitleSize) -> Unit,
    /// 壳层底栏「下一步」的焦点：本页最后一行往下就落到它。
    nextFocus: FocusRequester,
    /// 底栏按 ↑ 的信号：把焦点收回本页第一排。
    footerUp: Int,
) {
    val modeFocus = remember { List(TvPictureMode.entries.size) { FocusRequester() } }
    val fitFocus = remember { List(TvPictureFit.entries.size) { FocusRequester() } }
    val scaleFocus = remember { List(3) { FocusRequester() } }
    val nightFocus = remember { List(TvNightMode.entries.size) { FocusRequester() } }
    val subFocus = remember { List(TvSubtitleSize.entries.size) { FocusRequester() } }
    val scales = listOf(100, 97, 94)
    // 进页面默认停在底栏「下一步」（壳层负责），这里只留「底栏按 ↑ 回本页设置」的落点。
    val defaultFocus = modeFocus[pictureMode.ordinal.coerceIn(0, modeFocus.lastIndex)]
    // 底栏按 ↑：回到本页设置（当前选中的那一项）；请求两遍，防止撞上布局落空。
    // 记住进入这一页时的计数：在别的页按过 ↑ 不能带进来，否则一翻页就把默认落点抢走。
    val enteredAtUp = remember { footerUp }
    LaunchedEffect(footerUp) {
        if (footerUp == enteredAtUp) return@LaunchedEffect
        repeat(2) {
            runCatching { defaultFocus.requestFocus() }
            kotlinx.coroutines.delay(60)
        }
    }

    Column(
        Modifier.fillMaxSize().padding(horizontal = 32.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Spacer(Modifier.height(8.dp))
        Text("让画面更像影院", fontSize = 26.sp, fontWeight = FontWeight.Bold, color = palette.text)
        Text(
            "左边是一块正在播的画面，改哪一项它都会当场跟着变；右边四件都是真会作用到播放上的设置。",
            fontSize = 11.sp,
            color = palette.text2,
            modifier = Modifier.padding(top = 4.dp),
        )
        Spacer(Modifier.height(10.dp))
        // 左右两栏都撑满剩余高度：左栏的画面吃掉所有纵向余量，右栏是一张等分的设置面板，
        // 整屏上下不再留一段空档，右边的档位也不至于缩成一小撮。
        Row(
            Modifier.weight(1f).fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(18.dp),
            verticalAlignment = Alignment.Top,
        ) {
            Column(Modifier.weight(0.6f).fillMaxHeight()) {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    TvPictureMode.entries.forEachIndexed { index, option ->
                        PictureChoice(
                            option = option,
                            selected = pictureMode == option,
                            palette = palette,
                            focusRequester = modeFocus[index],
                            modifier = Modifier.weight(1f),
                            onLeft = {
                                if (index > 0) modeFocus[index - 1].requestFocus() else modeFocus.last().requestFocus()
                            },
                            onRight = {
                                if (index < modeFocus.lastIndex) modeFocus[index + 1].requestFocus()
                                else fitFocus[0].requestFocus()
                            },
                            onDown = { fitFocus[pictureFit.ordinal.coerceIn(0, fitFocus.lastIndex)].requestFocus() },
                            onClick = { onPictureMode(option) },
                        )
                    }
                }
                Spacer(Modifier.height(10.dp))
                // 左边一块「正在播」的实时预览：比例、缩放、护眼、字幕全都作用在这幅画面上。
                TvPicturePreview(
                    mode = pictureMode,
                    fit = pictureFit,
                    scalePercent = pictureScale,
                    night = nightMode,
                    subtitle = subtitleSize,
                    modifier = Modifier.fillMaxWidth().weight(1f),
                )
                Spacer(Modifier.height(6.dp))
                Text(
                    "改比例、缩放、护眼，上面的画面立刻跟着变；右侧字幕只影响文字字幕。",
                    fontSize = 9.sp,
                    color = palette.text3,
                )
            }

            Column(
                Modifier
                    .weight(0.4f)
                    .fillMaxHeight()
                    .clip(RoundedCornerShape(16.dp))
                    .background(palette.surface)
                    .border(1.dp, palette.line, RoundedCornerShape(16.dp))
                    .padding(vertical = 4.dp),
            ) {
                OptionRow(
                    modifier = Modifier.weight(1f),
                    label = "画面比例",
                    palette = palette,
                    options = TvPictureFit.entries.map { it.label },
                    selected = pictureFit.ordinal,
                    focusers = fitFocus,
                    onUp = { modeFocus[1].requestFocus() },
                    onDown = { scaleFocus[pictureScale.let { s -> scales.indexOf(s) }.coerceAtLeast(0)].requestFocus() },
                    onPick = { onPictureFit(TvPictureFit.entries[it]) },
                )
                OptionDivider(palette)
                OptionRow(
                    modifier = Modifier.weight(1f),
                    label = "画面缩放",
                    palette = palette,
                    options = scales.map { "$it%" },
                    selected = scales.indexOf(pictureScale).coerceAtLeast(0),
                    focusers = scaleFocus,
                    onUp = { fitFocus[pictureFit.ordinal.coerceIn(0, fitFocus.lastIndex)].requestFocus() },
                    onDown = { nightFocus[nightMode.ordinal.coerceIn(0, nightFocus.lastIndex)].requestFocus() },
                    onPick = { onPictureScale(scales[it]) },
                )
                OptionDivider(palette)
                OptionRow(
                    modifier = Modifier.weight(1f),
                    label = "夜间护眼",
                    palette = palette,
                    options = TvNightMode.entries.map { it.label },
                    selected = nightMode.ordinal,
                    focusers = nightFocus,
                    onUp = { scaleFocus[0].requestFocus() },
                    onDown = { subFocus[subtitleSize.ordinal.coerceIn(0, subFocus.lastIndex)].requestFocus() },
                    onPick = { onNightMode(TvNightMode.entries[it]) },
                )
                OptionDivider(palette)
                OptionRow(
                    modifier = Modifier.weight(1f),
                    label = "字幕字号",
                    palette = palette,
                    options = TvSubtitleSize.entries.map { it.label },
                    selected = subtitleSize.ordinal,
                    focusers = subFocus,
                    onUp = { nightFocus[0].requestFocus() },
                    onDown = { nextFocus.requestFocus() },
                    onPick = { onSubtitleSize(TvSubtitleSize.entries[it]) },
                )
            }
        }
        Spacer(Modifier.height(6.dp))
    }
}

/// 面板里的一行设置：标题与当前档位一行，下面一排等宽档位，整行在面板里等分高度。
@Composable
private fun OptionRow(
    modifier: Modifier,
    label: String,
    palette: TvPalette,
    options: List<String>,
    selected: Int,
    focusers: List<FocusRequester>,
    onUp: () -> Unit,
    onDown: () -> Unit,
    onPick: (Int) -> Unit,
) {
    Column(
        modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 6.dp),
        verticalArrangement = Arrangement.Center,
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(
                label,
                fontSize = 10.sp,
                letterSpacing = 1.sp,
                color = palette.text3,
                modifier = Modifier.weight(1f),
            )
            Text(
                options.getOrNull(selected).orEmpty(),
                fontSize = 10.sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.accent,
            )
        }
        Spacer(Modifier.height(8.dp))
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            options.forEachIndexed { index, text ->
                SettingChip(
                    text = text,
                    selected = index == selected,
                    palette = palette,
                    focusRequester = focusers[index],
                    modifier = Modifier.weight(1f),
                    onLeft = { if (index > 0) focusers[index - 1].requestFocus() else onUp() },
                    onRight = { if (index < options.lastIndex) focusers[index + 1].requestFocus() else onDown() },
                    onUp = onUp,
                    onDown = onDown,
                    onClick = { onPick(index) },
                )
            }
        }
    }
}

@Composable
private fun OptionDivider(palette: TvPalette) {
    Box(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp)
            .height(1.dp)
            .background(palette.line),
    )
}

@Composable
private fun SettingChip(
    text: String,
    selected: Boolean,
    palette: TvPalette,
    focusRequester: FocusRequester,
    modifier: Modifier = Modifier,
    onLeft: () -> Unit,
    onRight: () -> Unit,
    onUp: () -> Unit,
    onDown: () -> Unit,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box(
        modifier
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
            .optionSurface(palette = palette, selected = selected, focused = focused, shape = RoundedCornerShape(10.dp))
            .clickable(indication = null, interactionSource = remember { MutableInteractionSource() }) { onClick() }
            .padding(horizontal = 8.dp, vertical = 12.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text,
            fontSize = 11.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            color = if (focused || selected) palette.accent else palette.text2,
            maxLines = 1,
        )
        if (selected && !focused) {
            SelectedBadge(palette, Modifier.align(Alignment.TopEnd).padding(4.dp))
        }
    }
}

/// 观感对比：同一幅 Canvas 试片，左边不套矩阵，右边套当前档位。
@Composable
private fun PictureSamplePane(
    label: String,
    mode: TvPictureMode,
    palette: TvPalette,
    highlighted: Boolean,
    modifier: Modifier,
) {
    Column(modifier) {
        TvPictureSample(
            mode = mode,
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f)
                .clip(RoundedCornerShape(12.dp))
                .border(
                    if (highlighted) 2.dp else 1.dp,
                    if (highlighted) palette.accent else palette.line,
                    RoundedCornerShape(12.dp),
                ),
        )
        Text(
            label,
            fontSize = 10.sp,
            color = if (highlighted) palette.accent else palette.text3,
            modifier = Modifier.padding(top = 5.dp),
        )
    }
}

@Composable
private fun PictureChoice(
    option: TvPictureMode,
    selected: Boolean,
    palette: TvPalette,
    focusRequester: FocusRequester,
    modifier: Modifier = Modifier,
    onLeft: () -> Unit,
    onRight: () -> Unit,
    onDown: () -> Unit,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val gradient = when (option) {
        TvPictureMode.Off -> listOf(Color(0xFF8A93A3), Color(0xFFC9D0DB))
        TvPictureMode.Cinema -> listOf(Color(0xFF2B3A55), Color(0xFF7FA7C9))
        TvPictureMode.Vivid -> listOf(Color(0xFFFFB36B), Color(0xFFFF6B9A))
    }
    Box(modifier) {
        Column(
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
                .optionSurface(palette = palette, selected = selected, focused = focused, shape = RoundedCornerShape(18.dp))
                .clickable(indication = null, interactionSource = remember { MutableInteractionSource() }) { onClick() }
                .padding(14.dp),
        ) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(112.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Brush.verticalGradient(gradient)),
            ) {
                if (option == TvPictureMode.Cinema) {
                    Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Transparent, Color(0x99000000)))))
                }
                if (option == TvPictureMode.Vivid) {
                    Box(
                        Modifier
                            .align(Alignment.TopEnd)
                            .padding(10.dp)
                            .size(46.dp)
                            .clip(CircleShape)
                            .background(Color.White.copy(alpha = 0.35f)),
                    )
                }
            }
            Spacer(Modifier.height(10.dp))
            Text(
                option.label,
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (focused || selected) palette.accent else palette.text2,
            )
            Text(
                option.detail,
                fontSize = 9.sp,
                color = if (focused) palette.text2 else palette.text3,
                maxLines = 1,
            )
        }
        if (selected && !focused) {
            SelectedBadge(palette, Modifier.align(Alignment.TopEnd).padding(8.dp))
        }
    }
}

// MARK: - 第三步：听感

@Composable
internal fun ListenStep(
    palette: TvPalette,
    soundMode: TvSoundMode,
    onSoundMode: (TvSoundMode) -> Unit,
    /// 壳层底栏「下一步」的焦点：本页最后一行往下就落到它。
    nextFocus: FocusRequester,
    /// 底栏按 ↑ 的信号：把焦点收回本页第一排。
    footerUp: Int,
) {
    val focusList = remember { List(TvSoundMode.entries.size) { FocusRequester() } }
    val tweakFocus = remember { List(4) { FocusRequester() } }
    val previewFocus = remember { FocusRequester() }
    val compareFocus = remember { FocusRequester() }
    val preview = rememberSoundPreview()
    val context = LocalContext.current
    val prefs = remember { TvPrefs(context) }
    var speech by remember { mutableStateOf(prefs.soundSpeechBoost) }
    var loudness by remember { mutableStateOf(prefs.soundLoudness) }
    var bass by remember { mutableStateOf(prefs.soundBass) }
    var night by remember { mutableStateOf(prefs.soundNight) }
    var compareOff by remember { mutableStateOf(false) }
    val tweaks = TvSoundTweaks(speech = speech, loudness = loudness, bass = bass, night = night)

    // 「对比关闭」：强制用原声试听 8 秒，画面里的声场同步退回电视三只。
    LaunchedEffect(compareOff) {
        if (!compareOff) return@LaunchedEffect
        delay(8_000)
        compareOff = false
    }
    // 进页面默认停在底栏「下一步」（壳层负责），这里只留「底栏按 ↑ 回本页设置」的落点。
    val defaultFocus = focusList[soundMode.ordinal.coerceIn(0, focusList.lastIndex)]
    // 底栏按 ↑：回到本页设置（当前选中的那一项）；请求两遍，防止撞上布局落空。
    // 记住进入这一页时的计数：在别的页按过 ↑ 不能带进来，否则一翻页就把默认落点抢走。
    val enteredAtUp = remember { footerUp }
    LaunchedEffect(footerUp) {
        if (footerUp == enteredAtUp) return@LaunchedEffect
        repeat(2) {
            runCatching { defaultFocus.requestFocus() }
            delay(60)
        }
    }

    fun playSample() {
        compareOff = false
        if (preview.playing != null) preview.stop() else preview.play(soundMode, tweaks)
    }

    fun toggleTweak(index: Int, value: Boolean) {
        when (index) {
            0 -> speech = value
            1 -> loudness = value
            2 -> bass = value
            else -> night = value
        }
        when (index) {
            0 -> prefs.soundSpeechBoost = value
            1 -> prefs.soundLoudness = value
            2 -> prefs.soundBass = value
            else -> prefs.soundNight = value
        }
        val next = TvSoundTweaks(
            speech = if (index == 0) value else speech,
            loudness = if (index == 1) value else loudness,
            bass = if (index == 2) value else bass,
            night = if (index == 3) value else night,
        )
        // 正在试听时直接重放一小段，开关的差别立刻能听出来。
        if (preview.playing != null) preview.play(soundMode, next)
    }

    Column(
        Modifier.fillMaxSize().padding(horizontal = 36.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Spacer(Modifier.height(8.dp))
        Text("把声音铺满客厅", fontSize = 29.sp, fontWeight = FontWeight.Bold, color = palette.text)
        Text(
            "一场赛事各在各的方向：解说与裁判在中置，踢球与地鸣从脚下来，两边的欢呼从身后包过来。",
            fontSize = 12.sp,
            color = palette.text2,
            modifier = Modifier.padding(top = 5.dp),
        )
        Spacer(Modifier.height(16.dp))
        Row(
            Modifier.weight(1f).fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(24.dp),
            verticalAlignment = Alignment.Top,
        ) {
            // 左栏的七项按行等分整列高度，右栏的客厅图吃掉所有余量：两栏上下沿对齐，
            // 不会一栏到底、另一栏还剩一大截空。
            Column(Modifier.weight(0.42f).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("音效", fontSize = 9.sp, letterSpacing = 2.sp, color = palette.text3)
                TvSoundMode.entries.forEachIndexed { index, option ->
                    SoundChoice(
                        option = option,
                        selected = soundMode == option,
                        palette = palette,
                        focusRequester = focusList[index],
                        modifier = Modifier.weight(1f),
                        onUp = {
                            // 第一项再往上不跳底栏：底栏在下面，往上应该是「停下」。
                            if (index > 0) focusList[index - 1].requestFocus()
                        },
                        onDown = {
                            if (index < focusList.lastIndex) focusList[index + 1].requestFocus()
                            else tweakFocus[0].requestFocus()
                        },
                        onClick = { onSoundMode(option); playSample() },
                    )
                }
                Spacer(Modifier.height(2.dp))
                Text("听感增强 · 可叠加", fontSize = 9.sp, letterSpacing = 2.sp, color = palette.text3)
                listOf(
                    Triple("轻声也听得清", "小音量自动抬增益", speech),
                    Triple("响度均衡", "换台不忽大忽小", loudness),
                    Triple("低音增强", "补低频与包围感", bass),
                    Triple("夜间模式", "压大抬小，不吵人", night),
                ).forEachIndexed { index, (label, detail, active) ->
                    TweakTile(
                        label = label,
                        detail = detail,
                        active = active,
                        palette = palette,
                        focusRequester = tweakFocus[index],
                        modifier = Modifier.weight(1f),
                        onUp = {
                            if (index == 0) focusList.last().requestFocus()
                            else tweakFocus[index - 1].requestFocus()
                        },
                        onDown = {
                            if (index < 3) tweakFocus[index + 1].requestFocus()
                            else previewFocus.requestFocus()
                        },
                        onClick = { toggleTweak(index, !active) },
                    )
                }
            }
            Column(Modifier.weight(0.58f).fillMaxHeight()) {
                TvMatchSurroundStage(
                    palette = palette,
                    mode = soundMode,
                    compareOff = compareOff,
                    tweaks = tweaks,
                    modifier = Modifier.fillMaxWidth().weight(1f),
                )
                Spacer(Modifier.height(8.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    GhostButton(
                        label = when {
                            preview.preparing -> "正在准备样本…"
                            preview.playing != null -> "停止试听"
                            else -> "试听 30 秒"
                        },
                        palette = palette,
                        focusRequester = previewFocus,
                        onLeft = { tweakFocus[3].requestFocus() },
                        onRight = { compareFocus.requestFocus() },
                        onDown = { nextFocus.requestFocus() },
                    ) { playSample() }
                    Spacer(Modifier.width(10.dp))
                    GhostButton(
                        label = if (compareOff) "对比中 · 关闭增强" else "对比关闭效果",
                        palette = palette,
                        focusRequester = compareFocus,
                        onLeft = { previewFocus.requestFocus() },
                        onRight = { tweakFocus[0].requestFocus() },
                        onDown = { nextFocus.requestFocus() },
                    ) {
                        compareOff = true
                        preview.play(TvSoundMode.Native, TvSoundTweaks())
                    }
                    Spacer(Modifier.width(14.dp))
                    TvSoundLevelBars(
                        color = palette.accent,
                        active = preview.playing != null && !preview.preparing,
                        modifier = Modifier.width(110.dp).height(24.dp),
                    )
                }
                Text(
                    when {
                        compareOff -> "正在听关闭增强的样子：人声与现场声都挤在屏幕中间"
                        preview.preparing -> "正在准备样本…"
                        preview.playing != null -> "正在播放 ${preview.playing?.label.orEmpty()} · ${(preview.progress * 30).toInt()} / 30 秒"
                        else -> "前 12 秒逐声道报位：左、中、右、左环绕、右环绕、低音炮；后 18 秒是低频扫频、左右扫宽与中置参考电平"
                    },
                    fontSize = 9.sp,
                    color = palette.text3,
                    modifier = Modifier.padding(top = 5.dp),
                )
            }
        }
        Spacer(Modifier.height(6.dp))
    }
}

@Composable
private fun SoundChoice(
    option: TvSoundMode,
    selected: Boolean,
    palette: TvPalette,
    focusRequester: FocusRequester,
    modifier: Modifier = Modifier,
    onUp: () -> Unit,
    onDown: () -> Unit,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box(modifier) {
        Row(
            Modifier
                .fillMaxSize()
                .focusRequester(focusRequester)
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionCenter, Key.Enter -> { onClick(); true }
                        Key.DirectionUp -> { onUp(); true }
                        Key.DirectionDown -> { onDown(); true }
                        else -> false
                    }
                }
                .onFocusChanged { focused = it.isFocused }
                .optionSurface(palette = palette, selected = selected, focused = focused, shape = RoundedCornerShape(14.dp))
                .clickable(indication = null, interactionSource = remember { MutableInteractionSource() }) { onClick() }
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f)) {
                Text(
                    option.label,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (focused || selected) palette.accent else palette.text2,
                )
                Text(
                    when (option) {
                        TvSoundMode.Native -> "电视自带扬声器 · 声音都在正前方"
                        TvSoundMode.Upmix51 -> "补出中置、环绕与低音，人声归中置"
                        TvSoundMode.Dialogue -> "中置抬高，人声与裁判哨更靠前"
                    },
                    fontSize = 9.sp,
                    color = if (focused) palette.text2 else palette.text3,
                )
            }
        }
        if (selected && !focused) {
            SelectedBadge(palette, Modifier.align(Alignment.TopEnd).padding(6.dp))
        }
    }
}

/// 听感增强的小开关：两态颜色 + 一句中文释义，遥控上下就能逐个试。
@Composable
private fun TweakTile(
    label: String,
    detail: String,
    active: Boolean,
    palette: TvPalette,
    focusRequester: FocusRequester,
    modifier: Modifier = Modifier,
    onUp: () -> Unit,
    onDown: () -> Unit,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box(modifier) {
        Row(
            Modifier
                .fillMaxSize()
                .focusRequester(focusRequester)
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionCenter, Key.Enter -> { onClick(); true }
                        Key.DirectionUp -> { onUp(); true }
                        Key.DirectionDown -> { onDown(); true }
                        else -> false
                    }
                }
                .onFocusChanged { focused = it.isFocused }
                // 这是「开关」，不是「单选」：开没开只看右边那个胶囊，不画勾。
                .optionSurface(palette = palette, selected = false, focused = focused, shape = RoundedCornerShape(11.dp))
                .clickable(indication = null, interactionSource = remember { MutableInteractionSource() }) { onClick() }
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f)) {
                Text(
                    label,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (focused || active) palette.accent else palette.text2,
                )
                Text(
                    detail,
                    fontSize = 8.sp,
                    color = if (focused) palette.text2 else palette.text3,
                    maxLines = 1,
                )
            }
            // 开关本体：开是实心胶囊，关是空槽，一眼能看出选择不选择
            Box(
                Modifier
                    .size(width = 32.dp, height = 18.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(if (active) palette.accent else palette.lineStrong),
                contentAlignment = if (active) Alignment.CenterEnd else Alignment.CenterStart,
            ) {
                Box(
                    Modifier
                        .padding(2.dp)
                        .size(14.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(Color.White),
                )
            }
        }
    }
}