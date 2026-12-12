package ai.luma.android.tv.search

import ai.luma.android.tv.data.TvSearchIndex
import ai.luma.android.tv.input.TvInputCandidate
import ai.luma.android.tv.input.TvInputDeck
import ai.luma.android.tv.input.TvInputKind
import ai.luma.android.tv.input.TvInputSpec
import ai.luma.android.tv.input.TvInputTier
import ai.luma.android.tv.input.TvPinyin
import ai.luma.android.tv.input.rememberTvInputAnchor
import ai.luma.android.tv.input.tvInputAnchor
import ai.luma.android.tv.theme.*
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/// 搜索结果里的一行。标题行不可选，光标会跳过它们。
private sealed interface SearchRow {
    data object Edit : SearchRow
    data class Header(val text: String) : SearchRow
    data class Channel(val channelId: String, val channelName: String, val detail: String) : SearchRow
    data class Program(val channelId: String, val programId: String, val title: String, val detail: String, val live: Boolean) : SearchRow
    data class Photo(val id: String, val name: String) : SearchRow
    data class Note(val title: String, val detail: String) : SearchRow
}

/// 全屏搜索：一份索引同时服务频道、节目单、主机图库；本地 / 影院给出明确的接入状态。
/// 输入走统一输入台：拼音首字母能直接查中文，长词还能扫码用手机打。
@Composable
fun TvGlobalSearchPage(
    onPickChannel: (String) -> Unit,
    onPickProgram: (String, ai.luma.android.core.EPGProgram) -> Unit,
    onOpenPhotos: () -> Unit,
    onClose: () -> Unit,
    /// 抽屉形态：不再占满整屏，内边距与标题都收一档。
    compact: Boolean = false,
    /// 已经在第一条再按「上」：收起抽屉，把焦点交回顶栏的「搜索」入口。
    onExitUp: () -> Unit = {},
) {
    val palette = LocalTvPalette.current
    val channels = TvSearchIndex.channels
    val epg = TvSearchIndex.epg
    val photos = TvSearchIndex.photos
    val now = System.currentTimeMillis()

    var query by remember { mutableStateOf("") }
    var keyboard by remember { mutableStateOf(false) }
    var cursor by remember { mutableIntStateOf(0) }
    val rootFocus = remember { FocusRequester() }
    val searchAnchor = rememberTvInputAnchor()
    val listState = rememberLazyListState()

    BackHandler(enabled = keyboard) { keyboard = false }

    val rows = remember(query, channels, epg, photos, now / 60_000) {
        buildRows(query, channels, epg, photos, now)
    }
    val selectable = rows.indices.filter { rows[it] !is SearchRow.Header }
    val currentRow = rows.getOrNull(cursor)

    LaunchedEffect(Unit) {
        // 和频道 / 筛选 / 源管理同一套焦点规则：等两帧再要焦点，避免面板还没测量就落空。
        androidx.compose.runtime.withFrameNanos { }
        cursor = 0
        runCatching { rootFocus.requestFocus() }
        androidx.compose.runtime.withFrameNanos { }
        runCatching { rootFocus.requestFocus() }
    }
    LaunchedEffect(cursor) {
        if (rows.isNotEmpty()) listState.animateScrollToItem(cursor.coerceIn(0, rows.lastIndex))
    }
    LaunchedEffect(keyboard) {
        if (!keyboard) runCatching { rootFocus.requestFocus() }
    }

    fun move(step: Int) {
        if (selectable.isEmpty()) return
        val at = selectable.indexOf(cursor).let { if (it < 0) 0 else it }
        cursor = selectable[(at + step).coerceIn(0, selectable.lastIndex)]
    }

    fun activate() {
        when (val row = rows.getOrNull(cursor)) {
            SearchRow.Edit -> keyboard = true
            is SearchRow.Channel -> onPickChannel(row.channelId)
            is SearchRow.Program -> {
                val program = epg?.programs?.firstOrNull { it.id == row.programId }
                if (program != null) onPickProgram(row.channelId, program)
            }

            is SearchRow.Photo -> onOpenPhotos()
            is SearchRow.Note, is SearchRow.Header, null -> Unit
        }
    }

    Box(Modifier.fillMaxSize().background(palette.bg)) {
        Column(
            Modifier
                .fillMaxSize()
                .focusRequester(rootFocus)
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    if (keyboard) {
                        return@onPreviewKeyEvent event.key == Key.Back && run {
                            keyboard = false
                            true
                        }
                    }
                    val native = event.key.nativeKeyCode
                    if (native in 7..16) {
                        query = (query + (native - 7).toString()).take(24)
                        cursor = 0
                        return@onPreviewKeyEvent true
                    }
                    when (event.key) {
                        Key.DirectionUp -> {
                            // 已经在第一条还按上：回顶栏「搜索」入口，不在这里空转。
                            if (selectable.indexOf(cursor) <= 0) onExitUp() else move(-1)
                            true
                        }

                        Key.DirectionDown -> {
                            move(1)
                            true
                        }

                        Key.DirectionCenter, Key.Enter -> {
                            activate()
                            true
                        }

                        Key.Back -> {
                            onClose()
                            true
                        }

                        Key.Menu -> {
                            keyboard = true
                            true
                        }

                        else -> false
                    }
                }
                .focusable()
                .padding(
                    horizontal = if (compact) 24.dp else 56.dp,
                    vertical = if (compact) 18.dp else 30.dp,
                ),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("搜索", fontSize = if (compact) 20.sp else 24.sp, fontWeight = FontWeight.Bold, color = palette.text)
                Spacer(Modifier.width(16.dp))
                Text(
                    if (compact) "数字键直输台号 · 返回关闭" else "频道与节目单实时过滤 · 图库按文件名 · 数字键直输台号 · 返回关闭",
                    fontSize = 10.sp,
                    color = palette.text3,
                )
            }
            Spacer(Modifier.height(16.dp))
            Row(
                Modifier
                    .fillMaxWidth()
                    .then(Modifier.tvInputAnchor(searchAnchor))
                    .clip(RoundedCornerShape(12.dp))
                    .background(palette.surface)
                    .border(1.dp, palette.line, RoundedCornerShape(12.dp))
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    if (query.isBlank()) "输入频道名、台号、节目名或照片名，例如 CCTV5 / 13 / 新闻" else query,
                    fontSize = 16.sp,
                    color = if (query.isBlank()) palette.text3 else palette.text,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (query.isNotBlank()) {
                    Text(
                        "清空",
                        fontSize = 10.sp,
                        color = palette.text2,
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .border(1.dp, palette.line, RoundedCornerShape(999.dp))
                            .clickable(
                                indication = null,
                                interactionSource = remember { MutableInteractionSource() },
                            ) {
                                query = ""
                                cursor = 0
                            }
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                    )
                }
            }
            Spacer(Modifier.height(14.dp))
            LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = listState) {
                items(rows.size) { index ->
                    val row = rows[index]
                    if (row is SearchRow.Header) {
                        Text(
                            row.text,
                            fontSize = 10.sp,
                            color = palette.text3,
                            modifier = Modifier.padding(top = 10.dp, bottom = 5.dp),
                        )
                    } else {
                        SearchResultRow(
                            palette = palette,
                            row = row,
                            focused = index == cursor,
                            onPick = {
                                cursor = index
                                activate()
                            },
                        )
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
            Text(
                when (currentRow) {
                    SearchRow.Edit -> "OK 打开输入台；拼音首字母也能搜，如 cctv / xw"
                    is SearchRow.Channel -> "OK 切到这个台"
                    is SearchRow.Program -> "OK 跳到这个台并回看 / 预约"
                    is SearchRow.Photo -> "OK 去主机图库打开"
                    is SearchRow.Note -> "接入对应源之后，这一项会返回真实结果"
                    else -> "↑↓ 选结果 · OK 确定 · 返回关闭"
                },
                fontSize = 9.sp,
                color = palette.text3,
            )
        }

        if (keyboard) {
            TvInputDeck(
                spec = TvInputSpec(
                    key = "search.global",
                    title = "搜索",
                    hint = "频道名 / 台号 / 节目名 / 照片名",
                    kind = TvInputKind.Search,
                    tier = TvInputTier.Medium,
                    maxLength = 24,
                    candidates = { typed ->
                        buildList {
                            channels.map { it.name }
                                .filter { TvPinyin.matches(it, typed) }
                                .distinct()
                                .take(4)
                                .forEach { add(TvInputCandidate("频道 · $it", it)) }
                            epg?.programs.orEmpty().map { it.title }
                                .filter { TvPinyin.matches(it, typed) }
                                .distinct()
                                .take(4)
                                .forEach { add(TvInputCandidate("节目 · $it", it)) }
                            photos.map { it.second }
                                .filter { TvPinyin.matches(it, typed) }
                                .distinct()
                                .take(4)
                                .forEach { add(TvInputCandidate("照片 · $it", it)) }
                        }.take(8)
                    },
                    hitCount = { typed ->
                        channels.count { TvPinyin.matches(it.name, typed) } +
                            epg?.programs.orEmpty().count { TvPinyin.matches(it.title, typed) } +
                            photos.count { TvPinyin.matches(it.second, typed) }
                    },
                ),
                initial = query,
                anchor = searchAnchor.bounds,
                onCancel = { keyboard = false },
                onConfirm = {
                    query = it.trim()
                    cursor = 0
                    keyboard = false
                },
            )
        }
    }
}

@Composable
private fun SearchResultRow(
    palette: TvPalette,
    row: SearchRow,
    focused: Boolean,
    onPick: () -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(vertical = 2.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(if (focused) palette.accentSoft else Color.Transparent)
            .border(
                if (focused) 2.dp else 0.dp,
                if (focused) palette.accent else Color.Transparent,
                RoundedCornerShape(10.dp),
            )
            .clickable(
                indication = null,
                interactionSource = remember { MutableInteractionSource() },
            ) { onPick() }
            .padding(horizontal = 12.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val title = when (row) {
            SearchRow.Edit -> "输入关键词"
            is SearchRow.Channel -> row.channelName
            is SearchRow.Program -> row.title
            is SearchRow.Photo -> row.name
            is SearchRow.Note -> row.title
            is SearchRow.Header -> ""
        }
        val detail = when (row) {
            SearchRow.Edit -> "OK 打开键盘；也可以直接用遥控器数字键输台号"
            is SearchRow.Channel -> row.detail
            is SearchRow.Program -> row.detail
            is SearchRow.Photo -> "主机图库"
            is SearchRow.Note -> row.detail
            is SearchRow.Header -> ""
        }
        Column(Modifier.weight(1f)) {
            Text(
                title,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (focused) palette.accent else palette.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(detail, fontSize = 9.sp, color = palette.text3, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Text(
            when (row) {
                SearchRow.Edit -> "⌨"
                is SearchRow.Channel -> "换台"
                is SearchRow.Program -> if (row.live) "正在播" else "回看 / 预约"
                is SearchRow.Photo -> "图库"
                else -> ""
            },
            fontSize = 9.sp,
            color = palette.text3,
        )
    }
}

/// 过滤规则：频道名 / tvg-id / 分组 / 台号；节目名跨全部频道（-6h ~ +24h）；照片名。
private fun buildRows(
    query: String,
    channels: List<ai.luma.android.core.TVChannelInfo>,
    epg: ai.luma.android.core.EPGData?,
    photos: List<Pair<String, String>>,
    now: Long,
): List<SearchRow> {
    val text = query.trim().lowercase()
    val rows = mutableListOf<SearchRow>()
    rows += SearchRow.Edit

    val channelHits = if (text.isBlank()) {
        channels.take(20).map { SearchRow.Channel(it.id, it.name, channelDetail(it, channels)) }
    } else {
        channels.mapIndexedNotNull { index, channel ->
            val number = (index + 1).toString()
            val haystack = "${channel.name} ${channel.tvgID.orEmpty()} ${channel.group}".lowercase()
            if (number.startsWith(text) || haystack.contains(text)) {
                SearchRow.Channel(channel.id, channel.name, channelDetail(channel, channels))
            } else {
                null
            }
        }.take(40)
    }
    rows += SearchRow.Header(if (text.isBlank()) "频道 · 全部" else "频道 · ${channelHits.size} 个")
    rows += channelHits

    if (text.isNotBlank() && epg != null) {
        val programHits = epg.programs
            .asSequence()
            .filter { it.endMs > now - 6 * 3_600_000L && it.startMs < now + 24 * 3_600_000L }
            .filter { it.title.lowercase().contains(text) }
            .sortedByDescending { it.startMs }
            .mapNotNull { program ->
                val name = epg.channelNames[program.channelID]?.firstOrNull() ?: return@mapNotNull null
                val channel = channels.firstOrNull { it.name == name } ?: return@mapNotNull null
                SearchRow.Program(
                    channelId = channel.id,
                    programId = program.id,
                    title = program.title,
                    detail = "${clockText(program.startMs)} - ${clockText(program.endMs)} · $name",
                    live = program.isLive(now),
                )
            }
            .distinctBy { it.programId }
            .take(24)
            .toList()
        if (programHits.isNotEmpty()) {
            rows += SearchRow.Header("节目 · ${programHits.size} 档")
            rows += programHits
        }
    }

    if (text.isNotBlank() && photos.isNotEmpty()) {
        val photoHits = photos
            .filter { it.second.lowercase().contains(text) }
            .take(16)
            .map { SearchRow.Photo(it.first, it.second) }
        if (photoHits.isNotEmpty()) {
            rows += SearchRow.Header("图库 · ${photoHits.size} 张")
            rows += photoHits
        }
    }

    rows += SearchRow.Header("其它模块")
    rows += SearchRow.Note("本地影院", "接入 NAS / SMB 后可按文件名搜；现在在本地影院里按文件夹浏览")
    rows += SearchRow.Note("在线影院", "片库接入后可按片名、演员搜；现在只有版式骨架")
    rows += SearchRow.Note("AI 助手", "接入后可以说「换到 CCTV5」「看昨天新闻联播」；先用搜索或右侧面板")
    return rows
}

private fun channelDetail(channel: ai.luma.android.core.TVChannelInfo, channels: List<ai.luma.android.core.TVChannelInfo>): String {
    val number = channels.indexOf(channel) + 1
    val lines = if (channel.alternateStreamURLs.isNotEmpty()) " · ${channel.alternateStreamURLs.size + 1} 线路" else ""
    return "${channel.group.ifBlank { "未分组" }} · 台号 ${number.toString().padStart(2, '0')}$lines"
}

private fun clockText(ms: Long): String =
    Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault())
        .format(DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA))