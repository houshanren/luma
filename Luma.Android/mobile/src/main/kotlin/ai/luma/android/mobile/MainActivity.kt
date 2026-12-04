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
        setContent { PhoneApp() }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    /// `luma://pair?addr=…&code=…` 与 iOS `onOpenURL` 同一套解析：
    /// 扫码后直接进配对，不要求用户手输地址。
    private fun handleIntent(intent: Intent?) {
        val uri: Uri = intent?.data ?: return
        if (uri.scheme?.lowercase() != "luma") return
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
object LumaIntents {
    var pendingPair by mutableStateOf<Pair<String, String>?>(null)
    var pendingTab by mutableStateOf<PhoneTab?>(null)
}