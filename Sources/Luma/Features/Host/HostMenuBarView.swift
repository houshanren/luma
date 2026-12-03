import AppKit
import LumaHostCore
import ServiceManagement
import SwiftUI

/// 菜单栏面板的配色。
/// 全部取系统语义色与系统强调色：文字、分隔、填充、警示都由系统外观与
/// 「系统设置 › 外观 › 强调色」决定，不自定义任何色相，深浅色与高对比度模式都不用额外适配。
enum HostPalette {
    static let text = Color(nsColor: .labelColor)
    static let text2 = Color(nsColor: .secondaryLabelColor)
    static let text3 = Color(nsColor: .tertiaryLabelColor)
    static let text4 = Color(nsColor: .quaternaryLabelColor)
    /// 强调色：跟随系统强调色偏好，不写死品牌色。
    static let accent = Color.accentColor
    static let ok = Color(nsColor: .systemGreen)
    static let warn = Color(nsColor: .systemOrange)
    static let gold = Color(nsColor: .systemOrange)
    static let goldText = Color(nsColor: .systemOrange)
    static let danger = Color(nsColor: .systemRed)
    static let line = Color(nsColor: .separatorColor)
    static let fill = Color.primary.opacity(0.05)
    static let cardFill = Color.primary.opacity(0.06)
    static let codeFill = Color(nsColor: .textBackgroundColor).opacity(0.9)
    static let codeBorder = Color.primary.opacity(0.10)
    static let codeText = Color(nsColor: .labelColor)
    /// 主按钮：用前景色反相做底，深浅色下对比度都够。
    static let primaryFill = Color.primary.opacity(0.86)
    static let primaryText = Color(nsColor: .windowBackgroundColor)
    static let panelGlass = Color(nsColor: .windowBackgroundColor).opacity(0.55)
    static let glassBorder = Color.primary.opacity(0.10)
}

/// 与 HTML 稿一致的磨砂玻璃底：浅色暖白、深色暖黑，白边与投影随外观切换。
struct HostGlassBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(HostPalette.panelGlass)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(HostPalette.glassBorder, lineWidth: 1)
            }
    }
}

/// 胶囊按钮：对应 HTML 里的 `.btn / .btn-primary / .btn-accent`。
struct HostPillButtonStyle: ButtonStyle {
    enum Tone { case neutral, accent, dark }

    var tone: Tone = .neutral
    var expand = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .frame(maxWidth: expand ? .infinity : nil)
            .background(background, in: Capsule())
            .opacity(configuration.isPressed ? 0.72 : 1)
            .contentShape(Capsule())
    }

    private var foreground: Color {
        switch tone {
        case .neutral: return HostPalette.text2
        case .accent: return HostPalette.accent
        case .dark: return HostPalette.primaryText
        }
    }

    private var background: Color {
        switch tone {
        case .neutral: return HostPalette.cardFill
        case .accent: return HostPalette.accent.opacity(0.14)
        case .dark: return HostPalette.primaryFill
        }
    }
}

/// 菜单栏里的「主机控制台」。
///
/// 关掉主窗口后，这里是唯一的操作入口：状态、统计、在线设备、连接审批、
/// 配对码、暂停与退出都在这个面板里完成。
struct HostMenuBarView: View {
    @Environment(LibraryStore.self) private var store

    @State private var host = HostServerController.shared
    @State private var now = Date()
    @State private var copied = false
    @State private var loginItem = LoginItemAtLaunch.isEnabled
    @State private var loginItemMessage: String?
    /// 「仅保留菜单栏」：关掉主窗口后把 Dock 图标彻底收掉，App 只作为菜单栏常驻进程存在。
    @State private var dockHidden = HostDockMode.isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if host.isRunning {
                statsCard
                separator

                if !host.pendingApprovals.isEmpty {
                    pendingSection
                }

                if !host.onlineDevices.isEmpty {
                    deviceSection
                }

                addressRow

                if let conflict = host.portConflict {
                    conflictBanner(conflict)
                }

                pairingSection

                actions

                if !host.recentEvents.isEmpty {
                    eventSection
                }
            } else if host.isPaused {
                pausedNote
                resumeRow
            } else {
                Text("打开后，同一 Wi-Fi 下的 iPhone / iPad 会在「连接主机」里直接看到这台 Mac。")
                    .font(.system(size: 11))
                    .foregroundStyle(HostPalette.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }

            separator
            switchSection
            footer
        }
        .padding(16)
        .frame(width: 336)
        .foregroundStyle(HostPalette.text)
        .background(HostGlassBackground())
        .task(id: host.pairingCode?.code) {
            // 配对码有效期内每秒刷新倒计时。
            guard host.pairingCode != nil else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                now = Date()
            }
        }
        .task(id: host.pendingApprovals.count) {
            // 有待确认请求时每秒刷新倒计时与相对时间。
            guard !host.pendingApprovals.isEmpty else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                now = Date()
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                host.refreshDevices()
                now = Date()
            }
        }
    }

    // MARK: - 状态头

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(HostPalette.accent.opacity(0.14))
                    .frame(width: 28, height: 28)
                Image(nsImage: LumaMenuBarGlyph.image)
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 16, height: 16)
                    .foregroundStyle(HostPalette.accent)
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text("拾光 · 主机")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(HostPalette.text)
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(HostPalette.text3)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Text(host.serviceStateTitle)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(stateColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(stateColor.opacity(0.12), in: Capsule())

            Toggle("", isOn: enabledBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
    }

    private var subtitle: String {
        if let conflict = host.portConflict {
            return "端口 \(conflict.requested) 被占用 · 已用 \(conflict.actual)"
        }
        if host.isPaused { return "已暂停 · 配对设备保留" }
        if host.isRunning {
            let online = host.onlineDevices.count
            let pending = host.pendingApprovals.count
            if pending > 0 { return "正在广播 · \(pending) 个待确认" }
            return online > 0 ? "正在广播 · \(online) 台在线" : "正在广播 · 等待连接"
        }
        return "已关闭"
    }

    private var stateColor: Color {
        if host.portConflict != nil { return HostPalette.warn }
        if host.isRunning { return HostPalette.ok }
        return HostPalette.text3
    }

    // MARK: - 统计

    private var statsCard: some View {
        VStack(spacing: 9) {
            HStack(spacing: 0) {
                statCell("在线设备", value: "\(host.onlineDevices.count)", unit: "台")
                statDivider
                statCell("待审批", value: "\(host.pendingApprovals.count)", unit: nil,
                         tint: host.pendingApprovals.isEmpty ? HostPalette.text : HostPalette.danger)
                statDivider
                statCell("今日请求", value: "\(host.todayRequestCount)", unit: nil)
            }

            Rectangle()
                .fill(HostPalette.line)
                .frame(height: 1)

            traffic
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .background(HostPalette.cardFill,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.top, 12)
    }

    private var statDivider: some View {
        Rectangle()
            .fill(HostPalette.line)
            .frame(width: 1, height: 24)
            .padding(.horizontal, 10)
    }

    private func statCell(_ title: String, value: String, unit: String?, tint: Color = HostPalette.text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 9.5))
                .foregroundStyle(HostPalette.text3)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                if let unit {
                    Text(unit)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(HostPalette.text3)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var traffic: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("上行")
                .font(.system(size: 10))
                .foregroundStyle(HostPalette.text3)
            Text(rateText(host.currentRateBytesPerSecond))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(HostPalette.text2)
                .monospacedDigit()

            HostSparkline(samples: host.requestSamples)
                .frame(height: 18)
                .padding(.horizontal, 2)

            Text("累计 \(bytesText(host.todayBytes))")
                .font(.system(size: 10))
                .foregroundStyle(HostPalette.text3)
                .fixedSize()
        }
    }

    // MARK: - 待审批

    private var pendingSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionLabel("等待确认", count: host.pendingApprovals.count)
            ForEach(host.pendingApprovals.prefix(2)) { approval in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(approval.deviceName)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(HostPalette.text)
                                .lineLimit(1)
                            Text(approval.remoteAddress.isEmpty
                                     ? deviceKindText(approval.deviceKind)
                                     : approval.remoteAddress)
                                .font(.system(size: 9.5))
                                .foregroundStyle(HostPalette.text3)
                                .monospacedDigit()
                        }
                        Spacer(minLength: 0)
                        Text("\(host.approvalSecondsRemaining(approval.id))s")
                            .font(.system(size: 9.5))
                            .foregroundStyle(HostPalette.warn)
                            .monospacedDigit()
                    }

                    HStack(spacing: 4) {
                        ForEach(Array(approval.verifyCode.enumerated()), id: \.offset) { _, character in
                            Text(String(character))
                                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                .foregroundStyle(HostPalette.codeText)
                                .frame(maxWidth: .infinity, minHeight: 27)
                                .background(HostPalette.codeFill,
                                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(HostPalette.codeBorder, lineWidth: 1)
                                }
                        }
                    }

                    HStack(spacing: 6) {
                        Button("允许") { host.approvePairRequest(approval.id) }
                            .buttonStyle(HostPillButtonStyle(tone: .accent, expand: true))
                        Button("拒绝") { host.denyPairRequest(approval.id) }
                            .buttonStyle(HostPillButtonStyle(expand: true))
                    }
                }
                .padding(9)
                .background(HostPalette.accent.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(HostPalette.accent.opacity(0.18), lineWidth: 1)
                }
            }
        }
        .padding(.top, 12)
    }

    // MARK: - 在线设备

    private var deviceSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionLabel("在线设备", count: host.onlineDevices.count)
            ForEach(host.onlineDevices.prefix(3)) { device in
                HStack(spacing: 8) {
                    Image(systemName: deviceSymbol(device.kind))
                        .font(.system(size: 11))
                        .foregroundStyle(HostPalette.text3)
                        .frame(width: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name)
                            .font(.system(size: 11.5))
                            .foregroundStyle(HostPalette.text)
                            .lineLimit(1)
                        Text("局域网连接")
                            .font(.system(size: 9.5))
                            .foregroundStyle(HostPalette.text3)
                    }
                    Spacer(minLength: 0)
                    Text(relativeText(device.lastSeenEpoch))
                        .font(.system(size: 9.5))
                        .foregroundStyle(HostPalette.text4)
                        .fixedSize()
                }
                .padding(.vertical, 5)
                .overlay(alignment: .top) {
                    if device.id != host.onlineDevices.first?.id {
                        Rectangle()
                            .fill(HostPalette.line)
                            .frame(height: 1)
                            .padding(.leading, 22)
                    }
                }
            }
        }
        .padding(.top, 11)
    }

    // MARK: - 地址与动作

    private var addressRow: some View {
        HStack(spacing: 7) {
            Image(systemName: "wifi")
                .font(.system(size: 11))
                .foregroundStyle(HostPalette.text3)
            Text(host.connectionAddress)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(HostPalette.text2)
                .lineLimit(1)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            Button(copied ? "已复制" : "复制") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(host.connectionAddress, forType: .string)
                copied = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    copied = false
                }
            }
            .buttonStyle(HostPillButtonStyle())
            .disabled(copied)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(HostPalette.fill,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.top, 11)
    }

    private func conflictBanner(_ conflict: HostPortConflict) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(HostPalette.warn)
                .padding(.top, 1)
            Text("端口 \(conflict.requested) 被占用，已改用 \(conflict.actual)。客户端需要重新填写上面的地址。")
                .font(.system(size: 10.5))
                .foregroundStyle(HostPalette.warn)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(9)
        .background(HostPalette.warn.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(HostPalette.warn.opacity(0.22), lineWidth: 1)
        }
        .padding(.top, 8)
    }

    /// 扫码链接：与设置页同一格式，手机相机扫完直接带地址与配对码进 App。
    private func pairURL(code: String) -> String {
        let address = host.connectionAddress.replacingOccurrences(of: "http://", with: "")
        return "luma://pair?addr=\(address)&code=\(code)"
    }

    /// 配对码卡片：左侧二维码、右侧数字码与倒计时。生成后才出现，默认不占位置。
    @ViewBuilder
    private var pairingSection: some View {
        if let code = host.pairingCode,
           !code.isExpired(now: Int(Date().timeIntervalSince1970)) {
            HStack(alignment: .center, spacing: 12) {
                // 二维码固定白底黑码：手机相机对固定形态的识别最稳，不跟随深浅色。
                StyledQRCode(text: pairURL(code: code.code),
                             colors: [Color.black, Color(white: 0.18)],
                             quietZone: 2)
                    .padding(6)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(HostPalette.codeBorder, lineWidth: 1)
                    }
                    .frame(width: 82, height: 82)

                VStack(alignment: .leading, spacing: 5) {
                    Text("扫码配对")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(HostPalette.text4)

                    Text(code.code)
                        .font(.system(size: 17, weight: .semibold, design: .monospaced))
                        .tracking(3)
                        .foregroundStyle(HostPalette.text)
                        .textSelection(.enabled)

                    Text("\(code.remainingSeconds(now: Int(Date().timeIntervalSince1970))) 秒后失效")
                        .font(.system(size: 9.5))
                        .foregroundStyle(HostPalette.text3)
                        .monospacedDigit()

                    HStack(spacing: 6) {
                        Button("复制码") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(code.code, forType: .string)
                        }
                        Button("复制链接") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(pairURL(code: code.code), forType: .string)
                        }
                    }
                    .buttonStyle(HostPillButtonStyle())
                    .padding(.top, 1)
                }

                Spacer(minLength: 0)
            }
            .padding(10)
            .background(HostPalette.accent.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(HostPalette.accent.opacity(0.18), lineWidth: 1)
            }
            .padding(.top, 8)
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            Button {
                host.makePairingCode()
                now = Date()
            } label: {
                Label(host.pairingCode == nil ? "生成配对码" : "换配对码",
                      systemImage: "plus")
            }
            .buttonStyle(HostPillButtonStyle(expand: true))

            Button {
                if host.isRunning {
                    host.pause()
                } else {
                    host.resume(store: store)
                }
            } label: {
                Label(host.isRunning ? "暂停服务" : "恢复服务",
                      systemImage: host.isRunning ? "pause.fill" : "play.fill")
            }
            .buttonStyle(HostPillButtonStyle(expand: true))
        }
        .padding(.top, 8)
    }

    // MARK: - 暂停 / 事件

    private var pausedNote: some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "pause.circle")
                .foregroundStyle(HostPalette.text3)
                .font(.system(size: 11))
                .padding(.top, 1)
            Text("已暂停监听与广播，已配对的设备与令牌全部保留，恢复后无需重新配对。")
                .font(.system(size: 10.5))
                .foregroundStyle(HostPalette.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(9)
        .background(HostPalette.fill,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .padding(.top, 12)
    }

    private var resumeRow: some View {
        Button {
            host.resume(store: store)
        } label: {
            Label("恢复服务", systemImage: "play.fill")
        }
        .buttonStyle(HostPillButtonStyle(expand: true))
        .padding(.top, 7)
    }

    private var eventSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            sectionLabel("最近事件", count: nil)
            ForEach(host.recentEvents.prefix(3)) { event in
                HStack(spacing: 7) {
                    Text(timeText(event.atEpoch))
                        .font(.system(size: 9.5))
                        .foregroundStyle(HostPalette.text4)
                        .monospacedDigit()
                        .fixedSize()
                    Text(event.text)
                        .font(.system(size: 10.5))
                        .foregroundStyle(HostPalette.text2)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.top, 11)
    }

    // MARK: - 开关与页脚

    private var switchSection: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("登录时自动启动")
                    .font(.system(size: 11))
                    .foregroundStyle(HostPalette.text2)
                Spacer(minLength: 0)
                Toggle("", isOn: $loginItem)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .onChange(of: loginItem) { _, enabled in
                        guard LoginItemAtLaunch.set(enabled) else {
                            loginItem = LoginItemAtLaunch.isEnabled
                            loginItemMessage = "系统没有允许设置登录项"
                            return
                        }
                        loginItemMessage = nil
                        // 登录启动的意义就是主机常驻：一起把多端访问打开。
                        if enabled, !host.isRunning {
                            host.setEnabled(true, store: store)
                        }
                    }
            }
            .padding(.vertical, 8)

            if let loginItemMessage {
                Text(loginItemMessage)
                    .font(.system(size: 10))
                    .foregroundStyle(HostPalette.warn)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 6)
            }

            Rectangle()
                .fill(HostPalette.line)
                .frame(height: 1)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("仅保留菜单栏")
                        .font(.system(size: 11))
                        .foregroundStyle(host.hostEnabled ? HostPalette.text2 : HostPalette.text4)
                    Spacer(minLength: 0)
                    Toggle("", isOn: $dockHidden)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .disabled(!host.hostEnabled)
                        .onChange(of: dockHidden) { _, enabled in
                            HostDockMode.setEnabled(enabled)
                            // 关掉 Dock 图标后菜单栏就是唯一入口：图标策略必须切回常驻。
                            if enabled, host.menuBarIconMode != .running {
                                host.menuBarIconMode = .running
                            }
                            HostDockMode.apply()
                        }
                }
                Text(host.hostEnabled
                     ? "关掉主窗口后 Dock 里彻底不留图标，只留菜单栏入口；打开拾光时图标自动回来。"
                     : "开启多端访问后可用：关掉主窗口就只留在菜单栏。")
                    .font(.system(size: 9.5))
                    .foregroundStyle(HostPalette.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 8)
            .padding(.bottom, 9)
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button("打开拾光") {
                openMainWindow()
            }
            .buttonStyle(HostPillButtonStyle())

            SettingsLink {
                Label("主机设置", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(HostPillButtonStyle())

            Spacer(minLength: 0)

            Button {
                quitApp()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "power")
                        .font(.system(size: 10, weight: .semibold))
                    Text("退出")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .foregroundStyle(HostPalette.danger)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(HostPalette.danger.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("退出拾光（⌘Q）")
        }
        .padding(.top, 10)
    }

    /// 菜单栏面板自己也是 window：先收起面板，再排除面板 / 浮窗找主窗口。
    /// 主窗口标题是「图库名 – 日期范围」，不能按标题匹配，否则永远找不到。
    private func openMainWindow() {
        HostMenuBarPanelController.shared.hide()
        // 「仅保留菜单栏」模式下 Dock 图标是被收掉的：打开图库先把它放回 Dock。
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.activate(ignoringOtherApps: true)

        if let existing = Self.mainWindow() {
            if existing.isMiniaturized { existing.deminiaturize(nil) }
            existing.makeKeyAndOrderFront(nil)
            return
        }

        MainWindowBridge.shared.open?()
        // SwiftUI 建窗是异步的：建好后补一次置前，避免点完看起来没反应。
        // `Window`（非 WindowGroup）是单实例，重复 open 不会开第二个窗口，因此可以多试几次。
        Self.revealMainWindow(attempts: 6)
    }

    private static func revealMainWindow(attempts: Int) {
        guard attempts > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            if let window = mainWindow() {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                return
            }
            if attempts == 1 { MainWindowBridge.shared.open?() }
            revealMainWindow(attempts: attempts - 1)
        }
    }

    /// 与 `LumaAppDelegate` 同一套判定：带标题栏、不是面板、不是 sheet。
    private static func mainWindow() -> NSWindow? {
        NSApp.windows.first {
            $0.isVisible && $0.styleMask.contains(.titled)
                && !($0 is NSPanel) && $0.sheetParent == nil
        } ?? NSApp.windows.first {
            $0.styleMask.contains(.titled) && !($0 is NSPanel) && $0.sheetParent == nil
        }
    }

    /// 退出会断开正在浏览的设备：有在线设备时问一次，平时直接退。
    private func quitApp() {
        HostMenuBarPanelController.shared.hide()
        let online = host.onlineDevices.count
        if online > 0 {
            let alert = NSAlert()
            alert.messageText = "还有 \(online) 台设备在线"
            alert.informativeText = "退出拾光会停止多端访问，正在浏览的设备会立即断开。"
            alert.addButton(withTitle: "退出拾光")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        NSApp.terminate(nil)
    }

    // MARK: - 小组件

    private func sectionLabel(_ title: String, count: Int?) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(HostPalette.text4)
            if let count, count > 0 {
                Text("\(count)")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(HostPalette.text3)
            }
            Spacer(minLength: 0)
        }
        .padding(.bottom, 1)
    }

    private var separator: some View {
        Rectangle()
            .fill(HostPalette.line)
            .frame(height: 1)
            .padding(.top, 12)
    }

    // MARK: - 绑定与格式化

    private var enabledBinding: Binding<Bool> {
        Binding(get: { host.isRunning },
                set: { enabled in
                    host.setEnabled(enabled, store: store)
                    // 关掉多端访问后菜单栏入口没有了，Dock 图标必须回来。
                    HostDockMode.apply()
                })
    }

    private func deviceKindText(_ raw: String) -> String {
        guard let kind = HostDeviceKind(rawValue: raw) else { return "局域网设备" }
        switch kind {
        case .iphone: return "iPhone"
        case .ipad: return "iPad"
        case .mac: return "Mac"
        case .windows: return "Windows"
        case .androidPhone: return "Android 手机"
        case .androidTV: return "Android TV"
        }
    }

    private func deviceSymbol(_ kind: HostDeviceKind) -> String {
        switch kind {
        case .mac: return "desktopcomputer"
        case .windows: return "pc"
        case .iphone: return "iphone"
        case .ipad: return "ipad"
        case .androidPhone: return "candybarphone"
        case .androidTV: return "tv"
        }
    }

    private func relativeText(_ epoch: Int) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince1970) - epoch)
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(seconds / 60) 分钟前" }
        if seconds < 86_400 { return "\(seconds / 3600) 小时前" }
        return "\(seconds / 86_400) 天前"
    }

    private func timeText(_ epoch: Int) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(epoch)))
    }

    private func bytesText(_ value: Int64) -> String {
        let v = Double(value)
        if v >= 1_073_741_824 { return String(format: "%.1f GB", v / 1_073_741_824) }
        if v >= 1_048_576 { return String(format: "%.1f MB", v / 1_048_576) }
        if v >= 1024 { return String(format: "%.0f KB", v / 1024) }
        return "\(value) B"
    }

    private func rateText(_ bps: Double) -> String {
        guard bps >= 1 else { return "—" }
        if bps >= 1_048_576 { return String(format: "%.1f MB/s", bps / 1_048_576) }
        if bps >= 1024 { return String(format: "%.0f KB/s", bps / 1024) }
        return String(format: "%.0f B/s", bps)
    }
}

/// 趋势线：与 HTML 一致，金色描边 + 渐隐面积。
private struct HostSparkline: View {
    let samples: [Int]

    var body: some View {
        GeometryReader { proxy in
            let values = samples.isEmpty ? [0] : samples
            let maxValue = max(1, values.max() ?? 1)
            let stepX = proxy.size.width / CGFloat(max(1, values.count - 1))
            let points = values.enumerated().map { index, value in
                CGPoint(x: CGFloat(index) * stepX,
                        y: proxy.size.height * (1 - CGFloat(value) / CGFloat(maxValue)))
            }

            ZStack {
                if let first = points.first, let last = points.last {
                    Path { path in
                        path.move(to: CGPoint(x: first.x, y: proxy.size.height))
                        for point in points { path.addLine(to: point) }
                        path.addLine(to: CGPoint(x: last.x, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [HostPalette.accent.opacity(0.30),
                                                  HostPalette.accent.opacity(0)],
                                         startPoint: .top, endPoint: .bottom))
                }

                Path { path in
                    for (index, point) in points.enumerated() {
                        index == 0 ? path.move(to: point) : path.addLine(to: point)
                    }
                }
                .stroke(HostPalette.accent.opacity(0.85),
                        style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

/// 登录项：SMAppService 的薄封装，失败时返回 false 让开关弹回去。
enum LoginItemAtLaunch {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    @discardableResult
    static func set(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            NSLog("[LumaHost] 登录项设置失败：\(error)")
            return false
        }
    }
}