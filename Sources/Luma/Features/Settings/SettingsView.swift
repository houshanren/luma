import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore

/// 设置窗口：左侧按场景分组的侧边栏 + 右侧内容区。
/// 同一设置在整窗口只出现一次；播放相关的默认值统一在「播放」，影院与电视只保留各自专属项。
struct SettingsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(CloudBrowserModel.self) private var cloud
    @Environment(AppSettings.self) private var settings
    /// 本地模型下载 / 切档位的进度：装好后无论用户停在哪一页都自动接上助手配置。
    @ObservedObject private var localLLM = LocalLLMRuntime.shared
    @ObservedObject private var aiAssist = AIAssistCenter.shared

    @State private var videoCacheSize: Int64 = 0
    @State private var showPerformance = false
    @State private var diagnosticsMessage: String?
    @State private var showPrivacy = false
    @State private var showLicenses = false

    /// 与幻灯片窗口共用同一组偏好。
    @AppStorage("slideshowInterval") private var slideshowInterval: Double = 3
    @AppStorage("slideshowKenBurns") private var slideshowKenBurns = true
    /// 当前分页；其它入口可先写入目标页再打开设置窗口。
    @AppStorage(SettingsKeys.selectedTab) private var selectedTab: SettingsTab = .general

    // 电视直播
    @AppStorage("tv.guideMode.v2") private var tvGuideModeRaw = TVGuideMode.timeline.rawValue
    @State private var tvLogoLimit = TVStorageCenter.logoLimitMB
    @State private var tvPreviewLimit = TVStorageCenter.previewLimitMB
    @State private var tvEPGRetention = TVStorageCenter.epgRetentionDays
    @State private var tvCacheStats: [TVCacheStat] = []
    @State private var tvCacheBusy = false
    @State private var thumbnailCacheSize: Int64 = 0
    /// 本地模型体积需要扫目录；先占位，窗口出现后再算。
    @State private var localModelSizeText = "统计中…"
    /// 设置内的全局搜索：输入即筛选可跳转的设置项。
    @State private var searchQuery = ""
    /// 搜索结果里鼠标悬停的那一行：高亮并提示回车直达。
    @State private var hoveredSearchEntry: String?
    @FocusState private var searchFocused: Bool
    /// 侧边栏悬停高亮，让鼠标位置也有反馈。
    @State private var hoveredTab: SettingsTab?
    /// 调试截图：当前页已截到第几屏（0 表示顶部）。
    @State private var snapshotScroll = 0

    private var showTelevision: Bool { settings.moduleTelevision }
    private var cloudModule: Bool { settings.moduleCloud }
    private var catalogModule: Bool { settings.moduleCatalog }
    private var cinemaModule: Bool { settings.moduleCinema }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(Color.primary.opacity(0.07))
            VStack(spacing: 0) {
                pageHeader
                Divider().overlay(Color.primary.opacity(0.055))
                pageContent
                    .transition(.opacity)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background {
                        LinearGradient(colors: [Color.accentColor.opacity(schemeIsDark ? 0.065 : 0.04),
                                                Color.clear,
                                                LumaBrand.cyan.opacity(schemeIsDark ? 0.04 : 0.025)],
                                       startPoint: .topLeading,
                                       endPoint: .bottomTrailing)
                    }
            }
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: .topTrailing) { searchResultsPanel }
        }
        .frame(width: 920, height: 700)
        .preferredColorScheme(settings.appearance.colorScheme)
        .tint(settings.accentColor)
        .accentColor(settings.accentColor)
        .background {
            if snapshotEnabled {
                Button("") { captureAndAdvance() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .opacity(0)
            }
            Button("") { searchFocused = true }
                .keyboardShortcut("k", modifiers: .command)
                .opacity(0)
        }
        .onAppear(perform: scheduleCacheRefresh)
        .task { await runSnapshotAutomationIfNeeded() }
        .onChange(of: selectedTab) { _, tab in
            if tab == .television { refreshTVCache() }
        }
        .onChange(of: localLLM.stage) { _, _ in
            store.applyLocalModelConfigIfReady()
        }
        .onChange(of: localLLM.selectedOptionID) { _, _ in
            store.applyLocalModelConfigIfReady()
        }
        .onChange(of: settings.videoCacheLimitGB) { _, _ in
            VideoCache.luma.trimIfNeeded()
            videoCacheSize = VideoCache.luma.totalSize()
        }
        .sheet(isPresented: $showPerformance) {
            LibraryPerformanceSheet()
                .environment(store)
        }
        .sheet(isPresented: $showPrivacy) {
            legalSheet(title: "隐私说明",
                       body: """
                       照片、索引与标签都留在本机：图像理解与本地语言模型全程离线运行，不上传照片。
                       在线 AI 助手只在你主动提问时发送文字、标签与（可选）缩小后的缩略图。
                       网盘、影院与字幕服务的账号、Cookie 与 API Key 只写入本机钥匙串。
                       诊断报告只包含版本、系统、图库路径与最近日志，不包含照片内容。
                       """)
        }
        .sheet(isPresented: $showLicenses) {
            legalSheet(title: "开源许可",
                       body: """
                       本项目使用以下开源组件，遵循各自的许可协议：

                       · FFmpeg（GPL）— 视频解码、转封装与转码
                       · libplacebo（LGPL）— HDR / 杜比视界色调映射
                       · Ollama（MIT）— 本地语言模型运行时
                       · Qwen / SigLIP2 模型权重 — 遵循各自模型许可
                       · 其余 Swift Package 依赖见仓库 Package.resolved
                       """)
        }
    }

    // MARK: - 侧边栏

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(LinearGradient(colors: [LumaBrand.violet, LumaBrand.cyan],
                                             startPoint: .topLeading,
                                             endPoint: .bottomTrailing))
                        .shadow(color: LumaBrand.violet.opacity(0.30), radius: 6, y: 2)
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text("拾光")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("设置")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.top, 13)
            .padding(.bottom, 9)

            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(SettingsGroup.allCases.enumerated()), id: \.offset) { index, group in
                        if index > 0 {
                            Rectangle()
                                .fill(LinearGradient(colors: [.clear,
                                                              Color.primary.opacity(0.08),
                                                              .clear],
                                                     startPoint: .leading,
                                                     endPoint: .trailing))
                                .frame(height: 0.6)
                                .padding(.horizontal, 10)
                                .padding(.top, 5)
                        }
                        Text(group.title)
                            .font(.system(size: 9.5, weight: .semibold))
                            .kerning(0.3)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 10)
                            .padding(.top, 7)
                            .padding(.bottom, 3)
                        ForEach(SettingsTab.allCases.filter { $0.group == group }) { tab in
                            sidebarItem(tab)
                        }
                    }
                }
                .padding(.horizontal, 5)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)

            HStack(spacing: 4) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 8.5))
                Text("凭据只存钥匙串 · 照片不上传")
                    .lineLimit(1)
            }
            .font(.system(size: 8.5))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) {
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5)
            }
        }
        .frame(width: 148)
        .background {
            ZStack {
                Rectangle().fill(.regularMaterial)
                LinearGradient(colors: [Color.accentColor.opacity(schemeIsDark ? 0.10 : 0.055),
                                        Color.clear,
                                        LumaBrand.cyan.opacity(schemeIsDark ? 0.05 : 0.03)],
                               startPoint: .topLeading,
                               endPoint: .bottomTrailing)
            }
        }
    }

    private var schemeIsDark: Bool {
        settings.appearance.colorScheme == .dark
    }

    private func sidebarItem(_ tab: SettingsTab) -> some View {
        let selected = selectedTab == tab
        let hovered = hoveredTab == tab
        return Button {
            withAnimation(settings.motion.overlay) { selectedTab = tab }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.white : Color.secondary)
                    .frame(width: 20, height: 20)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                .fill(LinearGradient(colors: [Color.accentColor,
                                                              Color.accentColor.opacity(0.82)],
                                                     startPoint: .top, endPoint: .bottom))
                                .shadow(color: Color.accentColor.opacity(0.30), radius: 3, y: 1)
                        }
                    }
                Text(tab.title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.74))
                    .lineLimit(1)
                Spacer(minLength: 2)
            }
            .padding(.horizontal, 6)
            .frame(height: 27)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected
                          ? Color.accentColor.opacity(0.13)
                          : (hovered ? Color.primary.opacity(0.045) : Color.clear))
            }
            .overlay(alignment: .leading) {
                if selected {
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: 2.5, height: 14)
                        .padding(.leading, 0.5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredTab = tab
            } else if hoveredTab == tab {
                hoveredTab = nil
            }
        }
        .help(tab.subtitle)
    }

    // MARK: - 页头

    private var pageHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(selectedTab.title)
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                Text(selectedTab.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            settingsSearchField
            Image(systemName: selectedTab.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 30, height: 30)
                .background(LinearGradient(colors: [Color.accentColor.opacity(0.18),
                                                    LumaBrand.cyan.opacity(0.08)],
                                           startPoint: .topLeading,
                                           endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.16), lineWidth: 0.8)
                }
        }
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var settingsSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(searchFocused ? Color.accentColor : Color.secondary)
            TextField("搜索设置", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .focused($searchFocused)
                .onSubmit { openFirstSearchResult() }
            if searchQuery.isEmpty {
                Text("⌘K")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else {
                Button {
                    searchQuery = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(width: 178, height: 28)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(searchFocused ? Color.accentColor.opacity(0.50) : Color.primary.opacity(0.07),
                              lineWidth: searchFocused ? 1.2 : 0.8)
        }
    }

    // MARK: - 全局搜索

    private var trimmedSearchQuery: String {
        searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchResults: [SettingsSearchEntry] {
        let query = trimmedSearchQuery.lowercased()
        guard !query.isEmpty else { return [] }
        return Self.searchIndex
            .filter { $0.title.lowercased().contains(query) || $0.keywords.lowercased().contains(query) }
            .prefix(8)
            .map { $0 }
    }

    @ViewBuilder
    private var searchResultsPanel: some View {
        if !trimmedSearchQuery.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if searchResults.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("没有匹配的设置")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        Text("试试这些常用页")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                        HStack(spacing: 6) {
                            ForEach(Self.searchSuggestions) { entry in
                                Button {
                                    openSearchEntry(entry)
                                } label: {
                                    Text(entry.title)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(Color.accentColor)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Color.accentColor.opacity(0.10), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 11)
                } else {
                    VStack(spacing: 1) {
                        ForEach(searchResults) { entry in
                            SearchResultRow(entry: entry,
                                            highlighted: hoveredSearchEntry == entry.id) {
                                openSearchEntry(entry)
                            }
                            .onHover { inside in
                                if inside {
                                    hoveredSearchEntry = entry.id
                                } else if hoveredSearchEntry == entry.id {
                                    hoveredSearchEntry = nil
                                }
                            }
                        }
                    }
                    .padding(4)
                }
            }
            .frame(width: 292)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.03))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
            .padding(.trailing, 72)
            .padding(.top, 54)
        }
    }

    /// 搜索没有命中时给的常用入口。
    private static let searchSuggestions: [SettingsSearchEntry] = [
        .init(title: "播放", keywords: "", tab: .playback),
        .init(title: "影院", keywords: "", tab: .cinema),
        .init(title: "数据与来源", keywords: "", tab: .storage),
        .init(title: "AI 助手", keywords: "", tab: .assistant)
    ]

    /// 回车直达第一条结果。
    private func openFirstSearchResult() {
        guard let entry = searchResults.first else { return }
        openSearchEntry(entry)
    }

    private func openSearchEntry(_ entry: SettingsSearchEntry) {
        withAnimation(settings.motion.overlay) { selectedTab = entry.tab }
        searchQuery = ""
        searchFocused = false
        hoveredSearchEntry = nil
    }

    private static let searchIndex: [SettingsSearchEntry] = [
        .init(title: "打开方式", keywords: "双击 查看器 编辑 系统应用 默认打开", tab: .general),
        .init(title: "功能模块", keywords: "模块 图库 网盘 资源 电视 影院 开关", tab: .general),
        .init(title: "启动与提醒", keywords: "启动 最近图库 提醒 通知 更新", tab: .general),
        .init(title: "权限与隐私", keywords: "照片 权限 本地网络 隐私", tab: .general),
        .init(title: "主题", keywords: "浅色 深色 跟随系统 外观", tab: .appearance),
        .init(title: "强调色", keywords: "颜色 主题色 高亮", tab: .appearance),
        .init(title: "动效", keywords: "动画 过渡 丝滑 关闭动画", tab: .appearance),
        .init(title: "卡片与侧边栏", keywords: "圆角 悬停 放大 卡片", tab: .appearance),
        .init(title: "图片列表", keywords: "网格 张数 密度 每行", tab: .browsing),
        .init(title: "显示形式", keywords: "完整 方形 瀑布流 列表 布局", tab: .browsing),
        .init(title: "相簿与分类", keywords: "相簿 人物 头像 拼贴", tab: .browsing),
        .init(title: "排序与角标", keywords: "排序 分组 升序 角标 标题 日期 评分", tab: .browsing),
        .init(title: "查看器与幻灯片", keywords: "查看器 全屏 胶片条 信息面板 手势 幻灯片 停留", tab: .browsing),
        .init(title: "起播", keywords: "自动播放 连播 循环 静音 继续播放", tab: .playback),
        .init(title: "画面与解码", keywords: "HDR 硬解 帧率 画面 填充 适应 杜比", tab: .playback),
        .init(title: "音频", keywords: "声道 音轨 音调 立体声 语言", tab: .playback),
        .init(title: "网络与缓存", keywords: "缓冲 快进 步长 控制条 画中画 媒体键 缓存 GB", tab: .playback),
        .init(title: "刮削源", keywords: "TMDB 豆瓣 TVDB 刮削 并发 顺序 代理", tab: .cinema),
        .init(title: "字幕", keywords: "字幕 字号 颜色 位置 挂载 OpenSubtitles 伪射手 Assrt", tab: .cinema),
        .init(title: "影院界面", keywords: "海报墙 列表 卡片 评分 背景", tab: .cinema),
        .init(title: "影院播放", keywords: "跳过片头 跳过片尾 倍速 继续观看", tab: .cinema),
        .init(title: "家长控制", keywords: "分级 PIN 锁定 儿童", tab: .cinema),
        .init(title: "影院高级", keywords: "超时 日志 镜像 重建 清理", tab: .cinema),
        .init(title: "节目单与回看", keywords: "节目单 时间轴 频道表 提醒 录制 追剧", tab: .television),
        .init(title: "电视播放", keywords: "换台 数字键 时移 暂停 顺延 最优源 画质", tab: .television),
        .init(title: "直播缓存", keywords: "台标 截帧 节目单 缓存 清理", tab: .television),
        .init(title: "已连接", keywords: "网盘 NAS WebDAV 资源站 电视源 来源", tab: .storage),
        .init(title: "添加来源", keywords: "添加 网盘 NAS 资源站 电视源", tab: .storage),
        .init(title: "星图资料库", keywords: "星图 catalog sqlite 资料库", tab: .storage),
        .init(title: "空间总览", keywords: "缓存 缩略图 转码 海报 模型 占用 清理", tab: .storage),
        .init(title: "当前图库", keywords: "图库 切换 新建 访达 路径", tab: .storage),
        .init(title: "导入与最近删除", keywords: "导入 相簿 校验 去重 最近删除 保留", tab: .storage),
        .init(title: "索引与备份", keywords: "重建索引 备份 校验 恢复 保险库", tab: .storage),
        .init(title: "诊断", keywords: "日志 诊断 报告 自查", tab: .storage),
        .init(title: "图像理解", keywords: "SigLIP2 模型 索引 端侧", tab: .vision),
        .init(title: "识别能力", keywords: "OCR 条码 二维码 人物 构图 物体 证件 颜色 特征向量", tab: .vision),
        .init(title: "识别质量与关键词", keywords: "置信度 关键词 白名单 语言 文档", tab: .vision),
        .init(title: "性能与相似", keywords: "相似阈值 返回数量 语义 搜索 并发", tab: .vision),
        .init(title: "本地档位", keywords: "Qwen 模型 下载 档位 1.5B 3B 4B 8B", tab: .llm),
        .init(title: "采样与服务参数", keywords: "num_ctx num_predict 温度 端口 Ollama 上下文", tab: .llm),
        .init(title: "模型来源与下载", keywords: "Ollama LM Studio 运行时 下载源 镜像", tab: .llm),
        .init(title: "接入", keywords: "提供商 API Key 模型 接口地址 OpenAI DeepSeek Kimi 通义 豆包 Claude Gemini", tab: .assistant),
        .init(title: "助手设置 · 概览与用量", keywords: "助手设置 概览 用量 token 成功率 首字", tab: .assistant),
        .init(title: "助手设置 · 对话", keywords: "助手设置 对话 回复长度 历史轮数 温度 超时 流式", tab: .assistant),
        .init(title: "助手设置 · 能力与工具", keywords: "助手设置 能力 工具 联网 网页 动作 审批", tab: .assistant),
        .init(title: "助手设置 · 技能 / 连接器 / MCP", keywords: "助手设置 技能 连接器 MCP 外部工具", tab: .assistant),
        .init(title: "助手设置 · 安全与自动化", keywords: "助手设置 安全 审批 自动化 定时 记忆", tab: .assistant),
        .init(title: "快捷键", keywords: "快捷键 录制 菜单 保留键", tab: .shortcuts),
        .init(title: "关于", keywords: "版本 更新 许可 隐私 开源", tab: .about)
    ]

    /// 缓存体积要扫全盘；放到窗口出现后再算，避免打开设置时卡一下。
    private func scheduleCacheRefresh() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 350_000_000)
            refreshCacheSize()
            try? await Task.sleep(nanoseconds: 150_000_000)
            refreshTVCache()
            try? await Task.sleep(nanoseconds: 150_000_000)
            store.refreshVaultState()
            let siglip = ModelRegistry.sizeOnDisk(.siglip2)
            let llm = ModelRegistry.sizeOnDisk(.localLLM)
            localModelSizeText = "SigLIP2 \(byteText(siglip)) · 语言模型 \(byteText(llm))"
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch selectedTab {
        case .general: generalPage
        case .appearance: appearancePage
        case .browsing: browsingPage
        case .playback: playbackPage
        case .cinema: CinemaSettingsSection()
        case .television: televisionPage
        case .storage: storagePage
        case .vision: visionPage
        case .llm: LocalModelsSettingsSection(scope: .llm)
        case .assistant: AssistantSettingsTab()
        case .shortcuts: ShortcutSettingsView()
        case .about: aboutPage
        }
    }

    // MARK: - 常规

    private var generalPage: some View {
        Form {
            Section("打开方式") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("双击照片时")
                            .font(.system(size: 12, weight: .medium))
                        Text(settings.photoOpenMode.title)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        ForEach(PhotoOpenMode.allCases) { mode in
                            OpenModeTile(mode: mode,
                                         selected: settings.photoOpenMode == mode) {
                                settings.photoOpenMode = mode
                            }
                        }
                    }
                }
                Text("按住 ⌥ 双击，始终用系统应用打开，不改这里的选择。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Section {
                ModuleSwitchGrid(density: .settings)
                    .padding(.vertical, 2)
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    Text("功能模块")
                    Spacer()
                    Text("关闭后入口与搜索结果一起隐藏")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }

            Section("启动与提醒") {
                infoRow(icon: "arrow.uturn.backward",
                        title: "启动时",
                        detail: "决定打开后停在哪个页面") {
                    Picker("", selection: Binding(
                        get: { settings.startupRestoreLastPage },
                        set: { settings.startupRestoreLastPage = $0 }
                    )) {
                        Text("恢复上次页面").tag(true)
                        Text("图库首页").tag(false)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
                infoRow(icon: "externaldrive",
                        title: "打开最近的图库",
                        detail: "跳过启动页，直接进入") {
                    Toggle("", isOn: Bindable(settings).openRecentLibrary)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
                infoRow(icon: "bell",
                        title: "任务完成提醒",
                        detail: "导入、刮削、识别结束各提醒一次") {
                    Toggle("", isOn: Bindable(settings).taskCompletionNotifications)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
                infoRow(icon: "arrow.triangle.2.circlepath",
                        title: "自动检查更新",
                        detail: "只读取版本号，不上传任何内容") {
                    Toggle("", isOn: Bindable(settings).autoCheckUpdates)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
            }

            Section("权限与隐私") {
                permissionRow(
                    icon: "photo.on.rectangle",
                    title: "系统「照片」访问",
                    detail: "只读访问，不修改 Apple 原图",
                    pane: "Privacy_Photos"
                )
                permissionRow(
                    icon: "network",
                    title: "本地网络",
                    detail: "用于 NAS、WebDAV 与电视源",
                    pane: "Privacy_LocalNetwork"
                )
                Text("权限由 macOS 管理；关闭后重新打开会再询问一次。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
        .onChange(of: settings.moduleTelevision) { _, visible in
            guard !visible else { return }
            store.tvModel.cancelLoading()
            leaveModuleIfNeeded()
        }
        .onChange(of: settings.moduleCloud) { _, _ in leaveModuleIfNeeded() }
        .onChange(of: settings.moduleCatalog) { _, _ in leaveModuleIfNeeded() }
        .onChange(of: settings.moduleCinema) { _, _ in leaveModuleIfNeeded() }
    }

    private func infoRow<Trailing: View>(icon: String,
                                         title: String,
                                         detail: String,
                                         @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 1.5)
    }

    /// Form 分节标题：图标徽章 + 标题 + 一句说明，和 AI 页的编号段落保持同一套语法。
    private func sectionHeader(_ title: String, icon: String, note: String) -> some View {
        HStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.accentColor.opacity(0.13))
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 19, height: 19)
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
            Text(note)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    private func permissionRow(icon: String,
                               title: String,
                               detail: String,
                               pane: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("系统设置") { openPrivacyPane(pane) }
                .controlSize(.small)
        }
    }

    private func openPrivacyPane(_ anchor: String) {
        let raw = "x-apple.systempreferences:com.apple.preference.security?\(anchor)"
        guard let url = URL(string: raw) else { return }
        NSWorkspace.shared.open(url)
    }

    /// 关掉某个模块时，如果正停在它的页面上就退回图库，避免留下一个进不去的页面。
    private func leaveModuleIfNeeded() {
        switch store.sidebarItem {
        case .cloudStorages, .cloudMount, .cloudCinema:
            if !cloudModule { store.navigate(to: .library) }
        case .catalogSources, .catalogSource:
            if !catalogModule { store.navigate(to: .library) }
        case .networkCinema:
            if !cinemaModule { store.navigate(to: .library) }
        case .iptv:
            if !showTelevision { store.navigate(to: .library) }
        default:
            break
        }
    }

    // MARK: - 外观

    private var appearancePage: some View {
        Form {
            Section("主题") {
                HStack(spacing: 8) {
                    ForEach(AppAppearance.allCases) { mode in
                        IconChoiceTile(icon: mode.symbol,
                                       title: mode.title,
                                       detail: appearanceDetail(mode),
                                       selected: settings.appearance == mode) {
                            settings.appearance = mode
                        }
                    }
                }
                Text("跟随系统时会自动切换浅色与深色；也可以固定为其中一种。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)

                Divider()

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("强调色")
                        .font(.system(size: 12))
                    Text("按钮、选中态与侧边栏高亮")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                }

                HStack(spacing: 9) {
                    ForEach(AppAccent.allCases) { item in
                        Button {
                            settings.accent = item
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(item.swatch)
                                    .frame(width: 24, height: 24)
                                if settings.accent == item {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .overlay {
                                Circle()
                                    .strokeBorder(Color.primary.opacity(settings.accent == item ? 0.35 : 0.08),
                                                  lineWidth: 1)
                            }
                            .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(item.title)
                    }
                    Spacer(minLength: 0)
                }
            }

            Section("动效") {
                HStack(spacing: 8) {
                    ForEach(MotionPreset.allCases) { preset in
                        OptionTile(title: preset.title,
                                   detail: motionShortDetail(preset),
                                   selected: settings.motion == preset) {
                            settings.motion = preset
                        }
                    }
                }
                Text(settings.motion.detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Section("卡片与侧边栏") {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: settings.cardRadius)
                        .fill(
                            LinearGradient(colors: [Color.accentColor.opacity(0.55), Color.accentColor.opacity(0.18)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                        .frame(width: 96, height: 62)
                        .overlay {
                            RoundedRectangle(cornerRadius: settings.cardRadius)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                        }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("卡片圆角")
                                .font(.system(size: 12))
                            Text("相簿、精选集与网盘封面同步")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                            Spacer()
                            Text("\(Int(settings.cardCornerRadius)) pt")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: Bindable(settings).cardCornerRadius, in: 0...28)
                    }
                }
                Toggle("卡片悬停时轻微放大", isOn: Bindable(settings).hoverLift)
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
    }

    private func appearanceDetail(_ mode: AppAppearance) -> String {
        switch mode {
        case .system: return "自动浅色 / 深色"
        case .light: return "始终使用浅色"
        case .dark: return "始终使用深色"
        }
    }

    private func motionShortDetail(_ preset: MotionPreset) -> String {
        switch preset {
        case .silky: return "弹性收尾"
        case .standard: return "短而平滑"
        case .quick: return "几乎瞬时"
        case .off: return "不做过渡"
        }
    }

    // MARK: - 浏览

    private static let gridDensityPresets = [4, 5, 6, 8, 10]
    private static let cardDensityPresets = [3, 4, 5, 6, 8]

    private func densityOptions(current: Int, presets: [Int]) -> [Int] {
        var options = presets
        if !options.contains(current) { options.append(current) }
        return options.sorted()
    }

    private func densityHeader(_ title: String, columns: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
            Text("每行 \(columns) 张")
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private func densityPicker(current: Int,
                               presets: [Int],
                               action: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 8) {
            ForEach(densityOptions(current: current, presets: presets), id: \.self) { columns in
                DensityChip(columns: columns, selected: columns == current) {
                    action(columns)
                }
            }
        }
    }

    private var browsingPage: some View {
        @Bindable var store = store
        return Form {
            Section("图片列表") {
                VStack(alignment: .leading, spacing: 8) {
                    densityHeader("新页面默认", columns: settings.defaultGridColumns)
                    densityPicker(current: settings.defaultGridColumns, presets: Self.gridDensityPresets) {
                        settings.defaultGridColumns = $0
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("第一次打开某个类型、相簿或文件夹时使用这个张数；已单独调整过的页面保持各自记忆。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("应用到所有页面") {
                            store.applyDefaultThumbSizeToAllScopes()
                        }
                        .controlSize(.small)
                    }
                }

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("显示形式")
                            .font(.system(size: 12, weight: .medium))
                        Text("张数按窗口宽度换算")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 7) {
                        ForEach(Self.aspectOrder) { aspect in
                            ChoiceTile(title: aspectShortTitle(aspect),
                                       selected: store.thumbnailAspect == aspect,
                                       action: { store.thumbnailAspect = aspect }) {
                                MiniLayoutPreview(kind: miniKind(for: aspect))
                            }
                            .frame(width: 92)
                        }
                    }
                }
            }

            Section("相簿与分类") {
                VStack(alignment: .leading, spacing: 8) {
                    densityHeader("新页面默认", columns: settings.defaultCardColumns)
                    densityPicker(current: settings.defaultCardColumns, presets: Self.cardDensityPresets) {
                        settings.defaultCardColumns = $0
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("相簿、文件夹、媒体类型、场景、更多项目与关键词共用这组卡片大小。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button("应用到所有页面") {
                            store.applyDefaultCardColumnsToAllScopes()
                        }
                        .controlSize(.small)
                    }
                }

                visionDivider

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("相簿总览")
                            .font(.system(size: 12, weight: .medium))
                        Text("网格 / 列表 / 拼贴墙")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 7) {
                        ForEach(AlbumDisplayStyle.allCases) { style in
                            ChoiceTile(title: style.title,
                                       selected: store.albumDisplayStyle == style,
                                       action: { store.albumDisplayStyle = style }) {
                                MiniLayoutPreview(kind: miniKind(for: style))
                            }
                            .frame(width: 96)
                        }
                    }
                }

                visionDivider

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("人物头像")
                            .font(.system(size: 12, weight: .medium))
                        Text("圆角大小跟随卡片圆角")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 7) {
                        ForEach(PeopleDisplayStyle.allCases) { style in
                            ChoiceTile(title: style.title,
                                       selected: store.peopleDisplayStyle == style,
                                       action: { store.peopleDisplayStyle = style }) {
                                MiniLayoutPreview(kind: miniKind(for: style))
                            }
                            .frame(width: 96)
                        }
                    }
                }
            }

            Section("排序与角标") {
                infoRow(icon: "calendar", title: "分组方式", detail: "图片列表按什么分段") {
                    Picker("", selection: $store.grouping) {
                        ForEach(GridGrouping.allCases) { grouping in
                            Text(grouping.title).tag(grouping)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
                infoRow(icon: "arrow.up.arrow.down", title: "排序方式", detail: store.sortKey.directionTitle) {
                    Picker("", selection: $store.sortKey) {
                        ForEach(SortKey.allCases) { key in
                            Text(key.title).tag(key)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 140)
                }
                infoRow(icon: "arrow.up", title: "升序排列", detail: "关闭则从新到旧") {
                    Toggle("", isOn: $store.sortAscending)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }

                visionDivider

                HStack(spacing: 8) {
                    Text("缩略图角标")
                        .font(.system(size: 12, weight: .medium))
                    Text("已开启 \(metadataEnabledCount) / 12 项")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("简洁") { settings.metadata = metadataOptions(for: .minimal) }
                    Button("标准") { settings.metadata = metadataOptions(for: .standard) }
                    Button("全部") { settings.metadata = metadataOptions(for: .full) }
                }
                .controlSize(.small)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 4),
                          alignment: .leading,
                          spacing: 7) {
                    metadataChip("标题", isOn: Bindable(settings).metadata.title)
                    metadataChip("拍摄日期", isOn: Bindable(settings).metadata.capturedDate)
                    metadataChip("文件类型", isOn: Bindable(settings).metadata.fileType)
                    metadataChip("个人收藏", isOn: Bindable(settings).metadata.favorite)
                    metadataChip("已编辑", isOn: Bindable(settings).metadata.edited)
                    metadataChip("视频时长", isOn: Bindable(settings).metadata.duration)
                    metadataChip("相机", isOn: Bindable(settings).metadata.camera)
                    metadataChip("分辨率", isOn: Bindable(settings).metadata.resolution)
                    metadataChip("文件大小", isOn: Bindable(settings).metadata.fileSize)
                    metadataChip("关键词", isOn: Bindable(settings).metadata.keywords)
                    metadataChip("位置", isOn: Bindable(settings).metadata.location)
                    metadataChip("来源", isOn: Bindable(settings).metadata.source)
                }
                Text("也可以在「显示 › 元数据」或工具栏的排序菜单里快速切换。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Section("查看器与幻灯片") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("浏览方式")
                            .font(.system(size: 12, weight: .medium))
                        Text(settings.viewerLayout.detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        ForEach(ViewerLayout.allCases) { layout in
                            ChoiceTile(title: layout.title,
                                       selected: settings.viewerLayout == layout,
                                       action: { settings.viewerLayout = layout }) {
                                MiniLayoutPreview(kind: layout == .window ? .windowViewer : .fullscreenViewer)
                            }
                        }
                    }
                }

                visionDivider

                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                    GridItem(.flexible(), alignment: .leading)],
                          alignment: .leading,
                          spacing: 8) {
                    FeatureToggleCard(symbol: "info.circle",
                                      title: "信息面板",
                                      detail: "文件名、尺寸、相机参数",
                                      isOn: Bindable(settings).showInfoOnOpen)
                    FeatureToggleCard(symbol: "rectangle.bottomthird.inset.filled",
                                      title: "胶片条",
                                      detail: "底部缩略图，随时开关",
                                      isOn: Bindable(settings).viewerFilmstrip)
                    FeatureToggleCard(symbol: "rectangle.inset.filled",
                                      title: "背景虚化",
                                      detail: "照片铺满舞台，竖图不留白",
                                      isOn: Bindable(settings).viewerBackdrop)
                    FeatureToggleCard(symbol: "hand.draw",
                                      title: "手势",
                                      detail: "捏合缩放、拖动平移",
                                      isOn: Bindable(settings).viewerGestures)
                }

                visionDivider

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("幻灯片停留")
                            .font(.system(size: 12))
                        Text("1–10 秒，Ken Burns 缓慢推进")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Slider(value: $slideshowInterval, in: 1...10, step: 1)
                        .frame(width: 180)
                    Text("\(Int(slideshowInterval)) 秒")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 40, alignment: .trailing)
                }
                Toggle("Ken Burns 动态效果", isOn: $slideshowKenBurns)
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
    }

    private var metadataEnabledCount: Int {
        let m = settings.metadata
        let flags = [m.title, m.capturedDate, m.fileType,
                     m.favorite, m.edited, m.duration,
                     m.camera, m.resolution, m.fileSize, m.keywords, m.location, m.source]
        return flags.filter { $0 }.count
    }

    private func metadataGroup<Content: View>(title: String,
                                              @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading,
                      spacing: 7) {
                content()
            }
            .toggleStyle(.checkbox)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metadataOptions(for preset: MetadataPreset) -> MetadataOptions {
        var options = MetadataOptions()
        switch preset {
        case .minimal:
            options.favorite = false
            options.duration = false
        case .standard:
            break
        case .full:
            options.title = true
            options.capturedDate = true
            options.keywords = true
            options.edited = true
            options.fileType = true
            options.favorite = true
            options.location = true
            options.resolution = true
            options.fileSize = true
            options.camera = true
            options.source = true
            options.duration = true
        }
        return options
    }

    private func metadataChip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary.opacity(0.45))
                Text(title)
                    .font(.system(size: 10.5, weight: isOn.wrappedValue ? .medium : .regular))
                    .foregroundStyle(isOn.wrappedValue ? Color.primary : Color.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 25)
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isOn.wrappedValue ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.04))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isOn.wrappedValue ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.07),
                                  lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// HTML 稿里的顺序：完整 → 方形 → 瀑布流 → 列表。
    private static let aspectOrder: [ThumbnailAspect] = [.actual, .square, .masonry, .list]

    private func aspectShortTitle(_ aspect: ThumbnailAspect) -> String {
        switch aspect {
        case .actual: return "完整"
        case .square: return "方形"
        case .masonry: return "瀑布流"
        case .list: return "列表"
        }
    }

    private func miniKind(for aspect: ThumbnailAspect) -> MiniLayoutPreview.Kind {
        switch aspect {
        case .actual: return .actualGrid
        case .square: return .squareGrid
        case .masonry: return .masonry
        case .list: return .list
        }
    }

    private func miniKind(for style: AlbumDisplayStyle) -> MiniLayoutPreview.Kind {
        switch style {
        case .grid: return .albumGrid
        case .list: return .albumList
        case .collage: return .collage
        }
    }

    private func miniKind(for style: PeopleDisplayStyle) -> MiniLayoutPreview.Kind {
        switch style {
        case .circle: return .peopleCircle
        case .roundedSquare: return .peopleRounded
        }
    }

    // MARK: - 播放

    private var playbackPage: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    ToggleTile(title: "自动播放",
                               detail: "打开即开始",
                               isOn: Bindable(settings).autoPlayVideo)
                    ToggleTile(title: "播完连播",
                               detail: "自动跳下一个视频",
                               isOn: Bindable(settings).autoPlayNextVideo)
                    ToggleTile(title: "循环",
                               detail: "单集循环播放",
                               isOn: Bindable(settings).loopVideoByDefault)
                    ToggleTile(title: "默认静音",
                               detail: "按 M 恢复",
                               isOn: Bindable(settings).muteVideoByDefault)
                }
                visionDivider
                    .padding(.vertical, 1)
                infoRow(icon: "speedometer",
                        title: "记忆倍速",
                        detail: "退出播放器时沿用当前倍速") {
                    Toggle("", isOn: Bindable(settings).videoRememberSpeed)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                Text("对图库、影院与网络资源全部生效。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            } header: {
                sectionHeader("起播", icon: "play.circle.fill", note: "打开、连播与倍速记忆")
            }

            Section {
                infoRow(icon: "eye",
                        title: "查看完整 HDR",
                        detail: "预览也按 HDR 显示，不先压成 SDR") {
                    Toggle("", isOn: Bindable(settings).viewFullHDR)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                infoRow(icon: "sparkles.tv",
                        title: "HDR 片源",
                        detail: hdrDetail) {
                    Picker("", selection: Bindable(settings).videoHDRMode) {
                        ForEach(VideoHDRMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 250)
                    .help(settings.videoHDRMode.detail)
                }
                HStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: VideoSupport.supportsLibplacebo
                              ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        Text("杜比视界 P5：\(VideoSupport.dolbyVisionSupportText)")
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(VideoSupport.supportsLibplacebo ? Color.green : Color.orange)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background {
                        Capsule().fill((VideoSupport.supportsLibplacebo ? Color.green : Color.orange)
                            .opacity(0.12))
                    }
                    Spacer(minLength: 0)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("画面显示")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("只改显示，不重编码")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        ForEach(VideoFramingMode.allCases) { mode in
                            FramingTile(mode: mode,
                                        selected: settings.videoFramingMode == mode) {
                                settings.videoFramingMode = mode
                            }
                        }
                    }
                }

                infoRow(icon: "aspectratio",
                        title: "比例预设",
                        detail: "在显示层裁成固定比例，不改片源") {
                    Picker("", selection: Bindable(settings).videoAspectPreset) {
                        ForEach(VideoAspectPreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 300)
                }

                infoRow(icon: "arrow.triangle.2.circlepath",
                        title: "转码编码",
                        detail: "影响兼容性、体积与发热") {
                    Picker("", selection: Bindable(settings).videoTranscodeMode) {
                        ForEach(VideoTranscodeMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                    .help(settings.videoTranscodeMode.detail)
                }
                infoRow(icon: "cpu",
                        title: "优先系统硬解",
                        detail: "省电且快；个别显卡花屏时关闭") {
                    Toggle("", isOn: Bindable(settings).videoPreferHardwareDecoding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                infoRow(icon: "display",
                        title: "按片源帧率切刷新率",
                        detail: "24p → 24Hz 可减少抖动") {
                    Toggle("", isOn: Bindable(settings).matchDisplayFrameRate)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                Text("个别显卡花屏时，同时关闭硬解与帧率匹配。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            } header: {
                sectionHeader("画面与解码", icon: "rectangle.on.rectangle", note: "HDR、显示方式与硬解")
            }

            Section {
                infoRow(icon: "hifispeaker.2",
                        title: "多声道输出",
                        detail: settings.audioDownmix == .source
                            ? "保留 5.1 / 7.1 源声道" : "统一混成 2.0，适合耳机") {
                    Picker("", selection: Bindable(settings).audioDownmix) {
                        ForEach(AudioDownmixMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 190)
                }
                infoRow(icon: "waveform",
                        title: "默认音轨",
                        detail: "没有匹配语言时回落到第一条") {
                    Picker("", selection: Bindable(settings).videoPreferredAudio) {
                        Text("原声").tag("original")
                        Text("国语").tag("zh")
                        Text("英语").tag("en")
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }
                infoRow(icon: "music.note",
                        title: "高倍速保持音调",
                        detail: "2× 以上不出现快放失真") {
                    Toggle("", isOn: Bindable(settings).preservePitchAtSpeed)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                infoRow(icon: "arrow.left.arrow.right",
                        title: "音轨即时切换",
                        detail: "一次装好全部音轨，切换不重载画面") {
                    Toggle("", isOn: Bindable(settings).instantAudioSwitch)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            } header: {
                sectionHeader("音频", icon: "speaker.wave.2.fill", note: "声道、音轨与变速")
            }

            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("网络缓冲")
                            .font(.system(size: 12, weight: .medium))
                        Text("仅远端片源")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        ForEach(VideoBufferMode.allCases) { mode in
                            OptionTile(title: mode.title,
                                       detail: bufferDetail(mode),
                                       selected: settings.videoBufferMode == mode) {
                                settings.videoBufferMode = mode
                            }
                        }
                    }
                    Text(settings.videoBufferMode.detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                visionDivider

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("快进 / 快退步长")
                            .font(.system(size: 12, weight: .medium))
                        Text("从走到冲，按习惯的节奏选")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        speedSeekTile(seconds: 2, title: "慢走 · 2 秒", detail: "听清一句台词")
                        speedSeekTile(seconds: 3, title: "快走 · 3 秒", detail: "细看一个动作")
                        speedSeekTile(seconds: 5, title: "慢跑 · 5 秒", detail: "日常回看")
                        speedSeekTile(seconds: 10, title: "冲刺 · 10 秒", detail: "快速跳过一段")
                    }
                    HStack(spacing: 6) {
                        Text("其它步长")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Picker("", selection: Bindable(settings).videoSeekStep) {
                            ForEach([1.0, 2.0, 3.0, 5.0, 10.0, 15.0, 30.0], id: \.self) { value in
                                Text("\(Int(value)) 秒").tag(value)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 92)
                    }
                }

                visionDivider

                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("控制条")
                            .font(.system(size: 12, weight: .medium))
                        Text("播放控制出现在画面上的位置")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 8) {
                        ForEach([VideoControlPlacement.topIntegrated, .floating]) { placement in
                            ControlPlacementTile(placement: placement,
                                                 selected: settings.videoControlPlacement == placement) {
                                settings.videoControlPlacement = placement
                            }
                        }
                    }
                    Text(settings.videoControlPlacement.detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                visionDivider

                HStack(spacing: 8) {
                    VisualToggleCard(title: "进度条悬停预览",
                                     detail: "指向进度条先看一帧",
                                     isOn: Bindable(settings).scrubPreviewEnabled) {
                        ScrubPreviewVisual()
                    }
                    FeatureToggleCard(symbol: "pip",
                                      title: "允许画中画",
                                      detail: "跳出窗口继续播放",
                                      isOn: Bindable(settings).videoPiPEnabled)
                    FeatureToggleCard(symbol: "play.square.stack",
                                      title: "系统媒体集成",
                                      detail: "控制中心与键盘媒体键",
                                      isOn: Bindable(settings).systemMediaIntegration)
                }

                visionDivider

                HStack(spacing: 10) {
                    Image(systemName: "externaldrive")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("转码与边下边播缓存")
                            .font(.system(size: 12, weight: .medium))
                        Text("当前占用 \(ByteCountFormatter.string(fromByteCount: videoCacheSize, countStyle: .file)) · 超出按最久未用淘汰")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 4) {
                        TextField("", value: Bindable(settings).videoCacheLimitGB, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 56)
                            .multilineTextAlignment(.trailing)
                            .onChange(of: settings.videoCacheLimitGB) { _, value in
                                if value < 1 { settings.videoCacheLimitGB = 1 }
                                if value > 999 { settings.videoCacheLimitGB = 999 }
                            }
                        Text("GB")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Button("清理") {
                        VideoCache.luma.clear()
                        videoCacheSize = 0
                    }
                    .controlSize(.small)
                }
                Text("字幕样式、自动挂载与字幕来源都在「影院 › 字幕」；起播、画面、音频与缓存只在这里定义一次。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                sectionHeader("网络与缓存", icon: "wifi", note: "缓冲、步长、控制条与画中画")
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
    }

    private var hdrDetail: String {
        switch settings.videoHDRMode {
        case .automatic: return "HDR 屏保留，SDR 屏自动映射"
        case .toneMapSDR: return "统一映射到 SDR，颜色最稳"
        case .keepHDR: return "原样输出，适合 HDR 屏"
        }
    }

    private func bufferDetail(_ mode: VideoBufferMode) -> String {
        switch mode {
        case .adaptive: return "弱网自动降档"
        case .smooth: return "优先不卡（默认）"
        case .balanced: return "画质与流畅兼顾"
        case .thrifty: return "最低带宽"
        }
    }

    private func speedSeekTile(seconds: Double,
                               title: String,
                               detail: String) -> some View {
        SpeedSeekTile(seconds: seconds,
                      title: title,
                      detail: detail,
                      selected: abs(settings.videoSeekStep - seconds) < 0.01) {
            settings.videoSeekStep = seconds
        }
    }

    // MARK: - 电视直播

    private var televisionPage: some View {
        Form {
            Section("节目单与回看") {
                Picker("节目单视图", selection: Binding(
                    get: { TVGuideMode(rawValue: tvGuideModeRaw) ?? .timeline },
                    set: { tvGuideModeRaw = $0.rawValue }
                )) {
                    ForEach(TVGuideMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text("时间轴适合看今晚；频道表适合逐台翻。回看与追剧仍在节目单里操作。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("电视播放") {
                Picker("默认线路", selection: Bindable(settings).tvPreferBestSource) {
                    Text("最优源").tag(true)
                    Text("本台线路").tag(false)
                }
                .pickerStyle(.segmented)
                Text("最优源：同名频道在多个电视源里都有时，自动挑画质最高的一条；画面探测也按画质排序。"
                     + "选「本台线路」则先用频道所属源的线路，播放失败再顺延。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                Picker("数字键换台缓冲", selection: Bindable(settings).tvDigitBufferSeconds) {
                    Text("1 秒").tag(1.0)
                    Text("1.5 秒").tag(1.5)
                    Text("2 秒").tag(2.0)
                }
                .pickerStyle(.segmented)
                Text("连续输入多位频道号时等这么久再跳台；画面、音频与缓冲档位统一在「播放」页。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("打开时") {
                Picker("进入网络电视先看到", selection: Binding(
                    get: { store.tvModel.hubTab },
                    set: { store.tvModel.setHubTab($0) }
                )) {
                    Text("夜航").tag(TVHubTab.tonight)
                    Text("节目回看").tag(TVHubTab.guide)
                    Text("直播").tag(TVHubTab.channels)
                }
                .pickerStyle(.segmented)
            }

            Section {
                ForEach(tvCacheStats) { stat in
                    HStack(spacing: 10) {
                        Image(systemName: stat.symbol)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.secondary)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(stat.title)
                                .font(.system(size: 12, weight: .medium))
                            Text(stat.detail)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            if let policy = stat.policy {
                                Text(policy)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(stat.sizeText)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                        if stat.canClear {
                            Button("清理") { clearTVCache(stat.kind) }
                                .controlSize(.small)
                                .disabled(tvCacheBusy)
                        }
                    }
                }

                limitPicker(title: "台标上限",
                            options: TVStorageCenter.logoLimitOptions,
                            selection: $tvLogoLimit,
                            unit: "MB") { value in
                    TVStorageCenter.setLogoLimitMB(value)
                    refreshTVCache()
                }
                limitPicker(title: "画面截帧上限",
                            options: TVStorageCenter.previewLimitOptions,
                            selection: $tvPreviewLimit,
                            unit: "MB") { value in
                    TVStorageCenter.setPreviewLimitMB(value)
                    refreshTVCache()
                }
                limitPicker(title: "节目单保留",
                            options: TVStorageCenter.epgRetentionOptions,
                            selection: $tvEPGRetention,
                            unit: "天") { value in
                    TVStorageCenter.setEPGRetentionDays(value)
                    refreshTVCache()
                }

                HStack {
                    Spacer()
                    Button("全部清理") { clearAllTVCaches() }
                        .controlSize(.small)
                        .disabled(tvCacheBusy)
                }
            } header: {
                Text("直播缓存")
            } footer: {
                Text("清理不会删除电视源；台标 / 截帧达到上限后淘汰最久未用的，节目单超过保留天数自动清理。")
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
    }

    private func limitPicker(title: String,
                             options: [Int],
                             selection: Binding<Int>,
                             unit: String,
                             onPick: @escaping (Int) -> Void) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12))
            Spacer()
            Picker("", selection: Binding(
                get: { selection.wrappedValue },
                set: { value in
                    selection.wrappedValue = value
                    onPick(value)
                }
            )) {
                ForEach(options, id: \.self) { value in
                    Text(value == 0 ? "不限" : "\(value) \(unit)").tag(value)
                }
            }
            .labelsHidden()
            .frame(width: 130)
        }
    }

    private func refreshTVCache() {
        tvLogoLimit = TVStorageCenter.logoLimitMB
        tvPreviewLimit = TVStorageCenter.previewLimitMB
        tvEPGRetention = TVStorageCenter.epgRetentionDays
        tvCacheStats = TVStorageCenter.stats(probeRecords: 0,
                                             sourceCount: store.tvModel.playlists.count)
    }

    private func clearTVCache(_ kind: TVCacheKind) {
        guard !tvCacheBusy else { return }
        tvCacheBusy = true
        Task { @MainActor in
            await TVStorageCenter.clear(kind, model: store.tvModel)
            tvCacheBusy = false
            refreshTVCache()
        }
    }

    private func clearAllTVCaches() {
        guard !tvCacheBusy else { return }
        tvCacheBusy = true
        Task { @MainActor in
            await TVStorageCenter.clearAll(model: store.tvModel)
            tvCacheBusy = false
            refreshTVCache()
        }
    }

    // MARK: - 图像理解

    private var visionPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                LocalModelsSettingsSection(scope: .vision, embedInScrollView: false)
                visionIndexCard
                visionCapabilitiesCard
                visionQualityCard
                visionPerformanceCard
            }
            .padding(.bottom, 22)
        }
        .scrollIndicators(.never)
    }

    private var visionIndexCard: some View {
        visionCard("语义索引", note: "特征向量只存本机，不上传") {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.isAnalyzingIntelligence
                         ? "正在分析 \(store.intelligenceDone.formatted()) / \(store.intelligenceTotal.formatted())"
                         : "\(store.analyzedCount.formatted()) 张已建索引")
                        .font(.system(size: 12, weight: .medium))
                    if store.isAnalyzingIntelligence, store.intelligenceTotal > 0 {
                        ProgressView(value: Double(store.intelligenceDone),
                                     total: Double(store.intelligenceTotal))
                            .progressViewStyle(.linear)
                            .controlSize(.small)
                    }
                    Text("相似照片与语义搜索都基于这组端侧向量")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(store.isAnalyzingIntelligence ? "进行中…" : "重建") {
                    store.reanalyzeIntelligence()
                }
                .controlSize(.small)
                .disabled(!store.canAnalyzeIntelligence || store.isAnalyzingIntelligence)
            }
        }
    }

    private var tagCatalogCount: Int {
        PhotoTagCatalog.shared?.tags.count ?? 0
    }

    private var visionEnabledCount: Int {
        let flags = [settings.visionScene, settings.visionOCR, settings.visionBarcode,
                     settings.visionPeople, settings.visionObjects, settings.visionDocuments,
                     settings.visionColors, settings.visionEmbedding]
        return flags.filter { $0 }.count
    }

    private var visionCapabilitiesCard: some View {
        visionCard("识别能力", note: "已启用 \(visionEnabledCount) / 8 · 关掉后不再执行对应 Vision 请求") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 4),
                      alignment: .leading,
                      spacing: 8) {
                VisionCapabilityTile(icon: "sparkles", title: "场景标签", detail: "SigLIP2 主识别",
                                     isOn: Bindable(settings).visionScene)
                VisionCapabilityTile(icon: "text.viewfinder", title: "文字 OCR", detail: "截图、票据、书页",
                                     isOn: Bindable(settings).visionOCR)
                VisionCapabilityTile(icon: "qrcode.viewfinder", title: "二维码 / 条码", detail: "内容并入搜索",
                                     isOn: Bindable(settings).visionBarcode)
                VisionCapabilityTile(icon: "person.crop.rectangle", title: "人物与构图", detail: "特写 / 半身 / 全身",
                                     isOn: Bindable(settings).visionPeople)
                VisionCapabilityTile(icon: "cube.transparent", title: "物体检测", detail: "标签不足时补充",
                                     isOn: Bindable(settings).visionObjects)
                VisionCapabilityTile(icon: "doc.text.viewfinder", title: "证件与票据", detail: "发票 / 证件校验",
                                     isOn: Bindable(settings).visionDocuments)
                VisionCapabilityTile(icon: "paintpalette", title: "颜色", detail: "主色统计",
                                     isOn: Bindable(settings).visionColors)
                VisionCapabilityTile(icon: "point.3.connected.trianglepath.dotted", title: "特征向量",
                                     detail: "相似与语义检索",
                                     isOn: Bindable(settings).visionEmbedding)
            }
            Text("物体检测默认关闭：只在标签不足时补充，开启会多出约 12% 的分析耗时。")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    private var visionQualityCard: some View {
        visionCard("识别质量与关键词") {
            visionRow("OCR 语言", detail: "语言越多越慢，只勾常用") {
                Menu {
                    ForEach(Self.ocrLanguages, id: \.code) { item in
                        Toggle(item.title, isOn: ocrLanguageBinding(item.code))
                    }
                } label: {
                    Text(ocrLanguageSummary)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            visionDivider
            visionRow("只识别文档区域", detail: "先裁出文档再 OCR，小字命中更高") {
                HStack(spacing: 8) {
                    Picker("", selection: Bindable(settings).visionDocumentMinRatio) {
                        Text("15%").tag(0.15)
                        Text("25%").tag(0.25)
                        Text("35%").tag(0.35)
                    }
                    .labelsHidden()
                    .frame(width: 96)
                    Toggle("", isOn: Bindable(settings).visionDocuments)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
            }
            visionDivider
            visionRow("分析图边长", detail: "越大越准，也越慢") {
                Picker("", selection: Bindable(settings).visionAnalysisPixel) {
                    Text("800").tag(800)
                    Text("1200").tag(1200)
                    Text("1600").tag(1600)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170)
            }
            visionDivider
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("分类置信度")
                        .font(.system(size: 12))
                    Text("调高标签更准但更少")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Slider(value: Bindable(settings).visionConfidence, in: 0.05...0.40)
                    .frame(width: 150)
                Text(String(format: "%.2f", settings.visionConfidence))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }
            visionDivider
            visionRow("每张标签上限", detail: "影响关键词噪声") {
                Picker("", selection: Bindable(settings).visionMaxTags) {
                    Text("10").tag(10)
                    Text("20").tag(20)
                    Text("30").tag(30)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 130)
            }
            visionDivider
            visionToggle("自动写入关键词", detail: "从白名单标签里挑，不是所有标签都写",
                         isOn: Bindable(settings).visionAutoKeywords)
            visionRow("每张自动关键词上限", detail: nil) {
                Picker("", selection: Bindable(settings).visionAutoKeywordLimit) {
                    Text("1").tag(1)
                    Text("3").tag(3)
                    Text("5").tag(5)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 96)
                .disabled(!settings.visionAutoKeywords)
            }
            visionDivider
            visionToggle("把 OCR 文本也写入关键词",
                         detail: "搜索发票号、门票编码时更直接",
                         isOn: Bindable(settings).visionOCRToKeywords)
            visionDivider
            visionToggle("只补未标注照片",
                         detail: "关闭后重跑会覆盖已有自动标签",
                         isOn: Bindable(settings).visionOnlyUnlabeled)
            visionDivider
            visionRow("白名单词表", detail: "\(tagCatalogCount) 个可写标签 · 随模型安装，只写这些") {
                Text(settings.visionAutoKeywords ? "已启用" : "未启用")
                    .font(.system(size: 10.5, design: .rounded))
                    .foregroundStyle(settings.visionAutoKeywords ? Color.accentColor : Color.secondary)
            }
        }
    }

    private var visionPerformanceCard: some View {
        visionCard("性能与相似") {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("相似照片阈值")
                        .font(.system(size: 12))
                    Text("越高越严格，用于相似照片与重复分组预览")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Slider(value: Bindable(settings).visionSimilarThreshold, in: 0.80...0.98)
                    .frame(width: 150)
                Text(String(format: "%.2f", settings.visionSimilarThreshold))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }
            visionDivider
            visionRow("相似返回数量", detail: "一次最多列出几张候选") {
                Picker("", selection: Bindable(settings).visionSimilarCount) {
                    Text("12").tag(12)
                    Text("24").tag(24)
                    Text("48").tag(48)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 130)
            }
            visionDivider
            visionToggle("语义结果参与统一搜索", detail: "关闭后只用关键词与元数据",
                         isOn: Bindable(settings).visionSemanticSearch)
            visionDivider
            HStack {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("重新分析全部照片")
                        .font(.system(size: 12))
                    Text(store.isAnalyzingIntelligence ? "正在后台分析…" : "按当前识别能力与阈值重扫标签、文字与特征向量")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("重新分析…") { store.reanalyzeIntelligence() }
                    .controlSize(.small)
                    .disabled(!store.canAnalyzeIntelligence || store.isAnalyzingIntelligence)
            }
        }
    }

    private static let ocrLanguages: [(code: String, title: String)] = [
        ("zh-Hans", "简中"), ("zh-Hant", "繁中"), ("en-US", "英文"), ("ja-JP", "日文")
    ]

    private var ocrLanguageSummary: String {
        let codes = Set(settings.visionOCRLanguages.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespaces)
        })
        let titles = Self.ocrLanguages.filter { codes.contains($0.code) }.map(\.title)
        return titles.isEmpty ? "简中" : titles.joined(separator: " · ")
    }

    private func ocrLanguageBinding(_ code: String) -> Binding<Bool> {
        Binding(
            get: {
                settings.visionOCRLanguages
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .contains(code)
            },
            set: { enabled in
                var codes = Set(settings.visionOCRLanguages.split(separator: ",").map {
                    $0.trimmingCharacters(in: .whitespaces)
                })
                if enabled { codes.insert(code) } else { codes.remove(code) }
                if codes.isEmpty { codes.insert("zh-Hans") }
                settings.visionOCRLanguages = codes.sorted().joined(separator: ",")
            }
        )
    }

    private func visionCard<Content: View>(_ title: String,
                                           note: String? = nil,
                                           @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                if let note {
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
            }
            content()
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .padding(.horizontal, 24)
    }

    private func visionToggle(_ title: String,
                              detail: String? = nil,
                              isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                if let detail {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private func visionRow<Trailing: View>(_ title: String,
                                           detail: String? = nil,
                                           @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12))
                if let detail {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }

    private var visionDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.06))
            .frame(height: 0.5)
    }

    // MARK: - 数据与来源

    private var connectedSourceCount: Int {
        var count = 0
        if !cloud.mounts.isEmpty { count += 1 }
        if !store.catalogModel.sources.isEmpty { count += 1 }
        if !store.tvModel.playlists.isEmpty { count += 1 }
        if AtlasCatalogLibrary.shared.isLoaded { count += 1 }
        return count
    }

    private var storagePage: some View {
        Form {
            Section {
                connectedRow(
                    icon: "externaldrive",
                    badge: "盘",
                    tint: LumaBrand.violet,
                    title: "网络存储",
                    detail: cloud.mounts.isEmpty
                        ? "未连接 · 支持网盘、SMB 与 WebDAV"
                        : cloud.mounts.prefix(3).map(\.name).joined(separator: " · "),
                    action: "管理"
                ) { store.navigate(to: .cloudStorages) }

                connectedRow(
                    icon: "square.grid.2x2",
                    badge: "站",
                    tint: LumaBrand.mint,
                    title: "网络资源",
                    detail: store.catalogModel.sources.isEmpty
                        ? "未连接 · 站点聚合与海报墙"
                        : "\(store.catalogModel.sources.count) 个站点",
                    action: "管理"
                ) { store.navigate(to: .catalogSources) }

                connectedRow(
                    icon: "tv",
                    badge: "TV",
                    tint: LumaBrand.amber,
                    title: "网络电视",
                    detail: store.tvModel.playlists.isEmpty
                        ? "未连接 · M3U 播放列表"
                        : "\(store.tvModel.playlists.count) 个源 · \(store.tvModel.playlists.filter(\.isEnabled).count) 个已启用",
                    action: "管理"
                ) { store.navigate(to: .iptv) }
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    Text("已连接")
                    Spacer()
                    Text(connectedSourceCount > 0 ? "\(connectedSourceCount) 个来源正常" : "还没有连接来源")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }

            Section("添加来源") {
                HStack(spacing: 8) {
                    IconChoiceTile(icon: "externaldrive",
                                   title: "网盘",
                                   detail: "阿里 / 百度 / 夸克 / 115",
                                   selected: false) { store.presentCloudWizard() }
                    IconChoiceTile(icon: "network",
                                   title: "NAS / WebDAV",
                                   detail: "SMB 与 WebDAV 直读",
                                   selected: false) { store.presentCloudWizard() }
                    IconChoiceTile(icon: "square.grid.2x2",
                                   title: "资源站",
                                   detail: "站点、片单与更新日历",
                                   selected: false) { store.presentCatalogWizard() }
                    IconChoiceTile(icon: "tv",
                                   title: "电视源",
                                   detail: "M3U 地址或本地播放列表",
                                   selected: false) {
                        store.tvModel.setEnabled(true)
                        store.tvModel.showWizard = true
                    }
                }
            }

            Section("星图资料库") {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(AtlasCatalogLibrary.shared.isLoaded ? "catalog.sqlite" : "未加载星图资料库")
                            .font(.system(size: 12, weight: .medium))
                        Text(AtlasCatalogLibrary.shared.path ?? "星图不随安装包内置，需要手动选择一份资料库")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Button(AtlasCatalogLibrary.shared.isLoaded ? "更换…" : "加载…") {
                        AtlasCatalogLibrary.shared.presentPicker()
                    }
                    .controlSize(.small)
                    if AtlasCatalogLibrary.shared.isLoaded {
                        Button("在访达显示") { AtlasCatalogLibrary.shared.revealInFinder() }
                            .controlSize(.small)
                    }
                }
            }

            Section {
                HStack(spacing: 8) {
                    StorageStatTile(title: "图库项目",
                                    value: store.visibleCount.formatted(),
                                    unit: "项")
                    StorageStatTile(title: "本机缓存",
                                    value: byteText(thumbnailCacheSize + videoCacheSize),
                                    unit: nil)
                    StorageStatTile(title: "上次备份",
                                    value: lastBackupText,
                                    unit: nil)
                }
            }
            .listRowBackground(Color.clear)

            Section("空间总览") {
                HStack(spacing: 10) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("缩略图缓存")
                            .font(.system(size: 12, weight: .medium))
                        Text("系统照片与网盘缩略图 · 清理后自动重建")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        cacheBar(thumbnailCacheSize,
                                 max: max(thumbnailCacheSize, videoCacheSize),
                                 color: .accentColor)
                    }
                    Spacer()
                    Text(byteText(thumbnailCacheSize))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button("清理") {
                        store.clearCloudThumbnailCache()
                        store.clearSystemThumbnailCache()
                        thumbnailCacheSize = 0
                    }
                    .controlSize(.small)
                }
                HStack(spacing: 10) {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("视频转码缓存")
                            .font(.system(size: 12, weight: .medium))
                        Text("边下边播与完整转码的临时分片")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        cacheBar(videoCacheSize,
                                 max: max(thumbnailCacheSize, videoCacheSize),
                                 color: LumaBrand.cyan)
                    }
                    Spacer()
                    Text(byteText(videoCacheSize))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Button("清理") {
                        VideoCache.luma.clear()
                        videoCacheSize = 0
                    }
                    .controlSize(.small)
                }
                HStack(spacing: 10) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("海报缓存上限")
                            .font(.system(size: 12, weight: .medium))
                        Text("网络资源与影院的封面；超出后按最久未使用淘汰")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("", selection: Binding(
                        get: { settings.posterCacheLimitGB },
                        set: { value in
                            settings.posterCacheLimitGB = value
                            CatalogArtworkCache.trimToLimit()
                        }
                    )) {
                        ForEach([1, 5, 10, 20, 50], id: \.self) { value in
                            Text("\(value) GB").tag(value)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 100)
                }
                HStack(spacing: 10) {
                    Image(systemName: "cpu")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("本地模型")
                            .font(.system(size: 12, weight: .medium))
                        Text(localModelSizeText)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("管理") { selectedTab = .vision }
                        .controlSize(.small)
                }
            }

            Section("当前图库") {
                HStack(spacing: 10) {
                    Image(systemName: "externaldrive")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(store.containerLibraryPath.map { URL(fileURLWithPath: $0).lastPathComponent }
                             ?? "未连接图库容器")
                            .font(.system(size: 12, weight: .medium))
                        Text(store.containerLibraryPath ?? "系统「照片」图库使用系统存储")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    Button("在访达显示") {
                        if let path = store.containerLibraryPath {
                            NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
                        }
                    }
                    .controlSize(.small)
                    .disabled(store.containerLibraryPath == nil)
                    Button("切换图库…") { store.presentLibraryPicker() }
                        .controlSize(.small)
                    Button("新建图库…") { store.beginNewLibraryFlow() }
                        .controlSize(.small)
                }
                Text("共 \(store.visibleCount.formatted()) 项 · 索引、标签与设置随这个图库保存")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            Section("导入与最近删除") {
                Toggle("将最后一层文件夹创建为相簿", isOn: Bindable(settings).importCreateAlbumsFromFolders)
                Toggle("保留上层文件夹结构", isOn: Bindable(settings).importPreserveFolderStructure)
                    .disabled(!settings.importCreateAlbumsFromFolders)
                Toggle("跳过完全相同的文件", isOn: Bindable(settings).importSkipExactDuplicates)
                Toggle("导入后校验拷贝", isOn: Bindable(settings).importVerifyCopies)
                Picker("最近删除保留", selection: Bindable(settings).trashRetentionDays) {
                    Text("7 天").tag(7)
                    Text("30 天").tag(30)
                    Text("90 天").tag(90)
                    Text("永不").tag(0)
                }
                .pickerStyle(.segmented)
            }

            Section("索引与备份") {
                VaultSettingsView()
            }

            Section("诊断") {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("导出诊断报告")
                            .font(.system(size: 12, weight: .medium))
                        Text(diagnosticsMessage ?? "只含版本、系统、图库路径与最近日志")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("导出") {
                        let url = Diagnostics.exportReport(libraryPath: store.containerLibraryPath)
                        diagnosticsMessage = url == nil ? "导出失败，请查看日志" : "已导出到桌面"
                    }
                    .controlSize(.small)
                }
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("AI 总结最近日志")
                            .font(.system(size: 12, weight: .medium))
                        Text("需要先在「智能」里配置模型")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(aiAssist.diagnosticsLoading ? "读日志中…" : "总结") {
                        Task { await store.summarizeDiagnostics() }
                    }
                    .controlSize(.small)
                    .disabled(aiAssist.diagnosticsLoading)
                }
                HStack(spacing: 10) {
                    Image(systemName: "sliders")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text("大图库自查")
                            .font(.system(size: 12, weight: .medium))
                        Text("测量关键词、搜索与重复分组耗时")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("开始") { showPerformance = true }
                        .controlSize(.small)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
    }

    private func connectedRow(icon: String,
                              badge: String? = nil,
                              tint: Color = .secondary,
                              title: String,
                              detail: String,
                              action: String,
                              handler: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            if let badge {
                Text(badge)
                    .font(.system(size: badge.count > 1 ? 9 : 12.5, weight: .heavy, design: .rounded))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(tint.opacity(0.16)))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(tint.opacity(0.18), lineWidth: 0.6)
                    }
            } else {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button(action) { handler() }
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.10), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 0.6)
                }
                .buttonStyle(.plain)
        }
    }

    /// 缓存占比条：宽度按各项缓存的最大值换算，和设计稿的空间总览一致。
    private func cacheBar(_ value: Int64, max maxValue: Int64, color: Color) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                Capsule()
                    .fill(color.opacity(0.65))
                    .frame(width: max(4, proxy.size.width * CGFloat(Double(value) / Double(max(maxValue, 1)))))
            }
        }
        .frame(height: 3)
        .padding(.top, 3)
    }

    private func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - 关于

    private var aboutPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                AboutBrandHeroView()
                ProductizationSettingsView()
                aboutLegalCard
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    private var aboutLegalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("许可与隐私")
                .font(.system(size: 12.5, weight: .semibold))
            legalRow(icon: "checkmark.shield",
                     title: "隐私说明",
                     detail: "照片、索引与标签都留在本机；密钥写入系统钥匙串",
                     action: "查看") { showPrivacy = true }
            visionDivider
            legalRow(icon: "doc.text",
                     title: "开源许可",
                     detail: "FFmpeg（GPL）、libplacebo（LGPL）与其他依赖",
                     action: "查看") { showLicenses = true }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
    }

    private func legalRow(icon: String,
                          title: String,
                          detail: String,
                          action: String,
                          handler: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(detail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(action) { handler() }
                .controlSize(.small)
        }
    }

    private func legalSheet(title: String, body text: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 16, weight: .bold))
            ScrollView {
                Text(text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("好") {
                    showPrivacy = false
                    showLicenses = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 460, height: 320)
    }

    // MARK: - 状态

    private static let backupDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    private var lastBackupText: String {
        guard let date = store.vaultLastBackupDate else { return "未备份" }
        return Self.backupDateFormatter.string(from: date)
    }

    private func refreshCacheSize() {
        videoCacheSize = VideoCache.luma.totalSize()
        thumbnailCacheSize = store.cloudThumbnailCacheSize() + store.systemThumbnailCacheSize()
    }

    // MARK: - 调试截图（仅 LUMA_SNAPSHOT=1 时生效）

    private var snapshotEnabled: Bool {
        ProcessInfo.processInfo.environment["LUMA_SNAPSHOT"] == "1"
    }

    /// 调试截图：打开设置后自动走完 12 个分页的每一屏，省得手动按 ⌘⇧S。
    private func runSnapshotAutomationIfNeeded() async {
        guard snapshotEnabled else { return }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        for _ in 0..<70 {
            captureAndAdvance()
            try? await Task.sleep(nanoseconds: 1_100_000_000)
        }
    }

    /// 按 ⌘⇧S 截下当前设置页；页面还能往下滚就滚一屏（文件名带序号），
    /// 滚到底才切到下一页，便于整页逐屏对照设计稿。
    private func captureAndAdvance() {
        guard snapshotEnabled else { return }
        // 设置窗固定 1040 宽；主窗口更宽，用尺寸挑出来（窗口标题会随系统状态变化，不可靠）。
        let windows = NSApp.windows.filter {
            $0.isVisible && $0.frame.width > 800 && $0.frame.width < 1200 && $0.frame.height > 400
        }
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first
        else { return }
        let id = CGWindowID(window.windowNumber)
        if let image = CGWindowListCreateImage(.null, .optionIncludingWindow, id,
                                               [.boundsIgnoreFraming, .bestResolution]) {
            let rep = NSBitmapImageRep(cgImage: image)
            if let data = rep.representation(using: .png, properties: [:]) {
                let suffix = snapshotScroll == 0 ? "" : "-\(snapshotScroll)"
                let name = "/tmp/luma-shot-\(selectedTab.rawValue)\(suffix).png"
                try? data.write(to: URL(fileURLWithPath: name))
            }
        }
        if let scroll = snapshotScrollView(in: window.contentView),
           let document = scroll.documentView {
            let clip = scroll.contentView
            let visible = clip.bounds.height
            let next = clip.bounds.origin.y + visible * 0.72
            if next + visible < document.frame.height - 40 {
                clip.scroll(to: NSPoint(x: 0, y: next))
                scroll.reflectScrolledClipView(clip)
                snapshotScroll += 1
                return
            }
        }
        snapshotScroll = 0
        let tabs = SettingsTab.allCases
        if let index = tabs.firstIndex(of: selectedTab) {
            selectedTab = tabs[(index + 1) % tabs.count]
        }
    }

    /// 取内容区里最高的一层 NSScrollView（侧边栏滚动区高度小，页面主体最高）。
    private func snapshotScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        var found: [NSScrollView] = []
        func walk(_ node: NSView) {
            if let scroll = node as? NSScrollView { found.append(scroll) }
            node.subviews.forEach(walk)
        }
        walk(view)
        return found.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }
}

/// 缩略图密度选项：用一排小竖条示意每行张数，选中的用强调色玻璃底。
private struct DensityChip: View {
    let columns: Int
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                HStack(spacing: 2) {
                    ForEach(0..<min(columns, 10), id: \.self) { _ in
                        Capsule()
                            .fill(selected ? Color.accentColor : Color.secondary.opacity(0.4))
                            .frame(width: columns > 6 ? 2.5 : 3.5, height: 10)
                    }
                }
                .frame(height: 10)
                Text("\(columns) 张")
                    .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.045))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.6) : Color.primary.opacity(0.08),
                                  lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("每行 \(columns) 张")
        .accessibilityLabel("每行 \(columns) 张")
    }
}

/// 识别能力卡：图标 + 标题 + 小字，右上角小开关；整卡可点。
private struct VisionCapabilityTile: View {
    let icon: String
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                        .frame(width: 20, height: 20)
                        .background((isOn ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05)),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Spacer(minLength: 0)
                    Toggle("", isOn: $isOn)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .allowsHitTesting(false)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: isOn ? .semibold : .medium))
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? Color.accentColor.opacity(0.09) : Color.primary.opacity(0.03))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isOn ? Color.accentColor.opacity(0.40) : Color.primary.opacity(0.07),
                                  lineWidth: 0.9)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
    }
}

/// 设置全局搜索的一条索引项：点一下跳到对应分页。
private struct SettingsSearchEntry: Identifiable {
    let title: String
    let keywords: String
    let tab: SettingsTab

    var id: String { "\(tab.rawValue)-\(title)" }
}

/// 搜索面板的一行：图标 + 标题/所在页 + 回车提示；悬停时整行高亮。
private struct SearchResultRow: View {
    let entry: SettingsSearchEntry
    let highlighted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: entry.tab.symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 22, height: 22)
                    .background(Color.accentColor.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(entry.tab.title)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 6)
                Image(systemName: highlighted ? "return" : "arrow.turn.down.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(highlighted ? Color.accentColor : Color.secondary.opacity(0.55))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(highlighted ? Color.accentColor.opacity(0.09) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct StorageStatTile: View {
    let title: String
    let value: String
    let unit: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let unit {
                    Text(unit)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.6)
        }
    }
}

/// 设置卡片悬停：跟随外观里的「卡片悬停放大」开关，只做轻微抬升与投影。
struct SettingsHoverLift: ViewModifier {
    @Environment(AppSettings.self) private var settings
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(hovering && settings.hoverLift ? 1.012 : 1)
            .shadow(color: .black.opacity(hovering && settings.hoverLift ? 0.12 : 0),
                    radius: 7, y: 2)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

extension View {
    /// 设置里的小卡片统一悬停反馈。
    func settingsHoverLift() -> some View { modifier(SettingsHoverLift()) }
}

private struct IconChoiceTile: View {
    let icon: String
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(height: 19)
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.17),
                                                                  Color.accentColor.opacity(0.07)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(6)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
    }
}

/// 纯文字单选卡：标题 + 一行说明，选中时强调色描边。
private struct OptionTile: View {
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.17),
                                                                  Color.accentColor.opacity(0.07)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
    }
}

/// 紧凑开关卡：标题与开关同一行，小字在下。
private struct ToggleTile: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Toggle("", isOn: $isOn)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .allowsHitTesting(false)
                }
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isOn ? Color.accentColor.opacity(0.42) : Color.primary.opacity(0.07),
                                  lineWidth: 0.9)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
    }
}

/// 步长卡：人形 + 速度线，走得越快线条越密。
private struct SpeedSeekTile: View {
    let seconds: Double
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void

    private var figure: String {
        seconds >= 3 ? "figure.run" : "figure.walk"
    }

    private var trailCount: Int {
        switch seconds {
        case ..<3: return 1
        case ..<5: return 2
        case ..<10: return 3
        default: return 3
        }
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 2) {
                    HStack(spacing: 2) {
                        ForEach(0..<trailCount, id: \.self) { index in
                            Capsule()
                                .fill(Color.accentColor.opacity(0.22 + Double(index) * 0.10))
                                .frame(width: seconds >= 10 ? 5 : 7, height: 2)
                        }
                    }
                    Image(systemName: figure)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                }
                .frame(height: 24)
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.15),
                                                                  Color.accentColor.opacity(0.06)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
    }
}

/// 控制条位置卡：顶栏融合 / 底部悬浮的迷你画面示意。
private struct ControlPlacementTile: View {
    let placement: VideoControlPlacement
    let selected: Bool
    let action: () -> Void

    private var isTop: Bool { placement == .topIntegrated }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                videoMock
                Text(isTop ? "顶栏融合" : "底部悬浮")
                    .font(.system(size: 12, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                Text(isTop ? "并入窗口顶栏，画面完整，不遮挡字幕" : "深色悬浮条贴在画面底部，可拖动")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(9)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.16),
                                                                  Color.accentColor.opacity(0.06)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(6)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 一小格「视频画面」：深色画面 + 字幕条 + 对应位置的控制条。
    private var videoMock: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(LinearGradient(colors: [Color.black.opacity(0.80),
                                              Color.black.opacity(0.52)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))

            // 画面里的一点高光，避免整块死黑
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(Color.white.opacity(0.07))
                .frame(width: 46, height: 18)
                .offset(x: -38, y: 4)

            // 字幕条
            Capsule()
                .fill(Color.white.opacity(0.55))
                .frame(width: 52, height: 3)
                .offset(x: 18, y: isTop ? 9 : 4)

            if isTop {
                HStack(spacing: 3) {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                    Capsule()
                        .fill(Color.primary.opacity(0.55))
                        .frame(width: 34, height: 3.5)
                    Capsule()
                        .fill(Color.primary.opacity(0.30))
                        .frame(width: 10, height: 3.5)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 4, weight: .bold))
                        .foregroundStyle(Color.primary.opacity(0.45))
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(.ultraThinMaterial, in: Capsule())
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(.top, 4)
            } else {
                VStack(spacing: 3) {
                    Spacer(minLength: 0)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color.black.opacity(0.62))
                        .frame(height: 15)
                        .overlay {
                            VStack(spacing: 2.5) {
                                HStack(spacing: 2) {
                                    Circle().fill(Color.white.opacity(0.85)).frame(width: 3.5, height: 3.5)
                                    Capsule().fill(Color.white.opacity(0.55)).frame(height: 1.6)
                                    Circle().fill(Color.white.opacity(0.85)).frame(width: 3.5, height: 3.5)
                                }
                                HStack(spacing: 2) {
                                    ForEach(0..<5, id: \.self) { index in
                                        Capsule()
                                            .fill(Color.white.opacity(index == 1 ? 0.75 : 0.35))
                                            .frame(width: index == 2 ? 9 : 5, height: 2.5)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .padding(.horizontal, 5)
                        }
                        .padding(.horizontal, 3)
                }
                .padding(.bottom, 3)
            }
        }
        .frame(height: 40)
    }
}

/// 画面显示卡：一格迷你画面，适应留边 / 填充裁切 / 拉伸变形 / 原始 1:1。
private struct FramingTile: View {
    let mode: VideoFramingMode
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                frameMock
                Text(mode.title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Text(shortDetail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.16),
                                                                  Color.accentColor.opacity(0.06)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(mode.detail)
        .settingsHoverLift()
    }

    private var shortDetail: String {
        switch mode {
        case .fit: return "完整画面留黑边"
        case .fill: return "铺满并裁掉边缘"
        case .stretch: return "铺满但会变形"
        case .actualSize: return "1:1 不缩放"
        }
    }

    /// 迷你画面：深色底 + 不同摆法的「片源」，让人一眼看出四种显示方式的差别。
    private var frameMock: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(LinearGradient(colors: [Color.black.opacity(0.82),
                                              Color.black.opacity(0.56)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            screen
        }
        .frame(height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private var screen: some View {
        switch mode {
        case .fit:
            // 画面完整落在框里，四周留黑边
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Color.white.opacity(0.30))
                .frame(width: 52, height: 29)
        case .fill:
            // 画面比可见窗口大，只露出中间一块
            ZStack {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.white.opacity(0.20))
                    .frame(width: 92, height: 48)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.62), lineWidth: 0.8)
                    .frame(width: 58, height: 30)
            }
        case .stretch:
            // 圆被横向拉开，示意比例失真
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.white.opacity(0.28))
                .frame(width: 88, height: 46)
                .overlay {
                    Circle()
                        .fill(Color.black.opacity(0.30))
                        .frame(width: 16, height: 16)
                        .scaleEffect(x: 1.7, y: 0.62)
                }
        case .actualSize:
            // 超出画面被裁切，只留 1:1 标识
            ZStack {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.white.opacity(0.24))
                    .frame(width: 96, height: 40)
                Text("1:1")
                    .font(.system(size: 7.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.72))
            }
        }
    }
}

/// 带小示意图的单选卡片：图在上、标题在下，选中时用强调色玻璃底。
private struct ChoiceTile<Preview: View>: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    let preview: Preview

    init(title: String,
         selected: Bool,
         action: @escaping () -> Void,
         @ViewBuilder preview: () -> Preview) {
        self.title = title
        self.selected = selected
        self.action = action
        self.preview = preview()
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                preview
                    .frame(height: 30)
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.8))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.16),
                                                                  Color.accentColor.opacity(0.06)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .settingsHoverLift()
        .accessibilityLabel(title)
    }
}

/// 网格 / 相簿 / 人物 / 查看器的迷你示意图。
private struct MiniLayoutPreview: View {
    enum Kind {
        case actualGrid, squareGrid, masonry, list
        case albumGrid, albumList, collage
        case peopleCircle, peopleRounded
        case windowViewer, fullscreenViewer
    }

    let kind: Kind
    @Environment(\.colorScheme) private var scheme

    private var line: Color { Color.primary.opacity(0.28) }
    private var fill: Color { Color.primary.opacity(scheme == .dark ? 0.20 : 0.11) }

    var body: some View {
        HStack(spacing: 3) {
            switch kind {
            case .actualGrid:
                tile(width: 9, height: 20)
                tile(width: 9, height: 14)
                tile(width: 9, height: 23)
            case .squareGrid:
                tile(width: 13, height: 13)
                tile(width: 13, height: 13)
                tile(width: 13, height: 13)
            case .masonry:
                VStack(spacing: 3) {
                    tile(width: 10, height: 12)
                    tile(width: 10, height: 15)
                }
                VStack(spacing: 3) {
                    tile(width: 10, height: 16)
                    tile(width: 10, height: 11)
                }
                VStack(spacing: 3) {
                    tile(width: 10, height: 9)
                    tile(width: 10, height: 18)
                }
            case .list:
                VStack(spacing: 4) {
                    listRow
                    listRow
                    listRow
                }
            case .albumGrid:
                tile(width: 18, height: 13)
                tile(width: 18, height: 13)
            case .albumList:
                VStack(spacing: 4) {
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 10, height: 10)
                        Capsule().fill(line).frame(width: 22, height: 2.5)
                    }
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 10, height: 10)
                        Capsule().fill(line).frame(width: 22, height: 2.5)
                    }
                }
            case .collage:
                tile(width: 13, height: 28)
                VStack(spacing: 3) {
                    tile(width: 13, height: 12)
                    tile(width: 13, height: 12)
                }
            case .peopleCircle:
                Circle().fill(fill).frame(width: 15, height: 15)
                Circle().fill(fill).frame(width: 15, height: 15)
                Circle().fill(fill).frame(width: 15, height: 15)
            case .peopleRounded:
                RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 15, height: 15)
                RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 15, height: 15)
                RoundedRectangle(cornerRadius: 4).fill(fill).frame(width: 15, height: 15)
            case .windowViewer:
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 9, height: 26)
                    RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 22, height: 26)
                    RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 9, height: 26)
                }
            case .fullscreenViewer:
                RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 40, height: 26)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tile(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
            .fill(fill)
            .frame(width: width, height: height)
    }

    private var listRow: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(fill).frame(width: 9, height: 9)
            Capsule().fill(line).frame(width: 34, height: 2.5)
        }
    }
}

/// 带小示意的开关卡：示意在上，标题与开关同行，小字在下。
private struct VisualToggleCard<Preview: View>: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    let preview: Preview

    init(title: String,
         detail: String,
         isOn: Binding<Bool>,
         @ViewBuilder preview: () -> Preview) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
        self.preview = preview()
    }

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                preview
                    .frame(height: 24)
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Toggle("", isOn: $isOn)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .allowsHitTesting(false)
                }
                Text(detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? Color.accentColor.opacity(0.07) : Color.primary.opacity(0.03))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isOn ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07),
                                  lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// 悬停预览示意：进度条上方浮出该时间点的缩略帧。
private struct ScrubPreviewVisual: View {
    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(spacing: 1) {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Color.accentColor.opacity(0.28))
                    .frame(width: 30, height: 16)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 7))
                            .foregroundStyle(Color.accentColor.opacity(0.8))
                    }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.16)).frame(width: 58, height: 2.5)
                    Rectangle().fill(Color.accentColor).frame(width: 26, height: 2.5)
                    Circle().fill(Color.accentColor).frame(width: 6, height: 6).offset(x: 23)
                }
                .frame(width: 58)
            }
            Spacer(minLength: 0)
        }
    }
}

/// 形象化的开关卡：小示意 + 标题与开关同行 + 小字说明。
private struct FeatureToggleCard: View {
    let symbol: String
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background((isOn ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.05)),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? Color.accentColor.opacity(0.07) : Color.primary.opacity(0.03))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isOn ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07),
                                  lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// 打开方式选项：图标 + 短标题的玻璃卡片，选中的用强调色描边与浅底。
private struct OpenModeTile: View {
    let mode: PhotoOpenMode
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: mode.icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(height: 18)
                Text(mode.shortTitle)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Text(mode.detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.16),
                                                                  Color.accentColor.opacity(0.06)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(6)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
    }
}
