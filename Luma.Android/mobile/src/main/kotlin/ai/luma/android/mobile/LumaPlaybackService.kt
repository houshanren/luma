package ai.luma.android.mobile

import android.content.Intent
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService

/// 前台播放服务：Activity 退到后台 / 从最近任务划掉后，播放仍由它维持，
/// 系统媒体通知与锁屏控制也由 MediaSession + MediaSessionService 默认实现提供。
@OptIn(UnstableApi::class)
class LumaPlaybackService : MediaSessionService() {

    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        // 会话与播放器都由 PlaybackEngine 懒创建：Activity 退出重进后仍是同一个实例，
        // 进度、音轨、播放状态都连续，不需要重新起播。
        session = PlaybackEngine.session(this)
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        // 划掉最近任务时不释放会话 / 播放器：播放中继续在后台播，
        // 服务是否收摊交给父类按播放状态判断；真正的释放在播放页退出时由
        // PlaybackEngine.stopAndRelease 统一处理。
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        // 不在这里释放：会话与播放器归 PlaybackEngine 所有，
        // 避免服务被系统回收时把还在播放的实例一起带走。
        super.onDestroy()
    }
}