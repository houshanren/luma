import AppKit
import SwiftUI

/// 助手自己的设置窗口：左侧四组九项，右侧卡片。
/// 与系统设置 › AI 助手分工：系统设置只负责接入、启用与数据；行为配置都在这里。
struct AIAssistantSettingsWindow: View {
    @Environment(LibraryStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismissWindow) private var dismissWindow

    @AppStorage("ai.surface.autoHide") private var autoHide = true

    @State private var page: AISettingsPage = .overview
    @State private var skillQuery = ""
    @State private var busyConnector: String?
    @State private var showMemorySheet = false
    @State private var showScheduleSheet = false
    @State private var showTaskCenter = false
    @State private var showAuditLog = false
    /// 安全页的审计预览：进页面时读一次，打开面板后回来再读一次。
    @State private var auditPreview: [AIAuditRecord] = []
    @State private var confirmClear = false
    @State private var confirmReset = false
    /// 「始终允许」存在 UserDefaults，清除后靠它刷新列表。
    @State private var approvalMemoryRevision = 0
    /// 「推荐偏好」同样存在 UserDefaults，清除后靠它刷新。
    @State private var followUpAffinityRevision = 0

    /// 只给 TestKit 截图用：按页面 id（overview / chat / tools …）打开时直接落页。
    init(initialPageID: String? = nil) {
        if let initialPageID, let page = AISettingsPage(rawValue: initialPageID) {
            _page = State(initialValue: page)
        }
    }

    private var mcp: MCPService { MCPService.shared }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().opacity(0.45)
            detail
        }
        .frame(minWidth: 880, minHeight: 600)
        .background(backdrop)
        .tint(settings.accentColor)
        .accentColor(settings.accentColor)
        .sheet(isPresented: $showMemorySheet) {
            AIMemorySheet()
                .environment(store)
                .environment(settings)
        }
        .sheet(isPresented: $showScheduleSheet) {
            AIScheduleSheet()
                .environment(store)
                .environment(settings)
        }
        .sheet(isPresented: $showTaskCenter) {
            AITaskCenterSheet()
                .environment(store)
                .environment(settings)
        }
        .sheet(isPresented: $showAuditLog, onDismiss: {
            auditPreview = store.loadAIAuditRecords(limit: 40)
        }) {
            AIAuditLogSheet()
                .environment(store)
                .environment(settings)
        }
        .confirmationDialog("清空当前对话？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) {
                store.clearAIConversation()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只清空聊天记录；成果物、记忆与定时任务不受影响。")
        }
        .confirmationDialog("重置所有助手设置？", isPresented: $confirmReset) {
            Button("重置", role: .destructive) {
                resetSettings()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("九项设置恢复默认；成果物、记忆条目与定时任务不会被删除。")
        }
    }

    // MARK: - 侧栏

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(colors: [Color.accentColor,
                                                      Color.accentColor.opacity(0.62)],
                                             startPoint: .topLeading,
                                             endPoint: .bottomTrailing))
                    Image(systemName: "sparkles")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("助手设置")
                        .font(.system(size: 13, weight: .semibold))
                    Text("只作用于 AI 助手")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(AISettingsPage.groups) { group in
                        Text(group.title)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 18)
                            .padding(.top, 12)
                            .padding(.bottom, 4)
                        ForEach(group.pages) { item in
                            navItem(item)
                        }
                    }
                }
                .padding(.bottom, 12)
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(store.aiConfigurationReady ? Color.green : Color.orange)
                        .frame(width: 5, height: 5)
                    Text("\(store.aiConfig.provider.title) · \(store.aiConfig.model)")
                        .font(.system(size: 9.5, weight: .medium))
                        .lineLimit(1)
                }
                Text(mcp.status)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .frame(width: 216)
        .background(Color.primary.opacity(0.025))
    }

    private func navItem(_ item: AISettingsPage) -> some View {
        let selected = page == item
        return Button {
            page = item
        } label: {
            HStack(spacing: 8) {
                Image(systemName: item.symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 17)
                Text(item.title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(0.78))
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(selected ? Color.accentColor.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 9)
    }

    // MARK: - 右侧

    private var detail: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.35)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    pageContent
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("AI 助手设置")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .tracking(0.6)
                Text(page.title)
                    .font(.system(size: 19, weight: .semibold))
                Text(page.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("完成") {
                dismissWindow(id: "ai-settings")
            }
            .controlSize(.regular)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .overview: overviewPage
        case .chat: chatPage
        case .tools: toolsPage
        case .skills: skillsPage
        case .connectors: connectorsPage
        case .mcp: mcpPage
        case .safety: safetyPage
        case .automation: automationPage
        case .appearance: appearancePage
        }
    }

    private var backdrop: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(colors: [Color.accentColor.opacity(0.07), .clear],
                           startPoint: .topLeading, endPoint: .center)
        }
        .ignoresSafeArea()
    }

    // MARK: - 概览

    private var overviewPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            overviewHero
            card("默认行为", icon: "slider.horizontal.3", note: "新对话按这里开始") {
                VStack(alignment: .leading, spacing: 10) {
                    modeTiles
                    Divider().opacity(0.35)
                    approvalTiles
                }
            }
            usageCard(title: "用量", note: "只统计助手自己发起的请求")
            recentTaskCard
        }
    }

    private var overviewHero: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Color.accentColor.opacity(0.88),
                                                  Color.accentColor.opacity(0.45)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 5) {
                Text("\(store.aiConfig.provider.title) · \(store.aiConfig.model)")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 5) {
                    chip(store.aiConfigurationReady ? "模型已配置" : "待配置模型",
                         tint: store.aiConfigurationReady ? .green : .orange)
                    chip(store.aiHasAPIKey ? "Key 已保存" : "无 Key",
                         tint: store.aiHasAPIKey ? .green : .secondary)
                    chip(store.aiConfig.mode.title, tint: .accentColor)
                    chip(store.aiConfig.approval.title, tint: .secondary)
                    chip(store.aiSurfaceMode.title, tint: .secondary)
                }
            }
            Spacer(minLength: 6)
            Button("打开助手") {
                store.presentAIWorkspace()
                dismissWindow(id: "ai-settings")
            }
            .controlSize(.small)
        }
        .padding(14)
        .background(
            LinearGradient(colors: [Color.accentColor.opacity(0.10),
                                    Color.accentColor.opacity(0.03)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.accentColor.opacity(0.16), lineWidth: 1)
        )
    }

    private var modeTiles: some View {
        HStack(spacing: 8) {
            ForEach(AIMode.allCases) { mode in
                selectTile(symbol: mode.symbol,
                           title: mode.title,
                           detail: mode.detail,
                           selected: store.aiConfig.mode == mode) {
                    store.aiConfig.mode = mode
                    store.saveAIConfig()
                }
            }
        }
    }

    private var approvalTiles: some View {
        HStack(spacing: 8) {
            ForEach(AIApprovalMode.allCases) { mode in
                selectTile(symbol: mode.symbol,
                           title: mode.title,
                           detail: mode.detail,
                           selected: store.aiConfig.approval == mode) {
                    store.aiConfig.approval = mode
                    store.saveAIConfig()
                }
            }
        }
    }

    private func usageCard(title: String, note: String) -> some View {
        let metrics = AITaskMetricsSummary(records: store.aiTaskRecords)
        let prompt = store.aiTaskRecords.reduce(0) { $0 + $1.promptTokens }
        let completion = store.aiTaskRecords.reduce(0) { $0 + $1.completionTokens }
        let rate = metrics.successRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—"
        let latency = metrics.medianFirstTokenMs.map { String(format: "%.1fs", Double($0) / 1000) } ?? "—"
        return card(title, icon: "chart.bar.xaxis", note: note) {
            HStack(spacing: 0) {
                statTile("请求", "\(metrics.total)", "失败 \(metrics.failed) · 停止 \(metrics.cancelled)")
                statTile("tokens", tokenText(prompt + completion), "in \(prompt) / out \(completion)")
                statTile("首字中位", latency, "端点不返回时为空")
                statTile("成功率", rate, "近 \(metrics.total) 次")
            }
        }
    }

    private var recentTaskCard: some View {
        card("最近任务", icon: "clock.arrow.circlepath", note: "关闭助手后仍会继续执行") {
            if let task = store.aiTaskRecords.first {
                row(task.title,
                    subtitle: "\(task.status.title) · 工具 \(task.toolSteps) 次 · \(Self.timeFormatter.string(from: task.startedAt))") {
                    Button("任务中心") {
                        showTaskCenter = true
                    }
                    .controlSize(.small)
                }
            } else {
                Text("还没有运行过任务。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 对话

    private var chatPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            card("角色提示词", icon: "text.quote",
                 note: "所有对话共用这一份；留空即回到内置默认，不切换角色") {
                VStack(alignment: .leading, spacing: 8) {
                    TextEditor(text: personaBinding)
                        .font(.system(size: 11.5))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 92, maxHeight: 148)
                        .padding(8)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                    HStack(spacing: 6) {
                        Text(store.aiConfig.personaPrompt.isEmpty ? "内置默认" : "自定义")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.10), in: Capsule())
                        Text("\(personaCount) / \(AILibraryContext.personaPromptLimit) 字")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 6)
                        Button("恢复默认") {
                            store.aiConfig.personaPrompt = ""
                            store.saveAIConfig()
                        }
                        .controlSize(.small)
                        .disabled(store.aiConfig.personaPrompt.isEmpty)
                    }
                    Text("只写身份、语气与通用约束；工具规则与业务细节由内置提示词负责。")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }
            card("会话模式", icon: "circle.grid.2x2", note: "决定回答深度、工具轮数与上下文规模") {
                modeTiles
            }
            card("回复与上下文", icon: "text.alignleft", note: "控制速度、费用与记忆长度") {
                VStack(spacing: 0) {
                    segmentRow("回复长度上限", subtitle: "太长会拖慢并增加费用",
                               options: [("800", 800), ("1200", 1200), ("2000", 2000)],
                               selection: configBinding(\.maxTokens))
                    dividerRow
                    segmentRow("携带历史轮数", subtitle: "深度模式内部会自动放大",
                               options: [("4", 4), ("6", 6), ("10", 10), ("20", 20)],
                               selection: configBinding(\.historyRounds))
                    dividerRow
                    segmentRow("工具调用轮数上限", subtitle: "批量整理调高，日常调低省 token",
                               options: [("20", 20), ("80", 80), ("150", 150)],
                               selection: configBinding(\.maxToolRounds))
                    dividerRow
                    segmentRow("温度", subtitle: "默认 0.2；创作类任务可调高",
                               options: [("0.2", 0.2), ("0.5", 0.5), ("0.7", 0.7)],
                               selection: configBinding(\.temperature))
                    dividerRow
                    switchRow("流式输出", subtitle: "关闭后整段回答一次性出现",
                              isOn: configBinding(\.streaming))
                }
            }
            card("图片理解", icon: "photo.badge.checkmark", note: "默认只发本地 Vision 标签与 OCR") {
                VStack(spacing: 0) {
                    switchRow("发送图片缩略图", subtitle: "关掉只发元数据，更省 token",
                              isOn: configBinding(\.includeImages))
                    dividerRow
                    segmentRow("单次最多图片", subtitle: "图片越多费用越高",
                               options: [("2", 2), ("4", 4), ("6", 6)],
                               selection: configBinding(\.maxImages))
                }
            }
        }
    }

    // MARK: - 工具

    private var toolsPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            card("能力面", icon: "circle.grid.2x2.fill",
                 note: "模型只看到 \(AICapabilityCatalog.capabilities.count) 个基础能力，具体对象与动作由 ref / 动作注册表发现") {
                VStack(alignment: .leading, spacing: 10) {
                    row("基础能力",
                        subtitle: "\(AICapabilityCatalog.availableIDs(webEnabled: store.aiConfig.webAccessEnabled).count) 个当前可用 · \(AICommandRegistry.actions.count) 个动作")
                    dividerRow
                    switchRow("联网能力",
                              subtitle: "网页检索（国内站点优先）、读取网页、理解网络图片与播放视频直链；不发送图库内容",
                              isOn: configBinding(\.webAccessEnabled))
                    dividerRow
                    VStack(alignment: .leading, spacing: 5) {
                        Text("联网解析服务")
                            .font(.system(size: 11))
                        Text("抖音 / 快手等站点页没有公开直链，填一个自建解析服务（GET ?url=<分享页>，返回 JSON 的 play_url / url）。小红书笔记内置解析，不需要填。")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                        plainField("https://your-host/resolve",
                                   text: configBinding(\.webResolveEndpoint))
                    }
                    .padding(.vertical, 4)
                }
            }
            card("动作领域", icon: "list.bullet.rectangle", note: "全部写操作统一走 operate，并弹审批与 diff") {
                VStack(spacing: 0) {
                    ForEach(actionDomainRows) { row in
                        HStack(spacing: 7) {
                            Image(systemName: row.symbol)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 16)
                            Text(row.title)
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 6)
                            Text("\(row.count) 个动作")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .padding(.vertical, 5)
                    }
                    dividerRow
                    row("合计", subtitle: "\(AICommandRegistry.actions.count) 个动作 · \(AICommandRegistry.domains.count) 个领域 · \(mcp.tools.count) 个连接器")
                }
            }
        }
    }

    // MARK: - 技能

    private var skillsPage: some View {
        card("技能", icon: "wand.and.stars",
             note: "\(AISkillLibrary.skills.count) 个内置，一键填入或直接执行") {
            VStack(alignment: .leading, spacing: 10) {
                searchField("搜索技能", text: $skillQuery)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 214), spacing: 8)],
                          alignment: .leading, spacing: 8) {
                    ForEach(filteredSkills) { skill in
                        skillTile(skill)
                    }
                }
                Text("技能只组合提示词与只读工具；执行写操作仍走审批。")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var filteredSkills: [AISkill] {
        let keyword = skillQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return AISkillLibrary.skills }
        return AISkillLibrary.skills.filter {
            $0.title.lowercased().contains(keyword) || $0.summary.lowercased().contains(keyword)
        }
    }

    private func skillTile(_ skill: AISkill) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: skill.symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20, height: 20)
                    .background(Color.accentColor.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(skill.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if skill.writes {
                    chip("会修改", tint: .orange)
                }
            }
            Text(skill.summary)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Text(skill.domain)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                Button("填入") {
                    store.fillAISkill(skill)
                    dismissWindow(id: "ai-settings")
                }
                .controlSize(.mini)
                Button("执行") {
                    store.runAISkill(skill)
                    dismissWindow(id: "ai-settings")
                }
                .controlSize(.mini)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: - 连接器

    private var connectorsPage: some View {
        card("连接器", icon: "puzzlepiece.extension",
             note: "预设服务，添加后工具进入能力列表") {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 214), spacing: 8)],
                          alignment: .leading, spacing: 8) {
                    ForEach(AIConnectorMarket.presets) { preset in
                        connectorTile(preset)
                    }
                }
                HStack(spacing: 8) {
                    Text("第三方连接器的工具逐次审批，只透传白名单环境变量。")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 8)
                    Button("打开配置目录") {
                        revealMCPConfig()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func connectorTile(_ preset: AIConnectorPreset) -> some View {
        let added = isConnectorAdded(preset)
        let busy = busyConnector == preset.id
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: preset.symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20, height: 20)
                    .background(Color.accentColor.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(preset.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if added {
                    chip("已添加", tint: .green)
                }
            }
            Text(preset.summary)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Text(preset.command)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                Button(busy ? "添加中…" : "添加") {
                    addConnector(preset)
                }
                .controlSize(.mini)
                .disabled(added || busy)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: - MCP

    private var mcpPage: some View {
        card("MCP 服务", icon: "server.rack",
             note: "stdio 拉起独立进程；失败不影响本地工具") {
            VStack(alignment: .leading, spacing: 0) {
                row(mcp.status,
                    subtitle: "\(mcp.serverCount) 个服务器 · \(mcp.tools.count) 个工具") {
                    Button("重载") {
                        Task { await store.refreshMCPTools() }
                    }
                    .controlSize(.small)
                    Button("配置目录") {
                        revealMCPConfig()
                    }
                    .controlSize(.small)
                }
                let names = mcp.configuredServerNames
                if names.isEmpty {
                    dividerRow
                    Text("还没有配置 MCP 服务器。到「连接器」添加预设，或编辑 mcp.json。")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(names, id: \.self) { name in
                        dividerRow
                        row(name, subtitle: "\(toolCount(for: name)) 个工具 · \(mcp.serverCount > 0 ? "已连接" : "未连接")") {
                            chip(toolCount(for: name) > 0 ? "运行中" : "未连接",
                                 tint: toolCount(for: name) > 0 ? .green : .secondary)
                        }
                    }
                }
                dividerRow
                Text("外部工具默认不可「始终允许」；连接失败不会影响本地工具。")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - 安全

    private var safetyPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            card("写操作审批", icon: "checkmark.shield",
                 note: "不会永久删除原图，编辑始终保留原图") {
                approvalTiles
            }
            card("记住的允许", icon: "hand.raised",
                 note: "仅限可逆写；高风险与外部连接器永不记忆") {
                if store.aiAlwaysAllowedTools.isEmpty {
                    Text("还没有记住任何工具。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else {
                    row("\(store.aiAlwaysAllowedTools.count) 个工具已记住「始终允许」",
                        subtitle: store.aiAlwaysAllowedTools.sorted().prefix(4).joined(separator: " · ")) {
                        Button("清除") {
                            store.forgetAllAIAlwaysAllowedTools()
                            approvalMemoryRevision &+= 1
                        }
                        .controlSize(.small)
                    }
                }
            }
            .id(approvalMemoryRevision)
            card("推荐偏好", icon: "sparkles",
                 note: "只记「接着可以」被点了几次，不做画像") {
                if store.aiFollowUpAffinity.isEmpty {
                    Text("还没有点过推荐；点过之后常用建议会排在前面。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else {
                    row("已按 \(store.aiFollowUpAffinity.count) 条推荐调整顺序",
                        subtitle: "只影响排列与「常用」标记") {
                        Button("清除") {
                            store.forgetAIFollowUpAffinity()
                            followUpAffinityRevision &+= 1
                        }
                        .controlSize(.small)
                    }
                }
            }
            .id(followUpAffinityRevision)
            card("检查点与撤销", icon: "arrow.uturn.backward.circle",
                 note: "所有写操作都有检查点，可逐条撤销") {
                row("可撤销的操作",
                    subtitle: "本会话 \(store.aiUndoLog.count) 条检查点") {
                    Button("任务中心") {
                        showTaskCenter = true
                    }
                    .controlSize(.small)
                }
            }
            card("审计日志", icon: "list.bullet.rectangle",
                 note: "每次工具调用一行；不含图片内容与 API Key") {
                VStack(alignment: .leading, spacing: 8) {
                    if auditPreview.isEmpty {
                        Text("还没有审计记录。助手调用工具后会自动写入。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    } else {
                        let failures = auditPreview.filter { !$0.isOK }.count
                        row("最近 \(auditPreview.count) 条 · 失败 \(failures)",
                            subtitle: "\(auditPreview[0].tool) · \(auditPreview[0].summary.isEmpty ? "无摘要" : auditPreview[0].summary)") {
                            Button("查看") {
                                showAuditLog = true
                            }
                            .controlSize(.small)
                        }
                    }
                    HStack(spacing: 8) {
                        Button("打开审计面板") {
                            showAuditLog = true
                        }
                        .controlSize(.small)
                        Button("在 Finder 中显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([store.aiAuditLogURL])
                        }
                        .controlSize(.small)
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .task {
            auditPreview = store.loadAIAuditRecords(limit: 40)
        }
    }

    // MARK: - 自动化

    private var automationPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            card("定时任务", icon: "clock.badge.checkmark", note: "到点自动跑只读任务") {
                VStack(alignment: .leading, spacing: 0) {
                    if store.aiSchedules.isEmpty {
                        Text("还没有定时任务。新建后到点自动跑一轮只读任务。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.aiSchedules) { task in
                            HStack(spacing: 8) {
                                Image(systemName: "clock")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 20, height: 20)
                                    .background(Color.accentColor.opacity(0.10),
                                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("\(task.cadenceText) · \(task.title)")
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .lineLimit(1)
                                    Text(task.prompt)
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Button("立即运行") {
                                    store.runAIScheduleNow(task.id)
                                }
                                .controlSize(.mini)
                                Toggle("", isOn: Binding(
                                    get: { task.isEnabled },
                                    set: { _ in store.toggleAISchedule(task.id) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                    dividerRow
                    HStack(spacing: 8) {
                        Button("新建任务") {
                            showScheduleSheet = true
                        }
                        .controlSize(.small)
                        Button("管理全部") {
                            showScheduleSheet = true
                        }
                        .controlSize(.small)
                        Spacer(minLength: 0)
                    }
                }
            }
            card("长期记忆", icon: "brain", note: "跨对话保留的偏好，只作为参考") {
                row("\(store.aiMemories.filter(\.isEnabled).count) / \(store.aiMemories.count) 条启用",
                    subtitle: "不会覆盖你当前说的话") {
                    Button("管理记忆") {
                        showMemorySheet = true
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: - 外观与用量

    private var appearancePage: some View {
        VStack(alignment: .leading, spacing: 12) {
            card("窗口与呈现", icon: "rectangle.on.rectangle", note: "提问时助手从哪里出现") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ForEach(AISurfaceMode.presentations) { mode in
                            surfaceTile(mode)
                        }
                    }
                    switchRow("沉浸内容时自动让位",
                              subtitle: "看图、播放与编辑时先收起",
                              isOn: $autoHide)
                }
            }
            card("快捷键", icon: "command", note: "与系统设置 › 快捷键同一份数据") {
                VStack(spacing: 0) {
                    shortcutRow("开关助手", "⌘J")
                    dividerRow
                    shortcutRow("切换浮窗", "⇧⌘J")
                    dividerRow
                    shortcutRow("工作台", "⌥⌘J")
                }
            }
            usageCard(title: "用量", note: "端点不返回 usage 时不估算")
            pricingCard
            dangerCard
        }
    }

    /// 金额换算：单价由用户填，不内置任何厂商报价；只按本地任务 token 估算。
    private var pricingCard: some View {
        let rows = modelCostRows
        let priced = rows.compactMap(\.cost)
        let hasUnpriced = rows.contains { $0.cost == nil }
        return card("模型单价与金额", icon: "yensign.circle",
                    note: "按每百万 token 填自己的单价；不填就不换算") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text(store.aiConfig.model)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    priceField("输入", binding: priceBinding(\.inputPerMillion))
                    priceField("输出", binding: priceBinding(\.outputPerMillion))
                    Text("\(store.aiConfig.pricing[store.aiConfig.model]?.currencySymbol ?? "¥") / 百万 tokens")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
                Divider().opacity(0.35)
                if rows.isEmpty {
                    Text("本次运行还没有记录到 token；端点返回 usage 后按模型汇总。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(rows) { item in
                        HStack(spacing: 6) {
                            Text(item.model)
                                .font(.system(size: 10, design: .monospaced))
                                .lineLimit(1)
                            Text("\(tokenText(item.tokens)) tok")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.tertiary)
                            Spacer(minLength: 6)
                            Text(item.cost.map {
                                AIModelPrice.amountText($0, symbol: symbol(for: item.model))
                            } ?? "未定价")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(item.cost == nil ? Color.secondary : Color.primary)
                        }
                    }
                    if let total = priced.isEmpty ? nil : priced.reduce(0, +) {
                        HStack(spacing: 6) {
                            Text("合计")
                                .font(.system(size: 10, weight: .semibold))
                            if hasUnpriced {
                                Text("部分模型未定价")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer(minLength: 6)
                            Text(AIModelPrice.amountText(total, symbol: "¥"))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        }
                    }
                }
                Text("只按本地记录估算，不等于服务商账单。")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private struct ModelCostRow: Identifiable {
        let model: String
        let tokens: Int
        let cost: Double?
        var id: String { model }
    }

    /// 按模型汇总本次运行的任务 token，再套用户填的单价。
    private var modelCostRows: [ModelCostRow] {
        var grouped: [String: (prompt: Int, completion: Int)] = [:]
        for record in store.aiTaskRecords where record.totalTokens > 0 {
            let model = record.model.isEmpty ? store.aiConfig.model : record.model
            var value = grouped[model] ?? (0, 0)
            value.prompt += record.promptTokens
            value.completion += record.completionTokens
            grouped[model] = value
        }
        return grouped.keys.sorted().map { model in
            let value = grouped[model] ?? (0, 0)
            return ModelCostRow(
                model: model,
                tokens: value.prompt + value.completion,
                cost: store.aiConfig.pricing[model]?.cost(promptTokens: value.prompt,
                                                          completionTokens: value.completion)
            )
        }
    }

    private func priceBinding(_ keyPath: WritableKeyPath<AIModelPrice, Double>) -> Binding<Double> {
        Binding(
            get: {
                (store.aiConfig.pricing[store.aiConfig.model] ?? AIModelPrice())[keyPath: keyPath]
            },
            set: { value in
                var price = store.aiConfig.pricing[store.aiConfig.model] ?? AIModelPrice()
                price[keyPath: keyPath] = max(0, value)
                store.aiConfig.pricing[store.aiConfig.model] = price
                store.saveAIConfig()
            })
    }

    private func priceField(_ title: String, binding: Binding<Double>) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
            TextField("0", value: binding, format: .number.precision(.fractionLength(0...4)))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 10, design: .monospaced))
                .frame(width: 62)
        }
    }

    private func symbol(for model: String) -> String {
        store.aiConfig.pricing[model]?.currencySymbol ?? "¥"
    }

    private var dangerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.red)
                Text("重置与清理")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            Text("清空对话只删聊天记录；重置设置把九项恢复默认，但不删除成果物、记忆条目与定时任务。")
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("清空对话…") {
                    confirmClear = true
                }
                .controlSize(.small)
                .disabled(store.aiMessages.isEmpty)
                Button("重置所有助手设置…") {
                    confirmReset = true
                }
                .controlSize(.small)
                .tint(.red)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.red.opacity(0.20), lineWidth: 1)
        )
    }

    // MARK: - 通用组件

    private func card<Content: View>(_ title: String,
                                     icon: String,
                                     note: String? = nil,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 22, height: 22)
                    .background(Color.accentColor.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                if let note {
                    Text(note)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    private func row<Trailing: View>(_ title: String,
                                     subtitle: String? = nil,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11))
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 4)
    }

    private func row(_ title: String, subtitle: String? = nil) -> some View {
        row(title, subtitle: subtitle) { EmptyView() }
    }

    private var dividerRow: some View {
        Divider()
            .opacity(0.4)
            .padding(.vertical, 5)
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(tint == .secondary ? Color.secondary : tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background((tint == .secondary ? Color.primary : tint).opacity(0.10),
                        in: Capsule())
    }

    private func statTile(_ title: String, _ value: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .lineLimit(1)
            Text(detail)
                .font(.system(size: 8.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func selectTile(symbol: String,
                            title: String,
                            detail: String,
                            selected: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(0.8))
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.06),
                            lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func surfaceTile(_ mode: AISurfaceMode) -> some View {
        let selected = store.aiSurfaceMode == mode
        let enabled = (mode != .docked && mode != .overlay) || store.aiDockAvailable
        return selectTile(symbol: mode.symbol,
                          title: mode.title,
                          detail: mode.detail,
                          selected: selected) {
            store.selectAISurface(mode)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    private func segmentRow<T: Hashable>(_ title: String,
                                         subtitle: String,
                                         options: [(String, T)],
                                         selection: Binding<T>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11))
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 3) {
                ForEach(Array(options.enumerated()), id: \.offset) { entry in
                    let option = entry.element
                    let active = selection.wrappedValue == option.1
                    Button(option.0) {
                        selection.wrappedValue = option.1
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 9.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(active ? Color.accentColor.opacity(0.12) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .padding(2)
            .background(Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .padding(.vertical, 4)
    }

    private func switchRow(_ title: String,
                           subtitle: String,
                           isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11))
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.vertical, 4)
    }

    private func shortcutRow(_ title: String, _ keys: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11))
            Spacer(minLength: 6)
            Text(keys)
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
        .padding(.vertical, 4)
    }

    private func plainField(_ placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 10.5))
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }

    private func searchField(_ placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 10.5))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: - 数据

    private struct ActionDomainRow: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let count: Int
    }

    /// 动作领域：直接来自动作注册表，避免与实现脱节。
    private var actionDomainRows: [ActionDomainRow] {
        let definitions: [(String, String, String)] = [
            ("photo", "照片", "photo.stack"),
            ("album", "相簿", "rectangle.stack"),
            ("folder", "文件夹", "folder"),
            ("cinema", "影院", "popcorn"),
            ("catalog", "网络资源", "antenna.radiowaves.left.and.right"),
            ("tv", "电视", "tv"),
            ("artifact", "成果物", "doc.on.doc"),
            ("app", "应用设置", "gearshape"),
            ("library", "图库", "externaldrive")
        ]
        return definitions.compactMap { domain, title, symbol in
            let count = AICommandRegistry.actions.filter { $0.domain == domain }.count
            guard count > 0 else { return nil }
            return ActionDomainRow(id: domain, title: title, symbol: symbol, count: count)
        }
    }

    private func tokenText(_ value: Int) -> String {
        if value >= 1000 {
            return String(format: "%.1fk", Double(value) / 1000)
        }
        return "\(value)"
    }

    private func toolCount(for server: String) -> Int {
        mcp.tools.filter { $0.server == server }.count
    }

    private func isConnectorAdded(_ preset: AIConnectorPreset) -> Bool {
        mcp.configuredServerNames.contains { name in
            name == preset.id || name.hasPrefix(preset.id + "-")
        }
    }

    private func addConnector(_ preset: AIConnectorPreset) {
        var path = ""
        if preset.needsPath {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.prompt = "选择目录"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            path = url.path
        }
        busyConnector = preset.id
        Task {
            await store.addAIConnector(preset, path: path)
            busyConnector = nil
        }
    }

    private func revealMCPConfig() {
        NSWorkspace.shared.activateFileViewerSelecting([mcp.configURL])
    }

    private func resetSettings() {
        store.aiConfig = AIConfig()
        store.saveAIConfig()
        store.forgetAllAIAlwaysAllowedTools()
        store.forgetAIFollowUpAffinity()
        autoHide = true
    }

    private func configBinding<T>(_ keyPath: WritableKeyPath<AIConfig, T>) -> Binding<T> {
        Binding(
            get: { store.aiConfig[keyPath: keyPath] },
            set: { value in
                store.aiConfig[keyPath: keyPath] = value
                store.saveAIConfig()
            }
        )
    }

    /// 角色提示词：空串视为内置默认；编辑器直接显示默认文本，改动即落盘。
    private var personaBinding: Binding<String> {
        Binding(
            get: {
                store.aiConfig.personaPrompt.isEmpty
                    ? AILibraryContext.defaultPersonaPrompt
                    : store.aiConfig.personaPrompt
            },
            set: { value in
                store.aiConfig.personaPrompt = String(value.prefix(AILibraryContext.personaPromptLimit))
                store.saveAIConfig()
            }
        )
    }

    private var personaCount: Int {
        store.aiConfig.personaPrompt.isEmpty
            ? AILibraryContext.defaultPersonaPrompt.count
            : store.aiConfig.personaPrompt.count
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()
}

// MARK: - 分组与分页

private enum AISettingsPage: String, CaseIterable, Identifiable {
    case overview
    case chat
    case tools
    case skills
    case connectors
    case mcp
    case safety
    case automation
    case appearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .chat: return "对话"
        case .tools: return "工具"
        case .skills: return "技能"
        case .connectors: return "连接器"
        case .mcp: return "MCP"
        case .safety: return "安全"
        case .automation: return "自动化"
        case .appearance: return "外观与用量"
        }
    }

    var subtitle: String {
        switch self {
        case .overview: return "当前状态、默认行为与本周用量"
        case .chat: return "角色提示词、回答深度、上下文与图片理解"
        case .tools: return "工具范围、领域分布与结果呈现"
        case .skills: return "\(AISkillLibrary.skills.count) 个内置，一键填入或直接执行"
        case .connectors: return "\(AIConnectorMarket.presets.count) 个预设，添加后工具进入能力列表"
        case .mcp: return "服务器、工具与运行状态"
        case .safety: return "审批、允许的写操作、检查点与审计"
        case .automation: return "定时任务、长期记忆与后台运行"
        case .appearance: return "窗口形态、快捷键、用量与金额"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "house"
        case .chat: return "bubble.left.and.bubble.right"
        case .tools: return "wrench.and.screwdriver"
        case .skills: return "wand.and.stars"
        case .connectors: return "puzzlepiece.extension"
        case .mcp: return "server.rack"
        case .safety: return "checkmark.shield"
        case .automation: return "clock.badge.checkmark"
        case .appearance: return "rectangle.on.rectangle"
        }
    }

    static let groups: [AISettingsGroup] = [
        AISettingsGroup(title: "基础", pages: [.overview, .chat]),
        AISettingsGroup(title: "能力", pages: [.tools, .skills, .connectors, .mcp]),
        AISettingsGroup(title: "运行", pages: [.safety, .automation]),
        AISettingsGroup(title: "系统", pages: [.appearance])
    ]
}

private struct AISettingsGroup: Identifiable {
    let title: String
    let pages: [AISettingsPage]
    var id: String { title }
}
