package ai.luma.android.core

import android.content.Context
import java.util.UUID

/// 主机地址、主机名与令牌的落盘位置。令牌首版放私有 SharedPreferences，
/// 与 iOS 的 Keychain 对齐留到「令牌加密」阶段补 `EncryptedSharedPreferences`。
class PairingStore(context: Context) {

    private val prefs = context.getSharedPreferences("luma.pairing", Context.MODE_PRIVATE)

    var endpoint: HostEndpoint?
        get() {
            val host = prefs.getString("endpoint.host", null) ?: return null
            return HostEndpoint(host, prefs.getInt("endpoint.port", 8790))
        }
        private set(value) {
            prefs.edit()
                .putString("endpoint.host", value?.host)
                .putInt("endpoint.port", value?.port ?: 8790)
                .apply()
        }

    var token: String?
        get() = prefs.getString("token", null)
        private set(value) {
            prefs.edit().putString("token", value).apply()
        }

    var hostID: String?
        get() = prefs.getString("host.id", null)
        private set(value) {
            prefs.edit().putString("host.id", value).apply()
        }

    var hostName: String?
        get() = prefs.getString("host.name", null)
        private set(value) {
            prefs.edit().putString("host.name", value).apply()
        }

    /// 设备 ID 只生成一次：主机用它区分「同一台设备重新配对」与「新设备」。
    fun deviceID(prefix: String): String {
        prefs.getString("device.id", null)?.let { return it }
        val created = "$prefix-${UUID.randomUUID().toString().take(8)}"
        prefs.edit().putString("device.id", created).apply()
        return created
    }

    fun save(endpoint: HostEndpoint, token: String, hostID: String, hostName: String) {
        this.endpoint = endpoint
        this.token = token
        this.hostID = hostID
        this.hostName = hostName
    }

    fun clear() {
        prefs.edit().clear().apply()
    }
}