package ai.luma.android.mobile

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.AutoAwesome
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.Brightness6
import androidx.compose.material.icons.outlined.Cached
import androidx.compose.material.icons.outlined.Cast
import androidx.compose.material.icons.outlined.Cloud
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.DirectionsWalk
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Key
import androidx.compose.material.icons.outlined.LiveTv
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.PictureInPictureAlt
import androidx.compose.material.icons.outlined.PlayCircle
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Speed
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.Subtitles
import androidx.compose.material.icons.outlined.Timer
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Tv
import androidx.compose.material.icons.outlined.VideoFile
import androidx.compose.material.icons.outlined.VolumeUp
import androidx.compose.material.icons.outlined.Widgets
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogSource
import ai.luma.android.core.CloudAccount
import ai.luma.android.core.CloudEntry
import ai.luma.android.core.HostDiscovery
import ai.luma.android.core.SkillHistoryEntry
import ai.luma.android.core.TrailEntry
import ai.luma.android.core.WebDAV
import coil.Coil
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/// 「我的」里的二级页。全部走 push（`NavigationStack` 语义），没有弹窗 / 底部面板。
sealed class MeRoute {
    data object Home : MeRoute()
    data object Host : MeRoute()
    data object SkillCode : MeRoute()
    data object WatchTrail : MeRoute()
    data object Scrape : MeRoute()
    data object CinemaSources : MeRoute()
    data object CatalogSources : MeRoute()
    data object TVSources : MeRoute()
    data object Cloud : MeRoute()
    data object Playback : MeRoute()
    data object Upload : MeRoute()
    data object Appearance : MeRoute()
    data object AppearanceMode : MeRoute()
    data object ThemeAccent : MeRoute()
    data object Notifications : MeRoute()
    data object Cache : MeRoute()
    data object Features : MeRoute()
    data object About : MeRoute()
    data class CloudBrowse(val account: CloudAccount) : MeRoute()
    data class CloudImage(val account: CloudAccount, val path: String, val title: String) : MeRoute()
    /// 足迹里点一条影视：iOS 也是 push 到详情页（详情页自己续到那一集）。
    data class TrailDetail(val source: ai.luma.android.core.CatalogSource,
                           val item: ai.luma.android.core.CatalogItem,
                           val kind: String) : MeRoute()
}

@Composable
fun MeScreen(app: LumaApp) {
    val stack = remember { mutableStateListOf<MeRoute>(MeRoute.Home) }
    fun push(route: MeRoute) { stack.add(route) }
    fun pop() { if (stack.size > 1) stack.removeAt(stack.lastIndex) }
    BackHandler(enabled = stack.size > 1) { pop() }

    when (val route = stack.last()) {
        MeRoute.Home -> MeHome(app, ::push)
        MeRoute.Host -> MeHostPage(app, ::pop)
        MeRoute.SkillCode -> MeSkillCodePage(app, ::pop)
        MeRoute.WatchTrail -> MeWatchTrailPage(app, ::pop, ::push)
        MeRoute.Scrape -> MeScrapePage(app, ::pop)
        MeRoute.CinemaSources -> SourceManagePage(app, SourceKind.Cinema, ::pop)
        MeRoute.CatalogSources -> SourceManagePage(app, SourceKind.Catalog, ::pop)
        MeRoute.TVSources -> SourceManagePage(app, SourceKind.TV, ::pop)
        MeRoute.Cloud -> MeCloudPage(app, ::pop, ::push)
        MeRoute.Playback -> MePlaybackPage(app, ::pop)
        MeRoute.Upload -> MeUploadPage(app, ::pop)
        MeRoute.Appearance -> MeAppearancePage(app, ::pop, ::push)
        MeRoute.AppearanceMode -> MeAppearanceModePage(app, ::pop)
        MeRoute.ThemeAccent -> MeThemePage(app, ::pop)
        MeRoute.Notifications -> MeNotificationsPage(app, ::pop)
        MeRoute.Cache -> MeCachePage(app, ::pop)
        MeRoute.Features -> MeFeaturesPage(app, ::pop)
        MeRoute.About -> MeAboutPage(app, ::pop)
        is MeRoute.CloudBrowse -> MeCloudBrowsePage(app, route.account, ::pop, ::push)
        is MeRoute.CloudImage -> MeCloudImagePage(route, ::pop)
        is MeRoute.TrailDetail -> CatalogDetailPage(
            app = app,
            source = route.source,
            item = route.item,
            trailKind = route.kind,
            onBack = ::pop,
        )
    }
}

// MARK: - 首页

@Composable
private fun MeHome(app: LumaApp, push: (MeRoute) -> Unit) {
    val tokens = Luma.tokens
    Column(
        Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(bottom = 118.dp),
    ) {
        Text(
            "我的",
            fontSize = 29.sp,
            fontWeight = FontWeight.Bold,
            color = tokens.text,
            modifier = Modifier.padding(start = LumaSpace.page, top = 12.dp, bottom = 12.dp),
        )

        MeCard {
            HostRow(app) { push(MeRoute.Host) }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(
                icon = Icons.Outlined.Key,
                tint = Pastel.Gold,
                title = "技能码",
                subtitle = "一次性码 · 快速接入影院 / 资源 / 电视源",
                value = "兑换",
                last = true,
            ) { push(MeRoute.SkillCode) }
        }

        Spacer(Modifier.height(12.dp))
        MeCard {
            WatchTrailRow(app) { push(MeRoute.WatchTrail) }
        }

        MeSectionHeader("常用")
        MeCard {
            MeRow(Icons.Outlined.Tune, Pastel.Purple, "刮削与资料",
                "TMDB · 豆瓣 · 密钥存本机",
                if (app.clientPrefs.tmdbKey.isNotBlank()) "已配置" else "未配置") {
                push(MeRoute.Scrape)
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.Movie, Pastel.Blue, "网络影院源", null, countText(app.cinemaSources.size)) {
                push(MeRoute.CinemaSources)
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.PhotoLibrary, Pastel.Indigo, "资源站", null, countText(app.catalogSources.size)) {
                push(MeRoute.CatalogSources)
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.LiveTv, Pastel.Green, "直播源", null, countText(app.televisionSources.size)) {
                push(MeRoute.TVSources)
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.Cloud, Pastel.Teal, "网盘", null, countText(app.cloudAccounts.size), last = true) {
                push(MeRoute.Cloud)
            }
        }

        MeCard {
            MeRow(Icons.Outlined.Search, Pastel.Gold, "全局搜索",
                "频道 · 影院 · 图库一次搜完") { app.openGlobalSearch() }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.PlayCircle, Pastel.Blue, "播放与投屏",
                "字幕、音轨、画中画、横屏与投屏") { push(MeRoute.Playback) }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.PhotoLibrary, Pastel.Green, "相册回传",
                if (app.uploadSyncedCount > 0) "${app.uploadSyncedCount} 项已回传 · 仅 Wi-Fi"
                else "自动回传 · 仅 Wi-Fi · 编辑副本") { push(MeRoute.Upload) }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.Palette, Pastel.Purple, "外观与系统",
                "深浅模式、强调色、动效、通知") { push(MeRoute.Appearance) }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.Cached, Pastel.Gray, "缓存与清理", null, null) { push(MeRoute.Cache) }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.Tune, Pastel.Orange, "功能拾起",
                "图库 / 电视 / 影院 / 资源 / 助手 / 回传", "自定义", last = true) {
                push(MeRoute.Features)
            }
        }

        MeCard {
            MeRow(Icons.Outlined.Info, Pastel.Gray, "关于拾光", "版本、协议、令牌与诊断", last = true) {
                push(MeRoute.About)
            }
        }

        // 退出连接：iOS 用系统确认面板；这里按「我的里不弹窗」的约定直接断开并提示。
        Text(
            "退出连接",
            fontSize = 15.sp,
            color = tokens.danger,
            modifier = Modifier
                .padding(horizontal = LumaSpace.page)
                .fillMaxWidth()
                .clip(RoundedCornerShape(13.dp))
                .background(tokens.surface)
                .clickable {
                    app.unpair()
                    app.showToast("已退出连接 · 需要时重新配对")
                }
                .padding(horizontal = 14.dp, vertical = 14.dp),
        )
    }
}

@Composable
private fun HostRow(app: LumaApp, onClick: () -> Unit) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .clickable { onClick() }
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        MobileBrandTile(size = 46)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                app.session.hostName ?: "未配对主机",
                fontSize = 16.sp,
                fontWeight = FontWeight.SemiBold,
                color = tokens.text,
            )
            Text(
                hostSubtitle(app),
                fontSize = 12.sp,
                color = tokens.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 3.dp),
            )
        }
        Text("›", fontSize = 17.sp, color = tokens.text4)
    }
}

@Composable
private fun WatchTrailRow(app: LumaApp, onClick: () -> Unit) {
    val tokens = Luma.tokens
    val entries = app.trailEntries
    val previews = entries.take(3)
    Row(
        Modifier
            .fillMaxWidth()
            .clickable { onClick() }
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        IconTile(Icons.Outlined.VideoFile, MobileBrand.amber)
        Spacer(Modifier.width(11.dp))
        Column(Modifier.weight(1f)) {
            Text("观看足迹", fontSize = 15.sp, color = tokens.text)
            val parts = listOf("影院" to "cinema", "资源" to "resource", "电视" to "tv").mapNotNull { (label, kind) ->
                val count = entries.count { it.kind == kind }
                if (count > 0) "$label $count" else null
            }
            Text(
                if (entries.isEmpty()) "看过的片子停在这里，下次接着走"
                else "${entries.size} 条足迹 · ${parts.joinToString(" · ")}",
                fontSize = 11.5.sp,
                color = tokens.text4,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 2.dp),
            )
        }
        if (previews.isNotEmpty()) {
            // 三格封面彼此叠 9dp，像一叠胶片：iOS 也是同一个负间距。
            Row(horizontalArrangement = Arrangement.spacedBy((-9).dp)) {
                previews.forEach { entry ->
                    Box(
                        Modifier
                            .size(width = 24.dp, height = 34.dp)
                            .clip(RoundedCornerShape(4.dp))
                            .background(tokens.surface2)
                            .border(1.5.dp, tokens.surface, RoundedCornerShape(4.dp)),
                    ) {
                        LumaImage(entry.coverURL.takeIf { it.isNotBlank() }, Modifier.fillMaxSize())
                    }
                }
                if (entries.size > previews.size) {
                    Box(
                        Modifier
                            .size(width = 24.dp, height = 34.dp)
                            .clip(RoundedCornerShape(4.dp))
                            .background(tokens.surface2)
                            .border(1.5.dp, tokens.surface, RoundedCornerShape(4.dp)),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text("+${entries.size - previews.size}", fontSize = 9.sp,
                            fontWeight = FontWeight.SemiBold, color = tokens.text3)
                    }
                }
            }
            Spacer(Modifier.width(6.dp))
        }
        Text("›", fontSize = 16.sp, color = tokens.text4)
    }
}

private fun hostSubtitle(app: LumaApp): String {
    val info = app.info ?: return when (app.stage) {
        HostStage.Unpaired -> "还没有配对主机"
        HostStage.Pairing -> "正在连接…"
        HostStage.Failed -> "主机没回应 · 点这里重连"
        HostStage.Ready -> "已配对 · 离线缓存"
    }
    val state = if (app.online) "已连接" else "离线缓存"
    return "${info.libraryName} · ${info.assetCount} 张照片 · ${info.videoCount} 部影片 · $state"
}

private fun countText(count: Int): String = if (count > 0) "$count 个" else "未接入"

// MARK: - 主机

@Composable
private fun MeHostPage(app: LumaApp, onBack: () -> Unit) {
    val tokens = Luma.tokens
    var hosts by remember { mutableStateOf<List<HostDiscovery.DiscoveredHost>>(emptyList()) }
    var searching by remember { mutableStateOf(false) }
    var discoveryError by remember { mutableStateOf<String?>(null) }
    var manualOpen by remember { mutableStateOf(false) }
    var address by remember {
        mutableStateOf(app.session.endpoint?.let { "${it.host}:${it.port}" } ?: "")
    }
    var code by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var manualError by remember { mutableStateOf<String?>(null) }
    var deviceName by remember { mutableStateOf(app.deviceName) }
    var nowSeconds by remember { mutableLongStateOf(System.currentTimeMillis() / 1000) }

    LaunchedEffect(Unit) {
        app.discovery.onHosts = { hosts = it }
        app.discovery.onState = { started, error ->
            discoveryError = error
            searching = started
        }
        app.discovery.start()
        // 4 秒还扫不到就再起一次：路由器偶尔会吞掉第一轮广播。
        delay(4000)
        if (hosts.isEmpty() && app.pairingPrompt == null) app.discovery.refresh()
    }
    DisposableEffect(Unit) {
        onDispose {
            app.discovery.stop()
            app.discovery.onHosts = null
            app.discovery.onState = null
            app.cancelPairing()
        }
    }
    LaunchedEffect(app.pairingPrompt?.requestID) {
        while (app.pairingPrompt != null) {
            nowSeconds = System.currentTimeMillis() / 1000
            delay(1000)
        }
    }
    BackHandler { onBack() }

    MePage("主机", onBack) {
        Spacer(Modifier.height(4.dp))

        val prompt = app.pairingPrompt
        if (prompt != null) {
            MeSectionHeader("等待确认")
            MeCard {
                Column(
                    Modifier.fillMaxWidth().padding(vertical = 14.dp, horizontal = 14.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    Text("在「${prompt.hostName}」上确认", fontSize = 14.sp, color = tokens.text)
                    Spacer(Modifier.height(8.dp))
                    Text(
                        prompt.verifyCode,
                        fontSize = 34.sp,
                        fontWeight = FontWeight.SemiBold,
                        fontFamily = FontFamily.Monospace,
                        color = tokens.text,
                    )
                    Spacer(Modifier.height(8.dp))
                    Text(
                        "核对 Mac 上显示的数字与此处一致，然后点「允许」。",
                        fontSize = 12.sp,
                        color = tokens.text4,
                    )
                    Spacer(Modifier.height(10.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        CircularProgressIndicator(
                            Modifier.size(13.dp),
                            strokeWidth = 1.6.dp,
                            color = tokens.text3,
                        )
                        Spacer(Modifier.width(6.dp))
                        val remain = (prompt.expiresAtEpoch - nowSeconds).coerceAtLeast(0)
                        Text("等待确认 · 还剩 $remain 秒", fontSize = 12.sp, color = tokens.text3)
                    }
                    Spacer(Modifier.height(6.dp))
                    Text(
                        "取消等待",
                        fontSize = 13.sp,
                        color = tokens.accent,
                        modifier = Modifier
                            .clip(CircleShape)
                            .clickable { app.cancelPairing() }
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                    )
                }
            }
        } else if (app.stage == HostStage.Pairing) {
            MeSectionHeader("连接中")
            MeCard {
                Row(
                    Modifier.fillMaxWidth().padding(14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    CircularProgressIndicator(Modifier.size(15.dp), strokeWidth = 1.8.dp)
                    Spacer(Modifier.width(10.dp))
                    Column {
                        Text("正在联系主机…", fontSize = 15.sp, color = tokens.text)
                        Text("请求发出去了，稍等 Mac 上出现确认框。",
                            fontSize = 11.5.sp, color = tokens.text4, modifier = Modifier.padding(top = 2.dp))
                    }
                }
            }
        } else {
            MeSectionHeader("附近的主机", trailing = {
                Text(
                    "刷新",
                    fontSize = 12.sp,
                    color = tokens.accent,
                    modifier = Modifier.clickable { app.discovery.refresh() },
                )
            })
            MeCard {
                if (hosts.isEmpty()) {
                    Row(
                        Modifier.fillMaxWidth().padding(14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        CircularProgressIndicator(Modifier.size(15.dp), strokeWidth = 1.8.dp)
                        Spacer(Modifier.width(10.dp))
                        Column {
                            Text(if (searching) "正在扫描同一 Wi-Fi 下的 Mac…" else "还没有发现主机",
                                fontSize = 15.sp, color = tokens.text)
                            Text(
                                "确认 Mac 已打开「主机模式」；两端不在同一个网段时，在下面手动填地址。",
                                fontSize = 11.5.sp, color = tokens.text4,
                                modifier = Modifier.padding(top = 2.dp),
                            )
                        }
                    }
                } else {
                    hosts.forEachIndexed { index, host ->
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .clickable { if (app.pairingPrompt == null) app.startPairRequest(host) }
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            IconTile(Icons.Outlined.Tv, Pastel.Teal)
                            Spacer(Modifier.width(11.dp))
                            Column(Modifier.weight(1f)) {
                                Text(host.name, fontSize = 15.sp, color = tokens.text)
                                Text(host.address, fontSize = 11.5.sp, color = tokens.text4,
                                    fontFamily = FontFamily.Monospace, modifier = Modifier.padding(top = 2.dp))
                            }
                            Text(
                                if (app.session.hostName == host.name) "已配对" else "连接",
                                fontSize = 13.sp,
                                color = if (app.session.hostName == host.name) tokens.text4 else tokens.accent,
                            )
                        }
                        if (index != hosts.lastIndex) Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
                    }
                }
            }
            MeFooter("两端连同一个 Wi-Fi；Mac 上打开「拾光 · 主机模式」后，主机会出现在这里。点一下，再在 Mac 上点「允许」即可。")

            discoveryError?.let {
                MeCard {
                    Text("查找主机失败：$it", fontSize = 12.sp, color = tokens.text4,
                        modifier = Modifier.padding(14.dp))
                }
            }
            app.pairingError?.let {
                MeCard {
                    Text(it, fontSize = 12.5.sp, color = Color(0xFFE08A3C),
                        modifier = Modifier.padding(14.dp))
                }
            }
        }

        if (app.session.isPaired) {
            MeSectionHeader(if (app.online) "已连接" else "已配对 · 离线")
            MeCard {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clickable { app.reconnect() }
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    IconTile(Icons.Outlined.Tv, Pastel.Teal)
                    Spacer(Modifier.width(11.dp))
                    Column(Modifier.weight(1f)) {
                        Text(app.session.hostName ?: "主机", fontSize = 15.sp, color = tokens.text)
                        Text(
                            "${app.session.endpoint?.let { "${it.host}:${it.port}" } ?: ""} · 拾光主机",
                            fontSize = 11.5.sp,
                            color = tokens.text4,
                            modifier = Modifier.padding(top = 2.dp),
                        )
                    }
                    if (app.loading) {
                        CircularProgressIndicator(Modifier.size(14.dp), strokeWidth = 1.6.dp)
                    } else {
                        Text(
                            if (app.online) "在线" else "离线",
                            fontSize = 11.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = if (app.online) tokens.accent else tokens.text4,
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(if (app.online) tokens.accentSoft else tokens.surface2)
                                .padding(horizontal = 8.dp, vertical = 3.dp),
                        )
                        Spacer(Modifier.width(8.dp))
                        Icon(Icons.Outlined.Refresh, null, tint = tokens.accent, modifier = Modifier.size(15.dp))
                    }
                }
                Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
                Text(
                    "断开这台主机",
                    fontSize = 15.sp,
                    color = tokens.danger,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable {
                            app.unpair()
                            app.showToast("已断开 · 需要时重新配对")
                        }
                        .padding(horizontal = 14.dp, vertical = 13.dp),
                )
            }
            MeFooter(
                if (app.online) "点主机可以重新读取；一台手机同一时刻只连一台主机。"
                else "这台 Mac 现在没回应，图库看的是上次同步的缓存；点主机可以再连一次。",
            )
        }

        MeSectionHeader("手动添加主机")
        MeCard {
            Row(
                Modifier
                    .fillMaxWidth()
                    .clickable { manualOpen = !manualOpen }
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Outlined.Key, null, tint = tokens.text2, modifier = Modifier.size(17.dp))
                Spacer(Modifier.width(11.dp))
                Text("手动填地址与配对码", fontSize = 15.sp, color = tokens.text, modifier = Modifier.weight(1f))
                Text(if (manualOpen) "收起" else "展开", fontSize = 12.sp, color = tokens.accent)
            }
            if (manualOpen) {
                Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
                MeField("主机地址", address, "192.168.1.20:8790", KeyboardType.Uri) {
                    address = it.trim()
                    manualError = null
                }
                MeField("配对码", code, "6 位数字", KeyboardType.NumberPassword) {
                    code = it.filter { ch -> ch.isDigit() }.take(6)
                    manualError = null
                }
                manualError?.let {
                    Text(it, fontSize = 11.5.sp, color = tokens.danger,
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp))
                }
                Box(
                    Modifier
                        .padding(horizontal = 14.dp, vertical = 10.dp)
                        .fillMaxWidth()
                        .height(42.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(
                            if (code.length == 6 && address.isNotBlank() && !busy) tokens.accent
                            else tokens.surface2,
                        )
                        .clickable(enabled = code.length == 6 && address.isNotBlank() && !busy) {
                            busy = true
                            manualError = null
                            app.pair(address, code) { message ->
                                busy = false
                                if (message == null) app.showToast("已连接主机")
                                else manualError = message
                            }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        if (busy) "正在连接…" else "连接",
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (code.length == 6 && address.isNotBlank() && !busy) Color.White else tokens.text3,
                    )
                }
            }
        }
        MeFooter("二维码会直接带地址与配对码连上来；跨网段（广播过不去）时用这条路。配对码 5 分钟内有效。")

        MeSectionHeader("本机名称")
        MeCard {
            MeField(null, deviceName, "留空用系统名称", KeyboardType.Text) { deviceName = it }
            Box(
                Modifier
                    .padding(horizontal = 14.dp, vertical = 8.dp)
                    .fillMaxWidth()
                    .height(38.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(tokens.surface2)
                    .clickable {
                        app.updateDeviceName(deviceName)
                        app.showToast(if (deviceName.isBlank()) "已恢复默认名称" else "已改名为 $deviceName")
                    },
                contentAlignment = Alignment.Center,
            ) {
                Text("保存名称", fontSize = 13.sp, color = tokens.accent)
            }
        }
        MeFooter("主机设备表里显示这个名字；改完重新配对一次就会同步到 Mac。")
        Spacer(Modifier.height(36.dp))
    }
}

/// 图库空状态与旧入口共用的配对页：仍是整页，不是弹窗。
@Composable
fun HostPairPage(app: LumaApp, onBack: () -> Unit) {
    MeHostPage(app, onBack)
}

// MARK: - 技能码

@Composable
private fun MeSkillCodePage(app: LumaApp, onBack: () -> Unit) {
    val tokens = Luma.tokens
    var code by remember { mutableStateOf("") }
    var redeeming by remember { mutableStateOf(false) }
    var errorText by remember { mutableStateOf<String?>(null) }
    var history by remember { mutableStateOf(app.skillHistory()) }
    var serviceAddress by remember { mutableStateOf(app.clientPrefs.skillServiceAddress) }
    var showAddress by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    BackHandler { onBack() }
    MePage("技能码", onBack) {

        MeSectionHeader("输入技能码")
        MeCard {
            val focus = remember { FocusRequester() }
            LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
            Box(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 12.dp)) {
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    repeat(5) { index ->
                        val char = code.getOrNull(index)?.toString().orEmpty()
                        Box(
                            Modifier
                                .weight(1f)
                                .height(52.dp)
                                .clip(RoundedCornerShape(11.dp))
                                .background(tokens.surface2)
                                .border(
                                    width = if (char.isNotEmpty()) 1.dp else 0.5.dp,
                                    color = if (char.isNotEmpty()) MobileBrand.gold.copy(alpha = 0.65f) else tokens.line,
                                    shape = RoundedCornerShape(11.dp),
                                ),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(char, fontSize = 22.sp, fontWeight = FontWeight.SemiBold,
                                fontFamily = FontFamily.Monospace, color = tokens.text)
                        }
                    }
                }
                // 真输入框压在格子上面：点哪都聚焦，输满 5 位自动截断。
                BasicTextField(
                    value = code,
                    onValueChange = {
                        code = it.filter { ch -> ch.isDigit() }.take(5)
                        errorText = null
                    },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    modifier = Modifier
                        .matchParentSize()
                        .alpha(0f)
                        .focusRequester(focus),
                )
            }
            Box(
                Modifier
                    .padding(horizontal = 14.dp, vertical = 6.dp)
                    .fillMaxWidth()
                    .height(44.dp)
                    .clip(RoundedCornerShape(11.dp))
                    .background(if (code.length == 5 && !redeeming) MobileBrand.gold else tokens.surface3)
                    .clickable(enabled = code.length == 5 && !redeeming) {
                        redeeming = true
                        errorText = null
                        scope.launch {
                            val message = app.redeemSkill(code)
                            redeeming = false
                            history = app.skillHistory()
                            if (message != null && message.contains("兑换成功") || message?.contains("装过") == true) {
                                app.showToast(message)
                                code = ""
                            } else {
                                errorText = message
                            }
                        }
                    },
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    if (redeeming) "正在兑换…" else "兑换",
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = if (code.length == 5 && !redeeming) Color.White else tokens.text4,
                )
            }
            errorText?.let {
                Text(it, fontSize = 11.5.sp, color = tokens.danger,
                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp))
            }
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(
                    if (app.session.isPaired) Icons.Outlined.Tv else Icons.Outlined.Cloud,
                    null, tint = tokens.text4, modifier = Modifier.size(13.dp),
                )
                Spacer(Modifier.width(6.dp))
                Text(
                    if (app.session.isPaired) "发码服务 · ${app.session.hostName ?: "主机"}"
                    else (serviceAddress.ifBlank { "还没有发码服务" }),
                    fontSize = 10.5.sp,
                    color = tokens.text3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (!app.session.isPaired) {
                    Text(
                        if (showAddress) "收起" else "填地址",
                        fontSize = 10.5.sp,
                        color = tokens.accent,
                        modifier = Modifier.clickable { showAddress = !showAddress },
                    )
                }
            }
            if (showAddress && !app.session.isPaired) {
                MeField(null, serviceAddress, "192.168.1.20:8790", KeyboardType.Uri) {
                    serviceAddress = it.trim()
                    app.clientPrefs.skillServiceAddress = serviceAddress
                }
            }
        }
        MeFooter("码面不含地址与账号；配置文件只对本机私钥可解，换设备需要重新发码。")

        MeSectionHeader("兑换历史")
        MeCard {
            if (history.isEmpty()) {
                Text("还没有兑换过技能码", fontSize = 13.sp, color = tokens.text4,
                    modifier = Modifier.padding(14.dp))
            } else {
                history.forEachIndexed { index, entry ->
                    SkillHistoryRow(entry)
                    if (index != history.lastIndex) Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
                }
            }
        }
        Spacer(Modifier.height(36.dp))
    }
}

@Composable
private fun SkillHistoryRow(entry: SkillHistoryEntry) {
    val tokens = Luma.tokens
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(28.dp)
                .clip(RoundedCornerShape(7.dp))
                .background(MobileBrand.gold.copy(alpha = 0.12f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Outlined.Key, null, tint = MobileBrand.gold, modifier = Modifier.size(14.dp))
        }
        Spacer(Modifier.width(11.dp))
        Column(Modifier.weight(1f)) {
            Text("技能码 ${entry.code}", fontSize = 14.sp, fontWeight = FontWeight.Medium,
                fontFamily = FontFamily.Monospace, color = tokens.text)
            val parts = buildList {
                add(if (entry.installedCount > 0) "装入 ${entry.installedCount} 个源" else "源已在库中")
                if (entry.sourceNames.isNotEmpty()) add(entry.sourceNames.take(2).joinToString(" / "))
                entry.serviceName?.takeIf { it.isNotBlank() }?.let { add(it) }
            }
            Text(parts.joinToString(" · "), fontSize = 11.sp, color = tokens.text4,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(top = 2.dp))
        }
        Text(
            Instant.ofEpochMilli(entry.redeemedAt).atZone(ZoneId.systemDefault())
                .format(DateTimeFormatter.ofPattern("M/d HH:mm", Locale.CHINA)),
            fontSize = 10.sp,
            color = tokens.text4,
        )
    }
}

// MARK: - 观看足迹

private enum class TrailFilter(val label: String, val kind: String?, val icon: ImageVector?) {
    All("全部", null, null),
    Cinema("影院", "cinema", Icons.Outlined.Movie),
    Resource("资源", "resource", Icons.Outlined.PlayCircle),
    TV("电视", "tv", Icons.Outlined.LiveTv),
}

/// 与 iOS `PhoneWatchTrailView` 同一套结构：分类胶囊 + 「最近在看」大卡 + 按天分组的行。
/// 点一条影视 push 到详情页（详情页自己续到那一集），点电视条目回到电视页。
@Composable
private fun MeWatchTrailPage(app: LumaApp, onBack: () -> Unit, push: (MeRoute) -> Unit) {
    val tokens = Luma.tokens
    var filter by remember { mutableStateOf(TrailFilter.All) }
    LaunchedEffect(Unit) { app.refreshTrail() }
    BackHandler { onBack() }

    val all = app.trailEntries
    val filtered = all.filter { filter.kind == null || it.kind == filter.kind }

    fun open(entry: TrailEntry) {
        if (entry.isLive) {
            app.tab = PhoneTab.TV
            app.showToast("回到电视 · ${entry.subtitle ?: entry.title}")
            return
        }
        val itemID = entry.key.removePrefix("catalog:").removePrefix(entry.sourceID + ":")
        val wire = (app.cinemaSources + app.catalogSources).firstOrNull { it.id == entry.sourceID }
        if (wire != null && itemID.isNotBlank() && itemID != entry.key) {
            push(
                MeRoute.TrailDetail(
                    source = CatalogSource.fromHost(wire),
                    item = CatalogItem(itemID, entry.title, entry.coverURL, ""),
                    kind = entry.kind,
                ),
            )
        } else {
            app.playTrail(entry)
        }
    }

    fun remove(entry: TrailEntry) {
        app.removeTrail(entry.key)
        app.showToast("已从足迹移除 · ${entry.title}")
    }

    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("观看足迹", onBack)
        Column(
            Modifier
                .fillMaxWidth()
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(top = 6.dp, bottom = 110.dp),
        ) {
            if (all.isEmpty()) {
                Box(Modifier.fillMaxWidth().padding(top = 34.dp)) {
                    PhoneEmptyState(
                        Icons.Outlined.DirectionsWalk,
                        "还没有留下足迹",
                        "看过的片子、听过的台都会停在这里；下次从这一束光继续。",
                    )
                }
                return@Column
            }

            TrailFilterBar(all, filter) { filter = it }

            if (filtered.isEmpty()) {
                Box(Modifier.fillMaxWidth().padding(top = 18.dp)) {
                    PhoneEmptyState(
                        Icons.Outlined.DirectionsWalk,
                        "${filter.label}还没有足迹",
                        "换一个分类看看，或去${filter.label}留一段。",
                    )
                }
                return@Column
            }

            TrailHeroCard(filtered.first()) { open(filtered.first()) }

            trailDayGroups(filtered).forEach { group ->
                TrailDayHeader(group)
                TrailDayCard(group.entries, ::open, ::remove)
            }
            Text(
                "足迹只存在这台设备上，不上传主机。",
                fontSize = 10.5.sp,
                color = tokens.text4,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
            )
        }
    }
}

@Composable
private fun TrailFilterBar(all: List<TrailEntry>, filter: TrailFilter, onSelect: (TrailFilter) -> Unit) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = LumaSpace.page, vertical = 2.dp),
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        TrailFilter.entries.forEach { item ->
            val selected = filter == item
            val fg = if (selected) (if (tokens.isDark) MobileBrand.glow else MobileBrand.ember) else tokens.text3
            val count = if (item.kind == null) all.size else all.count { it.kind == item.kind }
            Row(
                Modifier
                    .clip(CircleShape)
                    .background(if (selected) MobileBrand.amber.copy(alpha = 0.20f) else tokens.surface)
                    .border(
                        0.5.dp,
                        if (selected) MobileBrand.gold.copy(alpha = 0.45f) else tokens.line,
                        CircleShape,
                    )
                    .clickable { onSelect(item) }
                    .padding(horizontal = 11.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                item.icon?.let { Icon(it, null, tint = fg, modifier = Modifier.size(10.dp)) }
                Text(
                    item.label,
                    fontSize = 11.5.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                    color = fg,
                )
                Text(
                    "$count",
                    fontSize = 9.5.sp,
                    fontWeight = FontWeight.Medium,
                    color = fg.copy(alpha = 0.72f),
                )
            }
        }
    }
}

/// 「最近在看」：整宽大卡，封面铺满、底部压字；直播走暗底 + 光圈弧线 + 台标。
@Composable
private fun TrailHeroCard(entry: TrailEntry, onOpen: () -> Unit) {
    val tokens = Luma.tokens
    Box(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page, vertical = 14.dp)
            .height(208.dp)
            .clip(RoundedCornerShape(16.dp))
            .border(0.5.dp, tokens.line, RoundedCornerShape(16.dp))
            .clickable { onOpen() },
    ) {
        if (entry.isLive) {
            LiveTrailBackdrop(entry)
        } else {
            Box(Modifier.fillMaxSize().background(tokens.surface2)) {
                LumaImage(entry.coverURL.takeIf { it.isNotBlank() }, Modifier.fillMaxSize())
            }
        }
        Box(
            Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        listOf(
                            Color.Black.copy(alpha = if (entry.isLive) 0.18f else 0.10f),
                            Color.Black.copy(alpha = if (entry.isLive) 0.62f else 0.82f),
                        ),
                    ),
                ),
        )
        Column(Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(14.dp)) {
            Text(
                "最近在看",
                fontSize = 9.5.sp,
                fontWeight = FontWeight.Medium,
                letterSpacing = 1.6.sp,
                color = MobileBrand.glow,
            )
            Text(
                entry.title,
                fontSize = 20.sp,
                fontWeight = FontWeight.SemiBold,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 7.dp),
            )
            Text(
                trailHeroLine(entry),
                fontSize = 11.sp,
                color = Color.White.copy(alpha = 0.72f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 7.dp),
            )
            if (!entry.isLive && entry.positionMs > 0) {
                TrailProgressBar(
                    fraction = trailFraction(entry),
                    tint = MobileBrand.gold,
                    modifier = Modifier.padding(top = 8.dp),
                )
            }
            Row(
                Modifier
                    .padding(top = 8.dp)
                    .clip(CircleShape)
                    .background(MobileBrand.amber.copy(alpha = 0.22f))
                    .border(0.5.dp, MobileBrand.gold.copy(alpha = 0.45f), CircleShape)
                    .padding(horizontal = 12.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Icon(
                    if (entry.isLive) Icons.Outlined.LiveTv else Icons.Filled.PlayArrow,
                    null,
                    tint = MobileBrand.glow,
                    modifier = Modifier.size(9.dp),
                )
                Text(
                    if (entry.isLive) "回到电视" else if (entry.positionMs > 0) "接着看" else "打开",
                    fontSize = 11.5.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = MobileBrand.glow,
                )
            }
        }
    }
}

@Composable
private fun LiveTrailBackdrop(entry: TrailEntry) {
    val tokens = Luma.tokens
    Box(
        Modifier
            .fillMaxSize()
            .background(
                Brush.linearGradient(
                    listOf(Color(0xFF33231A), Color(0xFF140F0D)),
                ),
            ),
    ) {
        Canvas(Modifier.fillMaxSize()) {
            val big = 246.dp.toPx()
            drawArc(
                color = MobileBrand.gold.copy(alpha = 0.20f),
                startAngle = 22f,
                sweepAngle = 137f,
                useCenter = false,
                topLeft = Offset(size.width * 0.55f, -size.height * 0.28f),
                size = Size(big, big),
                style = Stroke(width = 1.dp.toPx(), cap = StrokeCap.Round),
            )
            val larger = 330.dp.toPx()
            drawArc(
                color = MobileBrand.amber.copy(alpha = 0.13f),
                startAngle = 187f,
                sweepAngle = 130f,
                useCenter = false,
                topLeft = Offset(size.width * 0.58f, -size.height * 0.12f),
                size = Size(larger, larger),
                style = Stroke(width = 0.8.dp.toPx(), cap = StrokeCap.Round),
            )
        }
        Box(
            Modifier
                .align(Alignment.TopEnd)
                .padding(16.dp)
                .size(76.dp)
                .clip(RoundedCornerShape(18.dp))
                .background(Color.White.copy(alpha = 0.05f))
                .border(0.5.dp, Color.White.copy(alpha = 0.12f), RoundedCornerShape(18.dp)),
            contentAlignment = Alignment.Center,
        ) {
            if (entry.coverURL.isNotBlank()) {
                LumaImage(entry.coverURL, Modifier.fillMaxSize(), contentScale = ContentScale.Fit)
            } else {
                Icon(
                    Icons.Outlined.Tv, null,
                    tint = MobileBrand.gold.copy(alpha = 0.55f),
                    modifier = Modifier.size(26.dp),
                )
            }
        }
    }
}

private data class TrailDay(val date: LocalDate, val entries: List<TrailEntry>)

private fun trailDayGroups(entries: List<TrailEntry>): List<TrailDay> {
    val zone = ZoneId.systemDefault()
    val buckets = LinkedHashMap<LocalDate, MutableList<TrailEntry>>()
    entries.forEach { entry ->
        val day = Instant.ofEpochMilli(entry.updatedAt).atZone(zone).toLocalDate()
        buckets.getOrPut(day) { mutableListOf() }.add(entry)
    }
    return buckets.entries.sortedByDescending { it.key }.map { TrailDay(it.key, it.value) }
}

@Composable
private fun TrailDayHeader(group: TrailDay) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .padding(start = LumaSpace.page, end = LumaSpace.page, top = 12.dp, bottom = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            Icons.Outlined.DirectionsWalk, null,
            tint = MobileBrand.amber,
            modifier = Modifier.size(12.dp),
        )
        Spacer(Modifier.width(6.dp))
        Text(
            trailDayTitle(group.date),
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            color = tokens.text2,
        )
        Spacer(Modifier.width(7.dp))
        Box(
            Modifier
                .weight(1f)
                .height(0.5.dp)
                .background(
                    Brush.horizontalGradient(
                        listOf(MobileBrand.gold.copy(alpha = 0.35f), tokens.line.copy(alpha = 0f)),
                    ),
                ),
        )
        Spacer(Modifier.width(7.dp))
        Text("${group.entries.size} 条", fontSize = 9.5.sp, color = tokens.text4)
    }
}

@Composable
private fun TrailDayCard(entries: List<TrailEntry>, onOpen: (TrailEntry) -> Unit, onRemove: (TrailEntry) -> Unit) {
    val tokens = Luma.tokens
    Column(
        Modifier
            .padding(horizontal = LumaSpace.page)
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(tokens.surface)
            .border(0.5.dp, tokens.line, RoundedCornerShape(14.dp)),
    ) {
        entries.forEachIndexed { index, entry ->
            TrailRow(entry, { onOpen(entry) }, { onRemove(entry) })
            if (index != entries.lastIndex) {
                Hairline(Modifier.padding(start = 72.dp))
            }
        }
    }
}

@Composable
private fun TrailRow(entry: TrailEntry, onOpen: () -> Unit, onRemove: () -> Unit) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            // 长按移除：iOS 用 contextMenu，这里用同义的长按，仍不弹任何面板。
            .pointerInput(entry.key) {
                detectTapGestures(onTap = { onOpen() }, onLongPress = { onRemove() })
            }
            .padding(horizontal = 12.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(width = 48.dp, height = 66.dp)
                .clip(RoundedCornerShape(8.dp))
                .background(tokens.surface2)
                .border(0.5.dp, tokens.line, RoundedCornerShape(8.dp)),
        ) {
            LumaImage(entry.coverURL.takeIf { it.isNotBlank() }, Modifier.fillMaxSize())
            if (!entry.isLive && entry.positionMs > 0) {
                Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.18f)))
                TrailProgressBar(
                    fraction = trailFraction(entry),
                    tint = MobileBrand.gold,
                    modifier = Modifier.align(Alignment.BottomCenter).padding(horizontal = 4.dp, vertical = 4.dp),
                )
            }
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(
                entry.title,
                fontSize = 14.sp,
                fontWeight = FontWeight.Medium,
                color = tokens.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Row(
                Modifier.padding(top = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                TrailDomainChip(entry.kind)
                if (entry.sourceName.isNotBlank()) {
                    Text(
                        entry.sourceName,
                        fontSize = 10.5.sp,
                        color = tokens.text4,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            Text(
                trailDetailLine(entry),
                fontSize = 10.sp,
                color = tokens.text4,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 4.dp),
            )
        }
        Spacer(Modifier.width(6.dp))
        Column(horizontalAlignment = Alignment.End) {
            Text(
                trailTimeOfDay(entry.updatedAt),
                fontSize = 10.sp,
                fontWeight = FontWeight.Medium,
                color = tokens.text3,
            )
            if (entry.isLive) {
                Text(
                    "直播",
                    fontSize = 9.sp,
                    fontWeight = FontWeight.Medium,
                    color = if (tokens.isDark) MobileBrand.glow else MobileBrand.ember,
                    modifier = Modifier
                        .padding(top = 4.dp)
                        .clip(CircleShape)
                        .background(MobileBrand.amber.copy(alpha = 0.20f))
                        .padding(horizontal = 6.dp, vertical = 1.5.dp),
                )
            } else if (entry.durationMs > entry.positionMs) {
                Text(
                    "剩 ${trailClock(entry.durationMs - entry.positionMs)}",
                    fontSize = 10.sp,
                    fontWeight = FontWeight.Medium,
                    color = tokens.text3,
                    modifier = Modifier.padding(top = 4.dp),
                )
            }
            Text(
                "›",
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                color = tokens.text4,
                modifier = Modifier.padding(top = 2.dp),
            )
        }
    }
}

@Composable
private fun TrailDomainChip(kind: String) {
    val tokens = Luma.tokens
    val (title, tint) = when (kind) {
        "resource" -> "资源" to MobileBrand.gold
        "tv" -> "电视" to MobileBrand.ember
        else -> "影院" to MobileBrand.amber
    }
    Text(
        title,
        fontSize = 8.5.sp,
        fontWeight = FontWeight.Medium,
        color = if (tokens.isDark) tint else MobileBrand.ember,
        modifier = Modifier
            .clip(CircleShape)
            .background(tint.copy(alpha = 0.14f))
            .padding(horizontal = 4.5.dp, vertical = 1.dp),
    )
}

@Composable
private fun TrailProgressBar(fraction: Float, tint: Color, modifier: Modifier = Modifier) {
    Box(
        modifier
            .fillMaxWidth()
            .height(2.5.dp)
            .clip(CircleShape)
            .background(Color.White.copy(alpha = 0.22f)),
    ) {
        Box(
            Modifier
                .fillMaxWidth(fraction.coerceIn(0.02f, 1f))
                .fillMaxHeight()
                .clip(CircleShape)
                .background(tint),
        )
    }
}

private fun trailFraction(entry: TrailEntry): Float {
    if (entry.durationMs <= 0) return 0.04f
    return (entry.positionMs.toFloat() / entry.durationMs).coerceIn(0.02f, 1f)
}

private fun trailHeroLine(entry: TrailEntry): String =
    if (entry.isLive) "${entry.sourceName} · 上次 ${trailTimeOfDay(entry.updatedAt)}"
    else trailDetailLine(entry)

private fun trailDetailLine(entry: TrailEntry): String {
    if (entry.isLive) return "上次观看 · ${trailDayTitle(trailDate(entry.updatedAt))}"
    if (entry.positionMs <= 0 && entry.durationMs <= 0) {
        return "上次观看 · ${trailDayTitle(trailDate(entry.updatedAt))}"
    }
    val parts = buildList {
        if (entry.episodes.isNotEmpty()) add("第 ${entry.index + 1} 集")
        add("看到 ${trailClock(entry.positionMs)}")
        if (entry.durationMs > 0) add("共 ${trailClock(entry.durationMs)}")
    }
    return parts.joinToString(" · ")
}

private fun trailDate(epochMs: Long): LocalDate =
    Instant.ofEpochMilli(epochMs).atZone(ZoneId.systemDefault()).toLocalDate()

private fun trailDayTitle(date: LocalDate): String {
    val today = LocalDate.now(ZoneId.systemDefault())
    return when (date) {
        today -> "今天"
        today.minusDays(1) -> "昨天"
        else -> "${date.monthValue}月${date.dayOfMonth}日"
    }
}

/// `HH:mm`，与 iOS 足迹右侧的时间同一格式。
private fun trailTimeOfDay(epochMs: Long): String =
    Instant.ofEpochMilli(epochMs).atZone(ZoneId.systemDefault())
        .format(DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA))

/// 播放位置 / 时长：`mm:ss`，超过一小时补上小时段。
private fun trailClock(ms: Long): String {
    val total = (ms / 1000).coerceAtLeast(0)
    val hours = total / 3600
    val minutes = (total % 3600) / 60
    val seconds = total % 60
    return if (hours > 0) String.format(Locale.US, "%d:%02d:%02d", hours, minutes, seconds)
    else String.format(Locale.US, "%02d:%02d", minutes, seconds)
}

// MARK: - 刮削与资料

@Composable
private fun MeScrapePage(app: LumaApp, onBack: () -> Unit) {
    val tokens = Luma.tokens
    var tmdb by remember { mutableStateOf(app.clientPrefs.tmdbKey) }
    var douban by remember { mutableStateOf(app.clientPrefs.doubanCookie) }
    var testing by remember { mutableStateOf(false) }
    var testResult by remember { mutableStateOf<String?>(null) }
    var testOk by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    BackHandler { onBack() }
    MePage("刮削与资料", onBack) {
        MeSectionHeader("TMDB API Key", trailing = {
            Text(
                if (app.clientPrefs.tmdbKey.isNotBlank()) "已配置" else "未配置",
                fontSize = 12.sp,
                color = if (app.clientPrefs.tmdbKey.isNotBlank()) tokens.ok else tokens.text4,
            )
        })
        MeCard {
            MeField(null, tmdb, "粘贴 v3 Key", KeyboardType.Text) { tmdb = it.trim() }
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    if (testing) "测试中…" else "测试连接",
                    fontSize = 13.sp,
                    color = tokens.accent,
                    modifier = Modifier.clickable(enabled = !testing) {
                        testing = true
                        testResult = null
                        scope.launch {
                            val (ok, message) = testTMDB(tmdb)
                            testing = false
                            testOk = ok
                            testResult = message
                        }
                    },
                )
                Spacer(Modifier.width(10.dp))
                testResult?.let {
                    Text(it, fontSize = 12.sp, color = if (testOk) tokens.ok else tokens.danger)
                }
            }
        }
        MeFooter("详情页的海报、评分、简介与演员表来自这里。密钥只存本机，不上传。")

        MeSectionHeader("豆瓣登录态（可选）", trailing = {
            Text(
                if (app.clientPrefs.doubanCookie.isNotBlank()) "已配置" else "未配置",
                fontSize = 12.sp,
                color = if (app.clientPrefs.doubanCookie.isNotBlank()) tokens.ok else tokens.text4,
            )
        })
        MeCard {
            MeField(null, douban, "粘贴 douban.com 的 Cookie", KeyboardType.Text) { douban = it.trim() }
        }
        MeFooter("豆瓣用来补中文评分与简介；不填也能只用 TMDB。")

        MeSectionHeader("")
        MeCard {
            MeValueRow(Icons.Outlined.Lock, "凭据存在哪", "本机私有存储")
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.Bolt, "未配置时", "快速通道", last = true)
        }
        MeFooter("没配置刮削时详情页不发任何 TMDB / 豆瓣请求，直接用站点自带的数据渲染，加载更快。")

        Box(
            Modifier
                .padding(horizontal = LumaSpace.page, vertical = 12.dp)
                .fillMaxWidth()
                .height(44.dp)
                .clip(RoundedCornerShape(11.dp))
                .background(tokens.surface2)
                .clickable {
                    app.clientPrefs.tmdbKey = tmdb
                    app.clientPrefs.doubanCookie = douban
                    app.showToast("刮削配置已保存到本机")
                },
            contentAlignment = Alignment.Center,
        ) {
            Text("保存到本机", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = tokens.accent)
        }
        Spacer(Modifier.height(36.dp))
    }
}

private suspend fun testTMDB(key: String): Pair<Boolean, String> = withContext(Dispatchers.IO) {
    if (key.isBlank()) return@withContext false to "先填 TMDB API Key（v3）"
    runCatching {
        val connection = (java.net.URL("https://api.themoviedb.org/3/configuration?api_key=$key")
            .openConnection() as java.net.HttpURLConnection).apply {
            connectTimeout = 8_000
            readTimeout = 12_000
        }
        try {
            if (connection.responseCode in 200..299) true to "TMDB 连接正常"
            else if (connection.responseCode == 401) false to "Key 无效或已停用"
            else false to "TMDB 返回 ${connection.responseCode}"
        } finally {
            connection.disconnect()
        }
    }.getOrElse { false to "连不上 TMDB" }
}

// MARK: - 网盘

@Composable
private fun MeCloudPage(app: LumaApp, onBack: () -> Unit, push: (MeRoute) -> Unit) {
    val tokens = Luma.tokens
    var adding by remember { mutableStateOf(false) }
    BackHandler { if (adding) adding = false else onBack() }

    MePage("网盘", onBack) {
        if (adding) {
            CloudAddForm(app) { adding = false }
        } else {
            MeSectionHeader("已添加", trailing = {
                Text("添加", fontSize = 12.5.sp, color = tokens.accent,
                    modifier = Modifier.clickable { adding = true })
            })
            MeCard {
                if (app.cloudAccounts.isEmpty()) {
                    Text("还没有网盘 · WebDAV（群晖 / 威联通 / 坚果云 / Alist）都能接",
                        fontSize = 12.5.sp, color = tokens.text4,
                        modifier = Modifier.padding(14.dp))
                } else {
                    app.cloudAccounts.forEachIndexed { index, account ->
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .clickable { push(MeRoute.CloudBrowse(account)) }
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            IconTile(Icons.Outlined.Cloud, Pastel.Teal)
                            Spacer(Modifier.width(11.dp))
                            Column(Modifier.weight(1f)) {
                                Text(account.name, fontSize = 15.sp, color = tokens.text)
                                Text(account.domain, fontSize = 11.5.sp, color = tokens.text4,
                                    modifier = Modifier.padding(top = 2.dp))
                            }
                            Icon(
                                Icons.Outlined.Delete, "删除", tint = tokens.text4,
                                modifier = Modifier
                                    .size(18.dp)
                                    .clickable {
                                        app.removeCloudAccount(account.id)
                                        app.showToast("已移除 ${account.name}")
                                    },
                            )
                        }
                        if (index != app.cloudAccounts.lastIndex) {
                            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
                        }
                    }
                }
            }
            MeFooter("网盘只保存账户与目录；打开视频时由本机直连 WebDAV 播放。")
        }
        Spacer(Modifier.height(36.dp))
    }
}

@Composable
private fun CloudAddForm(app: LumaApp, onDone: () -> Unit) {
    val tokens = Luma.tokens
    var name by remember { mutableStateOf("") }
    var address by remember { mutableStateOf("") }
    var user by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()

    MeSectionHeader("添加网盘")
    MeCard {
        MeField("名称", name, "家里的群晖", KeyboardType.Text) { name = it }
        MeField("地址", address, "https://dav.example.com/remote.php/dav", KeyboardType.Uri) { address = it.trim() }
        MeField("用户名", user, "可选", KeyboardType.Text) { user = it }
        MeField("密码", password, "可选", KeyboardType.Password) { password = it }
        error?.let {
            Text(it, fontSize = 11.5.sp, color = tokens.danger,
                modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp))
        }
        Box(
            Modifier
                .padding(horizontal = 14.dp, vertical = 10.dp)
                .fillMaxWidth()
                .height(42.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(if (address.isNotBlank() && !busy) tokens.accent else tokens.surface2)
                .clickable(enabled = address.isNotBlank() && !busy) {
                    busy = true
                    error = null
                    val account = CloudAccount(
                        id = "cloud-${System.currentTimeMillis()}",
                        name = name.ifBlank { runCatching { java.net.URI(WebDAV.normalizeBase(address)).host ?: "网盘" }.getOrDefault("网盘") },
                        baseURL = WebDAV.normalizeBase(address),
                        username = user,
                        password = password,
                    )
                    scope.launch {
                        val result = runCatching { withContext(Dispatchers.IO) { WebDAV.list(account, "/") } }
                        busy = false
                        result
                            .onSuccess {
                                app.addCloudAccount(account)
                                app.showToast("已添加 ${account.name}")
                                onDone()
                            }
                            .onFailure { error = it.message ?: "连不上这个地址" }
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            Text(
                if (busy) "正在连接…" else "连接并保存",
                fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (address.isNotBlank() && !busy) Color.White else tokens.text3,
            )
        }
    }
    MeFooter("地址填到 WebDAV 根目录；坚果云 / Alist 需要用它给的专用密码。")
}

@Composable
private fun MeCloudBrowsePage(
    app: LumaApp,
    account: CloudAccount,
    onBack: () -> Unit,
    push: (MeRoute) -> Unit,
) {
    val tokens = Luma.tokens
    var path by remember { mutableStateOf("/") }
    var entries by remember { mutableStateOf<List<CloudEntry>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    val headers = remember(account) { WebDAV.authHeaders(account) }

    LaunchedEffect(path) {
        loading = true
        error = null
        runCatching { withContext(Dispatchers.IO) { WebDAV.list(account, path) } }
            .onSuccess { entries = it }
            .onFailure { error = it.message ?: "读不到目录"; entries = emptyList() }
        loading = false
    }
    BackHandler { if (path != "/") path = path.substringBeforeLast('/').ifBlank { "/" } else onBack() }

    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader(account.name, onBack, trailing = {
            Text(path, fontSize = 10.5.sp, color = tokens.text4, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.width(150.dp))
        })
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(bottom = 110.dp)) {
            when {
                loading -> Row(
                    Modifier.fillMaxWidth().padding(24.dp),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 1.8.dp)
                    Spacer(Modifier.width(8.dp))
                    Text("正在读取…", fontSize = 13.sp, color = tokens.text4)
                }
                error != null -> Text(error!!, fontSize = 12.5.sp, color = tokens.danger,
                    modifier = Modifier.padding(14.dp))
                entries.isEmpty() -> Text("这个目录是空的", fontSize = 13.sp, color = tokens.text4,
                    modifier = Modifier.padding(14.dp))
                else -> MeCard {
                    entries.forEachIndexed { index, entry ->
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .clickable {
                                    when {
                                        entry.isDirectory -> path = entry.path
                                        entry.isVideo -> app.play(
                                            PlayRequest(
                                                title = entry.name,
                                                url = WebDAV.fileURL(account, entry.path),
                                                headers = headers,
                                                isHLS = entry.name.endsWith(".m3u8", true),
                                                kind = "resource",
                                                sourceName = account.name,
                                            ),
                                        )
                                        entry.isImage -> push(MeRoute.CloudImage(account, entry.path, entry.name))
                                    }
                                }
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Icon(
                                when {
                                    entry.isDirectory -> Icons.Outlined.Folder
                                    entry.isVideo -> Icons.Outlined.PlayCircle
                                    else -> Icons.Outlined.Image
                                },
                                null,
                                tint = if (entry.isDirectory) Pastel.Teal else tokens.text3,
                                modifier = Modifier.size(18.dp),
                            )
                            Spacer(Modifier.width(11.dp))
                            Text(entry.name, fontSize = 14.5.sp, color = tokens.text,
                                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                            Text(if (entry.isDirectory) "" else formatBytes(entry.size),
                                fontSize = 11.sp, color = tokens.text4)
                        }
                        if (index != entries.lastIndex) Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
                    }
                }
            }
        }
    }
}

@Composable
private fun MeCloudImagePage(route: MeRoute.CloudImage, onBack: () -> Unit) {
    val tokens = Luma.tokens
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(Color.Black)) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("‹", fontSize = 22.sp, color = Color.White,
                modifier = Modifier.clip(CircleShape).clickable { onBack() }.padding(horizontal = 10.dp))
            Text(route.title, fontSize = 14.sp, color = Color.White, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        }
        LumaImage(
            WebDAV.fileURL(route.account, route.path),
            Modifier.fillMaxSize(),
            headers = WebDAV.authHeaders(route.account),
            contentScale = androidx.compose.ui.layout.ContentScale.Fit,
        )
    }
}

// MARK: - 播放与投屏

private val bufferProfiles = listOf(
    Triple("thrifty", "省流", "只缓冲几秒，适合移动网络"),
    Triple("balanced", "均衡", "默认档位"),
    Triple("smooth", "流畅", "缓冲更长，弱网少卡顿"),
)

@Composable
private fun MePlaybackPage(app: LumaApp, onBack: () -> Unit) {
    val tokens = Luma.tokens
    var buffer by remember { mutableStateOf(app.clientPrefs.bufferProfile) }
    var pip by remember { mutableStateOf(app.clientPrefs.pictureInPicture) }
    var night by remember { mutableStateOf(app.clientPrefs.nightMode) }
    BackHandler { onBack() }

    MePage("播放与投屏", onBack) {
        MeSectionHeader("播放")
        MeCard {
            MeValueRow(Icons.Outlined.Tv, "默认画质", "4K HDR")
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.Subtitles, "默认字幕", "简体中文")
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.VolumeUp, "默认音轨", "原声")
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.Speed, "默认倍速", "1.0×")
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            val index = bufferProfiles.indexOfFirst { it.first == buffer }.coerceAtLeast(0)
            MeRow(
                Icons.Outlined.Timer, Pastel.Gray, "播放缓冲",
                "${bufferProfiles[index].second} · 与 Mac 端同一档位",
                bufferProfiles[index].second,
            ) {
                buffer = bufferProfiles[(index + 1) % bufferProfiles.size].first
                app.clientPrefs.bufferProfile = buffer
                app.showToast("缓冲：${bufferProfiles[(index + 1) % bufferProfiles.size].second}")
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(
                Icons.Outlined.PictureInPictureAlt, Pastel.Purple, "画中画", "播放中上滑回桌面自动小窗",
                pip,
            ) {
                pip = it
                app.clientPrefs.pictureInPicture = it
                app.showToast(if (it) "已开启 · 画中画" else "已关闭 · 画中画")
            }
        }

        MeSectionHeader("投屏")
        MeCard {
            val lastCast = remember { CastStore.last(app.context) }
            MeRow(
                Icons.Outlined.Cast, Pastel.Blue, "无线投屏",
                "系统屏幕镜像 · 在系统页面里选电视",
            ) {
                openSystemMirror(app.context)
                app.showToast("在系统页面里选电视 / 无线显示")
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(
                Icons.Outlined.Tv, Pastel.Green,
                lastCast?.name ?: "上次投屏",
                if (lastCast != null) "上次投过的电视 · 播放器里一键再投"
                else "还没投过 · 播放时点右上角「投屏」",
            ) {
                app.showToast(
                    if (lastCast != null) "播放时点右上角「投屏」选 ${lastCast.name}"
                    else "播放时点右上角「投屏」选电视",
                )
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.Tv, Pastel.Gray, "电视遥控器", "方向键、键盘、语音、投屏") {
                app.showToast("先配对电视才能遥控")
            }
        }
        MeFooter("播放时点右上角「投屏」即可选设备；点「横屏」把画面转成横屏，退出播放器自动转回。")

        MeSectionHeader("观看")
        MeCard {
            MeToggleRow(Icons.Outlined.Timer, Pastel.Indigo, "夜览", "整页压一层暖色，晚上看片不刺眼", night) {
                night = it
                app.clientPrefs.nightMode = it
                app.prefs.nightMode = it
                app.showToast(if (it) "已开启 · 夜览" else "已关闭 · 夜览")
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.Timer, Pastel.Gray, "睡眠定时", "播放结束自动暂停", "关闭") {
                app.showToast("睡眠定时：当前关闭")
            }
        }
        Spacer(Modifier.height(36.dp))
    }
}

// MARK: - 相册回传

@Composable
private fun MeUploadPage(app: LumaApp, onBack: () -> Unit) {
    val tokens = Luma.tokens
    var auto by remember { mutableStateOf(app.clientPrefs.autoUpload) }
    var wifiOnly by remember { mutableStateOf(app.clientPrefs.wifiOnlyUpload) }
    BackHandler { onBack() }

    MePage("相册回传", onBack) {
        MeSectionHeader("回传")
        MeCard {
            MeToggleRow(Icons.Outlined.PhotoLibrary, Pastel.Green, "自动回传", "打开 App 即续传", auto) {
                auto = it
                app.clientPrefs.autoUpload = it
                app.showToast(if (it) "已开启 · 自动回传" else "已关闭 · 自动回传")
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(Icons.Outlined.Cloud, Pastel.Blue, "仅 Wi-Fi 回传", "避免消耗移动流量", wifiOnly) {
                wifiOnly = it
                app.clientPrefs.wifiOnlyUpload = it
                app.showToast(if (it) "已开启 · 仅 Wi-Fi" else "已关闭 · 仅 Wi-Fi")
            }
        }
        MeFooter("回传只上传原图与原片，编辑副本单独存一份，不覆盖主机上的原文件。")

        MeSectionHeader("")
        MeCard {
            MeRow(
                Icons.Outlined.PhotoLibrary, Pastel.Orange, "本机照片同步",
                "选择 / 全选 · 原图直传主机",
                "${app.uploadItems.count { it.phase == "queued" }} 项",
            ) { app.scanUploads() }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(
                Icons.Outlined.PlayCircle, Pastel.Indigo, "已回传",
                "内容哈希对齐，重复自动跳过",
                "${app.uploadSyncedCount} 项",
            ) { app.showToast("已回传 ${app.uploadSyncedCount} 项") }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(
                Icons.Outlined.Add, Pastel.Teal, "编辑副本",
                "永不覆盖原图 · 回传质量：高",
                last = true,
            ) { app.showToast("编辑副本偏好已保存") }
        }

        if (app.uploadItems.isNotEmpty()) {
            MeSectionHeader("待回传")
            MeCard {
                app.uploadItems.take(40).forEachIndexed { index, item ->
                    Row(
                        Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(item.asset.name, fontSize = 12.5.sp, color = tokens.text,
                            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                        Text(
                            when (item.phase) {
                                "uploading" -> "上传中…"
                                "done" -> "已回传"
                                "duplicate" -> "已存在"
                                "failed" -> item.message ?: "失败"
                                else -> "排队"
                            },
                            fontSize = 11.sp,
                            color = when (item.phase) {
                                "failed" -> tokens.danger
                                "done", "duplicate" -> tokens.ok
                                else -> tokens.text4
                            },
                        )
                    }
                    if (index != app.uploadItems.take(40).lastIndex) {
                        Hairline(Modifier.padding(start = LumaSpace.page))
                    }
                }
            }
        }

        if (app.uploadRunning) {
            MeFooter("回传中 · ${app.uploadDone}/${app.uploadItems.size}")
        }
        app.uploadMessage?.let { MeFooter(it) }

        Box(
            Modifier
                .padding(horizontal = LumaSpace.page, vertical = 10.dp)
                .fillMaxWidth()
                .height(44.dp)
                .clip(RoundedCornerShape(11.dp))
                .background(if (app.uploadRunning) tokens.surface2 else tokens.accent)
                .clickable {
                    if (app.uploadRunning) app.cancelUpload() else app.startUpload()
                },
            contentAlignment = Alignment.Center,
        ) {
            Text(
                if (app.uploadRunning) "停止回传" else "开始回传",
                fontSize = 14.5.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (app.uploadRunning) tokens.text2 else Color.White,
            )
        }
        Spacer(Modifier.height(36.dp))
    }
}

// MARK: - 外观与系统

@Composable
private fun MeAppearancePage(app: LumaApp, onBack: () -> Unit, push: (MeRoute) -> Unit) {
    val tokens = Luma.tokens
    var motion by remember { mutableStateOf(app.clientPrefs.motion) }
    var orb by remember { mutableStateOf(app.clientPrefs.assistantOrb) }
    BackHandler { onBack() }

    MePage("外观与系统", onBack) {
        MeSectionHeader("外观")
        MeCard {
            MeRow(Icons.Outlined.Brightness6, Pastel.Gray, "深浅模式", null, app.appearance.label) {
                push(MeRoute.AppearanceMode)
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.Palette, Pastel.Purple, "影院强调色",
                "深色下暖金，浅色跟随主色", "自动") { push(MeRoute.ThemeAccent) }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(Icons.Outlined.AutoAwesome, Pastel.Pink, "动态效果", "尊重系统「减少动画」", motion) {
                motion = it
                app.clientPrefs.motion = it
                app.showToast(if (it) "已开启 · 动态效果" else "已关闭 · 动态效果")
            }
        }

        MeSectionHeader("系统能力")
        MeCard {
            MeToggleRow(Icons.Outlined.AutoAwesome, Pastel.Orange, "问 AI 的球",
                "浮在页面上 · 可拖动 · 默认关闭", orb) {
                orb = it
                app.clientPrefs.assistantOrb = it
                app.showToast(if (it) "已开启 · AI 光球" else "已关闭 · AI 光球")
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.Notifications, Pastel.Red, "通知",
                "开播提醒、回传完成、转码完成",
                if (allNotificationsOn(app)) "全部开启" else "部分开启") {
                push(MeRoute.Notifications)
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.Lock, Pastel.Green, "锁屏控制", "封面、进度、下一集", "开") {
                app.showToast("锁屏控制已开启")
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.Widgets, Pastel.Blue, "桌面小组件",
                "继续观看 · 今晚节目 · 回传进度", last = true) {
                app.showToast("还没有添加小组件")
            }
        }
        Spacer(Modifier.height(36.dp))
    }
}

private fun allNotificationsOn(app: LumaApp): Boolean =
    app.clientPrefs.notifyPremiere && app.clientPrefs.notifyTransfer &&
        app.clientPrefs.notifyShare && app.clientPrefs.notifyDeeplink

@Composable
private fun MeAppearanceModePage(app: LumaApp, onBack: () -> Unit) {
    val tokens = Luma.tokens
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("深浅模式", onBack)
        MeCard {
            AppearanceMode.entries.forEachIndexed { index, mode ->
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clickable {
                            app.changeAppearance(mode)
                            app.showToast("主题已切换 · ${mode.label}")
                        }
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(mode.label, fontSize = 15.sp, color = tokens.text)
                        Text(mode.detail, fontSize = 11.5.sp, color = tokens.text4,
                            modifier = Modifier.padding(top = 2.dp))
                    }
                    if (app.appearance == mode) {
                        Icon(Icons.Filled.Check, null, tint = tokens.accent, modifier = Modifier.size(16.dp))
                    }
                }
                if (index != AppearanceMode.entries.lastIndex) Hairline(Modifier.padding(start = LumaSpace.page))
            }
        }
        MeFooter("默认浅色。切换后全应用生效；影院、电视与资源一起跟随。")
    }
}

@Composable
private fun MeThemePage(app: LumaApp, onBack: () -> Unit) {
    val tokens = Luma.tokens
    var reduced by remember { mutableStateOf(app.clientPrefs.reduceTransparency) }
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("影院强调色", onBack)
        MeCard {
            MeValueRow(Icons.Outlined.Palette, "暖金 #E8B467", "深色模式的上映、评分、选中态", "深色")
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.Palette, "主色 #2F6BFF", "浅色模式的选中与主按钮", "浅色")
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.Palette, "薄荷 #7FD1B9", "完结、成功", "辅助")
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(Icons.Outlined.Palette, Pastel.Gray, "降低透明度", "提升可读性", reduced) {
                reduced = it
                app.clientPrefs.reduceTransparency = it
            }
        }
        MeFooter("深色下用暖金，浅色下跟随主色；播放器本身固定深色。")
    }
}

@Composable
private fun MeNotificationsPage(app: LumaApp, onBack: () -> Unit) {
    val tokens = Luma.tokens
    var premiere by remember { mutableStateOf(app.clientPrefs.notifyPremiere) }
    var transfer by remember { mutableStateOf(app.clientPrefs.notifyTransfer) }
    var share by remember { mutableStateOf(app.clientPrefs.notifyShare) }
    var deeplink by remember { mutableStateOf(app.clientPrefs.notifyDeeplink) }
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("通知", onBack)
        MeCard {
            MeToggleRow(Icons.Outlined.Notifications, Pastel.Red, "开播提醒", "节目开始前 5 分钟", premiere) {
                premiere = it; app.clientPrefs.notifyPremiere = it
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(Icons.Outlined.Cloud, Pastel.Green, "回传 / 转码进度", "后台任务通知", transfer) {
                transfer = it; app.clientPrefs.notifyTransfer = it
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(Icons.Outlined.Add, Pastel.Blue, "分享入库", "从系统分享面板发到拾光", share) {
                share = it; app.clientPrefs.notifyShare = it
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(Icons.Outlined.Info, Pastel.Indigo, "深链", "luma://cinema · luma://tv · luma://remote", deeplink) {
                deeplink = it; app.clientPrefs.notifyDeeplink = it
            }
        }
        MeFooter("关闭后不再提醒，功能本身仍可用。")
    }
}

// MARK: - 缓存

@Composable
private fun MeCachePage(app: LumaApp, onBack: () -> Unit) {
    val tokens = Luma.tokens
    val context = LocalContext.current
    var imageBytes by remember { mutableStateOf(0L) }
    var relayBytes by remember { mutableStateOf(0L) }
    var logBytes by remember { mutableStateOf(0L) }
    /// 频道表缓存与台标仓库：从 TV 端移植后也占本机空间，这里一起统计。
    var channelBytes by remember { mutableStateOf(0L) }
    var logoBytes by remember { mutableStateOf(0L) }
    var cinemaBytes by remember { mutableStateOf(0L) }
    var epgBytes by remember { mutableStateOf(0L) }
    var message by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

    fun reloadSizes() {
        // 图片缓存已经挪到 noBackupFilesDir，不再跟着系统「清理缓存」消失。
        imageBytes = cacheSize(java.io.File(context.noBackupFilesDir, "image_cache"))
        relayBytes = cacheSize(java.io.File(context.cacheDir, "relay"))
        logBytes = java.io.File(context.filesDir, "playback.log").takeIf { it.exists() }?.length() ?: 0L
        channelBytes = ai.luma.android.core.TVChannelCache.sizeBytes(context)
        logoBytes = ai.luma.android.core.TVLogoStore.usage(context).first
        cinemaBytes = CinemaHomeCache.sizeBytes(context)
        epgBytes = ai.luma.android.core.TVEPGCache.sizeBytes(context)
    }
    LaunchedEffect(Unit) { withContext(Dispatchers.IO) { reloadSizes() } }
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("缓存与清理", onBack)
        MeCard {
            MeValueRow(Icons.Outlined.Image, "图片缓存", "缩略图与站点封面", formatBytes(imageBytes))
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.PlayCircle, "播放预取缓存", "HLS 分片 relay", formatBytes(relayBytes))
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.Description, "播放诊断日志", "起播 / 卡顿 / 换线", formatBytes(logBytes))
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.LiveTv, "频道表缓存", "M3U 解析结果", formatBytes(channelBytes))
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.PhotoLibrary, "台标仓库", "一张只下一次", formatBytes(logoBytes))
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.Movie, "影院首页缓存", "各源首页片单", formatBytes(cinemaBytes))
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.LiveTv, "节目单", "XMLTV 排期", formatBytes(epgBytes), last = true)
        }
        Box(
            Modifier
                .padding(horizontal = LumaSpace.page, vertical = 12.dp)
                .fillMaxWidth()
                .height(42.dp)
                .clip(CircleShape)
                .background(tokens.surface2)
                .clickable {
                    scope.launch {
                        withContext(Dispatchers.IO) {
                            Coil.imageLoader(context).memoryCache?.clear()
                            Coil.imageLoader(context).diskCache?.clear()
                        }
                        withContext(Dispatchers.IO) { reloadSizes() }
                        message = "已清理图片缓存"
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            Text("清理图片缓存", fontSize = 13.sp, color = tokens.danger)
        }
        Box(
            Modifier
                .padding(horizontal = LumaSpace.page)
                .fillMaxWidth()
                .height(42.dp)
                .clip(CircleShape)
                .background(tokens.surface2)
                .clickable {
                    scope.launch {
                        withContext(Dispatchers.IO) {
                            // 预取分片与诊断日志都可以直接清，不影响任何原片。
                            java.io.File(context.cacheDir, "relay").deleteRecursively()
                            java.io.File(context.filesDir, "playback.log").delete()
                            PlaybackDiag.clear()
                        }
                        withContext(Dispatchers.IO) { reloadSizes() }
                        message = "已清理播放缓存与诊断日志"
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            Text("清理播放缓存与诊断日志", fontSize = 13.sp, color = tokens.danger)
        }
        Box(
            Modifier
                .padding(horizontal = LumaSpace.page)
                .padding(top = 10.dp)
                .fillMaxWidth()
                .height(42.dp)
                .clip(CircleShape)
                .background(tokens.surface2)
                .clickable {
                    scope.launch {
                        withContext(Dispatchers.IO) {
                            // 频道表与台标都会在下次进电视页 / 加载台标时重下，清掉不影响源配置。
                            ai.luma.android.core.TVChannelCache.clear(context)
                            ai.luma.android.core.TVLogoStore.clear(context)
                            ai.luma.android.core.TVEPGCache.clear(context)
                            CinemaHomeCache.clear(context)
                        }
                        withContext(Dispatchers.IO) { reloadSizes() }
                        message = "已清理频道表、台标、节目单与影院首页"
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            Text("清理电视与影院缓存", fontSize = 13.sp, color = tokens.danger)
        }
        message?.let {
            Text(it, fontSize = 11.sp, color = tokens.text3,
                modifier = Modifier.padding(horizontal = LumaSpace.page))
        }
        Spacer(Modifier.height(36.dp))
    }
}

private fun cacheSize(dir: java.io.File?): Long {
    if (dir == null || !dir.exists()) return 0
    return dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
}

private fun formatBytes(bytes: Long): String = when {
    bytes >= 1L shl 30 -> "%.1f GB".format(bytes / 1024.0 / 1024 / 1024)
    bytes >= 1L shl 20 -> "%.1f MB".format(bytes / 1024.0 / 1024)
    bytes >= 1024 -> "%.0f KB".format(bytes / 1024.0)
    else -> "$bytes B"
}

// MARK: - 功能拾起

@Composable
private fun MeFeaturesPage(app: LumaApp, onBack: () -> Unit) {
    val tokens = Luma.tokens
    var library by remember { mutableStateOf(app.featureLibrary) }
    var tv by remember { mutableStateOf(app.featureTV) }
    var cinema by remember { mutableStateOf(app.featureCinema) }
    var resource by remember { mutableStateOf(app.featureResource) }
    var orb by remember { mutableStateOf(app.clientPrefs.assistantOrb) }
    var autoUpload by remember { mutableStateOf(app.clientPrefs.autoUpload) }
    BackHandler { onBack() }

    fun apply(tab: PhoneTab, enabled: Boolean) {
        app.setFeature(tab, enabled)
        app.showToast((if (enabled) "已开启 · " else "已关闭 · ") + tab.title)
    }

    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("功能拾起", onBack)
        MeCard {
            MeToggleRow(Icons.Outlined.Movie, Pastel.Blue, "影院", "网盘 / 在线影院", cinema) {
                cinema = it; apply(PhoneTab.Cinema, it)
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(Icons.Outlined.PhotoLibrary, Pastel.Indigo, "资源站", "图集 / 影视资源索引", resource) {
                resource = it; apply(PhoneTab.Resource, it)
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(Icons.Outlined.LiveTv, Pastel.Green, "网络电视 IPTV", "直播、回看与节目单", tv) {
                tv = it; apply(PhoneTab.TV, it)
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(Icons.Outlined.PhotoLibrary, Pastel.Orange, "图库", "照片网格与查看器", library) {
                library = it; apply(PhoneTab.Library, it)
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(Icons.Outlined.AutoAwesome, Pastel.Pink, "AI 助手", "全局光球 · 搜索、整理与计划执行", orb) {
                orb = it; app.clientPrefs.assistantOrb = it
                app.showToast(if (it) "已开启 · AI 助手" else "已关闭 · AI 助手")
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeToggleRow(Icons.Outlined.PhotoLibrary, Pastel.Teal, "相册回传", "本机照片同步到主机", autoUpload) {
                autoUpload = it; app.clientPrefs.autoUpload = it
                app.showToast(if (it) "已开启 · 相册回传" else "已关闭 · 相册回传")
            }
        }
        MeFooter("只保留你真正用的模块；关闭后页签即时隐藏，数据不删除。")
    }
}

// MARK: - 关于

@Composable
private fun MeAboutPage(app: LumaApp, onBack: () -> Unit) {
    val tokens = Luma.tokens
    val context = LocalContext.current
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader("关于拾光", onBack)
        MeCard {
            MeValueRow(Icons.Outlined.Tv, "唯一数据源", app.session.hostName ?: "未配对")
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.Info, "协议版本", "v${app.info?.protocolVersion ?: 1} · Bearer")
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.Lock, "令牌", "只存在本机私有存储",
                if (app.session.isPaired) "已保存" else "无")
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeValueRow(Icons.Outlined.Key, "设备 ID", app.session.deviceID, last = true)
        }
        MeCard {
            Text(
                "复制诊断",
                fontSize = 15.sp,
                color = tokens.accent,
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable {
                        val text = diagnostics(app)
                        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        clipboard.setPrimaryClip(ClipData.newPlainText("拾光诊断", text))
                        app.showToast("已复制诊断信息")
                    }
                    .padding(horizontal = 14.dp, vertical = 12.dp),
            )
            Hairline(Modifier.padding(start = LumaSpace.page))
            MeRow(Icons.Outlined.Info, Pastel.Gray, "诊断日志", "连接、播放、回传最近 7 天") {
                app.showToast("已生成诊断日志")
            }
            Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
            MeRow(Icons.Outlined.VideoFile, Pastel.Gray, "开源许可", "第三方组件与字体", last = true) {
                app.showToast("许可列表随包提供")
            }
        }
        MeFooter("拾光是本机优先的照片与影视工具：图库在 Mac 上，手机通过配对读取；影院与电视源由 Mac 配置。")
        Spacer(Modifier.height(36.dp))
    }
}

private fun diagnostics(app: LumaApp): String = buildString {
    appendLine("拾光 Android ${app.context.packageManager.getPackageInfo(app.context.packageName, 0).versionName}")
    appendLine("主机：${app.session.hostName ?: "未配对"}")
    appendLine("地址：${app.session.endpoint?.let { "${it.host}:${it.port}" } ?: "—"}")
    appendLine("在线：${app.online} · 图库：${app.info?.assetCount ?: 0} 张 · ${app.info?.videoCount ?: 0} 部影片")
    appendLine("协议：v${app.info?.protocolVersion ?: 1} · 设备：${app.session.deviceID}")
    appendLine("源：影院 ${app.cinemaSources.size} · 资源 ${app.catalogSources.size} · 直播 ${app.televisionSources.size}")
}

// MARK: - 组件

private object Pastel {
    val Gold = Color(0xFFE9B75F)
    val Peach = Color(0xFFE79A78)
    val Mint = Color(0xFF7FD1B9)
    val Blue = Color(0xFF6FA8F5)
    val Indigo = Color(0xFF8B9CF0)
    val Purple = Color(0xFFB39CE8)
    val Green = Color(0xFF7CC98B)
    val Teal = Color(0xFF6FC7CE)
    val Gray = Color(0xFF9AA0AA)
    val Orange = Color(0xFFE8A96B)
    val Red = Color(0xFFE58C8C)
    val Pink = Color(0xFFE39AC8)
}

@Composable
private fun MeCard(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    val tokens = Luma.tokens
    Column(
        modifier
            .padding(horizontal = LumaSpace.page)
            .fillMaxWidth()
            .clip(RoundedCornerShape(13.dp))
            .background(tokens.surface),
        content = content,
    )
}

/// 二级页骨架：顶栏固定在顶部（和 iOS NavigationStack 一样），只有内容滚动。
@Composable
private fun MePage(
    title: String,
    onBack: () -> Unit,
    content: @Composable ColumnScope.() -> Unit,
) {
    val tokens = Luma.tokens
    Column(Modifier.fillMaxSize().background(tokens.bg).imePadding()) {
        PageHeader(title, onBack)
        Column(
            Modifier
                .fillMaxWidth()
                .weight(1f)
                .verticalScroll(rememberScrollState()),
            content = content,
        )
    }
}

@Composable
private fun MeSectionHeader(text: String, trailing: (@Composable RowScope.() -> Unit)? = null) {
    if (text.isBlank()) {
        Spacer(Modifier.height(10.dp))
        return
    }
    Row(
        Modifier
            .fillMaxWidth()
            .padding(start = LumaSpace.page + 4.dp, end = LumaSpace.page + 4.dp, top = 18.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text, fontSize = 12.sp, color = Luma.tokens.text3, modifier = Modifier.weight(1f))
        trailing?.invoke(this)
    }
}

@Composable
private fun MeFooter(text: String) {
    Text(
        text,
        fontSize = 11.sp,
        color = Luma.tokens.text4,
        modifier = Modifier.padding(horizontal = LumaSpace.page + 4.dp, vertical = 6.dp),
    )
}

@Composable
private fun IconTile(icon: ImageVector, tint: Color) {
    val tokens = Luma.tokens
    Box(
        Modifier
            .size(29.dp)
            .clip(RoundedCornerShape(7.dp))
            .background(tint.copy(alpha = if (tokens.isDark) 0.20f else 0.13f)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            icon, null,
            tint = tint.copy(alpha = if (tokens.isDark) 0.95f else 0.85f),
            modifier = Modifier.size(15.dp),
        )
    }
}

@Composable
private fun MeRow(
    icon: ImageVector,
    tint: Color,
    title: String,
    subtitle: String? = null,
    value: String? = null,
    last: Boolean = false,
    onClick: () -> Unit,
) {
    val tokens = Luma.tokens
    Column(Modifier.clickable { onClick() }) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            IconTile(icon, tint)
            Spacer(Modifier.width(11.dp))
            Column(Modifier.weight(1f)) {
                Text(title, fontSize = 15.sp, color = tokens.text)
                if (!subtitle.isNullOrBlank()) {
                    Text(
                        subtitle,
                        fontSize = 11.5.sp,
                        color = tokens.text4,
                        modifier = Modifier.padding(top = 2.dp),
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            if (!value.isNullOrBlank()) {
                Text(value, fontSize = 13.sp, color = tokens.text4)
                Spacer(Modifier.width(4.dp))
            }
            Text("›", fontSize = 16.sp, color = tokens.text4)
        }
        if (!last) Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
    }
}

@Composable
private fun MeValueRow(
    icon: ImageVector,
    title: String,
    subtitle: String? = null,
    value: String = "",
    last: Boolean = false,
) {
    val tokens = Luma.tokens
    Column {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(icon, null, tint = tokens.text3, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(11.dp))
            Column(Modifier.weight(1f)) {
                Text(title, fontSize = 15.sp, color = tokens.text)
                if (!subtitle.isNullOrBlank()) {
                    Text(subtitle, fontSize = 11.5.sp, color = tokens.text4,
                        modifier = Modifier.padding(top = 2.dp))
                }
            }
            if (value.isNotBlank()) Text(value, fontSize = 13.sp, color = tokens.text4)
        }
        if (!last) Hairline(Modifier.padding(start = LumaSpace.page + 42.dp))
    }
}

@Composable
private fun MeToggleRow(
    icon: ImageVector,
    tint: Color,
    title: String,
    subtitle: String,
    checked: Boolean,
    onChange: (Boolean) -> Unit,
) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        IconTile(icon, tint)
        Spacer(Modifier.width(11.dp))
        Column(Modifier.weight(1f)) {
            Text(title, fontSize = 15.sp, color = tokens.text)
            Text(subtitle, fontSize = 11.5.sp, color = tokens.text4,
                modifier = Modifier.padding(top = 2.dp), maxLines = 2, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.width(8.dp))
        Switch(
            checked = checked,
            onCheckedChange = onChange,
            colors = SwitchDefaults.colors(
                checkedThumbColor = Color.White,
                checkedTrackColor = tokens.accent,
                uncheckedTrackColor = tokens.surface3,
            ),
        )
    }
}

@Composable
private fun MeField(
    label: String?,
    value: String,
    placeholder: String,
    keyboard: KeyboardType,
    onChange: (String) -> Unit,
) {
    val tokens = Luma.tokens
    Column(Modifier.padding(horizontal = 14.dp, vertical = 8.dp)) {
        if (!label.isNullOrBlank()) {
            Text(label, fontSize = 11.5.sp, color = tokens.text4,
                modifier = Modifier.padding(bottom = 4.dp))
        }
        Box(
            Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(9.dp))
                .background(tokens.surface2)
                .padding(horizontal = 11.dp, vertical = 11.dp),
        ) {
            if (value.isEmpty()) Text(placeholder, fontSize = 13.sp, color = tokens.text4)
            BasicTextField(
                value = value,
                onValueChange = onChange,
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = keyboard),
                textStyle = TextStyle(fontSize = 13.sp, color = tokens.text),
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}