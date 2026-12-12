package ai.luma.android.tv.onboarding

/// 第五步：常驻入口。四个入口铺成 2×2 的实景大卡：
/// 每张卡本身是一间「房间」——电视墙 / 影院 / NAS 架 / 相册墙，
/// 选中时整卡推近、一束光从左上扫过，其余三张压暗后退。

import ai.luma.android.tv.data.TvMode
import ai.luma.android.tv.theme.TvPalette
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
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
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.sin

// MARK: - 第五步：入口

@Composable
internal fun EntryStep(
    palette: TvPalette,
    paired: Boolean,
    currentMode: TvMode?,
    onFinish: (TvMode) -> Unit,
) {
    // 常驻入口四个：电视 / 在线影院 / 本地影院 / 主机图库。
    // 没连主机时图库不占位，避免点进去只有一句「请先配对」。
    val modes = buildList {
        add(TvMode.Tv)
        add(TvMode.Cinema)
        add(TvMode.Local)
        if (paired) add(TvMode.Gallery)
    }
    val requesters = remember(modes.size) { List(modes.size) { FocusRequester() } }
    var picked by remember { mutableStateOf<TvMode?>(null) }
    var departing by remember { mutableStateOf<TvMode?>(null) }
    val armed = rememberArmed()
    val entrance = remember(modes.size) { modes.map { Animatable(0f) } }

    LaunchedEffect(modes.size) {
        entrance.forEachIndexed { index, animatable ->
            launch { animatable.animateTo(1f, tween(durationMillis = 420, delayMillis = index * 80)) }
        }
    }
    val startIndex = currentMode?.let { modes.indexOf(it) }?.takeIf { it >= 0 } ?: 0
    FocusOnEnter(requesters[startIndex], delayMs = 220)

    // 选中后先让卡片收拢、再进入一块全屏的「入场」：展开色块 + 入口名，然后才交给主界面。
    LaunchedEffect(picked) {
        val choice = picked ?: return@LaunchedEffect
        delay(400)
        departing = choice
        delay(1_120)
        onFinish(choice)
    }

    Box(Modifier.fillMaxSize()) {
        Column(
            Modifier.fillMaxSize().padding(horizontal = 26.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Spacer(Modifier.height(2.dp))
            Text("选一个常待的入口", fontSize = 26.sp, fontWeight = FontWeight.Bold, color = palette.text)
            Text(
                if (paired) "四个入口共用同一套设置；主机图库只读，随时能换。"
                else "三个入口共用同一套设置；连上主机后还会多一个「主机图库」。",
                fontSize = 11.5.sp,
                color = palette.text2,
                modifier = Modifier.padding(top = 4.dp),
            )
            Spacer(Modifier.height(14.dp))

            // 2×2：一屏看全四个入口，每张卡都是一幅房间，不是一行文字。
            Column(
                Modifier.widthIn(max = 1010.dp).fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                modes.chunked(2).forEachIndexed { rowIndex, rowModes ->
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        rowModes.forEachIndexed { columnIndex, mode ->
                            val index = rowIndex * 2 + columnIndex
                            EntryCard(
                                mode = mode,
                                palette = palette,
                                modifier = Modifier.weight(1f),
                                focusRequester = requesters[index],
                                picked = picked == mode,
                                dimmed = picked != null && picked != mode,
                                entrance = entrance[index].value,
                                onLeft = {
                                    if (columnIndex > 0) requesters[index - 1].requestFocus()
                                },
                                onRight = {
                                    if (columnIndex == 0 && index + 1 < modes.size) requesters[index + 1].requestFocus()
                                },
                                onUp = {
                                    if (rowIndex > 0) requesters[index - 2].requestFocus()
                                },
                                onDown = {
                                    if (index + 2 < modes.size) requesters[index + 2].requestFocus()
                                },
                                onPick = { if (armed && picked == null) picked = mode },
                            )
                        }
                        // 三个入口时第二行只放一张，右侧留白，不硬凑成两张半。
                        if (rowModes.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }

            Spacer(Modifier.height(12.dp))
            Text(
                if (picked == null) "选中后会有一次正式的入场动画" else "正在打开 ${picked!!.label}…",
                fontSize = 9.5.sp,
                color = palette.text3,
            )
            Spacer(Modifier.height(6.dp))
        }

        departing?.let { mode ->
            TvEntryDeparture(palette = palette, mode = mode, modifier = Modifier.fillMaxSize())
        }
    }
}

@Composable
private fun EntryCard(
    mode: TvMode,
    palette: TvPalette,
    modifier: Modifier = Modifier,
    focusRequester: FocusRequester,
    picked: Boolean,
    dimmed: Boolean,
    entrance: Float,
    onLeft: () -> Unit,
    onRight: () -> Unit,
    onUp: () -> Unit,
    onDown: () -> Unit,
    onPick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    val highlight = entryTint(mode)
    val active = focused || picked
    val lift by animateFloatAsState(
        targetValue = when {
            picked -> 1.025f
            focused -> 1.012f
            else -> 1f
        },
        label = "entry-lift",
    )
    val copy = when (mode) {
        TvMode.Tv -> "央视、卫视、港澳台与地方台，打开就是画面。节目单自动刷新，回看与预约都在里面。"
        TvMode.Cinema -> "把全网电影、电视剧、综艺、动漫聚到一页。豆瓣高分、多源热榜，想看什么直接搜。"
        TvMode.Local -> "NAS、硬盘、SMB / WebDAV 与网盘，合成一座私人影院。"
        TvMode.Gallery -> "家里主机上的相册与回忆，电视只读放映；按上键收藏到这一页。"
    }
    val tags = when (mode) {
        TvMode.Tv -> listOf("直播", "回看", "预约")
        TvMode.Cinema -> listOf("聚合", "追剧", "高分")
        TvMode.Local -> listOf("HDR", "源码直通", "网盘")
        TvMode.Gallery -> listOf("相册", "回忆", "幻灯片")
    }

    Box(
        modifier
            .height(214.dp)
            .graphicsLayer {
                val scale = lift * (0.96f + entrance * 0.04f)
                scaleX = scale
                scaleY = scale
                alpha = entrance * if (dimmed) 0.34f else entrance
                translationY = (1f - entrance) * 22f
            }
            .clip(RoundedCornerShape(22.dp))
            .background(
                Brush.linearGradient(
                    listOf(
                        highlight.copy(alpha = if (active) 0.34f else 0.16f),
                        if (palette.dark) Color(0xFF171A1F) else Color(0xFFE9E5DC),
                    ),
                ),
            )
            .border(
                width = if (active) 2.dp else 1.dp,
                color = if (active) highlight else palette.line,
                shape = RoundedCornerShape(22.dp),
            )
            .focusRequester(focusRequester)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    // 这台遥控器的 OK 不进 clickable：入口卡片自己认。
                    Key.DirectionCenter, Key.Enter -> {
                        onPick()
                        true
                    }

                    Key.DirectionLeft -> {
                        onLeft()
                        true
                    }

                    Key.DirectionRight -> {
                        onRight()
                        true
                    }

                    Key.DirectionUp -> {
                        onUp()
                        true
                    }

                    Key.DirectionDown -> {
                        onDown()
                        true
                    }

                    else -> false
                }
            }
            .onFocusChanged { focused = it.isFocused }
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
                onClick = onPick,
            ),
    ) {
        // 整张卡就是一幕房间：动画画在卡里，文字压在底部的暗角上。
        EntryScene(mode = mode, tint = highlight, active = active, dark = palette.dark, modifier = Modifier.fillMaxSize())

        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        0.48f to Color.Transparent,
                        1f to Color.Black.copy(alpha = 0.66f),
                    ),
                ),
        )

        Column(
            Modifier
                .align(Alignment.BottomStart)
                .fillMaxWidth()
                .padding(horizontal = 18.dp, vertical = 14.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(mode.label, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Color.White)
                Spacer(Modifier.width(9.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    tags.forEach { tag ->
                        Text(
                            tag,
                            fontSize = 8.sp,
                            color = Color.White.copy(alpha = 0.92f),
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(Color.White.copy(alpha = 0.16f))
                                .padding(horizontal = 6.dp, vertical = 2.dp),
                        )
                    }
                }
                Spacer(Modifier.weight(1f))
                if (active) {
                    Text(
                        if (picked) "正在打开…" else "OK 进入",
                        fontSize = 8.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (highlight.luminance() > 0.62f) Color(0xFF15171C) else Color.White,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(if (highlight.luminance() > 0.62f) highlight else Color.White.copy(alpha = 0.22f))
                            .padding(horizontal = 9.dp, vertical = 4.dp),
                    )
                }
            }
            Text(
                copy,
                fontSize = 10.sp,
                lineHeight = 14.sp,
                color = Color.White.copy(alpha = 0.78f),
                modifier = Modifier.padding(top = 4.dp),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/// 房间的两种底色：深色主题是夜里开灯的客厅，浅色主题是白天的同一间屋子。
private data class RoomColors(
    val wallTop: Color,
    val wallBottom: Color,
    val floor: Color,
    val cabinet: Color,
    val furniture: Color,
    val furnitureLight: Color,
    val ink: Color,
) {
    companion object {
        fun of(dark: Boolean): RoomColors = if (dark) {
            RoomColors(
                wallTop = Color(0xFF31363D),
                wallBottom = Color(0xFF1A1D22),
                floor = Color(0xFF23262B),
                cabinet = Color(0xFF3A342D),
                furniture = Color(0xFF2B3038),
                furnitureLight = Color(0xFF3D444E),
                ink = Color(0xFFE8EDF4),
            )
        } else {
            RoomColors(
                wallTop = Color(0xFFF4EFE6),
                wallBottom = Color(0xFFE2D9CB),
                floor = Color(0xFFD6C6AE),
                cabinet = Color(0xFFB08F6C),
                furniture = Color(0xFFC3B29A),
                furnitureLight = Color(0xFFD8CAB4),
                ink = Color(0xFF3A342D),
            )
        }
    }
}

/// 房间本身：四个入口四种场景，光和动静都不一样。
/// 只有选中那张在动：这台机器一帧 130ms+，四张一起跑动画会明显掉帧。
@Composable
private fun EntryScene(mode: TvMode, tint: Color, active: Boolean, dark: Boolean, modifier: Modifier) {
    if (!active) {
        Canvas(modifier) { paintScene(mode, tint, 0.35f, dark) }
        return
    }
    val transition = rememberInfiniteTransition(label = "entry-scene")
    val phase by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(3_600, easing = LinearEasing), RepeatMode.Restart),
        label = "entryPhase",
    )
    Canvas(modifier) { paintScene(mode, tint, phase, dark) }
}

private fun DrawScope.paintScene(mode: TvMode, tint: Color, phase: Float, dark: Boolean) {
    val room = RoomColors.of(dark)
    when (mode) {
        TvMode.Tv -> sceneLivingRoom(room, phase, dark)
        TvMode.Cinema -> sceneCinema(room, tint, phase, dark)
        TvMode.Local -> sceneShelf(room, tint, phase, dark)
        TvMode.Gallery -> sceneGallery(room, tint, phase, dark)
    }
}

/// 电视墙：16:9 的电视正在放直播——台标、LIVE 点、底部滚动字幕，
/// 下面是电视柜、沙发和地毯。
private fun DrawScope.sceneLivingRoom(room: RoomColors, phase: Float, dark: Boolean) {
    val w = size.width
    val h = size.height
    drawRect(Brush.verticalGradient(listOf(room.wallTop, room.wallBottom)))
    // 墙上一盏暖灯的光晕（浅色主题下几乎看不见，只提亮墙面上半部）
    drawCircle(Color(0xFFFFD9A8).copy(alpha = if (dark) 0.10f else 0.28f), radius = w * 0.30f, center = Offset(w * 0.08f, h * 0.02f))
    drawRect(room.floor, topLeft = Offset(0f, h * 0.60f), size = Size(w, h * 0.40f))

    // 电视：严格 16:9
    val tvH = h * 0.46f
    val tvW = tvH * 16f / 9f
    val tvLeft = w * 0.5f - tvW / 2
    val tvTop = h * 0.07f
    drawRoundRect(
        brush = Brush.radialGradient(
            colors = listOf(Color(0xFF5E93AC).copy(alpha = 0.22f), Color.Transparent),
            center = Offset(w * 0.5f, tvTop + tvH * 0.5f),
            radius = tvW * 0.72f,
        ),
        topLeft = Offset(tvLeft - 22f, tvTop - 22f),
        size = Size(tvW + 44f, tvH + 44f),
        cornerRadius = CornerRadius(20f),
    )
    drawRoundRect(
        color = Color(0xFF0B0E12),
        topLeft = Offset(tvLeft - 4f, tvTop - 4f),
        size = Size(tvW + 8f, tvH + 8f),
        cornerRadius = CornerRadius(6f),
    )
    // 屏幕里是一幅画面：天、山、落日
    drawRoundRect(
        brush = Brush.verticalGradient(
            listOf(Color(0xFF5E93AC), Color(0xFF2C5D6E), Color(0xFF17323C)),
            startY = tvTop,
            endY = tvTop + tvH,
        ),
        topLeft = Offset(tvLeft, tvTop),
        size = Size(tvW, tvH),
        cornerRadius = CornerRadius(4f),
    )
    drawCircle(
        color = Color(0xFFF4D6A2).copy(alpha = 0.85f),
        radius = tvH * 0.13f,
        center = Offset(tvLeft + tvW * 0.72f, tvTop + tvH * 0.30f),
    )
    drawPath(
        Path().apply {
            moveTo(tvLeft, tvTop + tvH * 0.74f)
            lineTo(tvLeft + tvW * 0.26f, tvTop + tvH * 0.50f)
            lineTo(tvLeft + tvW * 0.48f, tvTop + tvH * 0.70f)
            lineTo(tvLeft + tvW * 0.66f, tvTop + tvH * 0.54f)
            lineTo(tvLeft + tvW, tvTop + tvH * 0.78f)
            lineTo(tvLeft + tvW, tvTop + tvH)
            lineTo(tvLeft, tvTop + tvH)
            close()
        },
        Color(0xFF14303A),
    )
    // 台标：左上角一块小牌子
    drawRoundRect(
        color = Color.White.copy(alpha = 0.88f),
        topLeft = Offset(tvLeft + 8f, tvTop + 7f),
        size = Size(tvH * 0.26f, tvH * 0.15f),
        cornerRadius = CornerRadius(3f),
    )
    drawRoundRect(
        color = Color(0xFF1B3A46),
        topLeft = Offset(tvLeft + 8f + tvH * 0.05f, tvTop + 7f + tvH * 0.05f),
        size = Size(tvH * 0.16f, tvH * 0.05f),
        cornerRadius = CornerRadius(1.5f),
    )
    // 右上 LIVE 点（缓慢呼吸）
    val live = 0.55f + 0.45f * (0.5f + 0.5f * sin(phase * 2f * PI.toFloat()))
    drawCircle(Color(0xFFE0403C).copy(alpha = live), radius = 3.4f, center = Offset(tvLeft + tvW - 11f, tvTop + 10f))
    drawRoundRect(
        color = Color(0xFFE0403C).copy(alpha = 0.85f),
        topLeft = Offset(tvLeft + tvW - 32f, tvTop + 5.5f),
        size = Size(13f, 9f),
        cornerRadius = CornerRadius(2f),
    )
    // 底部字幕条 + 一条滚动的新闻
    val barTop = tvTop + tvH * 0.80f
    drawRect(
        color = Color.Black.copy(alpha = 0.46f),
        topLeft = Offset(tvLeft, barTop),
        size = Size(tvW, tvH * 0.20f),
    )
    drawRoundRect(
        color = Color.White.copy(alpha = 0.82f),
        topLeft = Offset(tvLeft + tvW * 0.06f, barTop + tvH * 0.045f),
        size = Size(tvW * 0.34f, tvH * 0.045f),
        cornerRadius = CornerRadius(2f),
    )
    drawRoundRect(
        color = Color.White.copy(alpha = 0.55f),
        topLeft = Offset(tvLeft + tvW * 0.06f, barTop + tvH * 0.125f),
        size = Size(tvW * 0.22f, tvH * 0.04f),
        cornerRadius = CornerRadius(2f),
    )
    // 右下跑到左边的滚动块
    val marqueeX = tvLeft + tvW * (1f - phase)
    drawRoundRect(
        color = Color(0xFFFFD08A).copy(alpha = 0.85f),
        topLeft = Offset(marqueeX, barTop + tvH * 0.13f),
        size = Size(tvW * 0.16f, tvH * 0.045f),
        cornerRadius = CornerRadius(2f),
    )
    // 电视柜
    drawRoundRect(
        color = room.cabinet,
        topLeft = Offset(tvLeft - 18f, tvTop + tvH + 7f),
        size = Size(tvW + 36f, h * 0.045f),
        cornerRadius = CornerRadius(3f),
    )
    // 沙发 + 地毯
    drawOval(
        color = Color.White.copy(alpha = 0.06f),
        topLeft = Offset(w * 0.24f, h * 0.74f),
        size = Size(w * 0.52f, h * 0.16f),
    )
    drawRoundRect(
        color = room.furnitureLight,
        topLeft = Offset(w * 0.30f, h * 0.66f),
        size = Size(w * 0.40f, h * 0.07f),
        cornerRadius = CornerRadius(8f),
    )
    drawRoundRect(
        color = room.furniture,
        topLeft = Offset(w * 0.27f, h * 0.71f),
        size = Size(w * 0.46f, h * 0.16f),
        cornerRadius = CornerRadius(10f),
    )
    drawRoundRect(
        color = room.furnitureLight,
        topLeft = Offset(w * 0.31f, h * 0.74f),
        size = Size(w * 0.16f, h * 0.07f),
        cornerRadius = CornerRadius(6f),
    )
    drawRoundRect(
        color = room.furnitureLight,
        topLeft = Offset(w * 0.53f, h * 0.74f),
        size = Size(w * 0.16f, h * 0.07f),
        cornerRadius = CornerRadius(6f),
    )
}

/// 在线影院：一排海报墙（聚了各家片源）+ 银幕 + 放映光 + 前排座椅。
private fun DrawScope.sceneCinema(room: RoomColors, tint: Color, phase: Float, dark: Boolean) {
    val w = size.width
    val h = size.height
    drawRect(Brush.verticalGradient(listOf(room.wallTop, room.wallBottom)))

    // 背景海报墙：九张海报缓慢横向漂移半张，看起来是「很多片子聚在一页」
    val posterColors = listOf(
        Color(0xFFE0605A), Color(0xFFE8B467), Color(0xFF55B79B),
        Color(0xFF7FA7E8), Color(0xFFC48BE0), Color(0xFFE08A62),
        Color(0xFF62B7E0), Color(0xFF9FBF6A), Color(0xFFD97C9E),
    )
    val posterH = h * 0.34f
    val posterW = posterH * 0.68f
    val drift = phase * posterW
    val startX = -posterW - drift
    var index = 0
    var x = startX
    while (x < w + posterW) {
        drawRoundRect(
            color = posterColors[index % posterColors.size].copy(alpha = if (dark) 0.34f else 0.55f),
            topLeft = Offset(x, h * 0.06f),
            size = Size(posterW * 0.86f, posterH),
            cornerRadius = CornerRadius(4f),
        )
        // 海报上的一个亮点，别像纯色块
        drawCircle(
            color = Color.White.copy(alpha = 0.22f),
            radius = posterW * 0.16f,
            center = Offset(x + posterW * 0.42f, h * 0.06f + posterH * 0.32f),
        )
        x += posterW
        index += 1
    }
    // 一层压暗，把海报墙压到背景里
    drawRect(
        color = if (dark) Color(0xFF0B0D10).copy(alpha = 0.42f) else Color.Black.copy(alpha = 0.20f),
    )

    // 银幕
    val screenW = w * 0.52f
    val screenH = screenW * 9f / 16f
    val left = w * 0.5f - screenW / 2
    val top = h * 0.14f
    drawRoundRect(
        color = Color(0xFF0B0D10),
        topLeft = Offset(left - 6f, top - 6f),
        size = Size(screenW + 12f, screenH + 12f),
        cornerRadius = CornerRadius(6f),
    )
    drawRoundRect(
        brush = Brush.verticalGradient(listOf(tint.copy(alpha = 0.82f), tint.copy(alpha = 0.34f))),
        topLeft = Offset(left, top),
        size = Size(screenW, screenH),
        cornerRadius = CornerRadius(4f),
    )
    // 银幕上的画面：一道山脊 + 一个亮点
    drawPath(
        Path().apply {
            moveTo(left, top + screenH * 0.76f)
            lineTo(left + screenW * 0.30f, top + screenH * 0.50f)
            lineTo(left + screenW * 0.58f, top + screenH * 0.74f)
            lineTo(left + screenW, top + screenH * 0.56f)
            lineTo(left + screenW, top + screenH)
            lineTo(left, top + screenH)
            close()
        },
        Color.Black.copy(alpha = 0.26f),
    )
    // 银幕两侧的音响
    listOf(left - 14f, left + screenW + 6f).forEach { sx ->
        drawRoundRect(
            color = if (dark) Color(0xFF2E333A) else Color(0xFF9C8A72),
            topLeft = Offset(sx, top + screenH * 0.24f),
            size = Size(w * 0.022f, screenH * 0.52f),
            cornerRadius = CornerRadius(2f),
        )
    }
    // 放映光：从右上角打到银幕，缓慢呼吸
    val beam = 0.10f + 0.08f * sin(phase * 2f * PI.toFloat())
    drawPath(
        Path().apply {
            moveTo(w * 0.99f, 0f)
            lineTo(left + screenW * 0.60f, top)
            lineTo(left + screenW * 0.96f, top + screenH * 0.40f)
            close()
        },
        Brush.linearGradient(listOf(tint.copy(alpha = beam * 2.2f), Color.Transparent)),
    )
    // 座椅三排
    repeat(3) { row ->
        val y = h * (0.62f + row * 0.09f)
        repeat(5) { seat ->
            drawRoundRect(
                color = if (dark) Color(0xFF333B45) else Color(0xFF8E7C64),
                topLeft = Offset(w * (0.12f + seat * 0.16f), y),
                size = Size(w * 0.12f, h * 0.085f),
                cornerRadius = CornerRadius(6f),
            )
        }
    }
}

/// 本地影院：左边一块发光的银幕，右边是 NAS 机柜（四层硬盘 + 闪灯），
/// 中间一道放映光把两者连起来——片在本地，放的是影院。
private fun DrawScope.sceneShelf(room: RoomColors, tint: Color, phase: Float, dark: Boolean) {
    val w = size.width
    val h = size.height
    drawRect(Brush.verticalGradient(listOf(room.wallTop, room.wallBottom)))
    drawRect(room.floor, topLeft = Offset(0f, h * 0.72f), size = Size(w, h * 0.28f))

    // 左侧银幕
    val screenW = w * 0.34f
    val screenH = screenW * 9f / 16f
    val left = w * 0.08f
    val top = h * 0.20f
    drawRoundRect(
        color = if (dark) Color(0xFF0B0D10) else Color(0xFF3A342D),
        topLeft = Offset(left - 5f, top - 5f),
        size = Size(screenW + 10f, screenH + 10f),
        cornerRadius = CornerRadius(5f),
    )
    drawRoundRect(
        brush = Brush.linearGradient(listOf(tint.copy(alpha = 0.80f), tint.copy(alpha = 0.30f))),
        topLeft = Offset(left, top),
        size = Size(screenW, screenH),
        cornerRadius = CornerRadius(3f),
    )
    // 屏幕下方一条柜面
    drawRoundRect(
        color = room.cabinet,
        topLeft = Offset(left - 8f, top + screenH + 6f),
        size = Size(screenW + 16f, h * 0.04f),
        cornerRadius = CornerRadius(3f),
    )
    // 放映光：从机柜打向银幕
    val rackLeft = w * 0.52f
    val rackWidth = w * 0.34f
    val beam = 0.08f + 0.06f * sin(phase * 2f * PI.toFloat())
    drawPath(
        Path().apply {
            moveTo(rackLeft, h * 0.24f)
            lineTo(left + screenW, top)
            lineTo(left + screenW, top + screenH * 0.55f)
            close()
        },
        Brush.linearGradient(listOf(Color.Transparent, tint.copy(alpha = beam * 2f))),
    )
    // NAS 机柜
    drawRoundRect(
        color = if (dark) Color(0xFF232830) else Color(0xFF7B6A55),
        topLeft = Offset(rackLeft, h * 0.10f),
        size = Size(rackWidth, h * 0.62f),
        cornerRadius = CornerRadius(8f),
    )
    repeat(4) { row ->
        val y = h * (0.14f + row * 0.145f)
        drawRoundRect(
            color = if (dark) Color(0xFF39414C) else Color(0xFFA08B71),
            topLeft = Offset(rackLeft + rackWidth * 0.06f, y),
            size = Size(rackWidth * 0.88f, h * 0.10f),
            cornerRadius = CornerRadius(4f),
        )
        repeat(5) { led ->
            val on = ((phase * 3f + row * 0.27f + led * 0.13f) % 1f) < 0.55f
            drawCircle(
                color = if (on) tint else Color.White.copy(alpha = 0.12f),
                radius = 3.0f,
                center = Offset(rackLeft + rackWidth * (0.14f + led * 0.07f), y + h * 0.05f),
            )
        }
        drawLine(
            color = Color.White.copy(alpha = 0.08f),
            start = Offset(rackLeft + rackWidth * 0.72f, y + h * 0.05f),
            end = Offset(rackLeft + rackWidth * 0.94f, y + h * 0.05f),
            strokeWidth = 1f,
        )
    }
    // 播放三角
    val cx = w * 0.5f
    val cy = h * 0.90f
    drawPath(
        Path().apply {
            moveTo(cx - 7f, cy - 8f)
            lineTo(cx + 10f, cy)
            lineTo(cx - 7f, cy + 8f)
            close()
        },
        Color.White.copy(alpha = 0.75f),
    )
}

/// 主机图库：八张更小的照片摊在墙上——四张风景（山 / 海 / 城 / 星）、
/// 四张人物（大人小孩 / 合影），都带内容，不是空白的框。
private fun DrawScope.sceneGallery(room: RoomColors, tint: Color, phase: Float, dark: Boolean) {
    val w = size.width
    val h = size.height
    drawRect(Brush.verticalGradient(listOf(room.wallTop, room.wallBottom)))
    val sway = sin(phase * 2f * PI.toFloat()) * 2.4f

    data class Shot(val x: Float, val y: Float, val angle: Float, val kind: Int)

    val shots = listOf(
        Shot(0.13f, 0.24f, -7f, 0),
        Shot(0.32f, 0.15f, 4f, 1),
        Shot(0.52f, 0.24f, -3f, 2),
        Shot(0.71f, 0.14f, 6f, 3),
        Shot(0.88f, 0.26f, -5f, 0),
        Shot(0.20f, 0.60f, 5f, 4),
        Shot(0.42f, 0.66f, -4f, 5),
        Shot(0.63f, 0.58f, 6f, 6),
        Shot(0.82f, 0.64f, -6f, 7),
    )
    shots.forEachIndexed { index, shot ->
        rotate(shot.angle + sway * (if (index % 2 == 0) 0.5f else -0.5f), pivot = Offset(w * shot.x, h * shot.y)) {
            val fw = w * 0.145f
            val fh = fw * 0.78f
            val fx = w * shot.x - fw / 2
            val fy = h * shot.y - fh / 2
            drawRoundRect(
                color = Color(0xFFF7F2E8).copy(alpha = if (dark) 0.92f else 0.98f),
                topLeft = Offset(fx, fy),
                size = Size(fw, fh),
                cornerRadius = CornerRadius(3f),
            )
            val px = fx + fw * 0.07f
            val py = fy + fh * 0.08f
            val pw = fw * 0.86f
            val ph = fh * 0.74f
            when (shot.kind % 4) {
                0 -> { // 山
                    drawRect(Brush.verticalGradient(listOf(Color(0xFF8FB7C9), Color(0xFF2B4B58))), Offset(px, py), Size(pw, ph))
                    drawCircle(Color(0xFFF7E3BC), radius = ph * 0.12f, center = Offset(px + pw * 0.72f, py + ph * 0.26f))
                    drawPath(
                        Path().apply {
                            moveTo(px, py + ph)
                            lineTo(px + pw * 0.30f, py + ph * 0.42f)
                            lineTo(px + pw * 0.60f, py + ph * 0.78f)
                            lineTo(px + pw, py + ph * 0.52f)
                            lineTo(px + pw, py + ph)
                            close()
                        },
                        Color(0xFF1B2E36),
                    )
                }

                1 -> { // 海
                    drawRect(Brush.verticalGradient(listOf(Color(0xFF9ED3E4), Color(0xFF2E6E86))), Offset(px, py), Size(pw, ph))
                    drawRect(Color(0xFF1F4E63), Offset(px, py + ph * 0.62f), Size(pw, ph * 0.38f))
                    drawCircle(Color(0xFFF7E3BC).copy(alpha = 0.85f), radius = ph * 0.11f, center = Offset(px + pw * 0.30f, py + ph * 0.30f))
                }

                2 -> { // 城
                    drawRect(Brush.verticalGradient(listOf(Color(0xFF2B3A55), Color(0xFF151C2A))), Offset(px, py), Size(pw, ph))
                    repeat(5) { i ->
                        val bw = pw * 0.13f
                        val bh = ph * (0.35f + (i % 3) * 0.16f)
                        drawRect(
                            Color(0xFF0F1621),
                            Offset(px + pw * (0.04f + i * 0.19f), py + ph - bh),
                            Size(bw, bh),
                        )
                    }
                    repeat(6) { i ->
                        drawCircle(
                            Color(0xFFFFD79A).copy(alpha = 0.8f),
                            radius = 1.2f,
                            center = Offset(px + pw * (0.10f + i * 0.15f), py + ph * 0.62f),
                        )
                    }
                }

                else -> { // 星
                    drawRect(Brush.verticalGradient(listOf(Color(0xFF1A2440), Color(0xFF070B14))), Offset(px, py), Size(pw, ph))
                    repeat(12) { i ->
                        val sx = px + pw * (0.08f + (i * 37 % 80) / 100f)
                        val sy = py + ph * (0.10f + (i * 53 % 70) / 100f)
                        drawCircle(Color.White.copy(alpha = 0.75f), radius = 1.1f, center = Offset(sx, sy))
                    }
                    drawCircle(Color(0xFFF2E2B8), radius = ph * 0.10f, center = Offset(px + pw * 0.74f, py + ph * 0.26f))
                }
            }
            // 人物：头 + 肩，从落地那块深色里浮出来
            if (shot.kind >= 4) {
                val skin = Color(0xFF3A3F49).copy(alpha = 0.92f)
                val personH = ph * 0.52f
                val baseY = py + ph
                val headR = personH * 0.16f
                val cx = px + pw * 0.50f
                drawCircle(skin, radius = headR, center = Offset(cx, baseY - personH * 0.78f))
                drawPath(
                    Path().apply {
                        moveTo(cx - personH * 0.34f, baseY)
                        quadraticBezierTo(cx - personH * 0.30f, baseY - personH * 0.50f, cx, baseY - personH * 0.52f)
                        quadraticBezierTo(cx + personH * 0.30f, baseY - personH * 0.50f, cx + personH * 0.34f, baseY)
                        close()
                    },
                    skin,
                )
                // 合影：右边再来一个小号
                if (shot.kind % 2 == 1) {
                    val cx2 = px + pw * 0.70f
                    val small = personH * 0.68f
                    drawCircle(skin, radius = small * 0.16f, center = Offset(cx2, baseY - small * 0.78f))
                    drawPath(
                        Path().apply {
                            moveTo(cx2 - small * 0.34f, baseY)
                            quadraticBezierTo(cx2 - small * 0.30f, baseY - small * 0.50f, cx2, baseY - small * 0.52f)
                            quadraticBezierTo(cx2 + small * 0.30f, baseY - small * 0.50f, cx2 + small * 0.34f, baseY)
                            close()
                        },
                        skin.copy(alpha = 0.85f),
                    )
                }
            }
        }
    }
    // 天光
    drawPath(
        Path().apply {
            moveTo(0f, 0f)
            lineTo(w * 0.46f, 0f)
            lineTo(w * 0.12f, h)
            lineTo(0f, h)
            close()
        },
        Brush.linearGradient(listOf(Color.White.copy(alpha = if (dark) 0.08f else 0.12f), Color.Transparent)),
    )
}

/// 真正的入场：色块从中心铺开，入口名与一句话浮出，然后交给主界面。
@Composable
private fun TvEntryDeparture(palette: TvPalette, mode: TvMode, modifier: Modifier) {
    val progress = remember { Animatable(0f) }
    LaunchedEffect(Unit) {
        progress.animateTo(1f, tween(durationMillis = 1_080, easing = LinearEasing))
    }
    val tint = entryTint(mode)
    val p = progress.value
    val eased = p * p * (3f - 2f * p)
    val ink = if (tint.luminance() > 0.62f) Color(0xFF15171C) else Color.White

    Box(modifier.background(Color.Black.copy(alpha = 0.30f)), contentAlignment = Alignment.Center) {
        Canvas(Modifier.fillMaxSize()) {
            val maxRadius = kotlin.math.hypot(size.width.toDouble(), size.height.toDouble()).toFloat()
            val radius = maxRadius * eased
            drawCircle(color = tint.copy(alpha = 0.96f), radius = radius, center = center)
            drawCircle(
                color = ink.copy(alpha = 0.35f * (1f - eased)),
                radius = radius * 1.04f,
                center = center,
                style = Stroke(width = 3f),
            )
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            val textIn = ((p - 0.22f) / 0.42f).coerceIn(0f, 1f)
            Text(
                "拾光",
                fontSize = 12.sp,
                letterSpacing = 6.sp,
                color = ink.copy(alpha = 0.75f * textIn),
            )
            Spacer(Modifier.height(10.dp))
            Text(
                mode.label,
                fontSize = 46.sp,
                fontWeight = FontWeight.Bold,
                color = ink.copy(alpha = textIn),
            )
            Spacer(Modifier.height(8.dp))
            Text(
                when (mode) {
                    TvMode.Tv -> "打开就是画面"
                    TvMode.Cinema -> "把想看的都聚到一页"
                    TvMode.Local -> "私人影院开门"
                    TvMode.Gallery -> "把家里的时光投上大屏"
                },
                fontSize = 12.sp,
                color = ink.copy(alpha = 0.72f * textIn),
            )
            Spacer(Modifier.height(20.dp))
            Box(Modifier.width(180.dp).height(2.dp).clip(CircleShape).background(ink.copy(alpha = 0.22f * textIn))) {
                Box(
                    Modifier
                        .fillMaxWidth(p.coerceIn(0f, 1f))
                        .height(2.dp)
                        .clip(CircleShape)
                        .background(ink.copy(alpha = 0.85f * textIn)),
                )
            }
        }
    }
}

private fun entryTint(mode: TvMode): Color = when (mode) {
    TvMode.Tv -> Color(0xFFE0605A)
    TvMode.Cinema -> Color(0xFFE8B467)
    TvMode.Local -> Color(0xFF55B79B)
    TvMode.Gallery -> Color(0xFF7FA7E8)
}