package ai.luma.android.core

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/// 应用内回收站里的一条：只记住系统相册条目的地址与元数据，原文件一个字节都不动。
data class TrashItem(
    val id: Long,
    val uriString: String,
    val name: String,
    val capturedAtMs: Long,
    val isVideo: Boolean,
    val durationMs: Int,
    val width: Int,
    val height: Int,
    val bucketID: Long,
    val bucketName: String,
    val deletedAtMs: Long,
)

/// 最近删除的落盘：SharedPreferences 里存一整个 JSON 数组。
/// 这里只做「从拾光图库里隐藏」，从不调用 MediaStore 删除；
/// 系统相册里的原文件始终保留，清空回收站也只是丢掉这些记录。
class TrashStore(context: Context) {

    private val prefs = context.applicationContext
        .getSharedPreferences("luma.trash", Context.MODE_PRIVATE)

    /// 移入回收站：同一个 id 只留一条记录，重复删除时刷新删除时间并排到最前。
    fun add(asset: LocalAsset) {
        val item = TrashItem(
            id = asset.id,
            uriString = asset.uri.toString(),
            name = asset.name,
            capturedAtMs = asset.capturedAtMs,
            isVideo = asset.isVideo,
            durationMs = asset.durationMs,
            width = asset.width,
            height = asset.height,
            bucketID = asset.bucketID,
            bucketName = asset.bucketName,
            deletedAtMs = System.currentTimeMillis(),
        )
        save(listOf(item) + read().filterNot { it.id == asset.id })
    }

    /// 全部记录，最近删除的在前。
    fun all(): List<TrashItem> = read().sortedByDescending { it.deletedAtMs }

    fun contains(id: Long): Boolean = read().any { it.id == id }

    /// 恢复一条：只删掉这条记录，下一次读取相册它就会重新出现在图库里。
    fun restore(id: Long) {
        save(read().filterNot { it.id == id })
    }

    /// 清空回收站：只清记录，不动系统相册里的任何文件。
    fun clear() {
        prefs.edit().remove("items").apply()
    }

    /// 清掉超过保留天数的记录（默认 30 天）；同样只删记录，不动系统文件。
    fun prune(days: Int = 30) {
        val cutoff = System.currentTimeMillis() - days * 24L * 60L * 60L * 1000L
        val items = read()
        val kept = items.filter { it.deletedAtMs >= cutoff }
        if (kept.size != items.size) save(kept)
    }

    private fun read(): List<TrashItem> {
        val raw = prefs.getString("items", null) ?: return emptyList()
        return runCatching {
            val array = JSONArray(raw)
            (0 until array.length()).mapNotNull { index ->
                val obj = array.optJSONObject(index) ?: return@mapNotNull null
                TrashItem(
                    id = obj.optLong("id"),
                    uriString = obj.optString("uri"),
                    name = obj.optString("name", "照片"),
                    capturedAtMs = obj.optLong("capturedAtMs"),
                    isVideo = obj.optBoolean("isVideo"),
                    durationMs = obj.optInt("durationMs"),
                    width = obj.optInt("width"),
                    height = obj.optInt("height"),
                    bucketID = obj.optLong("bucketID"),
                    bucketName = obj.optString("bucketName", "相机"),
                    deletedAtMs = obj.optLong("deletedAtMs"),
                )
            }
        }.getOrDefault(emptyList())
    }

    private fun save(items: List<TrashItem>) {
        val array = JSONArray()
        items.forEach { item ->
            array.put(JSONObject().apply {
                put("id", item.id)
                put("uri", item.uriString)
                put("name", item.name)
                put("capturedAtMs", item.capturedAtMs)
                put("isVideo", item.isVideo)
                put("durationMs", item.durationMs)
                put("width", item.width)
                put("height", item.height)
                put("bucketID", item.bucketID)
                put("bucketName", item.bucketName)
                put("deletedAtMs", item.deletedAtMs)
            })
        }
        prefs.edit().putString("items", array.toString()).apply()
    }
}