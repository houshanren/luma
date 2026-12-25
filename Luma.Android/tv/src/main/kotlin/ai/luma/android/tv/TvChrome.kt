package ai.luma.android.tv

/// 主壳的顶栏与侧栏：三种排布共用同一套导航项，选中态带滑动高亮。

import ai.luma.android.tv.data.*
import ai.luma.android.tv.live.*
import ai.luma.android.tv.player.*
import ai.luma.android.tv.settings.*
import ai.luma.android.tv.theme.*
import ai.luma.android.tv.search.TvGlobalSearchPage
import ai.luma.android.tv.onboarding.*
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Animation
import androidx.compose.material.icons.outlined.Apps
import androidx.compose.material.icons.outlined.ChildCare
import androidx.compose.material.icons.outlined.ChildFriendly
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.LiveTv
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material.icons.outlined.Newspaper
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Photo
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.QueueMusic
import androidx.compose.material.icons.outlined.RecordVoiceOver
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.SettingsRemote
import androidx.compose.material.icons.outlined.SmartDisplay
import androidx.compose.material.icons.outlined.SportsEsports
import androidx.compose.material.icons.outlined.SportsSoccer
import androidx.compose.material.icons.outlined.StarBorder
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.VideoLibrary
import androidx.compose.material.icons.outlined.Wifi
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import ai.luma.android.core.AssetSummary
import ai.luma.android.core.DeviceKind
import ai.luma.android.core.HostInfo
import ai.luma.android.core.HostSession
import ai.luma.android.core.ThumbCache
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import java.util.Locale

/// 顶栏占的高度：搜索 / 源管理这两个抽屉从这条线以下开始，
/// 打开时上面那排频道仍然露着，不再整屏压死。
/// 压到 44：上下各 5dp 内边距 + 34dp 的栏目胶囊，正好是顶栏量出来的高度，
/// 内容从这条线以下开始，中间不再多出一道空白。
internal val TvTopBarHeight = 44.dp

@Composable
internal fun TopBarOverlay(visible: Boolean, modifier: Modifier, content: @Composable () -> Unit) {
    androidx.compose.animation.AnimatedVisibility(
        visible = visible,
        enter = slideInVertically { -it } + fadeIn(),
        exit = slideOutVertically { -it } + fadeOut(),
        modifier = modifier,
    ) {
        content()
    }
}

/// 侧栏排布：窄窄一条，图标 + 竖排文字，右键进入内容区。
@Composable
internal fun TvSideRail(
    selected: TvSection,
    sections: List<TvSection>,
    paired: Boolean,
    meFocus: FocusRequester,
    contentFocus: FocusRequester,
    focusTabSignal: Int = 0,
    /// 影院栏目「聚焦即切」：焦点落到哪一项，内容区就跟着换。
    autoSwitchOnFocus: Boolean = false,
    onFocusSwitch: (TvSection) -> Unit = {},
    onSelect: (TvSection) -> Unit,
    onMe: () -> Unit,
    onSearch: () -> Unit,
    /// 影院模式：源 / 频道 / 筛选 也收在导轨里（顶栏形态放在最左侧的同一组图标）。
    onSources: (() -> Unit)? = null,
    onChannels: (() -> Unit)? = null,
    /// 频道入口的文案：在线影院叫「频道」，本地影院叫「栏目」。
    channelsLabel: String = "频道",
    onFilters: (() -> Unit)? = null,
    /// 影院筛选生效中：筛选键上挂小圆点，长按清空。
    filterSummary: String? = null,
    onClearFilter: (() -> Unit)? = null,
    /// 侧栏自由排序：和顶栏同一套手势——长按 OK 抓起、上下挪位、OK 落地、返回还原。
    /// 只给影院模式接线；其它模式传 null 就退回「只切栏目」。
    onMoveTab: ((TvSection, Int) -> Unit)? = null,
    onCommitTabs: (() -> Unit)? = null,
    onRestoreTabs: ((List<TvSection>) -> Unit)? = null,
    /// 抽屉里按「上」回到导轨：落回刚才打开它的那一颗（0 源 / 1 频道 / 2 筛选 / 3 搜索）。
    entryJumpSignal: Int = 0,
    entryJumpIndex: Int = 0,
    /// 哪个入口正开着面板（-1 = 没有）：开着时激活钉在它身上，栏目同时退回普通样式。
    pinnedEntry: Int = -1,
    /// 「我的」面板开着：头像保持激活。
    pinnedMe: Boolean = false,
) {
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    // 栏目一个 FocusRequester：排序挪位后节点身份不变，焦点自己跟着栏目走。
    val requesters = remember { mutableMapOf<TvSection, FocusRequester>() }
    fun requesterOf(section: TvSection): FocusRequester =
        requesters.getOrPut(section) { FocusRequester() }
    val sortable = onMoveTab != null
    var centerDown by remember { mutableStateOf(false) }
    var hotSection by remember { mutableStateOf<TvSection?>(null) }
    // 和顶栏同一条规矩：焦点在哪一栏，就只有哪一栏亮；selected 会慢半拍，不能拿它画激活。
    var focusedSection by remember { mutableStateOf<TvSection?>(null) }
    var grabbed by remember { mutableStateOf<TvSection?>(null) }
    var orderBackup by remember { mutableStateOf<List<TvSection>>(emptyList()) }

    fun grab(section: TvSection) {
        orderBackup = sections
        grabbed = section
    }

    fun shift(delta: Int) {
        val current = grabbed ?: return
        val from = sections.indexOf(current)
        if (from < 0) return
        val to = (from + delta).coerceIn(0, sections.lastIndex)
        if (to != from) onMoveTab?.invoke(current, to)
    }

    // 长按 OK：按住超过 460ms 抓手才落下。短按仍按 KeyUp 当作选中。
    LaunchedEffect(centerDown) {
        if (!centerDown) return@LaunchedEffect
        kotlinx.coroutines.delay(460)
        if (centerDown && grabbed == null && sortable) {
            hotSection?.let { grab(it) }
        }
    }
    val searchFocus = remember { FocusRequester() }
    val sourceFocus = remember { FocusRequester() }
    val channelFocus = remember { FocusRequester() }
    val filterFocus = remember { FocusRequester() }
    var meFocused by remember { mutableStateOf(false) }
    var searchFocused by remember { mutableStateOf(false) }

    // 侧栏的合并跑马灯：和顶栏同一套相位，整条导轨只跑一条动画。
    val sideGlow = rememberInfiniteTransition(label = "side-merge")
    val sideSweep by sideGlow.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1_300, easing = LinearEasing), RepeatMode.Restart),
        label = "side-merge-sweep",
    )

    // 栏目往下走的第一站：有源 / 频道 / 筛选就先落它们，没有就直接到搜索。
    fun focusBelowTabs() {
        when {
            onSources != null -> runCatching { sourceFocus.requestFocus() }
            onChannels != null -> runCatching { channelFocus.requestFocus() }
            onFilters != null -> runCatching { filterFocus.requestFocus() }
            else -> runCatching { searchFocus.requestFocus() }
        }
    }

    fun focusLastSection() {
        sections.lastOrNull()?.let { runCatching { requesterOf(it).requestFocus() } }
    }

    LaunchedEffect(focusTabSignal) {
        if (focusTabSignal > 0) {
            runCatching { requesterOf(selected).requestFocus() }
        }
    }
    // 抽屉里按「上」退回导轨：落回刚才打开它的那一颗图标。
    LaunchedEffect(entryJumpSignal) {
        if (entryJumpSignal <= 0) return@LaunchedEffect
        // 和顶栏同一条规矩：焦点交还就立刻落，别等。等的那一段空档里没有焦点，
        // 系统会把光标丢给最近的栏目 tab，看起来就是「先落到推荐再回入口」。
        val target = when (entryJumpIndex) {
            0 -> if (onSources != null) sourceFocus else searchFocus
            1 -> if (onChannels != null) channelFocus else searchFocus
            2 -> if (onFilters != null) filterFocus else searchFocus
            else -> searchFocus
        }
        runCatching { target.requestFocus() }
    }

    Column(
        Modifier
            .width(116.dp)
            .fillMaxHeight()
            .background(palette.surface)
            .border(width = 1.dp, color = palette.line)
            .padding(vertical = 16.dp, horizontal = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            if (paired) "已连接" else "未连接",
            fontSize = 9.sp,
            color = if (paired) palette.text3 else palette.accent,
            modifier = Modifier.padding(top = 2.dp, bottom = 12.dp),
        )
        Column(
            Modifier
                .weight(1f)
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                // 排序态在父层收键：栏目正在挪位，方向键不该再带走焦点。
                .onPreviewKeyEvent { event ->
                    if (grabbed == null) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionUp -> {
                            if (event.type == KeyEventType.KeyDown) shift(-1)
                            true
                        }

                        Key.DirectionDown -> {
                            if (event.type == KeyEventType.KeyDown) shift(1)
                            true
                        }

                        Key.DirectionCenter, Key.Enter -> {
                            if (event.type == KeyEventType.KeyUp) {
                                centerDown = false
                                grabbed = null
                                onCommitTabs?.invoke()
                            }
                            true
                        }

                        Key.Back -> {
                            if (event.type == KeyEventType.KeyDown) {
                                centerDown = false
                                onRestoreTabs?.invoke(orderBackup)
                                grabbed = null
                            }
                            true
                        }

                        else -> event.type == KeyEventType.KeyDown
                    }
                },
            verticalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            sections.forEachIndexed { index, item ->
                key(item) {
                    SideNavItem(
                        label = item.label,
                        count = TvCinemaCounts.of(item),
                        // 侧栏同样只有一颗能亮：入口 / 我的面板开着时，栏目退回普通样式。
                        selected = item == (focusedSection ?: selected) &&
                            (focusedSection != null || (pinnedEntry < 0 && !pinnedMe)),
                        merging = TvCinemaMerging.of(item) != null && pinnedEntry < 0 && !pinnedMe,
                        mergeSweep = sideSweep,
                        grabbed = item == grabbed,
                        autoSwitchOnFocus = autoSwitchOnFocus,
                        onFocusSwitch = { onFocusSwitch(item) },
                        onFocus = { focused ->
                            hotSection = if (focused) item else hotSection?.takeIf { it != item }
                            focusedSection = if (focused) item else focusedSection?.takeIf { it != item }
                        },
                        focusRequester = requesterOf(item),
                        onUp = {
                            sections.getOrNull(index - 1)?.let { runCatching { requesterOf(it).requestFocus() } }
                        },
                        onDown = {
                            val next = sections.getOrNull(index + 1)
                            if (next != null) runCatching { requesterOf(next).requestFocus() } else focusBelowTabs()
                        },
                        onRight = { runCatching { contentFocus.requestFocus() } },
                        onLeft = { },
                        onSelect = { onSelect(item) },
                        onCenterDown = { if (grabbed == null) centerDown = true },
                        onCenterUp = {
                            centerDown = false
                            val current = grabbed
                            when {
                                current == null -> onSelect(item)
                                current == item -> {
                                    grabbed = null
                                    onCommitTabs?.invoke()
                                }
                            }
                        },
                    )
                }
            }
        }
        // 排序提示：固定占一行，避免出现 / 消失时把鱼骨图顶得跳一下。
        if (sortable) {
            Text(
                when {
                    grabbed != null -> "↑↓ 挪位 · OK 落地"
                    hotSection != null -> "长按 OK 排序"
                    else -> " "
                },
                fontSize = (8 * fs).sp,
                color = if (grabbed != null) palette.accent else palette.text3,
                maxLines = 1,
                modifier = Modifier.fillMaxWidth().padding(top = 6.dp),
            )
        }
        if (onSources != null || onChannels != null || onFilters != null) {
            Spacer(Modifier.height(8.dp))
            if (onSources != null) {
                RailIconButton(
                    icon = Icons.Outlined.Storage,
                    label = "源",
                    focusRequester = sourceFocus,
                    pinned = pinnedEntry == 0,
                    onUp = { focusLastSection() },
                    onDown = {
                        when {
                            onChannels != null -> runCatching { channelFocus.requestFocus() }
                            onFilters != null -> runCatching { filterFocus.requestFocus() }
                            else -> runCatching { searchFocus.requestFocus() }
                        }
                    },
                    onRight = { runCatching { contentFocus.requestFocus() } },
                    onClick = onSources,
                )
                Spacer(Modifier.height(6.dp))
            }
            if (onChannels != null) {
                RailIconButton(
                    icon = Icons.Outlined.Apps,
                    label = channelsLabel,
                    focusRequester = channelFocus,
                    pinned = pinnedEntry == 1,
                    onUp = {
                        if (onSources != null) runCatching { sourceFocus.requestFocus() }
                        else focusLastSection()
                    },
                    onDown = {
                        if (onFilters != null) runCatching { filterFocus.requestFocus() }
                        else runCatching { searchFocus.requestFocus() }
                    },
                    onRight = { runCatching { contentFocus.requestFocus() } },
                    onClick = onChannels,
                )
                Spacer(Modifier.height(6.dp))
            }
            if (onFilters != null) {
                RailIconButton(
                    icon = Icons.Outlined.Tune,
                    label = filterSummary?.let { "筛选 · $it" } ?: "筛选",
                    focusRequester = filterFocus,
                    pinned = pinnedEntry == 2,
                    badge = filterSummary != null,
                    onLongClick = onClearFilter,
                    onUp = {
                        when {
                            onChannels != null -> runCatching { channelFocus.requestFocus() }
                            onSources != null -> runCatching { sourceFocus.requestFocus() }
                            else -> focusLastSection()
                        }
                    },
                    onDown = { runCatching { searchFocus.requestFocus() } },
                    onRight = { runCatching { contentFocus.requestFocus() } },
                    onClick = onFilters,
                )
                Spacer(Modifier.height(6.dp))
            }
        }
        Box(
            Modifier
                .size(34.dp)
                .focusRequester(searchFocus)
                .onFocusChanged { searchFocused = it.isFocused }
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionUp -> {
                            focusLastSection()
                            true
                        }

                        Key.DirectionDown -> {
                            meFocus.requestFocus()
                            true
                        }

                        else -> false
                    }
                }
                .clip(CircleShape)
                .background(if (searchFocused || pinnedEntry == 3) palette.accentSoft else palette.surface2)
                .border(
                    width = if (searchFocused || pinnedEntry == 3) 1.5.dp else 0.dp,
                    color = if (searchFocused || pinnedEntry == 3) palette.accent else Color.Transparent,
                    shape = CircleShape,
                )
                .clickable(
                    indication = null,
                    interactionSource = remember { MutableInteractionSource() },
                    onClick = onSearch,
                ),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Outlined.Search,
                contentDescription = "搜索",
                tint = if (searchFocused || pinnedEntry == 3) palette.accent else palette.text2,
                modifier = Modifier.size(17.dp),
            )
        }
        Spacer(Modifier.height(6.dp))
        Box(
            Modifier
                .size(34.dp)
                .focusRequester(meFocus)
                .onFocusChanged {
                    meFocused = it.isFocused
                }
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionUp -> {
                            searchFocus.requestFocus()
                            true
                        }
                        else -> false
                    }
                }
                .clip(CircleShape)
                // 和左入口、栏目同一套「激活」样式：实底 + 反色图标，不再用浅底+描边的另一种写法。
                .background(if (meFocused || pinnedMe) palette.accent else palette.surface2)
                .border(
                    width = if (meFocused || pinnedMe) 1.5.dp else 0.dp,
                    color = if (meFocused || pinnedMe) palette.accent else Color.Transparent,
                    shape = CircleShape,
                )
                .clickable(
                    indication = null,
                    interactionSource = remember { MutableInteractionSource() },
                    onClick = onMe,
                ),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Outlined.Person,
                contentDescription = "我的",
                tint = if (meFocused || pinnedMe) palette.accentInk else palette.text2,
                modifier = Modifier.size(17.dp),
            )
        }
    }
}

/// 侧栏里的圆形功能键（频道 / 筛选）：和搜索、我的同一套观感，只是多了上下走位。
@Composable
private fun RailIconButton(
    icon: ImageVector,
    label: String,
    focusRequester: FocusRequester,
    /// 面板正开在这一颗上：焦点已经进面板，这里仍要画成激活。
    pinned: Boolean = false,
    /// 筛选生效中：图标右上角一颗小圆点。
    badge: Boolean = false,
    /// 长按 OK 的第二个动作（筛选：清空）。
    onLongClick: (() -> Unit)? = null,
    onUp: () -> Unit,
    onDown: () -> Unit,
    onRight: () -> Unit,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    var focused by remember { mutableStateOf(false) }
    // 长按：按下时开计时，抬起还没到 520ms 才算普通点击。
    var held by remember { mutableStateOf(false) }
    var longFired by remember { mutableStateOf(false) }
    LaunchedEffect(held) {
        if (!held) return@LaunchedEffect
        val action = onLongClick ?: return@LaunchedEffect
        kotlinx.coroutines.delay(520)
        if (held && !longFired) {
            longFired = true
            action()
        }
    }
    Box(
        Modifier
            .size(34.dp)
            .focusRequester(focusRequester)
            .onFocusChanged { focused = it.isFocused }
            .onPreviewKeyEvent { event ->
                if (event.key == Key.DirectionCenter || event.key == Key.Enter) {
                    when (event.type) {
                        KeyEventType.KeyDown ->
                            if (event.nativeKeyEvent.repeatCount == 0) {
                                held = true
                                longFired = false
                            }

                        KeyEventType.KeyUp -> {
                            if (held && !longFired) onClick()
                            held = false
                            longFired = false
                        }

                        else -> Unit
                    }
                    return@onPreviewKeyEvent true
                }
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionUp -> { onUp(); true }
                    Key.DirectionDown -> { onDown(); true }
                    Key.DirectionRight -> { onRight(); true }
                    else -> false
                }
            }
            .clip(CircleShape)
            .background(if (focused || pinned) palette.accentSoft else palette.surface2)
            .border(
                width = if (focused || pinned) 1.5.dp else 0.dp,
                color = if (focused || pinned) palette.accent else Color.Transparent,
                shape = CircleShape,
            )
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            icon,
            contentDescription = label,
            tint = if (focused || pinned) palette.accent else palette.text2,
            modifier = Modifier.size(17.dp),
        )
        if (badge) {
            Box(
                Modifier
                    .align(Alignment.TopEnd)
                    .padding(top = 6.dp, end = 7.dp)
                    .size(5.dp)
                    .clip(CircleShape)
                    .background(palette.accent),
            )
        }
    }
}

@Composable
private fun SideNavItem(
    label: String,
    count: Int = 0,
    selected: Boolean,
    /// 这一栏还在合并：整条导轨项上扫一道光，下划线式的小竖条跟着走。
    merging: Boolean = false,
    mergeSweep: Float = 0f,
    grabbed: Boolean = false,
    autoSwitchOnFocus: Boolean,
    onFocusSwitch: () -> Unit,
    focusRequester: FocusRequester,
    onUp: () -> Unit,
    onDown: () -> Unit,
    onRight: () -> Unit,
    onLeft: () -> Unit,
    onSelect: () -> Unit,
    onCenterDown: () -> Unit = {},
    onCenterUp: () -> Unit = {},
    onFocus: (Boolean) -> Unit = {},
) {
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(
        targetValue = if (grabbed) 1.08f else if (focused) 1.04f else 1f,
        animationSpec = spring(dampingRatio = 0.62f, stiffness = 720f),
        label = "side-scale",
    )
    val barHeight by animateDpAsState(if (selected) 26.dp else 0.dp, label = "side-bar")
    val background by animateColorAsState(
        when {
            focused -> palette.accent
            selected -> palette.accentSoft
            else -> Color.Transparent
        },
        label = "side-bg",
    )
    val ink by animateColorAsState(
        when {
            focused -> palette.accentInk
            selected -> palette.accent
            else -> palette.text2
        },
        label = "side-ink",
    )

    Row(
        Modifier
            .fillMaxWidth()
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .focusRequester(focusRequester)
            .onPreviewKeyEvent { event ->
                // OK / Enter 分按下与抬起：按下开始计长按，抬起才算一次短按选中。
                if (event.key == Key.DirectionCenter || event.key == Key.Enter) {
                    if (event.type == KeyEventType.KeyDown) onCenterDown() else onCenterUp()
                    return@onPreviewKeyEvent true
                }
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionUp -> { onUp(); true }
                    Key.DirectionDown -> { onDown(); true }
                    Key.DirectionRight -> { onRight(); true }
                    Key.DirectionLeft -> { onLeft(); true }
                    else -> false
                }
            }
            .border(
                width = if (grabbed) 2.dp else 0.dp,
                color = if (grabbed) palette.accent else Color.Transparent,
                shape = RoundedCornerShape(10.dp),
            )
            .onFocusChanged { state ->
                val became = state.isFocused && !focused
                focused = state.isFocused
                onFocus(state.isFocused)
                // 影院栏目：焦点走到哪，右边内容就跟到哪，不用再按一次 OK。
                if (became && autoSwitchOnFocus) onFocusSwitch()
            }
            .clip(RoundedCornerShape(10.dp))
            .background(background)
            // 合并中：一道光从整项上扫过，比只闪文字安静，也不会和焦点描边打架。
            // 扫光颜色跟着底色走：浅色界面是白底，白光扫过去什么也看不见，
            // 这里浅底改用强调色淡笔；焦点落在这一项上时底变强调色，再换回白光。
            .drawWithContent {
                drawContent()
                if (merging && size.width > 1f) {
                    val tint = when {
                        palette.dark -> Color.White.copy(alpha = 0.22f)
                        focused -> Color.White.copy(alpha = 0.32f)
                        else -> palette.accent.copy(alpha = 0.20f)
                    }
                    val band = size.width * 0.55f
                    val x = -band + (size.width + band) * mergeSweep
                    drawRect(
                        brush = Brush.horizontalGradient(
                            listOf(Color.Transparent, tint, Color.Transparent),
                            startX = x,
                            endX = x + band,
                        ),
                    )
                }
            }
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
                onClick = onSelect,
            )
            .padding(horizontal = 6.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 选中时左侧亮起一根竖条；焦点落上来时竖条变成反色，像真的「按进去」。
        Box(
            Modifier
                .width(3.dp)
                .height(barHeight)
                .clip(CircleShape)
                .background(if (focused) palette.accentInk else palette.accent),
        )
        Spacer(Modifier.width(6.dp))
        Text(
            label,
            fontSize = (16 * fs).sp,
            fontWeight = if (selected || focused) FontWeight.Medium else FontWeight.Normal,
            fontFamily = androidx.compose.ui.text.font.FontFamily.SansSerif,
            color = ink,
            maxLines = 1,
            modifier = Modifier.weight(1f),
        )
        // 片量角标：和 tab 同一个数字，数据补进来就实时变。
        if (count > 0) {
            Text(
                if (count >= 1000) "${count / 1000}k" else count.toString(),
                fontSize = (9 * fs).sp,
                color = if (focused) palette.accentInk.copy(alpha = 0.8f) else palette.accent,
                maxLines = 1,
            )
        }
    }
}

/// 顶栏：左侧入口与分类，右侧「我的」。
@Composable
internal fun TvTopBar(
    selected: TvSection,
    sections: List<TvSection>,
    compact: Boolean,
    meFocus: FocusRequester,
    contentFocus: FocusRequester,
    /// 每 +1 表示「内容区要求把焦点交回顶栏」，由顶栏自己把焦点放到当前选中项上。
    focusTabSignal: Int = 0,
    /// 影院栏目「聚焦即切」：焦点落到哪一项，下面的片单就跟着换。
    autoSwitchOnFocus: Boolean = false,
    onFocusSwitch: (TvSection) -> Unit = {},
    onSelect: (TvSection) -> Unit,
    onMe: () -> Unit,
    onSearch: () -> Unit,
    /// 影院模式：tab 左端一排入口（源 / 频道 / 筛选 / 搜索）。其它模式传 null 即可。
    onSources: (() -> Unit)? = null,
    onChannels: (() -> Unit)? = null,
    /// 频道入口的文案：在线影院叫「频道」，本地影院叫「栏目」。
    channelsLabel: String = "频道",
    onFilters: (() -> Unit)? = null,
    /// 当前栏目的筛选摘要（null = 没筛）：筛选图标上挂一颗小圆点，聚焦时展开成「筛选 · 地区 香港」。
    filterSummary: String? = null,
    /// 长按「筛选」：清空当前栏目的筛选。
    onClearFilter: (() -> Unit)? = null,
    /// 顶栏自由排序：长按 OK 抓起、左右挪位、OK 落地、返回还原。
    /// 只给影院模式接线；其它模式传 null 就退回「只切栏目」。
    onMoveTab: ((TvSection, Int) -> Unit)? = null,
    onCommitTabs: (() -> Unit)? = null,
    onRestoreTabs: ((List<TvSection>) -> Unit)? = null,
    /// 焦点是否落在顶栏里：沉浸排布据此延后自动收起，避免把正在操作的一排收掉。
    onFocusWithin: (Boolean) -> Unit = {},
    /// 面板关闭后焦点回到入口组：0 源 / 1 频道 / 2 筛选 / 3 搜索。
    entryJumpSignal: Int = 0,
    entryJumpIndex: Int = 0,
    /// 哪个入口正开着面板（-1 = 没有）：开着时「激活」钉在它身上，
    /// 下面的栏目同时退回普通样式 —— 顶栏同一时刻只有一个能亮。
    pinnedEntry: Int = -1,
    /// 「我的」面板开着：头像保持激活，栏目同样退回普通样式。
    pinnedMe: Boolean = false,
) {
    val palette = LocalTvPalette.current
    // 栏目一栏一个 FocusRequester：排序挪位后节点身份不变，焦点自己跟着栏目走。
    val requesters = remember { mutableMapOf<TvSection, FocusRequester>() }
    fun requesterOf(section: TvSection): FocusRequester =
        requesters.getOrPut(section) { FocusRequester() }
    val sortable = onMoveTab != null
    var centerDown by remember { mutableStateOf(false) }
    var hotSection by remember { mutableStateOf<TvSection?>(null) }
    var grabbed by remember { mutableStateOf<TvSection?>(null) }
    var orderBackup by remember { mutableStateOf<List<TvSection>>(emptyList()) }
    val entriesFocus = remember { FocusRequester() }
    var meFocused by remember { mutableStateOf(false) }
    // 顶栏是一整组：左入口 / 栏目 / 我的，同一时刻只允许一个「亮着」。
    // 焦点落在左入口或「我的」上时，当前栏目就不再画实底——否则看起来像同时选中了两个。
    var entriesFocused by remember { mutableStateOf(false) }
    // 焦点此刻停在哪个栏目上。顶栏只认这一个「亮」：连续左右按的时候 selected 会慢 140ms，
    // 拿 selected 画会出现两三颗同时实底（残影），以焦点为准永远只有一颗。
    var focusedSection by remember { mutableStateOf<TvSection?>(null) }
    // 顶栏右侧常驻时间：原来的「长按 OK 排序」提示太吵，只在真正抓起栏目时才临时顶替。
    val clockFormatter = remember { DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA) }
    var clock by remember { mutableStateOf(LocalTime.now().format(clockFormatter)) }
    LaunchedEffect(Unit) {
        while (true) {
            clock = LocalTime.now().format(clockFormatter)
            kotlinx.coroutines.delay(10_000)
        }
    }

    fun grab(section: TvSection) {
        orderBackup = sections
        grabbed = section
    }

    fun shift(delta: Int) {
        val current = grabbed ?: return
        val from = sections.indexOf(current)
        if (from < 0) return
        val to = (from + delta).coerceIn(0, sections.lastIndex)
        if (to != from) onMoveTab?.invoke(current, to)
    }

    // 长按 OK：按住超过 460ms 就「抓起」当前栏目。短按仍按 KeyUp 当作选中。
    LaunchedEffect(centerDown) {
        if (!centerDown) return@LaunchedEffect
        kotlinx.coroutines.delay(460)
        if (centerDown && grabbed == null && sortable) {
            hotSection?.let { grab(it) }
        }
    }
    // 左边四个入口合成一组图标：顺序固定为「源 / 频道 / 筛选 / 搜索」。
    // 从 tab 往左进来落在最右一颗（源），再往左依次是频道、筛选、搜索。
    val entries = buildList {
        if (onSources != null) add(TopEntry(Icons.Outlined.Storage, "源", onSources))
        if (onChannels != null) add(TopEntry(Icons.Outlined.Apps, channelsLabel, onChannels))
        if (onFilters != null) {
            add(
                TopEntry(
                    icon = Icons.Outlined.Tune,
                    label = "筛选",
                    onClick = onFilters,
                    // 有筛选时挂一颗小圆点：不用展开也知道「这一屏是筛过的」。
                    badge = filterSummary != null,
                    expandedLabel = filterSummary?.let { "筛选 · $it" },
                    onLongClick = onClearFilter,
                ),
            )
        }
        add(TopEntry(Icons.Outlined.Search, "搜索", onSearch))
    }

    // 内容区按「上」到顶时把焦点交回来：由顶栏自己 requestFocus，
    // 避免跨组件共享 FocusRequester 时「已挂到别处」的静默失败。
    // tabArrivedAt：刚落到 tab 的 1.2 秒内，遥控器连发的 Up 一律吃掉（并继续续期）——
    // 否则长按回到顶栏后，多出来的重复键会立刻把焦点再甩到左端入口（看起来像「回到搜索」）。
    val tabArrivedAt = remember { java.util.concurrent.atomic.AtomicLong(0L) }
    LaunchedEffect(focusTabSignal) {
        if (focusTabSignal > 0) {
            tabArrivedAt.set(android.os.SystemClock.uptimeMillis())
            runCatching { requesterOf(selected).requestFocus() }
        }
    }

    // 冷启动的落点由焦点中枢发一次（TvBarId.Tab）：
    // 顶栏自己不再在组合时抢焦点，否则详情页返回、顶栏重新出现时会把焦点从片单抢到 tab 上。

    // 只保留一条共用的呼吸动画：10 个导航项各自跑无限动画会白白占主线程。
    val breath = rememberInfiniteTransition(label = "top-glow")
    val glow by breath.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1_900, easing = LinearEasing), RepeatMode.Reverse),
        label = "top-glow-value",
    )
    // 正在合并的栏目，名字上跑一盏灯：灯走到头就换下一个，刷完这一栏自动熄灭。
    // 也只留一条相位，10 个 tab 共用一个值。
    val mergeSweep by breath.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1_300, easing = LinearEasing), RepeatMode.Restart),
        label = "nav-merge-sweep",
    )

    // 顶栏主行。
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 左端一组入口：频道 / 筛选 / 搜索。焦点只落在这一个容器上，避免和 tab、我的互相抢。
        TopEntryCluster(
            entries = entries,
            focusRequester = entriesFocus,
            pinned = pinnedEntry,
            onFocusWithin = {
                entriesFocused = it
                onFocusWithin(it)
            },
            jumpSignal = entryJumpSignal,
            jumpIndex = entryJumpIndex,
            onRightEdge = {
                sections.firstOrNull()?.let { runCatching { requesterOf(it).requestFocus() } }
            },
            onDown = { runCatching { contentFocus.requestFocus() } },
        )
        Spacer(Modifier.width(10.dp))
        // 10 个分类 + 图标在 960dp 的电视上会超宽：整条可横向滚动，焦点移动时自动带入视口。
        Row(
            Modifier
                .weight(1f)
                .horizontalScroll(rememberScrollState())
                // 排序态在父层收键：子项正在挪位，不能让方向键再把焦点带走。
                .onPreviewKeyEvent { event ->
                    if (grabbed == null) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionLeft -> {
                            if (event.type == KeyEventType.KeyDown) shift(-1)
                            true
                        }

                        Key.DirectionRight -> {
                            if (event.type == KeyEventType.KeyDown) shift(1)
                            true
                        }

                        Key.DirectionCenter, Key.Enter -> {
                            if (event.type == KeyEventType.KeyUp) {
                                centerDown = false
                                grabbed = null
                                onCommitTabs?.invoke()
                            }
                            true
                        }

                        Key.Back -> {
                            if (event.type == KeyEventType.KeyDown) {
                                centerDown = false
                                onRestoreTabs?.invoke(orderBackup)
                                grabbed = null
                            }
                            true
                        }

                        else -> event.type == KeyEventType.KeyDown
                    }
                },
            verticalAlignment = Alignment.CenterVertically,
        ) {
            sections.forEachIndexed { index, item ->
                key(item) {
                    // 顶栏只有一个能亮：焦点在栏目上就以焦点为准；焦点不在顶栏（或面板开着）时退回 selected，
                    // 但入口 / 我的亮着时一律不亮。同一时刻最多一颗实底。
                    val barTabActive = item == (focusedSection ?: selected) &&
                        (focusedSection != null || (!entriesFocused && !meFocused &&
                            pinnedEntry < 0 && !pinnedMe))
                    TvNavItem(
                        label = item.label,
                        count = TvCinemaCounts.of(item),
                        selected = barTabActive,
                        compact = compact,
                        glow = if (barTabActive) glow else 0f,
                        merging = barTabActive && TvCinemaMerging.of(item) != null,
                        mergeSweep = mergeSweep,
                        grabbed = item == grabbed,
                        autoSwitchOnFocus = autoSwitchOnFocus,
                        onFocusSwitch = { onFocusSwitch(item) },
                        onFocus = { focused ->
                            hotSection = if (focused) item else hotSection?.takeIf { it != item }
                            focusedSection = if (focused) item else focusedSection?.takeIf { it != item }
                            onFocusWithin(focused)
                        },
                        focusRequester = requesterOf(item),
                        onLeft = {
                            val left = sections.getOrNull(index - 1)
                            if (left != null) runCatching { requesterOf(left).requestFocus() }
                            else runCatching { entriesFocus.requestFocus() }
                        },
                        onRight = {
                            val right = sections.getOrNull(index + 1)
                            if (right != null) runCatching { requesterOf(right).requestFocus() }
                            else runCatching { meFocus.requestFocus() }
                        },
                        onDown = { runCatching { contentFocus.requestFocus() } },
                        onUp = {
                            // 刚被内容区的「上」送到 tab：连发的重复键不在这里继续跳，
                            // 并且不断续期，整段长按都留在 tab 上；松手后再按才去左端入口。
                            val now = android.os.SystemClock.uptimeMillis()
                            if (now - tabArrivedAt.get() > 1_200L) {
                                runCatching { entriesFocus.requestFocus() }
                            } else {
                                tabArrivedAt.set(now)
                            }
                        },
                        onCenterDown = {
                            if (grabbed == null) centerDown = true
                        },
                        onCenterUp = {
                            centerDown = false
                            val current = grabbed
                            when {
                                current == null -> onSelect(item)
                                current == item -> {
                                    grabbed = null
                                    onCommitTabs?.invoke()
                                }
                            }
                        },
                    )
                }
            }
        }
        // 右侧常驻时间；只有抓起栏目排序时才临时换成挪位提示。
        Text(
            if (grabbed != null) "← → 挪位 · OK 落地" else clock,
            fontSize = (11 * LocalTvFontScale.current).sp,
            color = if (grabbed != null) palette.accent else palette.text3,
            maxLines = 1,
            modifier = Modifier.padding(start = 8.dp),
        )
        Spacer(Modifier.width(8.dp))
        Box(
            Modifier
                .size(34.dp)
                .focusRequester(meFocus)
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionLeft -> {
                            // 左边最近的邻居是最后一个 tab。
                            sections.lastOrNull()?.let { runCatching { requesterOf(it).requestFocus() } }
                            true
                        }

                        Key.DirectionDown -> {
                            runCatching { contentFocus.requestFocus() }
                            true
                        }

                        else -> false
                    }
                }
                .onFocusChanged {
                    meFocused = it.isFocused
                    onFocusWithin(it.isFocused)
                }
                .clip(CircleShape)
                // 和左入口、栏目同一套「激活」样式：实底 + 反色图标。
                // 面板开着时焦点已经进面板，这里仍按 pinnedMe 保持亮着。
                .background(if (meFocused || pinnedMe) palette.accent else palette.surface2)
                .border(
                    width = if (meFocused || pinnedMe) 1.5.dp else 0.dp,
                    color = if (meFocused || pinnedMe) palette.accent else Color.Transparent,
                    shape = CircleShape,
                )
                .clickable(
                    indication = null,
                    interactionSource = remember { MutableInteractionSource() },
                    onClick = onMe,
                ),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Outlined.Person,
                contentDescription = "我的",
                tint = if (meFocused || pinnedMe) palette.accentInk else palette.text2,
                modifier = Modifier.size(17.dp),
            )
        }
    }
}

/// 顶栏左端的三入口（频道 / 筛选 / 搜索）：合成一个图标胶囊。
/// 焦点只落在整组上，左右在组内走，右端再交给第一个 tab——不和 tab、我的互相抢。
/// 常态只画图标；焦点落到哪一颗，那一颗就展开小字（频道 / 筛选 / 搜索），一眼知道按下去是什么。
private data class TopEntry(
    val icon: ImageVector,
    val label: String,
    val onClick: () -> Unit,
    /// 图标右上角挂一颗小圆点：筛选正在生效。
    val badge: Boolean = false,
    /// 聚焦展开时用的长文案（「筛选 · 地区 香港」），没传就用 label。
    val expandedLabel: String? = null,
    /// 长按 OK 的第二个动作（筛选：清空）。
    val onLongClick: (() -> Unit)? = null,
)

@Composable
private fun TopEntryCluster(
    entries: List<TopEntry>,
    focusRequester: FocusRequester,
    onFocusWithin: (Boolean) -> Unit = {},
    /// 哪个入口正开着面板（-1 = 没有）：面板开着时焦点已经进面板，
    /// 但顶栏仍要把这一颗画成激活，否则看起来像「点了源、亮的却是推荐」。
    pinned: Int = -1,
    /// 面板收起后把焦点送回某一颗入口：每 +1 生效一次，index 0 源 / 1 频道 / 2 筛选 / 3 搜索。
    jumpSignal: Int = 0,
    jumpIndex: Int = 0,
    onRightEdge: () -> Unit,
    onDown: () -> Unit,
) {
    val palette = LocalTvPalette.current
    var focused by remember { mutableStateOf(false) }
    var index by remember { mutableIntStateOf(0) }
    // 长按 OK：按下时记一笔，只有筛选那颗挂了长按动作（清空筛选）。
    // 只认第一次按下，遥控器按住不放连发的 repeat 不重复触发。
    var centerHeld by remember { mutableStateOf(false) }
    var longFired by remember { mutableStateOf(false) }
    LaunchedEffect(centerHeld, index) {
        if (!centerHeld) return@LaunchedEffect
        val action = entries.getOrNull(index)?.onLongClick ?: return@LaunchedEffect
        kotlinx.coroutines.delay(520)
        if (centerHeld && !longFired) {
            longFired = true
            action()
        }
    }
    // 形态切换时入口数量会变（影院 3 个 / 图库 1 个），把光标收回有效范围。
    LaunchedEffect(entries.size) {
        index = index.coerceAtMost((entries.size - 1).coerceAtLeast(0))
    }
    // 抽屉从上面退回顶栏时，落点就是刚才打开它的那一颗。
    LaunchedEffect(jumpSignal) {
        if (jumpSignal > 0 && entries.isNotEmpty()) {
            index = jumpIndex.coerceIn(0, entries.lastIndex)
            // 立刻落，不要再等：抽屉会在滑出后多留一会儿才卸载，
            // 等的那 150ms 里焦点没人接，会被系统丢给最近的栏目 tab（看起来就是「先闪到推荐」）。
            // 落空再补两次：抽屉那边刚卸载时，这一组可能还没参与焦点树。
            repeat(3) {
                runCatching { focusRequester.requestFocus() }
                if (focused) return@LaunchedEffect
                kotlinx.coroutines.delay(80)
            }
        }
    }
    Row(
        Modifier
            .focusRequester(focusRequester)
            // onFocusChanged 要在 focusable 之前：写在后面观察不到这个节点的焦点。
            .onFocusChanged { state ->
                focused = state.isFocused
                // 离开这一组时把光标收回第一颗（源）：
                // 以前收回最右一颗（搜索），内容区连按「上」回顶后焦点常常落到搜索上，很突兀。
                if (!state.isFocused) index = 0
                onFocusWithin(state.isFocused)
            }
            .focusable()
            .onPreviewKeyEvent { event ->
                // OK / Enter 要等抬起才算点击（长按先被计时器接走），所以它不能走下面那条
                // 「非 KeyDown 直接放行」的早退，否则 KeyUp 永远到不了这里，点开面板就失效。
                if (event.key == Key.DirectionCenter || event.key == Key.Enter) {
                    when (event.type) {
                        KeyEventType.KeyDown -> {
                            if (event.nativeKeyEvent.repeatCount == 0) {
                                centerHeld = true
                                longFired = false
                            }
                        }
                        KeyEventType.KeyUp -> {
                            if (centerHeld && !longFired) entries.getOrNull(index)?.onClick?.invoke()
                            centerHeld = false
                            longFired = false
                        }
                        else -> Unit
                    }
                    return@onPreviewKeyEvent true
                }
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionLeft -> {
                        index = (index - 1).coerceAtLeast(0)
                        true
                    }

                    Key.DirectionRight -> {
                        if (index < entries.lastIndex) index += 1 else onRightEdge()
                        true
                    }

                    Key.DirectionDown -> {
                        onDown()
                        true
                    }

                    else -> false
                }
            }
            .clip(RoundedCornerShape(999.dp))
            .background(palette.surface)
            .border(
                1.dp,
                if (focused) palette.accent.copy(alpha = 0.55f) else palette.line,
                RoundedCornerShape(999.dp),
            )
            .padding(2.dp),
        horizontalArrangement = Arrangement.spacedBy(1.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        entries.forEachIndexed { entryIndex, entry ->
            val active = (focused && entryIndex == index) || entryIndex == pinned
            Row(
                Modifier
                    .height(26.dp)
                    .clip(CircleShape)
                    .background(if (active) palette.accent else Color.Transparent)
                    .clickable(
                        indication = null,
                        interactionSource = remember { MutableInteractionSource() },
                    ) {
                        index = entryIndex
                        entry.onClick()
                    },
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(Modifier.size(26.dp), contentAlignment = Alignment.Center) {
                    Icon(
                        entry.icon,
                        contentDescription = entry.label,
                        tint = if (active) palette.accentInk else palette.text2,
                        modifier = Modifier.size(14.dp),
                    )
                    // 筛选生效中：右上角一颗小圆点，收着也看得见。
                    if (entry.badge) {
                        Box(
                            Modifier
                                .align(Alignment.TopEnd)
                                .padding(top = 3.dp, end = 5.dp)
                                .size(5.dp)
                                .clip(CircleShape)
                                .background(if (active) palette.accentInk else palette.accent),
                        )
                    }
                }
                // 聚焦展开：只给当前这一颗展开小字，其余仍是纯图标，宽度只多出两个字。
                AnimatedVisibility(
                    visible = active,
                    enter = fadeIn(tween(120)) + expandHorizontally(tween(160)),
                    exit = fadeOut(tween(90)) + shrinkHorizontally(tween(120)),
                ) {
                    Text(
                        entry.expandedLabel ?: entry.label,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = palette.accentInk,
                        maxLines = 1,
                        modifier = Modifier.padding(start = 1.dp, end = 9.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun TvNavItem(
    label: String,
    count: Int = 0,
    selected: Boolean,
    compact: Boolean,
    glow: Float,
    /// 这一栏还在合并：名字上扫一道跑马灯，下划线换成走动的光点。
    merging: Boolean = false,
    mergeSweep: Float = 0f,
    grabbed: Boolean = false,
    autoSwitchOnFocus: Boolean,
    onFocusSwitch: () -> Unit,
    onFocus: (Boolean) -> Unit = {},
    focusRequester: FocusRequester,
    onLeft: () -> Unit,
    onRight: () -> Unit,
    onDown: () -> Unit,
    onUp: () -> Unit = {},
    onCenterDown: () -> Unit,
    onCenterUp: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    // 只给「抓起排序」留动画：焦点切换必须是瞬时的。
    // 之前焦点也有 scale / 颜色过渡，连着按左右时会留下两三颗还没退色的 tab（残影）。
    val scale by animateFloatAsState(
        targetValue = if (grabbed) 1.12f else 1f,
        animationSpec = spring(dampingRatio = 0.6f, stiffness = 760f),
        label = "nav-scale",
    )
    val ink = when {
        // 选中的栏目永远实底：焦点走到别的 tab 上时，它仍然一眼就是「当前这个」。
        grabbed || selected -> palette.accentInk
        focused -> palette.text
        else -> palette.text2
    }
    val background = when {
        grabbed || selected -> palette.accent
        focused -> palette.accentSoft
        else -> Color.Transparent
    }
    // 选中后一根短下划线缓慢呼吸，是「停在这里」的具象化；抓起时换成一对挪位箭头。
    val underline by animateDpAsState(if (grabbed) 30.dp else if (selected) 18.dp else 0.dp, label = "nav-underline")

    Column(
        Modifier
            .padding(horizontal = 1.dp)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
                translationY = if (grabbed) -3.dp.toPx() else 0f
                shadowElevation = if (grabbed) 14.dp.toPx() else 0f
            }
            .clip(RoundedCornerShape(9.dp))
            .background(background)
            // 合并中：一道白光从整颗 tab 上扫过（连字带底），比只在字上打光更像跑马灯。
            .drawWithContent {
                drawContent()
                // 下划线与跑马灯画在底部内边距里，不占布局高度：
                // 这样文字和左侧四个入口图标共用同一条中线，不会一个偏上、一个偏下。
                val h = 2.dp.toPx()
                val y = size.height - h - 1.dp.toPx()
                if (merging) {
                    val track = 26.dp.toPx()
                    val left = (size.width - track) / 2f
                    drawRoundRect(
                        color = ink.copy(alpha = 0.16f),
                        topLeft = Offset(left, y),
                        size = Size(track, h),
                        cornerRadius = CornerRadius(h / 2f),
                    )
                    val dot = track * 0.45f
                    drawRoundRect(
                        color = ink,
                        topLeft = Offset(left + (track - dot) * mergeSweep, y),
                        size = Size(dot, h),
                        cornerRadius = CornerRadius(h / 2f),
                    )
                } else {
                    val w = underline.toPx()
                    if (w > 0f) {
                        drawRoundRect(
                            color = ink.copy(alpha = if (focused) 0.9f else 0.65f),
                            topLeft = Offset((size.width - w) / 2f, y),
                            size = Size(w, h),
                            cornerRadius = CornerRadius(h / 2f),
                        )
                    }
                }
                if (merging && size.width > 1f) {
                    val band = size.width * 0.55f
                    val x = -band + (size.width + band) * mergeSweep
                    drawRect(
                        brush = Brush.horizontalGradient(
                            listOf(
                                Color.Transparent,
                                Color.White.copy(alpha = 0.38f),
                                Color.Transparent,
                            ),
                            startX = x,
                            endX = x + band,
                        ),
                    )
                }
            }
            .border(
                // 焦点用一圈描边表示，不再把底色刷成强调色——否则看起来像「被选中」。
                width = if (focused && !selected) 2.dp else 0.dp,
                color = if (focused && !selected) {
                    palette.accent.copy(alpha = 0.55f + glow * 0.45f)
                } else {
                    Color.Transparent
                },
                shape = RoundedCornerShape(9.dp),
            )
            .focusRequester(focusRequester)
            .onPreviewKeyEvent { event ->
                // OK / 确认：按下交给父层计时（长按抓起），抬起才算「选中」。
                if (event.key == Key.DirectionCenter || event.key == Key.Enter) {
                    if (event.type == KeyEventType.KeyDown) onCenterDown() else onCenterUp()
                    return@onPreviewKeyEvent true
                }
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionLeft -> { onLeft(); true }
                    Key.DirectionRight -> { onRight(); true }
                    Key.DirectionDown -> { onDown(); true }
                    // 上：落到左端那组入口（源 / 频道 / 筛选 / 搜索）。
                    // 以前只有从「推荐」往左才够得到它们，停在「电影」时想开筛选
                    // 必须先路过「推荐」——聚焦即切，栏目当场就被换掉了。
                    // 按住不放的重复键只吞不跳：连按回顶时该停在当前 tab 上。
                    Key.DirectionUp -> {
                        if (event.nativeKeyEvent.repeatCount == 0) onUp()
                        true
                    }
                    else -> false
                }
            }
            .onFocusChanged { state ->
                val became = state.isFocused && !focused
                focused = state.isFocused
                onFocus(state.isFocused)
                // 影院栏目：焦点走到哪，下面的内容就跟到哪，不用再按一次 OK。
                if (became && autoSwitchOnFocus) onFocusSwitch()
            }
            .focusable()
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
                onClick = onCenterUp,
            )
            .padding(horizontal = if (compact) 7.dp else 9.dp, vertical = 5.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Row(verticalAlignment = Alignment.Bottom) {
            Text(
                label,
                fontSize = (16 * fs).sp,
                fontWeight = if (selected || focused) FontWeight.Medium else FontWeight.Normal,
                fontFamily = androidx.compose.ui.text.font.FontFamily.SansSerif,
                color = ink,
                maxLines = 1,
            )
            // 片量角标：只给当前激活的栏目。八个 tab 各挂一个数字太吵，
            // 数字是「我这一栏有多少片」，不是给别的栏看的。
            if (selected && count > 0) {
                Text(
                    if (count >= 1000) "${count / 1000}k" else count.toString(),
                    fontSize = (9 * fs).sp,
                    fontWeight = FontWeight.Medium,
                    color = if (grabbed || selected) palette.accentInk.copy(alpha = 0.85f) else palette.accent,
                    maxLines = 1,
                    modifier = Modifier.padding(start = 2.dp, bottom = 6.dp),
                )
            }
        }
        // 下划线与跑马灯已经在 drawWithContent 里画进底部内边距了，这里不再占一行，
        // 否则整颗 tab 比左侧入口高出一截，中线永远对不齐。
        if (grabbed) {
            // 抓起态：下划线换成一对箭头，暗示「左右挪位」，不用再多一层文字。
            Text(
                "◀  ▶",
                fontSize = (8 * fs).sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.accentInk,
                maxLines = 1,
            )
        }
    }
}

internal fun sectionIcon(section: TvSection): ImageVector = when (section) {
    TvSection.Recommend -> Icons.Outlined.StarBorder
    TvSection.Home -> Icons.Outlined.Home
    TvSection.Movies -> Icons.Outlined.Movie
    TvSection.Series -> Icons.Outlined.VideoLibrary
    TvSection.Variety -> Icons.Outlined.Mic
    TvSection.Documentary -> Icons.Outlined.Public
    TvSection.Concert -> Icons.Outlined.QueueMusic
    TvSection.Anime -> Icons.Outlined.Animation
    TvSection.Animation -> Icons.Outlined.ChildCare
    TvSection.Short -> Icons.Outlined.SmartDisplay
    TvSection.Sports -> Icons.Outlined.SportsSoccer
    TvSection.Kids -> Icons.Outlined.ChildFriendly
    TvSection.Music -> Icons.Outlined.MusicNote
    TvSection.News -> Icons.Outlined.Newspaper
    TvSection.Game -> Icons.Outlined.SportsEsports
    TvSection.Talk -> Icons.Outlined.RecordVoiceOver
    TvSection.Television -> Icons.Outlined.LiveTv
    TvSection.Photos -> Icons.Outlined.PhotoLibrary
}

/// 四个常住入口：长按返回唤起的四宫格用它。
internal enum class TvEntry(
    val label: String,
    val hint: String,
    val icon: ImageVector,
) {
    Live("电视", "直播 · 节目单 · 回看", Icons.Outlined.LiveTv),
    Cinema("在线影院", "电影 · 电视剧 · 综艺", Icons.Outlined.Movie),
    Local("本地影院", "NAS / 网盘片库", Icons.Outlined.VideoLibrary),
    Gallery("图库", "主机里的照片", Icons.Outlined.PhotoLibrary),
}

/// 长按菜单键唤起的「四个房间」：四张立起来的卡片，焦点卡片会上浮并亮起台座。
/// 打开后只有返回 / 取消能收，菜单键不再当开关（按住不放也不会闪退式地关掉）。
@Composable
internal fun TvQuickSwitch(
    current: TvEntry,
    index: Int,
    onPick: (TvEntry) -> Unit,
    onClose: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    val entries = TvEntry.entries
    val cancelIndex = entries.size
    // 一条共用的呼吸光：四张卡各自跑无限动画会把老 GPU 拖垮。
    val breath = rememberInfiniteTransition(label = "quick-glow")
    val glow by breath.animateFloat(
        initialValue = 0.45f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1_800, easing = LinearEasing), RepeatMode.Reverse),
        label = "quick-glow-value",
    )

    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black.copy(alpha = 0.74f))
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
                onClick = onClose,
            ),
        contentAlignment = Alignment.Center,
    ) {
        // 台底暖光：卡片像立在灯下，而不是浮在纯黑里。
        Canvas(Modifier.fillMaxSize()) {
            drawCircle(
                brush = Brush.radialGradient(
                    colors = listOf(palette.accent.copy(alpha = 0.15f * glow), Color.Transparent),
                    center = Offset(size.width / 2f, size.height * 0.74f),
                    radius = size.height * 0.60f,
                ),
                radius = size.height * 0.60f,
                center = Offset(size.width / 2f, size.height * 0.74f),
            )
        }

        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text("去哪儿", fontSize = (19 * fs).sp, fontWeight = FontWeight.Bold, color = palette.text)
            Spacer(Modifier.height(4.dp))
            Text(
                "拾光的四个房间 · OK 推门进去",
                fontSize = (9.5 * fs).sp,
                color = palette.text3,
                letterSpacing = 1.sp,
            )
            Spacer(Modifier.height(20.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                entries.forEachIndexed { i, entry ->
                    QuickRoomCard(
                        entry = entry,
                        focused = i == index,
                        here = entry == current,
                        glow = if (i == index) glow else 0f,
                        fs = fs,
                        onPick = { onPick(entry) },
                    )
                }
            }
            Spacer(Modifier.height(18.dp))
            // 台面光线：把四张卡「托住」。
            Box(
                Modifier
                    .width(760.dp)
                    .height(1.dp)
                    .background(
                        Brush.horizontalGradient(
                            listOf(Color.Transparent, palette.accent.copy(alpha = 0.45f), Color.Transparent),
                        ),
                    ),
            )
            Spacer(Modifier.height(16.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                val cancelFocused = index == cancelIndex
                Text(
                    "取消",
                    fontSize = (11 * fs).sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (cancelFocused) palette.accentInk else palette.text2,
                    modifier = Modifier
                        .clip(RoundedCornerShape(9.dp))
                        .background(if (cancelFocused) palette.accent else palette.surface2)
                        .border(
                            1.dp,
                            if (cancelFocused) palette.accent else palette.line,
                            RoundedCornerShape(9.dp),
                        )
                        .clickable(
                            indication = null,
                            interactionSource = remember { MutableInteractionSource() },
                            onClick = onClose,
                        )
                        .padding(horizontal = 22.dp, vertical = 9.dp),
                )
                Spacer(Modifier.width(16.dp))
                Text(
                    "← → 选择 · ↓ 取消 · 返回 收起",
                    fontSize = (8.5 * fs).sp,
                    color = palette.text3,
                )
            }
        }
    }
}

/// 一个「房间」：台座 + 图标 + 名字 + 一句这间房里有什么。
@Composable
private fun QuickRoomCard(
    entry: TvEntry,
    focused: Boolean,
    here: Boolean,
    glow: Float,
    fs: Float,
    onPick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val scale by animateFloatAsState(
        targetValue = if (focused) 1.05f else 1f,
        animationSpec = spring(dampingRatio = 0.62f, stiffness = 700f),
        label = "quick-scale",
    )
    val lift by animateDpAsState(
        targetValue = if (focused) (-8).dp else 0.dp,
        animationSpec = spring(dampingRatio = 0.62f, stiffness = 700f),
        label = "quick-lift",
    )
    val underline by animateDpAsState(
        targetValue = if (focused || here) 44.dp else 0.dp,
        label = "quick-underline",
    )
    Column(
        Modifier
            .offset(y = lift)
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .width(210.dp)
            .clip(RoundedCornerShape(20.dp))
            .background(
                Brush.verticalGradient(
                    when {
                        focused -> listOf(palette.accent.copy(alpha = 0.28f), palette.surface)
                        here -> listOf(palette.accent.copy(alpha = 0.16f), palette.surface)
                        else -> listOf(palette.surface2, palette.surface)
                    },
                ),
            )
            .border(
                width = if (focused) 2.dp else 1.dp,
                color = when {
                    focused -> palette.accent
                    here -> palette.accent.copy(alpha = 0.55f)
                    else -> palette.line
                },
                shape = RoundedCornerShape(20.dp),
            )
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
                onClick = onPick,
            )
            .padding(horizontal = 18.dp, vertical = 20.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        // 台座：焦点时亮起，图标压在上面。
        Box(
            Modifier
                .size(84.dp)
                .clip(CircleShape)
                .background(
                    Brush.verticalGradient(
                        if (focused) {
                            listOf(palette.accent, palette.accent.copy(alpha = 0.55f))
                        } else if (here) {
                            listOf(palette.accent.copy(alpha = 0.55f), palette.surface2)
                        } else {
                            listOf(palette.surface2, palette.surface)
                        },
                    ),
                )
                .border(
                    width = if (focused) 1.5.dp else 1.dp,
                    color = if (focused) Color.White.copy(alpha = 0.7f + glow * 0.3f) else palette.line,
                    shape = CircleShape,
                ),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                entry.icon,
                contentDescription = entry.label,
                tint = if (focused || here) palette.accentInk else palette.text2,
                modifier = Modifier.size(38.dp),
            )
        }
        Spacer(Modifier.height(14.dp))
        Text(
            entry.label,
            fontSize = (15 * fs).sp,
            fontWeight = FontWeight.SemiBold,
            color = palette.text,
            maxLines = 1,
        )
        Spacer(Modifier.height(6.dp))
        Text(
            entry.hint,
            fontSize = (8.8 * fs).sp,
            color = palette.text3,
            maxLines = 2,
            textAlign = TextAlign.Center,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.height(30.dp),
        )
        Spacer(Modifier.height(8.dp))
        Text(
            when {
                here -> "正在这里"
                focused -> "OK 进入"
                else -> " "
            },
            fontSize = (8.6 * fs).sp,
            fontWeight = if (here || focused) FontWeight.SemiBold else FontWeight.Normal,
            color = if (here) palette.accent else palette.text3,
        )
        Spacer(Modifier.height(8.dp))
        Box(
            Modifier
                .width(underline)
                .height(2.dp)
                .clip(CircleShape)
                .background(if (focused) Color.White else palette.accent.copy(alpha = 0.8f)),
        )
    }
}
