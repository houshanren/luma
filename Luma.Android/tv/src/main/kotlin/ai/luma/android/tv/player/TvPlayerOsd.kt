package ai.luma.android.tv.player

import ai.luma.android.tv.data.TvPictureFit
import ai.luma.android.tv.theme.LocalTvPalette
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.AspectRatioFrameLayout

/// 点播 OSD 的一个组合按钮。
internal data class OsdActionSpec(
    val label: String,
    val icon: ImageVector,
    val activate: () -> Unit,
)

internal enum class VodPanel { Episodes, Info, Sources, Audio }

/// 章节缩略图的抓帧间隔：5 分钟一档。
internal const val CHAPTER_MS = 5 * 60_000L

fun fitResizeMode(fit: TvPictureFit): Int = when (fit) {
    TvPictureFit.Fill -> AspectRatioFrameLayout.RESIZE_MODE_FILL
    TvPictureFit.Zoom -> AspectRatioFrameLayout.RESIZE_MODE_ZOOM
    TvPictureFit.Fit -> AspectRatioFrameLayout.RESIZE_MODE_FIT
}

fun resizeModeFit(mode: Int): TvPictureFit = when (mode) {
    AspectRatioFrameLayout.RESIZE_MODE_FILL -> TvPictureFit.Fill
    AspectRatioFrameLayout.RESIZE_MODE_ZOOM -> TvPictureFit.Zoom
    else -> TvPictureFit.Fit
}

/// 点播倍速档位：与 iPhone 播放器一致（0.5×–2×）。
private val SPEED_STEPS = listOf(1f, 1.25f, 1.5f, 2f, 0.75f, 0.5f)

internal fun nextSpeed(current: Float): Float {
    val index = SPEED_STEPS.indexOfFirst { kotlin.math.abs(it - current) < 0.01f }
    return SPEED_STEPS[(index + 1).mod(SPEED_STEPS.size)]
}

internal fun speedLabel(value: Float): String =
    if (kotlin.math.abs(value - value.toInt()) < 0.01f) "${value.toInt()}.0×"
    else "${value}×"

internal fun stateName(state: Int): String = when (state) {
    Player.STATE_IDLE -> "IDLE"
    Player.STATE_BUFFERING -> "BUFFERING"
    Player.STATE_READY -> "READY"
    Player.STATE_ENDED -> "ENDED"
    else -> state.toString()
}

/// 把 ExoPlayer 播到的音轨整理成「中文 / 英文 / 5.1」这样的标签。
internal fun describeAudioTracks(tracks: androidx.media3.common.Tracks): List<Pair<String, Boolean>> {
    val result = mutableListOf<Pair<String, Boolean>>()
    var index = 0
    tracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }.forEach { group ->
        for (track in 0 until group.length) {
            if (!group.isTrackSupported(track)) continue
            val format = group.getTrackFormat(track)
            val label = buildString {
                append(format.label ?: format.language ?: "音轨 ${index + 1}")
                format.channelCount.takeIf { it > 0 }?.let { append(" · ${it}ch") }
                format.sampleMimeType?.substringAfterLast('/')?.let { append(" · $it") }
            }
            result += label to group.isTrackSelected(track)
            index++
        }
    }
    return result
}

/// 选中第 index 条音轨（按 describeAudioTracks 的顺序）。
internal fun applyAudioTrack(player: ExoPlayer, index: Int) {
    val groups = player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_AUDIO }
    var flat = 0
    groups.forEach { group ->
        for (track in 0 until group.length) {
            if (!group.isTrackSupported(track)) continue
            if (flat == index) {
                player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                    .clearOverridesOfType(C.TRACK_TYPE_AUDIO)
                    .addOverride(androidx.media3.common.TrackSelectionOverride(group.mediaTrackGroup, track))
                    .build()
                return
            }
            flat++
        }
    }
}

/// 把 ExoPlayer 的字幕轨整理成「中文 / English · 片名」这样的标签。
internal fun describeTextTracks(tracks: androidx.media3.common.Tracks): List<Pair<String, Boolean>> {
    val result = mutableListOf<Pair<String, Boolean>>()
    tracks.groups.filter { it.type == C.TRACK_TYPE_TEXT }.forEach { group ->
        for (track in 0 until group.length) {
            if (!group.isTrackSupported(track)) continue
            val format = group.getTrackFormat(track)
            val label = buildString {
                append(
                    when (format.language) {
                        "zh", "chi", "zho" -> "中文"
                        "en", "eng" -> "English"
                        null, "" -> "字幕"
                        else -> format.language
                    },
                )
                format.label?.takeIf { it.isNotBlank() }?.let { append(" · ").append(it) }
                if (format.selectionFlags and C.SELECTION_FLAG_FORCED != 0) append(" · 强制")
            }
            result += label to group.isTrackSelected(track)
        }
    }
    return result
}

/// 选中第 index 条字幕轨（按 describeTextTracks 的顺序）。
internal fun applyTextTrack(player: ExoPlayer, index: Int) {
    val groups = player.currentTracks.groups.filter { it.type == C.TRACK_TYPE_TEXT }
    var flat = 0
    groups.forEach { group ->
        for (track in 0 until group.length) {
            if (!group.isTrackSupported(track)) continue
            if (flat == index) {
                player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
                    .clearOverridesOfType(C.TRACK_TYPE_TEXT)
                    .addOverride(androidx.media3.common.TrackSelectionOverride(group.mediaTrackGroup, track))
                    .build()
                return
            }
            flat++
        }
    }
}

/// 字幕面板：关闭 + 各条内嵌字幕轨。和音效面板同一套右侧抽屉与按键规则。
@Composable
internal fun TvSubtitlePanel(
    tracks: List<Pair<String, Boolean>>,
    onOff: () -> Unit,
    onPickTrack: (Int) -> Unit,
    onClose: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val rows = remember(tracks) {
        buildList {
            add("关闭字幕" to tracks.none { it.second })
            tracks.forEach { add(it) }
        }
    }
    var cursor by remember(rows) {
        mutableIntStateOf(rows.indexOfFirst { it.second }.coerceAtLeast(0))
    }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    Box(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxSize().background(Color(0x66000000)))
        Column(
            Modifier
                .align(Alignment.CenterEnd)
                .width(420.dp)
                .fillMaxSize(0.80f)
                .background(palette.surface)
                .focusRequester(focus)
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionUp -> {
                            cursor = (cursor - 1).coerceAtLeast(0)
                            true
                        }
                        Key.DirectionDown -> {
                            cursor = (cursor + 1).coerceAtMost(rows.lastIndex.coerceAtLeast(0))
                            true
                        }
                        Key.DirectionCenter, Key.Enter -> {
                            if (cursor == 0) onOff() else onPickTrack(cursor - 1)
                            true
                        }
                        Key.Back, Key.DirectionLeft, Key.DirectionRight -> {
                            onClose()
                            true
                        }
                        else -> false
                    }
                }
                .focusable()
                .padding(24.dp),
        ) {
            Text("字幕", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = palette.text)
            Text(
                if (tracks.isEmpty()) "这条片源没有内嵌字幕轨" else "上 / 下选择 · OK 切换 · 返回关闭",
                fontSize = 10.sp,
                color = palette.text3,
                modifier = Modifier.padding(top = 4.dp, bottom = 12.dp),
            )
            androidx.compose.foundation.lazy.LazyColumn(
                Modifier.fillMaxWidth().weight(1f),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                itemsIndexed(rows) { index, row ->
                    val focused = index == cursor
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(9.dp))
                            .background(if (focused) palette.accentSoft else Color.Transparent)
                            .border(
                                width = if (focused) 1.5.dp else 0.dp,
                                color = if (focused) palette.accent else Color.Transparent,
                                shape = RoundedCornerShape(9.dp),
                            )
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            row.first,
                            fontSize = 13.sp,
                            color = if (row.second) palette.accent else palette.text,
                            fontWeight = if (row.second) FontWeight.SemiBold else FontWeight.Normal,
                            modifier = Modifier.weight(1f),
                        )
                        if (row.second) Text("当前", fontSize = 10.sp, color = palette.accent)
                    }
                }
            }
        }
    }
}

@Composable
internal fun TvOsdActionChip(
    label: String,
    icon: ImageVector,
    focused: Boolean,
) {
    val scale by animateFloatAsState(
        targetValue = if (focused) 1.06f else 1f,
        animationSpec = spring(dampingRatio = 0.62f, stiffness = 820f),
        label = "osd-chip",
    )
    val ink = if (focused) Color(0xFF0B0E13) else Color(0xE6FFFFFF)
    Row(
        Modifier
            .padding(horizontal = 3.dp)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .clip(RoundedCornerShape(10.dp))
            .background(if (focused) Color.White else Color(0x14FFFFFF))
            .border(
                width = if (focused) 2.dp else 1.dp,
                color = if (focused) Color.White else Color(0x1FFFFFFF),
                shape = RoundedCornerShape(10.dp),
            )
            .padding(horizontal = 11.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = label, tint = ink, modifier = Modifier.size(15.dp))
        Spacer(Modifier.width(5.dp))
        Text(
            label,
            fontSize = 10.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = ink,
            maxLines = 1,
        )
    }
}

/// 进度条：聚焦时整条变粗、拇指带光晕；拖动时上方浮出帧预览与步长。
@Composable
internal fun TvSeekBar(
    accent: Color,
    position: Long,
    buffered: Long,
    duration: Long,
    active: Boolean,
    previewAt: Long,
    previewDelta: Long,
    preview: android.graphics.Bitmap?,
) {
    val ratio = if (duration > 0) (position.toFloat() / duration).coerceIn(0f, 1f) else 0f
    val bufferedRatio = if (duration > 0) (buffered.toFloat() / duration).coerceIn(0f, 1f) else 0f

    Column(Modifier.fillMaxWidth()) {
        AnimatedVisibility(visible = previewAt >= 0, enter = fadeIn(), exit = fadeOut()) {
            // 预览卡跟着拖动条走：卡心对准当前手柄，两侧自动夹在屏幕内。
            // 以前是钉死在左边 + 进度条上方一排固定章节小图，视线要来回跳。
            BoxWithConstraints(Modifier.fillMaxWidth().padding(bottom = 10.dp)) {
                val cardWidth = 200.dp
                val groupWidth = 340.dp
                val travel = (maxWidth - groupWidth).coerceAtLeast(0.dp)
                val x = (maxWidth * ratio - cardWidth / 2).coerceIn(0.dp, travel)
                Row(
                    Modifier.offset(x = x),
                    verticalAlignment = Alignment.Bottom,
                ) {
                    Box(
                        Modifier
                            .width(cardWidth)
                            .aspectRatio(16f / 9f)
                            .clip(RoundedCornerShape(10.dp))
                            .background(Color(0xCC000000))
                            .border(1.dp, Color(0x33FFFFFF), RoundedCornerShape(10.dp)),
                    ) {
                        if (preview != null) {
                            Image(
                                bitmap = preview.asImageBitmap(),
                                contentDescription = null,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            Text(
                                "预览",
                                fontSize = 10.sp,
                                color = Color(0x66FFFFFF),
                                modifier = Modifier.align(Alignment.Center),
                            )
                        }
                        Text(
                            timecode(previewAt),
                            fontSize = 10.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = Color.White,
                            modifier = Modifier
                                .align(Alignment.BottomStart)
                                .padding(6.dp)
                                .background(Color(0x99000000), RoundedCornerShape(4.dp))
                                .padding(horizontal = 4.dp, vertical = 1.dp),
                        )
                    }
                    Spacer(Modifier.width(12.dp))
                    Column {
                        Text(
                            if (previewDelta >= 0) "快进 ${previewDelta / 1000} 秒" else "后退 ${-previewDelta / 1000} 秒",
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = Color.White,
                        )
                        Text(
                            "${timecode(previewAt)} / ${timecode(duration)}",
                            fontSize = 10.sp,
                            color = Color(0x99FFFFFF),
                            modifier = Modifier.padding(top = 2.dp),
                        )
                    }
                }
            }
        }

        Canvas(Modifier.fillMaxWidth().height(if (active) 30.dp else 18.dp)) {
            val y = size.height / 2f
            val trackHeight = (if (active) 6.dp else 4.dp).toPx()
            // 每 5 分钟一个章节点：thumbnails 还没攒到的位置也先给个刻度。
            if (duration > CHAPTER_MS) {
                var at = CHAPTER_MS
                while (at < duration) {
                    val x = size.width * (at.toFloat() / duration)
                    drawLine(
                        color = Color(0x40FFFFFF),
                        start = Offset(x, y - 5.dp.toPx()),
                        end = Offset(x, y + 5.dp.toPx()),
                        strokeWidth = 1.5f,
                    )
                    at += CHAPTER_MS
                }
            }
            drawLine(
                color = Color(0x40FFFFFF),
                start = Offset(0f, y),
                end = Offset(size.width, y),
                strokeWidth = trackHeight,
                cap = StrokeCap.Round,
            )
            if (bufferedRatio > 0f) {
                drawLine(
                    color = Color(0x5CFFFFFF),
                    start = Offset(0f, y),
                    end = Offset(size.width * bufferedRatio, y),
                    strokeWidth = trackHeight,
                    cap = StrokeCap.Round,
                )
            }
            if (ratio > 0f) {
                if (active) {
                    drawLine(
                        color = accent.copy(alpha = 0.30f),
                        start = Offset(0f, y),
                        end = Offset(size.width * ratio, y),
                        strokeWidth = trackHeight * 2.6f,
                        cap = StrokeCap.Round,
                    )
                }
                drawLine(
                    color = accent,
                    start = Offset(0f, y),
                    end = Offset(size.width * ratio, y),
                    strokeWidth = trackHeight,
                    cap = StrokeCap.Round,
                )
                val thumbRadius = (if (active) 7.dp else 5.dp).toPx()
                if (active) {
                    drawCircle(accent.copy(alpha = 0.22f), radius = thumbRadius * 2.3f, center = Offset(size.width * ratio, y))
                    drawCircle(Color.White, radius = thumbRadius, center = Offset(size.width * ratio, y))
                    drawCircle(accent, radius = thumbRadius * 0.55f, center = Offset(size.width * ratio, y))
                } else {
                    drawCircle(accent, radius = thumbRadius, center = Offset(size.width * ratio, y))
                }
            }
        }
    }
}

// MARK: 悬浮面板

/// 所有点播浮层共用的「实体卡片」：投影 + 上亮下暗的渐变面 + 细高光边，
/// 让它像一块真的落在画面上，而不是贴在图上的半透明矩形。
@Composable
internal fun VodPanelFrame(
    modifier: Modifier = Modifier,
    horizontalPadding: Dp = 26.dp,
    verticalPadding: Dp = 20.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(
        modifier
            .shadow(30.dp, RoundedCornerShape(22.dp))
            .clip(RoundedCornerShape(22.dp))
            .background(Brush.verticalGradient(listOf(Color(0xFA1B222C), Color(0xFA0A0E14))))
            .border(1.dp, Color(0x2EFFFFFF), RoundedCornerShape(22.dp))
            .padding(horizontal = horizontalPadding, vertical = verticalPadding),
        content = content,
    )
}

@Composable
internal fun PanelHeader(
    title: String,
    meta: String,
    hint: String,
    compact: Boolean = false,
    /// 标题行右侧的附加内容（换源面板把「只看可用 / 一键最优」放这里，省掉一整行）。
    trailing: (@Composable RowScope.() -> Unit)? = null,
) {
    val accent = LocalTvPalette.current.accent
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(
            Modifier
                .width(if (compact) 3.dp else 4.dp)
                .height(if (compact) 15.dp else 20.dp)
                .clip(RoundedCornerShape(2.dp))
                .background(Brush.verticalGradient(listOf(accent, accent.copy(alpha = 0.25f)))),
        )
        Spacer(Modifier.width(if (compact) 8.dp else 10.dp))
        Text(
            title,
            fontSize = if (compact) 15.sp else 18.sp,
            fontWeight = FontWeight.Bold,
            color = Color.White,
        )
        // 说明文字吃掉剩余宽度：右侧的开关 / 快捷键提示优先保留，长了就省略。
        Row(
            Modifier
                .weight(1f)
                .padding(start = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                meta,
                fontSize = if (compact) 10.sp else 10.5.sp,
                color = Color(0x99FFFFFF),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (trailing != null) {
            trailing()
            Spacer(Modifier.width(10.dp))
        }
        Text(
            hint,
            fontSize = 9.sp,
            color = Color(0x66FFFFFF),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
    Spacer(Modifier.height(if (compact) 9.dp else 14.dp))
    Box(Modifier.fillMaxWidth().height(1.dp).background(Color(0x14FFFFFF)))
    Spacer(Modifier.height(if (compact) 11.dp else 16.dp))
}

@Composable
internal fun EpisodeChip(title: String, focused: Boolean, playing: Boolean) {
    val accent = LocalTvPalette.current.accent
    val scale by animateFloatAsState(
        targetValue = if (focused) 1.04f else 1f,
        animationSpec = spring(dampingRatio = 0.62f, stiffness = 820f),
        label = "episode-chip",
    )
    Box(
        Modifier
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .width(116.dp)
            .height(44.dp)
            .clip(RoundedCornerShape(11.dp))
            .background(
                when {
                    focused -> accent
                    playing -> accent.copy(alpha = 0.20f)
                    else -> Color(0x10FFFFFF)
                },
            )
            .border(
                width = when {
                    focused -> 2.dp
                    playing -> 1.dp
                    else -> 0.dp
                },
                color = if (focused) Color.White else accent.copy(alpha = 0.85f),
                shape = RoundedCornerShape(11.dp),
            )
            .padding(horizontal = 12.dp),
        contentAlignment = Alignment.CenterStart,
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (playing) {
                Box(
                    Modifier
                        .size(6.dp)
                        .clip(RoundedCornerShape(3.dp))
                        .background(if (focused) Color(0xFF0B0E13) else accent),
                )
                Spacer(Modifier.width(6.dp))
            }
            Text(
                title,
                fontSize = 11.5.sp,
                fontWeight = if (focused || playing) FontWeight.SemiBold else FontWeight.Normal,
                color = if (focused) Color(0xFF0B0E13) else Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
internal fun InfoActionChip(label: String, focused: Boolean, accent: Boolean) {
    val palette = LocalTvPalette.current
    val scale by animateFloatAsState(
        targetValue = if (focused) 1.05f else 1f,
        animationSpec = spring(dampingRatio = 0.62f, stiffness = 820f),
        label = "info-action",
    )
    Text(
        label,
        fontSize = 12.sp,
        fontWeight = FontWeight.SemiBold,
        color = when {
            focused -> Color(0xFF0B0E13)
            accent -> palette.accent
            else -> Color.White
        },
        modifier = Modifier
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .clip(RoundedCornerShape(11.dp))
            .background(if (focused) Color.White else Color(0x14FFFFFF))
            .border(
                width = if (focused) 2.dp else 1.dp,
                color = when {
                    focused -> Color.White
                    accent -> palette.accent.copy(alpha = 0.6f)
                    else -> Color(0x1FFFFFFF)
                },
                shape = RoundedCornerShape(11.dp),
            )
            .padding(horizontal = 20.dp, vertical = 10.dp),
    )
}

@Composable
internal fun SourceTile(source: TvPlayerSource, focused: Boolean) {
    val palette = LocalTvPalette.current
    val scale by animateFloatAsState(
        targetValue = if (focused) 1.04f else 1f,
        animationSpec = spring(dampingRatio = 0.62f, stiffness = 820f),
        label = "source-tile",
    )
    Column(
        Modifier
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            // 去掉头像后只需要「站名 + 状态」两行，156dp 足够，不再占半屏。
            .width(156.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(
                when {
                    focused -> Color(0x1FFFFFFF)
                    source.selected -> palette.accent.copy(alpha = 0.14f)
                    else -> Color(0x0AFFFFFF)
                },
            )
            .border(
                width = if (focused) 2.dp else 1.dp,
                color = when {
                    focused -> Color.White
                    source.selected -> palette.accent
                    else -> Color(0x1FFFFFFF)
                },
                shape = RoundedCornerShape(12.dp),
            )
            .padding(horizontal = 10.dp, vertical = 8.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            val tag = source.badge ?: if (source.best) "推荐" else null
            if (tag != null) {
                Text(
                    tag,
                    fontSize = 8.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color(0xFF0B0E13),
                    maxLines = 1,
                    modifier = Modifier
                        .clip(RoundedCornerShape(4.dp))
                        .background(palette.accent)
                        .padding(horizontal = 5.dp, vertical = 1.dp),
                )
                Spacer(Modifier.width(6.dp))
            }
            Text(
                source.name,
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Spacer(Modifier.width(6.dp))
            // 线路状态并到站名这一行：正在用 > 失败次数 > OK 切换 > 普通线路。
            when {
                source.selected -> Text(
                    "正在用",
                    fontSize = 8.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.accent,
                    maxLines = 1,
                )

                source.attempts > 0 && source.failures > 0 -> Text(
                    "失败 ${source.failures}/${source.attempts}",
                    fontSize = 8.5.sp,
                    color = if (source.weak) Color(0xFFE8A05A) else Color(0x73FFFFFF),
                    maxLines = 1,
                )

                focused -> Text("OK 切换", fontSize = 8.5.sp, color = Color(0x8CFFFFFF), maxLines = 1)

                else -> Text("普通线路", fontSize = 8.5.sp, color = Color(0x73FFFFFF), maxLines = 1)
            }
        }
        if (source.detail.isNotBlank()) {
            Text(
                source.detail,
                fontSize = 9.sp,
                color = Color(0x99FFFFFF),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 3.dp),
            )
        }
    }
}

fun timecode(milliseconds: Long): String {
    val seconds = (milliseconds / 1000).coerceAtLeast(0)
    return "%d:%02d".format(seconds / 60, seconds % 60)
}