package ai.luma.android.mobile

import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.action.Action
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.action.actionStartActivity
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Column
import androidx.glance.layout.ContentScale
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextAlign
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import ai.luma.android.core.WidgetSnapshot
import ai.luma.android.core.WidgetSnapshotStore

/// 拾光桌面小组件：4×2 的品牌卡片 + 继续观看快照 + 四个快捷入口。
/// 快照来自 WidgetSnapshotStore，只存文字，不拉网络；
/// 配色沿用 iOS `WidgetBackdrop` 的深色暖墨底（#17130F），高光留给文字与入口本身。
private val InkBackground = Color(0xFF17130F)
private val TextPrimary = Color(0xFFFFFFFF)
private val TextSecondary = Color(0x8CFFFFFF) // 白色 55%
private val ChipBackground = Color(0x14FFFFFF) // 白色 8%

/// 快捷入口：label 是展示文案，host 是 `luma://` 深链的 host，action 是点击后启动的 PendingIntent。
private data class QuickEntry(
    val label: String,
    val host: String,
    val action: Action,
)

class LumaWidget : GlanceAppWidget() {

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        // 整块卡片打开 App（保留上次停留的页签）。
        val openApp = actionStartActivity(lumaIntent(context))
        // 四个入口分别带上 luma:// host，MainActivity.handleIntent 会切到对应页签。
        val entries = listOf("图库" to "gallery", "影院" to "cinema", "电视" to "tv", "资源" to "resource")
            .map { (label, host) ->
                QuickEntry(label = label, host = host, action = actionStartActivity(lumaIntent(context, host)))
            }
        val snapshot = WidgetSnapshotStore(context).read()
        provideContent {
            LumaWidgetContent(openApp = openApp, entries = entries, snapshot = snapshot)
        }
    }

    /// 深链 Intent：显式指向 MainActivity，data 走 `luma://`。
    /// 每个入口的 data 不同，PendingIntent 才不会按 filterEquals 互相覆盖；
    /// 不带 host 时只是普通启动，不会触发页签切换。
    private fun lumaIntent(context: Context, host: String? = null): Intent =
        Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            if (host != null) {
                action = Intent.ACTION_VIEW
                data = Uri.parse("luma://$host")
            }
        }
}

@Composable
private fun LumaWidgetContent(
    openApp: Action,
    entries: List<QuickEntry>,
    snapshot: WidgetSnapshot,
) {
    val primary = snapshot.lastTitle?.let { "继续观看 · ${it.take(18)}" }
        ?: "图库 ${snapshot.libraryCount} 项"
    val secondary = when {
        snapshot.lastTitle != null ->
            listOfNotNull(
                snapshot.lastSubtitle?.take(16),
                if (snapshot.lastProgress > 0) "已看 ${snapshot.lastProgress}%" else null,
            ).joinToString(" · ").ifBlank { "上次没看完" }
        snapshot.hostName != null -> "${snapshot.hostName} · 已连接"
        else -> "还没连接主机"
    }
    Column(
        modifier = GlanceModifier
            .fillMaxSize()
            .background(InkBackground)
            .cornerRadius(20.dp)
            .padding(14.dp)
            .clickable(openApp),
    ) {
        Row(
            modifier = GlanceModifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Image(
                provider = ImageProvider(R.mipmap.ic_launcher),
                contentDescription = null,
                modifier = GlanceModifier.size(28.dp).cornerRadius(8.dp),
                contentScale = ContentScale.Fit,
            )
            Spacer(GlanceModifier.width(10.dp))
            Column {
                Text(
                    text = "拾光",
                    style = TextStyle(
                        fontSize = 16.sp,
                        fontWeight = FontWeight.Bold,
                        color = ColorProvider(TextPrimary),
                    ),
                )
                Text(
                    text = "随身看片 · 照片回家",
                    style = TextStyle(
                        fontSize = 10.sp,
                        color = ColorProvider(TextSecondary),
                    ),
                )
            }
        }
        Spacer(GlanceModifier.height(8.dp))
        Text(
            text = primary,
            style = TextStyle(
                fontSize = 11.sp,
                fontWeight = FontWeight.Medium,
                color = ColorProvider(TextPrimary),
            ),
        )
        Text(
            text = secondary,
            style = TextStyle(
                fontSize = 9.5.sp,
                color = ColorProvider(TextSecondary),
            ),
        )
        // 把入口推到底部：4×2 的格子高一点时也不会头重脚轻。
        Spacer(GlanceModifier.defaultWeight())
        Row(modifier = GlanceModifier.fillMaxWidth()) {
            entries.forEachIndexed { index, entry ->
                if (index > 0) Spacer(GlanceModifier.width(6.dp))
                // 同一行多个 fillMaxWidth 会均分剩余宽度，四块入口等宽。
                Text(
                    text = entry.label,
                    modifier = GlanceModifier
                        .fillMaxWidth()
                        .background(ChipBackground)
                        .cornerRadius(10.dp)
                        .padding(vertical = 7.dp)
                        .clickable(entry.action),
                    style = TextStyle(
                        fontSize = 11.sp,
                        color = ColorProvider(TextPrimary),
                        textAlign = TextAlign.Center,
                    ),
                )
            }
        }
    }
}

/// 系统小组件宿主：把 `LumaWidget` 交给 AppWidgetManager 驱动。
class LumaWidgetReceiver : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = LumaWidget()
}