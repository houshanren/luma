import SwiftUI
import AppKit

/// 查看器当前画面的窗口矩形快照。
///
/// 关闭查看器时要把画面缩回网格里的那一格：RootView 在 `viewerID` 置空的那一刻读这里，
/// 不必和查看器自身的生命周期抢时序（查看器此时已经在移除动画里，尺寸不再可靠）。
@MainActor
enum ViewerStageRegistry {
    struct Snapshot {
        let photoID: UUID
        /// 画面在窗口坐标系里的矩形（左下原点）。
        let windowRect: CGRect
        let image: NSImage?
        /// 宽 / 高
        let aspectRatio: CGFloat
    }

    private static var snapshot: Snapshot?

    static func update(photoID: UUID, windowRect: CGRect, image: NSImage?, aspectRatio: CGFloat) {
        snapshot = Snapshot(photoID: photoID,
                            windowRect: windowRect,
                            image: image,
                            aspectRatio: aspectRatio)
    }

    /// 画面不可用于补间（还在加载、被放大过）时清掉，避免关闭时用一个过期矩形。
    static func clear(photoID: UUID? = nil) {
        if let photoID, snapshot?.photoID != photoID { return }
        snapshot = nil
    }

    /// 取走并清空：一次关闭只补间一次，下一次打开重新记录。
    static func consume(photoID: UUID) -> Snapshot? {
        guard let snapshot, snapshot.photoID == photoID else { return nil }
        self.snapshot = nil
        return snapshot
    }
}

/// 报告自己在窗口坐标系里的矩形（左下原点）。
///
/// SwiftUI 拿不到 NSView 的窗口坐标，而 match-move 必须在窗口坐标系里对齐格子的位置，
/// 所以用一个透明探针在布局时把舞台矩形报上来。
struct WindowRectProbe: NSViewRepresentable {
    let onChange: (CGRect) -> Void

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: Probe, context: Context) {
        view.onChange = onChange
        view.reportIfNeeded()
    }

    final class Probe: NSView {
        var onChange: ((CGRect) -> Void)?
        private var lastRect: CGRect = .null

        override func layout() {
            super.layout()
            reportIfNeeded()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            reportIfNeeded()
        }

        func reportIfNeeded() {
            guard window != nil else { return }
            let rect = convert(bounds, to: nil)
            guard rect.width > 0.5, rect.height > 0.5, rect != lastRect else { return }
            lastRect = rect
            // 布局过程中改状态要推到下一轮，否则会和当次 body 求值打架。
            DispatchQueue.main.async { [weak self] in
                self?.onChange?(rect)
            }
        }
    }
}