package ai.luma.android.tv

import ai.luma.android.tv.cinema.CinemaFilter
import ai.luma.android.tv.cinema.CinemaFilters
import ai.luma.android.tv.cinema.CinemaOrder
import ai.luma.android.tv.theme.LocalTvPalette
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.relocation.bringIntoViewRequester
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/// 影院的两个右侧抽屉：频道面板（图2）与筛选台（图1）。
/// 统一放在这里，顶栏两端只负责「打开」，不再往「我的」里塞重复入口。

/// 四个抽屉（源 / 频道 / 筛选 / 搜索）统一宽度：内容都是短词，
/// 窗口越窄片单露出的越多，不用再看一整块空白的面板。
internal val TvPanelWidth = 560.dp

/// 筛选词表固定在客户端：源站分类树经常抽风（空 / 改名 / 不全），
/// 静态表反而更稳、更全，而且打开面板不用等一次网络。
/// 地区不在这里：它按栏目从源站分类节点实算，入口在顶栏胶囊。
private val FILTER_TYPES = listOf(
    "全部", "动作", "喜剧", "爱情", "科幻", "悬疑", "恐怖", "犯罪", "剧情",
    "战争", "奇幻", "冒险", "武侠", "古装", "家庭", "历史", "传记", "运动",
    "音乐", "歌舞", "动画", "纪录片", "真人秀", "脱口秀",
)

/// 年份从今年往前列全；「更早」按 2009 年及以前处理。
private fun yearOptions(): List<String> =
    listOf("全部") + (java.time.LocalDate.now().year downTo 2010).map { it.toString() } + "更早"

/// 界面上的年份标签 → 接口参数。
private fun yearOf(label: String): Int? = when (label) {
    "全部" -> null
    "更早" -> 2009
    else -> label.toIntOrNull()
}

/// 只用触摸响应、不参与遥控焦点：所有按键都由面板根节点自己算，
/// 否则 clickable 会生成一堆焦点节点，方向键走着走着焦点就被抢走。
private fun Modifier.tapOnly(onClick: () -> Unit): Modifier =
    this.pointerInput(Unit) { detectTapGestures { onClick() } }

/// 通用左侧抽屉：频道、筛选、搜索、源管理都走这一套开合与焦点规则。
/// 打开时铺一层只能触摸关闭的遮罩，按键全部由内容自己的根节点接管——
/// 这正是「窗口打开就锁焦点，返回 / 确定才退出」的实现。
/// 统一的动效：遮罩淡入淡出 + 抽屉从左侧滑入滑出（180ms），四个抽屉完全一致。
@Composable
internal fun TvSideDrawer(
    visible: Boolean = true,
    width: androidx.compose.ui.unit.Dp = TvPanelWidth,
    padding: androidx.compose.ui.unit.Dp = 0.dp,
    /// 抽屉顶部让出来的高度：搜索 / 源管理是盖在整屏上的，
    /// 留出顶栏的高度，按键和视线都还能看见上面那排频道。
    topInset: androidx.compose.ui.unit.Dp = 0.dp,
    onClose: () -> Unit,
    /// 抽屉真正从界面上卸载之后回调（滑出动画走完）。
    /// 焦点还原来挂在这里：在卸载前 requestFocus，会被系统的焦点重分配盖掉（表现为「先闪到推荐」）。
    onHidden: () -> Unit = {},
    content: @Composable () -> Unit,
) {
    val palette = LocalTvPalette.current
    // 关闭时先留着内容把滑出动画走完，再卸载，四个抽屉都不再「啪一下消失」。
    var alive by remember { mutableStateOf(visible) }
    // 真开过一次才算「关闭」：冷启动时 visible 本来就是 false，
    // 以前这里也会在 200ms 后回调 onHidden，把焦点无端送到某个顶栏入口上。
    var wasVisible by remember { mutableStateOf(visible) }
    LaunchedEffect(visible) {
        if (visible) {
            alive = true
            wasVisible = true
            return@LaunchedEffect
        }
        if (!wasVisible) return@LaunchedEffect
        // 滑出动画 180ms：动画走完先把焦点交出去，再卸载。
        // 顺序反了就是「先闪到某个 tab 再跳回入口」——面板一卸载，系统会把焦点随手丢给最近的节点。
        kotlinx.coroutines.delay(190)
        onHidden()
        // 还焦点之后再多留一会儿：焦点交接、顶栏落位都要一两帧，
        // 抽屉要是这时就卸载，系统会把光标丢给最近的栏目 tab（先闪一下推荐）。
        kotlinx.coroutines.delay(200)
        // 先复位再卸载：alive=false 会让这个组合提前 return，后面的赋值就跑不到了。
        wasVisible = false
        alive = false
    }
    if (!alive) return
    // 首次组合时先按 0 落位，下一帧再放到 1，滑入动画才真的看得见。
    var entered by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { entered = true }
    val progress by androidx.compose.animation.core.animateFloatAsState(
        targetValue = if (visible && entered) 1f else 0f,
        animationSpec = androidx.compose.animation.core.tween(180),
        label = "side-drawer",
    )
    BoxWithConstraints(Modifier.fillMaxSize().padding(top = topInset)) {
        val panelWidth = minOf(maxWidth * 0.74f, width)
        Box(Modifier.fillMaxSize()) {
            Box(
                Modifier
                    .fillMaxSize()
                    .graphicsLayer { alpha = progress }
                    .background(Color.Black.copy(alpha = 0.4f))
                    .tapOnly { if (visible) onClose() },
            )
            Box(
                Modifier
                    .align(Alignment.CenterStart)
                    .width(panelWidth)
                    .fillMaxHeight()
                    .graphicsLayer {
                        translationX = -(1f - progress) * panelWidth.toPx()
                    }
                    .background(palette.bg)
                    .border(1.dp, palette.line)
                    // 焦点锁：内容没消费的方向键 / 菜单键在这里兜住。
                    // 抽屉不是 Activity 级窗口，默认焦点搜索会把光标挪到背后的内容区（实测搜索抽屉按右键就会跑出去），
                    // 所以统一在抽屉层吞掉；Back 不吞，仍交给 BackHandler 逐层退出。
                    .onKeyEvent { event ->
                        if (!visible || event.type != KeyEventType.KeyDown) return@onKeyEvent false
                        when (event.key) {
                            Key.DirectionLeft, Key.DirectionRight, Key.DirectionUp, Key.DirectionDown, Key.Menu -> true
                            else -> false
                        }
                    },
            ) {
                Box(Modifier.fillMaxSize().padding(padding)) { content() }
            }
        }
    }
}

/// 面板底部动作行：给两个动作一个真正的焦点位，左右切换、OK 执行。
@Composable
private fun PanelActionRow(
    labels: List<String>,
    focused: Boolean,
    index: Int,
    onIndex: (Int) -> Unit,
    onRun: (Int) -> Unit,
) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        labels.forEachIndexed { i, label ->
            val isFocused = focused && i == index
            Text(
                label,
                fontSize = 12.sp,
                fontWeight = if (isFocused) FontWeight.SemiBold else FontWeight.Normal,
                color = if (isFocused) LocalTvPalette.current.bg else LocalTvPalette.current.text,
                modifier = Modifier
                    .background(
                        if (isFocused) LocalTvPalette.current.accent else LocalTvPalette.current.surface,
                        RoundedCornerShape(9.dp),
                    )
                    .border(
                        if (isFocused) 2.dp else 1.dp,
                        if (isFocused) LocalTvPalette.current.accent else LocalTvPalette.current.line,
                        RoundedCornerShape(9.dp),
                    )
                    .tapOnly { onIndex(i); onRun(i) }
                    .padding(horizontal = 18.dp, vertical = 9.dp),
            )
        }
    }
}

/// 频道面板：
///  - 我的频道：OK 置顶 / 菜单键移除（至少留一个）
///  - 频道库：OK 加入，再按一次移出
///  - 站点分类：OK 直接按分类取片
///  - 版面：列数 + 紧凑/留白
///  - 动作：恢复默认 / 完成
@Composable
internal fun CinemaChannelsPanel(
    tabs: List<TvSection>,
    selected: TvSection,
    compact: Boolean,
    columns: Int,
    /// 抽屉是否展开：关掉时不抢焦点，但仍然参与滑出动画。
    visible: Boolean = true,
    /// 各源真实存在的分类名：点一个就临时按它取片，不占顶栏 tab。
    siteCategories: List<String> = emptyList(),
    /// 站点分类没读到（源站抽风 / 首拉失败）时，按 OK 重新读一次。
    onRetrySiteCategories: () -> Unit = {},
    onTabsChange: (List<TvSection>) -> Unit,
    onCompactChange: (Boolean) -> Unit,
    onColumnsChange: (Int) -> Unit,
    onPick: (TvSection) -> Unit,
    onPickSiteType: (String) -> Unit = {},
    onClose: () -> Unit,
    /// 已经在最顶上再按「上」：收起抽屉，把焦点交回顶栏的「频道」入口。
    onExitUp: () -> Unit = {},
) {
    val palette = LocalTvPalette.current
    val focus = remember { FocusRequester() }
    val listState = rememberLazyListState()
    val available = remember(tabs) { TvSection.cinemaAll.filter { it !in tabs } }
    // 推荐 / 电影 / 电视剧 是常驻频道：只能调顺序，不能移除。
    val locked = remember { setOf(TvSection.Recommend, TvSection.Movies, TvSection.Series) }
    // zone: 0 我的频道，1 频道库，2 站点分类，3 版面，4 动作
    var zone by remember { mutableIntStateOf(0) }
    var myIndex by remember { mutableIntStateOf(0) }
    var addIndex by remember { mutableIntStateOf(0) }
    var siteIndex by remember { mutableIntStateOf(0) }
    var layoutIndex by remember {
        mutableIntStateOf(
            // 0..4 = 4..8 列，5 = 紧凑，6 = 留白
            ((columns.coerceIn(4, 8) - 4) + if (compact) 5 else 6),
        )
    }
    var actionIndex by remember { mutableIntStateOf(0) }
    var feedback by remember { mutableStateOf("") }
    // 自由排序：长按 OK 抓起当前频道，左右挪位，再按 OK 落地；返回还原。
    var centerDown by remember { mutableStateOf(false) }
    var grabbed by remember { mutableStateOf(false) }
    var orderBackup by remember { mutableStateOf(tabs) }

    fun swapTab(delta: Int) {
        val to = myIndex + delta
        if (to !in tabs.indices) return
        val list = tabs.toMutableList()
        val moved = list.removeAt(myIndex)
        list.add(to, moved)
        onTabsChange(list)
        myIndex = to
        feedback = "「${moved.label}」挪到第 ${to + 1} 位"
    }

    LaunchedEffect(centerDown) {
        if (!centerDown) return@LaunchedEffect
        kotlinx.coroutines.delay(460)
        if (centerDown && !grabbed && zone == 0 && tabs.isNotEmpty()) {
            grabbed = true
            orderBackup = tabs
            feedback = "抓起「${tabs.getOrNull(myIndex)?.label}」· ← → 挪位 · OK 落地 · 返回取消"
        }
    }

    LaunchedEffect(visible) {
        if (!visible) return@LaunchedEffect
        androidx.compose.runtime.withFrameNanos { }
        runCatching { focus.requestFocus() }
        androidx.compose.runtime.withFrameNanos { }
        runCatching { focus.requestFocus() }
    }
    // 栏目增删之后列表会重排：把焦点再要回来，别让它掉到背后的页面上。
    LaunchedEffect(tabs) {
        if (!visible) return@LaunchedEffect
        myIndex = myIndex.coerceIn(0, (tabs.size - 1).coerceAtLeast(0))
        addIndex = addIndex.coerceIn(0, (available.size - 1).coerceAtLeast(0))
        runCatching { focus.requestFocus() }
    }
    LaunchedEffect(zone) { runCatching { listState.animateScrollToItem(zone.coerceAtMost(3)) } }
    BackHandler(enabled = visible) { onClose() }

    fun applyLayout(index: Int) {
        layoutIndex = index
        if (index <= 4) {
            onColumnsChange(index + 4)
            feedback = "版面：${index + 4} 列"
        } else {
            val dense = index == 5
            onCompactChange(dense)
            feedback = "版面：${if (dense) "紧凑" else "留白"}"
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .focusRequester(focus)
            .focusable()
            .onPreviewKeyEvent { event ->
                if (!visible) return@onPreviewKeyEvent false
                // OK / 确认：按下开始计时（长按抓起），抬起才算一次短按。
                if (event.key == Key.DirectionCenter || event.key == Key.Enter) {
                    when {
                        event.type == KeyEventType.KeyUp -> {
                            centerDown = false
                            if (grabbed) {
                                grabbed = false
                                feedback = "顺序已保存"
                            } else if (zone == 0) {
                                tabs.getOrNull(myIndex)?.let(onPick)
                            }
                            return@onPreviewKeyEvent true
                        }
                        grabbed -> return@onPreviewKeyEvent true
                        zone == 0 -> {
                            centerDown = true
                            return@onPreviewKeyEvent true
                        }
                    }
                }
                // 抓起态：方向键挪位、OK 落地、返回还原，全部在面板根节点收掉。
                if (grabbed) {
                    if (event.type == KeyEventType.KeyDown) {
                        when (event.key) {
                            Key.DirectionLeft -> swapTab(-1)
                            Key.DirectionRight -> swapTab(1)
                            Key.Back -> {
                                centerDown = false
                                onTabsChange(orderBackup)
                                grabbed = false
                                feedback = "已取消排序"
                            }
                            else -> Unit
                        }
                    }
                    return@onPreviewKeyEvent true
                }
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.Back -> { onClose(); true }
                    Key.DirectionUp -> {
                        if (zone > 0) zone -= 1 else onExitUp()
                        true
                    }
                    Key.DirectionDown -> {
                        if (zone < 4) zone += 1
                        true
                    }
                    Key.DirectionLeft -> {
                        when (zone) {
                            0 -> myIndex = (myIndex - 1).coerceAtLeast(0)
                            1 -> addIndex = (addIndex - 1).coerceAtLeast(0)
                            2 -> siteIndex = (siteIndex - 1).coerceAtLeast(0)
                            3 -> layoutIndex = (layoutIndex - 1).coerceAtLeast(0)
                            else -> actionIndex = (actionIndex - 1).coerceAtLeast(0)
                        }
                        true
                    }
                    Key.DirectionRight -> {
                        when (zone) {
                            0 -> myIndex = (myIndex + 1).coerceAtMost((tabs.size - 1).coerceAtLeast(0))
                            1 -> addIndex = (addIndex + 1).coerceAtMost((available.size - 1).coerceAtLeast(0))
                            2 -> siteIndex = (siteIndex + 1).coerceAtMost((siteCategories.size - 1).coerceAtLeast(0))
                            3 -> layoutIndex = (layoutIndex + 1).coerceAtMost(6)
                            else -> actionIndex = (actionIndex + 1).coerceAtMost(1)
                        }
                        true
                    }
                    Key.DirectionCenter, Key.Enter -> {
                        when (zone) {
                            1 -> available.getOrNull(addIndex)?.let { tab ->
                                onTabsChange(tabs + tab)
                                addIndex = addIndex.coerceAtMost((available.size - 2).coerceAtLeast(0))
                                feedback = "已加入 ${tab.label} · 共 ${tabs.size + 1} 个频道"
                            }
                            2 -> siteCategories.getOrNull(siteIndex)?.let(onPickSiteType) ?: onRetrySiteCategories()
                            3 -> applyLayout(layoutIndex)
                            else -> if (actionIndex == 0) {
                                onTabsChange(TvSection.cinemaDefault)
                                myIndex = 0
                                feedback = "已恢复默认的 ${TvSection.cinemaDefault.size} 个频道"
                            } else {
                                onClose()
                            }
                        }
                        true
                    }
                    Key.Menu -> {
                        // 我的频道：菜单键移除（至少留一个）；三个常驻频道不给移除。
                        if (zone == 0 && tabs.size > 1) {
                            tabs.getOrNull(myIndex)?.let { tab ->
                                if (tab in locked) {
                                    feedback = "${tab.label} 是常驻频道，只能调整顺序"
                                } else {
                                    onTabsChange(tabs.filter { it != tab })
                                    myIndex = myIndex.coerceAtMost(tabs.size - 2)
                                    feedback = "已移除 ${tab.label}"
                                }
                            }
                        }
                        true
                    }
                    else -> false
                }
            },
    ) {
        TvSideDrawer(visible = visible, width = TvPanelWidth, padding = 20.dp, onClose = onClose) {
            Column(Modifier.fillMaxSize()) {
                Text("全部频道", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = palette.text)
                Text(
                    "OK 切换频道 · 长按 OK 抓起排序（← → 挪位，再按 OK 落地）· 菜单键 移除",
                    fontSize = 10.sp,
                    color = palette.text3,
                    modifier = Modifier.padding(top = 4.dp),
                )
                if (feedback.isNotBlank()) {
                    Text(
                        feedback,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = palette.accent,
                        modifier = Modifier.padding(top = 6.dp),
                    )
                }
                LazyColumn(Modifier.weight(1f), state = listState) {
                    item {
                        PanelGroup("我的频道 ${tabs.size}", if (selected in tabs) "当前：${selected.label}" else "") {
                            FlowChips(
                                labels = tabs.mapIndexed { i, tab ->
                                    "${i + 1}. ${tab.label}" + if (tab in locked) " · 常驻" else ""
                                },
                                selectedIndex = myIndex,
                                focused = zone == 0,
                                grabbedIndex = if (grabbed) myIndex else -1,
                                highlight = { tabs.getOrNull(it) == selected },
                                onClick = { index ->
                                    zone = 0
                                    myIndex = index
                                    tabs.getOrNull(index)?.let(onPick)
                                },
                            )
                        }
                    }
                    item {
                        PanelGroup("频道库 ${available.size}", "OK 加入顶栏；已在顶栏的会打勾") {
                            if (available.isEmpty()) {
                                Text("全部栏目都在上面了", fontSize = 10.sp, color = palette.text3)
                            } else {
                                FlowChips(
                                    labels = available.map { it.label },
                                    selectedIndex = addIndex,
                                    focused = zone == 1,
                                    highlight = { false },
                                    trailingPlus = true,
                                    onClick = { index ->
                                        zone = 1
                                        addIndex = index
                                        available.getOrNull(index)?.let {
                                            onTabsChange(tabs + it)
                                            feedback = "已加入 ${it.label} · 共 ${tabs.size + 1} 个频道"
                                        }
                                    },
                                )
                            }
                        }
                    }
                    item {
                        PanelGroup("站点分类 ${siteCategories.size}", "各源真实分类 · 选中即按它取片") {
                            if (siteCategories.isEmpty()) {
                                Text("还没有读到源站的分类 · 按 OK 重新读取", fontSize = 10.sp, color = palette.text3)
                            } else {
                                FlowChips(
                                    labels = siteCategories,
                                    selectedIndex = siteIndex,
                                    focused = zone == 2,
                                    highlight = { false },
                                    onClick = { index ->
                                        zone = 2
                                        siteIndex = index
                                        siteCategories.getOrNull(index)?.let(onPickSiteType)
                                    },
                                )
                            }
                        }
                    }
                    item {
                        PanelGroup("版面", "${columns} 列 · ${if (compact) "紧凑" else "留白"}") {
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                (4..8).forEachIndexed { index, value ->
                                    PanelOption(
                                        title = "$value 列",
                                        caption = when (value) {
                                            4 -> "大封面"
                                            5 -> "偏大"
                                            6 -> "标准"
                                            7 -> "偏密"
                                            else -> "最密"
                                        },
                                        focused = zone == 3 && layoutIndex == index,
                                        chosen = columns == value,
                                        onClick = { zone = 3; applyLayout(index) },
                                        width = 96.dp,
                                    )
                                }
                            }
                            Spacer(Modifier.height(8.dp))
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                listOf("紧凑" to "卡片几乎挨着", "留白" to "多留一点缝").forEachIndexed { index, item ->
                                    PanelOption(
                                        title = item.first,
                                        caption = item.second,
                                        focused = zone == 3 && layoutIndex == index + 5,
                                        chosen = (layoutIndex == index + 5),
                                        onClick = { zone = 3; applyLayout(index + 5) },
                                    )
                                }
                            }
                        }
                    }
                }
                PanelActionRow(
                    labels = listOf("恢复默认", "完成"),
                    focused = zone == 4,
                    index = actionIndex,
                    onIndex = { zone = 4; actionIndex = it },
                    onRun = { index ->
                        if (index == 0) {
                            onTabsChange(TvSection.cinemaDefault)
                            myIndex = 0
                            feedback = "已恢复默认的 ${TvSection.cinemaDefault.size} 个频道"
                        } else {
                            onClose()
                        }
                    },
                )
            }
        }
    }
}

/// 筛选台：类型 / 年份 / 排序。
/// 词表固定在客户端（尽量列全），不再依赖源站分类树；列数与布局归频道面板管。
/// 地区已经移到顶栏胶囊，这里不再重复一份——同一个条件放两个入口，用户永远不知道哪个才是准的。
@Composable
internal fun CinemaFilterPanel(
    filter: CinemaFilter,
    channelLabel: String,
    /// 当前栏目里真实存在的类型：空就退回全站通用词表。
    types: List<String> = emptyList(),
    /// 当前栏目能选的地区：来自源站真实分类节点，已按固定顺序排好、去掉片量过少的。
    areas: List<String> = emptyList(),
    /// 抽屉是否展开：关掉时不抢焦点，但仍然参与滑出动画。
    visible: Boolean = true,
    onApply: (CinemaFilter) -> Unit,
    onApplyAll: (CinemaFilter) -> Unit,
    onClose: () -> Unit,
    /// 已经在最顶上再按「上」：收起抽屉，把焦点交回顶栏的「筛选」入口。
    onExitUp: () -> Unit = {},
) {
    val palette = LocalTvPalette.current
    val focus = remember { FocusRequester() }

    data class Group(val label: String, val options: List<String>, val chosen: String)
    val typeOptions = remember(types) { listOf("全部") + types.ifEmpty { FILTER_TYPES } }
    val yearList = remember { yearOptions() }
    val areaOptions = remember(areas) { listOf("全部") + areas }
    // 待生效条件：抽屉里的每次点击只改这一份，按「完成」才交给内容区。
    var pending by remember(filter) { mutableStateOf(filter) }
    val groups = buildList {
        add(Group("类型", typeOptions, pending.type ?: "全部"))
        // 没有地区可选的栏目（推荐这种混流首页）不摆一行只有「全部」的地区：
        // 摆出来只会让人以为筛选坏了。
        if (areaOptions.size > 1) add(Group("地区", areaOptions, pending.area ?: "全部"))
        add(Group("年份", yearList, pending.year?.toString() ?: "全部"))
        add(Group("排序", CinemaOrder.entries.map { it.label }, pending.order.label))
    }
    // zone: 0 到 groups.lastIndex 是各类条件，groups.size 是动作行
    val actionZone = groups.size
    var zone by remember { mutableIntStateOf(0) }
    var option by remember { mutableIntStateOf(0) }
    var actionIndex by remember { mutableIntStateOf(0) }
    var feedback by remember { mutableStateOf("") }
    // 每组一个 bring-into-view：类型一多会把下面几组顶出屏幕，换组时把这组滚进来。
    val bringReqs = remember {
        List(4) { androidx.compose.foundation.relocation.BringIntoViewRequester() }
    }
    LaunchedEffect(zone, groups.size) {
        if (zone in groups.indices) runCatching { bringReqs.getOrNull(zone)?.bringIntoView() }
    }

    LaunchedEffect(visible) {
        if (!visible) return@LaunchedEffect
        androidx.compose.runtime.withFrameNanos { }
        runCatching { focus.requestFocus() }
        androidx.compose.runtime.withFrameNanos { }
        runCatching { focus.requestFocus() }
    }
    BackHandler(enabled = visible) { onClose() }

    fun choose(label: String, picked: String) {
        pending = when (label) {
            "类型" -> pending.copy(type = picked.takeIf { it != "全部" })
            "地区" -> pending.copy(area = picked.takeIf { it != "全部" })
            "年份" -> pending.copy(year = yearOf(picked))
            else -> pending.copy(
                order = CinemaOrder.entries.firstOrNull { it.label == picked } ?: CinemaOrder.Latest,
            )
        }
    }

    fun runAction(index: Int) {
        when (index) {
            0 -> {
                // 重置这一栏的四类条件：地区也一起回「全部」。
                pending = CinemaFilter()
                zone = 0
                option = 0
                feedback = "已清空条件 · 按「完成」生效"
            }
            1 -> {
                onApplyAll(pending)
                feedback = "已把当前条件同步到所有栏目"
            }
            else -> {
                onApply(pending)
                onClose()
            }
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .focusRequester(focus)
            .focusable()
            .onPreviewKeyEvent { event ->
                if (!visible) return@onPreviewKeyEvent false
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                val group = groups.getOrNull(zone)
                when (event.key) {
                    Key.Back -> { onClose(); true }
                    Key.DirectionUp -> {
                        if (zone > 0) {
                            zone -= 1
                            if (zone < groups.size) option = 0
                        } else {
                            onExitUp()
                        }
                        true
                    }
                    Key.DirectionDown -> {
                        if (zone < actionZone) {
                            zone += 1
                            if (zone < groups.size) option = 0
                        }
                        true
                    }
                    Key.DirectionLeft -> {
                        when (zone) {
                            in groups.indices -> {
                                option = (option - 1).coerceAtLeast(0)
                                // 年份是刻度尺：左右拨一格就立刻写进待生效条件。
                                if (group?.label == "年份") group.options.getOrNull(option)?.let { choose("年份", it) }
                            }
                            else -> actionIndex = (actionIndex - 1).coerceAtLeast(0)
                        }
                        true
                    }
                    Key.DirectionRight -> {
                        when (zone) {
                            in groups.indices -> {
                                option = (option + 1).coerceAtMost((group?.options?.lastIndex ?: 0))
                                if (group?.label == "年份") group.options.getOrNull(option)?.let { choose("年份", it) }
                            }
                            else -> actionIndex = (actionIndex + 1).coerceAtMost(2)
                        }
                        true
                    }
                    Key.DirectionCenter, Key.Enter -> {
                        when (zone) {
                            in groups.indices -> {
                                val picked = group?.options?.getOrNull(option)
                                if (picked != null) {
                                    choose(group.label, picked)
                                    // 这一类没筛（停在「全部」）就直接进下一类。
                                    if (picked == "全部" && zone < groups.lastIndex) {
                                        zone += 1
                                        option = 0
                                    }
                                }
                            }
                            else -> runAction(actionIndex)
                        }
                        true
                    }
                    else -> false
                }
            },
    ) {
        TvSideDrawer(visible = visible, width = TvPanelWidth, padding = 20.dp, onClose = onClose) {
            Column(Modifier.fillMaxSize()) {
                Row(verticalAlignment = Alignment.Bottom) {
                    Text("放映机", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = palette.text)
                    Text("  筛选台 · 只作用在 $channelLabel", fontSize = 11.sp, color = palette.text3)
                }
                Text(
                    groups.joinToString(" / ") { it.label } + " · 改完按「完成」才生效",
                    fontSize = 10.sp,
                    color = palette.text3,
                    modifier = Modifier.padding(top = 4.dp),
                )
                if (feedback.isNotBlank()) {
                    Text(
                        feedback,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = palette.accent,
                        modifier = Modifier.padding(top = 6.dp),
                    )
                }
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
                    groups.forEachIndexed { groupIndex, group ->
                        // 组一大就把下面几组顶出屏幕，焦点换组时把这组滚进来。
                        Box(Modifier.bringIntoViewRequester(bringReqs[groupIndex])) {
                            if (group.label == "年份") {
                                YearRuler(
                                    options = group.options,
                                    chosen = group.chosen,
                                    focused = zone == groupIndex,
                                    optionIndex = if (zone == groupIndex) option else -1,
                                    onClick = { index ->
                                        zone = groupIndex
                                        option = index
                                        group.options.getOrNull(index)?.let { choose("年份", it) }
                                    },
                                )
                            } else {
                                FilterChipRow(
                                    title = group.label,
                                    options = group.options,
                                    chosen = group.chosen,
                                    focused = zone == groupIndex,
                                    optionIndex = if (zone == groupIndex) option else -1,
                                    onClick = { index ->
                                        zone = groupIndex
                                        option = index
                                        group.options.getOrNull(index)?.let { choose(group.label, it) }
                                    },
                                )
                            }
                        }
                    }
                    Spacer(Modifier.height(10.dp))
                    Text(
                        "待生效 · " + listOfNotNull(
                            pending.area?.let { "地区 $it" },
                            pending.type?.let { "类型 $it" },
                            pending.year?.let { "$it 年" },
                            "排序 ${pending.order.label}",
                        ).joinToString(" / "),
                        fontSize = 9.5.sp,
                        color = palette.accent,
                    )
                }
                PanelActionRow(
                    labels = listOf("重置", "套用到全部栏目", "完成"),
                    focused = zone == 4,
                    index = actionIndex,
                    onIndex = { zone = 4; actionIndex = it },
                    onRun = { runAction(it) },
                )
            }
        }
    }
}

// MARK: 小组件

@Composable
private fun PanelGroup(title: String, caption: String, content: @Composable () -> Unit) {
    val palette = LocalTvPalette.current
    Column(Modifier.padding(top = 14.dp)) {
        Row(verticalAlignment = Alignment.Bottom) {
            Text(title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            if (caption.isNotBlank()) Text("  $caption", fontSize = 10.sp, color = palette.text3)
        }
        Spacer(Modifier.height(8.dp))
        content()
    }
}

/// 自动换行的 chip 组：按文字宽度平铺，不再按固定 4 列拉满面板。
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun FlowChips(
    labels: List<String>,
    selectedIndex: Int,
    focused: Boolean,
    grabbedIndex: Int = -1,
    highlight: (Int) -> Boolean,
    trailingPlus: Boolean = false,
    onClick: (Int) -> Unit,
) {
    val palette = LocalTvPalette.current
    androidx.compose.foundation.layout.FlowRow(
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        labels.forEachIndexed { index, label ->
            val isFocused = focused && index == selectedIndex
            val isGrabbed = index == grabbedIndex
            val chosen = highlight(index)
            Text(
                if (trailingPlus) "$label  +" else label,
                fontSize = 11.sp,
                fontWeight = if (isFocused || isGrabbed) FontWeight.SemiBold else FontWeight.Normal,
                color = when {
                    isGrabbed || isFocused -> palette.bg
                    chosen -> palette.accent
                    else -> palette.text2
                },
                maxLines = 1,
                modifier = Modifier
                    .graphicsLayer {
                        if (isGrabbed) {
                            scaleX = 1.08f
                            scaleY = 1.08f
                            translationY = -2.dp.toPx()
                        }
                    }
                    .background(
                        when {
                            isGrabbed || isFocused -> palette.accent
                            chosen -> palette.accentSoft
                            else -> palette.surface
                        },
                        RoundedCornerShape(7.dp),
                    )
                    .border(
                        if (isGrabbed || isFocused || chosen) 2.dp else 1.dp,
                        if (isGrabbed || isFocused || chosen) palette.accent else palette.line,
                        RoundedCornerShape(7.dp),
                    )
                    .tapOnly { onClick(index) }
                    .padding(horizontal = 10.dp, vertical = 5.dp),
            )
        }
    }
}

/// 筛选抽屉的一行：左边固定组名 + 当前值，右边按内容宽度平铺小胶囊。
/// 词都很短（大陆 / 动作 / 2025），不再拉满一行留一截空白。
@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
private fun FilterChipRow(
    title: String,
    options: List<String>,
    chosen: String,
    focused: Boolean,
    optionIndex: Int,
    onClick: (Int) -> Unit,
) {
    val palette = LocalTvPalette.current
    Row(
        Modifier.fillMaxWidth().padding(top = 12.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Column(Modifier.width(52.dp)) {
            Text(
                title,
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (focused) palette.accent else palette.text,
            )
            Text(
                chosen,
                fontSize = 9.sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        androidx.compose.foundation.layout.FlowRow(
            modifier = Modifier.weight(1f),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            options.forEachIndexed { index, label ->
                val isFocused = focused && index == optionIndex
                val picked = label == chosen
                Text(
                    label,
                    fontSize = 11.sp,
                    fontWeight = if (isFocused || picked) FontWeight.SemiBold else FontWeight.Normal,
                    color = when {
                        isFocused -> palette.bg
                        picked -> palette.accent
                        else -> palette.text2
                    },
                    maxLines = 1,
                    modifier = Modifier
                        .background(
                            when {
                                isFocused -> palette.accent
                                picked -> palette.accentSoft
                                else -> palette.surface
                            },
                            RoundedCornerShape(7.dp),
                        )
                        .border(
                            if (isFocused || picked) 2.dp else 1.dp,
                            if (isFocused || picked) palette.accent else palette.line,
                            RoundedCornerShape(7.dp),
                        )
                        .tapOnly { onClick(index) }
                        .padding(horizontal = 10.dp, vertical = 5.dp),
                )
            }
        }
    }
}

/// 年份做成一把横向刻度尺：中间是当前档，左右各露几档，拨到哪格就是哪年。
@Composable
private fun YearRuler(
    options: List<String>,
    chosen: String,
    focused: Boolean,
    optionIndex: Int,
    onClick: (Int) -> Unit,
) {
    val palette = LocalTvPalette.current
    val chosenIndex = options.indexOf(chosen).coerceAtLeast(0)
    val active = if (focused && optionIndex >= 0) optionIndex else chosenIndex
    val span = 9
    val start = (active - span / 2).coerceIn(0, (options.size - span).coerceAtLeast(0))
    val visible = options.drop(start).take(span)
    Row(
        Modifier.fillMaxWidth().padding(top = 12.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Column(Modifier.width(52.dp)) {
            Text(
                "年份",
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (focused) palette.accent else palette.text,
            )
            Text(
                chosen,
                fontSize = 9.sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Column(Modifier.weight(1f)) {
            // 刻度：中间那格最高并着强调色，左右按距离递减。
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
                visible.forEachIndexed { column, label ->
                    val index = start + column
                    val isActive = index == active
                    val picked = label == chosen
                    val distance = kotlin.math.abs(index - active)
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .tapOnly { onClick(index) },
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Box(
                            Modifier
                                .width(if (isActive) 2.dp else 1.dp)
                                .height(
                                    when {
                                        isActive -> 18.dp
                                        distance == 1 -> 11.dp
                                        else -> 7.dp
                                    },
                                )
                                .background(
                                    when {
                                        isActive -> palette.accent
                                        picked -> palette.accent.copy(alpha = 0.7f)
                                        distance <= 1 -> palette.lineStrong
                                        else -> palette.line
                                    },
                                    RoundedCornerShape(1.dp),
                                ),
                        )
                        Text(
                            label,
                            fontSize = 8.5.sp,
                            fontWeight = if (isActive || picked) FontWeight.SemiBold else FontWeight.Normal,
                            color = when {
                                isActive -> palette.accent
                                picked -> palette.text2
                                else -> palette.text3
                            },
                            maxLines = 1,
                            modifier = Modifier.padding(top = 3.dp),
                        )
                    }
                }
            }
            Box(
                Modifier
                    .fillMaxWidth()
                    .padding(top = 2.dp)
                    .height(1.dp)
                    .background(palette.line),
            )
            Text(
                if (focused) "← → 拨刻度 · 拨到「全部」不筛年份" else "共 ${options.size} 档",
                fontSize = 8.sp,
                color = palette.text3,
                modifier = Modifier.padding(top = 4.dp),
            )
        }
    }
}

@Composable
private fun PanelOption(
    title: String,
    caption: String,
    focused: Boolean,
    chosen: Boolean,
    width: androidx.compose.ui.unit.Dp = 150.dp,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    Column(
        Modifier
            .width(width)
            .background(if (chosen) palette.accentSoft else palette.surface, RoundedCornerShape(9.dp))
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) palette.accent else palette.line,
                RoundedCornerShape(9.dp),
            )
            .tapOnly(onClick)
            .padding(horizontal = 10.dp, vertical = 8.dp),
    ) {
        Text(title, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
        Text(caption, fontSize = 9.sp, color = palette.text3, modifier = Modifier.padding(top = 2.dp))
    }
}