import SwiftUI
import AppKit

/// 助手的四种外壳：浮窗卡片（sheet）、并排侧栏（inspector）、叠放侧栏（overlay）、工作台整页（workspace）。
/// 共用同一套对话与工具，只有尺寸与顶部操作按钮不同。
enum AIAssistantPresentation {
    case sheet
    case inspector
    case overlay
    case workspace

    /// 并排 / 叠放 / 工作台都能再展开成浮窗；浮窗自己不再重复这个按钮。
    var showsExpandAction: Bool { self != .sheet }
}

/// 智能助手面板：问答、图片理解、检索建议与图库工具操作。
struct AIAssistantView: View {
    var presentation: AIAssistantPresentation = .sheet
    /// 宿主注入：展开 / 关闭 / 收进侧栏时由宿主统一收尾。
    var onClose: (() -> Void)? = nil
    var onExpand: (() -> Void)? = nil
    var onCollapse: (() -> Void)? = nil
    /// 由宿主决定尺寸（浮窗）：视图铺满容器，不再用 AppStorage 里的固定宽高。
    var fillContainer = false
    @Environment(LibraryStore.self) var store
    @Environment(AppSettings.self) var settings
    @Environment(\.dismiss) var dismiss
    @Environment(\.openWindow) var openWindow
    /// 未配置模型 / Key 失效时，直接把用户送到设置里的「AI 助手」页。
    @Environment(\.openSettings) var openSettings
    /// 本地模型状态：服务被关掉或重启后没起来时，底栏直接给一键启动。
    @ObservedObject var localLLM = LocalLLMRuntime.shared
    /// 语音输入：系统 Speech 转文字，优先端侧。
    @ObservedObject var voice = AIVoiceInput.shared
    @AppStorage("ai.voice.consent") var voiceConsent = false
    /// 设置窗口分页：模型菜单里的「更多设置」直接落到助手页。
    @AppStorage(SettingsKeys.selectedTab) var settingsTab: SettingsTab = .general
    @State var showVoiceConsent = false
    @State var voiceBase = ""
    /// 输入 @ 时的候选查询：nil 表示选择器收起。
    @State var mentionQuery: String?
    /// 输入框历史提问翻查：规则在 `AIInputHistory`，这里只存翻查状态。
    @State var inputHistory = AIInputHistory()

    @FocusState var inputFocused: Bool
    /// 主动追问卡的自由输入。
    @State var questionDraft = ""
    /// 追问选项的悬停态：只影响高亮，不改变选择。
    @State var hoveredQuestionOption: String?
    @FocusState var questionFocused: Bool
    @State var showClearConfirm = false
    @State var hoveredID: String?
    @State var appeared = false
    /// 鼠标所在的对话消息：显示复制按钮等轻量操作。
    @State var hoveredMessageID: UUID?
    /// 刚复制的消息：复制按钮短暂变成「已复制」。
    @State var copiedMessageID: UUID?
    /// 折叠起来的执行轨迹分组。
    @State var collapsedActionGroups: Set<String> = []
    /// 手动展开的执行轨迹：默认超过 4 步先折叠，点开才展开。
    @State var expandedActionGroups: Set<String> = []
    /// 展开全文的长指令：默认折成前几行，避免一条消息占满整屏。
    @State var expandedUserMessages: Set<UUID> = []
    /// 展开某条回答里的计划摘要。
    @State var expandedPlans: Set<UUID> = []
    /// 滚动位置：底部锚点在滚动坐标系里的 maxY，以及对话区可视高度。
    @State var aiBottomY: CGFloat = 0
    @State var aiViewportHeight: CGFloat = 0
    /// 上一次贴底时看到的最后一条消息数：用来算「回到最新 · N 条」。
    @State var aiSeenMessageCount = 0
    /// 长会话只完整渲染最近 3 轮；点「更早」再展开。
    @State var showAllTurns = false
    /// 本轮开始的时刻：运行状态里显示已用时。
    @State var thinkingStartedAt = Date()
    /// 面板尺寸：默认更大，支持拖右下角缩放，并随图库/设备记住上次大小。
    @AppStorage("ai.panel.width") var panelWidth = 960.0
    @AppStorage("ai.panel.height") var panelHeight = 820.0
    /// 实际可用宽度：叠放 / 并排 / 浮窗都按容器真实宽度排版，避免窄栏误用浮窗宽度。
    @State var containerWidth: CGFloat = 0
    /// 拖动缩放时的起始尺寸，保证跟手。
    @State var resizeBase: CGSize?

    /// 能力领域：与 45 个动作的 domain 对齐，首页按领域展示，当前页面排在最前。
    struct CapabilityDomain: Identifiable {
        let id: String
        let icon: String
        let title: String
        let tagline: String
        /// 这一域的动作数：直接取动作注册表，不手写；只读领域为 nil。
        let actionCount: Int?
        /// 面向用户的能力名，不暴露工具名。
        let abilities: [String]
        /// 点一下就能填进输入框的示例。
        let examples: [String]
    }

    /// 深度场景：把多个工具组合成一件事，而不只是单步操作。
    struct DeepScenario: Identifiable {
        let id: String
        let icon: String
        let title: String
        let detail: String
        let prompt: String
    }

    /// 首页主推案例：直接对应真实可执行的操作。
    struct CaseCard: Identifiable {
        let id: String
        let icon: String
        let title: String
        let detail: String
        let prompt: String
    }

    /// 回答后的轻量推荐：只给只读或可回退的下一步。
    struct FollowUp: Identifiable {
        let id: String
        let icon: String
        let title: String
        let prompt: String
    }

    let libraryCases: [CaseCard] = [
        CaseCard(id: "album", icon: "calendar.badge.clock",
                 title: "按时间地点建相簿",
                 detail: "从拍摄时间与地点里找出去年在上海的照片，一次归组。",
                 prompt: "把去年在上海拍的照片按月份整理成相簿"),
        CaseCard(id: "rate", icon: "star.leadinghalf.filled",
                 title: "批量评级与标记",
                 detail: "给一组照片打星级、留用旗标与色标，方便后续筛选。",
                 prompt: "把选中的照片设为 4 星，标记留用，并加绿色色标"),
        CaseCard(id: "keywords", icon: "tag",
                 title: "关键词与标题",
                 detail: "补齐关键词、删掉错词、批量改标题，让后续检索更准。",
                 prompt: "给选中的照片加上「旅行」「海边」关键词，并把这几条视频的标题统一一下"),
        CaseCard(id: "process", icon: "wand.and.stars",
                 title: "压缩与美化",
                 detail: "按质量或长边压缩、生成美化副本，原图与备份都保留。",
                 prompt: "把选中的照片无损压缩，再给这 5 张生成美化副本")
    ]

    let cinemaCases: [CaseCard] = [
        CaseCard(id: "cinema-match", icon: "wand.and.stars",
                 title: "整理未识别影片",
                 detail: "读取目录树、按文件名分组，再批量搜索候选并写回。",
                 prompt: "整理当前影院里未识别的影片，先按季集分组再匹配"),
        CaseCard(id: "cinema-resume", icon: "play.circle",
                 title: "继续上次没看完的",
                 detail: "从观看记录里挑最近一条，自动接上进度播放。",
                 prompt: "继续播放上次没看完的"),
        CaseCard(id: "cinema-collection", icon: "star.square.on.square",
                 title: "收藏、片单与活动",
                 detail: "查看收藏、片单和最近活动，挑一部接着看。",
                 prompt: "我收藏了哪些电影？按最近看过排序列出来"),
        CaseCard(id: "cinema-skip", icon: "forward.end",
                 title: "跳过片头与进度",
                 detail: "为剧集设置跳过片头的秒数，或重置某一集的观看进度。",
                 prompt: "把这部剧设为跳过片头 90 秒")
    ]

    let catalogCases: [CaseCard] = [
        CaseCard(id: "catalog-update", icon: "sparkles.tv",
                 title: "今天的更新",
                 detail: "读取更新日历里今天新增的条目，直接播放或加入稍后看。",
                 prompt: "今天网络资源有什么更新？把前三个加入稍后看"),
        CaseCard(id: "catalog-search", icon: "magnifyingglass",
                 title: "跨源搜索",
                 detail: "在全部已启用站点里搜番号、标题或演员。",
                 prompt: "在所有已启用的源里搜一下「沙丘」"),
        CaseCard(id: "catalog-watchlist", icon: "bookmark",
                 title: "稍后看与追更",
                 detail: "把想看的放进稍后看，并跟住关注人物的更新。",
                 prompt: "把今天新片加入稍后看，再列出我追更的人物"),
        CaseCard(id: "catalog-browse", icon: "square.grid.2x2",
                 title: "逛逛站点分类",
                 detail: "浏览某个源的全部分类，找到图集、专题或短剧。",
                 prompt: "打开第一个网络资源的图集分类，看看最新几套")
    ]

    let networkCinemaCases: [CaseCard] = [
        CaseCard(id: "ncinema-resume", icon: "play.circle",
                 title: "继续上次没看完的",
                 detail: "聚合各源的续看记录，接着上次的进度播放。",
                 prompt: "播放网络影院里上次没看完的那部"),
        CaseCard(id: "ncinema-search", icon: "film.stack",
                 title: "找一部电影",
                 detail: "跨影视源搜索，同名会聚合成多个来源。",
                 prompt: "搜索并播放《流浪地球 2》"),
        CaseCard(id: "ncinema-history", icon: "clock.arrow.circlepath",
                 title: "最近看过什么",
                 detail: "汇总各源的观看记录，按时间排序。",
                 prompt: "我最近在网络影院看了什么？"),
        CaseCard(id: "ncinema-sources", icon: "antenna.radiowaves.left.and.right",
                 title: "都有哪些影视源",
                 detail: "列出已接入的影视源和各自的片库规模。",
                 prompt: "列出网络影院的源和各自的片库规模")
    ]

    let tvCases: [CaseCard] = [
        CaseCard(id: "tv-tonight", icon: "moon.stars.fill",
                 title: "今晚看什么",
                 detail: "按节目单挑今晚的频道与黄金时段节目。",
                 prompt: "今晚有什么好看的？帮我挑几个频道"),
        CaseCard(id: "tv-play", icon: "tv",
                 title: "直接播放频道",
                 detail: "说出频道名即可开播，也可以查节目单或回看。",
                 prompt: "播放 CCTV-1，并看看今晚的节目单"),
        CaseCard(id: "tv-guide", icon: "calendar.badge.clock",
                 title: "查节目单",
                 detail: "按频道与时段查节目，挑一个正在播的节目。",
                 prompt: "看看 CCTV-1 今晚 8 点播什么"),
        CaseCard(id: "tv-favorite", icon: "star",
                 title: "收藏与切台",
                 detail: "收藏常看的频道，或在电视页之间快速切换。",
                 prompt: "收藏这个频道，然后回到电视首页")
    ]

    /// 首页主推案例跟随当前模块，避免在影院页还推荐「压缩照片」。

    /// 深度场景：都由真实工具组合完成，点一下即可执行。
    let deepScenarios: [DeepScenario] = [
        DeepScenario(id: "insights", icon: "chart.bar.doc.horizontal",
                     title: "图库画像",
                     detail: "按年份、机型、地点与未整理比例拆解图库，看清自己的拍摄习惯。",
                     prompt: "分析一下我的图库：哪年拍得最多、常用什么设备、还有多少没整理"),
        DeepScenario(id: "health", icon: "stethoscope",
                     title: "图库体检与清理",
                     detail: "模糊照、相似连拍、过大视频一次列出，并算出能释放多少空间。",
                     prompt: "做一次图库体检，看看重复、模糊和过大的视频能清理多少空间"),
        DeepScenario(id: "trip", icon: "airplane",
                     title: "旅行与回忆",
                     detail: "从时间与 GPS 识别旅行，还能把某次旅行播成回忆影片。",
                     prompt: "我去过哪些旅行？把最近一次播成回忆影片"),
        DeepScenario(id: "digest", icon: "newspaper",
                     title: "今日日报",
                     detail: "新资源、追更、跨端续看与今晚电视节目合成一份可执行的日报。",
                     prompt: "给我今天的日报：新资源、没看完的、今晚有什么节目"),
        DeepScenario(id: "resume", icon: "play.rectangle.on.rectangle",
                     title: "跨端续看",
                     detail: "本地影院、网盘、网络影院与网络资源的进度一起汇总，接着看。",
                     prompt: "我还有哪些没看完？按最近观看时间排一下"),
        DeepScenario(id: "cinema-health", icon: "film.stack",
                     title: "影院体检",
                     detail: "未识别视频、缺海报与剧集集数一目了然，再决定怎么批量整理。",
                     prompt: "看看影院整理得怎么样，还有多少没识别、哪些缺海报")
    ]

    var body: some View {
        @Bindable var store = store
        ZStack {
            backdrop
            VStack(spacing: 0) {
                header
                divider
                messageList
                divider
                composer
            }
        }
        .frame(width: (isInspector || fillContainer) ? nil : CGFloat(panelWidth),
               height: (isInspector || fillContainer) ? nil : CGFloat(panelHeight))
        .frame(maxWidth: (isInspector || fillContainer) ? .infinity : nil,
               maxHeight: (isInspector || fillContainer) ? .infinity : nil)
        .background {
            GeometryReader { proxy in
                Color.clear
                    .onAppear { containerWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in
                        containerWidth = width
                    }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !isInspector, !fillContainer {
                resizeHandle
                    .padding(5)
            }
        }
        .overlay {
            if let request = store.aiPendingApproval {
                aiApprovalOverlay(request)
                    .transition(.opacity)
                    .zIndex(20)
            }
        }
        .overlay {
            if let question = store.aiPendingQuestion {
                aiQuestionOverlay(question)
                    .transition(.opacity)
                    .zIndex(21)
            }
        }
        .sheet(isPresented: $store.showAIMemorySheet) {
            AIMemorySheet()
                .environment(store)
                .environment(settings)
        }
        .sheet(isPresented: $store.showAISkillsSheet) {
            AISkillsSheet()
                .environment(store)
                .environment(settings)
        }
        .sheet(isPresented: $store.showAIScheduleSheet) {
            AIScheduleSheet()
                .environment(store)
                .environment(settings)
        }
        .sheet(isPresented: $store.showAIArtifactSheet) {
            AIArtifactSheet()
                .environment(store)
                .environment(settings)
        }
        .tint(settings.accentColor)
        .accentColor(settings.accentColor)
        .confirmationDialog("使用语音输入？", isPresented: $showVoiceConsent) {
            Button("继续") {
                voiceConsent = true
                startVoice()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("语音识别使用系统 Speech，优先在本机处理；设备或语种不支持时可能使用系统在线识别。只在你点击麦克风时录音。")
        }
        .confirmationDialog("开始新对话？", isPresented: $showClearConfirm) {
            Button("新对话", role: .destructive) {
                store.clearAIConversation()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前对话会从图库中清除，清空后无法恢复。")
        }
        .onAppear {
            inputFocused = true
            store.refreshAIContextCapsules()
            if !isInspector {
                let size = clampedPanelSize(CGSize(width: panelWidth, height: panelHeight))
                if size.width != CGFloat(panelWidth) { panelWidth = Double(size.width) }
                if size.height != CGFloat(panelHeight) { panelHeight = Double(size.height) }
            }
            withAnimation(settings.motion.overlay) { appeared = true }
        }
        .onChange(of: store.aiIsResponding) { _, responding in
            if responding { thinkingStartedAt = Date() }
        }
        .onChange(of: store.aiFocusRequest) { _, _ in
            inputFocused = true
        }
        .onChange(of: store.sidebarItem) { _, _ in
            store.refreshAIContextCapsules()
        }
        .onChange(of: store.selection.count) { _, _ in
            store.refreshAIContextCapsules()
        }
        .onChange(of: store.searchText) { _, _ in
            store.refreshAIContextCapsules()
        }
        .onChange(of: voice.transcript) { _, text in
            guard voice.isRecording || !text.isEmpty else { return }
            store.aiInput = voiceBase + text
        }
    }

    // MARK: - 背景

    var backdrop: some View {
        Group {
            if isInspector {
                // 并排侧栏不自己铺底：直接露出窗口那一层环境光，与左侧内容连成一片。
                // 之前这里叠了强调色渐变 + 更深的窗口色，面板看起来像贴上去的一块。
                Color.clear
            } else {
                // 浮窗 / 工作台是独立表面，只需要一层跟随深浅色的窗口底，不再额外染色。
                Color.lumaWindowBackground
            }
        }
        .ignoresSafeArea()
    }

    var divider: some View {
        Divider().opacity(0.55)
    }

    // MARK: - 顶部


    func badge(_ text: String, icon: String? = nil, accent: Bool = false) -> some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.system(size: 9.5, weight: .medium))
            }
            Text(text).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(accent ? Color.accentColor : Color.primary.opacity(0.72))
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(accent ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.06),
                    in: Capsule())
    }

    // MARK: - 消息

    var messageList: some View {
        let turns = chatTurns
        let hiddenCount = (!showAllTurns && turns.count > 4) ? turns.count - 3 : 0
        return GeometryReader { outer in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: isInspector ? 18 : 24) {
                        if store.aiMessages.isEmpty {
                            welcome
                                .id("ai.top")
                        }
                        if hiddenCount > 0 {
                            earlierTurnsButton(hiddenCount)
                        }
                        ForEach(Array(turns.enumerated()).suffix(from: hiddenCount),
                                id: \.element.id) { offset, turn in
                            conversationTurn(
                                turn,
                                showDay: offset == hiddenCount
                                    || offset == 0
                                    || !Calendar.current.isDate(turn.dayStart,
                                                                inSameDayAs: turns[offset - 1].dayStart)
                            )
                            .id(turn.id)
                        }
                        if store.aiIsResponding {
                            if store.aiStreamingText.isEmpty {
                                thinkingRow
                            } else {
                                liveStreamingRow
                            }
                        }
                        // 滚到底用的锚点：执行轨迹与回复交错时也能稳定滚到最新内容。
                        Color.clear
                            .frame(height: 1)
                            .background(
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: AIBottomPreferenceKey.self,
                                        value: geometry.frame(in: .named("aiScroll")).maxY
                                    )
                                }
                            )
                            .id("ai.bottom")
                    }
                    .frame(maxWidth: contentColumnWidth, alignment: .leading)
                    .padding(.horizontal, isCompact ? 12 : 22)
                    .padding(.vertical, isCompact ? 14 : 20)
                    .frame(maxWidth: .infinity)
                }
                // 空对话 ↔ 对话切换时重建滚动视图：新对话从欢迎页顶部开始，不继承上一段的滚动位置。
                .id(store.aiMessages.isEmpty ? "ai.scroll.empty" : "ai.scroll.chat")
                .coordinateSpace(name: "aiScroll")
                .onPreferenceChange(AIBottomPreferenceKey.self) { value in
                    aiBottomY = value
                    if value - aiViewportHeight < 80 {
                        aiSeenMessageCount = store.aiMessages.count
                    }
                }
                .onChange(of: store.aiMessages.count) { _, _ in
                    // 贴底才跟随；用户已经上滑时不抢滚动，只把差值留给「回到最新」。
                    // 空对话是欢迎页，必须留在顶部，不能被当成「滚到底」。
                    guard !store.aiMessages.isEmpty else { return }
                    if aiIsNearBottom {
                        scrollToBottom(proxy)
                    }
                }
                .onChange(of: store.aiMessages.first?.id) { _, _ in
                    // 切换会话 / 新对话：从底部开始，并清掉未读；新对话回到欢迎页顶部。
                    showAllTurns = false
                    aiSeenMessageCount = store.aiMessages.count
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        if store.aiMessages.isEmpty {
                            proxy.scrollTo("ai.top", anchor: .top)
                        } else {
                            scrollToBottom(proxy, animated: false)
                        }
                    }
                }
                .onChange(of: store.aiIsResponding) { _, responding in
                    if responding, aiIsNearBottom { scrollToBottom(proxy) }
                }
                .onChange(of: store.aiActivity) { _, _ in
                    if store.aiIsResponding, aiIsNearBottom { scrollToBottom(proxy) }
                }
                .onChange(of: store.aiStreamingText) { _, _ in
                    if store.aiIsResponding, aiIsNearBottom {
                        scrollToBottom(proxy, animated: false)
                    }
                }
                .onAppear {
                    aiSeenMessageCount = store.aiMessages.count
                    // 欢迎页从顶部开始，不做「滚到底」。
                    guard !store.aiMessages.isEmpty else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        guard !store.aiMessages.isEmpty else { return }
                        scrollToBottom(proxy, animated: false)
                    }
                }
                .overlay(alignment: .bottom) {
                    if aiShowsJumpPill {
                        jumpToLatestPill(proxy)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .animation(settings.motion.hover, value: aiShowsJumpPill)
            }
            .onAppear { aiViewportHeight = outer.size.height }
            .onChange(of: outer.size.height) { _, height in
                aiViewportHeight = height
            }
        }
    }

    /// 距离底部不到 80pt 视为贴底：新内容继续跟随。
    var aiIsNearBottom: Bool {
        aiBottomY - aiViewportHeight < 80
    }

    var aiUnreadCount: Int {
        max(0, store.aiMessages.count - aiSeenMessageCount)
    }

    var aiShowsJumpPill: Bool {
        !store.aiMessages.isEmpty && aiBottomY > aiViewportHeight + 80
    }

    func jumpToLatestPill(_ proxy: ScrollViewProxy) -> some View {
        Button {
            aiSeenMessageCount = store.aiMessages.count
            scrollToBottom(proxy)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                Text(aiUnreadCount > 0 ? "回到最新 · \(aiUnreadCount) 条" : "回到最新")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.regularMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.accentColor.opacity(0.28), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.downArrow, modifiers: .command)
        .padding(.bottom, 8)
        .help("回到最新（⌘↓）")
    }

    func earlierTurnsButton(_ count: Int) -> some View {
        Button {
            withAnimation(settings.motion.layout) {
                showAllTurns = true
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 9.5, weight: .medium))
                Text("更早的 \(count) 轮对话")
                    .font(.system(size: 10.5, weight: .medium))
                Spacer(minLength: 0)
                Text("展开")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 宽度适配：窄栏铺满；宽屏把正文列收在 780，不把一句话拉成整行。
    var contentColumnWidth: CGFloat? {
        if isCompact { return nil }
        return effectiveWidth >= 900 ? 780 : 860
    }

    var isNarrow: Bool { effectiveWidth < 520 }

    /// 一轮对话：从一条用户消息开始，到下一轮用户消息之前。
    struct ChatTurn: Identifiable {
        let id: String
        let index: Int
        let dayStart: Date
        let items: [ChatItem]
    }

    /// 底部锚点在滚动坐标系里的位置：用来判断是否贴底。
    struct AIBottomPreferenceKey: PreferenceKey {
        static var defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
            value = nextValue()
        }
    }

    @ViewBuilder
    func conversationTurn(_ turn: ChatTurn, showDay: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if showDay {
                dayDivider(turn.dayStart)
            }
            HStack(alignment: .top, spacing: 12) {
                if effectiveWidth >= 900 {
                    turnMarker(turn.index)
                }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(turn.items) { item in
                        switch item {
                        case .message(let message):
                            messageRow(message)
                        case .actionGroup(let key, let items):
                            actionGroupRow(key: key, items: items)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    func turnMarker(_ index: Int) -> some View {
        VStack(spacing: 6) {
            Text(String(format: "%02d", index))
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(.tertiary)
            Capsule()
                .fill(
                    LinearGradient(colors: [Color.accentColor.opacity(0.30),
                                            Color.primary.opacity(0.04)],
                                   startPoint: .top, endPoint: .bottom)
                )
                .frame(width: 2, height: 32)
            Spacer(minLength: 0)
        }
        .frame(width: 22)
        .padding(.top, 2)
    }

    func dayDivider(_ date: Date) -> some View {
        HStack(spacing: 10) {
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 1)
            Text(dayLabel(date))
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)
                .fixedSize()
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 1)
        }
        .padding(.vertical, 1)
    }

    func dayLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter.string(from: date)
    }

    var chatTurns: [ChatTurn] {
        var turns: [ChatTurn] = []
        var current: [AIChatMessage] = []
        var index = 0
        func flush() {
            guard let first = current.first else { return }
            index += 1
            turns.append(
                ChatTurn(id: first.id.uuidString,
                         index: index,
                         dayStart: Calendar.current.startOfDay(for: first.createdAt),
                         items: groupedItems(current))
            )
            current.removeAll()
        }
        for message in store.aiMessages {
            if message.role == .user { flush() }
            current.append(message)
        }
        flush()
        return turns
    }

    /// 对话流里的单元：连续的工具回执合并成一张「执行轨迹」卡。
    enum ChatItem: Identifiable {
        case message(AIChatMessage)
        case actionGroup(key: String, items: [AIChatMessage])

        var id: String {
            switch self {
            case .message(let message): return message.id.uuidString
            case .actionGroup(let key, _): return key
            }
        }
    }

    func groupedItems(_ messages: [AIChatMessage]) -> [ChatItem] {
        var result: [ChatItem] = []
        var pending: [AIChatMessage] = []
        func flush() {
            guard let first = pending.first else { return }
            result.append(.actionGroup(key: "actions-" + first.id.uuidString, items: pending))
            pending.removeAll()
        }
        for message in messages {
            if message.role == .action {
                pending.append(message)
            } else {
                flush()
                result.append(.message(message))
            }
        }
        flush()
        return result
    }

    // MARK: - 欢迎页
}
