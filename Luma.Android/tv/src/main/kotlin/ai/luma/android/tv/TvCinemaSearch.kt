package ai.luma.android.tv

/// 影院搜索：左边一个「输入台」，右边一整面「结果墙」。
///
/// 设计取舍：
/// - 不用五个分栏让用户来回切：站内可播 + 豆瓣 / TMDB / 优酷 / B站的资料**一次问完**，
///   同名条目在合并时并成一条，徽标上标出「站内 3 源 · 豆瓣」。用户看到的是一份结果，
///   而不是五份谁也不知道该看哪一份的列表。
/// - 边打边搜：每敲一个字母 280ms 后自动开搜，结果直接铺到右边，不用再按「确定」。
/// - 遥控器友好：A–Z 内嵌键盘 + 拼音首字母候选（lldq → 流浪地球），
///   OK 进详情、← 回键盘、↑ 到筛选条，全程不用调系统输入法；
///   真要打长中文仍然可以按菜单键走手机扫码（复用统一输入台）。

import ai.luma.android.core.Net
import ai.luma.android.tv.cinema.CinemaCard
import ai.luma.android.tv.cinema.CinemaChartItem
import ai.luma.android.tv.cinema.TvBilibili
import ai.luma.android.tv.cinema.TvCinemaRepository
import ai.luma.android.tv.cinema.TvDouban
import ai.luma.android.tv.cinema.TvMetaExtra
import ai.luma.android.tv.cinema.TvTmdbPeople
import ai.luma.android.tv.cinema.TvYouku
import ai.luma.android.tv.data.TvPrefs
import ai.luma.android.tv.input.TvInputRelay
import ai.luma.android.tv.input.TvPinyin
import ai.luma.android.tv.settings.meClickable
import ai.luma.android.tv.settings.qrBitmap
import ai.luma.android.tv.theme.LocalTvPalette
import ai.luma.android.tv.theme.TvPalette
import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.scrollBy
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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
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
import org.json.JSONArray
import java.net.URLEncoder
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/// 影院搜索用到的外部资料源：豆瓣 / TMDB / 优酷 / B站。
/// 只在这里各建一次，避免每敲一个字都重建客户端。
internal class CinemaSearchSources(context: Context) {
    val douban = TvDouban(context)
    val tmdb = TvTmdbPeople(context)
    val youku = TvYouku(context)
    val bili = TvBilibili(context)
}

/// 一条源这次问到了什么：结果墙上的小圆点靠它变色。
internal enum class SrcState { Asking, Done, Empty }

/// 结果墙的筛选条。前两档是「能不能看」，后面几档是「谁给的资料」。
private val SEARCH_FILTERS = listOf("全部", "可播", "豆瓣", "TMDB", "优酷", "B站")

/// 内嵌键盘：字母页 / 数字符号页，两页同为 7 列 4 行，右下角「123 / ABC」互切。
/// 退格与清空不再占键位：它们挪到输入框正下方的工具条，随时可点（见 `ToolsRow`）。
private val LETTER_ROWS: List<List<String>> = listOf(
    listOf("A", "B", "C", "D", "E", "F", "G"),
    listOf("H", "I", "J", "K", "L", "M", "N"),
    listOf("O", "P", "Q", "R", "S", "T", "U"),
    listOf("V", "W", "X", "Y", "Z", "空格", "123"),
)

private val DIGIT_ROWS: List<List<String>> = listOf(
    listOf("1", "2", "3", "4", "5", "6", "7"),
    listOf("8", "9", "0", "-", "·", ":", "'"),
    listOf("(", ")", "&", "+", "%", "#", "@"),
    listOf("ABC", "空格", "!", "?", "/", "…", "—"),
)

private fun keyRows(page: Int): List<List<String>> = if (page == 0) LETTER_ROWS else DIGIT_ROWS
private const val KEY_COLUMNS = 7

/// 合并后的一行结果：站内可播卡与外部资料条目是同一行的两种形态。
/// `card` 非空 = 现在就能播；`item` 非空 = 只有资料，点开时先铺资料再后台找片。
private data class SearchHit(
    val title: String,
    val poster: String?,
    val meta: String,
    val rating: Double?,
    val badges: List<String>,
    val card: CinemaCard?,
    val item: TvMetaExtra?,
    /// 相关度分：精确 > 前缀 > 包含 > 拼音。结果墙按它排，可播 / 评分只当加分项。
    val score: Int = 0,
) {
    val playable: Boolean get() = card != null
}

/// 焦点分区：0 输入框 / 1 候选条 / 2 键盘 / 3 结果 / 4 筛选条 / 5 工具条（退格 · 清空 · 清历史 · 手机打字）。
private const val AREA_FIELD = 0
private const val AREA_CHIPS = 1
private const val AREA_KEYS = 2
private const val AREA_LIST = 3
private const val AREA_FILTER = 4
private const val AREA_TOOLS = 5

/// 一次搜索的「会话」：从搜索点进详情时整页会被卸载，退回来要还是刚才那一屏
/// （同一个关键词、同一批结果、光标还停在原处）。所以这些状态不随页面走，放在壳层记着。
internal class CinemaSearchSession {
    val query = mutableStateOf("")
    val siteCards = mutableStateOf<List<CinemaCard>>(emptyList())
    val pinyinCards = mutableStateOf<List<CinemaCard>>(emptyList())
    val guessCards = mutableStateOf<List<CinemaCard>>(emptyList())
    val doubanHits = mutableStateOf<List<TvMetaExtra>>(emptyList())
    val tmdbHits = mutableStateOf<List<TvMetaExtra>>(emptyList())
    val youkuHits = mutableStateOf<List<TvMetaExtra>>(emptyList())
    val biliHits = mutableStateOf<List<TvMetaExtra>>(emptyList())
    val srcStates = mutableStateMapOf<String, SrcState>()
    val area = mutableIntStateOf(AREA_KEYS)
    val keyPage = mutableIntStateOf(0)
    val keyIndex = mutableIntStateOf(0)
    val chipIndex = mutableIntStateOf(0)
    val filterIndex = mutableIntStateOf(0)
    val cursor = mutableIntStateOf(0)
    val toolIndex = mutableIntStateOf(0)
    val visibleLimit = mutableIntStateOf(10)
    val sitePage = mutableIntStateOf(1)
    val listState = androidx.compose.foundation.lazy.LazyListState()
}

@Composable
internal fun TvCinemaSearchOverlay(
    repo: TvCinemaRepository,
    sources: CinemaSearchSources,
    /// 会话：页面临时关掉（进详情）再回来时，关键词与结果都从这里原样铺回。
    session: CinemaSearchSession = remember { CinemaSearchSession() },
    /// `autoPlay`：结果墙里按 OK 是「现在就看」，可播项直接起播；按右键（false）才进详情。
    onOpen: (CinemaCard, autoPlay: Boolean) -> Unit,
    onOpenMeta: (CinemaChartItem) -> Unit,
    onClose: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val prefs = remember(context) { TvPrefs(context) }

    var query by session.query
    var siteCards by session.siteCards
    /// 拼音 / 首字母命中的本地卡片：跟站内结果一起进结果墙，打 `casesc` 直接出《长安十二时辰》。
    var pinyinCards by session.pinyinCards
    /// 拼音经「内置词典 / 在线转汉字」换成的中文再搜到的卡（第二条兜底路径）。
    var guessCards by session.guessCards
    var doubanHits by session.doubanHits
    var tmdbHits by session.tmdbHits
    var youkuHits by session.youkuHits
    var biliHits by session.biliHits
    val srcStates = session.srcStates
    var recent by remember { mutableStateOf(prefs.searchRecentList()) }
    /// 本地片名索引：所有栏目缓存 + 收藏 + 追更。拼音匹配与联想都查它，不再受「首页缓存有没有写」限制。
    var localIndex by remember { mutableStateOf<List<LocalEntry>>(emptyList()) }
    /// 内置片名词典（assets/search_titles.txt）：把拼音换成汉字用，覆盖本地索引没收录的常见片。
    var dictTitles by remember { mutableStateOf<List<String>>(emptyList()) }

    var area by session.area
    var keyPage by session.keyPage
    var keyIndex by session.keyIndex
    var chipIndex by session.chipIndex
    var filterIndex by session.filterIndex
    var cursor by session.cursor
    var toolIndex by session.toolIndex
    // 手机打字不另开一层浮层：扫码卡片直接长在键区的位置上（同一个页面、同一块屏幕）。
    // 每次进搜索页都从「收着」开始：退回来时不该自己再把扫码页铺开。
    var phoneOn by remember { mutableStateOf(false) }
    var phoneUrl by remember { mutableStateOf<String?>(null) }
    var phoneQr by remember { mutableStateOf<android.graphics.Bitmap?>(null) }
    var phoneSynced by remember { mutableIntStateOf(0) }
    var phoneError by remember { mutableStateOf<String?>(null) }
    val phoneRelay = remember { TvInputRelay() }
    // 结果墙分页：先铺 10 条，光标到底自动再加一页；本地看完再问源站第 2 页。
    var visibleLimit by session.visibleLimit
    var sitePage by session.sitePage
    var loadingMore by remember { mutableStateOf(false) }
    /// 拼音正在换汉字 / 正在拿换出来的中文问源站：别急着给用户看「没搜到」。
    var pinyinBusy by remember { mutableStateOf(false) }

    val rootFocus = remember { FocusRequester() }
    val listState = session.listState
    val scope = rememberCoroutineScope()

    // 本地片名索引：把「所有栏目缓存 + 收藏 + 追更」合成一份，拼音、联想、相关度都查它。
    // 以前只用首页缓存，片名不在首页里时打首字母永远搜不到——`casesc` 找不到《长安十二时辰》
    // 就是这个原因（五个源又只认汉字，拉丁串发过去必然空）。
    LaunchedEffect(Unit) {
        repeat(4) { attempt ->
            val entries = withContext(Dispatchers.IO) {
                val seen = HashSet<String>(4096)
                val out = ArrayList<LocalEntry>(4096)
                fun add(card: CinemaCard) {
                    val title = card.title.trim()
                    if (title.isEmpty()) return
                    if (!seen.add(TvCinemaRepository.mergeKey(title))) return
                    out += LocalEntry(title, card)
                }
                runCatching { repo.cachedHomeAsync() }.getOrNull()?.let { home ->
                    home.hero.forEach(::add)
                    home.rails.forEach { rail -> rail.cards.forEach(::add) }
                }
                ai.luma.android.tv.cinema.CinemaChannel.entries.forEach { channel ->
                    runCatching { repo.cachedChannelAsync(channel) }.getOrNull()?.forEach(::add)
                }
                runCatching { ai.luma.android.tv.cinema.TvCinemaFavoriteStore(context).all() }
                    .getOrDefault(emptyList())
                    .forEach { add(it.toCard()) }
                runCatching { ai.luma.android.tv.cinema.TvCinemaUpdateStore(context).all() }
                    .getOrDefault(emptyList())
                    .forEach { add(it.toCard()) }
                out
            }
            android.util.Log.i("LumaSearch", "本地索引第${attempt + 1}轮：${entries.size} 条")
            if (entries.isNotEmpty()) {
                localIndex = entries
                // 预热拼音缓存：弱盒子上第一次敲字母会卡一下，就是这几千次 ICU 音译挤在同一帧。
                // 打开搜索页后在后台先算好，真正敲字时只剩查表。每 64 条让一次，别把首帧抢了。
                withContext(Dispatchers.Default) {
                    entries.forEachIndexed { index, entry ->
                        TvPinyin.initialsVariants(entry.title)
                        if (index % 64 == 0) kotlinx.coroutines.yield()
                    }
                }
                return@LaunchedEffect
            }
            if (attempt < 3) delay(1_500)
        }
    }

    // 内置片名词典：只存片名，拼音在运行时算并进缓存，体积小、离线可用。
    LaunchedEffect(Unit) {
        dictTitles = withContext(Dispatchers.IO) {
            runCatching {
                context.assets.open("search_titles.txt").bufferedReader().useLines { lines ->
                    lines.map { it.trim() }.filter { it.isNotEmpty() }.distinct().toList()
                }
            }.getOrDefault(emptyList())
        }
        android.util.Log.i("LumaSearch", "内置词典 ${dictTitles.size} 条")
        // 自检一行：拼音链路（多音字变体）坏了没有，看日志就知道，不用在电视上敲一遍。
        android.util.Log.i(
            "LumaSearch",
            "拼音自检 casesc → " + dictTitles.filter { TvPinyin.matches(it, "casesc") }.take(3),
        )
    }

    // 拼音 / 首字母：先查本地索引；本地没有就把拼音换成汉字再搜一次源站。
    // 换出来的中文结果按词缓存在内存里：连着敲 `c`→`ca`→`cas`… 时命中同一个词，
    // 不会再为每个字母都往源站发一遍（这也是「越往后越卡」的一半原因）。
    val guessCache = remember { mutableMapOf<String, List<CinemaCard>>() }
    LaunchedEffect(query, localIndex, dictTitles) {
        val typed = query.trim().lowercase()
        pinyinCards = emptyList()
        guessCards = emptyList()
        pinyinBusy = false
        if (typed.length < 2 || typed.any { it.code > 127 }) return@LaunchedEffect
        pinyinBusy = true
        try {
            val matched = withContext(Dispatchers.Default) {
                localIndex.asSequence()
                    .filter { TvPinyin.matches(it.title, typed) }
                    .sortedByDescending { relevance(it.title, typed) }
                    .take(30)
                    .map { it.card }
                    .toList()
            }
            pinyinCards = matched
            if (matched.isNotEmpty()) return@LaunchedEffect

            // 本地索引没收录：内置词典把拼音换成汉字（离线，0 请求）。
            var candidates = withContext(Dispatchers.Default) {
                dictTitles.filter { TvPinyin.matches(it, typed) }.take(3)
            }
            // 词典也没有：问一次在线输入法（最多 2.5 秒，失败就当没有）。
            // 只在这串字母「像拼音」时才问（有元音）：`sp`、`zzzz` 这种问也白问，
            // 还会为每个字母排一条 2.5 秒的请求。
            if (candidates.isEmpty() && typed.any { it in "aeiou" }) {
                candidates = pinyinToHanzi(typed).take(3)
            }
            if (candidates.isEmpty()) {
                // 既换不出汉字，也不像拼音：可能是英文片名。只在「像单词」时问一次站内
                // （至少 4 位 + 有元音，`zzzz` 这种乱敲就别去占那 20 秒），
                // 也不碰四个资料源——拉丁串发给他们必然空，只会拖慢按键。
                val looksWord = typed.length >= 4 && typed.any { it in "aeiou" }
                if (looksWord) {
                    guessCards = guessCache[typed] ?: withContext(Dispatchers.IO) {
                        runCatching { repo.search(typed, page = 1) }.getOrDefault(emptyList())
                    }.also { guessCache[typed] = it }
                }
                return@LaunchedEffect
            }
            val picked = candidates.first()
            guessCards = guessCache[picked] ?: withContext(Dispatchers.IO) {
                runCatching { repo.search(picked, page = 1) }.getOrDefault(emptyList())
            }.also { guessCache[picked] = it }
        } finally {
            pinyinBusy = false
        }
    }

    // 合并：站内先铺，拼音命中的本地卡其次，资料源按同名补齐（只补空字段，不覆盖站内已有的封面与评分）。
    val allHits = remember(query, siteCards, pinyinCards, guessCards, doubanHits, tmdbHits, youkuHits, biliHits) {
        mergeHits(
            query = query.trim(),
            site = siteCards,
            local = pinyinCards + guessCards,
            metas = buildList {
                doubanHits.forEach { add("豆瓣" to it) }
                tmdbHits.forEach { add("TMDB" to it) }
                youkuHits.forEach { add("优酷" to it) }
                biliHits.forEach { add("B站" to it) }
            },
        )
    }
    val hits = remember(allHits, filterIndex) {
        when (SEARCH_FILTERS[filterIndex]) {
            "全部" -> allHits
            "可播" -> allHits.filter { it.playable }
            else -> allHits.filter { it.badges.contains(SEARCH_FILTERS[filterIndex]) }
        }
    }
    val counts = remember(allHits, siteCards, doubanHits, tmdbHits, youkuHits, biliHits) {
        listOf(
            allHits.size,
            allHits.count { it.playable },
            doubanHits.size,
            tmdbHits.size,
            youkuHits.size,
            biliHits.size,
        )
    }
    val busy = srcStates.values.any { it == SrcState.Asking } || pinyinBusy

    // 候选条：空查询给「最近 / 热词」，打字母给拼音候选，中文查询给相关条目。
    // 放到后台算：索引几千条 × 拼音音译，主线程算一次就是几十毫秒，连着敲字就成掉帧。
    val indexTitles = remember(localIndex) { localIndex.map { it.title } }
    var chips by remember { mutableStateOf<List<String>>(emptyList()) }
    LaunchedEffect(query, indexTitles, dictTitles, recent, allHits) {
        chips = withContext(Dispatchers.Default) {
            buildChips(query, indexTitles, dictTitles, recent, allHits)
        }
    }
    // 拼音示例不写死片名：拿索引里真实存在的一部，键出来一定点得到，不会「照提示打却是空的」。
    val pinyinSample = remember(indexTitles) {
        indexTitles.firstOrNull { title ->
            title.length in 2..6 && TvPinyin.initials(title).let { it.length >= 2 && it.length <= 6 }
        }?.let { TvPinyin.initials(it) to it }
    }

    // 换关键词 / 换筛选后光标可能越界。
    LaunchedEffect(hits.size, filterIndex, chips.size) {
        if (cursor > hits.lastIndex) cursor = hits.lastIndex.coerceAtLeast(0)
        if (chipIndex > chips.lastIndex) chipIndex = chips.lastIndex.coerceAtLeast(0)
        // 焦点所在的区域被清空了（结果没了 / 候选没了 / 关键词清空）：拉回键区（手机打字时回工具条），
        // 不能让焦点停在一块已经不渲染的区域上——表现就是「键盘上的选中框突然没了」。
        val back = if (phoneOn) AREA_TOOLS else AREA_KEYS
        if (area == AREA_LIST && hits.isEmpty()) area = back
        if (area == AREA_CHIPS && chips.isEmpty()) area = back
        if (area == AREA_FILTER && query.isBlank()) area = back
    }

    // 键区被手机扫码卡片顶掉时，焦点不能留在看不见的键盘上。
    LaunchedEffect(phoneOn) {
        if (phoneOn && area == AREA_KEYS) area = AREA_TOOLS
    }

    // 输入停下 280ms 再开搜：逐字上屏时别把十个源都拉一遍；关键词一变旧请求立刻取消。
    LaunchedEffect(query) {
        val keyword = query.trim()
        // 换关键词：分页与“已加载多少”都从头算，否则新词会沿用上一词的翻页位置。
        visibleLimit = 10
        sitePage = 1
        if (keyword.isEmpty()) {
            siteCards = emptyList()
            doubanHits = emptyList()
            tmdbHits = emptyList()
            youkuHits = emptyList()
            biliHits = emptyList()
            srcStates.clear()
            return@LaunchedEffect
        }
        // 纯拉丁串（拼音 / 首字母 / 英文片名）：五个源站都不认拼音，发过去必然空，
        // 还要白等 8 秒 × 5 个请求。以前每敲一个字母都发一轮，所以「越往后越卡」。
        // 现在这类查询一次网络都不发：只查本地索引 + 内置词典，命中后由上一个 effect
        // 把拼音换成中文，再拿中文去问源站（只问一次，同一个词还会缓存）。
        val latin = keyword.any { it in 'a'..'z' || it in 'A'..'Z' }
        if (latin && keyword.all { it.code < 128 }) {
            siteCards = emptyList()
            doubanHits = emptyList()
            tmdbHits = emptyList()
            youkuHits = emptyList()
            biliHits = emptyList()
            srcStates.clear()
            return@LaunchedEffect
        }
        delay(280)
        srcStates["站内"] = SrcState.Asking
        srcStates["豆瓣"] = SrcState.Asking
        srcStates["TMDB"] = SrcState.Asking
        srcStates["优酷"] = SrcState.Asking
        srcStates["B站"] = SrcState.Asking
        coroutineScope {
            launch {
                val list = runCatching { repo.search(keyword, page = 1) }.getOrDefault(emptyList())
                siteCards = list
                srcStates["站内"] = if (list.isEmpty()) SrcState.Empty else SrcState.Done
            }
            launch {
                val list = runCatching {
                    withTimeoutOrNull(8_000) { sources.douban.subjects(keyword) }
                }.getOrNull().orEmpty()
                doubanHits = list
                srcStates["豆瓣"] = if (list.isEmpty()) SrcState.Empty else SrcState.Done
            }
            launch {
                val list = runCatching {
                    withTimeoutOrNull(8_000) { sources.tmdb.subjects(keyword) }
                }.getOrNull().orEmpty()
                tmdbHits = list
                srcStates["TMDB"] = if (list.isEmpty()) SrcState.Empty else SrcState.Done
            }
            launch {
                val list = runCatching {
                    withTimeoutOrNull(8_000) { sources.youku.subjects(keyword) }
                }.getOrNull().orEmpty()
                youkuHits = list
                srcStates["优酷"] = if (list.isEmpty()) SrcState.Empty else SrcState.Done
            }
            launch {
                val list = runCatching {
                    withTimeoutOrNull(8_000) { sources.bili.subjects(keyword) }
                }.getOrNull().orEmpty()
                biliHits = list
                srcStates["B站"] = if (list.isEmpty()) SrcState.Empty else SrcState.Done
            }
        }
    }

    // 焦点回到根节点：内嵌键盘与结果列表都是自己画的焦点，不让系统去猜。
    LaunchedEffect(Unit) {
        delay(120)
        runCatching { rootFocus.requestFocus() }
    }

    // 结果墙分页：先铺 10 条，光标接近底部再加一页；本地看完了再问源站下一页。
    // 一屏铺满 120 条在盒子上光排版就掉帧，而且用户根本翻不到底。
    LaunchedEffect(cursor, area, hits.size, visibleLimit, query) {
        if (area != AREA_LIST || hits.isEmpty()) return@LaunchedEffect
        if (cursor >= visibleLimit - 2 && visibleLimit < hits.size) {
            visibleLimit = (visibleLimit + 10).coerceAtMost(hits.size)
            return@LaunchedEffect
        }
        if (visibleLimit >= hits.size && sitePage < 3 && !loadingMore) {
            loadingMore = true
            val next = sitePage + 1
            val more = withContext(Dispatchers.IO) {
                runCatching { repo.search(query.trim(), next) }.getOrDefault(emptyList())
            }
            if (more.isEmpty()) {
                sitePage = 3
            } else {
                sitePage = next
                siteCards = (siteCards + more).distinctBy { it.key }
            }
            loadingMore = false
        }
    }

    // 光标现在在哪一侧：另一侧压暗一点，按左右换区时看得出来「换边了」，
// 不再是一下跳过去、两边长得一模一样。
    val keysActive = area == AREA_FIELD || area == AREA_CHIPS || area == AREA_KEYS || area == AREA_TOOLS
    val leftAlpha by animateFloatAsState(if (keysActive) 1f else 0.6f, tween(170), label = "leftDim")
    val rightAlpha by animateFloatAsState(if (keysActive) 0.9f else 1f, tween(170), label = "rightDim")

    // 光标移动后把对应行滚进视野：按「还差多少」补偿，不整列推上去。
    // 行高不一样（可播 80dp / 资料 66dp），用 animateScrollToItem 算下标会把最后一行切掉半截。
    LaunchedEffect(cursor, area, hits.size) {
        if (area != AREA_LIST) return@LaunchedEffect
        val info = listState.layoutInfo
        val item = info.visibleItemsInfo.firstOrNull { it.index == cursor }
        if (item == null) {
            // 还没量到这一行（换筛选 / 结果刚回来）：先滚到它，下一帧再按偏移修正。
            runCatching { listState.animateScrollToItem(cursor) }
            return@LaunchedEffect
        }
        val top = info.viewportStartOffset
        val bottom = info.viewportEndOffset
        when {
            item.offset < top -> listState.animateScrollBy((item.offset - top).toFloat(), tween(150))
            item.offset + item.size > bottom ->
                listState.animateScrollBy((item.offset + item.size - bottom).toFloat(), tween(150))
        }
    }

    // 触摸点完把焦点抢回根节点：否则后续方向键会落在被点过的子节点上，整页像失灵。
    fun refocus() {
        scope.launch {
            delay(40)
            runCatching { rootFocus.requestFocus() }
        }
    }

    fun recordSearch(word: String) {
        prefs.rememberSearch(word)
        recent = prefs.searchRecentList()
    }

    /// 清历史：候选条里的「最近搜过」和手机扫码页上的历史一起抹掉。
    fun clearHistory() {
        prefs.cinemaSearchRecent = ""
        recent = emptyList()
        chipIndex = 0
        refocus()
    }

    fun type(text: String) {
        if (query.length >= 32) return
        query += text
        area = AREA_KEYS
    }

    fun switchKeyPage(page: Int) {
        if (keyPage == page) return
        keyPage = page
        keyIndex = 0
    }

    fun commit(text: String) {
        val word = text.trim()
        if (word.isEmpty()) return
        query = word
        recordSearch(word)
        chipIndex = 0
        area = if (word.length > 1) AREA_LIST else AREA_KEYS
    }

    /// 收起手机打字：把键区换回遥控器键盘，二维码与地址一起清掉。
    fun stopPhone() {
        phoneOn = false
        phoneUrl = null
        phoneQr = null
        phoneError = null
        runCatching { phoneRelay.stop() }
        area = if (area == AREA_KEYS) AREA_TOOLS else area
        refocus()
    }

    /// 展开手机打字：扫码卡片就长在键区的位置上，不再压一层浮层。
    fun togglePhone() {
        if (phoneOn) {
            stopPhone()
            return
        }
        phoneOn = true
        phoneError = null
        phoneSynced = 0
        area = AREA_TOOLS
        toolIndex = 3
        val url = runCatching {
            phoneRelay.start(
                fieldLabel = "搜索影院",
                fieldHint = "片名 / 拼音首字母",
                current = query,
                recent = prefs.searchRecentList(),
            )
        }.getOrNull()
        if (url == null) {
            phoneError = "没找到局域网地址：先让电视连上 Wi-Fi 再试"
        } else {
            phoneUrl = url
            android.util.Log.i("LumaSearch", "接力台 cinema.search → $url")
        }
        refocus()
    }

    // 二维码在后台生成（qrBitmap 自己切到 Default）：460px 的点阵在主线程画要几十毫秒，别卡住按键。
    LaunchedEffect(phoneUrl) {
        val url = phoneUrl ?: return@LaunchedEffect
        phoneQr = runCatching { qrBitmap(url, 460) }.getOrNull()
    }
    // 手机端轮询：打字实时同步到本页输入框；手机回车即当作「搜」。
    LaunchedEffect(phoneOn) {
        if (!phoneOn) return@LaunchedEffect
        var seen = -1
        var seenCommit = phoneRelay.commitVersion
        while (phoneOn && phoneRelay.running) {
            delay(300)
            if (phoneRelay.version != seen) {
                seen = phoneRelay.version
                phoneRelay.value?.let { incoming ->
                    val text = incoming.take(32)
                    if (text != query) {
                        query = text
                        phoneSynced += 1
                    }
                }
            }
            if (phoneRelay.commitVersion != seenCommit) {
                seenCommit = phoneRelay.commitVersion
                val incoming = phoneRelay.value?.trim().orEmpty()
                if (incoming.isNotEmpty()) {
                    stopPhone()
                    commit(incoming.take(32))
                    return@LaunchedEffect
                }
            }
        }
    }
    // 离开搜索页顺手关掉接力台：不留下一个还在监听的端口。
    androidx.compose.runtime.DisposableEffect(Unit) {
        onDispose { runCatching { phoneRelay.stop() } }
    }

    /// 选中一条结果：`play = true` 就是「现在就看」——可播的直接起播（详情页秒播），
    /// 只有资料的进详情。`play = false`（按右键）一律进详情。
    fun openHit(hit: SearchHit, play: Boolean) {
        recordSearch(query)
        val card = hit.card
        if (card != null) {
            onOpen(card, play)
        } else {
            hit.item?.let { onOpenMeta(it.toChartItem()) }
        }
    }

    BackHandler { onClose() }

    Box(
        Modifier
            .fillMaxSize()
            .background(palette.bg)
            .focusRequester(rootFocus)
            .focusable()
            .onPreviewKeyEvent { event ->
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                when (event.key) {
                    Key.Back -> {
                        onClose()
                        true
                    }
                    Key.Menu -> {
                        // 手机打字就在本页展开（键区变扫码卡片），不再压第二层浮层。
                        togglePhone()
                        true
                    }
                    Key.DirectionLeft -> {
                        when (area) {
                            AREA_CHIPS -> if (chipIndex > 0) chipIndex -= 1
                            AREA_TOOLS -> if (toolIndex > 0) toolIndex -= 1
                            AREA_KEYS -> if (keyIndex % KEY_COLUMNS > 0) keyIndex -= 1
                            AREA_FILTER -> if (filterIndex > 0) filterIndex -= 1
                            // 结果墙在最右边，← 就是回键盘：不用先按到第一行再往上找。
                            AREA_LIST -> area = if (phoneOn) AREA_TOOLS else AREA_KEYS
                            else -> Unit
                        }
                        true
                    }
                    Key.DirectionRight -> {
                        when (area) {
                            AREA_CHIPS -> if (chipIndex < chips.lastIndex) chipIndex += 1
                            AREA_TOOLS -> if (toolIndex < 3) toolIndex += 1
                            // 键盘在最左、结果墙在右：已经在最右列时再按 → 就进结果，
                            // 方向跟画面对得上，不用先绕到最下面一行。
                            AREA_KEYS -> if (keyIndex % KEY_COLUMNS < KEY_COLUMNS - 1) {
                                keyIndex += 1
                            } else if (hits.isNotEmpty()) {
                                cursor = 0
                                area = AREA_LIST
                            }
                            AREA_FILTER -> if (filterIndex < SEARCH_FILTERS.lastIndex) filterIndex += 1
                            // 右键 = 进详情（不马上播）：想先看简介 / 选集 / 换源时走这条。
                            AREA_LIST -> hits.getOrNull(cursor)?.let { openHit(it, play = false) }
                            AREA_FIELD -> area = if (chips.isNotEmpty()) AREA_CHIPS else AREA_TOOLS
                            else -> Unit
                        }
                        true
                    }
                    Key.DirectionUp -> {
                        when (area) {
                            AREA_CHIPS -> area = AREA_FIELD
                            AREA_TOOLS -> area = if (chips.isNotEmpty()) AREA_CHIPS else AREA_FIELD
                            // 键盘第一行再往上就是工具条（退格 / 清空 / 手机打字），一路不跳空。
                            AREA_KEYS -> if (keyIndex >= KEY_COLUMNS) {
                                keyIndex -= KEY_COLUMNS
                            } else {
                                area = AREA_TOOLS
                            }
                            AREA_LIST -> if (cursor == 0) {
                                // 结果墙上面只有筛选条，而且只在有关键词时才画：
                                // 空查询往上走不能再落到一个看不见的区域，否则焦点就「没了」。
                                area = if (query.isNotBlank() && hits.isNotEmpty()) {
                                    AREA_FILTER
                                } else if (phoneOn) {
                                    AREA_TOOLS
                                } else {
                                    AREA_KEYS
                                }
                            } else cursor -= 1
                            AREA_FILTER -> area = if (phoneOn) AREA_TOOLS else AREA_KEYS
                            else -> Unit
                        }
                        true
                    }
                    Key.DirectionDown -> {
                        when (area) {
                            AREA_FIELD -> area = if (chips.isNotEmpty()) AREA_CHIPS else AREA_TOOLS
                            AREA_CHIPS -> area = AREA_TOOLS
                            AREA_TOOLS -> area = when {
                                // 手机打字时键区是扫码卡片：往下直接进结果，别往一块看不见的键盘上落。
                                phoneOn && hits.isNotEmpty() -> {
                                    cursor = 0
                                    AREA_LIST
                                }
                                phoneOn -> AREA_TOOLS
                                else -> AREA_KEYS
                            }
                            AREA_KEYS -> {
                                val rows = keyRows(keyPage)
                                // 已经在最后一行（V…Z / 空格 / 123）：拦住，不让焦点跳走。
                                // 以前这里直接跳进右侧结果墙，键盘上的选中框一消失，用户就以为「焦点丢了」。
                                if (keyIndex + KEY_COLUMNS < rows.size * KEY_COLUMNS) {
                                    keyIndex += KEY_COLUMNS
                                }
                                AREA_KEYS
                            }
                            AREA_LIST -> if (cursor < hits.lastIndex) cursor += 1
                            AREA_FILTER -> {
                                cursor = 0
                                area = AREA_LIST
                            }
                            else -> Unit
                        }
                        true
                    }
                    Key.DirectionCenter, Key.Enter -> {
                        when (area) {
                            AREA_FIELD -> area = AREA_TOOLS
                            AREA_CHIPS -> chips.getOrNull(chipIndex)?.let { commit(it) }
                            AREA_TOOLS -> when (toolIndex) {
                                0 -> if (query.isNotEmpty()) query = query.dropLast(1)
                                1 -> {
                                    query = ""
                                    cursor = 0
                                }
                                // 清历史：把候选条下面那串「最近搜过的」一起抹掉，
                                // 不用为了删几条历史去「我的」里翻设置。
                                2 -> clearHistory()
                                else -> togglePhone()
                            }
                            AREA_KEYS -> {
                                val rows = keyRows(keyPage)
                                when (val label = rows[keyIndex / KEY_COLUMNS][keyIndex % KEY_COLUMNS]) {
                                    "" -> Unit
                                    "123" -> switchKeyPage(1)
                                    "ABC" -> switchKeyPage(0)
                                    "空格" -> type(" ")
                                    else -> type(label.lowercase())
                                }
                            }
                            AREA_LIST -> hits.getOrNull(cursor)?.let { openHit(it, play = true) }
                            AREA_FILTER -> {
                                cursor = 0
                                area = AREA_LIST
                            }
                            else -> Unit
                        }
                        true
                    }
                    else -> false
                }
            },
    ) {
        Row(Modifier.fillMaxSize()) {
            // ---- 左：输入台 ----
            Column(
                Modifier
                    .fillMaxHeight()
                    .weight(0.36f)
                    .graphicsLayer { alpha = leftAlpha }
                    .padding(start = 30.dp, end = 20.dp, top = 24.dp, bottom = 18.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("搜索影院", fontSize = 21.sp, fontWeight = FontWeight.Bold, color = palette.text)
                    Spacer(Modifier.width(10.dp))
                    Text(
                        if (busy) {
                            val asking = srcStates.count { it.value == SrcState.Asking }
                            if (asking == 0) "正在把拼音换成片名…" else "正在问 $asking 个源…"
                        } else "站内 · 豆瓣 · TMDB · 优酷 · B站",
                        fontSize = 10.sp,
                        color = if (busy) palette.accent else palette.text3,
                    )
                }
                Spacer(Modifier.height(16.dp))
                SearchField(
                    query = query,
                    focused = area == AREA_FIELD,
                    palette = palette,
                )
                Spacer(Modifier.height(8.dp))
                // 退格 / 清空 / 手机打字挪到输入框正下方：改一个字不用跑到键区最后一行。
                ToolsRow(
                    query = query,
                    phoneOn = phoneOn,
                    hasHistory = recent.isNotEmpty(),
                    focused = area == AREA_TOOLS,
                    selected = toolIndex,
                    palette = palette,
                    onPick = { index ->
                        toolIndex = index
                        when (index) {
                            0 -> if (query.isNotEmpty()) query = query.dropLast(1)
                            1 -> {
                                query = ""
                                cursor = 0
                            }
                            2 -> clearHistory()
                            else -> togglePhone()
                        }
                        refocus()
                    },
                )
                Spacer(Modifier.height(12.dp))
                ChipStrip(
                    chips = chips,
                    selected = chipIndex,
                    focused = area == AREA_CHIPS,
                    palette = palette,
                    onPick = { index ->
                        chipIndex = index
                        commit(chips[index])
                        refocus()
                    },
                )
                Spacer(Modifier.height(14.dp))
                // 手机打字不叠浮层：扫码卡片就长在键区的位置上，和键盘二选一。
                // 卡片顺手把剩下的竖向空间占满（二维码居中），页面下半截不再空一块。
                if (phoneOn) {
                    PhoneCard(
                        url = phoneUrl,
                        qr = phoneQr,
                        synced = phoneSynced,
                        error = phoneError,
                        palette = palette,
                        modifier = Modifier.weight(1f),
                    )
                } else {
                    KeyboardPad(
                        focused = area == AREA_KEYS,
                        selected = keyIndex,
                        page = keyPage,
                        palette = palette,
                        onKey = { index ->
                            keyIndex = index
                            val rows = keyRows(keyPage)
                            when (val label = rows[index / KEY_COLUMNS][index % KEY_COLUMNS]) {
                                "" -> Unit
                                "123" -> switchKeyPage(1)
                                "ABC" -> switchKeyPage(0)
                                "空格" -> type(" ")
                                else -> type(label.lowercase())
                            }
                            refocus()
                        },
                    )
                    Spacer(Modifier.weight(1f))
                }
                Spacer(Modifier.height(10.dp))
                Text(
                    "OK 播放 · → 结果 / 详情 · ← 键盘 · ↑ 筛选 · 菜单 手机打字",
                    fontSize = 9.5.sp,
                    color = palette.text3,
                )
            }

            // ---- 右：结果墙 ----
            Column(
                Modifier
                    .fillMaxHeight()
                    .weight(0.67f)
                    .graphicsLayer { alpha = rightAlpha }
                    .padding(end = 26.dp, top = 24.dp, bottom = 18.dp),
            ) {
                // 没有关键词时不留任何说明面板：电视上「空着」比「读三段话」舒服，
                // 提示只在左下角留一行操作说明。
                if (query.isNotBlank()) {
                    FilterBar(
                        counts = counts,
                        selected = filterIndex,
                        focused = area == AREA_FILTER,
                        palette = palette,
                        srcStates = srcStates,
                        onPick = { index ->
                            filterIndex = index
                            cursor = 0
                            refocus()
                        },
                    )
                    Spacer(Modifier.height(10.dp))

                    hits.getOrNull(cursor)?.let { focused ->
                        // 预览比原来矮一截：右栏的主角是结果列表，预览只是「光标停的这一条」。
                        Box(Modifier.fillMaxWidth().height(150.dp)) { HeroPane(focused, palette) }
                        Spacer(Modifier.height(10.dp))
                    }
                }

                when {
                    query.isBlank() -> EmptyLine(
                        text = pinyinSample?.let { "片名 · 首字母 · 演员　试试 ${it.first} → ${it.second}" }
                            ?: "片名 · 首字母 · 演员",
                        palette = palette,
                    )
                    hits.isEmpty() && !busy -> {
                        val typed = query.trim()
                        // 拼音只能查「已经收录在本地索引里的片名」：源站不认拼音，
                        // 没有命中的时候把话说清楚，并给出下一步（手机打中文）。
                        val latin = typed.any { it in 'a'..'z' || it in 'A'..'Z' }
                        EmptyLine(
                            text = if (latin) {
                                "没搜到「$typed」· 拼音只查已收录片名 · 按菜单用手机打字"
                            } else {
                                "没搜到「$typed」"
                            },
                            palette = palette,
                        )
                    }
                    hits.isEmpty() -> EmptyLine(text = "正在搜…", palette = palette)
                    else -> LazyColumn(
                        state = listState,
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(bottom = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        val shown = minOf(visibleLimit, hits.size)
                        items(shown, key = { index -> hits[index].title + index }) { index ->
                            SearchRow(
                                hit = hits[index],
                                rank = index + 1,
                                // 光标停的这一条永远留着标记：动到左边去打字时也知道刚才看到哪了。
                                selected = index == cursor,
                                active = area == AREA_LIST,
                                palette = palette,
                                onClick = {
                                    cursor = index
                                    area = AREA_LIST
                                    openHit(hits[index], play = true)
                                    refocus()
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 结果合并

/// 本地索引的一条：片名 + 可直接打开的卡（栏目缓存的卡自带源，能直接播）。
private data class LocalEntry(val title: String, val card: CinemaCard)

/// 相关度：精确 > 前缀 > 包含 > 拼音首字母 > 全拼。中文与拼音走同一套打分，
/// 「能播 / 评分」只在同分时当加分项——先像不像，再好不好。
/// 拼音按「多音字变体」比对：`casesc` 能命中《长安十二时辰》（长 = chang / zhang 都算）。
private fun relevance(title: String, query: String): Int {
    val q = query.trim().lowercase()
    if (q.isEmpty()) return 0
    val t = title.lowercase()
    if (t == q) return 1_000
    if (t.startsWith(q)) return 900
    if (t.contains(q)) return 800
    val initials = TvPinyin.initialsVariants(title)
    if (initials.any { it.startsWith(q) }) return 700
    val plains = TvPinyin.plainVariants(title)
    if (plains.any { it.startsWith(q) }) return 660
    if (initials.any { it.contains(q) }) return 560
    if (plains.any { it.contains(q) }) return 520
    return 0
}

/// 站内卡、拼音命中的本地卡、四家资料源并成一份：同名并成一条，站内优先。
private fun mergeHits(
    query: String,
    site: List<CinemaCard>,
    local: List<CinemaCard>,
    metas: List<Pair<String, TvMetaExtra>>,
): List<SearchHit> {
    val order = LinkedHashMap<String, SearchHit>()

    fun addCard(card: CinemaCard, badges: List<String>) {
        val key = TvCinemaRepository.mergeKey(card.title)
        val rating = card.externalRating ?: card.rating
        val score = relevance(card.title, query)
        val existing = order[key]
        if (existing == null) {
            order[key] = SearchHit(
                title = card.title,
                poster = card.cover.takeIf { it.isNotBlank() },
                meta = card.remark.ifBlank { "站内可播" },
                rating = rating,
                badges = badges,
                card = card,
                item = null,
                score = score,
            )
        } else {
            order[key] = existing.copy(
                poster = existing.poster ?: card.cover.takeIf { it.isNotBlank() },
                rating = existing.rating ?: rating,
                badges = (existing.badges + badges).distinct(),
                card = existing.card ?: card,
                score = maxOf(existing.score, score),
            )
        }
    }

    site.forEach { card ->
        addCard(
            card,
            buildList {
                add("站内 ${card.hits.size} 源")
                card.externalSource.takeIf { it.isNotBlank() && (card.externalRating ?: card.rating) != null }
                    ?.let { add(it) }
            },
        )
    }
    local.forEach { addCard(it, listOf("拼音命中")) }
    metas.forEach { (label, hit) ->
        val key = TvCinemaRepository.mergeKey(hit.title)
        val existing = order[key]
        if (existing == null) {
            order[key] = SearchHit(
                title = hit.title,
                poster = hit.poster,
                meta = listOfNotNull(
                    hit.year?.toString(),
                    hit.episodes.takeIf { it > 1 }?.let { "$it 集" },
                    hit.region.takeIf { it.isNotBlank() },
                ).joinToString(" · ").ifBlank { "仅资料" },
                rating = hit.score,
                badges = listOf(label),
                card = null,
                item = hit,
                // 源站给的模糊结果：不确定相关，给个底分，排在有匹配的后面。
                score = maxOf(relevance(hit.title, query), 300),
            )
        } else {
            order[key] = existing.copy(
                poster = existing.poster ?: hit.poster,
                rating = existing.rating ?: hit.score,
                badges = (existing.badges + label).distinct(),
                item = existing.item ?: hit,
            )
        }
    }
    // 先按相关度，再能播，再看评分与片名长短（同分时短的更精确，噪音小）。
    // sortedWith 稳定：同分保持站内原本顺序。
    return order.values
        .sortedWith(
            compareByDescending<SearchHit> { it.score }
                .thenByDescending { if (it.playable) 1 else 0 }
                .thenByDescending { it.rating ?: 0.0 }
                .thenBy { it.title.length },
        )
        .take(200)
}

/// 候选条内容随输入变化：空 → 最近 / 热词；拉丁字母 → 拼音候选；中文 → 相关条目。
private fun buildChips(
    query: String,
    titles: List<String>,
    dictionary: List<String>,
    recent: List<String>,
    hits: List<SearchHit>,
): List<String> {
    val typed = query.trim()
    if (typed.isEmpty()) {
        // 空态给「最近 + 几个常搜的短词」：片名太长会把左栏挤爆，起手词一律 4–5 个字。
        val starters = listOf("流浪地球", "繁花", "庆余年", "漫长的季节", "奥本海默", "狂飙")
        return (recent.take(4) + starters).distinct().take(8)
    }
    if (typed.any { it.code > 127 }) {
        // 中文：把结果里同词开头 / 包含的片名当「相关条目」，一点就换词。
        return hits.map { it.title }
            .filter { it != typed && it.contains(typed, true) }
            .distinct()
            .take(8)
    }
    val lower = typed.lowercase()
    // 词典排在前面：它收录的是常见片名，联想命中率比栏目缓存的尾部数据高。
    val fromDict = dictionary.filter { TvPinyin.matches(it, lower) }
    val fromTitles = titles.filter { TvPinyin.matches(it, lower) }
    val fromRecent = recent.filter { TvPinyin.matches(it, lower) }
    val fromHits = hits.map { it.title }.filter { TvPinyin.matches(it, lower) }
    return (fromDict + fromTitles + fromRecent + fromHits).distinct().take(8)
}

/// 拼音 → 汉字（在线兜底）：只在「本地索引 + 内置词典都没有」时问一次，
/// 超时 2.5 秒，失败就当没有，绝不阻塞其它搜索。
private suspend fun pinyinToHanzi(typed: String): List<String> = withContext(Dispatchers.IO) {
    val url = "https://inputtools.google.com/request?text=" +
        URLEncoder.encode(typed, "UTF-8") +
        "&itc=zh-t-i0-pinyin&num=5&cp=0&cs=1&ie=utf-8&oe=utf-8"
    val bytes = runCatching { Net.bytes(url, timeoutMs = 2_500) }.getOrNull()
        ?: return@withContext emptyList()
    val json = runCatching { JSONArray(bytes.toString(Charsets.UTF_8)) }.getOrNull()
        ?: return@withContext emptyList()
    val out = LinkedHashSet<String>()
    fun walk(node: Any?) {
        when (node) {
            is JSONArray -> for (i in 0 until node.length()) walk(node.opt(i))
            is String -> if (node.length in 2..24 && node.any { it in '\u4e00'..'\u9fff' }) out += node
        }
    }
    walk(json)
    out.take(5)
}

// MARK: - 左侧输入台

@Composable
private fun SearchField(
    query: String,
    focused: Boolean,
    palette: TvPalette,
) {
    // 光标呼吸：电视上静止的界面很容易让人以为「按了没反应」，一个小亮点足够说明还活着。
    val blink = rememberInfiniteTransition(label = "caret")
    val caretAlpha by blink.animateFloat(
        initialValue = 1f,
        targetValue = 0.1f,
        animationSpec = infiniteRepeatable(tween(620), RepeatMode.Reverse),
        label = "caretAlpha",
    )
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(palette.surface)
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) palette.accent else palette.line,
                RoundedCornerShape(12.dp),
            )
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            Icons.Outlined.Search,
            contentDescription = null,
            tint = if (focused) palette.accent else palette.text3,
            modifier = Modifier.size(18.dp),
        )
        Spacer(Modifier.width(10.dp))
        Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
            Text(
                query.ifEmpty { "片名 / 拼音首字母" },
                fontSize = 16.sp,
                fontWeight = if (query.isEmpty()) FontWeight.Normal else FontWeight.SemiBold,
                color = if (query.isEmpty()) palette.text3 else palette.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false),
            )
            if (focused) {
                Box(
                    Modifier
                        .padding(start = 3.dp)
                        .width(2.dp)
                        .height(18.dp)
                        .background(palette.accent.copy(alpha = caretAlpha)),
                )
            }
        }
    }
}

/// 输入框正下方的工具条：退格 / 清空 / 清历史 / 手机打字。
/// 挪上来是因为这几个操作最常用，放在键区最后一行要先按到最下面再点，改一个字太贵。
@Composable
private fun ToolsRow(
    query: String,
    phoneOn: Boolean,
    hasHistory: Boolean,
    focused: Boolean,
    selected: Int,
    palette: TvPalette,
    onPick: (Int) -> Unit,
) {
    val labels = listOf("⌫ 退格", "清空", "清历史", if (phoneOn) "收起扫码" else "手机打字")
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        labels.forEachIndexed { index, label ->
            val on = focused && index == selected
            // 手机打字永远可用；退格 / 清空看输入框，清历史看有没有历史可清。
            val enabled = when (index) {
                0, 1 -> query.isNotEmpty()
                2 -> hasHistory
                else -> true
            }
            Text(
                label,
                fontSize = 11.sp,
                fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                color = when {
                    on -> palette.accentInk
                    !enabled -> palette.text3
                    index == 3 -> palette.accent
                    else -> palette.text2
                },
                modifier = Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(
                        when {
                            on -> palette.accent
                            index == 3 && !phoneOn -> palette.accentSoft
                            else -> palette.surface
                        },
                    )
                    .border(1.dp, if (on) palette.accent else palette.line, RoundedCornerShape(999.dp))
                    .meClickable { onPick(index) }
                    .padding(horizontal = 12.dp, vertical = 5.dp),
            )
        }
    }
}

/// 手机扫码卡片：直接长在键区的位置上，不另开浮层。
/// 布局是竖排居中的（二维码在上、说明在下）：左栏只有整屏的三分之一，横排会把文案挤成一条缝，
/// 也让「收起」被迫占一列；收起的入口在工具条上（那格会变成「收起扫码」），卡片里不再重复。
@Composable
private fun PhoneCard(
    url: String?,
    qr: android.graphics.Bitmap?,
    synced: Int,
    error: String?,
    palette: TvPalette,
    modifier: Modifier = Modifier,
) {
    // 等待扫码时呼吸的小圆点：静止的二维码看不出「到底在不在等」，一个小亮点足够说明还活着。
    val blink = rememberInfiniteTransition(label = "phone")
    val dotAlpha by blink.animateFloat(
        initialValue = 1f,
        targetValue = 0.2f,
        animationSpec = infiniteRepeatable(tween(880), RepeatMode.Reverse),
        label = "phoneDot",
    )
    Column(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(
                Brush.verticalGradient(
                    listOf(palette.accentSoft.copy(alpha = 0.7f), palette.surface),
                ),
            )
            .border(1.dp, palette.accent.copy(alpha = 0.35f), RoundedCornerShape(18.dp))
            .padding(vertical = 14.dp, horizontal = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Box(
            Modifier
                .size(146.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(Color.White)
                .padding(8.dp),
            contentAlignment = Alignment.Center,
        ) {
            if (qr != null) {
                Image(
                    bitmap = qr.asImageBitmap(),
                    contentDescription = "扫码输入",
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        Spacer(Modifier.height(10.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier
                    .size(6.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(palette.accent.copy(alpha = dotAlpha)),
            )
            Spacer(Modifier.width(7.dp))
            Text("手机当键盘", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
        }
        Spacer(Modifier.height(3.dp))
        Text(
            error ?: "扫一扫，电视上直接出现你打的字",
            fontSize = 9.5.sp,
            color = if (error != null) palette.accent else palette.text2,
            maxLines = 2,
            textAlign = androidx.compose.ui.text.style.TextAlign.Center,
        )
        url?.let {
            Spacer(Modifier.height(5.dp))
            Text(
                it.removePrefix("http://"),
                fontSize = 8.5.sp,
                color = palette.accent,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .background(palette.bg.copy(alpha = 0.55f))
                    .padding(horizontal = 7.dp, vertical = 2.dp),
            )
        }
        Spacer(Modifier.height(5.dp))
        Text(
            if (synced > 0) "已同步 $synced 次 · 回车即搜" else "等待手机扫码…",
            fontSize = 8.5.sp,
            color = if (synced > 0) palette.accent else palette.text3,
            maxLines = 1,
        )
    }
}

@Composable
private fun ChipStrip(
    chips: List<String>,
    selected: Int,
    focused: Boolean,
    palette: TvPalette,
    onPick: (Int) -> Unit,
) {
    if (chips.isEmpty()) {
        Box(Modifier.height(26.dp))
        return
    }
    // 一行最多 4 颗，单颗最宽 140dp：左栏只有整屏的三成多，长片名要靠省略号收住，
    // 否则一排长名字会横向溢出、把键盘顶下去。
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        chips.chunked(4).forEachIndexed { rowIndex, row ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                row.forEachIndexed { columnIndex, chip ->
                    val index = rowIndex * 4 + columnIndex
                    val on = index == selected
                    val lit = on && focused
                    val bg by animateColorAsState(
                        when {
                            lit -> palette.accent
                            on -> palette.accentSoft
                            else -> palette.surface
                        },
                        tween(120),
                        label = "chipBg",
                    )
                    val edge by animateColorAsState(
                        if (on) palette.accent.copy(alpha = if (lit) 1f else 0.45f) else palette.line,
                        tween(120),
                        label = "chipEdge",
                    )
                    Text(
                        chip,
                        fontSize = 11.sp,
                        fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal,
                        color = when {
                            lit -> palette.accentInk
                            on -> palette.accent
                            else -> palette.text2
                        },
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier
                            .widthIn(max = 140.dp)
                            .clip(RoundedCornerShape(999.dp))
                            .background(bg)
                            .border(1.dp, edge, RoundedCornerShape(999.dp))
                            .meClickable { onPick(index) }
                            .padding(horizontal = 11.dp, vertical = 5.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun KeyboardPad(
    focused: Boolean,
    selected: Int,
    page: Int,
    palette: TvPalette,
    onKey: (Int) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        keyRows(page).forEachIndexed { rowIndex, row ->
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                row.forEachIndexed { columnIndex, label ->
                    val index = rowIndex * KEY_COLUMNS + columnIndex
                    val on = index == selected
                    val lit = on && focused
                    val isLetter = label.length == 1 && label[0] in 'A'..'Z'
                    val isDigit = label.length == 1 && label[0] in '0'..'9'
                    // 光标离开键盘去右边看结果时，最后一个键仍留一枚淡底：
                    // 按 ← 回来时能看见自己会落在哪，不是「焦点凭空出现」。
                    val bg by animateColorAsState(
                        when {
                            lit -> palette.accent
                            on -> palette.accentSoft
                            else -> palette.surface
                        },
                        tween(120),
                        label = "keyBg",
                    )
                    val edge by animateColorAsState(
                        if (on) palette.accent.copy(alpha = if (lit) 1f else 0.45f) else palette.line,
                        tween(120),
                        label = "keyEdge",
                    )
                    val edgeWidth by animateDpAsState(if (lit) 2.dp else 1.dp, tween(120), label = "keyEdgeW")
                    Box(
                        Modifier
                            .weight(1f)
                            .height(40.dp)
                            .clip(RoundedCornerShape(9.dp))
                            .background(bg)
                            .border(edgeWidth, edge, RoundedCornerShape(9.dp))
                            .meClickable { onKey(index) },
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            label,
                            fontSize = if (isLetter || isDigit) 15.sp else 11.sp,
                            fontWeight = if (isLetter || isDigit) FontWeight.SemiBold else FontWeight.Normal,
                            color = when {
                                lit -> palette.accentInk
                                on -> palette.accent
                                isLetter || isDigit -> palette.text
                                else -> palette.text2
                            },
                        )
                    }
                }
            }
        }
    }
}

// MARK: - 右侧结果墙

@Composable
private fun FilterBar(
    counts: List<Int>,
    selected: Int,
    focused: Boolean,
    palette: TvPalette,
    srcStates: Map<String, SrcState>,
    onPick: (Int) -> Unit,
) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        SEARCH_FILTERS.forEachIndexed { index, label ->
            val on = focused && index == selected
            val active = index == selected
            Row(
                Modifier
                    .clip(RoundedCornerShape(999.dp))
                    .background(
                        when {
                            on -> palette.accent
                            active -> palette.accentSoft
                            else -> palette.surface
                        },
                    )
                    .border(
                        if (on) 2.dp else 1.dp,
                        if (active) palette.accent else palette.line,
                        RoundedCornerShape(999.dp),
                    )
                    .meClickable { onPick(index) }
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                // 每个源一颗状态点：正在问是强调色，问完是有结果，空结果是灰的。
                val state = srcStates[label]
                if (state != null) {
                    val pulse = rememberInfiniteTransition(label = "src")
                    val alpha by pulse.animateFloat(
                        initialValue = 1f,
                        targetValue = 0.25f,
                        animationSpec = infiniteRepeatable(tween(760), RepeatMode.Reverse),
                        label = "srcAlpha",
                    )
                    Box(
                        Modifier
                            .padding(end = 5.dp)
                            .size(5.dp)
                            .clip(RoundedCornerShape(999.dp))
                            .background(
                                when (state) {
                                    SrcState.Asking -> palette.accent.copy(alpha = alpha)
                                    SrcState.Done -> palette.ok
                                    SrcState.Empty -> palette.text3.copy(alpha = 0.5f)
                                },
                            ),
                    )
                }
                Text(
                    "$label ${counts.getOrElse(index) { 0 }}",
                    fontSize = 10.5.sp,
                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                    color = when {
                        on -> palette.accentInk
                        active -> palette.accent
                        else -> palette.text2
                    },
                )
            }
        }
    }
}

/// 聚焦项的大图预览：背景是同一张海报虚化后的一层，前景才是可读信息。
@Composable
private fun HeroPane(hit: SearchHit, palette: TvPalette) {
    Crossfade(targetState = hit, label = "hero") { current ->
        val poster = rememberRemoteImage(current.poster)
        Box(
            Modifier
                .fillMaxSize()
                .clip(RoundedCornerShape(16.dp))
                .background(palette.surface),
        ) {
            if (poster != null) {
                AsyncImage(
                    model = poster,
                    contentDescription = null,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize().scale(1.1f),
                    alpha = 0.22f,
                )
            }
            Box(
                Modifier
                    .fillMaxSize()
                    .background(
                        Brush.horizontalGradient(
                            listOf(palette.bg.copy(alpha = 0.35f), palette.bg.copy(alpha = 0.96f)),
                        ),
                    ),
            )
            Row(Modifier.fillMaxSize().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier
                        .width(80.dp)
                        .height(112.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(palette.surface3)
                        .border(1.dp, palette.line, RoundedCornerShape(8.dp)),
                ) {
                    if (poster != null) {
                        AsyncImage(
                            model = poster,
                            contentDescription = current.title,
                            contentScale = ContentScale.Crop,
                            modifier = Modifier.fillMaxSize(),
                        )
                    } else {
                        Text(
                            current.title.take(1),
                            fontSize = 28.sp,
                            fontWeight = FontWeight.Bold,
                            color = palette.text3,
                            modifier = Modifier.align(Alignment.Center),
                        )
                    }
                }
                Spacer(Modifier.width(14.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        current.title,
                        fontSize = 20.sp,
                        fontWeight = FontWeight.Bold,
                        color = palette.text,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.height(4.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        current.rating?.let { score ->
                            Text(
                                String.format(java.util.Locale.US, "★ %.1f", score),
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = palette.accent,
                            )
                            Spacer(Modifier.width(9.dp))
                        }
                        Text(
                            current.meta,
                            fontSize = 10.5.sp,
                            color = palette.text2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Spacer(Modifier.height(8.dp))
                    // 来源徽标：站内几源是这一条能不能看的关键信息，用强调色单独说清楚。
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        current.badges.take(4).forEach { badge ->
                            val siteBadge = badge.startsWith("站内")
                            Text(
                                badge,
                                fontSize = 9.sp,
                                fontWeight = if (siteBadge) FontWeight.SemiBold else FontWeight.Normal,
                                color = if (siteBadge) palette.accent else palette.text2,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(999.dp))
                                    .background(if (siteBadge) palette.accentSoft else palette.bg.copy(alpha = 0.7f))
                                    .padding(horizontal = 8.dp, vertical = 2.dp),
                            )
                        }
                    }
                    Spacer(Modifier.height(9.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (current.playable) {
                            Icon(
                                Icons.Outlined.PlayArrow,
                                contentDescription = null,
                                tint = palette.accentInk,
                                modifier = Modifier.size(14.dp),
                            )
                            Spacer(Modifier.width(4.dp))
                            Text(
                                "OK 直接播放",
                                fontSize = 10.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = palette.accentInk,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(999.dp))
                                    .background(palette.accent)
                                    .padding(horizontal = 10.dp, vertical = 3.dp),
                            )
                            Spacer(Modifier.width(8.dp))
                            Text("→ 详情", fontSize = 9.5.sp, color = palette.text3)
                        } else {
                            Text(
                                "仅资料 · OK 进详情找片",
                                fontSize = 10.sp,
                                color = palette.text2,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(999.dp))
                                    .background(palette.surface3)
                                    .padding(horizontal = 10.dp, vertical = 3.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun EmptyLine(text: String, palette: TvPalette) {
    // 空态只留一行灰字，居中放着：电视上「空着」比「读一段说明」舒服，
    // 操作提示在左下角已经有了。
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Text(
            text,
            fontSize = 13.sp,
            color = palette.text3,
        )
    }
}

@Composable
private fun SearchRow(
    hit: SearchHit,
    rank: Int,
    /// 光标停在这一条（不管焦点现在在哪一侧）。
    selected: Boolean,
    /// 焦点正在结果墙上：这时才算「真选中」，标记最重；在左边打字时只留一枚淡标记。
    active: Boolean,
    palette: TvPalette,
    onClick: () -> Unit,
) {
    val poster = rememberRemoteImage(hit.poster)
    // 选中/未选中不再靠描边硬切：底色、描边、左侧竖条都做短过渡，
    // 上下走的时候是滑过去的，不是一格一格跳。
    val lit = selected && active
    val background by animateColorAsState(
        when {
            lit -> palette.accentSoft
            selected -> palette.accentSoft.copy(alpha = 0.4f)
            else -> palette.surface
        },
        tween(130),
        label = "rowBg",
    )
    val lineColor by animateColorAsState(
        when {
            lit -> palette.accent
            selected -> palette.accent.copy(alpha = 0.45f)
            else -> palette.line
        },
        tween(130),
        label = "rowLine",
    )
    val lineWidth by animateDpAsState(if (lit) 2.dp else 1.dp, tween(130), label = "rowLineW")
    val barHeight by animateDpAsState(if (lit) 32.dp else 0.dp, tween(150), label = "rowBar")
    val titleColor by animateColorAsState(
        if (selected) palette.accent else palette.text,
        tween(130),
        label = "rowTitle",
    )
    val rowHeight = if (hit.playable) 80.dp else 66.dp
    Row(
        Modifier
            .fillMaxWidth()
            .height(rowHeight)
            .clip(RoundedCornerShape(10.dp))
            .background(background)
            .border(lineWidth, lineColor, RoundedCornerShape(10.dp))
            .meClickable(onClick)
            .padding(horizontal = 10.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        // 左侧竖条：选中时亮起来，一眼能看出光标压在哪一条。
        Box(
            Modifier
                .width(3.dp)
                .height(barHeight)
                .clip(RoundedCornerShape(999.dp))
                .background(palette.accent),
        )
        Spacer(Modifier.width(7.dp))
        Text(
            "$rank",
            fontSize = 10.sp,
            fontWeight = FontWeight.SemiBold,
            color = if (selected) palette.accent else palette.text3,
            modifier = Modifier.width(20.dp),
        )
        Box(
            Modifier
                .width(if (hit.playable) 48.dp else 38.dp)
                .height(if (hit.playable) 66.dp else 52.dp)
                .clip(RoundedCornerShape(6.dp))
                .background(palette.surface3),
        ) {
            if (poster != null) {
                AsyncImage(
                    model = poster,
                    contentDescription = hit.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                hit.title,
                fontSize = if (hit.playable) 15.sp else 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = titleColor,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(2.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                hit.rating?.let { score ->
                    Text(
                        String.format(java.util.Locale.US, "★ %.1f", score),
                        fontSize = 9.5.sp,
                        color = palette.accent,
                    )
                    Spacer(Modifier.width(7.dp))
                }
                Text(
                    hit.meta,
                    fontSize = 9.5.sp,
                    color = palette.text3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            // 来源徽标对每一行都摆出来：站内几源是强调色，资料源是灰色。
            // 用户一眼就能看出「这条能看、而且有几个源可以挑」。
            Spacer(Modifier.height(4.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                hit.badges.take(5).forEach { badge ->
                    val site = badge.startsWith("站内")
                    Text(
                        badge,
                        fontSize = 8.sp,
                        fontWeight = if (site) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (site) palette.accent else palette.text3,
                        maxLines = 1,
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(if (site) palette.accentSoft else palette.surface2)
                            .padding(horizontal = 5.dp, vertical = 1.dp),
                    )
                }
            }
        }
        Spacer(Modifier.width(8.dp))
        Text(
            if (hit.playable) "▶ 播放" else "详情 ›",
            fontSize = 9.5.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            color = if (selected) palette.accent else palette.text3,
        )
    }
}

/// 资料条目 → 详情骨架页的数据：只有片名 / 年份 / 封面 / 评分 / 出处，
/// 落地页会把它铺成一整页资料，并在后台回站内找可播源。
private fun TvMetaExtra.toChartItem(): CinemaChartItem = CinemaChartItem(
    rank = 0,
    title = title,
    meta = listOfNotNull(
        year?.toString(),
        episodes.takeIf { it > 1 }?.let { "$it 集" },
        region.takeIf { it.isNotBlank() },
        genres.firstOrNull()?.takeIf { it.isNotBlank() },
    ).joinToString(" · "),
    cover = poster.orEmpty(),
    rating = score,
    badge = source,
    isTV = isTV ?: (episodes > 1),
)