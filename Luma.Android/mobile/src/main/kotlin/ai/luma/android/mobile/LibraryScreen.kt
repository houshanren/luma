package ai.luma.android.mobile

import android.Manifest
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.List
import androidx.compose.material.icons.outlined.Photo
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Wifi
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.LocalAsset
import ai.luma.android.core.LocalGallery
import ai.luma.android.core.WebSupport
import ai.luma.contract.HostAlbumNode
import ai.luma.contract.HostAssetSummary
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

private enum class LibrarySegment(val label: String) { Photos("照片"), Albums("相簿"), Search("搜索") }
private enum class TimeScope(val label: String) { Year("年"), Month("月"), Day("日"), All("所有照片") }

/// 一条合并后的图库条目：主机条目或本机条目，按拍摄时间排序。
data class GalleryEntry(
    val key: String,
    val name: String,
    val capturedAtMs: Long,
    val isVideo: Boolean,
    val durationMs: Int,
    val width: Int,
    val height: Int,
    val host: HostAssetSummary? = null,
    val local: LocalAsset? = null,
)

private fun hostEntry(asset: HostAssetSummary) = GalleryEntry(
    key = "host:${asset.id}",
    name = asset.name,
    capturedAtMs = asset.capturedAtEpoch * 1000L,
    isVideo = asset.isVideo,
    durationMs = asset.durationMs,
    width = asset.width,
    height = asset.height,
    host = asset,
)

private fun localEntry(asset: LocalAsset) = GalleryEntry(
    key = "local:${asset.id}",
    name = asset.name,
    capturedAtMs = asset.capturedAtMs,
    isVideo = asset.isVideo,
    durationMs = asset.durationMs,
    width = asset.width,
    height = asset.height,
    local = asset,
)

@Composable
fun LibraryScreen(app: LumaApp) {
    val tokens = Luma.tokens
    var segment by remember { mutableStateOf(LibrarySegment.Photos) }
    var selecting by remember { mutableStateOf(false) }
    var selection by remember { mutableStateOf(setOf<String>()) }
    var viewerIndex by remember { mutableIntStateOf(-1) }
    var viewerList by remember { mutableStateOf<List<GalleryEntry>>(emptyList()) }
    var openAlbum by remember { mutableStateOf<HostAlbumNode?>(null) }
    var openBucket by remember { mutableStateOf<Long?>(null) }
    var libraryMenu by remember { mutableStateOf(false) }

    val context = LocalContext.current
    val permissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { app.requestLocalReload() }

    LaunchedEffect(Unit) {
        if (!LocalGallery.hasPermission(context)) {
            permissionLauncher.launch(LocalGallery.permissions())
        } else if (!app.localReady) {
            app.loadLocal()
        }
    }

    // 相簿：本机按 bucket 聚合，主机按 /v1/library/albums 的节点。
    var hostAlbums by remember { mutableStateOf<List<HostAlbumNode>>(emptyList()) }
    LaunchedEffect(app.assets.size, app.session.isPaired) {
        if (app.session.isPaired) hostAlbums = app.session.albums()
    }

    val entries = remember(app.assets, app.localAssets) {
        val host = app.assets.map(::hostEntry)
        val local = app.localAssets.map(::localEntry)
        (host + local).sortedByDescending { it.capturedAtMs }
    }

    BackHandler(enabled = selecting) { selecting = false; selection = emptySet() }
    BackHandler(enabled = openAlbum != null) { openAlbum = null }
    BackHandler(enabled = openBucket != null) { openBucket = null }
    BackHandler(enabled = viewerIndex >= 0) { viewerIndex = -1 }

    // 全屏查看时收起底部胶囊栏（iOS 用 fullScreenCover 达到同样效果）。
    LaunchedEffect(viewerIndex >= 0) { app.immersive = viewerIndex >= 0 }
    androidx.compose.runtime.DisposableEffect(Unit) {
        onDispose { app.immersive = false }
    }

    Box(Modifier.fillMaxSize().background(tokens.bg)) {
        Column(Modifier.fillMaxSize()) {
            // 顶栏：分段 + 右侧动作。
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = LumaSpace.page)
                    .padding(top = 6.dp, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                LumaSegmented(
                    items = LibrarySegment.entries,
                    label = { it.label },
                    selection = segment,
                    onSelect = {
                        segment = it
                        selecting = false
                        selection = emptySet()
                    },
                    modifier = Modifier.weight(1f),
                )
                if (segment == LibrarySegment.Photos) {
                    Text(
                        if (selecting) "完成" else "选择",
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = tokens.accent,
                        modifier = Modifier
                            .padding(start = 8.dp)
                            .clickable {
                                selecting = !selecting
                                if (!selecting) selection = emptySet()
                            },
                    )
                }
                LumaCircleButton(Icons.Outlined.MoreHoriz, "更多") { libraryMenu = true }
                Spacer(Modifier.width(6.dp))
            }

            when (segment) {
                LibrarySegment.Photos -> PhotosTab(
                    app = app,
                    entries = entries,
                    selecting = selecting,
                    selection = selection,
                    onToggleSelection = { entry ->
                        selection = if (entry.key in selection) selection - entry.key else selection + entry.key
                    },
                    onOpen = { list, index ->
                        viewerList = list
                        viewerIndex = index
                    },
                    onMenu = { libraryMenu = true },
                )
                LibrarySegment.Albums -> AlbumsTab(
                    app = app,
                    hostAlbums = hostAlbums,
                    onOpenBucket = { openBucket = it },
                    onOpenHostAlbum = { openAlbum = it },
                )
                LibrarySegment.Search -> SearchTab(app = app, entries = entries) { list, index ->
                    viewerList = list
                    viewerIndex = index
                }
            }
        }

        if (viewerIndex >= 0 && viewerList.isNotEmpty()) {
            GalleryViewer(
                app = app,
                entries = viewerList,
                startIndex = viewerIndex.coerceIn(0, viewerList.lastIndex),
                onClose = { viewerIndex = -1 },
            )
        }

        openBucket?.let { bucket ->
            val items = app.localAssets.filter { it.bucketID == bucket }
            AlbumDetailPage(
                title = items.firstOrNull()?.bucketName ?: "相簿",
                entries = items.map(::localEntry),
                app = app,
                onClose = { openBucket = null },
                onOpen = { list, index ->
                    viewerList = list
                    viewerIndex = index
                },
            )
        }

        openAlbum?.let { album ->
            HostAlbumPage(app = app, album = album, onClose = { openAlbum = null })
        }

        if (libraryMenu) {
            LibraryMenuSheet(
                onClose = { libraryMenu = false },
                onRecent = { libraryMenu = false; app.showToast("最近删除 · 端上还没有本机回收站") },
                onHealth = { libraryMenu = false; app.showToast("图库体检 · 待接入") },
                onCategories = { libraryMenu = false },
                onSettings = { libraryMenu = false },
            )
        }
    }
}

// MARK: - 照片

@Composable
private fun PhotosTab(
    app: LumaApp,
    entries: List<GalleryEntry>,
    selecting: Boolean,
    selection: Set<String>,
    onToggleSelection: (GalleryEntry) -> Unit,
    onOpen: (List<GalleryEntry>, Int) -> Unit,
    onMenu: () -> Unit,
) {
    val tokens = Luma.tokens
    var scope by remember { mutableStateOf(TimeScope.All) }
    var columns by remember { mutableIntStateOf(app.prefs.libraryColumns) }
    var listLayout by remember { mutableStateOf(false) }

    val grouped = remember(entries, scope) {
        var order = mutableListOf<String>()
        val buckets = linkedMapOf<String, MutableList<GalleryEntry>>()
        entries.forEach { entry ->
            val label = groupLabel(entry.capturedAtMs, scope)
            if (label !in buckets) order += label
            buckets.getOrPut(label) { mutableListOf() } += entry
        }
        order.map { it to (buckets[it] ?: mutableListOf()) }
    }

    if (entries.isEmpty() && !app.loading && app.localReady) {
        Column(Modifier.fillMaxSize()) {
            Spacer(Modifier.height(40.dp))
            EmptyLibraryNotice(app, onPair = { app.showPairing = true })
        }
        return
    }

    Column(Modifier.fillMaxSize()) {
        // 时间粒度 + 列数 + 布局
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = LumaSpace.page)
                .padding(top = 2.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            TimeScope.entries.forEach { item ->
                val active = scope == item
                Column(
                    Modifier
                        .clickable { scope = item }
                        .padding(end = 14.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text(
                        item.label,
                        fontSize = 12.5.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (active) tokens.text else tokens.text3,
                    )
                    Spacer(Modifier.height(3.dp))
                    Box(
                        Modifier
                            .width(if (active) 14.dp else 0.dp)
                            .height(2.dp)
                            .clip(CircleShape)
                            .background(if (active) tokens.accent else Color.Transparent),
                    )
                }
            }
            Spacer(Modifier.weight(1f))
            if (!listLayout) {
                Box(
                    Modifier
                        .size(30.dp)
                        .clip(RoundedCornerShape(9.dp))
                        .background(tokens.surface2)
                        .clickable {
                            columns = if (columns >= 5) 3 else columns + 1
                            app.prefs.libraryColumns = columns
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Outlined.GridView, "列数", tint = tokens.text2, modifier = Modifier.size(15.dp))
                }
                Spacer(Modifier.width(8.dp))
            }
            Box(
                Modifier
                    .size(30.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(tokens.surface2)
                    .clickable { listLayout = !listLayout },
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    if (listLayout) Icons.Outlined.GridView else Icons.Outlined.List,
                    "布局",
                    tint = tokens.text2,
                    modifier = Modifier.size(15.dp),
                )
            }
        }

        AggregationRail(app = app, onMore = onMenu)

        if (listLayout) {
            LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(bottom = 110.dp),
            ) {
                grouped.forEach { (title, items) ->
                    item(key = "h-$title") { DayHeader(title, items.size, scope) }
                    items(items, key = { it.key }) { entry ->
                        ListRow(app, entry) {
                            val index = items.indexOf(entry)
                            onOpen(items, index)
                        }
                    }
                }
            }
        } else {
            LazyVerticalGrid(
                columns = GridCells.Fixed(columns),
                horizontalArrangement = Arrangement.spacedBy(2.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
                contentPadding = PaddingValues(start = 2.dp, end = 2.dp, bottom = 110.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                grouped.forEach { (title, items) ->
                    item(key = "h-$title", span = { GridItemSpan(maxLineSpan) }) {
                        DayHeader(title, items.size, scope)
                    }
                    items(items.size, key = { items[it].key }) { index ->
                        val entry = items[index]
                        GridTile(
                            app = app,
                            entry = entry,
                            selected = entry.key in selection,
                            selecting = selecting,
                        ) {
                            if (selecting) onToggleSelection(entry) else onOpen(items, index)
                        }
                    }
                }
            }
        }
    }
}

private fun groupLabel(ms: Long, scope: TimeScope): String {
    val date = Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault()).toLocalDate()
    val today = LocalDate.now()
    return when (scope) {
        TimeScope.Year -> "${date.year}年"
        TimeScope.Month -> "${date.year}年 ${date.monthValue} 月"
        TimeScope.Day, TimeScope.All -> when (date) {
            today -> "今天"
            today.minusDays(1) -> "昨天"
            else -> date.format(DateTimeFormatter.ofPattern("M月d日 EEEE", Locale.CHINA))
        }
    }
}

@Composable
private fun DayHeader(title: String, count: Int, scope: TimeScope) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .background(tokens.bg)
            .padding(horizontal = LumaSpace.page, vertical = 8.dp),
        verticalAlignment = Alignment.Bottom,
    ) {
        Text(
            title,
            fontSize = if (scope == TimeScope.Year) 20.sp else 13.5.sp,
            fontWeight = if (scope == TimeScope.Year) FontWeight.Bold else FontWeight.SemiBold,
            color = tokens.text,
        )
        if (scope != TimeScope.Year) {
            Spacer(Modifier.width(6.dp))
            Text("$count 项", fontSize = 11.sp, color = tokens.text4)
        }
    }
}

@Composable
private fun GridTile(
    app: LumaApp,
    entry: GalleryEntry,
    selected: Boolean,
    selecting: Boolean,
    onClick: () -> Unit,
) {
    val tokens = Luma.tokens
    Box(
        Modifier
            .aspectRatio(1f)
            .clip(RoundedCornerShape(if (selected) 6.dp else 2.dp))
            .background(tokens.surface2)
            .clickable { onClick() },
    ) {
        if (entry.host != null) {
            LumaImage(
                url = app.hostThumbURL(entry.host.id, 400),
                headers = app.hostAuthHeaders(),
                modifier = Modifier.fillMaxSize(),
            )
        } else if (entry.local != null) {
            LocalThumb(app, entry.local, modifier = Modifier.fillMaxSize())
        }
        if (entry.isVideo && app.prefs.videoBadge) {
            Row(
                Modifier
                    .align(Alignment.TopStart)
                    .padding(6.dp)
                    .clip(RoundedCornerShape(5.dp))
                    .background(Color(0x75080A0E))
                    .padding(horizontal = 6.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Outlined.PlayArrow, null, tint = Color.White, modifier = Modifier.size(9.dp))
                Text(timecode(entry.durationMs), fontSize = 9.sp, fontWeight = FontWeight.Bold, color = Color.White)
            }
        }
        if (selecting) {
            Box(
                Modifier
                    .align(Alignment.TopEnd)
                    .padding(6.dp)
                    .size(21.dp)
                    .clip(CircleShape)
                    .background(if (selected) tokens.accent else Color(0x42080A0E)),
                contentAlignment = Alignment.Center,
            ) {
                if (selected) {
                    Icon(Icons.Filled.Check, null, tint = Color.White, modifier = Modifier.size(12.dp))
                }
            }
        }
    }
}

@Composable
private fun ListRow(app: LumaApp, entry: GalleryEntry, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .clickable { onClick() }
            .padding(horizontal = LumaSpace.page, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(44.dp)
                .clip(RoundedCornerShape(6.dp))
                .background(tokens.surface2),
        ) {
            if (entry.host != null) {
                LumaImage(app.hostThumbURL(entry.host.id, 140), Modifier.fillMaxSize(), app.hostAuthHeaders())
            } else if (entry.local != null) {
                LocalThumb(app, entry.local, 140, Modifier.fillMaxSize())
            }
        }
        Spacer(Modifier.width(11.dp))
        Column(Modifier.weight(1f)) {
            Text(entry.name, fontSize = 13.sp, color = tokens.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                dateText(entry.capturedAtMs),
                fontSize = 10.5.sp,
                color = tokens.text4,
                modifier = Modifier.padding(top = 2.dp),
            )
        }
        if (entry.isVideo) {
            Text(timecode(entry.durationMs), fontSize = 10.5.sp, color = tokens.text3,
                fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace)
        } else if (entry.width > 0) {
            Text("${entry.width}×${entry.height}", fontSize = 10.5.sp, color = tokens.text3,
                fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace)
        }
    }
}

@Composable
private fun LocalThumb(app: LumaApp, asset: LocalAsset, pixel: Int = 400, modifier: Modifier = Modifier) {
    var bitmap by remember(asset.id) { mutableStateOf<android.graphics.Bitmap?>(null) }
    LaunchedEffect(asset.id) { bitmap = app.gallery.thumbnail(asset, pixel) }
    val image = bitmap
    if (image != null) {
        androidx.compose.foundation.Image(
            bitmap = image.toComposeBitmap(),
            contentDescription = asset.name,
            contentScale = ContentScale.Crop,
            modifier = modifier,
        )
    }
}

private fun android.graphics.Bitmap.toComposeBitmap() =
    this.asImageBitmap()

/// 聚合导轨：记忆与识别分组。Android 端先按本机相册的真实数量给出「今天 / 本月 / 收藏」入口，
/// 人物 / 场景 / 地点 / 关键词需要端侧识别索引，先显示「—」。
@Composable
private fun AggregationRail(app: LumaApp, onMore: () -> Unit) {
    val tokens = Luma.tokens
    val local = app.localAssets
    val today = local.count {
        Instant.ofEpochMilli(it.capturedAtMs).atZone(ZoneId.systemDefault()).toLocalDate() == LocalDate.now()
    }
    val thisMonth = local.count {
        val date = Instant.ofEpochMilli(it.capturedAtMs).atZone(ZoneId.systemDefault()).toLocalDate()
        date.year == LocalDate.now().year && date.monthValue == LocalDate.now().monthValue
    }
    LazyRow(
        contentPadding = PaddingValues(horizontal = LumaSpace.page),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier.padding(bottom = 10.dp),
    ) {
        item { RailCard("今天", "$today 张") }
        item { RailCard("本月", "$thisMonth 张") }
        item { RailCard("人物", "—") }
        item { RailCard("场景", "—") }
        item { RailCard("地点", "—") }
        item {
            Column(
                Modifier
                    .size(width = 66.dp, height = 66.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(tokens.surface2)
                    .clickable { onMore() },
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                Icon(Icons.Outlined.MoreHoriz, null, tint = tokens.text3, modifier = Modifier.size(15.dp))
                Spacer(Modifier.height(4.dp))
                Text("更多", fontSize = 10.sp, color = tokens.text3)
            }
        }
    }
}

@Composable
private fun RailCard(title: String, subtitle: String) {
    val tokens = Luma.tokens
    Box(
        Modifier
            .size(width = 104.dp, height = 66.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(tokens.surface3),
        contentAlignment = Alignment.BottomStart,
    ) {
        Box(
            Modifier
                .matchParentSize()
                .background(
                    androidx.compose.ui.graphics.Brush.verticalGradient(
                        listOf(Color.Transparent, Color(0xC4080A0E)),
                    ),
                ),
        )
        Column(Modifier.padding(start = 9.dp, bottom = 6.dp)) {
            Text(title, fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            Text(subtitle, fontSize = 9.sp, color = Color.White.copy(alpha = 0.74f))
        }
    }
}

// MARK: - 相簿

@Composable
private fun AlbumsTab(
    app: LumaApp,
    hostAlbums: List<HostAlbumNode>,
    onOpenBucket: (Long) -> Unit,
    onOpenHostAlbum: (HostAlbumNode) -> Unit,
) {
    val tokens = Luma.tokens
    val buckets = remember(app.localAssets) {
        app.localAssets.groupBy { it.bucketID }.mapValues { it.value }
            .toList()
            .sortedByDescending { it.second.size }
    }
    LazyColumn(
        Modifier.fillMaxSize(),
        contentPadding = PaddingValues(bottom = 110.dp),
    ) {
        if (buckets.isNotEmpty()) {
            item { SectionLabel("本机相簿") }
            items(buckets.size) { index ->
                val (bucket, items) = buckets[index]
                AlbumRow(
                    title = items.first().bucketName,
                    subtitle = "${items.size} 项 · 本机",
                    app = app,
                    cover = items.firstOrNull(),
                ) { onOpenBucket(bucket) }
            }
        }
        if (hostAlbums.isNotEmpty()) {
            item { SectionLabel("主机相簿") }
            items(hostAlbums.size) { index ->
                val node = hostAlbums[index]
                AlbumRow(
                    title = node.name,
                    subtitle = "${node.count} 项 · ${if (node.isFolder) "文件夹" else "相簿"}",
                    app = app,
                    cover = null,
                    hostCoverID = node.coverID,
                ) { if (!node.isFolder) onOpenHostAlbum(node) }
            }
        }
        if (buckets.isEmpty() && hostAlbums.isEmpty()) {
            item {
                PhoneEmptyState(
                    icon = Icons.Outlined.Folder,
                    title = "还没有相簿",
                    message = "本机相册按文件夹聚合；主机上的相簿由 Mac 端维护。",
                )
            }
        }
    }
}

@Composable
private fun SectionLabel(text: String) {
    val tokens = Luma.tokens
    Text(
        text,
        fontSize = 11.5.sp,
        fontWeight = FontWeight.SemiBold,
        color = tokens.text3,
        modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 10.dp),
    )
}

@Composable
private fun AlbumRow(
    title: String,
    subtitle: String,
    app: LumaApp,
    cover: LocalAsset?,
    hostCoverID: String? = null,
    onClick: () -> Unit,
) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .clickable { onClick() }
            .padding(horizontal = LumaSpace.page, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(52.dp)
                .clip(RoundedCornerShape(8.dp))
                .background(tokens.surface2),
        ) {
            when {
                cover != null -> LocalThumb(app, cover, 140, Modifier.fillMaxSize())
                hostCoverID != null -> LumaImage(
                    app.hostThumbURL(hostCoverID, 140),
                    Modifier.fillMaxSize(),
                    app.hostAuthHeaders(),
                )
                else -> Icon(Icons.Outlined.Folder, null, tint = tokens.text4,
                    modifier = Modifier.align(Alignment.Center).size(20.dp))
            }
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, fontSize = 14.sp, color = tokens.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(subtitle, fontSize = 11.sp, color = tokens.text3, modifier = Modifier.padding(top = 2.dp))
        }
        Text("›", fontSize = 16.sp, color = tokens.text4)
    }
}

// MARK: - 搜索

@Composable
private fun SearchTab(app: LumaApp, entries: List<GalleryEntry>, onOpen: (List<GalleryEntry>, Int) -> Unit) {
    val tokens = Luma.tokens
    var query by remember { mutableStateOf("") }
    val results = remember(query, entries) {
        if (query.isBlank()) emptyList()
        else entries.filter { it.name.contains(query, ignoreCase = true) }
    }
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = LumaSpace.page)
                .padding(top = 6.dp, bottom = 10.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(tokens.surface2)
                .padding(horizontal = 10.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Filled.Search, null, tint = tokens.text3, modifier = Modifier.size(15.dp))
            Spacer(Modifier.width(6.dp))
            Box(Modifier.weight(1f)) {
                if (query.isEmpty()) {
                    Text("搜索本机与主机照片", fontSize = 12.5.sp, color = tokens.text4)
                }
                BasicTextField(
                    value = query,
                    onValueChange = { query = it },
                    singleLine = true,
                    textStyle = androidx.compose.ui.text.TextStyle(fontSize = 12.5.sp, color = tokens.text),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (query.isNotEmpty()) {
                Icon(
                    Icons.Filled.Close,
                    "清空",
                    tint = tokens.text3,
                    modifier = Modifier.size(15.dp).clickable { query = "" },
                )
            }
        }
        if (query.isBlank()) {
            LazyRow(
                contentPadding = PaddingValues(horizontal = LumaSpace.page),
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                items(listOf("全部", "照片", "人物", "地点", "影片", "频道")) { item ->
                    Text(item, fontSize = 12.5.sp, color = if (item == "全部") tokens.text else tokens.text3)
                }
            }
            PhoneEmptyState(
                icon = Icons.Filled.Search,
                title = "搜索图库",
                message = "输入文件名、地点或日期；主机与本机的内容会一起找。",
            )
        } else {
            LazyVerticalGrid(
                columns = GridCells.Fixed(3),
                horizontalArrangement = Arrangement.spacedBy(2.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
                contentPadding = PaddingValues(start = 2.dp, end = 2.dp, bottom = 110.dp),
            ) {
                items(results.size) { index ->
                    val entry = results[index]
                    GridTile(app, entry, selected = false, selecting = false) {
                        onOpen(results, index)
                    }
                }
            }
        }
    }
}

// MARK: - 查看器

@Composable
private fun GalleryViewer(
    app: LumaApp,
    entries: List<GalleryEntry>,
    startIndex: Int,
    onClose: () -> Unit,
) {
    val pager = rememberPagerState(initialPage = startIndex) { entries.size }
    var chrome by remember { mutableStateOf(true) }
    var scale by remember { mutableStateOf(1f) }
    var offsetX by remember { mutableStateOf(0f) }
    var offsetY by remember { mutableStateOf(0f) }

    BackHandler { onClose() }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        HorizontalPager(
            state = pager,
            modifier = Modifier.fillMaxSize(),
        ) { page ->
            val entry = entries[page]
            Box(
                Modifier
                    .fillMaxSize()
                    .clickable { chrome = !chrome },
                contentAlignment = Alignment.Center,
            ) {
                if (entry.isVideo) {
                    VideoPoster(app, entry)
                } else {
                    val modifier = Modifier
                        .fillMaxSize()
                        .graphicsLayer(
                            scaleX = if (page == pager.currentPage) scale else 1f,
                            scaleY = if (page == pager.currentPage) scale else 1f,
                            translationX = if (page == pager.currentPage) offsetX else 0f,
                            translationY = if (page == pager.currentPage) offsetY else 0f,
                        )
                        .pointerInput(page) {
                            detectTransformGestures { _, pan, zoom, _ ->
                                scale = (scale * zoom).coerceIn(1f, 5f)
                                if (scale > 1f) {
                                    offsetX += pan.x
                                    offsetY += pan.y
                                } else {
                                    offsetX = 0f
                                    offsetY = 0f
                                }
                            }
                        }
                    if (entry.host != null) {
                        LumaImage(
                            url = app.session.assetURL(entry.host.id),
                            headers = app.hostAuthHeaders(),
                            contentScale = ContentScale.Fit,
                            modifier = modifier,
                        )
                    } else {
                        LocalFullImage(app, entry, modifier)
                    }
                }
            }
        }

        if (chrome) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(top = 40.dp, start = 14.dp, end = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(Color(0x66000000))
                        .clickable { onClose() },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Filled.Close, "关闭", tint = Color.White, modifier = Modifier.size(17.dp))
                }
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    val entry = entries.getOrNull(pager.currentPage)
                    Text(entry?.name ?: "", fontSize = 13.sp, color = Color.White, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                    Text(
                        entry?.let { "${dateText(it.capturedAtMs)} · ${it.width}×${it.height}" } ?: "",
                        fontSize = 10.5.sp,
                        color = Color.White.copy(alpha = 0.6f),
                    )
                }
            }
        }
    }
}

@Composable
private fun VideoPoster(app: LumaApp, entry: GalleryEntry) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        if (entry.host != null) {
            LumaImage(
                app.hostThumbURL(entry.host.id, 720),
                Modifier.fillMaxSize(),
                app.hostAuthHeaders(),
                ContentScale.Fit,
            )
        } else if (entry.local != null) {
            LocalThumb(app, entry.local, 720, Modifier.fillMaxSize())
        }
        Box(
            Modifier
                .size(64.dp)
                .clip(CircleShape)
                .background(Color(0x99000000))
                .clickable {
                    app.scope.launch {
                        if (entry.host != null) {
                            val ticket = app.session.playbackTicket(entry.host.id)
                            if (ticket != null) {
                                val absolute = runCatching {
                                    java.net.URI(app.session.endpoint?.base + "/").resolve(ticket.url).toString()
                                }.getOrDefault(ticket.url)
                                app.play(
                                    PlayRequest(
                                        title = entry.name,
                                        subtitle = "主机视频",
                                        url = absolute,
                                        headers = app.hostAuthHeaders(),
                                        progressKey = "host:${entry.host.id}",
                                    ),
                                )
                            } else {
                                app.showToast("主机没有返回播放票据")
                            }
                        } else if (entry.local != null) {
                            app.play(PlayRequest(title = entry.name, url = entry.local.uri.toString(),
                                progressKey = "local:${entry.local.id}"))
                        }
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Outlined.PlayArrow, "播放", tint = Color.White, modifier = Modifier.size(30.dp))
        }
    }
}

@Composable
private fun LocalFullImage(app: LumaApp, entry: GalleryEntry, modifier: Modifier = Modifier) {
    val local = entry.local ?: return
    var bitmap by remember(local.id) { mutableStateOf<android.graphics.Bitmap?>(null) }
    LaunchedEffect(local.id) {
        bitmap = runCatching {
            app.context.contentResolver.openInputStream(local.uri)?.use { stream ->
                android.graphics.BitmapFactory.decodeStream(stream)
            }
        }.getOrNull()
    }
    bitmap?.let {
        androidx.compose.foundation.Image(
            bitmap = it.toComposeBitmap(),
            contentDescription = local.name,
            contentScale = ContentScale.Fit,
            modifier = modifier,
        )
    }
}

// MARK: - 相簿详情 / 主机相簿

@Composable
private fun AlbumDetailPage(
    title: String,
    entries: List<GalleryEntry>,
    app: LumaApp,
    onClose: () -> Unit,
    onOpen: (List<GalleryEntry>, Int) -> Unit,
) {
    val tokens = Luma.tokens
    BackHandler { onClose() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader(title, onBack = onClose)
        LazyVerticalGrid(
            columns = GridCells.Fixed(3),
            horizontalArrangement = Arrangement.spacedBy(2.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
            contentPadding = PaddingValues(start = 2.dp, end = 2.dp, bottom = 110.dp),
            modifier = Modifier.fillMaxSize(),
        ) {
            items(entries.size, key = { entries[it].key }) { index ->
                GridTile(app, entries[index], selected = false, selecting = false) {
                    onOpen(entries, index)
                }
            }
        }
    }
}

@Composable
private fun HostAlbumPage(app: LumaApp, album: HostAlbumNode, onClose: () -> Unit) {
    val tokens = Luma.tokens
    var items by remember(album.id) { mutableStateOf<List<HostAssetSummary>>(emptyList()) }
    var loading by remember(album.id) { mutableStateOf(true) }
    LaunchedEffect(album.id) {
        val page = app.session.scopedPage(album.id, 0, 200)
        items = page?.items.orEmpty()
        loading = false
    }
    BackHandler { onClose() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("${album.name} · ${album.count}", onBack = onClose)
        if (loading) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                androidx.compose.material3.CircularProgressIndicator(
                    color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(24.dp),
                )
            }
        } else if (items.isEmpty()) {
            PhoneEmptyState(Icons.Outlined.Photo, "这一册是空的", "主机上还没往这里放照片。")
        } else {
            LazyVerticalGrid(
                columns = GridCells.Fixed(3),
                horizontalArrangement = Arrangement.spacedBy(2.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
                contentPadding = PaddingValues(start = 2.dp, end = 2.dp, bottom = 110.dp),
            ) {
                items(items.size, key = { items[it].id }) { index ->
                    val entry = hostEntry(items[index])
                    GridTile(app, entry, selected = false, selecting = false) { }
                }
            }
        }
    }
}

@Composable
private fun EmptyLibraryNotice(app: LumaApp, onPair: () -> Unit) {
    if (!app.session.isPaired) {
        PhoneEmptyState(
            icon = Icons.Outlined.Wifi,
            title = "还没有照片",
            message = "本机相册还是空的，也还没连 Mac。连上后两边的照片会按时间排在一起。",
            actionTitle = "连接主机",
            onAction = onPair,
        )
    } else if (app.stage == HostStage.Failed) {
        PhoneEmptyState(
            icon = Icons.Outlined.Wifi,
            title = "这台 Mac 没回应",
            message = "检查两端是否在同一网络，或回到「我的」重新配对。",
            actionTitle = "重新连接",
            onAction = { app.refresh() },
        )
    } else {
        PhoneEmptyState(
            icon = Icons.Outlined.Photo,
            title = "图库还是空的",
            message = "已经连上主机，但两边都没读到照片。下拉刷新或再读一次。",
            actionTitle = "重新读取",
            onAction = { app.refresh(); app.requestLocalReload() },
        )
    }
}

// MARK: - 图库菜单

@Composable
private fun LibraryMenuSheet(
    onClose: () -> Unit,
    onRecent: () -> Unit,
    onHealth: () -> Unit,
    onCategories: () -> Unit,
    onSettings: () -> Unit,
) {
    val tokens = Luma.tokens
    BackHandler { onClose() }
    // iOS 用 sheet；Android 端按「禁止弹窗」的约定改成覆盖式页面，点空白返回。
    Box(
        Modifier
            .fillMaxSize()
            .background(Color(0x66000000))
            .clickable { onClose() },
        contentAlignment = Alignment.BottomCenter,
    ) {
        Column(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp))
                .background(tokens.surface)
                .clickable(enabled = false) {}
                .padding(vertical = 14.dp, horizontal = LumaSpace.page)
                .padding(bottom = 20.dp),
        ) {
            Text("图库", fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = tokens.text,
                modifier = Modifier.padding(bottom = 8.dp))
            listOf(
                "全部分类" to onCategories,
                "最近删除" to onRecent,
                "图库体检" to onHealth,
                "图库设置" to onSettings,
            ).forEach { (label, action) ->
                Text(
                    label,
                    fontSize = 15.sp,
                    color = tokens.text,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { action() }
                        .padding(vertical = 12.dp),
                )
                Hairline()
            }
        }
    }
}

private fun timecode(durationMs: Int): String {
    val seconds = (durationMs / 1000).coerceAtLeast(0)
    return "%d:%02d".format(seconds / 60, seconds % 60)
}

private fun dateText(ms: Long): String =
    Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault())
        .format(DateTimeFormatter.ofPattern("yyyy年M月d日 HH:mm", Locale.CHINA))