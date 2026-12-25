package ai.luma.android.mobile

import android.media.audiofx.Equalizer
import android.media.audiofx.LoudnessEnhancer

/// 听感增强：三档预设，挂在当前播放器的 audio session 上，切档不重建播放器。
/// 手机外放 / 耳机看剧时对白常被背景音盖住，夜里又嫌广告太吵：
/// - 人声增强：压低 250Hz 以下，抬高 1k–4kHz（对白频段），整体响度 +3dB；
/// - 夜间均衡：低频再压，300Hz–3kHz 抬高，响度 +6dB，小声对白也听得见。
/// 平台音效在个别机型上会抛异常（被别的 App 占用 / 不支持），一律静默降级为原声。
enum class AudioEnhanceMode(val label: String, val hint: String) {
    Off("原声", "不做处理"),
    Voice("人声增强", "对白更清楚，低频收一点"),
    Night("夜间均衡", "小声听得见，大声不刺耳"),
}

class AudioEnhancer {
    private var sessionId: Int = 0
    private var equalizer: Equalizer? = null
    private var loudness: LoudnessEnhancer? = null
    private var mode: AudioEnhanceMode = AudioEnhanceMode.Off

    /// 挂到新的 audio session：换片 / 换引擎后 session 可能变，旧音效先收掉。
    fun attach(id: Int) {
        if (id == sessionId && equalizer != null) return
        releaseEffects()
        sessionId = id
        apply()
    }

    fun setMode(next: AudioEnhanceMode) {
        if (next == mode) return
        mode = next
        apply()
    }

    fun release() {
        releaseEffects()
        sessionId = 0
    }

    private fun apply() {
        releaseEffects()
        if (sessionId == 0 || mode == AudioEnhanceMode.Off) return
        runCatching {
            val eq = Equalizer(0, sessionId)
            val range = eq.bandLevelRange
            for (index in 0 until eq.numberOfBands.toInt()) {
                val band = index.toShort()
                val center = eq.getCenterFreq(band) / 1000f
                val level = when (mode) {
                    AudioEnhanceMode.Voice -> when {
                        center < 250f -> -450
                        center in 1000f..4000f -> 650
                        else -> 0
                    }
                    AudioEnhanceMode.Night -> when {
                        center < 250f -> -700
                        center in 300f..3000f -> 350
                        else -> 0
                    }
                    AudioEnhanceMode.Off -> 0
                }.coerceIn(range[0].toInt(), range[1].toInt()).toShort()
                eq.setBandLevel(band, level)
            }
            eq.enabled = true
            equalizer = eq
        }
        runCatching {
            val boost = LoudnessEnhancer(sessionId)
            boost.setTargetGain(if (mode == AudioEnhanceMode.Night) 600 else 300)
            boost.enabled = true
            loudness = boost
        }
    }

    private fun releaseEffects() {
        runCatching {
            equalizer?.enabled = false
            equalizer?.release()
        }
        runCatching {
            loudness?.enabled = false
            loudness?.release()
        }
        equalizer = null
        loudness = null
    }
}