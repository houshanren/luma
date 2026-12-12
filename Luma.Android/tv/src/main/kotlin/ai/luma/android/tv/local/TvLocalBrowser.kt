package ai.luma.android.tv.local

import ai.luma.android.tv.theme.LocalTvFontScale
import ai.luma.android.tv.SmbAccess
import ai.luma.android.tv.SmbDataSourceFactory
import ai.luma.android.tv.SmbEntry
import ai.luma.android.tv.isVideo
import ai.luma.android.tv.theme.LocalTvPalette
import ai.luma.android.tv.theme.TvPalette
import android.net.Uri
import android.provider.DocumentsContract
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID

@Composable
internal fun LocalBrowser(
    source: LocalSource,
    secrets: LocalSecretStore,
    palette: TvPalette,
    fs: Float,
    firstFocus: androidx.compose.ui.focus.FocusRequester,
    refreshTick: Int,
    onBack: () -> Unit,
    onPlay: (LocalPlay) -> Unit,
    onToast: (String) -> Unit,
) {
    when (source.kind) {
        LocalSourceKind.SMB -> SmbBrowser(source, secrets, palette, fs, firstFocus, refreshTick, onBack, onPlay)
        LocalSourceKind.CLOUD -> if (source.id.startsWith("aliyun")) {
            AliyunBrowser(source, secrets, palette, fs, firstFocus, refreshTick, onBack, onPlay, onToast)
        } else {
            CookieCloudBrowser(source, secrets, palette, fs, firstFocus, refreshTick, onBack, onPlay, onToast)
        }
        LocalSourceKind.LOCAL -> SafBrowser(source, palette, fs, firstFocus, refreshTick, onBack, onPlay)
        else -> {
            BackHandler { onBack() }
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("这个来源的浏览在下一批接入", color = palette.text2, fontSize = (13 * fs).sp)
            }
        }
    }
}

@Composable
private fun BrowserHeader(
    title: String,
    detail: String,
    palette: TvPalette,
    fs: Float,
    firstFocus: androidx.compose.ui.focus.FocusRequester,
    onBack: () -> Unit,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        LocalSmallAction(
            "‹ 返回",
            palette,
            fs,
            modifier = Modifier.focusRequester(firstFocus),
            onClick = onBack,
        )
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = palette.text, fontSize = (23 * fs).sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(4.dp))
            Text(detail, color = palette.text3, fontSize = (11.5f * fs).sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
    Spacer(Modifier.height(16.dp))
}

@Composable
private fun FileRow(
    name: String,
    meta: String,
    directory: Boolean,
    palette: TvPalette,
    fs: Float,
    onClick: () -> Unit,
) {
    LocalFocusRow(palette = palette, onClick = onClick) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 13.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(
                if (directory) Icons.Outlined.Folder else Icons.Outlined.PlayArrow,
                null,
                tint = if (directory) palette.accent else palette.text3,
                modifier = Modifier.size(17.dp),
            )
            Spacer(Modifier.width(10.dp))
            Text(
                name,
                color = palette.text,
                fontSize = (13 * fs).sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Text(meta, color = palette.text3, fontSize = (11 * fs).sp)
        }
    }
}

// ------------------------------------------------------------
// SMB 浏览
// ------------------------------------------------------------

@Composable
private fun SmbBrowser(
    source: LocalSource,
    secrets: LocalSecretStore,
    palette: TvPalette,
    fs: Float,
    firstFocus: androidx.compose.ui.focus.FocusRequester,
    refreshTick: Int,
    onBack: () -> Unit,
    onPlay: (LocalPlay) -> Unit,
) {
    val password = remember(source.id) { secrets.get(source.id, "password").orEmpty() }
    val access = remember(source.id) {
        SmbAccess(source.host, source.share, source.user, password)
    }
    DisposableEffect(access) { onDispose { access.close() } }
    var path by remember(source.id) { mutableStateOf(source.rootPath) }
    var entries by remember { mutableStateOf<List<SmbEntry>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }

    LaunchedEffect(path, retry, refreshTick) {
        loading = true
        error = null
        runCatching { withContext(Dispatchers.IO) { access.list(path) } }
            .onSuccess { entries = it }
            .onFailure { error = it.message ?: "读取失败" }
        loading = false
    }

    BackHandler {
        if (path.isBlank()) onBack()
        else path = path.substringBeforeLast('/', "")
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp)) {
        BrowserHeader(
            title = source.name,
            detail = if (path.isBlank()) source.detail else source.detail + " / " + path,
            palette = palette,
            fs = fs,
            firstFocus = firstFocus,
            onBack = onBack,
        )
        when {
            loading -> Text("正在读取目录…", color = palette.text2, fontSize = (13 * fs).sp)
            error != null -> {
                Text(error!!, color = palette.text3, fontSize = (12.5f * fs).sp)
                Spacer(Modifier.height(10.dp))
                LocalAction("重试", palette, fs, primary = true) { retry += 1 }
            }
            entries.isEmpty() -> LocalEmpty("这个目录是空的", "换一个目录，或确认共享权限。", palette, fs)
            else -> LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                items(entries, key = { it.path }) { entry ->
                    FileRow(
                        name = entry.name,
                        meta = if (entry.directory) "目录" else sizeText(entry.size),
                        directory = entry.directory,
                        palette = palette,
                        fs = fs,
                    ) {
                        if (entry.directory) {
                            path = entry.path
                        } else if (entry.isVideo()) {
                            onPlay(
                                LocalPlay(
                                    url = "smb://${source.id}/${entry.path}",
                                    title = entry.name,
                                    factory = SmbDataSourceFactory(access),
                                )
                            )
                        }
                    }
                }
            }
        }
    }
}

// ------------------------------------------------------------
// 阿里云盘浏览
// ------------------------------------------------------------

@Composable
private fun AliyunBrowser(
    source: LocalSource,
    secrets: LocalSecretStore,
    palette: TvPalette,
    fs: Float,
    firstFocus: androidx.compose.ui.focus.FocusRequester,
    refreshTick: Int,
    onBack: () -> Unit,
    onPlay: (LocalPlay) -> Unit,
    onToast: (String) -> Unit,
) {
    val scope = rememberCoroutineScope()
    var token by remember(source.id) { mutableStateOf<AliyunToken?>(null) }
    var tokenError by remember { mutableStateOf<String?>(null) }
    var path by remember(source.id) { mutableStateOf<List<AliyunEntry>>(emptyList()) }
    var entries by remember { mutableStateOf<List<AliyunEntry>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    val currentId = path.lastOrNull()?.id ?: source.parentId

    LaunchedEffect(source.id, refreshTick, retry) {
        tokenError = null
        val refresh = secrets.get(source.id, "refresh")
        if (refresh.isNullOrBlank()) {
            tokenError = "登录已失效，请重新扫码"
            loading = false
            return@LaunchedEffect
        }
        val access = secrets.get(source.id, "access").orEmpty()
        val expires = secrets.get(source.id, "expires")?.toLongOrNull() ?: 0L
        if (access.isNotBlank() && expires > System.currentTimeMillis() + 120_000) {
            token = AliyunToken(access, refresh, source.driveId, expires)
        } else {
            runCatching { withContext(Dispatchers.IO) { LocalAliyun.refresh(refresh) } }
                .onSuccess { renewed ->
                    secrets.put(source.id, "access", renewed.accessToken)
                    secrets.put(source.id, "refresh", renewed.refreshToken)
                    secrets.put(source.id, "expires", renewed.expiresAt.toString())
                    token = renewed
                }
                .onFailure { tokenError = it.message ?: "登录续期失败" }
        }
        loading = false
    }

    LaunchedEffect(token, currentId, retry, refreshTick) {
        val active = token ?: return@LaunchedEffect
        loading = true
        error = null
        runCatching {
            withContext(Dispatchers.IO) {
                LocalAliyun.list(source.driveId, currentId, active)
            }
        }.onSuccess { entries = it }
            .onFailure { error = it.message ?: "读取目录失败" }
        loading = false
    }

    BackHandler {
        if (path.isEmpty()) onBack()
        else path = path.dropLast(1)
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp)) {
        BrowserHeader(
            title = source.name,
            detail = listOf(source.detail).plus(path.map { it.name }).joinToString(" / "),
            palette = palette,
            fs = fs,
            firstFocus = firstFocus,
            onBack = onBack,
        )
        when {
            tokenError != null -> {
                Text(tokenError!!, color = palette.text3, fontSize = (12.5f * fs).sp)
                Spacer(Modifier.height(10.dp))
                LocalAction("回到来源", palette, fs, primary = true, onClick = onBack)
            }
            loading -> Text("正在读取目录…", color = palette.text2, fontSize = (13 * fs).sp)
            error != null -> {
                Text(error!!, color = palette.text3, fontSize = (12.5f * fs).sp)
                Spacer(Modifier.height(10.dp))
                LocalAction("重试", palette, fs, primary = true) { retry += 1 }
            }
            entries.isEmpty() -> LocalEmpty("这个目录是空的", "换一个目录，或确认云盘权限。", palette, fs)
            else -> LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                items(entries, key = { it.id }) { entry ->
                    FileRow(
                        name = entry.name,
                        meta = if (entry.isDir) "目录" else sizeText(entry.size),
                        directory = entry.isDir,
                        palette = palette,
                        fs = fs,
                    ) {
                        if (entry.isDir) {
                            path = path + entry
                        } else {
                            val active = token ?: return@FileRow
                            onToast("正在取播放地址…")
                            scope.launch {
                                runCatching {
                                    withContext(Dispatchers.IO) {
                                        LocalAliyun.downloadUrl(source.driveId, entry.id, active)
                                    }
                                }.onSuccess { url ->
                                    onPlay(
                                        LocalPlay(
                                            url = url,
                                            title = entry.name,
                                            headers = LocalAliyun.playbackHeaders(),
                                        )
                                    )
                                }.onFailure {
                                    onToast(it.message ?: "取播放地址失败")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// ------------------------------------------------------------
// 夸克 / 115 / 百度浏览（Cookie 直连）
// ------------------------------------------------------------

@Composable
private fun CookieCloudBrowser(
    source: LocalSource,
    secrets: LocalSecretStore,
    palette: TvPalette,
    fs: Float,
    firstFocus: androidx.compose.ui.focus.FocusRequester,
    refreshTick: Int,
    onBack: () -> Unit,
    onPlay: (LocalPlay) -> Unit,
    onToast: (String) -> Unit,
) {
    val scope = rememberCoroutineScope()
    val provider = remember(source.id) { source.id.substringBefore('-') }
    val cookie = remember(source.id) { secrets.get(source.id, "cookie").orEmpty() }
    val token = remember(source.id) { secrets.get(source.id, "token").orEmpty() }
    var path by remember(source.id) { mutableStateOf<List<LocalNode>>(emptyList()) }
    var entries by remember { mutableStateOf<List<LocalNode>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    val current = path.lastOrNull()

    LaunchedEffect(current, retry, refreshTick) {
        if (cookie.isBlank()) {
            error = "登录已失效，请重新扫码"
            loading = false
            return@LaunchedEffect
        }
        loading = true
        error = null
        runCatching {
            withContext(Dispatchers.IO) {
                when (provider) {
                    "quark" -> LocalQuark.list(cookie, current?.id ?: "0")
                    "pan115" -> LocalPan115.list(cookie, current?.id ?: "0")
                    else -> LocalBaidu.list(cookie, token, current?.mark ?: "/")
                }
            }
        }.onSuccess { entries = it }
            .onFailure { error = it.message ?: "读取目录失败" }
        loading = false
    }

    BackHandler {
        if (path.isEmpty()) onBack() else path = path.dropLast(1)
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp)) {
        BrowserHeader(
            title = source.name,
            detail = listOf(source.detail).plus(path.map { it.name }).joinToString(" / "),
            palette = palette,
            fs = fs,
            firstFocus = firstFocus,
            onBack = onBack,
        )
        when {
            loading -> Text("正在读取目录…", color = palette.text2, fontSize = (13 * fs).sp)
            error != null -> {
                Text(error!!, color = palette.text3, fontSize = (12.5f * fs).sp)
                Spacer(Modifier.height(10.dp))
                LocalAction("重试", palette, fs, primary = true) { retry += 1 }
            }
            entries.isEmpty() -> LocalEmpty("这个目录是空的", "换一个目录，或确认网盘权限。", palette, fs)
            else -> LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                items(entries, key = { it.id }) { entry ->
                    FileRow(
                        name = entry.name,
                        meta = if (entry.isDir) "目录" else sizeText(entry.size),
                        directory = entry.isDir,
                        palette = palette,
                        fs = fs,
                    ) {
                        if (entry.isDir) {
                            path = path + entry
                        } else {
                            onToast("正在取播放地址…")
                            scope.launch {
                                runCatching {
                                    withContext(Dispatchers.IO) {
                                        when (provider) {
                                            "quark" -> LocalQuark.playUrl(cookie, entry.mark.ifBlank { entry.id })
                                            "pan115" -> LocalPan115.playUrl(cookie, entry.mark)
                                            else -> LocalBaidu.playUrl(cookie, token, entry.id)
                                        }
                                    }
                                }.onSuccess { url ->
                                    val headers = if (provider == "quark") {
                                        LocalQuark.headers(cookie)
                                    } else if (provider == "pan115") {
                                        LocalPan115.headers(cookie)
                                    } else {
                                        LocalBaidu.headers(cookie)
                                    }
                                    onPlay(LocalPlay(url = url, title = entry.name, headers = headers))
                                }.onFailure {
                                    onToast(it.message ?: "取播放地址失败")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// ------------------------------------------------------------
// 本机（SAF）浏览
// ------------------------------------------------------------

@Composable
private fun SafBrowser(
    source: LocalSource,
    palette: TvPalette,
    fs: Float,
    firstFocus: androidx.compose.ui.focus.FocusRequester,
    refreshTick: Int,
    onBack: () -> Unit,
    onPlay: (LocalPlay) -> Unit,
) {
    val context = LocalContext.current
    val treeUri = remember(source.id) { Uri.parse(source.rootUri) }
    var stack by remember(source.id) { mutableStateOf<List<String>>(emptyList()) }
    var entries by remember { mutableStateOf<List<SafEntry>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    val parentDocId = stack.lastOrNull()

    LaunchedEffect(parentDocId, retry, refreshTick) {
        loading = true
        error = null
        runCatching { withContext(Dispatchers.IO) { listSaf(context, treeUri, parentDocId) } }
            .onSuccess { entries = it }
            .onFailure { error = it.message ?: "读取失败" }
        loading = false
    }

    BackHandler {
        if (stack.isEmpty()) onBack() else stack = stack.dropLast(1)
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp)) {
        BrowserHeader(
            title = source.name,
            detail = if (stack.isEmpty()) source.detail else "层级 ${stack.size}",
            palette = palette,
            fs = fs,
            firstFocus = firstFocus,
            onBack = onBack,
        )
        when {
            loading -> Text("正在读取目录…", color = palette.text2, fontSize = (13 * fs).sp)
            error != null -> {
                Text(error!!, color = palette.text3, fontSize = (12.5f * fs).sp)
                Spacer(Modifier.height(10.dp))
                LocalAction("重试", palette, fs, primary = true) { retry += 1 }
            }
            entries.isEmpty() -> LocalEmpty("这个目录是空的", "换一个目录，或重新授权。", palette, fs)
            else -> LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                items(entries, key = { it.uri.toString() }) { entry ->
                    FileRow(
                        name = entry.name,
                        meta = if (entry.isDir) "目录" else sizeText(entry.size),
                        directory = entry.isDir,
                        palette = palette,
                        fs = fs,
                    ) {
                        if (entry.isDir) {
                            stack = stack + DocumentsContract.getDocumentId(entry.uri)
                        } else {
                            onPlay(LocalPlay(entry.uri.toString(), entry.name))
                        }
                    }
                }
            }
        }
    }
}