package ai.luma.android.tv.local

import ai.luma.android.tv.theme.LocalTvFontScale
import ai.luma.android.tv.theme.LocalTvPalette
import ai.luma.android.tv.theme.TvPalette
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Apps
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Cloud
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Usb
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.draw.scale
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.datasource.DataSource
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

internal val localSections = listOf(
    "首页", "继续观看", "最近添加", "电影", "剧集", "动漫", "综艺", "纪录片", "合集", "4K HDR", "未识别", "按来源",
)

internal enum class LocalPanel { Sources, Channels, Filters, Search }

internal sealed interface LocalFlow {
    data object Providers : LocalFlow
    data class Qr(val provider: String) : LocalFlow
    data class Drives(val token: AliyunToken) : LocalFlow
    data class Dirs(val token: AliyunToken, val drive: AliyunDrive, val path: List<AliyunEntry>) : LocalFlow
    data object Smb : LocalFlow
    data object LocalPick : LocalFlow
    data class Done(val sourceId: String, val name: String) : LocalFlow
}

internal data class LocalPlay(
    val url: String,
    val title: String,
    val headers: Map<String, String> = emptyMap(),
    val factory: DataSource.Factory? = null,
)

/// 本地影院 P0：接入优先。空库先引导接入，接入后先目录浏览与试播。
@Composable
internal fun TvLocalCinema(
    firstFocus: FocusRequester,
    sourcesSignal: Int,
    channelsSignal: Int,
    filtersSignal: Int,
    searchSignal: Int,
    onPlayerActive: (Boolean) -> Unit,
    onOverlayActive: (Boolean) -> Unit,
    onExitToTop: (Int) -> Unit,
) {
    val context = LocalContext.current
    val palette = LocalTvPalette.current
    val fs = LocalTvFontScale.current
    val store = remember { LocalSourceStore(context) }
    val secrets = remember { LocalSecretStore(context) }
    val scope = rememberCoroutineScope()

    var sources by remember { mutableStateOf(store.all()) }
    var selectedId by remember { mutableStateOf<String?>(null) }
    var panel by remember { mutableStateOf<LocalPanel?>(null) }
    var flow by remember { mutableStateOf<LocalFlow?>(null) }
    var playing by remember { mutableStateOf<LocalPlay?>(null) }
    var section by remember { mutableStateOf("首页") }
    var filters by remember { mutableStateOf(emptySet<String>()) }
    var query by remember { mutableStateOf("") }
    var toast by remember { mutableStateOf<String?>(null) }
    var refreshTick by remember { mutableIntStateOf(0) }

    fun showToast(message: String) {
        toast = message
        scope.launch {
            delay(2200)
            if (toast == message) toast = null
        }
    }

    fun closePanel(backToTop: Boolean) {
        val index = when (panel) {
            LocalPanel.Sources -> 0
            LocalPanel.Channels -> 1
            LocalPanel.Filters -> 2
            LocalPanel.Search -> 3
            null -> 0
        }
        panel = null
        if (backToTop) onExitToTop(index)
    }

    LaunchedEffect(sourcesSignal) { if (sourcesSignal > 0) panel = LocalPanel.Sources }
    LaunchedEffect(channelsSignal) { if (channelsSignal > 0) panel = LocalPanel.Channels }
    LaunchedEffect(filtersSignal) { if (filtersSignal > 0) panel = LocalPanel.Filters }
    LaunchedEffect(searchSignal) { if (searchSignal > 0) panel = LocalPanel.Search }
    LaunchedEffect(panel) { onOverlayActive(panel != null) }
    DisposableEffect(Unit) {
        onDispose {
            onOverlayActive(false)
            onPlayerActive(false)
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(palette.bg),
    ) {
        if (playing != null) {
            LocalPlayer(
                play = playing!!,
                onBack = { playing = null },
                onActive = onPlayerActive,
            )
        } else {
            when {
                flow != null -> LocalFlowScreen(
                    flow = flow!!,
                    secrets = secrets,
                    palette = palette,
                    fs = fs,
                    onFlow = { flow = it },
                    onSourceAdded = { source ->
                        sources = store.add(source)
                        selectedId = source.id
                        refreshTick += 1
                    },
                    onToast = ::showToast,
                )

                sources.isEmpty() -> LocalAccessWizard(
                    palette = palette,
                    fs = fs,
                    firstFocus = firstFocus,
                    onCloud = { flow = LocalFlow.Providers },
                    onSmb = { flow = LocalFlow.Smb },
                    onLocal = { flow = LocalFlow.LocalPick },
                    onHost = { showToast("先在主页配对主机，再回来接入") },
                )

                selectedId == null -> LocalSourceOverview(
                    sources = sources,
                    palette = palette,
                    fs = fs,
                    selectedId = selectedId,
                    firstFocus = firstFocus,
                    onPick = { selectedId = it },
                    onAdd = { flow = LocalFlow.Providers },
                    onDelete = { source ->
                        sources = store.remove(source.id)
                        secrets.clear(source.id)
                        if (selectedId == source.id) selectedId = null
                        refreshTick += 1
                        showToast("已移除来源")
                    },
                )

                else -> {
                    val source = sources.firstOrNull { it.id == selectedId }
                    if (source == null) {
                        selectedId = null
                    } else {
                        LocalBrowser(
                            source = source,
                            secrets = secrets,
                            palette = palette,
                            fs = fs,
                            firstFocus = firstFocus,
                            refreshTick = refreshTick,
                            onBack = { selectedId = null },
                            onPlay = { play -> playing = play },
                            onToast = ::showToast,
                        )
                    }
                }
            }
        }

        if (panel != null && playing == null) {
            LocalPanelOverlay(
                panel = panel!!,
                sources = sources,
                section = section,
                filters = filters,
                query = query,
                palette = palette,
                fs = fs,
                onClose = { closePanel(false) },
                onBack = { closePanel(true) },
                onPickSource = { source ->
                    selectedId = source.id
                    panel = null
                },
                onPickSection = { value ->
                    section = value
                    panel = null
                },
                onToggleFilter = { value ->
                    filters = if (value in filters) filters - value else filters + value
                },
                onClearFilters = { filters = emptySet() },
                onApplyFilters = { panel = null },
                onQuery = { query = it },
                onAdd = {
                    panel = null
                    flow = LocalFlow.Providers
                },
            )
        }

        toast?.let { LocalToast(it, palette) }
    }
}

// ------------------------------------------------------------
// 空库接入向导
// ------------------------------------------------------------

@Composable
private fun LocalAccessWizard(
    palette: TvPalette,
    fs: Float,
    firstFocus: FocusRequester,
    onCloud: () -> Unit,
    onSmb: () -> Unit,
    onLocal: () -> Unit,
    onHost: () -> Unit,
) {
    Column(
        Modifier
            .fillMaxSize()
            .padding(horizontal = 28.dp, vertical = 26.dp),
    ) {
        Text("本地影院 · 第一次使用", color = palette.accent, fontSize = (11 * fs).sp, letterSpacing = 2.sp)
        Spacer(Modifier.height(10.dp))
        Text("把片子接进来", color = palette.text, fontSize = (30 * fs).sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(8.dp))
        Text(
            "本地影院只读，不会改动你的文件。先接一个来源，再接目录浏览与试播。",
            color = palette.text2,
            fontSize = (13 * fs).sp,
        )
        Spacer(Modifier.height(26.dp))
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            LocalAccessCard(
                modifier = Modifier.weight(1f).focusRequester(firstFocus),
                palette = palette,
                fs = fs,
                icon = Icons.Outlined.Cloud,
                title = "网盘",
                sub = "阿里 / 夸克 / 115 / 百度",
                detail = "手机扫码，不在电视上输入账号密码。",
                onClick = onCloud,
            )
            LocalAccessCard(
                modifier = Modifier.weight(1f),
                palette = palette,
                fs = fs,
                icon = Icons.Outlined.Storage,
                title = "网络存储",
                sub = "NAS · 电脑共享 · WebDAV",
                detail = "填一次地址，之后自动记住。",
                onClick = onSmb,
            )
            LocalAccessCard(
                modifier = Modifier.weight(1f),
                palette = palette,
                fs = fs,
                icon = Icons.Outlined.Usb,
                title = "本机",
                sub = "U 盘 · 移动硬盘",
                detail = "系统目录授权，不申请整盘权限。",
                onClick = onLocal,
            )
            LocalAccessCard(
                modifier = Modifier.weight(1f),
                palette = palette,
                fs = fs,
                icon = Icons.Outlined.Computer,
                title = "主机",
                sub = "家里 Mac 的片库",
                detail = "已经配好的主机片库，电视只读消费。",
                onClick = onHost,
            )
        }
        Spacer(Modifier.height(20.dp))
        Text(
            "接入后可随时在顶栏「源」里管理；扫描、刮削与海报墙在下一阶段。",
            color = palette.text3,
            fontSize = (11.5f * fs).sp,
        )
    }
}

@Composable
private fun LocalAccessCard(
    modifier: Modifier,
    palette: TvPalette,
    fs: Float,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    sub: String,
    detail: String,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Column(
        modifier
            .onFocusChanged { focused = it.isFocused }
            .onPreviewKeyEvent { event ->
                if (event.type == KeyEventType.KeyDown &&
                    (event.key == Key.Enter || event.key == Key.DirectionCenter)
                ) {
                    onClick(); true
                } else false
            }
            .focusable()
            .clip(RoundedCornerShape(22.dp))
            .background(if (focused) palette.surface3 else palette.surface)
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) Color.White.copy(alpha = 0.82f) else palette.line,
                RoundedCornerShape(22.dp),
            )
            .scale(if (focused) 1.02f else 1f)
            .padding(22.dp),
    ) {
        Box(
            Modifier
                .size(54.dp)
                .clip(RoundedCornerShape(16.dp))
                .background(palette.accentSoft),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, null, tint = palette.accent, modifier = Modifier.size(26.dp))
        }
        Spacer(Modifier.height(22.dp))
        Text(title, color = palette.text, fontSize = (21 * fs).sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(6.dp))
        Text(sub, color = palette.text, fontSize = (12.5f * fs).sp)
        Spacer(Modifier.height(8.dp))
        Text(detail, color = palette.text2, fontSize = (11.5f * fs).sp, lineHeight = (18 * fs).sp)
        Spacer(Modifier.height(20.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text("开始接入", color = palette.text3, fontSize = (11.5f * fs).sp)
            Spacer(Modifier.weight(1f))
            Text("进入 ›", color = palette.accent, fontSize = (12 * fs).sp)
        }
    }
}

// ------------------------------------------------------------
// 来源总览
// ------------------------------------------------------------

@Composable
private fun LocalSourceOverview(
    sources: List<LocalSource>,
    palette: TvPalette,
    fs: Float,
    selectedId: String?,
    firstFocus: FocusRequester,
    onPick: (String) -> Unit,
    onAdd: () -> Unit,
    onDelete: (LocalSource) -> Unit,
) {
    Column(
        Modifier
            .fillMaxSize()
            .padding(horizontal = 28.dp, vertical = 24.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text("本地影院 · 源", color = palette.accent, fontSize = (11 * fs).sp, letterSpacing = 2.sp)
                Spacer(Modifier.height(8.dp))
                Text("已接入 ${sources.size} 个来源", color = palette.text, fontSize = (28 * fs).sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.height(6.dp))
                Text("选择来源进入目录浏览；扫描与建库在下一阶段。", color = palette.text2, fontSize = (12.5f * fs).sp)
            }
            LocalAction("添加来源", palette, fs, primary = true, onClick = onAdd)
        }
        Spacer(Modifier.height(22.dp))
        LazyColumn(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            itemsIndexed(sources, key = { _, source -> source.id }) { index, source ->
                LocalFocusRow(
                    palette = palette,
                    focusedBorder = source.id == selectedId,
                    modifier = if (index == 0) Modifier.focusRequester(firstFocus) else Modifier,
                    onClick = { onPick(source.id) },
                ) {
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(
                            Modifier
                                .size(46.dp)
                                .clip(RoundedCornerShape(14.dp))
                                .background(palette.accentSoft),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(sourceIcon(source.kind), null, tint = palette.accent, modifier = Modifier.size(22.dp))
                        }
                        Spacer(Modifier.width(14.dp))
                        Column(Modifier.weight(1f)) {
                            Text(source.name, color = palette.text, fontSize = (15 * fs).sp, fontWeight = FontWeight.Medium)
                            Spacer(Modifier.height(4.dp))
                            Text(source.detail, color = palette.text2, fontSize = (11.5f * fs).sp)
                        }
                        Text(source.kind.label, color = palette.text3, fontSize = (11 * fs).sp)
                        Spacer(Modifier.width(14.dp))
                        LocalSmallAction("打开", palette, fs) { onPick(source.id) }
                        Spacer(Modifier.width(8.dp))
                        LocalSmallAction("移除", palette, fs, danger = true) { onDelete(source) }
                    }
                }
            }
        }
    }
}

// ------------------------------------------------------------
// 面板（源 / 栏目 / 筛选 / 搜索）
// ------------------------------------------------------------

@Composable
private fun LocalPanelOverlay(
    panel: LocalPanel,
    sources: List<LocalSource>,
    section: String,
    filters: Set<String>,
    query: String,
    palette: TvPalette,
    fs: Float,
    onClose: () -> Unit,
    onBack: () -> Unit,
    onPickSource: (LocalSource) -> Unit,
    onPickSection: (String) -> Unit,
    onToggleFilter: (String) -> Unit,
    onClearFilters: () -> Unit,
    onApplyFilters: () -> Unit,
    onQuery: (String) -> Unit,
    onAdd: () -> Unit,
) {
    BackHandler { onBack() }
    Box(Modifier.fillMaxSize()) {
        Box(
            Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.48f)),
        )
        Row(Modifier.fillMaxSize()) {
            Column(
                Modifier
                    .width(430.dp)
                    .fillMaxHeight()
                    .background(palette.surface)
                    .border(1.dp, palette.line)
                    .padding(18.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        when (panel) {
                            LocalPanel.Sources -> "源"
                            LocalPanel.Channels -> "栏目"
                            LocalPanel.Filters -> "筛选"
                            LocalPanel.Search -> "搜索"
                        },
                        color = palette.text,
                        fontSize = (20 * fs).sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Spacer(Modifier.weight(1f))
                    LocalSmallAction("关闭", palette, fs, onClick = onClose)
                }
                Spacer(Modifier.height(16.dp))
                when (panel) {
                    LocalPanel.Sources -> PanelSources(sources, palette, fs, onPickSource, onAdd)
                    LocalPanel.Channels -> PanelChannels(section, palette, fs, onPickSection)
                    LocalPanel.Filters -> PanelFilters(filters, palette, fs, onToggleFilter, onClearFilters, onApplyFilters)
                    LocalPanel.Search -> PanelSearch(query, palette, fs, onQuery)
                }
            }
            Box(Modifier.weight(1f).fillMaxHeight())
        }
    }
}

@Composable
private fun PanelSources(
    sources: List<LocalSource>,
    palette: TvPalette,
    fs: Float,
    onPick: (LocalSource) -> Unit,
    onAdd: () -> Unit,
) {
    if (sources.isEmpty()) {
        LocalEmpty("还没有来源", "接一个网盘、NAS 或 U 盘开始。", palette, fs)
        return
    }
    LazyColumn(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        items(sources, key = { it.id }) { source ->
            LocalFocusRow(palette, onClick = { onPick(source) }) {
                Row(
                    Modifier.fillMaxWidth().padding(14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(sourceIcon(source.kind), null, tint = palette.accent, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text(source.name, color = palette.text, fontSize = (13 * fs).sp)
                        Text(source.detail, color = palette.text3, fontSize = (11 * fs).sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Text(source.kind.label, color = palette.text3, fontSize = (10.5f * fs).sp)
                }
            }
        }
        item {
            Spacer(Modifier.height(6.dp))
            LocalAction("添加来源", palette, fs, primary = true, onClick = onAdd)
        }
    }
}

@Composable
private fun PanelChannels(
    section: String,
    palette: TvPalette,
    fs: Float,
    onPick: (String) -> Unit,
) {
    LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        items(localSections) { item ->
            LocalFocusRow(palette, focusedBorder = item == section, onClick = { onPick(item) }) {
                Text(
                    item,
                    color = if (item == section) palette.accent else palette.text,
                    fontSize = (13 * fs).sp,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 13.dp),
                )
            }
        }
    }
}

@Composable
private fun PanelFilters(
    filters: Set<String>,
    palette: TvPalette,
    fs: Float,
    onToggle: (String) -> Unit,
    onClear: () -> Unit,
    onApply: () -> Unit,
) {
    val groups = listOf(
        "来源" to listOf("阿里云盘", "NAS", "本机"),
        "分辨率" to listOf("4K", "1080P", "720P"),
        "规格" to listOf("HDR10", "杜比视界", "Atmos", "DTS-HD"),
        "观看状态" to listOf("未看", "进行中", "已看完"),
        "排序" to listOf("最近添加", "评分", "年份", "片名"),
    )
    LazyColumn(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        groups.forEach { (title, items) ->
            item {
                Text(title, color = palette.text3, fontSize = (11 * fs).sp)
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    items.forEach { value ->
                        LocalChip(
                            text = value,
                            selected = value in filters,
                            palette = palette,
                            fs = fs,
                        ) { onToggle(value) }
                    }
                }
            }
        }
        item {
            Spacer(Modifier.height(6.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                LocalAction("清空", palette, fs, onClick = onClear)
                LocalAction("应用筛选", palette, fs, primary = true, onClick = onApply)
            }
        }
    }
}

@Composable
private fun PanelSearch(
    query: String,
    palette: TvPalette,
    fs: Float,
    onQuery: (String) -> Unit,
) {
    Column {
        LocalTextField(
            value = query,
            onValueChange = onQuery,
            placeholder = "搜片名、拼音、年份…",
            palette = palette,
            fs = fs,
        )
        Spacer(Modifier.height(18.dp))
        if (query.isBlank()) {
            LocalEmpty("输入片名开始搜索", "建库后支持片名、拼音与年份。", palette, fs)
        } else {
            LocalEmpty("还没有建库", "「$query」暂时没有结果；扫描与索引在下一阶段。", palette, fs)
        }
    }
}

// ------------------------------------------------------------
// 播放
// ------------------------------------------------------------

@Composable
private fun LocalPlayer(
    play: LocalPlay,
    onBack: () -> Unit,
    onActive: (Boolean) -> Unit,
) {
    LaunchedEffect(play) { onActive(true) }
    DisposableEffect(Unit) { onDispose { onActive(false) } }
    ai.luma.android.tv.player.TvPlayerSurface(
        url = play.url,
        headers = play.headers,
        isLive = false,
        title = play.title,
        onBack = onBack,
        dataSourceFactory = play.factory,
    )
}

// ------------------------------------------------------------
// 通用小件
// ------------------------------------------------------------

@Composable
internal fun LocalFocusRow(
    palette: TvPalette,
    focusedBorder: Boolean = false,
    onClick: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box(
        Modifier
            .fillMaxWidth()
            .then(modifier)
            .onFocusChanged { focused = it.isFocused }
            .then(
                if (onClick != null) {
                    Modifier.onPreviewKeyEvent { event ->
                        if (event.type == KeyEventType.KeyDown &&
                            (event.key == Key.Enter || event.key == Key.DirectionCenter)
                        ) {
                            onClick(); true
                        } else false
                    }
                } else Modifier
            )
            .clip(RoundedCornerShape(14.dp))
            .background(if (focused) palette.surface3 else palette.surface)
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) Color.White.copy(alpha = 0.8f) else if (focusedBorder) palette.accent else palette.line,
                RoundedCornerShape(14.dp),
            )
            .focusable(),
        content = content,
    )
}

@Composable
internal fun LocalAction(
    text: String,
    palette: TvPalette,
    fs: Float,
    primary: Boolean = false,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box(
        Modifier
            .onFocusChanged { focused = it.isFocused }
            .onPreviewKeyEvent { event ->
                if (event.type == KeyEventType.KeyDown &&
                    (event.key == Key.Enter || event.key == Key.DirectionCenter)
                ) {
                    onClick(); true
                } else false
            }
            .focusable()
            .clip(RoundedCornerShape(999.dp))
            .background(if (primary) palette.accentSoft else palette.surface2)
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) Color.White.copy(alpha = 0.8f) else if (primary) palette.accent else palette.line,
                RoundedCornerShape(999.dp),
            )
            .scale(if (focused) 1.05f else 1f)
            .padding(horizontal = 18.dp, vertical = 11.dp),
    ) {
        Text(text, color = if (primary) palette.accent else palette.text, fontSize = (12.5f * fs).sp)
    }
}

@Composable
internal fun LocalSmallAction(
    text: String,
    palette: TvPalette,
    fs: Float,
    danger: Boolean = false,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box(
        Modifier
            .then(modifier)
            .onFocusChanged { focused = it.isFocused }
            .onPreviewKeyEvent { event ->
                if (event.type == KeyEventType.KeyDown &&
                    (event.key == Key.Enter || event.key == Key.DirectionCenter)
                ) {
                    onClick(); true
                } else false
            }
            .focusable()
            .clip(RoundedCornerShape(999.dp))
            .background(palette.surface2)
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) Color.White.copy(alpha = 0.8f) else palette.line,
                RoundedCornerShape(999.dp),
            )
            .padding(horizontal = 12.dp, vertical = 7.dp),
    ) {
        Text(
            text,
            color = if (danger) palette.text3 else palette.text2,
            fontSize = (11 * fs).sp,
        )
    }
}

@Composable
internal fun LocalChip(
    text: String,
    selected: Boolean,
    palette: TvPalette,
    fs: Float,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Box(
        Modifier
            .onFocusChanged { focused = it.isFocused }
            .onPreviewKeyEvent { event ->
                if (event.type == KeyEventType.KeyDown &&
                    (event.key == Key.Enter || event.key == Key.DirectionCenter)
                ) {
                    onClick(); true
                } else false
            }
            .focusable()
            .clip(RoundedCornerShape(999.dp))
            .background(if (selected) palette.accentSoft else palette.surface2)
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) Color.White.copy(alpha = 0.8f) else if (selected) palette.accent else palette.line,
                RoundedCornerShape(999.dp),
            )
            .padding(horizontal = 12.dp, vertical = 8.dp),
    ) {
        Text(text, color = if (selected) palette.accent else palette.text2, fontSize = (11.5f * fs).sp)
    }
}

@Composable
internal fun LocalTextField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    palette: TvPalette,
    fs: Float,
    modifier: Modifier = Modifier,
) {
    var focused by remember { mutableStateOf(false) }
    BasicTextField(
        value = value,
        onValueChange = onValueChange,
        singleLine = true,
        textStyle = TextStyle(color = palette.text, fontSize = (14 * fs).sp),
        cursorBrush = SolidColor(palette.accent),
        modifier = modifier
            .fillMaxWidth()
            .onFocusChanged { focused = it.isFocused }
            .clip(RoundedCornerShape(12.dp))
            .background(palette.surface2)
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) palette.accent else palette.line,
                RoundedCornerShape(12.dp),
            )
            .padding(horizontal = 14.dp, vertical = 12.dp),
        decorationBox = { inner ->
            Box {
                if (value.isEmpty()) {
                    Text(placeholder, color = palette.text3, fontSize = (13 * fs).sp)
                }
                inner()
            }
        },
    )
}

@Composable
internal fun LocalEmpty(
    title: String,
    detail: String,
    palette: TvPalette,
    fs: Float,
) {
    Column(
        Modifier.fillMaxWidth().padding(vertical = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(Icons.Outlined.Folder, null, tint = palette.text3, modifier = Modifier.size(34.dp))
        Spacer(Modifier.height(10.dp))
        Text(title, color = palette.text, fontSize = (15 * fs).sp)
        Spacer(Modifier.height(6.dp))
        Text(detail, color = palette.text3, fontSize = (11.5f * fs).sp)
    }
}

@Composable
internal fun LocalToast(message: String, palette: TvPalette) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
        Text(
            message,
            color = palette.text,
            fontSize = 12.sp,
            modifier = Modifier
                .padding(bottom = 28.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(palette.surface3)
                .border(1.dp, palette.line, RoundedCornerShape(12.dp))
                .padding(horizontal = 16.dp, vertical = 11.dp),
        )
    }
}

@Composable
internal fun AutoFocus(delayMs: Long = 80): FocusRequester {
    val requester = remember { FocusRequester() }
    LaunchedEffect(Unit) {
        delay(delayMs)
        runCatching { requester.requestFocus() }
    }
    return requester
}

internal fun sourceIcon(kind: LocalSourceKind) = when (kind) {
    LocalSourceKind.CLOUD -> Icons.Outlined.Cloud
    LocalSourceKind.SMB, LocalSourceKind.WEBDAV -> Icons.Outlined.Storage
    LocalSourceKind.LOCAL -> Icons.Outlined.Usb
    LocalSourceKind.HOST -> Icons.Outlined.Computer
}

internal fun sizeText(bytes: Long): String = when {
    bytes >= 1L shl 30 -> String.format("%.1f GB", bytes / 1073741824.0)
    bytes >= 1L shl 20 -> String.format("%.0f MB", bytes / 1048576.0)
    bytes >= 1L shl 10 -> String.format("%.0f KB", bytes / 1024.0)
    bytes > 0 -> "$bytes B"
    else -> "—"
}