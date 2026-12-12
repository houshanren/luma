package ai.luma.android.tv.local

import ai.luma.android.tv.theme.LocalTvFontScale
import ai.luma.android.tv.SmbAccess
import ai.luma.android.tv.theme.LocalTvPalette
import ai.luma.android.tv.theme.TvPalette
import android.content.Intent
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ArrowBack
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ChevronRight
import androidx.compose.material.icons.outlined.Cloud
import androidx.compose.material.icons.outlined.Computer
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Storage
import androidx.compose.material.icons.outlined.Usb
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID

private data class LocalProvider(
    val id: String,
    val name: String,
    val short: String,
    val note: String,
    val tone: Color,
    val available: Boolean = true,
)

private val localProviders = listOf(
    LocalProvider("aliyun", "阿里云盘", "阿", "扫码登录 · 网页令牌续期", Color(0xFFF0B35A)),
    LocalProvider("quark", "夸克网盘", "夸", "扫码登录 · 网页 Cookie", Color(0xFF7FA7E8)),
    LocalProvider("pan115", "115", "115", "扫码登录 · 以 TV 设备接入", Color(0xFFA78BFA)),
    LocalProvider("baidu", "百度网盘", "百", "扫码登录 · 百度 App 扫一扫", Color(0xFF6EA8FF)),
)

/// 三家 Cookie 扫码的差异只在「二维码是文本还是图片」与文案。
private data class CookieSite(
    val id: String,
    val name: String,
    val short: String,
    val hint: String,
    val imageQr: Boolean,
)

private fun cookieSite(id: String): CookieSite = when (id) {
    "quark" -> CookieSite("quark", "夸克网盘", "夸", "打开夸克 App，在首页点「扫一扫」", false)
    "pan115" -> CookieSite("pan115", "115 网盘", "115", "打开 115 App 扫一扫；以 TV 端登录，不会挤掉手机", false)
    "baidu" -> CookieSite("baidu", "百度网盘", "百", "打开百度 App 或百度网盘 App 扫一扫", true)
    else -> CookieSite(id, "网盘", "盘", "用对应 App 扫一扫", false)
}

@Composable
internal fun LocalFlowScreen(
    flow: LocalFlow,
    secrets: LocalSecretStore,
    palette: TvPalette,
    fs: Float,
    onFlow: (LocalFlow?) -> Unit,
    onSourceAdded: (LocalSource) -> Unit,
    onToast: (String) -> Unit,
) {
    when (flow) {
        LocalFlow.Providers -> LocalProviderScreen(
            palette = palette,
            fs = fs,
            onBack = { onFlow(null) },
            onPick = { provider ->
                onFlow(LocalFlow.Qr(provider.id))
            },
        )

        is LocalFlow.Qr -> if (flow.provider == "aliyun") {
            LocalAliyunQrScreen(
                palette = palette,
                fs = fs,
                onBack = { onFlow(LocalFlow.Providers) },
                onConfirmed = { token -> onFlow(LocalFlow.Drives(token)) },
                onError = { onToast(it) },
            )
        } else {
            LocalCookieQrScreen(
                provider = flow.provider,
                secrets = secrets,
                palette = palette,
                fs = fs,
                onBack = { onFlow(LocalFlow.Providers) },
                onConnected = { source ->
                    onSourceAdded(source)
                    onFlow(LocalFlow.Done(source.id, source.name))
                },
                onToast = onToast,
            )
        }

        is LocalFlow.Drives -> LocalDriveScreen(
            token = flow.token,
            palette = palette,
            fs = fs,
            onBack = { onFlow(LocalFlow.Qr("aliyun")) },
            onPick = { drive -> onFlow(LocalFlow.Dirs(flow.token, drive, emptyList())) },
        )

        is LocalFlow.Dirs -> LocalDirScreen(
            flow = flow,
            secrets = secrets,
            palette = palette,
            fs = fs,
            onBack = {
                onFlow(
                    if (flow.path.isEmpty()) LocalFlow.Drives(flow.token)
                    else LocalFlow.Dirs(flow.token, flow.drive, flow.path.dropLast(1))
                )
            },
            onOpen = { entry -> onFlow(LocalFlow.Dirs(flow.token, flow.drive, flow.path + entry)) },
            onConnected = { source ->
                onSourceAdded(source)
                onFlow(LocalFlow.Done(source.id, source.name))
            },
            onToast = onToast,
        )

        LocalFlow.Smb -> LocalSmbScreen(
            secrets = secrets,
            palette = palette,
            fs = fs,
            onBack = { onFlow(null) },
            onConnected = { source ->
                onSourceAdded(source)
                onFlow(LocalFlow.Done(source.id, source.name))
            },
            onToast = onToast,
        )

        LocalFlow.LocalPick -> LocalSafScreen(
            palette = palette,
            fs = fs,
            onBack = { onFlow(null) },
            onConnected = { source ->
                onSourceAdded(source)
                onFlow(LocalFlow.Done(source.id, source.name))
            },
            onToast = onToast,
        )

        is LocalFlow.Done -> LocalDoneScreen(
            name = flow.name,
            palette = palette,
            fs = fs,
            onBrowse = { onFlow(null) },
            onAddMore = { onFlow(LocalFlow.Providers) },
        )
    }
}

// ------------------------------------------------------------
// 通用页头
// ------------------------------------------------------------

@Composable
private fun FlowHeader(
    title: String,
    subtitle: String,
    palette: TvPalette,
    fs: Float,
    onBack: (() -> Unit)?,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        if (onBack != null) {
            LocalSmallAction("‹ 返回", palette, fs, onClick = onBack)
            Spacer(Modifier.width(14.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(title, color = palette.text, fontSize = (25 * fs).sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(5.dp))
            Text(subtitle, color = palette.text2, fontSize = (12 * fs).sp)
        }
    }
    Spacer(Modifier.height(22.dp))
}

// ------------------------------------------------------------
// 网盘选择
// ------------------------------------------------------------

@Composable
private fun LocalProviderScreen(
    palette: TvPalette,
    fs: Float,
    onBack: () -> Unit,
    onPick: (LocalProvider) -> Unit,
) {
    BackHandler { onBack() }
    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp)) {
        FlowHeader(
            title = "选择网盘",
            subtitle = "四家都是手机扫码；电视不输入账号密码。",
            palette = palette,
            fs = fs,
            onBack = onBack,
        )
        val first = AutoFocus()
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            localProviders.take(2).forEachIndexed { index, provider ->
                LocalProviderCard(
                    modifier = Modifier.weight(1f).then(if (index == 0) Modifier.focusRequester(first) else Modifier),
                    provider = provider,
                    palette = palette,
                    fs = fs,
                    onClick = { onPick(provider) },
                )
            }
        }
        Spacer(Modifier.height(16.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            localProviders.drop(2).forEach { provider ->
                LocalProviderCard(
                    modifier = Modifier.weight(1f),
                    provider = provider,
                    palette = palette,
                    fs = fs,
                    onClick = { onPick(provider) },
                )
            }
        }
        Spacer(Modifier.height(22.dp))
        Text(
            "扫码后自动保存凭据；电视不保存明文密码。",
            color = palette.text3,
            fontSize = (11.5f * fs).sp,
        )
    }
}

@Composable
private fun LocalProviderCard(
    modifier: Modifier,
    provider: LocalProvider,
    palette: TvPalette,
    fs: Float,
    onClick: () -> Unit,
) {
    var focused by remember { mutableStateOf(false) }
    Row(
        modifier
            .clip(RoundedCornerShape(18.dp))
            .background(if (focused) palette.surface3 else palette.surface)
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) Color.White.copy(alpha = 0.82f) else palette.line,
                RoundedCornerShape(18.dp),
            )
            .focusable()
            .onPreviewKeyEvent { event ->
                if (event.type == androidx.compose.ui.input.key.KeyEventType.KeyDown &&
                    (event.key == androidx.compose.ui.input.key.Key.Enter ||
                        event.key == androidx.compose.ui.input.key.Key.DirectionCenter)
                ) {
                    onClick(); true
                } else false
            }
            .padding(20.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(52.dp)
                .clip(RoundedCornerShape(16.dp))
                .background(provider.tone.copy(alpha = 0.22f)),
            contentAlignment = Alignment.Center,
        ) {
            Text(provider.short, color = provider.tone, fontSize = (17 * fs).sp, fontWeight = FontWeight.Bold)
        }
        Spacer(Modifier.width(16.dp))
        Column(Modifier.weight(1f)) {
            Text(provider.name, color = palette.text, fontSize = (16 * fs).sp, fontWeight = FontWeight.Medium)
            Spacer(Modifier.height(5.dp))
            Text(provider.note, color = palette.text2, fontSize = (11.5f * fs).sp)
        }
        Text(
            if (provider.available) "扫码" else "下一批",
            color = if (provider.available) palette.accent else palette.text3,
            fontSize = (11 * fs).sp,
        )
    }
}

// ------------------------------------------------------------
// 阿里云盘扫码
// ------------------------------------------------------------

@Composable
private fun LocalAliyunQrScreen(
    palette: TvPalette,
    fs: Float,
    onBack: () -> Unit,
    onConfirmed: (AliyunToken) -> Unit,
    onError: (String) -> Unit,
) {
    BackHandler { onBack() }
    var session by remember { mutableStateOf<AliyunQrSession?>(null) }
    var phase by remember { mutableStateOf("正在生成二维码…") }
    var error by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    val first = AutoFocus(120)

    LaunchedEffect(retry) {
        error = null
        session = null
        phase = "正在生成二维码…"
        try {
            var current = LocalAliyun.generate()
            session = current
            phase = "打开阿里云盘 App 扫一扫"
            var pending = 0
            while (isActive) {
                delay(1600)
                if (System.currentTimeMillis() >= current.expiresAt) {
                    phase = "二维码已过期，正在换一张"
                    current = LocalAliyun.generate()
                    session = current
                    phase = "打开阿里云盘 App 扫一扫"
                    pending = 0
                    continue
                }
                when (val event = LocalAliyun.poll(current)) {
                    AliyunQrEvent.Waiting -> phase = "等待扫码"
                    AliyunQrEvent.Scanned -> phase = "已扫码，请在手机上确认"
                    is AliyunQrEvent.Confirmed -> {
                        phase = "已确认，正在获取登录凭据"
                        val token = LocalAliyun.refresh(event.refreshToken)
                        onConfirmed(token)
                        return@LaunchedEffect
                    }
                    AliyunQrEvent.ConfirmedWithoutCredential -> {
                        pending += 1
                        if (pending >= 6) {
                            error = "已确认但没拿到凭据，请重新扫码"
                            return@LaunchedEffect
                        }
                    }
                    AliyunQrEvent.Expired -> {
                        phase = "二维码已过期，正在换一张"
                        current = LocalAliyun.generate()
                        session = current
                        phase = "打开阿里云盘 App 扫一扫"
                        pending = 0
                    }
                    AliyunQrEvent.Canceled -> {
                        error = "已在手机上取消登录"
                        return@LaunchedEffect
                    }
                }
            }
        } catch (t: Throwable) {
            error = t.message ?: "扫码失败"
            onError(error!!)
        }
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp)) {
        FlowHeader(
            title = "登录阿里云盘",
            subtitle = "用手机 App 扫一扫；电视不输入账号密码。",
            palette = palette,
            fs = fs,
            onBack = onBack,
        )
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(40.dp)) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                QrCanvas(
                    code = session?.code.orEmpty(),
                    modifier = Modifier.size(340.dp),
                )
                Spacer(Modifier.height(12.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(
                        Modifier
                            .size(7.dp)
                            .clip(RoundedCornerShape(99.dp))
                            .background(if (error == null) palette.accent else Color(0xFFEF7B73)),
                    )
                    Spacer(Modifier.width(8.dp))
                    Text(phase, color = palette.text2, fontSize = (12 * fs).sp)
                }
            }
            Column(Modifier.weight(1f)) {
                Text("打开阿里云盘 App", color = palette.text, fontSize = (19 * fs).sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.height(10.dp))
                Text(
                    "在首页点「扫一扫」，对准电视上的二维码；手机上确认后电视会自动继续。",
                    color = palette.text2,
                    fontSize = (12.5f * fs).sp,
                    lineHeight = (19 * fs).sp,
                )
                Spacer(Modifier.height(20.dp))
                StepLine("1", "扫码", "用阿里云盘 App 扫电视上的码", palette, fs)
                StepLine("2", "确认", "在手机上点「确认登录」", palette, fs)
                StepLine("3", "选目录", "登录成功后选盘、选目录", palette, fs)
                Spacer(Modifier.height(18.dp))
                if (error != null) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Outlined.ErrorOutline, null, tint = Color(0xFFEF7B73), modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(error!!, color = Color(0xFFEF7B73), fontSize = (12 * fs).sp)
                    }
                    Spacer(Modifier.height(14.dp))
                    LocalAction("重新扫码", palette, fs, primary = true) { retry += 1 }
                } else {
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        LocalAction("换一张", palette, fs) { retry += 1 }
                        LocalAction("取消", palette, fs, onClick = onBack)
                    }
                }
            }
        }
    }
}

@Composable
private fun StepLine(index: String, title: String, detail: String, palette: TvPalette, fs: Float) {
    Row(
        Modifier.fillMaxWidth().padding(vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(24.dp)
                .clip(RoundedCornerShape(99.dp))
                .background(palette.accentSoft),
            contentAlignment = Alignment.Center,
        ) {
            Text(index, color = palette.accent, fontSize = (10.5f * fs).sp)
        }
        Spacer(Modifier.width(10.dp))
        Text(title, color = palette.text, fontSize = (12.5f * fs).sp, fontWeight = FontWeight.Medium)
        Spacer(Modifier.width(10.dp))
        Text(detail, color = palette.text3, fontSize = (11.5f * fs).sp)
    }
}

// ------------------------------------------------------------
// 夸克 / 115 / 百度：扫码直接换 Cookie
// ------------------------------------------------------------

/// 扫码确认后把来源落盘：Cookie 进 Keystore，元数据进 SharedPreferences。
private suspend fun saveCookieSource(
    provider: String,
    name: String,
    event: CookieQrEvent.Confirmed,
    secrets: LocalSecretStore,
): LocalSource {
    val id = "$provider-" + UUID.randomUUID().toString().take(8)
    secrets.put(id, "cookie", event.cookie)
    var account = event.account
    var detail = "扫码登录"
    when (provider) {
        "baidu" -> {
            val (token, uname) = LocalBaidu.identity(event.cookie)
            if (token.isNotBlank()) secrets.put(id, "token", token)
            if (uname.isNotBlank()) {
                account = uname
                detail = uname
            }
        }
        "pan115" -> {
            val uid = event.cookie.split(";")
                .map { it.trim() }
                .firstOrNull { it.startsWith("UID=") }
                ?.substringAfter("UID=")
                .orEmpty()
            if (uid.isNotBlank()) account = uid
        }
    }
    return LocalSource(
        id = id,
        kind = LocalSourceKind.CLOUD,
        name = name,
        detail = detail,
        account = account,
    )
}

@Composable
private fun LocalCookieQrScreen(
    provider: String,
    secrets: LocalSecretStore,
    palette: TvPalette,
    fs: Float,
    onBack: () -> Unit,
    onConnected: (LocalSource) -> Unit,
    onToast: (String) -> Unit,
) {
    BackHandler { onBack() }
    val site = remember(provider) { cookieSite(provider) }
    var code by remember { mutableStateOf("") }
    var image by remember { mutableStateOf<android.graphics.Bitmap?>(null) }
    var phase by remember { mutableStateOf("正在生成二维码…") }
    var error by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    AutoFocus(120)

    LaunchedEffect(retry) {
        error = null
        code = ""
        image = null
        phase = "正在生成二维码…"
        try {
            var expiresAt: Long
            var quarkToken = ""
            var pan115: LocalPan115.Session? = null
            var baidu: LocalBaidu.Session? = null
            when (provider) {
                "quark" -> {
                    val session = LocalQuark.generate()
                    quarkToken = session.token
                    code = session.code
                    expiresAt = session.expiresAt
                }
                "pan115" -> {
                    val session = LocalPan115.generate()
                    pan115 = session
                    code = session.code
                    expiresAt = session.expiresAt
                }
                else -> {
                    val session = LocalBaidu.generate()
                    baidu = session
                    val bytes = LocalBaidu.image(session)
                    image = android.graphics.BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                    expiresAt = session.expiresAt
                }
            }
            phase = "等待扫码"
            while (isActive) {
                if (System.currentTimeMillis() >= expiresAt) {
                    retry += 1
                    return@LaunchedEffect
                }
                val event = when (provider) {
                    "quark" -> LocalQuark.poll(quarkToken)
                    "pan115" -> LocalPan115.poll(pan115!!)
                    else -> LocalBaidu.poll(baidu!!)
                }
                when (event) {
                    CookieQrEvent.Waiting -> phase = "等待扫码"
                    CookieQrEvent.Scanned -> phase = "已扫码，请在手机上确认"
                    is CookieQrEvent.Confirmed -> {
                        phase = "已确认，正在保存来源"
                        val source = saveCookieSource(provider, site.name, event, secrets)
                        onToast("已接入 ${source.name}")
                        onConnected(source)
                        return@LaunchedEffect
                    }
                    CookieQrEvent.Expired -> {
                        retry += 1
                        return@LaunchedEffect
                    }
                    CookieQrEvent.Canceled -> {
                        error = "已在手机上取消登录"
                        return@LaunchedEffect
                    }
                }
                // 百度是长轮询，服务端已经挂过一段时间，这里短一点。
                delay(if (provider == "baidu") 500 else 1500)
            }
        } catch (t: Throwable) {
            error = t.message ?: "扫码失败"
        }
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp)) {
        FlowHeader(
            title = "登录${site.name}",
            subtitle = "用手机 App 扫一扫；电视不输入账号密码。",
            palette = palette,
            fs = fs,
            onBack = onBack,
        )
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(40.dp)) {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Box(Modifier.size(340.dp), contentAlignment = Alignment.Center) {
                    val bitmap = image
                    if (bitmap != null) {
                        Image(
                            bitmap.asImageBitmap(),
                            contentDescription = null,
                            modifier = Modifier
                                .size(340.dp)
                                .clip(RoundedCornerShape(20.dp))
                                .background(Color.White),
                        )
                    } else if (code.isNotBlank()) {
                        QrCanvas(code = code, modifier = Modifier.size(340.dp))
                    } else {
                        Box(
                            Modifier
                                .size(340.dp)
                                .clip(RoundedCornerShape(20.dp))
                                .background(Color.White),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text("二维码生成中…", color = Color(0xFF6B7280), fontSize = 12.sp)
                        }
                    }
                }
                Spacer(Modifier.height(12.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(
                        Modifier
                            .size(7.dp)
                            .clip(RoundedCornerShape(99.dp))
                            .background(if (error == null) palette.accent else Color(0xFFEF7B73)),
                    )
                    Spacer(Modifier.width(8.dp))
                    Text(phase, color = palette.text2, fontSize = (12 * fs).sp)
                }
            }
            Column(Modifier.weight(1f)) {
                Text(site.hint, color = palette.text, fontSize = (19 * fs).sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.height(10.dp))
                Text(
                    "手机上确认后电视会自动继续，不需要在电视上输入任何账号信息。",
                    color = palette.text2,
                    fontSize = (12.5f * fs).sp,
                    lineHeight = (19 * fs).sp,
                )
                Spacer(Modifier.height(20.dp))
                StepLine("1", "扫码", "用${site.name} App 扫电视上的码", palette, fs)
                StepLine("2", "确认", "在手机上点「确认登录」", palette, fs)
                StepLine("3", "接入完成", "凭据加密保存，直接进目录", palette, fs)
                Spacer(Modifier.height(18.dp))
                if (error != null) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Outlined.ErrorOutline, null, tint = Color(0xFFEF7B73), modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(error!!, color = Color(0xFFEF7B73), fontSize = (12 * fs).sp)
                    }
                    Spacer(Modifier.height(14.dp))
                    LocalAction("重新扫码", palette, fs, primary = true) { retry += 1 }
                } else {
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        LocalAction("换一张", palette, fs) { retry += 1 }
                        LocalAction("取消", palette, fs, onClick = onBack)
                    }
                }
            }
        }
    }
}

@Composable
private fun QrCanvas(code: String, modifier: Modifier = Modifier) {
    val matrix = remember(code) {
        if (code.isBlank()) null
        else runCatching {
            QRCodeWriter().encode(code, BarcodeFormat.QR_CODE, 512, 512)
        }.getOrNull()
    }
    Box(
        modifier
            .clip(RoundedCornerShape(20.dp))
            .background(Color.White)
            .padding(14.dp),
    ) {
        if (matrix == null) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("二维码生成中…", color = Color(0xFF6B7280), fontSize = 12.sp)
            }
        } else {
            Canvas(Modifier.fillMaxSize()) {
                val cell = size.minDimension / matrix.width
                for (y in 0 until matrix.height) {
                    for (x in 0 until matrix.width) {
                        if (!matrix[x, y]) continue
                        drawRect(
                            color = Color(0xFF0B0F17),
                            topLeft = Offset(x * cell, y * cell),
                            size = Size(cell, cell),
                        )
                    }
                }
            }
        }
    }
}

// ------------------------------------------------------------
// 选择盘
// ------------------------------------------------------------

@Composable
private fun LocalDriveScreen(
    token: AliyunToken,
    palette: TvPalette,
    fs: Float,
    onBack: () -> Unit,
    onPick: (AliyunDrive) -> Unit,
) {
    BackHandler { onBack() }
    var drives by remember { mutableStateOf<List<AliyunDrive>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(token, retry) {
        loading = true
        error = null
        runCatching { withContext(Dispatchers.IO) { LocalAliyun.drives(token) } }
            .onSuccess { drives = it }
            .onFailure { error = it.message ?: "读取盘失败" }
        loading = false
    }
    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp)) {
        FlowHeader(
            title = "选择要接入的盘",
            subtitle = "一个账号可能有多个盘；先接一个，稍后还可以再加。",
            palette = palette,
            fs = fs,
            onBack = onBack,
        )
        when {
            loading -> Text("正在读取盘…", color = palette.text2, fontSize = (13 * fs).sp)
            error != null -> {
                Text(error!!, color = Color(0xFFEF7B73), fontSize = (12.5f * fs).sp)
                Spacer(Modifier.height(12.dp))
                LocalAction("重试", palette, fs, primary = true) { retry += 1 }
            }
            else -> {
                val first = AutoFocus()
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    drives.forEachIndexed { index, drive ->
                        LocalFocusRow(
                            palette = palette,
                            onClick = { onPick(drive) },
                        ) {
                            Column(
                                Modifier
                                    .then(if (index == 0) Modifier.focusRequester(first) else Modifier)
                                    .padding(22.dp),
                            ) {
                                Icon(Icons.Outlined.Cloud, null, tint = palette.accent, modifier = Modifier.size(28.dp))
                                Spacer(Modifier.height(18.dp))
                                Text(drive.name, color = palette.text, fontSize = (18 * fs).sp, fontWeight = FontWeight.SemiBold)
                                Spacer(Modifier.height(6.dp))
                                Text("选择这个盘", color = palette.text3, fontSize = (11.5f * fs).sp)
                            }
                        }
                    }
                }
            }
        }
    }
}

// ------------------------------------------------------------
// 选择目录
// ------------------------------------------------------------

@Composable
private fun LocalDirScreen(
    flow: LocalFlow.Dirs,
    secrets: LocalSecretStore,
    palette: TvPalette,
    fs: Float,
    onBack: () -> Unit,
    onOpen: (AliyunEntry) -> Unit,
    onConnected: (LocalSource) -> Unit,
    onToast: (String) -> Unit,
) {
    BackHandler { onBack() }
    val currentId = flow.path.lastOrNull()?.id ?: "root"
    var entries by remember { mutableStateOf<List<AliyunEntry>>(emptyList()) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(flow.token, currentId, retry) {
        loading = true
        error = null
        runCatching {
            withContext(Dispatchers.IO) {
                LocalAliyun.list(flow.drive.id, currentId, flow.token)
            }
        }.onSuccess { entries = it }
            .onFailure { error = it.message ?: "读取目录失败" }
        loading = false
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp)) {
        FlowHeader(
            title = "选择目录",
            subtitle = "只读接入；不会改动云盘里的文件。",
            palette = palette,
            fs = fs,
            onBack = onBack,
        )
        Text(
            listOf(flow.drive.name).plus(flow.path.map { it.name }).joinToString(" / "),
            color = palette.text3,
            fontSize = (11.5f * fs).sp,
        )
        Spacer(Modifier.height(12.dp))
        when {
            loading -> Text("正在读取目录…", color = palette.text2, fontSize = (13 * fs).sp)
            error != null -> {
                Text(error!!, color = Color(0xFFEF7B73), fontSize = (12.5f * fs).sp)
                Spacer(Modifier.height(10.dp))
                LocalAction("重试", palette, fs, primary = true) { retry += 1 }
            }
            else -> {
                LazyColumn(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    items(entries, key = { it.id }) { entry ->
                        LocalFocusRow(
                            palette = palette,
                            onClick = { if (entry.isDir) onOpen(entry) },
                        ) {
                            Row(
                                Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 13.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Icon(
                                    if (entry.isDir) Icons.Outlined.Folder else Icons.Outlined.PlayArrow,
                                    null,
                                    tint = if (entry.isDir) palette.accent else palette.text3,
                                    modifier = Modifier.size(17.dp),
                                )
                                Spacer(Modifier.width(10.dp))
                                Text(
                                    entry.name,
                                    color = palette.text,
                                    fontSize = (13 * fs).sp,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(
                                    if (entry.isDir) "目录" else sizeText(entry.size),
                                    color = palette.text3,
                                    fontSize = (11 * fs).sp,
                                )
                            }
                        }
                    }
                }
                Spacer(Modifier.height(12.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    LocalAction("接入此目录", palette, fs, primary = true) {
                        val id = "aliyun-" + UUID.randomUUID().toString().take(8)
                        secrets.put(id, "refresh", flow.token.refreshToken)
                        secrets.put(id, "access", flow.token.accessToken)
                        secrets.put(id, "expires", flow.token.expiresAt.toString())
                        val source = LocalSource(
                            id = id,
                            kind = LocalSourceKind.CLOUD,
                            name = "阿里云盘",
                            detail = flow.drive.name + " · " + (flow.path.lastOrNull()?.name ?: "根目录"),
                            driveId = flow.drive.id,
                            parentId = currentId,
                            account = "阿里云盘",
                        )
                        onToast("已接入 ${source.detail}")
                        onConnected(source)
                    }
                    if (flow.path.isNotEmpty()) {
                        LocalAction("上一级", palette, fs, onClick = onBack)
                    }
                }
            }
        }
    }
}

// ------------------------------------------------------------
// SMB
// ------------------------------------------------------------

@Composable
private fun LocalSmbScreen(
    secrets: LocalSecretStore,
    palette: TvPalette,
    fs: Float,
    onBack: () -> Unit,
    onConnected: (LocalSource) -> Unit,
    onToast: (String) -> Unit,
) {
    BackHandler { onBack() }
    val scope = rememberCoroutineScope()
    var host by remember { mutableStateOf("") }
    var share by remember { mutableStateOf("") }
    var user by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun connect() {
        if (host.isBlank() || share.isBlank()) {
            error = "先填主机与共享名"
            return
        }
        loading = true
        error = null
        scope.launch {
            runCatching {
                withContext(Dispatchers.IO) {
                    val access = SmbAccess(host.trim(), share.trim(), user.trim(), password)
                    try {
                        access.list("")
                    } finally {
                        access.close()
                    }
                }
            }.onSuccess {
                val id = "smb-" + UUID.randomUUID().toString().take(8)
                secrets.put(id, "password", password)
                val source = LocalSource(
                    id = id,
                    kind = LocalSourceKind.SMB,
                    name = "NAS · " + host.trim(),
                    detail = host.trim() + " / " + share.trim(),
                    host = host.trim(),
                    share = share.trim(),
                    user = user.trim(),
                    rootPath = "",
                )
                onToast("已接入 ${source.name}")
                onConnected(source)
            }.onFailure {
                error = it.message ?: "连接失败"
            }
            loading = false
        }
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp)) {
        FlowHeader(
            title = "连接 NAS / SMB",
            subtitle = "填一次地址与账号；密码只保存在本机 Keystore。",
            palette = palette,
            fs = fs,
            onBack = onBack,
        )
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(34.dp)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("地址", color = palette.text3, fontSize = (11 * fs).sp)
                LocalTextField(host, { host = it }, "192.168.1.20", palette, fs)
                Text("共享名", color = palette.text3, fontSize = (11 * fs).sp)
                LocalTextField(share, { share = it }, "Media", palette, fs)
                Text("账号（可留空）", color = palette.text3, fontSize = (11 * fs).sp)
                LocalTextField(user, { user = it }, "luma", palette, fs)
                Text("密码", color = palette.text3, fontSize = (11 * fs).sp)
                LocalTextField(password, { password = it }, "••••••••", palette, fs)
            }
            Column(Modifier.weight(1f)) {
                Icon(Icons.Outlined.Lock, null, tint = palette.accent, modifier = Modifier.size(24.dp))
                Spacer(Modifier.height(12.dp))
                Text("只读接入", color = palette.text, fontSize = (17 * fs).sp, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.height(8.dp))
                Text(
                    "连接后会真实列一次共享根目录；成功才保存来源。SMB 密码不会明文落盘。",
                    color = palette.text2,
                    fontSize = (12 * fs).sp,
                    lineHeight = (18 * fs).sp,
                )
                Spacer(Modifier.height(16.dp))
                if (error != null) {
                    Text(error!!, color = Color(0xFFEF7B73), fontSize = (12 * fs).sp)
                    Spacer(Modifier.height(10.dp))
                }
                val first = AutoFocus()
                LocalAction(
                    if (loading) "正在连接…" else "测试并保存",
                    palette,
                    fs,
                    primary = true,
                    onClick = { if (!loading) connect() },
                )
                Spacer(Modifier.height(10.dp))
                Text("电视上打字不便时，可以先用 USB 键盘。手机填写在下一批。", color = palette.text3, fontSize = (11 * fs).sp)
            }
        }
    }
}

// ------------------------------------------------------------
// 本机目录（SAF）
// ------------------------------------------------------------

@Composable
private fun LocalSafScreen(
    palette: TvPalette,
    fs: Float,
    onBack: () -> Unit,
    onConnected: (LocalSource) -> Unit,
    onToast: (String) -> Unit,
) {
    BackHandler { onBack() }
    val context = LocalContext.current
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        runCatching {
            context.contentResolver.takePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION,
            )
        }
        val id = "local-" + UUID.randomUUID().toString().take(8)
        val raw = uri.lastPathSegment?.substringAfterLast(':').orEmpty()
        val name = raw.ifBlank { "本机目录" }
        val source = LocalSource(
            id = id,
            kind = LocalSourceKind.LOCAL,
            name = "本机 · $name",
            detail = uri.toString(),
            rootUri = uri.toString(),
        )
        onToast("已接入 ${source.name}")
        onConnected(source)
    }

    Column(Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp)) {
        FlowHeader(
            title = "接入本机目录",
            subtitle = "选一个 U 盘或文件夹；系统授权后只读访问。",
            palette = palette,
            fs = fs,
            onBack = onBack,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            LocalFocusRow(palette = palette) {
                Column(Modifier.padding(24.dp)) {
                    Icon(Icons.Outlined.Usb, null, tint = palette.accent, modifier = Modifier.size(30.dp))
                    Spacer(Modifier.height(18.dp))
                    Text("U 盘 / 移动硬盘", color = palette.text, fontSize = (18 * fs).sp, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.height(6.dp))
                    Text("选择存储卷里的影片目录。", color = palette.text2, fontSize = (11.5f * fs).sp)
                    Spacer(Modifier.height(16.dp))
                    LocalAction("选择目录", palette, fs, primary = true) { picker.launch(null) }
                }
            }
            LocalFocusRow(palette = palette) {
                Column(Modifier.padding(24.dp)) {
                    Icon(Icons.Outlined.Folder, null, tint = palette.accent, modifier = Modifier.size(30.dp))
                    Spacer(Modifier.height(18.dp))
                    Text("选择文件夹", color = palette.text, fontSize = (18 * fs).sp, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.height(6.dp))
                    Text("通过系统文件选择器授权一个目录。", color = palette.text2, fontSize = (11.5f * fs).sp)
                    Spacer(Modifier.height(16.dp))
                    LocalAction("打开选择器", palette, fs, primary = true) { picker.launch(null) }
                }
            }
        }
    }
}

// ------------------------------------------------------------
// 完成
// ------------------------------------------------------------

@Composable
private fun LocalDoneScreen(
    name: String,
    palette: TvPalette,
    fs: Float,
    onBrowse: () -> Unit,
    onAddMore: () -> Unit,
) {
    BackHandler { onBrowse() }
    val first = AutoFocus()
    Column(
        Modifier.fillMaxSize().padding(horizontal = 28.dp, vertical = 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Icon(Icons.Outlined.CheckCircle, null, tint = Color(0xFF55B79B), modifier = Modifier.size(68.dp))
        Spacer(Modifier.height(16.dp))
        Text("$name 已接入", color = palette.text, fontSize = (26 * fs).sp, fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(8.dp))
        Text("凭据已加密保存；下一步先浏览目录、试播一个文件。", color = palette.text2, fontSize = (12.5f * fs).sp)
        Spacer(Modifier.height(26.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.focusRequester(first)) {
                LocalAction("浏览目录", palette, fs, primary = true, onClick = onBrowse)
            }
            LocalAction("继续添加来源", palette, fs, onClick = onAddMore)
        }
    }
}