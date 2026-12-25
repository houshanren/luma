package ai.luma.android.mobile

/// 本机分片 relay 的统一出口：切线路 / 换集 / 退出播放器时必须确定性关闭。
///
/// 移植自 TV 端：之前播放层按 `running` 判断能不能 stop，结果是「还在启动中」的实例
/// 直接被丢掉，启动完成后没人再关它，留下孤儿线程与 socket。
/// 现在统一走 `stop()`（自身带 stopped 标记，启动完成后会自检），并由 PlaybackEngine 注册表兜底。
interface Relay {
    /// 启动成功后播放器该用的本机地址；没起成功为 null。
    val localUrl: String?

    fun stop()
}