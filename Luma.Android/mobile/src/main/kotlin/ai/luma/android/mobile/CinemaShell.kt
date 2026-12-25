package ai.luma.android.mobile

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Menu
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.layout.PaddingValues
import ai.luma.android.core.CatalogCategory
import ai.luma.android.core.CatalogSource
import kotlinx.coroutines.launch
import java.time.LocalDate

/// 影院所有页面共用的一条顶栏：左 `≡`、中间频道、右「搜索 + 竖向三点」。
@Composable
internal fun CinemaTopBar(
    channels: List<Pair<String, String>>,
    activeKey: String,
    onMenu: () -> Unit,
    onSelectChannel: (String) -> Unit,
    onSearch: () -> Unit,
    onMore: () -> Unit,
    onImage: Boolean = false,
) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp)
            .padding(top = 6.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        TopBarButton(Icons.Outlined.Menu, onImage) { onMenu() }
        Spacer(Modifier.width(8.dp))
        CinemaChannelRailBar(
            channels = channels,
            activeKey = activeKey,
            onSelect = onSelectChannel,
            onImage = onImage,
            modifier = Modifier.weight(1f),
        )
        Spacer(Modifier.width(8.dp))
        TopBarButton(Icons.Filled.Search, onImage) { onSearch() }
        Spacer(Modifier.width(6.dp))
        TopBarButton(Icons.Outlined.MoreVert, onImage) { onMore() }
    }
}

@Composable
private fun TopBarButton(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    onImage: Boolean,
    onClick: () -> Unit,
) {
    val tokens = Luma.tokens
    Box(
        Modifier
            .size(36.dp)
            .clip(CircleShape)
            .background(if (onImage) Color.Black.copy(alpha = 0.30f) else tokens.surface2)
            .clickable { onClick() },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, null, tint = if (onImage) Color.White else tokens.text, modifier = Modifier.size(17.dp))
    }
}

/// 频道轨：文字 + 选中项暮金短横；选中项自动滚进可视区。
@Composable
internal fun CinemaChannelRailBar(
    channels: List<Pair<String, String>>,
    activeKey: String,
    onSelect: (String) -> Unit,
    onImage: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val tokens = Luma.tokens
    val state = rememberLazyListState()
    val scope = rememberCoroutineScope()
    val activeIndex = channels.indexOfFirst { it.first == activeKey }
    LaunchedEffect(activeKey) {
        if (activeIndex >= 0) {
            runCatching { state.animateScrollToItem(maxOf(0, activeIndex - 1)) }
        }
    }
    LazyRow(
        state = state,
        modifier = modifier,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        contentPadding = PaddingValues(horizontal = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        itemsIndexed(channels) { index, channel ->
            val active = channel.first == activeKey
            Column(
                Modifier.clickable {
                    if (!active) {
                        onSelect(channel.first)
                        scope.launch { state.animateScrollToItem(maxOf(0, index - 1)) }
                    }
                },
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    channel.second,
                    fontSize = 14.sp,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                    color = when {
                        !onImage && active -> tokens.text
                        !onImage -> tokens.text2
                        active -> Color.White
                        else -> Color.White.copy(alpha = 0.72f)
                    },
                    maxLines = 1,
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

// MARK: - 搜索覆盖层

@Composable
internal fun CinemaSearchOverlay(
    query: String,
    onQueryChange: (String) -> Unit,
    onSubmit: () -> Unit,
    onClose: () -> Unit,
    results: List<Pair<CatalogSource, ai.luma.android.core.CatalogItem>>,
    people: List<ai.luma.android.core.TMDbPerson>,
    searching: Boolean,
    onOpen: (CatalogSource, ai.luma.android.core.CatalogItem) -> Unit,
    onAggregate: (String, List<Pair<CatalogSource, ai.luma.android.core.CatalogItem>>) -> Unit,
    onPerson: (ai.luma.android.core.TMDbPerson) -> Unit,
) {
    val tokens = Luma.tokens
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp)
                .padding(top = 6.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Row(
                Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(10.dp))
                    .background(tokens.surface2)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Filled.Search, null, tint = tokens.text4, modifier = Modifier.size(15.dp))
                Spacer(Modifier.width(6.dp))
                Box(Modifier.weight(1f)) {
                    if (query.isEmpty()) {
                        Text("搜片名 · 演员 · 分类", fontSize = 12.5.sp, color = tokens.text4)
                    }
                    BasicTextField(
                        value = query,
                        onValueChange = onQueryChange,
                        singleLine = true,
                        textStyle = TextStyle(fontSize = 12.5.sp, color = tokens.text),
                        modifier = Modifier.fillMaxWidth().focusRequester(focus),
                    )
                }
                if (query.isNotEmpty()) {
                    Icon(
                        Icons.Outlined.Close,
                        null,
                        tint = tokens.text4,
                        modifier = Modifier.size(15.dp).clickable { onQueryChange("") },
                    )
                }
            }
            Spacer(Modifier.width(8.dp))
            Text(
                "搜索",
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = tokens.accent,
                modifier = Modifier.clip(CircleShape).clickable { onSubmit() }.padding(horizontal = 8.dp, vertical = 6.dp),
            )
            Text(
                "取消",
                fontSize = 13.sp,
                color = tokens.text2,
                modifier = Modifier.clip(CircleShape).clickable { onClose() }.padding(horizontal = 6.dp, vertical = 6.dp),
            )
        }
        when {
            searching && results.isEmpty() && people.isEmpty() -> CinemaCenteredLoading("正在搜索全部站点…")
            query.isBlank() -> PhoneEmptyState(
                icon = Icons.Filled.Search,
                title = "搜点什么",
                message = "输入片名或演员名，一次搜全部已接入的影院源。",
            )
            results.isEmpty() && people.isEmpty() -> PhoneEmptyState(
                icon = Icons.Filled.Search,
                title = "没有搜索结果",
                message = "换个片名或演员名再试一次。",
            )
            else -> CinemaSearchResults(
                results = results,
                people = people,
                onOpen = onOpen,
                onAggregate = onAggregate,
                onPerson = onPerson,
            )
        }
    }
}

// MARK: - 左侧筛选

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CinemaFilterDrawer(
    visible: Boolean,
    sources: List<CatalogSource>,
    regions: List<String>,
    genres: List<String>,
    badges: List<String>,
    draftRegion: String,
    draftGenre: String,
    draftYear: String,
    draftMust: String?,
    draftSourceID: String?,
    sort: String,
    onRegion: (String) -> Unit,
    onGenre: (String) -> Unit,
    onYear: (String) -> Unit,
    onMust: (String?) -> Unit,
    onSource: (String?) -> Unit,
    onSort: (String) -> Unit,
    onReset: () -> Unit,
    onApply: () -> Unit,
    onClose: () -> Unit,
) {
    val tokens = Luma.tokens
    val activeCount = listOfNotNull(
        draftRegion.takeIf { it != "全部" },
        draftGenre.takeIf { it != "全部" },
        draftYear.takeIf { it != "全部" },
        draftMust,
        draftSourceID,
    ).size

    Box(Modifier.fillMaxSize()) {
        AnimatedVisibility(visible = visible, enter = fadeIn(tween(180)), exit = fadeOut(tween(180))) {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.42f))
                    .clickable { onClose() },
            )
        }
        AnimatedVisibility(
            visible = visible,
            enter = slideInHorizontally(tween(240)) { -it },
            exit = slideOutHorizontally(tween(200)) { -it },
            modifier = Modifier.align(Alignment.CenterStart),
        ) {
            BoxWithConstraints(Modifier.fillMaxHeight()) {
                val panelWidth = minOf(352.dp, maxWidth - 34.dp)
                val shape = RoundedCornerShape(topEnd = 24.dp, bottomEnd = 24.dp)
                Column(
                    Modifier
                        .width(panelWidth)
                        .fillMaxHeight()
                        .clip(shape)
                        .background(tokens.bg)
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = null,
                            onClick = {},
                        ),
                ) {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 18.dp)
                            .padding(top = 20.dp, bottom = 12.dp),
                        verticalAlignment = Alignment.Top,
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text("筛选", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                            Text(
                                "选好条件后点完成，页面按条件刷新",
                                fontSize = 9.5.sp,
                                color = tokens.text4,
                                modifier = Modifier.padding(top = 2.dp),
                            )
                        }
                        Box(
                            Modifier
                                .size(28.dp)
                                .clip(CircleShape)
                                .background(tokens.surface2)
                                .clickable { onClose() },
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Outlined.Close, "关闭", tint = tokens.text3, modifier = Modifier.size(14.dp))
                        }
                    }

                    Column(
                        Modifier
                            .weight(1f)
                            .fillMaxWidth()
                            .verticalScroll(rememberScrollState())
                            .padding(horizontal = 18.dp)
                            .padding(bottom = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        ComboCard(
                            region = draftRegion,
                            genre = draftGenre,
                            year = draftYear,
                            must = draftMust,
                            sourceName = sources.firstOrNull { it.id == draftSourceID }?.name,
                            count = activeCount,
                        )

                        val order = buildList {
                            if (regions.size > 1) add("地区")
                            if (genres.size > 1) add("类型")
                            add("年份")
                            if (badges.size > 1) add("必看 / 资费")
                            add("来源")
                            add("排序")
                        }
                        fun index(title: String): String =
                            (order.indexOf(title) + 1).toString().padStart(2, '0')

                        if (regions.size > 1) {
                            FilterSection(index("地区"), "地区") {
                                ChipCloud(listOf("全部") + regions, draftRegion) { onRegion(it) }
                            }
                        }
                        if (genres.size > 1) {
                            FilterSection(index("类型"), "类型") {
                                ChipCloud(listOf("全部") + genres.take(16), draftGenre) { onGenre(it) }
                            }
                        }
                        FilterSection(index("年份"), "年份") {
                            YearTimeline(draftYear) { onYear(it) }
                        }
                        if (badges.size > 1) {
                            FilterSection(index("必看 / 资费"), "必看 / 资费") {
                                ChipCloud(listOf("全部") + badges, draftMust ?: "全部") {
                                    onMust(if (it == "全部") null else it)
                                }
                            }
                        }
                        FilterSection(index("来源"), "来源") {
                            SourcePick(sources, draftSourceID, onSource)
                        }
                        FilterSection(index("排序"), "排序") {
                            ChipCloud(listOf("最新更新", "按上映"), if (sort == "release") "按上映" else "最新更新") {
                                onSort(if (it == "按上映") "release" else "latest")
                            }
                        }
                    }

                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 18.dp)
                            .padding(top = 6.dp, bottom = 30.dp),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(
                            Modifier
                                .weight(1f)
                                .height(44.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(tokens.surface2)
                                .clickable { onReset() },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("重置", fontSize = 13.sp, color = tokens.text2)
                        }
                        Box(
                            Modifier
                                .weight(1f)
                                .height(44.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(tokens.text)
                                .clickable { onApply() },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                if (activeCount > 0) "完成 · $activeCount" else "完成",
                                fontSize = 13.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = tokens.bg,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ComboCard(
    region: String,
    genre: String,
    year: String,
    must: String?,
    sourceName: String?,
    count: Int,
) {
    val tokens = Luma.tokens
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(
                Brush.linearGradient(
                    listOf(MobileBrand.gold.copy(alpha = 0.13f), MobileBrand.gold.copy(alpha = 0.03f)),
                ),
            )
            .padding(11.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(5.dp).clip(CircleShape).background(MobileBrand.accentOnLight))
            Spacer(Modifier.width(5.dp))
            Text("当前组合", fontSize = 10.sp, fontWeight = FontWeight.SemiBold, color = tokens.text3)
            Spacer(Modifier.weight(1f))
            Text("$count 项", fontSize = 9.sp, color = tokens.text4)
        }
        Spacer(Modifier.height(8.dp))
        if (count == 0) {
            Text("还没选条件。选一项再点完成，页面会按条件刷新。", fontSize = 9.5.sp, color = tokens.text4)
        } else {
            val tags = listOfNotNull(
                region.takeIf { it != "全部" },
                genre.takeIf { it != "全部" },
                year.takeIf { it != "全部" },
                must,
                sourceName,
            )
            FlowRow(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                tags.forEach { tag ->
                    Text(
                        tag,
                        fontSize = 10.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = tokens.text,
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(tokens.bg.copy(alpha = 0.9f))
                            .padding(horizontal = 7.dp, vertical = 3.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun FilterSection(index: String, title: String, content: @Composable () -> Unit) {
    val tokens = Luma.tokens
    Row(horizontalArrangement = Arrangement.spacedBy(11.dp)) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Box(
                Modifier.size(19.dp).clip(CircleShape).background(tokens.text),
                contentAlignment = Alignment.Center,
            ) {
                Text(index, fontSize = 8.sp, fontWeight = FontWeight.Bold, color = tokens.bg)
            }
            Box(Modifier.width(1.dp).height(28.dp).background(tokens.line))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, color = tokens.text)
            content()
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ChipCloud(options: List<String>, selected: String, onPick: (String) -> Unit) {
    val tokens = Luma.tokens
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        options.chunked(4).forEach { row ->
            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                row.forEach { option ->
                    val active = option == selected
                    Text(
                        option,
                        fontSize = 11.5.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (active) tokens.bg else tokens.text2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(7.dp))
                            .background(if (active) tokens.text else tokens.surface2)
                            .clickable { onPick(option) }
                            .padding(horizontal = 6.dp, vertical = 7.dp),
                        textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                    )
                }
                repeat(4 - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

/// 年份时间轴：一条线从今年往前排九年，走过的一段点亮。
@Composable
private fun YearTimeline(selected: String, onPick: (String) -> Unit) {
    val tokens = Luma.tokens
    val current = LocalDate.now().year
    val options = listOf("全部") + (0 until 9).map { (current - it).toString() }
    val selectedIndex = options.indexOf(selected).coerceAtLeast(0)
    Column {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                if (selected == "全部") "全部年份" else selected,
                fontSize = 15.sp,
                fontWeight = FontWeight.Bold,
                color = if (selected == "全部") tokens.text2 else tokens.text,
            )
            Spacer(Modifier.width(6.dp))
            Text(
                yearNote(selected),
                fontSize = 9.5.sp,
                color = if (selected == "全部") tokens.text4 else MobileBrand.accentOnLight,
            )
            Spacer(Modifier.weight(1f))
            Text("滑动 ››", fontSize = 8.5.sp, fontWeight = FontWeight.SemiBold, color = tokens.text4)
        }
        Row(
            Modifier
                .padding(top = 6.dp)
                .horizontalScroll(rememberScrollState()),
        ) {
            options.forEachIndexed { index, year ->
                val active = year == selected
                Column(
                    Modifier
                        .width(58.dp)
                        .clickable { onPick(year) },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Box(Modifier.height(18.dp).fillMaxWidth(), contentAlignment = Alignment.Center) {
                        Row(Modifier.fillMaxWidth()) {
                            Box(
                                Modifier
                                    .weight(1f)
                                    .height(1.5.dp)
                                    .background(if (index <= selectedIndex) MobileBrand.gold else tokens.line2),
                            )
                            Box(
                                Modifier
                                    .weight(1f)
                                    .height(1.5.dp)
                                    .background(if (index < selectedIndex) MobileBrand.gold else tokens.line2),
                            )
                        }
                        Box(
                            Modifier
                                .size(if (active) 9.dp else 6.dp)
                                .clip(CircleShape)
                                .background(if (active) MobileBrand.accentOnLight else tokens.bg)
                                .border(if (active) 0.dp else 1.dp, tokens.line2, CircleShape),
                        )
                    }
                    Text(
                        year,
                        fontSize = 9.5.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (active) tokens.text else tokens.text4,
                        maxLines = 1,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                }
            }
        }
    }
}

private fun yearNote(year: String): String {
    if (year == "全部") return "不限时间"
    val value = year.toIntOrNull() ?: return ""
    val gap = LocalDate.now().year - value
    return when {
        gap <= 0 -> "今年"
        gap == 1 -> "去年"
        else -> "$gap 年前"
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SourcePick(sources: List<CatalogSource>, selectedID: String?, onPick: (String?) -> Unit) {
    val tokens = Luma.tokens
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(9.dp))
                .background(if (selectedID == null) tokens.text else tokens.surface2)
                .clickable { onPick(null) }
                .padding(horizontal = 9.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                Modifier.size(20.dp).clip(CircleShape)
                    .background(if (selectedID == null) tokens.bg.copy(alpha = 0.2f) else tokens.bg),
                contentAlignment = Alignment.Center,
            ) {
                Text("全", fontSize = 9.sp, fontWeight = FontWeight.Bold, color = if (selectedID == null) tokens.bg else tokens.text3)
            }
            Spacer(Modifier.width(7.dp))
            Text(
                "全部来源",
                fontSize = 11.5.sp,
                fontWeight = FontWeight.Medium,
                color = if (selectedID == null) tokens.bg else tokens.text,
                modifier = Modifier.weight(1f),
            )
            if (selectedID == null) Text("✓", fontSize = 10.sp, color = tokens.bg)
        }
        if (sources.isEmpty()) {
            Text("还没接入影院源。到「影院源」里加一条，再回来筛。", fontSize = 9.5.sp, color = tokens.text4)
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                sources.chunked(2).forEach { row ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        row.forEach { source ->
                            val active = source.id == selectedID
                            Row(
                                Modifier
                                    .weight(1f)
                                    .clip(RoundedCornerShape(9.dp))
                                    .background(if (active) tokens.text else tokens.surface2)
                                    .clickable { onPick(if (active) null else source.id) }
                                    .padding(horizontal = 8.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Box(
                                    Modifier.size(20.dp).clip(CircleShape)
                                        .background(if (active) tokens.bg.copy(alpha = 0.18f) else tokens.surface),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        source.name.take(1),
                                        fontSize = 10.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = if (active) tokens.bg else tokens.text2,
                                    )
                                }
                                Spacer(Modifier.width(6.dp))
                                Text(
                                    source.name,
                                    fontSize = 10.5.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = if (active) tokens.bg else tokens.text,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                if (active) Text("✓", fontSize = 9.sp, color = tokens.bg.copy(alpha = 0.8f))
                            }
                        }
                        if (row.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

// MARK: - 右侧频道面板

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CinemaChannelManager(
    visible: Boolean,
    channels: List<String>,
    activeKey: String,
    pinned: List<String>,
    addable: List<String>,
    special: List<Pair<String, String>>,
    density: String,
    onSelect: (String) -> Unit,
    onRemove: (String) -> Unit,
    onAdd: (String) -> Unit,
    onDensity: (String) -> Unit,
    onClose: () -> Unit,
) {
    val tokens = Luma.tokens
    Box(Modifier.fillMaxSize()) {
        AnimatedVisibility(visible = visible, enter = fadeIn(tween(180)), exit = fadeOut(tween(180))) {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.42f))
                    .clickable { onClose() },
            )
        }
        AnimatedVisibility(
            visible = visible,
            enter = slideInHorizontally(tween(240)) { it },
            exit = slideOutHorizontally(tween(200)) { it },
            modifier = Modifier.align(Alignment.CenterEnd),
        ) {
            BoxWithConstraints(Modifier.fillMaxHeight()) {
                val panelWidth = minOf(384.dp, maxWidth - 26.dp)
                val shape = RoundedCornerShape(topStart = 24.dp, bottomStart = 24.dp)
                Column(
                    Modifier
                        .width(panelWidth)
                        .fillMaxHeight()
                        .clip(shape)
                        .background(tokens.bg)
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = null,
                            onClick = {},
                        ),
                ) {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 18.dp)
                            .padding(top = 20.dp, bottom = 12.dp),
                        verticalAlignment = Alignment.Top,
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text("全部频道", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                            Text("点名字切换，✕ 移除，＋ 加入", fontSize = 9.5.sp, color = tokens.text4)
                        }
                        Box(
                            Modifier
                                .size(28.dp)
                                .clip(CircleShape)
                                .background(tokens.surface2)
                                .clickable { onClose() },
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(Icons.Outlined.Close, "关闭", tint = tokens.text3, modifier = Modifier.size(14.dp))
                        }
                    }
                    Column(
                        Modifier
                            .weight(1f)
                            .fillMaxWidth()
                            .verticalScroll(rememberScrollState())
                            .padding(horizontal = 18.dp)
                            .padding(bottom = 20.dp),
                        verticalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("我的频道", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                            Spacer(Modifier.width(6.dp))
                            Text("${channels.size}", fontSize = 9.sp, color = tokens.text4)
                            Spacer(Modifier.weight(1f))
                            Text("顺序即展示顺序", fontSize = 9.sp, color = tokens.text4)
                        }
                        ChannelGrid(channels, activeKey, pinned, removable = true, onSelect = onSelect, onRemove = onRemove)

                        ManagerLabel("精选频道", "加进上面的频道条")
                        ChannelGrid(addable, activeKey, emptyList(), removable = false, onSelect = { onAdd(it) }, onRemove = {})

                        ManagerLabel("特色频道", "点了加入上面的频道条")
                        ChannelGrid(special.map { it.first }, activeKey, emptyList(), removable = false, onSelect = { onAdd(it) }, onRemove = {})

                        ManagerLabel("首页排版", "默认紧凑")
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            DensityTile("紧凑", "卡片几乎挨着", density == "compact", Modifier.weight(1f)) {
                                onDensity("compact")
                            }
                            DensityTile("留白", "多留一点缝", density == "roomy", Modifier.weight(1f)) {
                                onDensity("roomy")
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ManagerLabel(title: String, detail: String) {
    val tokens = Luma.tokens
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(title, fontSize = 13.sp, fontWeight = FontWeight.Bold, color = tokens.text)
        Spacer(Modifier.width(6.dp))
        Text(detail, fontSize = 9.sp, color = tokens.text4)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ChannelGrid(
    names: List<String>,
    activeKey: String,
    pinned: List<String>,
    removable: Boolean,
    onSelect: (String) -> Unit,
    onRemove: (String) -> Unit,
) {
    val tokens = Luma.tokens
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        names.chunked(4).forEach { row ->
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                row.forEach { name ->
                    val key = channelInternalKey(name)
                    val selected = key == activeKey
                    Box(
                        Modifier
                            .weight(1f)
                            .height(44.dp)
                            .clip(RoundedCornerShape(9.dp))
                            .background(if (selected) MobileBrand.gold.copy(alpha = 0.18f) else tokens.surface2)
                            .clickable { onSelect(name) },
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            name,
                            fontSize = 12.sp,
                            fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                            color = tokens.text,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (removable && name !in pinned) {
                            Box(
                                Modifier
                                    .align(Alignment.TopEnd)
                                    .padding(3.dp)
                                    .size(15.dp)
                                    .clip(CircleShape)
                                    .background(tokens.bg)
                                    .clickable { onRemove(name) },
                                contentAlignment = Alignment.Center,
                            ) {
                                Text("✕", fontSize = 7.sp, color = tokens.text4)
                            }
                        }
                    }
                }
                repeat(4 - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun DensityTile(title: String, detail: String, selected: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Column(
        modifier
            .height(44.dp)
            .clip(RoundedCornerShape(9.dp))
            .background(if (selected) MobileBrand.gold.copy(alpha = 0.14f) else tokens.surface2)
            .border(
                if (selected) 1.dp else 0.5.dp,
                if (selected) MobileBrand.accentOnLight.copy(alpha = 0.6f) else tokens.line2,
                RoundedCornerShape(9.dp),
            )
            .clickable { onClick() }
            .padding(horizontal = 10.dp),
        verticalArrangement = Arrangement.Center,
    ) {
        Text(
            title,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (selected) MobileBrand.accentOnLight else tokens.text2,
        )
        Text(detail, fontSize = 9.sp, color = tokens.text4)
    }
}

/// 频道展示名 → 内部键：首页固定是 `__feed`，推荐 / 综合统一为「综合」。
internal fun channelInternalKey(title: String): String = when (title) {
    CinemaPrefs.feedTitle, "竖滑" -> CinemaPrefs.feedKey
    "推荐", "综合" -> CinemaPrefs.allTitle
    else -> title
}

internal fun channelDisplayTitle(raw: String): String = when (raw) {
    CinemaPrefs.feedKey -> CinemaPrefs.feedTitle
    CinemaPrefs.allTitle -> "推荐"
    else -> raw
}

/// 固定频道不重复列出，站点分类被别的频道认领后也不再重复。
internal fun cinemaAddableChannels(
    saved: List<String>,
    pinned: List<String>,
    extra: List<String>,
    categoryTitles: List<String>,
): List<String> {
    val all = pinned + extra + categoryTitles
    val seen = mutableSetOf<String>()
    return all.filter { name ->
        if (name in saved) return@filter false
        val canonical = channelCanonical(name)
        if (canonical != null && canonical in saved) return@filter false
        seen.add(name)
    }
}

/// 站点分类已经归到哪个频道：电影片 → 电影、记录片 → 纪录片。
internal fun channelCanonical(category: String): String? {
    CinemaChannelKind.entries.forEach { kind ->
        if (kind != CinemaChannelKind.Generic && kind.aliases.contains(category)) return kind.title
    }
    return null
}

// MARK: - 筛选选项

internal object CinemaFilterTaxonomy {
    val regions = listOf("内地", "香港", "台湾", "美国", "日本", "韩国", "英国", "法国", "泰国", "印度", "其他")
    val genres = listOf(
        "动作", "喜剧", "爱情", "科幻", "悬疑", "恐怖", "剧情", "战争",
        "犯罪", "动画", "纪录片", "综艺", "历史", "奇幻", "冒险", "家庭",
    )
    val badges = listOf("必看", "VIP", "免费", "4K")

    /// 只留下能真正命中的词：点了一定有结果，不会变成一次无意义的全文搜索。
    fun regionOptions(categories: List<CatalogCategory>, rails: List<CinemaRail>): List<String> {
        val text = bookText(categories, rails)
        if (text.isEmpty()) return emptyList()
        return regions.filter { text.contains(it) }
    }

    fun genreOptions(categories: List<CatalogCategory>, rails: List<CinemaRail>): List<String> {
        val text = bookText(categories, rails)
        if (text.isEmpty()) return emptyList()
        return genres.filter { text.contains(it) }
    }

    fun badgeOptions(categories: List<CatalogCategory>, rails: List<CinemaRail>): List<String> {
        val text = bookText(categories, rails)
        if (text.isEmpty()) return emptyList()
        return badges.filter { text.contains(it, ignoreCase = true) }
    }

    private fun bookText(categories: List<CatalogCategory>, rails: List<CinemaRail>): String {
        val parts = mutableListOf<String>()
        fun walk(list: List<CatalogCategory>) {
            list.forEach { category ->
                parts += category.title
                walk(category.children)
            }
        }
        walk(categories)
        rails.take(10).forEach { rail ->
            rail.items.take(60).forEach { item ->
                parts += item.area
                parts += item.typeName
                parts += item.remark
            }
        }
        return parts.joinToString(" ")
    }
}