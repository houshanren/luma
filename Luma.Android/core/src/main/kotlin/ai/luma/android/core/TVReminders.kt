package ai.luma.android.core

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import kotlinx.serialization.Serializable
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/// 一条电视预约：节目开播前的本地提醒。
/// 与 iOS `MobileTVScheduledReminder` 对齐——只存展示要用的字段，不再回查节目单。
@Serializable
data class TVReminder(
    val id: String,
    val channelID: String,
    val channelName: String,
    val title: String,
    val startMs: Long,
    val endMs: Long,
)

/// 电视预约中心的本地实现：SharedPreferences 存列表 + AlarmManager 排闹钟。
///
/// 只做本地通知，不需要主机在线；列表跟着 App 重启还在，闹钟在重新打开电视页时补排。
/// 与 iOS `MobileTVReminders` 一套行为：预约 / 取消都只动本机。
object TVReminders {

    /// 通知渠道：Me 页「开播提醒 · 节目开始前 5 分钟」对应的就是这一条。
    const val CHANNEL_ID = "luma.tv.reminder"
    const val CHANNEL_NAME = "电视提醒"

    /// 广播 action：取消闹钟时必须构造同一个 Intent（action + data 唯一决定一条闹钟）。
    const val ACTION_REMIND = "ai.luma.android.action.TV_REMIND"

    const val EXTRA_ID = "id"
    const val EXTRA_CHANNEL = "channel"
    const val EXTRA_NAME = "name"
    const val EXTRA_TITLE = "title"
    const val EXTRA_START = "start"

    private const val PREFS = "luma.tv.reminders"
    private const val KEY_LIST = "list"
    private const val KEY_SPORTS = "sports"

    /// 提前量：开播前 5 分钟响。
    private const val LEAD_MS = 5 * 60 * 1000L

    /// 接收器在手机模块（mobile 依赖 core，core 不能反过来依赖它），只能按类名找。
    private const val RECEIVER_CLASS = "ai.luma.android.mobile.TvReminderReceiver"

    private val json = Json { ignoreUnknownKeys = true }

    /// 内存副本：`isSet` / `upcoming` / `count` 没有 Context 参数，读它即可。
    /// 磁盘数据在 `ensureChannel` / `toggle` / `remove` 里载入。
    private var cache: List<TVReminder> = emptyList()
    private var loaded = false
    private var sports: Set<String> = emptySet()
    private var appContext: Context? = null

    /// 预约 id：频道 + 节目唯一，取消时按同一个 id 找回来。
    fun idOf(channelID: String, programID: String): String = "$channelID|$programID"

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /// 载入磁盘：只在第一次 attach 时读一次，之后都用内存副本。
    private fun load(context: Context) {
        val raw = prefs(context).getString(KEY_LIST, null)
        cache = if (raw.isNullOrBlank()) {
            emptyList()
        } else {
            runCatching { json.decodeFromString<List<TVReminder>>(raw) }.getOrDefault(emptyList())
        }
        sports = prefs(context).getStringSet(KEY_SPORTS, emptySet()) ?: emptySet()
        loaded = true
    }

    private fun save(context: Context, list: List<TVReminder>) {
        cache = list
        loaded = true
        prefs(context).edit().putString(KEY_LIST, json.encodeToString(list)).apply()
    }

    /// 挂上 Context 并载入磁盘，同时把未来预约的闹钟补排一遍：
    /// 系统重启 / 应用被停用后闹钟会丢，重新打开电视页就能恢复。
    private fun attach(context: Context) {
        val app = context.applicationContext
        appContext = app
        if (loaded) return
        load(app)
        val now = System.currentTimeMillis()
        cache.filter { it.startMs > now }.forEach { schedule(app, it) }
    }

    fun isSet(channelID: String, programID: String): Boolean {
        val id = idOf(channelID, programID)
        return cache.any { it.id == id }
    }

    /// 关注中的赛事词。
    fun sports(): Set<String> = sports

    /// 关注 / 取消关注一个赛事词；返回 true 表示现在处于关注状态。
    fun toggleSportFollow(context: Context, keyword: String): Boolean {
        attach(context)
        val word = keyword.trim()
        if (word.isEmpty()) return false
        val next = if (word in sports) sports - word else sports + word
        sports = next
        prefs(context).edit().putStringSet(KEY_SPORTS, next).apply()
        return word in next
    }

    /// 还没到点的预约，按时间升序；顺手把过期的清出列表与磁盘。
    fun upcoming(limit: Int = 20): List<TVReminder> {
        val now = System.currentTimeMillis()
        val fresh = cache.filter { it.startMs > now }
        if (fresh.size != cache.size) appContext?.let { save(it, fresh) }
        return fresh.sortedBy { it.startMs }.take(limit)
    }

    /// 未读数：顶部铃铛红点用。
    fun count(): Int = upcoming(limit = Int.MAX_VALUE).size

    /// 预约 / 取消：返回 true 表示现在是「已预约」。
    fun toggle(context: Context, channel: TVChannelInfo, program: EPGProgram): Boolean {
        attach(context)
        val id = idOf(channel.id, program.id)
        val list = cache
        return if (list.any { it.id == id }) {
            save(context, list.filterNot { it.id == id })
            cancel(context, id)
            false
        } else {
            val reminder = TVReminder(
                id = id,
                channelID = channel.id,
                channelName = channel.name,
                title = program.title,
                startMs = program.startMs,
                endMs = program.endMs,
            )
            save(context, list + reminder)
            schedule(context, reminder)
            true
        }
    }

    fun remove(context: Context, id: String) {
        attach(context)
        save(context, cache.filterNot { it.id == id })
        cancel(context, id)
    }

    /// 通知渠道：Android 8 起必须先建渠道，否则通知会被系统丢掉。
    /// 顺带挂上 Context 并载入磁盘里的预约，界面其它查询就不用再传 Context。
    fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        attach(context)
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, CHANNEL_NAME, NotificationManager.IMPORTANCE_DEFAULT),
        )
    }

    /// 排闹钟：开播前 5 分钟；时间已到就 1 秒后响。
    /// 用 setAndAllowWhileIdle 不用精确闹钟，不申请 SCHEDULE_EXACT_ALARM。
    fun schedule(context: Context, reminder: TVReminder) {
        ensureChannel(context)
        val alarm = context.getSystemService(AlarmManager::class.java) ?: return
        val triggerAt = maxOf(System.currentTimeMillis() + 1000L, reminder.startMs - LEAD_MS)
        val intent = baseIntent(context, reminder.id).apply {
            putExtra(EXTRA_ID, reminder.id)
            putExtra(EXTRA_CHANNEL, reminder.channelID)
            putExtra(EXTRA_NAME, reminder.channelName)
            putExtra(EXTRA_TITLE, reminder.title)
            putExtra(EXTRA_START, reminder.startMs)
        }
        val pending = PendingIntent.getBroadcast(
            context,
            reminder.id.hashCode(),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, pending)
    }

    /// 取消闹钟：action + data + requestCode 与排程时完全一致，才能命中同一条。
    fun cancel(context: Context, id: String) {
        val alarm = context.getSystemService(AlarmManager::class.java) ?: return
        val pending = PendingIntent.getBroadcast(
            context,
            id.hashCode(),
            baseIntent(context, id),
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
        ) ?: return
        alarm.cancel(pending)
        pending.cancel()
    }

    /// 广播 Intent：action + data（带 id）唯一标识一条预约，extras 只是展示用。
    private fun baseIntent(context: Context, id: String): Intent =
        Intent()
            .setClassName(context.packageName, RECEIVER_CLASS)
            .setAction(ACTION_REMIND)
            .setData(Uri.parse("luma://tv-reminder/${Uri.encode(id)}"))
}