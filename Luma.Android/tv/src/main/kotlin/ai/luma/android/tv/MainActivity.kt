package ai.luma.android.tv

import android.os.Bundle
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.mutableStateOf
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {

    /// 四入口浮层的开关。**不再劫持返回键**：返回键完全留给各页面自己的 `BackHandler`，
    /// 浮层由「长按菜单键」唤起（见 `TvShelf` 里的预览键处理），避免长按返回与逐层收起互相打架。
    /// 保留在 Activity 上只是为了 `--ez quick_switch true` 这个调试入口。
    val quickSwitch = mutableStateOf(false)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 诊断日志先开：后面播放、换线、录制都会往里写，用户不用连 adb 也能留现场。
        ai.luma.android.tv.data.TvDiag.init(applicationContext)
        // 「开机自启动」默认关：组件在 manifest 里就是 disabled，
        // 这里同步一次，兼容老版本把开关打开过的用户（关着则保持 disabled）。
        runCatching { ai.luma.android.tv.data.TvPrefs(applicationContext).syncBootReceiver() }
        // 封面图缓存收小一档：默认按堆的 25% 给内存缓存，这台 2G 机器上
        // 影院一屏几十张海报就会把进程顶到被 lowmemorykiller 杀掉。
        runCatching { ai.luma.android.tv.cinema.TvImageStore.migrateLegacy(applicationContext) }
        runCatching {
            coil.Coil.setImageLoader(
                coil.ImageLoader.Builder(applicationContext)
                    .memoryCache {
                        coil.memory.MemoryCache.Builder(applicationContext)
                            .maxSizePercent(0.10)
                            .build()
                    }
                    .diskCache {
                        coil.disk.DiskCache.Builder()
                            // 放到 noBackupFilesDir：系统清缓存不会动，卸载才消失。
                            .directory(ai.luma.android.tv.cinema.TvImageStore.directory(applicationContext))
                            .maxSizeBytes(ai.luma.android.tv.cinema.TvImageStore.maxBytes(applicationContext))
                            .build()
                    }
                    // 少数图床写 no-cache，但电视端仍要长期复用：强制落盘。
                    .respectCacheHeaders(false)
                    // 本机未命中时先问 NAS 冷归档；NAS 读失败会回退到网络。
                    .okHttpClient(
                        okhttp3.OkHttpClient.Builder()
                            .addInterceptor(ai.luma.android.tv.cinema.NasServeInterceptor(applicationContext))
                            .build(),
                    )
                    // 每张图成功后把原图归档到 NAS（后台写，不拖慢显示）。
                    .eventListener(ai.luma.android.tv.cinema.TvNasArchive.eventListener(applicationContext))
                    .crossfade(false)
                    .build(),
            )
        }
        quickSwitch.value = intent?.getBooleanExtra("quick_switch", false) == true
        handleIntent(intent)
        // 冷启动对账一次：补上上次退出前没来得及发布的续播卡片。
        ai.luma.android.tv.data.TvWatchNextSync.request(applicationContext)
        // 冷启动预热：只读「上次停的那个栏目」这一份盘，把片单铺进内存。
        // 开屏这几秒正好读完，首帧直接是海报而不是「正在合并…」的骨架；
        // 其余栏目不碰，2G 机器上不值得常驻十份片单。
        val app = applicationContext
        CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            val section = runCatching { ai.luma.android.tv.data.TvPrefs(app).cinemaSection }
                .getOrDefault("")
            warmCinemaChannel(app, section)
        }
        setContent { TvApp() }
    }

    override fun onStop() {
        super.onStop()
        // 主页键 / 切到别的应用：试听音频必须先停，直播由播放器自己按生命周期暂停。
        runCatching { ai.luma.android.tv.player.TvSoundPreview.stop() }
    }

    /// singleTask 下再次点桌面卡片走这里，不会重建 Activity。
    override fun onNewIntent(intent: android.content.Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        quickSwitch.value = intent.getBooleanExtra("quick_switch", false)
        handleIntent(intent)
    }

    /// `luma://watchnext?key=…`：把 key 交给主壳，由它查足迹并复用「观看记录」的路由。
    private fun handleIntent(intent: android.content.Intent?) {
        val data = intent?.data ?: return
        if (data.scheme != "luma" || data.host != "watchnext") return
        ai.luma.android.tv.data.TvWatchNextDeepLink.offer(data.getQueryParameter("key"))
    }

    /// 外接键盘 / scrcpy 里没有遥控器的返回键，ESC 是最顺手的一颗。
    /// 统一交给 `onBackPressedDispatcher`，各页面的 BackHandler、弹层收起、
    /// 根页「要离开拾光吗」全都和真的按返回键一致，不在别处另写一套。
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        // 模拟器不会把宿主 Esc 送进来（被它自己当成快捷键吃掉），
        // 这里补一套一定能到 App 的替代键：F1 返回 / F2 菜单（我的）/ F3 回桌面。
        when (event.keyCode) {
            KeyEvent.KEYCODE_ESCAPE, KeyEvent.KEYCODE_F1 -> {
                if (event.action == KeyEvent.ACTION_UP) {
                    onBackPressedDispatcher.onBackPressed()
                }
                return true
            }

            KeyEvent.KEYCODE_F2 -> {
                // 转成菜单键交给 Compose：电视端的「我的」就是 MENU 打开的。
                return super.dispatchKeyEvent(KeyEvent(event.action, KeyEvent.KEYCODE_MENU))
            }

            KeyEvent.KEYCODE_F3 -> {
                if (event.action == KeyEvent.ACTION_UP) {
                    startActivity(
                        android.content.Intent(android.content.Intent.ACTION_MAIN)
                            .addCategory(android.content.Intent.CATEGORY_HOME)
                            .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                    )
                }
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }
}