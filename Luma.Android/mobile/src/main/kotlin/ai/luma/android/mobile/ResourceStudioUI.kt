package ai.luma.android.mobile

import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.CatalogSource

/// 资源页统一胶囊：选中反色，未选中浅底 + 发丝描边。
@Composable
internal fun ResourceStudioChip(
    text: String,
    selected: Boolean = false,
    tint: Color? = null,
    onClick: () -> Unit,
) {
    val tokens = Luma.tokens
    Text(
        text,
        fontSize = 11.5.sp,
        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
        color = if (selected) tokens.bg else (tint ?: tokens.text2),
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier
            .clip(CircleShape)
            .background(if (selected) tokens.text else tokens.surface2)
            .border(0.5.dp, if (selected) Color.Transparent else tokens.line, CircleShape)
            .clickable { onClick() }
            .padding(horizontal = 10.dp, vertical = 6.dp),
    )
}

@Composable
internal fun ResourceSectionHeader(
    title: String,
    detail: String? = null,
    trailing: String? = null,
    onTrailing: (() -> Unit)? = null,
) {
    val tokens = Luma.tokens
    Row(
        Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, fontSize = 14.sp, fontWeight = FontWeight.Bold, color = tokens.text)
        if (detail != null) {
            Spacer(Modifier.width(6.dp))
            Text(detail, fontSize = 10.sp, color = tokens.text4, maxLines = 1)
        }
        Spacer(Modifier.weight(1f))
        if (trailing != null && onTrailing != null) {
            Text(
                trailing,
                fontSize = 11.sp,
                fontWeight = FontWeight.Medium,
                color = MobileBrand.accentOnLight,
                modifier = Modifier.clip(CircleShape).clickable { onTrailing() }.padding(horizontal = 6.dp, vertical = 3.dp),
            )
        }
    }
}

@Composable
internal fun ResourceSiteShapeBadge(shape: ResourceSiteShape) {
    val color = when (shape) {
        ResourceSiteShape.Empty -> Luma.tokens.text4
        ResourceSiteShape.Flat -> Luma.tokens.text3
        ResourceSiteShape.Directory -> MobileBrand.accentOnLight
        ResourceSiteShape.Index -> MobileBrand.amber
        ResourceSiteShape.TagWall -> MobileBrand.ok
        ResourceSiteShape.HotSearch -> Color(0xFF9E5C8A)
    }
    Text(
        shape.label,
        fontSize = 8.sp,
        fontWeight = FontWeight.SemiBold,
        color = color,
        modifier = Modifier
            .clip(RoundedCornerShape(3.dp))
            .background(color.copy(alpha = 0.1f))
            .padding(horizontal = 4.dp, vertical = 1.dp),
    )
}

/// 海报卡：封面 + 状态 / 评分角标，标题与来源另起。
@Composable
internal fun ResourcePosterCard(
    entry: ResourceEntry,
    modifier: Modifier = Modifier,
    showsTitle: Boolean = true,
    titleSize: Int = 11,
) {
    val tokens = Luma.tokens
    Column(modifier) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(entry.source.posterRatio.toFloat())
                .clip(RoundedCornerShape(10.dp))
                .background(tokens.surface2),
        ) {
            Icon(Icons.Outlined.Movie, null, tint = Color.White.copy(alpha = 0.22f), modifier = Modifier.align(Alignment.Center).size(22.dp))
            LumaImage(
                entry.item.coverURL,
                Modifier.fillMaxSize(),
                headers = entry.source.headers,
                contentScale = ContentScale.Crop,
            )
            val status = cinemaStatus(entry.item)
            val rating = cinemaRatingText(entry.item.remark)
            if (rating != null) {
                Row(
                    Modifier
                        .align(Alignment.TopEnd)
                        .padding(5.dp)
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.5f))
                        .padding(horizontal = 4.dp, vertical = 1.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(Icons.Filled.Star, null, tint = Color(0xFFFFD15C), modifier = Modifier.size(7.dp))
                    Spacer(Modifier.width(2.dp))
                    Text(rating, fontSize = 8.5.sp, fontWeight = FontWeight.Bold, color = Color(0xFFFFD15C))
                }
            }
            if (status != null) {
                Text(
                    status,
                    fontSize = 8.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (status == "上新") Color.Black.copy(alpha = 0.85f) else Color.White,
                    maxLines = 1,
                    modifier = Modifier
                        .align(Alignment.BottomStart)
                        .padding(5.dp)
                        .clip(CircleShape)
                        .background(
                            if (status == "上新") Brush.horizontalGradient(listOf(MobileBrand.gold, MobileBrand.amber))
                            else Brush.horizontalGradient(listOf(Color.Black.copy(alpha = 0.55f), Color.Black.copy(alpha = 0.55f))),
                        )
                        .padding(horizontal = 5.dp, vertical = 2.dp),
                )
            }
        }
        if (showsTitle) {
            Text(
                entry.item.title,
                fontSize = titleSize.sp,
                fontWeight = FontWeight.Medium,
                color = tokens.text,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 5.dp),
            )
            Text(
                entry.source.name,
                fontSize = 9.5.sp,
                color = tokens.text4,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 1.dp),
            )
        }
    }
}

/// 两列或多列网格：整块塞进 LazyColumn 时用行拼，避免嵌套滚动。
@Composable
internal fun ResourcePosterRows(
    entries: List<ResourceEntry>,
    columns: Int = 2,
    onOpen: (ResourceEntry) -> Unit,
) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        entries.chunked(columns).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                row.forEach { entry ->
                    ResourcePosterCard(
                        entry = entry,
                        modifier = Modifier.weight(1f).clickable { onOpen(entry) },
                    )
                }
                repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

/// 横向海报轨：标题 + 一排海报，末尾可带「全部」。
@Composable
internal fun ResourcePosterRail(
    title: String,
    detail: String? = null,
    entries: List<ResourceEntry>,
    onOpen: (ResourceEntry) -> Unit,
    onMore: (() -> Unit)? = null,
) {
    if (entries.isEmpty()) return
    Column(Modifier.fillMaxWidth().padding(bottom = 4.dp)) {
        ResourceSectionHeader(title, detail, trailing = if (onMore != null) "全部 ›" else null, onTrailing = onMore)
        LazyRow(
            Modifier.padding(top = 8.dp),
            contentPadding = PaddingValues(horizontal = LumaSpace.page),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            items(entries.size) { index ->
                val entry = entries[index]
                ResourcePosterCard(
                    entry = entry,
                    modifier = Modifier.width(112.dp).clickable { onOpen(entry) },
                    titleSize = 10,
                )
            }
        }
    }
}

/// 资源首页：在线影院式首屏。
@Composable
internal fun ResourceHomeContent(
    feed: List<ResourceEntry>,
    loading: Boolean,
    kind: ResourceKindFilter,
    taxonomyItems: List<ResourceTaxonomyItem>,
    sourcesCount: Int,
    paging: Boolean,
    hasMore: Boolean,
    onOpen: (ResourceEntry) -> Unit,
    onExplore: (String) -> Unit,
    onOpenGallery: () -> Unit,
    onOpenRecommend: () -> Unit,
    onSeeLatest: () -> Unit,
    onRetry: () -> Unit,
    onLoadMore: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (loading && feed.isEmpty()) {
        LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 116.dp)) {
            item { CinemaCenteredLoading("正在汇总各站…") }
            item { CinemaPosterSkeletonGrid(rows = 2, columns = 2) }
        }
        return
    }
    if (feed.isEmpty()) {
        PhoneEmptyState(
            icon = Icons.Outlined.Movie,
            title = "暂时没有新内容",
            message = "站点没有回应，或这一批都是空页。",
            actionTitle = "重新整理",
            onAction = onRetry,
        )
        return
    }
    val hero = feed.first()
    val rest = feed.drop(1)
    val gallery = rest.filter { it.isGallery }.take(10)
    val video = rest.filterNot { it.isGallery }.take(10)
    val shown = mutableSetOf(hero.id)
    gallery.forEach { shown += it.id }
    video.forEach { shown += it.id }
    val grid = feed.filterNot { it.id in shown }

    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(top = 6.dp, bottom = 116.dp)) {
        item(key = "hero") { ResourceHomeHero(hero, onOpen) }
        if (gallery.isNotEmpty()) {
            item(key = "gallery") {
                ResourcePosterRail("图集精选", "${gallery.size} 条", gallery, onOpen) { onOpenGallery() }
            }
        }
        if (video.isNotEmpty()) {
            item(key = "video") {
                ResourcePosterRail("影视热播", "${video.size} 条", video, onOpen) { onOpenRecommend() }
            }
        }
        if (taxonomyItems.isNotEmpty()) {
            item(key = "taxonomy") {
                Column(Modifier.padding(top = 8.dp)) {
                    ResourceSectionHeader("分类速览", "${taxonomyItems.size} 个词 · 来自各站分类")
                    LazyRow(
                        Modifier.padding(top = 8.dp),
                        contentPadding = PaddingValues(horizontal = LumaSpace.page),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        items(taxonomyItems.size) { index ->
                            val item = taxonomyItems[index]
                            ResourceStudioChip("${item.title} ${item.siteCount}") { onExplore(item.title) }
                        }
                    }
                }
            }
        }
        if (grid.isNotEmpty()) {
            item(key = "grid-header") {
                Column(Modifier.padding(top = 14.dp, bottom = 9.dp)) {
                    ResourceSectionHeader("更多更新", "${feed.size} 条 · $sourcesCount 个站点", "全部 ›", onSeeLatest)
                }
            }
            item(key = "grid") { ResourcePosterRows(grid, 2, onOpen) }
        }
        item(key = "footer") {
            ResourcePagingFooter(paging, hasMore, "各站第一页都在这了", onLoadMore)
        }
    }
}

@Composable
private fun ResourceHomeHero(entry: ResourceEntry, onOpen: (ResourceEntry) -> Unit) {
    Box(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page)
            .height(196.dp)
            .clip(RoundedCornerShape(16.dp))
            .border(0.5.dp, Color.White.copy(alpha = 0.10f), RoundedCornerShape(16.dp))
            .clickable { onOpen(entry) },
    ) {
        LumaImage(
            entry.item.coverURL,
            Modifier.fillMaxSize(),
            headers = entry.source.headers,
            contentScale = ContentScale.Crop,
        )
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        0f to Color.Transparent,
                        0.45f to Color.Black.copy(alpha = 0.12f),
                        1f to Color.Black.copy(alpha = 0.80f),
                    ),
                ),
        )
        Column(Modifier.align(Alignment.BottomStart).padding(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    entry.source.name,
                    fontSize = 9.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.42f))
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
                Spacer(Modifier.width(6.dp))
                Text(
                    if (entry.isGallery) "图集" else "影视",
                    fontSize = 9.sp,
                    color = Color.White.copy(alpha = 0.9f),
                )
                resourceFreshText(entry.item)?.let {
                    Spacer(Modifier.width(6.dp))
                    Text(it, fontSize = 9.sp, color = Color.White.copy(alpha = 0.72f))
                }
            }
            Text(
                entry.item.title,
                fontSize = 20.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 6.dp),
            )
            entry.item.remark.takeIf { it.isNotBlank() }?.let {
                Text(
                    it,
                    fontSize = 10.sp,
                    color = Color.White.copy(alpha = 0.82f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 2.dp),
                )
            }
        }
    }
}

private fun resourceFreshText(item: ai.luma.android.core.CatalogItem): String? {
    val date = item.publishedAtMs ?: return null
    val hours = (System.currentTimeMillis() - date) / 3_600_000.0
    return when {
        hours < 1 -> "刚刚"
        hours < 24 -> "${hours.toInt()} 小时前"
        hours / 24 <= 7 -> "${(hours / 24).toInt()} 天前"
        else -> null
    }
}

/// 续页脚：加载中显示转圈，到底给一句说明。
@Composable
internal fun ResourcePagingFooter(
    loading: Boolean,
    hasMore: Boolean,
    doneText: String,
    onLoadMore: () -> Unit,
) {
    val tokens = Luma.tokens
    Box(
        Modifier
            .fillMaxWidth()
            .padding(top = 14.dp, bottom = 6.dp)
            .clickable(enabled = hasMore && !loading) { onLoadMore() },
        contentAlignment = Alignment.Center,
    ) {
        when {
            loading -> androidx.compose.material3.CircularProgressIndicator(
                color = tokens.accent,
                strokeWidth = 2.dp,
                modifier = Modifier.size(18.dp),
            )
            hasMore -> Text("继续加载", fontSize = 11.sp, color = tokens.text3)
            else -> Text(doneText, fontSize = 10.5.sp, color = tokens.text4, textAlign = TextAlign.Center)
        }
    }
}

/// 推荐：一轨一个站点。
@Composable
internal fun ResourceRecommendContent(
    rails: List<CinemaRail>,
    loading: Boolean,
    kind: ResourceKindFilter,
    onOpen: (ResourceEntry) -> Unit,
    onOpenSource: (CatalogSource) -> Unit,
    onLoadMore: (CinemaRail) -> Unit,
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val shown = rails.mapNotNull { rail ->
        val items = if (kind == ResourceKindFilter.All) rail.items else rail.items.filter { item ->
            item.isGalleryItem() == (kind == ResourceKindFilter.Gallery)
        }
        if (items.isEmpty() && rail.error == null) null else rail.copy(items = items)
    }
    if (shown.isEmpty()) {
        if (loading) {
            CinemaPosterSkeletonGrid(rows = 3, columns = 2, modifier = modifier)
        } else {
            PhoneEmptyState(
                icon = Icons.Outlined.Movie,
                title = if (rails.isEmpty()) "站点暂时没有回应" else "这个范围没有内容",
                message = if (rails.isEmpty()) "稍后重新整理一次，或去「全部站点」检查连接。"
                else "各站这一批里没有${kind.label}，换成全部看看。",
                actionTitle = if (rails.isEmpty()) "重新整理" else null,
                onAction = if (rails.isEmpty()) onRetry else null,
            )
        }
        return
    }
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(top = 6.dp, bottom = 116.dp)) {
        items(shown.size) { index ->
            val rail = shown[index]
            ResourceRailSection(rail, loading, onOpen, onOpenSource) { onLoadMore(rail) }
        }
    }
}

@Composable
private fun ResourceRailSection(
    rail: CinemaRail,
    loading: Boolean,
    onOpen: (ResourceEntry) -> Unit,
    onOpenSource: (CatalogSource) -> Unit,
    onLoadMore: () -> Unit,
) {
    val tokens = Luma.tokens
    Column(Modifier.padding(bottom = 16.dp)) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(rail.source.name, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = tokens.text, maxLines = 1)
            Spacer(Modifier.width(6.dp))
            Text(
                when {
                    rail.error != null -> "不可用"
                    rail.items.isEmpty() -> if (loading) "读取中" else "暂无内容"
                    else -> "${rail.items.size} 条"
                },
                fontSize = 10.5.sp,
                color = tokens.text4,
            )
            Spacer(Modifier.weight(1f))
            if (rail.items.isNotEmpty()) {
                Text(
                    "全部 ›",
                    fontSize = 11.5.sp,
                    color = tokens.accent,
                    modifier = Modifier.clip(CircleShape).clickable { onOpenSource(rail.source) }.padding(horizontal = 6.dp, vertical = 3.dp),
                )
            }
        }
        if (rail.error != null) {
            Text(rail.error, fontSize = 10.5.sp, color = tokens.text4, modifier = Modifier.padding(horizontal = LumaSpace.page))
        } else if (rail.items.isEmpty()) {
            Row(Modifier.padding(horizontal = LumaSpace.page), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                repeat(3) {
                    Box(
                        Modifier
                            .width(112.dp)
                            .aspectRatio(2f / 3f)
                            .clip(RoundedCornerShape(11.dp))
                            .background(tokens.surface2),
                    )
                }
            }
        } else {
            LazyRow(
                contentPadding = PaddingValues(horizontal = LumaSpace.page),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                items(rail.items.size) { index ->
                    val item = rail.items[index]
                    ResourcePosterCard(
                        entry = ResourceEntry(rail.source, item),
                        modifier = Modifier.width(112.dp).clickable { onOpen(ResourceEntry(rail.source, item)) },
                        titleSize = 10,
                    )
                }
                if (rail.hasMore) {
                    item(key = "more") {
                        Box(
                            Modifier
                                .width(84.dp)
                                .aspectRatio(2f / 3f)
                                .clip(RoundedCornerShape(11.dp))
                                .background(tokens.surface2)
                                .clickable { onLoadMore() },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("继续加载", fontSize = 10.5.sp, color = tokens.text3)
                        }
                    }
                }
            }
        }
    }
}

/// 磁贴频道（厂商 / 精选集）：标题 + 预览轨 + 磁贴网格，点磁贴进入跨站汇总。
@Composable
internal fun ResourceTileChannelContent(
    title: String,
    detail: String,
    preview: List<ResourceEntry>,
    tiles: List<ResourceChannelTile>,
    loading: Boolean,
    onOpen: (ResourceEntry) -> Unit,
    onPick: (String) -> Unit,
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(modifier.fillMaxSize(), contentPadding = PaddingValues(top = 8.dp, bottom = 116.dp)) {
        item(key = "header") {
            Row(Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page), verticalAlignment = Alignment.Bottom) {
                Text(title, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Luma.tokens.text)
                Spacer(Modifier.width(6.dp))
                Text(detail, fontSize = 10.5.sp, color = Luma.tokens.text4)
            }
        }
        if (preview.isNotEmpty()) {
            item(key = "preview") {
                Spacer(Modifier.height(10.dp))
                ResourcePosterRail("${title}新作", "跨站最新", preview, onOpen)
            }
        }
        if (loading && tiles.isEmpty()) {
            item(key = "loading") { CinemaPosterSkeletonGrid(rows = 2, columns = 2) }
        } else if (tiles.isEmpty()) {
            item(key = "empty") {
                PhoneEmptyState(
                    icon = Icons.Outlined.Movie,
                    title = "暂时没有${title}分类",
                    message = "当前站点没有对应的分类栏目。",
                    actionTitle = "重新整理",
                    onAction = onRetry,
                )
            }
        } else {
            item(key = "tiles") {
                Column(
                    Modifier.padding(horizontal = LumaSpace.page, vertical = 10.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    tiles.chunked(2).forEach { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            row.forEach { tile ->
                                Column(
                                    Modifier
                                        .weight(1f)
                                        .height(64.dp)
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(
                                            Brush.linearGradient(
                                                listOf(MobileBrand.gold.copy(alpha = 0.16f), Luma.tokens.surface2),
                                            ),
                                        )
                                        .border(0.5.dp, Luma.tokens.line, RoundedCornerShape(12.dp))
                                        .clickable { onPick(tile.title) }
                                        .padding(horizontal = 11.dp),
                                    verticalArrangement = Arrangement.Center,
                                ) {
                                    Text(tile.title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = Luma.tokens.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text(tile.detail, fontSize = 9.5.sp, color = Luma.tokens.text4, maxLines = 1)
                                }
                            }
                            if (row.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        }
    }
}

@Composable
internal fun ResourceChannelDetailHeader(
    title: String,
    detail: String,
    onBack: () -> Unit,
    trailing: (@Composable () -> Unit)? = null,
) {
    val tokens = Luma.tokens
    Row(
        Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            "‹",
            fontSize = 18.sp,
            color = tokens.text2,
            modifier = Modifier.clip(CircleShape).clickable { onBack() }.padding(horizontal = 8.dp),
        )
        Column(Modifier.weight(1f)) {
            Text(title, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = tokens.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(detail, fontSize = 10.5.sp, color = tokens.text4)
        }
        trailing?.invoke()
    }
}