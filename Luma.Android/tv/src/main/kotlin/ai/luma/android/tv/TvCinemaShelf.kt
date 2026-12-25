package ai.luma.android.tv

import ai.luma.android.core.HostSession
import ai.luma.android.tv.cinema.BoxOfficeItem
import ai.luma.android.tv.cinema.CinemaBlock
import ai.luma.android.tv.cinema.CinemaCard
import ai.luma.android.tv.cinema.CinemaChannel
import ai.luma.android.tv.cinema.CinemaChart
import ai.luma.android.tv.cinema.CinemaChartItem
import ai.luma.android.tv.cinema.CinemaFilter
import ai.luma.android.tv.cinema.CinemaFilters
import ai.luma.android.tv.cinema.CinemaHome
import ai.luma.android.tv.cinema.CinemaKind
import ai.luma.android.tv.cinema.CinemaLayout
import ai.luma.android.tv.cinema.CinemaOrder
import ai.luma.android.tv.cinema.CinemaRailKind
import ai.luma.android.tv.cinema.SpotlightStyle
import ai.luma.android.tv.cinema.TvCinemaCacheStore
import ai.luma.android.tv.cinema.TvBoxOffice
import ai.luma.android.tv.cinema.TvCinemaCharts
import ai.luma.android.tv.cinema.TvCinemaProgressStore
import ai.luma.android.tv.cinema.TvCinemaRepository
import ai.luma.android.tv.cinema.TvCinemaUpdateStore
import ai.luma.android.tv.cinema.TvDouban
import ai.luma.android.tv.cinema.TvTmdbPeople
import ai.luma.android.tv.cinema.metaCard
import ai.luma.android.tv.data.TvPrefs
import ai.luma.android.tv.settings.meClickable
import ai.luma.android.tv.theme.LocalTvPalette
import android.content.Context
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/// TV 影院主界面：推荐页走「Hero + 横排片单」，分类页走海报栅格。
/// 焦点自己管（`rowIndex / colIndex`），不依赖 Compose 的焦点搜索——
/// 这台 Z9X 的遥控器要明确的上下左右，嵌套 LazyRow 的自动搜索时常丢键。
@Composable
internal fun TvCinemaShelf(
    section: TvSection,
    session: HostSession?,
    firstFocus: FocusRequester,
    onUpToTabs: () -> Unit = {},
    /// 顶栏「聚焦即切栏目」：聚焦切过来的栏目不再把焦点抢进片单，用户能继续左右走 tab。
    autoSwitchOnFocus: Boolean = false,
    /// 每 +1 表示「从顶栏按 OK 进内容区」：等这轮加载结束后把焦点落到片单上。
    focusContentSignal: Int = 0,
    /// 播放层是否占屏：主壳据此收起顶栏 / 侧栏，进来就是全屏。
    onPlayerActive: (Boolean) -> Unit = {},
    /// 顶栏左端「频道」入口：每 +1 打开一次频道面板。
    channelsSignal: Int = 0,
    /// 顶栏「筛选」入口：每 +1 打开一次筛选面板。
    filtersSignal: Int = 0,
    /// 四个面板互斥：顶栏打开别的面板（源 / 搜索）时 +1，这里把自己这两个抽屉收掉。
    dismissSignal: Int = 0,
    /// 当前栏目筛选摘要（null = 没筛）：顶栏筛选按钮上的小角标就靠它，
    /// 不再在片单上方单独占一行「已筛选 · 地区 …」。
    onFilterSummary: (String?) -> Unit = {},
    /// 顶栏长按「筛选」：清空当前栏目的筛选，每 +1 生效一次。
    clearFilterSignal: Int = 0,
    /// 外部（搜索 / 记录）要求立刻打开一部片：每 +1 消费一次深链。
    openSignal: Int = 0,
    /// 「我的 › 影院源」改完源配置：每 +1 重新拉一次片单。
    sourcesSignal: Int = 0,
    /// 追剧巡检跑完一轮：每 +1 让首页「追剧更新」那一行重读一次本机结果。
    updateSignal: Int = 0,
    /// 详情 / 人物页是否占屏：主壳据此把顶栏与侧栏收掉（详情自己带返回提示）。
    onDetailActive: (Boolean) -> Unit = {},
    /// 频道 / 筛选抽屉是否打开：主壳据此把菜单键让给抽屉（否则会被「我的」抢走）。
    onOverlayActive: (Boolean) -> Unit = {},
    /// 哪个顶栏入口正开着抽屉：1 频道 / 2 筛选 / null 没有。
    /// 顶栏据此把「激活」钉在那颗入口上，别让下面的栏目看起来还亮着。
    onOverlayEntry: (Int?) -> Unit = {},
    /// 焦点中枢：抽屉开合与还原统一走它。
    focusHub: TvFocusHub = remember { TvFocusHub() },
    /// 当前顶栏栏目与改栏目回调：频道面板直接改这里，改完立即生效。
    tabs: List<TvSection> = TvSection.cinemaDefault,
    onTabsChange: (List<TvSection>) -> Unit = {},
    onPickSection: (TvSection) -> Unit = {},
    /// 顶栏是浮层时（「顶栏」排布）列表页需要让出的高度；详情页不传，直接铺满。
    topInset: androidx.compose.ui.unit.Dp = 0.dp,
    /// 每 +1 让详情页把焦点抢回去：详情页上关掉「我的」后顶栏（头像）不在屏上，无处还焦点。
    detailRefocus: Int = 0,
    /// 详情退到空栈时问一句：是不是从搜索点进来的（要回搜索页）。
    /// 回搜索时内容区不能再抢焦点，否则会和搜索页同时要焦点。
    onDetailClosed: () -> Boolean = { false },
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val prefs = remember(context) { TvPrefs(context) }
    val repo = remember(session) { TvCinemaRepository(context, session) }
    val people = remember(context) { TvTmdbPeople(context) }
    val douban = remember(context) { TvDouban(context) }
    val chartSource = remember(context) { TvCinemaCharts(context) }
    val boxOfficeSource = remember(context) { TvBoxOffice(context) }
    val channel = remember(section) { section.toCinemaChannel() }
    // 「去其它源找 / 同站热播」的全站找源连点保护：上一次没回来前不再叠请求。
    val openingTitle = remember { java.util.concurrent.atomic.AtomicBoolean(false) }

    // 切换栏目时先把上一次的结果直接铺上（内存 → 磁盘 → 网络），
    // 不再每次都从空屏 + 加载中开始：这是「切 tab 要丝滑」的核心。
    var home by remember(channel) { mutableStateOf(TvCinemaMemory.home(channel)) }
    // 补齐进度（``ch:栏目`` / ``type:分类``）与「是否补完」存在 TvCinemaMemory 里，切栏不丢。
    var cards by remember(channel) { mutableStateOf(TvCinemaMemory.cards(channel)) }

    // 后台补齐协程挂在页面自己的 scope 上，不绑 channel：
    // 用户切去别的 tab，这一栏照样慢慢拉完，结果先进内存 / 磁盘，切回来直接铺。
    val fillScope = rememberCoroutineScope()
    val fillJobs = remember { mutableMapOf<String, kotlinx.coroutines.Job>() }
    val activeChannel = rememberUpdatedState(channel)
    val cacheStore = remember(context) { TvCinemaCacheStore(context) }
    // 补齐协程可能跨过多次切栏再回来：始终用最新的 cards 状态写入，别写到已经废弃的那份。
    val applyFilled = rememberUpdatedState<(CinemaChannel, List<CinemaCard>) -> Unit> { target, list ->
        if (activeChannel.value == target) cards = list
    }

    /// 把这一栏从第 2 页往后补齐（最多到 FILL_MAX_PAGE）：
    /// 不去改当前屏幕，只把结果并进内存缓存；用户还停在这一栏时同步刷新列表。
    fun fillChannel(target: CinemaChannel) {
        if (target == CinemaChannel.Recommend) return
        val key = "ch:${target.name}"
        if (TvCinemaMemory.isFillComplete(key) || fillJobs.containsKey(key)) return
        fillJobs[key] = fillScope.launch {
            try {
                var page = TvCinemaMemory.nextFillPage(key)
                while (page <= FILL_MAX_PAGE) {
                    // 内存里连第一页都没有（首轮被切走取消了）：补齐从第 1 页接手。
                    val at = if (TvCinemaMemory.cards(target).isEmpty()) 1 else page
                    val more = runCatching {
                        repo.channelPage(target, at, CinemaFilter(), background = true)
                    }.getOrNull().orEmpty()
                    if (more.isEmpty()) {
                        TvCinemaMemory.markFillComplete(key)
                        break
                    }
                    val merged = mergeCards(more, TvCinemaMemory.cards(target))
                    TvCinemaMemory.putCards(target, merged)
                    TvCinemaCounts.put(target, merged.size)
                    // 磁盘只留前 900 条：再多读写会把 2G 机器拖慢。
                    // 序列化在 IO 线程做：补齐协程跑在主线程，900 条卡片的 JSON 会卡住整屏渲染。
                    runCatching {
                        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                            cacheStore.saveChannel(target, merged.take(900))
                        }
                    }
                    TvCinemaMemory.setNextFillPage(key, at + 1)
                    applyFilled.value(target, merged)
                    page = at + 1
                    // 页间间隔：给交互请求让路，别把十源并发排满。
                    delay(800)
                }
                if (page > FILL_MAX_PAGE) TvCinemaMemory.markFillComplete(key)
            } finally {
                fillJobs.remove(key)
            }
        }
    }
    // 切栏目 = 立刻关掉上一栏：补齐协程一律取消，不许在后台继续跑。
    // 之前这些补齐任务故意跨栏继续，切到 D 后 C 还在拉、tab 上的跑马灯也还亮着，
    // 看起来就像两个栏目同时激活，还白占连接。
    LaunchedEffect(channel) {
        val keep = "ch:${channel.name}"
        fillJobs.entries.toList().forEach { (key, job) ->
            if (key != keep) {
                job.cancel()
                fillJobs.remove(key)
            }
        }
    }
    // 榜单 / 院线 / 结构锁都从栏目级内存缓存里取：切走再回来必须原样铺。
    // 以前每次回来都是空列表，先少几行、榜单到了再插回去，整页跟着跳一下。
    var charts by remember(channel) { mutableStateOf(TvCinemaMemory.charts(channel)) }
    /// 院线看板（只在电影栏目）：豆瓣「正在热映」的真实在映清单。
    /// 拉不到就退回「最近上线」——不拿资源站的上传时间冒充院线。
    var boxOffice by remember(channel) { mutableStateOf(TvCinemaMemory.boxOffice(channel)) }
    /// 院线这一轮拉完了没有。结构锁要等它：否则先锁成「退回最近上线」那一行，
    /// 真实的三行院线永远插不进来（锁定之后只换同 key 的块，不新增）。
    var boxOfficeSettled by remember(channel) {
        mutableStateOf(channel != CinemaChannel.Movie || boxOffice.isNotEmpty())
    }
    /// 榜单这一轮拉完了没有（成功 / 失败 / 超时都算）。
    /// 首屏结构要等它落定再锁，否则榜位会晚一步插进来，把下面的行整体推下去。
    var chartsSettled by remember(channel) { mutableStateOf(charts.isNotEmpty()) }
    /// 结构锁：第一次完整渲染时的块清单。之后只允许同 key 的块换内容，不再增删改序。
    var lockedBlocks by remember(channel) { mutableStateOf(TvCinemaMemory.blocks(channel)) }
    /// 行尾「查看全部」：非空时盖住杂志页，整页铺这一行能匹配到的完整条目，返回键退出。
    /// 数据先用手上已有的片池铺满（不闪骨架、不再整站重抓），滚动到底再顺带补下一页。
    var seeAllRow by remember(channel) { mutableStateOf<CinemaSeeAllRow?>(null) }
    var seeAllCards by remember(channel) { mutableStateOf<List<CinemaCard>>(emptyList()) }
    val seeAllCursor = remember(channel) { CinemaGridCursor() }
    /// 「查看全部」翻页：推荐页的行来自源站首页首屏，只有继续翻源站首页才会真的变长。
    /// 翻到的片单独放一份，不并进栏目的 `cards`——否则顶栏角标会跟着被撑大。
    var seeAllExtra by remember(channel) { mutableStateOf<List<CinemaCard>>(emptyList()) }
    var seeAllPage by remember(channel) { mutableIntStateOf(1) }
    var seeAllLoading by remember(channel) { mutableStateOf(false) }
    var seeAllEnd by remember(channel) { mutableStateOf(false) }
    var loading by remember(channel) { mutableStateOf(home == null && cards.isEmpty()) }
    /// 骨架屏晚 250ms 再出现：磁盘缓存 / 首条源常常在这之前就回来了，
    /// 先闪一下全屏骨架 + 胶片轮再换成海报，是最难看的那种「假加载」。
    var skeletonShown by remember(channel) { mutableStateOf(false) }
    LaunchedEffect(loading, channel) {
        if (!loading) {
            skeletonShown = false
            return@LaunchedEffect
        }
        delay(250)
        if (loading) skeletonShown = true
    }
    /// 聚合进度（已完成源数 / 总源数），骨架屏和「正在补充」提示都用它。
    /// 带筛选的补齐是否在跑：片少是常态，这时不能弹「片单还是空的」。
    var filling by remember(channel) { mutableStateOf(false) }

    // 已看进度：按归并后的片名 key 索引，卡片底部画进度条、第二行标「看到 x%」。
    val progressStore = remember(context) { TvCinemaProgressStore(context) }
    var watched by remember { mutableStateOf<Map<String, Float>>(emptyMap()) }
    var progressTick by remember { mutableIntStateOf(0) }
    // 追剧更新：本机存的是「上次已知集数」与巡检得到的最新集数，这一行直接读它。
    // 首次组合就同步读一次：结构锁只按 key 换内容，事后插一行会把下面的行整体推下去。
    val updateStore = remember(context) { TvCinemaUpdateStore(context) }
    var updateCards by remember(channel) {
        mutableStateOf(
            if (channel == CinemaChannel.Recommend) {
                updateStore.all().map { it.toCard() }.take(12)
            } else {
                emptyList()
            },
        )
    }
    var error by remember(channel) { mutableStateOf<String?>(null) }
    var page by remember(channel) { mutableIntStateOf(1) }
    var loadingMore by remember(channel) { mutableStateOf(false) }
    // 详情 / 人物作品页的返回栈：作品列表点进详情后，返回先回列表，再回原详情。
    var routes by remember { mutableStateOf<List<TvCinemaRoute>>(emptyList()) }
    // 杂志页 / 分类栅格的光标也放在这一层：详情页打开时下面的内容区会整段卸载，
    // 光标要是只记在内容区内部，返回后就会掉回第一张。按栏目各记一份。
    val mosaicCursor = remember(channel) { CinemaMosaicCursor() }
    val gridCursor = remember(channel) { CinemaGridCursor() }
    /// 整页榜单（榜单行尾「查看全部」）：非空时盖住杂志页，返回键退出。
    var chartOpen by remember(channel) { mutableStateOf<CinemaChart?>(null) }
    val chartCursor = remember(channel) { CinemaGridCursor() }

    // 冷启动落点：上次退出时正停在某部片的详情页，重启后直接回到这一页。
    // 只恢复一次；spotReady 之前不许写回 —— 首次组合的 routes 还是空栈，
    // 先写回就会把「上次在看的那部片」擦掉。
    var spotReady by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (!spotReady) {
            val spot = cacheStore.loadSpot()
            when {
                spot == null -> Unit
                // 栏目对不上（换过形态 / 手动改过栏目）：这条落点已经不作数，清掉。
                spot.section != section.name -> cacheStore.clearSpot()
                else -> routes = listOf(TvCinemaRoute.Detail(spot.card))
            }
            spotReady = true
        }
    }
    // 详情栈一变就落盘：栈底那部片就是「上次在看的那部」；退回片单（栈空）就清掉，
    // 下次才真的落回片单与那张海报，而不是又打开一部老片。
    LaunchedEffect(routes, spotReady, section) {
        if (!spotReady) return@LaunchedEffect
        val root = routes.filterIsInstance<TvCinemaRoute.Detail>().firstOrNull()?.card
        if (root == null) {
            cacheStore.clearSpot()
        } else {
            cacheStore.saveSpot(section.name, root)
            // 栏目也随手落一次：原来只靠 ON_STOP 写，「确定退出」会在 300ms 后杀进程，可能漏。
            prefs.cinemaSection = section.name
        }
    }

    // 栏目光标落盘：关机 / 强杀后重启，落回上次停的那一张，而不是第一张。
    // 栅格存「序号|卡片 key」：片单刷新后 key 还在就按 key 定位，片没了才退回序号。
    var gridSpotApplied by remember(channel) { mutableStateOf(false) }
    LaunchedEffect(channel, cards.size) {
        if (gridSpotApplied || cards.isEmpty()) return@LaunchedEffect
        val saved = prefs.cinemaCursor("grid.${channel.name}")
        if (saved.isNotBlank()) {
            val index = saved.substringBefore('|').toIntOrNull() ?: 0
            val key = saved.substringAfter('|', "")
            val byKey = if (key.isBlank()) -1 else cards.indexOfFirst { it.key == key }
            gridCursor.indexState.intValue =
                (if (byKey >= 0) byKey else index).coerceIn(0, cards.lastIndex)
        }
        gridSpotApplied = true
    }
    // 光标停稳 500ms 再写：方向键连按时不逐格写盘，也不让首帧的空片单覆盖已存记录。
    LaunchedEffect(channel, gridCursor.indexState.intValue, cards.size, gridSpotApplied) {
        if (!gridSpotApplied || cards.isEmpty()) return@LaunchedEffect
        delay(500)
        val index = gridCursor.indexState.intValue.coerceIn(0, cards.lastIndex)
        prefs.saveCinemaCursor("grid.${channel.name}", "$index|${cards.getOrNull(index)?.key.orEmpty()}")
    }
    // 杂志页光标：串存「块|块内序号|周历第几天|主推轮换序号」，各栏目一份。
    LaunchedEffect(channel) {
        val saved = prefs.cinemaCursor("mosaic.${channel.name}")
        if (saved.isNotBlank()) {
            val parts = saved.split(',')
            parts.getOrNull(0)?.toIntOrNull()?.let { mosaicCursor.rowState.intValue = it.coerceAtLeast(0) }
            parts.getOrNull(1)?.toIntOrNull()?.let { mosaicCursor.colState.intValue = it.coerceAtLeast(0) }
            parts.getOrNull(2)?.toIntOrNull()?.let { mosaicCursor.dayState.intValue = it.coerceAtLeast(0) }
            parts.getOrNull(3)?.toIntOrNull()?.let { mosaicCursor.turnState.intValue = it.coerceAtLeast(0) }
        }
    }
    LaunchedEffect(
        channel,
        home != null,
        mosaicCursor.rowState.intValue,
        mosaicCursor.colState.intValue,
        mosaicCursor.dayState.intValue,
        mosaicCursor.turnState.intValue,
    ) {
        if (home == null) return@LaunchedEffect
        delay(500)
        prefs.saveCinemaCursor(
            "mosaic.${channel.name}",
            listOf(
                mosaicCursor.rowState.intValue,
                mosaicCursor.colState.intValue,
                mosaicCursor.dayState.intValue,
                mosaicCursor.turnState.intValue,
            ).joinToString(","),
        )
    }

    var reload by remember { mutableIntStateOf(0) }
    // 每个栏目各自记住自己的筛选；「套用到全部」只同步地区 / 年份 / 排序。
    // 落盘：关掉 App 再回来，筛选还在（混存的一部分）。
    val savedFilters = remember { decodeChannelFilters(prefs.cinemaFiltersRaw) }
    val channelFilters = remember {
        mutableStateMapOf<CinemaChannel, CinemaFilter>().apply { putAll(savedFilters.first) }
    }
    var globalFilter by remember { mutableStateOf(savedFilters.second) }

    fun persistFilters() {
        prefs.cinemaFiltersRaw = encodeChannelFilters(channelFilters, globalFilter)
    }

    /// 默认筛选：能筛地区的栏目默认落在「大陆」，一进来就是按地区聚合过的片单；
    /// 推荐 / 体育 / 少儿这类不开放地区的栏目保持「全部」。
    fun defaultFilter(): CinemaFilter =
        CinemaFilter(area = if (channel.regionCapable) DEFAULT_REGION else null)

    var filter by remember(channel) {
        mutableStateOf(
            channelFilters[channel] ?: globalFilter.copy(type = null).let { base ->
                if (channel.regionCapable && base.area == null) base.copy(area = DEFAULT_REGION) else base
            },
        )
    }
    /// 补齐跑完没有：跑完才有资格判断「这个地区在这一栏到底有多少片」。
    var filterProbed by remember(channel, filter) { mutableStateOf(false) }

    /// 带筛选的补齐：筛选结果天生薄（电影单页命中只有 3–7%），首屏十来部是常态。
    /// 按页往后推，补回来的页并进当前屏幕、同时记进「这一份筛选」的内存缓存
    /// （键里带筛选，不会把别的地区混进整栏片单）。
    fun fillFiltered(target: CinemaChannel, filter: CinemaFilter) {
        if (target == CinemaChannel.Recommend) return
        val key = "flt:${target.name}:${filter.hashCode()}"
        if (fillJobs.containsKey(key)) return
        // 换地区换得很快时不留一堆僵尸协程：最多同时跑 2 个筛选补齐。
        if (fillJobs.keys.count { it.startsWith("flt:") } >= 2) return
        filling = true
        fillJobs[key] = fillScope.launch {
            try {
                var at = 2
                var dry = 0
                while (at <= FILTER_FILL_MAX_PAGE) {
                    val more = runCatching {
                        repo.channelPage(target, at, filter, background = true)
                    }.getOrNull().orEmpty()
                    if (more.isEmpty()) {
                        dry++
                        if (dry >= 2) break
                    } else {
                        dry = 0
                        if (activeChannel.value == target) {
                            cards = mergeCards(more, cards)
                            // 补齐补回来的页也写进这份筛选的缓存：下次切回来不用再重拉。
                            TvCinemaMemory.putFiltered(filterKeyOf(target, filter), cards)
                        }
                    }
                    if (activeChannel.value == target && cards.size >= FILTER_FILL_ENOUGH) break
                    at++
                    // 页间间隔：给交互请求让路，别把十源并发排满。
                    delay(800)
                }
            } finally {
                fillJobs.remove(key)
                if (activeChannel.value == target) filterProbed = true
                if (fillJobs.keys.none { it.startsWith("flt:") }) filling = false
            }
        }
    }
    // 某栏目某地区「怎么拉都很少」的标记：补齐跑完仍不足 4 部就记下来，
    // 下次不再把这个地区摆进选项——让用户选中一个注定只有一两条的地区，比不给这个选项更糟。
    val thinRegions = remember {
        mutableStateMapOf<CinemaChannel, Set<String>>().apply {
            putAll(decodeThinRegions(prefs.cinemaThinRegionsRaw))
        }
    }
    fun markThin(target: CinemaChannel, area: String, thin: Boolean) {
        val current = thinRegions[target].orEmpty()
        val next = if (thin) current + area else current - area
        if (next == current) return
        thinRegions[target] = next
        prefs.cinemaThinRegionsRaw = encodeThinRegions(thinRegions)
    }
    LaunchedEffect(channel, filter, filterProbed, filling, error, cards.size) {
        val area = filter.area ?: return@LaunchedEffect
        // 没补完 / 还在补 / 失败了都不算数：那不是「这个地区片少」，是还没拉。
        if (!filterProbed || filling || loading || error != null) return@LaunchedEffect
        if (cards.size < THIN_REGION_MIN) {
            markThin(channel, area, true)
        } else if (cards.size >= THIN_REGION_ENOUGH) {
            markThin(channel, area, false)
        }
    }
    var siteCategories by remember { mutableStateOf<List<String>>(emptyList()) }
    var siteCategoryRetry by remember { mutableIntStateOf(0) }
    // 站点分类跟着栏目走：以前是全局的，切栏目那一两帧会拿 C 的分类标题去渲染 D 的片单。
    var siteType by remember(channel) { mutableStateOf<String?>(null) }
    // 换频道 / 换筛选 / 关掉源管理之后，内容会被加载态整段换掉，焦点掉回顶栏。
    // 只在「确实是我们自己触发的重载」时把焦点收回内容区，避免打断用户正在顶栏里走。
    var focusPending by remember { mutableStateOf(false) }
    // reload 是外部显式要求重拉（重试 / 源配置变了）；只认「这一次」，
    // 否则切回已经看过的栏目也会被当成强制刷新。
    var lastReloadSeen by remember { mutableIntStateOf(0) }
    // 这三个计数器是「按下一次」的信号。详情页打开时下面的内容区会整段卸载，
    // 回来时 LaunchedEffect 会重新跑一遍；只记 last 值才不会把上次开过的抽屉又开一次。
    var lastChannelsSignal by remember { mutableIntStateOf(channelsSignal) }
    var lastFiltersSignal by remember { mutableIntStateOf(filtersSignal) }
    var lastSourcesSignal by remember { mutableIntStateOf(sourcesSignal) }

    // 筛选项来自源站真实的分类树：先拿到才能画筛选栏。
    // 站点真实分类（频道面板第三组）仍从源站取；筛选词表已改为客户端静态表，
    // 不再需要为了画筛选栏先等一次 filters 请求。
    LaunchedEffect(channel, siteCategoryRetry) {
        if (siteCategories.isNotEmpty() && siteCategoryRetry == 0) return@LaunchedEffect
        siteCategories = runCatching { repo.siteCategories() }.getOrDefault(emptyList())
    }

    // 当前栏目真实存在的类型 / 地区（源站分类树里能认出来的），筛选台用它代替全站通用词表。
    var filterMeta by remember(channel) { mutableStateOf(CinemaFilters()) }
    LaunchedEffect(channel) {
        filterMeta = runCatching { repo.filters(channel) }.getOrDefault(CinemaFilters())
    }

    // 换顶栏栏目时 siteType 已经跟着 channel 重新初始化，这里不用再清一次。

    // 切入这个频道（含冷启动落地）后，焦点落到片单上。
    // 「聚焦即切栏目」模式下不抢焦点，否则用户刚用左右键走到下一个 tab，焦点就被片单吸走。
    LaunchedEffect(channel) { if (!autoSwitchOnFocus) focusPending = true }

    // 顶栏按 OK：明确表示要进内容区，这时才把焦点落下来（加载中则等加载结束）。
    LaunchedEffect(focusContentSignal) {
        if (focusContentSignal > 0) focusPending = true
    }

    var lastFilterSeen by remember(channel) { mutableStateOf(filter) }
    LaunchedEffect(channel, reload, filter, siteType) {
        // 中途切栏 / 重拉会取消这个协程：交给补齐协程接着把这一栏拉完，
        // 不让它停在「只拉了一半源」的半截状态。
        var settled = false
        try {
        // 这份筛选（含「全部」）的缓存键：切回来先铺它，再后台静默换新。
        val filterKey = filterKeyOf(channel, filter)
        val userReload = reload > lastReloadSeen
        // 筛选变了：片单是「筛选结果」，不能和上一次的结果做并集，
        // 否则换了地区之后旧地区的内容还留在各栏里。
        var filterChanged = false
        if (filter != lastFilterSeen) {
            filterChanged = true
            lastFilterSeen = filter
            if (lockedBlocks.isNotEmpty()) lockedBlocks = emptyList()
            TvCinemaMemory.putBlocks(channel, emptyList())
            TvCinemaMemory.resetFill("ch:${channel.name}")
        }
        if (userReload) {
            lastReloadSeen = reload
            // 用户明确点了「重试」：补齐进度清零，重新从第 2 页补一遍。
            TvCinemaMemory.resetFill("ch:${channel.name}")
        }
        // 缓存优先：这份筛选上次拉过就把那份片单直接铺上。
        // 以前带筛选进来会先把 cards 清空，于是每次切栏目都变成「第一次」，
        // 白等一轮网络、再闪一次骨架屏。
        val cachedFiltered = if (channel == CinemaChannel.Recommend) {
            emptyList()
        } else {
            TvCinemaMemory.filtered(filterKey)
        }
        if (channel != CinemaChannel.Recommend && !filter.isDefault) {
            // 这份筛选有缓存就铺它；没有（第一次切到这个筛选组合）就先留着内存里这一栏的片单，
            // 等网络回来整批替换——比先清空、再对着骨架等一轮丝滑得多。
            // 只有用户当场改了筛选才清空：那是另一批片，铺旧的会指错。
            if (cachedFiltered.isNotEmpty() || filterChanged) cards = cachedFiltered
        }
        val type = siteType
        if (type != null) {
            // 站点分类：不走首页排版，直接按分类标题取一页（各源标题相同的分类一起查）。
            // 带筛选时不读缓存：缓存是「这个分类的全部」，会把别的地区混进来。
            cards = if (filter.isDefault) TvCinemaMemory.typeCards(type) else emptyList()
            home = null
            loading = cards.isEmpty()
            error = null
            page = 1
            val result = runCatching {
                repo.typePage(
                    type,
                    1,
                    filter,
                    onPartial = { partial ->
                        if (partial.isNotEmpty()) {
                            cards = partial
                            loading = false
                        }
                    },
                    onProgress = { done, total -> TvCinemaMerging.progress(channel, done, total) },
                )
            }
            val fetched = result.getOrDefault(emptyList())
            if (fetched.isNotEmpty() || cards.isEmpty()) cards = fetched
            error = result.exceptionOrNull()?.message
            if (cards.isNotEmpty()) error = null
            loading = false
            settled = true
            return@LaunchedEffect
        }
        // 带筛选：这份筛选刚拉过、缓存还在，就直接复用，不再撞一轮源。
        if (!userReload && !filter.isDefault && cachedFiltered.isNotEmpty() &&
            TvCinemaMemory.isFilteredFresh(filterKey)
        ) {
            loading = false
            return@LaunchedEffect
        }
        // 新鲜度闸门（未筛选的整栏）：刚拉过的栏目直接复用内存里的片单。
        if (!userReload && filter.isDefault && TvCinemaMemory.isFresh(channel) && (home != null || cards.isNotEmpty())) {
            loading = false
            return@LaunchedEffect
        }
        // 顶栏 tab 上的跑马灯从这里亮起，finally 里熄灭。
        TvCinemaMerging.begin(channel)
        // 有缓存就先出画面：不管有没有筛选，盘上那份就是「这一栏上次看到的片单」。
        // 首屏有海报，聚合在后台慢慢做，回来再整屏替换——不让用户盯着「正在合并 1/10 个源」。
        // 只有用户当场改了筛选才不铺缓存：那是另一批片，铺出来会指错。
        if (!filterChanged && filter.isDefault) {
            if (home == null && channel == CinemaChannel.Recommend) {
                home = runCatching { repo.cachedHomeAsync() }.getOrNull()
            }
            if (cards.isEmpty() && channel != CinemaChannel.Recommend) {
                val cached = runCatching { repo.cachedChannelAsync(channel) }.getOrNull()
                if (!cached.isNullOrEmpty()) cards = cached
            }
        }
        loading = home == null && cards.isEmpty()
        error = null
        page = 1
        val result = runCatching {
            if (channel == CinemaChannel.Recommend) {
                val fetched = repo.home(
                    channel,
                    onPartial = { partial ->
                        // 哪个源先回来就先铺：先出画面，再慢慢补齐。
                        if (partial.hero.isNotEmpty() || partial.rails.isNotEmpty()) {
                            home = partial
                            loading = false
                        }
                    },
                    onProgress = { done, total -> TvCinemaMerging.progress(channel, done, total) },
                )
                if (fetched.hero.isNotEmpty() || fetched.rails.isNotEmpty() || home == null) home = fetched
            } else {
                // 网络拉回来是空的（站点挂了 / 没网）时，别把缓存里的片单清掉——
                // 用户至少还能看到上次那一屏，而不是突然变成空白页。
                // 已有补齐过的多页时，刷新只换第一页的数据，其余按 key 保留。
                val fetched = repo.channelPage(
                    channel,
                    1,
                    filter,
                    onPartial = { partial ->
                        if (partial.isNotEmpty()) {
                            cards = mergeCards(partial, cards)
                            loading = false
                        }
                    },
                    onProgress = { done, total -> TvCinemaMerging.progress(channel, done, total) },
                )
                if (fetched.isNotEmpty() || cards.isEmpty()) {
                    // 带筛选时整批替换：并集会把内存里那份整栏片单又混回来。
                    cards = if (filter.isDefault) mergeCards(fetched, cards) else fetched
                }
            }
        }
        error = result.exceptionOrNull()?.message
        if (home != null || cards.isNotEmpty()) error = null
        loading = false
        // 只有网络这一轮成功才记新鲜度；失败保留旧时间，下次切回来会重试。
        if (result.isSuccess) {
            TvCinemaMemory.markFetched(channel)
            // 这份筛选的结果留一份：下次切回同一栏目同一筛选先铺它，不再等网络。
            if (!filter.isDefault && channel != CinemaChannel.Recommend && cards.isNotEmpty()) {
                TvCinemaMemory.putFiltered(filterKey, cards)
            }
            // 首屏铺好后在后台把这一栏补齐：协程不随切 tab 取消，慢慢拉完。
            // 带筛选也要补：冷门地区首屏只有个位数，不补就真的到底了。
            if (siteType == null) {
                if (filter.isDefault) fillChannel(channel) else fillFiltered(channel, filter)
            }
        }
        settled = true
        } finally {
            TvCinemaMerging.end(channel)
            // 被取消（切走 / 重拉）才需要接手；正常结束的补齐已经在上面启动了。
            if (!settled && siteType == null) {
                if (filter.isDefault) fillChannel(channel) else fillFiltered(channel, filter)
            }
        }
    }

    // 相邻栏目预取：这一栏铺好之后，顺手把右边下一个栏目（「推荐 → 电影 → 电视剧 …」）
    // 的首屏拉进内存。用户按 → 切过去时第一帧就有海报，不用等一轮网络。
    // 只铺内存、不记新鲜度：真切过去仍然会静默刷新，拿到的还是新内容。
    LaunchedEffect(channel, loading, cards.isNotEmpty(), siteType, tabs) {
        if (loading || cards.isEmpty() || siteType != null) return@LaunchedEffect
        val order = tabs.map { it.toCinemaChannel() }.distinct()
        val at = order.indexOf(channel)
        val next = order.getOrNull(at + 1) ?: return@LaunchedEffect
        if (next == CinemaChannel.Recommend || next == channel) return@LaunchedEffect
        // 必须用「那一栏自己的筛选」预取（规则和 `filter` 的初始化完全一致）。
        // 用不带筛选的片单，切过去会先摆一屏别的地区的内容，等网络回来再整屏换掉——那才是最刺眼的割裂。
        val nextFilter = channelFilters[next] ?: globalFilter.copy(type = null).let { base ->
            if (next.regionCapable && base.area == null) base.copy(area = DEFAULT_REGION) else base
        }
        val key = filterKeyOf(next, nextFilter)
        if (nextFilter.isDefault) {
            if (TvCinemaMemory.cards(next).isNotEmpty() || TvCinemaMemory.isFresh(next)) return@LaunchedEffect
        } else if (TvCinemaMemory.filtered(key).isNotEmpty()) {
            return@LaunchedEffect
        }
        fillScope.launch {
            val warm = runCatching {
                repo.channelPage(next, 1, nextFilter, background = true)
            }.getOrDefault(emptyList())
            if (warm.isEmpty()) return@launch
            if (nextFilter.isDefault) {
                if (TvCinemaMemory.cards(next).isEmpty()) {
                    TvCinemaMemory.putCards(next, warm)
                    TvCinemaCounts.put(next, warm.size)
                }
            } else if (TvCinemaMemory.filtered(key).isEmpty()) {
                // 写进「这一份筛选」的缓存并带上时间：切过去直接复用同一批片，不再被替换。
                TvCinemaMemory.putFiltered(key, warm)
            }
        }
    }

    // 榜单与片单解耦：片单铺好之后再拉榜（豆瓣 / TMDB / 本机兜底），
    // 榜单慢或不通时不会拖住首屏，榜位自己消失，不影响看电影。
    LaunchedEffect(channel, home != null, cards.isNotEmpty()) {
        if (charts.isNotEmpty()) {
            chartsSettled = true
            return@LaunchedEffect
        }
        val seed = if (channel == CinemaChannel.Recommend) {
            home?.hero.orEmpty() + home?.rails.orEmpty().flatMap { it.cards }
        } else {
            cards
        }
        if (seed.isEmpty()) return@LaunchedEffect
        // 结构锁定最多等 1.5 秒；榜单本身允许在后台慢慢拉完
        // （Top250 要翻 5 页，硬砍在 1.5 秒就只剩第一页，「查看全部」也就没东西可看）。
        launch {
            delay(1_500)
            chartsSettled = true
        }
        val fetched = runCatching { chartSource.charts(channel, seed) }.getOrDefault(emptyList())
        if (fetched.isNotEmpty()) {
            charts = fetched
            TvCinemaMemory.putCharts(channel, charts)
        }
        chartsSettled = true
    }

    // 院线看板与片单解耦：只在电影栏目拉一次豆瓣「正在热映」。
    // 不设短超时——这一行就是电影页的头条信息，宁可晚一两秒也不要先摆假的再换。
    LaunchedEffect(channel) {
        if (channel != CinemaChannel.Movie) return@LaunchedEffect
        if (boxOffice.isNotEmpty()) {
            boxOfficeSettled = true
            return@LaunchedEffect
        }
        boxOffice = runCatching { boxOfficeSource.showing() }.getOrDefault(emptyList())
        TvCinemaMemory.putBoxOffice(channel, boxOffice)
        boxOfficeSettled = true
    }

    // 静默刷新：内容过期后，等用户停在这一页 6 秒再后台拉一次。
    // 不闪加载态、不动结构——回来只换块里的卡片，页面高度与焦点都不变。
    LaunchedEffect(channel, siteType, filter, cards.isNotEmpty()) {
        if (siteType != null || !filter.isDefault) return@LaunchedEffect
        if (cards.isEmpty() && home == null) return@LaunchedEffect
        delay(6_000)
        if (!TvCinemaMemory.needsRefresh(channel) || TvCinemaMemory.isBackingOff(channel)) return@LaunchedEffect
        // 只拉一页：刷新的目的是「有没有新片」，不是把整站重新爬一遍。
        val fetched = runCatching { repo.channelPage(channel, 1, CinemaFilter()) }.getOrNull()
        if (fetched == null) {
            TvCinemaMemory.markFailed(channel)
            return@LaunchedEffect
        }
        // 拉到就并入现有列表：第一页换新，后台补齐过的多页继续保留。
        if (fetched.isNotEmpty()) {
            cards = mergeCards(fetched, cards)
        }
        TvCinemaMemory.markFetched(channel)
        TvCinemaMemory.clearFailed(channel)
        // 上一轮首屏失败、现在通了：接着把这一栏补齐。
        fillChannel(channel)
    }

    fun loadMore() {
        val type = siteType
        // 推荐栏目没有「下一页」：它的片单来自各源首页的聚合结果。
        if ((type == null && channel == CinemaChannel.Recommend) || loadingMore) return
        if (cards.isEmpty()) return
        loadingMore = true
        scope.launch {
            val next = page + 1
            val more = runCatching {
                if (type != null) repo.typePage(type, next, filter) else repo.channelPage(channel, next, filter)
            }.getOrDefault(emptyList())
            if (more.isEmpty()) {
                // 到底了：用页码标记住，别再重复请求。
                page = Int.MAX_VALUE / 2
            } else {
                page = next
                val seen = cards.map { it.key }.toMutableSet()
                cards = cards + more.filter { seen.add(it.key) }
                // 翻页补进来的也要进这份筛选的缓存：下次切回来是整份多页片单，
                // 而不是「第一页 + 再从第 2 页重拉一遍」。
                if (siteType == null && !filter.isDefault) {
                    TvCinemaMemory.putFiltered(filterKeyOf(channel, filter), cards)
                }
            }
            loadingMore = false
        }
    }

    /// 某一行的完整条目：「查看全部」页用。推荐页的行按首页同一套 rail 判定从更大的片池重算，
    /// 其他栏目按杂志页同一套排版规则重算（不截断、不跨块去重）。
    /// 计算放到 IO/Default 线程：几百张卡在 Z9X 主线程上排一遍会卡掉一帧。
    fun fullRowCards(
        row: CinemaSeeAllRow,
        pool: List<CinemaCard>,
        homeNow: CinemaHome?,
        extras: List<CinemaCard>,
        chartList: List<CinemaChart>,
        boxList: List<BoxOfficeItem>,
        type: String?,
    ): List<CinemaCard> {
        row.kind?.let { kind ->
            val all = (homeNow?.hero.orEmpty() + homeNow?.rails.orEmpty().flatMap { it.cards } + pool + extras)
                .distinctBy { it.key }
            return CinemaLayout.recommendRailCards(kind, all)
        }
        if (type != null) return emptyList()
        val all = CinemaLayout.blocks(row.channel, homeNow, pool, chartList, boxList, fullRows = true)
        val block = all.firstOrNull {
            when (it) {
                is CinemaBlock.Rail -> it.title == row.title
                is CinemaBlock.Grid -> it.title == row.title
                else -> false
            }
        } ?: return emptyList()
        return when (block) {
            is CinemaBlock.Rail -> block.cards
            is CinemaBlock.Grid -> block.cards
            else -> emptyList()
        }
    }

    /// 行尾「查看全部」：先用手上已有的卡铺满整页（零等待），再在后台把这一行的候选算全。
    fun openSeeAll(block: CinemaBlock.Rail) {
        // 推荐页的行都来自 home.rails：记下 kind 才能在翻页后按同一语义接长。
        val kind = home?.rails?.firstOrNull { it.kind.title == block.title }?.kind
        seeAllCards = block.cards
        seeAllRow = CinemaSeeAllRow(channel, block.title, block.cards, kind)
        seeAllExtra = emptyList()
        seeAllPage = 1
        seeAllLoading = false
        seeAllEnd = false
        // 每行从头看：沿用上一行的光标会让人以为「这行只有后面几部」。
        seeAllCursor.indexState.intValue = 0
        focusPending = true
    }

    /// 「查看全部」触底：推荐页的行继续翻源站首页并重算；其他栏目交给 loadMore 补当前栏目。
    /// 推荐页的行首屏只有 12 部左右，不翻页这一页就是「把横排摊成竖排」，确实是假的。
    fun seeAllNearEnd() {
        val open = seeAllRow ?: return
        if (seeAllLoading || seeAllEnd) return
        if (open.kind == null) {
            // 榜单 / 分类这类页的片池已经完整，不重复请求。
            if (open.channel == CinemaChannel.Recommend) seeAllEnd = true else loadMore()
            return
        }
        if (seeAllPage >= SEE_ALL_RECOMMEND_MAX_PAGE) {
            seeAllEnd = true
            return
        }
        seeAllLoading = true
        scope.launch {
            val next = seeAllPage + 1
            val more = runCatching {
                // 后台闸门：用户可能只是路过这一页，别和当前栏目的首屏抢并发名额。
                repo.channelPage(CinemaChannel.Recommend, next, CinemaFilter(), background = true)
            }.getOrDefault(emptyList())
            if (more.isEmpty()) {
                seeAllEnd = true
            } else {
                seeAllPage = next
                val known = (home?.hero.orEmpty() + home?.rails.orEmpty().flatMap { it.cards } + cards)
                    .mapTo(HashSet()) { it.key }
                val seen = seeAllExtra.mapTo(HashSet()) { it.key }
                seeAllExtra = seeAllExtra + more.filter { it.key !in known && seen.add(it.key) }
                // 这一页一条新的都没有：再翻也只会更旧，直接收手。
                if (seeAllExtra.isEmpty()) seeAllEnd = true
            }
            seeAllLoading = false
        }
    }

    // 片池变大（后台补齐 / 翻页）时按同一行规则重算一次，列表随之变长，
    // 光标与滚动位置不动，不会闪骨架也不会把焦点甩出去。
    LaunchedEffect(seeAllRow, cards, home, charts, boxOffice, seeAllExtra) {
        val open = seeAllRow ?: return@LaunchedEffect
        val pool = cards
        val homeNow = home
        val extras = seeAllExtra
        val chartList = charts
        val boxList = boxOffice
        val type = siteType
        val full = withContext(Dispatchers.Default) {
            fullRowCards(open, pool, homeNow, extras, chartList, boxList, type)
        }
        if (full.isNotEmpty()) seeAllCards = full
    }

    // 离开这个栏目时把结果留在内存里：再切回来是瞬时的，不用等网络。
    LaunchedEffect(home) {
        home?.let {
            TvCinemaMemory.putHome(channel, it)
            if (siteType == null) TvCinemaCounts.put(channel, it.hero.size + it.rails.sumOf { r -> r.cards.size })
        }
    }
    LaunchedEffect(cards, filter) {
        if (cards.isNotEmpty()) {
            val type = siteType
            if (type != null) {
                TvCinemaMemory.putTypeCards(type, cards)
            } else if (filter.isDefault) {
                // 筛选结果不进默认缓存：否则清掉筛选后会先闪一屏别的类型的片。
                TvCinemaMemory.putCards(channel, cards)
                TvCinemaCounts.put(channel, cards.size)
            }
        }
    }

    // 回到列表 / 看完一集回来：刷新已看进度（只读本机几 KB 的 JSON）。
    // 不要绑在 cards/home 上：每次局部补源都会重读一次并让整屏海报重组。
    LaunchedEffect(channel, routes.size, progressTick, reload) {
        watched = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            runCatching {
                progressStore.recent(80).associate { it.key to it.percent }
            }.getOrDefault(emptyMap())
        }
    }

    // 追剧巡检落盘 / 看完一集回来：重读「追剧更新」那一行（只读本机 JSON）。
    LaunchedEffect(channel, updateSignal, routes.size, progressTick) {
        if (channel != CinemaChannel.Recommend) return@LaunchedEffect
        updateCards = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            runCatching { updateStore.all().map { it.toCard() }.take(12) }.getOrDefault(emptyList())
        }
    }
    // 这一行只在「有 / 没有」之间切换时才重算结构；平时只换内容，不动位置。
    LaunchedEffect(updateCards.isNotEmpty()) {
        if (lockedBlocks.isNotEmpty()) lockedBlocks = emptyList()
    }

    // 从「观看记录」/ 搜索点进来：直接打开那部片的详情（选集光标会落在上次那一集）。
    // openSignal 每 +1 再消费一次：已经在影院里时深链也不会丢掉。
    LaunchedEffect(openSignal) {
        TvCinemaDeepLink.pending?.let { pending ->
            TvCinemaDeepLink.pending = null
            // 秒播标记跟着这一次深链走：读完就清，免得下次普通进详情也自动播起来。
            val autoPlay = TvCinemaDeepLink.pendingAutoPlay
            TvCinemaDeepLink.pendingAutoPlay = false
            routes = listOf(TvCinemaRoute.Detail(pending, autoPlay))
        }
    }

    fun setFilter(next: CinemaFilter) {
        filter = next
        channelFilters[channel] = next
        persistFilters()
        // 不在这里抢焦点：抽屉还开着，100ms 后把焦点拉回内容区会让后续按键作用到抽屉背后。
        // 焦点交还统一由「抽屉关闭」那条 effect 负责。
    }

    /// 「套用到全部栏目」：类型各栏不一样，只同步地区 / 年份 / 排序。
    fun applyFilterToAll(base: CinemaFilter) {
        val shared = base.copy(type = null)
        globalFilter = shared
        channelFilters.keys.toList().forEach { key ->
            val old = channelFilters[key] ?: CinemaFilter()
            channelFilters[key] = old.copy(area = shared.area, year = shared.year, order = shared.order)
        }
        val next = filter.copy(area = shared.area, year = shared.year, order = shared.order)
        filter = next
        channelFilters[channel] = next
        persistFilters()
    }

    /// 榜单条目点开：先在已经拉到的片库里按归并键找同一条；找不到就直接进详情页，
/// 先铺海报 / 片名 / 评分，详情页在后台各源找片，找到自动变成可播详情。
    fun openChartItem(item: CinemaChartItem) {
        val key = TvCinemaRepository.mergeKey(item.title)
        val pool = if (channel == CinemaChannel.Recommend) {
            home?.hero.orEmpty() + home?.rails.orEmpty().flatMap { it.cards }
        } else {
            cards
        }
        val hit = pool.firstOrNull { TvCinemaRepository.mergeKey(it.title) == key }
            ?: pool.firstOrNull { it.title.contains(item.title) || item.title.contains(it.title) }
        routes = listOf(
            TvCinemaRoute.Detail(hit ?: metaCard(
                title = item.title,
                year = item.meta.take(4).toIntOrNull(),
                cover = item.cover,
                rating = item.rating,
                source = item.badge,
                remark = item.meta,
                isTV = item.isTV,
            )),
        )
    }

    // 焦点停留预热：取消上一张卡的预取，只保留当前光标这张，避免快速扫过时排队老化。
    val prefetchSlot = remember { arrayOfNulls<kotlinx.coroutines.Job>(1) }
    val previewDetail: (CinemaCard) -> Unit = { card ->
        prefetchSlot[0]?.cancel()
        prefetchSlot[0] = scope.launch {
            runCatching {
                repo.prefetch(card, progressStore.findByTitle(card.title, card.kind)?.sourceId)
            }
        }
    }

    // 首帧之后后台预热连接：只影响下一次请求的握手时间，失败静默。
    var warmedConnections by remember(channel) { mutableStateOf(false) }
    LaunchedEffect(home, loading, warmedConnections) {
        if (warmedConnections || home == null || loading) return@LaunchedEffect
        if (!prefs.cinemaWarmConnections) return@LaunchedEffect
        warmedConnections = true
        runCatching { repo.warmConnections() }
    }

    // 筛选状态只体现在顶栏那颗按钮上：有类型 / 年份 / 排序时挂一个小圆点。
    // 地区不在这里——它是顶栏胶囊，不再重复显示在筛选按钮上。
    val filterSummary = remember(filter) {
        val rest = filter.copy(area = null)
        if (rest.isDefault) {
            null
        } else {
            listOfNotNull(
                rest.type?.let { "类型 $it" },
                rest.year?.let { "$it 年" },
                rest.order.takeIf { it != CinemaOrder.Latest }?.let { "排序 ${it.label}" },
            ).joinToString(" · ")
        }
    }
    val summarySink by rememberUpdatedState(onFilterSummary)
    LaunchedEffect(filterSummary) { summarySink(filterSummary) }
    // 离开影院（进详情 / 切模式）时把角标清掉：它只描述当前这一屏。
    DisposableEffect(Unit) { onDispose { summarySink(null) } }

    // 换了栏目还带着上一栏的地区、而这一栏压根没有这个地区：自动回落「全部」，
    // 免得停在一个永远拉不到片的值上。等 filters 真拿到选项再判断。
    LaunchedEffect(channel, filter.area, filterMeta.areas) {
        val area = filter.area ?: return@LaunchedEffect
        val options = filterMeta.areas
        if (options.size >= 2 && area !in options) setFilter(filter.copy(area = null))
    }
    // 顶栏长按「筛选」＝清空筛选：不用再打开筛选台去找「重置」。
    var lastClearFilterSeen by remember { mutableIntStateOf(clearFilterSignal) }
    LaunchedEffect(clearFilterSignal) {
        if (clearFilterSignal != lastClearFilterSeen) {
            lastClearFilterSeen = clearFilterSignal
            if (!filter.isDefault) setFilter(CinemaFilter())
        }
    }

    // 详情 / 人物作品页占屏：顶栏与侧栏收起，返回时再放出来。
    LaunchedEffect(routes) { onDetailActive(routes.isNotEmpty()) }
    DisposableEffect(Unit) { onDispose { onDetailActive(false) } }

    when (val route = routes.lastOrNull()) {
        is TvCinemaRoute.Person -> {
            TvPersonPage(
                name = route.name,
                role = route.role,
                photo = route.photo,
                repo = repo,
                people = people,
                douban = douban,
                celebrityId = route.celebrityId,
                onOpenWork = { card -> routes = routes + TvCinemaRoute.Detail(card) },
                onOpenMeta = { work, source ->
                    // 站内有没有源都直接进详情：详情页会先铺资料，后台各源找片。
                    routes = routes + TvCinemaRoute.Detail(
                        metaCard(
                            title = work.title,
                            year = work.year,
                            cover = work.poster.orEmpty(),
                            rating = work.rating,
                            source = source,
                            isTV = work.kind == "tv",
                        ),
                    )
                },
                onBack = { routes = routes.dropLast(1) },
            )
            return
        }
        is TvCinemaRoute.Detail -> {
            // 用卡片 key 包一层：从人物作品页点进另一部片时，详情页状态完整重建。
            // 带上 metaOnly：资料卡在后台找到源后整页重建，hits / 详情竞速才会用新卡片重跑。
            key(route.card.key, route.card.metaOnly, route.autoPlay) {
                TvCinemaDetailScreen(
                    card = route.card,
                    repo = repo,
                    firstFocus = firstFocus,
                    refocusSignal = detailRefocus,
                    autoPlay = route.autoPlay,
                    onBack = {
                        val next = routes.dropLast(1)
                        routes = next
                        progressTick += 1
                        // 从搜索点进来的：退到空栈就回搜索页，焦点交给它，内容区别抢。
                        if (next.isEmpty() && !onDetailClosed()) focusPending = true
                    },
                    // 收藏 / 进度变化只影响本页与「我的」，不重拉整栏片单（那会把栅格光标打回第一张）。
                    onChanged = { },
                    onOpenPerson = { member, photo, celebrityId ->
                        routes = routes + TvCinemaRoute.Person(member.name, member.role, photo, celebrityId)
                    },
                    onOpenTitle = { title, year, kind ->
                        // 同站热播 / 去其它源找：并发问一遍各源，拿到多源卡再进详情。
                        // 不再用 repo.search：它是 awaitAll，慢源能把整轮拖到几十秒，
                        // 连点还会叠出多条全站搜索互相抢名额。
                        if (openingTitle.compareAndSet(false, true)) {
                            Toast.makeText(context, "正在各源找《$title》…", Toast.LENGTH_SHORT).show()
                            scope.launch {
                                try {
                                    val found = runCatching {
                                        repo.findCard(title, kind, allowLoose = false)
                                    }.getOrNull()
                                    when {
                                        found == null -> routes = routes + TvCinemaRoute.Detail(
                                            metaCard(
                                                title = title,
                                                year = year,
                                                cover = "",
                                                rating = null,
                                                source = "资料",
                                                isTV = kind == CinemaKind.Series,
                                            ),
                                        )
                                        // 已经在看这张卡、全站又只有它一个源：再推一页也还是同一个空选集。
                                        !route.card.metaOnly && found.key == route.card.key && found.hits.size <= 1 -> {
                                            Toast.makeText(
                                                context,
                                                "全站只有这一个来源有《$title》· 暂时没片源",
                                                Toast.LENGTH_SHORT,
                                            ).show()
                                        }
                                        else -> routes = routes + TvCinemaRoute.Detail(found)
                                    }
                                } finally {
                                    openingTitle.set(false)
                                }
                            }
                        }
                    },
                    onOpenMeta = { work ->
                        // 推荐里的条目：直接进详情，先铺资料，后台各源找片。
                        routes = routes + TvCinemaRoute.Detail(
                            metaCard(
                                title = work.title,
                                year = work.year,
                                cover = work.poster.orEmpty(),
                                rating = work.rating,
                                source = "TMDB",
                                isTV = work.kind == "tv",
                            ),
                        )
                    },
                    onResolved = { found ->
                        // 资料卡找到了可播版本：原地换掉，选集立刻出现。
                        val current = routes.lastOrNull()
                        if (current is TvCinemaRoute.Detail && current.card.key == route.card.key) {
                            routes = routes.dropLast(1) + TvCinemaRoute.Detail(found)
                        }
                    },
                    onPlayerActive = onPlayerActive,
                )
            }
            return
        }
        null -> Unit
    }

    // 换频道 / 换筛选 / 关掉源管理之后，内容会被加载态整段换掉，焦点掉回顶栏。
    // 只在这一类「我们自己触发的重载」结束时把焦点收回内容区，避免打断用户正在顶栏里走。
    LaunchedEffect(loading, focusPending) {
        if (!loading && focusPending) {
            // 片单刚换完的一两帧里 requester 可能还没挂上：连试几次，别只掷一次骰子。
            repeat(4) {
                kotlinx.coroutines.delay(80)
                runCatching { firstFocus.requestFocus() }
            }
            focusPending = false
        }
    }

    // 「查看全部」/ 整页榜单是盖在杂志页上的一「页」：焦点停在栅格还是顶栏 tab，
    // 返回键都先把这一页收掉，而不是直接走到 App 层的退出页。
    BackHandler(enabled = seeAllRow != null || chartOpen != null) {
        seeAllRow = null
        chartOpen = null
        focusPending = true
    }

    var compactRows by remember { mutableStateOf(prefs.cinemaCompact) }
    var columns by remember { mutableIntStateOf(prefs.cinemaColumns) }
    var showChannels by remember { mutableStateOf(false) }
    var showFilters by remember { mutableStateOf(false) }
    // 抽屉开着时把菜单键让给抽屉：否则主壳会先把它当成「我的」。
    // 关掉后原路返回：频道抽屉回入口 1、筛选抽屉回入口 2，不再把焦点丢给片单。
    var overlayWasOpen by remember { mutableStateOf(false) }
    // 本次抽屉是哪颗入口打开的：1 频道 / 2 筛选。
    var drawerEntry by remember { mutableIntStateOf(1) }
    // 因为选了条目 / 别的面板顶掉而关闭：这时不该把焦点拉回入口。
    var suppressFocusReturn by remember { mutableStateOf(false) }
    LaunchedEffect(showChannels, showFilters) {
        val open = showChannels || showFilters
        onOverlayActive(open)
        // 抽屉开着时，顶栏的「激活」钉在打开它的那颗入口上。
        onOverlayEntry(
            when {
                showChannels -> 1
                showFilters -> 2
                else -> null
            },
        )
        if (overlayWasOpen && !open) {
            if (suppressFocusReturn) {
                suppressFocusReturn = false
            } else {
                // 等抽屉真正卸载（TvSideDrawer 200ms 滑出）再还焦点，
                // 否则会先被系统的焦点重分配丢到「推荐」上，再被拉回入口。
                kotlinx.coroutines.delay(220)
                focusHub.restore(TvBarId.Entry(drawerEntry))
            }
        }
        overlayWasOpen = open
    }
    DisposableEffect(Unit) { onDispose { onOverlayActive(false) } }
    LaunchedEffect(channelsSignal) {
        if (channelsSignal != lastChannelsSignal) {
            lastChannelsSignal = channelsSignal
            // 四个入口互斥：开频道就收掉筛选。
            showFilters = false
            drawerEntry = 1
            showChannels = true
        }
    }
    LaunchedEffect(filtersSignal) {
        if (filtersSignal != lastFiltersSignal) {
            lastFiltersSignal = filtersSignal
            showChannels = false
            drawerEntry = 2
            showFilters = true
        }
    }
    // 顶栏开了别的面板（源 / 搜索）：这两个抽屉一起收掉，焦点交给那颗新面板，别拉回入口。
    var lastDismissSignal by remember { mutableIntStateOf(dismissSignal) }
    LaunchedEffect(dismissSignal) {
        if (dismissSignal != lastDismissSignal) {
            lastDismissSignal = dismissSignal
            if (showChannels || showFilters) suppressFocusReturn = true
            showChannels = false
            showFilters = false
        }
    }
    // 我的 › 影院源改完配置：回来重新拉一次，源增减立刻生效。
    LaunchedEffect(sourcesSignal) {
        if (sourcesSignal != lastSourcesSignal) {
            lastSourcesSignal = sourcesSignal
            focusPending = true
            reload += 1
        }
    }

    Box(Modifier.fillMaxSize().padding(top = topInset)) {
        CinemaAmbient()
        when {
        // 整页榜单：完整条目（Top250 就是 250 部）铺 8 列密栅格，返回键回杂志页。
        chartOpen != null -> {
            val open = chartOpen!!
            // 行内那份是被截过的，完整榜单在 charts 里。
            val full = charts.firstOrNull { it.id == open.id } ?: open
            val items = full.items
            val rankCards = remember(full) {
                items.map { item ->
                    metaCard(
                        title = item.title,
                        year = null,
                        cover = item.cover,
                        rating = item.rating,
                        source = item.badge.ifBlank { full.source },
                        remark = item.meta,
                        isTV = item.isTV,
                    )
                }
            }
            val byKey = remember(full) {
                items.associateBy { TvCinemaRepository.mergeKey(it.title) }
            }
            CinemaGridScreen(
                channel = channel,
                cards = rankCards,
                filter = CinemaFilter(),
                columns = maxOf(columns, 8),
                compact = true,
                ranks = items.map { it.rank },
                header = "${full.title} · ${items.size} 部",
                watched = emptyMap(),
                cursorState = chartCursor,
                focus = firstFocus,
                autoFocus = true,
                onClearFilter = {},
                onOpen = { card -> byKey[card.key]?.let { openChartItem(it) } },
                onNearEnd = {},
                // 上：回顶栏 tab（页还留着）；返回：关掉整页榜单。
                onUpToTabs = onUpToTabs,
                onBack = { chartOpen = null; focusPending = true },
            )
        }
        // 行尾「查看全部」：这一行自己的完整条目，先用手上已有的卡铺满（不闪骨架、不重新整站抓取）。
        seeAllRow != null -> {
            val open = seeAllRow!!
            val list = seeAllCards.ifEmpty { open.initial }
            // 页头把「正在补齐 / 已到末尾」写出来：这一页是不是真的全部，一眼能看见。
            // 普通栏目走 loadMore（loadingMore / page 到底），推荐页的行走自己的翻页状态。
            val busy = seeAllLoading || (open.kind == null && loadingMore)
            val reachedEnd = seeAllEnd || (open.kind == null && page == Int.MAX_VALUE / 2)
            val header = buildString {
                append(open.title).append(" · ").append(list.size).append(" 部")
                if (busy) append(" · 正在补齐下一页…")
                else if (reachedEnd) append(" · 已到源站末尾")
            }
            CinemaGridScreen(
                channel = open.channel,
                title = open.title,
                cards = list,
                filter = filter,
                columns = maxOf(columns, 8),
                compact = true,
                header = header,
                watched = watched,
                cursorState = seeAllCursor,
                focus = firstFocus,
                autoFocus = true,
                onClearFilter = {},
                onOpen = { card -> routes = listOf(TvCinemaRoute.Detail(card)) },
                onPreview = previewDetail,
                // 滚动到底：继续翻页。推荐页的行翻源站首页，其他栏目补当前栏目的下一页。
                onNearEnd = { seeAllNearEnd() },
                // 上：回顶栏 tab（页还留着）；返回：收起这一页。
                onUpToTabs = onUpToTabs,
                onBack = { seeAllRow = null; focusPending = true },
            )
        }
        // 还没有任何内容、且 250ms 内也没等到缓存/首条源时才铺骨架屏。
        // 骨架和真页同构：宁可空一下，也不要先摆一屏别的栏目再整屏换掉（那才是割裂）。
        skeletonShown && home == null && cards.isEmpty() -> CinemaMagazineSkeleton(channel = channel)
        error != null && home == null && cards.isEmpty() -> CinemaNotice(
            title = "影院源没拉到内容",
            body = error ?: "",
            action = "重试",
            onAction = { reload += 1 },
        )
        siteType == null -> {
            // 杂志页：主推大图 + 竖版精选入口 + 榜单行 + 各栏目专属横排。
            val computed = remember(channel, home, cards, charts, updateCards, boxOffice) {
                val base = CinemaLayout.blocks(channel, home, cards, charts, boxOffice)
                // 「追剧更新」常驻第一行：有更新时角标写「新 +N」，没有更新时就是「接着追」的入口。
                val row = updateCards.takeIf { channel == CinemaChannel.Recommend && it.isNotEmpty() }?.let { list ->
                    val fresh = list.count { it.freshEpisodes > 0 }
                    CinemaBlock.Rail(
                        title = "追剧更新",
                        subtitle = if (fresh > 0) "$fresh 部有新集" else "都在最新 · 接着追",
                        cards = list,
                        seeAll = false,
                    )
                }
                if (row != null) listOf(row) + base else base
            }
            // 首次「数据齐了」才锁结构：榜单落定（或超时）且不再是加载态。
            // 锁定之后只换内容不换位置，页面不会再因为数据补一条就整体下移。
            // 带地区筛选时不锁：缓存里那份是筛选前的片单，锁住会把旧栏目留在屏幕上。
            LaunchedEffect(computed, loading, chartsSettled, boxOfficeSettled) {
                if (lockedBlocks.isEmpty() && !loading && chartsSettled && boxOfficeSettled &&
                    computed.size >= 3 && filter.isDefault
                ) {
                    lockedBlocks = computed
                    // 结构锁按栏目留住：切走再回来直接按上次的行序铺，不再重排一次。
                    TvCinemaMemory.putBlocks(channel, computed)
                }
            }
            val blocks = if (lockedBlocks.isEmpty()) computed else CinemaLayout.lock(lockedBlocks, computed)
            when {
                blocks.isNotEmpty() -> CinemaMosaicScreen(
                    channel = channel,
                    blocks = blocks,
                    watched = watched,
                    cursor = mosaicCursor,
                    focus = firstFocus,
                    onOpen = { routes = listOf(TvCinemaRoute.Detail(it)) },
                    onPreview = previewDetail,
                    onOpenChartItem = { openChartItem(it) },
                    onSeeAllChart = { chartOpen = it; focusPending = true },
                    onSeeAll = { block -> openSeeAll(block) },
                    onUpToTabs = onUpToTabs,
                )
                skeletonShown -> CinemaMagazineSkeleton(channel = channel)
                // 还在 250ms 宽限期里：先空着，既不闪骨架，也别过早弹「片单是空的」。
                loading -> Unit
                // 带筛选的补齐还在跑：冷门地区首屏本来就薄，这时候不能判「空」。
                filling -> CinemaMagazineSkeleton(channel = channel)
                else -> CinemaNotice(
                    title = "片单还是空的",
                    body = "内置影院源没有解析到内容：可能是站点改版或需要人机验证。",
                    action = "重新拉取",
                    onAction = { reload += 1 },
                )
            }
        }
        else -> CinemaGridScreen(
            channel = channel,
            title = siteType ?: channel.label,
            cards = cards,
            filter = filter,
            // 密栅格栏目默认 8 列（用户调得更宽就听用户的）：一屏三行二十四张，
            // 竖版海报约 226×339，遥控器扫片够大，也不至于像缩略图。
            columns = if (siteType == null && channel.denseWall) maxOf(columns, 8) else columns,
            compact = compactRows,
            // 空片单前提下仍在拉：铺同构栅格骨架，而不是「还没有片」。
            skeleton = skeletonShown || filling,
            watched = watched,
            cursorState = gridCursor,
            focus = firstFocus,
            onClearFilter = { setFilter(CinemaFilter()) },
            onOpen = { routes = listOf(TvCinemaRoute.Detail(it)) },
            onPreview = previewDetail,
            onNearEnd = { loadMore() },
            onUpToTabs = onUpToTabs,
        )
    }

        // 两个抽屉常驻组合：关掉时自己收焦点，只保留滑出动画，和搜索 / 源管理完全一致。
        CinemaChannelsPanel(
            tabs = tabs,
            selected = section,
            compact = compactRows,
            columns = columns,
            visible = showChannels,
            siteCategories = siteCategories,
            onRetrySiteCategories = { siteCategoryRetry += 1 },
            onTabsChange = onTabsChange,
            onCompactChange = {
                compactRows = it
                prefs.cinemaCompact = it
            },
            onColumnsChange = {
                columns = it
                prefs.cinemaColumns = it
            },
            onPick = { tab ->
                siteType = null
                seeAllRow = null
                onPickSection(tab)
                // 用户是「选内容」而不是「关面板」：焦点进新栏目的片单。
                suppressFocusReturn = true
                focusPending = true
                showChannels = false
            },
            onPickSiteType = { type ->
                siteType = type
                seeAllRow = null
                setFilter(defaultFilter())
                suppressFocusReturn = true
                focusPending = true
                showChannels = false
            },
            onClose = { showChannels = false },
            onExitUp = {
                // 「上」= 关面板并回入口 1；还焦点统一由关闭后的 hub.restore 负责。
                drawerEntry = 1
                showChannels = false
            },
        )
        CinemaFilterPanel(
            filter = filter,
            channelLabel = siteType ?: channel.label,
            types = filterMeta.types,
            // 片少的地区不摆出来；正选着的那个留着，否则看不出自己在筛什么。
            areas = filterMeta.areas.filterNot { it != filter.area && it in thinRegions[channel].orEmpty() },
            visible = showFilters,
            onApply = { setFilter(it) },
            onApplyAll = { applyFilterToAll(it) },
            onClose = { showFilters = false },
            onExitUp = {
                drawerEntry = 2
                showFilters = false
            },
        )

        }
}

internal fun TvSection.toCinemaChannel(): CinemaChannel = when (this) {
    TvSection.Recommend, TvSection.Home -> CinemaChannel.Recommend
    TvSection.Movies -> CinemaChannel.Movie
    TvSection.Series -> CinemaChannel.Series
    TvSection.Variety -> CinemaChannel.Variety
    TvSection.Short -> CinemaChannel.Short
    TvSection.Sports -> CinemaChannel.Sports
    TvSection.Documentary -> CinemaChannel.Documentary
    TvSection.Concert -> CinemaChannel.Concert
    TvSection.Anime, TvSection.Animation -> CinemaChannel.Anime
    TvSection.Kids -> CinemaChannel.Kids
    TvSection.Music -> CinemaChannel.Music
    TvSection.News -> CinemaChannel.News
    TvSection.Game -> CinemaChannel.Game
    TvSection.Talk -> CinemaChannel.Talk
    TvSection.Television, TvSection.Photos -> CinemaChannel.Recommend
}

/// 一份筛选（含「全部」）的缓存键：栏目 + 类型 / 地区 / 年份 / 排序。
/// 切回同一栏目同一筛选时按这个键把上次的片单先铺上。
internal fun filterKeyOf(channel: CinemaChannel, filter: CinemaFilter): String =
    "${channel.name}|${filter.type}|${filter.area}|${filter.year}|${filter.order.api}"

/// 片量最大的几个栏目：「查看全部」那一页铺整页密栅格（8 列 · 只留封面与角标）。
/// 首屏仍是杂志页（榜单 / 院线 / 周历这些栏目一个不少），只是墙更密、横排更小。
internal val CinemaChannel.denseWall: Boolean
    get() = when (this) {
        CinemaChannel.Movie, CinemaChannel.Series, CinemaChannel.Variety,
        CinemaChannel.Documentary, CinemaChannel.Anime,
        -> true
        else -> false
    }

/// 后台补齐最多拉到第几页：够铺满几屏，又不至于把这台 2G 机器的内存撑爆。
/// 每页在源站是 3 个同步页 × 十个源，3 页已经是首屏的三倍内容，再多收益很低。
private const val FILL_MAX_PAGE = 3

/// 「查看全部」在推荐页最多再翻几页源站首页：一页就是 3 个同步页 × 十个源，
/// 翻到第 4 页足够把「多源精选 / 热播 / 4K」这类行接长好几倍，再翻只是在同一批源里重复。
private const val SEE_ALL_RECOMMEND_MAX_PAGE = 4

/// 带筛选的补齐：页数上限（比常规补齐深，因为每页命中只有 3–7%）。
private const val FILTER_FILL_MAX_PAGE = 8

/// 带筛选的补齐「够多了就停」的门槛：再多也是同一批源在重复，省点请求。
private const val FILTER_FILL_ENOUGH = 60

/// 某个地区补齐后少于这个数，就算「这个栏目几乎没有这个地区」。
private const val THIN_REGION_MIN = 4

/// 补齐后有这么多，就把「片少」的标记撤掉，下次照常给这个选项。
private const val THIN_REGION_ENOUGH = 12

/// 能筛地区的栏目，默认落在「大陆」：华语片是各源的首屏主力，一进来就有内容。
/// 用户要「全部」时从顶栏胶囊里选，或长按胶囊清空。
private const val DEFAULT_REGION = "大陆"

/// 合并两批片单：新数据优先，旧数据只补新数据里没有的 key。
/// 用它替换「整页覆盖」，切回来刷新时已经补齐的页不会被丢掉。
private fun mergeCards(fresh: List<CinemaCard>, old: List<CinemaCard>): List<CinemaCard> {
    if (fresh.isEmpty()) return old
    if (old.isEmpty()) return fresh
    val keys = fresh.mapTo(HashSet(fresh.size)) { it.key }
    return (fresh + old.filterNot { it.key in keys }).sortedByDescending { it.score }
}

/// 每个频道当前有多少部片：顶栏 / 侧栏把它做成小角标，
/// 数字随首屏与补源实时刷新，取代原来页面上那行「推荐 · N 部」的废话。
internal object TvCinemaCounts {
    private val counts = mutableStateMapOf<CinemaChannel, Int>()

    fun of(section: TvSection): Int =
        if (section in TvSection.cinemaAll) counts[section.toCinemaChannel()] ?: 0 else 0

    fun put(channel: CinemaChannel, value: Int) {
        if (value > 0) counts[channel] = value
    }
}

/// 正在合并的栏目：顶栏 tab 名字上跑的「跑马路灯」据此亮起 / 熄灭。
/// 只放「已问过源数 / 总源数」，不参与内容渲染，刷完就移除。
internal object TvCinemaMerging {
    private val states = mutableStateMapOf<CinemaChannel, Pair<Int, Int>>()

    fun of(section: TvSection): Pair<Int, Int>? =
        if (section in TvSection.cinemaAll) states[section.toCinemaChannel()] else null

    fun begin(channel: CinemaChannel) {
        // 同一时刻只允许一个栏目处于「合并中」：切走的栏目灯立刻熄灭，
        // 它残留的进度回调也进不来（progress 只认已经在表里的栏目）。
        states.clear()
        states[channel] = 0 to 0
    }

    fun progress(channel: CinemaChannel, done: Int, total: Int) {
        if (channel !in states) return
        states[channel] = done to total
    }

    fun end(channel: CinemaChannel) {
        states.remove(channel)
    }
}

/// 栏目级内存缓存：切走再切回来直接铺上次的画面，不等网络。
/// 只活在这个进程里（几十 KB），磁盘那份由 `TvCinemaRepository` 负责。
internal object TvCinemaMemory {
    // 冷启动预热在 IO 线程写、界面在主线程读写：用并发容器，避免偶发的读坏 / 丢写。
    private val homes = java.util.concurrent.ConcurrentHashMap<CinemaChannel, CinemaHome>()
    private val pages = java.util.concurrent.ConcurrentHashMap<CinemaChannel, List<CinemaCard>>()
    /// 站点分类的片单：键是分类标题（「武侠」「美剧」这种），和栏目分开存。
    private val typePages = java.util.concurrent.ConcurrentHashMap<String, List<CinemaCard>>()
    /// 后台补齐的进度：`ch:栏目` / `type:分类` 为键，记「已经补到第几页」与「是否补完」。
    /// 补齐协程不绑在当前栏目上，所以切走再回来能接着上次那一页继续拉。
    private val fillComplete: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()
    private val fillNextPage = java.util.concurrent.ConcurrentHashMap<String, Int>()
    /// 上一次网络成功的时间：切回刚看过的栏目时直接复用，不再重新全量撞源。
    private val fetchedAt = java.util.concurrent.ConcurrentHashMap<CinemaChannel, Long>()
    /// 连续失败次数：一直不通的源没必要每 6 秒再试一次。
    private val failedCount = java.util.concurrent.ConcurrentHashMap<CinemaChannel, Int>()
    private val failedAt = java.util.concurrent.ConcurrentHashMap<CinemaChannel, Long>()

    fun home(channel: CinemaChannel): CinemaHome? = homes[channel]
    fun cards(channel: CinemaChannel): List<CinemaCard> = pages[channel].orEmpty()
    fun typeCards(type: String): List<CinemaCard> = typePages[type].orEmpty()
    fun putHome(channel: CinemaChannel, value: CinemaHome) { homes[channel] = value }
    fun putCards(channel: CinemaChannel, value: List<CinemaCard>) { pages[channel] = value }
    fun putTypeCards(type: String, value: List<CinemaCard>) { typePages[type] = value }

    /// 带筛选的片单：键是 `栏目|类型|地区|年份|排序`。
    /// 切回同一栏目同一筛选时先把这份铺上，再后台静默换新——不用每次都从头等网络。
    private val filteredPages = java.util.concurrent.ConcurrentHashMap<String, List<CinemaCard>>()
    private val filteredAt = java.util.concurrent.ConcurrentHashMap<String, Long>()

    fun filtered(key: String): List<CinemaCard> = filteredPages[key].orEmpty()
    fun putFiltered(key: String, value: List<CinemaCard>) {
        filteredPages[key] = value
        filteredAt[key] = System.currentTimeMillis()
    }
    /// 同一份筛选刚拉过就不要再拉：来回切 tab 时直接复用。
    fun isFilteredFresh(key: String, maxAgeMs: Long = 120_000L): Boolean =
        System.currentTimeMillis() - (filteredAt[key] ?: 0L) < maxAgeMs

    /// 榜单 / 院线 / 结构锁：切栏目会重建状态，这三份必须按栏目留住。
    /// 否则回来先少几行、等榜单到了再插回去，整页跟着往下跳。
    private val chartPages = java.util.concurrent.ConcurrentHashMap<CinemaChannel, List<CinemaChart>>()
    private val boxOfficePages = java.util.concurrent.ConcurrentHashMap<CinemaChannel, List<BoxOfficeItem>>()
    private val blockPages = java.util.concurrent.ConcurrentHashMap<CinemaChannel, List<CinemaBlock>>()

    fun charts(channel: CinemaChannel): List<CinemaChart> = chartPages[channel].orEmpty()
    fun putCharts(channel: CinemaChannel, value: List<CinemaChart>) { chartPages[channel] = value }
    fun boxOffice(channel: CinemaChannel): List<BoxOfficeItem> = boxOfficePages[channel].orEmpty()
    fun putBoxOffice(channel: CinemaChannel, value: List<BoxOfficeItem>) { boxOfficePages[channel] = value }
    fun blocks(channel: CinemaChannel): List<CinemaBlock> = blockPages[channel].orEmpty()
    fun putBlocks(channel: CinemaChannel, value: List<CinemaBlock>) { blockPages[channel] = value }

    /// 后台补齐：这一栏补到第几页了、是不是已经到底。
    fun nextFillPage(key: String): Int = fillNextPage[key] ?: 2
    fun setNextFillPage(key: String, page: Int) { fillNextPage[key] = page }
    fun isFillComplete(key: String): Boolean = key in fillComplete
    fun markFillComplete(key: String) { fillComplete += key }

    /// 显式重拉（点「重试」/ 换筛选）时把补齐进度清零，下次重新从第 2 页补。
    fun resetFill(key: String) {
        fillComplete -= key
        fillNextPage.remove(key)
    }

    fun markFetched(channel: CinemaChannel) { fetchedAt[channel] = System.currentTimeMillis() }

    /// 刚拉过就不要再拉：短时间内切回来直接复用，避免来回撞源。
    fun isFresh(channel: CinemaChannel, maxAgeMs: Long = 90_000L): Boolean =
        System.currentTimeMillis() - (fetchedAt[channel] ?: 0L) < maxAgeMs

    /// 各栏目的内容更新节奏不一样：资讯半小时就旧了，纪录片放一天也不心疼。
    fun refreshWindow(channel: CinemaChannel): Long = when (channel) {
        CinemaChannel.News -> 30 * 60_000L
        CinemaChannel.Short -> 2 * 3_600_000L
        CinemaChannel.Kids, CinemaChannel.Documentary, CinemaChannel.Concert -> 12 * 3_600_000L
        else -> 3 * 3_600_000L
    }

    fun needsRefresh(channel: CinemaChannel): Boolean =
        System.currentTimeMillis() - (fetchedAt[channel] ?: 0L) >= refreshWindow(channel)

    fun markFailed(channel: CinemaChannel) {
        failedCount[channel] = (failedCount[channel] ?: 0) + 1
        failedAt[channel] = System.currentTimeMillis()
    }

    fun clearFailed(channel: CinemaChannel) {
        failedCount.remove(channel)
        failedAt.remove(channel)
    }

    /// 连续失败两次之后退避 30 分钟，别让后台每 6 秒敲一次已经挂掉的站。
    fun isBackingOff(channel: CinemaChannel): Boolean {
        val count = failedCount[channel] ?: 0
        if (count < 2) return false
        return System.currentTimeMillis() - (failedAt[channel] ?: 0L) < 30 * 60_000L
    }

    fun clear() {
        homes.clear(); pages.clear(); typePages.clear(); fetchedAt.clear()
        failedCount.clear(); failedAt.clear()
        fillComplete.clear(); fillNextPage.clear()
    }
}

/// 冷启动预热：只把「上次停的那个栏目」的盘上片单铺进内存。
/// 十份片单全塞内存不值当（这台只有 2G），但当前这一栏先铺出来，
/// 首帧就有海报，不用盯着骨架等 SharedPreferences 解析完。
/// 只读盘不写新鲜度：后面照旧走网络刷新，用户看到的仍是新内容。
internal fun warmCinemaChannel(context: Context, sectionName: String) {
    if (sectionName.isBlank()) return
    val section = TvSection.entries.firstOrNull { it.name == sectionName } ?: return
    if (section !in TvSection.cinemaAll) return
    val channel = section.toCinemaChannel()
    val store = TvCinemaCacheStore(context)
    if (channel == CinemaChannel.Recommend) {
        if (TvCinemaMemory.home(channel) != null) return
        runCatching { store.loadHome() }.getOrNull()?.let { TvCinemaMemory.putHome(channel, it) }
    } else {
        if (TvCinemaMemory.cards(channel).isNotEmpty()) return
        val cards = runCatching { store.loadChannel(channel) }.getOrNull().orEmpty()
        if (cards.isNotEmpty()) TvCinemaMemory.putCards(channel, cards)
    }
}

/// 「观看记录 → 继续看」的交接点：历史页把卡片放进来，影院页落地后直接打开详情。
internal object TvCinemaDeepLink {
    @Volatile
    var pending: CinemaCard? = null

    /// 搜索里按 OK = 现在就看：详情页一拿到集数就起播，不用再按一次「立即播放」。
    @Volatile
    var pendingAutoPlay: Boolean = false
}

/// 影院的页面栈：详情 ↔ 人物作品可以互相叠，返回逐层退。
internal sealed interface TvCinemaRoute {
    /// 详情页两种入口共用：可播卡（有源）与资料卡（`metaOnly = true`，先铺资料再后台找源）。
    /// `autoPlay`：从搜索「直接播放」进来的，落地即起播。
    data class Detail(val card: CinemaCard, val autoPlay: Boolean = false) : TvCinemaRoute

    data class Person(
        val name: String,
        val role: String,
        val photo: String? = null,
        /// 豆瓣人物 id：演职员表里拿到就顺手带过来，没有就靠姓名去 TMDB 猜。
        val celebrityId: String? = null,
    ) : TvCinemaRoute
}

// MARK: 分类页栅格

/// 行尾「查看全部」：这一行是从哪个栏目、哪一块进来的，以及打开时已经在手上的卡。
/// 片池补齐后按同一行标题重算，所以这里只用它做首屏兜底与返回标题。
private data class CinemaSeeAllRow(
    val channel: CinemaChannel,
    val title: String,
    val initial: List<CinemaCard>,
    /// 推荐页这一行对应的 rail 类型：非空时「查看全部」可以继续翻源站首页，按同一语义接长。
    val kind: CinemaRailKind? = null,
)

/// 分类栅格的光标与滚动位置：由 `TvCinemaShelf` 按栏目持有。
/// 详情页打开时栅格整段卸载，光标留在这一层，返回后落回原来那张。
internal class CinemaGridCursor {
    val indexState = mutableIntStateOf(0)
    val rowState = LazyListState()
}

/// 分类页栅格。筛选 / 排序 / 列数 / 布局全部搬到右侧「筛选台」与「频道面板」，
/// 这里不再放工具条——上半部分只剩一行不可聚焦的说明，焦点只走海报。
@Composable
private fun CinemaGridScreen(
    channel: CinemaChannel,
    /// 标题：普通栏目用 channel.label，站点分类时用分类名（「短剧」分类要切竖版）。
    title: String = channel.label,
    cards: List<CinemaCard>,
    filter: CinemaFilter,
    columns: Int,
    compact: Boolean,
    /// 片单还是空的、但仍在拉：铺栅格骨架。
    skeleton: Boolean = false,
    /// 整页榜单：每张海报右下角标名次（1–3 用强调色）。
    ranks: List<Int>? = null,
    /// 页头一行标题（榜单页用）：`豆瓣电影 Top250 · 250 部`。
    header: String? = null,
    watched: Map<String, Float>,
    /// 光标与滚动位置由上层持有：详情页返回后按原位复原。
    cursorState: CinemaGridCursor,
    focus: FocusRequester,
    /// 打开这一页时把焦点抢到栅格上（整页榜单 / 查看全部）：慢机器首次组合要一两秒，
    /// 只在外面按固定延时催一次会落空，方向键就跑到顶栏去了。
    autoFocus: Boolean = false,
    onClearFilter: () -> Unit,
    onOpen: (CinemaCard) -> Unit,
    /// 光标停留预热：停住 300ms 就提前抓详情。
    onPreview: (CinemaCard) -> Unit = {},
    onNearEnd: () -> Unit,
    onUpToTabs: () -> Unit,
    /// 返回键：整页榜单 / 查看全部是「页」，返回关闭它们；普通分类栅格与向上出页同一动作。
    onBack: () -> Unit = onUpToTabs,
) {
    val palette = LocalTvPalette.current
    // 短剧封面是 9:16：整栅格统一切成竖版，否则每张都被裁掉上下半截。
    // 只按频道判定（不是逐图判定）：同一行的卡片高度必须一致，否则栅格会歪。
    val cardRatio = if (channel == CinemaChannel.Short || title.contains("短剧")) 9f / 16f else 2f / 3f
    // 光标只跟栏目绑定：卡片数会随补源 / 翻页变化，绑 size 会把光标打回第一张。
    // 状态放在上层，详情页返回后仍是原来那张。
    var cursor by cursorState.indexState
    // 同首页：光标圈只在内容区真的持有焦点时才画。
    var hasFocus by remember { mutableStateOf(false) }
    // 滚动位置随光标一起放在上层：切栏目后不能沿用上一栏的滚动位置。
    val rowState = cursorState.rowState
    val rows = (cards.size + columns - 1) / columns
    // 用户已经按过键：说明焦点要么已经落好、要么是他自己挪走的，别再抢回来。
    var keySeen by remember { mutableStateOf(false) }
    // 连按 / 长按加速：四个方向各一份，单点按仍是 1 格。
    val repeatUp = remember { CinemaKeyRepeat() }
    val repeatDown = remember { CinemaKeyRepeat() }
    val repeatLeft = remember { CinemaKeyRepeat() }
    val repeatRight = remember { CinemaKeyRepeat() }
    // 打开整页榜单 / 查看全部时自己把焦点抢过来：慢机器上组合与测量要一两秒，
    // 外层那次 320ms 的定时请求常常落在尚未挂上的节点上，焦点就掉到顶栏「搜索」。
    LaunchedEffect(autoFocus) {
        if (!autoFocus) return@LaunchedEffect
        repeat(40) {
            if (hasFocus || keySeen) return@LaunchedEffect
            runCatching { focus.requestFocus() }
            kotlinx.coroutines.delay(60)
        }
    }
    // 切栏目时焦点若还在内容区：交回顶栏，别在别人的片单里按 OK。
    // 必须是「真的换了栏目」才退：整页榜单 / 查看全部首次组合就会把焦点抢到栅格上，
    // 以前这里会把它误判成换栏目，刚打开就被 onUpToTabs 关回去（看起来像点了个寂寞）。
    var lastChannel by remember { mutableStateOf(channel) }
    LaunchedEffect(channel) {
        if (channel == lastChannel) return@LaunchedEffect
        lastChannel = channel
        if (hasFocus) onUpToTabs()
    }

    // 列表变短时把光标收回有效范围。
    LaunchedEffect(cards.size, columns) {
        cursor = cursor.coerceIn(0, cards.lastIndex.coerceAtLeast(0))
    }

    LaunchedEffect(cursor, columns) {
        val row = cursor / columns
        runCatching { rowState.animateScrollToItem(row) }
        if (row >= rows - 2) onNearEnd()
    }

    // 光标停住 300ms 再预热：快速滑过海报墙时不发请求。
    LaunchedEffect(cursor, hasFocus, cards) {
        if (!hasFocus) return@LaunchedEffect
        val card = cards.getOrNull(cursor) ?: return@LaunchedEffect
        kotlinx.coroutines.delay(300)
        onPreview(card)
    }

    // 快览浮层：光标在某一格停住 400ms 才浮出来，一动就收。
    // 电视上没法悬停，这一块就是「不进详情也能判断要不要看」的那一眼。
    var peek by remember { mutableStateOf<CinemaCard?>(null) }
    LaunchedEffect(cursor, hasFocus, cards.size) {
        if (!hasFocus) {
            peek = null
            return@LaunchedEffect
        }
        delay(400)
        peek = cards.getOrNull(cursor)
    }
    val peekAlpha by animateFloatAsState(if (peek != null && hasFocus) 1f else 0f, tween(160), label = "peekAlpha")

    Column(
        Modifier
            .fillMaxSize()
            .onFocusChanged { hasFocus = it.isFocused }
            .focusRequester(focus)
            .focusable()
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                keySeen = true
                when (event.key) {
                    Key.DirectionLeft -> {
                        val step = repeatLeft.step()
                        if (cursor > 0) cursor = (cursor - step).coerceAtLeast(0)
                        true
                    }
                    Key.DirectionRight -> {
                        val step = repeatRight.step()
                        if (cursor < cards.lastIndex) cursor = (cursor + step).coerceAtMost(cards.lastIndex)
                        true
                    }
                    Key.DirectionUp -> {
                        // 连按 / 长按：一次退好几行，退过顶就直接回顶栏，不用一行一行磨。
                        val step = repeatUp.step()
                        if (cards.isEmpty() || cursor - columns * step < 0) onUpToTabs()
                        else cursor -= columns * step
                        true
                    }
                    Key.DirectionDown -> {
                        val step = repeatDown.step()
                        if (cursor + columns * step <= cards.lastIndex) cursor += columns * step
                        true
                    }
                    Key.DirectionCenter, Key.Enter -> {
                        if (cards.isEmpty()) {
                            // 空态按钮原来不可达（父层无条件吞 OK），现在把 OK 让给它。
                            if (!filter.isDefault) onClearFilter()
                        } else {
                            cards.getOrNull(cursor)?.let(onOpen)
                        }
                        true
                    }
                    Key.Back -> { onBack(); true }
                    else -> false
                }
            },
    ) {
        // 筛选状态改由顶栏那颗按钮承载（小圆点 + 聚焦展开条件），这里不再占一行。
        if (header != null) {
            Row(
                Modifier.fillMaxWidth().padding(start = 16.dp, top = 10.dp, end = 16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    header,
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = palette.text,
                )
                Spacer(Modifier.weight(1f))
                Text(
                    if (ranks != null) "按名次排 · 按返回退出" else "滚到底继续补 · 按返回退出",
                    fontSize = 9.sp,
                    color = palette.text3,
                )
            }
        }
        if (cards.isEmpty()) {
            // 空态不再弹「XX 还没有片」：切栏目时那句提示闪一下反而像出错。
            // 还在拉就铺同构骨架，拉完了就留空（顶栏筛选可以自己改）。
            if (skeleton) CinemaGridSkeleton(columns = columns, compact = compact)
            return@Column
        }

        Box(Modifier.fillMaxSize()) {
            LazyColumn(
                state = rowState,
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = 12.dp, end = 12.dp, top = 16.dp, bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(if (compact) 6.dp else 12.dp),
            ) {
                items(rows) { rowIndex ->
                    Row(horizontalArrangement = Arrangement.spacedBy(if (compact) 6.dp else 10.dp)) {
                        for (column in 0 until columns) {
                            val index = rowIndex * columns + column
                            val card = cards.getOrNull(index)
                            if (card == null) {
                                Spacer(Modifier.weight(1f).aspectRatio(cardRatio))
                            } else {
                                Box(Modifier.weight(1f)) {
                                    PosterCard(
                                        card,
                                        selected = hasFocus && index == cursor,
                                        watchedPercent = watched[card.key],
                                        onClick = { onOpen(card) },
                                        modifier = Modifier.fillMaxWidth(),
                                        ratio = cardRatio,
                                    )
                                    // 榜单页：名次贴在右下角（左上角是画质 / 多源角标，右上角是评分）。
                                    ranks?.getOrNull(index)?.let { rank ->
                                        Text(
                                            rank.toString(),
                                            fontSize = if (rank <= 3) 13.sp else 10.sp,
                                            fontWeight = FontWeight.Black,
                                            color = if (rank <= 3) palette.accent else Color.White.copy(alpha = 0.92f),
                                            modifier = Modifier
                                                .align(Alignment.BottomEnd)
                                                .padding(end = 8.dp, bottom = 7.dp)
                                                .background(Color.Black.copy(alpha = 0.55f), RoundedCornerShape(6.dp))
                                                .padding(horizontal = 5.dp, vertical = 1.dp),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
            // 悬停快览：贴右下角浮一块，不改变栅格版式，也不抢焦点。
            val peekCard = peek
            if (peekCard != null) {
                CinemaPeekPanel(
                    card = peekCard,
                    watchedPercent = watched[peekCard.key],
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(end = 18.dp, bottom = 16.dp)
                        .graphicsLayer { alpha = peekAlpha },
                )
            }
        }
    }
}

/// 海报墙上的悬停快览：一张缩略 + 评分 / 集数 / 源数 / 一句备注。
/// 只为「要不要点进去」服务，所以不放大、不弹层，就是右下角一小块。
@Composable
private fun CinemaPeekPanel(card: CinemaCard, watchedPercent: Float?, modifier: Modifier = Modifier) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    Row(
        modifier
            .width(420.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(palette.surface.copy(alpha = 0.96f))
            .border(1.dp, palette.line, RoundedCornerShape(12.dp))
            .padding(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .width(54.dp)
                .height(81.dp)
                .clip(RoundedCornerShape(8.dp))
                .background(palette.surface2),
        ) {
            if (card.cover.isNotBlank()) {
                AsyncImage(
                    model = posterRequest(context, card.cover),
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        Column(Modifier.padding(start = 10.dp)) {
            Text(
                card.title,
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val meta = listOfNotNull(
                card.shownRating?.let { String.format(java.util.Locale.US, "★ %.1f", it) },
                card.episodeCount?.takeIf { it > 1 }?.let { "$it 集" },
                if (card.sourceCount > 1) "${card.sourceCount} 源" else null,
                watchedPercent?.let { "看到 ${(it * 100).toInt()}%" },
            ).joinToString(" · ")
            if (meta.isNotBlank()) {
                Text(meta, fontSize = 10.sp, color = palette.accent, modifier = Modifier.padding(top = 3.dp))
            }
            if (card.remark.isNotBlank()) {
                Text(
                    card.remark,
                    fontSize = 9.sp,
                    color = palette.text3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 2.dp),
                )
            }
        }
    }
}

// MARK: 环境光

/// 影院的「杂志浅色」底：暖纸色 + 极淡的强调色晕染 + 一条顶部细规线。
/// 深色主题下自动换成暗场版本，不再是一块高饱和的彩色渐变。
@Composable
internal fun CinemaAmbient(modifier: Modifier = Modifier) {
    val palette = LocalTvPalette.current
    val accent = palette.accent
    val light = !palette.dark
    val paper = Color(0xFFFFF9F0)
    val drift = rememberInfiniteTransition(label = "cinema-ambient")
    val phase by drift.animateFloat(
        initialValue = 0f,
        targetValue = (2 * Math.PI).toFloat(),
        animationSpec = infiniteRepeatable(tween(26_000, easing = LinearEasing)),
        label = "cinema-ambient-phase",
    )
    val breath by drift.animateFloat(
        initialValue = 0.8f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(5_200, easing = LinearEasing), RepeatMode.Reverse),
        label = "cinema-ambient-breath",
    )
    Canvas(modifier.fillMaxSize()) {
        val w = size.width
        val h = size.height
        if (light) {
            // 纸面：左上一点暖白，右下一点灰，整块像摊开的杂志内页。
            drawRect(
                Brush.radialGradient(
                    colors = listOf(paper, Color.Transparent),
                    center = Offset(w * 0.18f, h * 0.02f),
                    radius = w * 0.9f,
                ),
            )
            drawRect(
                Brush.radialGradient(
                    colors = listOf(Color(0x12000000), Color.Transparent),
                    center = Offset(w * 0.95f, h * 1.02f),
                    radius = w * 0.7f,
                ),
            )
        }
        // 强调色只留一层很淡的呼吸光，不再抢海报。
        val strength = if (light) 0.15f else 0.26f
        drawRect(
            Brush.radialGradient(
                colors = listOf(accent.copy(alpha = strength * breath), Color.Transparent),
                center = Offset(
                    w * (0.12f + 0.05f * kotlin.math.sin(phase)),
                    -h * 0.10f + h * 0.06f * kotlin.math.cos(phase),
                ),
                radius = w * 0.95f,
            ),
        )
        // 顶部一条 1px 的「页眉规线」，把内容托住。
        drawRect(
            brush = Brush.verticalGradient(
                0f to accent.copy(alpha = if (light) 0.30f else 0.5f),
                0.002f to Color.Transparent,
            ),
        )
    }
}

// MARK: 海报卡与状态页

@Composable
internal fun PosterCard(
    card: CinemaCard,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier.width(118.dp),
    /// 已看进度（0–1）：有值就在底部画一条进度条，第二行前面标「看到 x%」。
    watchedPercent: Float? = null,
    /// 焦点落上去时在卡内多展开一行信息（评分 / 集数 / 源数 / remark）。
    /// 电视上没法悬停，这一行就是「不进详情也能判断要不要看」。
    expandOnSelect: Boolean = false,
    /// 封面比例：短剧用 9:16，其余 2:3。同一栅格必须统一，否则行高会歪。
    ratio: Float = 2f / 3f,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    // 选中会轻微放大，遥控器横扫时能看出「焦点在哪一张」。
    val scale by animateFloatAsState(if (selected) 1.06f else 1f, label = "posterScale")
    Box(
        modifier
            .graphicsLayer {
                scaleX = scale
                scaleY = scale
            }
            .meClickable(onClick),
    ) {
        // 激活圈：选中时外扩一圈；未选中画一圈透明的占位，切换时版式不跳。
        Box(
            Modifier
                .matchParentSize()
                .border(
                    2.dp,
                    if (selected) palette.accent else Color.Transparent,
                    RoundedCornerShape(13.dp),
                ),
        )
        Column(Modifier.padding(3.dp)) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .aspectRatio(ratio)
                    .clip(RoundedCornerShape(10.dp))
                    .background(palette.surface)
                    .border(1.dp, palette.line, RoundedCornerShape(10.dp)),
            ) {
                if (card.cover.isNotBlank()) {
                    AsyncImage(
                        model = posterRequest(context, card.cover),
                        contentDescription = card.title,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                // 标题压在海报底部，和参考图一致：一眼看到片名，不用往下看。
                Box(
                    Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .height(54.dp)
                        .background(
                            Brush.verticalGradient(
                                listOf(Color.Transparent, Color.Black.copy(alpha = 0.85f)),
                            ),
                        ),
                )
                Row(
                    Modifier.align(Alignment.TopStart).padding(5.dp),
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    // 只留最硬的两个信号（多源 / 画质 / 新），不再把 remark 里的零碎都贴上。
                    card.hardBadges.forEach { PosterBadge(it, accent = it == "多源" || it.startsWith("新")) }
                }
                card.shownRating?.let { rating ->
                    // 有豆瓣 / TMDB 分时把出处写出来，避免和源站分数对不上时让人困惑。
                    val star = String.format(java.util.Locale.US, "%.1f", rating)
                    val label = if (card.shownRatingSource.isNotBlank()) "${card.shownRatingSource} $star" else "★ $star"
                    PosterBadge(
                        label,
                        modifier = Modifier.align(Alignment.TopEnd).padding(5.dp),
                    )
                }
                Column(
                    Modifier
                        .align(Alignment.BottomStart)
                        .fillMaxWidth()
                        .padding(horizontal = 6.dp, vertical = 5.dp),
                ) {
                    Text(
                        card.title,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (card.metaLine.isNotEmpty() || watchedPercent != null) {
                        Text(
                            buildString {
                                if (watchedPercent != null) append("看到 ${(watchedPercent * 100).toInt()}% · ")
                                append(card.metaLine)
                            }.trimEnd(' ', '·'),
                            fontSize = 8.sp,
                            color = if (watchedPercent != null) palette.accent else Color.White.copy(alpha = 0.72f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.padding(top = 1.dp),
                        )
                    }
                    if (selected && expandOnSelect) {
                        val detail = listOfNotNull(
                            card.shownRating?.let {
                                val star = String.format(java.util.Locale.US, "%.1f", it)
                                if (card.shownRatingSource.isNotBlank()) "${card.shownRatingSource} $star" else "★ $star"
                            },
                            card.episodeCount?.takeIf { it > 1 }?.let { "$it 集" },
                            if (card.sourceCount > 1) "${card.sourceCount} 源" else null,
                            card.remark.takeIf { it.isNotBlank() }?.take(10),
                        ).joinToString(" · ")
                        if (detail.isNotEmpty()) {
                            Text(
                                detail,
                                fontSize = 8.sp,
                                color = palette.accent,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.padding(top = 1.dp),
                            )
                        }
                    }
                    if (watchedPercent != null) {
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .padding(top = 4.dp)
                                .height(2.dp)
                                .clip(RoundedCornerShape(1.dp))
                                .background(Color.White.copy(alpha = 0.25f)),
                        ) {
                            Box(
                                Modifier
                                    .fillMaxWidth(watchedPercent.coerceIn(0f, 1f))
                                    .fillMaxHeight()
                                    .background(palette.accent),
                            )
                        }
                    }
                }
            }
        }
    }
}

/// 海报上的小角标（画质 / 源数 / 评分）：黑底半透明，提不到就不画。
@Composable
private fun PosterBadge(text: String, accent: Boolean = false, modifier: Modifier = Modifier) {
    val palette = LocalTvPalette.current
    Text(
        text,
        fontSize = 8.sp,
        color = if (accent) palette.bg else Color.White,
        modifier = modifier
            .background(
                if (accent) palette.accent else Color.Black.copy(alpha = 0.55f),
                RoundedCornerShape(4.dp),
            )
            .padding(horizontal = 4.dp, vertical = 1.dp),
    )
}

/// 封面按显示尺寸解码：这台机器的 GPU 很弱，一张 600×900 的海报按原图解，
/// 一屏 40 张就会把首帧拖到十几秒（实测直接 ANR）。
internal fun posterRequest(
    context: android.content.Context,
    url: String,
    width: Int = 240,
    height: Int = 360,
) = coil.request.ImageRequest.Builder(context)
    .data(url)
    .size(width, height)
    .crossfade(false)
    .build()

/// 统一的远程图模型：豆瓣图床（doubanio）必须带 Referer，先用 `TvChartImage` 落本地；
/// 其它图床直接给 URL。返回 null 表示豆瓣图还没下完，调用方先画占位，避免闪白框。
@Composable
internal fun rememberRemoteImage(url: String?): Any? {
    val context = LocalContext.current
    val value = url?.takeIf { it.isNotBlank() }
    var local by remember(value) { mutableStateOf<java.io.File?>(null) }
    LaunchedEffect(value) {
        local = if (value != null && value.contains("doubanio")) {
            withContext(Dispatchers.IO) { ai.luma.android.tv.cinema.TvChartImage.cached(context, value) }
        } else {
            null
        }
    }
    return if (value != null && value.contains("doubanio")) local else value
}

@Composable
internal fun CinemaCentered(accent: Color, message: String) {
    val palette = LocalTvPalette.current
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            CircularProgressIndicator(color = accent, strokeWidth = 2.dp)
            Text(message, fontSize = 11.sp, color = palette.text3, modifier = Modifier.padding(top = 10.dp))
        }
    }
}

/// 首屏骨架屏：按当前栏目的真实版式画占位，不是一排通用灰卡。
///
/// 形状和真页一致（主推阶梯三列 → 竖排 → 若干横排 → 榜单行），数据回来时是「原位填充」，
/// 不会出现骨架和内容两张脸、替换时整页跳一下。扫光与栏目页尾部补充共用 `cinemaShimmer()`。
@Composable
private fun CinemaMagazineSkeleton(channel: CinemaChannel) {
    val palette = LocalTvPalette.current
    val shimmer = cinemaShimmer()

    Box(Modifier.fillMaxSize()) {
    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = androidx.compose.foundation.layout.PaddingValues(top = 8.dp, bottom = 28.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        // 主推位：占位与真版式完全同构（版式由栏目决定），真图回来时不会跳一下。
        item {
            when (CinemaLayout.spotlightStyle(channel)) {
                SpotlightStyle.Billboard -> CinemaSkeletonBlock(
                    Modifier.padding(horizontal = 12.dp).fillMaxWidth().height(250.dp),
                    shimmer,
                )
                SpotlightStyle.Marquee -> Row(
                    Modifier.padding(horizontal = 12.dp).height(268.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    CinemaSkeletonBlock(Modifier.width(126.dp).height(214.dp), shimmer)
                    CinemaSkeletonBlock(Modifier.weight(1f).height(244.dp), shimmer)
                    CinemaSkeletonBlock(Modifier.width(126.dp).height(214.dp), shimmer)
                }
                SpotlightStyle.Picks -> Row(
                    Modifier.padding(horizontal = 12.dp).height(238.dp),
                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    CinemaSkeletonBlock(Modifier.weight(1f).fillMaxHeight(), shimmer)
                    Column(
                        Modifier.width(272.dp).fillMaxHeight(),
                        verticalArrangement = Arrangement.spacedBy(9.dp),
                    ) {
                        repeat(3) { CinemaSkeletonBlock(Modifier.fillMaxWidth().weight(1f), shimmer) }
                    }
                }
                SpotlightStyle.Duo -> Row(
                    Modifier.padding(horizontal = 12.dp).height(242.dp),
                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    CinemaSkeletonBlock(Modifier.weight(1f).fillMaxHeight(), shimmer)
                    Column(
                        Modifier.width(284.dp).fillMaxHeight(),
                        verticalArrangement = Arrangement.spacedBy(9.dp),
                    ) {
                        repeat(3) { CinemaSkeletonBlock(Modifier.fillMaxWidth().weight(1f), shimmer) }
                    }
                }
            }
        }
        when (channel) {
            CinemaChannel.Series -> item {
                // 七列周历：七根窄柱，每根三张小卡。
                Row(
                    Modifier.padding(horizontal = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    repeat(7) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            SkeletonBox(Modifier.fillMaxWidth().height(20.dp), shimmer)
                            repeat(3) { SkeletonBox(Modifier.fillMaxWidth().aspectRatio(3f / 2f), shimmer) }
                        }
                    }
                }
            }
            CinemaChannel.News, CinemaChannel.Sports -> item {
                // 时间流：一行一部的长条。
                Column(Modifier.padding(horizontal = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    repeat(5) { SkeletonBox(Modifier.fillMaxWidth().height(76.dp), shimmer) }
                }
            }
            CinemaChannel.Short -> item {
                Row(
                    Modifier.padding(horizontal = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    repeat(7) { SkeletonBox(Modifier.width(112.dp).aspectRatio(9f / 16f), shimmer) }
                }
            }
            CinemaChannel.Kids -> item { SkeletonGrid(4, 2, shimmer) }
            CinemaChannel.Movie -> {
                item { SkeletonRail(shimmer) }
                item { SkeletonGrid(5, 2, shimmer) }
            }
            CinemaChannel.Variety -> {
                item { SkeletonWideRail(shimmer) }
                item { SkeletonGrid(6, 1, shimmer) }
            }
            CinemaChannel.Anime -> item { SkeletonRail(shimmer) }
            else -> {
                item { SkeletonRail(shimmer) }
                item { SkeletonGrid(5, 2, shimmer) }
            }
        }
        // 榜单行：所有栏目基本都有一个，先用同样高度的横排占住。
        item { SkeletonRail(shimmer) }
    }
    }
}

@Composable
private fun SkeletonBox(modifier: Modifier, shimmer: CinemaShimmer) {
    CinemaSkeletonBlock(modifier, shimmer)
}

@Composable
private fun SkeletonRail(shimmer: CinemaShimmer) {
    Row(
        Modifier.padding(horizontal = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        repeat(6) {
            SkeletonBox(Modifier.width(118.dp).aspectRatio(2f / 3f), shimmer)
        }
    }
}

@Composable
private fun SkeletonWideRail(shimmer: CinemaShimmer) {
    Row(
        Modifier.padding(horizontal = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        repeat(4) {
            SkeletonBox(Modifier.width(300.dp).aspectRatio(16f / 9f), shimmer)
        }
    }
}

/// 分类页整页栅格骨架：行高 / 列数 / 比例都跟真页一致，
/// 数据回来是「原位填充」，不会先看到杂志页的假骨架再整屏换一次。
@Composable
private fun CinemaGridSkeleton(columns: Int, compact: Boolean = false) {
    val shimmer = cinemaShimmer()
    Column(
        Modifier.fillMaxSize().padding(start = 12.dp, end = 12.dp, top = 16.dp),
        verticalArrangement = Arrangement.spacedBy(if (compact) 6.dp else 12.dp),
    ) {
        repeat(4) {
            Row(horizontalArrangement = Arrangement.spacedBy(if (compact) 6.dp else 10.dp)) {
                repeat(columns) {
                    Box(Modifier.weight(1f)) {
                        SkeletonBox(Modifier.fillMaxWidth().aspectRatio(2f / 3f), shimmer)
                    }
                }
            }
        }
    }
}

@Composable
private fun SkeletonGrid(columns: Int, rows: Int, shimmer: CinemaShimmer) {
    Column(
        Modifier.padding(horizontal = 12.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        repeat(rows) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                repeat(columns) {
                    Box(Modifier.weight(1f)) {
                        SkeletonBox(Modifier.fillMaxWidth().aspectRatio(2f / 3f), shimmer)
                    }
                }
            }
        }
    }
}

@Composable
internal fun CinemaNotice(title: String, body: String, action: String?, onAction: () -> Unit) {
    val palette = LocalTvPalette.current
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(26.dp)) {
            Text(title, fontSize = 16.sp, fontWeight = FontWeight.Bold, color = palette.text)
            Text(
                body,
                fontSize = 11.sp,
                color = palette.text3,
                modifier = Modifier.padding(top = 8.dp).width(520.dp),
            )
            if (action != null) {
                Text(
                    action,
                    fontSize = 12.sp,
                    color = palette.bg,
                    modifier = Modifier
                        .padding(top = 14.dp)
                        .background(palette.accent, RoundedCornerShape(8.dp))
                        .meClickable(onAction)
                        .padding(horizontal = 14.dp, vertical = 7.dp),
                )
            }
        }
    }
}

// MARK: 筛选落盘

/// 每栏目筛选 → JSON。键用枚举 name，坏数据在读取时自动丢弃。
private fun encodeChannelFilters(
    filters: Map<CinemaChannel, CinemaFilter>,
    global: CinemaFilter,
): String {
    val root = org.json.JSONObject()
    filters.forEach { (channel, filter) -> root.put(channel.name, filter.toJson()) }
    root.put("__global", global.toJson())
    return root.toString()
}

private fun decodeChannelFilters(
    raw: String,
): Pair<Map<CinemaChannel, CinemaFilter>, CinemaFilter> {
    val fallback = emptyMap<CinemaChannel, CinemaFilter>() to CinemaFilter()
    if (raw.isBlank()) return fallback
    val root = runCatching { org.json.JSONObject(raw) }.getOrNull() ?: return fallback
    val map = mutableMapOf<CinemaChannel, CinemaFilter>()
    val keys = root.keys()
    while (keys.hasNext()) {
        val name = keys.next()
        if (name == "__global") continue
        val channel = CinemaChannel.entries.firstOrNull { it.name == name } ?: continue
        root.optJSONObject(name)?.let { map[channel] = it.toCinemaFilter() }
    }
    return map to (root.optJSONObject("__global")?.toCinemaFilter() ?: CinemaFilter())
}

private fun CinemaFilter.toJson(): org.json.JSONObject = org.json.JSONObject()
    .put("type", type ?: org.json.JSONObject.NULL)
    .put("area", area ?: org.json.JSONObject.NULL)
    .put("year", year ?: org.json.JSONObject.NULL)
    .put("order", order.name)

private fun org.json.JSONObject.toCinemaFilter(): CinemaFilter = CinemaFilter(
    type = optString("type").takeIf { it.isNotBlank() && it != "null" },
    area = optString("area").takeIf { it.isNotBlank() && it != "null" },
    year = if (isNull("year")) null else optInt("year", 0).takeIf { it > 0 },
    order = CinemaOrder.entries.firstOrNull { it.name == optString("order") } ?: CinemaOrder.Latest,
)

/// 「片少的地区」→ JSON：频道 name → [地区]。空集合的频道不写，省得越存越大。
private fun encodeThinRegions(thin: Map<CinemaChannel, Set<String>>): String {
    val root = org.json.JSONObject()
    thin.forEach { (channel, areas) ->
        if (areas.isEmpty()) return@forEach
        val array = org.json.JSONArray()
        areas.sorted().forEach { array.put(it) }
        root.put(channel.name, array)
    }
    return root.toString()
}

private fun decodeThinRegions(raw: String): Map<CinemaChannel, Set<String>> {
    if (raw.isBlank()) return emptyMap()
    val root = runCatching { org.json.JSONObject(raw) }.getOrNull() ?: return emptyMap()
    val result = mutableMapOf<CinemaChannel, Set<String>>()
    val keys = root.keys()
    while (keys.hasNext()) {
        val name = keys.next()
        val channel = CinemaChannel.entries.firstOrNull { it.name == name } ?: continue
        val array = root.optJSONArray(name) ?: continue
        val areas = (0 until array.length()).mapNotNull { index ->
            array.optString(index).takeIf { it.isNotBlank() }
        }.toSet()
        if (areas.isNotEmpty()) result[channel] = areas
    }
    return result
}