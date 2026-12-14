// 由 Tools/contract/gen_csharp.py 生成，请勿手改。
// 源文件：Sources/LumaDomain/RemoteContract/*.swift
#nullable enable

using System.Collections.Generic;
using System.Text.Json.Serialization;

namespace Luma.Contract;

[JsonConverter(typeof(JsonStringEnumConverter<CatalogBrowseSort>))]
public enum CatalogBrowseSort
{
    [JsonStringEnumMemberName("latest")]
    Latest,
    [JsonStringEnumMemberName("relevance")]
    Relevance,
    [JsonStringEnumMemberName("coverage")]
    Coverage,
}

public sealed record CatalogFilterQuery
{
    [JsonPropertyName("region")]
    public required string Region { get; init; }
    [JsonPropertyName("genre")]
    public required string Genre { get; init; }
    [JsonPropertyName("year")]
    public required string Year { get; init; }
    [JsonPropertyName("badge")]
    public required string Badge { get; init; }
    [JsonPropertyName("sourceIDs")]
    public required List<string> SourceIDs { get; init; }
    [JsonPropertyName("sort")]
    public CatalogBrowseSort Sort { get; init; }
    [JsonPropertyName("limit")]
    public int Limit { get; init; }
}

public sealed record CatalogFilterHit
{
    [JsonPropertyName("term")]
    public required string Term { get; init; }
    [JsonPropertyName("sourceID")]
    public required string SourceID { get; init; }
    [JsonPropertyName("sourceName")]
    public required string SourceName { get; init; }
    [JsonPropertyName("categoryTitle")]
    public required string CategoryTitle { get; init; }
    [JsonPropertyName("kind")]
    public required string Kind { get; init; }
    [JsonPropertyName("score")]
    public int Score { get; init; }
}

public sealed record CatalogBrowseItem
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("sourceID")]
    public required string SourceID { get; init; }
    [JsonPropertyName("sourceName")]
    public required string SourceName { get; init; }
    [JsonPropertyName("itemID")]
    public required string ItemID { get; init; }
    [JsonPropertyName("title")]
    public required string Title { get; init; }
    [JsonPropertyName("coverURL")]
    public required string CoverURL { get; init; }
    [JsonPropertyName("remark")]
    public required string Remark { get; init; }
    [JsonPropertyName("categoryID")]
    public required string CategoryID { get; init; }
    [JsonPropertyName("updatedAtEpoch")]
    public int UpdatedAtEpoch { get; init; }
    [JsonPropertyName("coverage")]
    public int Coverage { get; init; }
    [JsonPropertyName("score")]
    public int Score { get; init; }
}

public sealed record CatalogBrowseResult
{
    [JsonPropertyName("query")]
    public required CatalogFilterQuery Query { get; init; }
    [JsonPropertyName("items")]
    public required List<CatalogBrowseItem> Items { get; init; }
    [JsonPropertyName("hits")]
    public required List<CatalogFilterHit> Hits { get; init; }
    [JsonPropertyName("rawCount")]
    public int RawCount { get; init; }
    [JsonPropertyName("sourceCount")]
    public int SourceCount { get; init; }
    [JsonPropertyName("generatedAtEpoch")]
    public int GeneratedAtEpoch { get; init; }
}

public sealed record CatalogChannel
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("title")]
    public required string Title { get; init; }
    [JsonPropertyName("kind")]
    public required string Kind { get; init; }
    [JsonPropertyName("pinned")]
    public bool Pinned { get; init; }
    [JsonPropertyName("symbol")]
    public required string Symbol { get; init; }
    [JsonPropertyName("sourceCount")]
    public int SourceCount { get; init; }
    [JsonPropertyName("keywords")]
    public required List<string> Keywords { get; init; }
}

public sealed record CatalogRankBoard
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("title")]
    public required string Title { get; init; }
    [JsonPropertyName("subtitle")]
    public required string Subtitle { get; init; }
    [JsonPropertyName("channelID")]
    public required string ChannelID { get; init; }
    [JsonPropertyName("items")]
    public required List<CatalogBrowseItem> Items { get; init; }
    [JsonPropertyName("generatedAtEpoch")]
    public int GeneratedAtEpoch { get; init; }
}

public sealed record CatalogTaxonomyTerm
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("title")]
    public required string Title { get; init; }
    [JsonPropertyName("keywords")]
    public required List<string> Keywords { get; init; }
}

public sealed record CatalogTaxonomyAlias
{
    [JsonPropertyName("from")]
    public required string From { get; init; }
    [JsonPropertyName("to")]
    public required string To { get; init; }
}

public sealed record CatalogTaxonomy
{
    [JsonPropertyName("regions")]
    public required List<CatalogTaxonomyTerm> Regions { get; init; }
    [JsonPropertyName("genres")]
    public required List<CatalogTaxonomyTerm> Genres { get; init; }
    [JsonPropertyName("badges")]
    public required List<CatalogTaxonomyTerm> Badges { get; init; }
    [JsonPropertyName("aliases")]
    public required List<CatalogTaxonomyAlias> Aliases { get; init; }
    [JsonPropertyName("generatedAtEpoch")]
    public int GeneratedAtEpoch { get; init; }
}

[JsonConverter(typeof(JsonStringEnumConverter<FeedClipReason>))]
public enum FeedClipReason
{
    [JsonStringEnumMemberName("fullEpisode")]
    FullEpisode,
    [JsonStringEnumMemberName("introSkip")]
    IntroSkip,
    [JsonStringEnumMemberName("trailer")]
    Trailer,
    [JsonStringEnumMemberName("highlight")]
    Highlight,
}

public sealed record FeedClip
{
    [JsonPropertyName("startSeconds")]
    public double StartSeconds { get; init; }
    [JsonPropertyName("durationSeconds")]
    public double DurationSeconds { get; init; }
    [JsonPropertyName("reason")]
    public FeedClipReason Reason { get; init; }
}

public sealed record FeedItem
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("sourceID")]
    public required string SourceID { get; init; }
    [JsonPropertyName("sourceName")]
    public required string SourceName { get; init; }
    [JsonPropertyName("itemID")]
    public required string ItemID { get; init; }
    [JsonPropertyName("title")]
    public required string Title { get; init; }
    [JsonPropertyName("coverURL")]
    public required string CoverURL { get; init; }
    [JsonPropertyName("episodeIndex")]
    public int EpisodeIndex { get; init; }
    [JsonPropertyName("episodeTitle")]
    public required string EpisodeTitle { get; init; }
    [JsonPropertyName("totalEpisodes")]
    public int TotalEpisodes { get; init; }
    [JsonPropertyName("remark")]
    public required string Remark { get; init; }
    [JsonPropertyName("clip")]
    public required FeedClip Clip { get; init; }
    [JsonPropertyName("isShort")]
    public bool IsShort { get; init; }
    [JsonPropertyName("coverage")]
    public int Coverage { get; init; }
    [JsonPropertyName("score")]
    public int Score { get; init; }
    [JsonPropertyName("updatedAtEpoch")]
    public int UpdatedAtEpoch { get; init; }
}

[JsonConverter(typeof(JsonStringEnumConverter<FeedSignalKind>))]
public enum FeedSignalKind
{
    [JsonStringEnumMemberName("impression")]
    Impression,
    [JsonStringEnumMemberName("start")]
    Start,
    [JsonStringEnumMemberName("finish")]
    Finish,
    [JsonStringEnumMemberName("like")]
    Like,
    [JsonStringEnumMemberName("favorite")]
    Favorite,
    [JsonStringEnumMemberName("skip")]
    Skip,
    [JsonStringEnumMemberName("notInterested")]
    NotInterested,
    [JsonStringEnumMemberName("openDetail")]
    OpenDetail,
}

public sealed record FeedSignal
{
    [JsonPropertyName("itemID")]
    public required string ItemID { get; init; }
    [JsonPropertyName("sourceID")]
    public required string SourceID { get; init; }
    [JsonPropertyName("kind")]
    public FeedSignalKind Kind { get; init; }
    [JsonPropertyName("watchedSeconds")]
    public double WatchedSeconds { get; init; }
    [JsonPropertyName("clipDuration")]
    public double? ClipDuration { get; init; }
    [JsonPropertyName("atEpoch")]
    public int AtEpoch { get; init; }
}

public sealed record FeedRequest
{
    [JsonPropertyName("cursor")]
    public required string Cursor { get; init; }
    [JsonPropertyName("limit")]
    public int Limit { get; init; }
    [JsonPropertyName("shortOnly")]
    public bool ShortOnly { get; init; }
    [JsonPropertyName("mixLongDramas")]
    public bool MixLongDramas { get; init; }
    [JsonPropertyName("sourceIDs")]
    public required List<string> SourceIDs { get; init; }
}

public sealed record FeedPage
{
    [JsonPropertyName("items")]
    public required List<FeedItem> Items { get; init; }
    [JsonPropertyName("cursor")]
    public required string Cursor { get; init; }
    [JsonPropertyName("hasMore")]
    public bool HasMore { get; init; }
    [JsonPropertyName("sourceCount")]
    public int SourceCount { get; init; }
    [JsonPropertyName("generatedAtEpoch")]
    public int GeneratedAtEpoch { get; init; }
}

public sealed record HostFeatureFlags
{
    [JsonPropertyName("library")]
    public bool Library { get; init; }
    [JsonPropertyName("cinema")]
    public bool Cinema { get; init; }
    [JsonPropertyName("catalog")]
    public bool Catalog { get; init; }
    [JsonPropertyName("television")]
    public bool Television { get; init; }
    [JsonPropertyName("cloud")]
    public bool Cloud { get; init; }
}

public sealed record HostInfoResponse
{
    [JsonPropertyName("protocolVersion")]
    public int ProtocolVersion { get; init; }
    [JsonPropertyName("hostName")]
    public required string HostName { get; init; }
    [JsonPropertyName("platform")]
    public required string Platform { get; init; }
    [JsonPropertyName("appVersion")]
    public required string AppVersion { get; init; }
    [JsonPropertyName("libraryName")]
    public required string LibraryName { get; init; }
    [JsonPropertyName("assetCount")]
    public int AssetCount { get; init; }
    [JsonPropertyName("videoCount")]
    public int VideoCount { get; init; }
    [JsonPropertyName("catalogSourceCount")]
    public int CatalogSourceCount { get; init; }
    [JsonPropertyName("televisionPlaylistCount")]
    public int TelevisionPlaylistCount { get; init; }
    [JsonPropertyName("features")]
    public required HostFeatureFlags Features { get; init; }
    [JsonPropertyName("startedAtEpoch")]
    public int StartedAtEpoch { get; init; }
}

[JsonConverter(typeof(JsonStringEnumConverter<HostDeviceKind>))]
public enum HostDeviceKind
{
    [JsonStringEnumMemberName("mac")]
    Mac,
    [JsonStringEnumMemberName("windows")]
    Windows,
    [JsonStringEnumMemberName("iphone")]
    Iphone,
    [JsonStringEnumMemberName("ipad")]
    Ipad,
    [JsonStringEnumMemberName("androidPhone")]
    AndroidPhone,
    [JsonStringEnumMemberName("androidTV")]
    AndroidTV,
}

public sealed record HostPairRequest
{
    [JsonPropertyName("code")]
    public required string Code { get; init; }
    [JsonPropertyName("deviceID")]
    public required string DeviceID { get; init; }
    [JsonPropertyName("deviceName")]
    public required string DeviceName { get; init; }
    [JsonPropertyName("deviceKind")]
    public HostDeviceKind DeviceKind { get; init; }
}

public sealed record HostPairResponse
{
    [JsonPropertyName("token")]
    public required string Token { get; init; }
    [JsonPropertyName("hostID")]
    public required string HostID { get; init; }
    [JsonPropertyName("hostName")]
    public required string HostName { get; init; }
    [JsonPropertyName("protocolVersion")]
    public int ProtocolVersion { get; init; }
    [JsonPropertyName("pairedAtEpoch")]
    public int PairedAtEpoch { get; init; }
}

public sealed record HostPairRequestStart
{
    [JsonPropertyName("deviceID")]
    public required string DeviceID { get; init; }
    [JsonPropertyName("deviceName")]
    public required string DeviceName { get; init; }
    [JsonPropertyName("deviceKind")]
    public HostDeviceKind DeviceKind { get; init; }
    [JsonPropertyName("clientToken")]
    public required string ClientToken { get; init; }
}

public sealed record HostPairPending
{
    [JsonPropertyName("requestID")]
    public required string RequestID { get; init; }
    [JsonPropertyName("verifyCode")]
    public required string VerifyCode { get; init; }
    [JsonPropertyName("hostID")]
    public required string HostID { get; init; }
    [JsonPropertyName("hostName")]
    public required string HostName { get; init; }
    [JsonPropertyName("expiresAtEpoch")]
    public int ExpiresAtEpoch { get; init; }
}

[JsonConverter(typeof(JsonStringEnumConverter<HostPairState>))]
public enum HostPairState
{
    [JsonStringEnumMemberName("pending")]
    Pending,
    [JsonStringEnumMemberName("approved")]
    Approved,
    [JsonStringEnumMemberName("denied")]
    Denied,
    [JsonStringEnumMemberName("expired")]
    Expired,
    [JsonStringEnumMemberName("unknown")]
    Unknown,
}

public sealed record HostPairStatusResponse
{
    [JsonPropertyName("state")]
    public HostPairState State { get; init; }
    [JsonPropertyName("pair")]
    public HostPairResponse? Pair { get; init; }
}

public sealed record HostDeviceInfo
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("name")]
    public required string Name { get; init; }
    [JsonPropertyName("kind")]
    public HostDeviceKind Kind { get; init; }
    [JsonPropertyName("pairedAtEpoch")]
    public int PairedAtEpoch { get; init; }
    [JsonPropertyName("lastSeenEpoch")]
    public int LastSeenEpoch { get; init; }
    [JsonPropertyName("paused")]
    public bool Paused { get; init; }
}

public sealed record HostDeviceListResponse
{
    [JsonPropertyName("items")]
    public required List<HostDeviceInfo> Items { get; init; }
}

public sealed record HostUnpairRequest
{
    [JsonPropertyName("deviceID")]
    public required string DeviceID { get; init; }
}

public sealed record HostAssetSummary
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("name")]
    public required string Name { get; init; }
    [JsonPropertyName("capturedAtEpoch")]
    public int CapturedAtEpoch { get; init; }
    [JsonPropertyName("width")]
    public int Width { get; init; }
    [JsonPropertyName("height")]
    public int Height { get; init; }
    [JsonPropertyName("isVideo")]
    public bool IsVideo { get; init; }
    [JsonPropertyName("durationMs")]
    public int DurationMs { get; init; }
    [JsonPropertyName("isFavorite")]
    public bool IsFavorite { get; init; }
    [JsonPropertyName("mediaKind")]
    public string? MediaKind { get; init; }
    [JsonPropertyName("isScreenshot")]
    public bool? IsScreenshot { get; init; }
    [JsonPropertyName("isEdited")]
    public bool? IsEdited { get; init; }
    [JsonPropertyName("isHidden")]
    public bool? IsHidden { get; init; }
    [JsonPropertyName("addedAtEpoch")]
    public int? AddedAtEpoch { get; init; }
    [JsonPropertyName("source")]
    public string? Source { get; init; }
    [JsonPropertyName("wechatSource")]
    public string? WechatSource { get; init; }
    [JsonPropertyName("wechatMonth")]
    public string? WechatMonth { get; init; }
}

public sealed record HostLibraryCounts
{
    [JsonPropertyName("counts")]
    public required Dictionary<string, int> Counts { get; init; }
    [JsonPropertyName("wechatMonths")]
    public required List<HostMonthCount> WechatMonths { get; init; }
}

public sealed record HostMonthCount
{
    [JsonPropertyName("month")]
    public required string Month { get; init; }
    [JsonPropertyName("count")]
    public int Count { get; init; }
}

public sealed record HostCategoryCatalog
{
    [JsonPropertyName("groups")]
    public required List<HostCategoryGroup> Groups { get; init; }
    [JsonPropertyName("scenes")]
    public required List<HostCategoryItem> Scenes { get; init; }
}

public sealed record HostCategoryGroup
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("title")]
    public required string Title { get; init; }
    [JsonPropertyName("items")]
    public required List<HostCategoryItem> Items { get; init; }
}

public sealed record HostCategoryItem
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("title")]
    public required string Title { get; init; }
    [JsonPropertyName("icon")]
    public required string Icon { get; init; }
    [JsonPropertyName("scope")]
    public string? Scope { get; init; }
    [JsonPropertyName("count")]
    public int? Count { get; init; }
}

public sealed record HostAlbumCatalog
{
    [JsonPropertyName("nodes")]
    public required List<HostAlbumNode> Nodes { get; init; }
}

public sealed record HostAlbumNode
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("name")]
    public required string Name { get; init; }
    [JsonPropertyName("count")]
    public int Count { get; init; }
    [JsonPropertyName("coverID")]
    public string? CoverID { get; init; }
    [JsonPropertyName("parentID")]
    public string? ParentID { get; init; }
    [JsonPropertyName("isFolder")]
    public bool IsFolder { get; init; }
}

public sealed record HostQueryResponse
{
    [JsonPropertyName("items")]
    public required List<HostAssetSummary> Items { get; init; }
    [JsonPropertyName("offset")]
    public int Offset { get; init; }
    [JsonPropertyName("limit")]
    public int Limit { get; init; }
    [JsonPropertyName("total")]
    public int Total { get; init; }
}

public sealed record HostImportResult
{
    [JsonPropertyName("assetID")]
    public required string AssetID { get; init; }
    [JsonPropertyName("duplicate")]
    public bool Duplicate { get; init; }
    [JsonPropertyName("title")]
    public required string Title { get; init; }
    [JsonPropertyName("total")]
    public int Total { get; init; }
}

public sealed record HostAssetDetail
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("name")]
    public required string Name { get; init; }
    [JsonPropertyName("capturedAtEpoch")]
    public int CapturedAtEpoch { get; init; }
    [JsonPropertyName("addedAtEpoch")]
    public int AddedAtEpoch { get; init; }
    [JsonPropertyName("width")]
    public int Width { get; init; }
    [JsonPropertyName("height")]
    public int Height { get; init; }
    [JsonPropertyName("fileSize")]
    public long FileSize { get; init; }
    [JsonPropertyName("isVideo")]
    public bool IsVideo { get; init; }
    [JsonPropertyName("durationMs")]
    public int DurationMs { get; init; }
    [JsonPropertyName("isFavorite")]
    public bool IsFavorite { get; init; }
    [JsonPropertyName("rating")]
    public int Rating { get; init; }
    [JsonPropertyName("cameraMake")]
    public string? CameraMake { get; init; }
    [JsonPropertyName("cameraModel")]
    public string? CameraModel { get; init; }
    [JsonPropertyName("lens")]
    public string? Lens { get; init; }
    [JsonPropertyName("placeName")]
    public string? PlaceName { get; init; }
    [JsonPropertyName("keywords")]
    public required List<string> Keywords { get; init; }
}

public sealed record HostPlaybackTicket
{
    [JsonPropertyName("assetID")]
    public required string AssetID { get; init; }
    [JsonPropertyName("url")]
    public required string Url { get; init; }
    [JsonPropertyName("contentType")]
    public required string ContentType { get; init; }
    [JsonPropertyName("expiresAtEpoch")]
    public int ExpiresAtEpoch { get; init; }
    [JsonPropertyName("supportsRange")]
    public bool SupportsRange { get; init; }
    [JsonPropertyName("isTranscoded")]
    public bool IsTranscoded { get; init; }
}

[JsonConverter(typeof(JsonStringEnumConverter<SkillSourceKind>))]
public enum SkillSourceKind
{
    [JsonStringEnumMemberName("cinema")]
    Cinema,
    [JsonStringEnumMemberName("catalog")]
    Catalog,
    [JsonStringEnumMemberName("television")]
    Television,
}

public sealed record SkillSourcePreview
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("kind")]
    public SkillSourceKind Kind { get; init; }
    [JsonPropertyName("name")]
    public required string Name { get; init; }
    [JsonPropertyName("region")]
    public string? Region { get; init; }
    [JsonPropertyName("detail")]
    public string? Detail { get; init; }
}

public sealed record SkillCodeResolveRequest
{
    [JsonPropertyName("code")]
    public required string Code { get; init; }
    [JsonPropertyName("deviceID")]
    public required string DeviceID { get; init; }
    [JsonPropertyName("devicePublicKey")]
    public required string DevicePublicKey { get; init; }
}

public sealed record SkillCodeResolveResponse
{
    [JsonPropertyName("codeID")]
    public required string CodeID { get; init; }
    [JsonPropertyName("expiresAtEpoch")]
    public int ExpiresAtEpoch { get; init; }
    [JsonPropertyName("sealedPayload")]
    public required string SealedPayload { get; init; }
    [JsonPropertyName("sources")]
    public required List<SkillSourcePreview> Sources { get; init; }
}

public sealed record SkillSourceConfig
{
    [JsonPropertyName("id")]
    public required string Id { get; init; }
    [JsonPropertyName("kind")]
    public SkillSourceKind Kind { get; init; }
    [JsonPropertyName("name")]
    public required string Name { get; init; }
    [JsonPropertyName("region")]
    public string? Region { get; init; }
    [JsonPropertyName("isEnabled")]
    public bool IsEnabled { get; init; }
    [JsonPropertyName("provider")]
    public string? Provider { get; init; }
    [JsonPropertyName("baseURL")]
    public string? BaseURL { get; init; }
    [JsonPropertyName("apiBase")]
    public string? ApiBase { get; init; }
    [JsonPropertyName("addressPageURL")]
    public string? AddressPageURL { get; init; }
    [JsonPropertyName("userAgent")]
    public string? UserAgent { get; init; }
    [JsonPropertyName("referer")]
    public string? Referer { get; init; }
    [JsonPropertyName("cookie")]
    public string? Cookie { get; init; }
    [JsonPropertyName("artworkKey")]
    public string? ArtworkKey { get; init; }
    [JsonPropertyName("artworkIV")]
    public string? ArtworkIV { get; init; }
    [JsonPropertyName("allowsInsecureTLS")]
    public bool? AllowsInsecureTLS { get; init; }
    [JsonPropertyName("playlistURL")]
    public string? PlaylistURL { get; init; }
    [JsonPropertyName("epgURL")]
    public string? EpgURL { get; init; }
    [JsonPropertyName("inlinePlaylist")]
    public string? InlinePlaylist { get; init; }
}

public sealed record SkillCodeApplyRequest
{
    [JsonPropertyName("codeID")]
    public required string CodeID { get; init; }
    [JsonPropertyName("deviceID")]
    public required string DeviceID { get; init; }
    [JsonPropertyName("sources")]
    public required List<SkillSourceConfig> Sources { get; init; }
}

public sealed record SkillCodeRevokeRequest
{
    [JsonPropertyName("codeID")]
    public required string CodeID { get; init; }
}

public sealed record SkillCodeHistoryItem
{
    [JsonPropertyName("codeID")]
    public required string CodeID { get; init; }
    [JsonPropertyName("code")]
    public required string Code { get; init; }
    [JsonPropertyName("usedAtEpoch")]
    public int UsedAtEpoch { get; init; }
    [JsonPropertyName("sourceCount")]
    public int SourceCount { get; init; }
}

public sealed record SkillCodeHistoryResponse
{
    [JsonPropertyName("items")]
    public required List<SkillCodeHistoryItem> Items { get; init; }
}

public sealed record SkillCodeApplyResponse
{
    [JsonPropertyName("addedCinema")]
    public int AddedCinema { get; init; }
    [JsonPropertyName("addedCatalog")]
    public int AddedCatalog { get; init; }
    [JsonPropertyName("addedTelevision")]
    public int AddedTelevision { get; init; }
    [JsonPropertyName("skipped")]
    public int Skipped { get; init; }
}

[JsonConverter(typeof(JsonStringEnumConverter<SkillCodeFailureCode>))]
public enum SkillCodeFailureCode
{
    [JsonStringEnumMemberName("invalidFormat")]
    InvalidFormat,
    [JsonStringEnumMemberName("expired")]
    Expired,
    [JsonStringEnumMemberName("alreadyUsed")]
    AlreadyUsed,
    [JsonStringEnumMemberName("deviceMismatch")]
    DeviceMismatch,
    [JsonStringEnumMemberName("rateLimited")]
    RateLimited,
    [JsonStringEnumMemberName("signatureInvalid")]
    SignatureInvalid,
    [JsonStringEnumMemberName("network")]
    Network,
}

public sealed record SkillCodeFailure
{
    [JsonPropertyName("code")]
    public SkillCodeFailureCode Code { get; init; }
    [JsonPropertyName("message")]
    public required string Message { get; init; }
}
