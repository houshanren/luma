package ai.luma.android.tv.player

import ai.luma.android.tv.data.*
import ai.luma.android.tv.theme.*
import android.content.Context
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import java.nio.ByteBuffer

/// 音效模式：原声直出，或者把立体声铺成 5.1。
enum class TvSoundMode(val key: String, val label: String, val detail: String) {
    Native("native", "原声", "电视自带扬声器，声音都在正前方"),
    Upmix51("up51", "转 5.1", "补出中置、环绕与低音炮"),
    Dialogue("dialogue", "对白增强", "中置抬高，人声与裁判哨更靠前"),
}

/// 立体声 → 5.1 的矩阵上混：L/R 保留，C 取和，LFE 取低频和，环绕取差分。
/// 只处理 16bit 双声道；其它格式原样放过，避免破坏本来就能直通的多声道片源。
@OptIn(UnstableApi::class)
class SurroundUpmixProcessor(
    private val mode: TvSoundMode,
) : BaseAudioProcessor() {

    private var lowPass = 0f

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT) return AudioFormat.NOT_SET
        if (inputAudioFormat.channelCount != 2) return AudioFormat.NOT_SET
        lowPass = 0f
        return AudioFormat(inputAudioFormat.sampleRate, 6, C.ENCODING_PCM_16BIT)
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val frames = inputBuffer.remaining() / 4
        if (frames == 0) return
        val out = replaceOutputBuffer(frames * 12)
        val centreGain = if (mode == TvSoundMode.Dialogue) 0.92f else 0.62f
        val surroundGain = if (mode == TvSoundMode.Dialogue) 0.34f else 0.55f

        for (frame in 0 until frames) {
            val left = inputBuffer.short.toInt()
            val right = inputBuffer.short.toInt()
            val sum = (left + right) * 0.5f
            // 一阶低通，切点随采样率走，够用且不引入延时。
            lowPass += 0.035f * (sum - lowPass)

            val mainLeft = left * 0.86f
            val mainRight = right * 0.86f
            val centre = sum * centreGain
            val lfe = lowPass * 0.55f
            val surroundLeft = (left - right) * surroundGain
            val surroundRight = (right - left) * surroundGain

            out.putShort(clamp(mainLeft))
            out.putShort(clamp(mainRight))
            out.putShort(clamp(centre))
            out.putShort(clamp(lfe))
            out.putShort(clamp(surroundLeft))
            out.putShort(clamp(surroundRight))
        }
        out.flip()
    }

    private fun clamp(value: Float): Short =
        value.toInt().coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort()
}

/// 听感增强：逐帧处理，开关从 `TvPrefs` 周期刷新，所以切换不用重建播放器。
/// 只处理 16bit PCM；其它格式原样放过。
/// - 轻声也听得清：按短时 RMS 自动提增益，慢起慢落，避免呼吸感
/// - 响度均衡：按长时 RMS 把各源音量拉到同一目标，换台不忽大忽小
/// - 低音增强 · 环绕宽度：一阶低通补低频，立体声用 mid/side 拉开声场
/// - 夜间模式：软压缩，压大抬小
@OptIn(UnstableApi::class)
class TvToneProcessor(context: Context) : BaseAudioProcessor() {

    private val prefs = TvPrefs(context.applicationContext)

    private var speech = false
    private var loudness = false
    private var bass = false
    private var night = false

    private var sampleRate = 48_000
    private var bufferCount = 0
    private var rmsFast = 0.01f
    private var rmsSlow = 0.01f
    private var gainFast = 1f
    private var gainSlow = 1f
    private var low = FloatArray(6)

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT) return AudioFormat.NOT_SET
        sampleRate = inputAudioFormat.sampleRate.coerceAtLeast(8_000)
        low = FloatArray(inputAudioFormat.channelCount)
        rmsFast = 0.01f
        rmsSlow = 0.01f
        gainFast = 1f
        gainSlow = 1f
        bufferCount = 0
        reload()
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val channels = inputAudioFormat.channelCount
        val frameBytes = 2 * channels
        val frames = inputBuffer.remaining() / frameBytes
        if (frames <= 0) return
        if (bufferCount++ % 24 == 0) reload()

        val out = replaceOutputBuffer(frames * frameBytes)
        val lowCut = (2.0 * Math.PI * 120.0 / sampleRate).toFloat().coerceIn(0.002f, 0.35f)
        val fastRate = 0.012f * (48_000f / sampleRate).coerceIn(0.2f, 3f)
        val slowRate = 0.0006f * (48_000f / sampleRate).coerceIn(0.2f, 3f)
        val samples = FloatArray(channels)

        for (frame in 0 until frames) {
            var mono = 0f
            for (channel in 0 until channels) {
                val value = inputBuffer.short / 32768f
                samples[channel] = value
                mono += value
            }
            mono /= channels

            rmsFast += fastRate * (mono * mono - rmsFast)
            rmsSlow += slowRate * (mono * mono - rmsSlow)

            if (speech) {
                val target = 0.14f / kotlin.math.sqrt(rmsFast).coerceAtLeast(0.004f)
                gainFast += 0.05f * (target.coerceIn(0.6f, 3.2f) - gainFast)
            } else {
                gainFast += 0.05f * (1f - gainFast)
            }
            if (loudness) {
                val target = 0.11f / kotlin.math.sqrt(rmsSlow).coerceAtLeast(0.004f)
                gainSlow += 0.01f * (target.coerceIn(0.5f, 3f) - gainSlow)
            } else {
                gainSlow += 0.01f * (1f - gainSlow)
            }

            val preGain = gainFast * gainSlow
            for (channel in 0 until channels) {
                var value = samples[channel] * preGain
                if (bass) {
                    low[channel] += lowCut * (value - low[channel])
                    value += low[channel] * 0.45f
                }
                if (night) {
                    val magnitude = kotlin.math.abs(value)
                    val threshold = 0.22f
                    if (magnitude > threshold) {
                        value = (threshold + (magnitude - threshold) / 4f) * kotlin.math.sign(value)
                    }
                    value *= 1.35f
                }
                samples[channel] = value.coerceIn(-1f, 1f)
            }

            if (bass && channels == 2) {
                val mid = (samples[0] + samples[1]) * 0.5f
                val side = (samples[0] - samples[1]) * 0.5f * 1.3f
                samples[0] = (mid + side).coerceIn(-1f, 1f)
                samples[1] = (mid - side).coerceIn(-1f, 1f)
            }

            for (channel in 0 until channels) {
                out.putShort((samples[channel] * 32767f).toInt().coerceIn(-32768, 32767).toShort())
            }
        }
        out.flip()
    }

    private fun reload() {
        speech = prefs.soundSpeechBoost
        loudness = prefs.soundLoudness
        bass = prefs.soundBass
        night = prefs.soundNight
    }
}

/// 按音效模式决定要不要挂上混处理器；听感增强始终挂在前面，原声也能用。
/// 画质档也在这里进播放器：`MediaCodecVideoRenderer.setVideoEffects` 走 GL 调色，
/// 预览页与全屏播放是同一套参数，不再出现「预览有色、片子没色」。
@OptIn(UnstableApi::class)
class TvRenderersFactory(
    context: Context,
    private val mode: TvSoundMode,
    private val pictureMode: TvPictureMode = TvPictureMode.Off,
) : DefaultRenderersFactory(context) {

    override fun buildAudioSink(
        context: Context,
        enableFloatOutput: Boolean,
        enableAudioTrackPlaybackParams: Boolean,
    ): AudioSink {
        val chain = buildList<AudioProcessor> {
            add(TvToneProcessor(context))
            if (mode != TvSoundMode.Native) add(SurroundUpmixProcessor(mode))
        }
        return DefaultAudioSink.Builder(context)
            .setAudioProcessors(chain.toTypedArray())
            .setEnableFloatOutput(enableFloatOutput)
            .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
            .build()
    }

    override fun buildVideoRenderers(
        context: Context,
        extensionRendererMode: Int,
        mediaCodecSelector: androidx.media3.exoplayer.mediacodec.MediaCodecSelector,
        enableDecoderFallback: Boolean,
        eventHandler: android.os.Handler,
        eventListener: androidx.media3.exoplayer.video.VideoRendererEventListener,
        allowedVideoJoiningTimeMs: Long,
        out: ArrayList<androidx.media3.exoplayer.Renderer>,
    ) {
        super.buildVideoRenderers(
            context,
            extensionRendererMode,
            mediaCodecSelector,
            enableDecoderFallback,
            eventHandler,
            eventListener,
            allowedVideoJoiningTimeMs,
            out,
        )
        // 调色参数写错会让 buildVideoRenderers 直接抛异常、整个播放器建不起来，兜一层空效果。
        val effects = runCatching { pictureEffects(pictureMode) }.getOrElse { emptyList() }
        if (effects.isEmpty()) {
            android.util.Log.i("LumaPlay", "picture=${pictureMode.key} 不挂调色")
            return
        }
        val renderers = out.filterIsInstance<androidx.media3.exoplayer.video.MediaCodecVideoRenderer>()
        android.util.Log.i(
            "LumaPlay",
            "picture=${pictureMode.key} effects=${effects.size} renderers=${renderers.size}",
        )
        renderers.forEach { renderer -> runCatching { renderer.setVideoEffects(effects) } }
    }

    private fun pictureEffects(mode: TvPictureMode): List<androidx.media3.common.Effect> = when (mode) {
        // 原画：一个效果都不挂，走硬解直出，零额外 GPU 开销。
        TvPictureMode.Off -> emptyList()
        // 影院：整体偏暖一点、暗部再压一点，亮部只轻微抬。Contrast 是 [-1, 1] 的偏移量，0 为原样。
        TvPictureMode.Cinema -> listOf(
            androidx.media3.effect.RgbAdjustment.Builder()
                .setRedScale(1.02f)
                .setGreenScale(0.99f)
                .setBlueScale(0.93f)
                .build(),
            androidx.media3.effect.Contrast(0.06f),
        )
        // 鲜艳：提饱和 + 轻微提亮，红色端再多给一点，买菜台也能好看些。
        TvPictureMode.Vivid -> listOf(
            androidx.media3.effect.HslAdjustment.Builder()
                .adjustSaturation(18f)
                .adjustLightness(2f)
                .build(),
            androidx.media3.effect.RgbAdjustment.Builder()
                .setRedScale(1.03f)
                .setGreenScale(1.0f)
                .setBlueScale(0.99f)
                .build(),
        )
    }
}

private data class AudioRow(
    val id: String,
    val label: String,
    val detail: String,
    val selected: Boolean,
    val isMode: Boolean,
    /// 听感增强的开关：和右上角「音效」面板共享同一份 prefs，改了立刻生效。
    val isTweak: Boolean = false,
    /// 字幕轨：和音轨共用这一张面板，「音效键」就能选内嵌字幕。
    val isSubtitle: Boolean = false,
)

/// 音效面板：音效模式、片源音轨、内嵌字幕、四项听感增强（与系统「听感」页同一份开关）。
@Composable
fun TvAudioPanel(
    soundMode: TvSoundMode,
    tracks: List<Pair<String, Boolean>>,
    prefs: TvPrefs,
    onPickMode: (TvSoundMode) -> Unit,
    onPickTrack: (Int) -> Unit,
    subtitleTracks: List<Pair<String, Boolean>> = emptyList(),
    onSubtitleOff: (() -> Unit)? = null,
    onPickSubtitle: ((Int) -> Unit)? = null,
    onClose: () -> Unit,
) {
    val palette = LocalTvPalette.current
    // 四个开关各自留一份本地状态：面板里切完立刻高亮，同时写回 prefs，
    // TvToneProcessor 每 24 个 buffer 读一次，声音不用重开就变。
    var speech by remember { mutableStateOf(prefs.soundSpeechBoost) }
    var loudness by remember { mutableStateOf(prefs.soundLoudness) }
    var bass by remember { mutableStateOf(prefs.soundBass) }
    var night by remember { mutableStateOf(prefs.soundNight) }
    val rows = remember(soundMode, tracks, subtitleTracks, speech, loudness, bass, night) {
        buildList {
            TvSoundMode.entries.forEach { mode ->
                add(
                    AudioRow(
                        id = "mode.${mode.key}",
                        label = mode.label,
                        detail = mode.detail,
                        selected = mode == soundMode,
                        isMode = true,
                    ),
                )
            }
            tracks.forEachIndexed { index, (label, selected) ->
                add(AudioRow("track.$index", label, "片源码流", selected, false))
            }
            // 内嵌字幕：和音轨放同一张面板，直播也能用「音效键」选字幕。
            if (subtitleTracks.isNotEmpty() && onPickSubtitle != null) {
                if (onSubtitleOff != null) {
                    add(
                        AudioRow(
                            id = "sub.off",
                            label = "字幕 · 关闭",
                            detail = "不显示内嵌字幕",
                            selected = subtitleTracks.none { it.second },
                            isMode = false,
                            isSubtitle = true,
                        ),
                    )
                }
                subtitleTracks.forEachIndexed { index, (label, selected) ->
                    add(
                        AudioRow(
                            id = "sub.$index",
                            label = "字幕 · $label",
                            detail = "片源内嵌字幕轨",
                            selected = selected,
                            isMode = false,
                            isSubtitle = true,
                        ),
                    )
                }
            }
            add(AudioRow("tweak.speech", "人声增强", "对白、解说与裁判声更靠前", speech, false, true))
            add(AudioRow("tweak.loudness", "响度均衡", "广告与正片音量拉平，不用一直调遥控器", loudness, false, true))
            add(AudioRow("tweak.bass", "低频增强", "爆炸与配乐更有量感，小喇叭也听得见", bass, false, true))
            add(AudioRow("tweak.night", "夜间模式", "压住大动态，深夜不吵到隔壁", night, false, true))
        }
    }
    var cursor by remember { mutableIntStateOf(rows.indexOfFirst { it.selected }.coerceAtLeast(0)) }
    val focus = remember { FocusRequester() }
    // 打开后立刻要焦点会落空（面板还没测量完），表现就是「按键没反应」。等两帧并补一次。
    LaunchedEffect(Unit) {
        androidx.compose.runtime.withFrameNanos { }
        runCatching { focus.requestFocus() }
        androidx.compose.runtime.withFrameNanos { }
        runCatching { focus.requestFocus() }
    }

    Box(Modifier.fillMaxSize()) {
        Box(
            Modifier
                .fillMaxSize()
                .background(Color(0x66000000)),
        )
        Column(
            Modifier
                .align(Alignment.CenterEnd)
                .width(440.dp)
                .fillMaxSize(0.86f)
                .background(palette.surface)
                .focusRequester(focus)
                .onPreviewKeyEvent { event ->
                    if (event.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                    when (event.key) {
                        Key.DirectionUp -> {
                            cursor = (cursor - 1).coerceAtLeast(0)
                            true
                        }
                        Key.DirectionDown -> {
                            cursor = (cursor + 1).coerceAtMost(rows.lastIndex.coerceAtLeast(0))
                            true
                        }
                        Key.DirectionCenter, Key.Enter -> {
                            val row = rows.getOrNull(cursor)
                            if (row != null) {
                                when {
                                    row.isMode -> onPickMode(TvSoundMode.entries.first { "mode.${it.key}" == row.id })
                                    row.isSubtitle -> {
                                        if (row.id == "sub.off") {
                                            onSubtitleOff?.invoke()
                                        } else {
                                            row.id.substringAfter("sub.").toIntOrNull()
                                                ?.let { onPickSubtitle?.invoke(it) }
                                        }
                                    }
                                    row.isTweak -> when (row.id) {
                                        "tweak.speech" -> { speech = !speech; prefs.soundSpeechBoost = speech }
                                        "tweak.loudness" -> { loudness = !loudness; prefs.soundLoudness = loudness }
                                        "tweak.bass" -> { bass = !bass; prefs.soundBass = bass }
                                        "tweak.night" -> { night = !night; prefs.soundNight = night }
                                    }
                                    else -> onPickTrack(row.id.substringAfter("track.").toInt() - 1)
                                }
                            }
                            true
                        }
                        Key.Back, Key.DirectionLeft, Key.DirectionRight -> {
                            onClose()
                            true
                        }
                        else -> false
                    }
                }
                .focusable()
                .padding(24.dp),
        ) {
            Text(
                if (subtitleTracks.isNotEmpty()) "声音与字幕" else "声音",
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
                color = palette.text,
            )
            Text(
                "上混要求盒子以多声道 PCM 输出（芝杜：设置 → 音频 → HDMI 输出），功放没亮 5.1 就切回原声",
                fontSize = 10.sp,
                color = palette.text3,
                modifier = Modifier.padding(top = 4.dp, bottom = 14.dp),
            )
            Column(
                Modifier
                    .fillMaxWidth()
                    .weight(1f)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                rows.forEachIndexed { index, row ->
                    val focused = index == cursor
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(9.dp))
                            .background(if (focused) palette.accentSoft else Color.Transparent)
                            .border(
                                width = if (focused) 1.5.dp else 0.dp,
                                color = if (focused) palette.accent else Color.Transparent,
                                shape = RoundedCornerShape(9.dp),
                            )
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(Modifier.weight(1f)) {
                            Text(
                                row.label,
                                fontSize = 13.sp,
                                color = if (row.selected) palette.accent else palette.text,
                                fontWeight = if (row.selected) FontWeight.SemiBold else FontWeight.Normal,
                            )
                            Text(row.detail, fontSize = 10.sp, color = palette.text3)
                        }
                        if (row.selected) {
                            Text(if (row.isTweak) "已开" else "当前", fontSize = 10.sp, color = palette.accent)
                        } else if (row.isTweak) {
                            Text("关", fontSize = 10.sp, color = palette.text3)
                        }
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            Text("上下选择 · OK 切换 / 应用 · 返回关闭（增强项即时生效）", fontSize = 10.sp, color = palette.text3)
        }
    }
}