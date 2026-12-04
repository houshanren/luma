package ai.luma.android.core

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/// 本机自己配置的源：主机不在线、或用户想在手机上先试一条源时用。
/// 与 iOS `MobileSourceStore` 同一职责（那份用 JSON 文件，这里用私有偏好存同一份结构）。
@Serializable
data class LocalSourcesPayload(
    val television: List<HostTVPlaylist> = emptyList(),
    val cinema: List<HostCatalogSource> = emptyList(),
    val catalog: List<HostCatalogSource> = emptyList(),
)

class LocalSourceStore(context: Context) {

    private val prefs = context.getSharedPreferences("luma.sources", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; prettyPrint = false }

    var payload: LocalSourcesPayload
        get() = prefs.getString("payload", null)?.let {
            runCatching { json.decodeFromString(LocalSourcesPayload.serializer(), it) }.getOrNull()
        } ?: LocalSourcesPayload()
        private set(value) {
            prefs.edit().putString("payload", json.encodeToString(LocalSourcesPayload.serializer(), value)).apply()
        }

    /// 新增一条 M3U 直播源：地址或内嵌文本至少有一个。
    fun addTelevision(name: String, url: String): String? {
        val address = url.trim()
        if (address.isEmpty()) return "播放列表地址不能为空"
        val current = payload.television
        if (current.any { it.urlString == address }) return "这个地址已经添加过"
        val playlist = HostTVPlaylist(
            id = "local-tv-${System.currentTimeMillis()}",
            name = name.trim().ifBlank { "本地播放列表" },
            urlString = address,
            region = "mainland",
            isEnabled = true,
            inlinePlaylist = if (address.startsWith("#EXTM3U", true)) address else null,
            epgURLString = null,
        )
        payload = payload.copy(television = current + playlist)
        return null
    }

    /// 新增一条苹果 CMS 站点：地址可以是接口地址，也可以是站点根地址。
    fun addCatalog(kind: String, name: String, url: String): String? {
        val address = url.trim()
        if (address.isEmpty()) return "站点地址不能为空"
        val base = address.substringBefore("/api.php", address).trimEnd('/')
        if (!base.startsWith("http")) return "地址要以 http:// 或 https:// 开头"
        val list = if (kind == "cinema") payload.cinema else payload.catalog
        if (list.any { it.baseURL == base }) return "这个站点已经添加过"
        val source = HostCatalogSource(
            id = "local-${kind}-${System.currentTimeMillis()}",
            name = name.trim().ifBlank { runCatching { java.net.URI(base).host }.getOrDefault(base) },
            kind = "maccms",
            baseURL = base,
            apiBase = address.takeIf { it.contains("api.php") },
            userAgent = WebSupport.userAgent,
            referer = "$base/",
            isEnabled = true,
        )
        payload = if (kind == "cinema") {
            payload.copy(cinema = payload.cinema + source)
        } else {
            payload.copy(catalog = payload.catalog + source)
        }
        return null
    }

    fun removeTelevision(id: String) {
        payload = payload.copy(television = payload.television.filterNot { it.id == id })
    }

    fun removeCatalog(id: String) {
        payload = payload.copy(
            cinema = payload.cinema.filterNot { it.id == id },
            catalog = payload.catalog.filterNot { it.id == id },
        )
    }

    /// 技能码装进来的站点：与手工新增共用同一份清单，只是字段更全。
    internal fun addSkillCatalog(kind: String, source: HostCatalogSource) {
        payload = if (kind == "cinema") {
            payload.copy(cinema = payload.cinema + source)
        } else {
            payload.copy(catalog = payload.catalog + source)
        }
    }

    /// 技能码装进来的直播源：地址或内嵌文本二选一。
    internal fun addSkillTelevision(playlist: HostTVPlaylist) {
        payload = payload.copy(television = payload.television + playlist)
    }

    fun setEnabledTelevision(id: String, enabled: Boolean) {
        payload = payload.copy(
            television = payload.television.map { if (it.id == id) it.copy(isEnabled = enabled) else it },
        )
    }

    fun setEnabledCatalog(id: String, enabled: Boolean) {
        payload = payload.copy(
            cinema = payload.cinema.map { if (it.id == id) it.copy(isEnabled = enabled) else it },
            catalog = payload.catalog.map { if (it.id == id) it.copy(isEnabled = enabled) else it },
        )
    }
}