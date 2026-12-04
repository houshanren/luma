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
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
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

            if (hostEntries.isNotEmpty()) {
                item { SourceGroupLabel("来自主机") }
                items(hostEntries.size) { index ->
                    SourceRow(hostEntries[index].first, hostEntries[index].second, "主机", null)
                }
            }
            if (localEntries.isNotEmpty()) {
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
            if (hostEntries.isEmpty() && localEntries.isEmpty()) {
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