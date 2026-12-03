import SwiftUI
import AppKit

/// 产品化：把「关于」「检查更新」「导出诊断」整合成一张卡片。
/// 顶部是应用身份与更新状态，底部是维护动作；所有状态都在卡内完成反馈。
struct ProductizationSettingsView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @ObservedObject private var aiAssist = AIAssistCenter.shared

    @State private var checking = false
    @State private var latest: UpdateInfo?
    @State private var status: Status = .idle
    @State private var exportMessage: String?
    @State private var showPerformance = false
    /// 应用内更新：下载进度与安装阶段提示。
    @State private var installing = false
    @State private var downloadProgress: Double?
    @State private var installMessage: String?
    /// 自动检查发现的新版本也放进这个共享状态，打开设置页能直接看到。
    @ObservedObject private var updateCenter = UpdateCenter.shared

    private var currentVersion: String { UpdateChecker.currentVersion }

    private var versionText: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? currentVersion
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().overlay(Color.primary.opacity(0.06))
            if let latest {
                updatePanel(latest)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                Divider().overlay(Color.primary.opacity(0.06))
            }
            footnote
        }
        .background(cardBackground)
        .animation(.easeOut(duration: 0.2), value: latest?.version)
        .animation(.easeOut(duration: 0.18), value: exportMessage)
        // 自动检查在启动后已经把结果放进 UpdateCenter：进页面直接显示，不用再点一次。
        .onAppear {
            guard let info = updateCenter.latest,
                  UpdateChecker.isNewer(info.version, than: currentVersion) else { return }
            latest = info
            status = .available(info.version)
        }
        // 面板挂在设置窗口内：从设置页点的入口就在设置页里出结果。
        .sheet(isPresented: $aiAssist.showHelpSheet) {
            AIHelpSheet()
                .environment(store)
        }
        .sheet(isPresented: $aiAssist.showDiagnosticsSheet) {
            AIDiagnosticsSummarySheet()
                .environment(store)
        }
        .sheet(isPresented: $showPerformance) {
            LibraryPerformanceSheet()
                .environment(store)
        }
    }

    // MARK: - 身份与状态

    private var header: some View {
        HStack(spacing: 14) {
            appIcon

            VStack(alignment: .leading, spacing: 3) {
                Text("拾光 Luma")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Text("版本 \(versionText)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text("本地优先的照片管理 · 更新只读取版本信息")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            updateStatusButton
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .background {
            GeometryReader { proxy in
                ZStack {
                    Circle()
                        .fill(LumaBrand.violet.opacity(scheme == .dark ? 0.26 : 0.14))
                        .frame(width: 190)
                        .blur(radius: 64)
                        .offset(x: proxy.size.width * 0.72, y: -46)
                    Circle()
                        .fill(LumaBrand.amber.opacity(scheme == .dark ? 0.18 : 0.10))
                        .frame(width: 150)
                        .blur(radius: 60)
                        .offset(x: -60, y: 54)
                }
            }
            .allowsHitTesting(false)
            .clipped()
        }
    }

    private var appIcon: some View {
        Group {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
            } else {
                Image(systemName: "app.badge.checkmark")
                    .font(.system(size: 22))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 50, height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13.5, style: .continuous)
                .strokeBorder(LumaBrand.ring, lineWidth: 1.4)
                .padding(-2.5)
        }
        .shadow(color: LumaBrand.violet.opacity(0.35), radius: 10, y: 3)
    }

    /// 更新状态与动作合成一颗胶囊：点一下检查，结果就地变化，不再并排两份信息。
    private var updateStatusButton: some View {
        Button {
            checkForUpdates()
        } label: {
            HStack(spacing: 5) {
                if checking {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: status.glyph)
                        .font(.system(size: 9.5, weight: .semibold))
                }
                Text(checking ? "检查中…" : status.title)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                if status.isActionable {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 7.5, weight: .bold))
                }
            }
            .foregroundStyle(status.color)
            .lumaPill(fill: LumaInk.tintWash(status.color, scheme: scheme),
                      stroke: LumaInk.tintHairline(status.color, scheme: scheme),
                      horizontalPadding: 10,
                      verticalPadding: 5)
        }
        .buttonStyle(.plain)
        .disabled(checking)
        .help("从 GitHub Releases 读取最新版本；有更新时点这里下载")
        .animation(.easeOut(duration: 0.18), value: status.title)
    }

    // MARK: - 维护动作

    /// 两个不需要离开设置页的一次性 AI 入口：日志摘要与离线帮助。
    private var aiAssistRow: some View {
        let availability = store.aiAssistAvailability
        return HStack(spacing: 9) {
            Image(systemName: "sparkles")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text("一次性 AI 辅助")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)

            Button {
                Task { await store.summarizeDiagnostics() }
            } label: {
                Text(aiAssist.diagnosticsLoading ? "读日志中…" : "总结最近日志")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(availability.isReady ? Color.accentColor : Color.secondary)
            .disabled(aiAssist.diagnosticsLoading || !availability.isReady)
            .help("把最近 300 行日志压成「问题 / 原因 / 建议」，已脱敏")

            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1, height: 12)

            Button {
                aiAssist.showHelpSheet = true
            } label: {
                Text("帮助问答")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("用内置帮助资料回答用法问题")

            Spacer(minLength: 0)

            if let hint = availability.hint {
                Text(hint)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    /// 大图库自查：只在用户点开时测量，不后台跑。
    private var performanceRow: some View {
        HStack(spacing: 9) {
            Image(systemName: "speedometer")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("大图库自查")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            Button {
                showPerformance = true
            } label: {
                Text("测量关键词 / 搜索 / 重复分组")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .help("跑一次全量路径测量，结果写入诊断日志")
            Spacer(minLength: 0)
            Text("图库 \(store.photos.count) 项")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }

    /// 两个动作收进卡片右上角，与状态胶囊同列，给正文留出完整宽度。
    private var checkUpdateButton: some View {
        Button {
            checkForUpdates()
        } label: {
            HStack(spacing: 5) {
                if checking {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(checking ? "检查中…" : "检查更新")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(Color.accentColor)
            .lumaPill(fill: LumaInk.tintWash(.accentColor, scheme: scheme),
                      stroke: LumaInk.tintHairline(.accentColor, scheme: scheme),
                      horizontalPadding: 11,
                      verticalPadding: 5.5)
        }
        .buttonStyle(.plain)
        .disabled(checking)
        .help("从 GitHub Releases 读取最新版本")
    }

    private var exportButton: some View {
        Button {
            exportDiagnostics()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 10, weight: .semibold))
                Text("导出诊断报告")
                    .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .lumaPill(fill: LumaInk.fill(.quiet, scheme: scheme),
                      stroke: LumaInk.hairline(scheme),
                      horizontalPadding: 11,
                      verticalPadding: 5.5)
        }
        .buttonStyle(.plain)
        .help("导出到桌面，便于附在问题反馈里")
    }

    private func updatePanel(_ info: UpdateInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("发现新版本 v\(info.version)")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 8)
                Button {
                    NSWorkspace.shared.open(info.pageURL)
                } label: {
                    HStack(spacing: 3) {
                        Text("前往发布页")
                            .font(.system(size: 10.5, weight: .medium))
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .foregroundStyle(Color.accentColor)
                    .lumaPill(fill: LumaInk.tintWash(.accentColor, scheme: scheme),
                              stroke: Color.clear,
                              lineWidth: 0,
                              horizontalPadding: 9,
                              verticalPadding: 4)
                }
                .buttonStyle(.plain)
            }

            if !info.notes.isEmpty {
                Text(info.notes)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // 应用内更新：下载安装包 → 替换 App → 自动重启。
            if info.assetURL != nil {
                HStack(spacing: 10) {
                    Button {
                        install(info)
                    } label: {
                        HStack(spacing: 5) {
                            if installing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.down.circle")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            Text(installTitle)
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .lumaPill(fill: Color.accentColor,
                                  stroke: Color.clear,
                                  lineWidth: 0,
                                  horizontalPadding: 11,
                                  verticalPadding: 5)
                    }
                    .buttonStyle(.plain)
                    .disabled(installing)

                    if let installMessage {
                        Text(installMessage)
                            .font(.system(size: 10))
                            .foregroundStyle(installing ? Color.secondary : Color.orange)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(colors: [Color.accentColor.opacity(0.10),
                                              Color.accentColor.opacity(0.03)],
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 0.6)
        }
    }

    private var footnote: some View {
        Text("更新检查只读取 GitHub Releases 的版本信息，不上传图库内容。诊断报告只包含版本、系统、图库路径与最近日志，不包含照片或 API Key。")
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            }
    }

    // MARK: - 动作

    private func checkForUpdates() {
        guard !checking else { return }
        checking = true
        latest = nil
        status = .checking
        exportMessage = nil
        Task {
            do {
                let info = try await UpdateChecker.fetchLatest()
                await MainActor.run {
                    checking = false
                    guard let info else {
                        status = .failed("没有找到发布信息")
                        return
                    }
                    if UpdateChecker.isNewer(info.version, than: currentVersion) {
                        latest = info
                        updateCenter.setLatest(info)
                        status = .available(info.version)
                    } else {
                        latest = nil
                        updateCenter.setLatest(nil)
                        status = .upToDate
                    }
                }
            } catch {
                await MainActor.run {
                    checking = false
                    status = .failed("检查失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func exportDiagnostics() {
        let url = Diagnostics.exportReport(libraryPath: store.containerLibraryPath)
        exportMessage = url == nil ? "导出失败，请查看日志" : "已导出到桌面"
    }

    private var installTitle: String {
        guard installing else { return "下载并安装" }
        if let progress = downloadProgress {
            return "下载中 \(Int((progress * 100).rounded()))%"
        }
        return "准备中…"
    }

    /// 下载安装包 → 解压替换 → 重启；失败时保留发布页入口，用户仍可手动更新。
    private func install(_ info: UpdateInfo) {
        guard !installing else { return }
        installing = true
        downloadProgress = 0
        installMessage = "正在下载安装包…"
        Task {
            do {
                let zip = try await UpdateChecker.download(info) { value in
                    downloadProgress = value
                }
                downloadProgress = nil
                installMessage = "正在替换并重启…"
                try await UpdateInstaller.install(zip: zip)
            } catch {
                installing = false
                downloadProgress = nil
                installMessage = "更新失败：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - 状态

    private enum Status {
        case idle
        case checking
        case upToDate
        case available(String)
        case failed(String)

        var title: String {
            switch self {
            case .idle: return "未检查"
            case .checking: return "检查中"
            case .upToDate: return "已是最新"
            case .available(let version): return "可更新 v\(version)"
            case .failed(let message): return message
            }
        }

        var color: Color {
            switch self {
            case .idle: return .secondary
            case .checking: return .accentColor
            case .upToDate: return .green
            case .available: return .accentColor
            case .failed: return .orange
            }
        }

        /// 胶囊左侧的小图标：状态一眼可辨。
        var glyph: String {
            switch self {
            case .idle: return "arrow.triangle.2.circlepath"
            case .checking: return "clock"
            case .upToDate: return "checkmark.circle.fill"
            case .available: return "arrow.down.circle.fill"
            case .failed: return "exclamationmark.triangle.fill"
            }
        }

        /// 只有「可更新」才需要额外指引；其余状态点一下就是重查。
        var isActionable: Bool {
            if case .available = self { return true }
            return false
        }
    }
}
