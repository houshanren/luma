package ai.luma.android.tv.data

import ai.luma.android.core.HostTVPlaylist
import android.content.Context
import org.json.JSONObject

/// 内置的电视源：`assets/luma_tv.json` 是 Mac 端导出的 `luma.sources`（scope=television）。
/// 第一个测试版本先用它跑通「进来就能看」，主机配对后自动改用主机上的源。
/// 这里用 org.json 手解，避免为了一个只读文件给 tv 模块再加一个序列化插件。
fun bundledTvPlaylists(context: Context): List<HostTVPlaylist> {
    val text = runCatching {
        context.assets.open("luma_tv.json").bufferedReader().use { it.readText() }
    }.getOrNull() ?: return emptyList()

    val items = runCatching { JSONObject(text).optJSONArray("items") }.getOrNull() ?: return emptyList()
    val all = (0 until items.length()).mapNotNull { index ->
        val item = items.optJSONObject(index) ?: return@mapNotNull null
        HostTVPlaylist(
            id = item.optString("id"),
            name = item.optString("name"),
            urlString = item.optString("urlString"),
            region = item.optString("region", "mainland"),
            isEnabled = item.optBoolean("isEnabled", item.optBoolean("isPreferred", false)),
            epgURLString = item.optString("epgURLString").ifBlank { null },
            inlinePlaylist = item.optString("inlinePlaylist").ifBlank { null },
            isPreferred = item.optBoolean("isPreferred", false),
        )
    }
    return preferredFirst(all.filter { it.isEnabled })
}

/// 全新安装（或刚配对主机）时的默认源策略：清单里只要有标了「优选」的源，就只启用它。
///
/// 内置 / 主机里另外几份公开订阅（自动更新榜、地方台补充、iptv-org）会把同名台再灌一遍，
/// 三份并起来一千两百多台，混着大量同名错台，反而把好台淹掉。
/// 没有优选标记的源（用户自己加的地址、技能码装进来的）不算在内，照常合并。
internal fun preferredFirst(playlists: List<HostTVPlaylist>): List<HostTVPlaylist> {
    val preferred = playlists.filter { it.isPreferred == true }
    return if (preferred.isEmpty()) playlists else preferred
}

/// 备份源：内置清单里被标成 `isEnabled=false` 的那几条（其它公开订阅）。
///
/// 它们里面的同名台常常是错台（点进去是地方台 / 购物广告），所以平时一条都不拉：
/// 只有优选源一条频道都没解析出来时，`TvLive` 才会拿它们兜底。
fun bundledTvBackupPlaylists(context: Context): List<HostTVPlaylist> {
    val text = runCatching {
        context.assets.open("luma_tv.json").bufferedReader().use { it.readText() }
    }.getOrNull() ?: return emptyList()

    val items = runCatching { JSONObject(text).optJSONArray("items") }.getOrNull() ?: return emptyList()
    return (0 until items.length()).mapNotNull { index ->
        val item = items.optJSONObject(index) ?: return@mapNotNull null
        if (item.optBoolean("isEnabled", false)) return@mapNotNull null
        HostTVPlaylist(
            id = item.optString("id"),
            name = item.optString("name"),
            urlString = item.optString("urlString"),
            region = item.optString("region", "mainland"),
            isEnabled = true,
            epgURLString = item.optString("epgURLString").ifBlank { null },
            inlinePlaylist = item.optString("inlinePlaylist").ifBlank { null },
            isPreferred = false,
        )
    }
}