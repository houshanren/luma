package ai.luma.android.tv.data

import ai.luma.android.core.HostCatalogSource
import ai.luma.android.core.HostCategory
import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/// 内置影院源：`assets/luma_cinema.json` 是 Mac 端导出的 `luma.sources`（scope=networkCinema），
/// 和电视源一样「装完就能看」，主机配对后再叠加主机上配好的源。
fun bundledCinemaSources(context: Context): List<HostCatalogSource> {
    val text = runCatching {
        context.assets.open("luma_cinema.json").bufferedReader().use { it.readText() }
    }.getOrNull() ?: return emptyList()

    val items = runCatching { JSONObject(text).optJSONArray("items") }.getOrNull() ?: return emptyList()
    return (0 until items.length()).mapNotNull { index ->
        val item = items.optJSONObject(index) ?: return@mapNotNull null
        val baseURL = item.optString("baseURL").trim()
        if (baseURL.isEmpty()) return@mapNotNull null
        HostCatalogSource(
            id = item.optString("id").ifBlank { baseURL },
            name = item.optString("name").ifBlank { baseURL },
            kind = item.optString("kind"),
            baseURL = baseURL,
            apiBase = item.optString("apiBase").ifBlank { null },
            userAgent = item.optString("userAgent"),
            referer = item.optString("referer"),
            cookie = item.optString("cookie").ifBlank { null },
            posterAspect = item.optDouble("posterAspect", 0.0).takeIf { it > 0 },
            isEnabled = item.optBoolean("isEnabled", true),
            searchable = item.optBoolean("searchable", true),
            categories = parseCategories(item.optJSONArray("categories")),
        )
    }
}

private fun parseCategories(array: JSONArray?): List<HostCategory> {
    if (array == null || array.length() == 0) return emptyList()
    return (0 until array.length()).mapNotNull { index ->
        val item = array.optJSONObject(index) ?: return@mapNotNull null
        val id = item.optString("id").trim()
        if (id.isEmpty()) return@mapNotNull null
        HostCategory(
            id = id,
            title = item.optString("title").trim(),
            isGroup = item.optBoolean("isGroup", false),
            children = parseCategories(item.optJSONArray("children")),
        )
    }
}