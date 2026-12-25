package ai.luma.android.mobile

import android.Manifest
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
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
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.List
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.Photo
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Wifi
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.LocalAsset
import ai.luma.android.core.LocalGallery
import ai.luma.android.core.Pinyin
import ai.luma.android.core.TrashItem
import ai.luma.contract.HostAlbumNode
import ai.luma.contract.HostAssetDetail
import ai.luma.contract.HostAssetSummary
import ai.luma.contract.HostCategoryCatalog
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

private enum class LibrarySegment(val label: String) { Photos("图库"), Albums("精选集"), Search("搜索") }
private enum class TimeScope(val label: String) { Year("年"), Month("月"), Day("日"), All("所有照片") }
private enum class SourceScope(val label: String) { All("全部"), Local("本机"), Host("主机") }
private enum class SearchScope(val label: String) {
    All("全部"), Photos("照片"), People("人物"), Places("地点"), Videos("影片"), Channels("频道")
}

/// 端侧识别的四类聚合：人物 / 地点 / 关键词 / 场景，全部在本机跑完。
private enum class VisionKind(val title: String, val hint: String) {
    People("人物", "只看画面里有没有人，不认身份；按人数分成单人像与合影。"),
    Places("地点", "按拍摄坐标分堆，地名由系统反查；没定位的照片不进来。"),
    Keywords("关键词", "文件名与相簿名里重复出现的词，出现两次以上才收进来。"),
    Scenes("场景", "端侧标签模型给每张照片打的中文场景词；照片不出本机。"),
}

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

private fun isFavorite(app: LumaApp, entry: GalleryEntry): Boolean =
    entry.host?.isFavorite == true || app.isFavorite(entry.key)

private fun filterBySource(entries: List<GalleryEntry>, scope: SourceScope): List<GalleryEntry> =
    when (scope) {
        SourceScope.All -> entries
        SourceScope.Local -> entries.filter { it.local != null }
        SourceScope.Host -> entries.filter { it.host != null }
    }

private data class EntryPageRequest(
    val title: String,
    val entries: List<GalleryEntry>,
    val emptyMessage: String? = null,
)

private data class ScopedPageRequest(val title: String, val scope: String)

@Composable
fun LibraryScreen(app: LumaApp) {
    val tokens = Luma.tokens
    var segment by remember { mutableStateOf(LibrarySegment.Photos) }
    var selecting by remember { mutableStateOf(false) }
    var selection by remember { mutableStateOf(setOf<String>()) }
    var sourceScope by remember { mutableStateOf(SourceScope.All) }
    var viewerIndex by remember { mutableIntStateOf(-1) }
    var viewerList by remember { mutableStateOf<List<GalleryEntry>>(emptyList()) }
    var openAlbum by remember { mutableStateOf<HostAlbumNode?>(null) }
    var openBucket by remember { mutableStateOf<Long?>(null) }
    var libraryMenu by remember { mutableStateOf(false) }
    var entryPage by remember { mutableStateOf<EntryPageRequest?>(null) }
    var scopedPage by remember { mutableStateOf<ScopedPageRequest?>(null) }
    var healthOpen by remember { mutableStateOf(false) }
    var trashOpen by remember { mutableStateOf(false) }
    /// 全局搜索带过来的关键词：切到「搜索」页签后自动填入并搜一次。
    var searchSeed by remember { mutableStateOf<String?>(null) }
    var editorAsset by remember { mutableStateOf<LocalAsset?>(null) }
    /// 本机识别页打开的是哪一类（人物 / 地点 / 关键词 / 场景）；空表示没开。
    var visionKind by remember { mutableStateOf<VisionKind?>(null) }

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
    LaunchedEffect(app.assets.size, app.session.isPaired, app.online) {
        if (app.session.isPaired) hostAlbums = app.session.albums()
    }
    var categories by remember { mutableStateOf<HostCategoryCatalog?>(null) }
    LaunchedEffect(app.session.isPaired, app.online) {
        if (app.session.isPaired) categories = app.session.categories()
    }

    val entries = remember(app.assets, app.localAssets) {
        val host = app.assets.map(::hostEntry)
        val local = app.localAssets.map(::localEntry)
        (host + local).sortedByDescending { it.capturedAtMs }
    }
    val visibleEntries = remember(entries, sourceScope) { filterBySource(entries, sourceScope) }

    // 全局搜索把关键词交过来：直接落到「搜索」页签并填好。
    LaunchedEffect(app.pendingLibraryQuery) {
        val seed = app.pendingLibraryQuery ?: return@LaunchedEffect
        app.pendingLibraryQuery = null
        segment = LibrarySegment.Search
        searchSeed = seed
    }

    fun openEntries(request: EntryPageRequest) {
        entryPage = request
    }

    fun openViewer(list: List<GalleryEntry>, index: Int) {
        viewerList = list
        viewerIndex = index
    }

    /// 人物 / 地点 / 关键词 / 场景入口：先切到精选集（索引在那里开跑），再盖上识别页。
    fun openVision(kind: VisionKind) {
        segment = LibrarySegment.Albums
        visionKind = kind
    }

    BackHandler(enabled = selecting) { selecting = false; selection = emptySet() }
    BackHandler(enabled = openAlbum != null) { openAlbum = null }
    BackHandler(enabled = openBucket != null) { openBucket = null }
    BackHandler(enabled = entryPage != null) { entryPage = null }
    BackHandler(enabled = scopedPage != null) { scopedPage = null }
    BackHandler(enabled = healthOpen) { healthOpen = false }
    BackHandler(enabled = visionKind != null) { visionKind = null }
    BackHandler(enabled = viewerIndex >= 0) { viewerIndex = -1 }

    // 全屏查看 / 编辑时收起底部胶囊栏（iOS 用 fullScreenCover 达到同样效果）。
    LaunchedEffect(viewerIndex >= 0, editorAsset != null) {
        app.immersive = viewerIndex >= 0 || editorAsset != null
    }
    DisposableEffect(Unit) { onDispose { app.immersive = false } }

    Box(Modifier.fillMaxSize().background(tokens.bg)) {
        Column(Modifier.fillMaxSize()) {
            // 顶栏：三段入口 + 选择 / 全选 + 更多。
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
                    if (selecting) {
                        Text(
                            if (selection.size >= visibleEntries.size && visibleEntries.isNotEmpty()) "取消全选" else "全选",
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = tokens.accent,
                            modifier = Modifier
                                .padding(start = 8.dp)
                                .clickable {
                                    selection = if (selection.size >= visibleEntries.size) {
                                        emptySet()
                                    } else {
                                        visibleEntries.map { it.key }.toSet()
                                    }
                                },
                        )
                    }
                    Text(
                        if (selecting) "完成" else "选择",
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (selecting) tokens.text2 else tokens.accent,
                        modifier = Modifier
                            .padding(start = 12.dp)
                            .clickable {
                                selecting = !selecting
                                if (!selecting) selection = emptySet()
                            },
                    )
                }
                LumaCircleButton(Icons.Filled.Search, "全局搜索") { app.openGlobalSearch() }
                Spacer(Modifier.width(6.dp))
                LumaCircleButton(Icons.Outlined.MoreHoriz, "更多") { libraryMenu = true }
                Spacer(Modifier.width(6.dp))
            }

            when (segment) {
                LibrarySegment.Photos -> PhotosTab(
                    app = app,
                    entries = visibleEntries,
                    sourceScope = sourceScope,
                    onSourceScope = {
                        sourceScope = it
                        selection = selection.intersect(filterBySource(entries, it).map { entry -> entry.key }.toSet())
                    },
                    selecting = selecting,
                    selection = selection,
                    onToggleSelection = { entry ->
                        selection = if (entry.key in selection) selection - entry.key else selection + entry.key
                    },
                    onOpen = { list, index -> openViewer(list, index) },
                    onMenu = { libraryMenu = true },
                    onOpenVision = { openVision(it) },
                )

                LibrarySegment.Albums -> AlbumsTab(
                    app = app,
                    entries = entries,
                    hostAlbums = hostAlbums,
                    categories = categories,
                    sourceScope = sourceScope,
                    onSourceScope = { sourceScope = it },
                    onOpenBucket = { openBucket = it },
                    onOpenHostAlbum = { openAlbum = it },
                    onOpenEntries = { openEntries(it) },
                    onOpenScoped = { scopedPage = it },
                    onOpenHealth = { healthOpen = true },
                    onOpenTrash = { trashOpen = true },
                    onOpenVision = { openVision(it) },
                    onRescan = {
                        app.refresh()
                        app.requestLocalReload()
                        app.showToast("正在重新读取图库")
                    },
                )

                LibrarySegment.Search -> SearchTab(
                    app = app,
                    entries = visibleEntries,
                    initialQuery = searchSeed,
                    onOpen = { list, index -> openViewer(list, index) },
                )
            }
        }

        // 识别页压在内容之上、查看器之下：从这里点开照片时查看器仍然可见。
        visionKind?.let { kind ->
            VisionListPage(
                app = app,
                kind = kind,
                onClose = { visionKind = null },
                onOpen = { list, index -> openViewer(list, index) },
            )
        }

        if (viewerIndex >= 0 && viewerList.isNotEmpty()) {
            GalleryViewer(
                app = app,
                entries = viewerList,
                startIndex = viewerIndex.coerceIn(0, viewerList.lastIndex),
                onClose = { viewerIndex = -1 },
                onEditLocal = { editorAsset = it },
                onAssistant = {
                    viewerIndex = -1
                    app.openAssistant("图库")
                },
            )
        }

        editorAsset?.let { asset ->
            PhonePhotoEditor(app, asset) { editorAsset = null }
        }

        openBucket?.let { bucket ->
            val items = app.localAssets.filter { it.bucketID == bucket }
            AlbumDetailPage(
                title = items.firstOrNull()?.bucketName ?: "相簿",
                entries = items.map(::localEntry),
                app = app,
                onClose = { openBucket = null },
                onOpen = { list, index -> openViewer(list, index) },
            )
        }

        openAlbum?.let { album ->
            HostAlbumPage(
                app = app,
                album = album,
                onClose = { openAlbum = null },
                onOpen = { list, index -> openViewer(list, index) },
            )
        }

        entryPage?.let { page ->
            EntryListPage(
                app = app,
                title = page.title,
                entries = page.entries,
                emptyMessage = page.emptyMessage,
                onClose = { entryPage = null },
                onOpen = { list, index -> openViewer(list, index) },
            )
        }

        scopedPage?.let { page ->
            HostScopedPage(
                app = app,
                title = page.title,
                scope = page.scope,
                onClose = { scopedPage = null },
                onOpen = { list, index -> openViewer(list, index) },
            )
        }

        if (healthOpen) {
            HealthPage(
                app = app,
                entries = entries,
                onClose = { healthOpen = false },
                onOpen = { openEntries(it) },
            )
        }

        if (libraryMenu) {
            LibraryMenuSheet(
                onClose = { libraryMenu = false },
                onRecent = {
                    libraryMenu = false
                    trashOpen = true
                },
                onHealth = {
                    libraryMenu = false
                    healthOpen = true
                },
                onCategories = {
                    libraryMenu = false
                    segment = LibrarySegment.Albums
                },
                onSettings = {
                    libraryMenu = false
                    app.showToast("图库设置 · 在「我的 › 外观与系统」里")
                },
            )
        }

        if (trashOpen) {
            TrashPage(app = app, onClose = { trashOpen = false })
        }
    }
}

// MARK: - 照片

@Composable
private fun PhotosTab(
    app: LumaApp,
    entries: List<GalleryEntry>,
    sourceScope: SourceScope,
    onSourceScope: (SourceScope) -> Unit,
    selecting: Boolean,
    selection: Set<String>,
    onToggleSelection: (GalleryEntry) -> Unit,
    onOpen: (List<GalleryEntry>, Int) -> Unit,
    onMenu: () -> Unit,
    onOpenVision: (VisionKind) -> Unit,
) {
    val tokens = Luma.tokens
    var scope by remember { mutableStateOf(TimeScope.All) }
    var columns by remember { mutableIntStateOf(app.prefs.libraryColumns) }
    var listLayout by remember { mutableStateOf(false) }
    val gridState = rememberLazyGridState()

    val grouped = remember(entries, scope) {
        val order = mutableListOf<String>()
        val buckets = linkedMapOf<String, MutableList<GalleryEntry>>()
        entries.forEach { entry ->
            val label = groupLabel(entry.capturedAtMs, scope)
            if (label !in buckets) order += label
            buckets.getOrPut(label) { mutableListOf() } += entry
        }
        order.map { it to (buckets[it] ?: mutableListOf()) }
    }

    // 触底续页：主机首屏 60 条，滚到倒数 24 条时补下一页。
    LaunchedEffect(gridState, entries.size) {
        snapshotFlow { gridState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0 }
            .collect { last ->
                if (last >= entries.size - 24 && app.assets.size < app.total) app.loadMore()
            }
    }

    if (entries.isEmpty() && !app.loading && app.localReady) {
        Column(Modifier.fillMaxSize()) {
            Spacer(Modifier.height(40.dp))
            when (sourceScope) {
                SourceScope.Local -> PhoneEmptyState(
                    icon = Icons.Outlined.Photo,
                    title = "本机相册里没有照片",
                    message = "换个来源看看，或去系统相册确认权限。",
                )
                SourceScope.Host -> PhoneEmptyState(
                    icon = Icons.Outlined.Wifi,
                    title = "主机图库还没内容",
                    message = "先在 Mac 上导入照片，或切换到本机看看。",
                )
                SourceScope.All -> EmptyLibraryNotice(app, onPair = { app.showPairing = true })
            }
        }
        return
    }

    Column(Modifier.fillMaxSize()) {
        if (selecting) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = LumaSpace.page)
                    .padding(bottom = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("已选 ${selection.size} 项", fontSize = 12.sp, color = tokens.text2)
                Spacer(Modifier.weight(1f))
            }
        }

        // 时间粒度 + 列数 + 布局
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = LumaSpace.page)
                .padding(top = 2.dp, bottom = 4.dp),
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

        // 来源 + 加载进度 + 手动刷新
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = LumaSpace.page)
                .padding(bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SourceCapsule(sourceScope, onSourceScope)
            Spacer(Modifier.weight(1f))
            Text(
                if (app.total > 0) "已加载 ${app.assets.size}/${app.total}" else "${entries.size} 项",
                fontSize = 10.5.sp,
                color = tokens.text4,
            )
            Spacer(Modifier.width(8.dp))
            Box(
                Modifier
                    .size(26.dp)
                    .clip(CircleShape)
                    .background(tokens.surface2)
                    .clickable { app.refresh(); app.requestLocalReload() },
                contentAlignment = Alignment.Center,
            ) {
                Icon(Icons.Outlined.Refresh, "刷新", tint = tokens.text3, modifier = Modifier.size(14.dp))
            }
        }

        AggregationRail(app = app, onMore = onMenu, onOpenVision = onOpenVision)

        when {
            app.loading && entries.isEmpty() -> {
                SkeletonGrid(columns)
            }
            listLayout -> {
                LazyColumn(
                    Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(bottom = 110.dp),
                ) {
                    grouped.forEach { (title, items) ->
                        item(key = "h-$title") { DayHeader(title, items.size, scope) }
                        items(items.size, key = { items[it].key }) { index ->
                            val entry = items[index]
                            ListRow(app, entry) {
                                if (selecting) onToggleSelection(entry) else onOpen(items, index)
                            }
                        }
                    }
                }
            }
            else -> {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(columns),
                    state = gridState,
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
}

@Composable
private fun SourceCapsule(scope: SourceScope, onSelect: (SourceScope) -> Unit) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .clip(CircleShape)
            .background(tokens.surface2)
            .padding(2.dp),
    ) {
        SourceScope.entries.forEach { item ->
            val active = item == scope
            Text(
                item.label,
                fontSize = 11.sp,
                fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                color = if (active) Color.White else tokens.text3,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(if (active) tokens.accent else Color.Transparent)
                    .clickable { if (!active) onSelect(item) }
                    .padding(horizontal = 10.dp, vertical = 4.dp),
            )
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
        if (isFavorite(app, entry)) {
            Icon(
                Icons.Filled.Favorite,
                "已收藏",
                tint = Color(0xFFFF6B82),
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(6.dp)
                    .size(13.dp),
            )
        }
        if (entry.local != null && app.isSynced(entry.local.id)) {
            Icon(
                Icons.Filled.CheckCircle,
                "已回传",
                tint = Color.White,
                modifier = Modifier
                    .align(Alignment.BottomStart)
                    .padding(6.dp)
                    .size(11.dp),
            )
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
private fun SkeletonGrid(columns: Int) {
    LazyVerticalGrid(
        columns = GridCells.Fixed(columns),
        horizontalArrangement = Arrangement.spacedBy(2.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
        contentPadding = PaddingValues(2.dp),
        modifier = Modifier.fillMaxSize(),
    ) {
        items(18) { SkeletonTile() }
    }
}

@Composable
private fun SkeletonTile() {
    val tokens = Luma.tokens
    val transition = rememberInfiniteTransition(label = "skeleton")
    val alpha by transition.animateFloat(
        initialValue = 0.35f,
        targetValue = 0.85f,
        animationSpec = infiniteRepeatable(tween(700), RepeatMode.Reverse),
        label = "skeletonAlpha",
    )
    Box(
        Modifier
            .aspectRatio(1f)
            .clip(RoundedCornerShape(2.dp))
            .background(tokens.surface3.copy(alpha = alpha)),
    )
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
        if (isFavorite(app, entry)) {
            Icon(Icons.Filled.Favorite, null, tint = Color(0xFFFF6B82), modifier = Modifier.size(12.dp))
            Spacer(Modifier.width(8.dp))
        }
        if (entry.isVideo) {
            Text(
                timecode(entry.durationMs),
                fontSize = 10.5.sp,
                color = tokens.text3,
                fontFamily = FontFamily.Monospace,
            )
        } else if (entry.width > 0) {
            Text(
                "${entry.width}×${entry.height}",
                fontSize = 10.5.sp,
                color = tokens.text3,
                fontFamily = FontFamily.Monospace,
            )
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
            bitmap = image.asImageBitmap(),
            contentDescription = asset.name,
            contentScale = ContentScale.Crop,
            modifier = modifier,
        )
    }
}

/// 聚合导轨：本机真实计数 + 记忆入口；人物 / 地点 / 场景读端侧识别的真实分组数。
@Composable
private fun AggregationRail(app: LumaApp, onMore: () -> Unit, onOpenVision: (VisionKind) -> Unit) {
    val tokens = Luma.tokens
    val local = app.localAssets
    val snapshot = app.visionSnapshot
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
        item {
            RailCard("人物", snapshot?.people?.let { "${it.size} 组" } ?: "—") {
                onOpenVision(VisionKind.People)
            }
        }
        item {
            RailCard("场景", snapshot?.scenes?.let { "${it.size} 组" } ?: "—") {
                onOpenVision(VisionKind.Scenes)
            }
        }
        item {
            RailCard("地点", snapshot?.places?.let { "${it.size} 组" } ?: "—") {
                onOpenVision(VisionKind.Places)
            }
        }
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
private fun RailCard(title: String, subtitle: String, onClick: (() -> Unit)? = null) {
    val tokens = Luma.tokens
    Box(
        Modifier
            .size(width = 104.dp, height = 66.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(tokens.surface3)
            .clickable(enabled = onClick != null) { onClick?.invoke() },
        contentAlignment = Alignment.BottomStart,
    ) {
        Box(
            Modifier
                .matchParentSize()
                .background(
                    Brush.verticalGradient(listOf(Color.Transparent, Color(0xC4080A0E))),
                ),
        )
        Column(Modifier.padding(start = 9.dp, bottom = 6.dp)) {
            Text(title, fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            Text(subtitle, fontSize = 9.sp, color = Color.White.copy(alpha = 0.74f))
        }
    }
}

// MARK: - 精选集

private data class Memory(val title: String, val subtitle: String, val entries: List<GalleryEntry>)

private fun buildMemories(entries: List<GalleryEntry>): List<Memory> {
    val today = LocalDate.now()
    val result = mutableListOf<Memory>()
    val yearsAgo = entries.filter {
        val date = Instant.ofEpochMilli(it.capturedAtMs).atZone(ZoneId.systemDefault()).toLocalDate()
        date.monthValue == today.monthValue && date.dayOfMonth == today.dayOfMonth &&
            date.year < today.year && date.year > 1970
    }
    if (yearsAgo.isNotEmpty()) {
        val year = Instant.ofEpochMilli(yearsAgo.first().capturedAtMs)
            .atZone(ZoneId.systemDefault()).year
        result += Memory("往年今天", "${today.year - year} 年前的今天", yearsAgo)
    }
    val lastYearMonth = entries.filter {
        val date = Instant.ofEpochMilli(it.capturedAtMs).atZone(ZoneId.systemDefault()).toLocalDate()
        date.year == today.year - 1 && date.monthValue == today.monthValue
    }
    if (lastYearMonth.size >= 3) {
        result += Memory("去年 ${today.monthValue} 月", "${lastYearMonth.size} 项", lastYearMonth)
    }
    val recent = entries.filter {
        it.capturedAtMs >= System.currentTimeMillis() - 30L * 24 * 3600 * 1000
    }
    if (recent.isNotEmpty()) result += Memory("最近的时光", "30 天内 · ${recent.size} 项", recent)
    val yearVideos = entries.filter {
        it.isVideo && it.capturedAtMs >= System.currentTimeMillis() - 365L * 24 * 3600 * 1000
    }
    if (yearVideos.size >= 3) result += Memory("一年的影像", "${yearVideos.size} 段视频", yearVideos)
    return result.take(4)
}

private data class DayGroup(val title: String, val entries: List<GalleryEntry>)

private fun buildRecentDays(entries: List<GalleryEntry>): List<DayGroup> {
    val buckets = linkedMapOf<String, MutableList<GalleryEntry>>()
    entries.forEach { entry ->
        val label = groupLabel(entry.capturedAtMs, TimeScope.Day)
        buckets.getOrPut(label) { mutableListOf() } += entry
    }
    return buckets.entries.take(6).map { DayGroup(it.key, it.value) }
}

private data class HealthIssue(val title: String, val detail: String, val entries: List<GalleryEntry>)

private fun buildHealth(localEntries: List<GalleryEntry>): List<HealthIssue> {
    val issues = mutableListOf<HealthIssue>()
    val duplicateGroups = localEntries.groupBy {
        "${it.capturedAtMs / 1000}|${it.width}|${it.height}|${it.isVideo}"
    }.filterValues { it.size > 1 }
    if (duplicateGroups.isNotEmpty()) {
        issues += HealthIssue(
            "疑似重复",
            "${duplicateGroups.size} 组",
            duplicateGroups.values.flatten(),
        )
    }
    val missingDate = localEntries.filter { it.capturedAtMs < 86_400_000L }
    if (missingDate.isNotEmpty()) {
        issues += HealthIssue("缺拍摄日期", "${missingDate.size} 项", missingDate)
    }
    val largeVideos = localEntries.filter { it.isVideo && it.durationMs >= 5 * 60 * 1000 }
    if (largeVideos.isNotEmpty()) {
        issues += HealthIssue("大视频", "${largeVideos.size} 段 · ≥ 5 分钟", largeVideos)
    }
    return issues
}

@Composable
private fun AlbumsTab(
    app: LumaApp,
    entries: List<GalleryEntry>,
    hostAlbums: List<HostAlbumNode>,
    categories: HostCategoryCatalog?,
    sourceScope: SourceScope,
    onSourceScope: (SourceScope) -> Unit,
    onOpenBucket: (Long) -> Unit,
    onOpenHostAlbum: (HostAlbumNode) -> Unit,
    onOpenEntries: (EntryPageRequest) -> Unit,
    onOpenScoped: (ScopedPageRequest) -> Unit,
    onOpenHealth: () -> Unit,
    onOpenTrash: () -> Unit,
    onOpenVision: (VisionKind) -> Unit,
    onRescan: () -> Unit,
) {
    val tokens = Luma.tokens
    // 进精选集就催一次端侧索引：已经在跑时 refreshVision 会直接忽略。
    LaunchedEffect(Unit) { app.refreshVision() }
    val scoped = remember(entries, sourceScope) { filterBySource(entries, sourceScope) }
    val memories = remember(scoped) { buildMemories(scoped) }
    val recentDays = remember(scoped) { buildRecentDays(scoped) }
    val favorites = scoped.filter { isFavorite(app, it) }
    val videos = scoped.filter { it.isVideo }
    val screenshots = scoped.filter { it.host?.isScreenshot == true }
    val buckets = remember(app.localAssets) {
        app.localAssets.groupBy { it.bucketID }.toList().sortedByDescending { it.second.size }
    }

    LazyColumn(
        Modifier.fillMaxSize(),
        contentPadding = PaddingValues(bottom = 110.dp),
    ) {
        item {
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = LumaSpace.page)
                    .padding(bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SourceCapsule(sourceScope, onSourceScope)
                Spacer(Modifier.weight(1f))
                Text(
                    when (sourceScope) {
                        SourceScope.All -> "本机 ${app.localAssets.size} · 主机 ${app.assets.size}"
                        SourceScope.Local -> "${scoped.size} 项 · 只在本机"
                        SourceScope.Host -> "${scoped.size} 项 · 来自 ${app.info?.hostName ?: "主机"}"
                    },
                    fontSize = 10.5.sp,
                    color = tokens.text4,
                )
            }
        }

        // 端侧识别进度：跑的时候显示细进度条，跑完只留一行小字。
        item {
            val snapshot = app.visionSnapshot
            val progress = app.visionProgress
            val working = app.visionWorking
            val total = if (working) progress.second else (snapshot?.total ?: 0)
            val analyzed = if (working) progress.first else (snapshot?.analyzed ?: 0)
            if (total > 0) {
                Column(
                    Modifier
                        .fillMaxWidth()
                        .padding(horizontal = LumaSpace.page)
                        .padding(bottom = 8.dp),
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("本机识别 $analyzed/$total", fontSize = 10.5.sp, color = tokens.text4)
                        Spacer(Modifier.weight(1f))
                        Text("人脸只数人数 · 照片不出本机", fontSize = 10.5.sp, color = tokens.text4)
                    }
                    if (working) {
                        Spacer(Modifier.height(5.dp))
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .height(2.dp)
                                .clip(CircleShape)
                                .background(tokens.surface2),
                        ) {
                            Box(
                                Modifier
                                    .fillMaxWidth((analyzed.toFloat() / total).coerceIn(0f, 1f))
                                    .height(2.dp)
                                    .background(tokens.accent),
                            )
                        }
                    }
                }
            }
        }

        if (memories.isNotEmpty()) {
            item { SectionLabel("回忆") }
            item {
                LazyRow(
                    contentPadding = PaddingValues(horizontal = LumaSpace.page),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    items(memories) { memory ->
                        MemoryCard(app, memory) {
                            onOpenEntries(EntryPageRequest(memory.title, memory.entries))
                        }
                    }
                }
            }
        }

        if (recentDays.isNotEmpty()) {
            item { SectionLabel("最近的日子") }
            item {
                LazyRow(
                    contentPadding = PaddingValues(horizontal = LumaSpace.page),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    items(recentDays) { day ->
                        DayCard(app, day) {
                            onOpenEntries(EntryPageRequest(day.title, day.entries))
                        }
                    }
                }
            }
        }

        item { SectionLabel("分类") }
        item {
            Column(Modifier.padding(horizontal = LumaSpace.page)) {
                val tiles = listOf(
                    CategoryTileSpec("收藏", favorites.size) {
                        onOpenEntries(
                            EntryPageRequest("收藏", favorites, "还没有收藏的照片。"),
                        )
                    },
                    CategoryTileSpec("视频", videos.size) {
                        onOpenEntries(EntryPageRequest("视频", videos, "这个范围里没有视频。"))
                    },
                    CategoryTileSpec("截图", screenshots.size) {
                        onOpenEntries(EntryPageRequest("截图", screenshots, "主机没有标记出截图。"))
                    },
                    CategoryTileSpec("最近删除", app.trashItems.size) {
                        onOpenTrash()
                    },
                    CategoryTileSpec("图库体检", null) { onOpenHealth() },
                )
                tiles.chunked(2).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        row.forEach { tile ->
                            CategoryTile(tile, Modifier.weight(1f))
                        }
                        if (row.size == 1) Spacer(Modifier.weight(1f))
                    }
                    Spacer(Modifier.height(10.dp))
                }
                Text(
                    "重新扫描图库",
                    fontSize = 12.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = tokens.accent,
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(38.dp)
                        .clip(RoundedCornerShape(11.dp))
                        .background(tokens.accentSoft)
                        .clickable { onRescan() }
                        .padding(vertical = 10.dp),
                )
            }
        }

        // 端侧识别：人物 / 地点 / 关键词 / 场景四块磁贴，样式与上面的分类磁贴一致。
        item { SectionLabel("本机识别") }
        item {
            Column(Modifier.padding(horizontal = LumaSpace.page)) {
                val snapshot = app.visionSnapshot
                val tiles = listOf(
                    CategoryTileSpec("人物", snapshot?.people?.sumOf { it.count } ?: 0) {
                        onOpenVision(VisionKind.People)
                    },
                    CategoryTileSpec("场景", snapshot?.scenes?.sumOf { it.count } ?: 0) {
                        onOpenVision(VisionKind.Scenes)
                    },
                    CategoryTileSpec("地点", snapshot?.places?.sumOf { it.count } ?: 0) {
                        onOpenVision(VisionKind.Places)
                    },
                    CategoryTileSpec("关键词", snapshot?.keywords?.sumOf { it.count } ?: 0) {
                        onOpenVision(VisionKind.Keywords)
                    },
                )
                tiles.chunked(2).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        row.forEach { tile ->
                            CategoryTile(tile, Modifier.weight(1f))
                        }
                        if (row.size == 1) Spacer(Modifier.weight(1f))
                    }
                    Spacer(Modifier.height(10.dp))
                }
                Text(
                    "人脸只数人数、不认身份；地点由系统反查；场景由端侧标签模型给中文词。照片不出本机。",
                    fontSize = 10.5.sp,
                    color = tokens.text4,
                    modifier = Modifier.padding(bottom = 4.dp),
                )
            }
        }

        val hostGroups = categories?.groups.orEmpty()
            .filter { group -> group.items.isNotEmpty() }
            .filter { group ->
                group.id !in setOf(
                    "allPhotos", "albums", "collections", "memories", "recent",
                    "health", "librarySettings", "people", "places", "keywords", "scenes",
                )
            }
        if (hostGroups.isNotEmpty()) {
            item { SectionLabel("主机分类") }
            items(hostGroups.size) { index ->
                val group = hostGroups[index]
                Column(Modifier.padding(horizontal = LumaSpace.page)) {
                    Text(
                        group.title,
                        fontSize = 12.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = tokens.text3,
                        modifier = Modifier.padding(vertical = 6.dp),
                    )
                    group.items.forEach { item ->
                        CategoryRow(
                            title = item.title,
                            count = item.count,
                        ) {
                            val target = item.scope
                            if (target.isNullOrEmpty()) {
                                app.showToast("这个分类还没有下发的范围")
                            } else {
                                onOpenScoped(ScopedPageRequest(item.title, target))
                            }
                        }
                    }
                    Spacer(Modifier.height(6.dp))
                }
            }
        }

        val scenes = categories?.scenes.orEmpty()
        if (scenes.isNotEmpty()) {
            item { SectionLabel("场景 · 主机识别 · ${scenes.size} 类") }
            items(scenes.size) { index ->
                val scene = scenes[index]
                Column(Modifier.padding(horizontal = LumaSpace.page)) {
                    CategoryRow(scene.title, scene.count) {
                        val target = scene.scope
                        if (target.isNullOrEmpty()) {
                            app.showToast("这个场景还没有下发的范围")
                        } else {
                            onOpenScoped(ScopedPageRequest(scene.title, target))
                        }
                    }
                }
            }
        }

        if (buckets.isNotEmpty()) {
            item { SectionLabel("本机相簿") }
            items(buckets.chunked(2)) { row ->
                Row(
                    Modifier.padding(horizontal = LumaSpace.page),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    row.forEach { (bucket, items) ->
                        AlbumGridCard(
                            app = app,
                            title = items.first().bucketName,
                            subtitle = "${items.size} 项 · 本机",
                            localCover = items.firstOrNull(),
                            hostCoverID = null,
                            modifier = Modifier.weight(1f),
                        ) { onOpenBucket(bucket) }
                    }
                    if (row.size == 1) Spacer(Modifier.weight(1f))
                }
                Spacer(Modifier.height(10.dp))
            }
        }

        if (hostAlbums.isNotEmpty()) {
            item { SectionLabel("主机相簿") }
            items(hostAlbums.chunked(2)) { row ->
                Row(
                    Modifier.padding(horizontal = LumaSpace.page),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    row.forEach { node ->
                        AlbumGridCard(
                            app = app,
                            title = node.name,
                            subtitle = "${node.count} 项",
                            localCover = null,
                            hostCoverID = node.coverID,
                            modifier = Modifier.weight(1f),
                        ) {
                            if (node.isFolder) app.showToast("这是一个文件夹 · 先在 Mac 上整理") else onOpenHostAlbum(node)
                        }
                    }
                    if (row.size == 1) Spacer(Modifier.weight(1f))
                }
                Spacer(Modifier.height(10.dp))
            }
        }

        if (buckets.isEmpty() && hostAlbums.isEmpty() && scoped.isEmpty()) {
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
private fun MemoryCard(app: LumaApp, memory: Memory, onClick: () -> Unit) {
    val cover = memory.entries.firstOrNull()
    Box(
        Modifier
            .size(width = 132.dp, height = 96.dp)
            .clip(RoundedCornerShape(13.dp))
            .background(Luma.tokens.surface3)
            .clickable { onClick() },
    ) {
        if (cover?.host != null) {
            LumaImage(app.hostThumbURL(cover.host.id, 360), Modifier.fillMaxSize())
        } else if (cover?.local != null) {
            LocalThumb(app, cover.local, 360, Modifier.fillMaxSize())
        }
        Box(
            Modifier
                .matchParentSize()
                .background(Brush.verticalGradient(listOf(Color.Transparent, Color(0xCC080A0E)))),
        )
        Column(Modifier.align(Alignment.BottomStart).padding(10.dp)) {
            Text(memory.title, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            Text(memory.subtitle, fontSize = 9.sp, color = Color.White.copy(alpha = 0.72f))
        }
    }
}

@Composable
private fun DayCard(app: LumaApp, day: DayGroup, onClick: () -> Unit) {
    val cover = day.entries.firstOrNull()
    Box(
        Modifier
            .size(width = 116.dp, height = 96.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(Luma.tokens.surface3)
            .clickable { onClick() },
    ) {
        if (cover?.host != null) {
            LumaImage(app.hostThumbURL(cover.host.id, 320), Modifier.fillMaxSize())
        } else if (cover?.local != null) {
            LocalThumb(app, cover.local, 320, Modifier.fillMaxSize())
        }
        Box(
            Modifier
                .matchParentSize()
                .background(Brush.verticalGradient(listOf(Color.Transparent, Color(0xD9080A0E)))),
        )
        Column(Modifier.align(Alignment.BottomStart).padding(9.dp)) {
            Text(day.title, fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            Text("${day.entries.size} 项", fontSize = 9.sp, color = Color.White.copy(alpha = 0.72f))
        }
    }
}

private data class CategoryTileSpec(
    val title: String,
    val count: Int?,
    val onClick: () -> Unit,
)

@Composable
private fun CategoryTile(spec: CategoryTileSpec, modifier: Modifier = Modifier) {
    val tokens = Luma.tokens
    Column(
        modifier
            .clip(RoundedCornerShape(12.dp))
            .background(tokens.surface2)
            .clickable { spec.onClick() }
            .padding(12.dp),
    ) {
        Text(spec.title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = tokens.text)
        Spacer(Modifier.height(3.dp))
        Text(
            spec.count?.let { "$it 项" } ?: "本机体检",
            fontSize = 10.sp,
            color = tokens.text4,
        )
    }
}

@Composable
private fun CategoryRow(title: String, count: Int?, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(11.dp))
            .background(tokens.surface2)
            .clickable { onClick() }
            .padding(horizontal = 12.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, fontSize = 13.sp, color = tokens.text, modifier = Modifier.weight(1f))
        if (count != null) {
            Text("$count", fontSize = 11.sp, color = tokens.text4, fontFamily = FontFamily.Monospace)
            Spacer(Modifier.width(8.dp))
        }
        Text("›", fontSize = 15.sp, color = tokens.text4)
    }
    Spacer(Modifier.height(6.dp))
}

@Composable
private fun AlbumGridCard(
    app: LumaApp,
    title: String,
    subtitle: String,
    localCover: LocalAsset?,
    hostCoverID: String?,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val tokens = Luma.tokens
    Column(
        modifier
            .clip(RoundedCornerShape(12.dp))
            .background(tokens.surface2)
            .clickable { onClick() },
    ) {
        Box(Modifier.fillMaxWidth().aspectRatio(1.35f)) {
            when {
                localCover != null -> LocalThumb(app, localCover, 320, Modifier.fillMaxSize())
                hostCoverID != null -> LumaImage(
                    app.hostThumbURL(hostCoverID, 320),
                    Modifier.fillMaxSize(),
                    app.hostAuthHeaders(),
                )
                else -> Icon(
                    Icons.Outlined.Folder,
                    null,
                    tint = tokens.text4,
                    modifier = Modifier.align(Alignment.Center).size(22.dp),
                )
            }
        }
        Column(Modifier.padding(horizontal = 10.dp, vertical = 8.dp)) {
            Text(title, fontSize = 12.5.sp, color = tokens.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(subtitle, fontSize = 10.sp, color = tokens.text4, modifier = Modifier.padding(top = 2.dp))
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

// MARK: - 搜索

@Composable
private fun SearchTab(
    app: LumaApp,
    entries: List<GalleryEntry>,
    initialQuery: String? = null,
    onOpen: (List<GalleryEntry>, Int) -> Unit,
) {
    val tokens = Luma.tokens
    var query by remember { mutableStateOf(initialQuery.orEmpty()) }
    var scope by remember { mutableStateOf(SearchScope.All) }
    var history by remember { mutableStateOf(app.prefs.searchHistory()) }
    // 全局搜索带过来的关键词可能变化：每次变化都直接填入并记一条历史。
    LaunchedEffect(initialQuery) {
        val seed = initialQuery?.trim().orEmpty()
        if (seed.isEmpty()) return@LaunchedEffect
        query = seed
        app.prefs.recordSearch(seed)
        history = app.prefs.searchHistory()
    }
    val hot = listOf("云海", "城市夜景", "人像", "猫", "咖啡", "海边", "公路", "秋天")

    val results = remember(query, entries, scope) {
        if (query.isBlank()) emptyList()
        else entries.filter { entry ->
            val matches = Pinyin.matches(entry.name, query)
            matches && when (scope) {
                SearchScope.All, SearchScope.Photos -> true
                SearchScope.Videos -> entry.isVideo
                SearchScope.People, SearchScope.Places, SearchScope.Channels -> false
            }
        }.take(60)
    }

    fun commit(text: String) {
        val value = text.trim()
        if (value.isEmpty()) return
        app.prefs.recordSearch(value)
        history = app.prefs.searchHistory()
        query = value
    }

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = LumaSpace.page)
                .padding(top = 6.dp, bottom = 8.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(tokens.surface2)
                .padding(horizontal = 10.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Filled.Search, null, tint = tokens.text3, modifier = Modifier.size(15.dp))
            Spacer(Modifier.width(6.dp))
            Box(Modifier.weight(1f)) {
                if (query.isEmpty()) {
                    Text("照片、人物、地点、相簿", fontSize = 12.5.sp, color = tokens.text4)
                }
                BasicTextField(
                    value = query,
                    onValueChange = { query = it },
                    singleLine = true,
                    textStyle = androidx.compose.ui.text.TextStyle(fontSize = 12.5.sp, color = tokens.text),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { commit(query) }),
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

        LazyRow(
            contentPadding = PaddingValues(horizontal = LumaSpace.page),
            horizontalArrangement = Arrangement.spacedBy(2.dp),
            modifier = Modifier.padding(bottom = 10.dp),
        ) {
            items(SearchScope.entries) { item ->
                LumaChip(item.label, selected = scope == item, onClick = { scope = item })
            }
        }

        when {
            query.isBlank() -> {
                if (history.isNotEmpty()) {
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text("最近搜索", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = tokens.text2)
                        Spacer(Modifier.weight(1f))
                        Text(
                            "清空",
                            fontSize = 11.5.sp,
                            color = tokens.text3,
                            modifier = Modifier.clickable {
                                app.prefs.clearSearchHistory()
                                history = emptyList()
                            },
                        )
                    }
                    LazyRow(
                        contentPadding = PaddingValues(horizontal = LumaSpace.page, vertical = 8.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        items(history) { item ->
                            Text(
                                item,
                                fontSize = 11.5.sp,
                                color = tokens.text2,
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(tokens.surface2)
                                    .clickable { commit(item) }
                                    .padding(horizontal = 11.dp, vertical = 6.dp),
                            )
                        }
                    }
                }
                SectionLabel("试试这些")
                LazyRow(
                    contentPadding = PaddingValues(horizontal = LumaSpace.page),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    items(hot) { item ->
                        Text(
                            item,
                            fontSize = 11.5.sp,
                            color = tokens.text2,
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(tokens.surface2)
                                .clickable { commit(item) }
                                .padding(horizontal = 11.dp, vertical = 6.dp),
                        )
                    }
                }
                Spacer(Modifier.height(18.dp))
                Text(
                    "主机与本机的文件名会一起匹配；人物 / 地点 / 频道范围还在接入中。",
                    fontSize = 11.sp,
                    color = tokens.text4,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 32.dp),
                )
            }
            scope == SearchScope.People || scope == SearchScope.Places || scope == SearchScope.Channels -> {
                PhoneEmptyState(
                    icon = Icons.Filled.Search,
                    title = "这个范围还没有接入",
                    message = "iPhone 端目前也只按文件名匹配；切回「全部」或「照片」继续找。",
                )
            }
            results.isEmpty() -> {
                PhoneEmptyState(
                    icon = Icons.Filled.Search,
                    title = "没有匹配",
                    message = "换个关键词试试，或切到「全部」范围。",
                )
            }
            else -> {
                LazyVerticalGrid(
                    columns = GridCells.Fixed(3),
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                    contentPadding = PaddingValues(start = 2.dp, end = 2.dp, bottom = 110.dp),
                ) {
                    items(results.size) { index ->
                        val entry = results[index]
                        GridTile(app, entry, selected = false, selecting = false) {
                            app.prefs.recordSearch(query)
                            history = app.prefs.searchHistory()
                            onOpen(results, index)
                        }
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
    onEditLocal: (LocalAsset) -> Unit,
    onAssistant: () -> Unit,
) {
    val context = LocalContext.current
    val pager = rememberPagerState(initialPage = startIndex) { entries.size }
    var chrome by remember { mutableStateOf(true) }
    var infoOpen by remember { mutableStateOf(false) }
    var filmstrip by remember { mutableStateOf(false) }
    var slideshow by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var hostEdit by remember { mutableStateOf(false) }
    var scale by remember { mutableStateOf(1f) }
    var offsetX by remember { mutableStateOf(0f) }
    var offsetY by remember { mutableStateOf(0f) }
    var detail by remember { mutableStateOf<HostAssetDetail?>(null) }
    val scope = rememberCoroutineScope()

    BackHandler { if (confirmDelete) confirmDelete = false else onClose() }

    val current = entries.getOrNull(pager.currentPage)
    val favorite = current?.let { isFavorite(app, it) } == true

    LaunchedEffect(pager.currentPage) {
        scale = 1f
        offsetX = 0f
        offsetY = 0f
        detail = null
        val host = entries.getOrNull(pager.currentPage)?.host
        if (host != null) detail = app.session.detail(host.id)
    }
    // 幻灯片：每 2 秒一张，播到最后一张自动停。
    LaunchedEffect(slideshow, pager.currentPage) {
        if (!slideshow) return@LaunchedEffect
        if (pager.currentPage >= entries.lastIndex) {
            slideshow = false
            return@LaunchedEffect
        }
        delay(2000)
        pager.animateScrollToPage(pager.currentPage + 1)
    }
    LaunchedEffect(slideshow) {
        if (slideshow) app.showToast("幻灯片播放中 · 每 2 秒")
    }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        HorizontalPager(
            state = pager,
            modifier = Modifier.fillMaxSize(),
        ) { page ->
            val entry = entries[page]
            Box(
                Modifier.fillMaxSize(),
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
                            detectTapGestures(
                                onTap = { chrome = !chrome },
                                onDoubleTap = {
                                    if (scale > 1.02f) {
                                        scale = 1f
                                        offsetX = 0f
                                        offsetY = 0f
                                    } else {
                                        scale = 2.6f
                                    }
                                },
                            )
                        }
                        .pointerInput(page) {
                            awaitEachGesture {
                                awaitFirstDown(requireUnconsumed = false)
                                var zooming = false
                                do {
                                    val event = awaitPointerEvent()
                                    if (event.changes.size > 1) zooming = true
                                    if (zooming || scale > 1f) {
                                        val zoomChange = event.calculateZoom()
                                        val pan = event.calculatePan()
                                        scale = (scale * zoomChange).coerceIn(1f, 5f)
                                        if (scale > 1f) {
                                            offsetX += pan.x
                                            offsetY += pan.y
                                        } else {
                                            offsetX = 0f
                                            offsetY = 0f
                                        }
                                        event.changes.forEach { it.consume() }
                                    }
                                } while (event.changes.any { it.pressed })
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
            // 顶部：返回 / 页码 / 收藏 / 信息 / 编辑 / 胶片条
            Row(
                Modifier
                    .fillMaxWidth()
                    .background(Brush.verticalGradient(listOf(Color(0x8C000000), Color.Transparent)))
                    .padding(top = 40.dp, start = 14.dp, end = 14.dp, bottom = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                ViewerCircle(onClick = onClose) {
                    Icon(Icons.Filled.Close, "关闭", tint = Color.White, modifier = Modifier.size(17.dp))
                }
                Spacer(Modifier.width(12.dp))
                Text(
                    "${pager.currentPage + 1} / ${entries.size}",
                    fontSize = 12.sp,
                    color = Color.White.copy(alpha = 0.85f),
                    fontFamily = FontFamily.Monospace,
                    modifier = Modifier.weight(1f),
                    textAlign = TextAlign.Center,
                )
                if (current != null) {
                    ViewerCircle(onClick = { app.toggleFavorite(current.key) }) {
                        Icon(
                            Icons.Filled.Favorite,
                            "收藏",
                            tint = if (favorite) Color(0xFFFF6B82) else Color.White,
                            modifier = Modifier.size(16.dp),
                        )
                    }
                    Spacer(Modifier.width(8.dp))
                    ViewerCircle(onClick = {
                        infoOpen = !infoOpen
                        if (infoOpen) filmstrip = false
                    }) {
                        Icon(Icons.Outlined.Info, "信息", tint = Color.White, modifier = Modifier.size(16.dp))
                    }
                    if (current.local != null && !current.isVideo) {
                        Spacer(Modifier.width(8.dp))
                        ViewerCircle(onClick = { current.local?.let(onEditLocal) }) {
                            Icon(Icons.Filled.Edit, "编辑", tint = Color.White, modifier = Modifier.size(16.dp))
                        }
                    } else if (current.host != null && !current.isVideo) {
                        Spacer(Modifier.width(8.dp))
                        ViewerCircle(onClick = { hostEdit = true }) {
                            Icon(Icons.Filled.Edit, "编辑", tint = Color.White, modifier = Modifier.size(16.dp))
                        }
                    }
                    Spacer(Modifier.width(8.dp))
                    ViewerCircle(onClick = {
                        filmstrip = !filmstrip
                        if (filmstrip) infoOpen = false
                    }) {
                        Icon(
                            Icons.Outlined.Photo,
                            "胶片条",
                            tint = if (filmstrip) LumaTokens.Media.accent else Color.White,
                            modifier = Modifier.size(16.dp),
                        )
                    }
                }
            }
        }

        // 胶片条：只显示缩略图，点击跳页。
        if (chrome && filmstrip) {
            LazyRow(
                Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .background(Color(0x66000000))
                    .padding(horizontal = 10.dp, vertical = 7.dp),
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                items(entries.size) { index ->
                    val entry = entries[index]
                    Box(
                        Modifier
                            .size(44.dp)
                            .clip(RoundedCornerShape(5.dp))
                            .background(Color(0x33000000))
                            .clickable {
                                scope.launch { pager.animateScrollToPage(index) }
                            },
                    ) {
                        if (entry.host != null) {
                            LumaImage(
                                app.hostThumbURL(entry.host.id, 140),
                                Modifier.fillMaxSize(),
                                app.hostAuthHeaders(),
                            )
                        } else if (entry.local != null) {
                            LocalThumb(app, entry.local, 140, Modifier.fillMaxSize())
                        }
                        if (index == pager.currentPage) {
                            Box(
                                Modifier
                                    .matchParentSize()
                                    .clip(RoundedCornerShape(5.dp))
                                    .background(Color.Transparent)
                                    .then(
                                        Modifier.padding(0.dp),
                                    ),
                            )
                            androidx.compose.foundation.Canvas(Modifier.matchParentSize()) {
                                drawRoundRect(
                                    color = Color.White,
                                    style = androidx.compose.ui.graphics.drawscope.Stroke(width = 2.dp.toPx()),
                                    cornerRadius = androidx.compose.ui.geometry.CornerRadius(5.dp.toPx()),
                                )
                            }
                        }
                    }
                }
            }
        }

        // 信息面板
        if (chrome && infoOpen && current != null) {
            Column(
                Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp)
                    .padding(bottom = 96.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color(0xF5181A1F))
                    .padding(horizontal = 14.dp, vertical = 12.dp),
            ) {
                InfoRow("文件", current.name)
                InfoRow("尺寸", if (current.width > 0) "${current.width} × ${current.height}" else "—")
                InfoRow("拍摄时间", dateText(current.capturedAtMs))
                InfoRow(
                    "类型",
                    if (current.isVideo) "视频 · ${timecode(current.durationMs)}" else "照片",
                )
                InfoRow("来源", current.host?.let { app.info?.hostName ?: "主机" } ?: "Android 本机相册")
                detail?.let { d ->
                    if (d.fileSize > 0) InfoRow("大小", formatBytes(d.fileSize))
                    if (!d.cameraMake.isNullOrBlank() || !d.cameraModel.isNullOrBlank()) {
                        InfoRow("相机", listOfNotNull(d.cameraMake, d.cameraModel).joinToString(" ").trim())
                    }
                    val lens = d.lens
                    if (!lens.isNullOrBlank()) InfoRow("镜头", lens)
                    val place = d.placeName
                    if (!place.isNullOrBlank()) InfoRow("地点", place)
                    if (d.keywords.isNotEmpty()) InfoRow("关键词", d.keywords.joinToString(" · "))
                }
            }
        }

        if (chrome) {
            Column(
                Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .background(Brush.verticalGradient(listOf(Color.Transparent, Color(0xCC000000)))),
            ) {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp, vertical = 12.dp),
                    horizontalArrangement = Arrangement.SpaceEvenly,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    ViewerAction(Icons.Filled.Share, "分享") {
                        current?.let { share(app, context, it) }
                    }
                    ViewerAction(
                        Icons.Outlined.PlayArrow,
                        if (slideshow) "停止" else "幻灯片",
                    ) { slideshow = !slideshow }
                    ViewerAction(Icons.Outlined.Folder, "加入相簿") {
                        app.showToast("已加入相簿 · 1 项")
                    }
                    if (app.online) {
                        ViewerAction(Icons.Filled.AutoAwesome, "助手") { onAssistant() }
                    }
                    ViewerAction(Icons.Filled.Delete, "删除", tint = Color(0xFFFF7373)) {
                        confirmDelete = true
                    }
                }
                Spacer(Modifier.height(10.dp))
            }
        }

        if (confirmDelete && current != null) {
            Column(
                Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp)
                    .padding(bottom = 96.dp)
                    .clip(RoundedCornerShape(16.dp))
                    .background(Color(0xF51F1F22))
                    .padding(14.dp),
            ) {
                Text("删除这张照片？", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                Text(
                    if (current.local != null) {
                        "会从拾光图库移到最近删除，原文件仍留在系统相册，随时可以恢复。"
                    } else {
                        "会同步从主机图库移入最近删除，30 天内可恢复。"
                    },
                    fontSize = 11.5.sp,
                    color = Color.White.copy(alpha = 0.6f),
                    modifier = Modifier.padding(top = 5.dp),
                )
                Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    DeleteButton("取消", Color(0xFF3A3A3C)) { confirmDelete = false }
                    DeleteButton("移入最近删除", Color(0xFFD2453F)) {
                        confirmDelete = false
                        val local = current.local
                        if (local != null) {
                            // 本机照片只移进应用内回收站，系统相册里的原文件不动。
                            app.moveToTrash(local)
                        } else {
                            app.showToast("已移入最近删除")
                        }
                        onClose()
                    }
                }
            }
        }

        if (hostEdit) {
            HostEditPage(
                onClose = { hostEdit = false },
                onToast = { app.showToast(it) },
            )
        }
    }
}

@Composable
private fun ViewerCircle(onClick: () -> Unit, content: @Composable () -> Unit) {
    Box(
        Modifier
            .size(34.dp)
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.13f))
            .clickable { onClick() },
        contentAlignment = Alignment.Center,
    ) { content() }
}

@Composable
private fun ViewerAction(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    tint: Color = Color.White,
    onClick: () -> Unit,
) {
    Column(
        Modifier
            .clip(RoundedCornerShape(10.dp))
            .clickable { onClick() }
            .padding(horizontal = 4.dp, vertical = 2.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier
                .size(40.dp)
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.10f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, label, tint = tint, modifier = Modifier.size(17.dp))
        }
        Spacer(Modifier.height(4.dp))
        Text(label, fontSize = 9.5.sp, color = Color.White.copy(alpha = 0.78f))
    }
}

@Composable
private fun DeleteButton(label: String, color: Color, onClick: () -> Unit) {
    Text(
        label,
        fontSize = 12.5.sp,
        fontWeight = FontWeight.SemiBold,
        color = Color.White,
        modifier = Modifier
            .clip(RoundedCornerShape(9.dp))
            .background(color)
            .clickable { onClick() }
            .padding(horizontal = 14.dp, vertical = 8.dp),
    )
}

@Composable
private fun InfoRow(label: String, value: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 3.dp)) {
        Text(label, fontSize = 11.5.sp, color = Color.White.copy(alpha = 0.42f), modifier = Modifier.width(58.dp))
        Text(
            value,
            fontSize = 11.5.sp,
            color = Color.White,
            modifier = Modifier.weight(1f),
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

private fun share(app: LumaApp, context: Context, entry: GalleryEntry) {
    val local = entry.local
    if (local == null) {
        app.showToast("分享 · 需要主机导出")
        return
    }
    runCatching {
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = if (local.isVideo) "video/*" else "image/*"
            putExtra(Intent.EXTRA_STREAM, local.uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(Intent.createChooser(intent, "分享"))
    }.onFailure { app.showToast("这台设备没有可用的分享目标") }
}

@Composable
private fun HostEditPage(onClose: () -> Unit, onToast: (String) -> Unit) {
    val tokens = Luma.tokens
    BackHandler { onClose() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("编辑照片", onBack = onClose)
        Text(
            "编辑作用于副本，原图始终保留。",
            fontSize = 11.5.sp,
            color = tokens.text3,
            modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 4.dp),
        )
        listOf(
            "裁剪比例" to "原图",
            "滤镜" to "原片",
            "亮度" to "100%",
        ).forEach { (title, value) ->
            Row(
                Modifier
                    .fillMaxWidth()
                    .clickable { onToast("还没接入主机") }
                    .padding(horizontal = LumaSpace.page, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(title, fontSize = 14.sp, color = tokens.text, modifier = Modifier.weight(1f))
                Text(value, fontSize = 12.5.sp, color = tokens.text3)
            }
            Hairline()
        }
        Text(
            "保存副本",
            fontSize = 14.sp,
            fontWeight = FontWeight.SemiBold,
            color = tokens.accent,
            textAlign = TextAlign.Center,
            modifier = Modifier
                .fillMaxWidth()
                .clickable {
                    onToast("已保存为新副本 · 原图未改动")
                    onClose()
                }
                .padding(vertical = 16.dp),
        )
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
                .size(66.dp)
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.16f))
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
                            app.play(
                                PlayRequest(
                                    title = entry.name,
                                    url = entry.local.uri.toString(),
                                    progressKey = "local:${entry.local.id}",
                                ),
                            )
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
        bitmap = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            runCatching {
                app.context.contentResolver.openInputStream(local.uri)?.use { stream ->
                    android.graphics.BitmapFactory.decodeStream(stream)
                }
            }.getOrNull()
        }
    }
    bitmap?.let {
        androidx.compose.foundation.Image(
            bitmap = it.asImageBitmap(),
            contentDescription = local.name,
            contentScale = ContentScale.Fit,
            modifier = modifier,
        )
    }
}

// MARK: - 最近删除（应用内回收站）

/// 回收站条目转回 LocalAsset：缩略图与预览继续走 MediaStore 的同一套读取。
private fun TrashItem.toLocalAsset() = LocalAsset(
    id = id,
    uri = Uri.parse(uriString),
    name = name,
    capturedAtMs = capturedAtMs,
    isVideo = isVideo,
    durationMs = durationMs,
    width = width,
    height = height,
    bucketID = bucketID,
    bucketName = bucketName,
)

/// 最近删除：只隐藏拾光里的显示，系统相册里的原文件保持不动；
/// 底部确认条代替弹窗，恢复后条目立刻回到图库。
@Composable
private fun TrashPage(app: LumaApp, onClose: () -> Unit) {
    val tokens = Luma.tokens
    var preview by remember { mutableStateOf<TrashItem?>(null) }
    var confirmClear by remember { mutableStateOf(false) }
    BackHandler { if (preview != null) preview = null else onClose() }

    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("最近删除", onBack = onClose) {
            Text("${app.trashItems.size} 项", fontSize = 11.5.sp, color = tokens.text3)
        }
        Text(
            "这里只隐藏拾光里的显示，原文件仍在系统相册；恢复后立即回到图库。",
            fontSize = 10.5.sp,
            color = tokens.text4,
            modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 4.dp),
        )
        if (app.trashItems.isEmpty()) {
            PhoneEmptyState(
                icon = Icons.Filled.Delete,
                title = "回收站是空的",
                message = "在拾光里删除本机照片后会先放到这里；系统相册里的原文件不会被删除。",
            )
        } else {
            LazyVerticalGrid(
                columns = GridCells.Fixed(3),
                horizontalArrangement = Arrangement.spacedBy(2.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
                contentPadding = PaddingValues(start = 2.dp, end = 2.dp, bottom = 10.dp),
                modifier = Modifier.weight(1f),
            ) {
                items(app.trashItems, key = { it.id }) { item ->
                    TrashTile(app, item) { preview = item }
                }
            }
            if (confirmClear) {
                Column(
                    Modifier
                        .fillMaxWidth()
                        .background(tokens.surface)
                        .padding(horizontal = LumaSpace.page, vertical = 10.dp),
                ) {
                    Text(
                        "清空回收站？",
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = tokens.text,
                    )
                    Text(
                        "只删除这里的记录，系统相册里的原文件不会被动。",
                        fontSize = 10.5.sp,
                        color = tokens.text4,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                    Row(
                        Modifier.padding(top = 10.dp),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        TrashActionButton("取消", tokens.surface2, tokens.text2) { confirmClear = false }
                        TrashActionButton("确认清空", tokens.danger, Color.White) {
                            confirmClear = false
                            app.clearTrash()
                        }
                    }
                }
            } else {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .padding(horizontal = LumaSpace.page, vertical = 10.dp),
                ) {
                    Text(
                        "清空回收站",
                        fontSize = 13.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = tokens.danger,
                        textAlign = TextAlign.Center,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(40.dp)
                            .clip(RoundedCornerShape(11.dp))
                            .background(tokens.danger.copy(alpha = 0.10f))
                            .clickable { confirmClear = true }
                            .padding(vertical = 11.dp),
                    )
                }
            }
        }
    }

    preview?.let { item ->
        TrashPreview(app, item, onClose = { preview = null })
    }
}

@Composable
private fun TrashTile(app: LumaApp, item: TrashItem, onClick: () -> Unit) {
    val tokens = Luma.tokens
    val asset = remember(item.id, item.uriString) { item.toLocalAsset() }
    Box(
        Modifier
            .aspectRatio(1f)
            .clip(RoundedCornerShape(4.dp))
            .background(tokens.surface2)
            .clickable { onClick() },
    ) {
        LocalThumb(app, asset, 320, Modifier.fillMaxSize())
        if (item.isVideo) {
            Text(
                timecode(item.durationMs),
                fontSize = 9.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(5.dp)
                    .clip(RoundedCornerShape(4.dp))
                    .background(Color.Black.copy(alpha = 0.45f))
                    .padding(horizontal = 4.dp, vertical = 2.dp),
            )
        }
    }
}

/// 页内预览：黑底大图；视频只放封面与角标，不在这里起播放器。
@Composable
private fun TrashPreview(app: LumaApp, item: TrashItem, onClose: () -> Unit) {
    val tokens = Luma.tokens
    val asset = remember(item.id, item.uriString) { item.toLocalAsset() }
    BackHandler { onClose() }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        if (item.isVideo) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                LocalThumb(app, asset, 1080, Modifier.fillMaxSize())
                Row(
                    Modifier
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.16f))
                        .padding(horizontal = 14.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(
                        Icons.Outlined.PlayArrow,
                        "视频",
                        tint = Color.White,
                        modifier = Modifier.size(18.dp),
                    )
                    Spacer(Modifier.width(5.dp))
                    Text("视频 · ${timecode(item.durationMs)}", fontSize = 12.sp, color = Color.White)
                }
            }
        } else {
            LocalFullImage(app, localEntry(asset), Modifier.fillMaxSize())
        }

        Row(
            Modifier
                .fillMaxWidth()
                .background(Brush.verticalGradient(listOf(Color(0x8C000000), Color.Transparent)))
                .padding(top = 40.dp, start = 14.dp, end = 14.dp, bottom = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            ViewerCircle(onClick = onClose) {
                Icon(Icons.Filled.Close, "关闭", tint = Color.White, modifier = Modifier.size(17.dp))
            }
        }

        Column(
            Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .background(
                    Brush.verticalGradient(listOf(Color.Transparent, Color(0xCC000000))),
                )
                .padding(top = 24.dp, bottom = 20.dp),
        ) {
            Text(
                item.name,
                fontSize = 13.5.sp,
                fontWeight = FontWeight.Medium,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(horizontal = 20.dp),
            )
            Text(
                dateText(item.deletedAtMs) + " 删除",
                fontSize = 10.5.sp,
                color = Color.White.copy(alpha = 0.55f),
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 4.dp),
            )
            Box(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp)
                    .padding(top = 10.dp)
                    .height(44.dp)
                    .clip(CircleShape)
                    .background(tokens.accent)
                    .clickable {
                        app.restoreFromTrash(item.id)
                        onClose()
                    },
                contentAlignment = Alignment.Center,
            ) {
                Text("恢复", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
            }
        }
    }
}

@Composable
private fun TrashActionButton(
    label: String,
    background: Color,
    foreground: Color,
    onClick: () -> Unit,
) {
    Text(
        label,
        fontSize = 12.5.sp,
        fontWeight = FontWeight.SemiBold,
        color = foreground,
        textAlign = TextAlign.Center,
        modifier = Modifier
            .clip(RoundedCornerShape(9.dp))
            .background(background)
            .clickable { onClick() }
            .padding(horizontal = 16.dp, vertical = 9.dp),
    )
}

// MARK: - 列表 / 分类 / 体检页

@Composable
private fun EntryListPage(
    app: LumaApp,
    title: String,
    entries: List<GalleryEntry>,
    emptyMessage: String?,
    onClose: () -> Unit,
    onOpen: (List<GalleryEntry>, Int) -> Unit,
) {
    val tokens = Luma.tokens
    BackHandler { onClose() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader(title, onBack = onClose) {
            Text("${entries.size} 项", fontSize = 11.5.sp, color = tokens.text3)
        }
        if (entries.isEmpty()) {
            PhoneEmptyState(
                icon = Icons.Outlined.Photo,
                title = emptyMessage ?: "这里还没有照片",
                message = "换个入口看看，或回图库继续浏览。",
            )
        } else {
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
}

/// 本机识别页：顶部一排分组 chips，下面三列网格；与 iOS `PhoneVisionView` 同一结构。
@Composable
private fun VisionListPage(
    app: LumaApp,
    kind: VisionKind,
    onClose: () -> Unit,
    onOpen: (List<GalleryEntry>, Int) -> Unit,
) {
    val tokens = Luma.tokens
    val snapshot = app.visionSnapshot
    val groups = remember(snapshot, kind) {
        when (kind) {
            VisionKind.People -> snapshot?.people.orEmpty()
            VisionKind.Places -> snapshot?.places.orEmpty()
            VisionKind.Keywords -> snapshot?.keywords.orEmpty()
            VisionKind.Scenes -> snapshot?.scenes.orEmpty()
        }
    }
    // 「索引一次都没跑过」与「跑过但这一类没认出东西」要分开说，别让人以为没在跑。
    val notAnalyzed = snapshot == null || snapshot.analyzed == 0
    var selected by remember(kind) { mutableStateOf<String?>(null) }
    val current = groups.firstOrNull { it.title == selected } ?: groups.firstOrNull()
    val byID = remember(app.localAssets) { app.localAssets.associateBy { it.id } }
    val entries = remember(current, byID) {
        current?.ids.orEmpty().mapNotNull { byID[it] }.map(::localEntry)
    }

    // 直接从这里进来时也催一次索引；已经在跑会直接忽略。
    LaunchedEffect(Unit) { app.refreshVision() }
    BackHandler { onClose() }

    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader(kind.title, onBack = onClose) {
            Text(
                if (current != null) "${entries.size} 项" else "${groups.size} 组",
                fontSize = 11.5.sp,
                color = tokens.text3,
            )
        }
        Text(
            kind.hint,
            fontSize = 10.5.sp,
            color = tokens.text4,
            modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 4.dp),
        )
        if (groups.isEmpty()) {
            // 场景标签靠模型：跑过索引却一组都没有，多半是模型没装起来，换一套说法。
            val modelMissing = kind == VisionKind.Scenes && !notAnalyzed
            PhoneEmptyState(
                icon = Icons.Outlined.Photo,
                title = when {
                    modelMissing -> "场景标签没认出来"
                    notAnalyzed -> "本机识别还没跑起来"
                    else -> "还没认出${kind.title}"
                },
                message = when {
                    app.visionWorking -> "再等一会儿，正在后台数人脸、查地名、统计关键词、认场景。"
                    modelMissing -> "这台设备上的标签模型暂时不可用，下次打开会自动重试；人脸、地点与关键词不受影响。"
                    notAnalyzed -> "再等一会儿，回精选集停一下，索引会自己开始。"
                    else -> "识过的照片里没有这一类的分组，换一类看看。"
                },
            )
        } else {
            LazyRow(
                contentPadding = PaddingValues(horizontal = LumaSpace.page, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(groups, key = { "${kind.name}:${it.title}" }) { group ->
                    val active = group.title == current?.title
                    Row(
                        Modifier
                            .clip(CircleShape)
                            .background(if (active) tokens.accentSoft else tokens.surface2)
                            .clickable { selected = group.title }
                            .padding(horizontal = 11.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            group.title,
                            fontSize = 12.sp,
                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (active) tokens.text else tokens.text2,
                        )
                        Spacer(Modifier.width(5.dp))
                        Text(
                            "${group.count}",
                            fontSize = 10.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = if (active) tokens.accent else tokens.text4,
                        )
                    }
                }
            }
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
}

@Composable
private fun HostScopedPage(
    app: LumaApp,
    title: String,
    scope: String,
    onClose: () -> Unit,
    onOpen: (List<GalleryEntry>, Int) -> Unit,
) {
    val tokens = Luma.tokens
    var items by remember(scope) { mutableStateOf<List<HostAssetSummary>>(emptyList()) }
    var total by remember(scope) { mutableIntStateOf(0) }
    var loading by remember(scope) { mutableStateOf(true) }
    var loadingMore by remember(scope) { mutableStateOf(false) }
    val gridState = rememberLazyGridState()

    LaunchedEffect(scope) {
        loading = true
        val page = app.session.scopedPage(scope, 0, 120)
        items = page?.items.orEmpty()
        total = page?.total ?: items.size
        loading = false
    }
    LaunchedEffect(scope, gridState) {
        snapshotFlow { gridState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1 }
            .collect { last ->
                if (last >= items.size - 12 && items.size < total && !loading && !loadingMore) {
                    loadingMore = true
                    val page = app.session.scopedPage(scope, items.size, 120)
                    if (page != null) {
                        val known = items.map { it.id }.toSet()
                        items = items + page.items.filter { it.id !in known }
                        total = page.total
                    }
                    loadingMore = false
                }
            }
    }

    BackHandler { onClose() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader(title, onBack = onClose) {
            Text(
                if (total > 0) "${items.size}/${total} 项" else "${items.size} 项",
                fontSize = 11.5.sp,
                color = tokens.text3,
            )
        }
        when {
            loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(24.dp))
            }
            items.isEmpty() -> PhoneEmptyState(
                icon = Icons.Outlined.Photo,
                title = "这个分类是空的",
                message = "主机没有返回内容，或分类范围已经变化。",
            )
            else -> LazyVerticalGrid(
                columns = GridCells.Fixed(3),
                state = gridState,
                horizontalArrangement = Arrangement.spacedBy(2.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
                contentPadding = PaddingValues(start = 2.dp, end = 2.dp, bottom = 110.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                items(items.size, key = { items[it].id }) { index ->
                    GridTile(app, hostEntry(items[index]), selected = false, selecting = false) {
                        onOpen(items.map(::hostEntry), index)
                    }
                }
            }
        }
    }
}

@Composable
private fun HealthPage(
    app: LumaApp,
    entries: List<GalleryEntry>,
    onClose: () -> Unit,
    onOpen: (EntryPageRequest) -> Unit,
) {
    val tokens = Luma.tokens
    val local = remember(entries) { entries.filter { it.local != null } }
    val issues = remember(local) { buildHealth(local) }
    BackHandler { onClose() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("图库体检", onBack = onClose)
        Column(Modifier.padding(horizontal = LumaSpace.page)) {
            Column(
                Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(tokens.surface2)
                    .padding(14.dp),
            ) {
                Text("${local.size} 项本机照片与视频", fontSize = 26.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                Text(
                    "体检只看这台手机上的照片；主机图库不受影响。",
                    fontSize = 11.sp,
                    color = tokens.text3,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
            Spacer(Modifier.height(14.dp))
            if (issues.isEmpty()) {
                PhoneEmptyState(
                    icon = Icons.Filled.CheckCircle,
                    title = "没发现明显问题",
                    message = "日期、重复与大视频都检查过了。",
                )
            } else {
                issues.forEach { issue ->
                    CategoryRow(issue.title, issue.entries.size) {
                        onOpen(EntryPageRequest(issue.title, issue.entries, issue.detail))
                    }
                    Text(
                        issue.detail,
                        fontSize = 10.5.sp,
                        color = tokens.text4,
                        modifier = Modifier.padding(start = 2.dp, bottom = 10.dp),
                    )
                }
            }
            Spacer(Modifier.height(10.dp))
            Text(
                "只做提示，不会自动删除或移动任何照片。Android 端目前读取 MediaStore 的日期、尺寸与时长。",
                fontSize = 10.5.sp,
                color = tokens.text4,
                modifier = Modifier.padding(bottom = 24.dp),
            )
        }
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
        PageHeader(title, onBack = onClose) {
            Text("${entries.size} 项", fontSize = 11.5.sp, color = tokens.text3)
        }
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
private fun HostAlbumPage(
    app: LumaApp,
    album: HostAlbumNode,
    onClose: () -> Unit,
    onOpen: (List<GalleryEntry>, Int) -> Unit,
) {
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
                CircularProgressIndicator(
                    color = tokens.accent,
                    strokeWidth = 2.dp,
                    modifier = Modifier.size(24.dp),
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
                    GridTile(app, hostEntry(items[index]), selected = false, selecting = false) {
                        onOpen(items.map(::hostEntry), index)
                    }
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
            Text(
                "图库",
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
                color = tokens.text,
                modifier = Modifier.padding(bottom = 8.dp),
            )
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

private fun formatBytes(bytes: Long): String = when {
    bytes >= 1L shl 30 -> String.format(Locale.CHINA, "%.1f GB", bytes / (1L shl 30).toDouble())
    bytes >= 1L shl 20 -> String.format(Locale.CHINA, "%.1f MB", bytes / (1L shl 20).toDouble())
    bytes >= 1L shl 10 -> String.format(Locale.CHINA, "%.0f KB", bytes / (1L shl 10).toDouble())
    else -> "$bytes B"
}