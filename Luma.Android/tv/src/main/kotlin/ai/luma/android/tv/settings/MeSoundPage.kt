package ai.luma.android.tv.settings

/// 听感：30 秒赛事样本 + 四个增强开关（开关差异可在试听里直接听出来）。

import ai.luma.android.tv.TvAssistantCard
import ai.luma.android.tv.TvHostCard
import ai.luma.android.tv.TvHostLinkState
import ai.luma.android.tv.data.*
import ai.luma.android.tv.player.*
import ai.luma.android.tv.theme.*
import ai.luma.android.tv.live.TvSkillCodeInline
import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.PowerSettingsNew
import androidx.compose.material.icons.outlined.Router
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.SettingsRemote
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.nativeKeyCode
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import ai.luma.android.core.HostSession

@Composable
internal fun ListenPage(
    palette: TvPalette,
    prefs: TvPrefs,
    soundMode: TvSoundMode,
    onSoundMode: (TvSoundMode) -> Unit,
    focus: FocusRequester,
) {
    val preview = rememberSoundPreview()
    var speechBoost by remember { mutableStateOf(prefs.soundSpeechBoost) }
    var loudness by remember { mutableStateOf(prefs.soundLoudness) }
    var bass by remember { mutableStateOf(prefs.soundBass) }
    var night by remember { mutableStateOf(prefs.soundNight) }
    var compareOff by remember { mutableStateOf(false) }
    // 真实 A/B：直接改 TvToneProcessor 读的那四个开关（每 24 个 buffer 热加载），
    // 对「正在播的直播音频」生效，不是放合成样音。4 秒原声 → 4 秒增强。
    var abRunning by remember { mutableStateOf(false) }
    val tweaks = TvSoundTweaks(speechBoost, loudness, bass, night)

    fun applyTweaks(on: Boolean) {
        prefs.soundSpeechBoost = if (on) speechBoost else false
        prefs.soundLoudness = if (on) loudness else false
        prefs.soundBass = if (on) bass else false
        prefs.soundNight = if (on) night else false
    }

    LaunchedEffect(abRunning) {
        if (!abRunning) return@LaunchedEffect
        applyTweaks(false)
        compareOff = true
        kotlinx.coroutines.delay(4_000)
        applyTweaks(true)
        compareOff = false
        kotlinx.coroutines.delay(4_000)
        applyTweaks(true)
        abRunning = false
    }
    // 中途离开这一页：把开关还给用户原本的选择。
    DisposableEffect(Unit) {
        onDispose { if (abRunning) applyTweaks(true) }
    }

    fun playSample() {
        compareOff = false
        abRunning = false
        if (preview.playing != null) {
            preview.stop()
        } else {
            preview.play(soundMode, tweaks)
        }
    }

    MePageScroll(focus) {
        MeSection(palette, "音效", "切换会重建播放器，正在播的节目会重连一次") {
            MeOptionGrid(
                palette = palette,
                items = TvSoundMode.entries.map { item ->
                    MeOptionItem(
                        label = item.label,
                        detail = when (item) {
                            TvSoundMode.Native -> "电视自带扬声器，声音都在正前方"
                            TvSoundMode.Upmix51 -> "补出中置、环绕与低音炮"
                            TvSoundMode.Dialogue -> "中置抬高，人声与裁判哨更靠前"
                        },
                        selected = soundMode == item,
                    ) { onSoundMode(item) }
                },
            )
        }
        MeSection(palette, "先听一段", "前 12 秒逐声道报位（左/中/右/左环绕/右环绕/低音炮），后 18 秒是低频扫频、左右扫宽与中置参考电平") {
            TvMatchSurroundStage(
                palette = palette,
                mode = soundMode,
                compareOff = compareOff,
                compact = true,
                tweaks = TvSoundTweaks(speechBoost, loudness, bass, night),
                modifier = Modifier.fillMaxWidth().height(250.dp),
            )
            Spacer(Modifier.height(9.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                MeWideAction(
                    palette,
                    when {
                        preview.preparing -> "正在准备…"
                        preview.playing != null -> "停止试听"
                        else -> "试听声道测试"
                    },
                    Modifier.weight(1f),
                ) { playSample() }
                MeWideAction(
                    palette,
                    if (abRunning) "对比中 · ${if (compareOff) "原声" else "增强"}" else "对正在播的节目 A/B 8 秒",
                    Modifier.weight(1f),
                ) {
                    compareOff = false
                    abRunning = !abRunning
                }
            }
            Spacer(Modifier.height(8.dp))
            TvSoundLevelBars(
                color = palette.accent,
                active = abRunning || (preview.playing != null && !preview.preparing),
                modifier = Modifier.fillMaxWidth().height(26.dp),
            )
            Spacer(Modifier.height(5.dp))
            Text(
                when {
                    abRunning && compareOff -> "这一遍是原声：四个增强全关，声音挤在屏幕中间"
                    abRunning -> "这一遍是增强：中置人声频段抬高、低频落地、声场铺到两侧"
                    preview.preparing -> "正在准备测试音…"
                    preview.playing != null -> "正在播放测试音 · ${(preview.progress * 30).toInt()} / 30 秒 · 不用在播也能听"
                    else -> "报位段用声像把每个声道摆到对应位置，12 秒后是低频扫频、左右扫宽与中置参考电平；真 5.1 要盒子输出多声道。"
                },
                fontSize = 8.sp,
                color = palette.text3,
            )
        }
        MeSection(palette, "听感增强", "逐帧处理，切换不中断播放；正在试听会立刻重放") {
            val toggles = listOf(
                SoundToggle("轻声也听得清", "小音量自动提升增益并软限幅", speechBoost) { on ->
                    abRunning = false
                    speechBoost = on
                    prefs.soundSpeechBoost = on
                    if (preview.playing != null) preview.play(soundMode, TvSoundTweaks(on, loudness, bass, night))
                },
                SoundToggle("响度均衡", "换台不忽大忽小，拉平各源音量", loudness) { on ->
                    abRunning = false
                    loudness = on
                    prefs.soundLoudness = on
                    if (preview.playing != null) preview.play(soundMode, TvSoundTweaks(speechBoost, on, bass, night))
                },
                SoundToggle("低音增强 · 环绕宽度", "给回音壁补一点低频与包围感", bass) { on ->
                    abRunning = false
                    bass = on
                    prefs.soundBass = on
                    if (preview.playing != null) preview.play(soundMode, TvSoundTweaks(speechBoost, loudness, on, night))
                },
                SoundToggle("夜间模式", "压大抬小，深夜不吵到人", night) { on ->
                    abRunning = false
                    night = on
                    prefs.soundNight = on
                    if (preview.playing != null) preview.play(soundMode, TvSoundTweaks(speechBoost, loudness, bass, on))
                },
            )
            // 四个开关按两行两列排，标题一行写得下就一行，写不下让 MeToggle 自己折成两行。
            toggles.chunked(2).forEachIndexed { index, rowItems ->
                if (index > 0) Spacer(Modifier.height(8.dp))
                Row(
                    Modifier.fillMaxWidth().height(IntrinsicSize.Max),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    rowItems.forEach { item ->
                        MeToggle(
                            palette = palette,
                            title = item.title,
                            detail = item.detail,
                            checked = item.checked,
                            modifier = Modifier.weight(1f).fillMaxHeight(),
                            compact = true,
                        ) { on -> item.onChange(on) }
                    }
                    if (rowItems.size < 2) Spacer(Modifier.weight(1f))
                }
            }
        }
        Text(
            "HDMI 输出多声道需要盒子侧把音频设为 PCM 多声道，否则平台仍会压成立体声。",
            fontSize = 8.sp,
            color = palette.text3,
        )
    }
}

// ---------------------------------------------------------------- 主机 · 智能与接入

private data class SoundToggle(
    val title: String,
    val detail: String,
    val checked: Boolean,
    val onChange: (Boolean) -> Unit,
)
