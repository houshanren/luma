package ai.luma.android.mobile

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.LiveTv
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.NotificationsActive
import androidx.compose.material.icons.outlined.Replay
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Schedule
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
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import ai.luma.android.core.EPGData
import ai.luma.android.core.EPGProgram
import ai.luma.android.core.HostTVPlaylist
import ai.luma.android.core.IPTVClient
import ai.luma.android.core.M3UPlaylist
import ai.luma.android.core.TVChannelHealth
import ai.luma.android.core.TVChannelCache
import ai.luma.android.core.TVChannelInfo
import ai.luma.android.core.TVChannelPrefetch
import ai.luma.android.core.TVCatchUpMemory
import ai.luma.android.core.TVGuideTaxonomy
import ai.luma.android.core.TVLineBlocklist
import ai.luma.android.core.TVLineMemory
import ai.luma.android.core.TVReminder
import ai.luma.android.core.Pinyin
import ai.luma.android.core.TVReminders
import ai.luma.android.core.TVStreamProbe
import ai.luma.android.core.TvGuideGroup
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

private enum class TVSegment(val label: String) { Live("直播"), Night("夜航"), CatchUp("回看") }

/// 分组方式：按清单原始分组 / 按节目类型 / 按地区 / 按省份。
private enum class GroupMode(val label: String) {
    List("按清单"),
    Type("按类型"),
    Region("按地区"),
    Province("按省份"),
}

/// 类型分组顺序：与节目单分类 `TvGuideGroup` 的类型组一一对应。
private val TYPE_ORDER: List<TvGuideGroup> = listOf(
    TvGuideGroup.News, TvGuideGroup.Sports, TvGuideGroup.Movie, TvGuideGroup.Kids,
    TvGuideGroup.Documentary, TvGuideGroup.Music, TvGuideGroup.Other,
)
private val TYPE_GROUPS: Set<TvGuideGroup> = TYPE_ORDER.toSet()

/// 地区分组顺序：央视 / 卫视 / 地方，再加港澳台与海外国家地区。
/// `TVGuideTaxonomy.order` 里地方台按省份拆开、没有 Local 一项，这里显式补在卫视后面。
private val REGION_ORDER: List<TvGuideGroup> = listOf(
    TvGuideGroup.CCTV, TvGuideGroup.Satellite, TvGuideGroup.Local,
    TvGuideGroup.HongKong, TvGuideGroup.Taiwan, TvGuideGroup.Japan, TvGuideGroup.Korea,
    TvGuideGroup.Singapore, TvGuideGroup.Thailand, TvGuideGroup.USA, TvGuideGroup.Europe,
    TvGuideGroup.International, TvGuideGroup.Other,
)
private val REGION_GROUPS: Set<TvGuideGroup> = REGION_ORDER.toSet()

/// 一条频道在当前分组方式下属于哪些分组（央视新闻台同时属于「央视」和「新闻」）。
/// 类型 / 地区一个都认不出时归到「其他」，与节目单分类的兜底一致。
private fun labelsOf(
    channel: TVChannelInfo,
    mode: GroupMode,
    groups: Set<TvGuideGroup>,
    province: String?,
): Set<String> = when (mode) {
    GroupMode.List -> setOf(channel.group)
    GroupMode.Type -> groups.filter { it in TYPE_GROUPS }.map { it.label }
        .ifEmpty { listOf(TvGuideGroup.Other.label) }.toSet()
    GroupMode.Region -> groups.filter { it in REGION_GROUPS }.map { it.label }
        .ifEmpty { listOf(TvGuideGroup.Other.label) }.toSet()
    GroupMode.Province -> listOfNotNull(province).toSet()
}

@Composable
fun TvScreen(app: LumaApp) {
    val tokens = Luma.tokens
    var segment by remember { mutableStateOf(TVSegment.Live) }
    var query by remember { mutableStateOf("") }
    // 筛选抽屉与筛选条件：来源（playlistID）、分组方式、当前分组、省份。
    var filterOpen by remember { mutableStateOf(false) }
    var sourceFilter by remember { mutableStateOf<String?>(null) }
    var groupMode by remember { mutableStateOf(GroupMode.Type) }
    var taxonomyGroup by remember { mutableStateOf<String?>(null) }
    var province by remember { mutableStateOf<String?>(null) }
    // 优选源：本机覆盖主机的并线排序；空 = 跟随主机。
    var preferredSource by remember { mutableStateOf(app.clientPrefs.preferredTVSource) }
    var probes by remember { mutableStateOf<Map<String, Int>>(emptyMap()) }
    var channels by remember { mutableStateOf<List<TVChannelInfo>>(emptyList()) }
    // 频道健康档案 / 线路记忆不是 Compose 状态，恢复频道后靠计数触发重绘。
    var healthTick by remember { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(false) }
    var errors by remember { mutableStateOf<List<String>>(emptyList()) }
    var epg by remember { mutableStateOf<EPGData?>(null) }
    var catchUpChannel by remember { mutableStateOf<TVChannelInfo?>(null) }
    var pendingProgramStart by remember { mutableStateOf<Long?>(null) }
    var managing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    // 开播提醒：本机预约，不用主机在线；核心存储不是 Compose 状态，靠计数触发重绘。
    val context = LocalContext.current
    // 频道健康 / 线路记忆 / 线路黑名单都落本机 SharedPreferences：进页面时绑一次上下文即可。
    remember(context) {
        TVChannelHealth.ready(context)
        TVLineMemory.ready(context)
        TVLineBlocklist.ready(context)
        // 回看能力档案：验证过一次就记住，点击不再干等。
        TVCatchUpMemory.ready(context)
    }
    var reminderTick by remember { mutableIntStateOf(0) }
    var remindersOpen by remember { mutableStateOf(false) }
    val permissionLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (!granted) app.showToast("通知权限没开 · 预约只在 App 内可见")
    }

    LaunchedEffect(Unit) {
        // 建通知渠道 + 载入磁盘里的预约（重启后仍在），并补排未来预约的闹钟。
        TVReminders.ensureChannel(context)
        reminderTick++
    }

    // 预约 / 取消：Android 13 起首次预约顺手申请通知权限，拒绝了也照常预约。
    fun toggleReminder(channel: TVChannelInfo, program: EPGProgram) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            permissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        val nowSet = TVReminders.toggle(context, channel, program)
        reminderTick++
        app.showToast(if (nowSet) "已预约 · 开播前 5 分钟提醒" else "已取消提醒")
    }

    val playlists = remember(app.sources, app.localSources) {
        app.televisionSources.filter { it.isEnabled }
    }
    val playlistsKey = playlists.joinToString("|") { "${it.id}:${it.urlString}" }

    LaunchedEffect(playlistsKey, preferredSource) {
        if (playlists.isEmpty()) {
            channels = emptyList()
            return@LaunchedEffect
        }
        val signature = TVChannelCache.signature(playlists)
        // 冷启动先把上次的整份频道表铺上：不用等清单下载，也不怕主机不在线。
        val cachedLists = withContext(Dispatchers.IO) {
            val map = linkedMapOf<String, List<TVChannelInfo>>()
            playlists.forEach { playlist ->
                TVChannelCache.load(context, playlist)?.let {
                    map[playlist.id.ifBlank { playlist.urlString }] = it
                }
            }
            map
        }
        if (channels.isEmpty() && cachedLists.isNotEmpty()) {
            channels = IPTVClient.merge(cachedLists.values.toList(), preferredSource.ifBlank { null })
        }
        loading = channels.isEmpty()
        errors = emptyList()
        playlists.forEach { playlist ->
            val key = playlist.id.ifBlank { playlist.urlString }
            val cached = cachedLists[key].orEmpty()
            val fetchedResult = runCatching { IPTVClient.channels(playlist) }
            val fetched = fetchedResult.getOrNull()
            if (fetched.isNullOrEmpty()) {
                if (cached.isEmpty()) {
                    // 失败原因要能说清楚：本地报错 > 主机 lastError > 兜底文案。
                    val reason = fetchedResult.exceptionOrNull()?.message?.takeIf { it.isNotBlank() }
                        ?: playlist.lastError?.takeIf { it.isNotBlank() }
                    errors = errors + when {
                        reason == null -> "${playlist.name}：没有读到频道"
                        // 主机 lastError 自带播放列表名，别再套一层。
                        reason.contains(playlist.name) -> reason
                        else -> "${playlist.name}：$reason"
                    }
                }
            } else {
                cachedLists[key] = fetched
                channels = IPTVClient.merge(cachedLists.values.toList(), preferredSource.ifBlank { null })
                withContext(Dispatchers.IO) { TVChannelCache.save(context, playlist, fetched) }
            }
        }
        loading = false
        if (channels.isNotEmpty()) {
            val merged = channels
            withContext(Dispatchers.IO) { TVChannelCache.saveMerged(context, signature, merged) }
        }
        scope.launch { epg = IPTVClient.epg(playlists, context) }
    }

    // 频道表就绪后预热前几个台：按列表长度只触发一次，和 TV 端同一套「先握一次手」。
    LaunchedEffect(channels.size) {
        if (channels.isNotEmpty()) TVChannelPrefetch.warm(channels.take(12))
    }

    // 01 来源：先按所选播放列表过滤，null 表示全部来源；再滤掉被频道健康隐藏的台。
    // 放在最前面过滤，后面的分组 / 测速 / 搜索都只看可见频道，逻辑不用改。
    val sourceChannels = remember(channels, sourceFilter, healthTick) {
        val scoped = if (sourceFilter == null) channels else channels.filter { it.playlistID == sourceFilter }
        scoped.filterNot { TVChannelHealth.isHidden(it.id) }
    }
    // 04 频道健康：被自动隐藏的台按当前频道表取名字，抽屉里逐个恢复。
    val hiddenChannels = remember(channels, healthTick) {
        val ids = TVChannelHealth.hiddenIDs()
        if (ids.isEmpty()) emptyList() else channels.filter { it.id in ids }
    }
    val hiddenCount = remember(healthTick) { TVChannelHealth.hiddenIDs().size }
    // 分类与省份按频道算一次，搜索 / 切分组时不再逐条重跑规则。
    val taxonomyGroups = remember(sourceChannels) {
        sourceChannels.associate { it.id to TVGuideTaxonomy.groupsOf(it) }
    }
    val provinceByChannel = remember(sourceChannels, taxonomyGroups) {
        sourceChannels.associate { channel ->
            val groups = taxonomyGroups[channel.id].orEmpty()
            channel.id to if (TvGuideGroup.Local in groups) TVGuideTaxonomy.provinceOf(channel) else null
        }
    }
    // 02 分组方式：每种模式的分组清单只列当前来源里真实出现的组。
    val listGroupOptions = remember(sourceChannels) {
        IPTVClient.grouped(sourceChannels).map { it.first }
    }
    val typeGroupOptions = remember(sourceChannels, taxonomyGroups) {
        val present = mutableSetOf<String>()
        sourceChannels.forEach { channel ->
            val labels = taxonomyGroups[channel.id].orEmpty()
                .filter { it in TYPE_GROUPS }.map { it.label }
            present += labels.ifEmpty { listOf(TvGuideGroup.Other.label) }
        }
        TYPE_ORDER.filter { it.label in present }.map { it.label }
    }
    val regionGroupOptions = remember(sourceChannels, taxonomyGroups) {
        val present = mutableSetOf<String>()
        sourceChannels.forEach { channel ->
            val labels = taxonomyGroups[channel.id].orEmpty()
                .filter { it in REGION_GROUPS }.map { it.label }
            present += labels.ifEmpty { listOf(TvGuideGroup.Other.label) }
        }
        REGION_ORDER.filter { it.label in present }.map { it.label }
    }
    val provinceOptions = remember(provinceByChannel) {
        val present = provinceByChannel.values.filterNotNull().toSet()
        TVGuideTaxonomy.provinceNames.filter { it in present }
    }
    val groupOptions = when (groupMode) {
        GroupMode.List -> listGroupOptions
        GroupMode.Type -> typeGroupOptions
        GroupMode.Region -> regionGroupOptions
        GroupMode.Province -> provinceOptions
    }
    // 当前选中的分组：省份模式看 province，其余模式看 taxonomyGroup；null 为「全部」。
    val selectedGroup = if (groupMode == GroupMode.Province) province else taxonomyGroup
    // 当前分组方式下每个频道的分组标签（可多归属），筛选与分组 chips 共用。
    val channelLabels = remember(sourceChannels, groupMode, taxonomyGroups, provinceByChannel) {
        sourceChannels.associate { channel ->
            channel.id to labelsOf(
                channel = channel,
                mode = groupMode,
                groups = taxonomyGroups[channel.id].orEmpty(),
                province = provinceByChannel[channel.id],
            )
        }
    }
    val filtered = remember(sourceChannels, channelLabels, selectedGroup, query) {
        sourceChannels.filter { channel ->
            val labels = channelLabels[channel.id].orEmpty()
            // 台名之外也认 tvg-id：源里写 CCTV5、台名却是「央视五套」时，
            // 搜索框提示的 CCTV5 才有用。
            val hit = query.isBlank() ||
                Pinyin.matches(channel.name, query) ||
                Pinyin.matches(channel.tvgID.orEmpty(), query)
            (selectedGroup == null || selectedGroup in labels) && hit
        }
    }

    // 频道测速：只测当前列表前 40 个台，6 个一批并发；失败不显示徽标。
    LaunchedEffect(filtered.size, segment) {
        if (segment != TVSegment.Live || filtered.isEmpty()) return@LaunchedEffect
        val targets = filtered.take(40)
        val result = linkedMapOf<String, Int>()
        withContext(Dispatchers.IO) {
            targets.chunked(6).forEach { batch ->
                coroutineScope {
                    batch.map { channel ->
                        async {
                            val map = runCatching {
                                TVStreamProbe.latencies(
                                    urls = listOf(channel.streamURL),
                                    headers = channel.headers,
                                    scope = this,
                                    timeoutMs = 3_000,
                                )
                            }.getOrDefault(emptyMap())
                            map[channel.streamURL]?.let { channel.id to it }
                        }
                    }.awaitAll().filterNotNull().forEach { (id, latency) ->
                        result[id] = latency
                    }
                }
            }
        }
        probes = result
    }

    // 通知深链：频道表就绪后落到对应频道与那一天的节目。
    LaunchedEffect(LumaIntents.pendingTvProgram, channels.size, epg) {
        val target = LumaIntents.pendingTvProgram ?: return@LaunchedEffect
        if (channels.isEmpty()) return@LaunchedEffect
        val channel = channels.firstOrNull { it.name == target.channelName }
        LumaIntents.pendingTvProgram = null
        if (channel == null) {
            app.showToast("没找到这个频道 · 源可能已移除")
            return@LaunchedEffect
        }
        segment = TVSegment.CatchUp
        catchUpChannel = channel
        pendingProgramStart = target.startMs.takeIf { it > 0 }
    }

    BackHandler(enabled = catchUpChannel != null) {
        catchUpChannel = null
        pendingProgramStart = null
    }
    BackHandler(enabled = managing) { managing = false }
    BackHandler(enabled = filterOpen) { filterOpen = false }
    BackHandler(enabled = remindersOpen) { remindersOpen = false }

    if (managing) {
        Box(Modifier.fillMaxSize().background(tokens.bg)) {
            SourceManagePage(app, SourceKind.TV) { managing = false }
        }
        return
    }

    Box(Modifier.fillMaxSize().background(tokens.bg)) {
        Column(Modifier.fillMaxSize()) {
            // 未读预约数：顶部铃铛红点。
            val reminderCount = remember(reminderTick) { TVReminders.count() }
            TVHeader(
                count = channels.size,
                errors = errors,
                // 任一筛选项生效时，右上角筛选键点亮。
                filterActive = sourceFilter != null || taxonomyGroup != null || province != null,
                reminderCount = reminderCount,
                onRefresh = {
                    if (channels.isEmpty()) app.refreshSources(force = true)
                    else app.showToast("刷新中 · 重新读取直播源")
                },
                onFilter = { filterOpen = true },
                onReminders = { remindersOpen = true },
                onSearch = { app.openGlobalSearch() },
            )

            if (playlists.isNotEmpty()) {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 8.dp),
                ) {
                    LumaSegmented(
                        items = TVSegment.entries,
                        label = { it.label },
                        selection = segment,
                        onSelect = { segment = it },
                        compact = true,
                        modifier = Modifier.weight(1f),
                    )
                }
            }

            if (segment != TVSegment.CatchUp) {
                TVSearchBar(query) { query = it }
            }

            // 分组 chips：文案随分组方式变化；当前模式没有分组时只留「全部」。
            if (playlists.isNotEmpty()) {
                LazyRow(
                    contentPadding = PaddingValues(horizontal = LumaSpace.page),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.padding(bottom = 6.dp),
                ) {
                    item {
                        LumaChip("全部", selected = selectedGroup == null, onClick = {
                            if (groupMode == GroupMode.Province) province = null else taxonomyGroup = null
                        })
                    }
                    items(groupOptions) { item ->
                        LumaChip(item, selected = selectedGroup == item, onClick = {
                            if (groupMode == GroupMode.Province) {
                                province = if (province == item) null else item
                            } else {
                                taxonomyGroup = if (taxonomyGroup == item) null else item
                            }
                        })
                    }
                }
            }

            when {
                playlists.isEmpty() -> PhoneEmptyState(
                    icon = Icons.Outlined.LiveTv,
                    title = "还没有直播源",
                    message = "在 Mac 的「电视」里接入 M3U 播放列表，主机在线时手机自动同步；也可以先在本机加一条。",
                    actionTitle = "添加播放列表",
                    onAction = { managing = true },
                )
                loading && channels.isEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    androidx.compose.material3.CircularProgressIndicator(
                        color = tokens.accent, strokeWidth = 2.dp, modifier = Modifier.size(24.dp),
                    )
                }
                filtered.isEmpty() -> PhoneEmptyState(
                    icon = Icons.Outlined.LiveTv,
                    title = "没有匹配的频道",
                    message = if (query.isNotBlank()) "换个关键词试试，例如 CCTV5。" else "这个分组下暂时没有频道。",
                )
                segment == TVSegment.Night -> NightList(
                    app = app,
                    channels = filtered,
                    epg = epg,
                    reminderTick = reminderTick,
                    onReminderTick = { reminderTick += 1 },
                ) { channel, program ->
                    toggleReminder(channel, program)
                }
                segment == TVSegment.CatchUp -> CatchUpList(app, filtered) { catchUpChannel = it }
                else -> ChannelList(app, filtered, epg, probes)
            }
        }

        catchUpChannel?.let { channel ->
            CatchUpPage(
                app = app,
                channel = channel,
                epg = epg,
                reminderTick = reminderTick,
                initialStartMs = pendingProgramStart,
                onClose = {
                    catchUpChannel = null
                    pendingProgramStart = null
                },
            ) { ch, program ->
                toggleReminder(ch, program)
            }
        }

        // 电视提醒页：页内整页切换（不用 Dialog / ModalBottomSheet）。
        if (remindersOpen) {
            TVRemindersPage(
                onClose = { remindersOpen = false },
                onChanged = { reminderTick++ },
            )
        }

        // 左侧筛选抽屉：点遮罩 / 返回键 / 完成都会关闭；任何改动即时生效。
        TVFilterDrawer(
            visible = filterOpen,
            playlists = playlists,
            sourceFilter = sourceFilter,
            onSourceSelect = {
                if (it != sourceFilter) {
                    sourceFilter = it
                    // 换源后原来的分组 / 省份可能不存在了，回到「全部」。
                    taxonomyGroup = null
                    province = null
                }
            },
            groupMode = groupMode,
            onGroupModeSelect = {
                if (it != groupMode) {
                    groupMode = it
                    taxonomyGroup = null
                    province = null
                }
            },
            preferredSource = preferredSource,
            onPreferredSelect = { id ->
                preferredSource = id
                app.clientPrefs.preferredTVSource = id
                app.showToast(if (id.isBlank()) "优选源 · 跟随主机" else "优选源 · 已切换")
            },
            listGroups = listGroupOptions,
            typeGroups = typeGroupOptions,
            regionGroups = regionGroupOptions,
            provinces = provinceOptions,
            taxonomyGroup = taxonomyGroup,
            onTaxonomyGroupSelect = { taxonomyGroup = it },
            province = province,
            onProvinceSelect = { province = it },
            hiddenChannels = hiddenChannels,
            hiddenCount = hiddenCount,
            onRestoreChannel = { id ->
                TVChannelHealth.restore(id)
                healthTick++
            },
            onRestoreAll = {
                TVChannelHealth.restoreAll()
                healthTick++
            },
            onClose = { filterOpen = false },
        )
    }
}

@Composable
private fun TVHeader(
    count: Int,
    errors: List<String>,
    filterActive: Boolean,
    reminderCount: Int,
    onRefresh: () -> Unit,
    onFilter: () -> Unit,
    onReminders: () -> Unit,
    onSearch: () -> Unit,
) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page)
            .padding(top = 8.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("全部", fontSize = 17.sp, fontWeight = FontWeight.Bold, color = tokens.text)
        Spacer(Modifier.width(8.dp))
        Text(
            if (errors.isEmpty()) "优选 · 央视 / 卫视 / 地方台 精选高清（$count）"
            else "${errors.first()} · 点击重试",
            fontSize = 11.sp,
            color = if (errors.isEmpty()) tokens.text3 else tokens.danger,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        // 全局搜索：频道 / 影院 / 图库一次搜完，入口放在顶栏。
        Box(
            Modifier
                .size(28.dp)
                .clip(CircleShape)
                .background(tokens.surface2)
                .clickable { onSearch() },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Filled.Search, "全局搜索", tint = tokens.text2, modifier = Modifier.size(15.dp))
        }
        Spacer(Modifier.width(8.dp))
        // 提醒入口：有未读预约时点亮，右上角一颗红点。
        Box(
            Modifier
                .size(28.dp)
                .clip(CircleShape)
                .background(if (reminderCount > 0) tokens.accentSoft else tokens.surface2)
                .clickable { onReminders() },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                if (reminderCount > 0) Icons.Outlined.NotificationsActive else Icons.Outlined.Notifications,
                "电视提醒",
                tint = if (reminderCount > 0) tokens.accent else tokens.text2,
                modifier = Modifier.size(15.dp),
            )
            if (reminderCount > 0) {
                Box(
                    Modifier
                        .align(Alignment.TopEnd)
                        .padding(top = 4.dp, end = 4.dp)
                        .size(5.dp)
                        .clip(CircleShape)
                        .background(tokens.danger),
                )
            }
        }
        Spacer(Modifier.width(8.dp))
        Box(
            Modifier
                .size(28.dp)
                .clip(CircleShape)
                .background(tokens.surface2)
                .clickable { onRefresh() },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Outlined.Refresh, "刷新", tint = tokens.text2, modifier = Modifier.size(15.dp))
        }
        Spacer(Modifier.width(8.dp))
        // 筛选按钮：有筛选条件时用暮金 + 浅金底点亮。
        Box(
            Modifier
                .size(28.dp)
                .clip(CircleShape)
                .background(if (filterActive) tokens.accentSoft else tokens.surface2)
                .clickable { onFilter() },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Outlined.Tune,
                "筛选",
                tint = if (filterActive) tokens.accent else tokens.text2,
                modifier = Modifier.size(15.dp),
            )
        }
    }
}

@Composable
private fun TVSearchBar(query: String, onChange: (String) -> Unit) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page)
            .padding(bottom = 8.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(tokens.surface2)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Filled.Search, null, tint = tokens.text3, modifier = Modifier.size(15.dp))
        Spacer(Modifier.width(6.dp))
        Box(Modifier.weight(1f)) {
            if (query.isEmpty()) {
                Text("搜频道，例如：CCTV5", fontSize = 12.5.sp, color = tokens.text4)
            }
            BasicTextField(
                value = query,
                onValueChange = onChange,
                singleLine = true,
                textStyle = TextStyle(fontSize = 12.5.sp, color = tokens.text),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (query.isNotEmpty()) {
            Icon(Icons.Outlined.Close, "清空", tint = tokens.text3,
                modifier = Modifier.size(15.dp).clickable { onChange("") })
        }
    }
}

@Composable
private fun ChannelList(
    app: LumaApp,
    channels: List<TVChannelInfo>,
    epg: EPGData?,
    probes: Map<String, Int> = emptyMap(),
) {
    val now = System.currentTimeMillis()
    LazyColumn(
        contentPadding = PaddingValues(start = LumaSpace.page, end = LumaSpace.page, bottom = 110.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(channels, key = { it.id }) { channel ->
            ChannelRow(app, channel, epg, now, probes[channel.id])
        }
    }
}

@Composable
private fun ChannelRow(
    app: LumaApp,
    channel: TVChannelInfo,
    epg: EPGData?,
    now: Long,
    latencyMs: Int? = null,
) {
    val tokens = Luma.tokens
    val programs = remember(channel.id, epg) {
        epg?.programsFor(channel.tvgID, channel.name, now).orEmpty()
    }
    val live = programs.firstOrNull { now in it.startMs until it.endMs }
    // 线路记忆：上次这条台成功用过的那条线（且仍在当前线路里）优先起播，否则回主线路。
    val lineURLs = remember(channel.id) { listOf(channel.streamURL) + channel.alternateStreamURLs }
    val defaultURL = TVLineMemory.best(channel.id, lineURLs)
        ?.takeIf { it != channel.streamURL }
        ?: channel.streamURL
    val lines = remember(channel.id, defaultURL) {
        val all = listOf(PlayLine(channel.playlistName, "当前线路", channel.streamURL, channel.headers)) +
            channel.alternateStreamURLs.mapIndexed { index, url ->
                PlayLine(channel.playlistName, "线路 ${index + 2}", url, channel.headers)
            }
        val remembered = all.firstOrNull { it.url == defaultURL }
        // 记忆线路不在首位时提到最前：播放器默认按列表第一条起播。
        if (remembered == null || all.first().url == defaultURL) all
        else listOf(remembered) + all.filter { it !== remembered }
    }
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(13.dp))
            .background(tokens.surface)
            .clickable {
                app.play(
                    PlayRequest(
                        title = channel.name,
                        subtitle = listOfNotNull(channel.group.takeIf { it.isNotBlank() }, channel.subtitle)
                            .joinToString(" · "),
                        url = defaultURL,
                        headers = channel.headers,
                        guide = programs,
                        channelName = channel.name,
                        channelSubtitle = channel.group,
                        lines = lines,
                        progressKey = "tv:${channel.id}",
                        kind = "tv",
                        sourceName = channel.playlistName,
                        coverURL = channel.logoURL.orEmpty(),
                    ),
                )
            }
            .padding(horizontal = 10.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(46.dp)
                .clip(RoundedCornerShape(9.dp))
                .background(Color(0xFF101114)),
            contentAlignment = Alignment.Center,
        ) {
            // 台标走本地仓库：一张只下一次，换源 / 断网仍能显示；没有台标时铺名字字牌。
            TVLogo(
                name = channel.name,
                url = channel.logoURL,
                modifier = Modifier.fillMaxSize(),
                contentScale = ContentScale.Fit,
            )
            if (channel.logoURL.isNullOrBlank()) {
                Text(
                    channel.name.take(2),
                    fontSize = 12.sp,
                    fontWeight = FontWeight.Bold,
                    color = Color.White,
                )
            }
        }
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                channel.name,
                fontSize = 14.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = tokens.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            // 副标题：画质 · N 线路 · 回看 N 天，再补「正在播」；一行放不下时截断。
            val detail = buildString {
                channel.qualityLabel?.takeIf { it.isNotEmpty() }?.let { append(it) }
                if (channel.lineCount > 1) {
                    if (isNotEmpty()) append(" · ")
                    append("${channel.lineCount} 线路")
                }
                if (!channel.catchUpSource.isNullOrEmpty()) {
                    if (isNotEmpty()) append(" · ")
                    append("回看 ${channel.catchUpDays ?: 3} 天")
                }
                if (live != null) {
                    if (isNotEmpty()) append(" · ")
                    append("正在播 ${live.title}")
                }
            }
            Text(
                detail.ifEmpty { channel.playlistName },
                fontSize = 10.5.sp,
                color = tokens.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 3.dp),
            )
        }
        // 测速徽标：<400ms 绿、<1200ms 黄、其余橙。
        latencyMs?.let { latency ->
            val tint = when {
                latency < 400 -> tokens.ok
                latency < 1200 -> tokens.warn
                else -> MobileBrand.ember
            }
            Text(
                "${latency}ms",
                fontSize = 9.sp,
                fontWeight = FontWeight.SemiBold,
                color = tint,
                fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                modifier = Modifier
                    .padding(end = 6.dp)
                    .clip(CircleShape)
                    .background(tokens.surface2)
                    .padding(horizontal = 6.dp, vertical = 2.dp),
            )
        }
        Box(
            Modifier
                .size(30.dp)
                .clip(CircleShape)
                .background(tokens.accent.copy(alpha = 0.14f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Filled.PlayArrow, "播放", tint = tokens.accent, modifier = Modifier.size(17.dp))
        }
    }
}

@Composable
private fun NightList(
    app: LumaApp,
    channels: List<TVChannelInfo>,
    epg: EPGData?,
    reminderTick: Int,
    onReminderTick: () -> Unit,
    onToggleReminder: (TVChannelInfo, EPGProgram) -> Unit,
) {
    val tokens = Luma.tokens
    val now = System.currentTimeMillis()
    val zone = ZoneId.systemDefault()
    val today = LocalDate.now()
    val startMs = today.atTime(18, 0).atZone(zone).toInstant().toEpochMilli()
    val endMs = startMs + 8L * 3_600_000

    // 今晚 18:00 起 8 小时：每台最多取 6 条，先取前 60 个台，和 iPhone 的夜航同口径。
    val tonight = remember(channels, epg) {
        channels.take(60).flatMap { channel ->
            epg?.programsFor(channel.tvgID, channel.name, now).orEmpty()
                .filter { it.startMs in startMs until endMs }
                .take(6)
                .map { channel to it }
        }.sortedBy { it.second.startMs }
    }
    if (tonight.isEmpty()) {
        PhoneEmptyState(
            icon = Icons.Outlined.Schedule,
            title = "今晚还没有节目单",
            message = "源的 XMLTV 还没读到；有节目单的源会自动排进夜航。",
        )
        return
    }

    var selectedHour by remember { mutableStateOf<Int?>(null) }
    val hours = (18..23).toList()
    val hourCounts = hours.map { hour ->
        tonight.count {
            Instant.ofEpochMilli(it.second.startMs).atZone(zone).hour == hour
        }
    }
    val peak = hourCounts.maxOrNull()?.coerceAtLeast(1) ?: 1
    val shown = remember(tonight, selectedHour) {
        if (selectedHour == null) tonight
        else tonight.filter {
            Instant.ofEpochMilli(it.second.startMs).atZone(zone).hour == selectedHour
        }
    }
    val grouped = remember(shown) {
        shown.groupBy {
            Instant.ofEpochMilli(it.second.startMs).atZone(zone).hour
        }.toSortedMap()
    }
    val sportsEvents = remember(tonight) {
        tonight.filter { (_, program) -> sportKeywordOf(program.title) != null }.take(8)
    }
    val context = LocalContext.current

    LazyColumn(
        contentPadding = PaddingValues(start = LumaSpace.page, end = LumaSpace.page, bottom = 110.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        item {
            Column(Modifier.padding(bottom = 4.dp)) {
                Text(
                    "夜航 · 今晚 18:00 起",
                    fontSize = 9.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = tokens.text3,
                )
                Text(
                    "今晚看什么",
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold,
                    color = tokens.text,
                    modifier = Modifier.padding(top = 2.dp),
                )
            }
        }
        item {
            // 时段热度：18–23 点，每根柱可点，再点一次取消筛选。
            Row(
                Modifier.fillMaxWidth().padding(vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.Bottom,
            ) {
                hours.forEachIndexed { index, hour ->
                    val count = hourCounts[index]
                    val active = selectedHour == hour
                    Column(
                        Modifier
                            .weight(1f)
                            .clickable { selectedHour = if (active) null else hour },
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Text(
                            "$count",
                            fontSize = 9.sp,
                            color = if (active) tokens.accent else tokens.text4,
                        )
                        Spacer(Modifier.height(3.dp))
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .height((8 + count.toFloat() / peak * 26).dp)
                                .clip(RoundedCornerShape(5.dp))
                                .background(
                                    if (active) {
                                        Brush.verticalGradient(listOf(MobileBrand.gold, MobileBrand.amber))
                                    } else {
                                        Brush.verticalGradient(listOf(tokens.surface3, tokens.surface3))
                                    },
                                ),
                        )
                        Spacer(Modifier.height(4.dp))
                        Text("$hour:00", fontSize = 9.sp, color = if (active) tokens.text2 else tokens.text4)
                    }
                }
            }
        }
        if (sportsEvents.isNotEmpty()) {
            item {
                Column(Modifier.padding(top = 6.dp)) {
                    Text(
                        "最近赛事",
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = tokens.text,
                        modifier = Modifier.padding(bottom = 6.dp),
                    )
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items(sportsEvents.size) { index ->
                            val (channel, program) = sportsEvents[index]
                            val keyword = sportKeywordOf(program.title)
                            val followed = keyword != null && keyword in TVReminders.sports()
                            val scheduled = remember(reminderTick, program.id) {
                                TVReminders.isSet(channel.id, program.id)
                            }
                            Column(
                                Modifier
                                    .width(176.dp)
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(tokens.surface)
                                    .padding(11.dp),
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Text(
                                        timeText(program.startMs),
                                        fontSize = 15.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = if (now in program.startMs until program.endMs) {
                                            tokens.danger
                                        } else {
                                            tokens.text
                                        },
                                        fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                                    )
                                    Spacer(Modifier.weight(1f))
                                    ReminderBell(active = scheduled) {
                                        onToggleReminder(channel, program)
                                    }
                                }
                                Text(
                                    program.title,
                                    fontSize = 12.5.sp,
                                    color = tokens.text,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.padding(top = 3.dp),
                                )
                                Text(
                                    channel.name,
                                    fontSize = 9.5.sp,
                                    color = tokens.text4,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.padding(top = 2.dp),
                                )
                                if (keyword != null) {
                                    Text(
                                        if (followed) "★ 已关注 $keyword" else "☆ 关注 $keyword",
                                        fontSize = 10.sp,
                                        color = if (followed) tokens.accent else tokens.text3,
                                        modifier = Modifier
                                            .padding(top = 6.dp)
                                            .clip(CircleShape)
                                            .background(if (followed) tokens.accentSoft else tokens.surface2)
                                            .clickable {
                                                val nowFollowing = TVReminders.toggleSportFollow(context, keyword)
                                                if (nowFollowing) {
                                                    // 关注后把今晚同词节目一起排上提醒。
                                                    sportsEvents.forEach { (ch, prog) ->
                                                        if (prog.title.contains(keyword, ignoreCase = true) &&
                                                            prog.startMs > System.currentTimeMillis() &&
                                                            !TVReminders.isSet(ch.id, prog.id)
                                                        ) {
                                                            TVReminders.toggle(context, ch, prog)
                                                        }
                                                    }
                                                }
                                                onReminderTick()
                                                app.showToast(if (nowFollowing) "已关注 · $keyword" else "已取消关注 · $keyword")
                                            }
                                            .padding(horizontal = 8.dp, vertical = 3.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
        grouped.forEach { (hour, entries) ->
            item(key = "hour-$hour") {
                Row(
                    Modifier.fillMaxWidth().padding(top = 6.dp, bottom = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        "%02d:00".format(hour),
                        fontSize = 11.sp,
                        fontWeight = FontWeight.Bold,
                        color = tokens.text2,
                        fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                    )
                    Spacer(Modifier.width(8.dp))
                    Text("${entries.size} 场", fontSize = 9.5.sp, color = tokens.text4)
                }
            }
            items(entries.size, key = { "${entries[it].first.id}-${entries[it].second.id}" }) { index ->
                val (channel, program) = entries[index]
                val live = now in program.startMs until program.endMs
                val ended = program.endMs <= now
                val scheduled = remember(reminderTick, program.id) {
                    TVReminders.isSet(channel.id, program.id)
                }
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(13.dp))
                        .background(tokens.surface)
                        .clickable {
                            when {
                                live -> app.play(
                                    PlayRequest(
                                        title = channel.name,
                                        subtitle = program.title,
                                        url = channel.streamURL,
                                        headers = channel.headers,
                                        guide = epg?.programsFor(channel.tvgID, channel.name, now).orEmpty(),
                                        channelName = channel.name,
                                        channelSubtitle = channel.group,
                                        progressKey = "tv:${channel.id}",
                                    ),
                                )
                                ended -> app.showToast("这场节目已经结束")
                                else -> app.showToast("还没开播 · 点铃铛预约提醒")
                            }
                        }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.width(46.dp)) {
                        Text(
                            timeText(program.startMs),
                            fontSize = 12.sp,
                            fontWeight = if (live) FontWeight.SemiBold else FontWeight.Normal,
                            color = if (live) tokens.danger else tokens.text2,
                            fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                        )
                        Text(
                            channel.name,
                            fontSize = 9.sp,
                            color = tokens.text4,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Spacer(Modifier.width(10.dp))
                    Column(Modifier.weight(1f)) {
                        Text(
                            program.title,
                            fontSize = 13.5.sp,
                            color = tokens.text,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        val second = buildString {
                            if (program.endMs > program.startMs) {
                                append("${timeText(program.startMs)}–${timeText(program.endMs)}")
                            }
                            if (live) {
                                if (isNotEmpty()) append(" · ")
                                append("正在播")
                            }
                        }
                        Text(
                            second,
                            fontSize = 10.sp,
                            color = if (live) tokens.danger else tokens.text4,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.padding(top = 2.dp),
                        )
                    }
                    if (live) {
                        Text(
                            "直播中",
                            fontSize = 8.5.sp,
                            color = tokens.danger,
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(tokens.danger.copy(alpha = 0.10f))
                                .padding(horizontal = 6.dp, vertical = 2.dp),
                        )
                        Spacer(Modifier.width(4.dp))
                    }
                    ReminderBell(active = scheduled, dimmed = ended) {
                        if (ended) app.showToast("节目已结束") else onToggleReminder(channel, program)
                    }
                }
            }
        }
    }
}

@Composable
private fun CatchUpList(app: LumaApp, channels: List<TVChannelInfo>, onOpen: (TVChannelInfo) -> Unit) {
    val tokens = Luma.tokens
    val available = channels.filter { !it.catchUpSource.isNullOrBlank() }
    if (available.isEmpty()) {
        PhoneEmptyState(
            icon = Icons.Outlined.Replay,
            title = "这些源没有回看",
            message = "M3U 里声明了 catchup-source 的频道才会出现在这里。",
        )
        return
    }
    LazyColumn(
        contentPadding = PaddingValues(start = LumaSpace.page, end = LumaSpace.page, bottom = 110.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(available, key = { it.id }) { channel ->
            Row(
                Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(13.dp))
                    .background(tokens.surface)
                    .clickable { onOpen(channel) }
                    .padding(horizontal = 12.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Outlined.Replay, null, tint = tokens.accent, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(channel.name, fontSize = 14.sp, color = tokens.text)
                    Text("可回看 ${channel.catchUpDays ?: 3} 天", fontSize = 10.5.sp, color = tokens.text3,
                        modifier = Modifier.padding(top = 2.dp))
                }
                Text("›", fontSize = 16.sp, color = tokens.text4)
            }
        }
        item {
            Text(
                "央视官方回看需要节目单里的官方 pid，当前源没有下发；这里只列 M3U 声明了 catchup-source 的频道。",
                fontSize = 10.sp,
                color = tokens.text4,
                modifier = Modifier.padding(horizontal = 4.dp, vertical = 14.dp),
            )
        }
    }
}

/// 回看：按节目单列最近几天的节目，点一条按 catchup-source 模板拼地址。
@Composable
private fun CatchUpPage(
    app: LumaApp,
    channel: TVChannelInfo,
    epg: EPGData?,
    reminderTick: Int,
    initialStartMs: Long? = null,
    onClose: () -> Unit,
    onToggleReminder: (TVChannelInfo, EPGProgram) -> Unit,
) {
    val tokens = Luma.tokens
    BackHandler { onClose() }
    val now = System.currentTimeMillis()
    val programs = remember(channel.id, epg) {
        epg?.programsFor(channel.tvgID, channel.name, System.currentTimeMillis()).orEmpty()
    }
    val days = remember(programs) {
        programs.map {
            Instant.ofEpochMilli(it.startMs).atZone(ZoneId.systemDefault()).toLocalDate()
        }.distinct().sorted()
    }
    var selectedDay by remember(channel.id, programs, initialStartMs) {
        val target = initialStartMs?.let {
            Instant.ofEpochMilli(it).atZone(ZoneId.systemDefault()).toLocalDate()
        }
        mutableStateOf(
            target?.takeIf { it in days }
                ?: days.firstOrNull { it == LocalDate.now() }
                ?: days.firstOrNull()
                ?: LocalDate.now(),
        )
    }
    val dayPrograms = remember(programs, selectedDay) {
        programs.filter {
            Instant.ofEpochMilli(it.startMs).atZone(ZoneId.systemDefault()).toLocalDate() == selectedDay
        }
    }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("${channel.name} · 回看", onClose)
        if (programs.isEmpty()) {
            PhoneEmptyState(Icons.Outlined.Replay, "没有节目单", "这个频道暂时没有 XMLTV 排期。")
            return
        }
        // 时光尺：有排期的那几天横向铺开，选中的一天金色下划线。
        LazyRow(
            contentPadding = PaddingValues(horizontal = LumaSpace.page),
            horizontalArrangement = Arrangement.spacedBy(18.dp),
            modifier = Modifier.padding(bottom = 8.dp),
        ) {
            items(days) { day ->
                val active = day == selectedDay
                Column(
                    Modifier.clickable { selectedDay = day },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text(
                        if (day == LocalDate.now()) "今天" else day.format(DateTimeFormatter.ofPattern("E", Locale.CHINA)),
                        fontSize = 9.5.sp,
                        color = if (active) tokens.text2 else tokens.text4,
                    )
                    Spacer(Modifier.height(2.dp))
                    Text(
                        day.format(DateTimeFormatter.ofPattern("M/d", Locale.CHINA)),
                        fontSize = 15.sp,
                        fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (active) tokens.text else tokens.text3,
                        fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                    )
                    Spacer(Modifier.height(3.dp))
                    Box(
                        Modifier
                            .width(if (active) 14.dp else 0.dp)
                            .height(2.5.dp)
                            .clip(CircleShape)
                            .background(if (active) tokens.accent else Color.Transparent),
                    )
                }
            }
        }
        if (dayPrograms.isEmpty()) {
            PhoneEmptyState(
                icon = Icons.Outlined.Replay,
                title = "这天没有节目",
                message = "换个日期看看，或回直播等节目单更新。",
            )
            return
        }
        LazyColumn(contentPadding = PaddingValues(bottom = 110.dp)) {
            items(dayPrograms, key = { it.id }) { program ->
                // 只有未来的节目能预约；已经结束的铃铛置灰，点了只提示。
                val ended = program.endMs <= now
                val scheduled = remember(reminderTick, program.id) {
                    TVReminders.isSet(channel.id, program.id)
                }
                Row(
                    Modifier
                        .fillMaxWidth()
                        .background(
                            if (initialStartMs != null && program.startMs == initialStartMs) {
                                tokens.accentSoft
                            } else {
                                Color.Transparent
                            },
                        )
                        .clickable {
                            // 这条台已经验证过不支持回看：直接说明原因，别让用户再等一次。
                            if (TVCatchUpMemory.state(channel.id) == false) {
                                app.showToast("这个源不支持回看 · 换台或等源更新")
                                return@clickable
                            }
                            val url = buildCatchUpURL(channel.catchUpSource.orEmpty(), program)
                            if (url == null) {
                                app.showToast("回看地址模板不可用")
                            } else {
                                app.play(
                                    PlayRequest(
                                        title = channel.name,
                                        subtitle = program.title,
                                        url = url,
                                        headers = channel.headers,
                                        guide = programs,
                                        channelName = channel.name,
                                        channelSubtitle = "回看",
                                        progressKey = "tv:${channel.id}:${program.id}",
                                        lines = listOf(PlayLine(channel.playlistName, "回看", url, channel.headers)) +
                                            channel.alternateStreamURLs.mapIndexed { i, alt ->
                                                PlayLine(channel.playlistName, "线路 ${i + 2}", alt, channel.headers)
                                            },
                                    ),
                                )
                            }
                        }
                        .padding(horizontal = LumaSpace.page, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        timeText(program.startMs),
                        fontSize = 11.sp,
                        color = tokens.text3,
                        fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                    )
                    Spacer(Modifier.width(12.dp))
                    Text(
                        program.title,
                        fontSize = 13.5.sp,
                        color = tokens.text,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    // 铃铛：未来节目可预约；已结束的置灰并提示。
                    ReminderBell(
                        active = scheduled,
                        dimmed = ended,
                    ) {
                        if (ended) app.showToast("节目已结束") else onToggleReminder(channel, program)
                    }
                    Spacer(Modifier.width(8.dp))
                    Icon(Icons.Filled.PlayArrow, null, tint = tokens.accent, modifier = Modifier.size(16.dp))
                }
                Hairline(Modifier.padding(start = LumaSpace.page))
            }
        }
    }
}

/// 回看地址：把 `${start}` / `${end}` 换成 yyyyMMddHHmmss；
/// `?playseek=` 这类模板直接拼在直播地址之后。
private fun buildCatchUpURL(template: String, program: EPGProgram): String? {
    if (template.isBlank()) return null
    val formatter = DateTimeFormatter.ofPattern("yyyyMMddHHmmss")
    val zone = ZoneId.systemDefault()
    val start = LocalDateTime.ofInstant(Instant.ofEpochMilli(program.startMs), zone).format(formatter)
    val end = LocalDateTime.ofInstant(Instant.ofEpochMilli(program.endMs), zone).format(formatter)
    return template
        .replace("\${start}", start)
        .replace("\${end}", end)
        .replace("{start}", start)
        .replace("{end}", end)
}

/// 赛事关键词：标题命中任一即算赛事，用于「最近赛事」与关注。
private val sportKeywords = listOf(
    "世界杯", "欧洲杯", "欧冠", "英超", "西甲", "意甲", "德甲", "中超",
    "NBA", "CBA", "网球", "斯诺克", "大奖赛", "决赛", "半决赛", "联赛", "对阵", "vs",
)

private fun sportKeywordOf(title: String): String? =
    sportKeywords.firstOrNull { title.contains(it, ignoreCase = true) }

private fun timeText(ms: Long): String =
    Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault())
        .format(DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA))

/// 行内铃铛：已预约时变成实心提醒图标并点亮；dimmed 用于已结束的节目。
@Composable
private fun ReminderBell(active: Boolean, dimmed: Boolean = false, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Box(
        Modifier
            .size(30.dp)
            .clip(CircleShape)
            .background(if (active) tokens.accentSoft else Color.Transparent)
            .clickable { onClick() },
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            if (active) Icons.Outlined.NotificationsActive else Icons.Outlined.Notifications,
            if (active) "取消提醒" else "预约提醒",
            tint = when {
                dimmed -> tokens.text4
                active -> tokens.accent
                else -> tokens.text3
            },
            modifier = Modifier.size(16.dp),
        )
    }
}

/// 电视提醒页：页内整页切换（不用 Dialog / ModalBottomSheet）。
/// 列表是本机预约，取消后立即消失；底部说明提醒由手机自己发出。
@Composable
private fun TVRemindersPage(onClose: () -> Unit, onChanged: () -> Unit) {
    val tokens = Luma.tokens
    val context = LocalContext.current
    var tick by remember { mutableIntStateOf(0) }
    BackHandler { onClose() }
    val reminders = remember(tick) { TVReminders.upcoming() }
    Column(
        Modifier
            .fillMaxSize()
            .background(tokens.bg)
            // 整页吃掉点击，避免穿透到下面 TVHeader 的铃铛 / 筛选键。
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = {},
            ),
    ) {
        PageHeader("电视提醒", onClose)
        Text(
            "到点本地通知 · 不用主机在线",
            fontSize = 11.sp,
            color = tokens.text3,
            modifier = Modifier
                .padding(horizontal = LumaSpace.page)
                .padding(bottom = 10.dp),
        )
        if (reminders.isEmpty()) {
            PhoneEmptyState(
                icon = Icons.Outlined.Notifications,
                title = "还没有预约的节目",
                message = "在夜航或回看里点铃铛，开播前 5 分钟提醒。",
            )
        } else {
            LazyColumn(Modifier.weight(1f)) {
                items(reminders, key = { it.id }) { reminder: TVReminder ->
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(horizontal = LumaSpace.page, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(Modifier.weight(1f)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(
                                    timeText(reminder.startMs),
                                    fontSize = 11.sp,
                                    color = tokens.accent,
                                    fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                                )
                                Spacer(Modifier.width(8.dp))
                                Text(
                                    reminder.channelName,
                                    fontSize = 11.sp,
                                    color = tokens.text3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Text(
                                reminder.title,
                                fontSize = 13.5.sp,
                                color = tokens.text,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.padding(top = 3.dp),
                            )
                        }
                        Text(
                            "取消",
                            fontSize = 11.5.sp,
                            color = tokens.danger,
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .clickable {
                                    TVReminders.remove(context, reminder.id)
                                    tick++
                                    onChanged()
                                }
                                .padding(horizontal = 8.dp, vertical = 6.dp),
                        )
                    }
                    Hairline(Modifier.padding(start = LumaSpace.page))
                }
            }
        }
        Text(
            "提醒由本机发出，主机不在线也会响；关掉通知权限后预约只在 App 内可见。",
            fontSize = 10.sp,
            color = tokens.text4,
            modifier = Modifier
                .padding(horizontal = LumaSpace.page)
                .padding(top = 10.dp, bottom = 96.dp),
        )
    }
}

/// 电视筛选抽屉：全屏半透明遮罩 + 左侧滑入面板（不用 Dialog / ModalBottomSheet）。
/// 面板最宽 320dp，右侧两角 20dp 圆角；任何筛选改动都直接写回 TvScreen 的状态，列表即时刷新。
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun TVFilterDrawer(
    visible: Boolean,
    playlists: List<HostTVPlaylist>,
    sourceFilter: String?,
    onSourceSelect: (String?) -> Unit,
    groupMode: GroupMode,
    onGroupModeSelect: (GroupMode) -> Unit,
    preferredSource: String,
    onPreferredSelect: (String) -> Unit,
    listGroups: List<String>,
    typeGroups: List<String>,
    regionGroups: List<String>,
    provinces: List<String>,
    taxonomyGroup: String?,
    onTaxonomyGroupSelect: (String?) -> Unit,
    province: String?,
    onProvinceSelect: (String?) -> Unit,
    /// 04 频道健康：被自动隐藏的频道（按当前频道表取名字）与恢复回调。
    hiddenChannels: List<TVChannelInfo>,
    hiddenCount: Int,
    onRestoreChannel: (String) -> Unit,
    onRestoreAll: () -> Unit,
    onClose: () -> Unit,
) {
    val tokens = Luma.tokens
    Box(Modifier.fillMaxSize()) {
        // 遮罩：点空白处关闭，同时拦住下层频道列表的点击。
        AnimatedVisibility(
            visible = visible,
            enter = fadeIn(tween(160)),
            exit = fadeOut(tween(160)),
        ) {
            Box(
                Modifier
                    .fillMaxSize()
                    .background(Color.Black.copy(alpha = 0.42f))
                    .clickable { onClose() },
            )
        }
        // 面板：从左往右滑入 / 滑出，动画时长控制在 150–260ms。
        AnimatedVisibility(
            visible = visible,
            enter = slideInHorizontally(tween(220)) { -it },
            exit = slideOutHorizontally(tween(180)) { -it },
            modifier = Modifier.align(Alignment.CenterStart),
        ) {
            BoxWithConstraints(Modifier.fillMaxHeight()) {
                // 屏幕窄时给右侧留 40dp，避免面板贴满整屏。
                val panelWidth = minOf(320.dp, maxWidth - 40.dp)
                val shape = RoundedCornerShape(topEnd = 20.dp, bottomEnd = 20.dp)
                Column(
                    Modifier
                        .width(panelWidth)
                        .fillMaxHeight()
                        .shadow(
                            elevation = 16.dp,
                            shape = shape,
                            ambientColor = Color.Black.copy(alpha = 0.30f),
                            spotColor = Color.Black.copy(alpha = 0.30f),
                        )
                        .clip(shape)
                        .background(tokens.bg)
                        // 面板空白处吃掉点击，避免穿透到遮罩把抽屉误关掉。
                        .clickable(
                            interactionSource = remember { MutableInteractionSource() },
                            indication = null,
                            onClick = {},
                        ),
                ) {
                    // 标题 + 关闭
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 18.dp)
                            .padding(top = 14.dp, bottom = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text("筛选", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                            Text(
                                "换源、挑分组",
                                fontSize = 10.sp,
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
                            Icon(Icons.Outlined.Close, "关闭", tint = tokens.text3, modifier = Modifier.size(15.dp))
                        }
                    }

                    // 滚动内容：01 来源 → 02 分组方式 + 分组列表 → 03 聚合方式说明 → 04 频道健康。
                    Column(
                        Modifier
                            .weight(1f)
                            .fillMaxWidth()
                            .verticalScroll(rememberScrollState())
                            .padding(horizontal = 18.dp)
                            .padding(bottom = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(18.dp),
                    ) {
                        FilterSection("01", "来源") {
                            FlowRow(
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                verticalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                // 「全部」不清空通道，只是不再按源过滤。
                                FilterPill("全部", selected = sourceFilter == null) { onSourceSelect(null) }
                                playlists.forEach { playlist ->
                                    FilterPill(
                                        text = playlist.name.ifBlank { "未命名源" },
                                        selected = sourceFilter == playlist.id,
                                    ) { onSourceSelect(playlist.id) }
                                }
                            }
                        }

                        FilterSection("02", "分组方式") {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                // 4 个分组方式胶囊。
                                FlowRow(
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    GroupMode.entries.forEach { mode ->
                                        FilterPill(mode.label, selected = groupMode == mode) {
                                            onGroupModeSelect(mode)
                                        }
                                    }
                                }
                                // 分组列表随模式切换：只列当前来源里真实存在的组。
                                val options = when (groupMode) {
                                    GroupMode.List -> listGroups
                                    GroupMode.Type -> typeGroups
                                    GroupMode.Region -> regionGroups
                                    GroupMode.Province -> provinces
                                }
                                val current = if (groupMode == GroupMode.Province) province else taxonomyGroup
                                FlowRow(
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    FilterPill("全部", selected = current == null) {
                                        if (groupMode == GroupMode.Province) onProvinceSelect(null)
                                        else onTaxonomyGroupSelect(null)
                                    }
                                    options.forEach { option ->
                                        FilterPill(option, selected = current == option) {
                                            if (groupMode == GroupMode.Province) {
                                                onProvinceSelect(if (province == option) null else option)
                                            } else {
                                                onTaxonomyGroupSelect(
                                                    if (taxonomyGroup == option) null else option,
                                                )
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        FilterSection("03", "聚合方式") {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(
                                    "同名频道自动合并线路，优先保留画质最高的一条；优选源只决定台名、分组与排序。",
                                    fontSize = 10.sp,
                                    color = tokens.text4,
                                )
                                FlowRow(
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    FilterPill("跟随主机", selected = preferredSource.isBlank()) {
                                        onPreferredSelect("")
                                    }
                                    playlists.forEach { playlist ->
                                        FilterPill(
                                            text = playlist.name.ifBlank { "未命名源" },
                                            selected = preferredSource == playlist.id,
                                        ) { onPreferredSelect(playlist.id) }
                                    }
                                }
                            }
                        }

                        // 04 频道健康：连续 3 次起播失败自动隐藏的台，逐个恢复或一键全部恢复。
                        FilterSection("04", "频道健康") {
                            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                Text(
                                    "已隐藏 $hiddenCount 个频道",
                                    fontSize = 10.sp,
                                    color = tokens.text4,
                                )
                                // 最多列前 20 个，避免把抽屉撑得太长；其余用「全部恢复」。
                                hiddenChannels.take(20).forEach { channel ->
                                    Row(
                                        Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(8.dp))
                                            .background(tokens.surface2)
                                            .padding(horizontal = 10.dp, vertical = 7.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text(
                                            channel.name,
                                            fontSize = 11.5.sp,
                                            color = tokens.text2,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f),
                                        )
                                        Spacer(Modifier.width(8.dp))
                                        Text(
                                            "恢复",
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            color = tokens.accent,
                                            modifier = Modifier
                                                .clip(RoundedCornerShape(6.dp))
                                                .clickable { onRestoreChannel(channel.id) }
                                                .padding(horizontal = 6.dp, vertical = 2.dp),
                                        )
                                    }
                                }
                                if (hiddenCount > 0) {
                                    Box(
                                        Modifier
                                            .fillMaxWidth()
                                            .height(34.dp)
                                            .clip(RoundedCornerShape(10.dp))
                                            .background(tokens.surface2)
                                            .clickable { onRestoreAll() },
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Text(
                                            "全部恢复",
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            color = tokens.text2,
                                        )
                                    }
                                }
                            }
                        }
                    }

                    // 底部完成：底部留出悬浮标签栏的高度，按钮不会被底栏压住。
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 18.dp)
                            .padding(top = 8.dp, bottom = 96.dp),
                    ) {
                        Box(
                            Modifier
                                .fillMaxWidth()
                                .height(44.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(tokens.accent)
                                .clickable { onClose() },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("完成", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                        }
                    }
                }
            }
        }
    }
}

/// 抽屉里带序号的小节标题：01 / 02 / 03。
@Composable
private fun FilterSection(index: String, title: String, content: @Composable () -> Unit) {
    val tokens = Luma.tokens
    Column(verticalArrangement = Arrangement.spacedBy(9.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                index,
                fontSize = 9.sp,
                fontWeight = FontWeight.Bold,
                color = tokens.accent,
                modifier = Modifier
                    .clip(CircleShape)
                    .background(tokens.accentSoft)
                    .padding(horizontal = 5.dp, vertical = 2.dp),
            )
            Spacer(Modifier.width(6.dp))
            Text(title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = tokens.text)
        }
        content()
    }
}

/// 筛选胶囊：选中时反色（深色主题亮底黑字，浅色主题黑底白字）。
@Composable
private fun FilterPill(text: String, selected: Boolean, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Text(
        text,
        fontSize = 11.5.sp,
        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
        color = if (selected) tokens.bg else tokens.text2,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .background(if (selected) tokens.text else tokens.surface2)
            .clickable { onClick() }
            .padding(horizontal = 10.dp, vertical = 6.dp),
    )
}