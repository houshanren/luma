import Foundation

/// 续播判定：什么算「有进度」、什么时候算看完、换集时旧位置还留不留。
///
/// 这里只做判断、不碰存储——两端落盘介质本来就不同（主机 SQLite / 设备沙盒 JSON），
/// 「两份进度该留哪一份」的规则在 `PlaybackProgressMerge`，这里只管「这条进度算不算数」。
///
/// **热路径约定**：全部是纯比较，零分配、零 IO、不跨 actor。
/// 播放器每秒回调时调用它们，开销等同于内联写两个 `Double` 比较。
public enum PlaybackProgressPolicy {
    /// 续播的最小有效位置（秒）：低于它只算「点开过」，续看仍从这一集开头走。
    /// 两端必须用同一个值，否则同一部片会出现「手机上没有继续观看、Mac 上有」。
    public static let resumeThreshold: Double = 3

    /// 距离结尾这么多秒之内就算看完：片尾曲与字幕不该把「看完」拖成「没看完」。
    public static let finishTolerance: Double = 10

    /// 这次量到的位置可信吗——起播头几秒播放器还没测出真实位置，不能拿它覆盖已有进度。
    @inlinable
    public static func hasPosition(_ seconds: Double) -> Bool {
        seconds > resumeThreshold
    }

    /// 这次回调是否已经播完：剩余不足 `finishTolerance` 秒。
    @inlinable
    public static func isFinished(seconds: Double, duration: Double) -> Bool {
        duration > 0 && seconds >= duration - finishTolerance
    }

    /// 是不是同一集（直播频道的集号都是 0，等价于同一个频道）。
    @inlinable
    public static func sameEpisode(_ existing: Int?, _ opening: Int) -> Bool {
        existing == opening
    }
}