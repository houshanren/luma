package ai.luma.android.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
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
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.CatalogCategory
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogProviders
import ai.luma.android.core.CatalogSource
import ai.luma.android.core.TMDbPerson
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/// 安卓手机资源页：iPhone `PhoneResourceStudioView` 的移植。
/// 栏目条（首页 / 推荐 / 直播流 / 图集 / 厂商 / 精选集 / 女优 / 关键词频道）
/// + 跨站汇总 + 分类索引抽屉 + 栏目管理 + 全局搜索。
@Composable
fun ResourceScreen(app: LumaApp) {
    val tokens = Luma.tokens
    val scope = rememberCoroutineScope()
    val prefs = remember { ResourcePrefs(app.context) }

    val sources = remember(app.sources, app.localSources) {
        app.catalogSources.filter { it.isEnabled }.map { CatalogSource.fromHost(it) }
    }
    val sourcesKey = sources.joinToString("|") { "${it.id}:${it.kind}" }

    var channelKeys by remember { mutableStateOf(prefs.savedChannelKeys()) }
    var systemChannel by remember { mutableStateOf(ResourceChannel.Home) }
    var customWord by remember { mutableStateOf<String?>(null) }
    var exploreTerm by remember { mutableStateOf<String?>(null) }
    var kind by remember { mutableStateOf(ResourceKindFilter.of(prefs.kind)) }

    var rails by remember { mutableStateOf<List<CinemaRail>>(emptyList()) }
    var railsLoading by remember { mutableStateOf(true) }
    var paging by remember { mutableStateOf<Set<String>>(emptySet()) }
    var homePaging by remember { mutableStateOf(false) }

    var trees by remember { mutableStateOf<Map<String, List<CatalogCategory>>>(emptyMap()) }
    var taxonomyLoading by remember { mutableStateOf(false) }

    val keywordFeeds = remember { mutableStateMapOf<String, List<ResourceEntry>>() }
    val keywordLoading = remember { mutableStateMapOf<String, Boolean>() }
    val keywordPages = remember { mutableStateMapOf<String, Int>() }
    val keywordHasMore = remember { mutableStateMapOf<String, Boolean>() }
    val keywordPaging = remember { mutableStateMapOf<String, Boolean>() }
    var keywordSourceId by remember { mutableStateOf<String?>(null) }

    var filterOpen by remember { mutableStateOf(false) }
    var channelsOpen by remember { mutableStateOf(false) }
    var searchOpen by remember { mutableStateOf(false) }
    var managing by remember { mutableStateOf(false) }

    var detail by remember { mutableStateOf<Pair<CatalogSource, CatalogItem>?>(null) }
    var galleryEntry by remember { mutableStateOf<ResourceEntry?>(null) }
    var browse by remember { mutableStateOf<CinemaRoute.Browse?>(null) }
    var aggregate by remember { mutableStateOf<Pair<String, List<Pair<CatalogSource, CatalogItem>>>?>(null) }

    var query by remember { mutableStateOf("") }
    var searching by remember { mutableStateOf(false) }
    var results by remember { mutableStateOf<List<Pair<CatalogSource, CatalogItem>>>(emptyList()) }

    // 分类树：读一次就缓存，供聚合索引 / 厂商 / 精选集 / 关键词频道共用。
    suspend fun ensureTrees(force: Boolean = false): Map<String, List<CatalogCategory>> {
        if (!force && trees.isNotEmpty()) return trees
        if (sources.isEmpty()) {
            trees = emptyMap()
            return trees
        }
        taxonomyLoading = true
        val fetched = withContext(Dispatchers.IO) {
            val gate = Semaphore(4)
            coroutineScope {
                sources.take(10).map { source ->
                    async {
                        gate.withPermit {
                            runCatching {
                                withTimeoutOrNull(10_000L) {
                                    CatalogProviders.provider(source.kind)?.categories(source).orEmpty()
                                }.orEmpty()
                            }.getOrDefault(emptyList()).let { source.id to it }
                        }
                    }
                }.awaitAll()
            }
        }
        val merged = trees + fetched.filter { it.second.isNotEmpty() }
        trees = merged
        taxonomyLoading = false
        return merged
    }

    suspend fun loadRails() {
        if (sources.isEmpty()) {
            rails = emptyList()
            return
        }
        railsLoading = true
        val list = withContext(Dispatchers.IO) {
            val gate = Semaphore(4)
            coroutineScope {
                sources.map { source ->
                    async {
                        gate.withPermit {
                            val provider = CatalogProviders.provider(source.kind)
                            if (provider == null) {
                                CinemaRail(source, error = "这个站点类型还没有适配")
                            } else {
                                runCatching {
                                    withTimeoutOrNull(14_000L) { provider.home(source, 1) }
                                }.fold(
                                    onSuccess = { page ->
                                        if (page == null) CinemaRail(source, error = "读取超时")
                                        else CinemaRail(source, page.items, page = 1, hasMore = page.hasMore)
                                    },
                                    onFailure = { CinemaRail(source, error = it.message ?: "读取失败") },
                                )
                            }
                        }
                    }
                }.awaitAll()
            }
        }
        rails = list
        railsLoading = false
    }

    // 首页「继续加载」：每站补一页，逐条追加。
    fun loadMoreHome() {
        if (homePaging || rails.none { it.hasMore }) return
        homePaging = true
        scope.launch {
            val updates = withContext(Dispatchers.IO) {
                coroutineScope {
                    rails.filter { it.hasMore }.map { rail ->
                        async {
                            val page = runCatching {
                                withTimeoutOrNull(12_000L) {
                                    CatalogProviders.provider(rail.source.kind)?.home(rail.source, rail.page + 1)
                                }
                            }.getOrNull()
                            rail.source.id to page
                        }
                    }.awaitAll()
                }
            }
            rails = rails.map { rail ->
                val page = updates.firstOrNull { it.first == rail.source.id }?.second
                if (page == null) rail else {
                    val known = rail.items.mapTo(mutableSetOf()) { it.id }
                    rail.copy(
                        items = rail.items + page.items.filter { known.add(it.id) },
                        page = page.page,
                        hasMore = page.hasMore,
                    )
                }
            }
            homePaging = false
        }
    }

    fun loadMoreRail(rail: CinemaRail) {
        if (rail.source.id in paging || !rail.hasMore) return
        paging = paging + rail.source.id
        scope.launch {
            val page = withContext(Dispatchers.IO) {
                runCatching {
                    withTimeoutOrNull(12_000L) {
                        val provider = CatalogProviders.provider(rail.source.kind)
                        when {
                            rail.category != null -> provider?.category(rail.source, rail.category, rail.page + 1)
                            rail.keyword != null -> provider?.search(rail.source, rail.keyword, rail.page + 1)
                            else -> provider?.home(rail.source, rail.page + 1)
                        }
                    }
                }.getOrNull()
            }
            if (page != null) {
                rails = rails.map { current ->
                    if (current.source.id != rail.source.id) current else {
                        val known = current.items.mapTo(mutableSetOf()) { it.id }
                        current.copy(
                            items = current.items + page.items.filter { known.add(it.id) },
                            page = page.page,
                            hasMore = page.hasMore,
                        )
                    }
                }
            }
            paging = paging - rail.source.id
        }
    }

    suspend fun loadKeyword(term: String, force: Boolean = false) {
        val word = term.trim()
        if (word.isEmpty() || keywordLoading[word] == true) return
        if (!force && keywordFeeds.containsKey(word)) return
        keywordLoading[word] = true
        val pool = ensureTrees()
        val first = withContext(Dispatchers.IO) {
            coroutineScope {
                sources.take(10).map { source ->
                    async { fetchTermFeeds(source, word, 1, pool[source.id].orEmpty()) }
                }.awaitAll()
            }
        }
        keywordFeeds[word] = ResourceTaxonomyTools.merged(first.flatMap { it.first })
        keywordPages[word] = 1
        keywordHasMore[word] = first.any { it.second }
        keywordLoading[word] = false
    }

    fun loadMoreKeyword(term: String) {
        if (keywordPaging[term] == true || keywordHasMore[term] != true) return
        keywordPaging[term] = true
        val next = (keywordPages[term] ?: 1) + 1
        val pool = trees
        scope.launch {
            val more = withContext(Dispatchers.IO) {
                coroutineScope {
                    sources.take(10).map { source ->
                        async { fetchTermFeeds(source, term, next, pool[source.id].orEmpty()) }
                    }.awaitAll()
                }
            }
            keywordFeeds[term] = ResourceTaxonomyTools.merged(keywordFeeds[term].orEmpty() + more.flatMap { it.first })
            keywordPages[term] = next
            keywordHasMore[term] = more.any { it.second }
            keywordPaging[term] = false
        }
    }

    fun performSearch(keyword: String) {
        val text = keyword.trim()
        if (text.isEmpty()) {
            results = emptyList()
            searching = false
            return
        }
        query = text
        searching = true
        scope.launch {
            results = withContext(Dispatchers.IO) {
                coroutineScope {
                    sources.map { source ->
                        async {
                            runCatching {
                                withTimeoutOrNull(12_000L) {
                                    CatalogProviders.provider(source.kind)?.search(source, text, 1)
                                }
                            }.getOrNull()?.items.orEmpty().map { source to it }
                        }
                    }.awaitAll().flatten()
                }
            }
            searching = false
        }
    }

    fun openEntry(entry: ResourceEntry) {
        if (entry.isGallery) galleryEntry = entry else detail = entry.source to entry.item
    }

    fun addExploreChannel(term: String) {
        val key = prefs.explorePrefix + term
        if (term.isBlank() || channelKeys.contains(key)) return
        channelKeys = channelKeys + key
        prefs.saveChannels(channelKeys)
    }

    fun addCustomChannel(word: String) {
        val text = word.trim()
        if (text.isEmpty()) return
        val key = prefs.customPrefix + text
        if (!channelKeys.contains(key)) {
            channelKeys = channelKeys + key
            prefs.saveChannels(channelKeys)
        }
        channelsOpen = false
        customWord = text
        exploreTerm = null
    }

    fun selectChannel(key: String) {
        when {
            key.startsWith(prefs.explorePrefix) -> {
                customWord = null
                exploreTerm = key.removePrefix(prefs.explorePrefix)
            }
            key.startsWith(prefs.customPrefix) -> {
                exploreTerm = null
                customWord = key.removePrefix(prefs.customPrefix)
            }
            else -> {
                ResourceChannel.of(key)?.let {
                    systemChannel = it
                    customWord = null
                    exploreTerm = null
                }
            }
        }
    }

    val activeKey = when {
        exploreTerm != null -> prefs.explorePrefix + exploreTerm
        customWord != null -> prefs.customPrefix + customWord
        else -> systemChannel.key
    }
    val channelEntries = remember(channelKeys) {
        channelKeys.mapNotNull { key ->
            val title = when {
                key.startsWith(prefs.explorePrefix) -> key.removePrefix(prefs.explorePrefix)
                key.startsWith(prefs.customPrefix) -> key.removePrefix(prefs.customPrefix)
                else -> ResourceChannel.of(key)?.key
            }
            if (title.isNullOrBlank()) null else key to title
        }
    }
    val activeKeyword = when {
        exploreTerm != null -> exploreTerm
        customWord != null -> customWord
        else -> systemChannel.keyword
    }

    LaunchedEffect(sourcesKey) {
        rails = emptyList()
        trees = emptyMap()
        keywordFeeds.clear()
        keywordPages.clear()
        keywordHasMore.clear()
        keywordLoading.clear()
        loadRails()
    }

    LaunchedEffect(activeKeyword) {
        keywordSourceId = null
        activeKeyword?.let { loadKeyword(it) }
    }

    // 分类聚合只在进到需要它的频道时才拉，首页不先等网络。
    LaunchedEffect(activeKey) {
        val need = exploreTerm == null && customWord == null &&
            (systemChannel == ResourceChannel.Home || systemChannel == ResourceChannel.Studio ||
                systemChannel == ResourceChannel.Picks || systemChannel == ResourceChannel.Actress)
        if (need) ensureTrees()
    }

    val taxonomy = remember(trees) { ResourceTaxonomyTools.aggregate(trees) }
    val persons = remember(trees) { ResourceTaxonomyTools.personEntries(trees) }

    val homeEntries = remember(rails, kind) {
        val merged = ResourceTaxonomyTools.merged(
            rails.flatMap { rail -> rail.items.map { ResourceEntry(rail.source, it) } },
        )
        when (kind) {
            ResourceKindFilter.All -> merged
            ResourceKindFilter.Gallery -> merged.filter { it.isGallery }
            ResourceKindFilter.Video -> merged.filterNot { it.isGallery }
        }
    }
    val recommendRails = remember(rails, kind) {
        rails.map { rail ->
            val items = when (kind) {
                ResourceKindFilter.All -> rail.items
                ResourceKindFilter.Gallery -> rail.items.filter { it.isGalleryItem() }
                ResourceKindFilter.Video -> rail.items.filterNot { it.isGalleryItem() }
            }
            rail.copy(items = items)
        }.filter { it.items.isNotEmpty() || it.error != null }
    }
    val homeTaxonomy = remember(taxonomy) {
        val seen = mutableSetOf<String>()
        (taxonomy.level1.take(6) + taxonomy.tags.take(10) + taxonomy.studios.take(4))
            .filter { seen.add(it.title) }
    }

    BackHandler(enabled = filterOpen) { filterOpen = false }
    BackHandler(enabled = channelsOpen) { channelsOpen = false }
    BackHandler(enabled = searchOpen) { searchOpen = false }

    // 抽屉 / 栏目 / 搜索都是整屏覆盖：和影院一样让开底部胶囊。
    LaunchedEffect(filterOpen, channelsOpen, searchOpen) {
        app.immersive = filterOpen || channelsOpen || searchOpen
    }
    DisposableEffect(Unit) { onDispose { app.immersive = false } }

    if (managing) {
        Box(Modifier.fillMaxSize().background(tokens.bg)) {
            SourceManagePage(app, SourceKind.Catalog) { managing = false }
        }
        return
    }

    val openDetail = detail
    if (openDetail != null) {
        CatalogDetailPage(
            app = app,
            source = openDetail.first,
            item = openDetail.second,
            trailKind = "resource",
            onBack = { detail = null },
        )
        return
    }
    val openGallery = galleryEntry
    if (openGallery != null) {
        ResourceGalleryPage(app, openGallery) { galleryEntry = null }
        return
    }
    val openBrowse = browse
    if (openBrowse != null) {
        CinemaBrowsePage(
            app = app,
            route = openBrowse,
            onOpen = { source, item -> detail = source to item },
            onBack = { browse = null },
        )
        return
    }
    val openAggregate = aggregate
    if (openAggregate != null) {
        CinemaAggregatePage(
            app = app,
            title = openAggregate.first,
            entries = openAggregate.second,
            onBack = { aggregate = null },
            onOpen = { source, item -> detail = source to item },
        )
        return
    }

    Box(Modifier.fillMaxSize().background(tokens.bg)) {
        Column(Modifier.fillMaxSize()) {
            CinemaTopBar(
                channels = channelEntries,
                activeKey = activeKey,
                onMenu = { filterOpen = true },
                onSelectChannel = { key -> if (key != activeKey) selectChannel(key) },
                onSearch = {
                    query = ""
                    results = emptyList()
                    searchOpen = true
                },
                onMore = { channelsOpen = true },
            )

            when {
                activeKeyword != null -> {
                    val term = activeKeyword
                    val feed = keywordFeeds[term].orEmpty()
                    val kindFiltered = when (kind) {
                        ResourceKindFilter.All -> feed
                        ResourceKindFilter.Gallery -> feed.filter { it.isGallery }
                        ResourceKindFilter.Video -> feed.filterNot { it.isGallery }
                    }
                    val shown = keywordSourceId?.let { id -> kindFiltered.filter { it.source.id == id } }
                        ?: kindFiltered
                    val chips = kindFiltered.groupBy { it.source.id }
                        .map { (id, list) -> Triple(id, list.first().source.name, list.size) }
                        .sortedByDescending { it.third }
                    ResourceTermContent(
                        title = term,
                        detail = if (keywordLoading[term] == true) "正在跨站汇总…"
                        else "${shown.size} 条 · ${kindFiltered.map { it.source.id }.distinct().size} 个站",
                        entries = shown,
                        loading = keywordLoading[term] == true,
                        paging = keywordPaging[term] == true,
                        hasMore = keywordHasMore[term] == true,
                        related = if (taxonomy.isEmpty) emptyList() else taxonomy.related(term),
                        sourceChips = chips,
                        selectedSourceId = keywordSourceId,
                        onSelectSource = { keywordSourceId = it },
                        onRelated = { word ->
                            customWord = null
                            exploreTerm = word
                        },
                        onOpen = { openEntry(it) },
                        onLoadMore = { loadMoreKeyword(term) },
                        onCollect = if (exploreTerm != null) ({ addExploreChannel(term) }) else null,
                        onClose = if (exploreTerm != null) ({ exploreTerm = null }) else null,
                        modifier = Modifier.weight(1f),
                    )
                }
                systemChannel == ResourceChannel.Home -> {
                    ResourceHomeContent(
                        feed = homeEntries,
                        loading = railsLoading,
                        kind = kind,
                        taxonomyItems = homeTaxonomy,
                        sourcesCount = sources.size,
                        paging = homePaging,
                        hasMore = rails.any { it.hasMore },
                        onOpen = { openEntry(it) },
                        onExplore = { term -> exploreTerm = term },
                        onOpenGallery = { systemChannel = ResourceChannel.Gallery },
                        onOpenRecommend = { systemChannel = ResourceChannel.Recommend },
                        onSeeLatest = { systemChannel = ResourceChannel.Recommend },
                        onRetry = { scope.launch { loadRails() } },
                        onLoadMore = { loadMoreHome() },
                        modifier = Modifier.weight(1f),
                    )
                }
                systemChannel == ResourceChannel.Recommend -> {
                    ResourceRecommendContent(
                        rails = recommendRails,
                        loading = railsLoading,
                        kind = kind,
                        onOpen = { openEntry(it) },
                        onOpenSource = { source -> browse = CinemaRoute.Browse(source.name, source, null) },
                        onLoadMore = { rail -> loadMoreRail(rail) },
                        onRetry = { scope.launch { loadRails() } },
                        modifier = Modifier.weight(1f),
                    )
                }
                systemChannel == ResourceChannel.Live -> {
                    val liveItems = remember(rails) {
                        cinemaMergedItems(rails).filter { merged ->
                            merged.entries.none { it.second.isGalleryItem() }
                        }
                    }
                    Box(Modifier.weight(1f).fillMaxWidth()) {
                        CinemaVideoFeed(
                            app = app,
                            items = liveItems,
                            onOpenDetail = { source, item -> detail = source to item },
                        )
                    }
                }
                systemChannel == ResourceChannel.Gallery -> {
                    ResourceGalleryChannel(
                        sources = sources,
                        onOpen = { openEntry(it) },
                        onOpenAll = { source, category -> browse = CinemaRoute.Browse(category?.title ?: source.name, source, category) },
                        modifier = Modifier.weight(1f),
                    )
                }
                systemChannel == ResourceChannel.Studio || systemChannel == ResourceChannel.Picks -> {
                    val isStudio = systemChannel == ResourceChannel.Studio
                    val tiles = remember(trees, isStudio) {
                        if (isStudio) ResourceTaxonomyTools.studioTiles(trees) else ResourceTaxonomyTools.pickTiles(trees)
                    }
                    ResourceTileChannelContent(
                        title = if (isStudio) "厂商" else "精选集",
                        detail = if (tiles.isEmpty()) "跨站分类汇总"
                        else "${tiles.size} 个${if (isStudio) "厂商" else "专题"} · ${trees.size} 个站",
                        preview = homeEntries.take(10),
                        tiles = tiles,
                        loading = taxonomyLoading,
                        onOpen = { openEntry(it) },
                        onPick = { term -> exploreTerm = term },
                        onRetry = { scope.launch { ensureTrees(force = true) } },
                        modifier = Modifier.weight(1f),
                    )
                }
                systemChannel == ResourceChannel.Actress -> {
                    ResourcePersonIndexContent(
                        persons = persons,
                        loading = taxonomyLoading,
                        onPick = { name ->
                            customWord = null
                            exploreTerm = name
                        },
                        modifier = Modifier.weight(1f),
                    )
                }
                else -> {
                    PhoneEmptyState(
                        icon = Icons.Outlined.GridView,
                        title = "还没有黄果站",
                        message = "当前资源里没有黄果类型的站点，去「全部站点」检查一下。",
                        actionTitle = "管理站点",
                        onAction = { managing = true },
                    )
                }
            }
        }

        ResourceFilterDrawer(
            visible = filterOpen,
            kind = kind,
            taxonomy = taxonomy,
            loading = taxonomyLoading,
            onKind = { value ->
                kind = value
                prefs.kind = value.label
            },
            onPick = { term ->
                filterOpen = false
                customWord = null
                exploreTerm = term
            },
            onRefresh = { scope.launch { ensureTrees(force = true) } },
            onClose = { filterOpen = false },
        )

        ResourceChannelManager(
            visible = channelsOpen,
            channels = channelEntries,
            activeKey = activeKey,
            addable = ResourceChannel.entries.filter { it.key !in channelKeys },
            onSelect = { key ->
                selectChannel(key)
                channelsOpen = false
            },
            onRemove = { key ->
                val next = channelKeys.filterNot { it == key }
                channelKeys = next
                prefs.saveChannels(next)
                if (key == activeKey) {
                    systemChannel = ResourceChannel.Home
                    customWord = null
                    exploreTerm = null
                }
            },
            onAdd = { key ->
                channelKeys = channelKeys + key
                prefs.saveChannels(channelKeys)
            },
            onAddCustom = { word -> addCustomChannel(word) },
            onClose = { channelsOpen = false },
        )

        if (searchOpen) {
            CinemaSearchOverlay(
                query = query,
                onQueryChange = { query = it },
                onSubmit = { performSearch(query) },
                onClose = { searchOpen = false },
                results = results,
                people = emptyList<TMDbPerson>(),
                searching = searching,
                onOpen = { source, item ->
                    searchOpen = false
                    detail = source to item
                },
                onAggregate = { title, entries ->
                    searchOpen = false
                    aggregate = title to entries
                },
                onPerson = {},
            )
        }
    }
}

/// 跨站取一个词：站点分类命中就翻该分类，否则退回全文搜索。
private suspend fun fetchTermFeeds(
    source: CatalogSource,
    term: String,
    page: Int,
    tree: List<CatalogCategory>,
): Pair<List<ResourceEntry>, Boolean> {
    val provider = CatalogProviders.provider(source.kind) ?: return emptyList<ResourceEntry>() to false
    val matches = ResourceTaxonomyTools.matchCategories(tree, term)
    return if (matches.isNotEmpty()) {
        val category = matches.first()
        val data = runCatching {
            withTimeoutOrNull(12_000L) {
                provider.category(source, CatalogCategory(category.id, category.title), page)
            }
        }.getOrNull()
        data?.items.orEmpty().map { ResourceEntry(source, it) } to (data?.hasMore ?: false)
    } else {
        val data = runCatching {
            withTimeoutOrNull(12_000L) { provider.search(source, term, page) }
        }.getOrNull()
        data?.items.orEmpty().map { ResourceEntry(source, it) } to (data?.hasMore ?: false)
    }
}

/// 跨站汇总页：标题 + 相关词 + 来源筛选 + 海报网格。
@Composable
private fun ResourceTermContent(
    title: String,
    detail: String,
    entries: List<ResourceEntry>,
    loading: Boolean,
    paging: Boolean,
    hasMore: Boolean,
    related: List<ResourceTaxonomyItem>,
    sourceChips: List<Triple<String, String, Int>>,
    selectedSourceId: String?,
    onSelectSource: (String?) -> Unit,
    onRelated: (String) -> Unit,
    onOpen: (ResourceEntry) -> Unit,
    onLoadMore: () -> Unit,
    onCollect: (() -> Unit)?,
    onClose: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val tokens = Luma.tokens
    LazyVerticalGrid(
        columns = GridCells.Fixed(2),
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = LumaSpace.page, end = LumaSpace.page, top = 8.dp, bottom = 116.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item(span = { GridItemSpan(maxLineSpan) }, key = "header") {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(title, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = tokens.text, maxLines = 1)
                Spacer(Modifier.width(8.dp))
                Text(detail, fontSize = 10.5.sp, color = tokens.text4, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.weight(1f))
                if (onCollect != null) {
                    Text(
                        "＋ 收进栏目",
                        fontSize = 10.5.sp,
                        fontWeight = FontWeight.Medium,
                        color = MobileBrand.accentOnLight,
                        modifier = Modifier.clip(CircleShape).clickable { onCollect() }.padding(horizontal = 6.dp, vertical = 4.dp),
                    )
                }
                if (onClose != null) {
                    Box(
                        Modifier
                            .size(24.dp)
                            .clip(CircleShape)
                            .background(tokens.surface2)
                            .clickable { onClose() },
                        contentAlignment = Alignment.Center,
                    ) {
                        Text("✕", fontSize = 10.sp, fontWeight = FontWeight.SemiBold, color = tokens.text3)
                    }
                }
            }
        }
        if (related.isNotEmpty()) {
            item(span = { GridItemSpan(maxLineSpan) }, key = "related") {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("相关", fontSize = 10.5.sp, color = tokens.text4)
                    Spacer(Modifier.width(6.dp))
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        items(related.size) { index ->
                            val item = related[index]
                            ResourceStudioChip("${item.title} ${item.siteCount}") { onRelated(item.title) }
                        }
                    }
                }
            }
        }
        if (sourceChips.size > 1) {
            item(span = { GridItemSpan(maxLineSpan) }, key = "sources") {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    ResourceStudioChip("全部站", selected = selectedSourceId == null) { onSelectSource(null) }
                    sourceChips.take(8).forEach { (id, name, count) ->
                        ResourceStudioChip("$name $count", selected = selectedSourceId == id) {
                            onSelectSource(if (selectedSourceId == id) null else id)
                        }
                    }
                }
            }
        }
        if (loading && entries.isEmpty()) {
            item(span = { GridItemSpan(maxLineSpan) }, key = "skeleton") {
                CinemaPosterSkeletonGrid(rows = 3, columns = 2)
            }
        } else if (entries.isEmpty()) {
            item(span = { GridItemSpan(maxLineSpan) }, key = "empty") {
                PhoneEmptyState(
                    icon = Icons.Outlined.Movie,
                    title = "「$title」暂时没有汇总到内容",
                    message = "各站的分类与搜索都没有命中，换个词或稍后再试。",
                )
            }
        } else {
            items(entries.size, key = { index -> entries[index].id }) { index ->
                val entry = entries[index]
                ResourcePosterCard(
                    entry = entry,
                    modifier = Modifier.clickable { onOpen(entry) },
                    titleSize = 11,
                )
            }
            item(span = { GridItemSpan(maxLineSpan) }, key = "footer") {
                ResourcePagingFooter(paging, hasMore, "已汇总全部 ${entries.size} 条", onLoadMore)
            }
        }
    }
}

/// 图集频道：站点条 + 分类条 + 图集网格，粘一屏就续页。
@Composable
private fun ResourceGalleryChannel(
    sources: List<CatalogSource>,
    onOpen: (ResourceEntry) -> Unit,
    onOpenAll: (CatalogSource, CatalogCategory?) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (sources.isEmpty()) {
        PhoneEmptyState(
            icon = Icons.Outlined.Movie,
            title = "还没有图集站",
            message = "去「全部站点」启用一个，或导入新的资源站配置。",
        )
        return
    }
    val tokens = Luma.tokens
    var siteId by remember { mutableStateOf<String?>(null) }
    val site = sources.firstOrNull { it.id == siteId } ?: sources.first()
    var categories by remember(site.id) { mutableStateOf<List<CatalogCategory>>(emptyList()) }
    var categoryId by remember(site.id) { mutableStateOf<String?>(null) }
    var reloadTick by remember(site.id, categoryId) { mutableIntStateOf(0) }
    var items by remember(site.id, categoryId) { mutableStateOf<List<ResourceEntry>>(emptyList()) }
    var page by remember(site.id, categoryId) { mutableIntStateOf(0) }
    var hasMore by remember(site.id, categoryId) { mutableStateOf(false) }
    var loading by remember(site.id, categoryId) { mutableStateOf(true) }
    var loadingMore by remember { mutableStateOf(false) }
    var error by remember(site.id, categoryId) { mutableStateOf<String?>(null) }
    val gridState = rememberLazyGridState()

    LaunchedEffect(site.id) {
        categories = withContext(Dispatchers.IO) {
            runCatching { CatalogProviders.provider(site.kind)?.categories(site) }
                .getOrNull().orEmpty()
        }
    }

    LaunchedEffect(site.id, categoryId, reloadTick) {
        loading = true
        error = null
        items = emptyList()
        page = 0
        hasMore = false
        val provider = CatalogProviders.provider(site.kind)
        if (provider == null) {
            error = "这个站点类型还没有适配"
            loading = false
            return@LaunchedEffect
        }
        val category = categoryId?.let { id -> flattenCategories(categories).firstOrNull { it.id == id } }
        val data = withContext(Dispatchers.IO) {
            runCatching {
                withTimeoutOrNull(14_000L) {
                    if (category != null) provider.category(site, CatalogCategory(category.id, category.title), 1)
                    else provider.home(site, 1)
                }
            }.getOrNull()
        }
        if (data == null) {
            error = "读取失败"
        } else {
            items = data.items.map { ResourceEntry(site, it) }.filter { it.isGallery }
            page = 1
            hasMore = data.hasMore
        }
        loading = false
    }

    LaunchedEffect(site.id, categoryId, gridState) {
        snapshotFlow { gridState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: -1 }
            .collect { last ->
                if (hasMore && !loading && !loadingMore && !items.isEmpty() && last >= items.size - 7) {
                    loadingMore = true
                    val next = page + 1
                    val provider = CatalogProviders.provider(site.kind)
                    val category = categoryId?.let { id -> flattenCategories(categories).firstOrNull { it.id == id } }
                    val data = withContext(Dispatchers.IO) {
                        runCatching {
                            withTimeoutOrNull(12_000L) {
                                if (category != null && provider != null) {
                                    provider.category(site, CatalogCategory(category.id, category.title), next)
                                } else {
                                    provider?.home(site, next)
                                }
                            }
                        }.getOrNull()
                    }
                    if (data != null) {
                        val known = items.mapTo(mutableSetOf()) { it.id }
                        items = items + data.items.map { ResourceEntry(site, it) }
                            .filter { it.isGallery && known.add(it.id) }
                        page = next
                        hasMore = data.hasMore
                    }
                    loadingMore = false
                }
            }
    }

    Column(modifier.fillMaxSize()) {
        if (sources.size > 1) {
            LazyRow(
                contentPadding = PaddingValues(horizontal = LumaSpace.page),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                modifier = Modifier.padding(bottom = 6.dp),
            ) {
                items(sources.size) { index ->
                    val source = sources[index]
                    ResourceStudioChip(source.name, selected = source.id == site.id) {
                        siteId = source.id
                        categoryId = null
                    }
                }
            }
        }
        Row(
            Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(site.name, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = tokens.text, maxLines = 1)
            Spacer(Modifier.width(6.dp))
            ResourceSiteShapeBadge(ResourceSiteShape.detect(categories))
            Spacer(Modifier.weight(1f))
            Text(
                "分类 ›",
                fontSize = 10.5.sp,
                fontWeight = FontWeight.Medium,
                color = MobileBrand.accentOnLight,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(tokens.surface2)
                    .clickable { onOpenAll(site, categoryId?.let { id -> flattenCategories(categories).firstOrNull { it.id == id } }) }
                    .padding(horizontal = 8.dp, vertical = 4.dp),
            )
        }
        if (categories.isNotEmpty()) {
            LazyRow(
                contentPadding = PaddingValues(horizontal = LumaSpace.page),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                modifier = Modifier.padding(bottom = 6.dp),
            ) {
                item {
                    ResourceStudioChip("全部", selected = categoryId == null) { categoryId = null }
                }
                val flat = flattenCategories(categories).filter { ResourceBucket.of(it) != ResourceBucket.Nav }
                items(flat.size) { index ->
                    val category = flat[index]
                    ResourceStudioChip(category.title, selected = category.id == categoryId) {
                        categoryId = if (category.id == categoryId) null else category.id
                    }
                }
            }
        }
        when {
            loading && items.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                androidx.compose.material3.CircularProgressIndicator(
                    color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(24.dp),
                )
            }
            error != null && items.isEmpty() -> PhoneEmptyState(
                icon = Icons.Outlined.Movie,
                title = "这个站点暂时读不出来",
                message = error ?: "",
                actionTitle = "重新整理",
                onAction = { reloadTick++ },
            )
            items.isEmpty() -> PhoneEmptyState(
                icon = Icons.Outlined.Movie,
                title = "这一档还没有图集",
                message = "换个分类或站点再看看。",
            )
            else -> LazyVerticalGrid(
                columns = GridCells.Fixed(3),
                state = gridState,
                contentPadding = PaddingValues(start = 10.dp, end = 10.dp, top = 6.dp, bottom = 116.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                items(items.size, key = { index -> items[index].id }) { index ->
                    val entry = items[index]
                    ResourcePosterCard(
                        entry = entry,
                        modifier = Modifier.clickable { onOpen(entry) },
                        titleSize = 10,
                    )
                }
                if (loadingMore) {
                    item(span = { GridItemSpan(maxLineSpan) }) {
                        Box(Modifier.fillMaxWidth().padding(vertical = 14.dp), contentAlignment = Alignment.Center) {
                            androidx.compose.material3.CircularProgressIndicator(
                                color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(20.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

/// 女优频道：按拼音首字母分组的跨站人物索引。
@Composable
private fun ResourcePersonIndexContent(
    persons: List<ResourcePersonEntry>,
    loading: Boolean,
    onPick: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (loading && persons.isEmpty()) {
        CinemaPosterSkeletonGrid(rows = 3, columns = 3, modifier = modifier)
        return
    }
    if (persons.isEmpty()) {
        PhoneEmptyState(
            icon = Icons.Outlined.Person,
            title = "还没有人物分类",
            message = "站点分类里没有人物 / 模特栏目，换一批站点再看看。",
        )
        return
    }
    val tokens = Luma.tokens
    val sections = remember(persons) { persons.groupBy { it.initial }.toSortedMap() }
    val listState = rememberLazyListState()
    LazyColumn(modifier.fillMaxSize(), state = listState, contentPadding = PaddingValues(bottom = 116.dp)) {
        item(key = "header") {
            ResourceSectionHeader("女优 / 人物", "${persons.size} 位 · 来自各站分类")
        }
        sections.forEach { (initial, group) ->
            item(key = "section-$initial") {
                Text(
                    initial,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = tokens.text4,
                    modifier = Modifier.padding(start = LumaSpace.page, top = 12.dp, bottom = 6.dp),
                )
            }
            items(group.chunked(3).size, key = { index -> "$initial-$index" }) { index ->
                val row = group.chunked(3)[index]
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page, vertical = 3.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    row.forEach { person ->
                        Row(
                            Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(10.dp))
                                .background(tokens.surface2)
                                .clickable { onPick(person.name) }
                                .padding(horizontal = 10.dp, vertical = 9.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                person.name,
                                fontSize = 12.sp,
                                fontWeight = FontWeight.Medium,
                                color = tokens.text,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            Text("${person.siteCount}", fontSize = 9.5.sp, color = tokens.text4)
                        }
                    }
                    repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
}

/// 筛选抽屉：内容范围 + 全站聚合的分类 / 标签 / 人物 / 厂商 / 地区。
@Composable
private fun ResourceFilterDrawer(
    visible: Boolean,
    kind: ResourceKindFilter,
    taxonomy: ResourceAggregateTaxonomy,
    loading: Boolean,
    onKind: (ResourceKindFilter) -> Unit,
    onPick: (String) -> Unit,
    onRefresh: () -> Unit,
    onClose: () -> Unit,
) {
    if (!visible) return
    val tokens = Luma.tokens
    val scroll = rememberScrollState()
    Box(Modifier.fillMaxSize()) {
        Box(
            Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = 0.42f))
                .clickable { onClose() },
        )
        Column(
            Modifier
                .fillMaxWidth(0.86f)
                .fillMaxHeight()
                .background(tokens.bg)
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    onClick = {},
                ),
        ) {
            Row(
                Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("筛选", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                Spacer(Modifier.weight(1f))
                Text(
                    "完成",
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MobileBrand.accentOnLight,
                    modifier = Modifier.clip(CircleShape).clickable { onClose() }.padding(horizontal = 8.dp, vertical = 4.dp),
                )
            }
            Column(Modifier.fillMaxSize().verticalScroll(scroll)) {
                ResourceDrawerSection("内容范围") {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        ResourceKindFilter.entries.forEach { item ->
                            ResourceStudioChip(item.label, selected = item == kind) { onKind(item) }
                        }
                    }
                }
                if (taxonomy.isEmpty) {
                    ResourceDrawerSection("分类索引") {
                        Text(
                            if (loading) "正在读取各站分类…" else "还没有读到分类，先重新整理一次。",
                            fontSize = 11.sp,
                            color = tokens.text4,
                        )
                        if (!loading) {
                            Spacer(Modifier.height(8.dp))
                            ResourceStudioChip("重新整理") { onRefresh() }
                        }
                    }
                } else {
                    DrawerChipSection("一级分类", taxonomy.level1.take(16), onPick)
                    DrawerChipSection("二级分类", taxonomy.level2.take(16), onPick)
                    DrawerChipSection("热门标签", taxonomy.tags.take(24), onPick)
                    DrawerChipSection("人物", taxonomy.persons.take(16), onPick)
                    DrawerChipSection("厂商", taxonomy.studios.take(12), onPick)
                    DrawerChipSection("地区", taxonomy.regions.take(10), onPick)
                }
                Spacer(Modifier.height(30.dp))
            }
        }
    }
}

@Composable
private fun DrawerChipSection(
    title: String,
    items: List<ResourceTaxonomyItem>,
    onPick: (String) -> Unit,
) {
    if (items.isEmpty()) return
    ResourceDrawerSection(title) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            items.chunked(4).forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    row.forEach { item ->
                        ResourceStudioChip("${item.title} ${item.siteCount}") { onPick(item.title) }
                    }
                }
            }
        }
    }
}

@Composable
private fun ResourceDrawerSection(title: String, content: @Composable () -> Unit) {
    val tokens = Luma.tokens
    Column(Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page, vertical = 9.dp)) {
        Text(title, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = tokens.text3)
        Spacer(Modifier.height(8.dp))
        content()
    }
}

/// 栏目管理：已添加 / 可添加 / 自建关键词栏目。
@Composable
private fun ResourceChannelManager(
    visible: Boolean,
    channels: List<Pair<String, String>>,
    activeKey: String,
    addable: List<ResourceChannel>,
    onSelect: (String) -> Unit,
    onRemove: (String) -> Unit,
    onAdd: (String) -> Unit,
    onAddCustom: (String) -> Unit,
    onClose: () -> Unit,
) {
    if (!visible) return
    val tokens = Luma.tokens
    var text by remember { mutableStateOf("") }
    Box(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.42f)).clickable { onClose() })
        Column(
            Modifier
                .fillMaxWidth(0.86f)
                .fillMaxHeight()
                .align(Alignment.CenterEnd)
                .background(tokens.bg)
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    onClick = {},
                ),
        ) {
            Row(
                Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text("我的栏目", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                Spacer(Modifier.weight(1f))
                Text(
                    "完成",
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MobileBrand.accentOnLight,
                    modifier = Modifier.clip(CircleShape).clickable { onClose() }.padding(horizontal = 8.dp, vertical = 4.dp),
                )
            }
            LazyColumn(
                Modifier.weight(1f),
                contentPadding = PaddingValues(bottom = 30.dp),
            ) {
                item(key = "saved-header") {
                    ResourceSectionHeader("已添加", "${channels.size} 个 · 点右侧移除")
                }
                items(channels.size, key = { index -> "saved-${channels[index].first}" }) { index ->
                    val (key, title) = channels[index]
                    ResourceChannelRow(
                        title = title,
                        detail = when {
                            key.startsWith("kw:") -> "自建栏目"
                            key.startsWith("ex:") -> "跨站汇总"
                            else -> "系统栏目"
                        },
                        trailing = "移除",
                        highlighted = key == activeKey,
                        onTitle = {
                            onSelect(key)
                        },
                        onTrailing = { onRemove(key) },
                    )
                }
                item(key = "addable-header") {
                    Column(Modifier.padding(top = 14.dp)) {
                        ResourceSectionHeader("可添加", "${addable.size} 个")
                    }
                }
                items(addable.size, key = { index -> "add-${addable[index].key}" }) { index ->
                    val channel = addable[index]
                    ResourceChannelRow(
                        title = channel.key,
                        detail = channel.keyword?.let { "跨站汇总「$it」" } ?: "系统栏目",
                        trailing = "添加",
                        highlighted = false,
                        onTitle = { onAdd(channel.key) },
                        onTrailing = { onAdd(channel.key) },
                    )
                }
                item(key = "custom") {
                    Column(Modifier.padding(horizontal = LumaSpace.page, vertical = 12.dp)) {
                        Text("自建栏目", fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = tokens.text3)
                        Spacer(Modifier.height(8.dp))
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(tokens.surface2)
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Box(Modifier.weight(1f)) {
                                if (text.isEmpty()) {
                                    Text("输入关键词，如「黑丝」", fontSize = 12.sp, color = tokens.text4)
                                }
                                BasicTextField(
                                    value = text,
                                    onValueChange = { text = it },
                                    singleLine = true,
                                    textStyle = TextStyle(fontSize = 12.sp, color = tokens.text),
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                            Spacer(Modifier.width(8.dp))
                            Text(
                                "添加",
                                fontSize = 11.5.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = MobileBrand.accentOnLight,
                                modifier = Modifier.clip(CircleShape).clickable {
                                    onAddCustom(text)
                                    text = ""
                                }.padding(horizontal = 6.dp, vertical = 3.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ResourceChannelRow(
    title: String,
    detail: String,
    trailing: String,
    highlighted: Boolean,
    onTitle: () -> Unit,
    onTrailing: () -> Unit,
) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page, vertical = 4.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(if (highlighted) tokens.surface2 else Color.Transparent)
            .padding(horizontal = 10.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f).clickable { onTitle() }) {
            Text(
                title,
                fontSize = 13.sp,
                fontWeight = if (highlighted) FontWeight.SemiBold else FontWeight.Medium,
                color = tokens.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(detail, fontSize = 9.5.sp, color = tokens.text4, maxLines = 1)
        }
        Text(
            trailing,
            fontSize = 11.sp,
            fontWeight = FontWeight.Medium,
            color = MobileBrand.accentOnLight,
            modifier = Modifier.clip(CircleShape).clickable { onTrailing() }.padding(horizontal = 6.dp, vertical = 3.dp),
        )
    }
}