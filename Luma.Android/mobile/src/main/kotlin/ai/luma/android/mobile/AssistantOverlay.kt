package ai.luma.android.mobile

import ai.luma.android.core.LumaApiException
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.sin

/// 渐变里固定出现的那两段色：紫与橙，和 iOS `PhoneAIOrb` 的角向渐变同源。
private val AssistantPurple = Color(0xFF8C6BFF)
private val AssistantOrange = Color(0xFFFF995C)

/// 浮在页面上的 AI 光球：54dp 的深色玻璃圆 + 暖金描边 + 微微呼吸的外圈。
/// 与 iOS `PhoneAIOrb` 同一职责：不占底部 Tab，全局唯一的助手入口。
@Composable
fun AssistantOrb(modifier: Modifier = Modifier, onClick: () -> Unit) {
    val tokens = Luma.tokens
    // 呼吸：2.2 秒一轮，外圈放大并淡出，像光在慢慢呼出。
    val transition = rememberInfiniteTransition(label = "orb")
    val pulse by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(2_200, easing = LinearEasing), RepeatMode.Restart),
        label = "orbPulse",
    )
    val rim = listOf(MobileBrand.gold, AssistantPurple, AssistantOrange, MobileBrand.gold)
    // 玻璃底：浅色主题用半透明黑，深色主题用半透明白，图标始终是暖光。
    val glass = if (tokens.isDark) {
        Brush.linearGradient(
            listOf(Color.White.copy(alpha = 0.18f), Color.White.copy(alpha = 0.07f)),
        )
    } else {
        Brush.linearGradient(
            listOf(Color.Black.copy(alpha = 0.88f), Color.Black.copy(alpha = 0.70f)),
        )
    }

    Box(modifier.size(54.dp), contentAlignment = Alignment.Center) {
        // 外圈呼吸：画在 54dp 之外靠不裁剪实现，中心始终对齐。
        Canvas(Modifier.matchParentSize()) {
            val radius = size.minDimension / 2f * (1f + 0.24f * pulse)
            drawCircle(
                color = tokens.accent.copy(alpha = 0.35f * (1f - pulse)),
                radius = radius,
                style = Stroke(width = 1.dp.toPx()),
            )
        }
        Box(
            Modifier
                .fillMaxSize()
                .shadow(
                    elevation = 14.dp,
                    shape = CircleShape,
                    ambientColor = tokens.accent.copy(alpha = 0.32f),
                    spotColor = tokens.accent.copy(alpha = 0.32f),
                )
                .clip(CircleShape)
                .background(glass)
                .border(2.dp, Brush.sweepGradient(rim), CircleShape)
                .clickable { onClick() },
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Filled.AutoAwesome,
                "拾光助手",
                tint = if (tokens.isDark) MobileBrand.glow else MobileBrand.gold,
                modifier = Modifier.size(18.dp),
            )
        }
    }
}

/// 覆盖全屏的助手光幕：不是系统弹窗，而是一层带上下文的光。
/// 头部知道自己来自哪个页面，建议问句随之变化；关闭即清空，每次打开都是新会话。
@Composable
fun AssistantLayer(app: LumaApp, contextLabel: String, seed: String?, onClose: () -> Unit) {
    val tokens = Luma.tokens
    val messages = remember { mutableStateListOf<AssistantMessage>() }
    val listState = rememberLazyListState()
    var nextID by remember { mutableLongStateOf(1L) }
    var input by remember { mutableStateOf("") }
    var thinking by remember { mutableStateOf(false) }
    var engine by remember { mutableStateOf<String?>(null) }
    var showVoice by remember { mutableStateOf(false) }
    var seeded by remember { mutableStateOf(false) }
    val suggestions = remember(contextLabel) { assistantQuickQuestions(contextLabel) }

    fun append(isUser: Boolean, text: String) {
        messages.add(AssistantMessage(nextID++, isUser, text))
    }

    fun send(raw: String) {
        val text = raw.trim()
        if (text.isEmpty() || thinking) return
        input = ""
        append(true, text)
        thinking = true
        // 发送统一走 app.scope：与其它页面的网络动作共用主线程 immediate 调度。
        app.scope.launch {
            // 离线时先说明 AI 跑在哪，而不是留一个转圈的空泡。
            if (!app.online) {
                thinking = false
                append(false, "还没连上主机。AI 助手跑在 Mac 上，先在「我的 › 主机」里连上再问。")
                return@launch
            }
            try {
                val reply = app.session.askAssistant(text, contextLabel)
                thinking = false
                if (reply == null) {
                    append(false, "还没连上主机。AI 助手跑在 Mac 上，先在「我的 › 主机」里连上再问。")
                    return@launch
                }
                val answer = reply.first.trim()
                if (reply.second.isNotBlank()) engine = reply.second
                append(false, answer.ifEmpty { "主机这次没给出内容，换个问法再试。" })
            } catch (error: Exception) {
                thinking = false
                append(false, assistantFailureText(error))
            }
        }
    }

    // 首次进入：先按页面问候；seed 不为空且尚未执行过，就当作第一条用户消息直接发出去。
    LaunchedEffect(Unit) {
        append(false, assistantGreeting(contextLabel))
        if (!seeded && !seed.isNullOrBlank()) {
            seeded = true
            send(seed)
        }
    }

    // 新消息与思考状态变化时，把列表滚到最底。
    LaunchedEffect(messages.size, thinking) {
        val target = messages.size - 1 + if (thinking) 1 else 0
        if (target >= 0) listState.animateScrollToItem(target)
    }

    // 关闭即清空会话（每次打开新会话，与 iPhone 一致）。
    DisposableEffect(Unit) {
        onDispose { messages.clear() }
    }
    BackHandler(onBack = onClose)

    Box(Modifier.fillMaxSize().background(tokens.bg)) {
        AssistantTopGlow()

        Column(
            Modifier
                .fillMaxSize()
                .windowInsetsPadding(WindowInsets.systemBars)
                .imePadding(),
        ) {
            // 头部：渐变头像 + 标题 + 引擎/页面副标题 + 关闭。
            Row(
                Modifier
                    .fillMaxWidth()
                    .padding(horizontal = LumaSpace.page)
                    .padding(top = 6.dp, bottom = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                AssistantAvatar(34)
                Spacer(Modifier.width(11.dp))
                Column(Modifier.weight(1f)) {
                    Text("拾光助手", fontSize = 16.sp, fontWeight = FontWeight.Bold, color = tokens.text)
                    Text(
                        engine ?: "主机 AI · $contextLabel",
                        fontSize = 10.5.sp,
                        color = tokens.text3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(top = 1.dp),
                    )
                }
                Box(
                    Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(tokens.surface2)
                        .clickable { onClose() },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(Icons.Filled.Close, "关闭", tint = tokens.text2, modifier = Modifier.size(13.dp))
                }
            }

            // 对话：用户靠右、助手靠左，最后跟着一颗思考气泡。
            LazyColumn(
                modifier = Modifier.fillMaxWidth().weight(1f),
                state = listState,
                contentPadding = PaddingValues(horizontal = LumaSpace.page, vertical = 6.dp),
                verticalArrangement = Arrangement.spacedBy(13.dp),
            ) {
                items(messages, key = { it.id }) { message ->
                    AssistantMessageRow(message)
                }
                if (thinking) {
                    item { ThinkingBubble() }
                }
            }

            // 当前页面的三条建议，横向滚动，点一下直接问。
            Box(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
                Row(
                    Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = LumaSpace.page),
                    horizontalArrangement = Arrangement.spacedBy(7.dp),
                ) {
                    suggestions.forEach { question ->
                        Text(
                            question,
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                            color = tokens.text2,
                            maxLines = 1,
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(tokens.surface)
                                .border(0.5.dp, tokens.line2, CircleShape)
                                .clickable(enabled = !thinking) { send(question) }
                                .padding(horizontal = 12.dp, vertical = 7.dp),
                        )
                    }
                }
            }

            Hairline()
            AssistantInputBar(
                input = input,
                onInputChange = { input = it },
                thinking = thinking,
                onSend = { send(input) },
                onVoice = { showVoice = true },
            )
        }

        if (showVoice) {
            VoicePlaceholder(
                commands = suggestions,
                onDismiss = { showVoice = false },
                onPick = { command ->
                    showVoice = false
                    app.showToast("已转为文字 · $command")
                    send(command)
                },
            )
        }
    }
}

/// 顶部暖金光晕：一层 accent 渐隐的竖洗，右上再点一团金光，不拦截触摸。
@Composable
private fun AssistantTopGlow() {
    val tokens = Luma.tokens
    Canvas(Modifier.fillMaxWidth().height(320.dp)) {
        drawRect(
            Brush.verticalGradient(
                listOf(
                    tokens.accent.copy(alpha = 0.22f),
                    AssistantPurple.copy(alpha = 0.10f),
                    Color.Transparent,
                ),
            ),
        )
        val center = Offset(size.width * 0.82f, 0f)
        val radius = size.width * 0.75f
        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(tokens.accent.copy(alpha = 0.16f), Color.Transparent),
                center = center,
                radius = radius,
            ),
            radius = radius,
            center = center,
        )
    }
}

/// 34dp 渐变头像：外圈角向渐变，内圈压暗，中心一枚 sparkles。
@Composable
private fun AssistantAvatar(size: Int) {
    val tokens = Luma.tokens
    Box(
        Modifier
            .size(size.dp)
            .clip(CircleShape)
            .background(
                Brush.sweepGradient(
                    listOf(tokens.accent, AssistantPurple, AssistantOrange, tokens.accent),
                ),
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            Modifier
                .size((size * 0.76f).dp)
                .clip(CircleShape)
                .background(tokens.bg.copy(alpha = 0.82f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Icons.Filled.AutoAwesome,
                null,
                tint = tokens.accent,
                modifier = Modifier.size((size * 0.38f).dp),
            )
        }
    }
}

/// 一条消息：用户右对齐渐变气泡；助手左对齐，上方一行小字署名。
@Composable
private fun AssistantMessageRow(message: AssistantMessage) {
    val tokens = Luma.tokens
    if (message.isUser) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            Box(
                Modifier
                    .widthIn(max = 300.dp)
                    .clip(RoundedCornerShape(16.dp, 16.dp, 5.dp, 16.dp))
                    .background(Brush.linearGradient(listOf(tokens.accent, AssistantPurple)))
                    .padding(horizontal = 14.dp, vertical = 11.dp),
            ) {
                Text(message.text, fontSize = 13.5.sp, color = Color.White)
            }
        }
    } else {
        Column(Modifier.widthIn(max = 330.dp)) {
            Text(
                "拾光助手",
                fontSize = 10.sp,
                fontWeight = FontWeight.SemiBold,
                letterSpacing = 0.5.sp,
                color = tokens.text4,
            )
            Spacer(Modifier.height(8.dp))
            Box(
                Modifier
                    .clip(RoundedCornerShape(16.dp, 16.dp, 16.dp, 5.dp))
                    .background(tokens.surface)
                    .border(0.5.dp, tokens.line, RoundedCornerShape(16.dp, 16.dp, 16.dp, 5.dp))
                    .padding(horizontal = 14.dp, vertical = 11.dp),
            ) {
                Text(message.text, fontSize = 13.5.sp, lineHeight = 19.sp, color = tokens.text)
            }
        }
    }
}

/// 思考中：三颗小圆点依次轻轻跳起，不显示“正在输入”之类的文案。
@Composable
private fun ThinkingBubble() {
    val tokens = Luma.tokens
    val transition = rememberInfiniteTransition(label = "thinking")
    val phase by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(900, easing = LinearEasing), RepeatMode.Restart),
        label = "thinkingPhase",
    )
    Row(
        Modifier
            .clip(RoundedCornerShape(16.dp))
            .background(tokens.surface)
            .border(0.5.dp, tokens.line, RoundedCornerShape(16.dp))
            .padding(horizontal = 14.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(5.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        repeat(3) { index ->
            val lift = (sin((phase + index * 0.18f) * 2f * PI.toFloat()) + 1f) / 2f
            Box(
                Modifier
                    .offset(y = (-3f * lift).dp)
                    .size(5.dp)
                    .clip(CircleShape)
                    .background(tokens.text4.copy(alpha = 0.45f + 0.55f * lift)),
            )
        }
    }
}

/// 输入条：sparkles + 42dp 胶囊输入框 + 麦克风 + 渐变发送圆。
@Composable
private fun AssistantInputBar(
    input: String,
    onInputChange: (String) -> Unit,
    thinking: Boolean,
    onSend: () -> Unit,
    onVoice: () -> Unit,
) {
    val tokens = Luma.tokens
    val canSend = input.trim().isNotEmpty() && !thinking
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = LumaSpace.page)
            .padding(top = 8.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(
            Modifier
                .weight(1f)
                .height(42.dp)
                .clip(CircleShape)
                .background(tokens.surface2)
                .padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Filled.AutoAwesome, null, tint = tokens.accent, modifier = Modifier.size(14.dp))
            Spacer(Modifier.width(7.dp))
            Box(Modifier.weight(1f)) {
                if (input.isEmpty()) {
                    Text(
                        "问点什么，例如：今晚有什么好看的",
                        fontSize = 13.5.sp,
                        color = tokens.text4,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                BasicTextField(
                    value = input,
                    onValueChange = onInputChange,
                    singleLine = true,
                    textStyle = TextStyle(fontSize = 13.5.sp, color = tokens.text),
                    cursorBrush = SolidColor(tokens.accent),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(onSend = { onSend() }),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
        Spacer(Modifier.width(9.dp))
        Box(
            Modifier
                .size(40.dp)
                .clip(CircleShape)
                .background(tokens.surface2)
                .clickable { onVoice() },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Filled.Mic, "语音", tint = tokens.text2, modifier = Modifier.size(17.dp))
        }
        Spacer(Modifier.width(9.dp))
        Box(
            Modifier
                .size(42.dp)
                .clip(CircleShape)
                .background(Brush.linearGradient(listOf(tokens.accent, AssistantPurple)))
                .alpha(if (canSend) 1f else 0.4f)
                .clickable(enabled = canSend) { onSend() },
            contentAlignment = Alignment.Center,
        ) {
            Icon(Icons.Filled.ArrowUpward, "发送", tint = Color.White, modifier = Modifier.size(17.dp))
        }
    }
}

/// 语音占位层：同页内的一层光，不是系统弹窗。大圆波形 + 三条快捷指令，
/// Android 上还没有接本地语音识别，点一句就等于把它转成文字发出去。
@Composable
private fun VoicePlaceholder(
    commands: List<String>,
    onDismiss: () -> Unit,
    onPick: (String) -> Unit,
) {
    val tokens = Luma.tokens
    val transition = rememberInfiniteTransition(label = "voice")
    val pulse by transition.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1_600, easing = LinearEasing), RepeatMode.Restart),
        label = "voicePulse",
    )
    Box(
        Modifier
            .fillMaxSize()
            .background(tokens.bg.copy(alpha = 0.97f))
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
            ) { onDismiss() },
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 26.dp)
                // 吃掉卡片区域的点击，避免点内容也把语音层关掉。
                .clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                ) {},
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Box(Modifier.size(84.dp), contentAlignment = Alignment.Center) {
                Canvas(Modifier.matchParentSize()) {
                    drawCircle(
                        color = tokens.accent.copy(alpha = 0.35f * (1f - pulse)),
                        radius = size.minDimension / 2f * (0.9f + 0.5f * pulse),
                        style = Stroke(width = 1.dp.toPx()),
                    )
                }
                Box(
                    Modifier
                        .size(84.dp)
                        .clip(CircleShape)
                        .background(
                            Brush.linearGradient(
                                listOf(tokens.accent, AssistantPurple, AssistantOrange),
                            ),
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        Icons.Filled.GraphicEq,
                        "语音",
                        tint = Color.White,
                        modifier = Modifier.size(28.dp),
                    )
                }
            }
            Spacer(Modifier.height(14.dp))
            Text("正在听…", fontSize = 12.sp, color = tokens.text3)
            Spacer(Modifier.height(14.dp))
            Column(
                Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(tokens.surface)
                    .border(0.5.dp, tokens.line, RoundedCornerShape(14.dp)),
            ) {
                commands.forEachIndexed { index, command ->
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .clickable { onPick(command) }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(
                            Icons.Filled.AutoAwesome,
                            null,
                            tint = tokens.accent,
                            modifier = Modifier.size(13.dp),
                        )
                        Spacer(Modifier.width(9.dp))
                        Text(command, fontSize = 13.sp, color = tokens.text2, modifier = Modifier.weight(1f))
                    }
                    if (index != commands.lastIndex) Hairline(Modifier.padding(start = 14.dp))
                }
            }
            Spacer(Modifier.height(12.dp))
            Text("点一句直接问 · 点空白处收起", fontSize = 10.5.sp, color = tokens.text4)
        }
    }
}

/// 会话中的一条消息。id 只用于列表 key，不参与展示。
private data class AssistantMessage(val id: Long, val isUser: Boolean, val text: String)

/// 首次打开时按页面问候（与 iOS `AsstCopy.greeting` 同一套文案）。
private fun assistantGreeting(label: String): String = when {
    label.contains("图库") -> "你在图库。我可以帮你找照片、整理相簿，或把某次旅行做成一条回忆。"
    label.contains("电视") -> "你在电视。我可以按频道排今晚的节目单，也可以直接帮你找想看的直播。"
    label.contains("影院") -> "你在影院。网盘与在线影院都在这里；告诉我时长、类型或心情，我帮你选一部。"
    label.contains("资源") -> "你在资源。我可以跨站搜索片名，或告诉你哪个源今天更新了。"
    label.contains("我的") -> "你在「我的」。连接、缓存、外观设置都可以直接问我。"
    else -> "我在。想找什么、想看什么，直接说。"
}

/// 当前页面的三条快捷建议（与 iOS `AsstCopy.quickQuestions` 对齐）。
private fun assistantQuickQuestions(label: String): List<String> = when {
    label.contains("图库") -> listOf("找出云海的照片", "把选中的照片做成相簿", "上周拍的视频")
    label.contains("电视") -> listOf("今晚有什么直播", "帮我排今晚的节目单", "找体育频道")
    label.contains("影院") -> listOf("今晚看什么", "找一部 90 分钟的电影", "继续上次没看完的")
    label.contains("资源") -> listOf("我的资源站有什么新片", "跨站搜一部纪录片", "哪个源这两天更新了")
    else -> listOf("连接状态怎么样", "清理一下缓存", "把外观切成深色")
}

/// 失败原因翻译：503 主机没配模型、504 模型超时、401 令牌失效，其余直说。
private fun assistantFailureText(error: Exception): String = when (error) {
    is LumaApiException.Http -> when (error.code) {
        503 -> "主机那边还不能回答：${error.body.ifBlank { "模型还没准备好" }}"
        504 -> "主机模型这次超时了，过一会儿再问一次。"
        401 -> "主机不认这台手机的令牌了，重新配对一次。"
        else -> error.message ?: "主机没有回应。"
    }
    is LumaApiException.Unauthorized -> "主机不认这台手机的令牌了，重新配对一次。"
    else -> error.message ?: "问不到主机，过一会儿再试。"
}