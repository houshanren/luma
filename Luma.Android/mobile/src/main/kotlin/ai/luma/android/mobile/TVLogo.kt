package ai.luma.android.mobile

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import ai.luma.android.core.TVLogoStore
import coil.compose.AsyncImage
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/// 频道台标：先读本地仓库，没有再去源站拉一次并落盘。
///
/// 只靠图片库缓存的话，换源 / 清缓存 / 系统清理之后台标要重下一遍；
/// 这里按归一化台名存原图，断网和离线也能显示，加载失败保持空白（调用方自己铺字牌）。
@Composable
fun TVLogo(
    name: String,
    url: String?,
    modifier: Modifier = Modifier,
    contentScale: ContentScale = ContentScale.Fit,
) {
    val context = LocalContext.current
    var local by remember(name) { mutableStateOf<File?>(null) }
    LaunchedEffect(name, url) {
        if (local != null) return@LaunchedEffect
        val cached = withContext(Dispatchers.IO) { TVLogoStore.cached(context, name) }
        if (cached != null) {
            local = cached
            return@LaunchedEffect
        }
        if (url.isNullOrBlank()) return@LaunchedEffect
        withContext(Dispatchers.IO) { TVLogoStore.fetch(context, name, listOf(url)) }?.let { local = it }
    }
    val model: Any? = local ?: url
    if (model != null) {
        Box(modifier) {
            AsyncImage(
                model = model,
                contentDescription = null,
                contentScale = contentScale,
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}