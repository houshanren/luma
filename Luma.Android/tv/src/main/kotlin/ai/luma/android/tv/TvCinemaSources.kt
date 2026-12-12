package ai.luma.android.tv

import ai.luma.android.tv.cinema.CinemaManagedSource
import ai.luma.android.tv.cinema.TvCinemaRepository
import ai.luma.android.tv.input.TvInputAnchorState
import ai.luma.android.tv.input.TvInputCandidate
import ai.luma.android.tv.input.TvInputDeck
import ai.luma.android.tv.input.TvInputKind
import ai.luma.android.tv.input.TvInputSpec
import ai.luma.android.tv.input.TvInputTier
import ai.luma.android.tv.input.TvPinyin
import ai.luma.android.tv.input.rememberTvInputAnchor
import ai.luma.android.tv.input.tvInputAnchor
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

/// 影院源管理：一源一行卡（状态点 / 名字 / 域名 / 延迟条 / 数值），
/// OK 在这一行下面展开动作条：测速 / 编辑 / 停用 / 置顶 / 删除。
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
    // 编辑弹层：一次只改一条，名字与地址都存本地覆盖层。
    // 两步走：先改名称，再改地址；两步都用统一的底部输入台，不再弹系统输入法。
    var editing by remember { mutableStateOf<CinemaManagedSource?>(null) }
    var editStep by remember { mutableIntStateOf(0) } // 0 名称 / 1 地址
    var editName by remember { mutableStateOf("") }
    var editBase by remember { mutableStateOf("") }
    val editAnchor = rememberTvInputAnchor()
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
    // 已删除的源只剩「恢复」；其余按状态给出五个动作。
    val menu = buildList {
        if (current != null) {
            if (current.removed) {
                add("恢复")
                add("编辑")
            } else {
                add(if (probingId == current.id) "测速中…" else "测速")
                add("编辑")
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
    // 列表重载 / 编辑弹层关闭后，焦点会被重组的列表甩到背后的片单上。
    // 重试几次把焦点收回抽屉根节点：一次失败通常只是列表还没量好。
    LaunchedEffect(visible, editing, reload) {
        if (!visible || editing != null) return@LaunchedEffect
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
                // 自愈：全部重测一遍，测不通的自动停用，通了的按实测速度重新排序。
                healing = true
                scope.launch {
                    runCatching { repo.probeSources() }
                    val after = runCatching { repo.managedSources() }.getOrDefault(emptyList())
                    after.filter { it.enabled && it.latencyMs == null }
                        .forEach { repo.setSourceEnabled(it.id, false) }
                    sources = runCatching { repo.managedSources() }.getOrDefault(after)
                    healing = false
                    onChanged()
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

    fun openEditor(item: CinemaManagedSource) {
        editing = item
        editName = item.name
        editBase = item.baseUrl
        editStep = 0
        menuOpen = false
    }

    fun saveEditor() {
        val target = editing ?: return
        val base = editBase.trim().trimEnd('/')
        repo.setSourceOverride(
            id = target.id,
            name = editName.trim().takeIf { it.isNotBlank() },
            baseUrl = base.takeIf { it != target.baseUrl },
        )
        editing = null
        onChanged()
        reload += 1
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
            "编辑" -> openEditor(item)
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
            editing != null -> editing = null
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
                // 编辑弹层（输入台）自己收全部按键，这里直接放行。
                if (editing != null) return@onPreviewKeyEvent false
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
                    "OK 展开动作 · 可测速 / 编辑 / 停用 / 置顶 / 删除",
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
                                anchor = if (focused) editAnchor else null,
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

        // 编辑弹层：底部输入台，先名称后地址，两步走完直接落盘。
        editing?.let { target ->
            if (editStep == 0) {
                TvInputDeck(
                    spec = TvInputSpec(
                        key = "cinema.source.name",
                        title = "源名称",
                        hint = target.host + " · 只改这一台，主机配置不动",
                        kind = TvInputKind.Text,
                        tier = TvInputTier.Medium,
                        maxLength = 24,
                        candidates = { typed ->
                            sources.map { it.name }
                                .filter { TvPinyin.matches(it, typed) }
                                .map { TvInputCandidate(it) }
                        },
                    ),
                    initial = editName,
                    anchor = editAnchor.bounds,
                    onCancel = { editing = null },
                    onConfirm = {
                        editName = it.trim()
                        editStep = 1
                    },
                )
            } else {
                TvInputDeck(
                    spec = TvInputSpec(
                        key = "cinema.source.base",
                        title = "源地址",
                        hint = "https://api.example.com",
                        kind = TvInputKind.Address,
                        tier = TvInputTier.Wide,
                        maxLength = 120,
                        presets = listOf("https://", "http://"),
                        addressScheme = "https",
                        addressWithPath = true,
                        candidates = { typed ->
                            sources.map { it.baseUrl }
                                .filter { typed.isNotBlank() && it.contains(typed, true) }
                                .map { TvInputCandidate(it) }
                        },
                        validate = { raw ->
                            val base = raw.trim()
                            when {
                                base.isBlank() -> "地址不能为空"
                                !base.startsWith("http://") && !base.startsWith("https://") ->
                                    "地址要以 http:// 或 https:// 开头"
                                !base.substringAfter("://").contains('.') -> "域名看着不完整，再检查一下"
                                else -> null
                            }
                        },
                    ),
                    initial = editBase,
                    anchor = editAnchor.bounds,
                    onCancel = { editing = null },
                    onConfirm = {
                        editBase = it.trim()
                        saveEditor()
                    },
                )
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
    anchor: TvInputAnchorState? = null,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    Row(
        Modifier
            .fillMaxWidth()
            .then(if (anchor != null) Modifier.tvInputAnchor(anchor) else Modifier)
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
                "${item.kind} · ${item.host}",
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
