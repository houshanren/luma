package ai.luma.android.mobile

import ai.luma.android.core.CatalogItem
import ai.luma.android.core.CatalogPage
import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/// 影院首页分源落盘缓存（从 TV 端移植）：
/// 冷启动先把上次的片单铺出来，再后台刷新——用户看到的不再是「正在合并…」，而是一屏能点的海报。
///
/// - 每个源只存首页第一页；详情页仍按需请求；
/// - 6 小时内直接当热缓存用，过期仍会先铺再刷新（铺旧不空屏）；
/// - 源被停用 / 删除后旧文件不会自动清，体积很小，随缓存页一起清理即可。
object CinemaHomeCache {

    private const val DIR = "cinema/home"
    private const val MAX_AGE_MS = 6 * 3_600_000L

    fun load(context: Context, sourceID: String, ignoreAge: Boolean = false): CatalogPage? = runCatching {
        val file = fileFor(context, sourceID)
        if (!file.exists()) return@runCatching null
        val root = JSONObject(file.readText())
        if (!ignoreAge && System.currentTimeMillis() - root.optLong("at", 0L) > MAX_AGE_MS) return@runCatching null
        val array = root.optJSONArray("items") ?: return@runCatching null
        val items = buildList {
            for (index in 0 until array.length()) {
                decode(array.optJSONObject(index) ?: continue)?.let { add(it) }
            }
        }
        if (items.isEmpty()) return@runCatching null
        CatalogPage(items = items, page = 1, hasMore = root.optBoolean("hasMore", false))
    }.getOrNull()

    fun save(context: Context, sourceID: String, page: CatalogPage) {
        if (sourceID.isBlank() || page.items.isEmpty()) return
        runCatching {
            val array = JSONArray()
            page.items.forEach { array.put(encode(it)) }
            val root = JSONObject()
                .put("at", System.currentTimeMillis())
                .put("hasMore", page.hasMore)
                .put("items", array)
            fileFor(context, sourceID).writeText(root.toString())
        }
    }

    fun clear(context: Context) {
        runCatching { dir(context).listFiles()?.forEach { it.delete() } }
    }

    fun sizeBytes(context: Context): Long =
        runCatching { dir(context).listFiles()?.sumOf { it.length() } ?: 0L }.getOrDefault(0L)

    private fun encode(item: CatalogItem): JSONObject = JSONObject()
        .put("id", item.id)
        .put("title", item.title)
        .put("cover", item.coverURL)
        .put("remark", item.remark)
        .put("at", item.publishedAtMs ?: 0L)
        .put("typeName", item.typeName)
        .put("typeId", item.typeId)
        .put("area", item.area)

    private fun decode(json: JSONObject): CatalogItem? {
        val id = json.optString("id")
        val title = json.optString("title")
        if (id.isBlank() || title.isBlank()) return null
        return CatalogItem(
            id = id,
            title = title,
            coverURL = json.optString("cover"),
            remark = json.optString("remark"),
            publishedAtMs = json.optLong("at", 0L).takeIf { it > 0 },
            typeName = json.optString("typeName"),
            typeId = json.optString("typeId"),
            area = json.optString("area"),
        )
    }

    private fun dir(context: Context): File =
        File(context.filesDir, DIR).apply { if (!exists()) mkdirs() }

    private fun fileFor(context: Context, sourceID: String): File =
        File(dir(context), Integer.toHexString(sourceID.hashCode()) + ".json")
}