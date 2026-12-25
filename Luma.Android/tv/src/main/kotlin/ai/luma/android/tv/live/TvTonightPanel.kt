package ai.luma.android.tv.live

import ai.luma.android.core.EPGProgram
import ai.luma.android.core.TVChannelInfo
import ai.luma.android.tv.data.TonightCat
import ai.luma.android.tv.data.TonightDay
import ai.luma.android.tv.data.TonightEntry
import ai.luma.android.tv.data.TonightSource
import ai.luma.android.tv.data.TonightState
import ai.luma.android.tv.theme.LocalTvFontScale
import ai.luma.android.tv.theme.LocalTvPalette
import ai.luma.android.tv.theme.TvPalette
import android.widget.Toast
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flowOn
import java.text.SimpleDateFormat
import java.time.LocalDate
import java.util.Date
import java.util.Locale

/// 「节目导航」（夜航）抽屉：OK 打开的节目导航，把「节目单」和「多台节目指南」揉成一份。
///
/// 左栏顺序：我的关注 → 当前频道（这台整天的节目单，带台标）→ 此刻在播 → 分类。
/// 右侧是拟物时间轴，分隔线就是直播进度；已播完又不能回看的直接不列。
///
/// 键位（三区）：← → 在左栏和列表之间换区；↑ ↓ 移动；
/// 列表最顶 ↑ 或 → 进日期条；日期条 ← → 选中即换天，最左再 ← 回左栏；
/// OK 播放 / 预约 / 回看；长按 OK 关注频道；返回关闭。
/// 打开、以及左侧换分类之后，光标都直接落在「正在播」的那一档。
@Composable
fun TvTonightPanelHost(
    visible: Boolean,
    source: TonightSource,
    channel: TVChannelInfo?,
    followed: Set<String>,
    now: Long,
    numberLabel: (TVChannelInfo) -> String,
    reminders: Set<String>,
    loading: Boolean,
    onPlayChannel: (TVChannelInfo) -> Unit,
    onBookProgram: (TVChannelInfo, EPGProgram) -> Unit,
    onCancelBooking: (TVChannelInfo, EPGProgram) -> Unit,
    onCatchUp: (TVChannelInfo, EPGProgram) -> Unit,
    onToggleFollow: (TVChannelInfo) -> Unit,
    onClose: () -> Unit,
) {
    if (!visible) return
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    val context = LocalContext.current
    val focus = remember { FocusRequester() }
    val railState = rememberLazyListState()
    val listState = rememberLazyListState()

    var dayIndex by remember { mutableIntStateOf(-1) }
    var day by remember { mutableStateOf<TonightDay?>(null) }
    var dayLoading by remember { mutableStateOf(true) }
    var selection by remember { mutableStateOf<RailKey?>(null) }
    var inRail by remember { mutableStateOf(false) }
    // 日期条也是焦点区：选中哪一天就立刻切过去。
    var inDates by remember { mutableStateOf(false) }
    var railIndex by remember { mutableIntStateOf(0) }
    var cursor by remember { mutableIntStateOf(0) }
    var okHoldFired by remember { mutableStateOf(false) }

    val todayIndex = source.todayIndex
    LaunchedEffect(source) {
        if (source.days.isNotEmpty() && dayIndex !in source.days.indices) dayIndex = source.todayIndex
    }
    val activeDay = dayIndex.takeIf { it in source.days.indices } ?: todayIndex
    val activeDate = source.days.getOrNull(activeDay)

    // 日期条只列 7 个，以今天为主：留一天昨天给回看，其余都给往后翻。
    val strip = remember(source.days, todayIndex) {
        val size = source.days.size
        val count = minOf(7, size)
        val start = (todayIndex - 1).coerceIn(0, (size - count).coerceAtLeast(0))
        start until (start + count)
    }

    // 「有哪几天」还没算出来时，先别急着说「没有节目单」——给数据源一点时间。
    var emptySettled by remember { mutableStateOf(false) }
    LaunchedEffect(source) {
        emptySettled = false
        if (source.days.isEmpty()) {
            delay(1200)
            emptySettled = true
        }
    }

    // 边算边显示：先给部分结果，扫完再补全；换天时把上一天的先摘掉。
    val openedAt = remember {
        System.currentTimeMillis().also { android.util.Log.i("LumaTonight", "panel open") }
    }
    var firstPaintLogged by remember { mutableStateOf(false) }
    var firstPartialLogged by remember { mutableStateOf(false) }
    LaunchedEffect(day) {
        // 首屏耗时打一行日志：节目导航「打开要等多久」以后用数据说话，别靠感觉。
        val loaded = day
        if (loaded != null && !firstPaintLogged) {
            firstPaintLogged = true
            android.util.Log.i(
                "LumaTonight",
                "panel first ${System.currentTimeMillis() - openedAt}ms rows=${loaded.all.size}",
            )
        }
    }
    LaunchedEffect(source, activeDate) {
        val date = activeDate
        if (date == null) {
            dayLoading = false
            return@LaunchedEffect
        }
        if (day?.date != date) day = null
        dayLoading = true
        source.dayStream(date)
            .flowOn(Dispatchers.Default)
            .collect { partial ->
                day = partial
                if (!firstPartialLogged) {
                    firstPartialLogged = true
                    android.util.Log.i(
                        "LumaTonight",
                        "first partial ${System.currentTimeMillis() - openedAt}ms rows=${partial.all.size}",
                    )
                }
            }
        dayLoading = false
    }

    val items = remember(day, followed, channel, selection) {
        railItems(day, followed, channel, (selection as? RailKey.Cat)?.cat)
    }
    // 默认落在「当前频道」：打开就是正在看的这个台今天一整天的节目单。
    LaunchedEffect(items, day) {
        if (day == null || items.isEmpty()) return@LaunchedEffect
        val current = selection
        if (current == null || items.none { it.key == current }) {
            selection = when {
                channel != null && items.any { it.key == RailKey.Current } -> RailKey.Current
                items.any { it.key == RailKey.Live } -> RailKey.Live
                else -> items.first().key
            }
        }
        railIndex = items.indexOfFirst { it.key == selection }.takeIf { it >= 0 } ?: 0
    }
    // 左侧跟着光标滚：只滚到看不见的时候，别每按一下就整列上移。
    LaunchedEffect(railIndex, inRail, items) {
        if (!inRail || items.isEmpty()) return@LaunchedEffect
        val target = railIndex.coerceIn(0, items.lastIndex)
        val visible = railState.layoutInfo.visibleItemsInfo
        val first = visible.firstOrNull()?.index ?: return@LaunchedEffect
        val last = visible.lastOrNull()?.index ?: return@LaunchedEffect
        when {
            target < first -> railState.animateScrollToItem(target)
            target > last -> railState.animateScrollToItem((target - visible.size + 1).coerceAtLeast(0))
        }
    }

    val rawEntries = remember(day, selection, followed, channel) {
        val d = day
        val sel = selection
        when {
            d == null || sel == null -> emptyList()
            sel == RailKey.Followed -> d.all.filter { it.channel.id in followed }
            sel == RailKey.Current ->
                channel?.let { c -> d.all.filter { it.channel.id == c.id } } ?: emptyList()

            sel == RailKey.Live -> d.entries(TonightCat.Live)
            else -> (sel as RailKey.Cat).let { d.entries(it.cat, it.sub) }
        }
    }
    // 已播完又看不了的，在分类 / 关注 / 此刻在播里都是噪音，直接不列；
    // 「当前频道节目单」例外：整天排期本身就是节目单，已播的也要在。
    val entries = remember(rawEntries, selection) {
        if (selection == RailKey.Current) rawEntries
        else rawEntries.filter { it.state != TonightState.Ended || it.replayable }
    }
    val liveSection = selection == RailKey.Live
    val ordered = remember(entries, liveSection) {
        if (liveSection) entries.sortedByDescending { it.program.startMs } else entries
    }
    val rows = remember(ordered, liveSection, day) {
        withNowMarker(
            ordered,
            now = now,
            markNow = !liveSection && day?.date == LocalDate.now(),
        )
    }
    val itemRows = remember(rows) { rows.indices.filter { rows[it] is TimelineRow.Item } }

    // 打开导航、以及左侧换分类 / 换天之后：光标和列表都落在「正在播」的那一档，
    // 没有正在播的再落第一条。等右侧真的排出行来再定位，别在骨架屏上空跳。
    var locateLive by remember { mutableStateOf(true) }
    LaunchedEffect(selection, activeDay, day?.date) { locateLive = true }
    LaunchedEffect(rows, locateLive) {
        if (!locateLive || itemRows.isEmpty()) return@LaunchedEffect
        val targetRow = rows
            .indexOfFirst { it is TimelineRow.Item && it.entry.state == TonightState.Live }
            .takeIf { it >= 0 } ?: itemRows.first()
        cursor = itemRows.indexOf(targetRow).coerceIn(0, itemRows.lastIndex)
        listState.scrollToItem(targetRow)
        locateLive = false
    }
    LaunchedEffect(rows) {
        cursor = cursor.coerceIn(0, itemRows.lastIndex.coerceAtLeast(0))
    }
    LaunchedEffect(rows, cursor) {
        val row = itemRows.getOrNull(cursor) ?: return@LaunchedEffect
        val info = listState.layoutInfo
        val visible = info.visibleItemsInfo.firstOrNull { it.index == row }
        val viewport = info.viewportEndOffset - info.viewportStartOffset
        when {
            visible == null -> listState.scrollToItem(row)
            visible.offset < info.viewportStartOffset -> listState.scrollToItem(row)
            visible.offset + visible.size > info.viewportEndOffset ->
                listState.scrollToItem(row, (viewport - visible.size).coerceAtLeast(0))
        }
    }
    LaunchedEffect(Unit) { delay(24); runCatching { focus.requestFocus() } }

    fun stepRail(delta: Int) {
        if (items.isEmpty()) return
        railIndex = (railIndex + delta).coerceIn(0, items.lastIndex)
        selection = items[railIndex].key
    }

    fun activate() {
        val entry = itemRows.getOrNull(cursor)?.let { rows[it] as? TimelineRow.Item }?.entry ?: return
        when {
            entry.state == TonightState.Live -> onPlayChannel(entry.channel)
            entry.state == TonightState.Upcoming ->
                if (entry.program.id in reminders) onCancelBooking(entry.channel, entry.program)
                else onBookProgram(entry.channel, entry.program)

            entry.replayable -> onCatchUp(entry.channel, entry.program)
            else -> Toast.makeText(context, "已播完 · 这个台不支持回看", Toast.LENGTH_SHORT).show()
        }
    }

    fun stepDay(delta: Int) {
        if (source.days.isEmpty()) return
        dayIndex = Math.floorMod(activeDay + delta, source.days.size)
    }

    val title = when (val sel = selection) {
        null -> ""
        RailKey.Followed -> "我的关注"
        RailKey.Current -> "节目单 · ${channel?.name.orEmpty()}"
        RailKey.Live -> "此刻在播"
        is RailKey.Cat -> buildString {
            append(sel.cat.label)
            sel.sub?.let { append(" · ").append(it) }
        }
    }

    Column(
        Modifier
            .width(620.dp)
            .fillMaxHeight()
            .background(palette.bg)
            .border(width = 1.dp, color = palette.line)
            .focusRequester(focus)
            .onPreviewKeyEvent { event ->
                val isOk = event.key == Key.DirectionCenter || event.key == Key.Enter
                // 单击在松手时执行，长按只收藏，两个动作不会同时发生。
                if (event.type == KeyEventType.KeyUp && isOk) {
                    if (!okHoldFired) {
                        when {
                            inDates -> inDates = false
                            inRail -> inRail = false
                            else -> activate()
                        }
                    }
                    okHoldFired = false
                    return@onPreviewKeyEvent true
                }
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                if (isOk) {
                    val repeat = event.nativeKeyEvent.repeatCount
                    val longFlag =
                        event.nativeKeyEvent.flags and android.view.KeyEvent.FLAG_LONG_PRESS != 0
                    if ((repeat >= 1 || longFlag) && !okHoldFired) {
                        okHoldFired = true
                        val entry = itemRows.getOrNull(cursor)?.let { rows[it] as? TimelineRow.Item }?.entry
                        if (entry != null && !inRail && !inDates) onToggleFollow(entry.channel)
                    }
                    return@onPreviewKeyEvent true
                }
                when (event.key) {
                    Key.DirectionUp -> {
                        when {
                            inDates -> inDates = false
                            inRail -> stepRail(-1)
                            cursor == 0 && itemRows.isNotEmpty() -> inDates = true
                            itemRows.isNotEmpty() -> cursor = (cursor - 1).coerceAtLeast(0)
                        }
                        true
                    }

                    Key.DirectionDown -> {
                        when {
                            inDates -> inDates = false
                            inRail -> stepRail(1)
                            itemRows.isNotEmpty() -> cursor = (cursor + 1).coerceAtMost(itemRows.lastIndex)
                        }
                        true
                    }

                    Key.DirectionLeft -> {
                        when {
                            // 日期条最左边再按 ← 就回左栏。
                            inDates -> if (activeDay == strip.firstOrNull()) inRail = true else stepDay(-1)
                            inRail -> stepRail(-1)
                            else -> {
                                inRail = true
                                railIndex = items.indexOfFirst { it.key == selection }
                                    .takeIf { it >= 0 } ?: 0
                            }
                        }
                        true
                    }

                    Key.DirectionRight -> {
                        when {
                            // 日期条上左右就是换天，选到哪天立刻切；列表里 → 只是把焦点挪过去。
                            inDates -> stepDay(1)
                            inRail -> inRail = false
                            else -> inDates = true
                        }
                        true
                    }

                    Key.Info -> {
                        stepDay(1)
                        true
                    }

                    Key.Menu, Key.Back -> {
                        onClose()
                        true
                    }

                    else -> false
                }
            }
            .focusable(),
    ) {
        // 顶栏：左边是「节目导航」，右边这一栏的标题、档数、日期并排在同一行。
        Row(
            Modifier
                .fillMaxWidth()
                .padding(start = 10.dp, end = 14.dp, top = 14.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.width(176.dp)) {
                Text(
                    "节目导航",
                    fontSize = (17.5 * fs).sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.text,
                )
            }
            Spacer(Modifier.width(10.dp))
            Text(
                title,
                fontSize = (13.5 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (dayLoading) {
                Spacer(Modifier.width(6.dp))
                PulsingDot(palette)
            }
            Spacer(Modifier.width(7.dp))
            Text(
                if (day == null) "读取中" else "${entries.size} 档",
                fontSize = (9.5 * fs).sp,
                color = palette.text3,
                fontFamily = FontFamily.Monospace,
            )
            Spacer(Modifier.width(8.dp))
            Text(
                day?.date?.let { dayLabel(it, LocalDate.now()) }.orEmpty(),
                fontSize = (10 * fs).sp,
                color = palette.accent,
            )
        }

        Row(
            Modifier
                .fillMaxWidth()
                .weight(1f)
                .padding(end = 12.dp, bottom = 6.dp),
        ) {
            // 左栏：关注 → 当前频道 → 此刻在播 → 分类（二级只展开选中的那一类）
            LazyColumn(
                state = railState,
                modifier = Modifier
                    .width(176.dp)
                    .fillMaxHeight(),
                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 0.dp),
                verticalArrangement = Arrangement.spacedBy(1.dp),
            ) {
                items(items.size) { index ->
                    val item = items[index]
                    RailRow(
                        item = item,
                        selected = item.key == selection,
                        focused = item.key == selection && inRail,
                        fs = fs,
                    )
                }
                // 数据还没到时，左栏也铺几条占位，别让这一整列空着。
                if (items.isEmpty()) {
                    items(7) { index -> RailSkeletonRow(palette, index) }
                }
            }

            Spacer(Modifier.width(10.dp))

            Column(Modifier.weight(1f).fillMaxHeight()) {
                if (source.days.isNotEmpty()) {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(bottom = 8.dp),
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        strip.forEach { index ->
                            val item = source.days[index]
                            val on = index == activeDay
                            Column(
                                Modifier
                                    .weight(1f)
                                    .height(34.dp)
                                    .background(
                                        when {
                                            on -> palette.surface3
                                            inDates -> palette.surface2
                                            else -> palette.surface2.copy(alpha = 0.6f)
                                        },
                                        RoundedCornerShape(7.dp),
                                    )
                                    .border(
                                        width = if (on) 1.dp else 0.dp,
                                        color = if (on) palette.accent else Color.Transparent,
                                        shape = RoundedCornerShape(7.dp),
                                    )
                                    .clickable { dayIndex = index },
                                verticalArrangement = Arrangement.Center,
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                Text(
                                    dayLabel(item, LocalDate.now()),
                                    fontSize = (8.5 * fs).sp,
                                    color = if (on) palette.accent else palette.text3,
                                    fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                                    maxLines = 1,
                                )
                                Text(
                                    String.format(Locale.CHINA, "%02d/%02d", item.monthValue, item.dayOfMonth),
                                    fontSize = (9.5 * fs).sp,
                                    color = if (on) palette.text else palette.text2,
                                    fontFamily = FontFamily.Monospace,
                                    maxLines = 1,
                                )
                            }
                        }
                    }
                }

                when {
                    // 节目单还没到（或这一天还在算）：走骨架，别显示成「没有节目单」。
                    day == null -> if (dayLoading || loading || (source.days.isEmpty() && !emptySettled)) {
                        LoadingPane(
                            palette = palette,
                            fs = fs,
                            received = 0,
                            waiting = loading || dayLoading,
                        )
                    } else {
                        EmptyPane(palette, fs, hasDays = source.days.isNotEmpty())
                    }

                    entries.isEmpty() && dayLoading -> LoadingPane(
                        palette = palette,
                        fs = fs,
                        received = day?.all?.size ?: 0,
                        waiting = loading || dayLoading,
                    )

                    entries.isEmpty() -> EmptyPane(palette, fs, hasDays = source.days.isNotEmpty())

                    else -> LazyColumn(
                        state = listState,
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(bottom = 4.dp),
                    ) {
                        items(rows.size) { index ->
                            when (val row = rows[index]) {
                                is TimelineRow.NowLine -> NowLine(row.at, fs)
                                is TimelineRow.Item -> {
                                    val rowCursor = itemRows.indexOf(index)
                                    TimeRow(
                                        entry = row.entry,
                                        number = numberLabel(row.entry.channel),
                                        focused = !inRail && !inDates && rowCursor == cursor,
                                        followed = row.entry.channel.id in followed,
                                        reminded = row.entry.program.id in reminders,
                                        now = now,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }

        Text(
            "← 分类 · → 日期条 · ↑↓ 选节目 · OK 播放/预约/回看 · 长按 OK 关注",
            fontSize = (9.5 * fs).sp,
            color = palette.text3,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 9.dp),
        )
    }
}

// ---- 左栏 ----

/// 左栏的一项：类目（一级 / 二级）、我的关注、当前频道、此刻在播。
private sealed interface RailKey {
    data object Followed : RailKey
    data object Current : RailKey
    data object Live : RailKey
    data class Cat(val cat: TonightCat, val sub: String?) : RailKey
}

private data class RailItem(
    val key: RailKey,
    val label: String,
    val count: Int,
    val badge: String,
    val tint: Color,
    val sub: Boolean = false,
    val logo: TVChannelInfo? = null,
)

private fun railItems(
    day: TonightDay?,
    followed: Set<String>,
    channel: TVChannelInfo?,
    expanded: TonightCat?,
): List<RailItem> {
    if (day == null) return emptyList()
    val result = ArrayList<RailItem>(18)
    // 我的关注放最上面。
    val followedCount = if (followed.isEmpty()) 0 else day.all.count { it.channel.id in followed }
    if (followedCount > 0) {
        result += RailItem(RailKey.Followed, "我的关注", followedCount, "★", Color(0xFFE0A24C))
    }
    // 当前频道：这台当天的整份节目单，台标用电视台 logo。
    channel?.let { info ->
        val count = day.all.count { it.channel.id == info.id }
        if (count > 0) {
            result += RailItem(RailKey.Current, info.name, count, "", Color(0xFF6FA8E8), logo = info)
        }
    }
    val live = if (day.date == LocalDate.now()) day.count(TonightCat.Live) else 0
    if (live > 0) {
        result += RailItem(RailKey.Live, "此刻在播", live, "▶", Color(0xFF58C49A))
    }
    CAT_ORDER.forEach { cat ->
        val total = day.count(cat)
        if (total <= 0) return@forEach
        result += RailItem(
            RailKey.Cat(cat, null),
            cat.label,
            total,
            BADGE[cat] ?: "·",
            TINT[cat] ?: Color(0xFF7C8794),
        )
        // 二级只展开当前选中的那一类：全部摊开会有二十多行，滚起来找不到东西。
        if (cat == expanded) {
            day.subs(cat).forEach { (sub, count) ->
                result += RailItem(
                    RailKey.Cat(cat, sub),
                    sub,
                    count,
                    "",
                    TINT[cat] ?: Color(0xFF7C8794),
                    sub = true,
                )
            }
        }
    }
    return result
}

/// 分类顺序：「其他」不展示——里面全是认不出类型的节目，占地方又点不出有用的东西。
private val CAT_ORDER = listOf(
    TonightCat.Sports, TonightCat.Drama, TonightCat.Movie, TonightCat.Variety,
    TonightCat.Doc, TonightCat.News, TonightCat.Kids,
)

private val BADGE = mapOf(
    TonightCat.Sports to "赛",
    TonightCat.Drama to "剧",
    TonightCat.Movie to "影",
    TonightCat.Variety to "综",
    TonightCat.Doc to "纪",
    TonightCat.News to "闻",
    TonightCat.Kids to "少",
)

private val TINT = mapOf(
    TonightCat.Sports to Color(0xFF5FB98A),
    TonightCat.Drama to Color(0xFF6FA8E8),
    TonightCat.Movie to Color(0xFF9B8BE8),
    TonightCat.Variety to Color(0xFFE8A45F),
    TonightCat.Doc to Color(0xFF5FC0C8),
    TonightCat.News to Color(0xFF7C93B8),
    TonightCat.Kids to Color(0xFFE88FA8),
)

private fun Color.darken(amount: Float): Color =
    Color(red * (1f - amount), green * (1f - amount), blue * (1f - amount), alpha)

@Composable
private fun RailSkeletonRow(palette: TvPalette, index: Int) {
    Row(
        Modifier
            .fillMaxWidth()
            .height(34.dp)
            .padding(start = 7.dp, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(20.dp)
                .background(palette.surface2, RoundedCornerShape(6.dp)),
        )
        Spacer(Modifier.width(7.dp))
        Box(
            Modifier
                .width((54 + index * 9 % 34).dp)
                .height(8.dp)
                .background(palette.surface2, RoundedCornerShape(3.dp)),
        )
    }
}

@Composable
private fun RailRow(item: RailItem, selected: Boolean, focused: Boolean, fs: Float) {
    val palette = LocalTvPalette.current
    val isSub = item.sub
    Row(
        Modifier
            .fillMaxWidth()
            .height(if (isSub) 26.dp else 34.dp)
            .background(
                when {
                    focused -> palette.surface3
                    selected -> palette.surface2
                    else -> Color.Transparent
                },
                RoundedCornerShape(9.dp),
            )
            .border(
                width = if (focused) 1.dp else 0.dp,
                color = if (focused) palette.accent else Color.Transparent,
                shape = RoundedCornerShape(9.dp),
            )
            .padding(start = if (isSub) 30.dp else 7.dp, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        when {
            item.logo != null -> {
                ChannelLogo(url = item.logo.logoURL, name = item.logo.name, size = 20.dp, corner = 6.dp)
                Spacer(Modifier.width(7.dp))
            }

            isSub -> {
                Box(
                    Modifier
                        .width(2.dp)
                        .height(13.dp)
                        .background(
                            if (selected) palette.accent else palette.lineStrong,
                            RoundedCornerShape(1.dp),
                        ),
                )
                Spacer(Modifier.width(7.dp))
            }

            else -> {
                val badgeInk = when {
                    selected -> Color(0xFF10161A)
                    palette.dark -> item.tint
                    else -> item.tint.darken(0.28f)
                }
                Box(
                    Modifier
                        .size(20.dp)
                        .background(
                            if (selected) item.tint
                            else item.tint.copy(alpha = if (palette.dark) 0.22f else 0.16f),
                            RoundedCornerShape(6.dp),
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        item.badge,
                        fontSize = (10 * fs).sp,
                        color = badgeInk,
                        fontWeight = FontWeight.Bold,
                    )
                }
                Spacer(Modifier.width(7.dp))
            }
        }
        Text(
            item.label,
            fontSize = ((if (isSub) 10.5f else 12f) * fs).sp,
            fontWeight = if (selected && !isSub) FontWeight.SemiBold else FontWeight.Normal,
            color = if (selected) palette.text else palette.text2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Text(
            item.count.toString(),
            fontSize = (9 * fs).sp,
            color = if (selected) palette.accent else palette.text3,
            fontFamily = FontFamily.Monospace,
        )
    }
}

// ---- 右侧时间轴 ----

private sealed interface TimelineRow {
    data class NowLine(val at: Long) : TimelineRow
    data class Item(val entry: TonightEntry) : TimelineRow
}

/// 今天这一屏在「此刻正在播」的第一条前面插一条红线，告诉用户现在走到哪了。
private fun withNowMarker(entries: List<TonightEntry>, now: Long, markNow: Boolean): List<TimelineRow> {
    if (entries.isEmpty()) return emptyList()
    val firstLive = if (markNow) entries.indexOfFirst { it.state == TonightState.Live } else -1
    return buildList {
        entries.forEachIndexed { index, entry ->
            if (index == firstLive) add(TimelineRow.NowLine(now))
            add(TimelineRow.Item(entry))
        }
    }
}

@Composable
private fun NowLine(now: Long, fs: Float) {
    val palette = LocalTvPalette.current
    val fmt = remember { SimpleDateFormat("HH:mm", Locale.CHINA) }
    Row(
        Modifier
            .fillMaxWidth()
            .height(18.dp)
            .padding(start = 6.dp, end = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            "现在 ${fmt.format(Date(now))}",
            fontSize = (9 * fs).sp,
            color = palette.accent,
            fontFamily = FontFamily.Monospace,
        )
        Spacer(Modifier.width(8.dp))
        Box(
            Modifier
                .weight(1f)
                .height(1.dp)
                .background(palette.accent.copy(alpha = 0.55f)),
        )
        Spacer(Modifier.width(6.dp))
        Box(Modifier.size(5.dp).background(palette.accent, CircleShape))
    }
}

@Composable
private fun TimeRow(
    entry: TonightEntry,
    number: String,
    focused: Boolean,
    followed: Boolean,
    reminded: Boolean,
    now: Long,
) {
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    val p = entry.program
    val timeFmt = remember { SimpleDateFormat("HH:mm", Locale.CHINA) }
    val live = entry.state == TonightState.Live
    val progress = if (live && p.endMs > p.startMs) {
        ((now - p.startMs).toFloat() / (p.endMs - p.startMs)).coerceIn(0f, 1f)
    } else {
        0f
    }
    val elapsed = if (live) ((now - p.startMs) / 60_000L).coerceAtLeast(0L) else 0L

    Column(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 2.dp)
            .background(
                when {
                    focused -> palette.surface3
                    else -> Color.Transparent
                },
                RoundedCornerShape(7.dp),
            )
            .border(
                width = if (focused) 1.dp else 0.dp,
                color = if (focused) palette.accent else Color.Transparent,
                shape = RoundedCornerShape(7.dp),
            ),
    ) {
        Row(
            Modifier
                .fillMaxWidth()
                .height(40.dp)
                .padding(start = 5.dp, end = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            // 拟物时间轴：竖脊 + 每档一个节点，直播中的节点高亮。
            Box(Modifier.width(13.dp).fillMaxHeight()) {
                Box(
                    Modifier
                        .align(Alignment.Center)
                        .width(1.dp)
                        .fillMaxHeight()
                        .background(if (live) palette.accent.copy(alpha = 0.4f) else palette.line),
                )
                Box(
                    Modifier
                        .align(Alignment.Center)
                        .size(if (live) 6.dp else 4.dp)
                        .background(if (live) palette.accent else palette.lineStrong, CircleShape),
                )
            }
            Text(
                timeFmt.format(Date(p.startMs)),
                fontSize = (10 * fs).sp,
                color = if (live) palette.accent else palette.text3,
                fontFamily = FontFamily.Monospace,
                modifier = Modifier.width(40.dp),
            )
            Text(
                number,
                fontSize = (9 * fs).sp,
                color = palette.text2,
                fontFamily = FontFamily.Monospace,
                maxLines = 1,
                modifier = Modifier.width(24.dp),
            )
            Text(
                entry.channel.name,
                fontSize = (9.5 * fs).sp,
                color = palette.text2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.width(74.dp),
            )
            Spacer(Modifier.width(6.dp))
            Text(
                p.title,
                fontSize = (11.5 * fs).sp,
                fontWeight = if (live) FontWeight.SemiBold else FontWeight.Medium,
                color = if (entry.state == TonightState.Ended) palette.text2 else palette.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (followed) {
                Spacer(Modifier.width(5.dp))
                Text(
                    "★",
                    fontSize = (9 * fs).sp,
                    color = if (palette.dark) Color(0xFFF0B25A) else Color(0xFFC2841F),
                )
            }
            if (live) {
                Spacer(Modifier.width(6.dp))
                Text(
                    "${elapsed}′",
                    fontSize = (9 * fs).sp,
                    color = palette.text3,
                    fontFamily = FontFamily.Monospace,
                )
            }
            Spacer(Modifier.width(6.dp))
            val (badge, color) = when {
                live -> "直播中" to palette.accent
                entry.state == TonightState.Upcoming ->
                    (if (reminded) "已预约" else "预约") to palette.accent

                entry.replayable -> "回看" to palette.accent
                else -> "已播" to palette.text3
            }
            Text(
                badge,
                fontSize = (8.5 * fs).sp,
                color = color,
                modifier = Modifier
                    .background(palette.surface2, RoundedCornerShape(5.dp))
                    .padding(horizontal = 5.dp, vertical = 2.dp),
            )
        }
        // 分隔线就是直播进度：正在播的这一档，线会一点点往前走。
        Box(Modifier.fillMaxWidth().height(if (live && progress > 0f) 2.dp else 1.dp)) {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(palette.line.copy(alpha = 0.7f)),
            )
            if (live && progress > 0f) {
                Box(
                    Modifier
                        .fillMaxWidth(progress)
                        .fillMaxHeight()
                        .background(palette.accent, RoundedCornerShape(1.dp)),
                )
            }
        }
    }
}

// ---- 加载 / 空态 ----

@Composable
private fun PulsingDot(palette: TvPalette) {
    val transition = rememberInfiniteTransition(label = "pulse")
    val alpha by transition.animateFloat(
        initialValue = 0.25f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(700, easing = LinearEasing), RepeatMode.Reverse),
        label = "alpha",
    )
    Box(Modifier.size(5.dp).background(palette.accent.copy(alpha = alpha), CircleShape))
}

/// 加载态：几条会呼吸的骨架 + 一句好话，别让人对着空白。
@Composable
private fun LoadingPane(
    palette: TvPalette,
    fs: Float,
    received: Int,
    waiting: Boolean,
) {
    val transition = rememberInfiniteTransition(label = "skeleton")
    val alpha by transition.animateFloat(
        initialValue = 0.22f,
        targetValue = 0.6f,
        animationSpec = infiniteRepeatable(tween(900, easing = LinearEasing), RepeatMode.Reverse),
        label = "alpha",
    )
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                if (received > 0) "正在排节目单 · 已收到 $received 档" else "正在获取节目单 · 首次要下载，稍等",
                fontSize = (10.5 * fs).sp,
                color = palette.text2,
            )
            Spacer(Modifier.weight(1f))
            if (!waiting) {
                Text("马上就好", fontSize = (9.5 * fs).sp, color = palette.text3)
            }
        }
        repeat(7) { index ->
            Row(
                Modifier
                    .fillMaxWidth()
                    .height(40.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    Modifier
                        .width(34.dp)
                        .height(8.dp)
                        .clip(RoundedCornerShape(3.dp))
                        .background(palette.surface3.copy(alpha = alpha)),
                )
                Spacer(Modifier.width(10.dp))
                Box(
                    Modifier
                        .size(14.dp)
                        .clip(CircleShape)
                        .background(palette.surface3.copy(alpha = alpha * 0.8f)),
                )
                Spacer(Modifier.width(8.dp))
                Box(
                    Modifier
                        .width((66 + index * 8 % 40).dp)
                        .height(8.dp)
                        .clip(RoundedCornerShape(3.dp))
                        .background(palette.surface3.copy(alpha = alpha * 0.9f)),
                )
                Spacer(Modifier.width(10.dp))
                Box(
                    Modifier
                        .weight(1f)
                        .height(8.dp)
                        .clip(RoundedCornerShape(3.dp))
                        .background(palette.surface3.copy(alpha = alpha)),
                )
            }
        }
    }
}

@Composable
private fun EmptyPane(palette: TvPalette, fs: Float, hasDays: Boolean) {
    Column(
        Modifier
            .fillMaxSize()
            .padding(horizontal = 12.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            if (hasDays) "这一天这个分类没有排期" else "还没有节目单 · 按返回看直播",
            fontSize = (11.5 * fs).sp,
            color = palette.text2,
        )
        Text(
            "→ 日期条 · 返回关闭",
            fontSize = (9.5 * fs).sp,
            color = palette.text3,
            modifier = Modifier.padding(top = 5.dp),
        )
    }
}

private fun dayLabel(date: LocalDate?, today: LocalDate): String {
    if (date == null) return ""
    val delta = date.toEpochDay() - today.toEpochDay()
    return when (delta) {
        -2L -> "前天"
        -1L -> "昨天"
        0L -> "今天"
        1L -> "明天"
        2L -> "后天"
        else -> when (date.dayOfWeek.value) {
            1 -> "周一"
            2 -> "周二"
            3 -> "周三"
            4 -> "周四"
            5 -> "周五"
            6 -> "周六"
            else -> "周日"
        }
    }
}