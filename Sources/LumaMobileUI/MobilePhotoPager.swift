#if os(iOS)
import SwiftUI
import UIKit

/// 全屏看图 / 看视频的舞台，手感对齐 iPhone 原生相册：
///
/// - 左右翻页：走 `ScrollView` 的分页物理，松手能「甩」到下一页，跟手位移不跳变
/// - 下滑归位：内容跟着手指走，松手过阈值就退出，没过就弹回去，背景同步变透明
/// - 双击放大：以点击位置为锚点放大到 2.6 倍，再双击还原
/// - 捏合缩放：1×–6×，小于 1 自动弹回；放大后拖动查看，松手自动回边
///
/// 三处共用：主机图库、本机相册、图站文章图。页面内容由调用方给，只负责手势。
struct MobilePhotoPager<Page: View>: View {
    let count: Int
    @Binding var index: Int
    var onDismiss: () -> Void
    @ViewBuilder var page: (Int) -> Page

    /// 0…1：下拉退出进度，背景跟着变透明。
    @State private var dismissProgress: CGFloat = 0
    /// 当前页被放大时关掉横向翻页，否则拖动会被分页抢走。
    @State private var zoomed = false

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black
                    .opacity(1 - dismissProgress * 0.85)
                    .ignoresSafeArea()

                if count > 0 {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(0..<count, id: \.self) { offset in
                                MobileZoomPage(size: proxy.size,
                                               dismissProgress: $dismissProgress,
                                               isZoomed: $zoomed,
                                               isActive: offset == index,
                                               onDismiss: onDismiss) {
                                    page(offset)
                                }
                                .frame(width: proxy.size.width, height: proxy.size.height)
                                .id(offset)
                                // 翻页动效：跟手缩一点、淡一点，滑到一半能看到下一页「靠过来」。
                                .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                    content
                                        .scaleEffect(phase.isIdentity ? 1 : 0.92)
                                        .opacity(phase.isIdentity ? 1 : 0.55)
                                        .offset(x: -phase.value * 14)
                                }
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollPosition(id: scrollBinding)
                    .scrollIndicators(.hidden)
                    .scrollDisabled(zoomed)
                    .ignoresSafeArea()
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        // 翻到新一页时给一下轻反馈：滑得再快也知道「翻过去了」。
        .onChange(of: index) { _, _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    /// 翻页位置与 `index` 双向同步：翻页写回 `index`，外部改 `index` 也会滚过去。
    private var scrollBinding: Binding<Int?> {
        Binding(get: { index },
                set: { value in
                    guard let value, value != index else { return }
                    index = value
                })
    }
}

/// 单页：负责缩放、拖动与下拉退出。翻页由外层 `ScrollView` 处理。
private struct MobileZoomPage<Content: View>: View {
    let size: CGSize
    @Binding var dismissProgress: CGFloat
    @Binding var isZoomed: Bool
    let isActive: Bool
    var onDismiss: () -> Void
    @ViewBuilder var content: () -> Content

    @State private var scale: CGFloat = 1
    @State private var settledScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var settledOffset: CGSize = .zero
    @State private var anchor: UnitPoint = .center
    @State private var pull: CGSize = .zero
    /// 一次手势只认一个方向：横向交给翻页，纵向才接管下拉退出。
    /// 以前斜着滑一下会先把画面往下拽一点，再被翻页抢走，看起来「抖」。
    @State private var pullDecided = false
    @State private var pullLocked = false

    private var maxScale: CGFloat { 6 }
    /// 放大阈值留一点余量：1.02 倍以内都当「没放大」，避免轻微捏合把翻页关掉。
    private var zoomThreshold: CGFloat { 1.02 }

    var body: some View {
        content()
            .scaleEffect(scale, anchor: anchor)
            .offset(x: offset.width + pull.width, y: offset.height + pull.height)
            // 下拉时稍微缩一点，像原生那样「被拉走」而不是整块平移。
            .scaleEffect(pullScale, anchor: .center)
            .contentShape(Rectangle())
            .simultaneousGesture(pinch)
            .simultaneousGesture(pullToDismiss)
            .highPriorityGesture(pan, including: isZoomed ? .all : .none)
            .onTapGesture(count: 2, coordinateSpace: .local) { point in
                toggleZoom(at: point)
            }
            .onChange(of: isActive) { _, active in
                // 翻到别页时把缩放状态收好，回来还是原始大小。
                guard !active else { return }
                reset(animated: false)
            }
    }

    private var pullScale: CGFloat {
        max(0.72, 1 - abs(pull.height) / max(size.height, 1) * 0.55)
    }

    // MARK: - 手势

    private var pinch: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                scale = min(maxScale, max(0.7, settledScale * value.magnification))
                isZoomed = scale > zoomThreshold
            }
            .onEnded { _ in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.86)) {
                    if scale < 1 { scale = 1 }
                    scale = min(scale, maxScale)
                    settledScale = scale
                    isZoomed = scale > zoomThreshold
                    if isZoomed {
                        offset = clamped(offset, scale: scale)
                        settledOffset = offset
                    } else {
                        offset = .zero
                        settledOffset = .zero
                        anchor = .center
                    }
                }
            }
    }

    private var pan: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard isZoomed else { return }
                offset = CGSize(width: settledOffset.width + value.translation.width,
                                height: settledOffset.height + value.translation.height)
            }
            .onEnded { _ in
                guard isZoomed else { return }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
                    offset = clamped(offset, scale: scale)
                    settledOffset = offset
                }
            }
    }

    /// 只有没放大时才接管：竖直方向的拖动 = 下拉退出，横向一律让给翻页。
    private var pullToDismiss: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard !isZoomed else { return }
                let dx = abs(value.translation.width)
                let dy = abs(value.translation.height)
                if !pullDecided {
                    guard max(dx, dy) >= 10 else { return }
                    pullDecided = true
                    pullLocked = dy > dx * 1.25
                    guard pullLocked else { return }
                }
                guard pullLocked else { return }
                pull = CGSize(width: value.translation.width * 0.22, height: value.translation.height)
                dismissProgress = min(1, dy / (size.height * 0.45))
            }
            .onEnded { value in
                defer {
                    pullDecided = false
                    pullLocked = false
                }
                guard pullLocked, !isZoomed, pull != .zero else { return }
                let passed = value.translation.height > max(110, size.height * 0.14)
                if passed {
                    withAnimation(.easeOut(duration: 0.2)) {
                        pull = CGSize(width: value.translation.width * 0.5, height: size.height * 0.75)
                        dismissProgress = 1
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { onDismiss() }
                } else {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                        pull = .zero
                        dismissProgress = 0
                    }
                }
            }
    }

    // MARK: - 辅助

    private func toggleZoom(at point: CGPoint) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            if scale > zoomThreshold {
                scale = 1
                settledScale = 1
                offset = .zero
                settledOffset = .zero
                anchor = .center
                isZoomed = false
            } else {
                anchor = UnitPoint(x: min(max(point.x / max(size.width, 1), 0), 1),
                                   y: min(max(point.y / max(size.height, 1), 0), 1))
                scale = 2.6
                settledScale = 2.6
                offset = .zero
                settledOffset = .zero
                isZoomed = true
            }
        }
    }

    private func reset(animated: Bool) {
        let body = {
            scale = 1
            settledScale = 1
            offset = .zero
            settledOffset = .zero
            anchor = .center
            pull = .zero
            isZoomed = false
        }
        if animated {
            withAnimation(.easeOut(duration: 0.2), body)
        } else {
            body()
        }
    }

    /// 放大后拖动不能把画面拖出边框：最多只能到放大出来的那部分。
    private func clamped(_ value: CGSize, scale: CGFloat) -> CGSize {
        let maxX = max(0, (scale - 1) * size.width / 2)
        let maxY = max(0, (scale - 1) * size.height / 2)
        return CGSize(width: min(max(value.width, -maxX), maxX),
                      height: min(max(value.height, -maxY), maxY))
    }
}
#endif