package ai.luma.android.mobile

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

class MainActivity : ComponentActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        handleIntent(intent)
        // 冷启动开屏：与 TV 端同一套「拾光」进场动画（见 PhoneLaunch.kt）。
        setContent { PhoneLaunchGate { PhoneApp() } }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    /// 播放器在栈上时按 Home 自动进画中画，与 iPhone 的 PiP 行为对齐。
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (LumaPip.active && !LumaPip.inPip) LumaPip.enter(this)
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: android.content.res.Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        LumaPip.inPip = isInPictureInPictureMode
    }

    /// `luma://pair?addr=…&code=…` 与 iOS `onOpenURL` 同一套解析：
    /// 扫码后直接进配对，不要求用户手输地址。
    private fun handleIntent(intent: Intent?) {
        // 系统分享：图片 / 视频直接回传主机，与 iOS Share Extension 同一职责。
        if (intent?.action == Intent.ACTION_SEND) {
            val shared = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                ?: intent.clipData?.getItemAt(0)?.uri
            if (shared != null) {
                LumaIntents.pendingShare = shared
                return
            }
        }
        val uri: Uri = intent?.data ?: return
        if (uri.scheme?.lowercase() != "luma") return
        // 开播提醒点进来：luma://tv/program?channel=…&start=…&title=…
        if (uri.host?.lowercase() == "tv" && uri.path == "/program") {
            val channel = uri.getQueryParameter("channel").orEmpty()
            if (channel.isNotBlank()) {
                LumaIntents.pendingTvProgram = PendingTvProgram(
                    channelName = channel,
                    startMs = uri.getQueryParameter("start")?.toLongOrNull() ?: 0L,
                    title = uri.getQueryParameter("title").orEmpty(),
                )
                LumaIntents.pendingTab = PhoneTab.TV
            }
            return
        }
        when (uri.host?.lowercase()) {
            "pair" -> {
                val address = uri.getQueryParameter("addr")
                    ?: uri.getQueryParameter("address").orEmpty()
                val code = uri.getQueryParameter("code").orEmpty()
                if (address.isNotBlank() && code.length == 6) {
                    LumaIntents.pendingPair = address to code
                }
            }
            "gallery", "library", "photos" -> LumaIntents.pendingTab = PhoneTab.Library
            "cinema", "movie", "movies" -> LumaIntents.pendingTab = PhoneTab.Cinema
            "tv", "live" -> LumaIntents.pendingTab = PhoneTab.TV
            "resource", "resources", "catalog" -> LumaIntents.pendingTab = PhoneTab.Resource
        }
    }
}

/// 冷启动 intent 的落点：Compose 根视图起来后再消费，避免 Activity 还没 `setContent`。
/// 用 Compose 状态持有，App 已在运行时再来深链也能被 `LaunchedEffect` 接住。
/// 开播提醒 / 通知深链要落的节目。
data class PendingTvProgram(
    val channelName: String,
    val startMs: Long,
    val title: String,
)

object LumaIntents {
    var pendingPair by mutableStateOf<Pair<String, String>?>(null)
    var pendingTab by mutableStateOf<PhoneTab?>(null)
    var pendingShare by mutableStateOf<Uri?>(null)
    var pendingTvProgram by mutableStateOf<PendingTvProgram?>(null)
}