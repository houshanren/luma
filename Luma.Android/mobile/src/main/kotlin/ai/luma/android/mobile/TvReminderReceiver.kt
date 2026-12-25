package ai.luma.android.mobile

import android.Manifest
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import ai.luma.android.core.TVReminders
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/// 电视开播提醒的本地广播：AlarmManager 到点后在这里发一条通知。
///
/// 只靠本机：不用主机在线，也不用前台服务；点通知回到 App。
class TvReminderReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        // 只认自己排的预约广播。
        if (intent.action != TVReminders.ACTION_REMIND) return

        val id = intent.getStringExtra(TVReminders.EXTRA_ID).orEmpty()
        val channel = intent.getStringExtra(TVReminders.EXTRA_NAME).orEmpty()
        val title = intent.getStringExtra(TVReminders.EXTRA_TITLE).orEmpty()
        val startMs = intent.getLongExtra(TVReminders.EXTRA_START, 0L)

        TVReminders.ensureChannel(context)

        // 点击通知直接落到这条节目：带着频道名与开播时间进电视页。
        val deepLink = Uri.parse("luma://tv/program").buildUpon()
            .appendQueryParameter("channel", channel)
            .appendQueryParameter("start", startMs.toString())
            .appendQueryParameter("title", title)
            .build()
        val open = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            data = deepLink
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            context,
            id.hashCode(),
            open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val body = if (startMs > 0L) "${clock(startMs)} $title" else title
        val notification = NotificationCompat.Builder(context, TVReminders.CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle("即将开播 · $channel")
            .setContentText(body)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
            .build()

        // Android 13 起没有 POST_NOTIFICATIONS 就发不出去，静默跳过即可（预约列表仍在 App 内）。
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        runCatching { NotificationManagerCompat.from(context).notify(id.hashCode(), notification) }
    }

    /// 正文时间：HH:mm。
    private fun clock(ms: Long): String =
        DateTimeFormatter.ofPattern("HH:mm", Locale.CHINA)
            .format(Instant.ofEpochMilli(ms).atZone(ZoneId.systemDefault()))
}