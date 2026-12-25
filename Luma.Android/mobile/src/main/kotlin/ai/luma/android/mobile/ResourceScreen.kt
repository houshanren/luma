package ai.luma.android.mobile

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.CatalogDetail
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogProviders
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/// 图集判定词：`typeName + remark + title` 命中任意一个就当图集，其余都算影视。
private val galleryWords = listOf("图集", "写真", "套图", "图片", "photo", "gallery")

internal fun CatalogItem.isGalleryItem(): Boolean {
    val haystack = (typeName + " " + remark + " " + title).lowercase()
    return galleryWords.any { haystack.contains(it) }
}

/// 图集看图页：全屏黑底、左右翻页、缩略条与页码；点画面收放 chrome。
@Composable
internal fun ResourceGalleryPage(
    app: LumaApp,
    entry: ResourceEntry,
    onClose: () -> Unit,
) {
    var detail by remember(entry.item.id) { mutableStateOf<CatalogDetail?>(null) }
    var loading by remember(entry.item.id) { mutableStateOf(true) }
    var chrome by remember { mutableStateOf(true) }

    LaunchedEffect(entry.item.id) {
        loading = true
        detail = withContext(Dispatchers.IO) {
            runCatching {
                CatalogProviders.provider(entry.source.kind)?.detail(entry.source, entry.item.id)
            }.getOrNull()
        }
        loading = false
    }

    val images = remember(detail, entry.item.coverURL) {
        buildList {
            if (entry.item.coverURL.isNotBlank()) add(entry.item.coverURL)
            detail?.let { d ->
                if (d.backdropURL.isNotBlank()) add(d.backdropURL)
                addAll(d.stills)
                addAll(d.episodes.map { it.url }.filter(::looksLikeImage))
            }
        }.filter { it.isNotBlank() && (looksLikeImage(it) || it == entry.item.coverURL) }
            .distinct()
    }
    val pager = rememberPagerState { images.size.coerceAtLeast(1) }

    BackHandler { onClose() }
    DisposableEffect(Unit) {
        app.immersive = true
        onDispose { app.immersive = false }
    }

    Box(Modifier.fillMaxSize().background(Color.Black)) {
        if (images.isEmpty()) {
            if (loading) {
                androidx.compose.material3.CircularProgressIndicator(
                    color = Color.White,
                    strokeWidth = 2.dp,
                    modifier = Modifier.align(Alignment.Center).size(24.dp),
                )
            } else {
                Text(
                    "这组图集没有可看的图片",
                    fontSize = 12.5.sp,
                    color = Color.White.copy(alpha = 0.7f),
                    modifier = Modifier.align(Alignment.Center),
                )
            }
        } else {
            HorizontalPager(
                state = pager,
                modifier = Modifier.fillMaxSize(),
            ) { page ->
                LumaImage(
                    url = images[page],
                    headers = entry.source.headers,
                    contentScale = ContentScale.Fit,
                    modifier = Modifier
                        .fillMaxSize()
                        .pointerInput(page) {
                            detectTapGestures { chrome = !chrome }
                        },
                )
            }
        }

        if (chrome) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .background(Brush.verticalGradient(listOf(Color(0x99000000), Color.Transparent)))
                    .padding(top = 40.dp, start = 14.dp, end = 14.dp, bottom = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(
                    Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(Color.White.copy(alpha = 0.13f))
                        .clickable { onClose() },
                    contentAlignment = Alignment.Center,
                ) {
                    Text("×", fontSize = 18.sp, color = Color.White)
                }
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        entry.item.title,
                        fontSize = 13.sp,
                        color = Color.White,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        entry.source.name,
                        fontSize = 10.sp,
                        color = Color.White.copy(alpha = 0.6f),
                    )
                }
                Text(
                    "${pager.currentPage + 1} / ${images.size}",
                    fontSize = 12.sp,
                    color = Color.White.copy(alpha = 0.85f),
                    fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace,
                )
            }
        }

        if (chrome && images.size > 1) {
            LazyRow(
                Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .background(Color(0x66000000))
                    .padding(horizontal = 10.dp, vertical = 7.dp),
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                items(images.size) { index ->
                    Box(
                        Modifier
                            .size(44.dp)
                            .clip(RoundedCornerShape(5.dp))
                            .background(Color(0x33000000))
                            .clickable {
                                app.scope.launch { pager.animateScrollToPage(index) }
                            },
                    ) {
                        LumaImage(images[index], Modifier.fillMaxSize(), entry.source.headers)
                        if (index == pager.currentPage) {
                            androidx.compose.foundation.Canvas(Modifier.matchParentSize()) {
                                drawRoundRect(
                                    color = Color.White,
                                    style = androidx.compose.ui.graphics.drawscope.Stroke(width = 2.dp.toPx()),
                                    cornerRadius = androidx.compose.ui.geometry.CornerRadius(5.dp.toPx()),
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

private fun looksLikeImage(url: String): Boolean {
    val text = url.lowercase()
    return text.matches(Regex(".*\\.(jpg|jpeg|png|webp|gif|bmp)(\\?.*)?")) ||
        text.contains("/image") || text.contains("img.") || text.contains("image.")
}