package ai.luma.android.core

import android.content.Context

/// 桌面小组件的内容快照：只存几行字，供 Glance 读取。
/// 不放大图与列表，避免小组件刷新时拉网络。
data class WidgetSnapshot(
    val hostName: String?,
    val libraryCount: Int,
    val lastTitle: String?,
    val lastSubtitle: String?,
    val lastProgress: Int,
    val lastKind: String?,
    val updatedAt: Long,
)

class WidgetSnapshotStore(context: Context) {

    private val prefs = context.applicationContext
        .getSharedPreferences("luma.widget", Context.MODE_PRIVATE)

    fun read(): WidgetSnapshot = WidgetSnapshot(
        hostName = prefs.getString("hostName", null)?.takeIf { it.isNotBlank() },
        libraryCount = prefs.getInt("libraryCount", 0),
        lastTitle = prefs.getString("lastTitle", null)?.takeIf { it.isNotBlank() },
        lastSubtitle = prefs.getString("lastSubtitle", null)?.takeIf { it.isNotBlank() },
        lastProgress = prefs.getInt("lastProgress", 0),
        lastKind = prefs.getString("lastKind", null)?.takeIf { it.isNotBlank() },
        updatedAt = prefs.getLong("updatedAt", 0L),
    )

    fun updateLibrary(hostName: String?, count: Int): WidgetSnapshot {
        val next = read().copy(
            hostName = hostName?.takeIf { it.isNotBlank() },
            libraryCount = count.coerceAtLeast(0),
            updatedAt = System.currentTimeMillis(),
        )
        write(next)
        return next
    }

    fun updateTrail(title: String, subtitle: String?, progress: Int, kind: String?): WidgetSnapshot {
        val next = read().copy(
            lastTitle = title.takeIf { it.isNotBlank() },
            lastSubtitle = subtitle?.takeIf { it.isNotBlank() },
            lastProgress = progress.coerceIn(0, 100),
            lastKind = kind,
            updatedAt = System.currentTimeMillis(),
        )
        write(next)
        return next
    }

    private fun write(snapshot: WidgetSnapshot) {
        prefs.edit()
            .putString("hostName", snapshot.hostName)
            .putInt("libraryCount", snapshot.libraryCount)
            .putString("lastTitle", snapshot.lastTitle)
            .putString("lastSubtitle", snapshot.lastSubtitle)
            .putInt("lastProgress", snapshot.lastProgress)
            .putString("lastKind", snapshot.lastKind)
            .putLong("updatedAt", snapshot.updatedAt)
            .apply()
    }
}