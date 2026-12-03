#if os(iOS)
import SwiftUI

// MARK: - 影院 / 资源共用的一级筛选条

/// 一级筛选条：大字号标签 + 下划线，选中项自动滚回窗口中间，右侧可带搜索入口。
/// 影院页的「综合 / 电影 / 短剧…」、资源页的「全部 / 图集 / 影视…」和站点大轨用的是同一套。
struct MediaBigTabRail: View {
    struct Tab: Identifiable {
        let id: String
        let title: String
    }

    let tabs: [Tab]
    let selectedID: String
    var onSelect: (String) -> Void
    var onSearch: (() -> Void)?
    /// 末尾附带一个入口（资源页的「全部站点 ›」）。
    var footerTitle: String?
    var onFooter: (() -> Void)?

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(tabs) { tab in
                            tabButton(tab)
                                .id(tab.id)
                        }
                        if let footerTitle, let onFooter {
                            Button(action: onFooter) {
                                Text(footerTitle)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(theme.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page - 7)
                }
                // 点开 / 左右滑换筛选后，把当前项滚进窗口，别只剩一条下划线在外面。
                .onChange(of: selectedID) { _, fresh in
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(fresh, anchor: .center) }
                }
                .onAppear { proxy.scrollTo(selectedID, anchor: .center) }
            }

            if let onSearch {
                Button(action: onSearch) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(theme.text2)
                        .frame(width: 34, height: 34)
                        .background(theme.surface2, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, PhoneSpacing.page)
            }
        }
    }

    private func tabButton(_ tab: Tab) -> some View {
        let active = tab.id == selectedID
        return Button { onSelect(tab.id) } label: {
            VStack(spacing: 5) {
                Text(tab.title)
                    .font(.system(size: active ? 19 : 16, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? theme.text : theme.text3)
                    .lineLimit(1)
                Capsule()
                    .fill(active ? theme.accent : .clear)
                    .frame(width: 18, height: 2.5)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
#endif