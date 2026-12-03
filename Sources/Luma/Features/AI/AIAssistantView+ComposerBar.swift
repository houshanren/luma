import SwiftUI
import AppKit

extension AIAssistantView {

    /// 输入框上方的上下文胶囊：让用户看见这一轮到底带了什么。
    var contextChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(store.aiContextCapsules.filter(\.isEnabled)) { capsule in
                    HStack(spacing: 4) {
                        Image(systemName: capsule.kind.symbol)
                            .font(.system(size: 8.5))
                        Text(capsule.title)
                            .font(.system(size: 10.5, weight: .medium))
                        if !capsule.detail.isEmpty {
                            Text(capsule.detail)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                        }
                        Button {
                            store.toggleAIContext(capsule.kind)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .help("移除这个上下文")
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.05), in: Capsule())
                }

                Menu {
                    ForEach(AIContextKind.allCases) { kind in
                        Button {
                            store.toggleAIContext(kind)
                        } label: {
                            Label(kind.title,
                                  systemImage: store.isAIContextEnabled(kind) ? "checkmark" : kind.symbol)
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .background(Color.primary.opacity(0.05), in: Circle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("管理上下文")
            }
            .padding(.vertical, 1)
        }
    }

    /// 底栏状态点：本地模型看服务是否活着，云端看 Key。
    var statusDotColor: Color {
        if store.aiConfig.provider == .local {
            return localLLM.isServerRunning ? .green : .orange
        }
        return store.aiHasAPIKey ? .green : .orange
    }

    /// 底栏只留一行短状态，细节放悬停提示，避免和输入框争空间。
    var statusHelp: String {
        var parts = ["\(store.aiConfig.provider.title) · \(store.aiConfig.model)"]
        if store.aiConfig.provider == .local {
            parts.append(localLLM.isServerRunning ? "本地服务运行中" : "本地服务未启动")
        } else {
            parts.append(store.aiHasAPIKey ? "Key 已保存在钥匙串" : "未配置 Key")
        }
        parts.append(store.aiConfig.includeImages ? "图片理解已开启" : "只发元数据")
        parts.append("记忆 \(store.aiConfig.historyRounds) 轮")
        if store.aiLastToolCount > 0 {
            parts.append("上一轮 \(store.aiLastToolCount) 个能力")
        }
        return parts.joined(separator: " · ")
    }

    /// 本地模型的服务状态：没起来时直接给一键启动，不用再去设置页找开关。
    @ViewBuilder
    var localServiceStatus: some View {
        if localLLM.isServerRunning {
            Text("服务运行中")
        } else if localLLM.stage.isBusy {
            Text("正在启动服务…")
        } else {
            Button("服务未启动 · 点此启动") {
                Task { await localLLM.startServerIfNeeded() }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.orange)
        }
    }

    func errorBanner(_ error: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 11, weight: .semibold))
            Text(error)
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.red)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.red.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    var voiceButton: some View {
        Button {
            if voice.isRecording {
                voice.stop()
                store.aiInput = voiceBase + voice.transcript
                return
            }
            guard voiceConsent else {
                showVoiceConsent = true
                return
            }
            startVoice()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: voice.isRecording ? "waveform" : "mic")
                    .font(.system(size: 11.5, weight: voice.isRecording ? .semibold : .regular))
                if !isCompact {
                    Text(voice.isRecording ? "停止" : "语音")
                        .font(.system(size: 11))
                }
            }
            .foregroundStyle(voice.isRecording ? Color.red : Color.secondary)
            .padding(.horizontal, isCompact ? 6 : 8)
            .padding(.vertical, 4)
            .background(voice.isRecording
                        ? Color.red.opacity(0.10)
                        : Color.primary.opacity(0.05),
                        in: Capsule())
        }
        .buttonStyle(.plain)
        .help(voice.isRecording ? "停止语音输入" : "语音输入（系统 Speech，优先端侧）")
    }

    func startVoice() {
        voiceBase = store.aiInput
        if !voiceBase.isEmpty, !voiceBase.hasSuffix(" ") { voiceBase += " " }
        Task { @MainActor in
            await voice.start()
            if let error = voice.error {
                store.showToast(error)
            }
        }
    }

    var imageToggleButton: some View {
        Button {
            store.aiConfig.includeImages.toggle()
            store.saveAIConfig()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: store.aiConfig.includeImages ? "photo.fill" : "photo")
                    .font(.system(size: 11.5))
                if !isCompact {
                    Text("图片")
                        .font(.system(size: 11))
                }
            }
            .foregroundStyle(store.aiConfig.includeImages ? Color.accentColor : Color.secondary)
            .padding(.horizontal, isCompact ? 6 : 8)
            .padding(.vertical, 4)
            .background(store.aiConfig.includeImages
                        ? Color.accentColor.opacity(0.10)
                        : Color.primary.opacity(0.05),
                        in: Capsule())
        }
        .buttonStyle(.plain)
        .help(store.aiConfig.includeImages
              ? "已开启图片理解：会发送压缩缩略图，点击关闭"
              : "开启图片理解：把选中/候选照片压成长边 1024 的 JPEG 发送")
    }

    /// 模型胶囊：点开可直接切换当前提供商的模型，不用跳到设置页。
    var modelChip: some View {
        Menu {
            if availableModels.isEmpty {
                Text(store.aiConfig.provider == .local ? "未检测到本地模型" : "先在设置里填写模型名")
            } else {
                ForEach(availableModels, id: \.self) { model in
                    Button {
                        selectAIModel(model)
                    } label: {
                        if model == store.aiConfig.model {
                            Label(model, systemImage: "checkmark")
                        } else {
                            Text(model)
                        }
                    }
                }
            }
            Divider()
            Menu("切换提供商") {
                ForEach(AIProvider.allCases) { provider in
                    Button {
                        store.updateAIProvider(provider)
                    } label: {
                        if provider == store.aiConfig.provider {
                            Label(provider.title, systemImage: "checkmark")
                        } else {
                            Text(provider.title)
                        }
                    }
                }
            }
            Button("模型与接口设置…") { openAIModelSettings() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "cpu")
                    .font(.system(size: 8.5))
                Text(store.aiConfig.model.isEmpty ? "未配置模型" : store.aiConfig.model)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: isCompact ? 92 : 160, alignment: .leading)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.05), in: Capsule())
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(store.aiIsResponding)
        .help("点击切换模型：\(store.aiConfig.provider.title) / \(store.aiConfig.model)")
    }

    /// 当前提供商可切换的模型：本地模型取运行时已安装列表，其它取预置常用模型。
    var availableModels: [String] {
        var models = store.aiConfig.provider == .local
            ? localLLM.installedModels
            : store.aiConfig.provider.models
        let current = store.aiConfig.model
        if !current.isEmpty, !models.contains(current) {
            models.insert(current, at: 0)
        }
        return models
    }

    func selectAIModel(_ model: String) {
        guard store.aiConfig.model != model else { return }
        store.aiConfig.model = model
        store.saveAIConfig()
    }

    func openAIModelSettings() {
        settingsTab = .assistant
        NSApp.activate(ignoringOtherApps: true)
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    /// 会话模式：快速 / 标准 / 深度，切换后立即持久化。
    var modeMenu: some View {
        Menu {
            ForEach(AIMode.allCases) { mode in
                Button {
                    store.aiConfig.mode = mode
                    store.saveAIConfig()
                } label: {
                    Label("\(mode.title) · \(mode.detail)",
                          systemImage: store.aiConfig.mode == mode ? "checkmark" : mode.symbol)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.aiConfig.mode.symbol)
                    .font(.system(size: 8.5))
                Text(store.aiConfig.mode.title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.accentColor.opacity(0.10), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("会话模式：\(store.aiConfig.mode.detail)")
    }

    /// 计划模式：多步任务先出步骤，确认后再执行。
    var planModeButton: some View {
        Button {
            store.toggleAIPlanMode()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.aiForcePlan ? "checklist.checked" : "checklist")
                    .font(.system(size: 8.5))
                Text("计划")
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(store.aiForcePlan ? Color.white : Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(store.aiForcePlan ? Color.accentColor : Color.primary.opacity(0.07),
                        in: Capsule())
        }
        .buttonStyle(.plain)
        .help(store.aiForcePlan
              ? "计划模式已开启：多步任务先生成步骤，确认后才执行"
              : "计划模式：多步任务先出步骤再执行")
    }

    var sendButton: some View {
        Button {
            if store.aiIsResponding {
                store.stopAIResponse()
            } else {
                resetHistoryNavigation()
                store.sendAIMessage()
            }
        } label: {
            Image(systemName: store.aiIsResponding ? "stop.fill" : "arrow.up")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(
                    LinearGradient(colors: [Color.accentColor,
                                            Color.accentColor.opacity(0.72)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: Circle()
                )
                .shadow(color: Color.accentColor.opacity(canSend || store.aiIsResponding ? 0.32 : 0),
                        radius: 7, y: 2)
                .opacity(canSend || store.aiIsResponding ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!canSend && !store.aiIsResponding)
        .help(store.aiIsResponding ? "停止生成" : "发送")
    }

    /// 对话开始后保留一条轻量示例条，方便继续操作。
    var quickCommands: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Image(systemName: "sparkle")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                ForEach(quickExamples, id: \.self) { example in
                    Button {
                        insert(example)
                    } label: {
                        Text(example)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.primary.opacity(0.75))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 1)
        }
    }

    var canSend: Bool {
        !store.aiInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !store.aiIsResponding
    }

    /// 输入框占位文案跟随当前模块，示例更贴近用户正在看的页面。
    var inputPlaceholder: String {
        if isTVContext { return "问点什么，例如：今晚有什么好看的" }
        if isCinemaContext { return "问点什么，例如：整理未识别的影片" }
        if isCatalogContext { return "问点什么，例如：今天网络资源有什么更新" }
        if isNetworkCinemaContext { return "问点什么，例如：播放上次没看完的" }
        return "问点什么，例如：把去年在上海的照片整理成相簿"
    }

    func insert(_ text: String) {
        store.aiInput = text
        resetHistoryNavigation()
        inputFocused = true
    }

    // MARK: - 输入框历史翻查

    /// 历史提问：新 → 旧，去空、去重，最多 50 条；来源是当前图库里的对话记录。
    var userQuestionHistory: [String] {
        AIInputHistory.collect(store.aiMessages.reversed()
            .filter { $0.role == .user }
            .map(\.text))
    }

    /// ↑：输入框为空时载入最近一条；已经在翻查时继续往更早走。
    func historyBack() -> KeyPress.Result {
        guard let text = inputHistory.back(history: userQuestionHistory,
                                           currentInput: store.aiInput) else { return .ignored }
        store.aiInput = text
        inputFocused = true
        return .handled
    }

    /// ↓：回到更新的一条；越过最新一条时还原翻查前的草稿。
    func historyForward() -> KeyPress.Result {
        guard let text = inputHistory.forward(history: userQuestionHistory) else { return .ignored }
        store.aiInput = text
        inputFocused = true
        return .handled
    }

    func resetHistoryNavigation() {
        inputHistory.reset()
    }

    func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        if animated {
            withAnimation(settings.motion.layout) {
                proxy.scrollTo("ai.bottom", anchor: .bottom)
            }
        } else {
            proxy.scrollTo("ai.bottom", anchor: .bottom)
        }
    }

    // MARK: - 尺寸

    /// 右下角的缩放把手：拖动改变面板大小，双击恢复默认。
    var resizeHandle: some View {
        Image(systemName: "arrow.down.right")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(.tertiary)
            .frame(width: 18, height: 18)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        let base = resizeBase ?? CGSize(width: panelWidth, height: panelHeight)
                        if resizeBase == nil { resizeBase = base }
                        let size = clampedPanelSize(CGSize(
                            width: base.width + value.translation.width,
                            height: base.height + value.translation.height))
                        panelWidth = Double(size.width)
                        panelHeight = Double(size.height)
                    }
                    .onEnded { _ in resizeBase = nil }
            )
            .onTapGesture(count: 2) { resetPanelSize() }
            .help("拖动调整面板大小，双击恢复默认")
    }

    /// 限制在屏幕可用区域内，避免拖出屏幕后下次打开看不见。
    func clampedPanelSize(_ size: CGSize) -> CGSize {
        let visible = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1440, height: 900)
        let minWidth = 680.0
        let minHeight = 560.0
        let maxWidth = max(minWidth, visible.width - 96)
        let maxHeight = max(minHeight, visible.height - 140)
        return CGSize(width: min(maxWidth, max(minWidth, size.width)),
                      height: min(maxHeight, max(minHeight, size.height)))
    }

    func resetPanelSize() {
        let size = clampedPanelSize(CGSize(width: 960, height: 820))
        withAnimation(settings.motion.layout) {
            panelWidth = Double(size.width)
            panelHeight = Double(size.height)
        }
    }


    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}
