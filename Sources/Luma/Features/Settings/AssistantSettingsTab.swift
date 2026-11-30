import SwiftUI
import AppKit

/// 设置 › AI 助手：只负责接入、启用与数据。
/// 回答深度、审批、工具、技能、连接器、MCP 与自动化都在独立的「助手设置」窗口里。
struct AssistantSettingsTab: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    @AppStorage("ai.surface.default") private var defaultSurface = "docked"
    @AppStorage("ai.surface.autoHide") private var autoHide = true
    @AppStorage(SettingsKeys.selectedTab) private var selectedTab: SettingsTab = .general

    @State private var keyInput = ""
    @State private var testing = false
    @State private var testOK = false
    @State private var testMessage: String?
    @State private var confirmClear = false
    /// 三段都可折叠，默认全部展开；折叠后标题右侧仍显示当前状态。
    @State private var setupExpanded = true
    @State private var enableExpanded = true
    @State private var dataExpanded = true
    /// 模型默认从常用里选；选「自定义…」才露出输入框。
    @State private var customModel = false
    /// 接口地址属于高级项，默认收起。
    @State private var showAdvanced = false

    private var mcp: MCPService { MCPService.shared }

    /// 设置页首屏只铺最常用的 8 个；其余走右侧下拉，避免一屏 18 个品牌。
    private static let commonProviders: [AIProvider] = [
        .openAI, .deepseek, .kimi, .qwen,
        .doubao, .anthropic, .gemini, .openRouter
    ]

    private var ready: Bool { store.aiConfigurationReady && store.aiHasAPIKey }

    private var provider: AIProvider { store.aiConfig.provider }

    private var headerHint: String {
        if !provider.requiresAPIKey { return "使用本地模型，数据不出本机。" }
        return ready ? "已就绪，可在任意页面用 ✨ 提问或操作图库。" : "填写模型与 API Key 后可用。"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerCard

                collapsibleSection(index: 1,
                                   title: "接入",
                                   icon: "bolt.horizontal.fill",
                                   note: "先接上模型",
                                   summary: ready ? "\(provider.title) · \(store.aiConfig.model)" : "待配置",
                                   isExpanded: $setupExpanded) {
                    card {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("提供商")
                                    .font(.system(size: 12, weight: .medium))
                                Text("常用在线服务，统一走 OpenAI 兼容协议")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                Picker("", selection: providerBinding) {
                                    ForEach(AIProvider.allCases) { item in
                                        Text(item.title).tag(item)
                                    }
                                }
                                .labelsHidden()
                                .pickerStyle(.menu)
                                .frame(width: 128)
                            }
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 4),
                                      alignment: .leading,
                                      spacing: 8) {
                                ForEach(Self.commonProviders) { item in
                                    ProviderBrandTile(provider: item,
                                                      selected: provider == item) {
                                        providerBinding.wrappedValue = item
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)

                        divider

                        row("cpu", "模型", provider.models.isEmpty ? "填写模型名" : "从常用里选，或自定义") {
                            HStack(spacing: 6) {
                                if showCustomModel {
                                    TextField("模型名称", text: binding(\.model))
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 168)
                                    if !provider.models.isEmpty {
                                        Button("选常用") {
                                            customModel = false
                                            if let first = provider.models.first { setModel(first) }
                                        }
                                        .controlSize(.small)
                                    }
                                } else {
                                    Picker("", selection: modelSelection) {
                                        ForEach(provider.models, id: \.self) { name in
                                            Text(name).tag(name)
                                        }
                                        Text("自定义…").tag("__custom__")
                                    }
                                    .labelsHidden()
                                    .pickerStyle(.menu)
                                    .frame(width: 186)
                                }
                            }
                        }

                        divider

                        row("link", "接口地址",
                            provider == .custom || provider == .local
                                ? "需要自己填写"
                                : "已自动填好，一般不用改") {
                            Button(showAdvanced ? "收起" : "高级") {
                                withAnimation(.easeInOut(duration: 0.16)) { showAdvanced.toggle() }
                            }
                            .controlSize(.small)
                        }

                        if showAdvanced {
                            HStack(spacing: 8) {
                                TextField("https://…", text: binding(\.baseURL))
                                    .textFieldStyle(.roundedBorder)
                                Button("恢复默认") { set(\.baseURL, provider.defaultBaseURL) }
                                    .controlSize(.small)
                            }
                            .padding(.horizontal, 12)
                            .padding(.bottom, 9)
                        }

                        if provider.requiresAPIKey {
                            divider
                            row("key.fill",
                                "API Key",
                                store.aiHasAPIKey ? "已保存到钥匙串" : "未配置") {
                                HStack(spacing: 6) {
                                    SecureField("粘贴 Key", text: $keyInput)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 118)
                                    Button("保存") {
                                        store.saveAIAPIKey(keyInput)
                                        store.showToast("已保存 \(provider.title) 的 API Key")
                                    }
                                    .controlSize(.small)
                                    .disabled(keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                    Button("清除") {
                                        store.saveAIAPIKey("")
                                        keyInput = ""
                                        store.showToast("已清除 API Key")
                                    }
                                    .controlSize(.small)
                                    .disabled(!store.aiHasAPIKey)
                                }
                            }
                        }

                        divider

                        row("bolt.horizontal.circle", "连接测试") {
                            HStack(spacing: 8) {
                                if let testMessage {
                                    Text(testMessage)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(testOK ? Color.green : Color.red)
                                        .lineLimit(1)
                                        .frame(maxWidth: 150, alignment: .trailing)
                                }
                                Button(testing ? "测试中…" : "测试") { runTest() }
                                    .controlSize(.small)
                                    .disabled(testing || !store.aiHasAPIKey)
                            }
                        }
                    }
                    providerNote
                }

                collapsibleSection(index: 2,
                                   title: "启用",
                                   icon: "switch.2",
                                   note: "从哪里出现",
                                   summary: enableSummary,
                                   isExpanded: $enableExpanded) {
                    card {
                        row("rectangle.righthalf.inset.filled", "默认呈现") {
                            Picker("", selection: $defaultSurface) {
                                Text("并排").tag("docked")
                                Text("叠放").tag("overlay")
                                Text("浮窗").tag("floating")
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(width: 176)
                        }

                        divider

                        row("rectangle.trailinghalf.inset.filled",
                            "沉浸时自动让位",
                            "看图 / 播放时收起侧栏") {
                            Toggle("", isOn: $autoHide)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                        }

                        divider

                        row("sparkles", "现在打开", "同一段对话，随时换形态") {
                            HStack(spacing: 6) {
                                ForEach(AISurfaceMode.presentations) { mode in
                                    Button(mode.title) { store.selectAISurface(mode) }
                                        .controlSize(.small)
                                }
                            }
                        }

                        divider

                        row("slider.horizontal.3",
                            "行为与能力",
                            "回答深度、审批、工具、技能与自动化") {
                            Button("打开助手设置") {
                                openWindow(id: "ai-settings")
                            }
                            .controlSize(.small)
                        }
                    }
                    Text("系统设置只负责接入与启用；回答深度、审批、工具、技能、连接器、MCP 与自动化都在「助手设置」窗口里。")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 30)
                }

                collapsibleSection(index: 3,
                                   title: "数据",
                                   icon: "externaldrive",
                                   note: "随图库保存",
                                   summary: dataSummary,
                                   isExpanded: $dataExpanded) {
                    card {
                        row("bubble.left.and.bubble.right", "对话记录", "随当前图库保存") {
                            HStack(spacing: 6) {
                                Text("\(store.aiMessages.count) 条")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Button("清空…") { confirmClear = true }
                                    .controlSize(.small)
                                    .disabled(store.aiMessages.isEmpty)
                            }
                        }

                        divider

                        row("shippingbox", "成果物", "相簿、片单、报告与回忆影片") {
                            HStack(spacing: 6) {
                                Text("\(store.aiArtifactLibrary.count) 个")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Button("打开") {
                                    store.expandAISurface()
                                    store.showAIArtifactSheet = true
                                }
                                .controlSize(.small)
                            }
                        }

                        divider

                        row("brain.head.profile", "长期记忆", "跨对话保留的偏好") {
                            HStack(spacing: 6) {
                                Text("\(store.aiMemories.count) 条")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Button("管理") {
                                    store.expandAISurface()
                                    store.showAIMemorySheet = true
                                }
                                .controlSize(.small)
                            }
                        }

                        divider

                        row("clock.arrow.circlepath", "定时任务", "到点跑只读任务") {
                            HStack(spacing: 6) {
                                Text("\(store.aiSchedules.count) 条")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                Button("管理") {
                                    store.expandAISurface()
                                    store.showAIScheduleSheet = true
                                }
                                .controlSize(.small)
                            }
                        }

                        divider

                        row("point.3.connected.trianglepath.dotted", "MCP 配置", "ai/mcp.json") {
                            HStack(spacing: 6) {
                                Text(mcp.status)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(mcp.serverCount > 0 ? Color.green : Color.secondary)
                                    .lineLimit(1)
                                    .frame(maxWidth: 120, alignment: .trailing)
                                Button("查看") { revealMCPConfig() }
                                    .controlSize(.small)
                            }
                        }
                    }
                    Text("对话、成果物、记忆与定时任务都随当前图库保存；换图库不会带走这些记录。")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 30)
                }

                Text("写操作会先确认；不会永久删除或编辑原图。行为与能力在「助手设置」里配置；端侧标签与 OCR 由「本地模型」页提供。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .onAppear {
            syncKeyInput()
            showAdvanced = needsManualEndpoint(provider)
        }
        .onChange(of: store.aiConfig.provider) { _, newValue in
            syncKeyInput()
            customModel = false
            showAdvanced = needsManualEndpoint(newValue)
        }
        .confirmationDialog("清空当前图库的对话记录？",
                            isPresented: $confirmClear,
                            titleVisibility: .visible) {
            Button("清空对话", role: .destructive) { store.clearAIConversation() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只删除对话，不影响照片与设置。该操作不可撤销。")
        }
    }

    // MARK: - 顶部身份卡

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(LinearGradient(colors: [LumaBrand.violet, LumaBrand.cyan.opacity(0.72)],
                                             startPoint: .topLeading,
                                             endPoint: .bottomTrailing))
                    Image(systemName: "sparkles")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.white)
                }
                .frame(width: 56, height: 56)
                .shadow(color: LumaBrand.violet.opacity(0.32), radius: 11, y: 4)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text("智能助手")
                            .font(.system(size: 17, weight: .bold))
                        statusTag(icon: ready ? "checkmark.circle.fill" : "exclamationmark.circle.fill",
                                  text: ready ? "已就绪" : "待配置")
                    }
                    HStack(spacing: 5) {
                        Image(systemName: "cpu")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(provider.title)
                            .font(.system(size: 11.5, weight: .medium))
                        Text(store.aiConfig.model)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(headerHint)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                Button("打开助手") { store.presentAIWorkspace() }
                    .controlSize(.small)
            }

            HStack(spacing: 6) {
                chip("rectangle.righthalf.inset.filled", surfaceTitle)
                chip("checkmark.shield", store.aiConfig.approval.title)
                chip("brain.head.profile", "\(store.aiConfig.historyRounds) 轮记忆")
                chip("shippingbox", "\(AICapabilityCatalog.capabilities.count) 个能力 · \(AICommandRegistry.actions.count) 个动作")
            }
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(colors: [LumaBrand.violet.opacity(0.15),
                                              Color.accentColor.opacity(0.07),
                                              Color.clear],
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.07), radius: 14, y: 5)
    }

    private var surfaceTitle: String {
        switch defaultSurface {
        case "overlay": return "叠放"
        case "floating": return "浮窗"
        default: return "并排"
        }
    }

    // MARK: - 区块与行

    private var enableSummary: String {
        "\(surfaceTitle) · \(autoHide ? "自动让位" : "不自动让位")"
    }

    private var dataSummary: String {
        "\(store.aiMessages.count) 条对话 · \(store.aiArtifactLibrary.count) 个成果物"
    }

    /// 三段共用：编号 + 图标 + 标题 + 状态摘要 + 折叠箭头；默认展开。
    private func collapsibleSection<Content: View>(index: Int,
                                                   title: String,
                                                   icon: String,
                                                   note: String,
                                                   summary: String,
                                                   isExpanded: Binding<Bool>,
                                                   @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    isExpanded.wrappedValue.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.accentColor.opacity(0.12))
                        Image(systemName: icon)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .frame(width: 22, height: 22)
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(String(format: "%02d", index))
                        .font(.system(size: 11.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                        .padding(.top, 0.5)
                    Spacer(minLength: 6)
                    Text(note)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Text(summary)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Image(systemName: isExpanded.wrappedValue ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isExpanded.wrappedValue { content() }
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            }
    }

    private func row<Trailing: View>(_ icon: String,
                                     _ title: String,
                                     _ subtitle: String? = nil,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28, height: 28)
                .background(Color.accentColor.opacity(0.09),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var divider: some View {
        Divider().padding(.leading, 50)
    }

    private func chip(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(Color.accentColor)
            Text(text)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }

    private func statusTag(icon: String, text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .bold))
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private var providerNote: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let hint = providerHint {
                Text(hint)
            }
            if provider != .local {
                HStack(spacing: 6) {
                    Text("也可以完全本地运行：在「本机语言模型」页配置 Ollama / LM Studio。")
                    Button("去配置") { selectedTab = .llm }
                        .buttonStyle(.link)
                }
            }
        }
        .font(.system(size: 10))
        .foregroundStyle(.tertiary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, 30)
    }

    private var providerHint: String? {
        switch provider {
        case .doubao: return "豆包填控制台创建的推理接入点 ID（ep-…）。"
        case .openRouter: return "模型名使用「提供方/模型」，如 anthropic/claude-sonnet-4。"
        case .anthropic: return "通过 Anthropic 的 OpenAI 兼容接口调用，模型名如 claude-sonnet-4-6。"
        case .custom: return "任意 OpenAI 兼容服务：自建网关、LiteLLM、One API / New API。"
        case .local: return "本地模型需要先在「本地模型」页检测运行时或填写模型名；数据不出本机。"
        default: return provider.supportsVisionHint
        }
    }

    // MARK: - 绑定与动作

    private func needsManualEndpoint(_ provider: AIProvider) -> Bool {
        provider == .custom || provider == .local
    }

    /// 常用列表为空、当前模型不在列表、或用户主动选「自定义…」时露出输入框。
    private var showCustomModel: Bool {
        customModel || provider.models.isEmpty || !provider.models.contains(store.aiConfig.model)
    }

    private var modelSelection: Binding<String> {
        Binding(get: {
            provider.models.contains(store.aiConfig.model) ? store.aiConfig.model : "__custom__"
        }, set: { value in
            if value == "__custom__" {
                customModel = true
            } else {
                customModel = false
                setModel(value)
            }
        })
    }

    private var providerBinding: Binding<AIProvider> {
        Binding(get: { store.aiConfig.provider },
                set: { newValue in
                    store.updateAIProvider(newValue)
                    syncKeyInput()
                })
    }

    private func binding<T>(_ keyPath: WritableKeyPath<AIConfig, T>) -> Binding<T> {
        Binding(get: { store.aiConfig[keyPath: keyPath] },
                set: { value in
                    store.aiConfig[keyPath: keyPath] = value
                    store.saveAIConfig()
                })
    }

    private func set<T>(_ keyPath: WritableKeyPath<AIConfig, T>, _ value: T) {
        store.aiConfig[keyPath: keyPath] = value
        store.saveAIConfig()
    }

    private func setModel(_ name: String) {
        set(\.model, name)
    }

    private func syncKeyInput() {
        keyInput = AIKeychain.key(for: store.aiConfig.provider)
        testMessage = nil
    }

    private func runTest() {
        testing = true
        testMessage = nil
        Task { @MainActor in
            let (ok, message) = await store.testAIConnection()
            testOK = ok
            testMessage = message
            testing = false
        }
    }

    private func revealMCPConfig() {
        let url = MCPService.shared.configURL
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }
}

/// 提供商品牌卡：品牌色图标 + 名称，选中时强调色描边。
private struct ProviderBrandTile: View {
    let provider: AIProvider
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(provider.brandTint.opacity(0.16))
                    Image(systemName: provider.brandGlyph)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(provider.brandTint)
                }
                .frame(width: 22, height: 22)
                Text(provider.brandShortName)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .frame(height: 32)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.035))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.07),
                                  lineWidth: 0.9)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private extension AIProvider {
    var brandShortName: String {
        switch self {
        case .openAI: return "OpenAI"
        case .deepseek: return "DeepSeek"
        case .kimi: return "Kimi"
        case .qwen: return "通义千问"
        case .doubao: return "豆包"
        case .anthropic: return "Claude"
        case .gemini: return "Gemini"
        case .openRouter: return "OpenRouter"
        case .glm: return "智谱 GLM"
        case .xai: return "Grok"
        case .groq: return "Groq"
        case .mistral: return "Mistral"
        case .siliconFlow: return "硅基流动"
        case .hunyuan: return "混元"
        case .spark: return "星火"
        case .stepFun: return "阶跃"
        case .local: return "本地模型"
        case .custom: return "自定义"
        }
    }

    var brandGlyph: String {
        switch self {
        case .openAI: return "hexagon"
        case .deepseek: return "waveform.path.ecg"
        case .kimi: return "moon.stars"
        case .qwen: return "cloud"
        case .doubao: return "flame"
        case .anthropic: return "a.circle"
        case .gemini: return "sparkle"
        case .openRouter: return "arrow.triangle.branch"
        case .glm: return "circle.hexagongrid"
        case .xai: return "xmark.circle"
        case .groq: return "bolt.horizontal"
        case .mistral: return "wind"
        case .siliconFlow: return "square.stack.3d.up"
        case .hunyuan: return "circle.grid.cross"
        case .spark: return "sparkles"
        case .stepFun: return "stairs"
        case .local: return "desktopcomputer"
        case .custom: return "slider.horizontal.3"
        }
    }

    var brandTint: Color {
        switch self {
        case .openAI: return Color(red: 0.06, green: 0.63, blue: 0.50)
        case .deepseek: return Color(red: 0.30, green: 0.42, blue: 0.96)
        case .kimi: return Color(red: 0.18, green: 0.20, blue: 0.26)
        case .qwen: return Color(red: 0.42, green: 0.30, blue: 0.95)
        case .doubao: return Color(red: 0.98, green: 0.42, blue: 0.32)
        case .anthropic: return Color(red: 0.83, green: 0.52, blue: 0.34)
        case .gemini: return Color(red: 0.36, green: 0.45, blue: 0.98)
        case .openRouter: return Color(red: 0.45, green: 0.36, blue: 0.90)
        case .xai: return Color(red: 0.20, green: 0.22, blue: 0.26)
        case .groq: return Color(red: 0.95, green: 0.43, blue: 0.20)
        case .mistral: return Color(red: 0.96, green: 0.55, blue: 0.16)
        case .local: return Color(red: 0.35, green: 0.62, blue: 0.90)
        default: return Color.accentColor
        }
    }
}
