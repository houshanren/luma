package ai.luma.android.tv

import ai.luma.android.tv.cinema.CinemaBlock
import ai.luma.android.tv.cinema.CinemaCard
import ai.luma.android.tv.cinema.CinemaCardShape
import ai.luma.android.tv.cinema.CinemaChannel
import ai.luma.android.tv.cinema.CinemaChart
import ai.luma.android.tv.cinema.CinemaChartItem
import ai.luma.android.tv.cinema.CinemaLayout
import ai.luma.android.tv.cinema.SpotlightStyle
import ai.luma.android.tv.cinema.TvChartImage
import ai.luma.android.tv.cinema.visibleCount
import ai.luma.android.tv.settings.meClickable
import ai.luma.android.tv.theme.LocalTvPalette
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Locale

/// 杂志页的光标与滚动位置。
///
/// 详情页是全屏替换内容区，`CinemaMosaicScreen` 会整段卸载；光标只记在它内部的话，
/// 返回时就会回到第一块第一张。放在上层（由 `TvCinemaShelf` 按栏目持有），
/// 详情页开着时这些状态依然活着，返回后落回打开它的那个位置。
internal class CinemaMosaicCursor {
    /// 行（块序号）/ 列（块内序号）/ 周历第几天。用 Compose 状态包着，`by` 委托后改动即触发重绘。
    val rowState = mutableIntStateOf(0)
    val colState = mutableIntStateOf(0)
    val dayState = mutableIntStateOf(0)
    /// 主推位轮换序号：也一起留着，返回时按 OK 打开的仍是眼前那张。
    val turnState = mutableIntStateOf(0)
    val listState = LazyListState()
    /// 每块自己的横向 / 块内滚动位置，key 是 `CinemaBlock.key`。
    val rowStates = mutableMapOf<String, LazyListState>()
}

/// 方向键连按 / 长按加速：同一个方向在 320ms 内再按一次，步长 +1（最多 5 步），
/// 停手 320ms 后回到 1。遥控器单次点按的手感不变，按住不放能几秒内回到顶部 tab。
/// 每个方向各用一份，避免「刚按完右再按上」把上也算成连按。
internal class CinemaKeyRepeat {
    private var lastAt = 0L
    private var step = 1

    fun step(now: Long = android.os.SystemClock.uptimeMillis()): Int {
        step = if (now - lastAt > WINDOW_MS) 1 else (step + 1).coerceAtMost(MAX_STEP)
        lastAt = now
        return step
    }

    private companion object {
        const val WINDOW_MS = 320L
        const val MAX_STEP = 5
    }
}

/// 影院「杂志页」：一条纵向列表里混排大图主推、竖版精选条、榜单行、海报墙、
/// 竖排信息流与七列周历。每类栏目用不同板块组合，翻起来不像同一张表。
///
/// 焦点仍由手写游标（行号 = 板块序号，列号 = 板块内序号）管理，
/// 不走 Compose 的焦点搜索：Z9X 的遥控器在嵌套 LazyRow 里经常丢方向键。
@Composable
internal fun CinemaMosaicScreen(
    channel: CinemaChannel,
    blocks: List<CinemaBlock>,
    watched: Map<String, Float>,
    /// 光标与滚动位置由上层持有：详情页返回后按原位复原。
    cursor: CinemaMosaicCursor,
    focus: FocusRequester,
    onOpen: (CinemaCard) -> Unit,
    /// 焦点停留预热：光标在某张卡上停住时提前抓详情，进详情页直接命中缓存。
    onPreview: (CinemaCard) -> Unit = {},
    onOpenChartItem: (CinemaChartItem) -> Unit,
    /// 榜单行尾「查看全部」：打开整页榜单（完整条目，可返回）。
    onSeeAllChart: (CinemaChart) -> Unit = {},
    onSeeAll: (CinemaBlock.Rail) -> Unit,
    onUpToTabs: () -> Unit,
) {
    // 光标（行 / 列 / 周历第几天）与滚动位置都由上层按栏目各记一份：
    // 以前记在页面内部，切到 D 时还停在 C 的第 4 行，
    // 而且详情页一打开内容区整段卸载，返回后光标会掉回第一张。
    var rowIndex by cursor.rowState
    var colIndex by cursor.colState
    /// 周历的「第几天」：列号只记当天的第几部，天单独记，左右换天才不会丢位置。
    var dayIndex by cursor.dayState
    var hasFocus by remember { mutableStateOf(false) }
    val listState = cursor.listState
    val rowStates = cursor.rowStates
    val scope = rememberCoroutineScope()
    // 连按 / 长按加速：四个方向各一份，单点按仍是 1 格。
    val repeatUp = remember { CinemaKeyRepeat() }
    val repeatDown = remember { CinemaKeyRepeat() }
    val repeatLeft = remember { CinemaKeyRepeat() }
    val repeatRight = remember { CinemaKeyRepeat() }
    // 切栏目时焦点若还在内容区：交回顶栏对应 tab，只有用户按 OK 才再进新栏目。
    LaunchedEffect(channel) { if (hasFocus) onUpToTabs() }

    /// 主推位的轮换序号：必须放在页面层。
    /// 以前 turn 藏在 SpotlightBlock 里，轮换后按 OK 打开的可能不是眼前那一张。
    var spotTurn by cursor.turnState
    val spotlightIndex = blocks.indexOfFirst { it is CinemaBlock.Spotlight }
    LaunchedEffect(spotlightIndex, rowIndex, hasFocus, blocks) {
        val block = blocks.getOrNull(spotlightIndex) as? CinemaBlock.Spotlight ?: return@LaunchedEffect
        val inside = hasFocus && rowIndex == spotlightIndex
        if (inside || block.cards.size <= block.style.visibleCount()) return@LaunchedEffect
        while (true) {
            delay(10_000)
            spotTurn += 1
        }
    }

    /// 轮换后的顺序：前 N 张是屏上能点到的，其余是队列。
    fun spotlightCards(block: CinemaBlock.Spotlight): List<CinemaCard> {
        val visible = block.style.visibleCount()
        if (block.cards.size <= visible) return block.cards
        val offset = spotTurn % block.cards.size
        return block.cards.drop(offset) + block.cards.take(offset)
    }

    fun count(index: Int): Int = blocks.getOrNull(index)?.itemCount ?: 0

    fun stateOf(index: Int): LazyListState? =
        blocks.getOrNull(index)?.let { rowStates.getOrPut(it.key) { LazyListState() } }

    LaunchedEffect(blocks.size) {
        rowIndex = rowIndex.coerceIn(0, (blocks.size - 1).coerceAtLeast(0))
        colIndex = colIndex.coerceAtMost((count(rowIndex) - 1).coerceAtLeast(0))
    }

    /// 进入一个新板块时的落点：海报墙保持同一列（手感连续），其余从头开始。
    fun landOn(index: Int) {
        colIndex = when (val block = blocks.getOrNull(index)) {
            is CinemaBlock.Grid -> colIndex.coerceIn(0, (block.columns - 1).coerceAtLeast(0))
                    .coerceAtMost((block.itemCount - 1).coerceAtLeast(0))
            is CinemaBlock.Stack, is CinemaBlock.Week -> 0
            // 灯箱中间那张才是主角：进来先落在中间（不够三张时落第一张）。
            is CinemaBlock.Spotlight ->
                if (block.style == SpotlightStyle.Marquee && block.cards.size >= 3) 1 else 0
            else -> colIndex.coerceIn(0, (count(index) - 1).coerceAtLeast(0))
        }
        if (blocks.getOrNull(index) is CinemaBlock.Week) colIndex = 0
    }

    fun moveRow(delta: Int) {
        val block = blocks.getOrNull(rowIndex) ?: return
        // 块内纵向移动：海报墙按列数跳，信息流与周历按 1 跳，
        // 主推位右侧的竖排候选也按 1 跳（否则第二、第三条只能左右键横着挪，遥控器上很难走到）。
        val inBlock = when (block) {
            is CinemaBlock.Grid -> colIndex + delta * block.columns
            is CinemaBlock.Stack -> colIndex + delta
            is CinemaBlock.Week -> colIndex + delta
            is CinemaBlock.Spotlight -> spotlightColumnStep(block, colIndex, delta)
            else -> -1
        }
        val inCount = when (block) {
            is CinemaBlock.Week -> block.days.getOrNull(dayIndex)?.cards?.size ?: 0
            else -> block.itemCount
        }
        if (inBlock >= 0 && inBlock in 0 until inCount) {
            colIndex = inBlock
            scope.launch { runCatching { stateOf(rowIndex)?.animateScrollToItem(colIndex) } }
            return
        }
        if (delta < 0 && rowIndex == 0) {
            onUpToTabs()
            return
        }
        val next = (rowIndex + delta).coerceIn(0, (blocks.size - 1).coerceAtLeast(0))
        if (next == rowIndex) return
        rowIndex = next
        landOn(next)
        scope.launch { listState.animateScrollToItem(next) }
    }

    fun moveCol(delta: Int) {
        val block = blocks.getOrNull(rowIndex) ?: return
        if (block is CinemaBlock.Week) {
            dayIndex = (dayIndex + delta).coerceIn(0, block.days.lastIndex.coerceAtLeast(0))
            colIndex = colIndex.coerceAtMost((block.days.getOrNull(dayIndex)?.cards?.size ?: 1) - 1)
            return
        }
        val total = count(rowIndex)
        if (total <= 0) return
        colIndex = (colIndex + delta).coerceIn(0, total - 1)
        scope.launch { runCatching { stateOf(rowIndex)?.animateScrollToItem(colIndex) } }
    }

    fun openCurrent() {
        when (val block = blocks.getOrNull(rowIndex) ?: return) {
            is CinemaBlock.Spotlight -> spotlightCards(block).getOrNull(colIndex)?.let(onOpen)
            is CinemaBlock.Pitch -> block.cards.getOrNull(colIndex)?.let(onOpen)
            is CinemaBlock.Rank -> {
                // 行尾那颗「查看全部」：列号越过展示条目就进整页榜单。
                if (colIndex >= block.chart.items.size) onSeeAllChart(block.chart)
                else block.chart.items.getOrNull(colIndex)?.let(onOpenChartItem)
            }
            is CinemaBlock.Grid -> {
                if (colIndex >= block.cards.size) onSeeAll(
                    CinemaBlock.Rail(block.title, block.subtitle, block.cards),
                ) else block.cards.getOrNull(colIndex)?.let(onOpen)
            }
            is CinemaBlock.Stack -> block.cards.getOrNull(colIndex)?.let(onOpen)
            is CinemaBlock.Week -> block.days.getOrNull(dayIndex)?.cards?.getOrNull(colIndex)?.let(onOpen)
            is CinemaBlock.Rail -> {
                // 行尾那张卡是「查看全部」：列号越过片单长度就交给它。
                if (colIndex >= block.cards.size) onSeeAll(block)
                else block.cards.getOrNull(colIndex)?.let(onOpen)
            }
        }
    }

    /// 光标当前压着的那张卡：预热只用它，榜单条目不参与。
    fun cardUnderCursor(): CinemaCard? = when (val block = blocks.getOrNull(rowIndex)) {
        is CinemaBlock.Spotlight -> spotlightCards(block).getOrNull(colIndex)
        is CinemaBlock.Pitch -> block.cards.getOrNull(colIndex)
        is CinemaBlock.Grid -> block.cards.getOrNull(colIndex)
        is CinemaBlock.Stack -> block.cards.getOrNull(colIndex)
        is CinemaBlock.Week -> block.days.getOrNull(dayIndex)?.cards?.getOrNull(colIndex)
        is CinemaBlock.Rail -> block.cards.getOrNull(colIndex)
        is CinemaBlock.Rank, null -> null
    }

    // 停住 300ms 才预热：遥控器快速扫过时不发请求，真正停下才提前抓。
    val previewCard = cardUnderCursor()
    LaunchedEffect(previewCard?.key, hasFocus) {
        val card = previewCard ?: return@LaunchedEffect
        if (!hasFocus) return@LaunchedEffect
        delay(300)
        onPreview(card)
    }

    Column(
        Modifier
            .fillMaxSize()
            .onFocusChanged { hasFocus = it.isFocused }
            .focusRequester(focus)
            .focusable()
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionUp -> { moveRow(-repeatUp.step()); true }
                    Key.DirectionDown -> { moveRow(repeatDown.step()); true }
                    Key.DirectionLeft -> { moveCol(-repeatLeft.step()); true }
                    Key.DirectionRight -> { moveCol(repeatRight.step()); true }
                    Key.DirectionCenter, Key.Enter -> { openCurrent(); true }
                    Key.Back -> { onUpToTabs(); true }
                    else -> false
                }
            },
    ) {
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(top = 8.dp, bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            itemsIndexed(blocks) { index, block ->
                val active = hasFocus && rowIndex == index
                val selected = if (active) colIndex else -1
                when (block) {
                    is CinemaBlock.Spotlight -> SpotlightBlock(
                        block = block,
                        cards = spotlightCards(block),
                        selectedCol = selected,
                        onOpen = onOpen,
                    )
                    is CinemaBlock.Pitch -> PitchRow(
                        cards = block.cards,
                        state = stateOf(index),
                        selectedCol = selected,
                        watched = watched,
                        onOpen = onOpen,
                    )
                    is CinemaBlock.Rank -> RankRow(
                        chart = block.chart,
                        state = stateOf(index),
                        selectedCol = selected,
                        onOpen = onOpenChartItem,
                        total = block.total,
                        onSeeAll = { onSeeAllChart(block.chart) },
                    )
                    is CinemaBlock.Rail -> MosaicRailRow(
                        block = block,
                        state = stateOf(index),
                        selectedCol = selected,
                        watched = watched,
                        onOpen = onOpen,
                        onSeeAll = { onSeeAll(block) },
                    )
                    is CinemaBlock.Grid -> GridBlock(
                        block = block,
                        selectedCol = selected,
                        watched = watched,
                        onOpen = onOpen,
                        onSeeAll = { onSeeAll(CinemaBlock.Rail(block.title, block.subtitle, block.cards)) },
                    )
                    is CinemaBlock.Stack -> StackBlock(
                        block = block,
                        selectedCol = selected,
                        onOpen = onOpen,
                    )
                    is CinemaBlock.Week -> WeekBlock(
                        block = block,
                        dayIndex = dayIndex,
                        itemIndex = colIndex,
                        hasFocus = active,
                        onOpen = onOpen,
                    )
                }
            }
        }
    }
}

// MARK: 骨架与扫光

/// `Picks` / `Duo` 的主推位右边是竖排候选列（3 条）：上下键要沿这一列走。
/// 以前这里一律当「换块」，光标从第一条候选一按就跳到下一块，第二、第三条几乎走不到。
/// 返回目标列号；-1 表示这一列到头了，交给外层的换块逻辑。
private fun spotlightColumnStep(block: CinemaBlock.Spotlight, col: Int, delta: Int): Int {
    if (block.style != SpotlightStyle.Picks && block.style != SpotlightStyle.Duo) return -1
    val last = block.itemCount - 1
    if (last < 1 || col <= 0) return -1
    val next = col + delta
    return when {
        next < 1 -> 0       // 候选第一条再往上：回到大图
        next > last -> -1   // 走到底：换到下一块
        else -> next
    }
}

/// 一屏骨架共用的一条时钟：亮度呼吸 + 横向扫光。
/// 所有占位块读同一组值，看起来像一整块版式正在加载，而不是几十个灰块各自闪。
internal data class CinemaShimmer(val alpha: Float, val sweep: Float)

@Composable
internal fun cinemaShimmer(): CinemaShimmer {
    val transition = rememberInfiniteTransition(label = "cinema-skeleton")
    val alpha by transition.animateFloat(
        initialValue = 0.26f,
        targetValue = 0.44f,
        animationSpec = infiniteRepeatable(tween(900, easing = LinearEasing), RepeatMode.Reverse),
        label = "cinema-skeleton-alpha",
    )
    val sweep by transition.animateFloat(
        initialValue = -1f,
        targetValue = 2f,
        animationSpec = infiniteRepeatable(tween(2200, easing = LinearEasing), RepeatMode.Restart),
        label = "cinema-skeleton-sweep",
    )
    return CinemaShimmer(alpha, sweep)
}

/// 影院骨架的基本块：底色 + 扫光。栏目页骨架与杂志页尾部补充共用同一实现，
/// 保证亮度、圆角、扫光速度完全一致，数据回来替换时看不出接缝。
@Composable
internal fun CinemaSkeletonBlock(
    modifier: Modifier,
    shimmer: CinemaShimmer,
    shape: Shape = RoundedCornerShape(10.dp),
) {
    val palette = LocalTvPalette.current
    Box(
        modifier
            .clip(shape)
            .background(palette.surface.copy(alpha = shimmer.alpha))
            .drawBehind {
                val band = size.width * 0.7f
                if (band <= 0f) return@drawBehind
                val x = shimmer.sweep * (size.width + band * 2f) - band
                drawRect(
                    brush = Brush.linearGradient(
                        colors = listOf(Color.Transparent, Color.White.copy(alpha = 0.10f), Color.Transparent),
                        start = Offset(x, 0f),
                        end = Offset(x + band, size.height),
                    ),
                )
            },
    )
}

// MARK: 主推位

/// 主推位：按栏目换版式，一屏放 4–5 部。
///
/// 上一版是三列不等宽 + 高度错落：底边形成锯齿、三套字号、还压了 01/02/03 装饰序号，
/// 电视三米外看着像水印。现在收敛成四种版式，共同规则只有三条：
/// 一条对齐线、一套字号、卡片只承担一个信息层级。
@Composable
private fun SpotlightBlock(
    block: CinemaBlock.Spotlight,
    /// 已按轮换序号排好的顺序：前 N 张就是屏上能点到的。
    cards: List<CinemaCard>,
    selectedCol: Int,
    onOpen: (CinemaCard) -> Unit,
) {
    when (block.style) {
        SpotlightStyle.Billboard -> BillboardSpotlight(cards, selectedCol, onOpen)
        SpotlightStyle.Marquee -> MarqueeSpotlight(cards, selectedCol, onOpen)
        SpotlightStyle.Picks -> PicksSpotlight(cards, selectedCol, onOpen)
        SpotlightStyle.Duo -> DuoSpotlight(cards, selectedCol, onOpen)
    }
}

/// 通栏剧照 + 右下角 4 张「下一部」：电影 / 纪录片 / 体育 / 少儿 / 音乐会。
/// 主图承担画面冲击，缩略图承担「还有别的可选」，两者叠放但仍然只有一条底边。
@Composable
private fun BillboardSpotlight(
    cards: List<CinemaCard>,
    selectedCol: Int,
    onOpen: (CinemaCard) -> Unit,
) {
    val hero = cards.getOrNull(0) ?: return
    val palette = LocalTvPalette.current
    val shape = RoundedCornerShape(18.dp)
    // 不再做「选中上浮」：第一行本来就贴着顶栏，上浮 3dp 会被顶栏压住一条边。
    Box(Modifier.fillMaxWidth().padding(horizontal = 12.dp).height(250.dp)) {
        SpotlightHero(
            card = hero,
            selected = selectedCol == 0,
            shape = shape,
            modifier = Modifier.fillMaxSize(),
            onClick = { onOpen(hero) },
            titleSize = 27.sp,
            metaSize = 11.sp,
            remarkSize = 10.5.sp,
            textWidth = 420.dp,
            inset = 32.dp,
        )
        Row(
            Modifier.align(Alignment.BottomEnd).padding(end = 18.dp, bottom = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            cards.drop(1).take(4).forEachIndexed { index, card ->
                val selected = selectedCol == index + 1
                Box(
                    Modifier
                        .width(100.dp).height(56.dp)
                        .clip(RoundedCornerShape(9.dp))
                        .background(palette.surface2)
                        .border(
                            if (selected) 2.dp else 1.dp,
                            if (selected) palette.accent else Color.White.copy(alpha = 0.22f),
                            RoundedCornerShape(9.dp),
                        )
                        .meClickable { onOpen(card) },
                ) {
                    if (card.cover.isNotBlank()) {
                        AsyncImage(
                            model = posterRequest(LocalContext.current, card.cover, 360, 220),
                            contentDescription = card.title,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize(),
                        )
                    }
                    Box(
                        Modifier.fillMaxSize().background(
                            Brush.verticalGradient(
                                listOf(Color.Transparent, Color.Black.copy(alpha = 0.74f)),
                            ),
                        ),
                    )
                    Text(
                        card.title,
                        fontSize = 8.5.sp,
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.align(Alignment.BottomStart)
                            .padding(horizontal = 6.dp, vertical = 4.dp),
                    )
                }
            }
        }
    }
}

/// 灯箱：中间主推 + 左右压暗侧翼（推荐页）。屏上 3 部，其余在队列里每 10 秒换一批。
@Composable
private fun MarqueeSpotlight(
    cards: List<CinemaCard>,
    selectedCol: Int,
    onOpen: (CinemaCard) -> Unit,
) {
    val shape = RoundedCornerShape(18.dp)
    val multi = cards.size >= 3
    val centerIndex = if (multi) 1 else 0
    val center = cards.getOrNull(centerIndex) ?: return
    val left = if (multi) cards.getOrNull(0) else null
    val right = if (multi) cards.getOrNull(2) else cards.getOrNull(1)
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp).height(268.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (left != null) {
            SideSpotlight(left, selectedCol == 0, shape) { onOpen(left) }
        }
        SpotlightHero(
            card = center,
            selected = selectedCol == centerIndex,
            shape = shape,
            modifier = Modifier.weight(1f).height(244.dp),
            onClick = { onOpen(center) },
            titleSize = 25.sp,
            metaSize = 11.sp,
            remarkSize = 10.5.sp,
            textWidth = 330.dp,
            inset = 20.dp,
        )
        if (right != null) {
            SideSpotlight(right, selectedCol == (if (multi) 2 else 1), shape) { onOpen(right) }
        }
    }
}

/// 大图 + 右侧 3 条竖版候选（剧集 / 动漫 / 短剧）：候选必须能一眼看到「更新到第几集」。
@Composable
private fun PicksSpotlight(
    cards: List<CinemaCard>,
    selectedCol: Int,
    onOpen: (CinemaCard) -> Unit,
) {
    val hero = cards.getOrNull(0) ?: return
    val shape = RoundedCornerShape(18.dp)
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp).height(238.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        SpotlightHero(
            card = hero,
            selected = selectedCol == 0,
            shape = shape,
            modifier = Modifier.weight(1f).fillMaxHeight(),
            onClick = { onOpen(hero) },
            titleSize = 25.sp,
            metaSize = 11.sp,
            remarkSize = 10.5.sp,
            textWidth = 320.dp,
            inset = 20.dp,
        )
        Column(
            Modifier.width(272.dp).fillMaxHeight(),
            verticalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            cards.drop(1).take(3).forEachIndexed { index, card ->
                PickRow(
                    card = card,
                    selected = selectedCol == index + 1,
                    modifier = Modifier.weight(1f),
                    onClick = { onOpen(card) },
                )
            }
        }
    }
}

/// 大图 + 右侧 3 张竖海报信息卡（综艺 / 脱口秀 / 游戏 / 音乐）：多一行 remark，喜剧类靠它判断值不值得点。
@Composable
private fun DuoSpotlight(
    cards: List<CinemaCard>,
    selectedCol: Int,
    onOpen: (CinemaCard) -> Unit,
) {
    val hero = cards.getOrNull(0) ?: return
    val shape = RoundedCornerShape(18.dp)
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp).height(242.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        SpotlightHero(
            card = hero,
            selected = selectedCol == 0,
            shape = shape,
            modifier = Modifier.weight(1f).fillMaxHeight(),
            onClick = { onOpen(hero) },
            titleSize = 24.sp,
            metaSize = 11.sp,
            remarkSize = 10.5.sp,
            textWidth = 310.dp,
            inset = 20.dp,
        )
        Column(
            Modifier.width(284.dp).fillMaxHeight(),
            verticalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            cards.drop(1).take(3).forEachIndexed { index, card ->
                PickRow(
                    card = card,
                    selected = selectedCol == index + 1,
                    modifier = Modifier.weight(1f),
                    compact = true,
                    onClick = { onOpen(card) },
                )
            }
        }
    }
}

/// 四种版式共用的主图：剧照 + 左侧压暗承字 + 底部片名 / 元信息 / 一句 remark。
@Composable
private fun SpotlightHero(
    card: CinemaCard,
    selected: Boolean,
    shape: Shape,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
    titleSize: TextUnit,
    metaSize: TextUnit,
    remarkSize: TextUnit,
    textWidth: Dp,
    inset: Dp,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    Box(
        modifier
            .clip(shape)
            .background(palette.surface2)
            .border(
                if (selected) 2.dp else 1.dp,
                if (selected) palette.accent else palette.text.copy(alpha = 0.12f),
                shape,
            )
            .meClickable(onClick),
    ) {
        if (card.cover.isNotBlank()) {
            AsyncImage(
                model = posterRequest(context, card.cover, 1200, 700),
                contentDescription = card.title,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }
        // 左侧压暗给文字，底部再压一层给标题。底部必须压到接近全黑：
        // 电视剧 / 综艺的剧照经常是浅色（白墙、大合影），白字只靠 0.8 的渐变仍然糊。
        Box(
            Modifier.fillMaxSize().background(
                Brush.horizontalGradient(
                    listOf(
                        Color.Black.copy(alpha = 0.88f),
                        Color.Black.copy(alpha = 0.48f),
                        Color.Black.copy(alpha = 0.02f),
                    ),
                ),
            ),
        )
        Box(
            Modifier.fillMaxSize().background(
                Brush.verticalGradient(
                    0f to Color.Black.copy(alpha = 0.10f),
                    0.42f to Color.Black.copy(alpha = 0.28f),
                    0.72f to Color.Black.copy(alpha = 0.66f),
                    1f to Color.Black.copy(alpha = 0.95f),
                ),
            ),
        )
        Column(Modifier.align(Alignment.BottomStart).padding(inset).width(textWidth)) {
            Text(
                card.title,
                fontSize = titleSize,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                spotlightMeta(card),
                fontSize = metaSize,
                color = Color.White.copy(alpha = 0.86f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 7.dp),
            )
            if (card.remark.isNotBlank()) {
                Text(
                    card.remark,
                    fontSize = remarkSize,
                    color = Color.White.copy(alpha = 0.62f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
        }
    }
}

/// 灯箱两侧的压暗侧翼：只留片名，选中才变亮。
@Composable
private fun SideSpotlight(
    card: CinemaCard,
    selected: Boolean,
    shape: Shape,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val scale by animateFloatAsState(if (selected) 1f else 0.95f, label = "sideScale")
    Box(
        Modifier
            .width(126.dp).height(214.dp)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
                alpha = if (selected) 1f else 0.78f
            }
            .clip(shape)
            .background(palette.surface2)
            .border(
                if (selected) 2.dp else 1.dp,
                if (selected) palette.accent else Color.White.copy(alpha = 0.10f),
                shape,
            )
            .meClickable(onClick),
    ) {
        if (card.cover.isNotBlank()) {
            AsyncImage(
                model = posterRequest(context, card.cover, 420, 800),
                contentDescription = card.title,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }
        Box(
            Modifier.fillMaxSize().background(
                Brush.verticalGradient(
                    0f to Color.Black.copy(alpha = 0.06f),
                    0.55f to Color.Black.copy(alpha = 0.40f),
                    1f to Color.Black.copy(alpha = 0.96f),
                ),
            ),
        )
        Text(
            card.title,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            color = Color.White,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.align(Alignment.BottomStart).padding(12.dp),
        )
    }
}

/// 右侧候选行：16:9 剧照 + 右侧片名 / 评分 · 集数 · 源数（+ 一行 remark）。
/// 竖海报在 92dp 高的行里只剩一条，认不出画面；改成横向缩略图，文字竖排在它右边居中。
/// `compact` 用在行高只有 97dp 的综艺列：图略窄一档，三行仍然等高。
@Composable
private fun PickRow(
    card: CinemaCard,
    selected: Boolean,
    modifier: Modifier = Modifier,
    compact: Boolean = false,
    showRemark: Boolean = true,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val shape = RoundedCornerShape(12.dp)
    val meta = spotlightRowMeta(card)
    // remark 常常就是「全集 / 更新至第 8 集」，和上面那行重复，去过重再决定要不要第三行。
    val remark = card.remark.trim().takeIf { it.isNotEmpty() }?.takeIf { text ->
        meta.isBlank() || (!meta.contains(text) && !text.contains(meta))
    }
    Row(
        // 必须 fillMaxWidth：`weight(1f)` 在 Column 里只分配高度，
        // 少了这一行，候选卡会缩成「剧照 + 文字」那么宽，右边留一大块空白。
        modifier
            .fillMaxWidth()
            .clip(shape)
            .clipToBounds()
            .background(if (selected) palette.accentSoft else palette.surface.copy(alpha = 0.66f))
            .border(
                if (selected) 2.dp else 1.dp,
                if (selected) palette.accent else palette.text.copy(alpha = 0.10f),
                shape,
            )
            .meClickable(onClick)
            .padding(4.dp),
    ) {
        Box(
            Modifier
                .width(if (compact) 140.dp else 148.dp)
                .fillMaxHeight()
                .clip(RoundedCornerShape(9.dp))
                .background(palette.surface2),
            contentAlignment = Alignment.Center,
        ) {
            if (card.cover.isNotBlank()) {
                AsyncImage(
                    model = posterRequest(context, card.cover, 320, 180),
                    contentDescription = card.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                // 没封面时不能留一块纯黑：用片名首字占位，至少能看出这里有一部片。
                Text(
                    card.title.take(1),
                    fontSize = 18.sp,
                    fontWeight = FontWeight.Bold,
                    color = palette.text3,
                )
            }
        }
        Column(
            Modifier
                .padding(start = 12.dp, end = 10.dp)
                .fillMaxHeight(),
            verticalArrangement = Arrangement.Center,
        ) {
            Text(
                card.title,
                fontSize = 13.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                meta,
                fontSize = 10.5.sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 5.dp),
            )
            if (showRemark && remark != null) {
                Text(
                    remark,
                    fontSize = 9.5.sp,
                    color = palette.text3.copy(alpha = 0.72f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 3.dp),
                )
            }
        }
    }
}

private fun spotlightMeta(card: CinemaCard): String = listOfNotNull(
    card.externalRating?.let { (card.externalSource.ifBlank { "★" }) + " " + String.format(Locale.US, "%.1f", it) },
    card.rating?.takeIf { card.externalRating == null }?.let { "★ " + String.format(Locale.US, "%.1f", it) },
    card.year?.toString(),
    card.episodeCount?.takeIf { it > 1 }?.let { "$it 集" },
    if (card.sourceCount > 1) "${card.sourceCount} 个源可播" else card.primary.sourceName,
    card.qualities.firstOrNull(),
).joinToString(" · ")

/// 右侧候选那行更短：电视上 296dp 宽的卡片塞不下「年份 + 画质 + 源数」。
private fun spotlightRowMeta(card: CinemaCard): String = listOfNotNull(
    (card.externalRating ?: card.rating)?.let { "★ " + String.format(Locale.US, "%.1f", it) },
    card.episodeCount?.takeIf { it > 1 }?.let { "全 $it 集" },
    if (card.sourceCount > 1) "${card.sourceCount} 源" else null,
).joinToString(" · ").ifBlank { card.remark.take(12) }

// MARK: 竖版精选条

@Composable
private fun PitchRow(
    cards: List<CinemaCard>,
    state: LazyListState?,
    selectedCol: Int,
    watched: Map<String, Float>,
    onOpen: (CinemaCard) -> Unit,
) {
    val palette = LocalTvPalette.current
    Column {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.Bottom) {
            Text("今晚看什么", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            Text("  按口碑与更新挑的 5 部", fontSize = 10.sp, color = palette.text3)
        }
        Spacer(Modifier.height(8.dp))
        LazyRow(
            state = state ?: rememberLazyListState(),
            contentPadding = PaddingValues(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            itemsIndexed(cards) { index, card ->
                PitchCard(card, selected = index == selectedCol, watchedPercent = watched[card.key]) { onOpen(card) }
            }
        }
    }
}

@Composable
private fun PitchCard(
    card: CinemaCard,
    selected: Boolean,
    watchedPercent: Float?,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val scale by animateFloatAsState(if (selected) 1.05f else 1f, label = "pitchScale")
    val shape = RoundedCornerShape(14.dp)
    Column(
        Modifier
            .width(166.dp)
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .meClickable(onClick),
    ) {
        Box(
            Modifier
                .fillMaxWidth()
                .height(226.dp)
                .clip(shape)
                .background(palette.surface2)
                .border(if (selected) 2.dp else 1.dp, if (selected) palette.accent else palette.line, shape),
        ) {
            if (card.cover.isNotBlank()) {
                AsyncImage(
                    model = posterRequest(context, card.cover, 400, 560),
                    contentDescription = card.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            Box(
                Modifier.fillMaxSize().background(
                    Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.78f))),
                ),
            )
            card.rating?.let { rating ->
                Text(
                    "★ " + String.format(Locale.US, "%.1f", rating),
                    fontSize = 10.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.bg,
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(8.dp)
                        .background(palette.accent, RoundedCornerShape(5.dp))
                        .padding(horizontal = 5.dp, vertical = 2.dp),
                )
            }
            Column(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(10.dp)) {
                Text(
                    card.title,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    CinemaLayout.pitchLine(card),
                    fontSize = 9.sp,
                    color = Color.White.copy(alpha = if (selected) 1f else 0.78f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (watchedPercent != null) {
                    Spacer(Modifier.height(5.dp))
                    Box(
                        Modifier.fillMaxWidth().height(2.dp).clip(RoundedCornerShape(1.dp))
                            .background(Color.White.copy(alpha = 0.25f)),
                    ) {
                        Box(
                            Modifier
                                .fillMaxWidth(watchedPercent.coerceIn(0f, 1f))
                                .fillMaxSize()
                                .background(palette.accent),
                        )
                    }
                }
            }
        }
        Spacer(Modifier.height(6.dp))
        Text(
            card.metaLine,
            fontSize = 9.sp,
            color = palette.text3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = 2.dp),
        )
    }
}

// MARK: 榜单行

@Composable
private fun RankRow(
    chart: CinemaChart,
    state: LazyListState?,
    selectedCol: Int,
    onOpen: (CinemaChartItem) -> Unit,
    /// 这份榜单的完整条目数：比行内展示的多，就在行尾挂一颗「查看全部」。
    total: Int = 0,
    onSeeAll: () -> Unit = {},
) {
    val palette = LocalTvPalette.current
    val full = if (total > chart.items.size) total else chart.items.size
    Column {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.Bottom) {
            Text("榜单 · ${chart.title}", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            Text("  ${chart.source} · Top $full", fontSize = 10.sp, color = palette.text3)
        }
        Spacer(Modifier.height(8.dp))
        LazyRow(
            state = state ?: rememberLazyListState(),
            contentPadding = PaddingValues(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            itemsIndexed(chart.items) { index, item ->
                RankCard(item, selected = index == selectedCol) { onOpen(item) }
            }
            if (full > chart.items.size) {
                item {
                    RankSeeAll(
                        remaining = full,
                        selected = selectedCol == chart.items.size,
                        onClick = onSeeAll,
                    )
                }
            }
        }
    }
}

/// 榜单行尾的「查看全部」：横条同高，选中即进整页榜单（Top250 的剩下 240 部都在那）。
@Composable
private fun RankSeeAll(remaining: Int, selected: Boolean, onClick: () -> Unit) {
    val palette = LocalTvPalette.current
    Row(
        Modifier
            .width(208.dp)
            .height(84.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(if (selected) palette.accentSoft else palette.surface)
            .border(
                if (selected) 2.dp else 1.dp,
                if (selected) palette.accent else palette.line,
                RoundedCornerShape(12.dp),
            )
            .meClickable(onClick),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                "查看全部 $remaining 部",
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (selected) palette.accent else palette.text2,
            )
            Text(
                "按名次排 · 可返回",
                fontSize = 9.sp,
                color = palette.text3,
                modifier = Modifier.padding(top = 3.dp),
            )
        }
    }
}

@Composable
private fun RankCard(item: CinemaChartItem, selected: Boolean, onClick: () -> Unit) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val scale by animateFloatAsState(if (selected) 1.06f else 1f, label = "rankScale")
    val shape = RoundedCornerShape(12.dp)
    // 豆瓣图床要 Referer，Coil 带不了头：先把图落到本地，再按文件读。
    var coverFile by remember(item.cover) { mutableStateOf<java.io.File?>(null) }
    LaunchedEffect(item.cover) {
        coverFile = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            TvChartImage.cached(context, item.cover)
        }
    }
    Column(
        Modifier
            .width(208.dp)
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .meClickable(onClick),
    ) {
        Row(
            Modifier
                .fillMaxWidth()
                .height(84.dp)
                .clip(shape)
                .background(palette.surface)
                .border(if (selected) 2.dp else 1.dp, if (selected) palette.accent else palette.line, shape),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            // 左：封面竖切一条，排名压在它上面。
            Box(
                Modifier
                    .width(58.dp)
                    .fillMaxHeight()
                    .background(palette.surface2),
            ) {
                coverFile?.let { file ->
                    AsyncImage(
                        model = file,
                        contentDescription = item.title,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                Box(
                    Modifier.fillMaxSize().background(
                        Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.62f))),
                    ),
                )
                Text(
                    item.rank.toString().padStart(2, '0'),
                    fontSize = if (item.rank <= 3) 17.sp else 13.sp,
                    fontWeight = FontWeight.Black,
                    color = if (item.rank <= 3) palette.accent else Color.White.copy(alpha = 0.9f),
                    modifier = Modifier.align(Alignment.TopStart).padding(start = 5.dp, top = 3.dp),
                )
            }
            // 右：片名 + 评分 / 备注，一行一条，整行高度只有原来的一半。
            Column(Modifier.weight(1f).padding(horizontal = 8.dp, vertical = 6.dp)) {
                Text(
                    item.title,
                    fontSize = 10.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.text,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                val meta = listOfNotNull(
                    item.rating?.let { String.format(Locale.US, "%.1f", it) },
                    item.meta.takeIf { it.isNotBlank() },
                ).joinToString(" · ")
                if (meta.isNotBlank()) {
                    Text(
                        meta,
                        fontSize = 8.sp,
                        color = palette.text3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 2.dp),
                    )
                }
            }
            // 混合榜里标出这条来自哪个源；单一来源的榜也有徽标，风格统一。
            if (item.badge.isNotBlank()) {
                Text(
                    item.badge,
                    fontSize = 8.sp,
                    color = Color.White,
                    modifier = Modifier
                        .padding(end = 6.dp)
                        .background(badgeColor(item.badge), RoundedCornerShape(4.dp))
                        .padding(horizontal = 4.dp, vertical = 1.dp),
                )
            }
        }
    }
}

// MARK: 普通横排

@Composable
private fun MosaicRailRow(
    block: CinemaBlock.Rail,
    state: LazyListState?,
    selectedCol: Int,
    watched: Map<String, Float>,
    onOpen: (CinemaCard) -> Unit,
    onSeeAll: () -> Unit,
) {
    val palette = LocalTvPalette.current
    Column {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.Bottom) {
            Text(block.title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            if (block.subtitle.isNotBlank()) {
                Text("  ${block.subtitle}", fontSize = 10.sp, color = palette.text3)
            }
            Spacer(Modifier.weight(1f))
            // 每块都标明「共 N 部 · 多久前更新」，不用猜这块里有多少、是不是旧的。
            Text(CinemaLayout.metaText(block), fontSize = 9.sp, color = palette.text3)
        }
        Spacer(Modifier.height(8.dp))
        LazyRow(
            state = state ?: rememberLazyListState(),
            contentPadding = PaddingValues(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            itemsIndexed(block.cards) { index, card ->
                // 卡片形态跟着板块走：院线看板 16:9、短剧 9:16、其余 2:3 海报。
                when (block.shape) {
                    CinemaCardShape.Wide -> WideCard(
                        card = card,
                        selected = index == selectedCol,
                        onClick = { onOpen(card) },
                    )
                    CinemaCardShape.Vertical -> VerticalCard(
                        card = card,
                        selected = index == selectedCol,
                        onClick = { onOpen(card) },
                    )
                    CinemaCardShape.Poster -> PosterCard(
                        card,
                        selected = index == selectedCol,
                        watchedPercent = watched[card.key],
                        expandOnSelect = true,
                        onClick = { onOpen(card) },
                        // 横排卡片收一档：同一行多放两张，一屏能扫到的片更多。
                        modifier = Modifier.width(104.dp),
                    )
                }
            }
            if (block.seeAll) {
                item {
                    SeeAllCard(
                        selected = selectedCol == block.cards.size,
                        height = if (block.shape == CinemaCardShape.Wide) 172 else 180,
                        onClick = onSeeAll,
                    )
                }
            }
        }
    }
}

/// 行尾的「查看全部」：把每行的出口明确画出来，焦点滑到头就有一个可点的东西，
/// 而不是「再往右按没反应」。
@Composable
private fun SeeAllCard(selected: Boolean, height: Int = 180, onClick: () -> Unit) {
    val palette = LocalTvPalette.current
    val shape = RoundedCornerShape(12.dp)
    Box(
        Modifier
            .width(96.dp)
            .height(height.dp)
            .clip(shape)
            .background(if (selected) palette.accentSoft else Color.Transparent)
            .border(if (selected) 2.dp else 1.dp, if (selected) palette.accent else palette.line, shape)
            .meClickable(onClick),
        contentAlignment = Alignment.Center,
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                "查看",
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (selected) palette.accent else palette.text2,
            )
            Text(
                "全部",
                fontSize = 11.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (selected) palette.accent else palette.text2,
            )
            Spacer(Modifier.height(4.dp))
            Text("›", fontSize = 18.sp, color = if (selected) palette.accent else palette.text3)
        }
    }
}

/// 榜单来源徽标配色：与详情页的评分胶囊保持同一套。
private fun badgeColor(badge: String): Color = when (badge) {
    "豆瓣" -> Color(0xFF4AA96A)
    "TMDB" -> Color(0xFF45B9DD)
    "B站" -> Color(0xFFFB7299)
    "优酷" -> Color(0xFFF59E0B)
    else -> Color(0xFF6B7280)
}