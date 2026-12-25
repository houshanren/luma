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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.LiveTv
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch

enum class SourceKind(val title: String) {
    TV("直播源"),
    Cinema("网络影院源"),
    Catalog("资源站"),
}

/// 源管理：主机下发的源只读展示，本机可以再加一条（M3U / 苹果 CMS）。
/// iPad / Mac 的主机是唯一的配置中心；手机这条只作为「先试一条」的入口。
@Composable
fun SourceManagePage(app: LumaApp, kind: SourceKind, onBack: () -> Unit) {
    val tokens = Luma.tokens
    var name by remember { mutableStateOf("") }
    var url by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    var expanded by remember { mutableStateOf(false) }
    // 影院源启停 / 删除 / 测速后自增，让列表与影院页一起重算。
    var tick by remember { mutableIntStateOf(0) }

    BackHandler { onBack() }

    val hostEntries: List<Pair<String, String>> = when (kind) {
        SourceKind.TV -> app.sources?.television.orEmpty().map { it.name to it.urlString }
        SourceKind.Cinema -> app.sources?.cinema.orEmpty().map { it.name to it.baseURL }
        SourceKind.Catalog -> app.sources?.catalog.orEmpty().map { it.name to it.baseURL }
    }
    val localEntries: List<Pair<String, String>> = when (kind) {
        SourceKind.TV -> app.localSources.television.map { it.name to it.urlString }
        SourceKind.Cinema -> app.localSources.cinema.map { it.name to it.baseURL }
        SourceKind.Catalog -> app.localSources.catalog.map { it.name to it.baseURL }
    }

    Column(Modifier.fillMaxSize().background(tokens.bg)) {
        PageHeader(kind.title, onBack)
        LazyColumn(
            Modifier.fillMaxSize(),
            contentPadding = PaddingValues(bottom = 40.dp),
        ) {
            item {
                Row(
                    Modifier
                        .fillMaxWidth()
                        .padding(horizontal = LumaSpace.page, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        "${hostEntries.size} 个来自主机 · ${localEntries.size} 个本机添加",
                        fontSize = 11.sp,
                        color = tokens.text3,
                    )
                    Spacer(Modifier.weight(1f))
                    Text(
                        if (expanded) "收起" else "添加",
                        fontSize = 12.5.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = tokens.accent,
                        modifier = Modifier.clickable { expanded = !expanded },
                    )
                }
            }

            if (expanded) {
                item {
                    Column(
                        Modifier
                            .padding(horizontal = LumaSpace.page)
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(13.dp))
                            .background(tokens.surface2)
                            .padding(12.dp),
                    ) {
                        SourceField("名称（可留空）", name, "例如：我的直播源") { name = it }
                        SourceField(
                            when (kind) {
                                SourceKind.TV -> "M3U 地址"
                                else -> "站点地址或接口地址"
                            },
                            url,
                            when (kind) {
                                SourceKind.TV -> "https://example.com/live.m3u"
                                else -> "https://example.com/api.php/provide/vod/"
                            },
                        ) { url = it }
                        if (kind != SourceKind.TV) {
                            Text(
                                "只适配苹果 CMS（maccms）接口；其它站点类型会在列表里显示「暂未适配」。",
                                fontSize = 10.sp,
                                color = tokens.text3,
                                modifier = Modifier.padding(top = 4.dp),
                            )
                        }
                        error?.let {
                            Text(it, fontSize = 11.sp, color = tokens.danger, modifier = Modifier.padding(top = 4.dp))
                        }
                        Box(
                            Modifier
                                .padding(top = 10.dp)
                                .fillMaxWidth()
                                .height(38.dp)
                                .clip(CircleShape)
                                .background(tokens.accent)
                                .clickable {
                                    error = when (kind) {
                                        SourceKind.TV -> app.addTelevision(name, url)
                                        SourceKind.Cinema -> app.addCatalog("cinema", name, url)
                                        SourceKind.Catalog -> app.addCatalog("catalog", name, url)
                                    }
                                    if (error == null) {
                                        name = ""
                                        url = ""
                                        expanded = false
                                        app.showToast("已添加 ${kind.title}")
                                    }
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("添加", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                        }
                    }
                }
            }

            if (kind == SourceKind.Cinema) {
                item {
                    CinemaSourceManagement(app, tick) {
                        tick += 1
                        app.bumpCinemaSources()
                    }
                }
            } else if (hostEntries.isNotEmpty()) {
                item { SourceGroupLabel("来自主机") }
                items(hostEntries.size) { index ->
                    SourceRow(hostEntries[index].first, hostEntries[index].second, "主机", null)
                }
            }
            if (kind != SourceKind.Cinema && localEntries.isNotEmpty()) {
                item { SourceGroupLabel("本机添加") }
                items(localEntries.size) { index ->
                    val entry = localEntries[index]
                    SourceRow(entry.first, entry.second, "本机") {
                        when (kind) {
                            SourceKind.TV -> app.localSources.television
                                .firstOrNull { it.urlString == entry.second }
                                ?.let { app.removeTelevision(it.id) }
                            SourceKind.Cinema -> app.localSources.cinema
                                .firstOrNull { it.baseURL == entry.second }
                                ?.let { app.removeCatalog(it.id) }
                            SourceKind.Catalog -> app.localSources.catalog
                                .firstOrNull { it.baseURL == entry.second }
                                ?.let { app.removeCatalog(it.id) }
                        }
                        app.showToast("已删除")
                    }
                }
            }
            if (kind != SourceKind.Cinema && hostEntries.isEmpty() && localEntries.isEmpty()) {
                item {
                    PhoneEmptyState(
                        icon = when (kind) {
                            SourceKind.TV -> Icons.Outlined.LiveTv
                            SourceKind.Cinema -> Icons.Outlined.Movie
                            SourceKind.Catalog -> Icons.Outlined.PhotoLibrary
                        },
                        title = "还没有${kind.title}",
                        message = if (app.session.isPaired) {
                            "主机上还没有配这一类的源；也可以在这里先加一条本机的。"
                        } else {
                            "还没连主机。连上后主机的源会自动同步，也可以先在这里加一条本机的。"
                        },
                        actionTitle = "添加一条",
                        onAction = { expanded = true },
                    )
                }
            }
        }
    }
}

// MARK: - 影院源管理

/// 影院源管理（从 TV 端移植）：启停、删除（可恢复）、测速、健康冷却。
/// 主机配置只读；这里记的是本机覆盖，清掉偏好就恢复默认。
@Composable
private fun CinemaSourceManagement(app: LumaApp, tick: Int, onChanged: () -> Unit) {
    val tokens = Luma.tokens
    val prefs = app.cinemaSourcePrefs
    val scope = rememberCoroutineScope()
    var testing by remember { mutableStateOf<String?>(null) }
    val host = app.sources?.cinema.orEmpty()
    val local = app.localSources.cinema
    // tick 只用来触发重读 prefs（prefs 本身不是 Compose 状态）。
    @Suppress("UNUSED_VARIABLE") val version = tick

    if (host.isEmpty() && local.isEmpty()) {
        PhoneEmptyState(
            icon = Icons.Outlined.Movie,
            title = "还没有网络影院源",
            message = "主机上配好影院源后会自动同步；也可以在下面先加一条本机的。",
        )
        return
    }

    if (host.isNotEmpty()) {
        SourceGroupLabel("来自主机")
        Column {
            host.forEach { source ->
                val key = prefs.key(source.id, source.baseURL)
                CinemaSourceRow(
                    title = source.name,
                    address = source.baseURL,
                    hostTag = "主机",
                    disabled = prefs.isDisabled(key),
                    removed = prefs.isRemoved(key),
                    latency = prefs.latency(key),
                    cooldownMinutes = prefs.cooldownRemaining(key).let { (it + 59_999) / 60_000 },
                    testing = testing == key,
                    onToggle = {
                        prefs.setDisabled(key, !prefs.isDisabled(key))
                        onChanged()
                    },
                    onSpeed = {
                        scope.launch {
                            testing = key
                            val ms = CinemaSourceProbe.measure(source.baseURL)
                            testing = null
                            if (ms != null) {
                                prefs.setLatency(key, ms)
                                app.showToast("${source.name} · $ms ms")
                            } else {
                                app.showToast("${source.name} · 测速失败，源没有响应")
                            }
                            onChanged()
                        }
                    },
                    onRemove = {
                        if (prefs.isRemoved(key)) prefs.setRemoved(key, false) else prefs.setRemoved(key, true)
                        onChanged()
                    },
                    onClearCooldown = {
                        prefs.clearCooldown(key)
                        onChanged()
                    },
                )
            }
        }
    }

    if (local.isNotEmpty()) {
        SourceGroupLabel("本机添加")
        Column {
            local.forEach { source ->
                val key = prefs.key(source.id, source.baseURL)
                CinemaSourceRow(
                    title = source.name,
                    address = source.baseURL,
                    hostTag = "本机",
                    disabled = prefs.isDisabled(key),
                    removed = false,
                    latency = prefs.latency(key),
                    cooldownMinutes = prefs.cooldownRemaining(key).let { (it + 59_999) / 60_000 },
                    testing = testing == key,
                    onToggle = {
                        prefs.setDisabled(key, !prefs.isDisabled(key))
                        onChanged()
                    },
                    onSpeed = {
                        scope.launch {
                            testing = key
                            val ms = CinemaSourceProbe.measure(source.baseURL)
                            testing = null
                            if (ms != null) {
                                prefs.setLatency(key, ms)
                                app.showToast("${source.name} · $ms ms")
                            } else {
                                app.showToast("${source.name} · 测速失败，源没有响应")
                            }
                            onChanged()
                        }
                    },
                    onRemove = {
                        app.removeCatalog(source.id)
                        onChanged()
                    },
                    onClearCooldown = {
                        prefs.clearCooldown(key)
                        onChanged()
                    },
                )
            }
        }
    }

    Text(
        "测速只发一次 HEAD，量的是「点开详情要等多久」；连续失败 2 次的源会冷却 5–30 分钟，成功一次自动恢复。",
        fontSize = 10.sp,
        color = tokens.text4,
        modifier = Modifier.padding(horizontal = LumaSpace.page, vertical = 8.dp),
    )
}

@Composable
private fun CinemaSourceRow(
    title: String,
    address: String,
    hostTag: String,
    disabled: Boolean,
    removed: Boolean,
    latency: Int?,
    cooldownMinutes: Long,
    testing: Boolean,
    onToggle: () -> Unit,
    onSpeed: () -> Unit,
    onRemove: () -> Unit,
    onClearCooldown: () -> Unit,
) {
    val tokens = Luma.tokens
    val dim = disabled || removed
    Column(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page, vertical = 9.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                title,
                fontSize = 13.5.sp,
                color = if (dim) tokens.text4 else tokens.text,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f, fill = false),
            )
            Spacer(Modifier.width(5.dp))
            SourceTag(hostTag)
            if (disabled) { Spacer(Modifier.width(4.dp)); SourceTag("已停用", tokens.text4) }
            if (removed) { Spacer(Modifier.width(4.dp)); SourceTag("已删除", tokens.danger) }
            if (cooldownMinutes > 0) {
                Spacer(Modifier.width(4.dp))
                SourceTag("冷却 ${cooldownMinutes} 分钟", tokens.danger)
            }
            if (latency != null) {
                Text(
                    "$latency ms",
                    fontSize = 10.5.sp,
                    color = if (latency <= 600) tokens.accent else tokens.text3,
                )
            }
        }
        Text(
            address,
            fontSize = 10.5.sp,
            color = tokens.text4,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 2.dp),
        )
        Row(
            Modifier.padding(top = 7.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SourceAction(if (disabled) "启用" else "停用", enabled = !removed, onClick = onToggle)
            SourceAction(if (testing) "测速中…" else "测速", enabled = !testing && !removed, onClick = onSpeed)
            if (cooldownMinutes > 0) {
                SourceAction("解除冷却", enabled = true, onClick = onClearCooldown)
            }
            SourceAction(if (removed) "恢复" else "删除", danger = !removed, enabled = true, onClick = onRemove)
        }
    }
    Hairline(Modifier.padding(start = LumaSpace.page))
}

@Composable
private fun SourceTag(text: String, color: Color = Luma.tokens.text3) {
    Text(
        text,
        fontSize = 9.sp,
        fontWeight = FontWeight.SemiBold,
        color = color,
        modifier = Modifier
            .clip(RoundedCornerShape(4.dp))
            .background(Luma.tokens.surface3)
            .padding(horizontal = 4.dp, vertical = 1.dp),
    )
}

@Composable
private fun SourceAction(
    text: String,
    enabled: Boolean = true,
    danger: Boolean = false,
    onClick: () -> Unit,
) {
    val tokens = Luma.tokens
    Text(
        text,
        fontSize = 11.5.sp,
        color = when {
            !enabled -> tokens.text4
            danger -> tokens.danger
            else -> tokens.accent
        },
        modifier = Modifier
            .clip(CircleShape)
            .clickable(enabled = enabled) { onClick() }
            .padding(horizontal = 8.dp, vertical = 3.dp),
    )
}

@Composable
private fun SourceGroupLabel(text: String) {
    Text(
        text,
        fontSize = 11.5.sp,
        color = Luma.tokens.text3,
        modifier = Modifier.padding(start = LumaSpace.page, top = 12.dp, bottom = 4.dp),
    )
}

@Composable
private fun SourceRow(title: String, address: String, tag: String, onRemove: (() -> Unit)?) {
    val tokens = Luma.tokens
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(title, fontSize = 13.5.sp, color = tokens.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.width(5.dp))
                Text(
                    tag,
                    fontSize = 9.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = tokens.text3,
                    modifier = Modifier
                        .clip(RoundedCornerShape(4.dp))
                        .background(tokens.surface3)
                        .padding(horizontal = 4.dp, vertical = 1.dp),
                )
            }
            Text(
                address,
                fontSize = 10.5.sp,
                color = tokens.text4,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(top = 2.dp),
            )
        }
        if (onRemove != null) {
            Text(
                "删除",
                fontSize = 11.5.sp,
                color = tokens.danger,
                modifier = Modifier.clickable { onRemove() },
            )
        }
    }
    Hairline(Modifier.padding(start = LumaSpace.page))
}

@Composable
private fun SourceField(label: String, value: String, placeholder: String, onChange: (String) -> Unit) {
    val tokens = Luma.tokens
    Column(Modifier.padding(bottom = 8.dp)) {
        Text(label, fontSize = 10.5.sp, color = tokens.text3)
        Box(
            Modifier
                .padding(top = 4.dp)
                .fillMaxWidth()
                .clip(RoundedCornerShape(9.dp))
                .background(tokens.surface)
                .padding(horizontal = 10.dp, vertical = 10.dp),
        ) {
            if (value.isEmpty()) Text(placeholder, fontSize = 12.sp, color = tokens.text4)
            BasicTextField(
                value = value,
                onValueChange = onChange,
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri),
                textStyle = TextStyle(fontSize = 12.sp, color = tokens.text),
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}