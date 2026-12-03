import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore

extension SettingsView {

    // MARK: - 关于

    var aboutPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                AboutBrandHeroView()
                ProductizationSettingsView()
                aboutLegalCard
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    var aboutLegalCard: some View {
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

    func legalRow(icon: String,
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

    func legalSheet(title: String, body text: String) -> some View {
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

    static let backupDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    var lastBackupText: String {
        guard let date = store.vaultLastBackupDate else { return "未备份" }
        return Self.backupDateFormatter.string(from: date)
    }

    /// 两个读数都是纯目录遍历（视频缓存要逐片统计），必须放后台；
    /// `await` 之后仍回到主线程写 `@State`。
    func refreshCacheSize() async {
        let (video, thumbs) = await Task.detached(priority: .utility) {
            (VideoCache.luma.totalSize(),
             LibraryStore.directorySize(at: LibraryPaths.cloudThumbs)
                 + LibraryStore.directorySize(at: LibraryPaths.systemThumbs))
        }.value
        videoCacheSize = video
        thumbnailCacheSize = thumbs
    }

    // MARK: - 调试截图（仅 LUMA_SNAPSHOT=1 时生效）

    var snapshotEnabled: Bool {
        ProcessInfo.processInfo.environment["LUMA_SNAPSHOT"] == "1"
    }

    /// 调试截图：打开设置后自动走完 12 个分页的每一屏，省得手动按 ⌘⇧S。
    func runSnapshotAutomationIfNeeded() async {
        guard snapshotEnabled else { return }
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        for _ in 0..<70 {
            captureAndAdvance()
            try? await Task.sleep(nanoseconds: 1_100_000_000)
        }
    }

    /// 按 ⌘⇧S 截下当前设置页；页面还能往下滚就滚一屏（文件名带序号），
    /// 滚到底才切到下一页，便于整页逐屏对照设计稿。
    func captureAndAdvance() {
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
    /// 预热页以 opacity 0 挂在背景层，这里把视觉隐藏的那几层排除掉。
    func snapshotScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        var found: [NSScrollView] = []
        func walk(_ node: NSView) {
            if let scroll = node as? NSScrollView, !isVisuallyHidden(scroll) { found.append(scroll) }
            node.subviews.forEach(walk)
        }
        walk(view)
        return found.max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }
    }

    /// 逐级向上看 layer 透明度：SwiftUI 的 `.opacity(0)` 落在祖先宿主层上。
    func isVisuallyHidden(_ view: NSView) -> Bool {
        var node: NSView? = view
        while let current = node {
            if let opacity = current.layer?.opacity, opacity < 0.05 { return true }
            node = current.superview
        }
        return false
    }
}
