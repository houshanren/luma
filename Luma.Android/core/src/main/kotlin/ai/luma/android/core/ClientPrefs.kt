package ai.luma.android.core

import android.content.Context

/// 本机偏好：与 iOS 的 `@AppStorage` 一一对应。
///
/// - 设备名：主机设备表里显示的名字；
/// - 功能拾起：关掉的页签不再出现（数据不删）；
/// - 播放 / 回传 / 通知开关：二级页直接读写这里；
/// - 刮削凭据：iOS 存钥匙串，Android 存私有偏好（不进云备份）。
class ClientPrefs(context: Context) {

    private val prefs = context.getSharedPreferences("luma.client", Context.MODE_PRIVATE)

    var deviceName: String
        get() = prefs.getString("device.name", "") ?: ""
        set(value) = prefs.edit().putString("device.name", value.trim()).apply()

    var featureLibrary: Boolean
        get() = prefs.getBoolean("feature.library", true)
        set(value) = prefs.edit().putBoolean("feature.library", value).apply()

    var featureTV: Boolean
        get() = prefs.getBoolean("feature.tv", true)
        set(value) = prefs.edit().putBoolean("feature.tv", value).apply()

    var featureCinema: Boolean
        get() = prefs.getBoolean("feature.cinema", true)
        set(value) = prefs.edit().putBoolean("feature.cinema", value).apply()

    var featureResource: Boolean
        get() = prefs.getBoolean("feature.resource", true)
        set(value) = prefs.edit().putBoolean("feature.resource", value).apply()

    var autoUpload: Boolean
        get() = prefs.getBoolean("upload.auto", true)
        set(value) = prefs.edit().putBoolean("upload.auto", value).apply()

    var wifiOnlyUpload: Boolean
        get() = prefs.getBoolean("upload.wifiOnly", true)
        set(value) = prefs.edit().putBoolean("upload.wifiOnly", value).apply()

    var motion: Boolean
        get() = prefs.getBoolean("motion", true)
        set(value) = prefs.edit().putBoolean("motion", value).apply()

    var pictureInPicture: Boolean
        get() = prefs.getBoolean("playback.pip", true)
        set(value) = prefs.edit().putBoolean("playback.pip", value).apply()

    var assistantOrb: Boolean
        get() = prefs.getBoolean("assistant.orb", false)
        set(value) = prefs.edit().putBoolean("assistant.orb", value).apply()

    var nightMode: Boolean
        get() = prefs.getBoolean("night", false)
        set(value) = prefs.edit().putBoolean("night", value).apply()

    var reduceTransparency: Boolean
        get() = prefs.getBoolean("appearance.reduceTransparency", false)
        set(value) = prefs.edit().putBoolean("appearance.reduceTransparency", value).apply()

    /// 播放缓冲：thrifty / balanced / smooth，与 Mac 端同一档位。
    var bufferProfile: String
        get() = prefs.getString("playback.buffer", "balanced") ?: "balanced"
        set(value) = prefs.edit().putString("playback.buffer", value).apply()

    var notifyPremiere: Boolean
        get() = prefs.getBoolean("notify.premiere", true)
        set(value) = prefs.edit().putBoolean("notify.premiere", value).apply()

    var notifyTransfer: Boolean
        get() = prefs.getBoolean("notify.transfer", true)
        set(value) = prefs.edit().putBoolean("notify.transfer", value).apply()

    var notifyShare: Boolean
        get() = prefs.getBoolean("notify.share", true)
        set(value) = prefs.edit().putBoolean("notify.share", value).apply()

    var notifyDeeplink: Boolean
        get() = prefs.getBoolean("notify.deeplink", true)
        set(value) = prefs.edit().putBoolean("notify.deeplink", value).apply()

    /// 电视优选源：空表示跟随主机配置，否则按本机选择的源并线排序。
    var preferredTVSource: String
        get() = prefs.getString("tv.preferredSource", "") ?: ""
        set(value) = prefs.edit().putString("tv.preferredSource", value.trim()).apply()

    var tmdbKey: String
        get() = prefs.getString("scrape.tmdb", "") ?: ""
        set(value) = prefs.edit().putString("scrape.tmdb", value.trim()).apply()

    var doubanCookie: String
        get() = prefs.getString("scrape.douban", "") ?: ""
        set(value) = prefs.edit().putString("scrape.douban", value.trim()).apply()

    /// 发码服务地址：没连主机时手填。
    var skillServiceAddress: String
        get() = prefs.getString("skillcode.service", "") ?: ""
        set(value) = prefs.edit().putString("skillcode.service", value.trim()).apply()
}