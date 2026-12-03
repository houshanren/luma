import AppKit
import LumaHostCore
import SwiftUI

/// 连接请求的审批浮窗：这是审批的唯一入口，不再另外发系统通知。
///
/// 与普通弹窗的区别：
/// - `NSPanel` + `.nonactivatingPanel`：点按钮不会把 App 拉到前台；
/// - `.statusBar` 层级 + `.canJoinAllSpaces`：全屏视频上也能看见，不跟着桌面切换消失；
/// - 30 秒倒计时，无人处理即视为拒绝，避免请求一直挂着。
@MainActor
final class HostApprovalPanel {

    static let shared = HostApprovalPanel()

    private var panel: NSPanel?
    /// 当前浮窗展示的请求：自动拒绝 / 队列前进时用它判断该不该关窗。
    private(set) var approvalID: String?

    var isShowing: Bool { panel?.isVisible == true }

    /// 同时只展示一条：其余请求在菜单栏面板里手动处理。
    func show(approval: HostPairApproval,
              onAllow: @escaping () -> Void,
              onDeny: @escaping () -> Void) {
        guard !isShowing else { return }

        let card = HostApprovalCard(approval: approval, onAllow: onAllow, onDeny: onDeny)
        let hosting = NSHostingView(rootView: card)
        let size = hosting.fittingSize

        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.nonactivatingPanel, .borderless],
                            backing: .buffered,
                            defer: false)
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = hosting

        let screen = NSScreen.main ?? NSScreen.screens.first
        if let visible = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: visible.maxX - size.width - 14,
                                         y: visible.maxY - size.height - 14))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        self.approvalID = approval.id
    }

    /// 只关掉指定请求的浮窗：队列里另一个请求超时时，不能把当前这张卡一起关掉。
    func dismiss(id: String) {
        guard approvalID == id else { return }
        dismiss()
    }

    func dismiss() {
        panel?.orderOut(nil)
        panel = nil
        approvalID = nil
    }
}

/// 浮窗内容：设备、验证码、倒计时与允许 / 拒绝。
private struct HostApprovalCard: View {
    let approval: HostPairApproval
    let onAllow: () -> Void
    let onDeny: () -> Void

    /// 浮窗展示窗口固定 30 秒，与主机侧的自动拒绝定时器一致。
    private let deadline = Date().addingTimeInterval(30)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(deadline.timeIntervalSince(context.date).rounded(.up)))
            VStack(alignment: .leading, spacing: 12) {
                header
                codeRow
                Text("请与手机屏幕上显示的数字核对一致。允许后，这台设备可以浏览本机的照片与影片。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(HostPalette.text3)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(HostPalette.line)
                            Capsule()
                                .fill(LinearGradient(colors: [HostPalette.gold,
                                                              Color(red: 0.851, green: 0.533, blue: 0.357)],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: proxy.size.width * CGFloat(remaining) / 30)
                        }
                    }
                    .frame(height: 3)

                    Text("\(remaining) 秒后自动拒绝")
                        .font(.system(size: 9.5))
                        .foregroundStyle(HostPalette.text3)
                        .monospacedDigit()
                        .fixedSize()
                }

                HStack(spacing: 8) {
                    Button {
                        onAllow()
                    } label: {
                        Label("允许", systemImage: "checkmark")
                    }
                    .buttonStyle(HostPillButtonStyle(tone: .dark, expand: true))

                    Button {
                        onDeny()
                    } label: {
                        Label("拒绝", systemImage: "xmark")
                    }
                    .buttonStyle(HostPillButtonStyle(expand: true))
                }
            }
            .padding(16)
            .frame(width: 360)
            .background(HostGlassBackground())
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(HostPalette.gold.opacity(0.18))
                    .frame(width: 28, height: 28)
                Image(systemName: deviceSymbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(HostPalette.goldText)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("「\(approval.deviceName)」请求连接")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(HostPalette.text)
                Text(approval.remoteAddress.isEmpty
                        ? "\(kindLabel) · 局域网设备"
                        : approval.remoteAddress)
                    .font(.system(size: 10.5))
                    .foregroundStyle(HostPalette.text3)
                    .monospacedDigit()
            }

            Spacer(minLength: 0)

            Text("待确认")
                .font(.system(size: 9, weight: .medium))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(HostPalette.gold.opacity(0.16), in: Capsule())
                .foregroundStyle(HostPalette.goldText)
        }
    }

    private var codeRow: some View {
        HStack(spacing: 6) {
            ForEach(Array(approval.verifyCode.enumerated()), id: \.offset) { _, character in
                Text(String(character))
                    .font(.system(size: 22, weight: .semibold, design: .monospaced))
                    .foregroundStyle(HostPalette.codeText)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(HostPalette.codeFill,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(HostPalette.codeBorder, lineWidth: 1)
                    }
            }
        }
        .padding(.top, 2)
    }

    private var deviceSymbol: String {
        guard let kind = HostDeviceKind(rawValue: approval.deviceKind) else { return "wifi" }
        switch kind {
        case .iphone: return "iphone"
        case .ipad: return "ipad"
        case .mac: return "desktopcomputer"
        case .windows: return "pc"
        case .androidPhone: return "candybarphone"
        case .androidTV: return "tv"
        }
    }

    private var kindLabel: String {
        guard let kind = HostDeviceKind(rawValue: approval.deviceKind) else { return "未知设备" }
        switch kind {
        case .mac: return "Mac"
        case .windows: return "Windows"
        case .iphone: return "iPhone"
        case .ipad: return "iPad"
        case .androidPhone: return "Android 手机"
        case .androidTV: return "Android TV"
        }
    }
}