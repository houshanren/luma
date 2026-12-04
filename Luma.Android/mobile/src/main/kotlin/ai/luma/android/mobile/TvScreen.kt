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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.LiveTv
import androidx.compose.material.icons.outlined.Replay
import androidx.compose.material.icons.outlined.Schedule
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.EPGData
import ai.luma.android.core.EPGProgram
import ai.luma.android.core.HostTVPlaylist
import ai.luma.android.core.IPTVClient
import ai.luma.android.core.M3UPlaylist
import ai.luma.android.core.TVChannelInfo
import kotlinx.coroutines.launch
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

private enum class TVSegment(val label: String) { Live("直播"), Night("夜航"), CatchUp("回看") }

@Composable
fun TvScreen(app: LumaApp) {
    val tokens = Luma.tokens
    var segment by remember { mutableStateOf(TVSegment.Live) }
    var query by remember { mutableStateOf("") }
    var group by remember { mutableStateOf("全部") }
    var channels by remember { mutableStateOf<List<TVChannelInfo>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }
    var errors by remember { mutableStateOf<List<String>>(emptyList()) }
    var epg by remember { mutableStateOf<EPGData?>(null) }
    var catchUpChannel by remember { mutableStateOf<TVChannelInfo?>(null) }
    var managing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    val playlists = remember(app.sources, app.localSources) {
        app.televisionSources.filter { it.isEnabled }
    }
    val playlistsKey = playlists.joinToString("|") { "${it.id}:${it.urlString}" }

    LaunchedEffect(playlistsKey) {
        if (playlists.isEmpty()) {
            channels = emptyList()
            return@LaunchedEffect
        }
        loading = true
        errors = emptyList()
        val lists = mutableListOf<List<TVChannelInfo>>()
        playlists.forEach { playlist ->
            val list = runCatching { IPTVClient.channels(playlist) }
            val value = list.getOrNull()
            if (value.isNullOrEmpty()) {
                errors = errors + "${playlist.name}：没有读到频道"
            } else {
                lists += value
                channels = IPTVClient.merge(lists)
            }
        }
        loading = false
        scope.launch { epg = IPTVClient.epg(playlists) }
    }

    val groups = remember(channels) {
        listOf("全部") + IPTVClient.grouped(channels).map { it.first }
    }
    val filtered = remember(channels, group, query) {
        channels.filter { channel ->
            (group == "全部" || channel.group == group) &&
                (query.isBlank() || channel.name.contains(query, ignoreCase = true))
        }
    }

    BackHandler(enabled = catchUpChannel != null) { catchUpChannel = null }
    BackHandler(enabled = managing) { managing = false }

    if (managing) {
        Box(Modifier.fillMaxSize().background(tokens.bg)) {
            SourceManagePage(app, SourceKind.TV) { managing = false }
        }
        return
    }

    Box(Modifier.fillMaxSize().background(tokens.bg)) {
        Column(Modifier.fillMaxSize()) {
            TVHeader(
                count = channels.size,
                errors = errors,
                onRefresh = {
                    if (channels.isEmpty()) app.refreshSources(force = true)
                    else app.showToast("刷新中 · 重新读取直播源")
                },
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

            if (groups.size > 1) {
                LazyRow(
                    contentPadding = PaddingValues(horizontal = LumaSpace.page),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.padding(bottom = 6.dp),
                ) {
                    items(groups) { item ->
                        LumaChip(item, selected = item == group, onClick = { group = item })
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
                segment == TVSegment.Night -> NightList(app, filtered, epg)
                segment == TVSegment.CatchUp -> CatchUpList(app, filtered) { catchUpChannel = it }
                else -> ChannelList(app, filtered, epg)
            }
        }

        catchUpChannel?.let { channel ->
            CatchUpPage(app, channel, epg) { catchUpChannel = null }
        }
    }
}

@Composable
private fun TVHeader(count: Int, errors: List<String>, onRefresh: () -> Unit) {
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
        Box(
            Modifier
                .size(28.dp)
                .clip(CircleShape)
                .background(tokens.surface2)
                .clickable { onRefresh() },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Outlined.Schedule, "刷新", tint = tokens.text2, modifier = Modifier.size(15.dp))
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
private fun ChannelList(app: LumaApp, channels: List<TVChannelInfo>, epg: EPGData?) {
    val now = System.currentTimeMillis()
    LazyColumn(
        contentPadding = PaddingValues(start = LumaSpace.page, end = LumaSpace.page, bottom = 110.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(channels, key = { it.id }) { channel ->
            ChannelRow(app, channel, epg, now)
        }
    }
}

@Composable
private fun ChannelRow(app: LumaApp, channel: TVChannelInfo, epg: EPGData?, now: Long) {
    val tokens = Luma.tokens
    val programs = remember(channel.id, epg) {
        epg?.programsFor(channel.tvgID, channel.name, now).orEmpty()
    }
    val live = programs.firstOrNull { now in it.startMs until it.endMs }
    val lines = remember(channel.id) {
        listOf(PlayLine(channel.playlistName, "当前线路", channel.streamURL, channel.headers)) +
            channel.alternateStreamURLs.mapIndexed { index, url ->
                PlayLine(channel.playlistName, "线路 ${index + 2}", url, channel.headers)
            }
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
                        url = channel.streamURL,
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
            if (!channel.logoURL.isNullOrBlank()) {
                LumaImage(channel.logoURL, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
            } else {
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
            val detail = buildString {
                if (channel.subtitle.isNotEmpty()) append(channel.subtitle)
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
private fun NightList(app: LumaApp, channels: List<TVChannelInfo>, epg: EPGData?) {
    val tokens = Luma.tokens
    val now = System.currentTimeMillis()
    val withPrograms = channels.mapNotNull { channel ->
        val programs = epg?.programsFor(channel.tvgID, channel.name, now).orEmpty()
        val live = programs.firstOrNull { now in it.startMs until it.endMs } ?: return@mapNotNull null
        channel to live
    }
    if (withPrograms.isEmpty()) {
        PhoneEmptyState(
            icon = Icons.Outlined.Schedule,
            title = "今晚还没有节目单",
            message = "源的 XMLTV 还没读到；有节目单的源会自动排进夜航。",
        )
        return
    }
    LazyColumn(
        contentPadding = PaddingValues(start = LumaSpace.page, end = LumaSpace.page, bottom = 110.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        items(withPrograms.size) { index ->
            val (channel, program) = withPrograms[index]
            Column(
                Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(13.dp))
                    .background(tokens.surface)
                    .clickable {
                        app.play(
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
                    }
                    .padding(horizontal = 12.dp, vertical = 10.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(6.dp).clip(CircleShape).background(tokens.accent))
                    Spacer(Modifier.width(6.dp))
                    Text(channel.name, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = tokens.text)
                    Spacer(Modifier.weight(1f))
                    Text(
                        "${timeText(program.startMs)} - ${timeText(program.endMs)}",
                        fontSize = 10.5.sp,
                        color = tokens.text3,
                        fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                    )
                }
                Text(
                    program.title,
                    fontSize = 14.sp,
                    color = tokens.text,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(top = 4.dp, start = 12.dp),
                )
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
    }
}

/// 回看：按节目单列最近几天的节目，点一条按 catchup-source 模板拼地址。
@Composable
private fun CatchUpPage(app: LumaApp, channel: TVChannelInfo, epg: EPGData?, onClose: () -> Unit) {
    val tokens = Luma.tokens
    BackHandler { onClose() }
    val programs = remember(channel.id, epg) {
        epg?.programsFor(channel.tvgID, channel.name, System.currentTimeMillis()).orEmpty()
    }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("${channel.name} · 回看", onClose)
        if (programs.isEmpty()) {
            PhoneEmptyState(Icons.Outlined.Replay, "没有节目单", "这个频道暂时没有 XMLTV 排期。")
            return
        }
        LazyColumn(contentPadding = PaddingValues(bottom = 110.dp)) {
            items(programs, key = { it.id }) { program ->
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clickable {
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

private fun timeText(ms: Long): String =
    Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault())
        .format(DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA))