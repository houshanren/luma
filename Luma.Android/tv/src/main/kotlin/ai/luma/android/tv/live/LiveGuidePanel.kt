package ai.luma.android.tv.live

/// 节目单面板：一条时间线 + 顶部星期胶囊切天。
/// 已播（回看）、正在播、待播（预约）排在一起，「现在」用一条横线钉住；← → 切天，返回收起。
///
/// 版式（460dp 窄栏）：
/// - 首行：台名（大字）+「节目单」（小字），右侧退出提示。
/// - 第二行：可回看 / 直播中 / 待播 / 已预约，先把「能干什么」摆在最前面。
/// - 星期胶囊：五等分，选中填强调色，下方一条短横线滑过去。
/// - 节目行：左侧时间轨（圆点 + 开始时刻 + 时长），中间节目名，右侧状态与结束时刻。

import ai.luma.android.tv.data.TvKeyAction
import ai.luma.android.tv.data.TvKeymap
import ai.luma.android.tv.theme.*
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.EPGProgram
import kotlinx.coroutines.delay
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

@Composable
fun TvGuidePanelHost(
    visible: Boolean,
    channelName: String,
    programs: List<EPGProgram>,
    bookings: List<EPGProgram>,
    now: Long,
    canCatchUp: Boolean,
    catchUpStarts: Set<Long>? = null,
    catchUpHours: Int,
    reminders: Set<String>,
    loading: Boolean,
    /// 回看续看：programId → 上次看到的位置（毫秒）；没有记录返回 null。
    resumeOf: (String) -> Long? = { null },
    onPickProgram: (EPGProgram) -> Unit,
    onCancelBooking: (EPGProgram) -> Unit,
    onRecord: (EPGProgram) -> Unit,
    onRefresh: () -> Unit,
    onSettings: () -> Unit,
    onClose: () -> Unit,
) {
    if (!visible) return
    TvGuidePanel(
        channelName = channelName,
        programs = programs,
        bookings = bookings,
        now = now,
        canCatchUp = canCatchUp,
        catchUpStarts = catchUpStarts,
        catchUpHours = catchUpHours,
        reminders = reminders,
        loading = loading,
        resumeOf = resumeOf,
        onPickProgram = onPickProgram,
        onCancelBooking = onCancelBooking,
        onRecord = onRecord,
        onRefresh = onRefresh,
        onSettings = onSettings,
        onClose = onClose,
    )
}

@Composable
private fun TvGuidePanel(
    channelName: String,
    programs: List<EPGProgram>,
    bookings: List<EPGProgram>,
    now: Long,
    canCatchUp: Boolean,
    catchUpStarts: Set<Long>?,
    catchUpHours: Int,
    reminders: Set<String>,
    loading: Boolean,
    resumeOf: (String) -> Long?,
    onPickProgram: (EPGProgram) -> Unit,
    onCancelBooking: (EPGProgram) -> Unit,
    onRecord: (EPGProgram) -> Unit,
    onRefresh: () -> Unit,
    onSettings: () -> Unit,
    onClose: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    // 录制键可能被改过：「我的 · 遥控器快捷键」里换到别的键上，这里也要跟着认。
    val context = androidx.compose.ui.platform.LocalContext.current
    val recordCodes = remember(TvKeymap.revision) { TvKeymap.codesOf(context, TvKeyAction.Record) }
    val panelFocus = remember { FocusRequester() }
    val listState = rememberLazyListState()
    var cursor by remember { mutableIntStateOf(0) }

    val zone = remember { ZoneId.systemDefault() }
    val today = remember(now / 60_000) { Instant.ofEpochMilli(now).atZone(zone).toLocalDate() }
    val allDays = remember(today) { DAY_OFFSETS.map { today.plusDays(it.toLong()) } }
    // 只显示源里真有排期的天：源只给到明天时，后天 / 3 天后就是一排点不动的灰胶囊，
    // 用户看到的就是「第三天没有节目单」。今天恒定显示，其余按节目单覆盖范围出现。
    val covered = remember(programs) {
        programs.mapTo(mutableSetOf()) { Instant.ofEpochMilli(it.startMs).atZone(zone).toLocalDate() }
    }
    val days = remember(allDays, covered, today) {
        allDays.filter { it == today || it in covered }.ifEmpty { listOf(today) }
    }
    val todayIndex = remember(days, today) { days.indexOf(today).coerceAtLeast(0) }
    // 选中用「哪一天」而不是下标记：节目单刷新后天数会变，下标会漂。
    var selectedDate by remember { mutableStateOf<LocalDate?>(null) }
    val dayIndex = remember(days, selectedDate) {
        selectedDate?.let { date -> days.indexOf(date) }?.takeIf { it >= 0 } ?: todayIndex
    }
    val day = days.getOrNull(dayIndex) ?: today
    val dayStart = remember(day) { day.atStartOfDay(zone).toInstant().toEpochMilli() }
    val dayEnd = remember(day) { day.plusDays(1).atStartOfDay(zone).toInstant().toEpochMilli() }
    val isToday = day == today

    // 当天这一屏：有回看源就按 catchup-days 往前铺（没有就 6 小时），再往下是当天剩下的时段。
    val timeline = remember(programs, day, canCatchUp, catchUpHours, now / 60_000) {
        val from = if (isToday && canCatchUp) now - catchUpHours.coerceAtLeast(1) * 3_600_000L else dayStart
        coherentTimeline(
            programs
                .filter { it.startMs < dayEnd && it.endMs > (if (isToday) from else dayStart) }
                .sortedBy { it.startMs }
                .take(200),
        )
    }
    val liveIndex = remember(timeline, now / 60_000, isToday) {
        if (isToday) timeline.indexOfFirst { it.isLive(now) } else -1
    }
    // 第一条「还没开始」的节目：现在线压在它上面，上面全已开播 / 已结束，下面全是待播。
    val notStartedIndex = remember(timeline, now / 60_000) {
        timeline.indexOfFirst { it.startMs > now }
    }
    val pastCount = remember(timeline, now / 60_000) { timeline.count { it.endMs < now } }
    val upcomingCount = remember(timeline, now / 60_000) { timeline.count { it.startMs > now } }
    // 逐档判断能不能回看：catchUpStarts 为 null 表示这个台整列都能回看（源里写了回看模板）；
    // 非 null 表示按节目档位标记（央视只有官方 VOD 收录的节目才算，起始时间 ±10 分钟对齐两套节目单）。
    fun catchable(program: EPGProgram): Boolean =
        if (catchUpStarts == null) {
            canCatchUp
        } else {
            catchUpStarts.any { kotlin.math.abs(it - program.startMs / 1000) <= 600 }
        }
    val catchablePast = remember(timeline, now / 60_000, canCatchUp, catchUpStarts) {
        timeline.count { it.endMs < now && catchable(it) }
    }

    fun focusIndex(): Int =
        if (liveIndex >= 0) liveIndex else notStartedIndex.takeIf { it >= 0 } ?: timeline.lastIndex.coerceAtLeast(0)

    LaunchedEffect(Unit) {
        // 节点没挂好时请求焦点会失败，失败后必须重试，否则这个抽屉会变成「按什么都没反应」。
        for (attempt in 0 until 3) {
            delay(if (attempt == 0) 24L else 60L)
            if (runCatching { panelFocus.requestFocus() }.isSuccess) break
        }
    }
    // 换天：光标回到那一天的第一档 / 直播中，并把列表拉回视野。
    LaunchedEffect(dayIndex) {
        cursor = focusIndex()
        if (timeline.isNotEmpty()) listState.scrollToItem((cursor - 2).coerceIn(0, timeline.lastIndex))
    }
    // 上下移光标时提前一行把下一档露出来：否则最后一档只露半行，看起来像「没有这一档」。
    LaunchedEffect(timeline.size, cursor) {
        if (timeline.isEmpty()) return@LaunchedEffect
        val info = listState.layoutInfo
        val current = info.visibleItemsInfo.firstOrNull { it.index == cursor }
        when {
            current == null -> listState.scrollToItem(cursor.coerceIn(0, timeline.lastIndex))
            cursor < timeline.lastIndex && info.visibleItemsInfo.none { it.index == cursor + 1 } -> {
                val need = current.offset + current.size * 2f - info.viewportEndOffset
                if (need > 0f) listState.scrollBy(need)
            }
        }
    }

    fun activate() {
        val program = timeline.getOrNull(cursor) ?: return
        when {
            program.endMs < now -> onPickProgram(program)
            program.startMs > now -> if (program.id in reminders) onCancelBooking(program) else onPickProgram(program)
            else -> onPickProgram(program)
        }
    }

    Column(
        Modifier
            .width(460.dp)
            .fillMaxHeight()
            .background(palette.bg)
            .border(width = 1.dp, color = palette.line)
            .focusRequester(panelFocus)
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionUp -> {
                        cursor = (cursor - 1).coerceAtLeast(0)
                        true
                    }

                    Key.DirectionDown -> {
                        cursor = (cursor + 1).coerceAtMost((timeline.size - 1).coerceAtLeast(0))
                        true
                    }

                    Key.DirectionCenter, Key.Enter -> {
                        activate()
                        true
                    }

                    // 往左翻更早一天；已经是最早一天就收起面板。
                    Key.DirectionLeft -> {
                        if (dayIndex > 0) {
                            selectedDate = days[dayIndex - 1]
                            cursor = 0
                        } else {
                            onClose()
                        }
                        true
                    }

                    Key.DirectionRight -> {
                        if (dayIndex < days.lastIndex) {
                            selectedDate = days[dayIndex + 1]
                            cursor = 0
                        }
                        true
                    }

                    Key.Menu -> {
                        onSettings()
                        true
                    }

                    Key.Info -> {
                        onRefresh()
                        true
                    }

                    Key.Back -> {
                        onClose()
                        true
                    }

                    else -> {
                        // 录制键：排录这一档（默认 130，改过键位就按改后的来）。
                        if (event.key.nativeKeyCode in recordCodes) {
                            timeline.getOrNull(cursor)?.let(onRecord)
                            true
                        } else {
                            false
                        }
                    }
                }
            }
            .focusable()
            .padding(horizontal = 16.dp, vertical = 14.dp),
    ) {
        // 首行：台名是主角，「节目单」是说明；缓存 / 档数那类统计不再占一行。
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                buildAnnotatedString {
                    withStyle(
                        SpanStyle(
                            fontSize = (15 * fs).sp,
                            fontWeight = FontWeight.Bold,
                            color = palette.text,
                        ),
                    ) { append(channelName) }
                    withStyle(SpanStyle(fontSize = (9.5f * fs).sp, color = palette.text3)) {
                        append("  节目单")
                    }
                },
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (loading) {
                Spacer(Modifier.width(7.dp))
                CircularProgressIndicator(color = palette.accent, strokeWidth = 1.5.dp, modifier = Modifier.size(11.dp))
            }
        }
        // 状态紧跟台名：这一屏能看什么、还剩什么，比「哪个星期」更靠前。
        Row(
            Modifier.padding(top = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (pastCount > 0) {
                GuideChip(
                    text = if (catchablePast > 0) "可回看 $catchablePast" else "已播 $pastCount",
                    tint = if (catchablePast > 0) palette.accent else palette.text3,
                    filled = catchablePast > 0,
                    fs = fs,
                )
            }
            if (liveIndex >= 0) GuideChip("直播中", palette.accent, filled = true, fs = fs)
            GuideChip("待播 $upcomingCount", palette.text3, filled = false, fs = fs)
            if (bookings.size > 0) GuideChip("已预约 ${bookings.size}", palette.ok, filled = true, fs = fs)
        }
        DayTabs(
            days = days,
            today = today,
            selected = dayIndex,
            palette = palette,
            fs = fs,
        )
        Spacer(Modifier.height(6.dp))

        Box(Modifier.fillMaxWidth().weight(1f)) {
            if (timeline.isEmpty()) {
                if (loading) {
                    // 节目单还在路上：几条会呼吸的骨架，比一行「正在拉取」更不像卡住。
                    GuideSkeleton(palette, fs)
                } else {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Text(
                            if (isToday) "暂无节目单 · 信息键刷新" else "这一天还没有节目",
                            fontSize = (11 * fs).sp,
                            color = palette.text3,
                        )
                    }
                }
            } else {
                LazyColumn(Modifier.fillMaxSize(), state = listState) {
                    items(timeline.size, key = { timeline[it].id }) { index ->
                        val program = timeline[index]
                        // 直播中按「这一档自己的起止」判断，不再只认第一条：多源合并时相邻两档
                        // 有可能同时盖住现在，只标第一条会把另一档错写成「预约」。
                        val live = isToday && program.isLive(now)
                        Column(Modifier.fillMaxWidth()) {
                            if (isToday && index == notStartedIndex) NowLine(palette, now)
                            ProgramRow(
                                palette = palette,
                                program = program,
                                now = now,
                                live = live,
                                finished = program.endMs <= now,
                                canCatchUp = catchable(program),
                                booked = program.id in reminders,
                                cursor = index == cursor,
                                resumeMs = resumeOf(program.id),
                                onActivate = {
                                    cursor = index
                                    activate()
                                },
                            )
                        }
                    }
                }
            }
        }
        Spacer(Modifier.height(6.dp))
        Text(
            if (catchablePast > 0) {
                "↑↓ 选 · ←→ 切天 · OK 回看 / 预约 · 录制 排录 · 信息 刷新 · 返回 收起 · 菜单 我的"
            } else {
                "↑↓ 选 · ←→ 切天（无回看）· OK 预约 · 录制 排录 · 信息 刷新 · 返回 收起 · 菜单 我的"
            },
            fontSize = (8.5 * fs).sp,
            color = palette.text3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/// 顶部星期胶囊：3 天前 / 前天 / 昨天 / 今天 / 明天，五等分铺满，选中填底色 + 下方短横线滑过去。
/// 只渲染有排期的天（今天恒定在），等分铺满，选中填底色 + 下方短横线滑过去。
@Composable
private fun DayTabs(
    days: List<LocalDate>,
    today: LocalDate,
    selected: Int,
    palette: TvPalette,
    fs: Float,
) {
    BoxWithConstraints(Modifier.padding(top = 8.dp)) {
        val track = maxWidth / days.size.toFloat()
        val density = LocalDensity.current
        // 七天挤在一行里：下划线只留一小段，靠「填底色 + 强调字」就能认出选中项。
        val indicatorWidth = (track - 34.dp).coerceAtLeast(10.dp)
        val offset by animateFloatAsState(
            targetValue = with(density) { (track * selected + (track - indicatorWidth) / 2f).toPx() },
            animationSpec = tween(140),
            label = "dayTabOffset",
        )
        Column {
            Row(Modifier.fillMaxWidth()) {
                days.forEachIndexed { index, date ->
                    val active = index == selected
                    Column(
                        Modifier
                            .width(track)
                            .clip(RoundedCornerShape(9.dp))
                            .background(if (active) palette.accentSoft else Color.Transparent)
                            .padding(vertical = 4.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Text(
                            dayPrefix(date, today),
                            fontSize = (10 * fs).sp,
                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (active) palette.accent else palette.text2,
                            maxLines = 1,
                        )
                        Text(
                            "${date.monthValue}/${date.dayOfMonth}",
                            fontSize = (7.5f * fs).sp,
                            color = palette.text3,
                            maxLines = 1,
                        )
                    }
                }
            }
            Box(Modifier.fillMaxWidth().height(3.dp), contentAlignment = Alignment.TopStart) {
                Box(
                    Modifier
                        .offset { androidx.compose.ui.unit.IntOffset(offset.toInt(), 0) }
                        .width(indicatorWidth)
                        .height(2.dp)
                        .clip(CircleShape)
                        .background(palette.accent),
                )
            }
        }
    }
}

/// 统计 / 状态胶囊：回看、直播中、待播、已预约、预约、回看都用同一颗。
@Composable
private fun GuideChip(
    text: String,
    tint: Color,
    filled: Boolean,
    fs: Float,
) {
    Text(
        text,
        fontSize = (8.5 * fs).sp,
        color = tint,
        maxLines = 1,
        modifier = Modifier
            .clip(RoundedCornerShape(999.dp))
            .background(if (filled) tint.copy(alpha = 0.15f) else Color.Transparent)
            .border(1.dp, if (filled) Color.Transparent else tint.copy(alpha = 0.38f), RoundedCornerShape(999.dp))
            .padding(horizontal = 8.dp, vertical = 3.dp),
    )
}

private fun dayPrefix(date: LocalDate, today: LocalDate): String {
    val diff = java.time.temporal.ChronoUnit.DAYS.between(today, date).toInt()
    return when (diff) {
        0 -> "今天 ${weekCn(date)}"
        1 -> "明天 ${weekCn(date)}"
        2 -> "后天 ${weekCn(date)}"
        3 -> "3 天后"
        -1 -> "昨天"
        -2 -> "前天"
        else -> "${-diff} 天前"
    }
}

/// 节目单铺满七天：回看 3 天 + 今天 + 往后 3 天；没有排期的天不渲染。
private val DAY_OFFSETS = listOf(-3L, -2L, -1L, 0L, 1L, 2L, 3L)

private fun weekCn(date: LocalDate): String = "周" + "一二三四五六日"[date.dayOfWeek.value - 1]

/// 「现在」分界线：把已播和待播切开的唯一视觉标记。
@Composable
private fun NowLine(palette: TvPalette, now: Long) {
    val fs = LocalTvFontScale.current
    Row(
        Modifier.fillMaxWidth().padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.width(5.dp).height(5.dp).clip(CircleShape).background(palette.accent))
        Spacer(Modifier.width(6.dp))
        Text("现在 ${clockText(now)}", fontSize = (8.5 * fs).sp, color = palette.accent)
        Spacer(Modifier.width(8.dp))
        Box(Modifier.weight(1f).height(1.dp).background(palette.line))
    }
}

@Composable
private fun ProgramRow(
    palette: TvPalette,
    program: EPGProgram,
    now: Long,
    live: Boolean,
    finished: Boolean,
    canCatchUp: Boolean,
    booked: Boolean,
    cursor: Boolean,
    /// 上次看到的位置：有记录时回看胶囊上直接写「回看 · 32:10」。
    resumeMs: Long? = null,
    /// 鼠标 / 触摸：点这一行就回看 / 预约。遥控器仍走上下 + OK。
    onActivate: () -> Unit = {},
) {
    val fs = LocalTvFontScale.current
    // 这一档多长、已经走到哪：直播按「现在」算，回看按上次看到的位置算——
    // 两种情况都画成同一条进度线，右边写「已播 32:10 / 共 45:00」，不用切回播放器看。
    val duration = (program.endMs - program.startMs).coerceAtLeast(1L)
    val playedMs = when {
        live -> (now - program.startMs).coerceIn(0L, duration)
        resumeMs != null -> resumeMs.coerceIn(0L, duration)
        else -> -1L
    }
    val progress = if (playedMs >= 0) playedMs.toFloat() / duration else 0f
    // 时间轨上的圆点：直播中实心橙（带一圈光）、可回看半亮实心、已播不可回看灰实心、待播空心圈。
    val dotColor = when {
        live -> palette.accent
        finished && canCatchUp -> palette.accent.copy(alpha = 0.55f)
        finished -> palette.text3.copy(alpha = 0.45f)
        booked -> palette.ok
        else -> palette.text3.copy(alpha = 0.55f)
    }
    val dotFilled = live || finished
    Row(
        Modifier
            .fillMaxWidth()
            .pointerInput(program.id) { detectTapGestures { onActivate() } }
            .padding(vertical = 1.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(if (cursor || live) palette.accentSoft else Color.Transparent)
            .border(
                width = when {
                    cursor -> 1.5.dp
                    live -> 1.dp
                    else -> 0.dp
                },
                color = when {
                    cursor -> palette.accent
                    live -> palette.accent.copy(alpha = 0.42f)
                    else -> Color.Transparent
                },
                shape = RoundedCornerShape(10.dp),
            )
            // 时间轨：一条竖线贯穿整行，圆点对准开始时刻，整列读下来就是一天的时刻表。
            .drawBehind {
                val x = 13.dp.toPx()
                val y = (8 + 8.5f * fs).dp.toPx()
                drawLine(
                    color = palette.lineStrong.copy(alpha = 0.5f),
                    start = Offset(x, 0f),
                    end = Offset(x, size.height),
                    strokeWidth = 1.dp.toPx(),
                )
                if (live) {
                    drawCircle(color = palette.accent.copy(alpha = 0.16f), radius = 7.dp.toPx(), center = Offset(x, y))
                }
                if (dotFilled) {
                    drawCircle(color = dotColor, radius = 2.6.dp.toPx(), center = Offset(x, y))
                } else {
                    drawCircle(
                        color = dotColor,
                        radius = 2.6.dp.toPx(),
                        center = Offset(x, y),
                        style = Stroke(width = 1.2.dp.toPx()),
                    )
                }
            }
            .padding(start = 8.dp, end = 10.dp, top = 8.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Spacer(Modifier.width(12.dp))
        // 时间列：开始时刻 + 时长（`46′` / `1:26′`），像时刻表上的起讫刻度。
        Column(Modifier.width(46.dp)) {
            Text(
                clockText(program.startMs),
                fontSize = (12.5 * fs).sp,
                fontWeight = if (live || cursor) FontWeight.SemiBold else FontWeight.Normal,
                color = if (live) palette.accent else if (cursor) palette.text else palette.text2,
                maxLines = 1,
            )
            Text(
                spanText(duration),
                fontSize = (8.5 * fs).sp,
                fontWeight = FontWeight.Medium,
                color = if (live) palette.accent.copy(alpha = 0.9f) else palette.text2.copy(alpha = 0.8f),
                maxLines = 1,
                modifier = Modifier.padding(top = 1.dp),
            )
        }
        Spacer(Modifier.width(6.dp))
        Column(Modifier.weight(1f)) {
            Text(
                program.title,
                fontSize = (12.5 * fs).sp,
                fontWeight = if (live) FontWeight.SemiBold else FontWeight.Normal,
                color = when {
                    live -> palette.accent
                    finished && !canCatchUp -> palette.text3
                    else -> palette.text
                },
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (playedMs >= 0) {
                // 进度线 + 两个数字：总时长和已播（已看）都写出来，一眼知道还剩多久。
                Spacer(Modifier.height(5.dp))
                Box(
                    Modifier
                        .fillMaxWidth()
                        .height(2.dp)
                        .clip(CircleShape)
                        .background(palette.accent.copy(alpha = if (live) 0.2f else 0.16f)),
                ) {
                    Box(
                        Modifier
                            .fillMaxWidth(progress)
                            .height(2.dp)
                            .clip(CircleShape)
                            .background(if (live) palette.accent else palette.accent.copy(alpha = 0.75f)),
                    )
                }
                Spacer(Modifier.height(3.dp))
                Row {
                    Text(
                        if (live) "已播 ${resumeText(playedMs)}" else "已看 ${resumeText(playedMs)}",
                        fontSize = (7.5 * fs).sp,
                        fontWeight = FontWeight.SemiBold,
                        color = palette.accent,
                        maxLines = 1,
                    )
                    Text(
                        " / 共 ${resumeText(duration)}",
                        fontSize = (7.5 * fs).sp,
                        color = palette.text3,
                        maxLines = 1,
                    )
                }
            } else {
                program.desc?.takeIf { it.isNotBlank() }?.let {
                    Text(
                        it,
                        fontSize = (9 * fs).sp,
                        color = palette.text3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 1.dp),
                    )
                }
            }
        }
        Spacer(Modifier.width(8.dp))
        // 结束时刻先于状态：读起来是「→ 12:39，已播」，不是「已播，箭头指到 12:39」。
        Text(
            "→ ${clockText(program.endMs)}",
            fontSize = (8 * fs).sp,
            color = if (live) palette.accent.copy(alpha = 0.85f) else palette.text3.copy(alpha = 0.8f),
            maxLines = 1,
            textAlign = TextAlign.End,
            modifier = Modifier.width(46.dp),
        )
        Spacer(Modifier.width(6.dp))
        // 状态固定宽度靠右：整列「已播 / 回看 / 预约」对齐，扫下来不跳。
        Box(Modifier.width(54.dp), contentAlignment = Alignment.CenterEnd) {
            when {
                live -> GuideChip("直播中", palette.accent, filled = true, fs = fs)
                // 有续看记录：胶囊写「接着看」，位置和总时长已经在左边的进度线上写着。
                finished && canCatchUp -> GuideChip(
                    if (resumeMs != null) "接着看" else "回看",
                    palette.accent,
                    filled = true,
                    fs = fs,
                )

                finished -> Text(
                    "已播",
                    fontSize = (8.5 * fs).sp,
                    color = palette.text3.copy(alpha = 0.65f),
                )

                booked -> GuideChip("已预约", palette.ok, filled = true, fs = fs)
                else -> GuideChip("预约", palette.text3, filled = false, fs = fs)
            }
        }
    }
}

/// 时长写法：不到一小时写 `46′`，超过写 `1:26′`（时:分），像时刻表上的刻度，不占两行。
private fun spanText(ms: Long): String {
    val totalMin = ((ms + 30_000) / 60_000).coerceAtLeast(1)
    return if (totalMin >= 60) "%d:%02d′".format(totalMin / 60, totalMin % 60) else "$totalMin′"
}

/// 多份节目单合并后，同一台会出现互相交叠的两套排期（`15:00–17:01` 与 `15:34–16:00` 同时存在）：
/// 后一档开始即视为前一档结束，时间轴才连贯——否则 17:00 还会把 15:00 那档算成「直播中」，
/// 中间几档又错标成「预约」。真正开播的只有一档，用户看到的也就只有一档。
private fun coherentTimeline(source: List<EPGProgram>): List<EPGProgram> {
    val result = ArrayList<EPGProgram>(source.size)
    for (program in source) {
        val previous = result.lastOrNull()
        if (previous != null) {
            // 同一时刻的两条：留先来的（档数更全的那份排期先被读到）。
            if (program.startMs <= previous.startMs) continue
            if (program.startMs < previous.endMs) {
                result[result.lastIndex] = previous.copy(endMs = program.startMs)
            }
        }
        if (program.endMs > program.startMs) result += program
    }
    return result
}

/// 续看位置：不到一小时写 `32:10`，超过就写 `1:02:33`。
/// 频道列表的「已播 / 共」也用同一套写法（同一 module 内复用）。
internal fun resumeText(ms: Long): String {
    val total = (ms / 1000).coerceAtLeast(0)
    val hours = total / 3600
    val minutes = total % 3600 / 60
    val seconds = total % 60
    return if (hours > 0) "%d:%02d:%02d".format(hours, minutes, seconds)
    else "%d:%02d".format(minutes, seconds)
}

private val clockFormatter = DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA)

internal fun lineKind(url: String): String = when {
    url.contains(".m3u8", true) -> "HLS"
    url.contains(".flv", true) -> "FLV"
    url.contains(".ts", true) -> "TS"
    url.startsWith("rtsp", true) -> "RTSP"
    url.startsWith("rtmp", true) -> "RTMP"
    else -> "直连"
}

/// 「现在」与时间线都用它，一个 formatter 复用到底（每行新建会拖慢打开速度）。
internal fun clockText(ms: Long): String =
    Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault()).format(clockFormatter)
/// 节目单加载骨架：左边时间轨 + 两行占位条，呼吸式渐显。
@Composable
private fun GuideSkeleton(palette: TvPalette, fs: Float) {
    val transition = rememberInfiniteTransition(label = "guideSkeleton")
    val alpha by transition.animateFloat(
        initialValue = 0.22f,
        targetValue = 0.6f,
        animationSpec = infiniteRepeatable(tween(900, easing = LinearEasing), RepeatMode.Reverse),
        label = "alpha",
    )
    Column(
        Modifier
            .fillMaxSize()
            .padding(top = 4.dp),
    ) {
        Text(
            "正在翻这台的节目单…",
            fontSize = (10.5f * fs).sp,
            color = palette.text3,
            modifier = Modifier.padding(bottom = 8.dp),
        )
        repeat(6) { index ->
            Row(
                Modifier
                    .fillMaxWidth()
                    .height(38.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    Modifier
                        .size(6.dp)
                        .background(palette.surface3.copy(alpha = alpha), CircleShape),
                )
                Spacer(Modifier.width(8.dp))
                Box(
                    Modifier
                        .width(34.dp)
                        .height(8.dp)
                        .background(palette.surface3.copy(alpha = alpha), RoundedCornerShape(3.dp)),
                )
                Spacer(Modifier.width(10.dp))
                Box(
                    Modifier
                        .weight(1f)
                        .height(8.dp)
                        .background(
                            palette.surface3.copy(alpha = alpha * (1f - index * 0.06f)),
                            RoundedCornerShape(3.dp),
                        ),
                )
            }
        }
    }
}
