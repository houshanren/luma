package ai.luma.android.tv.settings

/// 「我的 · 接入与源」里的搜刮源：全部就地编辑，不再跳二级页。

import ai.luma.android.tv.data.TvPrefs
import ai.luma.android.tv.input.TvInputAnchorState
import ai.luma.android.tv.input.TvInputDeck
import ai.luma.android.tv.input.TvInputKind
import ai.luma.android.tv.input.TvInputSpec
import ai.luma.android.tv.input.TvInputTier
import ai.luma.android.tv.input.rememberTvInputAnchor
import ai.luma.android.tv.input.tvInputAnchor
import ai.luma.android.tv.theme.LocalTvFontScale
import ai.luma.android.tv.theme.LocalTvPalette
import ai.luma.android.tv.theme.TvPalette
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/// 搜刮源：TMDB 负责海报 / 评分 / 简介，豆瓣负责口碑与榜单。
///
/// 编辑统一走底部输入台：数字 / 字母 / 符号按字段裁剪，长串可以扫码用手机打。
@Composable
internal fun MeScrapeSection(palette: TvPalette, prefs: TvPrefs) {
    val fs = LocalTvFontScale.current
    var enabled by remember { mutableStateOf(prefs.scrapeEnabled) }
    var tmdbKey by remember { mutableStateOf(prefs.tmdbKey) }
    var doubanCookie by remember { mutableStateOf(prefs.doubanCookie) }
    var editing by remember { mutableStateOf<EditTarget?>(null) }
    val tmdbAnchor = rememberTvInputAnchor()
    val cookieAnchor = rememberTvInputAnchor()

    fun save(target: EditTarget, value: String) {
        when (target) {
            EditTarget.TmdbKey -> { tmdbKey = value; prefs.tmdbKey = value }
            EditTarget.DoubanCookie -> { doubanCookie = value; prefs.doubanCookie = value }
        }
    }

    fun valueOf(target: EditTarget): String = when (target) {
        EditTarget.TmdbKey -> tmdbKey
        EditTarget.DoubanCookie -> doubanCookie
    }

    // 手机扫码：长 Cookie 用遥控器敲太苦，电视起一个局域网页，手机填完回写。
    val portal = remember { TvScrapePortalHolder.get(prefs) }
    var portalUrl by remember { mutableStateOf<String?>(null) }
    var qr by remember { mutableStateOf<android.graphics.Bitmap?>(null) }
    var savedCount by remember { mutableIntStateOf(portal.savedCount) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(portalUrl) {
        while (portalUrl != null) {
            delay(600)
            if (portal.savedCount != savedCount) {
                savedCount = portal.savedCount
                // 手机上保存之后，把页面上的值同步成刚写入的，避免「显示旧的、实际是新的」。
                tmdbKey = prefs.tmdbKey
                doubanCookie = prefs.doubanCookie
                enabled = prefs.scrapeEnabled
            }
        }
    }

    MeSection(palette, "搜刮源", "海报 · 评分 · 简介：TMDB 优先，豆瓣兜底") {
        MeToggle(
            palette,
            "启用搜刮",
            if (enabled) "详情页用 TMDB / 豆瓣 补海报与资料" else "关掉：只用源站自带的封面与简介",
            enabled,
        ) {
            enabled = it
            prefs.scrapeEnabled = it
        }
        Spacer(Modifier.height(8.dp))
        ScrapeRow(palette, "TMDB API Key", mask(tmdbKey), tmdbKey.isNotBlank(), tmdbAnchor) {
            editing = EditTarget.TmdbKey
        }
        Spacer(Modifier.height(6.dp))
        ScrapeRow(palette, "豆瓣 Cookie（可不填）", mask(doubanCookie), doubanCookie.isNotBlank(), cookieAnchor) {
            editing = EditTarget.DoubanCookie
        }

        Spacer(Modifier.height(8.dp))
        MeWideAction(
            palette,
            if (portalUrl == null) "手机扫码填这些字段" else "收起二维码",
            Modifier.fillMaxWidth(),
            hint = if (portalUrl == null) "电视上打字慢，长 Cookie 建议扫码后手机上填" else null,
            quiet = true,
        ) {
            if (portalUrl == null) {
                val url = portal.start()
                portalUrl = url
                scope.launch { qr = url?.let { qrBitmap(it) } }
            } else {
                portal.stop()
                portalUrl = null
                qr = null
            }
        }
        qr?.let { bitmap ->
            Image(
                bitmap = bitmap.asImageBitmap(),
                contentDescription = "手机扫码配置",
                modifier = Modifier
                    .padding(top = 10.dp)
                    .fillMaxWidth()
                    .height(170.dp),
                contentScale = ContentScale.Fit,
            )
        }
        portalUrl?.let { url ->
            Text(
                url,
                fontSize = (9.5 * fs).sp,
                color = palette.accent,
                modifier = Modifier.padding(top = 6.dp),
            )
            Text(
                if (savedCount == 0) "手机和电视要在同一个 Wi-Fi；填完点「保存到电视」。"
                else "已收到 $savedCount 次，上面的值已同步。",
                fontSize = (9 * fs).sp,
                color = palette.text3,
                modifier = Modifier.padding(top = 4.dp),
            )
        }
    }

    // 编辑走统一输入台：整屏弹一层，长串还能点「手机」扫码接力。
    editing?.let { target ->
        TvInputDeck(
            spec = TvInputSpec(
                key = "scrape.${target.name}",
                title = target.title,
                hint = target.hint,
                kind = when (target) {
                    EditTarget.TmdbKey -> TvInputKind.Hex
                    EditTarget.DoubanCookie -> TvInputKind.Secret
                },
                tier = TvInputTier.Wide,
                maxLength = when (target) {
                    EditTarget.TmdbKey -> 64
                    EditTarget.DoubanCookie -> 2048
                },
                masked = true,
                qrFirst = true,
                storeRecent = false,
            ),
            initial = valueOf(target),
            anchor = when (target) {
                EditTarget.TmdbKey -> tmdbAnchor.bounds
                EditTarget.DoubanCookie -> cookieAnchor.bounds
            },
            onCancel = { editing = null },
            onConfirm = { value ->
                save(target, value.trim())
                editing = null
            },
        )
    }
}

/// 两个可改的字段。标题与提示挂在这，键盘面板只管敲字。
/// 语言 / 地区 / 镜像这类型常量已固定成默认值（zh-CN / CN / movie.douban.com），不再占界面。
private enum class EditTarget(val title: String, val hint: String) {
    TmdbKey(
        "TMDB API Key",
        "themoviedb.org → 设置 → API → 复制 Key",
    ),
    DoubanCookie(
        "豆瓣 Cookie",
        "登录豆瓣后从浏览器复制；太长就用上面的手机扫码",
    ),
}

@Composable
private fun ScrapeRow(
    palette: TvPalette,
    label: String,
    value: String,
    configured: Boolean,
    anchor: TvInputAnchorState? = null,
    onClick: () -> Unit,
) {
    val fs = LocalTvFontScale.current
    var focused by remember { mutableStateOf(false) }
    Row(
        Modifier
            .fillMaxWidth()
            .then(if (anchor != null) Modifier.tvInputAnchor(anchor) else Modifier)
            .background(if (focused) palette.surface2 else palette.surface, RoundedCornerShape(12.dp))
            .border(
                if (focused) 2.dp else 1.dp,
                if (focused) palette.accent else palette.line,
                RoundedCornerShape(12.dp),
            )
            .onFocusChanged { focused = it.isFocused }
            .meClickable(onClick)
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(label, fontSize = (12 * fs).sp, fontWeight = FontWeight.SemiBold, color = palette.text)
            Text(
                value.ifBlank { "未填写" },
                fontSize = (9.5 * fs).sp,
                color = if (configured) palette.text2 else palette.text3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Text("编辑", fontSize = (10 * fs).sp, fontWeight = FontWeight.SemiBold, color = palette.accent)
    }
}

private fun mask(value: String): String = when {
    value.isBlank() -> ""
    value.length <= 8 -> "••••"
    else -> value.take(4) + "••••" + value.takeLast(4)
}

