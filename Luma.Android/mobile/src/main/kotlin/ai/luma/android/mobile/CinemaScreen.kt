package ai.luma.android.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.MoreHoriz
import androidx.compose.material.icons.outlined.LocalFireDepartment
import androidx.compose.material.icons.outlined.Menu
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.NewReleases
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.Icon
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
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.CatalogCategory
import ai.luma.android.core.CatalogDetail
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogProviders
import ai.luma.android.core.CatalogSource
import ai.luma.android.core.MaccmsProvider
import ai.luma.android.core.WebSupport
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

private data class CinemaRail(
    val source: CatalogSource,
    val items: List<CatalogItem> = emptyList(),
    val error: String? = null,
    val page: Int = 1,
    val hasMore: Boolean = false,
)

private sealed interface CinemaRoute {
    data object Home : CinemaRoute
    data class Detail(val source: CatalogSource, val item: CatalogItem) : CinemaRoute
    data class Browse(val title: String, val source: CatalogSource, val category: CatalogCategory?) : CinemaRoute
    data class Hot(val items: List<Pair<CatalogSource, CatalogItem>>) : CinemaRoute
}

@Composable
fun CinemaScreen(app: LumaApp) {
    val tokens = Luma.tokens
    var rails by remember { mutableStateOf<List<CinemaRail>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }
    var category by remember { mutableStateOf("首页") }
    var tab by remember { mutableStateOf("推荐") }
    var route by remember { mutableStateOf<CinemaRoute>(CinemaRoute.Home) }
    var query by remember { mutableStateOf("") }
    var searching by remember { mutableStateOf(false) }
    var searchResults by remember { mutableStateOf<List<Pair<CatalogSource, CatalogItem>>>(emptyList()) }
    var categories by remember { mutableStateOf<List<CatalogCategory>>(emptyList()) }
    var managing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    val sources = remember(app.sources, app.localSources) {
        app.cinemaSources.filter { it.isEnabled }.map { CatalogSource.fromHost(it) }
    }
    val sourcesKey = sources.joinToString("|") { it.id }

    LaunchedEffect(sourcesKey) {
        if (sources.isEmpty()) {
            rails = emptyList()
            return@LaunchedEffect
        }
        loading = true
        rails = sources.map { CinemaRail(it) }
        withContext(Dispatchers.IO) {
            sources.forEach { source ->
                val provider = CatalogProviders.provider(source.kind)
                val result = if (provider == null) {
                    CinemaRail(source, error = "这个站点类型还没有适配")
                } else {
                    runCatching { provider.home(source, 1) }
                        .map { CinemaRail(source, it.items, page = it.page, hasMore = it.hasMore) }
                        .getOrElse { CinemaRail(source, error = it.message ?: "读取失败") }
                }
                rails = rails.map { if (it.source.id == source.id) result else it }
            }
        }
        loading = false
        // 分类树用第一个能连上的源，和 iOS 的「站点导航」一致。
        val first = sources.firstOrNull()
        if (first != null) {
            withContext(Dispatchers.IO) {
                categories = runCatching {
                    CatalogProviders.provider(first.kind)?.categories(first)
                }.getOrNull().orEmpty()
            }
        }
    }

    BackHandler(enabled = route != CinemaRoute.Home) {
        route = CinemaRoute.Home
        searching = false
    }
    BackHandler(enabled = managing) { managing = false }

    if (managing) {
        Box(Modifier.fillMaxSize().background(tokens.bg)) {
            SourceManagePage(app, SourceKind.Cinema) { managing = false }
        }
        return
    }

    Box(Modifier.fillMaxSize().background(tokens.bg)) {
        when (val current = route) {
            CinemaRoute.Home -> {
                Column(Modifier.fillMaxSize()) {
                    CinemaTopBar(
                        query = query,
                        onChange = { query = it },
                        onSubmit = {
                            if (query.isNotBlank()) {
                                searching = true
                                scope.launch {
                                    searchResults = searchAll(sources, query)
                                }
                            } else {
                                searching = false
                            }
                        },
                        onClear = {
                            query = ""
                            searching = false
                            searchResults = emptyList()
                        },
                        onFilter = { app.showToast("筛选 · 按源与分类组合") },
                    )
                    if (searching) {
                        CinemaSearchResults(app, searchResults) { source, item ->
                            route = CinemaRoute.Detail(source, item)
                        }
                    } else {
                        CategoryChips(
                            categories = listOf("首页") + categories.map { it.title },
                            selected = category,
                            onSelect = { name ->
                                category = name
                                val node = categories.firstOrNull { it.title == name }
                                val source = sources.firstOrNull()
                                if (name != "首页" && node != null && source != null) {
                                    route = CinemaRoute.Browse(name, source, node)
                                }
                            },
                        )
                        SubTabs(selected = tab, onSelect = { tab = it })
                        CinemaBody(
                            app = app,
                            rails = rails,
                            loading = loading,
                            tab = tab,
                            onOpen = { source, item -> route = CinemaRoute.Detail(source, item) },
                            onHot = { items -> route = CinemaRoute.Hot(items) },
                            onBrowse = { title, source, node -> route = CinemaRoute.Browse(title, source, node) },
                            onRetry = { app.refreshSources(force = true) },
                            onManage = { managing = true },
                        )
                    }
                }
            }
            is CinemaRoute.Detail -> CatalogDetailPage(app, current.source, current.item) { route = CinemaRoute.Home }
            is CinemaRoute.Browse -> CinemaBrowsePage(
                app = app,
                route = current,
                onOpen = { source, item -> route = CinemaRoute.Detail(source, item) },
                onBack = { route = CinemaRoute.Home },
            )
            is CinemaRoute.Hot -> CinemaHotPage(app, current.items, onBack = { route = CinemaRoute.Home }) { source, item ->
                route = CinemaRoute.Detail(source, item)
            }
        }
    }
}

@Composable
private fun CinemaTopBar(
    query: String,
    onChange: (String) -> Unit,
    onSubmit: () -> Unit,
    onClear: () -> Unit,
    onFilter: () -> Unit,
) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page)
            .padding(top = 8.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Outlined.Menu, null, tint = tokens.text, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(8.dp))
        Row(
            Modifier
                .weight(1f)
                .clip(RoundedCornerShape(10.dp))
                .background(tokens.surface2)
                .padding(horizontal = 9.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Filled.Search, null, tint = tokens.text4, modifier = Modifier.size(14.dp))
            Spacer(Modifier.width(5.dp))
            Box(Modifier.weight(1f)) {
                if (query.isEmpty()) Text("搜片名 · 演员 · 分类", fontSize = 12.sp, color = tokens.text4)
                BasicTextField(
                    value = query,
                    onValueChange = onChange,
                    singleLine = true,
                    textStyle = TextStyle(fontSize = 12.sp, color = tokens.text),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (query.isNotEmpty()) {
                Icon(Icons.Outlined.Close, "清空", tint = tokens.text4,
                    modifier = Modifier.size(14.dp).clickable { onClear() })
            }
        }
        Text(
            "筛选",
            fontSize = 12.sp,
            color = tokens.text2,
            modifier = Modifier
                .padding(horizontal = 8.dp)
                .clickable { onFilter() },
        )
        Box(
            Modifier
                .size(26.dp)
                .clip(CircleShape)
                .background(tokens.surface2)
                .clickable { onSubmit() },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Outlined.MoreHoriz, "搜索", tint = tokens.text2, modifier = Modifier.size(14.dp))
        }
    }
}

private suspend fun searchAll(sources: List<CatalogSource>, keyword: String): List<Pair<CatalogSource, CatalogItem>> =
    withContext(Dispatchers.IO) {
        coroutineScope {
            sources.map { source ->
                async {
                    val provider = CatalogProviders.provider(source.kind) ?: return@async emptyList()
                    runCatching { provider.search(source, keyword, 1).items }
                        .getOrDefault(emptyList())
                        .map { source to it }
                }
            }.awaitAll().flatten()
        }
    }

@Composable
private fun CategoryChips(categories: List<String>, selected: String, onSelect: (String) -> Unit) {
    LazyRow(
        contentPadding = PaddingValues(horizontal = LumaSpace.page),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        modifier = Modifier.padding(bottom = 2.dp),
    ) {
        items(categories) { item ->
            LumaChip(item, selected = item == selected, onClick = { onSelect(item) })
        }
    }
}

@Composable
private fun SubTabs(selected: String, onSelect: (String) -> Unit) {
    val tokens = Luma.tokens
    LazyRow(
        contentPadding = PaddingValues(horizontal = LumaSpace.page),
        horizontalArrangement = Arrangement.spacedBy(18.dp),
        modifier = Modifier.padding(bottom = 8.dp),
    ) {
        items(listOf("推荐", "正在热播", "新片上线", "高分口碑")) { item ->
            val active = item == selected
            Column(Modifier.clickable { onSelect(item) }, horizontalAlignment = Alignment.CenterHorizontally) {
                Text(
                    item,
                    fontSize = 14.sp,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (active) tokens.text else tokens.text2,
                )
                Spacer(Modifier.height(4.dp))
                Box(
                    Modifier
                        .width(if (active) 16.dp else 0.dp)
                        .height(2.dp)
                        .clip(CircleShape)
                        .background(if (active) tokens.accent else Color.Transparent),
                )
            }
        }
    }
}

@Composable
private fun CinemaBody(
    app: LumaApp,
    rails: List<CinemaRail>,
    loading: Boolean,
    tab: String,
    onOpen: (CatalogSource, CatalogItem) -> Unit,
    onHot: (List<Pair<CatalogSource, CatalogItem>>) -> Unit,
    onBrowse: (String, CatalogSource, CatalogCategory?) -> Unit,
    onRetry: () -> Unit,
    onManage: () -> Unit,
) {
    val tokens = Luma.tokens
    val merged = remember(rails) {
        val buckets = linkedMapOf<String, MutableList<Pair<CatalogSource, CatalogItem>>>()
        rails.forEach { rail ->
            rail.items.forEach { item ->
                buckets.getOrPut(titleKey(item.title)) { mutableListOf() } += rail.source to item
            }
        }
        buckets.values.map { entries ->
            val first = entries.first()
            val newest = entries.maxByOrNull { it.second.publishedAtMs ?: 0L } ?: first
            MergedItem(
                item = newest.second,
                source = first.first,
                sourceCount = entries.size,
                latest = newest.second.publishedAtMs,
            )
        }
    }
    val hot = remember(merged) {
        merged.sortedWith(
            compareByDescending<MergedItem> { it.sourceCount }
                .thenByDescending { it.latest ?: 0L },
        ).take(24)
    }
    val today = LocalDate.now()
    val fresh = merged.count {
        val date = it.latest?.let { ms -> Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault()).toLocalDate() }
        date == today
    }

    if (rails.isEmpty()) {
        PhoneEmptyState(
            icon = Icons.Outlined.Movie,
            title = "还没有影院源",
            message = "在 Mac 的「影院」里添加站点，主机在线时手机自动同步；也可以先在本机加一条。",
            actionTitle = "添加站点",
            onAction = onManage,
        )
        return
    }

    if (loading && merged.isEmpty()) {
        Box(Modifier.fillMaxWidth().height(240.dp), contentAlignment = Alignment.Center) {
            androidx.compose.material3.CircularProgressIndicator(
                color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(24.dp),
            )
        }
        return
    }

    LazyColumn(
        contentPadding = PaddingValues(bottom = 110.dp),
        modifier = Modifier.fillMaxSize(),
    ) {
        item {
            CinemaHero(merged.take(5)) { mergedItem ->
                onOpen(mergedItem.source, mergedItem.item)
            }
        }
        item {
            Text(
                "全网 ${rails.count { it.items.isNotEmpty() }} 个源合并 · 今天更新了 $fresh 部",
                fontSize = 10.5.sp,
                color = tokens.text4,
                modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 8.dp),
            )
        }
        item { ShortcutRow(onHot = { onHot(hot.map { it.source to it.item }) }, onBrowse = onBrowse, rails = rails) }
        item { CuratedCard(merged, hot) { item -> onOpen(item.source, item.item) } }
        item {
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = LumaSpace.page, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("正在热播", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = tokens.text)
                Text(" 按全网热度", fontSize = 10.sp, color = tokens.text4, modifier = Modifier.padding(start = 4.dp))
                Spacer(Modifier.weight(1f))
                Text(
                    "完整榜单 ›",
                    fontSize = 11.5.sp,
                    color = tokens.accent,
                    modifier = Modifier.clickable { onHot(hot.map { it.source to it.item }) },
                )
            }
        }
        item {
            LazyRow(
                contentPadding = PaddingValues(horizontal = LumaSpace.page),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                items(hot.size) { index ->
                    val entry = hot[index]
                    HotPoster(index + 1, entry) { onOpen(entry.source, entry.item) }
                }
            }
        }
        items(rails) { rail ->
            RailSection(app = app, rail = rail) { onOpen(rail.source, it) }
        }
        if (rails.all { it.items.isEmpty() }) {
            item {
                PhoneEmptyState(
                    icon = Icons.Outlined.Movie,
                    title = "站点都没有返回内容",
                    message = rails.mapNotNull { it.error }.distinct().joinToString("\n").ifBlank {
                        "检查站点的接口地址，或稍后再试。"
                    },
                    actionTitle = "重新整理",
                    onAction = onRetry,
                )
            }
        }
    }
}

private data class MergedItem(
    val item: CatalogItem,
    val source: CatalogSource,
    val sourceCount: Int,
    val latest: Long?,
)

private fun titleKey(title: String): String = M3UPlainKey.of(title)

private object M3UPlainKey {
    fun of(title: String): String = title.lowercase()
        .replace(Regex("[\\s·:：\\-—_（）()\\[\\]【】]"), "")
}

@Composable
private fun CinemaHero(items: List<MergedItem>, onOpen: (MergedItem) -> Unit) {
    val tokens = Luma.tokens
    if (items.isEmpty()) return
    val pager = rememberPagerState { items.size }
    val current = items.getOrNull(pager.currentPage) ?: items.first()
    Column {
        HorizontalPager(
            state = pager,
            pageSpacing = 0.dp,
            modifier = Modifier.fillMaxWidth(),
        ) { page ->
            val entry = items[page]
            Box(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = LumaSpace.page)
                    .height(196.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(tokens.surface2)
                    .clickable { onOpen(entry) },
            ) {
                LumaImage(entry.item.coverURL, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                Box(
                    Modifier
                        .fillMaxSize()
                        .background(
                            Brush.horizontalGradient(
                                listOf(Color(0xE60A0B0D), Color(0x400A0B0D), Color.Transparent),
                            ),
                        ),
                )
                Box(
                    Modifier
                        .fillMaxSize()
                        .background(
                            Brush.verticalGradient(
                                listOf(Color.Transparent, Color(0xB30A0B0D)),
                            ),
                        ),
                )
                Column(
                    Modifier
                        .align(Alignment.BottomStart)
                        .padding(14.dp),
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            "${entry.sourceCount} 源可播",
                            fontSize = 9.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = Color.White,
                            modifier = Modifier
                                .clip(RoundedCornerShape(5.dp))
                                .background(Color(0x4DFFFFFF))
                                .padding(horizontal = 6.dp, vertical = 2.dp),
                        )
                        Spacer(Modifier.width(6.dp))
                        Text(
                            "源合并",
                            fontSize = 9.5.sp,
                            color = Color.White.copy(alpha = 0.8f),
                            modifier = Modifier
                                .clip(RoundedCornerShape(5.dp))
                                .background(Color(0x33000000))
                                .padding(horizontal = 6.dp, vertical = 2.dp),
                        )
                    }
                    Text(
                        entry.item.title,
                        fontSize = 23.sp,
                        fontWeight = FontWeight.Bold,
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 6.dp),
                    )
                    Text(
                        entry.item.remark.ifBlank { entry.source.name },
                        fontSize = 10.5.sp,
                        color = Color.White.copy(alpha = 0.7f),
                    )
                    Row(Modifier.padding(top = 10.dp)) {
                        Row(
                            Modifier
                                .clip(CircleShape)
                                .background(Color.White)
                                .clickable { onOpen(entry) }
                                .padding(horizontal = 14.dp, vertical = 7.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(Icons.Filled.PlayArrow, null, tint = Color(0xFF0A0B0D),
                                modifier = Modifier.size(13.dp))
                            Spacer(Modifier.width(3.dp))
                            Text("播放", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = Color(0xFF0A0B0D))
                        }
                        Spacer(Modifier.width(8.dp))
                        Text(
                            "详情",
                            fontSize = 12.sp,
                            color = Color.White,
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(Color(0x4DFFFFFF))
                                .clickable { onOpen(entry) }
                                .padding(horizontal = 14.dp, vertical = 7.dp),
                        )
                    }
                }
            }
        }
        if (items.size > 1) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(top = 8.dp),
                horizontalArrangement = Arrangement.Center,
            ) {
                repeat(items.size) { index ->
                    Box(
                        Modifier
                            .padding(horizontal = 3.dp)
                            .size(if (index == pager.currentPage) 6.dp else 4.dp)
                            .clip(CircleShape)
                            .background(
                                if (index == pager.currentPage) tokens.accent else tokens.text4.copy(alpha = 0.4f),
                            ),
                    )
                }
            }
        }
    }
}

@Composable
private fun ShortcutRow(
    onHot: () -> Unit,
    onBrowse: (String, CatalogSource, CatalogCategory?) -> Unit,
    rails: List<CinemaRail>,
) {
    val tokens = Luma.tokens
    val source = rails.firstOrNull { it.items.isNotEmpty() }?.source ?: return
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Shortcut("排行榜", Icons.Outlined.BarChart, Color(0xFFE9B75F), Modifier.weight(1f)) { onHot() }
        Shortcut("全部电影", Icons.Outlined.Movie, Color(0xFF6FA8F5), Modifier.weight(1f)) {
            onBrowse("全部电影", source, null)
        }
        Shortcut("今日上新", Icons.Outlined.NewReleases, Color(0xFFE79A78), Modifier.weight(1f)) {
            onBrowse("今日上新", source, null)
        }
        Shortcut("高分口碑", Icons.Outlined.LocalFireDepartment, Color(0xFF7CC98B), Modifier.weight(1f)) {
            onBrowse("高分口碑", source, null)
        }
    }
}

@Composable
private fun Shortcut(label: String, icon: androidx.compose.ui.graphics.vector.ImageVector, tint: Color, modifier: Modifier, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Column(
        modifier
            .clip(RoundedCornerShape(12.dp))
            .background(tokens.surface2)
            .clickable { onClick() }
            .padding(vertical = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier
                .size(30.dp)
                .clip(RoundedCornerShape(9.dp))
                .background(tint.copy(alpha = 0.18f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, null, tint = tint, modifier = Modifier.size(16.dp))
        }
        Spacer(Modifier.height(5.dp))
        Text(label, fontSize = 10.sp, color = tokens.text2)
    }
}

@Composable
private fun CuratedCard(items: List<MergedItem>, hot: List<MergedItem>, onOpen: (MergedItem) -> Unit) {
    val tokens = Luma.tokens
    if (items.isEmpty()) return
    Column(
        Modifier
            .padding(horizontal = LumaSpace.page, vertical = 6.dp)
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(tokens.surface2)
            .padding(14.dp),
    ) {
        Text("CURATED · 本周", fontSize = 9.sp, fontWeight = FontWeight.Bold, color = tokens.text3)
        Text(
            "本周 ${items.size} 部更新，先看这 3 部",
            fontSize = 16.sp,
            fontWeight = FontWeight.Bold,
            color = tokens.text,
            modifier = Modifier.padding(top = 5.dp),
        )
        Text(
            "按「几个源同时推荐 + 站点评分」挑，不做人工打分。",
            fontSize = 10.5.sp,
            color = tokens.text3,
            modifier = Modifier.padding(top = 3.dp),
        )
        Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            hot.take(3).forEach { entry ->
                Column(Modifier.weight(1f).clickable { onOpen(entry) }) {
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .aspectRatio(2f / 3f)
                            .clip(RoundedCornerShape(7.dp))
                            .background(tokens.surface3),
                    ) {
                        LumaImage(entry.item.coverURL, Modifier.fillMaxSize())
                    }
                    Text(
                        entry.item.title,
                        fontSize = 10.sp,
                        color = tokens.text2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun HotPoster(rank: Int, entry: MergedItem, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Column(Modifier.width(104.dp).clickable { onClick() }) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(2f / 3f)
                .clip(RoundedCornerShape(9.dp))
                .background(tokens.surface2),
        ) {
            LumaImage(entry.item.coverURL, Modifier.fillMaxSize())
            Text(
                rank.toString(),
                fontSize = 11.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                modifier = Modifier
                    .padding(5.dp)
                    .clip(RoundedCornerShape(4.dp))
                    .background(Color(0x99000000))
                    .padding(horizontal = 4.dp, vertical = 1.dp),
            )
        }
        Text(
            entry.item.title,
            fontSize = 11.sp,
            color = tokens.text2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 4.dp),
        )
        Text(
            entry.item.remark.ifBlank { entry.source.name },
            fontSize = 9.sp,
            color = tokens.text4,
            maxLines = 1,
        )
    }
}

@Composable
private fun RailSection(app: LumaApp, rail: CinemaRail, onOpen: (CatalogItem) -> Unit) {
    val tokens = Luma.tokens
    Column(Modifier.padding(top = 14.dp)) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = LumaSpace.page, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(rail.source.name, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = tokens.text)
            Text(" · ${rail.items.size} 部", fontSize = 10.sp, color = tokens.text4)
            Spacer(Modifier.weight(1f))
            if (rail.error != null) {
                Text(rail.error, fontSize = 10.sp, color = tokens.danger, maxLines = 1)
            }
        }
        if (rail.items.isEmpty()) {
            Text(
                rail.error ?: "还没有内容",
                fontSize = 11.sp,
                color = tokens.text4,
                modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 8.dp),
            )
        } else {
            LazyRow(
                contentPadding = PaddingValues(horizontal = LumaSpace.page),
                horizontalArrangement = Arrangement.spacedBy(9.dp),
            ) {
                items(rail.items.size) { index ->
                    val item = rail.items[index]
                    Column(Modifier.width(92.dp).clickable { onOpen(item) }) {
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .aspectRatio(2f / 3f)
                                .clip(RoundedCornerShape(8.dp))
                                .background(tokens.surface2),
                        ) {
                            LumaImage(item.coverURL, Modifier.fillMaxSize())
                        }
                        Text(
                            item.title,
                            fontSize = 10.5.sp,
                            color = tokens.text2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.padding(top = 4.dp),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun CinemaSearchResults(
    app: LumaApp,
    results: List<Pair<CatalogSource, CatalogItem>>,
    onOpen: (CatalogSource, CatalogItem) -> Unit,
) {
    val tokens = Luma.tokens
    if (results.isEmpty()) {
        PhoneEmptyState(Icons.Filled.Search, "没有搜索结果", "换个片名或演员名再试一次。")
        return
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 110.dp)) {
        items(results.size) { index ->
            val (source, item) = results[index]
            Row(
                Modifier
                    .fillMaxWidth()
                    .clickable { onOpen(source, item) }
                    .padding(horizontal = LumaSpace.page, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    Modifier
                        .size(width = 46.dp, height = 62.dp)
                        .clip(RoundedCornerShape(6.dp))
                        .background(tokens.surface2),
                ) {
                    LumaImage(item.coverURL, Modifier.fillMaxSize())
                }
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(item.title, fontSize = 13.5.sp, color = tokens.text, maxLines = 1,
                        overflow = TextOverflow.Ellipsis)
                    Text("${source.name} · ${item.remark}", fontSize = 10.5.sp, color = tokens.text3,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

// MARK: - 详情

@Composable
fun CatalogDetailPage(
    app: LumaApp,
    source: CatalogSource,
    item: CatalogItem,
    trailKind: String = "cinema",
    onBack: () -> Unit,
) {
    val tokens = Luma.tokens
    var detail by remember(item.id) { mutableStateOf<CatalogDetail?>(null) }
    var error by remember(item.id) { mutableStateOf<String?>(null) }
    var loading by remember(item.id) { mutableStateOf(true) }
    var expanded by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    BackHandler { onBack() }
    LaunchedEffect(item.id) {
        withContext(Dispatchers.IO) {
            val provider = CatalogProviders.provider(source.kind)
            if (provider == null) {
                error = "这个站点类型还没有适配"
            } else {
                runCatching { provider.detail(source, item.id) }
                    .onSuccess { detail = it }
                    .onFailure { error = it.message ?: "详情读取失败" }
            }
        }
        loading = false
    }

    Box(Modifier.fillMaxSize().background(tokens.bg)) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 110.dp)) {
            item {
                Box(Modifier.fillMaxWidth().height(300.dp)) {
                    LumaImage(item.coverURL, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                    Box(
                        Modifier.fillMaxSize().background(
                            Brush.verticalGradient(listOf(Color(0x330A0B0D), Color(0xB30A0B0D), tokens.bg)),
                        ),
                    )
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(top = 40.dp, start = LumaSpace.page, end = LumaSpace.page),
                    ) {
                        Box(
                            Modifier
                                .size(32.dp)
                                .clip(CircleShape)
                                .background(Color(0x66000000))
                                .clickable { onBack() },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("‹", fontSize = 19.sp, color = Color.White)
                        }
                    }
                    Column(Modifier.align(Alignment.BottomStart).padding(LumaSpace.page)) {
                        Text(item.title, fontSize = 24.sp, fontWeight = FontWeight.Bold, color = tokens.text,
                            maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(
                            listOfNotNull(item.remark.takeIf { it.isNotBlank() }, source.name).joinToString(" · "),
                            fontSize = 11.sp,
                            color = tokens.text3,
                            modifier = Modifier.padding(top = 4.dp),
                        )
                    }
                }
            }
            item {
                val episodes = detail?.episodes.orEmpty()
                if (episodes.isNotEmpty()) {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(horizontal = LumaSpace.page, vertical = 10.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box(
                            Modifier
                                .clip(CircleShape)
                                .background(tokens.accent)
                                .clickable {
                                    val first = episodes.firstOrNull() ?: return@clickable
                                    val provider = CatalogProviders.provider(source.kind) as? MaccmsProvider
                                        ?: return@clickable
                                    scope.launch {
                                    val stream = provider.stream(source, first)
                                    app.play(
                                        PlayRequest(
                                            title = item.title,
                                            subtitle = first.title,
                                            url = stream.url,
                                            headers = stream.headers,
                                            isHLS = stream.isHLS,
                                            episodes = episodes.map { PlayEpisode(it.title, it.url) },
                                            startIndex = 0,
                                            info = PlayInfo(
                                                title = item.title,
                                                coverURL = item.coverURL,
                                                synopsis = detail?.synopsis?.takeIf { it.isNotBlank() },
                                                facts = detail?.facts?.map { it.label to it.value }.orEmpty(),
                                            ),
                                            progressKey = "catalog:${source.id}:${item.id}",
                                            sourceID = source.id,
                                            sourceName = source.name,
                                            kind = trailKind,
                                            coverURL = item.coverURL,
                                        ),
                                    )
                                    }
                                }
                                .padding(horizontal = 18.dp, vertical = 9.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Filled.PlayArrow, null, tint = Color.White, modifier = Modifier.size(14.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("播放", fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                        }
                        if (detail?.facts?.isNotEmpty() == true) {
                            Text(
                                detail!!.facts.take(2).joinToString(" · ") { "${it.label} ${it.value}" },
                                fontSize = 10.5.sp,
                                color = tokens.text3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.align(Alignment.CenterVertically),
                            )
                        }
                    }
                }
                if (loading) {
                    Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
                        androidx.compose.material3.CircularProgressIndicator(
                            color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(22.dp),
                        )
                    }
                }
                error?.let {
                    Text(it, fontSize = 12.sp, color = tokens.danger,
                        modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 10.dp))
                }
                detail?.synopsis?.takeIf { it.isNotBlank() }?.let { synopsis ->
                    Text(
                        synopsis,
                        fontSize = 12.5.sp,
                        color = tokens.text2,
                        maxLines = if (expanded) Int.MAX_VALUE else 4,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier
                            .padding(horizontal = LumaSpace.page, vertical = 6.dp)
                            .clickable { expanded = !expanded },
                    )
                }
                detail?.facts?.takeIf { it.isNotEmpty() }?.let { facts ->
                    Column(Modifier.padding(horizontal = LumaSpace.page, vertical = 8.dp)) {
                        facts.chunked(2).forEach { row ->
                            Row(Modifier.fillMaxWidth().padding(vertical = 3.dp)) {
                                row.forEach { fact ->
                                    Column(Modifier.weight(1f)) {
                                        Text(fact.label, fontSize = 9.5.sp, color = tokens.text4)
                                        Text(fact.value, fontSize = 11.5.sp, color = tokens.text2, maxLines = 2,
                                            overflow = TextOverflow.Ellipsis)
                                    }
                                }
                                if (row.size == 1) Spacer(Modifier.weight(1f))
                            }
                        }
                    }
                }
            }
            item {
                val episodes = detail?.episodes.orEmpty()
                if (episodes.isEmpty()) return@item
                Text("选集 · ${episodes.size}", fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                    color = tokens.text,
                    modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 8.dp))
                Column(Modifier.padding(horizontal = LumaSpace.page)) {
                    episodes.chunked(5).forEach { row ->
                        Row(Modifier.fillMaxWidth().padding(vertical = 3.dp),
                            horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            row.forEach { episode ->
                                Box(
                                    Modifier
                                        .weight(1f)
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(tokens.surface2)
                                        .clickable {
                                            val provider = CatalogProviders.provider(source.kind) as? MaccmsProvider
                                                ?: return@clickable
                                            scope.launch {
                                            val stream = provider.stream(source, episode)
                                            app.play(
                                                PlayRequest(
                                                    title = item.title,
                                                    subtitle = episode.title,
                                                    url = stream.url,
                                                    headers = stream.headers,
                                                    isHLS = stream.isHLS,
                                                    episodes = episodes.map { PlayEpisode(it.title, it.url) },
                                                    startIndex = episodes.indexOf(episode).coerceAtLeast(0),
                                                    info = PlayInfo(
                                                        title = item.title,
                                                        coverURL = item.coverURL,
                                                        synopsis = detail?.synopsis?.takeIf { it.isNotBlank() },
                                                        facts = detail?.facts?.map { it.label to it.value }.orEmpty(),
                                                    ),
                                                    progressKey = "catalog:${source.id}:${item.id}",
                                                    sourceID = source.id,
                                                    sourceName = source.name,
                                                    kind = trailKind,
                                                    coverURL = item.coverURL,
                                                ),
                                            )
                                            }
                                        }
                                        .padding(vertical = 9.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        episode.name ?: "${episode.index}",
                                        fontSize = 11.sp,
                                        color = tokens.text2,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            repeat(5 - row.size) { Spacer(Modifier.weight(1f)) }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 浏览 / 榜单

@Composable
private fun CinemaBrowsePage(
    app: LumaApp,
    route: CinemaRoute.Browse,
    onOpen: (CatalogSource, CatalogItem) -> Unit,
    onBack: () -> Unit,
) {
    val tokens = Luma.tokens
    var list by remember(route.title, route.source.id) { mutableStateOf<List<CatalogItem>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var page by remember { mutableIntStateOf(1) }
    var hasMore by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    suspend fun load(next: Int) {
        withContext(Dispatchers.IO) {
            val provider = CatalogProviders.provider(route.source.kind)
            if (provider == null) {
                error = "这个站点类型还没有适配"
                return@withContext
            }
            runCatching {
                if (route.category != null) provider.category(route.source, route.category, next)
                else provider.home(route.source, next)
            }.onSuccess {
                list = if (next == 1) it.items else list + it.items
                page = next
                hasMore = it.hasMore
            }.onFailure { error = it.message ?: "读取失败" }
        }
        loading = false
    }

    LaunchedEffect(route) { load(1) }
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader(route.title, onBack)
        if (loading && list.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                androidx.compose.material3.CircularProgressIndicator(
                    color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(24.dp),
                )
            }
            return
        }
        LazyVerticalGrid(
            columns = GridCells.Fixed(3),
            contentPadding = PaddingValues(start = 10.dp, end = 10.dp, top = 4.dp, bottom = 110.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            items(list.size) { index ->
                val item = list[index]
                Column(Modifier.clickable { onOpen(route.source, item) }) {
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .aspectRatio(2f / 3f)
                            .clip(RoundedCornerShape(8.dp))
                            .background(tokens.surface2),
                    ) {
                        LumaImage(item.coverURL, Modifier.fillMaxSize())
                    }
                    Text(item.title, fontSize = 11.sp, color = tokens.text2, maxLines = 1,
                        overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp))
                }
            }
            if (hasMore) {
                item {
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .padding(vertical = 14.dp)
                            .clickable { loading = true; app.scope.launch { load(page + 1) } },
                        contentAlignment = Alignment.Center,
                    ) {
                        Text("加载更多", fontSize = 12.sp, color = tokens.accent)
                    }
                }
            }
        }
        error?.let {
            Text(it, fontSize = 11.sp, color = tokens.danger,
                modifier = Modifier.padding(horizontal = LumaSpace.page))
        }
    }
}

@Composable
private fun CinemaHotPage(
    app: LumaApp,
    entries: List<Pair<CatalogSource, CatalogItem>>,
    onBack: () -> Unit,
    onOpen: (CatalogSource, CatalogItem) -> Unit,
) {
    val tokens = Luma.tokens
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("完整榜单", onBack)
        LazyVerticalGrid(
            columns = GridCells.Fixed(3),
            contentPadding = PaddingValues(start = 10.dp, end = 10.dp, bottom = 110.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
        items(entries.size) { index ->
            val (source, item) = entries[index]
            Column(Modifier.clickable { onOpen(source, item) }) {
                Box(
                    Modifier
                        .fillMaxWidth()
                        .aspectRatio(2f / 3f)
                        .clip(RoundedCornerShape(8.dp))
                        .background(tokens.surface2),
                ) {
                    LumaImage(item.coverURL, Modifier.fillMaxSize())
                    Text(
                        "${index + 1}",
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Bold,
                        color = Color.White,
                        modifier = Modifier
                            .padding(5.dp)
                            .clip(RoundedCornerShape(4.dp))
                            .background(Color(0x99000000))
                            .padding(horizontal = 4.dp, vertical = 1.dp),
                    )
                }
                Text(item.title, fontSize = 11.sp, color = tokens.text2, maxLines = 1,
                    overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp))
            }
        }
        }
    }
}