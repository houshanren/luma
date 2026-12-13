import SwiftUI

/// 磁力任务页的 tab。设置已经挪到全局设置「资源下载」页，这里只留任务与搜索。
enum TorrentPageTab: String, CaseIterable, Identifiable {
    case tasks, search

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tasks: return "任务"
        case .search: return "搜索"
        }
    }

    var icon: String {
        switch self {
        case .tasks: return "tray.full.fill"
        case .search: return "magnifyingglass"
        }
    }
}

/// 磁力页内容：tab 本身放在窗口工具栏（`TorrentToolbarTabs`），这里只画当前 tab。
struct TorrentPage: View {
    @Environment(LibraryStore.self) private var library
    @State private var tasks = TorrentTaskStore.shared
    @AppStorage("luma.torrent.pageTab") private var tabRaw = TorrentPageTab.tasks.rawValue

    private var tab: TorrentPageTab {
        TorrentPageTab(rawValue: tabRaw) ?? .tasks
    }

    var body: some View {
        ZStack {
            TorrentPageBackdrop()
            Group {
                switch tab {
                case .tasks:
                    TorrentTasksTab()
                case .search:
                    TorrentSearchTab()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // 删除 / 清理确认：应用内卡片，不弹系统告警。
            if let confirmation = tasks.pendingConfirmation {
                TorrentConfirmOverlay(request: confirmation)
                    .transition(.opacity)
                    .zIndex(9)
            }
        }
        .onAppear { tasks.activate() }
        .onDisappear { tasks.deactivate() }
        .onExitCommand { tasks.close(in: library) }
    }
}

/// 轻轻的品牌色氛围底：只在磁力页出现，不抢卡片内容。
struct TorrentPageBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.accentColor.opacity(0.075), .clear],
                           startPoint: .topLeading,
                           endPoint: .center)
            RadialGradient(colors: [Color.accentColor.opacity(0.045), .clear],
                           center: .topTrailing,
                           startRadius: 10,
                           endRadius: 560)
        }
        .allowsHitTesting(false)
    }
}

/// 工具栏里的胶囊：任务 / 搜索。
///
/// 状态直接读写 `@AppStorage`，和页面内容同一份；点顶栏的下载图标再点一次就是关闭。
/// 下载与引擎的开关统一收在全局设置 ›「资源下载」，这里不再放齿轮。
struct TorrentToolbarTabs: View {
    @AppStorage("luma.torrent.pageTab") private var tabRaw = TorrentPageTab.tasks.rawValue
    @State private var tasks = TorrentTaskStore.shared

    private var selection: TorrentPageTab {
        TorrentPageTab(rawValue: tabRaw) ?? .tasks
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(TorrentPageTab.allCases) { tab in
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { tabRaw = tab.rawValue }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 10, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                        if tab == .tasks, tasks.activeCount > 0 {
                            Text("\(tasks.activeCount)")
                                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                .foregroundStyle(selection == tab ? Color.accentColor : Color.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(selection == tab ? Color.white : Color.accentColor,
                                            in: Capsule())
                        }
                    }
                    .fixedSize()
                    .foregroundStyle(selection == tab ? Color.white : Color.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4.5)
                    .background {
                        if selection == tab {
                            Capsule(style: .continuous)
                                .fill(LinearGradient(colors: [Color.accentColor,
                                                              Color.accentColor.opacity(0.78)],
                                                     startPoint: .top,
                                                     endPoint: .bottom))
                                .shadow(color: Color.accentColor.opacity(0.28), radius: 5, y: 1.5)
                        }
                    }
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .help(tab.title)
            }
        }
        .padding(3)
        .fixedSize()
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
        .accessibilityLabel("磁力页面切换")
    }
}