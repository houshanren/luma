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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.LocalOffer
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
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
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogProviders
import ai.luma.android.core.CatalogSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

private enum class ResourceSegment(val label: String) { All("综合"), Video("视频"), Gallery("图集") }

private data class ResourceEntry(
    val source: CatalogSource,
    val item: CatalogItem,
)

@Composable
fun ResourceScreen(app: LumaApp) {
    val tokens = Luma.tokens
    var segment by remember { mutableStateOf(ResourceSegment.All) }
    var query by remember { mutableStateOf("") }
    var entries by remember { mutableStateOf<List<ResourceEntry>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var opening by remember { mutableStateOf<ResourceEntry?>(null) }
    var searching by remember { mutableStateOf(false) }
    var results by remember { mutableStateOf<List<ResourceEntry>>(emptyList()) }
    var managing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    val sources = remember(app.sources, app.localSources) {
        app.catalogSources.filter { it.isEnabled }.map { CatalogSource.fromHost(it) }
    }
    val sourcesKey = sources.joinToString("|") { it.id }

    suspend fun reload() {
        loading = true
        error = null
        entries = withContext(Dispatchers.IO) {
            coroutineScope {
                sources.map { source ->
                    async {
                        val provider = CatalogProviders.provider(source.kind) ?: return@async emptyList()
                        runCatching { provider.home(source, 1).items }
                            .getOrElse {
                                error = "${source.name}：${it.message ?: "读取失败"}"
                                emptyList()
                            }
                            .map { ResourceEntry(source, it) }
                    }
                }.awaitAll().flatten()
            }
        }
        loading = false
    }

    LaunchedEffect(sourcesKey) {
        entries = emptyList()
        if (sources.isNotEmpty()) reload()
    }

    BackHandler(enabled = opening != null) { opening = null }
    BackHandler(enabled = managing) { managing = false }

    if (managing) {
        Box(Modifier.fillMaxSize().background(tokens.bg)) {
            SourceManagePage(app, SourceKind.Catalog) { managing = false }
        }
        return
    }

    Box(Modifier.fillMaxSize().background(tokens.bg)) {
        Column(Modifier.fillMaxSize()) {
            // 顶部：标题 + 搜索 + 两个动作
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = LumaSpace.page)
                    .padding(top = 8.dp, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("资源", fontSize = 26.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                Spacer(Modifier.width(10.dp))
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
                        if (query.isEmpty()) {
                            Text("标题 / 分类 / 站点", fontSize = 12.sp, color = tokens.text4)
                        }
                        BasicTextField(
                            value = query,
                            onValueChange = { query = it },
                            singleLine = true,
                            textStyle = TextStyle(fontSize = 12.sp, color = tokens.text),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (query.isNotEmpty()) {
                        Icon(Icons.Outlined.Close, "清空", tint = tokens.text4,
                            modifier = Modifier.size(14.dp).clickable { query = ""; searching = false })
                    }
                }
                Spacer(Modifier.width(8.dp))
                Box(
                    Modifier
                        .size(28.dp)
                        .clip(CircleShape)
                        .background(tokens.surface2)
                        .clickable {
                            if (query.isBlank()) {
                                app.showToast("输入关键词后按回车搜索")
                            } else {
                                searching = true
                                scope.launch {
                                    results = withContext(Dispatchers.IO) {
                                        coroutineScope {
                                            sources.map { source ->
                                                async {
                                                    val provider = CatalogProviders.provider(source.kind)
                                                        ?: return@async emptyList()
                                                    runCatching { provider.search(source, query, 1).items }
                                                        .getOrDefault(emptyList())
                                                        .map { ResourceEntry(source, it) }
                                                }
                                            }.awaitAll().flatten()
                                        }
                                    }
                                }
                            }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Outlined.LocalOffer, "搜索", tint = tokens.text2, modifier = Modifier.size(14.dp))
                }
                Spacer(Modifier.width(8.dp))
                Box(
                    Modifier
                        .size(28.dp)
                        .clip(CircleShape)
                        .background(tokens.surface2)
                        .clickable { scope.launch { reload() } },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Outlined.Refresh, "重新整理", tint = tokens.text2, modifier = Modifier.size(14.dp))
                }
            }

            Row(Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page)) {
                val videoCount = entries.count { it.source.kind == "maccms" }
                LumaSegmented(
                    items = listOf(ResourceSegment.All, ResourceSegment.Video, ResourceSegment.Gallery),
                    label = {
                        when (it) {
                            ResourceSegment.All -> "综合"
                            ResourceSegment.Video -> "视频 $videoCount"
                            ResourceSegment.Gallery -> "图集 ${entries.size - videoCount}"
                        }
                    },
                    selection = segment,
                    onSelect = { segment = it },
                    compact = true,
                    modifier = Modifier.weight(1f),
                )
            }

            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = LumaSpace.page, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Chip("站点")
                Spacer(Modifier.width(6.dp))
                Chip("筛选")
                Spacer(Modifier.weight(1f))
                Text(
                    if (error != null) error!! else "本周新增 ${entries.size} 条 · ${sources.size} 个站点",
                    fontSize = 11.sp,
                    color = if (error != null) tokens.danger else tokens.text3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(Modifier.width(6.dp))
                Text("全部 ›", fontSize = 11.sp, color = tokens.accent)
            }

            when {
                searching -> {
                    if (results.isEmpty()) {
                        PhoneEmptyState(Icons.Filled.Search, "没有搜索结果", "换个关键词，或在 Mac 上添加更多站点。")
                    } else {
                        LazyVerticalGrid(
                            columns = GridCells.Fixed(3),
                            contentPadding = PaddingValues(start = 10.dp, end = 10.dp, bottom = 110.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            items(results.size) { index ->
                                val entry = results[index]
                                ResourceCard(entry) { opening = entry }
                            }
                        }
                    }
                }
                sources.isEmpty() -> PhoneEmptyState(
                    icon = Icons.Outlined.GridView,
                    title = "还没有资源站",
                    message = "在 Mac 的「资源」里添加站点，主机在线时手机自动同步；也可以先在本机加一条。",
                    actionTitle = "添加站点",
                    onAction = { managing = true },
                )
                loading && entries.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    androidx.compose.material3.CircularProgressIndicator(
                        color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(24.dp),
                    )
                }
                entries.isEmpty() -> EmptyResourceCard {
                    scope.launch { reload() }
                }
                else -> ResourceFlow(entries) { opening = it }
            }
        }

        opening?.let { entry ->
            CatalogDetailPage(app, entry.source, entry.item, trailKind = "resource") { opening = null }
        }
    }
}

@Composable
private fun Chip(text: String) {
    val tokens = Luma.tokens
    Text(
        text,
        fontSize = 11.sp,
        color = tokens.text2,
        modifier = Modifier
            .clip(CircleShape)
            .background(tokens.surface2)
            .padding(horizontal = 10.dp, vertical = 4.dp),
    )
}

@Composable
private fun EmptyResourceCard(onRetry: () -> Unit) {
    val tokens = Luma.tokens
    Column(
        Modifier
            .padding(LumaSpace.page)
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(tokens.surface)
            .padding(vertical = 34.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Box(
            Modifier
                .size(58.dp)
                .clip(CircleShape)
                .background(tokens.accentSoft),
            contentAlignment = Alignment.Center,
        ) {
            LumaMark(size = 34)
        }
        Text("暂时没有新内容", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = tokens.text,
            modifier = Modifier.padding(top = 12.dp))
        Text("站点没有回应，或这一批都是空页。", fontSize = 11.sp, color = tokens.text3,
            modifier = Modifier.padding(top = 5.dp))
        Text(
            "重新整理",
            fontSize = 12.5.sp,
            fontWeight = FontWeight.SemiBold,
            color = Color.White,
            modifier = Modifier
                .padding(top = 14.dp)
                .clip(CircleShape)
                .background(tokens.accent)
                .clickable { onRetry() }
                .padding(horizontal = 18.dp, vertical = 8.dp),
        )
    }
}

@Composable
private fun ResourceFlow(entries: List<ResourceEntry>, onOpen: (ResourceEntry) -> Unit) {
    val tokens = Luma.tokens
    val today = LocalDate.now()
    val fresh = entries.filter {
        val date = it.item.publishedAtMs?.let { ms ->
            Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault()).toLocalDate()
        }
        date == today
    }
    LazyColumn(
        contentPadding = PaddingValues(bottom = 110.dp),
        verticalArrangement = Arrangement.spacedBy(1.dp),
    ) {
        if (fresh.isNotEmpty()) {
            item {
                Text(
                    "今天上新 · ${fresh.size} 条",
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = tokens.text,
                    modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 8.dp),
                )
            }
            items(fresh.size) { index ->
                ResourceRow(fresh[index]) { onOpen(fresh[index]) }
            }
        }
        item {
            Text(
                "全部更新",
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = tokens.text,
                modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 8.dp),
            )
        }
        items(entries.size) { index ->
            ResourceRow(entries[index]) { onOpen(entries[index]) }
        }
    }
}

@Composable
private fun ResourceRow(entry: ResourceEntry, onClick: () -> Unit) {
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
                .size(width = 74.dp, height = 50.dp)
                .clip(RoundedCornerShape(7.dp))
                .background(tokens.surface2),
        ) {
            LumaImage(entry.item.coverURL, Modifier.fillMaxSize())
        }
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(entry.item.title, fontSize = 13.5.sp, color = tokens.text,
                maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(
                listOfNotNull(
                    entry.source.name.takeIf { it.isNotBlank() },
                    entry.item.remark.takeIf { it.isNotBlank() },
                ).joinToString(" · "),
                fontSize = 10.5.sp,
                color = tokens.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 3.dp),
            )
        }
        Text(
            entry.item.publishedAtMs?.let { ms ->
                Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault())
                    .format(java.time.format.DateTimeFormatter.ofPattern("M/d"))
            } ?: "",
            fontSize = 10.sp,
            color = tokens.text4,
        )
    }
}

@Composable
private fun ResourceCard(entry: ResourceEntry, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Column(Modifier.clickable { onClick() }) {
        Box(
            Modifier
                .fillMaxWidth()
                .height(120.dp)
                .clip(RoundedCornerShape(8.dp))
                .background(tokens.surface2),
        ) {
            LumaImage(entry.item.coverURL, Modifier.fillMaxSize())
        }
        Text(entry.item.title, fontSize = 11.sp, color = tokens.text2, maxLines = 1,
            overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 4.dp))
        Text(entry.source.name, fontSize = 9.sp, color = tokens.text4, maxLines = 1)
    }
}