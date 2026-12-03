#if os(iOS)
import SwiftUI

/// 自动续页：滚到离底部不足一屏就取下一页，和 mac 的 InfiniteScrollPaging 一致。
/// 用 iOS 18 的滚动几何回调，内容变高后剩余距离自然变大，所以不会连环翻页；
/// 加载中 / 已到底时不再触发。
extension View {
    func mobileAutoPaging(isEnabled: Bool,
                          prefetch: CGFloat = 900,
                          action: @escaping () -> Void) -> some View {
        onScrollGeometryChange(for: Bool.self) { geometry in
            guard isEnabled, geometry.contentSize.height > 0 else { return false }
            let remaining = geometry.contentSize.height - geometry.visibleRect.maxY
            return remaining < prefetch
        } action: { _, nearBottom in
            if nearBottom { action() }
        }
    }
}

/// 续页页脚：只有三种状态，没有需要手动点的按钮——
/// 「正在加载下一页…」/「继续下滑自动加载下一页」/「已加载全部 N 条」。
struct MobilePagingFooter: View {
    var isLoading: Bool
    var hasMore: Bool
    var doneText: String
    /// 页脚自己触发续页。放在非懒加载容器里时要关掉，交给 mobileAutoPaging 的滚动几何判断。
    var autoTrigger: Bool = true
    var onLoadMore: () -> Void

    @Environment(\.phoneTheme) private var theme
    @State private var appeared = false

    var body: some View {
        Group {
            if hasMore {
                HStack(spacing: 6) {
                    if isLoading {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(theme.text3)
                        Text("正在加载下一页…")
                    } else {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 9, weight: .bold))
                        Text("继续下滑自动加载下一页")
                    }
                }
            } else if !doneText.isEmpty {
                Text(doneText)
            }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(theme.text4)
        .frame(height: 44)
        .frame(maxWidth: .infinity)
        .onAppear {
            appeared = true
            fire()
        }
        .onDisappear { appeared = false }
        .onChange(of: isLoading) { _, loading in
            guard !loading else { return }
            // 一页不满一屏时，页脚还留在视口里：稍等再补一页，直到占满。
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 600_000_000)
                fire()
            }
        }
    }

    private func fire() {
        guard autoTrigger, appeared, hasMore, !isLoading else { return }
        onLoadMore()
    }
}
#endif