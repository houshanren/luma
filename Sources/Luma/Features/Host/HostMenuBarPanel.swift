import AppKit
import Observation
import SwiftUI

/// 菜单栏图标与下拉面板的宿主。
///
/// 不用 SwiftUI 的 `MenuBarExtra(.window)`：它的窗口自带内边距和一层材质底，
/// 面板会离菜单栏留一条透明缝，四周还多出一圈灰边，与设计稿的「玻璃卡片就是窗口本身」不一致。
/// 这里用 `NSStatusItem` + 自建 `NSPanel`：面板尺寸等于内容尺寸，顶边紧贴菜单栏下沿。
@MainActor
final class HostMenuBarPanelController: NSObject {

    static let shared = HostMenuBarPanelController()

    private var host: HostServerController { .shared }
    private var statusItem: NSStatusItem?
    private var panel: HostMenuPanel?
    private var hosting: HostMenuHostingView?
    private let alertDot = NSView()
    private var store: LibraryStore?
    private var monitors: [Any] = []
    private var isAdjustingFrame = false
    /// 最近一次开合的时间戳：状态项在部分系统版本上会把一次点击投递两次 action，
    /// 不做去抖就会「开→关」互相抵消（点好几下才弹出）或弹出后立刻闪没。
    private var lastToggleAt: TimeInterval = 0
    /// 面板刚出现的时间戳：0.25 秒内的「点外面」全部忽略，避免开窗瞬间被自身点击判据关掉。
    private var shownAt: TimeInterval = 0

    static let panelWidth: CGFloat = 336

    /// App 启动时调用一次：注入图库 Store（面板里的开关、审批都要用它）。
    func install(store: LibraryStore) {
        guard self.store == nil else { return }
        self.store = store
        observeState()
        // 状态项必须等 NSApplication 起来后再建，否则拿不到系统状态栏。
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.syncStatusItem()
            self.installMonitors()
        }
    }

    // MARK: - 状态项

    private func syncStatusItem() {
        let visible = host.isMenuBarIconVisible
        if visible, statusItem == nil {
            createStatusItem()
        } else if !visible, statusItem != nil {
            hide()
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
            }
            statusItem = nil
        }
        refreshStatusItem()
    }

    private func createStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = LumaMenuBarGlyph.image
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(togglePanel)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])

            alertDot.wantsLayer = true
            alertDot.layer?.backgroundColor = NSColor.systemRed.cgColor
            alertDot.layer?.cornerRadius = 2.75
            alertDot.isHidden = true
            alertDot.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(alertDot)
            NSLayoutConstraint.activate([
                alertDot.widthAnchor.constraint(equalToConstant: 5.5),
                alertDot.heightAnchor.constraint(equalToConstant: 5.5),
                alertDot.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -2),
                alertDot.topAnchor.constraint(equalTo: button.topAnchor, constant: 2)
            ])
        }
        statusItem = item
    }

    private func refreshStatusItem() {
        guard let button = statusItem?.button else { return }
        alertDot.isHidden = host.pendingApprovals.isEmpty
        button.toolTip = statusText
        button.setAccessibilityLabel(statusText)
    }

    private var statusText: String {
        if host.portConflict != nil { return "拾光主机：端口冲突" }
        if host.isRunning {
            let pending = host.pendingApprovals.count
            return pending > 0 ? "拾光主机：正在广播，\(pending) 个待确认" : "拾光主机：正在广播"
        }
        if host.isPaused { return "拾光主机：已暂停" }
        return "拾光主机：已关闭"
    }

    // MARK: - 面板

    @objc private func togglePanel() {
        let stamp = ProcessInfo.processInfo.systemUptime
        guard stamp - lastToggleAt > 0.2 else { return }
        lastToggleAt = stamp
        if panel?.isVisible == true {
            hide()
        } else {
            show()
        }
    }

    private func show() {
        guard let store else { return }
        let panel = ensurePanel(store: store)
        let size = fittedSize()
        panel.setContentSize(size)
        position(panel, size: size)
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        shownAt = ProcessInfo.processInfo.systemUptime
        // 首次布局可能晚一帧才拿到真实高度：补一次高度，避免先闪出一个小面板再撑开。
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = self.panel, panel.isVisible else { return }
            let fitted = self.fittedSize()
            guard abs(fitted.height - panel.frame.height) > 0.5 else { return }
            var frame = panel.frame
            frame.size.height = fitted.height
            frame.origin.y = frame.maxY - fitted.height
            panel.setFrame(frame, display: true)
        }
    }

    /// 内容理想尺寸：宽度固定，高度按 SwiftUI 内容的实际排版算。
    private func fittedSize() -> NSSize {
        guard let hosting else { return NSSize(width: Self.panelWidth, height: 320) }
        hosting.layoutSubtreeIfNeeded()
        let height = ceil(hosting.fittingSize.height)
        return NSSize(width: Self.panelWidth, height: max(120, height))
    }

    /// 关闭面板。外点、切换 Space、图标被隐藏时都会调用。
    func hide() {
        panel?.orderOut(nil)
    }

    private func ensurePanel(store: LibraryStore) -> HostMenuPanel {
        if let panel { return panel }

        let view = HostMenuHostingView(rootView: AnyView(HostMenuBarView().environment(store)))
        view.onLayout = { [weak self] in self?.resizeToFit() }

        let panel = HostMenuPanel(contentRect: NSRect(x: 0, y: 0, width: Self.panelWidth, height: 320),
                                  styleMask: [.borderless, .nonactivatingPanel],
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
        // 系统默认的淡入淡出会与「点开立刻被外侧点击判据关掉」叠成一次闪烁，
        // 这里直接不做窗口动画，开合是瞬时的。
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = view

        self.panel = panel
        self.hosting = view
        return panel
    }

    /// 内容高度变化（出现待审批、设备列表增减）时保持顶边不动，只改高度。
    private func resizeToFit() {
        guard let panel, panel.isVisible, let hosting, !isAdjustingFrame else { return }
        let height = max(120, ceil(hosting.fittingSize.height))
        guard abs(panel.frame.height - height) > 0.5 else { return }
        isAdjustingFrame = true
        var frame = panel.frame
        frame.size.height = height
        frame.origin.y = frame.maxY - height
        panel.setFrame(frame, display: true)
        isAdjustingFrame = false
    }

    /// 顶边贴着状态项窗口的底边——也就是菜单栏的下沿，横向居中在图标下方并夹在屏幕内。
    private func position(_ panel: NSPanel, size: NSSize) {
        guard let button = statusItem?.button, let buttonWindow = button.window else { return }
        let anchor = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen ?? NSScreen.main
        var x = anchor.midX - size.width / 2
        if let visible = screen?.visibleFrame {
            x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        }
        panel.setFrame(NSRect(x: x.rounded(),
                              y: anchor.minY - size.height,
                              width: size.width,
                              height: size.height),
                       display: true)
    }

    // MARK: - 关闭时机

    private func installMonitors() {
        guard monitors.isEmpty else { return }

        // 事件监视器本来就在主线程回调：直接同步判断，不要再派发 Task，
        // 否则「点图标打开」和「异步判定点在外面」会抢同一帧，出现点一下闪一下。
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown],
                                                          handler: { _ in
            MainActor.assumeIsolated {
                HostMenuBarPanelController.shared.hideIfClickOutside()
            }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown],
                                                        handler: { event in
            MainActor.assumeIsolated {
                HostMenuBarPanelController.shared.hideIfClickOutside()
            }
            return event
        }) {
            monitors.append(local)
        }
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(screenParametersChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self,
                                                          selector: #selector(activeSpaceChanged),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification,
                                                          object: nil)
    }

    private func hideIfClickOutside() {
        guard let panel, panel.isVisible else { return }
        // 刚弹出的一瞬间不判外点：状态项的 mouseDown / mouseUp 分属两次事件回放，
        // 中间这一帧很容易被误判成「点在面板外」。
        guard ProcessInfo.processInfo.systemUptime - shownAt > 0.25 else { return }
        let point = NSEvent.mouseLocation
        if panel.frame.contains(point) { return }
        // 点在图标上交给 togglePanel：这里不能先关，否则会「关掉又打开」。
        if let button = statusItem?.button, let window = button.window {
            let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
            if rect.contains(point) { return }
        }
        hide()
    }

    @objc private func screenParametersChanged() {
        guard let panel, panel.isVisible else { return }
        position(panel, size: panel.frame.size)
    }

    @objc private func activeSpaceChanged() {
        hide()
    }

    // MARK: - 追随主机状态

    /// 观察与状态项相关的读数：显隐策略、待审批红点、暂停 / 端口冲突。
    private func observeState() {
        withObservationTracking {
            _ = host.isMenuBarIconVisible
            _ = host.pendingApprovals.count
            _ = host.isRunning
            _ = host.isPaused
            _ = host.portConflict
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.syncStatusItem()
                self.observeState()
            }
        }
    }
}

/// 面板窗口：无边框、不激活 App，但可以成为 key，控件才能正常响应点击。
private final class HostMenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 内容尺寸变化时回调：面板高度要跟着内容走，不能留空。
private final class HostMenuHostingView: NSHostingView<AnyView> {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }
}

// MARK: - 仅保留菜单栏

/// 「仅保留菜单栏」模式：关掉主窗口后把 Dock 图标彻底收掉，App 只作为菜单栏常驻进程存在。
///
/// 只在「多端访问开启」时生效：否则收掉 Dock 图标后既没有菜单栏入口也没有窗口，
/// App 会变成一个看不见也点不到的进程。打开主窗口时切回 `.regular`，Dock 图标随窗口一起回来。
enum HostDockMode {
    static let key = "luma.host.menubar.only"

    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: key) }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: key)
    }

    /// 按偏好与窗口状态落定激活策略：有可见主窗口（或没开多端访问）一律回到 `.regular`。
    @MainActor
    static func apply() {
        let menuBarOnly = isEnabled && HostServerController.shared.hostEnabled
        let policy: NSApplication.ActivationPolicy =
            (menuBarOnly && !hasVisibleMainWindow) ? .accessory : .regular
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
    }

    /// 主窗口仍开着时不收 Dock：用户还在图库里，需要能切回来的 App 图标。
    @MainActor
    private static var hasVisibleMainWindow: Bool {
        NSApp.windows.contains {
            $0.isVisible && $0.styleMask.contains(.titled)
                && !($0 is NSPanel) && $0.sheetParent == nil
        }
    }
}