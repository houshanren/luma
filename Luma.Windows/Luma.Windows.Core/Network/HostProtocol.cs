namespace Luma.Windows.Core.Network;

/// <summary>
/// `/v1` 协议常量，与 Swift 侧 `HostProtocolRules` 对齐。
/// 破坏性改动才加版本号；加字段不算。
/// </summary>
public static class HostProtocol
{
    public const int SupportedVersion = 1;

    public const string InfoPath = "/v1/info";
    public const string PairPath = "/v1/pair";
    public const string UnpairPath = "/v1/pair/revoke";
    public const string DevicesPath = "/v1/devices";
    public const string QueryPath = "/v1/query";
    public const string ThumbPath = "/v1/thumb";
    public const string AssetPath = "/v1/asset";
    public const string VideoPath = "/v1/video";
    public const string DetailPath = "/v1/asset/detail";
    public const string PlaybackPath = "/v1/playback";
    public const string ResolvePath = "/v1/skills/resolve";
    public const string ApplyPath = "/v1/skills/apply";
    public const string RevokePath = "/v1/skills/revoke";
    public const string HistoryPath = "/v1/skills/history";

    // 分页与缩略图档位：与 Swift `HostProtocolRules` 保持一致。
    public const int DefaultQueryLimit = 60;
    public const int MaxQueryLimit = 200;
    public const int DefaultThumbPixel = 320;
    public const int MinThumbPixel = 64;
    public const int MaxThumbPixel = 1024;
}