package ai.luma.android.core

import android.content.Context
import android.net.Uri
import ai.luma.contract.HostImportResult
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import java.net.HttpURLConnection
import java.net.URL

/// 回传账本：本机资产 id → 主机资产 id。
/// 主机按 SHA-256 幂等入库，重复回传只返回已有条目，本机据此把照片标成「已回传」。
class UploadStore(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("luma.upload", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }

    fun ledger(): Map<String, String> {
        val raw = prefs.getString("ledger", null) ?: return emptyMap()
        return runCatching {
            json.decodeFromString(MapSerializer(String.serializer(), String.serializer()), raw)
        }.getOrDefault(emptyMap())
    }

    fun mark(localID: String, hostID: String) {
        val next = ledger() + (localID to hostID)
        prefs.edit().putString("ledger", json.encodeToString(MapSerializer(String.serializer(), String.serializer()), next)).apply()
    }

    fun pendingAssets(all: List<LocalAsset>): List<LocalAsset> {
        val synced = ledger().keys
        return all.filterNot { it.id.toString() in synced }
    }

    fun clear() {
        prefs.edit().clear().apply()
    }
}

/// 原图 / 原片直传主机：octet-stream + 查询参数，与 iOS `HostClient.importFile` 同一个请求形状。
/// 大文件走流式写，不把整个视频读进内存。
object Uploader {

    suspend fun import(
        context: Context,
        endpoint: HostEndpoint,
        token: String?,
        asset: LocalAsset,
    ): HostImportResult = withContext(Dispatchers.IO) {
        val resolver = context.contentResolver
        val length = resolver.openAssetFileDescriptor(asset.uri, "r")?.use { it.length } ?: -1L
        val type = if (asset.isVideo) "video/*" else "image/*"
        val url = URL(
            "${endpoint.base}${HostRoutes.imports}" +
                "?name=${java.net.URLEncoder.encode(asset.name, "UTF-8")}" +
                "&takenAt=${asset.capturedAtMs / 1000}",
        )
        val connection = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 10_000
            readTimeout = 120_000
            requestMethod = "POST"
            doOutput = true
            setRequestProperty("Content-Type", type)
            setRequestProperty("Accept", "application/json")
            if (!token.isNullOrEmpty()) setRequestProperty("Authorization", "Bearer $token")
            if (length > 0) setFixedLengthStreamingMode(length)
        }
        try {
            val stream = resolver.openInputStream(asset.uri)
                ?: throw LumaApiException.Transport("读不到原片")
            stream.use { input ->
                connection.outputStream.use { output -> input.copyTo(output, 64 * 1024) }
            }
            val code = connection.responseCode
            val body = (if (code in 200..299) connection.inputStream else connection.errorStream)
                ?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
            if (code == 401) throw LumaApiException.Unauthorized
            if (code !in 200..299) throw LumaApiException.Http(code, body)
            HostApiJson.decode(HostImportResult.serializer(), body)
        } finally {
            connection.disconnect()
        }
    }

    fun isWiFi(context: Context): Boolean {
        val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as android.net.ConnectivityManager
        val network = manager.activeNetwork ?: return false
        val capabilities = manager.getNetworkCapabilities(network) ?: return false
        return capabilities.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI)
    }
}