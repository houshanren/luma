package ai.luma.android.tv.live

import ai.luma.android.tv.data.*
import ai.luma.android.tv.player.*
import ai.luma.android.tv.theme.*
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.LiveTv
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.EPGData
import ai.luma.android.core.EPGProgram
import ai.luma.android.core.HostSession
import ai.luma.android.core.HostTVPlaylist
import ai.luma.android.core.IPTVClient
import ai.luma.android.core.LocalSourceStore
import ai.luma.android.core.TVChannelInfo
import ai.luma.android.core.TVEPGMatching
import ai.luma.android.core.TVGuideTaxonomy
import ai.luma.android.core.TVStreamProbe
import ai.luma.android.core.TrailEntry
import ai.luma.android.core.TrailStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/// 电视直播：进入即播。
///
/// 键位：
/// - 上 / 下（含 CH+ / CH-）：上一台 / 下一台
/// - 左：频道面板（分组 + 频道）
/// - 右 / 信息键：信号源面板（独立的窄面板，进来自动测速，OK 换线）
/// - OK：节目单（已播 / 直播中 / 待播排在同一条时间线上，回看与预约都在里面）
/// - 菜单键：我的；数字键：直选台号
@Composable
fun TvLive(
    session: HostSession,
    soundMode: TvSoundMode,
    onSoundMode: (TvSoundMode) -> Unit,
    pictureFit: TvPictureFit,
    onPictureFit: (TvPictureFit) -> Unit,
    pictureScale: Int,
    pictureMode: TvPictureMode = TvPictureMode.Off,
    nightMode: TvNightMode,
    subtitleSize: TvSubtitleSize,
    inputEnabled: Boolean = true,
    onOpenSearch: () -> Unit = {},
    onOpenSettings: () -> Unit = {},
    onExit: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val prefs = remember { TvPrefs(context) }
    val health = remember { TvChannelHealth(context) }
    val lineMemory = remember { TvLineMemory(context) }
    // 回看能力打标：验证过「源认不认 playseek」就记住，不再每次点都白等 4 秒。
    val catchUpMemory = remember { TvCatchUpMemory(context) }
    // 用户自己标记的「错台」线路：只屏蔽这一个台的这一条线，不动整份源。
    val lineBlocklist = remember { TvLineBlocklist(context) }
    var blockedLines by remember { mutableStateOf(lineBlocklist.all()) }
    // 「这条线很卡」的提示时间：同一条线 10 分钟内只提醒用户一次。
    val slowHintAt = remember { mutableMapOf<String, Long>() }
    // 内存里再放一份，验证结果回来后立刻让节目单重画（prefs 本身不参与重组）。
    var catchUpTags by remember { mutableStateOf<Map<String, Boolean>>(emptyMap()) }
    // 回看该从哪条线路开始：优先选源里真正写了回看模板的那一条。
    // 一个台常常只有一条认 playseek（卫视里是咪咕那条），拿别的线路去拼回看地址必然播不出来。
    fun replayLineOf(info: TVChannelInfo?): String? {
        val channelInfo = info ?: return null
        val order = (listOf(channelInfo.streamURL) + channelInfo.alternateStreamURLs).distinct()
        return order.firstOrNull { channelInfo.lineCatchUp[it] != null } ?: channelInfo.streamURL
    }

    // 回看能力按「频道 + 回看模板 + 起点线路」记：模板变了、或者回看该走的那条线变了，
    // 就重新验证，不能被以前那次「这个台不支持」的结论一直挡住。
    fun catchUpKey(info: TVChannelInfo): String =
        info.id + "#" + (info.catchUpSource?.hashCode() ?: 0) +
            "#" + (replayLineOf(info)?.hashCode() ?: 0)
    fun catchUpTag(info: TVChannelInfo): Boolean? =
        catchUpTags[catchUpKey(info)] ?: catchUpMemory.state(catchUpKey(info))
    // 观看记录：与手机端共用 core 的 TrailStore（prefs "luma.trail"）。
    val trailStore = remember { TrailStore(context) }
    // 录制：把当前线路的原始码流落到本机 Records/。
    val recorder = remember { TvRecorder(context) }
    // 直播相关的三类小状态：收藏/最近、台号记忆、回看续看进度。
    val marks = remember { TvChannelMarks(context) }
    val numberStore = remember { TvChannelNumbers(context) }
    // 清单指纹：换版后必须重排台号，否则电视上的号会沿用旧清单，和文档对不上。
    val playlistSig = remember { TvChannelCache.signature(bundledTvPlaylists(context)) }
    // 所在地：地方台里把它排第一。先读缓存，再后台按出口 IP 更新。
    var localProvince by remember { mutableStateOf(TvRegion.cached(context)) }
    LaunchedEffect(Unit) {
        TvRegion.detect(context)?.let { localProvince = it }
    }
    val catchUpProgress = remember { TvCatchUpProgress(context) }
    var favoriteIds by remember { mutableStateOf(marks.favorites()) }
    var recentIds by remember { mutableStateOf(marks.recents()) }
    // 回看续看位置：面板打开时一次读出来，逐行问 prefs 会把几十行变成几十次 JSON 解析。
    var progressMarks by remember { mutableStateOf<Map<String, Long>>(emptyMap()) }
    // 上一台：所有换台入口都走 playingId，靠 effect 记下「换之前是哪一台」。
    var previousPlayingId by remember { mutableStateOf<String?>(null) }
    var lastPlayingId by remember { mutableStateOf<String?>(null) }
    // 当前流的分辨率 / 码率，给信号源面板显示。
    var streamStats by remember { mutableStateOf<Triple<Int, Int, Int>?>(null) }

    var channels by remember { mutableStateOf<List<TVChannelInfo>>(emptyList()) }
    // 过滤掉「被移走」之前的完整频道表：用户手动清理 / 恢复都基于它，不能把台从源里删掉。
    var allChannels by remember { mutableStateOf<List<TVChannelInfo>>(emptyList()) }
    var hiddenCount by remember { mutableIntStateOf(health.hiddenCount()) }
    // 用频道 id 锁定正在播的那一台：后台补齐频道后列表会重排，索引会指到别的台。
    var playingId by remember { mutableStateOf<String?>(null) }
    var epg by remember { mutableStateOf<EPGData?>(null) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var leftPanel by remember { mutableStateOf<LivePanel?>(null) }
    var nowBarVisible by remember { mutableStateOf(true) }
    var coachVisible by remember { mutableStateOf(false) }
    var usingDemo by remember { mutableStateOf(false) }
    // 优选源一条都没起来、退到了备份源：这批频道的线路可能错台，所以不写缓存。
    var usingBackup by remember { mutableStateOf(false) }
    var catchUp by remember { mutableStateOf<EPGProgram?>(null) }
    // 央视官方回看解析出的 VOD 地址；只在当前回看节目生效。
    var catchUpURL by remember { mutableStateOf<String?>(null) }
    // 央视节目单里「确实有官方回看」的节目起始秒：只有这些档才亮「回看」。
    var cntvStarts by remember { mutableStateOf<Set<Long>>(emptySet()) }
    var digits by remember { mutableStateOf("") }
    var digitAt by remember { mutableLongStateOf(0L) }
    var digitJob by remember { mutableStateOf<Job?>(null) }
    var activePlaylists by remember { mutableStateOf<List<HostTVPlaylist>>(emptyList()) }
    var epgLoading by remember { mutableStateOf(false) }
    // 预约落盘：之前只放在 remember 里，退出就没，等于假预约。
    val bookingStore = remember { TvBookingStore(context) }
    fun bookingPrograms(): List<EPGProgram> = bookingStore.all().map {
        EPGProgram(
            id = it.programId,
            channelID = it.channelId,
            title = it.title,
            desc = null,
            startMs = it.startMs,
            endMs = it.endMs,
        )
    }

    var bookings by remember { mutableStateOf(bookingPrograms()) }
    val reminders = remember(bookings) { bookings.map { it.id }.toSet() }
    val retryFocus = remember { FocusRequester() }
    var epgJob by remember { mutableStateOf<Job?>(null) }
    var loadingMore by remember { mutableStateOf(false) }
    var seeded by remember { mutableStateOf(false) }
    // 线路选择：先按上次测速结果 / 首选线路立刻起播，再把测速放到后台，下次直接落最快那条。
    val lineChoices = remember { mutableStateMapOf<String, String>() }
    var playURL by remember { mutableStateOf<String?>(null) }
    // 当前这台出没出首帧：测速结果回来得早、画面还没出来时，直接切到更快的那条线路。
    var channelReady by remember { mutableStateOf(false) }
    var lineLatency by remember { mutableStateOf<Map<String, Int>>(emptyMap()) }
    var probing by remember { mutableStateOf(false) }
    // 这一轮测速有没有跑完：跑完还没延迟的线路就是「无响应」。
    var probedOnce by remember { mutableStateOf(false) }
    var probeJob by remember { mutableStateOf<Job?>(null) }
    // 右键「轻按」才开信号源面板；连按第二下被当成换线指令，面板不会闪出来。
    var signalOpenJob by remember { mutableStateOf<Job?>(null) }

    var clock by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(30_000)
            clock = System.currentTimeMillis()
        }
    }
    val now = clock

    val current = remember(channels, playingId) {
        channels.indexOfFirst { it.id == playingId }.takeIf { it >= 0 } ?: 0
    }
    val channel = channels.getOrNull(current)

    // 换台后记下「上一台」，给「上一台」键做来回切换。
    LaunchedEffect(playingId) {
        val id = playingId ?: return@LaunchedEffect
        if (lastPlayingId != null && lastPlayingId != id) previousPlayingId = lastPlayingId
        lastPlayingId = id
    }

    fun linesOf(info: TVChannelInfo?): List<String> {
        val channelInfo = info ?: return emptyList()
        // 全部候选都留着：黑名单线路排到最后并在面板上标出原因，
        // 用户可以自己判断要不要冒险试一次，而不是替他把选择删掉。
        val candidates = (listOf(channelInfo.streamURL) + channelInfo.alternateStreamURLs)
            .filter { url -> url.isNotBlank() }
            .distinct()
        val userBlocked = blockedLines[channelInfo.id].orEmpty()
        // 用户标记过「错台」的线路 = 硬屏蔽，不再参与自动选线；仍留在末尾供长按恢复。
        val preferred = candidates.filterNot {
            it in userBlocked || TvSourceBlocklist.blocks(it)
        }
        // 软黑名单（DNS 不通 / 整站 404）排在最后而不是直接丢掉：
        // 还有别的线路时先用好线，好线全挂了再拿它们兜底，别让这台直接变成「没有线路」。
        val soft = candidates.filter {
            it !in userBlocked && !TvSourceBlocklist.hardBlocks(it) && TvSourceBlocklist.softBlocks(it)
        }
        val hard = candidates.filter {
            it in userBlocked || TvSourceBlocklist.hardBlocks(it)
        }
        return preferred + soft + hard
    }

    /// 测速与自动选线只看没被屏蔽的线路，避免把错台选成「最快」。
    fun probeCandidates(info: TVChannelInfo?): List<String> {
        val all = linesOf(info)
        val userBlocked = info?.let { blockedLines[it.id].orEmpty() }.orEmpty()
        return all.filterNot { it in userBlocked || TvSourceBlocklist.hardBlocks(it) }
    }

    /// 自动选线只信「优选源」自己的线路；其它源的同名线路可以手选，但不会被测速自动顶上。
    /// `trustedStreamURLs` 为空表示这个台没有区分，全组都可信。
    fun autoCandidates(info: TVChannelInfo?): List<String> {
        val base = probeCandidates(info)
        val trusted = info?.trustedStreamURLs.orEmpty()
        if (trusted.isEmpty()) return base
        return base.filter { it in trusted }.ifEmpty { base }
    }

    // 能不能回看：央视有官方 VOD 接口，其余台要看源里有没有声明回看模板。
    fun catchable(info: TVChannelInfo?): Boolean =
        info != null && (CntvCatchUp.supports(info) || canCatchUp(info.catchUpSource, info.streamURL))

    /// 回看窗口：源里声明了 catchup-days 就按天数，没写按 3 天。
    /// 只用来决定节目单往前铺几天，不限制「哪一档能点」——能点不能点交给源自己回。
    fun catchUpHoursOf(info: TVChannelInfo?): Long =
        ((info?.catchUpDays ?: 0).coerceIn(0, 3) * 24L).takeIf { it > 0 } ?: 72L

    // 「节目指南」的数据源：天数先算好（几十毫秒），某一天的分类等翻到那天再在后台算。
    // 以前一次性把三万多档全分类，主线程/后台都要好几秒，打开面板就是空的。
    var followedChannels by remember {
        mutableStateOf(ai.luma.android.tv.data.TonightFavorites.load(context))
    }
    var tonightSource by remember { mutableStateOf(ai.luma.android.tv.data.TonightSource.Empty) }
    val tonightOpen = leftPanel == LivePanel.Tonight
    // 数据源在节目单到达后就先算好（几百毫秒的后台活），打开面板不再等；
    // 换台 / 改关注 / 每 5 分钟各重建一次。
    LaunchedEffect(channels, epg, now / 300_000, followedChannels, channel?.id) {
        if (epg == null) return@LaunchedEffect
        val snapshotChannels = channels
        val snapshotEpg = epg
        val snapshotNow = now
        // 当前台和关注台先扫：第一批就能看到用户最关心的内容。
        val priority = buildList {
            channel?.let { add(it.id) }
            addAll(followedChannels)
        }
        tonightSource = withContext(Dispatchers.Default) {
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND)
            val started = System.currentTimeMillis()
            val source = ai.luma.android.tv.data.TvTonight.source(
                snapshotChannels,
                snapshotEpg,
                snapshotNow,
                { info -> catchable(info) },
                priority,
            )
            android.util.Log.i(
                "LumaTonight",
                "source ${System.currentTimeMillis() - started}ms days=${source.days.size} programs=${snapshotEpg?.programs?.size}",
            )
            source
        }
    }

    // 台号按「频道自己的号」显示：CCTV-7 就是 07，不再跟着列表位置漂（合并多源后位置会变），
    // 「CCTV-5 / 5+ / 6 找不到」的问题也从根上消失。数字键走同一张表，按 7 直接到 CCTV-7。
    // 央视直属台号只到 17：CCTV-女性时尚 / 央视台球这类没有台号的，接着 18 往下排；
    // 卫视 / 地方 / 海外才从 100 起，编号顺序始终是「先央视、后其它」。
    val numberById = remember(channels) {
        val taken = mutableSetOf<Int>()
        val result = linkedMapOf<String, String>()
        val assigned = numberStore.loadFor(playlistSig).toMutableMap()
        val used = assigned.values.toMutableSet()
        var nextCctvExtra = CCTV_EXTRA_FIRST
        var nextFree = 100
        channels.forEach { item ->
            // 清单里写死了 tvg-chno：直接用它。这样加台 / 合并 / 改排序都不会让老台号漂移，
            // 文档、台标文件名、数字键直选用的是同一个号。
            val fixed = item.number?.trim()?.takeIf { it.isNotEmpty() }
            if (fixed != null) {
                fixed.takeWhile { it.isDigit() }.toIntOrNull()?.let { taken += it }
                result[item.id] = fixed
                return@forEach
            }
            // 4K / 8K 是独立频道，不占台号：否则 CCTV4K 会抢走 CCTV-4 的「04」，
            // 按 14 反而跳到 CCTV-4（用户看到的「匹配错台」）。
            val variant = isCctvHighVariant(item)
            val number = if (variant) null else cctvNumber(item)
            val label = when {
                variant -> if (item.name.contains("8K", true)) "8K" else "4K"
                // 5+ 与 5 共用台号，不能把 05 抢走。
                number != null && isCctvPlus(item) -> "%02d+".format(number)
                number != null && taken.add(number) -> "%02d".format(number)
                // 央视系里没有直属台号的：顺着 18 往下排，不再显示「--」。
                isCctvFamily(item) -> {
                    val kept = assigned[item.id]?.takeIf { it in CCTV_EXTRA_FIRST until 100 && it !in taken }
                    val value = kept ?: run {
                        // 旧版本给它分过 100+ 的号，这次改用央视段：把旧号从占用表里退掉。
                        assigned[item.id]?.let { used -= it }
                        while (nextCctvExtra in taken || nextCctvExtra in used) nextCctvExtra += 1
                        nextCctvExtra.also {
                            assigned[item.id] = it
                            used += it
                        }
                    }
                    taken += value
                    nextCctvExtra = maxOf(nextCctvExtra, value + 1)
                    "%02d".format(value)
                }
                else -> {
                    // 固定号：已有就用旧的，没有就找下一个没被占用的号并记住。
                    val fixed = assigned[item.id] ?: run {
                        while (nextFree in taken || nextFree in used) nextFree += 1
                        val value = nextFree
                        nextFree += 1
                        assigned[item.id] = value
                        used += value
                        value
                    }
                    taken += fixed
                    if (fixed < 100) "%02d".format(fixed) else fixed.toString()
                }
            }
            result[item.id] = label
        }
        numberStore.save(assigned)
        result
    }
    // 数字键 → 下标：同一号有多条时取第一条（例如 CCTV-5 与 5+ 都算 5）。
    val indexByNumber = remember(channels, numberById) {
        val map = mutableMapOf<Int, Int>()
        channels.forEachIndexed { index, item ->
            numberById[item.id]?.takeWhile { it.isDigit() }?.toIntOrNull()?.let { map.putIfAbsent(it, index) }
        }
        map
    }

    /// 把新列表铺上屏：保持正在播的那一台不变（按 id），隐藏失效频道。
    fun applyChannels(next: List<TVChannelInfo>) {
        if (next.isEmpty()) return
        val distinct = next.distinctBy { it.id }
        allChannels = distinct
        val previous = playingId
        val visible = distinct.filterNot { health.isHidden(it.id) }
        if (visible.isEmpty()) return
        channels = visible
        seeded = true
        hiddenCount = health.hiddenCount()
        if (previous == null || visible.none { it.id == previous }) {
            val byID = visible.indexOfFirst { it.id == prefs.lastChannelId }
            val byName = visible.indexOfFirst { it.name == prefs.lastChannelName }
            playingId = visible[(if (byID >= 0) byID else if (byName >= 0) byName else 0)].id
        }
    }

    /// 只重算「哪些台可见」，不重新拉源：手动清理 / 恢复立即生效。
    fun refreshVisible(keepId: String? = playingId) {
        if (allChannels.isEmpty()) return
        val visible = allChannels.filterNot { health.isHidden(it.id) }
        hiddenCount = health.hiddenCount()
        if (visible.isEmpty()) return
        channels = visible
        if (keepId == null || visible.none { it.id == keepId }) {
            val index = allChannels.indexOfFirst { it.id == keepId }.coerceAtLeast(0)
            playingId = visible[index.coerceIn(0, visible.lastIndex)].id
        }
    }

    suspend fun load() {
        loading = channels.isEmpty()
        error = null
        // 本机源（含内置）先算：不联网，几十毫秒就能把屏幕铺上。
        val bundled = bundledTvPlaylists(context)
        val local = runCatching { LocalSourceStore(context).payload.television }
            .getOrDefault(emptyList())
            .filter { it.isEnabled }
        val localAll = (local + bundled)
            .distinctBy { it.id.ifBlank { it.name } }
            // 优选源先解析：多源合并时同名同画质的线路保留先到的那条，
            // 这样「优选」标记不只是展示，而是真的排在其它源前面。
            .sortedByDescending { it.isPreferred == true }
        var allPlaylists: List<HostTVPlaylist> = localAll
        // 节目单不必等远程频道表：本机源一确定就先把 EPG 地址交给缓存层，
        // 这样频道铺上屏时，磁盘里的节目单已经读完并进了内存。
        if (allPlaylists.isNotEmpty()) activePlaylists = allPlaylists
        var sourceSig = ""
        try {
            // 第一步：合并过的整份清单先铺上——它不认来源，主机不在线也能立刻出画面。
            // 但必须对得上当前源的指纹：源一换，旧缓存（哪怕还在 7 天内）直接作废。
            sourceSig = TvChannelCache.signature(localAll)
            if (channels.isEmpty() && prefs.channelCacheEnabled) {
                val merged = withContext(Dispatchers.IO) { TvChannelCache.loadMerged(context, sourceSig) }
                if (merged.isNullOrEmpty()) {
                    // 整份清单换了：台号记忆一起作废，让新表从 100 顺着排。
                    withContext(Dispatchers.IO) { numberStore.clear() }
                }
                if (!merged.isNullOrEmpty()) {
                    // 旧缓存也按新的归一键再并一次：CCTV-1 / CCTV 1 50 FPS 这类重复会立刻收掉，
                    // 不用等网络重新拉一遍源。
                    applyChannels(IPTVClient.merge(listOf(merged)))
                    loading = false
                }
            }

            // 第二步：上次落盘的清单（按清单分文件）补上最新的。
            if (channels.isEmpty() && prefs.channelCacheEnabled && localAll.isNotEmpty()) {
                val cached = withContext(Dispatchers.IO) {
                    localAll.mapNotNull { playlist -> TvChannelCache.load(context, playlist) }
                }
                if (cached.isNotEmpty()) {
                    applyChannels(IPTVClient.merge(cached))
                    loading = false
                }
            }

            // 第二步：内嵌清单（内置 / 本机导入）先解析，不用网络。
            val fetched = mutableListOf<List<TVChannelInfo>>()
            localAll.filter { !it.inlinePlaylist.isNullOrBlank() }.forEach { playlist ->
                val list = withTimeoutOrNull(10_000) { IPTVClient.channels(playlist) }.orEmpty()
                if (list.isEmpty()) return@forEach
                if (prefs.channelCacheEnabled) withContext(Dispatchers.IO) { TvChannelCache.save(context, playlist, list) }
                fetched += list
                applyChannels(IPTVClient.merge(listOf(allChannels) + fetched))
                loading = false
            }

            // 第三步：主机源最多等 4 秒；主机不在线也不该拖住直播。
            // 主机（Mac）上通常把八条公开订阅全开着，并起来一千两百多台同名错台。
            // 全新安装只启用「优选」：主机上明确标了优选的源才算数；一条都没标（老版本主机）
            // 就一条主机源都不拉，直接吃下面的内置优选。真要全量，把那条源在 Mac 上设为优选源即可。
            val remoteEnabled = runCatching {
                withTimeoutOrNull(4_000) { session.sources() }?.television.orEmpty()
            }.getOrDefault(emptyList()).filter { it.isEnabled }
            val remotePreferred = remoteEnabled.filter { it.isPreferred == true }
            val remote = if (remotePreferred.isNotEmpty() || bundled.isNotEmpty()) remotePreferred else remoteEnabled
            usingDemo = remote.isEmpty() && local.isEmpty() && bundled.isEmpty()
            allPlaylists = (remote + local + bundled).distinctBy { it.id.ifBlank { it.name } }

            if (remote.isNotEmpty()) {
                remote.filter { !it.inlinePlaylist.isNullOrBlank() }.forEach { playlist ->
                    val list = withTimeoutOrNull(10_000) { IPTVClient.channels(playlist) }.orEmpty()
                    if (list.isEmpty()) return@forEach
                    if (prefs.channelCacheEnabled) withContext(Dispatchers.IO) { TvChannelCache.save(context, playlist, list) }
                    fetched += list
                    applyChannels(IPTVClient.merge(listOf(allChannels) + fetched))
                    loading = false
                }
            }

            // 远程地址的清单：主机带来的 + 内置 / 本机里写死的那些。
            // 没配对主机时，内置源（含「直播 + 回看」那条）就是唯一的源列表，
            // 以前只认主机的那几份，整批内置源根本没拉过——回看自然是空的。
            val remoteList = allPlaylists
                .filter { it.inlinePlaylist.isNullOrBlank() && it.urlString.isNotBlank() }
                // `inline://` 是主机那边的内嵌清单占位地址，内容没随 `/v1/sources` 下发，拉不到。
                .filterNot { it.urlString.startsWith("inline://") }
                .distinctBy { it.urlString }
            if (remoteList.isNotEmpty()) {
                loadingMore = true
                // 清单有效期：这几天内冷启动直接吃缓存，不再整份重下；
                // 过期了也只在 ETag / Last-Modified 没变时拿个 304，省流量也省时间。
                val ttlMs = prefs.channelRefreshHours * 3_600_000L
                try {
                    coroutineScope {
                        // 并发发起、逐个吸收：先拉到的先上屏，顺序稳定，台号不会来回跳。
                        val jobs = remoteList.map { playlist ->
                            async(Dispatchers.IO) {
                                val list = if (prefs.channelCacheEnabled) {
                                    withTimeoutOrNull(30_000) {
                                        TvChannelCache.channels(context, playlist, ttlMs)
                                    }.orEmpty()
                                } else {
                                    withTimeoutOrNull(20_000) { IPTVClient.channels(playlist) }.orEmpty()
                                }
                                playlist to list
                            }
                        }
                        jobs.forEach { job ->
                            val (_, list) = job.await()
                            if (list.isEmpty()) return@forEach
                            fetched += list
                            applyChannels(IPTVClient.merge(listOf(allChannels) + fetched))
                            loading = false
                        }
                    }
                } finally {
                    loadingMore = false
                }
            }

            if (channels.isEmpty()) {
                // 优选源一条都没解析出来（清单挂了 / 断网）：这才退到备份源。
                // 备份源里的同名台可能是错台，所以只在「什么都没有」时用一条，而且只落内存不写缓存，
                // 免得下次优选源恢复了还先铺上一屏错台。
                usingBackup = true
                var picked: HostTVPlaylist? = null
                for (playlist in bundledTvBackupPlaylists(context)) {
                    if (channels.isNotEmpty()) break
                    val list = withTimeoutOrNull(8_000) { IPTVClient.channels(playlist) }.orEmpty()
                        // 有的源把「清单更新时间」写成一条台（2026-08-27 14:06:22），不是真频道，剔掉。
                        .filterNot { it.name.matches(Regex("^\\d{4}-\\d{2}-\\d{2}[ T].*")) }
                    if (list.isEmpty()) continue
                    picked = playlist
                    applyChannels(list)
                }
                if (channels.isNotEmpty()) {
                    error = null
                    Toast.makeText(
                        context,
                        "优选源暂时不可用 · 已切到备份源「${picked?.name.orEmpty()}」，可能有错台",
                        Toast.LENGTH_LONG,
                    ).show()
                }
                usingBackup = channels.isNotEmpty()
            }

            if (channels.isEmpty()) {
                // 什么都没有：用演示源把播放 / 换台 / 节目单框架撑起来。
                usingDemo = true
                val demo = IPTVClient.channels(demoPlaylist())
                applyChannels(demo)
            }
            if (channels.isEmpty()) error = "直播源没有解析出频道"
        } catch (failure: Exception) {
            error = failure.message ?: "加载直播源失败"
        } finally {
            loading = false
            // 频道铺好之后再交给节目单：这样 XMLTV 过滤用的是完整频道表，不会把整份节目单读进内存。
            if (channels.isNotEmpty()) {
                // 只有远程源真的带来新的节目单地址时才替换，避免同一份 XML 被解析两遍。
                if (TvEpgCache.urls(allPlaylists, channels) != TvEpgCache.urls(activePlaylists, channels)) {
                    activePlaylists = allPlaylists
                }
                // 备份源不落盘：下次启动先按优选源重新来。
                if (prefs.channelCacheEnabled && !usingBackup) {
                    // 存完整表（含被用户手动移走的台）：恢复时还要用，不能只存可见的那部分。
                    val snapshot = allChannels
                    withContext(Dispatchers.IO) { TvChannelCache.saveMerged(context, sourceSig, snapshot) }
                }
            }
        }
    }

    // 节目单：先铺磁盘缓存（打开就有），过期或手动刷新时再走网络；每 30 分钟查一次是否该更新。
    fun epgStale(): Boolean {
        val urls = TvEpgCache.urls(activePlaylists, channels)
        if (urls.isEmpty()) return false
        // 频道表变了但没有对应的已解析缓存：也要重算，否则新加的台会一直「暂无节目单」。
        if (!TvEpgCache.hasParsed(context, activePlaylists, channels)) return true
        val limit = prefs.epgRefreshHours * 3_600_000L
        return urls.any { TvEpgCache.ageMs(context, it) > limit }
    }

    fun refreshEpg(force: Boolean) {
        if (usingDemo || activePlaylists.isEmpty()) {
            if (usingDemo) epg = demoEPG(channels)
            return
        }
        if (epgJob?.isActive == true) return
        epgJob = scope.launch {
            epgLoading = true
            val result = TvEpgCache.refresh(context, activePlaylists, channels, force, prefs.epgRefreshHours)
            result.data?.let { epg = it }
            epgLoading = false
        }
    }

    // 节目单不在启动路径上加载：一份 XMLTV 解析要 5~8 秒 CPU（实测 7.9s），
    // 和起播 / 换台抢同一颗 CPU，这正是「打开慢、直播卡」的主因。
    // 只有两个入口——面板打开时、或出画后 90 秒的空闲窗口（见下面那段 LaunchedEffect）。
    fun openEpg() {
        signalOpenJob?.cancel()
        leftPanel = LivePanel.Guide
    }

    // 出画之后再补「已解析缓存」：只读紧凑文件（百毫秒级），不解析 XML、不联网，
    // 让「正在播」这一行有节目名；没有缓存就什么都不做，等用户点开节目单再加载。
    LaunchedEffect(channelReady, activePlaylists, seeded) {
        if (!channelReady || epg != null || !seeded || activePlaylists.isEmpty()) return@LaunchedEffect
        delay(2_500)
        TvEpgCache.loadParsed(context, activePlaylists, channels)?.let { epg = it }
    }

    // 空闲刷新：出画后再等 90 秒，期间没换台、没开任何面板，才在后台拉一次节目单。
    // 起播 / 换台是和 XMLTV 解析抢同一颗 CPU 的，所以不放在启动路径上；
    // 而「只在打开过节目单之后才刷新」又会让「正在播」一直空着，折中就是这段空闲窗口。
    // 离开电视模块（TvLive 离开组合）时 LaunchedEffect 自动取消，不会在影院里还在拉 EPG。
    LaunchedEffect(channelReady, playingId, leftPanel, usingDemo, activePlaylists) {
        if (!channelReady || leftPanel != null || usingDemo || activePlaylists.isEmpty()) return@LaunchedEffect
        delay(90_000)
        if (!channelReady) return@LaunchedEffect
        if (epg == null || epgStale()) {
            // 没有精确缓存时强制走一次网络：旧缓存可能是在频道表更小的时候生成的，
            // 只重解析本地 XML 仍会缺台。
            refreshEpg(force = !TvEpgCache.hasParsed(context, activePlaylists, channels))
        }
    }

    val guideOpen = leftPanel == LivePanel.Guide
    // 续看位置：打开节目单、或者从回看退回直播时重读一份，胶囊上的「回看 · 32:10」跟着更新。
    LaunchedEffect(leftPanel, catchUp) {
        progressMarks = withContext(Dispatchers.IO) { catchUpProgress.all() }
    }
    LaunchedEffect(guideOpen, activePlaylists, usingDemo, seeded) {
        if (!guideOpen || !seeded) return@LaunchedEffect
        if (usingDemo) {
            epg = demoEPG(channels)
            return@LaunchedEffect
        }
        if (activePlaylists.isEmpty()) return@LaunchedEffect
        if (epg != null) return@LaunchedEffect
        epgLoading = true
        val cached = TvEpgCache.loadCached(context, activePlaylists, channels)
        if (cached != null) epg = cached
        epgLoading = false
        if (cached == null || epgStale()) {
            delay(600)
            refreshEpg(force = !TvEpgCache.hasParsed(context, activePlaylists, channels))
        }
        // 用过节目单之后才做定时检查：没人看的时候不烧 CPU。
        while (true) {
            delay(30 * 60 * 1000L)
            if (epgStale()) refreshEpg(false)
        }
    }

    LaunchedEffect(Unit) { load() }

    val programs = remember(channel?.id, epg, now / 30_000) {
        channel?.let { epg?.programsFor(it.tvgID, it.name, now) }.orEmpty()
    }
    val liveProgram = programs.firstOrNull { it.isLive(now) }

    // 频道表 / 节目单就绪后，先在后台把「分组表 + 节目索引」建好：
    // 打开频道面板和节目单时只查表，界面线程不再现算 1000 多个台的分组。
    LaunchedEffect(channels, epg) {
        val list = channels
        val data = epg
        if (list.isEmpty()) return@LaunchedEffect
        withContext(Dispatchers.Default) {
            TVGuideTaxonomy.sections(list)
            data?.index
        }
    }

    // 换台即记：下次进来、或者从别的模块回直播，都落回这个台。
    LaunchedEffect(channel?.id) {
        channel?.let { prefs.rememberChannel(it.id, it.name) }
        lineLatency = emptyMap()
        streamStats = null
        channelReady = false
    }

    fun probeLines(info: TVChannelInfo?, force: Boolean = false) {
        if (info == null) return
        if (force) {
            probeJob?.cancel()
            // 用户主动「重新测速」＝交回自动选线：解除手选锁定，测速结论才写得进来。
            lineMemory.unpin(info.id)
        }
        if (probeJob?.isActive == true) return
        val candidates = probeCandidates(info)
        if (candidates.isEmpty()) return
        if (force) lineLatency = emptyMap()
        probeJob = scope.launch {
            probing = true
            probedOnce = false
            val result = TVStreamProbe.latencies(candidates, info.headers, scope, headersByURL = info.lineHeaders)
            lineLatency = result
            // 测速结果全部显示（面板上每条线都有延迟），但只把「优选源线路」写进线路记忆：
            // 别的源的同名线可能是错台，不能因为回得快就成下次进台的默认线。
            val trusted = info.trustedStreamURLs
            val autoPool = if (trusted.isEmpty()) candidates else candidates.filter { it in trusted }
            val best = autoPool
                .mapNotNull { url -> result[url]?.let { url to it } }
                .minByOrNull { it.second }
                ?.first
            if (best != null) lineMemory.remember(info.id, best, result[best] ?: -1)
            probing = false
            probedOnce = true
        }
    }

    LaunchedEffect(channel?.id, catchUp?.id, catchUpURL, lineChoices[channel?.id ?: ""], blockedLines[channel?.id ?: ""]) {
        val info = channel ?: return@LaunchedEffect
        val replay = catchUp
        val candidates = linesOf(info)
        // 可播线路（含别的源的同名线）：用于校验记忆 / 手选，手选要允许非优选源。
        val playable = probeCandidates(info)
        // 自动选线（记忆 / 测速 / 首选）只在优选源线路里挑，避免把错台选成默认。
        val auto = autoCandidates(info)
        if (replay != null) {
            // 央视官方回看已经有解析好的 VOD 地址，直接用；其余源仍按模板拼。
            if (catchUpURL != null) {
                playURL = catchUpURL
                return@LaunchedEffect
            }
            // 用「源里声明了回看模板」的那条线路拼回看：主线路可能不认 playseek（面板线），
            // 也可能已经被拉黑 / 换过。不这么做的话回看第一跳就是个播不出来的地址。
            val replayLine = replayLineOf(info)?.takeIf { it in candidates }
                ?: playable.firstOrNull() ?: candidates.firstOrNull() ?: info.streamURL
            val replayTemplate = info.lineCatchUp[replayLine] ?: info.catchUpSource.orEmpty()
            playURL = buildCatchUpURL(replayTemplate, replayLine, replay) ?: replayLine
            return@LaunchedEffect
        }
        if (catchUpURL != null) catchUpURL = null
        // 记忆线路必须还在这个台现在的线路表里，否则说明源换过了（或被拉黑），别拿旧地址去撞。
        val remembered = lineMemory.best(info.id)?.takeIf { it in playable }
        val chosen = lineChoices[info.id]?.takeIf { it in playable }
        // 清单顺序就是画质顺序（1080/16:9 排在最前），起播一律按它来：
        // 「记忆」和「测速最快」都不能把高清线挤掉——之前就是这两条规则把 576p 4:3 的线选上台，
        // 用户看到的既不是 16:9 也不是高清。真播不出来由换线逻辑顺延，顺序天然有兜底。
        playURL = chosen ?: auto.firstOrNull() ?: playable.firstOrNull() ?: info.streamURL
        android.util.Log.i(
            "LumaPlay",
            "选线 ${info.name} · 记忆=${remembered?.take(70)} · 实选=${playURL?.take(70)}",
        )
    }

    BackHandler(enabled = channel == null) { onExit() }
    BackHandler(enabled = channel != null && (leftPanel != null || catchUp != null)) {
        when {
            leftPanel != null -> leftPanel = null
            else -> catchUp = null
        }
    }

    // 进台/换台后：正在播放条 5 秒；第一次进直播时把新键位教一遍。
    LaunchedEffect(channel?.id, catchUp) {
        if (channel == null) return@LaunchedEffect
        nowBarVisible = true
        delay(5_000)
        nowBarVisible = false
    }
    var coachShown by remember { mutableStateOf(false) }
    // 计时和换台解耦：换台会重启 channel 的 effect，不能把 9 秒的收起计时一起取消掉。
    LaunchedEffect(channel?.id) {
        if (channel != null) coachShown = true
    }
    LaunchedEffect(coachShown) {
        if (!coachShown) return@LaunchedEffect
        coachVisible = true
        delay(9_000)
        coachVisible = false
    }

    // 回看入口，优先级：
    // 1. 源里的回看模板（`catchup-source`，含 `#EXTM3U` 头部的全局默认）——主逻辑：
    //    一份「整份都能回看」的源不该只有零星几台能点；
    // 2. 央视官方 VOD——最后兜底：源没给模板、模板拼不出地址、或者模板试了不认时才走。
    // 返回 true 表示「已经受理」——面板先不关，等检查完再决定是播回看还是留在面板上给提示。
    fun enterCntvCatchUp(info: TVChannelInfo, program: EPGProgram): Boolean {
        if (!CntvCatchUp.supports(info)) return false
        // 节目单里没打上「回看」的档：央视没收录官方 VOD，面板留着让用户换一档，别白等一次解析。
        if (cntvStarts.isNotEmpty() &&
            cntvStarts.none { kotlin.math.abs(it - program.startMs / 1000) <= 600 }
        ) {
            Toast.makeText(context, "《${program.title}》还没上线官方回看 · 隔天的档更全", Toast.LENGTH_SHORT).show()
            return false
        }
        Toast.makeText(context, "正在取央视官方回看…", Toast.LENGTH_SHORT).show()
        scope.launch {
            val url = withContext(Dispatchers.IO) {
                runCatching { CntvCatchUp.resolve(info, program) }.getOrNull()
            }
            if (url == null) {
                Toast.makeText(context, "《${program.title}》央视没有官方回看 · 已保持直播", Toast.LENGTH_LONG).show()
                return@launch
            }
            if (playingId != info.id) return@launch
            android.util.Log.i("LumaPlay", "回看 ${info.name} · ${program.title} · ${url.take(110)}")
            catchUp = program
            catchUpURL = url
            leftPanel = null
        }
        // 面板立刻收起：解析期间继续播直播，拿到地址后再切成 VOD。
        return true
    }

    fun enterCatchUp(program: EPGProgram): Boolean {
        val info = channels.getOrNull(current) ?: return false
        if (!canCatchUp(info.catchUpSource, info.streamURL)) {
            // 源里没声明回看模板：只剩央视官方 VOD 这条路。
            if (enterCntvCatchUp(info, program)) return true
            Toast.makeText(context, "这个台没有回看 · 可以在节目单里看后续排期", Toast.LENGTH_SHORT).show()
            return false
        }
        // 打标过「不支持」：不再等 4 秒探测，直接走央视兜底。
        if (catchUpMemory.state(catchUpKey(info)) == false) {
            if (enterCntvCatchUp(info, program)) return true
            Toast.makeText(context, "这个台的源不认回看（已验证）· 已保持直播", Toast.LENGTH_SHORT).show()
            return false
        }
        val candidates = linesOf(info)
        // 回看必须从「源里声明了回看模板」的那条线路开始：拿面板线路拼 playseek 一定播不出来，
        // 而且过去的探测会据此把整台记成「不支持回看」，之后再点都没有反应。
        val replayLine = replayLineOf(info) ?: candidates.firstOrNull() ?: info.streamURL
        val replayTemplate = info.lineCatchUp[replayLine] ?: info.catchUpSource.orEmpty()
        val target = buildCatchUpURL(replayTemplate, replayLine, program)
        if (target == null) {
            // 模板拼不出地址：央视官方回看兜底。
            if (enterCntvCatchUp(info, program)) return true
            Toast.makeText(context, "这个台没有回看（地址不支持 playseek）", Toast.LENGTH_SHORT).show()
            return false
        }
        // 打标过「支持」：直接进回看，不再探测。
        if (catchUpMemory.state(catchUpKey(info)) == true) {
            catchUpURL = null
            catchUp = program
            leftPanel = null
            return true
        }
        // 未知：先给即时反馈，避免「点了没反应」；检查最多 6 秒，结果落盘。
        Toast.makeText(context, "正在检查这个台的回看…", Toast.LENGTH_SHORT).show()
        scope.launch {
            val works = withContext(Dispatchers.IO) {
                runCatching {
                    // 必须带上源里声明的请求头（APTV 那类面板没有 UA 直接 404，
                    // 会把一个能回看的台误判成「不支持」）。
                    val body = ai.luma.android.core.Net.text(
                        target,
                        info.catchUpHeaders.ifEmpty { info.headers },
                        6_000,
                    )
                    if (!body.contains("#EXTM3U", ignoreCase = true)) return@runCatching false
                    val endList = body.contains("#EXT-X-ENDLIST", ignoreCase = true)
                    val minutes = Regex("#EXTINF:([0-9.]+)").findAll(body)
                        .sumOf { it.groupValues[1].toDoubleOrNull() ?: 0.0 } / 60.0
                    // 不认 playseek 的面板会把请求原样当直播：返回滑窗清单（有 MEDIA-SEQUENCE、
                    // 没有 ENDLIST、总时长只有几十秒）。判据只认「VOD 形态」，不拿「首行不同」猜——
                    // 滑窗的片序号本来每 5 秒就会变，那样会把所有面板都误判成能回看。
                    val slidingLive = body.contains("#EXT-X-MEDIA-SEQUENCE", ignoreCase = true) &&
                        !endList && minutes < 8.0
                    !slidingLive
                }   // 探测本身出错也别把用户挡在门外，直接试播
                    .getOrDefault(true)
            }
            catchUpMemory.remember(catchUpKey(info), works)
            catchUpTags = catchUpTags + (catchUpKey(info) to works)
            if (works) {
                catchUpURL = null
                catchUp = program
                leftPanel = null
            } else if (!enterCntvCatchUp(info, program)) {
                // 模板试了不认，央视也没有官方收录：这才认输。
                Toast.makeText(context, "这个台暂时没有回看 · 已保持直播", Toast.LENGTH_LONG).show()
            }
        }
        // 面板先留着（返回 false），成功后再由上面的协程关掉。
        return false
    }

    // 打开节目单时先把央视「哪几档有官方回看」取回来（一天一个请求，接口内部会缓存），
    // 节目单只给真有 VOD 的档亮「回看」，其余仍显示已播。
    LaunchedEffect(leftPanel, channel?.id) {
        val info = channel ?: return@LaunchedEffect
        cntvStarts = emptySet()
        if (leftPanel != LivePanel.Guide) return@LaunchedEffect
        val key = CntvCatchUp.channelKey(info)
        android.util.Log.i("LumaPlay", "节目单 ${info.name} · 央视=$key")
        if (key == null) return@LaunchedEffect
        val today = LocalDateTime.now().toLocalDate()
        val zone = ZoneId.systemDefault()
        val merged = mutableSetOf<Long>()
        for (back in 3 downTo 0) {
            val ms = today.minusDays(back.toLong()).atStartOfDay(zone).toInstant().toEpochMilli()
            // 接口是阻塞 HttpURLConnection，不能放在主线程里（会直接抛 NetworkOnMainThread）。
            val marked = withContext(Dispatchers.IO) { runCatching { CntvCatchUp.vodStarts(info, ms) } }
            marked.exceptionOrNull()?.let { android.util.Log.w("LumaPlay", "央视回看标记失败", it) }
            merged += marked.getOrDefault(emptySet())
            if (playingId != info.id) return@LaunchedEffect
            cntvStarts = merged.toSet()
        }
        android.util.Log.i("LumaPlay", "央视回看标记 ${merged.size} 档 · ${info.name}")
    }

    // 从「节目指南」点别的台的回看：先切台，等台就绪后再进回看。
    var pendingCatchUp by remember { mutableStateOf<Pair<String, EPGProgram>?>(null) }
    fun enterCatchUpOn(info: TVChannelInfo, program: EPGProgram) {
        if (info.id == playingId) {
            enterCatchUp(program)
        } else {
            pendingCatchUp = info.id to program
            catchUp = null
            playingId = info.id
        }
    }
    LaunchedEffect(playingId, channel?.id) {
        val pending = pendingCatchUp ?: return@LaunchedEffect
        if (channel?.id != pending.first) return@LaunchedEffect
        pendingCatchUp = null
        enterCatchUp(pending.second)
    }

    // 打开「我的」时先收起左侧面板：左右两块同时铺满会挤掉画面。
    fun openSettings() {
        signalOpenJob?.cancel()
        leftPanel = null
        onOpenSettings()
    }

    /// 下一条线路：直播画面连按两下右键、或在信号源面板里按右键都走它。
    /// 直接换线，不要求用户看面板；返回 false 表示这个台没有第二条线路。
    fun nextLine(): Boolean {
        signalOpenJob?.cancel()
        signalOpenJob = null
        val info = channels.getOrNull(current) ?: return false
        // 自动「下一条」只在没被屏蔽的线路里循环；被标记错台的线仍可在信号源面板里手动选。
        val candidates = probeCandidates(info)
        if (candidates.size < 2) return false
        val playing = playURL?.takeIf { it in candidates } ?: candidates.first()
        val index = candidates.indexOf(playing).coerceAtLeast(0)
        val next = candidates[(index + 1) % candidates.size]
        lineChoices[info.id] = next
        lineMemory.remember(info.id, next)
        if (info.id == playingId) playURL = next
        Toast.makeText(
            context,
            "线路 ${candidates.indexOf(next) + 1}/${candidates.size} · 已切换",
            Toast.LENGTH_SHORT,
        ).show()
        return true
    }

    /// 把「这一条台的这一条线路」标记成错台（或取消标记）。
    /// 只影响当前频道，不动整份源；被屏蔽的线仍留在面板末尾，长按即可恢复。
    fun toggleLineBlock(url: String) {
        val info = channels.getOrNull(current) ?: return
        val blocked = lineBlocklist.toggle(info.id, url)
        blockedLines = lineBlocklist.all()
        if (!blocked) {
            Toast.makeText(context, "已恢复这条线路", Toast.LENGTH_SHORT).show()
            return
        }
        lineMemory.forgetLine(info.id, url)
        if (lineChoices[info.id] == url) lineChoices.remove(info.id)
        // 正在看回看时只改「下次直播用哪条线」，不把回看画面切回直播。
        if (catchUp == null && playURL == url) {
            val next = probeCandidates(info).firstOrNull()
            if (next != null) {
                lineChoices[info.id] = next
                playURL = next
            } else {
                Toast.makeText(context, "这个台只剩这一条线路，已标记但暂时没有备用线", Toast.LENGTH_LONG).show()
            }
        }
        Toast.makeText(context, "已标记为错台 · 本台不再自动使用这条线路", Toast.LENGTH_SHORT).show()
    }

    /// 信号源面板延迟 280ms 打开：连按右键时第二下先把这里取消掉，面板一下都不闪。
    fun requestSignalPanel() {
        signalOpenJob?.cancel()
        signalOpenJob = scope.launch {
            delay(280)
            val info = channels.getOrNull(current) ?: return@launch
            probeLines(info)
            leftPanel = LivePanel.Signal
        }
    }

    fun zapBy(delta: Int) {
        if (catchUp != null || channels.isEmpty()) return
        signalOpenJob?.cancel()
        val next = (current + delta + channels.size) % channels.size
        playingId = channels[next].id
        // 连按换台：下一台也提前握手，第二下、第三下会明显更快。
        if (channels.size > 1) {
            TvChannelPrefetch.prefetch(channels[(next + delta + channels.size) % channels.size], "连按换台")
        }
    }

    // 已经播出画面的台不再预热：换台往返时别对着自己又握一次手。
    LaunchedEffect(playURL) { TvChannelPrefetch.markPlaying(playURL) }

    /// 预约一档节目：落盘 + 立刻刷新面板上的「已预约」。返回 false 表示本来就有。
    fun bookProgram(program: EPGProgram): Boolean {
        val info = channels.firstOrNull { it.id == program.channelID } ?: channels.getOrNull(current)
        val added = bookingStore.add(
            TvBooking(
                programId = program.id,
                channelId = info?.id ?: program.channelID,
                channelName = info?.name.orEmpty(),
                title = program.title,
                startMs = program.startMs,
                endMs = program.endMs,
            ),
        )
        bookings = bookingPrograms()
        if (added) TvDiag.add("预约", "新增《${program.title}》${info?.name.orEmpty()} ${program.startMs}")
        return added
    }

    fun unbook(program: EPGProgram) {
        bookingStore.remove(program.id)
        bookings = bookingPrograms()
    }

    // 外面的搜索挑中了某个台：切过去；如果带节目，已播直接回看、未播就预约。
    LaunchedEffect(channels.size, epg, TvSearchIndex.pendingChannelId) {
        val pending = TvSearchIndex.pendingChannelId ?: return@LaunchedEffect
        if (channels.isEmpty()) return@LaunchedEffect
        val program = TvSearchIndex.pendingProgram
        val index = channels.indexOfFirst { it.id == pending }
        if (index >= 0) {
            playingId = channels[index].id
            catchUp = null
            // 从搜索/面板一路过来：左侧面板先收起，让画面直接出来。
            leftPanel = null
            if (program != null) {
                val target = channels[index]
                val past = program.endMs < now
                // 搜索点进来的节目：能不能回看只看源，不再按天数窗口提前拦。
                val replayable = past && catchable(target)
                when {
                    replayable && CntvCatchUp.supports(target) -> scope.launch {
                        val url = withContext(Dispatchers.IO) {
                            runCatching { CntvCatchUp.resolve(target, program) }.getOrNull()
                        }
                        if (url != null && playingId == target.id) {
                            catchUp = program
                            catchUpURL = url
                        } else if (url == null) {
                            Toast.makeText(context, "《${program.title}》央视没有官方回看", Toast.LENGTH_SHORT).show()
                        }
                    }

                    replayable -> catchUp = program
                    past -> Toast.makeText(context, "这个台没有回看", Toast.LENGTH_SHORT).show()
                    program.startMs > now -> {
                        bookProgram(program)
                        Toast.makeText(context, "已预约《${program.title}》", Toast.LENGTH_SHORT).show()
                    }
                }
            }
        }
        TvSearchIndex.pendingChannelId = null
        TvSearchIndex.pendingProgram = null
    }

    // 全局搜索读的是这份索引：频道与节目单一有变化就同步过去。
    LaunchedEffect(channels, epg) {
        TvSearchIndex.channels = channels
        TvSearchIndex.epg = epg
        if (channels.isNotEmpty()) TvSearchIndex.liveSyncedAt = System.currentTimeMillis()
    }

    // 预约到点提醒：只在拾光运行时生效（应用被杀掉时不做后台唤醒）。
    var reminder by remember { mutableStateOf<TvBooking?>(null) }
    LaunchedEffect(Unit) {
        bookingStore.prune()
        bookings = bookingPrograms()
        TvDiag.add("预约", "载入 ${bookings.size} 条")
        while (true) {
            delay(10_000)
            val nowMs = System.currentTimeMillis()
            val due = bookingStore.all().firstOrNull {
                it.notifiedAt == 0L && nowMs >= it.startMs - 30_000L && nowMs <= it.startMs + 10 * 60_000L
            }
            if (due != null && reminder == null) {
                reminder = due
                bookingStore.markNotified(due.programId)
                TvDiag.add("预约", "提醒《${due.title}》${due.channelName}")
            }
        }
    }

    Box(
        Modifier
            .fillMaxSize()
            .background(Color.Black)
            .onPreviewKeyEvent { event ->
                val due = reminder ?: return@onPreviewKeyEvent false
                if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent true
                when (event.key) {
                    Key.DirectionCenter, Key.Enter -> {
                        reminder = null
                        val info = channels.firstOrNull { it.id == due.channelId }
                        if (info != null) {
                            playingId = info.id
                            catchUp = null
                        } else {
                            Toast.makeText(context, "这个台已经不在列表里了", Toast.LENGTH_SHORT).show()
                        }
                    }

                    Key.Back, Key.Menu -> reminder = null
                    else -> Unit
                }
                true
            },
    ) {
        when {
            loading || (channel != null && playURL == null) -> {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        CircularProgressIndicator(color = palette.accent, strokeWidth = 2.dp)
                        Text(
                            "正在加载直播源",
                            fontSize = 12.sp,
                            color = Color(0x99FFFFFF),
                            modifier = Modifier.padding(top = 12.dp),
                        )
                    }
                }
            }
            channel == null -> {
                Column(
                    Modifier.fillMaxSize().padding(32.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    Icon(Icons.Outlined.LiveTv, null, tint = palette.accent, modifier = Modifier.size(40.dp))
                    Text("还没有直播源", fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                    Text(
                        error ?: "在「我的 → 接入」里导入 M3U 后回到这里",
                        fontSize = 12.sp,
                        color = Color(0x99FFFFFF),
                        modifier = Modifier.padding(top = 8.dp),
                    )
                    Spacer(Modifier.height(16.dp))
                    TvLiveAction("重试", focusRequester = retryFocus) { scope.launch { load() } }
                    LaunchedEffect(Unit) { runCatching { retryFocus.requestFocus() } }
                }
            }
            else -> {
                val playingURL = playURL ?: channel.streamURL
                val liveAlternates = remember(channel.id) { linesOf(channel) }
                // 回看也允许换线：每条直播线路按「它自己的模板」拼一次，当前地址由播放器去重。
                // 认 playseek 的线路排在最前（卫视里往往只有咪咕那条），
                // 否则第一跳必然是「拼在面板线路上、播不出来」的地址，回看看起来就像坏的。
                val alternates = remember(channel.id, catchUp?.id, playURL) {
                    val program = catchUp
                    if (program == null) {
                        liveAlternates
                    } else {
                        val fallback = channel.catchUpSource.orEmpty()
                        linesOf(channel)
                            .sortedByDescending { channel.lineCatchUp[it] != null }
                            .mapNotNull { line ->
                                buildCatchUpURL(channel.lineCatchUp[line] ?: fallback, line, program)
                            }
                            .distinct()
                    }
                }

                TvPlayerSurface(
                    url = playingURL,
                    alternates = alternates,
                    // 央视官方回看走的是央视自己的 CDN：分段请求必须带 Referer，否则拿不到 .ts。
                    headers = when {
                        catchUpURL != null -> CntvCatchUp.headers()
                        catchUp != null -> channel.catchUpHeaders.ifEmpty { channel.headers }
                        else -> channel.headers
                    },
                    headersByLine = channel.lineHeaders,
                    isLive = catchUp == null,
                    // 回看地址多半不以 .m3u8 结尾，但返回的是 HLS 清单。
                    forceHLS = catchUp != null,
                    title = channel.name,
                    subtitle = catchUp?.let { "回看 · ${it.title}" } ?: liveProgram?.title,
                    soundModeOverride = soundMode,
                    pictureFitOverride = pictureFit,
                    pictureMode = pictureMode,
                    scalePercent = pictureScale,
                    nightMode = nightMode,
                    subtitleSize = subtitleSize,
                    // 回看续看：同一档节目接着上次的位置。直播不做续看（时移已去掉）。
                    startPositionMs = catchUp?.let { catchUpProgress.get(it.id)?.positionMs } ?: 0L,
                    onProgress = { pos, dur ->
                        catchUp?.let { program -> catchUpProgress.save(program.id, pos, dur) }
                    },
                    onStreamStats = { width, height, kbps -> streamStats = Triple(width, height, kbps) },
                    onSoundModeChange = onSoundMode,
                    onPictureFitChange = onPictureFit,
                    onFirstFrame = {
                        channelReady = true
                        health.recordSuccess(channel.id)
                        // 出首帧才算「看过」：失败重试的台不往观看记录 / 最近里写。
                        marks.noteRecent(channel.id)
                        recentIds = marks.recents()
                        val entry = TrailEntry(
                            key = "tv:${channel.id}",
                            kind = "live",
                            sourceID = channel.id,
                            sourceName = channel.playlistName,
                            title = channel.name,
                            subtitle = catchUp?.title ?: liveProgram?.title ?: channel.group,
                            coverURL = channel.logoURL.orEmpty(),
                            url = channel.streamURL,
                            headers = channel.headers,
                            isLive = catchUp == null,
                            updatedAt = System.currentTimeMillis(),
                        )
                        scope.launch(Dispatchers.IO) { runCatching { trailStore.record(entry) } }
                    },
                    onLinePicked = { line ->
                        // 实际播出/换到的那条线才是「真的快」：记下来，下次直接从它起播。
                        if (catchUp == null) lineMemory.remember(channel.id, line)
                    },
                    onSlowLine = { slow, costMs ->
                        // 这条线在本机实测撑不住：已经自动切走了，给一次提示把屏蔽入口指出来。
                        // 同一条线 10 分钟内只提示一次，别让用户被反复打断。
                        val key = channel.id + "|" + slow
                        val now = System.currentTimeMillis()
                        if (now - (slowHintAt[key] ?: 0L) > 10 * 60_000L) {
                            slowHintAt[key] = now
                            val seconds = (costMs / 1_000L).coerceAtLeast(1L)
                            Toast.makeText(
                                context,
                                "这条线路太卡（一段要 $seconds 秒）· 已自动切走 · 信号源里可屏蔽",
                                Toast.LENGTH_LONG,
                            ).show()
                        }
                    },
                    onFatalFailure = {
                        val info = channels.getOrNull(current) ?: return@TvPlayerSurface
                        // 这台所有线路都试过了：清掉线路记忆，下次 OK 重试从首选线路重新来，
                        // 不然会一直优先撞上次记住的那条死线。
                        lineMemory.forget(info.id)
                        val justHidden = health.recordFailure(info.id)
                        hiddenCount = health.hiddenCount()
                        if (justHidden) {
                            Toast.makeText(context, "已移除失效频道「${info.name}」", Toast.LENGTH_SHORT).show()
                            val index = channels.indexOfFirst { it.id == info.id }
                            val next = channels.filterNot { it.id == info.id }
                            if (next.isEmpty()) {
                                channels = emptyList()
                                playingId = null
                            } else {
                                channels = next
                                playingId = next[index.coerceIn(0, next.lastIndex)].id
                            }
                        } else {
                            Toast.makeText(context, "「${info.name}」暂时播不了 · OK 重试", Toast.LENGTH_SHORT).show()
                        }
                    },
                    onBack = {
                        signalOpenJob?.cancel()
                        when {
                            leftPanel != null -> leftPanel = null
                            catchUp != null -> catchUp = null
                            else -> onExit()
                        }
                    },
                    onChannelUp = { zapBy(-1) },
                    onChannelDown = { zapBy(1) },
                    onLastChannel = {
                        val id = previousPlayingId
                        if (id != null && channels.any { it.id == id }) {
                            playingId = id
                            catchUp = null
                        } else {
                            Toast.makeText(context, "还没有上一个台", Toast.LENGTH_SHORT).show()
                        }
                    },
                    onShowEPG = { openEpg() },
                    onShowTonight = { leftPanel = LivePanel.Tonight },
                    onShowSignal = {
                        requestSignalPanel()
                    },
                    onShowChannels = {
                        hiddenCount = health.hiddenCount()
                        leftPanel = LivePanel.Channels
                    },
                    onPreviousProgram = {
                        val info = channel
                        val last = programs.lastOrNull { it.endMs < now }
                        val replayable = catchable(info)
                        if (replayable && last != null) {
                            enterCatchUp(last)
                        } else {
                            openEpg()
                            if (!replayable) {
                                Toast.makeText(context, "这个台没有回看 · 已打开节目单", Toast.LENGTH_SHORT).show()
                            }
                        }
                    },
                    onSearch = onOpenSearch,
                    onOpenSettings = { openSettings() },
                    onRecord = {
                        // 录制键 = 开始 / 停止录制当前这条线路（原始码流落盘）。
                        if (recorder.recording) {
                            val saved = recorder.stop()
                            if (saved != null) {
                                val mb = saved.second / 1024f / 1024f
                                Toast.makeText(
                                    context,
                                    "已保存 ${saved.first.name} · %.1f MB".format(mb),
                                    Toast.LENGTH_LONG,
                                ).show()
                            } else {
                                Toast.makeText(context, "已停止录制", Toast.LENGTH_SHORT).show()
                            }
                        } else {
                            val info = channels.getOrNull(current)
                            val source = playURL ?: info?.streamURL.orEmpty()
                            val file = runCatching {
                                recorder.start(info?.name ?: "直播", source, info?.headers.orEmpty())
                            }.getOrNull()
                            if (file != null) {
                                Toast.makeText(context, "开始录制 · ${file.name}", Toast.LENGTH_LONG).show()
                            } else {
                                Toast.makeText(context, "这个台现在录不了", Toast.LENGTH_SHORT).show()
                            }
                        }
                    },
                    onBackToLive = if (catchUp != null) {
                        { catchUp = null }
                    } else {
                        null
                    },
                    onNumber = { digit ->
                        val stamp = System.currentTimeMillis()
                        if (stamp - digitAt > 1600) digits = ""
                        digitAt = stamp
                        digits += digit.toString()
                        digitJob?.cancel()
                        val applyDigits = {
                            val pending = digits
                            digits = ""
                            digitTarget(pending, indexByNumber, channels)?.let { id ->
                                playingId = id
                                catchUp = null
                            }
                        }
                        // 还能再接一位就先等（「1」既可能是 1 也可能是 10~19），
                        // 接不上了（已经 10、或者没有 7x 这种台）再立刻切。
                        val canExtend = indexByNumber.keys.any {
                            val text = it.toString()
                            text.length > digits.length && text.startsWith(digits)
                        }
                        if (canExtend) {
                            digitJob = scope.launch {
                                delay(1400)
                                if (digits.isNotEmpty()) applyDigits()
                            }
                        } else {
                            applyDigits()
                        }
                    },
                    inputEnabled = inputEnabled && leftPanel == null && reminder == null,
                )

                // 顶部「正在播放」：平铺文字，不做卡片阴影。
                AnimatedVisibility(
                    visible = nowBarVisible && leftPanel == null,
                    enter = fadeIn(),
                    exit = fadeOut(),
                    modifier = Modifier.align(Alignment.TopStart).padding(start = 20.dp, top = 16.dp),
                ) {
                    TvNowPlayingBar(
                        // 台号跟频道面板 / 换台台卡用同一份表（源里写的 tvg-chno），
                        // 以前这里按下标 +1，会出现顶栏 07、面板 06 对不上。
                        number = numberById[channel.id] ?: "%02d".format(current + 1),
                        channelName = channel.name,
                        logoURL = channel.logoURL,
                        isLive = catchUp == null,
                        program = catchUp ?: liveProgram,
                        now = now,
                    )
                }

                // 进直播后的键位教练条：教一遍就收，不长期占画面。
                AnimatedVisibility(
                    visible = coachVisible && leftPanel == null,
                    enter = fadeIn(),
                    exit = fadeOut(),
                    modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 26.dp),
                ) {
                    TvKeyCoachBar()
                }

                if (digits.isNotEmpty()) {
                    Text(
                        "换台 $digits",
                        fontSize = 22.sp,
                        fontWeight = FontWeight.Bold,
                        color = Color.White,
                        modifier = Modifier
                            .align(Alignment.TopCenter)
                            .padding(top = 24.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(Color(0xCC000000))
                            .padding(horizontal = 16.dp, vertical = 8.dp),
                    )
                }

                TvChannelPanelHost(
                    visible = leftPanel == LivePanel.Channels,
                    channels = channels,
                    current = current,
                    numberById = numberById,
                    epg = epg,
                    now = now,
                    localProvince = localProvince,
                    favoriteIds = favoriteIds,
                    recentIds = recentIds,
                    lineCountFor = { info -> linesOf(info).size },
                    hiddenCount = hiddenCount,
                    // 光标停在哪台就提前握手，选中时少等一两百毫秒。
                    onPreviewChannel = { info -> TvChannelPrefetch.prefetch(info, "面板光标") },
                    onHideChannels = { ids ->
                        if (ids.isNotEmpty()) {
                            ids.forEach { health.hide(it) }
                            hiddenCount = health.hiddenCount()
                            // 正在播的台被移走时，落回同一位置的下一台。
                            refreshVisible(keepId = playingId)
                            Toast.makeText(context, "已移走 ${ids.size} 个台 · 可在「清理」里恢复", Toast.LENGTH_SHORT).show()
                        }
                    },
                    onRestoreHidden = {
                        val count = health.hiddenCount()
                        health.restore()
                        hiddenCount = health.hiddenCount()
                        refreshVisible(keepId = playingId)
                        Toast.makeText(
                            context,
                            if (count > 0) "已恢复 $count 个台" else "当前没有被移走的台",
                            Toast.LENGTH_SHORT,
                        ).show()
                    },
                    onPickChannel = { index ->
                        channels.getOrNull(index)?.let { picked ->
                            playingId = picked.id
                            catchUp = null
                        }
                        // 选台即收起面板：直接看画面，不用再按一次返回。
                        leftPanel = null
                    },
                    onToggleFavorite = { id ->
                        val nowFavorite = marks.toggleFavorite(id)
                        favoriteIds = marks.favorites()
                        val name = channels.firstOrNull { it.id == id }?.name.orEmpty()
                        Toast.makeText(
                            context,
                            if (nowFavorite) "已收藏「$name」" else "已取消收藏「$name」",
                            Toast.LENGTH_SHORT,
                        ).show()
                    },
                    onSearch = {
                        leftPanel = null
                        onOpenSearch()
                    },
                    onSettings = {
                        leftPanel = null
                        onOpenSettings()
                    },
                    onClose = { leftPanel = null },
                )

                TvSignalPanelHost(
                    visible = leftPanel == LivePanel.Signal,
                    channelName = channel.name,
                    lines = linesOf(channel),
                    activeLine = playURL,
                    lineLatency = lineLatency,
                    stats = streamStats,
                    probing = probing,
                    probed = probedOnce,
                    userBlocked = blockedLines[channel.id].orEmpty(),
                    trusted = channel.trustedStreamURLs,
                    onToggleBlock = { url -> toggleLineBlock(url) },
                    onPickLine = { url ->
                        lineChoices[channel.id] = url
                        // 手选要「钉住」：测速只在没被手选过时才写记忆，
                        // 否则你换到正确的那条线，下次进台又会被测速换回错台。
                        lineMemory.remember(channel.id, url, pinned = true)
                        if (channel.id == playingId) playURL = url
                        leftPanel = null
                        Toast.makeText(context, "已切换线路 · 下次进台还用这条", Toast.LENGTH_SHORT).show()
                    },
                    onProbe = { probeLines(channel, force = true) },
                    onSettings = {
                        leftPanel = null
                        onOpenSettings()
                    },
                    onClose = { leftPanel = null },
                )

                TvGuidePanelHost(
                    visible = leftPanel == LivePanel.Guide,
                    channelName = channel.name,
                    programs = programs,
                    bookings = bookings,
                    now = now,
                    // 能不能点回看：源里有模板（且没被验证过不支持）或央视官方 VOD 兜底存在。
                    canCatchUp = (canCatchUp(channel.catchUpSource, channel.streamURL) &&
                        catchUpTag(channel) != false) || CntvCatchUp.supports(channel),
                    // 源里写了回看模板就整列都能点（null = 不按档位筛）；只有依赖央视官方 VOD 的台
                    // 才按节目档位打标，没打上的仍显示「已播」。
                    catchUpStarts = when {
                        canCatchUp(channel.catchUpSource, channel.streamURL) -> null
                        CntvCatchUp.supports(channel) -> cntvStarts.takeIf { it.isNotEmpty() }
                        else -> null
                    },
                    // 源里声明了回看天数就按天数铺；没写但声明了回看模板，仍按 3 天。
                    catchUpHours = catchUpHoursOf(channel).toInt(),
                    reminders = reminders,
                    loading = epgLoading,
                    resumeOf = { programId -> progressMarks[programId] },
                    onPickProgram = { program ->
                        when {
                            program.endMs < now -> {
                                if (enterCatchUp(program)) leftPanel = null
                            }
                            program.startMs > now -> {
                                bookProgram(program)
                                Toast.makeText(context, "已预约《${program.title}》", Toast.LENGTH_SHORT).show()
                            }
                            else -> Toast.makeText(context, "这档正在播，播完才能回看", Toast.LENGTH_SHORT).show()
                        }
                    },
                    onCancelBooking = { program ->
                        unbook(program)
                        Toast.makeText(context, "已取消《${program.title}》的预约", Toast.LENGTH_SHORT).show()
                    },
                    onRecord = { program ->
                        // 录制还没做预约队列，先落成「预约」：到点会提醒，再去按录制。
                        if (bookProgram(program)) {
                            Toast.makeText(context, "已预约《${program.title}》· 到点会提醒", Toast.LENGTH_SHORT).show()
                        } else {
                            Toast.makeText(context, "《${program.title}》已在预约里", Toast.LENGTH_SHORT).show()
                        }
                    },
                    onRefresh = { refreshEpg(true) },
                    onSettings = {
                        leftPanel = null
                        onOpenSettings()
                    },
                    onClose = { leftPanel = null },
                )

                TvTonightPanelHost(
                    visible = leftPanel == LivePanel.Tonight,
                    source = tonightSource,
                    channel = channel,
                    followed = followedChannels,
                    now = now,
                    numberLabel = { info -> numberById[info.id] ?: "--" },
                    reminders = reminders,
                    // 节目单还没到也算加载中：只要以前同步成功过（lastSync > 0），就别显示成「没有节目单」。
                    loading = epgLoading || (epg == null &&
                        remember(epg) { ai.luma.android.tv.data.TvEpgCache.lastSync(context) > 0L }),
                    onPlayChannel = { info ->
                        leftPanel = null
                        if (playingId != info.id) {
                            catchUp = null
                            playingId = info.id
                        }
                    },
                    onBookProgram = { _, program ->
                        if (bookProgram(program)) {
                            Toast.makeText(context, "已预约《${program.title}》", Toast.LENGTH_SHORT).show()
                        } else {
                            Toast.makeText(context, "《${program.title}》已在预约里", Toast.LENGTH_SHORT).show()
                        }
                    },
                    onCancelBooking = { _, program ->
                        unbook(program)
                        Toast.makeText(context, "已取消《${program.title}》的预约", Toast.LENGTH_SHORT).show()
                    },
                    onCatchUp = { info, program ->
                        leftPanel = null
                        enterCatchUpOn(info, program)
                    },
                    onToggleFollow = { info ->
                        val added = ai.luma.android.tv.data.TonightFavorites.toggle(context, info.id)
                        followedChannels = ai.luma.android.tv.data.TonightFavorites.load(context)
                        Toast.makeText(
                            context,
                            if (added) "已关注「${info.name}」" else "已取消关注「${info.name}」",
                            Toast.LENGTH_SHORT,
                        ).show()
                    },
                    onClose = { leftPanel = null },
                )
            }
        }
        // 到点提醒：盖在最上层，OK 切台、返回先不理。
        reminder?.let { due ->
            TvBookingReminder(
                title = due.title,
                channelName = due.channelName,
                startMs = due.startMs,
                modifier = Modifier.align(Alignment.TopCenter).padding(top = 26.dp),
            )
        }
    }
}

@Composable
private fun TvLiveAction(
    label: String,
    focusRequester: FocusRequester? = null,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    var focused by remember { mutableStateOf(false) }
    Box(
        Modifier
            .then(if (focusRequester != null) Modifier.focusRequester(focusRequester) else Modifier)
            .onFocusChanged { focused = it.isFocused }
            .clip(RoundedCornerShape(9.dp))
            .background(palette.accent)
            .border(
                width = if (focused) 2.dp else 0.dp,
                color = if (focused) Color.White else Color.Transparent,
                shape = RoundedCornerShape(9.dp),
            )
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
                onClick = onClick,
            )
            .padding(horizontal = 20.dp, vertical = 9.dp),
    ) {
        Text(label, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = palette.accentInk)
    }
}

/// 央视直属台号（01~17）之后，央视系付费 / 主题频道的起始台号。
private const val CCTV_EXTRA_FIRST = 18

/// 央视系：台名 / tvg-id / 源分类任意一处指向央视都算，台号要连着 01~17 往下排。
private fun isCctvFamily(channel: TVChannelInfo): Boolean {
    val name = channel.name.trim()
    if (name.startsWith("央视") || name.startsWith("中央") ||
        name.startsWith("CCTV", ignoreCase = true) || name.startsWith("CGTN", ignoreCase = true)
    ) {
        return true
    }
    if (channel.group == "央视") return true
    val key = TVEPGMatching.key(channel.tvgID.orEmpty())
    return key.startsWith("cctv") || key.startsWith("cgtn")
}

/// 央视台号：从台名开头取（`CCTV-7` → 7，`CCTV 1 50 FPS` → 1），取不到返回 null。
/// 只认「CCTV 后面紧跟 1~2 位数字」，避免把 `CCTV 1 50 FPS` 读成 150。
private fun cctvNumber(channel: TVChannelInfo): Int? {
    Regex("^CCTV[-_ ]?(\\d{1,2})(?![0-9])", RegexOption.IGNORE_CASE)
        .find(channel.name.trim())?.groupValues?.get(1)?.toIntOrNull()?.let { return it }
    // 台名已经统一成「央视一套（综合）」这种写法，按中文数字认台号。
    CN_CCTV_NUMBERS.firstOrNull { channel.name.startsWith("央视${it.first}套") }?.let { return it.second }
    // 最后兜底看 tvg-id：源里一般都还留着 CCTV1 / CCTV-13。
    Regex("cctv[-_ ]?(\\d{1,2})(?![0-9])", RegexOption.IGNORE_CASE)
        .find(channel.tvgID.orEmpty())?.groupValues?.get(1)?.toIntOrNull()?.let { return it }
    return null
}

private val CN_CCTV_NUMBERS = listOf(
    "一" to 1, "二" to 2, "三" to 3, "四" to 4, "五" to 5, "六" to 6, "七" to 7, "八" to 8,
    "九" to 9, "十" to 10, "十一" to 11, "十二" to 12, "十三" to 13, "十四" to 14,
    "十五" to 15, "十六" to 16, "十七" to 17,
)

/// 台名开头就是 CCTV4K / CCTV8K（不带别的台号）：独立频道，不占母台号。
private fun isCctvHighVariant(channel: TVChannelInfo): Boolean =
    Regex("^(CCTV[-_ ]?[48]K|央视[48]K)", RegexOption.IGNORE_CASE).containsMatchIn(channel.name.trim()) ||
        Regex("cctv[-_ ]?[48]k", RegexOption.IGNORE_CASE).containsMatchIn(channel.tvgID.orEmpty())

/// CCTV-5+ / CCTV5PLUS：显示成 `05+`，和 CCTV-5 区分开。
private fun isCctvPlus(channel: TVChannelInfo): Boolean =
    channel.name.contains("CCTV-5+") ||
        channel.name.contains("CCTV5+") ||
        channel.name.contains("五套+") ||
        TVEPGMatching.key(channel.tvgID.orEmpty()).startsWith("cctv5plus")

/// 没有接入真实源时的演示清单：只用来验证播放、换台、控制条与节目单框架。
/// 注意：Z9X 是 2019 年固件，系统 CA 只有 137 个，访问 mux/Apple 这类新根证书的
/// HTTPS 流会报 Unacceptable certificate，因此演示流优先用 HTTP / 老根证书的地址。
private fun demoPlaylist(): HostTVPlaylist = HostTVPlaylist(
    id = "demo",
    name = "演示源",
    urlString = "",
    region = "mainland",
    isEnabled = true,
    epgURLString = null,
    inlinePlaylist = """
        #EXTM3U
        #EXTINF:-1 tvg-id="demo.1" group-title="演示" catchup="3" catchup-source="http://playertest.longtailvideo.com/adaptive/oceans/oceans.m3u8?start={start}&end={end}",演示 · Oceans
        http://playertest.longtailvideo.com/adaptive/oceans/oceans.m3u8
        #EXTINF:-1 tvg-id="demo.2" group-title="演示" catchup="3" catchup-source="http://playertest.longtailvideo.com/adaptive/bipbop/gear4/prog_index.m3u8?start={start}&end={end}",演示 · HLS 多码率
        http://playertest.longtailvideo.com/adaptive/bipbop/gear4/prog_index.m3u8
        #EXTINF:-1 tvg-id="demo.3" group-title="演示" tvg-logo="",演示 · 苹果示例
        http://devimages.apple.com/iphone/samples/bipbop/bipbopall.m3u8
        #EXTINF:-1 tvg-id="demo.4" group-title="演示" tvg-logo="",演示 · 4K 切片
        http://sample.vodobox.net/skate_phantom_flex_4k/skate_phantom_flex_4k.m3u8
    """.trimIndent(),
    isPreferred = false,
)

/// 演示节目单：给 4 条演示频道各铺 12 档 30 分钟节目，用来验证节目单/回看的遥控交互。
private fun demoEPG(channels: List<TVChannelInfo>): EPGData {
    val slot = 1_800_000L
    val base = System.currentTimeMillis() - System.currentTimeMillis() % slot
    val names = mutableMapOf<String, List<String>>()
    val programs = mutableListOf<EPGProgram>()
    channels.forEachIndexed { channelIndex, channel ->
        val key = channel.tvgID?.takeIf { it.isNotBlank() } ?: channel.id
        names[key] = listOf(channel.name)
        for (offset in -4 until 10) {
            val start = base + offset * slot
            programs += EPGProgram(
                id = "${channel.id}-$offset",
                channelID = key,
                title = "第 ${offset + 5} 档 · 30 分钟",
                desc = if (offset == 0) "演示节目单 · 正在播出" else "演示节目单 · 第 ${channelIndex + 1} 频道",
                startMs = start,
                endMs = start + slot,
            )
        }
    }
    return EPGData(programs, names)
}

/// 回看地址：三种模板都要认。
/// 1) 完整 URL（`http://…/x.m3u8?start={start}&end={end}`）——直接替换占位符；
/// 2) query-only（`?playseek={start}-{end}` / `&…`）——拼在直播地址后面，这是 `catchup="append"` 的写法；
/// 3) `{utc}` / `{lutc}` / `{timestamp}` ——秒级时间戳。
/// 与 Mac 的 `TVCatchupTemplate` 保持同一套占位符（含 `%7B…%7D` 与 `{(b)…}` 两种变体）。
internal fun buildCatchUpURL(template: String, streamURL: String, program: EPGProgram): String? {
    // 源没写 catchup-source 的台不启用回看模板。
    val effective = template.takeIf { it.isNotBlank() } ?: defaultCatchUpTemplate(streamURL) ?: return null
    val formatter = DateTimeFormatter.ofPattern("yyyyMMddHHmmss")
    val zone = ZoneId.systemDefault()
    val start = LocalDateTime.ofInstant(Instant.ofEpochMilli(program.startMs), zone).format(formatter)
    val end = LocalDateTime.ofInstant(Instant.ofEpochMilli(program.endMs), zone).format(formatter)
    val startSec = program.startMs / 1000
    val endSec = program.endMs / 1000
    val minutes = ((program.endMs - program.startMs).coerceAtLeast(0L) / 60_000L).toString()
    val filled = effective
        .replace("&amp;", "&")
        .replace("\${start}", start)
        .replace("\${end}", end)
        .replace("{start}", start)
        .replace("{end}", end)
        // Kodi / 凤凰那套模板写法：${(b)yyyyMMddHHmmss}-${(e)yyyyMMddHHmmss}
        .replace("\${(b)yyyyMMddHHmmss}", start)
        .replace("\${(e)yyyyMMddHHmmss}", end)
        .replace("\${(b)yyyyMMddHHmm}", start.substring(0, 12))
        .replace("\${(e)yyyyMMddHHmm}", end.substring(0, 12))
        .replace("{(b)yyyyMMddHHmmss}", start)
        .replace("{(e)yyyyMMddHHmmss}", end)
        .replace("{utc}", startSec.toString())
        .replace("{utcstart}", startSec.toString())
        .replace("{utcend}", endSec.toString())
        .replace("{lutc}", startSec.toString())
        .replace("{timestamp}", startSec.toString())
        .replace("{duration}", minutes)
        // 有的源把花括号转义成 %7B…%7D 写进 query 里。
        .replace("%7Bstart%7D", start)
        .replace("%7Bend%7D", end)
        .replace("%7Butc%7D", startSec.toString())
        .replace("%7Butcend%7D", endSec.toString())
    val result = when {
        filled.startsWith("?") || filled.startsWith("&") ->
            // 直播地址自带 query（`…?key=…`）时不能再拼一个 `?`。
            streamURL + (if (filled.startsWith("?") && streamURL.contains('?')) "&" + filled.drop(1) else filled)
        filled.contains("://") -> filled
        // 也有源把模板写成相对路径：补在直播地址后面还能试一把。
        streamURL.isNotBlank() -> streamURL + filled
        else -> null
    }
    // 中文台名的 query（`id=湖南卫视`）必须百分号编码，否则播放器拿到的是 HTML 错误页。
    return result?.let { ai.luma.android.core.M3UPlaylist.encodeNonAscii(it) }
}

/// 源里没写 `catchup-source` 时的兜底（回看补充）：按 APTV / 酷9 的 `catchup="append"` 写法
/// 在直播地址后面补 `?playseek=起-止`（已有 query 时改拼 `&`）。
///
/// 不能因为「源没声明」就直接判死：省级面板里确实有一批认 playseek，只是清单没写。
/// 也不能反过来说有兜底就等于能回看——`58.54 / 112.123 / 113.90` 这批面板会**原样返回直播滑窗清单**，
/// 所以点回看时仍要探测一次：只有回看响应是 VOD 形态（ENDLIST / 无 MEDIA-SEQUENCE）才切过去。
internal fun defaultCatchUpTemplate(streamURL: String): String? {
    // 只给「面板型」地址兜底：得带 query（`live.php?id=…`、`tsfile/live/…?key=…`）。
    // 纯路径的静态清单（`txmov2.a.kwimgs.com/.../xxx.m3u8` 这种点播视频）本身就有 ENDLIST，
    // 补上 playseek 会被探测判成「能回看」，实际播的是另一段视频。
    if (streamURL.isBlank() || !streamURL.contains('?')) return null
    return "?playseek=\${(b)yyyyMMddHHmmss}-\${(e)yyyyMMddHHmmss}"
}

/// 这个台的模板能不能拼出地址：面板据此决定显示「可回看」还是「已播」。
internal fun canCatchUp(template: String?, streamURL: String): Boolean {
    if (streamURL.isBlank()) return false
    return !template.isNullOrBlank() || defaultCatchUpTemplate(streamURL) != null
}

/// 数字键攒下来的一串数字 → 要切的那台（没有就是 null）。
private fun digitTarget(
    digits: String,
    indexByNumber: Map<Int, Int>,
    channels: List<TVChannelInfo>,
): String? {
    val index = digits.toIntOrNull()?.let { indexByNumber[it] } ?: return null
    return channels.getOrNull(index)?.id
}