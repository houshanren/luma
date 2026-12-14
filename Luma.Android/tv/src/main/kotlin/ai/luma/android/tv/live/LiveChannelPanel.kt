package ai.luma.android.tv.live

/// 左键频道面板：顶上一排分类 tab + 单列频道列表（400dp）。
/// 交互：
/// - 焦点常驻列表，← → 直接换分类（「地方」里换成换省），列表即时刷新；
/// - 没有「全部」：第一次进来就落在「央视」，后面在哪台就选哪个分类；
/// - 选中「地方」焦点直接落到省份行（「全部」高亮、列表就是全部地方台）：
///   ← → 选省即筛，↓ 进列表；列表里 ← → 仍换省，↑ 回省份行、再 ↑ 回分类；
/// - 收藏 / 最近不占分类位：收在标题行右侧两个小开关里，分类行 ↑ 上去就能按；
/// - 搜索也是同一行的第三枚开关：按 OK 直接换成全屏搜索（搜台 / 搜节目）；
/// - 列表第一行再按 ↑ 回到省份行，省份行再 ↑ 回分类行；
/// - OK 播放并收起面板，返回键关闭；tab 只有文字 + 底部短线，两端窄槽里一枚极简 ‹ ›。

import ai.luma.android.tv.data.TvKeyAction
import ai.luma.android.tv.data.TvKeymap
import ai.luma.android.tv.theme.*
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch
import ai.luma.android.core.EPGData
import ai.luma.android.core.TVChannelInfo
import ai.luma.android.core.TvGuideGroup
import ai.luma.android.core.TvGuideSection
import ai.luma.android.core.TVGuideTaxonomy
import kotlin.math.abs

/// 焦点在哪一行：标题行的收藏 / 最近开关 / 分类 tab / 省份 tab / 频道列表。
private enum class ChannelZone { Tools, Tabs, Provinces, List }

/// 两个虚拟分组：只按 id 从当前频道表里取，不参与真实分类计算。
private const val FAVORITE_LABEL = "收藏"
private const val RECENT_LABEL = "最近"

/// 打开面板时的起点：停在哪个分类、列表第几行。
private data class ChannelPanelStart(
    val topIndex: Int,
    val channelRow: Int,
)

@Composable
fun TvChannelPanelHost(
    visible: Boolean,
    channels: List<TVChannelInfo>,
    current: Int,
    numberById: Map<String, String>,
    epg: EPGData?,
    now: Long,
    /// 用户所在地（省份）：地方台里它排第一，进面板默认也选它。
    localProvince: String? = null,
    /// 收藏 / 最近的频道 id（顺序即展示顺序）；频道表里已经没有的会被过滤掉。
    favoriteIds: List<String> = emptyList(),
    recentIds: List<String> = emptyList(),
    lineCountFor: (TVChannelInfo) -> Int,
    /// 已从列表里移走的台数（自动移除 + 手动清理），给「恢复已移除」显示数量。
    hiddenCount: Int = 0,
    onPickChannel: (Int) -> Unit,
    /// 光标停在哪台：上层拿它做换台预热（提前握手 / 拉清单）。
    onPreviewChannel: (TVChannelInfo) -> Unit = {},
    onToggleFavorite: (String) -> Unit = {},
    /// 频道清理：把勾选的错台从列表里移走（不动源文件）。
    onHideChannels: (Set<String>) -> Unit = {},
    onRestoreHidden: () -> Unit = {},
    onSearch: () -> Unit = {},
    onSettings: () -> Unit,
    onClose: () -> Unit,
) {
    // 直接出现、直接消失：这台机器一帧要一百多毫秒，滑入动画只能画出两帧，
    // 看起来既慢又像拖了一条残影。瞬时打开反而是最快、最干净的手感。
    if (visible) {
        TvChannelPanel(
            channels = channels,
            current = current,
            numberById = numberById,
            epg = epg,
            now = now,
            localProvince = localProvince,
            favoriteIds = favoriteIds,
            recentIds = recentIds,
            lineCountFor = lineCountFor,
            hiddenCount = hiddenCount,
            onPickChannel = onPickChannel,
            onPreviewChannel = onPreviewChannel,
            onToggleFavorite = onToggleFavorite,
            onHideChannels = onHideChannels,
            onRestoreHidden = onRestoreHidden,
            onSearch = onSearch,
            onSettings = onSettings,
            onClose = onClose,
        )
    }
}

@Composable
private fun TvChannelPanel(
    channels: List<TVChannelInfo>,
    current: Int,
    numberById: Map<String, String>,
    epg: EPGData?,
    now: Long,
    localProvince: String?,
    favoriteIds: List<String>,
    recentIds: List<String>,
    lineCountFor: (TVChannelInfo) -> Int,
    hiddenCount: Int,
    onPickChannel: (Int) -> Unit,
    onPreviewChannel: (TVChannelInfo) -> Unit,
    onToggleFavorite: (String) -> Unit,
    onHideChannels: (Set<String>) -> Unit,
    onRestoreHidden: () -> Unit,
    onSearch: () -> Unit,
    onSettings: () -> Unit,
    onClose: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    // 搜索键可能被改过：面板里这颗键也按同一张键位表认。
    val context = androidx.compose.ui.platform.LocalContext.current
    val searchCodes = remember(TvKeymap.revision) { TvKeymap.codesOf(context, TvKeyAction.Search) }
    // 按列表身份缓存分组：900 多个地方台只拆一次省，重复打开面板不再重算。
    val allSections = remember(channels, localProvince) {
        TVGuideTaxonomy.sections(channels, localProvince)
    }
    // 地区只留「地方」一个一级项，省份收进子分类；其余分组原样留在一级。
    val localPrefix = TvGuideGroup.Local.label + "·"
    val localSections = remember(allSections) { allSections.filter { it.label.startsWith(localPrefix) } }
    val baseSections = remember(allSections, localSections) {
        // 「全部」没有意义：599 个台堆在一列里翻不动，还不如直接从「央视」开始。
        val real = allSections.filterNot { it.label == TvGuideGroup.All.label }
        if (localSections.isEmpty()) {
            real
        } else {
            val merged = real.filterNot { it.label.startsWith(localPrefix) }.toMutableList()
            val at = merged.indexOfFirst { it.label == TvGuideGroup.HongKong.label }
            merged.add(
                if (at >= 0) at else merged.size,
                TvGuideSection(TvGuideGroup.Local.label, localSections.flatMap { it.channels }),
            )
            merged
        }
    }
    // 收藏 / 最近：都只是「按 id 从当前频道表里捞回来」，源换了、台没了就自然消失。
    // 它们不占分类位——收在标题行右侧两个小开关里（见 ChannelZone.Tools），分类行只留真分类。
    val favoriteChannels = remember(channels, favoriteIds) {
        val byId = channels.associateBy { it.id }
        favoriteIds.mapNotNull { byId[it] }
    }
    val recentChannels = remember(channels, recentIds) {
        val byId = channels.associateBy { it.id }
        recentIds.mapNotNull { byId[it] }
    }
    // 标题行开关选中的那个列表（收藏 / 最近）；null = 没开，看分类。
    var filter by remember { mutableStateOf<String?>(null) }
    var toolIndex by remember { mutableIntStateOf(0) }
    // 频道清理：多选勾掉错台。只影响列表，不动源文件；已移走的台可以一键恢复。
    var cleanup by remember { mutableStateOf(false) }
    var selectedIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    val toolCount = if (cleanup) 3 else 4
    fun toggleSelection(id: String) {
        selectedIds = if (id in selectedIds) selectedIds - id else selectedIds + id
    }
    val topSections = baseSections
    val panelFocus = remember { FocusRequester() }
    // 开关里的列表被清空（比如收藏的台从源里没了）时，别让列表停在一个空筛选上。
    LaunchedEffect(favoriteChannels.size, recentChannels.size) {
        if (filter == FAVORITE_LABEL && favoriteChannels.isEmpty()) filter = null
        if (filter == RECENT_LABEL && recentChannels.isEmpty()) filter = null
    }

    // 打开前先把「停在哪个分类、哪一行」算好：首帧就落在正在播的那台。
    // 地方不再默认钻进省份子分类，停在一级「地方」的全部地方台列表上。
    val initial = remember(channels, current, localSections, topSections) {
        val playing = channels.getOrNull(current)
        // 「全部」里什么都匹配，跳过它才知道正在播的台属于哪个具体分类；
        // 收藏 / 最近是虚拟分组，也不该抢走「当前分类」这个起点。
        val at = topSections.indexOfFirst { section ->
            section.label != TvGuideGroup.All.label &&
                section.label != FAVORITE_LABEL &&
                section.label != RECENT_LABEL &&
                section.channels.any { it.id == playing?.id }
        }.takeIf { it >= 0 } ?: 0
        ChannelPanelStart(
            topIndex = at,
            channelRow = topSections.getOrNull(at)?.channels?.indexOfFirst { it.id == playing?.id }?.coerceAtLeast(0) ?: 0,
        )
    }

    // 用「分类名」而不是下标记住选中项：收藏 / 最近这两个虚拟分组会随收藏状态出现或消失，
    // 记住下标的话，收藏一下就会把选中项挤到隔壁分类去。
    var topLabel by remember { mutableStateOf(topSections.getOrNull(initial.topIndex)?.label.orEmpty()) }
    val topIndex = remember(topSections, topLabel) {
        topSections.indexOfFirst { it.label == topLabel }.takeIf { it >= 0 } ?: 0
    }
    // 地方台不再有「全部」：省份就是第一层，默认落在「所在地」或正在播的那个省。
    fun defaultLocalIndex(): Int {
        if (localSections.isEmpty()) return -1
        val playingProvince = channels.getOrNull(current)?.let { TVGuideTaxonomy.provinceOf(it) }
        val byPlaying = playingProvince
            ?.let { province -> localSections.indexOfFirst { it.label == localPrefix + province } }
            ?: -1
        if (byPlaying >= 0) return byPlaying
        val byLocal = localProvince
            ?.let { province -> localSections.indexOfFirst { it.label == localPrefix + province } }
            ?: -1
        return if (byLocal >= 0) byLocal else 0
    }
    var localIndex by remember {
        mutableIntStateOf(
            if (topSections.getOrNull(initial.topIndex)?.label == TvGuideGroup.Local.label) {
                defaultLocalIndex()
            } else {
                -1
            },
        )
    }
    var zone by remember { mutableStateOf(ChannelZone.List) }
    // 光标放进 State 而不是普通变量、也不在组合期读取它：
    // 上下键只让「原来那行 / 新那行」重画，整块面板（表头、胶囊、十几行频道）
    // 不再跟着全量重组——这台上一次全量重组就是一百多毫秒，按一下卡一下。
    val cursor = remember { mutableIntStateOf(initial.channelRow) }

    val groupPills = rememberLazyListState()
    val provincePills = rememberLazyListState()
    val channelState = rememberLazyListState(initialFirstVisibleItemIndex = initial.channelRow)

    val group = topSections.getOrNull(topIndex)
    val onLocalGroup = group?.label == TvGuideGroup.Local.label
    // 省分子分类：选中「地方」就直接展示，默认停在「所在地」。
    val showProvinces = onLocalGroup
    // -1 只出现在从没有省份行的分类切过来的一瞬间。
    val provinceChoice = localSections.getOrNull(localIndex)
    // 标题行开关打开时，列表直接切成收藏 / 最近；关掉才回到分类。
    val filterChannels = when (filter) {
        FAVORITE_LABEL -> favoriteChannels
        RECENT_LABEL -> recentChannels
        else -> null
    }
    val shownChannels = filterChannels ?: provinceChoice?.channels ?: group?.channels.orEmpty()

    LaunchedEffect(Unit) {
        // 节点刚挂上时 FocusRequester 可能还没初始化，直接请求会抛异常；以前异常被吞掉，
        // 面板就再也收不到键——用户看到的就是「返回不好使、按什么都没反应」。这里重试到拿到为止。
        repeat(3) {
            if (runCatching { panelFocus.requestFocus() }.isSuccess) return@LaunchedEffect
            delay(16)
        }
    }

    fun selectGroup(index: Int) {
        if (index !in topSections.indices) return
        topLabel = topSections[index].label
        // 切到「地方」：默认落在正在播 / 所在地那个省。
        localIndex = if (topSections[index].label == TvGuideGroup.Local.label) defaultLocalIndex() else -1
        // 选分类就退出收藏 / 最近筛选，不然点分类像没反应。
        filter = null
    }

    /// 点上 / 再点一下标题行开关：开就是切到那个列表，关就是回到分类。
    fun toggleFilter(label: String) {
        filter = if (filter == label) null else label
    }

    fun stepCategory(delta: Int) = selectGroup(topIndex + delta)

    fun stepProvince(delta: Int) {
        if (localSections.isEmpty()) return
        val start = defaultLocalIndex().coerceAtLeast(0)
        val next = if (localIndex < 0) start else localIndex + delta
        localIndex = next.coerceIn(0, localSections.lastIndex)
    }

    // 换分类 / 换省份 / 开筛选：光标落到正在播的那台（在列表里就用它），否则回到第一行。
    LaunchedEffect(topIndex, localIndex, filter) {
        val playingId = channels.getOrNull(current)?.id
        val at = shownChannels.indexOfFirst { it.id == playingId }
        val target = if (at >= 0) at else 0
        cursor.intValue = target
        if (shownChannels.isNotEmpty()) channelState.scrollToItem(target.coerceIn(0, shownChannels.lastIndex))
    }
    // 光标移出视口才滚：用 snapshotFlow 而不是把光标写进 effect 的 key，
    // 否则每按一下方向键都会让整个面板重组一次。
    // 光标走到倒数第二行就提前滚一行，最后一台不会只露半行。
    LaunchedEffect(topIndex, localIndex, filter) {
        snapshotFlow { cursor.intValue }.collect { value ->
            if (value !in shownChannels.indices) return@collect
            val info = channelState.layoutInfo
            val current = info.visibleItemsInfo.firstOrNull { it.index == value }
            when {
                current == null -> channelState.scrollToItem(value)
                value < shownChannels.lastIndex && info.visibleItemsInfo.none { it.index == value + 1 } -> {
                    val need = current.offset + current.size * 2f - info.viewportEndOffset
                    if (need > 0f) channelState.scrollBy(need)
                }
            }
        }
    }

    // 光标停在哪台就预热哪台：等 280ms 才算数，连按经过的台不预取，避免把带宽铺满整张表。
    val previewTargets by rememberUpdatedState(shownChannels)
    LaunchedEffect(topIndex, localIndex, filter) {
        snapshotFlow { cursor.intValue }.collectLatest { index ->
            delay(280)
            previewTargets.getOrNull(index)?.let(onPreviewChannel)
        }
    }

    fun pickCurrent() {
        shownChannels.getOrNull(cursor.intValue)?.let { picked ->
            val index = channels.indexOfFirst { it.id == picked.id }
            if (index >= 0) onPickChannel(index)
        }
    }

    /// 光标这一行的收藏开关：光标行没内容就什么都不做。
    fun markAtCursor() {
        shownChannels.getOrNull(cursor.intValue)?.let { onToggleFavorite(it.id) }
    }

    // 数字键直跳：面板开着也能按台号切台，不用先收回面板再去按数字。
    val indexByNumber = remember(channels, numberById) {
        val map = mutableMapOf<Int, Int>()
        channels.forEachIndexed { index, item ->
            numberById[item.id]?.takeWhile { it.isDigit() }?.toIntOrNull()?.let { map.putIfAbsent(it, index) }
        }
        map
    }
    val scope = rememberCoroutineScope()
    var numberBuf by remember { mutableStateOf("") }
    var numberAt by remember { mutableLongStateOf(0L) }
    var numberJob by remember { mutableStateOf<Job?>(null) }

    fun jumpByNumber() {
        val text = numberBuf
        numberBuf = ""
        text.toIntOrNull()?.let { indexByNumber[it] }?.let(onPickChannel)
    }

    // 长按 OK = 收藏。短按要等抬起才播放：否则长按到一半就已经换台、面板也收起来了，
    // 用户根本来不及看到收藏结果。
    var centerHeld by remember { mutableStateOf(false) }
    var centerLong by remember { mutableStateOf(false) }

    Column(
        Modifier
            .width(400.dp)
            .fillMaxHeight()
            .background(palette.bg)
            .border(width = 1.dp, color = palette.line)
            .focusRequester(panelFocus)
            .onPreviewKeyEvent { event ->
                if (event.type == KeyEventType.KeyDown) {
                    val code = event.key.nativeKeyCode
                    if (code in 7..16 && !cleanup) {
                        val stamp = System.currentTimeMillis()
                        if (stamp - numberAt > 1_600) numberBuf = ""
                        numberAt = stamp
                        numberBuf += (code - 7).toString()
                        numberJob?.cancel()
                        // 还有更长的台号以它开头（按 1 可能是 10~19）就先等一等再接一位。
                        val extendable = indexByNumber.keys.any {
                            val text = it.toString()
                            text.length > numberBuf.length && text.startsWith(numberBuf)
                        }
                        if (extendable) {
                            numberJob = scope.launch {
                                delay(1_200)
                                if (numberBuf.isNotEmpty()) jumpByNumber()
                            }
                        } else {
                            jumpByNumber()
                        }
                        return@onPreviewKeyEvent true
                    }
                    // 搜索键：面板里直接换到搜索，不用先返回再按（键位可改，按表认）。
                    if (code in searchCodes && !cleanup) {
                        onSearch()
                        return@onPreviewKeyEvent true
                    }
                }
                // 列表上的 OK 单独处理：按下不动作，抬起才区分短按 / 长按。
                if (event.key == Key.DirectionCenter && zone == ChannelZone.List) {
                    if (cleanup) {
                        // 清理模式：短按 OK = 勾选 / 取消这一台。
                        when (event.type) {
                            KeyEventType.KeyDown -> {
                                if (event.nativeKeyEvent.repeatCount > 0) return@onPreviewKeyEvent true
                                centerHeld = true
                                return@onPreviewKeyEvent true
                            }

                            KeyEventType.KeyUp -> {
                                if (centerHeld) {
                                    shownChannels.getOrNull(cursor.intValue)?.let { toggleSelection(it.id) }
                                }
                                centerHeld = false
                                return@onPreviewKeyEvent true
                            }

                            else -> Unit
                        }
                    }
                    when (event.type) {
                        KeyEventType.KeyDown -> {
                            if (event.nativeKeyEvent.repeatCount > 0) {
                                if (!centerLong) {
                                    centerLong = true
                                    markAtCursor()
                                }
                            } else {
                                centerHeld = true
                            }
                            return@onPreviewKeyEvent true
                        }

                        KeyEventType.KeyUp -> {
                            if (centerHeld && !centerLong) pickCurrent()
                            centerHeld = false
                            centerLong = false
                            return@onPreviewKeyEvent true
                        }

                        else -> Unit
                    }
                }
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.DirectionLeft -> {
                        when (zone) {
                            // 省份行：先往左挪，挪到头回到分类行。
                            ChannelZone.Provinces -> if (localIndex > 0) stepProvince(-1) else zone = ChannelZone.Tabs
                            // 标题行的两个开关：往左挪到头就整体收起。
                            ChannelZone.Tools -> if (toolIndex > 0) toolIndex -= 1 else onClose()
                            // 省内的列表：← → 在省内换省（选中即筛）；卫视 / 港澳按 ↑ 到省份行、再 ↑ 回分类行切。
                            ChannelZone.List -> if (onLocalGroup) stepProvince(-1) else if (topIndex > 0) stepCategory(-1) else onClose()
                            // 已经在最左分类（央视）：再按一下左就整体收起（连按两下左＝关闭）。
                            ChannelZone.Tabs -> if (topIndex > 0) stepCategory(-1) else onClose()
                        }
                        true
                    }

                    Key.DirectionRight -> {
                        when (zone) {
                            ChannelZone.Provinces -> stepProvince(1)
                            ChannelZone.Tools -> if (toolIndex < toolCount - 1) toolIndex += 1
                            ChannelZone.List -> if (onLocalGroup) stepProvince(1) else stepCategory(1)
                            ChannelZone.Tabs -> stepCategory(1)
                        }
                        true
                    }

                    Key.DirectionUp -> {
                        when (zone) {
                            // 一格一格往上走：走到第一行才离开列表。不再做「连按两下跳分类」，
                            // 那会让「想回上一个台」的一次快按变成跳走。
                            ChannelZone.List -> {
                                if (cursor.intValue > 0) {
                                    cursor.intValue -= 1
                                } else {
                                    zone = if (showProvinces) ChannelZone.Provinces else ChannelZone.Tabs
                                }
                            }

                            // 省份行再往上：回到分类行。
                            ChannelZone.Provinces -> zone = ChannelZone.Tabs
                            // 分类行再往上：进标题行那两个开关（收藏 / 最近）。
                            ChannelZone.Tabs -> {
                                toolIndex = if (cleanup) 0 else if (favoriteChannels.isNotEmpty()) 0 else 1
                                zone = ChannelZone.Tools
                            }
                            ChannelZone.Tools -> Unit
                        }
                        true
                    }

                    Key.DirectionDown -> {
                        when (zone) {
                            ChannelZone.Tools, ChannelZone.Tabs ->
                                zone = if (zone == ChannelZone.Tabs && onLocalGroup) {
                                    ChannelZone.Provinces
                                } else {
                                    ChannelZone.List
                                }

                            ChannelZone.Provinces -> zone = ChannelZone.List
                            ChannelZone.List -> {
                                if (cursor.intValue < shownChannels.lastIndex) cursor.intValue += 1
                            }
                        }
                        true
                    }

                    Key.DirectionCenter, Key.Enter -> {
                        when (zone) {
                            // 开关：按一下切成那个列表，再按一下回到分类。
                            // 焦点那个开关是空的（比如还没收藏过）就直接开另一个，不用先挪。
                            ChannelZone.Tools -> {
                                if (cleanup) {
                                    when (toolIndex) {
                                        // 移除所选：多选后一次性移出列表。
                                        0 -> if (selectedIds.isNotEmpty()) {
                                            onHideChannels(selectedIds)
                                            selectedIds = emptySet()
                                        }
                                        // 恢复已移除：自动移除 + 手动清理一起回来。
                                        1 -> onRestoreHidden()
                                        // 退出清理，回到正常浏览。
                                        else -> {
                                            cleanup = false
                                            selectedIds = emptySet()
                                            toolIndex = 0
                                        }
                                    }
                                } else {
                                    when (toolIndex) {
                                        0, 1 -> {
                                            // 开关：按一下切成那个列表，再按一下回到分类。
                                            // 焦点那个开关是空的（比如还没收藏过）就直接开另一个，不用先挪。
                                            val label = when {
                                                toolIndex == 0 && favoriteChannels.isNotEmpty() -> FAVORITE_LABEL
                                                toolIndex == 1 && recentChannels.isNotEmpty() -> RECENT_LABEL
                                                recentChannels.isNotEmpty() -> RECENT_LABEL
                                                else -> FAVORITE_LABEL
                                            }
                                            toggleFilter(label)
                                            zone = ChannelZone.List
                                        }
                                        // 搜索：直接把面板换成全屏搜索抽屉。
                                        2 -> onSearch()
                                        // 清理：进入多选模式，光标先停在「移除所选」。
                                        else -> {
                                            cleanup = true
                                            selectedIds = emptySet()
                                            toolIndex = 0
                                        }
                                    }
                                }
                            }

                            ChannelZone.Tabs -> zone = if (onLocalGroup) ChannelZone.Provinces else ChannelZone.List
                            ChannelZone.Provinces -> zone = ChannelZone.List
                            // 播放：选台后整体收起面板，直接看画面。
                            ChannelZone.List -> pickCurrent()
                        }
                        true
                    }

                    Key.Menu -> {
                        onSettings()
                        true
                    }

                    // 信息键也当收藏用：不是所有遥控器都支持长按 OK。清理模式里改成勾选。
                    Key.Info -> {
                        if (zone == ChannelZone.List) {
                            if (cleanup) {
                                shownChannels.getOrNull(cursor.intValue)?.let { toggleSelection(it.id) }
                            } else {
                                markAtCursor()
                            }
                        }
                        true
                    }

                    Key.Back -> {
                        // 清理模式：返回键先退出清理，再按一次才关面板。
                        if (cleanup) {
                            cleanup = false
                            selectedIds = emptySet()
                            toolIndex = 0
                        } else {
                            onClose()
                        }
                        true
                    }

                    else -> false
                }
            }
            .focusable()
            .padding(horizontal = 16.dp, vertical = 14.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("频道", fontSize = (17 * fs).sp, fontWeight = FontWeight.Bold, color = palette.text)
            // 只留清理时的勾选进度：多少个台、某个分类下多少台这类数字没有决策价值，全部去掉。
            if (cleanup) {
                Spacer(Modifier.width(8.dp))
                Text(
                    "清理 · 已选 ${selectedIds.size} / ${shownChannels.size}",
                    fontSize = (9 * fs).sp,
                    color = palette.accent,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Spacer(Modifier.weight(1f))
            // 按了数字还没凑齐（比如按 1 可能在等 10~19）：先把输入亮出来。
            if (numberBuf.isNotEmpty() && !cleanup) {
                Text(
                    "跳到 $numberBuf",
                    fontSize = (9 * fs).sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.accent,
                    maxLines = 1,
                )
                Spacer(Modifier.width(8.dp))
            }
            if (cleanup) {
                // 清理模式：标题行直接变成三个动作，不给「收藏 / 最近 / 搜索」占位。
                ToolToggle(
                    label = "移除所选 ${selectedIds.size}",
                    active = selectedIds.isNotEmpty(),
                    focused = zone == ChannelZone.Tools && toolIndex == 0,
                    palette = palette,
                    fs = fs,
                ) {
                    if (selectedIds.isNotEmpty()) {
                        onHideChannels(selectedIds)
                        selectedIds = emptySet()
                    }
                }
                Spacer(Modifier.width(6.dp))
                ToolToggle(
                    label = if (hiddenCount > 0) "恢复已移除 $hiddenCount" else "恢复已移除",
                    active = false,
                    focused = zone == ChannelZone.Tools && toolIndex == 1,
                    palette = palette,
                    fs = fs,
                ) { onRestoreHidden() }
                Spacer(Modifier.width(6.dp))
                ToolToggle(
                    label = "退出清理",
                    active = false,
                    focused = zone == ChannelZone.Tools && toolIndex == 2,
                    palette = palette,
                    fs = fs,
                ) {
                    cleanup = false
                    selectedIds = emptySet()
                    toolIndex = 0
                }
            } else {
                // 收藏 / 最近不再占分类位：收成标题行右侧两个小开关，↑ 从分类行进来。
                // 两个一直露着（哪怕还是 0），否则用户不知道「我的收藏」在哪、能不能按。
                ToolToggle(
                    label = if (favoriteChannels.isEmpty()) "★ 收藏" else "★ 收藏 ${favoriteChannels.size}",
                    active = filter == FAVORITE_LABEL,
                    focused = zone == ChannelZone.Tools && toolIndex == 0,
                    palette = palette,
                    fs = fs,
                ) {
                    toggleFilter(FAVORITE_LABEL)
                    zone = ChannelZone.List
                }
                Spacer(Modifier.width(6.dp))
                ToolToggle(
                    label = if (recentChannels.isEmpty()) "最近" else "最近 ${recentChannels.size}",
                    active = filter == RECENT_LABEL,
                    focused = zone == ChannelZone.Tools && toolIndex == 1,
                    palette = palette,
                    fs = fs,
                ) {
                    toggleFilter(RECENT_LABEL)
                    zone = ChannelZone.List
                }
                // 搜索就住在标题行：它只服务直播（搜台 / 搜节目），离开这个面板就没意义。
                // 分类行 ↑ 上来往右挪就能按，按下去直接把面板换成搜索抽屉。
                Spacer(Modifier.width(6.dp))
                ToolToggle(
                    label = "⌕ 搜索",
                    active = false,
                    focused = zone == ChannelZone.Tools && toolIndex == 2,
                    palette = palette,
                    fs = fs,
                ) { onSearch() }
                Spacer(Modifier.width(6.dp))
                ToolToggle(
                    label = "清理",
                    active = false,
                    focused = zone == ChannelZone.Tools && toolIndex == 3,
                    palette = palette,
                    fs = fs,
                ) {
                    cleanup = true
                    selectedIds = emptySet()
                    toolIndex = 0
                    zone = ChannelZone.Tools
                }
            }
        }
        Spacer(Modifier.height(6.dp))
        TabRow(
            palette = palette,
            fs = fs,
            labels = topSections.map { it.label },
            counts = topSections.map { it.channels.size },
            selected = topIndex,
            focused = zone == ChannelZone.Tabs,
            state = groupPills,
            onPick = { index ->
                selectGroup(index)
                // 点到「地方」先落在省份行：遥控器和鼠标走同一条路，不会一个跳省份、一个跳列表。
                zone = if (topSections.getOrNull(index)?.label == TvGuideGroup.Local.label) {
                    ChannelZone.Provinces
                } else {
                    ChannelZone.List
                }
            },
        )
        if (showProvinces) {
            Spacer(Modifier.height(6.dp))
            TabRow(
                palette = palette,
                fs = fs,
                labels = localSections.map { it.label.removePrefix(localPrefix) },
                counts = localSections.map { it.channels.size },
                selected = localIndex,
                focused = zone == ChannelZone.Provinces,
                state = provincePills,
                onPick = { index ->
                    localIndex = index
                    zone = ChannelZone.List
                },
            )
        }
        Spacer(Modifier.height(8.dp))
        if (shownChannels.isEmpty() && filter != null) {
            // 收藏 / 最近是空的：说清楚怎么往里加，而不是给一片空白。
            Text(
                when (filter) {
                    FAVORITE_LABEL -> "还没有收藏 · 在列表里长按 OK（或按信息键）收藏当前台"
                    else -> "还没有播放记录 · 看过的台会出现在这里"
                },
                fontSize = (10 * fs).sp,
                color = palette.text3,
                maxLines = 2,
                modifier = Modifier.padding(top = 12.dp, start = 2.dp),
            )
            Spacer(Modifier.weight(1f))
        } else {
            ChannelList(
            palette = palette,
            fs = fs,
            channels = shownChannels,
            current = current,
            numberById = numberById,
            favorites = remember(favoriteIds) { favoriteIds.toSet() },
            cursor = cursor,
            focused = zone == ChannelZone.List,
            state = channelState,
            epg = epg,
            now = now,
            lineCount = lineCountFor,
            cleanup = cleanup,
            selectedIds = selectedIds,
            onPick = { picked ->
                    if (cleanup) {
                        toggleSelection(picked.id)
                    } else {
                        val index = channels.indexOfFirst { it.id == picked.id }
                        if (index >= 0) onPickChannel(index)
                    }
                },
            )
        }
        Spacer(Modifier.height(6.dp))
        Text(
            when {
                cleanup -> "OK 勾选错台 · ← → 换分类 · ↑ 三个动作 · 返回 退出清理"
                zone == ChannelZone.Tools -> "← → 收藏 / 最近 / 搜索 / 清理 · OK 打开 · ↓ 回分类 · 返回 关闭"
                zone == ChannelZone.Tabs && onLocalGroup -> "← → 换分类 · ↓ 省份 · OK 进入 · 返回 关闭"
                zone == ChannelZone.Tabs -> "← → 换分类 · ↓ 进入列表 · 返回 关闭"
                zone == ChannelZone.Provinces -> "← → 选省份（选中即筛）· ↓ 进列表 · ↑ 回分类 · 返回 关闭"
                filter != null -> "OK 播放 · 长按 OK 收藏 · ↑ 上移 · 返回 关闭"
                onLocalGroup -> "← → 换省 · ↑ 上移（首行回省份行）· OK 播放 · 长按 OK 收藏 · 返回 关闭"
                else -> "← → 换分类 · ↑ 上移（首行回分类）· OK 播放 · 长按 OK 收藏 · 返回 关闭"
            },
            fontSize = (8.5 * fs).sp,
            color = palette.text3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/// 一排分类 tab：不做胶囊。只有文字 + 一条通栏细线，
/// 选中的在线上压一道强调色短线（焦点在这一行时更亮），像节目单 / 电视台角标。
/// 两端各留一条 13dp 的窄槽：这边还有内容时只露一枚极简的 ‹ / ›，槽宽固定，整排不会跳。
@Composable
private fun TabRow(
    palette: TvPalette,
    fs: Float,
    labels: List<String>,
    counts: List<Int>,
    /// -1 表示这一行还没有勾选任何一项（地方台的省份行默认如此）。
    selected: Int,
    focused: Boolean,
    state: LazyListState,
    onPick: (Int) -> Unit,
) {
    val canLeft by remember { derivedStateOf { state.canScrollBackward } }
    val canRight by remember { derivedStateOf { state.canScrollForward } }

    // 选中的 tab 居中：先保证它在视野里，再按中心差补一次滚动。
    LaunchedEffect(selected, labels.size) {
        if (selected !in labels.indices) return@LaunchedEffect
        if (state.layoutInfo.visibleItemsInfo.none { it.index == selected }) {
            state.scrollToItem(selected)
            withFrameNanos { }
        }
        val layout = state.layoutInfo
        val item = layout.visibleItemsInfo.firstOrNull { it.index == selected } ?: return@LaunchedEffect
        val center = (layout.viewportStartOffset + layout.viewportEndOffset) / 2f
        val delta = item.offset + item.size / 2f - center
        if (abs(delta) > 1f) state.animateScrollBy(delta, tween(160))
    }

    Column(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            EdgeChevron("‹", canLeft, palette)
            Box(Modifier.weight(1f)) {
                LazyRow(
                    state = state,
                    // tab 之间贴着排：4dp 间距 + 每项 4dp 内边距，实际间隔 12dp，和原来一样紧。
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    items(labels.size, key = { labels[it] }) { index ->
                        val active = index == selected
                        // 焦点在这一行、但还没选中任何项（二级行常见）：把下划线先画在第一项上。
                        val focusedHere = focused && (active || (selected !in labels.indices && index == 0))
                        // 激活效果只有一条压在字底下的强调色下划线：选中 100%、有焦点 55%。
                        val underline = when {
                            active -> palette.accent
                            focusedHere -> palette.accent.copy(alpha = 0.55f)
                            else -> Color.Transparent
                        }
                        // 选中的 tab 字放大一档（带一点回弹），其余保持小字：
                        // 一眼就知道「现在在看哪一类」，不用再靠底色或描边。
                        val textSize by animateFloatAsState(
                            targetValue = if (active) 13.5f * fs else 10.5f * fs,
                            animationSpec = tween(180),
                            label = "tab-size",
                        )
                        Row(
                            Modifier
                                // 鼠标点得到，遥控器仍由面板根节点统一分发。
                                .pointerInput(labels[index]) { detectTapGestures { onPick(index) } }
                                .padding(horizontal = 4.dp)
                                .height(20.dp),
                            verticalAlignment = Alignment.Bottom,
                        ) {
                            Text(
                                labels[index],
                                fontSize = textSize.sp,
                                fontWeight = if (active) FontWeight.Bold else FontWeight.Normal,
                                color = when {
                                    active -> palette.accent
                                    focused -> palette.text2
                                    else -> palette.text3
                                },
                                maxLines = 1,
                                // 下划线只压在文字底下，不额外占高度——整排保持原来的紧凑间距。
                                modifier = Modifier.drawBehind {
                                    if (underline == Color.Transparent) return@drawBehind
                                    val lineHeight = 2.dp.toPx()
                                    drawRect(
                                        color = underline,
                                        topLeft = Offset(0f, size.height - lineHeight),
                                        size = Size(size.width, lineHeight),
                                    )
                                },
                            )
                            // 只有选中的分类才带台数：一排「央视 24 / 卫视 40 / 地方 900」只会喧宾夺主。
                            if (active) {
                                Spacer(Modifier.width(4.dp))
                                Text(
                                    counts.getOrElse(index) { 0 }.toString(),
                                    fontSize = (8 * fs).sp,
                                    color = palette.accent.copy(alpha = 0.75f),
                                    maxLines = 1,
                                    modifier = Modifier.padding(bottom = 2.dp),
                                )
                            }
                        }
                    }
                }
                EdgeFade(canLeft, palette, atRight = false)
                EdgeFade(canRight, palette, atRight = true)
            }
            EdgeChevron("›", canRight, palette)
        }
        // 通栏基线：tab 的短线正好压在它上面。
        Box(Modifier.fillMaxWidth().height(1.dp).background(palette.line))
    }
}

/// 标题行的小开关（★ 收藏 / 最近）：一直带一层细框，一眼能认出「这是能按的按钮」，
/// 不再只在拿到焦点时才出现轮廓；打开时文字和框都变强调色。
@Composable
private fun ToolToggle(
    label: String,
    active: Boolean,
    focused: Boolean,
    palette: TvPalette,
    fs: Float,
    onPick: () -> Unit,
) {
    Text(
        label,
        fontSize = (9 * fs).sp,
        fontWeight = if (active || focused) FontWeight.SemiBold else FontWeight.Normal,
        color = when {
            active -> palette.accent
            focused -> palette.text
            else -> palette.text2
        },
        maxLines = 1,
        modifier = Modifier
            .pointerInput(label) { detectTapGestures { onPick() } }
            .border(
                width = if (focused) 1.5.dp else 1.dp,
                color = when {
                    active -> palette.accent.copy(alpha = 0.85f)
                    focused -> palette.accent
                    else -> palette.lineStrong
                },
                shape = RoundedCornerShape(6.dp),
            )
            .background(
                color = if (active) palette.accentSoft else Color.Transparent,
                shape = RoundedCornerShape(6.dp),
            )
            .padding(horizontal = 6.dp, vertical = 3.dp),
    )
}

/// 视口两端的短渐隐：被截断的胶囊在 14dp 内淡出，不会硬生生贴到箭头旁边。
@Composable
private fun BoxScope.EdgeFade(visible: Boolean, palette: TvPalette, atRight: Boolean) {
    if (!visible) return
    Box(Modifier.matchParentSize()) {
        Box(
            Modifier
                .align(if (atRight) Alignment.CenterEnd else Alignment.CenterStart)
                .width(14.dp)
                .fillMaxHeight()
                .background(
                    Brush.horizontalGradient(
                        if (atRight) {
                            listOf(Color.Transparent, palette.bg)
                        } else {
                            listOf(palette.bg, Color.Transparent)
                        },
                    ),
                ),
        )
    }
}

/// 两端的极简箭头：一枚小尖角，贴在最边上，没有圆圈、底色、描边。
/// 看不见时也占同样宽的槽位，整排不会因为提示出现而左右跳。
@Composable
private fun EdgeChevron(symbol: String, visible: Boolean, palette: TvPalette) {
    Box(Modifier.width(13.dp).height(16.dp), contentAlignment = Alignment.Center) {
        if (visible) {
            Text(
                symbol,
                fontSize = 10.sp,
                color = palette.text3.copy(alpha = 0.6f),
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun ColumnScope.ChannelList(
    palette: TvPalette,
    fs: Float,
    channels: List<TVChannelInfo>,
    current: Int,
    numberById: Map<String, String>,
    favorites: Set<String>,
    cursor: State<Int>,
    focused: Boolean,
    state: LazyListState,
    epg: EPGData?,
    now: Long,
    lineCount: (TVChannelInfo) -> Int,
    cleanup: Boolean,
    selectedIds: Set<String>,
    onPick: (TVChannelInfo) -> Unit,
) {
    val playingId = remember(channels, current) { channels.getOrNull(current)?.id }
    LazyColumn(Modifier.fillMaxWidth().weight(1f), state = state) {
        items(channels.size, key = { channels[it].id }) { index ->
            val channel = channels[index]
            val number = numberById[channel.id] ?: "%02d".format(index + 1)
            val playing = playingId == channel.id
            // 同理：每行订阅「我是不是光标」，上下键只重画换掉的那两行。
            val atCursor by remember(index) { derivedStateOf { cursor.value == index } }
            val isCursor = focused && atCursor
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(vertical = 2.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(
                        when {
                            isCursor -> palette.accentSoft
                            cleanup && channel.id in selectedIds -> palette.danger.copy(alpha = 0.12f)
                            else -> Color.Transparent
                        },
                    )
                    // 描边只给光标行：正在播的那台以前也挂一圈细框，切过来像是「被选中」了。
                    .then(
                        if (isCursor) {
                            Modifier.border(2.dp, palette.accent, RoundedCornerShape(9.dp))
                        } else {
                            Modifier
                        },
                    )
                    // 点击保留，但不参与焦点：行本身不是焦点目标，方向键由面板统一处理。
                    .pointerInput(channel.id) { detectTapGestures { onPick(channel) } }
                    .padding(horizontal = 8.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                // 收藏标记占固定宽度：有没有星，台号都不会左右跳。
                // 清理模式下同一格改成勾选框：✓ 已选、○ 未选。
                Text(
                    if (cleanup) {
                        if (channel.id in selectedIds) "✓" else "○"
                    } else {
                        if (channel.id in favorites) "★" else ""
                    },
                    fontSize = (9 * fs).sp,
                    color = if (cleanup) palette.danger else palette.accent,
                    maxLines = 1,
                    modifier = Modifier.width(12.dp),
                )
                Text(
                    number,
                    fontSize = (9.5 * fs).sp,
                    color = if (isCursor) palette.accent else palette.text3,
                    maxLines = 1,
                    modifier = Modifier.width(26.dp),
                )
                ChannelLogo(url = channel.logoURL, name = channel.name, size = 28.dp, corner = 7.dp)
                Spacer(Modifier.width(8.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        channel.name,
                        fontSize = (12.5 * fs).sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (isCursor) palette.accent else palette.text,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    ChannelProgramLine(channel = channel, epg = epg, now = now, palette = palette, active = isCursor)
                }
                val count = lineCount(channel)
                // 左边「已播 / 共」贴着这枚小字，留 8dp 才不会连成一串。
                Spacer(Modifier.width(8.dp))
                if (count > 1) {
                    Text(
                        "$count 线路",
                        fontSize = (8 * fs).sp,
                        color = if (playing) palette.accent else palette.text3,
                    )
                } else if (playing) {
                    Text("正在播", fontSize = (8 * fs).sp, color = palette.accent)
                }
            }
        }
    }
}

/// 当前节目只在可见行里算：LazyColumn 只组合十几行，不再对 900 个台逐个扫全部节目单。
/// 进度（已播 / 共 + 一条细线）只给光标那一行：整列都挂进度线太花，扫台反而更慢。
@Composable
private fun ChannelProgramLine(
    channel: TVChannelInfo,
    epg: EPGData?,
    now: Long,
    palette: TvPalette,
    active: Boolean,
) {
    val fs = LocalTvFontScale.current
    val program = remember(channel.id, epg, now / 60_000) {
        epg?.programsFor(channel.tvgID, channel.name, now)?.firstOrNull { it.isLive(now) }
    }
    if (program == null) {
        Text(
            "暂无节目单",
            fontSize = (9 * fs).sp,
            color = palette.text3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        return
    }
    val duration = (program.endMs - program.startMs).coerceAtLeast(1L)
    val played = (now - program.startMs).coerceIn(0L, duration)
    val progress = played.toFloat() / duration
    // 焦点移走时淡出：进度线区域始终占位，行高不变，上下移动不会抖。
    val shown by animateFloatAsState(
        targetValue = if (active) 1f else 0f,
        animationSpec = tween(140),
        label = "ch-progress",
    )
    Column(Modifier.fillMaxWidth()) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                program.title,
                fontSize = (9 * fs).sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (shown > 0.01f) {
                Spacer(Modifier.width(8.dp))
                Text(
                    "已播 ${resumeText(played)}",
                    fontSize = (7.5 * fs).sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.accent.copy(alpha = 0.9f * shown),
                    maxLines = 1,
                    modifier = Modifier.alpha(shown),
                )
                Text(
                    " / 共 ${resumeText(duration)}",
                    fontSize = (7.5 * fs).sp,
                    color = palette.text3.copy(alpha = 0.8f * shown),
                    maxLines = 1,
                    modifier = Modifier.alpha(shown),
                )
            }
        }
        Spacer(Modifier.height(4.dp))
        // 进度线：底色轨道 + 强调色渐变填充 + 末端一颗亮点，扫一眼就知道播到哪。
        BoxWithConstraints(
            Modifier.fillMaxWidth().height(5.dp).alpha(shown),
            contentAlignment = Alignment.CenterStart,
        ) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(3.dp)
                    .clip(CircleShape)
                    .background(palette.accent.copy(alpha = 0.14f)),
            )
            Box(
                Modifier
                    .fillMaxWidth(progress)
                    .height(3.dp)
                    .clip(CircleShape)
                    .background(
                        Brush.horizontalGradient(
                            listOf(palette.accent.copy(alpha = 0.55f), palette.accent),
                        ),
                    ),
            )
            if (progress > 0.02f) {
                Box(
                    Modifier
                        .offset(x = (maxWidth - 5.dp) * progress)
                        .size(5.dp)
                        .clip(CircleShape)
                        .background(palette.accent),
                )
            }
        }
    }
}