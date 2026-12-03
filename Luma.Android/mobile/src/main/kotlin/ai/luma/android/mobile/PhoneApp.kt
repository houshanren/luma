package ai.luma.android.mobile

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Photo
import androidx.compose.material.icons.outlined.Tv
import androidx.compose.material.icons.outlined.Wifi
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.AssetSummary
import ai.luma.android.core.DeviceKind
import ai.luma.android.core.HostInfo
import ai.luma.android.core.HostSession
import ai.luma.android.core.ThumbCache
import ai.luma.android.core.compatibilityMessage
import kotlinx.coroutines.launch

/// Android 手机端：底部五 Tab（胶囊指示器 + 手势条）、图库三列网格、影院深色概览。
/// 结构对齐 `docs/design/ui/luma-android-phone-prototype`，与 iPad / TV 不共用布局。
@Composable
fun PhoneApp() {
    val context = LocalContext.current
    val session = remember {
        HostSession(context.applicationContext, DeviceKind.AndroidPhone,
            android.os.Build.MODEL ?: "Android")
    }
    var tab by remember { mutableStateOf(Tab.Library) }
    var stage by remember { mutableStateOf<Stage>(if (session.isPaired) Stage.Loading else Stage.Unpaired) }
    var info by remember { mutableStateOf<HostInfo?>(null) }
    var assets by remember { mutableStateOf<List<AssetSummary>>(emptyList()) }
    var total by remember { mutableStateOf(0) }
    var showPair by remember { mutableStateOf(false) }
    var pairError by remember { mutableStateOf<String?>(null) }
    var pairing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    suspend fun load(reset: Boolean = true) {
        if (!session.isPaired) {
            stage = Stage.Unpaired
            return
        }
        stage = Stage.Loading
        try {
            info = session.info()
            val page = session.page(offset = if (reset) 0 else assets.size, limit = 60)
            if (page != null) {
                assets = if (reset) page.items else assets + page.items.filter { item -> assets.none { it.id == item.id } }
                total = page.total
            }
            stage = Stage.Ready
        } catch (error: Exception) {
            stage = Stage.Failed(error.message ?: "连不上主机")
        }
    }

    LaunchedEffect(Unit) {
        if (session.isPaired) load()
    }

    // 主机关掉了某个能力：它的页签连出现都不出现；正停在上面时退回图库。
    val visibleTabs = remember(info) { Tab.entries.filter { it.enabled(info) } }
    LaunchedEffect(visibleTabs) {
        if (visibleTabs.none { it == tab }) tab = visibleTabs.firstOrNull() ?: Tab.Me
    }

    MaterialTheme(
        colorScheme = lightColorScheme(primary = Luma.accent, background = Luma.bg, surface = Luma.bg),
    ) {
        Box(Modifier.fillMaxSize().background(Luma.bg)) {
            Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.systemBars)) {
                Box(Modifier.weight(1f)) {
                    when (tab) {
                        Tab.Library -> LibraryScreen(
                            info = info,
                            assets = assets,
                            total = total,
                            stage = stage,
                            session = session,
                            onRefresh = { scope.launch { load() } },
                            onLoadMore = { scope.launch { load(reset = false) } },
                            onPair = { showPair = true },
                        )
                        Tab.Cinema -> CinemaScreen()
                        Tab.Television -> PlaceholderScreen(
                            title = "电视",
                            headline = "直播与节目单",
                            body = "直播源在主机端配置；接入后这里显示频道表与时段节目单。",
                            icon = Icons.Outlined.Tv,
                        )
                        Tab.Assistant -> PlaceholderScreen(
                            title = "助手",
                            headline = "助手入口待接入",
                            body = "对话与工具调用走主机能力位，关闭时不显示入口。",
                            icon = Icons.Outlined.AutoAwesome,
                        )
                        Tab.Me -> MeScreen(
                            session = session,
                            info = info,
                            stage = stage,
                            onPair = { showPair = true },
                            onUnpair = {
                                session.unpair()
                                info = null
                                assets = emptyList()
                                total = 0
                                stage = Stage.Unpaired
                            },
                        )
                    }
                }
                // 版本对不上：照样读（多数情况还能用），但明确说该升哪一端。
                info?.compatibilityMessage()?.let { message ->
                    Text(
                        message,
                        fontSize = Luma.captionSize,
                        color = Luma.text2,
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(Luma.surface2)
                            .padding(horizontal = Luma.page, vertical = 8.dp),
                    )
                }
                PhoneTabBar(tabs = visibleTabs, selected = tab) { tab = it }
            }

            if (tab == Tab.Library || tab == Tab.Cinema) {
                FloatingActionButton(
                    onClick = { showPair = true },
                    containerColor = Luma.accent,
                    contentColor = Color.White,
                    shape = CircleShape,
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(end = 18.dp, bottom = 84.dp)
                        .size(52.dp),
                ) {
                    Icon(Icons.Filled.Add, contentDescription = "添加源")
                }
            }
        }

        if (showPair) {
            PairDialog(
                busy = pairing,
                error = pairError,
                onDismiss = {
                    showPair = false
                    pairError = null
                },
                onSubmit = { address, code ->
                    scope.launch {
                        pairing = true
                        pairError = null
                        try {
                            info = session.pair(address, code)
                            showPair = false
                            load()
                        } catch (error: Exception) {
                            pairError = error.message ?: "配对失败"
                        } finally {
                            pairing = false
                        }
                    }
                },
            )
        }
    }
}

private enum class Tab(val label: String, val icon: ImageVector) {
    Library("图库", Icons.Outlined.Photo),
    Cinema("影院", Icons.Outlined.Movie),
    Television("电视", Icons.Outlined.Tv),
    Assistant("助手", Icons.Outlined.AutoAwesome),
    Me("我的", Icons.Outlined.Person),
}

/** 主机的能力位决定页签出不出来；没连上主机时不隐瞒入口。 */
private fun Tab.enabled(info: HostInfo?): Boolean {
    val features = info?.features ?: return true
    return when (this) {
        Tab.Library -> features.library
        Tab.Cinema -> features.cinema
        Tab.Television -> features.television
        // 助手是端上能力，我的永远在。
        Tab.Assistant -> true
        Tab.Me -> true
    }
}

private sealed interface Stage {
    data object Unpaired : Stage
    data object Loading : Stage
    data object Ready : Stage
    data class Failed(val message: String) : Stage
}

// MARK: - 图库

@Composable
private fun LibraryScreen(
    info: HostInfo?,
    assets: List<AssetSummary>,
    total: Int,
    stage: Stage,
    session: HostSession,
    onRefresh: () -> Unit,
    onLoadMore: () -> Unit,
    onPair: () -> Unit,
) {
    var scope by remember { mutableStateOf(LibraryScope.All) }

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(start = Luma.page, end = Luma.page, top = 12.dp),
            verticalAlignment = Alignment.Bottom,
        ) {
            Column {
                Text("图库", fontSize = Luma.titleSize, fontWeight = FontWeight.Bold, color = Luma.text)
                Text(
                    "${info?.assetCount ?: total} 项 · ${info?.videoCount ?: 0} 段视频",
                    fontSize = Luma.captionSize,
                    color = Luma.text3,
                    modifier = Modifier.padding(top = 2.dp),
                )
            }
            Spacer(Modifier.weight(1f))
            Text("选择", fontSize = Luma.bodySize, color = Luma.accent, modifier = Modifier.clickable { })
        }

        ScopeSegments(scope) { scope = it }
        Spacer(Modifier.height(12.dp))
        AggregationRail(info)

        when {
            stage is Stage.Unpaired -> Notice(
                icon = Icons.Outlined.Wifi,
                title = "还没有配对主机",
                body = "配对后这里显示主机图库。",
                action = "输入配对码",
                onAction = onPair,
            )
            stage is Stage.Failed -> Notice(
                icon = Icons.Outlined.Wifi,
                title = "连不上主机",
                body = stage.message,
                action = "重试",
                onAction = onRefresh,
            )
            stage is Stage.Loading && assets.isEmpty() -> Box(
                Modifier.fillMaxWidth().padding(top = 80.dp),
                contentAlignment = Alignment.Center,
            ) { CircularProgressIndicator(color = Luma.accent, strokeWidth = 2.dp) }
            assets.isEmpty() -> Notice(
                icon = Icons.Outlined.Photo,
                title = "图库还是空的",
                body = "主机上添加照片后会出现在这里。",
                action = null,
                onAction = {},
            )
            else -> AssetGrid(assets, total, session, onLoadMore)
        }
    }
}

private enum class LibraryScope(val label: String) { Year("年"), Month("月"), All("所有照片") }

@Composable
private fun ScopeSegments(selection: LibraryScope, onSelect: (LibraryScope) -> Unit) {
    Row(
        Modifier
            .padding(horizontal = Luma.page, vertical = 12.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(Luma.surface2)
            .padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        LibraryScope.entries.forEach { item ->
            val selected = item == selection
            Box(
                Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(8.dp))
                    .background(if (selected) Color.White else Color.Transparent)
                    .clickable { onSelect(item) }
                    .padding(vertical = 7.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    item.label,
                    fontSize = 12.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (selected) Luma.text else Luma.text2,
                )
            }
        }
    }
}

@Composable
private fun AggregationRail(info: HostInfo?) {
    // 人物 / 场景 / 地点 / 关键词 / 回忆的主机侧聚合还没接，先按原型结构留位，不编造数字。
    val entries = listOf(
        Triple("人物", "—", "person"),
        Triple("场景", "—", "scene"),
        Triple("地点", "—", "place"),
        Triple("关键词", "—", "tag"),
        Triple("回忆", "${info?.videoCount ?: 0}", "memory"),
    )
    LazyRow(
        contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = Luma.page),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(entries.size) { index ->
            val (label, value, _) = entries[index]
            Column(
                Modifier
                    .width(104.dp)
                    .height(66.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(Luma.surface2)
                    .padding(8.dp),
                verticalArrangement = Arrangement.SpaceBetween,
            ) {
                Box(
                    Modifier.size(6.dp).clip(CircleShape).background(Luma.accent),
                )
                Column {
                    Text(label, fontSize = 13.sp, fontWeight = FontWeight.Medium, color = Luma.text)
                    Text(value, fontSize = Luma.microSize, color = Luma.text3)
                }
            }
        }
    }
}

@Composable
private fun AssetGrid(
    assets: List<AssetSummary>,
    total: Int,
    session: HostSession,
    onLoadMore: () -> Unit,
) {
    LazyVerticalGrid(
        columns = GridCells.Fixed(3),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
        contentPadding = androidx.compose.foundation.layout.PaddingValues(
            start = 2.dp, end = 2.dp, top = 12.dp, bottom = 24.dp,
        ),
        modifier = Modifier.fillMaxSize(),
    ) {
        items(assets, key = { it.id }) { asset ->
            AssetTile(asset, session)
        }
        if (assets.size < total) {
            item {
                Box(
                    Modifier
                        .aspectRatio(1f)
                        .clip(RoundedCornerShape(4.dp))
                        .background(Luma.surface2)
                        .clickable { onLoadMore() },
                    contentAlignment = Alignment.Center,
                ) {
                    Text("加载更多", fontSize = Luma.captionSize, color = Luma.accent)
                }
            }
        }
    }
}

@Composable
private fun AssetTile(asset: AssetSummary, session: HostSession) {
    Box(
        Modifier
            .aspectRatio(1f)
            .clip(RoundedCornerShape(4.dp))
            .background(Luma.surface2),
    ) {
        Thumbnail(asset.id, session, asset.name)
        if (asset.isVideo) {
            Text(
                timecode(asset.durationMs),
                fontSize = 9.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(5.dp)
                    .clip(RoundedCornerShape(4.dp))
                    .background(Color(0x80101318))
                    .padding(horizontal = 4.dp, vertical = 1.dp),
            )
        }
    }
}

@Composable
private fun Thumbnail(id: String, session: HostSession, label: String) {
    var bitmap by remember(id) { mutableStateOf(ThumbCache.get(id)) }
    LaunchedEffect(id) {
        if (bitmap == null) bitmap = session.thumbnail(id)
    }
    bitmap?.let {
        Image(
            bitmap = it.asImageBitmap(),
            contentDescription = label,
            contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxSize(),
        )
    }
}

private fun timecode(durationMs: Int): String {
    val seconds = (durationMs / 1000).coerceAtLeast(0)
    return "%d:%02d".format(seconds / 60, seconds % 60)
}

// MARK: - 影院

@Composable
private fun CinemaScreen() {
    val categories = listOf("全部", "电影", "剧集", "综艺", "纪录片", "演唱会", "动漫", "动画片")
    val filters = listOf("全部", "4K", "已看", "最近添加")
    var category by remember { mutableStateOf("全部") }

    Column(Modifier.fillMaxSize().background(Luma.mediaBg)) {
        Text(
            "影院",
            fontSize = Luma.titleSize,
            fontWeight = FontWeight.Bold,
            color = Luma.mediaText,
            modifier = Modifier.padding(start = Luma.page, top = 14.dp),
        )
        LazyRow(
            contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = Luma.page),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.padding(top = 14.dp),
        ) {
            items(categories.size) { index ->
                val name = categories[index]
                val selected = name == category
                Text(
                    name,
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    color = if (selected) Luma.gold else Luma.mediaText.copy(alpha = 0.72f),
                    modifier = Modifier
                        .clip(RoundedCornerShape(50))
                        .background(if (selected) Luma.mediaBg2 else Color(0xFF1C1F27))
                        .clickable { category = name }
                        .padding(horizontal = 12.dp, vertical = 7.dp),
                )
            }
        }
        LazyRow(
            contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = Luma.page),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.padding(top = 10.dp),
        ) {
            items(filters.size) { index ->
                Text(
                    filters[index],
                    fontSize = Luma.captionSize,
                    color = Luma.mediaText.copy(alpha = 0.65f),
                    modifier = Modifier
                        .clip(RoundedCornerShape(50))
                        .background(Color(0x1AFFFFFF))
                        .padding(horizontal = 10.dp, vertical = 5.dp),
                )
            }
        }
        Column(
            Modifier.fillMaxSize(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Icon(Icons.Outlined.Movie, contentDescription = null, tint = Luma.gold, modifier = Modifier.size(34.dp))
            Text("还没有影院内容", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Luma.mediaText,
                modifier = Modifier.padding(top = 8.dp))
            Text(
                "用技能码添加源后，这里出现海报墙与继续观看。",
                fontSize = Luma.captionSize,
                color = Luma.mediaText.copy(alpha = 0.6f),
                modifier = Modifier.padding(top = 4.dp),
            )
        }
    }
}

// MARK: - 概览与我的

@Composable
private fun PlaceholderScreen(title: String, headline: String, body: String, icon: ImageVector) {
    Column(Modifier.fillMaxSize().padding(horizontal = Luma.page)) {
        Text(title, fontSize = Luma.titleSize, fontWeight = FontWeight.Bold, color = Luma.text,
            modifier = Modifier.padding(top = 14.dp))
        Column(
            Modifier.fillMaxSize(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Icon(icon, contentDescription = null, tint = Luma.text4, modifier = Modifier.size(34.dp))
            Text(headline, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Luma.text,
                modifier = Modifier.padding(top = 10.dp))
            Text(body, fontSize = Luma.captionSize, color = Luma.text3,
                modifier = Modifier.padding(top = 6.dp))
        }
    }
}

@Composable
private fun Notice(
    icon: ImageVector,
    title: String,
    body: String,
    action: String?,
    onAction: () -> Unit,
) {
    Column(
        Modifier.fillMaxWidth().padding(top = 70.dp, start = 24.dp, end = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(icon, contentDescription = null, tint = Luma.text4, modifier = Modifier.size(34.dp))
        Text(title, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Luma.text,
            modifier = Modifier.padding(top = 10.dp))
        Text(body, fontSize = Luma.captionSize, color = Luma.text3,
            modifier = Modifier.padding(top = 4.dp))
        if (action != null) {
            Button(
                onClick = onAction,
                colors = ButtonDefaults.buttonColors(containerColor = Luma.accent),
                modifier = Modifier.padding(top = 14.dp),
            ) { Text(action, fontSize = 12.sp) }
        }
    }
}

@Composable
private fun MeScreen(
    session: HostSession,
    info: HostInfo?,
    stage: Stage,
    onPair: () -> Unit,
    onUnpair: () -> Unit,
) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Text("我的", fontSize = Luma.titleSize, fontWeight = FontWeight.Bold, color = Luma.text,
            modifier = Modifier.padding(start = Luma.page, top = 14.dp, bottom = 14.dp))

        Column(
            Modifier
                .padding(horizontal = Luma.page)
                .fillMaxWidth()
                .clip(RoundedCornerShape(13.dp))
                .background(Luma.surface2)
                .padding(14.dp),
        ) {
            Text(session.hostName ?: info?.hostName ?: "未配对",
                fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Luma.text)
            Text(
                when (stage) {
                    is Stage.Ready -> "${info?.libraryName ?: ""} · ${info?.assetCount ?: 0} 项 · ${info?.platform ?: ""}"
                    is Stage.Failed -> stage.message
                    Stage.Loading -> "正在连接…"
                    Stage.Unpaired -> "还没有配对主机"
                },
                fontSize = Luma.captionSize,
                color = Luma.text3,
                modifier = Modifier.padding(top = 4.dp),
            )
            session.endpoint?.let {
                Text("${it.host}:${it.port}", fontSize = 13.sp, color = Luma.text2,
                    modifier = Modifier.padding(top = 2.dp))
            }
            Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = onPair, colors = ButtonDefaults.buttonColors(containerColor = Luma.accent)) {
                    Text(if (session.isPaired) "重新配对" else "输入配对码", fontSize = 12.sp)
                }
                if (session.isPaired) {
                    TextButton(onClick = onUnpair) {
                        Text("断开这台主机", fontSize = 12.sp, color = Luma.danger)
                    }
                }
            }
        }

        Column(
            Modifier
                .padding(horizontal = Luma.page, vertical = 12.dp)
                .fillMaxWidth()
                .clip(RoundedCornerShape(13.dp))
                .background(Color.White)
                .padding(14.dp),
        ) {
            FactRow("令牌", if (session.isPaired) "已保存（SharedPreferences）" else "无")
            FactRow("缓存", "内存缩略图")
            FactRow("设备 ID", session.deviceID)
        }
    }
}

@Composable
private fun FactRow(key: String, value: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp)) {
        Text(key, fontSize = 12.sp, color = Luma.text2)
        Spacer(Modifier.weight(1f))
        Text(value, fontSize = 12.sp, color = Luma.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

// MARK: - 底部 Tab

@Composable
private fun PhoneTabBar(tabs: List<Tab>, selected: Tab, onSelect: (Tab) -> Unit) {
    Column(Modifier.fillMaxWidth().background(Luma.bg)) {
        Box(Modifier.fillMaxWidth().height(1.dp).background(Luma.line))
        Row(Modifier.fillMaxWidth().padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            tabs.forEach { item ->
                val active = item == selected
                Column(
                    Modifier.weight(1f).clickable { onSelect(item) },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Box(
                        Modifier
                            .size(width = 44.dp, height = 26.dp)
                            .clip(RoundedCornerShape(13.dp))
                            .background(if (active) Luma.accentSoft else Color.Transparent),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            item.icon,
                            contentDescription = item.label,
                            tint = if (active) Luma.accent else Luma.text3,
                            modifier = Modifier.size(19.dp),
                        )
                    }
                    Text(
                        item.label,
                        fontSize = 10.5.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (active) Luma.text else Luma.text2,
                        modifier = Modifier.padding(top = 2.dp),
                    )
                }
            }
        }
        // 手势条：Android 端专属，与 iOS 的 Tab Bar 形成直接差异。
        Box(Modifier.fillMaxWidth().height(18.dp), contentAlignment = Alignment.Center) {
            Box(Modifier.size(width = 118.dp, height = 4.dp).clip(CircleShape).background(Luma.text4))
        }
    }
}

// MARK: - 配对弹层

@Composable
private fun PairDialog(
    busy: Boolean,
    error: String?,
    onDismiss: () -> Unit,
    onSubmit: (String, String) -> Unit,
) {
    var address by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }

    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        title = { Text("连接主机", fontSize = 16.sp, fontWeight = FontWeight.SemiBold) },
        text = {
            Column {
                OutlinedTextField(
                    value = address,
                    onValueChange = { address = it },
                    label = { Text("主机地址") },
                    placeholder = { Text("192.168.1.20:8790") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                OutlinedTextField(
                    value = code,
                    onValueChange = { input -> code = input.filter { it.isDigit() }.take(6) },
                    label = { Text("配对码") },
                    placeholder = { Text("6 位数字") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth().padding(top = 8.dp),
                )
                if (error != null) {
                    Text(error, fontSize = 11.sp, color = Luma.danger, modifier = Modifier.padding(top = 8.dp))
                } else {
                    Text(
                        "配对码在主机「多端访问」页生成，5 分钟内有效，用过一次作废。",
                        fontSize = 11.sp,
                        color = Luma.text3,
                        modifier = Modifier.padding(top = 8.dp),
                    )
                }
            }
        },
        confirmButton = {
            Button(
                onClick = { onSubmit(address, code) },
                enabled = !busy && address.isNotBlank() && code.length == 6,
                colors = ButtonDefaults.buttonColors(containerColor = Luma.accent),
            ) {
                if (busy) {
                    CircularProgressIndicator(
                        modifier = Modifier.size(14.dp),
                        strokeWidth = 2.dp,
                        color = Color.White,
                    )
                } else {
                    Text("连接", fontSize = 12.sp)
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !busy) {
                Text("取消", fontSize = 12.sp, color = Luma.text2)
            }
        },
    )
}