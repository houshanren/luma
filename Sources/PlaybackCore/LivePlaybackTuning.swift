import Foundation

/// 直播播放的调参常量：与电视端（ExoPlayer）同一口径，Mac / iPhone / iPad 共用一张表。
///
/// 这些不是「凭感觉调」的值，每一条都对应电视端实测过的现象（见
/// `docs/playback/playback-tuning-2026-12.md`）：
/// 源分片 8~17 秒、单段要下 3~6 秒，贴着实播边缘放只剩不到一个分片储备，一抖就欠载。
public enum LivePlaybackTuning {
    /// 停在离实播边缘多少秒：退到 edge 之后约一个分片，用几秒延迟换稳定。
    /// 电视端是 `LiveConfiguration.targetOffsetMs = 9_000`。
    public static let edgeOffset: Double = 9

    /// 小卡判定：单次卡顿持续到这个时长才计一次，避免把正常的半秒抖动也算进去。
    public static let slowStallSeconds: TimeInterval = 2

    /// 慢线换线：`slowStallWindow` 内卡满 `slowStallLimit` 次就换下一条线路（每台只换一次）。
    /// 电视端实测的「每 20 秒卡 3 秒」这种源，靠单次卡满 8 秒的看门狗永远不触发。
    public static let slowStallWindow: TimeInterval = 120
    public static let slowStallLimit = 3

    /// 落后实播边缘超过这个秒数就追帧（长时间挂着 / 切回来会越落越远）。
    public static let behindLiveLimit: Double = 20
    /// 两次追帧之间的最小间隔，避免来回跳。
    public static let catchUpCooldown: TimeInterval = 60
}