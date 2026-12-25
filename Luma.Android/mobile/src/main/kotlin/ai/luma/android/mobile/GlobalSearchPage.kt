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
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogSource
import ai.luma.android.core.IPTVClient
import ai.luma.android.core.Pinyin
import ai.luma.android.core.TVChannelCache
import ai.luma.android.core.TVChannelInfo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/// 全局搜索（对齐 TV 端 `TvGlobalSearch`）：一次输入同时搜频道 / 影院 / 图库。
///
/// - 频道读本机清单缓存，不联网也能出结果；点一条直接起播；
/// - 影院按站点搜索，结果点开切到影院页继续看详情；
/// - 图库给的是「命中多少张」，点开切到图库搜索页看完整网格。
@Composable
fun GlobalSearchPage(app: LumaApp, onClose: () -> Unit) {
    val tokens = Luma.tokens
    val context = LocalContext.current
    var query by remember { mutableStateOf("") }
    var channels by remember { mutableStateOf<List<TVChannelInfo>>(emptyList()) }
    var cinemaHits by remember { mutableStateOf<List<Pair<CatalogSource, CatalogItem>>>(emptyList()) }
    var searchingCinema by remember { mutableStateOf(false) }
    var history by remember { mutableStateOf(app.prefs.searchHistory()) }
    val inputFocus = remember { FocusRequester() }

    BackHandler { onClose() }

    // 和 iPhone 一样：进来就聚焦输入框，键盘直接弹出，少一次点击。
    LaunchedEffect(Unit) { runCatching { inputFocus.requestFocus() } }

    // 频道：先读本地缓存；一条都没有（从没进过电视页）才联网读一次清单。
    LaunchedEffect(app.televisionSources.size) {
        val playlists = app.televisionSources.filter { it.isEnabled }
        channels = withContext(Dispatchers.IO) {
            val cached = TVChannelCache.loadMerged(context, TVChannelCache.signature(playlists)).orEmpty()
            if (cached.isNotEmpty()) return@withContext cached
            val local = playlists.mapNotNull { TVChannelCache.load(context, it) }
            if (local.isNotEmpty()) return@withContext IPTVClient.merge(local, null)
            val fetched = playlists.mapNotNull { playlist ->
                runCatching { IPTVClient.channels(playlist) }.getOrNull()
            }
            IPTVClient.merge(fetched, null)
        }
    }

    val channelHits = remember(query, channels) {
        val keyword = query.trim()
        if (keyword.isEmpty()) emptyList() else channels.filter { channel ->
            Pinyin.matches(channel.name, keyword) ||
                channel.group.contains(keyword, ignoreCase = true) ||
                channel.tvgID?.contains(keyword, ignoreCase = true) == true
        }.take(12)
    }

    // 影院：输入停顿 300ms 再打站点，避免每个字都发一轮请求。
    LaunchedEffect(query) {
        val keyword = query.trim()
        if (keyword.isEmpty()) {
            cinemaHits = emptyList()
            searchingCinema = false
            return@LaunchedEffect
        }
        delay(300)
        searchingCinema = true
        val sources = app.cinemaSources.filter { it.isEnabled }.map { CatalogSource.fromHost(it) }
        cinemaHits = withContext(Dispatchers.IO) {
            runCatching { searchAll(sources, keyword) }.getOrDefault(emptyList())
        }.take(12)
        searchingCinema = false
    }

    val keyword = query.trim()
    val galleryCount = remember(keyword) {
        if (keyword.isEmpty()) 0
        else app.assets.count { Pinyin.matches(it.name, keyword) } +
            app.localAssets.count { Pinyin.matches(it.name, keyword) }
    }

    fun commit(text: String) {
        val value = text.trim()
        if (value.isEmpty()) return
        app.prefs.recordSearch(value)
        history = app.prefs.searchHistory()
        query = value
    }

    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("全局搜索", onClose)

        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = LumaSpace.page)
                .padding(bottom = 8.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(tokens.surface2)
                .padding(horizontal = 10.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Filled.Search, null, tint = tokens.text3, modifier = Modifier.size(15.dp))
            Spacer(Modifier.width(6.dp))
            Box(Modifier.weight(1f)) {
                if (query.isEmpty()) {
                    Text("频道、片子、照片一起搜", fontSize = 12.5.sp, color = tokens.text4)
                }
                BasicTextField(
                    value = query,
                    onValueChange = { query = it },
                    singleLine = true,
                    textStyle = TextStyle(fontSize = 12.5.sp, color = tokens.text),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                    keyboardActions = KeyboardActions(onSearch = { commit(query) }),
                    modifier = Modifier.fillMaxWidth().focusRequester(inputFocus),
                )
            }
            if (query.isNotEmpty()) {
                Icon(
                    Icons.Filled.Close,
                    "清空",
                    tint = tokens.text3,
                    modifier = Modifier.size(15.dp).clickable { query = "" },
                )
            }
        }

        LazyColumn(contentPadding = PaddingValues(bottom = 24.dp)) {
            if (keyword.isEmpty()) {
                if (history.isNotEmpty()) {
                    item {
                        Row(
                            Modifier.fillMaxWidth().padding(horizontal = LumaSpace.page),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text("最近搜索", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = tokens.text2)
                            Spacer(Modifier.weight(1f))
                            Text(
                                "清空",
                                fontSize = 11.5.sp,
                                color = tokens.text3,
                                modifier = Modifier.clickable {
                                    app.prefs.clearSearchHistory()
                                    history = emptyList()
                                },
                            )
                        }
                    }
                    item {
                        LazyRow(
                            contentPadding = PaddingValues(horizontal = LumaSpace.page, vertical = 8.dp),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            items(history) { item ->
                                Text(
                                    item,
                                    fontSize = 11.5.sp,
                                    color = tokens.text2,
                                    modifier = Modifier
                                        .clip(CircleShape)
                                        .background(tokens.surface2)
                                        .clickable { commit(item) }
                                        .padding(horizontal = 11.dp, vertical = 6.dp),
                                )
                            }
                        }
                    }
                }
                item {
                    Text(
                        "输入台名 / 片名 / 文件名：频道直接起播，影院与图库会切到对应页面继续看。",
                        fontSize = 11.sp,
                        color = tokens.text4,
                        modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 10.dp),
                    )
                }
                return@LazyColumn
            }

            if (channelHits.isNotEmpty()) {
                item { SearchSectionLabel("频道", channelHits.size) }
                items(channelHits.size) { index ->
                    val channel = channelHits[index]
                    ChannelHitRow(channel) {
                        commit(keyword)
                        playChannel(app, channel)
                    }
                }
            }

            if (searchingCinema || cinemaHits.isNotEmpty()) {
                item { SearchSectionLabel("影院", cinemaHits.size, loading = searchingCinema) }
                items(cinemaHits.size) { index ->
                    val (source, item) = cinemaHits[index]
                    CinemaHitRow(source, item) {
                        commit(keyword)
                        onClose()
                        app.pendingCinemaQuery = keyword
                        app.tab = PhoneTab.Cinema
                    }
                }
            }

            if (galleryCount > 0) {
                item { SearchSectionLabel("图库", galleryCount) }
                item {
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .padding(horizontal = LumaSpace.page, vertical = 10.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(tokens.surface2)
                            .clickable {
                                commit(keyword)
                                onClose()
                                app.pendingLibraryQuery = keyword
                                app.tab = PhoneTab.Library
                            }
                            .padding(horizontal = 12.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            "图库里有 $galleryCount 个匹配",
                            fontSize = 13.sp,
                            color = tokens.text,
                            modifier = Modifier.weight(1f),
                        )
                        Text("去图库看 ›", fontSize = 11.5.sp, color = tokens.accent)
                    }
                }
            }

            if (channelHits.isEmpty() && cinemaHits.isEmpty() && galleryCount == 0) {
                item {
                    PhoneEmptyState(
                        icon = Icons.Filled.Search,
                        title = if (searchingCinema) "正在搜影院…" else "没有匹配",
                        message = "换个关键词试试；频道只搜已载入的清单。",
                    )
                }
            }
        }
    }
}

@Composable
private fun SearchSectionLabel(title: String, count: Int, loading: Boolean = false) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page)
            .padding(top = 12.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(title, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = tokens.text2)
        Spacer(Modifier.width(6.dp))
        Text(
            if (loading) "搜索中…" else "$count",
            fontSize = 10.sp,
            color = tokens.text4,
        )
    }
}

@Composable
private fun ChannelHitRow(channel: TVChannelInfo, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .clickable { onClick() }
            .padding(horizontal = LumaSpace.page, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(36.dp)
                .clip(RoundedCornerShape(8.dp))
                .background(Color(0xFF101114)),
            contentAlignment = Alignment.Center,
        ) {
            TVLogo(channel.name, channel.logoURL, Modifier.fillMaxSize())
        }
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                channel.name,
                fontSize = 13.5.sp,
                color = tokens.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                listOfNotNull(
                    channel.group.takeIf { it.isNotBlank() },
                    channel.qualityLabel,
                ).joinToString(" · "),
                fontSize = 10.sp,
                color = tokens.text4,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 2.dp),
            )
        }
        Text("直播", fontSize = 10.5.sp, color = tokens.accent)
    }
    Hairline(Modifier.padding(start = LumaSpace.page + 46.dp))
}

@Composable
private fun CinemaHitRow(source: CatalogSource, item: CatalogItem, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .clickable { onClick() }
            .padding(horizontal = LumaSpace.page, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .width(38.dp)
                .height(52.dp)
                .clip(RoundedCornerShape(7.dp))
                .background(tokens.surface2),
        ) {
            LumaImage(item.coverURL, Modifier.fillMaxSize())
        }
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                item.title,
                fontSize = 13.5.sp,
                color = tokens.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                listOfNotNull(item.remark.takeIf { it.isNotBlank() }, source.name)
                    .joinToString(" · "),
                fontSize = 10.sp,
                color = tokens.text4,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 2.dp),
            )
        }
        Text("去影院 ›", fontSize = 11.sp, color = tokens.accent)
    }
    Hairline(Modifier.padding(start = LumaSpace.page + 48.dp))
}

/// 频道命中后直接起播：线路顺序与电视页一致（当前线路 + 备用线路）。
private fun playChannel(app: LumaApp, channel: TVChannelInfo) {
    val lines = listOf(
        PlayLine(channel.playlistName, "当前线路", channel.streamURL, channel.headers),
    ) + channel.alternateStreamURLs.mapIndexed { index, url ->
        PlayLine(channel.playlistName, "线路 ${index + 2}", url, channel.headers)
    }
    app.play(
        PlayRequest(
            title = channel.name,
            subtitle = channel.group,
            url = channel.streamURL,
            headers = channel.headers,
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