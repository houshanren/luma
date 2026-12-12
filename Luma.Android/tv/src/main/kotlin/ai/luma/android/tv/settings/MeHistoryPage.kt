package ai.luma.android.tv.settings

/// 观看记录：上面三张「继续看」大卡，下面按 今天 / 昨天 / 更早 分组的时间轴。
/// 数据来自 core 的 TrailStore（手机端同一份），直播只记台与时间，影视记进度。

import ai.luma.android.core.TrailEntry
import ai.luma.android.core.TrailStore
import ai.luma.android.tv.data.TvWatchNextSync
import ai.luma.android.tv.theme.LocalTvFontScale
import ai.luma.android.tv.theme.LocalTvPalette
import ai.luma.android.tv.theme.TvPalette
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

private const val CARD_COUNT = 3

/// 菜单键两段式：短按 = 删一条，长按 900ms = 清空全部（由调用方弹确认）。
/// 记录页与收藏页共用，遥控器上就不用为「清空」再多藏一个入口。
@Composable
internal fun rememberMenuHold(
    enabled: Boolean,
    onShort: () -> Unit,
    onLong: () -> Unit,
): (androidx.compose.ui.input.key.KeyEvent) -> Boolean {
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var downAt by remember { mutableStateOf(0L) }
    var longFired by remember { mutableStateOf(false) }
    val shortCb by androidx.compose.runtime.rememberUpdatedState(onShort)
    val longCb by androidx.compose.runtime.rememberUpdatedState(onLong)
    val enabledNow by androidx.compose.runtime.rememberUpdatedState(enabled)
    return remember {
        { event: androidx.compose.ui.input.key.KeyEvent ->
            if (event.key != Key.Menu) {
                false
            } else if (event.type == KeyEventType.KeyDown) {
                if (downAt == 0L) {
                    downAt = android.os.SystemClock.elapsedRealtime()
                    longFired = false
                    scope.launch {
                        kotlinx.coroutines.delay(900)
                        if (downAt != 0L && enabledNow) {
                            longFired = true
                            longCb()
                        }
                    }
                }
                true
            } else {
                val fired = longFired
                downAt = 0L
                longFired = false
                if (!fired && enabledNow) shortCb()
                true
            }
        }
    }
}

@Composable
internal fun HistoryPage(
    palette: TvPalette,
    focus: FocusRequester,
    onResume: (TrailEntry) -> Unit,
) {
    val context = LocalContext.current
    val fs = LocalTvFontScale.current
    val store = remember { TrailStore(context) }
    var entries by remember { mutableStateOf(store.all()) }
    var cursor by remember { mutableIntStateOf(0) }
    // 长按菜单键后的「清空全部」待确认：OK 才真清，返回 / 再按菜单键取消。
    var confirmClear by remember { mutableStateOf(false) }
    val listState = rememberLazyListState()

    val cards = remember(entries) { entries.take(CARD_COUNT) }
    val rows = remember(entries) { entries }
    val cardCount = cards.size
    val total = cardCount + rows.size
    val zone = remember { ZoneId.systemDefault() }
    val today = remember(entries) { LocalDate.now(zone) }
    // 分组标题只在前一条属于别的日子时出现，先算好，别在 LazyColumn 里改状态。
    val showDay = remember(entries) {
        val flags = BooleanArray(entries.size)
        var previous: LocalDate? = null
        entries.forEachIndexed { index, entry ->
            val date = Instant.ofEpochMilli(entry.updatedAt).atZone(zone).toLocalDate()
            flags[index] = date != previous
            previous = date
        }
        flags
    }

    fun open(index: Int) {
        if (index < cardCount) onResume(cards[index])
        else entries.getOrNull(index - cardCount)?.let(onResume)
    }

    /// 鼠标 / 触摸点击：和遥控器 OK 走同一条路，顺手把光标挪到点中的那一条。
    fun tapOpen(index: Int) {
        if (index !in 0 until total) return
        cursor = index
        open(index)
    }

    fun remove(index: Int) {
        val entry = if (index < cardCount) cards.getOrNull(index) else entries.getOrNull(index - cardCount)
        entry?.let {
            store.remove(it.key)
            TvWatchNextSync.request(context)
            entries = store.all()
            cursor = cursor.coerceIn(0, (entries.size + CARD_COUNT - 1).coerceAtLeast(0))
        }
    }

    val menuHold = rememberMenuHold(
        enabled = total > 0 && !confirmClear,
        onShort = { remove(cursor) },
        onLong = { confirmClear = true },
    )

    Column(
        Modifier
            .fillMaxSize()
            .focusRequester(focus)
            .onPreviewKeyEvent { event ->
                // 清空确认优先：这台遥控器的返回键不经过 Compose 的 BackHandler 时也能收。
                if (confirmClear) {
                    if (event.type == KeyEventType.KeyDown) {
                        when (event.key) {
                            Key.Back, Key.Menu -> confirmClear = false
                            Key.DirectionCenter, Key.Enter -> {
                                store.clear()
                                entries = store.all()
                                cursor = 0
                                confirmClear = false
                            }
                            else -> Unit
                        }
                    }
                    return@onPreviewKeyEvent true
                }
                if (menuHold(event)) return@onPreviewKeyEvent true
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                if (total == 0) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionUp -> {
                        cursor = when {
                            // 从第一行往上：回上面的大卡
                            cursor == cardCount && cardCount > 0 -> 0
                            cursor > 0 -> cursor - 1
                            else -> 0
                        }
                        true
                    }

                    Key.DirectionDown -> {
                        cursor = (cursor + 1).coerceAtMost(total - 1)
                        true
                    }

                    Key.DirectionLeft -> {
                        if (cursor < cardCount) cursor = (cursor - 1).coerceAtLeast(0)
                        true
                    }

                    Key.DirectionRight -> {
                        if (cursor < cardCount - 1) cursor += 1
                        true
                    }

                    Key.DirectionCenter, Key.Enter -> {
                        open(cursor)
                        true
                    }

                    else -> false
                }
            }
            .focusable(),
    ) {
        if (entries.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("还没有观看记录 · 看过的台和片子会出现在这里", fontSize = (11 * fs).sp, color = palette.text3)
            }
            return@Column
        }

        Column(Modifier.fillMaxWidth().height(132.dp)) {
            Text("继续看", fontSize = (10 * fs).sp, color = palette.text3)
            Spacer(Modifier.height(6.dp))
            Row(Modifier.fillMaxWidth().weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                cards.forEachIndexed { index, entry ->
                    ResumeCard(
                        palette = palette,
                        entry = entry,
                        focused = cursor == index,
                        modifier = Modifier.weight(1f).fillMaxHeight(),
                        onTap = { tapOpen(index) },
                    )
                }
                // 不够三张就留白，不把卡撑胖。
                repeat((CARD_COUNT - cardCount).coerceAtLeast(0)) {
                    Spacer(Modifier.weight(1f))
                }
            }
        }

        Spacer(Modifier.height(12.dp))
        Text("时间轴", fontSize = (10 * fs).sp, color = palette.text3)
        Spacer(Modifier.height(6.dp))

        LazyColumn(Modifier.fillMaxWidth().weight(1f), state = listState) {
            items(rows.size, key = { rows[it].key }) { index ->
                val entry = rows[index]
                Column(Modifier.fillMaxWidth()) {
                    if (showDay.getOrElse(index) { false }) {
                        Text(
                            dayLabel(Instant.ofEpochMilli(entry.updatedAt).atZone(zone).toLocalDate(), today),
                            fontSize = (9 * fs).sp,
                            color = palette.accent,
                            modifier = Modifier.padding(top = if (index == 0) 0.dp else 8.dp, bottom = 3.dp),
                        )
                    }
                    HistoryRow(
                        palette = palette,
                        entry = entry,
                        focused = cursor == cardCount + index,
                        onTap = { tapOpen(cardCount + index) },
                    )
                }
            }
        }
        Spacer(Modifier.height(6.dp))
        Text(
            if (confirmClear) "再按 OK 清空全部记录 · 返回取消"
            else "↑↓ 选 · ← → 换卡 · OK 继续看 · 菜单键 删一条 / 长按清空",
            fontSize = (8.5 * fs).sp,
            color = if (confirmClear) palette.accent else palette.text3,
        )
    }
}

@Composable
private fun ResumeCard(
    palette: TvPalette,
    entry: TrailEntry,
    focused: Boolean,
    modifier: Modifier,
    onTap: () -> Unit,
) {
    val fs = LocalTvFontScale.current
    val context = LocalContext.current
    val tint = tintOf(entry, palette)
    val cover = entry.coverURL.takeIf { it.isNotBlank() }
    Box(
        modifier
            .clip(RoundedCornerShape(14.dp))
            .background(
                Brush.linearGradient(
                    listOf(tint.copy(alpha = if (focused) 0.34f else 0.20f), palette.surface2),
                ),
            )
            .border(
                width = if (focused) 2.dp else 1.dp,
                color = if (focused) palette.accent else palette.text.copy(alpha = 0.12f),
                shape = RoundedCornerShape(14.dp),
            )
            .pointerInput(entry.key) { detectTapGestures { onTap() } },
    ) {
        // 真实海报 / 台标铺满整张卡；拉不到图时退回首字母色块，不留白。
        if (cover != null) {
            // 台标多是白底透明图：垫一块深色底，浅色主题下也能看清。
            Box(
                Modifier
                    .fillMaxSize()
                    .background(if (entry.isLive) Color(0xFF101010) else Color.Transparent),
                contentAlignment = Alignment.Center,
            ) {
                AsyncImage(
                    model = ai.luma.android.tv.posterRequest(context, cover, 320, 200),
                    contentDescription = entry.title,
                    contentScale = if (entry.isLive) ContentScale.Fit else ContentScale.Crop,
                    modifier = if (entry.isLive) {
                        Modifier.fillMaxSize().padding(26.dp)
                    } else {
                        Modifier.fillMaxSize()
                    },
                )
            }
        } else {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(
                    initials(entry.title),
                    fontSize = (16 * fs).sp,
                    fontWeight = FontWeight.Bold,
                    color = Color.White.copy(alpha = 0.92f),
                )
            }
        }
        // 图片上统一黑色压暗 + 白字：浅色主题下用白纱会把封面洗成一片灰。
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        listOf(Color.Transparent, Color.Black.copy(alpha = 0.55f), Color.Black.copy(alpha = 0.80f)),
                    ),
                ),
        )
        Column(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(10.dp)) {
            Text(
                entry.title,
                fontSize = (12 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                progressLabel(entry),
                fontSize = (9 * fs).sp,
                color = Color.White.copy(alpha = 0.72f),
                maxLines = 1,
            )
            if (!entry.isLive && entry.durationMs > 0) {
                Spacer(Modifier.height(5.dp))
                Box(Modifier.fillMaxWidth().height(3.dp).clip(CircleShape).background(palette.line)) {
                    Box(
                        Modifier
                            .fillMaxWidth((entry.positionMs.toFloat() / entry.durationMs).coerceIn(0.02f, 1f))
                            .fillMaxHeight()
                            .clip(CircleShape)
                            .background(palette.accent),
                    )
                }
            }
        }
    }
}

@Composable
private fun HistoryRow(
    palette: TvPalette,
    entry: TrailEntry,
    focused: Boolean,
    onTap: () -> Unit,
) {
    val fs = LocalTvFontScale.current
    val context = LocalContext.current
    val tint = tintOf(entry, palette)
    val cover = entry.coverURL.takeIf { it.isNotBlank() }
    Row(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 2.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(if (focused) palette.accentSoft else Color.Transparent)
            .border(
                if (focused) 1.5.dp else 0.dp,
                if (focused) palette.accent else Color.Transparent,
                RoundedCornerShape(10.dp),
            )
            .pointerInput(entry.key) { detectTapGestures { onTap() } }
            .padding(horizontal = 8.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 同「继续看」：真海报 / 真台标，拿不到才退回首字母。
        Box(
            Modifier
                .size(width = 30.dp, height = 40.dp)
                .clip(RoundedCornerShape(7.dp))
                .background(tint.copy(alpha = 0.85f)),
            contentAlignment = Alignment.Center,
        ) {
            if (cover != null) {
                AsyncImage(
                    model = ai.luma.android.tv.posterRequest(context, cover, 120, 160),
                    contentDescription = entry.title,
                    contentScale = if (entry.isLive) ContentScale.Fit else ContentScale.Crop,
                    modifier = if (entry.isLive) Modifier.fillMaxSize().padding(4.dp) else Modifier.fillMaxSize(),
                )
            } else {
                Text(
                    initials(entry.title),
                    fontSize = (10 * fs).sp,
                    fontWeight = FontWeight.Bold,
                    color = Color.White.copy(alpha = 0.92f),
                )
            }
        }
        Spacer(Modifier.width(9.dp))
        Column(Modifier.weight(1f)) {
            Text(
                entry.title,
                fontSize = (12 * fs).sp,
                fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Normal,
                color = if (focused) palette.accent else palette.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                listOfNotNull(
                    entry.subtitle?.takeIf { it.isNotBlank() },
                    if (entry.isLive) "直播" else "影视",
                    progressLabel(entry),
                ).joinToString(" · "),
                fontSize = (9 * fs).sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Text(
            timeText(entry.updatedAt),
            fontSize = (9 * fs).sp,
            color = palette.text3,
        )
    }
}

private fun progressLabel(entry: TrailEntry): String {
    if (entry.isLive) return timeText(entry.updatedAt) + " 看的"
    if (entry.durationMs <= 0) return "继续看"
    val left = ((entry.durationMs - entry.positionMs) / 60_000L).coerceAtLeast(0L)
    return if (left <= 0) "已看完" else "还剩 $left 分钟"
}

private fun initials(title: String): String {
    val text = title.trim()
    // CCTV-5 / CCTV 5+ 这类只留台号，别显示成「-5」。
    val cctv = Regex("^CCTV[\\s-]*(\\d+\\+?)", RegexOption.IGNORE_CASE).find(text)
    if (cctv != null) return cctv.groupValues[1]
    return text.take(2).ifBlank { "拾" }
}

private fun tintOf(entry: TrailEntry, palette: TvPalette): Color {
    if (entry.isLive) return palette.accent
    val paletteColors = listOf(Color(0xFFE0605A), Color(0xFFE8B467), Color(0xFF55B79B), Color(0xFF7FA7E8))
    return paletteColors[(entry.key.hashCode().let { if (it < 0) -it else it }) % paletteColors.size]
}

private fun dayLabel(date: LocalDate, today: LocalDate): String = when (date) {
    today -> "今天"
    today.minusDays(1) -> "昨天"
    else -> "${date.monthValue} 月 ${date.dayOfMonth} 日"
}

private val timeFormatter = DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA)

private fun timeText(ms: Long): String =
    Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault()).format(timeFormatter)