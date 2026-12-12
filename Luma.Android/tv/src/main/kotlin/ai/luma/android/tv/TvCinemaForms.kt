package ai.luma.android.tv

import ai.luma.android.tv.cinema.CinemaBlock
import ai.luma.android.tv.cinema.CinemaCard
import ai.luma.android.tv.cinema.CinemaDay
import ai.luma.android.tv.cinema.CinemaLayout
import ai.luma.android.tv.settings.meClickable
import ai.luma.android.tv.theme.LocalTvPalette
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale

// MARK: 16:9 宽卡（院线看板 / 综艺本期 / 资讯视频）

@Composable
internal fun WideCard(
    card: CinemaCard,
    selected: Boolean,
    onClick: () -> Unit,
    width: Int = 300,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val scale by animateFloatAsState(if (selected) 1.05f else 1f, label = "wideScale")
    val shape = RoundedCornerShape(12.dp)
    Column(
        Modifier
            .width(width.dp)
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .meClickable(onClick),
    ) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(16f / 9f)
                .clip(shape)
                .background(palette.surface2)
                .border(if (selected) 2.dp else 1.dp, if (selected) palette.accent else palette.line, shape),
        ) {
            if (card.cover.isNotBlank()) {
                AsyncImage(
                    model = posterRequest(context, card.cover, 520, 300),
                    contentDescription = card.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            Box(
                Modifier.fillMaxSize().background(
                    Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.76f))),
                ),
            )
            // 期数 / 集数角标：综艺靠它一眼看出「第几期」。
            val tag = card.remark.takeIf { it.isNotBlank() && it.length <= 14 }
            if (tag != null) {
                Text(
                    tag,
                    fontSize = 9.sp,
                    color = palette.bg,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier
                        .align(Alignment.TopStart)
                        .padding(8.dp)
                        .background(palette.accent, RoundedCornerShape(4.dp))
                        .padding(horizontal = 5.dp, vertical = 1.dp),
                )
            }
            Column(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(10.dp)) {
                Text(
                    card.title,
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    listOfNotNull(
                        card.shownRating?.let {
                            val star = String.format(Locale.US, "%.1f", it)
                            if (card.shownRatingSource.isNotBlank()) "${card.shownRatingSource} $star" else star
                        },
                        card.metaLine.takeIf { it.isNotBlank() },
                    ).joinToString(" · "),
                    fontSize = 9.sp,
                    color = Color.White.copy(alpha = 0.78f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

// MARK: 9:16 竖卡（短剧）

@Composable
internal fun VerticalCard(
    card: CinemaCard,
    selected: Boolean,
    onClick: () -> Unit,
    width: Int = 112,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val scale by animateFloatAsState(if (selected) 1.06f else 1f, label = "verticalScale")
    val shape = RoundedCornerShape(12.dp)
    Column(
        Modifier
            .width(width.dp)
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .meClickable(onClick),
    ) {
        Box(
            Modifier
                .fillMaxWidth()
                .aspectRatio(9f / 16f)
                .clip(shape)
                .background(palette.surface2)
                .border(if (selected) 2.dp else 1.dp, if (selected) palette.accent else palette.line, shape),
        ) {
            if (card.cover.isNotBlank()) {
                AsyncImage(
                    model = posterRequest(context, card.cover, 300, 534),
                    contentDescription = card.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            Box(
                Modifier.fillMaxSize().background(
                    Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.8f))),
                ),
            )
            val episodes = card.episodeCount
            if (episodes != null && episodes > 1) {
                Text(
                    "全 $episodes 集",
                    fontSize = 9.sp,
                    color = palette.bg,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .padding(6.dp)
                        .background(palette.accent, RoundedCornerShape(4.dp))
                        .padding(horizontal = 4.dp, vertical = 1.dp),
                )
            }
            Column(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(8.dp)) {
                Text(
                    card.title,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.White,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    card.remark,
                    fontSize = 8.sp,
                    color = Color.White.copy(alpha = 0.72f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

// MARK: 海报墙（电影佳片墙 / 综艺切片墙 / 少儿大卡）

/// 海报墙不用 LazyRow：它本身就是一段多行格子，直接按 `columns` 切行摆。
/// 张数控制在 16 以内，一屏能看全，不需要滚动。
@Composable
internal fun GridBlock(
    block: CinemaBlock.Grid,
    selectedCol: Int,
    watched: Map<String, Float>,
    onOpen: (CinemaCard) -> Unit,
    onSeeAll: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val rows = block.cards.chunked(block.columns)
    Column {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.Bottom) {
            Text(
                block.title,
                fontSize = if (block.big) 17.sp else 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
            )
            if (block.subtitle.isNotBlank()) {
                Text("  ${block.subtitle}", fontSize = 10.sp, color = palette.text3)
            }
            Spacer(Modifier.weight(1f))
            // 「共 15 部 · 3 小时前」：让用户知道这块有多大、有多新，不用猜。
            Text(
                CinemaLayout.metaText(block),
                fontSize = 9.sp,
                color = palette.text3,
            )
        }
        Spacer(Modifier.height(8.dp))
        Column(
            Modifier.fillMaxWidth().padding(horizontal = 12.dp),
            verticalArrangement = Arrangement.spacedBy(if (block.big) 14.dp else 10.dp),
        ) {
            rows.forEachIndexed { rowIndex, rowCards ->
                Row(horizontalArrangement = Arrangement.spacedBy(if (block.big) 14.dp else 10.dp)) {
                    for (column in 0 until block.columns) {
                        val index = rowIndex * block.columns + column
                        val card = rowCards.getOrNull(column)
                        Box(Modifier.weight(1f)) {
                            if (card != null) {
                                PosterCard(
                                    card,
                                    selected = index == selectedCol,
                                    watchedPercent = watched[card.key],
                                    expandOnSelect = !block.big,
                                    onClick = { onOpen(card) },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            } else {
                                Spacer(Modifier.fillMaxWidth().aspectRatio(2f / 3f))
                            }
                        }
                    }
                }
            }
            if (block.seeAll) {
                val index = block.cards.size
                Row(Modifier.fillMaxWidth()) {
                    Box(
                        Modifier
                            .width(140.dp)
                            .height(52.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(if (index == selectedCol) palette.accentSoft else Color.Transparent)
                            .border(
                                if (index == selectedCol) 2.dp else 1.dp,
                                if (index == selectedCol) palette.accent else palette.line,
                                RoundedCornerShape(10.dp),
                            )
                            .meClickable(onSeeAll),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            "查看全部 ›",
                            fontSize = 11.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = if (index == selectedCol) palette.accent else palette.text2,
                        )
                    }
                }
            }
        }
    }
}

// MARK: 竖排信息流（票根 / 资讯 / 日程）

@Composable
internal fun StackBlock(
    block: CinemaBlock.Stack,
    selectedCol: Int,
    onOpen: (CinemaCard) -> Unit,
) {
    val palette = LocalTvPalette.current
    Column {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.Bottom) {
            Text(block.title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            if (block.subtitle.isNotBlank()) {
                Text("  ${block.subtitle}", fontSize = 10.sp, color = palette.text3)
            }
            Spacer(Modifier.weight(1f))
            Text(CinemaLayout.metaText(block), fontSize = 9.sp, color = palette.text3)
        }
        Spacer(Modifier.height(8.dp))
        Column(
            Modifier.fillMaxWidth().padding(horizontal = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            block.cards.forEachIndexed { index, card ->
                StackRow(
                    card = card,
                    selected = index == selectedCol,
                    showTime = block.showTime,
                    onClick = { onOpen(card) },
                )
            }
        }
    }
}

@Composable
private fun StackRow(
    card: CinemaCard,
    selected: Boolean,
    showTime: Boolean,
    onClick: () -> Unit,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    val shape = RoundedCornerShape(12.dp)
    Row(
        Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (selected) palette.accentSoft else palette.surface)
            .border(if (selected) 2.dp else 1.dp, if (selected) palette.accent else palette.line, shape)
            .meClickable(onClick)
            .padding(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (showTime) {
            val (top, bottom) = timeLabel(card.updatedAt)
            Column(Modifier.width(64.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(top, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = palette.accent)
                Text(bottom, fontSize = 9.sp, color = palette.text3)
            }
        }
        Box(
            Modifier
                .width(148.dp)
                .aspectRatio(16f / 9f)
                .clip(RoundedCornerShape(8.dp))
                .background(palette.surface2),
        ) {
            if (card.cover.isNotBlank()) {
                AsyncImage(
                    model = posterRequest(context, card.cover, 320, 180),
                    contentDescription = card.title,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            }
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                card.title,
                fontSize = 13.sp,
                fontWeight = FontWeight.SemiBold,
                color = palette.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Spacer(Modifier.height(3.dp))
            Text(
                listOfNotNull(
                    card.shownRating?.let {
                        val star = String.format(Locale.US, "%.1f", it)
                        if (card.shownRatingSource.isNotBlank()) "${card.shownRatingSource} $star" else "★ $star"
                    },
                    card.year?.toString(),
                    card.episodeCount?.takeIf { it > 1 }?.let { "$it 集" },
                    card.qualities.firstOrNull(),
                ).joinToString(" · ").ifBlank { card.metaLine },
                fontSize = 9.sp,
                color = palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (card.remark.isNotBlank()) {
                Spacer(Modifier.height(3.dp))
                Text(
                    card.remark,
                    fontSize = 9.sp,
                    color = palette.text2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (card.sourceCount > 1) {
            Text(
                "${card.sourceCount} 源",
                fontSize = 9.sp,
                color = palette.accent,
                modifier = Modifier.padding(start = 10.dp),
            )
        }
    }
}

/// 行首时间：今天 / 昨天 / 月-日，第二行是时分。没有更新时间就不画。
private fun timeLabel(at: Long?): Pair<String, String> {
    if (at == null || at <= 0) return "" to ""
    val zone = ZoneId.systemDefault()
    val date = Instant.ofEpochMilli(at).atZone(zone).toLocalDate()
    val today = LocalDate.now(zone)
    val top = when (date) {
        today -> "今天"
        today.minusDays(1) -> "昨天"
        else -> "%02d-%02d".format(date.monthValue, date.dayOfMonth)
    }
    val time = Instant.ofEpochMilli(at).atZone(zone)
    return top to "%02d:%02d".format(time.hour, time.minute)
}

// MARK: 七列周历（电视剧）

@Composable
internal fun WeekBlock(
    block: CinemaBlock.Week,
    dayIndex: Int,
    itemIndex: Int,
    hasFocus: Boolean,
    onOpen: (CinemaCard) -> Unit,
) {
    val palette = LocalTvPalette.current
    Column {
        Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp), verticalAlignment = Alignment.Bottom) {
            Text("本周更新", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            Text("  按真实更新时间落到周几 · 左右选天，上下选剧", fontSize = 10.sp, color = palette.text3)
            Spacer(Modifier.weight(1f))
            Text(CinemaLayout.metaText(block), fontSize = 9.sp, color = palette.text3)
        }
        Spacer(Modifier.height(8.dp))
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            block.days.forEachIndexed { index, day ->
                WeekColumn(
                    day = day,
                    active = hasFocus && index == dayIndex,
                    selectedItem = if (hasFocus && index == dayIndex) itemIndex else -1,
                    modifier = Modifier.weight(1f),
                    onOpen = onOpen,
                )
            }
        }
    }
}

@Composable
private fun WeekColumn(
    day: CinemaDay,
    active: Boolean,
    selectedItem: Int,
    modifier: Modifier,
    onOpen: (CinemaCard) -> Unit,
) {
    val palette = LocalTvPalette.current
    val context = LocalContext.current
    Column(modifier) {
        Row(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(7.dp))
                .background(if (active) palette.accent else palette.surface2)
                .padding(vertical = 4.dp),
            horizontalArrangement = Arrangement.Center,
        ) {
            Text(
                day.label,
                fontSize = 10.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (active) palette.bg else palette.text2,
            )
            if (day.cards.isNotEmpty()) {
                Text(
                    " ${day.cards.size}",
                    fontSize = 9.sp,
                    color = if (active) palette.bg.copy(alpha = 0.8f) else palette.text3,
                )
            }
        }
        Spacer(Modifier.height(6.dp))
        day.cards.forEachIndexed { index, card ->
            val selected = index == selectedItem
            Box(
                Modifier
                    .fillMaxWidth()
                    .padding(bottom = 6.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(palette.surface)
                    .border(if (selected) 2.dp else 1.dp, if (selected) palette.accent else palette.line, RoundedCornerShape(8.dp))
                    .meClickable { onOpen(card) },
            ) {
                Column {
                    Box(Modifier.fillMaxWidth().aspectRatio(3f / 2f)) {
                        if (card.cover.isNotBlank()) {
                            AsyncImage(
                                model = posterRequest(context, card.cover, 260, 174),
                                contentDescription = card.title,
                                contentScale = ContentScale.Crop,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                    }
                    Text(
                        card.title,
                        fontSize = 9.sp,
                        color = palette.text,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(horizontal = 5.dp, vertical = 3.dp),
                    )
                }
            }
        }
        if (day.cards.isEmpty()) {
            Box(
                Modifier
                    .fillMaxWidth()
                    .height(64.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(palette.surface2),
                contentAlignment = Alignment.Center,
            ) {
                Text("无更新", fontSize = 9.sp, color = palette.text3)
            }
        }
    }
}