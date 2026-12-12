package ai.luma.android.tv.player

import ai.luma.android.tv.theme.LocalTvPalette
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage

internal const val EP_COLUMNS = 7
private const val EP_ROWS = 3

@Composable
internal fun VodEpisodesPanel(
    episodes: List<TvPlayerEpisode>,
    cursor: Int,
    current: Int,
    modifier: Modifier = Modifier,
) {
    val pageSize = EP_COLUMNS * EP_ROWS
    val pageCount = ((episodes.size + pageSize - 1) / pageSize).coerceAtLeast(1)
    val page = (cursor / pageSize).coerceIn(0, pageCount - 1)
    val start = page * pageSize
    val end = minOf(start + pageSize, episodes.size)

    VodPanelFrame(modifier.width(920.dp).padding(bottom = 30.dp)) {
        PanelHeader(
            title = "选集",
            meta = "共 ${episodes.size} 集 · 第 ${page + 1} / $pageCount 页",
            hint = "← → ↑ ↓ 选择 · OK 播放 · 返回 收起",
        )
        if (episodes.isEmpty()) {
            Text(
                "这个源没解析到集数，可以按「切源」换一个站点。",
                fontSize = 11.5.sp,
                color = Color(0x99FFFFFF),
            )
        } else {
            for (row in 0 until EP_ROWS) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (column in 0 until EP_COLUMNS) {
                        val index = start + row * EP_COLUMNS + column
                        if (index >= end) {
                            Spacer(Modifier.width(116.dp).height(44.dp))
                        } else {
                            EpisodeChip(
                                title = episodes[index].title,
                                focused = index == cursor,
                                playing = episodes[index].index == current,
                            )
                        }
                    }
                }
                Spacer(Modifier.height(10.dp))
            }
        }
    }
}

@Composable
internal fun VodInfoPanel(
    title: String,
    subtitle: String?,
    cover: String?,
    rating: Double?,
    remark: String,
    facts: List<Pair<String, String>>,
    synopsis: String,
    favorite: Boolean,
    action: Int,
    modifier: Modifier = Modifier,
) {
    VodPanelFrame(modifier.width(820.dp).padding(bottom = 30.dp)) {
        PanelHeader(
            title = "详情",
            meta = "这一部在这里的全部信息",
            hint = "← → 选择 · OK 确认 · 返回 收起",
        )
        Row {
            Box(
                Modifier
                    .shadow(18.dp, RoundedCornerShape(12.dp))
                    .width(148.dp)
                    .aspectRatio(2f / 3f)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Color(0xFF151A21))
                    .border(1.dp, Color(0x2EFFFFFF), RoundedCornerShape(12.dp)),
            ) {
                if (!cover.isNullOrBlank()) {
                    AsyncImage(
                        model = cover,
                        contentDescription = title,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                }
            }
            Spacer(Modifier.width(22.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    title,
                    fontSize = 22.sp,
                    fontWeight = FontWeight.Bold,
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                val meta = listOfNotNull(
                    rating?.let { "★ " + String.format(java.util.Locale.US, "%.1f", it) },
                    remark.takeIf { it.isNotBlank() },
                    subtitle?.takeIf { it.isNotBlank() },
                ).joinToString(" · ")
                if (meta.isNotBlank()) {
                    Text(meta, fontSize = 11.sp, color = Color(0xB3FFFFFF), modifier = Modifier.padding(top = 6.dp))
                }
                if (facts.isNotEmpty()) {
                    Spacer(Modifier.height(10.dp))
                    facts.take(6).chunked(2).forEach { rowFacts ->
                        Row(Modifier.padding(top = 5.dp)) {
                            rowFacts.forEach { fact ->
                                Text(
                                    "${fact.first} ${fact.second}",
                                    fontSize = 10.sp,
                                    color = Color(0xB3FFFFFF),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier
                                        .padding(end = 8.dp)
                                        .clip(RoundedCornerShape(6.dp))
                                        .background(Color(0x14FFFFFF))
                                        .border(1.dp, Color(0x12FFFFFF), RoundedCornerShape(6.dp))
                                        .padding(horizontal = 8.dp, vertical = 4.dp),
                                )
                            }
                        }
                    }
                }
                if (synopsis.isNotBlank()) {
                    Text(
                        synopsis,
                        fontSize = 10.5.sp,
                        lineHeight = 16.sp,
                        color = Color(0xA6FFFFFF),
                        maxLines = 6,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 10.dp),
                    )
                }
            }
        }
        Spacer(Modifier.height(18.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            InfoActionChip(if (favorite) "已收藏" else "收藏 / 想看", focused = action == 0, accent = favorite)
            InfoActionChip("从头播放", focused = action == 1, accent = false)
        }
    }
}

@Composable
internal fun VodSourcesPanel(
    /// 已经按「只看可用」筛过的线路；正在用的那条始终保留。
    sources: List<TvPlayerSource>,
    cursor: Int,
    /// 0 = 开关行，1 = 线路行。
    row: Int,
    /// 开关行里光标落在哪颗（0 只看可用 / 1 一键最优）。
    switchIndex: Int,
    onlyUsable: Boolean,
    /// 被折叠掉的线路数：开关上直接写出来，用户知道藏了几条。
    weakCount: Int,
    modifier: Modifier = Modifier,
) {
    val listState = rememberLazyListState()
    LaunchedEffect(cursor, row) {
        if (row == 1) runCatching { listState.animateScrollToItem(cursor.coerceAtLeast(0)) }
    }
    val bestName = sources.firstOrNull { it.best }?.name
    // 宽度跟着屏幕走：固定 940dp 在窄一点的电视上会顶到左右边缘，首尾两张卡被裁掉。
    VodPanelFrame(
        modifier.fillMaxWidth(0.9f).widthIn(max = 940.dp).padding(bottom = 24.dp),
        horizontalPadding = 20.dp,
        verticalPadding = 14.dp,
    ) {
        PanelHeader(
            title = "切换片源",
            meta = "同一部片在 ${sources.size} 个站点 · 换源接着播",
            hint = "↑ ↓ 换行 · ← → 选择 · OK 确认 · 返回 收起",
            compact = true,
            trailing = {
                SourceSwitchChip(
                    label = if (weakCount > 0) "只看可用 · 隐藏 $weakCount 条" else "只看可用",
                    on = onlyUsable,
                    focused = row == 0 && switchIndex == 0,
                )
                Spacer(Modifier.width(8.dp))
                SourceSwitchChip(
                    label = bestName?.let { "一键最优 · $it" } ?: "一键最优 · 暂无推荐",
                    on = null,
                    focused = row == 0 && switchIndex == 1,
                    enabled = bestName != null,
                )
            },
        )
        LazyRow(
            state = listState,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
            // 聚焦卡片会放大 4%：左右留一点内边距，第一张/最后一张才不会被视口裁掉。
            contentPadding = PaddingValues(horizontal = 8.dp),
        ) {
            itemsIndexed(sources) { index, source ->
                SourceTile(source, focused = row == 1 && index == cursor)
            }
        }
    }
}

/// 换源面板顶部的两颗开关：`on == null` 表示这不是开关而是动作（一键最优）。
@Composable
private fun SourceSwitchChip(
    label: String,
    on: Boolean?,
    focused: Boolean,
    enabled: Boolean = true,
) {
    val palette = LocalTvPalette.current
    val tint = if (enabled) Color.White else Color(0x4DFFFFFF)
    Row(
        Modifier
            .clip(RoundedCornerShape(9.dp))
            .background(
                when {
                    focused -> palette.accent.copy(alpha = 0.26f)
                    on == true -> palette.accent.copy(alpha = 0.16f)
                    else -> Color(0x0AFFFFFF)
                },
            )
            .border(
                width = if (focused) 1.5.dp else 1.dp,
                color = when {
                    focused -> palette.accent
                    on == true -> palette.accent.copy(alpha = 0.45f)
                    else -> Color(0x14FFFFFF)
                },
                shape = RoundedCornerShape(9.dp),
            )
            .padding(horizontal = 10.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(label, fontSize = 10.5.sp, color = tint, maxLines = 1)
        if (on != null) {
            Text(
                if (on) "开" else "关",
                fontSize = 9.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (on) palette.accent else Color(0x66FFFFFF),
            )
        }
    }
}

@Composable
internal fun VodAudioPanel(
    mode: TvSoundMode,
    cursor: Int,
    tweaks: TvSoundTweaks,
    modifier: Modifier = Modifier,
) {
    val palette = LocalTvPalette.current
    VodPanelFrame(modifier.width(980.dp).padding(bottom = 30.dp)) {
        PanelHeader(
            title = "音效",
            meta = "客厅摆位实时预览 · 换档立即生效",
            hint = "← → 选择 · OK 切换 · 返回 收起",
        )
        Row {
            // 左边是真实摆位图：选「转 5.1」六只音箱依次亮，选「对白增强」中置抬起来。
            // 光看文字不知道 5.1 是什么效果，这张图比任何说明都直观。
            Box(
                Modifier
                    .width(430.dp)
                    .height(236.dp)
                    .clip(RoundedCornerShape(14.dp))
                    .background(Color(0x0DFFFFFF))
                    .border(1.dp, Color(0x1AFFFFFF), RoundedCornerShape(14.dp)),
            ) {
                TvMatchSurroundStage(
                    palette = palette,
                    mode = mode,
                    tweaks = tweaks,
                    compact = true,
                    modifier = Modifier.fillMaxSize().padding(10.dp),
                )
                Text(
                    "客厅摆位 · 当前「${mode.label}」",
                    fontSize = 9.sp,
                    color = Color(0x80FFFFFF),
                    modifier = Modifier.align(Alignment.BottomStart).padding(10.dp),
                )
            }
            Spacer(Modifier.width(20.dp))
            Column(Modifier.weight(1f)) {
                Text("音效档位", fontSize = 10.sp, color = Color(0x66FFFFFF))
                TvSoundMode.entries.forEachIndexed { index, item ->
                    AudioModeCard(
                        label = item.label,
                        detail = item.detail,
                        chosen = item == mode,
                        focused = cursor == index,
                    )
                }
                Spacer(Modifier.height(14.dp))
                Text("听感增强", fontSize = 10.sp, color = Color(0x66FFFFFF))
                Spacer(Modifier.height(6.dp))
                val tweakRows = listOf(
                    listOf("人声增强" to tweaks.speech, "响度均衡" to tweaks.loudness),
                    listOf("低频增强" to tweaks.bass, "夜间模式" to tweaks.night),
                )
                tweakRows.forEachIndexed { row, items ->
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        items.forEachIndexed { column, (label, on) ->
                            val index = 3 + row * 2 + column
                            AudioTweakChip(
                                label = label,
                                on = on,
                                focused = cursor == index,
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                }
            }
        }
    }
}

@Composable
private fun AudioModeCard(label: String, detail: String, chosen: Boolean, focused: Boolean) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(top = 6.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(if (focused) Color(0x22FFFFFF) else Color(0x0AFFFFFF))
            .border(
                width = if (focused) 1.5.dp else 1.dp,
                color = if (focused) LocalTvPalette.current.accent else Color(0x14FFFFFF),
                shape = RoundedCornerShape(10.dp),
            )
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                label,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (focused) Color.White else Color(0xCCFFFFFF),
            )
            Text(detail, fontSize = 9.5.sp, color = Color(0x80FFFFFF), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (chosen) {
            Text(
                "当前",
                fontSize = 9.sp,
                color = LocalTvPalette.current.accentInk,
                modifier = Modifier
                    .background(LocalTvPalette.current.accent, RoundedCornerShape(999.dp))
                    .padding(horizontal = 8.dp, vertical = 2.dp),
            )
        } else if (focused) {
            Text("OK 切换", fontSize = 9.sp, color = Color(0x99FFFFFF))
        }
    }
}

@Composable
private fun AudioTweakChip(label: String, on: Boolean, focused: Boolean, modifier: Modifier = Modifier) {
    val palette = LocalTvPalette.current
    Row(
        modifier
            .clip(RoundedCornerShape(9.dp))
            .background(if (on) palette.accent.copy(alpha = 0.22f) else Color(0x0AFFFFFF))
            .border(
                width = if (focused) 1.5.dp else 1.dp,
                color = if (focused) palette.accent else if (on) palette.accent.copy(alpha = 0.45f) else Color(0x14FFFFFF),
                shape = RoundedCornerShape(9.dp),
            )
            .padding(horizontal = 10.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(label, fontSize = 11.sp, color = if (on) Color.White else Color(0xB3FFFFFF), modifier = Modifier.weight(1f))
        Text(
            if (on) "开" else "关",
            fontSize = 9.sp,
            color = if (on) palette.accent else Color(0x66FFFFFF),
        )
    }
}

@Composable
internal fun VodOverlay(
    controls: Boolean,
    panel: VodPanel?,
    title: String,
    subtitle: String?,
    playing: Boolean,
    position: Long,
    buffered: Long,
    duration: Long,
    osdZone: Int,
    osdIndex: Int,
    osdActions: List<OsdActionSpec>,
    previewAt: Long,
    previewDelta: Long,
    previewFrame: android.graphics.Bitmap?,
    vodEpisodes: List<TvPlayerEpisode>,
    episodeCursor: Int,
    vodEpisodeIndex: Int,
    vodCover: String?,
    vodRating: Double?,
    vodRemark: String,
    vodFacts: List<Pair<String, String>>,
    vodSynopsis: String,
    favoriteNow: Boolean,
    infoAction: Int,
    vodSources: List<TvPlayerSource>,
    sourceCursor: Int,
    sourceRow: Int,
    sourceSwitch: Int,
    sourceOnlyUsable: Boolean,
    weakSourceCount: Int,
    audioMode: TvSoundMode,
    audioCursor: Int,
    audioTweaks: TvSoundTweaks,
) {
    val palette = LocalTvPalette.current
    // 点播 OSD：进度条（聚焦即激活） + 组合按钮（选集 / 详情 / 切换片源 / 返回 + 次级开关）。
    AnimatedVisibility(
        visible = controls && panel == null,
        enter = fadeIn(),
        exit = fadeOut(),
    ) {
        Box(Modifier.fillMaxSize()) {
            Column(
                Modifier
                    .fillMaxWidth()
                    .background(Brush.verticalGradient(listOf(Color(0xE6000000), Color.Transparent)))
                    .padding(horizontal = 36.dp, vertical = 24.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        title,
                        fontSize = 22.sp,
                        fontWeight = FontWeight.Bold,
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (!playing) {
                        Text(
                            "已暂停",
                            fontSize = 10.sp,
                            color = palette.accent,
                            modifier = Modifier
                                .padding(start = 10.dp)
                                .background(Color(0x33FFFFFF), RoundedCornerShape(6.dp))
                                .padding(horizontal = 7.dp, vertical = 2.dp),
                        )
                    }
                }
                subtitle?.let {
                    Text(it, fontSize = 12.sp, color = Color(0xB3FFFFFF), modifier = Modifier.padding(top = 4.dp))
                }
            }

            Column(
                Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .background(Brush.verticalGradient(listOf(Color.Transparent, Color(0xF2000000))))
                    // 整条控制条压矮：上下各 12dp，行距收到 6dp，把画面让出来。
                    .padding(horizontal = 32.dp, vertical = 12.dp),
            ) {
                TvSeekBar(
                    accent = palette.accent,
                    position = position,
                    buffered = buffered,
                    duration = duration,
                    active = osdZone == 0,
                    previewAt = previewAt,
                    previewDelta = previewDelta,
                    preview = previewFrame,
                )
                Spacer(Modifier.height(6.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        timecode(position),
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = Color.White,
                    )
                    Text(" / ${timecode(duration)}", fontSize = 11.sp, color = Color(0x99FFFFFF))
                    Spacer(Modifier.width(16.dp))
                    osdActions.forEachIndexed { index, action ->
                        TvOsdActionChip(
                            label = action.label,
                            icon = action.icon,
                            focused = osdZone == 1 && osdIndex == index,
                        )
                    }
                    // 键位提示跟在按钮后面，不再单占一行；宽度不够时最多折两行。
                    Spacer(Modifier.width(14.dp))
                    Text(
                        if (osdZone == 0) {
                            // 点播专用提示：和直播那套（↑↓ 换台 / ← 频道 / → 信号源）完全不同，
                            // 按模块给键位，用户不用记两套。
                            "← → 快进快退（按住加速）· OK 暂停/继续 · ↓ 选集/详情/换源 · 音效键 · 返回退出"
                        } else {
                            "← → 选择 · OK 确认 · ↑ 回到进度条 · 返回 退出"
                        },
                        fontSize = 9.sp,
                        lineHeight = 12.sp,
                        color = Color(0x59FFFFFF),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                }
            }
        }
    }

    // —— 三个悬浮面板：选集 / 详情 / 切换片源 ——
    if (panel != null) {
        Box(Modifier.fillMaxSize().background(Color(0x66000000))) {
            when (panel) {
                VodPanel.Episodes -> VodEpisodesPanel(
                    episodes = vodEpisodes,
                    cursor = episodeCursor,
                    current = vodEpisodeIndex,
                    modifier = Modifier.align(Alignment.BottomCenter),
                )

                VodPanel.Info -> VodInfoPanel(
                    title = title,
                    subtitle = subtitle,
                    cover = vodCover,
                    rating = vodRating,
                    remark = vodRemark,
                    facts = vodFacts,
                    synopsis = vodSynopsis,
                    favorite = favoriteNow,
                    action = infoAction,
                    modifier = Modifier.align(Alignment.BottomCenter),
                )

                VodPanel.Sources -> VodSourcesPanel(
                    sources = vodSources,
                    cursor = sourceCursor,
                    row = sourceRow,
                    switchIndex = sourceSwitch,
                    onlyUsable = sourceOnlyUsable,
                    weakCount = weakSourceCount,
                    modifier = Modifier.align(Alignment.BottomCenter),
                )

                VodPanel.Audio -> VodAudioPanel(
                    mode = audioMode,
                    cursor = audioCursor,
                    tweaks = audioTweaks,
                    modifier = Modifier.align(Alignment.BottomCenter),
                )

                null -> Unit
            }
        }
    }
}