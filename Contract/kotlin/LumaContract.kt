// 由 Tools/contract/gen_kotlin.py 生成，请勿手改。
// 源文件：Sources/LumaDomain/RemoteContract/*.swift
package ai.luma.contract

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
data class HostFeatureFlags(
    @SerialName("library") val library: Boolean,
    @SerialName("cinema") val cinema: Boolean,
    @SerialName("catalog") val catalog: Boolean,
    @SerialName("television") val television: Boolean,
    @SerialName("cloud") val cloud: Boolean
)

@Serializable
data class HostInfoResponse(
    @SerialName("protocolVersion") val protocolVersion: Int,
    @SerialName("hostName") val hostName: String,
    @SerialName("platform") val platform: String,
    @SerialName("appVersion") val appVersion: String,
    @SerialName("libraryName") val libraryName: String,
    @SerialName("assetCount") val assetCount: Int,
    @SerialName("videoCount") val videoCount: Int,
    @SerialName("catalogSourceCount") val catalogSourceCount: Int,
    @SerialName("televisionPlaylistCount") val televisionPlaylistCount: Int,
    @SerialName("features") val features: HostFeatureFlags,
    @SerialName("startedAtEpoch") val startedAtEpoch: Int
)

@Serializable
enum class HostDeviceKind {
    @SerialName("mac") MAC,
    @SerialName("windows") WINDOWS,
    @SerialName("iphone") IPHONE,
    @SerialName("ipad") IPAD,
    @SerialName("androidPhone") ANDROID_PHONE,
    @SerialName("androidTV") ANDROID_T_V,
}

@Serializable
data class HostPairRequest(
    @SerialName("code") val code: String,
    @SerialName("deviceID") val deviceID: String,
    @SerialName("deviceName") val deviceName: String,
    @SerialName("deviceKind") val deviceKind: HostDeviceKind
)

@Serializable
data class HostPairResponse(
    @SerialName("token") val token: String,
    @SerialName("hostID") val hostID: String,
    @SerialName("hostName") val hostName: String,
    @SerialName("protocolVersion") val protocolVersion: Int,
    @SerialName("pairedAtEpoch") val pairedAtEpoch: Int
)

@Serializable
data class HostPairRequestStart(
    @SerialName("deviceID") val deviceID: String,
    @SerialName("deviceName") val deviceName: String,
    @SerialName("deviceKind") val deviceKind: HostDeviceKind,
    @SerialName("clientToken") val clientToken: String
)

@Serializable
data class HostPairPending(
    @SerialName("requestID") val requestID: String,
    @SerialName("verifyCode") val verifyCode: String,
    @SerialName("hostID") val hostID: String,
    @SerialName("hostName") val hostName: String,
    @SerialName("expiresAtEpoch") val expiresAtEpoch: Int
)

@Serializable
enum class HostPairState {
    @SerialName("pending") PENDING,
    @SerialName("approved") APPROVED,
    @SerialName("denied") DENIED,
    @SerialName("expired") EXPIRED,
    @SerialName("unknown") UNKNOWN,
}

@Serializable
data class HostPairStatusResponse(
    @SerialName("state") val state: HostPairState,
    @SerialName("pair") val pair: HostPairResponse? = null
)

@Serializable
data class HostDeviceInfo(
    @SerialName("id") val id: String,
    @SerialName("name") val name: String,
    @SerialName("kind") val kind: HostDeviceKind,
    @SerialName("pairedAtEpoch") val pairedAtEpoch: Int,
    @SerialName("lastSeenEpoch") val lastSeenEpoch: Int,
    @SerialName("paused") val paused: Boolean
)

@Serializable
data class HostDeviceListResponse(
    @SerialName("items") val items: List<HostDeviceInfo>
)

@Serializable
data class HostUnpairRequest(
    @SerialName("deviceID") val deviceID: String
)

@Serializable
data class HostAssetSummary(
    @SerialName("id") val id: String,
    @SerialName("name") val name: String,
    @SerialName("capturedAtEpoch") val capturedAtEpoch: Int,
    @SerialName("width") val width: Int,
    @SerialName("height") val height: Int,
    @SerialName("isVideo") val isVideo: Boolean,
    @SerialName("durationMs") val durationMs: Int,
    @SerialName("isFavorite") val isFavorite: Boolean,
    @SerialName("mediaKind") val mediaKind: String? = null,
    @SerialName("isScreenshot") val isScreenshot: Boolean? = null,
    @SerialName("isEdited") val isEdited: Boolean? = null,
    @SerialName("isHidden") val isHidden: Boolean? = null,
    @SerialName("addedAtEpoch") val addedAtEpoch: Int? = null,
    @SerialName("source") val source: String? = null,
    @SerialName("wechatSource") val wechatSource: String? = null,
    @SerialName("wechatMonth") val wechatMonth: String? = null
)

@Serializable
data class HostLibraryCounts(
    @SerialName("counts") val counts: Map<String, Int>,
    @SerialName("wechatMonths") val wechatMonths: List<HostMonthCount>
)

@Serializable
data class HostMonthCount(
    @SerialName("month") val month: String,
    @SerialName("count") val count: Int
)

@Serializable
data class HostCategoryCatalog(
    @SerialName("groups") val groups: List<HostCategoryGroup>,
    @SerialName("scenes") val scenes: List<HostCategoryItem>
)

@Serializable
data class HostCategoryGroup(
    @SerialName("id") val id: String,
    @SerialName("title") val title: String,
    @SerialName("items") val items: List<HostCategoryItem>
)

@Serializable
data class HostCategoryItem(
    @SerialName("id") val id: String,
    @SerialName("title") val title: String,
    @SerialName("icon") val icon: String,
    @SerialName("scope") val scope: String? = null,
    @SerialName("count") val count: Int? = null
)

@Serializable
data class HostAlbumCatalog(
    @SerialName("nodes") val nodes: List<HostAlbumNode>
)

@Serializable
data class HostAlbumNode(
    @SerialName("id") val id: String,
    @SerialName("name") val name: String,
    @SerialName("count") val count: Int,
    @SerialName("coverID") val coverID: String? = null,
    @SerialName("parentID") val parentID: String? = null,
    @SerialName("isFolder") val isFolder: Boolean
)

@Serializable
data class HostQueryResponse(
    @SerialName("items") val items: List<HostAssetSummary>,
    @SerialName("offset") val offset: Int,
    @SerialName("limit") val limit: Int,
    @SerialName("total") val total: Int
)

@Serializable
data class HostImportResult(
    @SerialName("assetID") val assetID: String,
    @SerialName("duplicate") val duplicate: Boolean,
    @SerialName("title") val title: String,
    @SerialName("total") val total: Int
)

@Serializable
data class HostAssetDetail(
    @SerialName("id") val id: String,
    @SerialName("name") val name: String,
    @SerialName("capturedAtEpoch") val capturedAtEpoch: Int,
    @SerialName("addedAtEpoch") val addedAtEpoch: Int,
    @SerialName("width") val width: Int,
    @SerialName("height") val height: Int,
    @SerialName("fileSize") val fileSize: Long,
    @SerialName("isVideo") val isVideo: Boolean,
    @SerialName("durationMs") val durationMs: Int,
    @SerialName("isFavorite") val isFavorite: Boolean,
    @SerialName("rating") val rating: Int,
    @SerialName("cameraMake") val cameraMake: String? = null,
    @SerialName("cameraModel") val cameraModel: String? = null,
    @SerialName("lens") val lens: String? = null,
    @SerialName("placeName") val placeName: String? = null,
    @SerialName("keywords") val keywords: List<String>
)

@Serializable
data class HostPlaybackTicket(
    @SerialName("assetID") val assetID: String,
    @SerialName("url") val url: String,
    @SerialName("contentType") val contentType: String,
    @SerialName("expiresAtEpoch") val expiresAtEpoch: Int,
    @SerialName("supportsRange") val supportsRange: Boolean,
    @SerialName("isTranscoded") val isTranscoded: Boolean
)

@Serializable
enum class SkillSourceKind {
    @SerialName("cinema") CINEMA,
    @SerialName("catalog") CATALOG,
    @SerialName("television") TELEVISION,
}

@Serializable
data class SkillSourcePreview(
    @SerialName("id") val id: String,
    @SerialName("kind") val kind: SkillSourceKind,
    @SerialName("name") val name: String,
    @SerialName("region") val region: String? = null,
    @SerialName("detail") val detail: String? = null
)

@Serializable
data class SkillCodeResolveRequest(
    @SerialName("code") val code: String,
    @SerialName("deviceID") val deviceID: String,
    @SerialName("devicePublicKey") val devicePublicKey: String
)

@Serializable
data class SkillCodeResolveResponse(
    @SerialName("codeID") val codeID: String,
    @SerialName("expiresAtEpoch") val expiresAtEpoch: Int,
    @SerialName("sealedPayload") val sealedPayload: String,
    @SerialName("sources") val sources: List<SkillSourcePreview>
)

@Serializable
data class SkillSourceConfig(
    @SerialName("id") val id: String,
    @SerialName("kind") val kind: SkillSourceKind,
    @SerialName("name") val name: String,
    @SerialName("region") val region: String? = null,
    @SerialName("isEnabled") val isEnabled: Boolean,
    @SerialName("provider") val provider: String? = null,
    @SerialName("baseURL") val baseURL: String? = null,
    @SerialName("apiBase") val apiBase: String? = null,
    @SerialName("addressPageURL") val addressPageURL: String? = null,
    @SerialName("userAgent") val userAgent: String? = null,
    @SerialName("referer") val referer: String? = null,
    @SerialName("cookie") val cookie: String? = null,
    @SerialName("artworkKey") val artworkKey: String? = null,
    @SerialName("artworkIV") val artworkIV: String? = null,
    @SerialName("allowsInsecureTLS") val allowsInsecureTLS: Boolean? = null,
    @SerialName("playlistURL") val playlistURL: String? = null,
    @SerialName("epgURL") val epgURL: String? = null,
    @SerialName("inlinePlaylist") val inlinePlaylist: String? = null
)

@Serializable
data class SkillCodeApplyRequest(
    @SerialName("codeID") val codeID: String,
    @SerialName("deviceID") val deviceID: String,
    @SerialName("sources") val sources: List<SkillSourceConfig>
)

@Serializable
data class SkillCodeRevokeRequest(
    @SerialName("codeID") val codeID: String
)

@Serializable
data class SkillCodeHistoryItem(
    @SerialName("codeID") val codeID: String,
    @SerialName("code") val code: String,
    @SerialName("usedAtEpoch") val usedAtEpoch: Int,
    @SerialName("sourceCount") val sourceCount: Int
)

@Serializable
data class SkillCodeHistoryResponse(
    @SerialName("items") val items: List<SkillCodeHistoryItem>
)

@Serializable
data class SkillCodeApplyResponse(
    @SerialName("addedCinema") val addedCinema: Int,
    @SerialName("addedCatalog") val addedCatalog: Int,
    @SerialName("addedTelevision") val addedTelevision: Int,
    @SerialName("skipped") val skipped: Int
)

@Serializable
enum class SkillCodeFailureCode {
    @SerialName("invalidFormat") INVALID_FORMAT,
    @SerialName("expired") EXPIRED,
    @SerialName("alreadyUsed") ALREADY_USED,
    @SerialName("deviceMismatch") DEVICE_MISMATCH,
    @SerialName("rateLimited") RATE_LIMITED,
    @SerialName("signatureInvalid") SIGNATURE_INVALID,
    @SerialName("network") NETWORK,
}

@Serializable
data class SkillCodeFailure(
    @SerialName("code") val code: SkillCodeFailureCode,
    @SerialName("message") val message: String
)
