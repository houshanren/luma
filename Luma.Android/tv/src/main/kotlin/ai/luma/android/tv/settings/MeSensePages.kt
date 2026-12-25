package ai.luma.android.tv.settings

/// 眼感与观感：主题、强调色、排布、画质档位与实拍对比。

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
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.HostSession

@Composable
internal fun LookPage(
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
    focus: FocusRequester,
) {
    MePageScroll(focus) {
        // 进页先把焦点钉在「当前已选的主题」上：面板层的重试只会落到第一项（浅色），
        // 在深浅 / 强调色之间来回抢；这里自己指定落点，也顺手把面板的重试叫停。
        // 先让面板那一轮落位（约一帧），再稳稳落到当前选中项。
        val entryFocus = remember { FocusRequester() }
        LaunchedEffect(Unit) {
            kotlinx.coroutines.delay(80)
            repeat(20) {
                if (runCatching { entryFocus.requestFocus() }.isSuccess) return@LaunchedEffect
                kotlinx.coroutines.delay(60)
            }
        }
        MeSection(palette, "深浅", "实时预览整块界面") {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                TvAppearance.entries.forEach { item ->
                    AppearancePreview(
                        palette = palette,
                        item = item,
                        selected = appearance == item,
                        modifier = Modifier.weight(1f),
                        focus = if (item == appearance) entryFocus else null,
                        onClick = { onAppearance(item) },
                    )
                }
            }
        }
        MeSection(palette, "强调色", "选中一个，整屋的点缀都会跟着换") {
            AccentGrid(palette, accent, customAccent, onAccent, onCustomAccent)
        }
        MeSection(palette, "界面字号", "只改界面文字，不动视频字幕") {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                TvFontSize.entries.forEach { item ->
                    MeOption(
                        palette = palette,
                        label = item.label,
                        detail = when (item) {
                            TvFontSize.Compact -> "更紧凑"
                            TvFontSize.Standard -> "默认"
                            TvFontSize.Large -> "再大一点"
                        },
                        selected = fontSize == item,
                        modifier = Modifier.weight(1f),
                    ) { onFontSize(item) }
                }
            }
        }
        MeSection(palette, "窗口排布", "换一种摆法，画面立刻变") {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                TvLayout.entries.forEach { item ->
                    LayoutPreviewCard(
                        palette = palette,
                        item = item,
                        selected = layout == item,
                        modifier = Modifier.weight(1f),
                        onClick = { onLayout(item) },
                    )
                }
            }
        }
    }
}

@Composable
internal fun AppearancePreview(
    palette: TvPalette,
    item: TvAppearance,
    selected: Boolean,
    modifier: Modifier,
    focus: FocusRequester? = null,
    onClick: () -> Unit,
) {
    val previewBg = when (item) {
        TvAppearance.Light -> Color(0xFFF7F7F8)
        TvAppearance.Dark -> Color(0xFF12141A)
        TvAppearance.System -> Color(0xFF8E939C)
    }
    MeSelectable(
        palette,
        selected,
        modifier.then(if (focus != null) Modifier.focusRequester(focus) else Modifier),
        onClick,
    ) {
        Column(Modifier.padding(10.dp)) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(46.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(previewBg),
            ) {
                Box(
                    Modifier
                        .padding(8.dp)
                        .fillMaxWidth(0.55f)
                        .height(6.dp)
                        .clip(CircleShape)
                        .background(if (item == TvAppearance.Dark) Color(0xFF3A3F4B) else Color(0xFFD8DADF)),
                )
                Box(
                    Modifier
                        .align(Alignment.BottomStart)
                        .padding(8.dp)
                        .fillMaxWidth(0.8f)
                        .height(5.dp)
                        .clip(CircleShape)
                        .background(
                            if (item == TvAppearance.Dark) Color(0xFF2A2E38) else Color(0xFFE4E6EA),
                        ),
                )
            }
            Spacer(Modifier.height(8.dp))
            Text(item.label, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
        }
    }
}

@Composable
internal fun AccentGrid(
    palette: TvPalette,
    accent: TvAccent,
    customAccent: String,
    onAccent: (TvAccent) -> Unit,
    onCustomAccent: (String) -> Unit,
) {
    val hues = CUSTOM_ACCENT_HUES
    Column(Modifier.fillMaxWidth()) {
        TvAccent.entries.chunked(6).forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                row.forEach { item ->
                    val color = accentSwatch(palette.dark, item, customAccent)
                    val selected = accent == item
                    var focused by remember { mutableStateOf(false) }
                    Column(
                        Modifier
                            .weight(1f)
                            // 三态：已选 = 色环；正在选 = 放大 + 3dp 强调描边；其余 = 干净色块。
                            .graphicsLayer {
                                val s = if (focused) 1.06f else 1f
                                scaleX = s
                                scaleY = s
                            }
                            .clip(RoundedCornerShape(10.dp))
                            .background(
                                when {
                                    focused -> palette.accent.copy(alpha = 0.18f)
                                    selected -> palette.surface2
                                    else -> Color.Transparent
                                },
                            )
                            .border(
                                when {
                                    focused -> 3.dp
                                    selected -> 1.5.dp
                                    else -> 1.dp
                                },
                                when {
                                    focused -> palette.accent
                                    selected -> color
                                    else -> Color.Transparent
                                },
                                RoundedCornerShape(10.dp),
                            )
                            .onFocusChanged { focused = it.isFocused }
                            .clickable {
                                if (item == TvAccent.Custom) {
                                    val next = hues[(hues.indexOf(customAccent) + 1).mod(hues.size)]
                                    onCustomAccent(next)
                                    onAccent(TvAccent.Custom)
                                } else {
                                    onAccent(item)
                                }
                            }
                            .padding(vertical = 6.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Box(
                            Modifier
                                .size(22.dp)
                                .clip(CircleShape)
                                .background(color)
                                .border(1.dp, palette.line, CircleShape),
                        )
                        Spacer(Modifier.height(4.dp))
                        Text(
                            item.label,
                            fontSize = 8.sp,
                            color = if (selected) palette.accent else palette.text3,
                        )
                    }
                }
            }
            Spacer(Modifier.height(6.dp))
        }
        if (accent == TvAccent.Custom) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                hues.forEach { hex ->
                    val picked = hex.equals(customAccent, ignoreCase = true)
                    Box(
                        Modifier
                            .weight(1f)
                            .height(20.dp)
                            .clip(RoundedCornerShape(5.dp))
                            .background(parseHexColor(hex) ?: palette.accent)
                            .border(
                                if (picked) 2.dp else 0.dp,
                                if (picked) palette.text else Color.Transparent,
                                RoundedCornerShape(5.dp),
                            ),
                    )
                }
            }
            Spacer(Modifier.height(5.dp))
        }
        Text(
            if (accent == TvAccent.Custom) "再按一次「自定义」在 12 个色相里轮换" else "自定义色：选中后在 12 个色相里轮换",
            fontSize = 8.sp,
            color = palette.text3,
        )
    }
}

@Composable
internal fun LayoutPreviewCard(
    palette: TvPalette,
    item: TvLayout,
    selected: Boolean,
    modifier: Modifier,
    onClick: () -> Unit,
) {
    // 选中的那一张自己会「呼吸」：强调色条一亮一暗，等于把顶栏 / 侧栏 / 沉浸在图里演一遍。
    val breath = if (selected) {
        val transition = rememberInfiniteTransition(label = "layoutPulse")
        val value by transition.animateFloat(
            initialValue = 0.4f,
            targetValue = 1f,
            animationSpec = infiniteRepeatable(
                tween(1_500, easing = FastOutSlowInEasing),
                RepeatMode.Reverse,
            ),
            label = "layoutBreath",
        )
        value
    } else {
        0.85f
    }
    MeSelectable(palette, selected, modifier, onClick) {
        Column(Modifier.padding(10.dp)) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(58.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(palette.surface2),
            ) {
                val barColor = palette.accent.copy(alpha = breath)
                when (item) {
                    TvLayout.Top -> {
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .height(12.dp)
                                .background(barColor),
                        )
                        Column(Modifier.align(Alignment.BottomStart).padding(8.dp)) {
                            repeat(2) {
                                Box(
                                    Modifier
                                        .padding(bottom = 4.dp)
                                        .fillMaxWidth(if (it == 0) 0.9f else 0.65f)
                                        .height(5.dp)
                                        .clip(CircleShape)
                                        .background(palette.line),
                                )
                            }
                        }
                    }

                    TvLayout.Side -> {
                        Box(
                            Modifier
                                .width(16.dp)
                                .fillMaxHeight()
                                .background(barColor),
                        )
                        Column(Modifier.align(Alignment.TopEnd).padding(8.dp)) {
                            repeat(3) {
                                Box(
                                    Modifier
                                        .padding(bottom = 5.dp)
                                        .fillMaxWidth(if (it == 1) 0.6f else 0.85f)
                                        .height(5.dp)
                                        .clip(CircleShape)
                                        .background(palette.line),
                                )
                            }
                        }
                    }

                    TvLayout.Immersive -> {
                        Box(
                            Modifier
                                .align(Alignment.TopCenter)
                                .padding(top = 6.dp)
                                .fillMaxWidth(0.55f)
                                .height(7.dp)
                                .clip(CircleShape)
                                .background(barColor.copy(alpha = 0.55f)),
                        )
                        Column(Modifier.align(Alignment.Center)) {
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                repeat(3) {
                                    Box(
                                        Modifier
                                            .size(width = 22.dp, height = 26.dp)
                                            .clip(RoundedCornerShape(4.dp))
                                            .background(palette.line),
                                    )
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            Text(item.label, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            Text(item.detail, fontSize = 8.sp, color = palette.text3, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// ---------------------------------------------------------------- 观感

@Composable
internal fun ViewPage(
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
    focus: FocusRequester,
) {
    // 进入观感页就向播放层要一帧：抓得到就用真实画面，抓不到才退回样张。
    LaunchedEffect(Unit) { TvFrameCache.request() }
    // 预览固定在顶部，下面的选项单独滚动：上下选框时画面不动，勾完立刻能对上效果。
    MePageScrollWithHeader(
        focus = focus,
        header = {
            MeSection(palette, "正在播的画面", "比例、缩放、护眼、字幕都作用在这块画面上") {
                TvPicturePreview(
                    mode = pictureMode,
                    fit = pictureFit,
                    scalePercent = pictureScale,
                    night = nightMode,
                    subtitle = subtitleSize,
                    modifier = Modifier.fillMaxWidth().height(158.dp),
                )
                Spacer(Modifier.height(6.dp))
                Text(
                    "下面每一项改完，这块画面立刻跟着变。",
                    fontSize = 8.sp,
                    color = palette.text3,
                )
            }
        },
    ) {
        MeSection(palette, "画质", "预览用的就是播放端同一套调色矩阵；片源调色下一版接入") {
            MeOptionGrid(
                palette = palette,
                items = TvPictureMode.entries.map {
                    MeOptionItem(it.label, it.detail, pictureMode == it) { onPictureMode(it) }
                },
            )
        }
        MeSection(palette, "画面比例", "播放时也能在控制条里临时切换") {
            MeOptionGrid(
                palette = palette,
                items = TvPictureFit.entries.map {
                    MeOptionItem(it.label, it.detail, pictureFit == it) { onPictureFit(it) }
                },
            )
        }
        MeSection(palette, "画面缩放", "电视过扫描会吃掉边缘，收一点更安全") {
            MeOptionGrid(
                palette = palette,
                items = listOf(100, 97, 94).map { percent ->
                    MeOptionItem(
                        label = "$percent%",
                        detail = when (percent) {
                            100 -> "原尺寸，边框可能被电视切掉一点"
                            97 -> "收 3%，大多数电视的安全值"
                            else -> "收 6%，老电视或台标被切时用"
                        },
                        selected = pictureScale == percent,
                    ) { onPictureScale(percent) }
                },
            )
        }
        MeSection(palette, "夜间护眼", "叠加在画面上的一层，改完立刻能看见") {
            MeOptionGrid(
                palette = palette,
                items = TvNightMode.entries.map {
                    MeOptionItem(it.label, it.detail, nightMode == it) { onNightMode(it) }
                },
            )
        }
        MeSection(palette, "字幕", "本地片源的内嵌 / 外挂文字字幕会跟着变") {
            MeOptionGrid(
                palette = palette,
                items = TvSubtitleSize.entries.map {
                    MeOptionItem(
                        label = it.label,
                        detail = "${it.sp.toInt()}sp · 白色字，黑色描边",
                        selected = subtitleSize == it,
                    ) { onSubtitleSize(it) }
                },
            )
        }
        MeSection(palette, "设备能力", "这台盒子实际能做什么") {
            HdrSummary(palette)
        }
    }
}

@Composable
internal fun HdrSummary(palette: TvPalette) {
    val context = LocalContext.current
    val types = remember {
        runCatching { context.display?.hdrCapabilities?.supportedHdrTypes?.toList() }.getOrNull().orEmpty()
    }
    val names = types.mapNotNull {
        when (it) {
            android.view.Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION -> "杜比视界"
            android.view.Display.HdrCapabilities.HDR_TYPE_HDR10 -> "HDR10"
            android.view.Display.HdrCapabilities.HDR_TYPE_HLG -> "HLG"
            android.view.Display.HdrCapabilities.HDR_TYPE_HDR10_PLUS -> "HDR10+"
            else -> null
        }
    }
    Column {
        Text(
            if (names.isEmpty()) "系统没有上报 HDR 能力" else "屏幕支持：${names.joinToString(" / ")}",
            fontSize = 10.sp,
            color = palette.text2,
        )
        Spacer(Modifier.height(4.dp))
        Text(
            "杜比视界还需要在芝杜设置里打开 DV 输出；HDR10+ 这台机器不支持。",
            fontSize = 8.sp,
            color = palette.text3,
        )
    }
}

// ---------------------------------------------------------------- 播放与开机
