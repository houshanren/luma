package ai.luma.android.tv

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.Photo
import androidx.compose.material.icons.outlined.Wifi
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.AssetSummary
import ai.luma.android.core.DeviceKind
import ai.luma.android.core.HostInfo
import ai.luma.android.core.HostSession
import ai.luma.android.core.ThumbCache
import kotlinx.coroutines.launch

/// TV 端令牌：深色底 + 金色强调，与手机 / 平板的白底蓝强调形成明确差异。
object TvColors {
    val bg = Color(0xFF0B0C10)
    val surface = Color(0xFF14161C)
    val surface2 = Color(0xFF1C1F27)
    val ink = Color(0xFFF3EFE6)
    val inkDim = Color(0x8CF3EFE6)
    val gold = Color(0xFFE8B467)
    val goldSoft = Color(0x24E8B467)
    val line = Color(0x14FFFFFF)
}

private enum class TvSection(val label: String) {
    Home("首页"),
    Movies("电影"),
    Series("剧集"),
    Variety("综艺"),
    Documentary("纪录片"),
    Concert("演唱会"),
    Anime("动漫"),
    Animation("动画片"),
    Television("电视"),
    Photos("图库"),
}

/// Android TV：顶部 10 项 D-pad 焦点菜单 + 7 列网格（gap 12）。
/// 结构对齐 `docs/design/ui/luma-android-tv-prototype`，不复用手机端 Tab 布局。
@Composable
fun TvApp() {
    val context = LocalContext.current
    val session = remember {
        HostSession(context.applicationContext, DeviceKind.AndroidTV,
            "Android TV")
    }
    var section by remember { mutableStateOf(TvSection.Home) }
    var info by remember { mutableStateOf<HostInfo?>(null) }
    var assets by remember { mutableStateOf<List<AssetSummary>>(emptyList()) }
    var total by remember { mutableStateOf(0) }
    var paired by remember { mutableStateOf(session.isPaired) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var showPair by remember { mutableStateOf(false) }
    var pairError by remember { mutableStateOf<String?>(null) }
    var pairing by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    suspend fun load() {
        if (!session.isPaired) {
            paired = false
            return
        }
        loading = true
        error = null
        try {
            info = session.info()
            val page = session.page(0, 120)
            assets = page?.items ?: emptyList()
            total = page?.total ?: 0
            paired = true
        } catch (failure: Exception) {
            error = failure.message ?: "连不上主机"
            paired = session.isPaired
        } finally {
            loading = false
        }
    }

    LaunchedEffect(Unit) { load() }

    Column(Modifier.fillMaxSize().background(TvColors.bg)) {
        TvTopBar(
            selected = section,
            hostLabel = session.hostName ?: info?.hostName ?: "未连接主机",
            itemCount = info?.assetCount ?: total,
            paired = paired,
            onSelect = { section = it },
            onPair = { showPair = true },
        )
        Box(Modifier.fillMaxWidth().height(1.dp).background(TvColors.line))

        if (loading && assets.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = TvColors.gold, strokeWidth = 2.dp)
            }
        } else if (!paired) {
            TvNotice(
                icon = Icons.Outlined.Wifi,
                title = "还没有配对主机",
                body = "按「配对」输入主机地址与 6 位配对码，电视只读展示主机图库。",
            )
        } else if (error != null) {
            TvNotice(
                icon = Icons.Outlined.Wifi,
                title = "连不上主机",
                body = error ?: "",
            )
        } else if (section == TvSection.Photos || section == TvSection.Home) {
            if (assets.isEmpty()) {
                TvNotice(
                    icon = Icons.Outlined.Photo,
                    title = "图库还是空的",
                    body = "主机上添加照片后会出现在这里。",
                )
            } else {
                PhotoWall(assets, session)
            }
        } else {
            TvNotice(
                icon = Icons.Outlined.Movie,
                title = "${section.label}还没有内容",
                body = "片库与海报墙等主机侧影院源接入后再填满这一页。",
            )
        }
    }

    if (showPair) {
        TvPairDialog(
            busy = pairing,
            error = pairError,
            onDismiss = {
                showPair = false
                pairError = null
            },
            onSubmit = { address, code ->
                scope.launch {
                    pairing = true
                    pairError = null
                    try {
                        info = session.pair(address, code)
                        showPair = false
                        load()
                    } catch (failure: Exception) {
                        pairError = failure.message ?: "配对失败"
                    } finally {
                        pairing = false
                    }
                }
            },
        )
    }
}

@Composable
private fun TvTopBar(
    selected: TvSection,
    hostLabel: String,
    itemCount: Int,
    paired: Boolean,
    onSelect: (TvSection) -> Unit,
    onPair: () -> Unit,
) {
    val firstFocus = remember { FocusRequester() }
    LaunchedEffect(Unit) { firstFocus.requestFocus() }

    Row(
        Modifier.fillMaxWidth().padding(horizontal = 26.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("拾光", fontSize = 17.sp, fontWeight = FontWeight.Bold, color = TvColors.ink)
        Spacer(Modifier.size(18.dp))
        TvSection.entries.forEachIndexed { index, item ->
            TvNavItem(
                label = item.label,
                selected = item == selected,
                focusRequester = if (index == 0) firstFocus else null,
                onSelect = { onSelect(item) },
            )
        }
        Spacer(Modifier.weight(1f))
        Text(
            if (paired) "$hostLabel · $itemCount 项" else hostLabel,
            fontSize = 12.sp,
            color = if (paired) TvColors.inkDim else TvColors.gold,
            modifier = Modifier.padding(end = 14.dp),
        )
        TvButton(text = if (paired) "重新配对" else "配对", onClick = onPair)
    }
}

@Composable
private fun RowScope.TvNavItem(
    label: String,
    selected: Boolean,
    focusRequester: FocusRequester?,
    onSelect: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Text(
        label,
        fontSize = 15.sp,
        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
        color = if (focused) Color(0xFF17181D) else if (selected) TvColors.gold else TvColors.inkDim,
        modifier = Modifier
            .padding(horizontal = 2.dp)
            .clip(RoundedCornerShape(8.dp))
            .background(
                when {
                    focused -> TvColors.gold
                    selected -> TvColors.goldSoft
                    else -> Color.Transparent
                },
            )
            .then(if (focusRequester != null) Modifier.focusRequester(focusRequester) else Modifier)
            .onFocusChanged { focused = it.isFocused }
            .focusable()
            .onKeyEvent { event ->
                if (event.type == KeyEventType.KeyUp &&
                    (event.key == Key.DirectionCenter || event.key == Key.Enter)
                ) {
                    onSelect()
                    true
                } else {
                    false
                }
            }
            .padding(horizontal = 11.dp, vertical = 7.dp),
    )
}

@Composable
private fun TvButton(text: String, onClick: () -> Unit) {
    Button(
        onClick = onClick,
        colors = ButtonDefaults.buttonColors(containerColor = TvColors.surface2, contentColor = TvColors.ink),
        shape = RoundedCornerShape(9.dp),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
    ) {
        Text(text, fontSize = 12.sp)
    }
}

@Composable
private fun PhotoWall(assets: List<AssetSummary>, session: HostSession) {
    LazyVerticalGrid(
        columns = GridCells.Fixed(7),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        contentPadding = PaddingValues(start = 26.dp, end = 26.dp, top = 16.dp, bottom = 26.dp),
        modifier = Modifier.fillMaxSize(),
    ) {
        items(assets, key = { it.id }) { asset ->
            TvPhotoTile(asset, session)
        }
    }
}

@Composable
private fun TvPhotoTile(asset: AssetSummary, session: HostSession) {
    var focused by remember { mutableStateOf(false) }
    var bitmap by remember(asset.id) { mutableStateOf(ThumbCache.get(asset.id)) }
    LaunchedEffect(asset.id) {
        if (bitmap == null) bitmap = session.thumbnail(asset.id)
    }

    Box(
        Modifier
            .aspectRatio(1f)
            .clip(RoundedCornerShape(10.dp))
            .background(TvColors.surface)
            .border(
                width = if (focused) 2.dp else 1.dp,
                color = if (focused) TvColors.gold else TvColors.line,
                shape = RoundedCornerShape(10.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .focusable(),
    ) {
        bitmap?.let {
            Image(
                bitmap = it.asImageBitmap(),
                contentDescription = asset.name,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }
        if (asset.isVideo) {
            Text(
                timecode(asset.durationMs),
                fontSize = 10.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(6.dp)
                    .clip(RoundedCornerShape(4.dp))
                    .background(Color(0x80101318))
                    .padding(horizontal = 5.dp, vertical = 2.dp),
            )
        }
    }
}

@Composable
private fun TvNotice(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    body: String,
) {
    Column(
        Modifier.fillMaxSize().padding(horizontal = 26.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        androidx.compose.material3.Icon(icon, contentDescription = null, tint = TvColors.gold,
            modifier = Modifier.size(38.dp))
        Text(title, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, color = TvColors.ink,
            modifier = Modifier.padding(top = 12.dp))
        Text(body, fontSize = 13.sp, color = TvColors.inkDim,
            modifier = Modifier.padding(top = 6.dp))
    }
}

private fun timecode(durationMs: Int): String {
    val seconds = (durationMs / 1000).coerceAtLeast(0)
    return "%d:%02d".format(seconds / 60, seconds % 60)
}

@Composable
private fun TvPairDialog(
    busy: Boolean,
    error: String?,
    onDismiss: () -> Unit,
    onSubmit: (String, String) -> Unit,
) {
    var address by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }

    AlertDialog(
        onDismissRequest = { if (!busy) onDismiss() },
        containerColor = TvColors.surface,
        titleContentColor = TvColors.ink,
        textContentColor = TvColors.inkDim,
        title = { Text("连接主机", fontSize = 17.sp, fontWeight = FontWeight.SemiBold) },
        text = {
            Column {
                TvField("主机地址", address, "192.168.1.20:8790") { address = it }
                TvField("配对码", code, "6 位数字") { input ->
                    code = input.filter { it.isDigit() }.take(6)
                }
                Text(
                    error ?: "配对码在主机「多端访问」页生成，5 分钟内有效。",
                    fontSize = 12.sp,
                    color = if (error != null) Color(0xFFD2453F) else TvColors.inkDim,
                    modifier = Modifier.padding(top = 10.dp),
                )
            }
        },
        confirmButton = {
            Button(
                onClick = { onSubmit(address, code) },
                enabled = !busy && address.isNotBlank() && code.length == 6,
                colors = ButtonDefaults.buttonColors(containerColor = TvColors.gold, contentColor = Color(0xFF17181D)),
            ) {
                if (busy) {
                    CircularProgressIndicator(color = TvColors.ink, strokeWidth = 2.dp,
                        modifier = Modifier.size(14.dp))
                } else {
                    Text("连接", fontSize = 12.sp)
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !busy) {
                Text("取消", fontSize = 12.sp, color = TvColors.inkDim)
            }
        },
    )
}

@Composable
private fun TvField(label: String, value: String, placeholder: String, onChange: (String) -> Unit) {
    Text(label, fontSize = 12.sp, color = TvColors.inkDim, modifier = Modifier.padding(top = 10.dp))
    Box(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(8.dp))
            .background(TvColors.surface2)
            .padding(horizontal = 10.dp, vertical = 8.dp),
    ) {
        if (value.isEmpty()) {
            Text(placeholder, fontSize = 13.sp, color = TvColors.inkDim.copy(alpha = 0.5f))
        }
        BasicTextField(
            value = value,
            onValueChange = onChange,
            singleLine = true,
            textStyle = androidx.compose.ui.text.TextStyle(fontSize = 13.sp, color = TvColors.ink),
        )
    }
}