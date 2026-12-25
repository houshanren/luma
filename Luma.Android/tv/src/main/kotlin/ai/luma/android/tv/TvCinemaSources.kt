package ai.luma.android.tv

import ai.luma.android.tv.cinema.CinemaManagedSource
import ai.luma.android.tv.cinema.TvCinemaRepository
import ai.luma.android.tv.theme.LocalTvPalette
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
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
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch

/// 影院源管理：一源一行卡（状态点 / 名字 / 种类 / 延迟条 / 数值），
/// OK 在这一行下面展开动作条：测速 / 停用 / 置顶 / 删除。
@Composable
internal fun TvCinemaSourcesOverlay(
    repo: TvCinemaRepository,
    /// 抽屉是否展开：和频道 / 筛选 / 搜索同一套焦点规则。
    visible: Boolean = true,
    onClose: () -> Unit,
    onChanged: () -> Unit,
    /// 已经在最顶上（动作栏）再按「上」：收起抽屉，把焦点交回顶栏的「源」入口。
    onExitUp: () -> Unit = {},
) {
    val palette = LocalTvPalette.current
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()

    var sources by remember { mutableStateOf<List<CinemaManagedSource>>(emptyList()) }
    var probing by remember { mutableStateOf(false) }
    var healing by remember { mutableStateOf(false) }
    var probingId by remember { mutableStateOf<String?>(null) }
    var pinnedId by remember { mutableStateOf<String?>(null) }
    var loaded by remember { mutableStateOf(false) }
    var zone by remember { mutableIntStateOf(1) } // 0 = 动作栏，1 = 源列表
    var actionIndex by remember { mutableIntStateOf(0) }
    var cursor by remember { mutableIntStateOf(0) }
    var menuOpen by remember { mutableStateOf(false) }
    var menuIndex by remember { mutableIntStateOf(0) }
    var reload by remember { mutableIntStateOf(0) }
    // 自愈改完源之后，背后的片单会重拉一次，焦点容易被甩到内容区；这里单独打一次点把焦点收回抽屉。
    var focusPing by remember { mutableIntStateOf(0) }
    // 自愈完成后的结果：面板上留一行，说清救回 / 换址 / 摘掉 / 首选换成了谁。
    var healNote by remember { mutableStateOf<String?>(null) }
    // 自愈进行中的进度：逐条重测（含停用源），让这一步看起来确实在跑。
    var healProgress by remember { mutableStateOf<Pair<Int, Int>?>(null) }
    val rootFocus = remember { FocusRequester() }

    val actions = listOf(
        if (probing) "测速中…" else "重新测速",
        if (healing) "自愈中…" else "一键自愈",
        "恢复默认",
        "关闭",
    )

    // 健康度：一条线看完「能用几条 / 最快多少 / 有几条慢 / 还有几条没测过」。
    val enabledList = sources.filter { it.enabled }
    val fastMs = enabledList.mapNotNull { it.latencyMs }.minOrNull()
    val slowCount = enabledList.count { (it.latencyMs ?: 0L) > 2_000L }
    val untested = enabledList.count { it.latencyMs == null }
    val healthLine = if (sources.isEmpty()) {
        "正在读取源…"
    } else {
        buildString {
            append("可用 ${enabledList.size}/${sources.size}")
            fastMs?.let { append(" · 最快 ${it}ms") }
            if (slowCount > 0) append(" · 慢源 $slowCount")
            if (untested > 0) append(" · 未测速 $untested")
            val disabled = sources.count { !it.enabled && !it.removed }
            val removed = sources.count { it.removed }
            if (disabled > 0) append(" · 停用 $disabled")
            if (removed > 0) append(" · 已删 $removed")
        }
    }

    val current = sources.getOrNull(cursor)
    // 已删除的源只剩「恢复」；其余按状态给出四个动作。
    val menu = buildList {
        if (current != null) {
            if (current.removed) {
                add("恢复")
            } else {
                add(if (probingId == current.id) "测速中…" else "测速")
                add(if (current.enabled) "停用" else "启用")
                add(if (pinnedId == current.id) "取消置顶" else "置顶")
                add("删除")
            }
        }
    }

    LaunchedEffect(reload) {
        sources = repo.managedSources()
        pinnedId = repo.pinnedSourceId()
        loaded = true
        cursor = cursor.coerceIn(0, (sources.size - 1).coerceAtLeast(0))
    }

    LaunchedEffect(visible) {
        if (!visible) return@LaunchedEffect
        // 抽屉滑入两帧后焦点才落得稳，别用固定 delay 赌时机。
        androidx.compose.runtime.withFrameNanos { }
        androidx.compose.runtime.withFrameNanos { }
        runCatching { rootFocus.requestFocus() }
    }
    LaunchedEffect(cursor, zone) {
        if (zone == 1) runCatching { listState.animateScrollToItem(cursor) }
    }
    // 列表重载 / 自愈结束后，焦点会被重组的列表甩到背后的片单上。
    // 重试几次把焦点收回抽屉根节点：一次失败通常只是列表还没量好。
    LaunchedEffect(visible, reload, focusPing) {
        if (!visible) return@LaunchedEffect
        listOf(60L, 160L, 320L).forEach { wait ->
            kotlinx.coroutines.delay(wait)
            runCatching { rootFocus.requestFocus() }
        }
    }
    fun runAction(index: Int) {
        when (index) {
            0 -> {
                if (probing || healing) return
                probing = true
                scope.launch {
                    runCatching { repo.probeSources() }
                    sources = repo.managedSources()
                    probing = false
                }
            }
            1 -> {
                if (probing || healing) return
                // 自愈：连停用中的源一起重测，通了的救回来并清掉失败冷却，
                // 地址失效的换同站 / 已知新域名再试，一直不通的摘下去；首选源挂了就自动换最快的。
                healing = true
                healNote = null
                healProgress = 0 to sources.count { !it.removed }
                scope.launch {
                    val report = runCatching {
                        repo.healSources { done, total -> healProgress = done to total }
                    }.getOrNull()
                    sources = runCatching { repo.managedSources() }.getOrDefault(emptyList())
                    pinnedId = repo.pinnedSourceId()
                    healProgress = null
                    healing = false
                    healNote = report?.let {
                        buildString {
                            append("自愈完成 · 检查 ${it.checked} 条")
                            if (it.revived > 0) append(" · 救回 ${it.revived}")
                            if (it.retargeted > 0) append(" · 换址 ${it.retargeted}")
                            if (it.disabled > 0) append(" · 停用 ${it.disabled}")
                            it.pinned?.let { name -> append(" · 首选 $name") }
                        }
                    } ?: "自愈没跑起来，稍后再试"
                    onChanged()
                    focusPing += 1
                }
            }
            2 -> {
                repo.restoreSources()
                onChanged()
                reload += 1
            }
            else -> onClose()
        }
    }

    fun runMenu(index: Int) {
        val item = current ?: return
        when (menu.getOrNull(index)) {
            "测速" -> {
                if (probingId != null) return
                probingId = item.id
                scope.launch {
                    runCatching { repo.probeSource(item.id) }
                    sources = repo.managedSources()
                    probingId = null
                    menuOpen = false
                    onChanged()
                }
            }
            "停用" -> {
                repo.setSourceEnabled(item.id, false)
                onChanged()
                reload += 1
                menuOpen = false
            }
            "启用", "恢复" -> {
                repo.setSourceEnabled(item.id, true)
                onChanged()
                reload += 1
                menuOpen = false
            }
            "置顶" -> {
                repo.setSourcePinned(item.id)
                pinnedId = item.id
                onChanged()
                reload += 1
                menuOpen = false
            }
            "取消置顶" -> {
                repo.setSourcePinned(null)
                pinnedId = null
                onChanged()
                reload += 1
                menuOpen = false
            }
            "删除" -> {
                repo.removeSource(item.id)
                onChanged()
                reload += 1
                menuOpen = false
            }
        }
    }

    BackHandler(enabled = visible) {
        when {
            menuOpen -> menuOpen = false
            else -> onClose()
        }
    }

    // 底色由外层 TvSideDrawer 统一提供，这里不再自己铺整屏背景，避免和抽屉圆角/边线打架。
    Box(
        Modifier
            .fillMaxSize()
            .focusRequester(rootFocus)
            .focusable()
            .onPreviewKeyEvent { event ->
                if (!visible) return@onPreviewKeyEvent false
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.Back -> {
                        if (menuOpen) menuOpen = false else onClose()
                        true
                    }
                    Key.DirectionLeft -> {
                        if (zone == 0) actionIndex = (actionIndex - 1).coerceAtLeast(0)
                        else if (menuOpen) menuIndex = (menuIndex - 1).coerceAtLeast(0)
                        true
                    }
                    Key.DirectionRight -> {
                        if (zone == 0) actionIndex = (actionIndex + 1).coerceAtMost(actions.lastIndex)
                        else if (menuOpen) menuIndex = (menuIndex + 1).coerceAtMost(menu.lastIndex)
                        true
                    }
                    Key.DirectionUp -> {
                        when {
                            zone == 1 && menuOpen -> menuOpen = false
                            zone == 1 && cursor > 0 -> cursor -= 1
                            zone == 1 -> zone = 0
                            else -> onExitUp()
                        }
                        true
                    }
                    Key.DirectionDown -> {
                        when {
                            zone == 0 -> zone = 1
                            zone == 1 -> cursor = (cursor + 1).coerceAtMost(sources.lastIndex)
                        }
                        true
                    }
                    Key.DirectionCenter, Key.Enter -> {
                        if (zone == 0) runAction(actionIndex)
                        else if (menuOpen) runMenu(menuIndex)
                        else if (sources.isNotEmpty()) {
                            menuOpen = true
                            menuIndex = 0
                        }
                        true
                    }
                    else -> false
                }
            },
    ) {
        Column(Modifier.fillMaxSize().padding(horizontal = 12.dp, vertical = 18.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("影院源", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = palette.text)
                Spacer(Modifier.width(12.dp))
                Text(
                    "OK 展开动作 · 可测速 / 停用 / 置顶 / 删除",
                    fontSize = 10.sp,
                    color = palette.text3,
                )
            }
            Spacer(Modifier.height(6.dp))
            Text(
                healthLine,
                fontSize = 10.sp,
                color = if (fastMs != null || sources.isEmpty()) palette.text2 else palette.text3,
            )
            // 自愈的结果 / 进度就贴在健康度下面：按钮按下去之后，这里要马上有动静。
            healProgress?.let { (done, total) ->
                Spacer(Modifier.height(3.dp))
                Text(
                    "自愈中 · 已重测 $done/$total（含停用源，失效地址会自动换址再试）",
                    fontSize = 10.sp,
                    color = palette.accent,
                )
            }
            healNote?.let { note ->
                if (healProgress == null) {
                    Spacer(Modifier.height(3.dp))
                    Text(note, fontSize = 10.sp, color = palette.text2)
                }
            }
            Spacer(Modifier.height(10.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                actions.forEachIndexed { index, label ->
                    val focused = zone == 0 && index == actionIndex
                    Text(
                        label,
                        fontSize = 11.sp,
                        fontWeight = if (focused) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (focused) palette.bg else palette.text2,
                        modifier = Modifier
                            .background(if (focused) palette.accent else palette.surface, RoundedCornerShape(8.dp))
                            .border(1.dp, if (focused) palette.accent else palette.line, RoundedCornerShape(8.dp))
                            .tapOnly {
                                zone = 0
                                actionIndex = index
                                runAction(index)
                            }
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                    )
                }
            }
            Spacer(Modifier.height(10.dp))
            when {
                !loaded -> CinemaCentered(palette.accent, "正在读取源…")
                sources.isEmpty() -> CinemaNotice(
                    title = "没有可用的源",
                    body = "内置源读不出来，可能是安装包缺少 luma_cinema.json。",
                    action = null,
                    onAction = {},
                )
                else -> LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(bottom = 20.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    items(sources) { item ->
                        val index = sources.indexOf(item)
                        val focused = zone == 1 && index == cursor
                        Column {
                            SourceRow(
                                item = item,
                                focused = focused,
                                fastest = item.enabled && item.latencyMs != null &&
                                    item.latencyMs == sources.filter { it.enabled }.mapNotNull { it.latencyMs }.minOrNull(),
                                pinned = pinnedId == item.id,
                                onClick = {
                                    cursor = index
                                    zone = 1
                                    menuOpen = true
                                    menuIndex = 0
                                },
                            )
                            if (focused && menuOpen) {
                                Spacer(Modifier.height(4.dp))
                                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    menu.forEachIndexed { menuIdx, label ->
                                        val on = menuIdx == menuIndex
                                        Text(
                                            label,
                                            fontSize = 10.sp,
                                            fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                                            color = if (on) palette.bg else palette.text2,
                                            modifier = Modifier
                                                .background(if (on) palette.accent else palette.surface, RoundedCornerShape(6.dp))
                                                .border(1.dp, if (on) palette.accent else palette.line, RoundedCornerShape(6.dp))
                                                .tapOnly {
                                                    menuIndex = menuIdx
                                                    runMenu(menuIdx)
                                                }
                                                .padding(horizontal = 9.dp, vertical = 4.dp),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SourceRow(
    item: CinemaManagedSource,
    focused: Boolean,
    fastest: Boolean,
    pinned: Boolean,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    Row(
        Modifier
            .fillMaxWidth()
            .background(if (focused) palette.accentSoft else palette.surface, RoundedCornerShape(9.dp))
            .border(if (focused) 2.dp else 1.dp, if (focused) palette.accent else palette.line, RoundedCornerShape(9.dp))
            .tapOnly(onClick)
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 状态点：可用绿 / 慢源橙 / 停用灰。
        Box(
            Modifier
                .size(6.dp)
                .background(
                    when {
                        item.removed || !item.enabled -> palette.text3
                        (item.latencyMs ?: 0L) > 2_000L -> palette.danger
                        item.latencyMs != null -> palette.accent
                        else -> palette.lineStrong
                    },
                    CircleShape,
                ),
        )
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    item.name,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (item.enabled) palette.text else palette.text3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (pinned) {
                    Spacer(Modifier.width(6.dp))
                    Text(
                        "首选",
                        fontSize = 8.sp,
                        color = palette.bg,
                        modifier = Modifier
                            .background(palette.accent, RoundedCornerShape(4.dp))
                            .padding(horizontal = 4.dp, vertical = 1.dp),
                    )
                }
                if (fastest) {
                    Spacer(Modifier.width(4.dp))
                    Text(
                        "最快",
                        fontSize = 8.sp,
                        color = palette.accent,
                        modifier = Modifier
                            .background(palette.accentSoft, RoundedCornerShape(4.dp))
                            .padding(horizontal = 4.dp, vertical = 1.dp),
                    )
                }
            }
            Text(
                // 只留种类：具体站点地址是给排查用的，客厅里不该出现一行网址。
                item.kind,
                fontSize = 9.sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Spacer(Modifier.width(10.dp))
        // 延迟条：越短越快，横向一眼比出快慢。
        Box(
            Modifier
                .width(104.dp)
                .height(4.dp)
                .background(palette.line, RoundedCornerShape(2.dp)),
        ) {
            val ms = item.latencyMs
            if (ms != null && item.enabled && !item.removed) {
                Box(
                    Modifier
                        .fillMaxWidth((ms / 2_000f).coerceIn(0.08f, 1f))
                        .height(4.dp)
                        .background(
                            when {
                                ms > 2_000L -> palette.danger
                                ms > 800L -> palette.text2
                                else -> palette.accent
                            },
                            RoundedCornerShape(2.dp),
                        ),
                )
            }
        }
        Spacer(Modifier.width(10.dp))
        Text(
            when {
                item.removed -> "已删除"
                !item.enabled -> "已停用"
                item.latencyMs != null -> "${item.latencyMs}ms"
                else -> "未测速"
            },
            fontSize = 9.sp,
            textAlign = TextAlign.End,
            color = when {
                item.removed || !item.enabled -> palette.text3
                item.latencyMs == null -> palette.text3
                item.latencyMs!! > 2_000L -> palette.danger
                item.latencyMs!! > 800L -> palette.text2
                else -> palette.accent
            },
            modifier = Modifier.width(56.dp),
        )
    }
}
/// 只能触摸点的修饰符：不参与焦点，焦点永远留在抽屉根节点上。
/// 行 / 菜单如果自己可聚焦，列表一重建焦点就会掉到背后的顶栏。
private fun Modifier.tapOnly(onClick: () -> Unit): Modifier =
    this.pointerInput(Unit) { detectTapGestures { onClick() } }
