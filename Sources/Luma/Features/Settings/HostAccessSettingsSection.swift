import AppKit
import SwiftUI
import LumaDomain
import LumaHostCore

/// 设置 → 多端访问：把本机变成主机，iPhone / iPad / Android / Windows 通过局域网连进来。
///
/// 三块：开关与地址 → 配对券 → 已配对设备。配对码只在这里出现一次，
/// 客户端拿它换令牌，之后不再需要桌面端介入。
struct HostAccessSettingsSection: View {
    @Environment(LibraryStore.self) private var store

    /// 刚复制完的短暂反馈：按钮文案切到「已复制」再自动复原。
    @State private var copied = false
    /// 扫码链接的复制反馈，与地址那一行的「复制」分开记，互不影响。
    @State private var copiedLink = false
    /// 倒计时用的当前时间，配对码区块每秒刷新一次。
    @State private var now = Date()

    private var host: HostServerController { .shared }

    var body: some View {
        Form {
            Section {
                hostRow
            } header: {
                sectionHeader("主机服务", icon: "network",
                              badge: host.isRunning ? "运行中" : (host.isPaused ? "已暂停" : "已关闭"),
                              badgeColor: host.isRunning ? .green : (host.isPaused ? .orange : .secondary),
                              note: host.isRunning ? "端口 \(Int(host.port)) 监听中" : (host.isPaused ? "配对与设备保留" : "未开启"))
            } footer: {
                footnote("关闭后端口立即停止监听，已连接的客户端会显示离线。")
            }

            Section {
                HStack(spacing: 10) {
                    iconBadge("menubar.rectangle")
                    VStack(alignment: .leading, spacing: 3) {
                        Text("菜单栏图标")
                            .font(.system(size: 12.5, weight: .medium))
                        Text(host.menuBarIconMode.detail)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Picker("", selection: Binding(
                        get: { host.menuBarIconMode },
                        set: { host.menuBarIconMode = $0 }
                    )) {
                        ForEach(HostMenuBarIconMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 236)
                }
                .padding(.vertical, 2)
                .settingsRowHover()
            } header: {
                sectionHeader("菜单栏", icon: "menubar.rectangle",
                              note: "显示在右侧状态区")
            } footer: {
                footnote("图标只在开启多端访问后出现；关闭多端访问后应用不再驻留后台，关掉窗口即彻底退出。")
            }

            if host.isRunning {
                Section {
                    addressRow
                } header: {
                    sectionHeader("连接地址", icon: "link", note: "同一 Wi-Fi 下直接打开")
                }

                Section {
                    pairingPanel
                        .padding(.vertical, 2)
                } header: {
                    sectionHeader("配对", icon: "qrcode", note: pairingNote)
                } footer: {
                    footnote("二维码里带着地址与配对码，相机扫完直接打开拾光并连上；不走局域网广播，所以两端不在同一个网段也能用。也可以在客户端「添加主机」里手输这 6 位数字；5 分钟内有效，用过一次即作废。")
                }

                if !host.pendingApprovals.isEmpty {
                    Section {
                        ForEach(host.pendingApprovals) { approval in
                            HStack(spacing: 10) {
                                iconBadge("person.badge.key")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(approval.deviceName)
                                        .font(.system(size: 12.5, weight: .medium))
                                    Text(approval.remoteAddress.isEmpty
                                             ? "验证码 \(approval.verifyCode)"
                                             : "\(approval.remoteAddress) · 验证码 \(approval.verifyCode)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Button("拒绝") {
                                    host.denyPairRequest(approval.id)
                                }
                                .controlSize(.small)
                                Button("允许") {
                                    host.approvePairRequest(approval.id)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        sectionHeader("等待确认", icon: "person.badge.key",
                                      badge: "\(host.pendingApprovals.count)", badgeColor: .orange)
                    } footer: {
                        footnote("允许前请与设备屏幕上显示的数字核对一致；这是确认「对面是本人」的唯一依据。")
                    }
                }

                Section {
                    tipRow(icon: "iphone.gen3", tint: .blue,
                           text: "把上面的地址填进客户端，输入配对码即可添加主机。")
                    tipRow(icon: "wifi", tint: .green,
                           text: "两端要在同一个 Wi-Fi；首次连接时允许系统弹出的「本地网络」权限。")
                    tipRow(icon: "arrow.triangle.2.circlepath", tint: .orange,
                           text: "端口被占用时会自动换一个，并在菜单栏写明旧端口与新端口。")
                } header: {
                    sectionHeader("使用提示", icon: "lightbulb")
                }

                deviceSection
            }
        }
        .scrollContentBackground(.hidden)
        .formStyle(.grouped)
        .task(id: host.pairingCode?.code) {
            // 配对码有效期内每秒刷新倒计时；没有码时这个循环不跑。
            guard host.pairingCode != nil else { return }
            now = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                now = Date()
            }
        }
        .task {
            // 设备表由客户端请求驱动，这里定时刷新。
            while !Task.isCancelled {
                host.refreshDevices()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    // MARK: - 主机服务

    private var hostRow: some View {
        HStack(spacing: 12) {
            hostTile
            VStack(alignment: .leading, spacing: 2) {
                Text("开启多端访问")
                    .font(.system(size: 12.5, weight: .medium))
                Text("其他设备通过本机地址浏览图库、影院与电视，数据始终留在这台 Mac。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: enabledBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
        }
        .padding(.vertical, 3)
        .settingsRowHover()
    }

    /// 扫码链接：与「连接地址」同源，二维码里带的地址不会再走另一套解析。
    private func pairURL(code: String) -> String {
        let address = host.connectionAddress.replacingOccurrences(of: "http://", with: "")
        return "luma://pair?addr=\(address)&code=\(code)"
    }

    /// 主机服务的拟物图标：开启时是带信号点的「发射台」，关闭时是断开的连接。
    private var hostTile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: host.isRunning
                                     ? [Color.accentColor,
                                        Color.accentColor.opacity(0.70)]
                                     : [Color.primary.opacity(0.16),
                                        Color.primary.opacity(0.09)],
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
            Image(systemName: host.isRunning ? "dot.radiowaves.left.and.right" : "wifi.slash")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 42, height: 42)
        .overlay(alignment: .bottomTrailing) {
            if host.isRunning {
                Circle()
                    .fill(Color.green)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2))
                    .offset(x: 2, y: 2)
            }
        }
        .shadow(color: Color.accentColor.opacity(host.isRunning ? 0.28 : 0),
                radius: 6, y: 2)
    }

    private var addressRow: some View {
        HStack(spacing: 12) {
            iconBadge("globe")
            VStack(alignment: .leading, spacing: 4) {
                Text("连接地址")
                    .font(.system(size: 12.5, weight: .medium))
                Text(host.connectionAddress)
                    .font(.system(size: 12.5, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.055),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                // 端口必须先转成 String：直接插 Int 走的是本地化格式，会显示成「53,652」。
                Text("端口 \(String(host.port)) · 局域网地址 \(host.localAddress == "127.0.0.1" ? "未联网（仅本机可用）" : host.localAddress)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            Button {
                copyAddress()
            } label: {
                Label(copied ? "已复制" : "复制",
                      systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                    .labelStyle(.titleAndIcon)
            }
            .controlSize(.small)
            .disabled(copied)
        }
        .padding(.vertical, 3)
        .settingsRowHover()
    }

    // MARK: - 配对

    /// 页头右侧的倒计时摘要，避免把「还剩 N 秒」塞进码本身。
    private var pairingNote: String {
        guard let code = host.pairingCode, !code.isExpired(now: epoch(now)) else {
            return "尚未生成"
        }
        return "还剩 \(code.remainingSeconds(now: epoch(now))) 秒"
    }

    /// 配对：二维码与 6 位配对码同一个入口。
    /// 没生成码时只留一行入口，不占二维码 / 券的位置；生成后才展开。
    @ViewBuilder
    private var pairingPanel: some View {
        let active = host.pairingCode.flatMap { $0.isExpired(now: epoch(now)) ? nil : $0 }
        if let active {
            HStack(alignment: .top, spacing: 14) {
                // 二维码内容就是 `luma://pair?addr=…&code=…`：
                // mDNS 广播不跨网段，手机扫不到主机时就靠这张码把地址和配对码一起递过去。
                StyledQRCode(text: pairURL(code: active.code),
                             colors: [Color.black, Color(white: 0.16)],
                             quietZone: 2)
                    .padding(8)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08))
                    }
                    .frame(width: 126, height: 126)

                VStack(alignment: .leading, spacing: 8) {
                    Text("用 iPhone 相机对准二维码")
                        .font(.system(size: 12.5, weight: .medium))
                    Text(host.connectionAddress)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled)

                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(active.code)
                            .font(.system(size: 26, weight: .semibold, design: .monospaced))
                            .tracking(6)
                            .textSelection(.enabled)
                            .contentTransition(.numericText())
                        Spacer(minLength: 8)
                        Text("\(active.remainingSeconds(now: epoch(now))) 秒后失效")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                    }

                    GeometryReader { proxy in
                        let total = max(1, HostAuthService.pairingTTLSeconds)
                        let fraction = CGFloat(active.remainingSeconds(now: epoch(now))) / CGFloat(total)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.07))
                            Capsule()
                                .fill(LinearGradient(colors: [Color.accentColor.opacity(0.9),
                                                              LumaBrand.cyan],
                                                     startPoint: .leading,
                                                     endPoint: .trailing))
                                .frame(width: max(4, proxy.size.width * fraction))
                        }
                    }
                    .frame(height: 4)

                    HStack(spacing: 8) {
                        Button("换一张") {
                            regenerateCode()
                        }
                        .controlSize(.small)
                        Button(copiedLink ? "已复制" : "复制链接") {
                            copyPairLink(active.code)
                        }
                        .controlSize(.small)
                        .disabled(copiedLink)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.035))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.10),
                                  style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            }
        } else {
            // 未生成：只留一行，不预留二维码与倒计时的位置。
            HStack(spacing: 10) {
                iconBadge("qrcode")
                VStack(alignment: .leading, spacing: 2) {
                    Text("扫码或输入配对码")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("生成后出现二维码与 6 位配对码，5 分钟内有效。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    regenerateCode()
                } label: {
                    Label("生成配对码", systemImage: "key.fill")
                }
                .controlSize(.small)
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - 已配对设备

    @ViewBuilder
    private var deviceSection: some View {
        Section {
            if host.pairedDevices.isEmpty {
                HStack(spacing: 10) {
                    iconBadge("laptopcomputer.and.iphone")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("还没有设备配对")
                            .font(.system(size: 12.5, weight: .medium))
                        Text("客户端第一次连上后，会出现在这里。")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                }
                .padding(.vertical, 2)
            } else {
                ForEach(host.pairedDevices) { device in
                    deviceRow(device)
                }
            }
        } header: {
            sectionHeader("已配对设备", icon: "laptopcomputer.and.iphone",
                          note: host.pairedDevices.isEmpty ? nil : "\(host.pairedDevices.count) 台")
        } footer: {
            footnote("关闭开关会立刻拒绝这台设备的请求，重新打开即可恢复；撤销配对后需要重新输入配对码。")
        }
    }

    private func deviceRow(_ device: HostDeviceInfo) -> some View {
        HStack(spacing: 10) {
            deviceTile(device)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(device.name)
                        .font(.system(size: 12.5, weight: .medium))
                    if device.paused {
                        Text("已关闭")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                    }
                }
                Text(device.paused
                     ? "已关闭访问 · 打开开关即可恢复"
                     : "最近在线 \(relativeText(device.lastSeenEpoch))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(
                get: { !device.paused },
                set: { host.setDevicePaused(device.id, !$0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help(device.paused ? "打开后这台设备可以继续访问" : "关闭后这台设备的请求会被拒绝")

            Menu {
                Button("撤销配对", role: .destructive) {
                    host.revokeDevice(device.id)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("撤销配对后需要重新输入配对码")
        }
        .padding(.vertical, 2)
        .opacity(device.paused ? 0.72 : 1)
        .settingsRowHover()
    }

    private func deviceTile(_ device: HostDeviceInfo) -> some View {
        Image(systemName: symbol(for: device.kind))
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(device.paused ? Color.secondary : Color.accentColor)
            .frame(width: 30, height: 30)
            .background(device.paused
                        ? Color.primary.opacity(0.05)
                        : Color.accentColor.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - 行与分节

    /// 设置页统一的行图标：24pt 浅底方块 + 次要色符号。
    private func iconBadge(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 24, height: 24)
            .background(Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func tipRow(icon: String, tint: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(tint.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 1)
    }

    /// 分节标题：图标徽章 + 标题 + 状态胶囊 + 一句说明，和其他设置页同一套语法。
    private func sectionHeader(_ title: String,
                               icon: String,
                               badge: String? = nil,
                               badgeColor: Color = .accentColor,
                               note: String? = nil) -> some View {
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

            if let badge {
                Text(badge)
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(badgeColor.opacity(0.10), in: Capsule())
            }

            if let note {
                Text(note)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(.tertiary)
    }

    // MARK: - 辅助

    /// 开关以真实监听状态为准：启动失败会自动弹回关闭。
    private var enabledBinding: Binding<Bool> {
        Binding(get: { host.isRunning },
                set: { host.setEnabled($0, store: store) })
    }

    private func copyAddress() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(host.connectionAddress, forType: .string)
        copied = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }

    private func regenerateCode() {
        host.makePairingCode()
        now = Date()
    }

    private func copyPairLink(_ code: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pairURL(code: code), forType: .string)
        copiedLink = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            copiedLink = false
        }
    }

    private func epoch(_ date: Date) -> Int {
        Int(date.timeIntervalSince1970)
    }

    private func symbol(for kind: HostDeviceKind) -> String {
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
}