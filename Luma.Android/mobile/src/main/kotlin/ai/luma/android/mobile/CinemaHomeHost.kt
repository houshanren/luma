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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.CatalogCategory
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogPage
import ai.luma.android.core.CatalogProviders
import ai.luma.android.core.CatalogSource
import ai.luma.android.core.TMDbPerson
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.time.LocalDate

/// 安卓手机影院：iPhone `PhoneCinemaView` 的完整移植。
/// 顶栏（菜单 / 频道 / 搜索 / 全部频道）+ 首页竖滑 + 推荐编排 + 频道配方 + 筛选抽屉 + 频道面板。
@Composable
fun CinemaScreen(app: LumaApp) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val prefs = remember { CinemaPrefs(context) }
    val heatStore = remember { CinemaHeatStore(context) }
    val releaseDates = remember { CinemaReleaseDates(context) }

    val sources = remember(app.sources, app.localSources, app.cinemaSourceVersion) {
        app.cinemaSources.filter { it.isEnabled }.map { CatalogSource.fromHost(it) }
    }
    val sourcesKey = sources.joinToString("|") { "${it.id}:${it.kind}" }

    var category by remember { mutableStateOf(CinemaPrefs.feedKey) }
    var channels by remember { mutableStateOf(prefs.channels()) }
    var rails by remember { mutableStateOf<List<CinemaRail>>(emptyList()) }
    var sections by remember { mutableStateOf<List<CinemaRail>>(emptyList()) }
    var categories by remember { mutableStateOf<List<CatalogCategory>>(emptyList()) }
    var categoryTitles by remember { mutableStateOf<List<String>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }
    var heat by remember { mutableStateOf(CinemaHeatData()) }
    var searchWords by remember { mutableStateOf(prefs.searchHistory()) }
    var resume by remember { mutableStateOf(app.trailEntries.filter { it.kind != "live" }.take(6)) }

    var route by remember { mutableStateOf<CinemaRoute>(CinemaRoute.Home) }
    var managing by remember { mutableStateOf(false) }
    var filterOpen by remember { mutableStateOf(false) }
    var filterResults by remember { mutableStateOf<List<CinemaCard>>(emptyList()) }
    var filterLoading by remember { mutableStateOf(false) }
    var filterStat by remember { mutableStateOf("") }
    var channelsOpen by remember { mutableStateOf(false) }
    var searchOpen by remember { mutableStateOf(false) }

    var query by remember { mutableStateOf("") }
    var searching by remember { mutableStateOf(false) }
    var results by remember { mutableStateOf<List<Pair<CatalogSource, CatalogItem>>>(emptyList()) }
    var people by remember { mutableStateOf<List<TMDbPerson>>(emptyList()) }

    // 筛选：地区 / 类型 / 年份 / 必看走「起草 → 完成」，来源即时生效（与 iOS 一致）。
    var draftRegion by remember { mutableStateOf("全部") }
    var draftGenre by remember { mutableStateOf("全部") }
    var draftYear by remember { mutableStateOf("全部") }
    var draftMust by remember { mutableStateOf<String?>(null) }
    var appliedRegion by remember { mutableStateOf("全部") }
    var appliedGenre by remember { mutableStateOf("全部") }
    var appliedYear by remember { mutableStateOf("全部") }
    var appliedMust by remember { mutableStateOf<String?>(null) }
    var sourceFilterID by remember { mutableStateOf<String?>(null) }
    var sort by remember { mutableStateOf(prefs.sort) }
    var density by remember { mutableStateOf(prefs.density) }
    var heatDay by remember { mutableStateOf<LocalDate?>(null) }
    var shortTopic by remember { mutableStateOf("全部") }
    var shuffleSeeds by remember { mutableStateOf<Map<CinemaRailKind, Int>>(emptyMap()) }
    var paging by remember { mutableStateOf<Set<String>>(emptySet()) }
    var dateTick by remember { mutableStateOf(0) }

    val syncedAt = remember { mutableMapOf<String, Long>() }
    val channelCache = remember { mutableMapOf<String, List<CinemaRail>>() }
    var loadToken by remember { mutableStateOf(0) }

    val channelPairs = remember(channels) { cinemaChannelPairs(channels) }

    LaunchedEffect(channelPairs, category) {
        if (channelPairs.none { it.first == category }) {
            category = CinemaPrefs.feedKey
            prefs.category = category
        }
    }
    LaunchedEffect(app.trailEntries) {
        resume = app.trailEntries.filter { it.kind != "live" }.take(6)
    }

    suspend fun loadCategories() {
        if (sources.isEmpty()) {
            categories = emptyList()
            categoryTitles = emptyList()
            return
        }
        val targets = sources.take(10)
        val gate = Semaphore(4)
        val fetched = coroutineScope {
            targets.map { source ->
                async(Dispatchers.IO) {
                    gate.withPermit {
                        runCatching {
                            withTimeoutOrNull(10_000L) {
                                CatalogProviders.provider(source.kind)?.categories(source).orEmpty()
                            }.orEmpty()
                        }.getOrDefault(emptyList())
                    }
                }
            }.awaitAll()
        }
        val titles = mutableListOf<String>()
        val flat = mutableListOf<CatalogCategory>()
        fetched.forEach { list -> list.forEach { titles += it.title }; flat += flattenCategories(list) }
        categoryTitles = titles.distinct()
        categories = flat
    }

    suspend fun fetchRail(source: CatalogSource): CinemaRail = loadHomeRail(app, context, source)

    suspend fun loadHome(force: Boolean) {
        if (sources.isEmpty()) {
            rails = emptyList()
            loading = false
            return
        }
        val now = System.currentTimeMillis()
        if (!force && rails.isNotEmpty() && now - (syncedAt[CinemaPrefs.allTitle] ?: 0L) < 300_000L) return
        val token = ++loadToken
        loading = rails.all { it.items.isEmpty() }
        val cached = withContext(Dispatchers.IO) {
            sources.associate { it.id to CinemaHomeCache.load(context, it.id) }
        }
        if (rails.map { it.source.id } != sources.map { it.id } || rails.isEmpty()) {
            rails = sources.map { source ->
                val hit = cached[source.id]
                if (hit != null) CinemaRail(source, hit.items, page = hit.page, hasMore = hit.hasMore)
                else CinemaRail(source)
            }
        }
        if (token != loadToken) return
        coroutineScope {
            val gate = Semaphore(4)
            val jobs = sources.map { source -> async { gate.withPermit { fetchRail(source) } } }
            for (job in jobs) {
                val rail = job.await()
                if (token != loadToken) return@coroutineScope
                rails = rails.map { if (it.source.id == rail.source.id) rail else it }
                loading = rails.all { it.items.isEmpty() }
            }
        }
        if (token != loadToken) return
        loading = false
        syncedAt[CinemaPrefs.allTitle] = System.currentTimeMillis()
        syncedAt[CinemaPrefs.feedKey] = System.currentTimeMillis()
    }

    suspend fun fetchSection(
        source: CatalogSource,
        raw: String,
        keyword: String,
        specialKeyword: String?,
    ): CinemaRail = withContext(Dispatchers.IO) {
        val provider = CatalogProviders.provider(source.kind)
            ?: return@withContext CinemaRail(source, error = "这个站点类型还没有适配")
        runCatching {
            withTimeoutOrNull(14_000L) {
                if (specialKeyword != null) {
                    val page = provider.search(source, specialKeyword, 1)
                    return@withTimeoutOrNull CinemaRail(
                        source,
                        page.items.filter { literalHit(it, specialKeyword) }.take(30),
                        page = 1,
                        hasMore = false,
                        keyword = specialKeyword,
                    )
                }
                val tree = runCatching { provider.categories(source) }.getOrDefault(emptyList())
                val match = findCinemaCategory(tree, raw)
                if (match != null) {
                    // 一级分类在部分站点只是壳：父级与子分类各取一页，合并后再按更新时间排。
                    val parent = CatalogCategory(id = match.id, title = match.title)
                    val first = provider.category(source, parent, 1)
                    val children = match.children.take(4)
                    val extra = coroutineScope {
                        children.map { child -> async { runCatching { provider.category(source, child, 1).items }.getOrDefault(emptyList()) } }.awaitAll().flatten()
                    }
                    val merged = (first.items + extra)
                        .distinctBy { it.id }
                        .sortedByDescending { it.publishedAtMs ?: 0L }
                        .take(60)
                    CinemaRail(source, merged, page = 1, hasMore = false, category = match)
                } else {
                    val page = provider.search(source, keyword, 1)
                    CinemaRail(
                        source,
                        page.items.filter { literalHit(it, keyword) },
                        page = page.page,
                        hasMore = page.hasMore,
                        keyword = keyword,
                    )
                }
            }
        }.fold(
            onSuccess = { rail -> rail ?: CinemaRail(source, error = "读取超时") },
            onFailure = { CinemaRail(source, error = it.message ?: "读取失败") },
        )
    }

    suspend fun loadSections(raw: String, force: Boolean) {
        if (sources.isEmpty()) {
            sections = emptyList()
            loading = false
            return
        }
        val now = System.currentTimeMillis()
        if (!force && sections.isNotEmpty() && now - (syncedAt[raw] ?: 0L) < 300_000L) return
        val token = ++loadToken
        loading = true
        val targets = sources.take(10)
        val specialKeyword = prefs.specialChannels.firstOrNull { it.first == raw }?.second
        val keyword = when {
            specialKeyword != null -> specialKeyword
            raw == CinemaChannelKind.ShortPlay.title -> shortTopicKeyword(shortTopic)
            else -> raw
        }
        val gate = Semaphore(4)
        val fetched = coroutineScope {
            targets.map { source ->
                async { gate.withPermit { fetchSection(source, raw, keyword, specialKeyword) } }
            }.awaitAll()
        }
        if (token != loadToken) return
        sections = fetched.filter { it.items.isNotEmpty() }
        channelCache[raw] = sections
        loading = false
        syncedAt[raw] = System.currentTimeMillis()
    }

    suspend fun loadChannel(raw: String, force: Boolean) {
        if (raw == CinemaPrefs.feedKey || raw == CinemaPrefs.allTitle) {
            loadHome(force)
        } else {
            val cached = channelCache[raw]
            if (!force && cached != null) {
                if (sections.map { it.source.id } != cached.map { it.source.id }) sections = cached
            } else if (force && cached == null) {
                // 第一次进这一档：先把上一档的片单撤掉，让骨架顶上来。
                sections = emptyList()
            }
            loadSections(raw, force)
        }
    }

    var lastSourcesKey by remember { mutableStateOf("") }

    LaunchedEffect(sourcesKey, category, shortTopic) {
        val sourcesChanged = lastSourcesKey != sourcesKey
        lastSourcesKey = sourcesKey
        if (sourcesChanged) {
            syncedAt.clear()
            channelCache.clear()
            rails = emptyList()
            sections = emptyList()
            scope.launch { loadCategories() }
            scope.launch {
                heat = heatStore.load(app.clientPrefs.tmdbKey, app.clientPrefs.doubanCookie)
            }
        }
        val force = sourcesChanged ||
            syncedAt[category] == null ||
            (shortTopic != "全部" && category == CinemaChannelKind.ShortPlay.title)
        loadChannel(category, force)
    }

    // 切到「按上映」：按需补 TMDB 上映日期，补完让列表重排。
    LaunchedEffect(sort, category) {
        if (sort == "release" && app.clientPrefs.tmdbKey.isNotBlank()) {
            val pool = (if (category == CinemaPrefs.allTitle || category == CinemaPrefs.feedKey) rails else sections)
                .flatMap { it.items }
            releaseDates.enrich(app.clientPrefs.tmdbKey, pool)
            dateTick++
        }
    }

    fun openCard(card: CinemaCard) {
        val source = card.source
        val item = card.item
        if (source != null && item != null) {
            route = CinemaRoute.Detail(source, item)
            return
        }
        scope.launch {
            val found = searchAll(sources, card.title)
            when {
                found.isEmpty() -> app.showToast("没有找到片源")
                found.size == 1 -> route = CinemaRoute.Detail(found.first().first, found.first().second)
                else -> route = CinemaRoute.Aggregate(card.title, found)
            }
        }
    }

    fun openFiltered(source: CatalogSource, item: CatalogItem) {
        route = CinemaRoute.Detail(source, item)
    }

    fun performSearch(keyword: String, record: Boolean) {
        val text = keyword.trim()
        if (text.isEmpty()) {
            searching = false
            results = emptyList()
            people = emptyList()
            return
        }
        if (record) {
            prefs.recordSearch(text)
            searchWords = prefs.searchHistory()
        }
        searching = true
        scope.launch {
            coroutineScope {
                val titles = async { searchAll(sources, text) }
                val persons = async {
                    val key = app.clientPrefs.tmdbKey
                    if (key.isNotBlank()) TMDbSearch.searchPeople(key, text) else emptyList()
                }
                results = titles.await()
                people = persons.await()
            }
            searching = false
        }
    }

    // 边打边搜：350ms 防抖，只取最后一次输入；提交时才写搜索历史。
    LaunchedEffect(query, searchOpen) {
        if (searchOpen && query.isNotBlank()) {
            delay(350)
            performSearch(query, record = false)
        }
    }

    fun applyMore(rail: CinemaRail, page: CatalogPage) {
        val isCategory = rail.category != null || rail.keyword != null
        val list = if (isCategory) sections else rails
        val index = list.indexOfFirst { it.source.id == rail.source.id }
        if (index < 0) return
        val known = list[index].items.map { it.id }.toSet()
        val fresh = page.items.filterNot { it.id in known }
        val updated = list[index].copy(
            items = list[index].items + fresh,
            page = page.page,
            hasMore = page.hasMore && fresh.isNotEmpty(),
        )
        if (isCategory) {
            sections = list.toMutableList().also { it[index] = updated }
            channelCache[category] = sections
        } else {
            rails = list.toMutableList().also { it[index] = updated }
        }
    }

    fun loadMore(rail: CinemaRail) {
        if (rail.source.id in paging || !rail.hasMore) return
        paging = paging + rail.source.id
        scope.launch {
            val page = withContext(Dispatchers.IO) {
                val provider = CatalogProviders.provider(rail.source.kind) ?: return@withContext null
                runCatching {
                    withTimeoutOrNull(12_000L) {
                        when {
                            rail.category != null -> provider.category(rail.source, rail.category, rail.page + 1)
                            rail.keyword != null -> provider.search(rail.source, rail.keyword, rail.page + 1)
                            else -> provider.home(rail.source, rail.page + 1)
                        }
                    }
                }.getOrNull()
            }
            if (page != null) applyMore(rail, page)
            paging = paging - rail.source.id
        }
    }

    val visibleRails = remember(rails, sourceFilterID) {
        sourceFilterID?.let { id -> rails.filter { it.source.id == id } } ?: rails
    }
    val visibleSections = remember(sections, sourceFilterID) {
        sourceFilterID?.let { id -> sections.filter { it.source.id == id } } ?: sections
    }

    val home = remember(
        visibleRails, heat, resume, searchWords,
    ) {
        CinemaHomeBuilder.build(
            rails = visibleRails,
            douban = heat.douban,
            tmdb = heat.tmdb,
            doubanTop = heat.doubanTop,
            tmdbTop = heat.tmdbTop,
            watched = resume,
            searchWords = searchWords,
        )
    }

    val channelKind = CinemaChannelKind.match(category) ?: CinemaChannelKind.Generic
    val channelHome = remember(
        visibleSections, heat.doubanTop, heatDay, dateTick,
    ) {
        CinemaChannelHomeBuilder.build(
            kind = channelKind,
            cards = CinemaHomeBuilder.aggregateCards(visibleSections),
            doubanTop = heat.doubanTop,
            heatDay = heatDay,
        )
    }

    val regionOptions = remember(categories, rails, sections) {
        CinemaFilterTaxonomy.regionOptions(categories, rails + sections)
    }
    val genreOptions = remember(categories, rails, sections) {
        CinemaFilterTaxonomy.genreOptions(categories, rails + sections)
    }
    val badgeOptions = remember(categories, rails, sections) {
        CinemaFilterTaxonomy.badgeOptions(categories, rails + sections)
    }

    val filterActive = appliedRegion != "全部" || appliedGenre != "全部" ||
        appliedYear != "全部" || appliedMust != null

    suspend fun browseFilterSource(
        source: CatalogSource,
        terms: List<String>,
    ): List<Pair<CatalogSource, CatalogItem>> = withContext(Dispatchers.IO) {
        val provider = CatalogProviders.provider(source.kind) ?: return@withContext emptyList()
        runCatching {
            withTimeoutOrNull(15_000L) {
                val tree = provider.categories(source)
                val matches = flattenCategories(tree)
                    .filter { category -> terms.any { category.title.contains(it, ignoreCase = true) } }
                    .distinctBy { it.id }
                    .take(4)
                val items = mutableListOf<CatalogItem>()
                matches.forEach { category ->
                    val parent = CatalogCategory(id = category.id, title = category.title)
                    items += runCatching { provider.category(source, parent, 1).items }.getOrDefault(emptyList())
                }
                if (items.isEmpty()) {
                    terms.forEach { term ->
                        items += runCatching { provider.search(source, term, 1).items }.getOrDefault(emptyList())
                    }
                }
                items.distinctBy { it.id }
            }
        }.getOrNull().orEmpty().map { source to it }
    }

    suspend fun loadFiltered() {
        if (!filterActive) {
            filterResults = emptyList()
            filterStat = ""
            return
        }
        filterLoading = true
        val year = appliedYear.takeIf { it != "全部" }?.toIntOrNull()
        val terms = listOfNotNull(
            appliedGenre.takeIf { it != "全部" },
            appliedRegion.takeIf { it != "全部" },
            appliedMust,
        )
        val poolSources = sourceFilterID?.let { id -> sources.filter { it.id == id } } ?: sources
        val entries = if (terms.isEmpty()) {
            // 只筛年份：直接用当前已加载的条目，不再发一遍网络。
            (visibleRails + visibleSections).flatMap { rail -> rail.items.map { rail.source to it } }
        } else {
            coroutineScope {
                poolSources.map { source -> async { browseFilterSource(source, terms) } }.awaitAll().flatten()
            }
        }
        val dedup = entries.distinctBy { "${it.first.id}|${it.second.id}" }
        val filtered = if (year == null) dedup else dedup.filter { filterYearOf(it.second, releaseDates) == year }
        filterResults = filtered.map { (source, item) -> item.asCinemaCard(source) }
        filterStat = "${filtered.map { it.first.id }.distinct().size} 个源 · ${filterResults.size} 部"
        filterLoading = false
    }

    LaunchedEffect(
        filterActive, appliedRegion, appliedGenre, appliedYear, appliedMust, sourceFilterID, sourcesKey,
    ) {
        loadFiltered()
    }

    val progress: (CinemaCard) -> String? = { card ->
        val item = card.item
        val source = card.source
        if (item == null || source == null) null else {
            app.trailEntries.firstOrNull { it.kind != "live" && it.sourceID == source.id && it.itemID == item.id }
                ?.let { trail -> if (trail.index > 0) "看至第 ${trail.index + 1} 集" else "已看" }
        }
    }

    BackHandler(enabled = filterOpen) { filterOpen = false }
    BackHandler(enabled = channelsOpen) { channelsOpen = false }
    BackHandler(enabled = searchOpen) { searchOpen = false }
    BackHandler(enabled = route != CinemaRoute.Home) { route = CinemaRoute.Home }

    // 筛选 / 频道面板 / 搜索都是整屏覆盖：和 iOS 一样，把底部胶囊让开。
    LaunchedEffect(filterOpen, channelsOpen, searchOpen) {
        app.immersive = filterOpen || channelsOpen || searchOpen
    }
    DisposableEffect(Unit) { onDispose { app.immersive = false } }

    if (managing) {
        Box(Modifier.fillMaxSize().background(Luma.tokens.bg)) {
            SourceManagePage(app, SourceKind.Cinema) { managing = false }
        }
        return
    }

    Box(Modifier.fillMaxSize().background(Luma.tokens.bg)) {
        when (val current = route) {
            CinemaRoute.Home -> {
                val topBar: @Composable (Boolean) -> Unit = { onImage ->
                    CinemaTopBar(
                        channels = channelPairs,
                        activeKey = category,
                        onImage = onImage,
                        onMenu = {
                            draftRegion = appliedRegion
                            draftGenre = appliedGenre
                            draftYear = appliedYear
                            draftMust = appliedMust
                            filterOpen = true
                        },
                        onSelectChannel = { raw ->
                            if (raw != category) {
                                category = raw
                                prefs.category = raw
                                heatDay = null
                                if (raw != CinemaChannelKind.ShortPlay.title) shortTopic = "全部"
                            }
                        },
                        onSearch = {
                            query = ""
                            results = emptyList()
                            people = emptyList()
                            searchOpen = true
                        },
                        onMore = { channelsOpen = true },
                    )
                }
                if (category == CinemaPrefs.feedKey) {
                    // 首页：整屏竖滑，顶栏压在画面上。
                    Box(Modifier.fillMaxSize()) {
                        CinemaVideoFeed(
                            app = app,
                            items = cinemaMergedItems(visibleRails),
                            onOpenDetail = { source, item -> route = CinemaRoute.Detail(source, item) },
                        )
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .height(150.dp)
                                .background(
                                    Brush.verticalGradient(
                                        listOf(Color.Black.copy(alpha = 0.55f), Color.Transparent),
                                    ),
                                ),
                        )
                        Column(Modifier.fillMaxWidth()) { topBar(true) }
                    }
                } else {
                    Column(Modifier.fillMaxSize()) {
                        topBar(false)
                        when {
                            filterActive -> CinemaFilterResultsPage(
                                cards = filterResults,
                                loading = filterLoading,
                                stat = filterStat,
                                appliedRegion = appliedRegion,
                                appliedGenre = appliedGenre,
                                appliedYear = appliedYear,
                                appliedMust = appliedMust,
                                onClear = {
                                    appliedRegion = "全部"
                                    appliedGenre = "全部"
                                    appliedYear = "全部"
                                    appliedMust = null
                                    draftRegion = "全部"
                                    draftGenre = "全部"
                                    draftYear = "全部"
                                    draftMust = null
                                },
                                progress = progress,
                                onOpen = { card -> openCard(card) },
                            )
                            category == CinemaPrefs.allTitle -> CinemaRecommendPage(
                                home = home,
                                loading = loading,
                                hasSources = sources.isNotEmpty(),
                                compact = density != "roomy",
                                shuffleSeeds = shuffleSeeds,
                                progress = progress,
                                onOpen = { card -> openCard(card) },
                                onOpenSources = { managing = true },
                                onShuffle = { kind ->
                                    shuffleSeeds = shuffleSeeds + (kind to ((shuffleSeeds[kind] ?: 0) + 1))
                                },
                                onRetry = {
                                    scope.launch { loadHome(force = true) }
                                },
                            )
                            else -> CinemaChannelPage(
                                kind = channelKind,
                                home = channelHome,
                                sections = visibleSections,
                                loading = loading,
                                compact = density != "roomy",
                                shortCategory = category == CinemaChannelKind.ShortPlay.title,
                                shortTopics = listOf("全部", "逆袭", "甜宠", "悬疑", "古装", "战神", "家庭"),
                                shortTopic = shortTopic,
                                heatDay = heatDay,
                                sort = sort,
                                releaseDates = releaseDates,
                                paging = paging,
                                progress = progress,
                                onOpen = { card -> openCard(card) },
                                onOpenSource = { source ->
                                    route = CinemaRoute.Browse(source.name, source, null)
                                },
                                onOpenItem = { source, item -> route = CinemaRoute.Detail(source, item) },
                                onLoadMore = { rail -> loadMore(rail) },
                                onPickHeat = { day -> heatDay = day },
                                onPickTopic = { topic -> shortTopic = topic },
                                onSort = { value ->
                                    sort = value
                                    prefs.sort = value
                                },
                                dateTick = dateTick,
                            )
                        }
                    }
                }
            }
            is CinemaRoute.Detail -> CatalogDetailPage(
                app = app,
                source = current.source,
                item = current.item,
                onOpenPerson = { id, name -> route = CinemaRoute.Person(id, name) },
                onBack = { route = CinemaRoute.Home },
            )
            is CinemaRoute.Browse -> CinemaBrowsePage(
                app = app,
                route = current,
                onOpen = { source, item -> route = CinemaRoute.Detail(source, item) },
                onBack = { route = CinemaRoute.Home },
            )
            is CinemaRoute.Hot -> CinemaHotPage(app, current.items, onBack = { route = CinemaRoute.Home }) { source, item ->
                route = CinemaRoute.Detail(source, item)
            }
            is CinemaRoute.Aggregate -> CinemaAggregatePage(
                app = app,
                title = current.title,
                entries = current.entries,
                onBack = { route = CinemaRoute.Home },
                onOpen = { source, item -> route = CinemaRoute.Detail(source, item) },
            )
            is CinemaRoute.Person -> CinemaPersonPage(
                app = app,
                id = current.id,
                name = current.name,
                onBack = { route = CinemaRoute.Home },
                onSearchTitle = { title ->
                    query = title
                    performSearch(title, record = true)
                    route = CinemaRoute.Home
                    searchOpen = true
                },
            )
        }

        CinemaFilterDrawer(
            visible = filterOpen,
            sources = sources,
            regions = regionOptions,
            genres = genreOptions,
            badges = badgeOptions,
            draftRegion = draftRegion,
            draftGenre = draftGenre,
            draftYear = draftYear,
            draftMust = draftMust,
            draftSourceID = sourceFilterID,
            sort = sort,
            onRegion = { draftRegion = it },
            onGenre = { draftGenre = it },
            onYear = { draftYear = it },
            onMust = { draftMust = it },
            onSource = { sourceFilterID = it },
            onSort = { value ->
                sort = value
                prefs.sort = value
            },
            onReset = {
                draftRegion = "全部"
                draftGenre = "全部"
                draftYear = "全部"
                draftMust = null
                sourceFilterID = null
                sort = "latest"
                prefs.sort = "latest"
            },
            onApply = {
                appliedRegion = draftRegion
                appliedGenre = draftGenre
                appliedYear = draftYear
                appliedMust = draftMust
                filterOpen = false
            },
            onClose = { filterOpen = false },
        )

        CinemaChannelManager(
            visible = channelsOpen,
            channels = channels,
            activeKey = category,
            pinned = prefs.pinnedChannels,
            addable = cinemaAddableChannels(channels, prefs.pinnedChannels, prefs.extraChannels, categoryTitles),
            special = prefs.specialChannels,
            density = density,
            onSelect = { name ->
                val key = channelInternalKey(name)
                category = key
                prefs.category = key
                heatDay = null
                if (key != CinemaChannelKind.ShortPlay.title) shortTopic = "全部"
                channelsOpen = false
            },
            onRemove = { name ->
                val next = channels.filterNot { it == name }
                channels = next
                prefs.saveChannels(next)
                if (channelInternalKey(name) == category) {
                    category = CinemaPrefs.feedKey
                    prefs.category = category
                }
            },
            onAdd = { name ->
                val next = channels + name
                channels = next
                prefs.saveChannels(next)
            },
            onDensity = { value ->
                density = value
                prefs.density = value
            },
            onClose = { channelsOpen = false },
        )

        if (searchOpen) {
            BackHandler { searchOpen = false }
            CinemaSearchOverlay(
                query = query,
                onQueryChange = { query = it },
                onSubmit = { performSearch(query, record = true) },
                onClose = { searchOpen = false },
                results = results,
                people = people,
                searching = searching,
                onOpen = { source, item ->
                    searchOpen = false
                    route = CinemaRoute.Detail(source, item)
                },
                onAggregate = { title, entries ->
                    searchOpen = false
                    route = CinemaRoute.Aggregate(title, entries)
                },
                onPerson = { person ->
                    searchOpen = false
                    route = CinemaRoute.Person(person.id, person.name)
                },
            )
        }
    }
}

// MARK: - 筛选结果

@Composable
private fun CinemaFilterResultsPage(
    cards: List<CinemaCard>,
    loading: Boolean,
    stat: String,
    appliedRegion: String,
    appliedGenre: String,
    appliedYear: String,
    appliedMust: String?,
    onClear: () -> Unit,
    progress: (CinemaCard) -> String?,
    onOpen: (CinemaCard) -> Unit,
) {
    val tokens = Luma.tokens
    val terms = listOfNotNull(
        appliedGenre.takeIf { it != "全部" },
        appliedRegion.takeIf { it != "全部" },
        appliedYear.takeIf { it != "全部" },
        appliedMust,
    )
    LazyVerticalGrid(
        columns = GridCells.Fixed(2),
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = 14.dp, end = 14.dp, top = 4.dp, bottom = 116.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item(span = { GridItemSpan(maxLineSpan) }) {
            Column {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("筛选结果", fontSize = 15.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                    Spacer(Modifier.width(6.dp))
                    Text("${cards.size} 部", fontSize = 10.sp, color = tokens.text4)
                    Spacer(Modifier.weight(1f))
                    Text(
                        "清除",
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Medium,
                        color = MobileBrand.accentOnLight,
                        modifier = Modifier.clip(CircleShape).clickable { onClear() }.padding(horizontal = 6.dp, vertical = 4.dp),
                    )
                }
                if (terms.isNotEmpty()) {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(top = 6.dp),
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        terms.forEach { term ->
                            Text(
                                term,
                                fontSize = 9.5.sp,
                                fontWeight = FontWeight.Medium,
                                color = accentsForTerm(),
                                modifier = Modifier
                                    .clip(CircleShape)
                                    .background(MobileBrand.gold.copy(alpha = 0.12f))
                                    .padding(horizontal = 7.dp, vertical = 3.dp),
                            )
                        }
                    }
                }
                if (stat.isNotBlank()) {
                    Text(
                        stat,
                        fontSize = 9.sp,
                        color = tokens.text4,
                        modifier = Modifier.padding(top = 4.dp),
                    )
                }
            }
        }
        when {
            loading && cards.isEmpty() -> item(span = { GridItemSpan(maxLineSpan) }) {
                CinemaCenteredLoading("正在按条件刷新…")
            }
            cards.isEmpty() -> item(span = { GridItemSpan(maxLineSpan) }) {
                PhoneEmptyState(
                    icon = Icons.Outlined.Movie,
                    title = "这组条件没有结果",
                    message = if (appliedYear == "全部") "站点分类里没有对得上的词，换个条件或减少几项。"
                    else "没查到上映年是 $appliedYear 的条目，换个年份或减少几项。",
                    actionTitle = "清除条件",
                    onAction = onClear,
                )
            }
            else -> items(cards.size) { index ->
                val card = cards[index]
                CinemaPosterCard(
                    card = card,
                    progressText = progress(card),
                    titleSize = 11,
                    modifier = Modifier.clickable { onOpen(card) },
                )
            }
        }
    }
}

@Composable
private fun accentsForTerm(): Color = if (Luma.tokens.isDark) MobileBrand.accentOnDark else MobileBrand.accentOnLight

// MARK: - 工具

internal fun cinemaChannelPairs(saved: List<String>): List<Pair<String, String>> {
    val list = mutableListOf(CinemaPrefs.feedKey to CinemaPrefs.feedTitle, CinemaPrefs.allTitle to "推荐")
    saved.forEach { name ->
        val key = channelInternalKey(name)
        if (list.none { it.first == key }) list += key to channelDisplayTitle(key)
    }
    return list
}

internal fun flattenCategories(list: List<CatalogCategory>): List<CatalogCategory> =
    list.flatMap { listOf(it) + flattenCategories(it.children) }

internal fun cinemaMergedItems(rails: List<CinemaRail>): List<MergedItem> {
    val buckets = linkedMapOf<String, MutableList<Pair<CatalogSource, CatalogItem>>>()
    rails.forEach { rail ->
        rail.items.forEach { item ->
            buckets.getOrPut(CinemaKey.of(item.title)) { mutableListOf() } += rail.source to item
        }
    }
    return buckets.values
        .map { MergedItem(it.toList()) }
        .sortedWith(
            compareByDescending<MergedItem> { it.sourceCount }
                .thenByDescending { it.latest ?: 0L },
        )
}

/// 频道词 → 站点分类。优先级：精确 > 别名 > 前缀 > 包含；同分取更短的站点名。
internal fun findCinemaCategory(categories: List<CatalogCategory>, title: String): CatalogCategory? {
    val flat = flattenCategories(categories)
    val aliases = CinemaChannelKind.match(title)?.aliases.orEmpty()
    var best: CatalogCategory? = null
    var bestScore = 0
    flat.forEach { candidate ->
        val score = categoryMatchScore(candidate.title, title, aliases)
        if (score <= 0) return@forEach
        if (score > bestScore || (score == bestScore && candidate.title.length < (best?.title?.length ?: Int.MAX_VALUE))) {
            best = candidate
            bestScore = score
        }
    }
    return best
}

private fun categoryMatchScore(candidate: String, channel: String, aliases: List<String>): Int {
    if (candidate == channel) return 400
    if (aliases.contains(candidate)) return 360
    aliases.forEach { alias ->
        if (candidate.startsWith(alias)) return 300 - minOf(20, candidate.length - alias.length)
        if (alias.startsWith(candidate)) return 280 - minOf(20, alias.length - candidate.length)
        if (candidate.contains(alias)) return 220
    }
    return 0
}

internal fun literalHit(item: CatalogItem, keyword: String): Boolean =
    (item.title + " " + item.remark).contains(keyword, ignoreCase = true)

internal fun shortTopicKeyword(topic: String): String = if (topic == "全部") "短剧" else topic

/// 条目的上映年：优先 TMDB 补的日期，其次片名 / 备注里那个四位年份。
internal fun filterYearOf(item: CatalogItem, releaseDates: CinemaReleaseDates): Int? {
    releaseDates.dateFor(item.title)?.let { ms ->
        return java.time.Instant.ofEpochMilli(ms).atZone(java.time.ZoneId.systemDefault()).year
    }
    return CinemaKey.year(item.title) ?: CinemaKey.year(item.remark)
}

/// TMDB 只通过对象访问，避免和 core 里的 `TMDb` 重名。
private object TMDbSearch {
    suspend fun searchPeople(apiKey: String, query: String): List<TMDbPerson> =
        ai.luma.android.core.TMDb.searchPeople(apiKey, query)
}