package ai.luma.android.tv

import ai.luma.android.tv.data.TvPrefs

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/// 开机自启动：只在用户打开「开机直接进拾光」时拉起，默认关闭。
class TvBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        if (!TvPrefs(context).autoStart) return
        runCatching {
            context.startActivity(
                Intent(context, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }
}