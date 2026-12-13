import SwiftUI

/// 顶栏「下载」入口：与搜索框、问 AI 拼成同一条组合条，所有搜索入口共用。
///
/// 只留图标，不带文字；点击进入磁力任务页（内容区整页），不新增侧边栏项、不弹浮动窗。
struct TorrentDownloadSegment: View {
    @Environment(LibraryStore.self) private var store: LibraryStore?
    /// 窄栏 / 小搜索框使用更紧凑的内边距。
    var compact = false
    /// 与后面的搜索图标之间是否画一条细分割线。
    var showsDivider = true

    @State private var hovering = false

    var body: some View {
        if let store {
            HStack(spacing: 0) {
                Button {
                    TorrentTaskStore.shared.open(in: store)
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                        .frame(width: compact ? 22 : 24)
                        // 内高撑满胶囊，hover 高亮不再缩在中间。
                        .frame(maxHeight: .infinity)
                        .background(Color.primary.opacity(hovering ? 0.08 : 0),
                                    in: Capsule(style: .continuous))
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .frame(maxHeight: .infinity)
                .padding(.vertical, LumaToolbarMetrics.pillInnerInset)
                .onHover { hovering = $0 }
                .help("下载：磁力任务（⇧⌘M）")
                .accessibilityLabel("下载")

                if showsDivider {
                    Rectangle()
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 0.5)
                        .frame(maxHeight: .infinity)
                        .padding(.vertical, LumaToolbarMetrics.pillDividerInset)
                        .padding(.horizontal, 5)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var active: Bool { store?.sidebarItem == .torrents }
}