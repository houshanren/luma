import SwiftUI
import AppKit
import LumaCore
import LumaDesign
import LumaGrid
import LumaDomain

/// 自绘图库的诊断日志：默认关闭，`LUMA_WALL_DIAG=1` 启动后写 `/tmp/luma-wall.log`（上限 200 行）。
///
/// 用来回答「为什么没走自绘」「落位算到哪里」这类问题——分流条件写在 App 侧，
/// 只有把入口判断也记下来，才能区分是没渲染还是根本没走这条分支。
package enum WallDiagnostics {
    private static let enabled = ProcessInfo.processInfo.environment["LUMA_WALL_DIAG"] == "1"
    private static var count = 0
    private static var lastMessage = ""

    package static func note(_ text: String) {
        guard enabled else { return }
        // 同一个消息连续重复时只记一次：分流判断在 body 里，每次刷新都会走到。
        guard text != lastMessage else { return }
        lastMessage = text
        guard count < 200 else { return }
        count += 1
        let line = "\(Date().timeIntervalSince1970) \(text)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = URL(fileURLWithPath: "/tmp/luma-wall.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}

/// 照片墙：一个 `NSScrollView` + 一块自绘文档视图。
///
/// 这是官方 `PXGView` 的思路——**滚动、布局、绘制、命中都在同一个坐标系里**。
/// 混合方案（SwiftUI 格子 + 背后 NSView 画布）之所以抖，是因为滚动动画期间
/// SwiftUI 的模型位置和屏幕上正在显示的位置不同步；这里滚动就是 NSScrollView 的
/// 原生滚动，文档视图的 `visibleRect` 永远等于屏幕上真正可见的那一段。
package struct PhotoWallView: NSViewRepresentable {
    package var photos: [PhotoItem]
    /// 已加载窗口第一张在整库里的全局下标（用于取图优先级）。
    package var indexOffset: Int
    package var columns: Int
    package var cellSide: CGFloat
    package var spacing: CGFloat
    package var cornerRadius: CGFloat
    package var maxPixel: CGFloat
    /// 已加载窗口在文档坐标里的上沿。
    package var windowTop: CGFloat
    /// 整库虚拟高度（文档视图高度）。
    package var contentHeight: CGFloat
    package var selectedIDs: Set<UUID>
    /// 首次出现时把视野落到已加载窗口的底部（「新照片在底部」的进入位置）。
    package var startAtBottom: Bool = false
    /// 正序网格里窗口不在文档顶部时的落位点（窗口上沿）。窗口元数据晚于首帧到达时也用它自救。
    package var initialScrollY: CGFloat?
    /// 需要滚动到的照片（键盘移动选择 / 关闭查看器回到原处）。消费后回调 `onScrollTargetConsumed`。
    package var scrollTargetID: UUID?
    /// 只做最小滚动：目标已经在屏幕里就不动。
    package var scrollTargetMinimal: Bool = false
    /// 元数据版本（收藏 / 评分 / 旗标 / 色标变化）：变了就重画可见格子的角标。
    package var badgeRevision: Int = 0

    /// (scrollOffset, viewportHeight)
    package var onScroll: ((CGFloat, CGFloat) -> Void)?
    /// (photoID, modifiers)
    package var onClick: ((UUID, NSEvent.ModifierFlags) -> Void)?
    package var onDoubleClick: ((UUID) -> Void)?
    package var onBackgroundClick: (() -> Void)?
    /// 已经滚到目标（或目标不在当前窗口里）：由调用方清掉 `scrollTargetID`。
    package var onScrollTargetConsumed: (() -> Void)?
    /// 拖出时携带的照片集合。
    package var dragIDs: ((UUID) -> Set<UUID>)?
    /// 拖到某张照片上（相簿内排序）。
    package var onDrop: (([NSItemProvider], UUID, Bool) -> Bool)?
    /// 右键菜单。
    package var onContextMenu: ((UUID, Set<UUID>) -> NSMenu?)?
    /// 框选结果。
    package var onMarquee: ((Set<UUID>) -> Void)?
    /// 捏合结束：交出吸附后的目标格子边长。
    package var onPinchEnd: ((CGFloat) -> Void)?
    /// 已经缩到最小还要继续缩：切到月视图，参数是指针下的照片。
    package var onPinchOut: ((UUID?) -> Void)?
    /// 选中 / 悬停描边使用的强调色（不传就用系统强调色）。
    package var accentColor: NSColor = .controlAccentColor

    package init(photos: [PhotoItem],
                 indexOffset: Int,
                 columns: Int,
                 cellSide: CGFloat,
                 spacing: CGFloat,
                 cornerRadius: CGFloat,
                 maxPixel: CGFloat,
                 windowTop: CGFloat,
                 contentHeight: CGFloat,
                 selectedIDs: Set<UUID>,
                 startAtBottom: Bool = false,
                 initialScrollY: CGFloat? = nil,
                 scrollTargetID: UUID? = nil,
                 scrollTargetMinimal: Bool = false,
                 badgeRevision: Int = 0,
                 onScroll: ((CGFloat, CGFloat) -> Void)? = nil,
                 onClick: ((UUID, NSEvent.ModifierFlags) -> Void)? = nil,
                 onDoubleClick: ((UUID) -> Void)? = nil,
                 onBackgroundClick: (() -> Void)? = nil,
                 onScrollTargetConsumed: (() -> Void)? = nil,
                 dragIDs: ((UUID) -> Set<UUID>)? = nil,
                 onDrop: (([NSItemProvider], UUID, Bool) -> Bool)? = nil,
                 onContextMenu: ((UUID, Set<UUID>) -> NSMenu?)? = nil,
                 onMarquee: ((Set<UUID>) -> Void)? = nil,
                 onPinchEnd: ((CGFloat) -> Void)? = nil,
                 onPinchOut: ((UUID?) -> Void)? = nil,
                 accentColor: NSColor = .controlAccentColor) {
        self.photos = photos
        self.indexOffset = indexOffset
        self.columns = columns
        self.cellSide = cellSide
        self.spacing = spacing
        self.cornerRadius = cornerRadius
        self.maxPixel = maxPixel
        self.windowTop = windowTop
        self.contentHeight = contentHeight
        self.selectedIDs = selectedIDs
        self.startAtBottom = startAtBottom
        self.initialScrollY = initialScrollY
        self.scrollTargetID = scrollTargetID
        self.scrollTargetMinimal = scrollTargetMinimal
        self.badgeRevision = badgeRevision
        self.onScroll = onScroll
        self.onClick = onClick
        self.onDoubleClick = onDoubleClick
        self.onBackgroundClick = onBackgroundClick
        self.onScrollTargetConsumed = onScrollTargetConsumed
        self.dragIDs = dragIDs
        self.onDrop = onDrop
        self.onContextMenu = onContextMenu
        self.onMarquee = onMarquee
        self.onPinchEnd = onPinchEnd
        self.onPinchOut = onPinchOut
        self.accentColor = accentColor
    }

    package func makeCoordinator() -> Coordinator { Coordinator() }

    package func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .allowed
        scroll.contentView.postsBoundsChangedNotifications = true

        let document = PhotoWallDocumentView()
        scroll.documentView = document

        document.onScroll = { [weak coordinator = context.coordinator] offset, viewport in
            coordinator?.handleScroll(offset: offset, viewport: viewport)
        }
        document.onClick = { [weak coordinator = context.coordinator] id, flags in
            coordinator?.onClick?(id, flags)
        }
        document.onDoubleClick = { [weak coordinator = context.coordinator] id in
            coordinator?.onDoubleClick?(id)
        }
        document.onBackgroundClick = { [weak coordinator = context.coordinator] in
            coordinator?.onBackgroundClick?()
        }
        document.dragIDs = { [weak coordinator = context.coordinator] id in
            coordinator?.dragIDs?(id) ?? [id]
        }
        document.onDrop = { [weak coordinator = context.coordinator] providers, target, after in
            coordinator?.onDrop?(providers, target, after) ?? false
        }
        document.onContextMenu = { [weak coordinator = context.coordinator] id, ids in
            coordinator?.onContextMenu?(id, ids)
        }
        document.onMarquee = { [weak coordinator = context.coordinator] ids in
            coordinator?.onMarquee?(ids)
        }
        document.onPinchEnd = onPinchEnd
        document.onPinchOut = onPinchOut
        document.accentColor = accentColor
        context.coordinator.onScroll = onScroll
        context.coordinator.onClick = onClick
        context.coordinator.onDoubleClick = onDoubleClick
        context.coordinator.onBackgroundClick = onBackgroundClick
        context.coordinator.onScrollTargetConsumed = onScrollTargetConsumed
        context.coordinator.dragIDs = dragIDs
        context.coordinator.onDrop = onDrop
        context.coordinator.onContextMenu = onContextMenu
        context.coordinator.onMarquee = onMarquee
        context.coordinator.document = document
        context.coordinator.scrollView = scroll
        context.coordinator.attachIfNeeded()
        apply(to: document)
        // 首次落位：把视野放到已加载窗口上。
        // - `startAtBottom`：新照片在底部，落到窗口底（最新一张）。
        // - `initialScrollY`：正序但窗口不在文档顶部（如按导入批次分段的会话），落到窗口上沿。
        let landingY: CGFloat? = {
            if startAtBottom {
                let rowCount = CGFloat(max(0, photos.count / max(columns, 1)))
                return windowTop + rowCount * (cellSide + spacing)
            }
            return initialScrollY
        }()
        if let landingY {
            DispatchQueue.main.async {
                let clip = scroll.contentView
                let maxOffset = max(0, document.frame.height - clip.bounds.height)
                clip.scroll(to: NSPoint(x: 0, y: min(max(0, landingY), maxOffset)))
                scroll.reflectScrolledClipView(clip)
            }
        }
        return scroll
    }

    package func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.onScroll = onScroll
        context.coordinator.onClick = onClick
        context.coordinator.onDoubleClick = onDoubleClick
        context.coordinator.onBackgroundClick = onBackgroundClick
        context.coordinator.onScrollTargetConsumed = onScrollTargetConsumed
        context.coordinator.dragIDs = dragIDs
        context.coordinator.onDrop = onDrop
        context.coordinator.onContextMenu = onContextMenu
        context.coordinator.onMarquee = onMarquee
        guard let document = scroll.documentView as? PhotoWallDocumentView else { return }
        document.onPinchEnd = onPinchEnd
        document.onPinchOut = onPinchOut
        document.accentColor = accentColor
        apply(to: document)
        // 键盘移动选择 / 关闭查看器：把视野带回目标照片。
        if let target = scrollTargetID {
            document.reveal(target, minimal: scrollTargetMinimal)
            // 不在 updateNSView 里直接改 SwiftUI 状态：挪到下一轮跑。
            DispatchQueue.main.async {
                context.coordinator.onScrollTargetConsumed?()
            }
        }
    }

    private func apply(to document: PhotoWallDocumentView) {
        document.apply(photos: photos,
                       indexOffset: indexOffset,
                       columns: columns,
                       cellSide: cellSide,
                       spacing: spacing,
                       cornerRadius: cornerRadius,
                       maxPixel: maxPixel,
                       windowTop: windowTop,
                       contentHeight: contentHeight,
                       selectedIDs: selectedIDs,
                       badgeRevision: badgeRevision,
                       initialScrollY: initialScrollY)
    }

    @MainActor
    package final class Coordinator: NSObject {
        weak var document: PhotoWallDocumentView?
        weak var scrollView: NSScrollView?
        var onScroll: ((CGFloat, CGFloat) -> Void)?
        var onClick: ((UUID, NSEvent.ModifierFlags) -> Void)?
        var onDoubleClick: ((UUID) -> Void)?
        var onBackgroundClick: (() -> Void)?
        var onScrollTargetConsumed: (() -> Void)?
        var dragIDs: ((UUID) -> Set<UUID>)?
        var onDrop: (([NSItemProvider], UUID, Bool) -> Bool)?
        var onContextMenu: ((UUID, Set<UUID>) -> NSMenu?)?
        var onMarquee: ((Set<UUID>) -> Void)?

        private var observer: NSObjectProtocol?

        func attachIfNeeded() {
            guard observer == nil, let clip = scrollView?.contentView else { return }
            clip.postsBoundsChangedNotifications = true
            observer = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: clip,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let document = self.document else { return }
                    // 可视区尺寸变化（首次撑开 / 改窗口大小）：先把文档宽度对齐再刷新。
                    // 只靠滚动回调的话，宽度不对时 `refresh()` 会一直空转、整屏空白。
                    document.syncWidthToClip()
                    self.onScroll?(document.visibleRect.minY, document.visibleRect.height)
                }
            }
        }

        func handleScroll(offset: CGFloat, viewport: CGFloat) {
            onScroll?(offset, viewport)
        }
    }
}

/// 画面墙的文档视图：固定槽位复用，滚动时只换内容、不增删图层。
@MainActor
package final class PhotoWallDocumentView: NSView {
    private final class Slot {
        let layer = CALayer()
        var id: UUID?
        var index = -1
        var task: Task<Void, Never>?
        /// 这一格当前内容解码到了多少像素：放大档位时据此决定是否补一张更清晰的。
        var loadedPixel: CGFloat = 0
        /// 最近一次请求的档位：避免同一目标反复取图。
        var requestedPixel: CGFloat = 0
        /// 底部角标：视频时长 / 收藏 / 堆叠张数。一个槽位一个文字层，滚出视野时一起隐藏。
        let badge = CATextLayer()
        /// 色标：左侧 3pt 竖条，不遮挡画面。
        let labelBar = CALayer()

        init(scale: CGFloat) {
            layer.contentsGravity = .resizeAspectFill
            layer.masksToBounds = true
            layer.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.16).cgColor
            badge.contentsScale = scale
            badge.alignmentMode = .right
            badge.truncationMode = .end
            badge.isWrapped = false
            badge.cornerRadius = 3
            badge.backgroundColor = NSColor.black.withAlphaComponent(0.42).cgColor
            badge.shadowColor = NSColor.black.cgColor
            badge.shadowOpacity = 0.5
            badge.shadowRadius = 1.5
            badge.shadowOffset = CGSize(width: 0, height: -0.5)
            badge.isHidden = true
            layer.addSublayer(badge)
            labelBar.isHidden = true
            layer.addSublayer(labelBar)
        }
    }

    private var photos: [PhotoItem] = []
    private var indexOffset = 0
    private var columns = 1
    private var cellSide: CGFloat = 0
    private var spacing: CGFloat = 0
    private var cornerRadius: CGFloat = 0
    private var maxPixel: CGFloat = 256
    private var windowTop: CGFloat = 0
    private var initialScrollY: CGFloat?
    private var selectedIDs: Set<UUID> = []

    /// 上一次的内容身份（张数 / 首尾 / 列数 / 窗口上沿）。
    /// 换范围、换筛选、换页时内容会整体换掉，滚动偏移却还停在上一页的位置，
    /// 结果就是视野落在照片区之外、整屏空白。身份一变就检查一次落位。
    private var contentIdentity = ""

    /// 固定槽位：数量一旦够用就不再变化，滚动时只重绑内容。
    /// 之前按下标增删图层，每次滚动都在 `addSublayer`/`removeFromSuperlayer`，
    /// 拖滚动条时每秒几百次，表现就是「拖着重、图迟迟不出来」。
    private var slots: [Slot] = []
    private var ready: [UUID: NSImage] = [:]
    /// `ready` 里每张图实际解码到的像素：放大时同一张照片需要补更清晰的档位。
    private var readyPixel: [UUID: CGFloat] = [:]
    private var ticker: Timer?
    /// 当前可见区在窗口内的照片下标范围（由 `refresh()` 写入，供空闲预热使用）。
    private var visibleLower = 0
    private var visibleUpper = 0
    /// 按帧 ticker 的运动检测：可见区没变就完全不重排，只在停手后做一次空闲预热。
    private var lastTickedVisible: CGRect = .null
    private var lastMovementStamp: TimeInterval = 0
    /// 最近一次滚动方向：+1 = 往下看更后面的照片，-1 = 往回看。
    private var lastDirection = 1
    private var preheatTask: Task<Void, Never>?
    private var preheatAnchor = Int.min
    /// `refresh()` 空转的诊断时间戳（限流用）。
    private var lastSkipStamp: TimeInterval = 0

    /// 悬停高光：一套共享图层跟着鼠标走，不为每格加装饰视图。
    ///
    /// 复刻 SwiftUI 格子（`PhotoCell`）的悬停观感：图片轻微放大浮起 + 投影、
    /// 斜向柔光提亮、一圈跟着指针走的径向高光、会「追光」的强调色描边。
    private let hoverLayer = CALayer()
    private let hoverCard = CALayer()
    private let hoverShade = CAGradientLayer()
    private let hoverGlow = CAGradientLayer()
    private let hoverRim = CALayer()
    private let hoverTop = CAGradientLayer()
    private var hoverArea: NSTrackingArea?
    private var mousePoint: NSPoint?

    /// 鼠标按下 / 拖拽的状态：区分「单击」「拖出」「框选」。
    private enum DragState {
        case idle
        case down(index: Int?, origin: NSPoint)
        case draggingOut
        case marqueeing(start: NSPoint)
    }
    private var dragState: DragState = .idle
    private let marqueeLayer = CALayer()

    /// 元数据版本（收藏 / 评分 / 旗标 / 色标变化）：变了就重画可见格子的角标。
    var badgeRevision = 0

    var onScroll: ((CGFloat, CGFloat) -> Void)?
    var onClick: ((UUID, NSEvent.ModifierFlags) -> Void)?
    var onDoubleClick: ((UUID) -> Void)?
    var onBackgroundClick: (() -> Void)?
    /// 拖拽要带上的照片：返回整选区或单张。
    var dragIDs: ((UUID) -> Set<UUID>)?
    /// 拖到某张照片上：返回是否已处理（相簿内排序）。
    var onDrop: (([NSItemProvider], UUID, Bool) -> Bool)?
    /// 右键菜单（AppKit 版，菜单内容留在 App 侧）。
    var onContextMenu: ((UUID, Set<UUID>) -> NSMenu?)?
    /// 框选结果。
    var onMarquee: ((Set<UUID>) -> Void)?
    /// 捏合结束：交出吸附后的目标格子边长（App 侧写回 `thumbSize`）。
    var onPinchEnd: ((CGFloat) -> Void)?
    /// 已经缩到最小还要继续缩：切到月视图，参数是指针下的那张照片。
    var onPinchOut: ((UUID?) -> Void)?
    /// 已抓到的手势 / 预览期间使用的强调色（与 App 设置里的强调色一致）。
    var accentColor: NSColor = .controlAccentColor
    /// 捏合预览允许的格子边长范围。
    var pinchCellRange: ClosedRange<CGFloat> = 28...420

    /// 捏合预览：手指还在按的时候只做图层缩放，不重排、不重新解码。
    private var pinchBaseCell: CGFloat = 0
    private var pinchScale: CGFloat = 1
    private var pinchAnchorID: UUID?
    var isPinching: Bool { pinchBaseCell > 0 }

    package override var isFlipped: Bool { true }
    package override var isOpaque: Bool { false }

    package init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        // 宽度交给可视区：文档视图的宽度由我们自己按 `contentHeight` 摆高度，
        // 宽度必须跟着 NSClipView 走，否则滚动视图撑开时文档还停在 1pt 宽，
        // `refresh()` 会一直因为 bounds 太小而不画任何格子（整屏空白）。
        autoresizingMask = [.width]
        layer?.isGeometryFlipped = true
        layer?.masksToBounds = true
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        hoverLayer.zPosition = 50
        hoverLayer.isHidden = true
        hoverLayer.masksToBounds = false
        hoverLayer.shadowColor = NSColor.black.cgColor
        hoverLayer.shadowOpacity = 0.32
        hoverLayer.shadowRadius = 9
        hoverLayer.shadowOffset = .zero
        hoverCard.masksToBounds = true
        hoverCard.contentsGravity = .resizeAspectFill
        hoverCard.contentsScale = scale
        hoverLayer.addSublayer(hoverCard)
        // 斜向柔光：与格子里的 SwiftUI 版本同一套配色（左上提亮、右下压暗）。
        hoverShade.type = .axial
        hoverShade.colors = [NSColor.white.withAlphaComponent(0.20).cgColor,
                             NSColor.white.withAlphaComponent(0.0).cgColor,
                             NSColor.black.withAlphaComponent(0.10).cgColor]
        hoverShade.locations = [0, 0.55, 1]
        hoverShade.startPoint = CGPoint(x: 0, y: 0)
        hoverShade.endPoint = CGPoint(x: 1, y: 1)
        hoverShade.compositingFilter = "softLight"
        hoverCard.addSublayer(hoverShade)
        // 跟着指针走的径向高光。
        hoverGlow.type = .radial
        hoverGlow.colors = [NSColor.white.withAlphaComponent(0.34).cgColor,
                            NSColor.white.withAlphaComponent(0.0).cgColor]
        hoverGlow.locations = [0, 1]
        hoverGlow.startPoint = CGPoint(x: 0.5, y: 0.5)
        hoverGlow.endPoint = CGPoint(x: 1.3, y: 1.3)
        hoverGlow.compositingFilter = "softLight"
        hoverCard.addSublayer(hoverGlow)
        // 顶部 1px 受光边。
        hoverTop.colors = [NSColor.white.withAlphaComponent(0.45).cgColor,
                           NSColor.white.withAlphaComponent(0.0).cgColor]
        hoverTop.startPoint = CGPoint(x: 0.5, y: 0)
        hoverTop.endPoint = CGPoint(x: 0.5, y: 1)
        hoverCard.addSublayer(hoverTop)
        // 强调色描边（悬停时替代常驻发丝边）。
        hoverRim.borderWidth = 1.6
        hoverRim.borderColor = NSColor.controlAccentColor.cgColor
        hoverRim.shadowColor = NSColor.controlAccentColor.cgColor
        hoverRim.shadowOpacity = 0.35
        hoverRim.shadowRadius = 5
        hoverRim.shadowOffset = .zero
        hoverLayer.addSublayer(hoverRim)
        layer?.addSublayer(hoverLayer)
        marqueeLayer.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        marqueeLayer.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.9).cgColor
        marqueeLayer.borderWidth = 1
        marqueeLayer.zPosition = 60
        marqueeLayer.isHidden = true
        layer?.addSublayer(marqueeLayer)
        registerForDraggedTypes([.string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: 输入

    func apply(photos: [PhotoItem], indexOffset: Int, columns: Int, cellSide: CGFloat,
               spacing: CGFloat, cornerRadius: CGFloat, maxPixel: CGFloat,
               windowTop: CGFloat, contentHeight: CGFloat, selectedIDs: Set<UUID>,
               badgeRevision: Int = 0,
               initialScrollY: CGFloat? = nil) {
        // 强调色跟随 App 设置：选中描边与悬停描边必须同色，否则会像"两个不同的框"。
        hoverRim.borderColor = accentColor.cgColor
        hoverRim.shadowColor = accentColor.cgColor
        marqueeLayer.backgroundColor = accentColor.withAlphaComponent(0.14).cgColor
        marqueeLayer.borderColor = accentColor.withAlphaComponent(0.9).cgColor
        // 格子尺寸变化（捏合换档提交）同样要保锚点：指针下的照片不能跑。
        let layoutChanged = self.windowTop != windowTop
            || abs(self.cellSide - cellSide) > 0.5
            || abs(frame.height - contentHeight) > 0.5
        // 内容整体换掉（换范围 / 换筛选 / 换页）：滚动偏移不能沿用，检查一次落位。
        let nextIdentity = [
            String(photos.count),
            photos.first?.id.uuidString ?? "-",
            photos.last?.id.uuidString ?? "-",
            String(max(1, columns)),
            String(Int(windowTop.rounded()))
        ].joined(separator: "|")
        let contentChanged = self.contentIdentity != nextIdentity
        self.contentIdentity = nextIdentity
        // 窗口上沿 / 总高变化（追加了一页、或换页重定位）：内容会整体平移，
        // 按「同一张照片停在屏幕同一高度」补偿，否则会跳。
        let anchor = layoutChanged ? currentAnchor() : nil
        let selectionChanged = self.selectedIDs != selectedIDs
        let badgesChanged = self.badgeRevision != badgeRevision
        self.photos = photos
        self.indexOffset = indexOffset
        self.columns = max(1, columns)
        self.cellSide = cellSide
        self.spacing = spacing
        self.cornerRadius = cornerRadius
        self.maxPixel = maxPixel
        self.windowTop = windowTop
        self.selectedIDs = selectedIDs
        self.badgeRevision = badgeRevision
        if !ready.isEmpty, ready.count > 400, ready.count > photos.count {
            let alive = Set(photos.lazy.map(\.id))
            ready = ready.filter { alive.contains($0.key) }
            readyPixel = readyPixel.filter { alive.contains($0.key) }
        }
        if selectionChanged {
            applySelection()
            // 选区变化时收起悬停高光：否则刚选中的那一格会同时叠着
            // "悬停描边"和"选中描边"，看起来像两圈不一样粗的蓝框。
            hideHover()
        }
        if badgesChanged {
            for slot in slots {
                guard slot.index >= 0, slot.index < photos.count else { continue }
                applyBadge(to: slot, photo: photos[slot.index])
            }
        }
        resize(toHeight: contentHeight)
        refresh()
        if let anchor { restore(anchor) }
        // 窗口元数据晚于首帧到达时（如按导入批次分段的会话），首帧会落在窗口外的占位区：
        // 画面此时整屏空白，且用户没有在滚动 —— 直接把视野放到窗口上沿自救。
        ensureVisibleIfBlank(force: contentChanged)
        diag("apply photos=\(photos.count) top=\(windowTop) h=\(contentHeight) cols=\(columns) cell=\(cellSide)")
    }

    /// 整屏落在照片区之外时把视野拉回照片区。
    ///
    /// 触发场景：换范围 / 换筛选 / 换页后内容整体换掉，但滚动偏移还停在上一页的高度；
    /// 或者窗口元数据晚于首帧到达。静止时（用户没有在滚动）才动，避免和拖拽抢方向；
    /// 内容整体变化时立刻检查一次，否则会先闪一屏空白。
    private func ensureVisibleIfBlank(force: Bool = false) {
        guard !photos.isEmpty, cellSide > 1, columns > 0 else { return }
        if !force, CFAbsoluteTimeGetCurrent() - lastMovementStamp <= 0.4 { return }
        let stride = cellSide + spacing
        let rows = (photos.count + columns - 1) / columns
        let content = CGRect(x: 0, y: windowTop,
                             width: max(bounds.width, 1),
                             height: CGFloat(rows) * stride)
        let visible = visibleRect
        guard !visible.isEmpty, !visible.intersects(content) else { return }
        scrollTo(y: initialScrollY ?? windowTop)
    }

    private func scrollTo(y: CGFloat) {
        guard let scroll = enclosingScrollView else { return }
        let clip = scroll.contentView
        let maxOffset = max(0, frame.height - clip.bounds.height)
        let target = min(max(0, y), maxOffset)
        guard abs(clip.bounds.minY - target) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: 0, y: target))
        scroll.reflectScrolledClipView(clip)
        refresh()
    }

    private func resize(toHeight height: CGFloat) {
        // 宽度优先取可视区：新建文档视图时 `superview` 可能还是 0 宽，
        // 直接用它会把文档永久固定在 1pt 宽，之后没有任何回调再来纠正。
        let clipWidth = enclosingScrollView?.contentView.bounds.width ?? 0
        let scrollWidth = enclosingScrollView?.bounds.width ?? 0
        let width = max(1, max(max(clipWidth, scrollWidth), superview?.bounds.width ?? bounds.width))
        let target = CGRect(x: 0, y: 0, width: width, height: max(height, 1))
        guard abs(frame.height - target.height) > 0.5 || abs(frame.width - target.width) > 0.5 else { return }
        frame = target
    }

    /// 文档宽度跟住可视区宽度。
    ///
    /// 新建的文档视图常常先拿到 0 宽的尺寸（SwiftUI 还没把滚动视图撑开），
    /// 此时 `refresh()` 会因为 bounds 太小直接返回，之后也不会有人再补一次，
    /// 结果就是「只有滚动条、一格都不画」——从汇总切回「全部」时最常撞上。
    package func syncWidthToClip() {
        guard let clip = enclosingScrollView?.contentView else { return }
        let width = clip.bounds.width
        guard width > 1, abs(frame.width - width) > 0.5 else { return }
        frame = CGRect(x: frame.minX, y: frame.minY, width: width, height: frame.height)
        diag("width sync \(bounds.width) -> \(width) h=\(frame.height)")
        refresh()
    }

    package override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        refresh()
    }

    package override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopTicker()
            PhotoWallRegistry.unregister(self)
        } else {
            PhotoWallRegistry.register(self)
            startTicker()
            syncWidthToClip()
            refresh()
        }
    }

    /// 滚动期间自己按帧校正可见范围。NSScrollView 的 `visibleRect` 就是屏幕真实可见区。
    ///
    /// 可见区没变时不重排（静止状态零开销），停手 0.25 秒后做一次空闲预热——
    /// 对应官方 `PXGTextureManagerPreheatingStrategy.preheatThumbnailsWhenIdle`：
    /// 趁用户停手把下一屏的小图先解进缓存，下一次快速滑动时就不会先看到空白。
    private func startTicker() {
        guard ticker == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func tick() {
        guard let window, window.occlusionState.contains(.visible) else { return }
        // 宽度对齐放在按帧校正里：新建的文档视图尺寸可能晚一拍才到位，
        // 不做这件事就会一直停在「有滚动条、没有格子」。稳定后只是一次比较。
        syncWidthToClip()
        let visible = visibleRect
        guard !visible.isEmpty else { return }
        if visible == lastTickedVisible {
            if CFAbsoluteTimeGetCurrent() - lastMovementStamp > 0.25 {
                preheatNeighborhood()
                // 滚动停下后把悬停高光恢复到指针下面（滚动期间它是隐藏的）。
                if hoverLayer.isHidden, mousePoint != nil { updateHover() }
            }
            return
        }
        if !lastTickedVisible.isEmpty {
            lastDirection = visible.minY >= lastTickedVisible.minY ? 1 : -1
        }
        lastTickedVisible = visible
        lastMovementStamp = CFAbsoluteTimeGetCurrent()
        hideHover()
        cancelPreheat()
        refresh()
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
        cancelPreheat()
    }

    private func cancelPreheat() {
        preheatTask?.cancel()
        preheatTask = nil
        preheatAnchor = Int.min
    }

    /// 停手后预取视野外的一小段（运动方向 2 屏、另一侧 0）。
    /// 只解一档小图写进缓存：走预取闸门，不会抢可见格子的解码槽位。
    private func preheatNeighborhood() {
        guard let preheat = ThumbnailPreheatRegistry.preheat, !isPinching,
              cellSide > 1, columns > 0, !photos.isEmpty else { return }
        let onScreen = max(columns, visibleUpper - visibleLower)
        let band = min(160, max(columns * 4, onScreen * 2))
        let lower: Int
        if lastDirection >= 0 {
            lower = visibleUpper
        } else {
            lower = max(0, visibleLower - band)
        }
        let upper = min(photos.count, lower + band)
        guard upper > lower else { return }
        let anchor = lastDirection >= 0 ? lower : upper
        guard anchor != preheatAnchor else { return }
        preheatAnchor = anchor
        preheatTask?.cancel()
        let slice = Array(photos[lower..<upper])
        // 档位不超过快速层：可见格子会先命中这层小图立即上屏，再换成目标档位。
        preheatTask = preheat(slice, min(maxPixel, 192))
        trimReadyIfNeeded(onScreen: onScreen)
    }

    /// 已出图缓存只保留视野附近的一段：整库几千张时这个字典会一直持有全尺寸位图。
    private func trimReadyIfNeeded(onScreen: Int) {
        guard ready.count > 1_200 else { return }
        let span = max(400, onScreen * 6)
        let lower = max(0, visibleLower - span)
        let upper = min(photos.count, visibleUpper + span)
        var keep: Set<UUID> = []
        keep.reserveCapacity(upper - lower)
        for index in lower..<max(lower, upper) { keep.insert(photos[index].id) }
        ready = ready.filter { keep.contains($0.key) }
    }

    // MARK: 槽位与图层

    private func ensureSlots(_ count: Int) {
        guard count > slots.count else { return }
        let scale = window?.backingScaleFactor ?? 2
        for _ in slots.count..<count {
            let slot = Slot(scale: scale)
            slot.layer.cornerRadius = cornerRadius
            slot.layer.contentsScale = scale
            layer?.addSublayer(slot.layer)
            slots.append(slot)
        }
        // 悬停 / 框选层永远在最上面：新加的槽位不能盖住它们。
        if let layer {
            layer.addSublayer(hoverLayer)
            layer.addSublayer(marqueeLayer)
        }
    }

    private func refresh() {
        guard cellSide > 1, !photos.isEmpty, bounds.width > 1, columns > 0 else {
            // 空转是「整屏空白」的直接原因，限流记一行，便于定位是哪一项没到位。
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastSkipStamp > 1 {
                lastSkipStamp = now
                diag("refresh skip cell=\(cellSide) photos=\(photos.count)"
                    + " w=\(bounds.width) frame=\(frame) cols=\(columns)")
            }
            return
        }
        let stride = cellSide + spacing
        let visible = visibleRect
        guard !visible.isEmpty else { return }
        let localTop = max(0, visible.minY - windowTop)
        let localBottom = max(0, visible.maxY - windowTop)
        let firstRow = max(0, Int((localTop / stride).rounded(.down)) - 1)
        let lastRow = Int((localBottom / stride).rounded(.down)) + 1
        let lower = min(photos.count, firstRow * columns)
        let upper = min(photos.count, (lastRow + 1) * columns)
        visibleLower = lower
        visibleUpper = upper
        guard upper > lower, upper - lower <= 3_000 else { return }
        let needed = upper - lower
        // 槽位容量在可见张数的基础上留余量，并且只增不减：
        // 槽位按「全局下标 % 容量」绑定，滚动一行时同一张照片仍然落在同一个槽位上，
        // 只有真正进出视野的那些格子才需要重绑。若按「范围内第几个」分配，
        // 每滚一行整墙都会换一遍内容，表现就是重叠 / 整墙闪。
        let capacity = max(needed + columns, slots.count)
        ensureSlots(capacity)

        // 关掉隐式动画：给 `contents` / `frame` 赋值默认会走 0.25s 的淡入与位移，
        // 滚动时一连串格子依次淡入，看起来就是"瀑布式上卷 / 下卷"。
        // 官方那边淡入是有上下限的受控 crossfade，网格滚动时基本是无感的直接替换。
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        for index in lower..<upper {
            guard index >= 0, index < photos.count else { continue }
            let slot = slots[index % capacity]
            let photo = photos[index]
            let row = index / columns
            let column = index % columns
            let frame = CGRect(x: CGFloat(column) * stride,
                               y: windowTop + CGFloat(row) * stride,
                               width: cellSide,
                               height: cellSide)
            slot.index = index
            let frameChanged = slot.layer.frame != frame
            if frameChanged { slot.layer.frame = frame }
            if slot.layer.isHidden { slot.layer.isHidden = false }
            if slot.id == photo.id {
                // 缩放 / 换列后格子尺寸变了，角标要跟着重新摆一次。
                if frameChanged { applyBadge(to: slot, photo: photo) }
                // 放大换档后，原来的图还是上一档的像素：补一张更清晰的，否则最大档会糊。
                if maxPixel > slot.loadedPixel * 1.15, maxPixel > slot.requestedPixel * 1.05 {
                    requestImage(for: index, slot: slot)
                }
                continue
            }
            slot.task?.cancel()
            slot.task = nil
            slot.id = photo.id
            slot.requestedPixel = 0
            applyBadge(to: slot, photo: photo)
            if let image = ready[photo.id] {
                slot.layer.contents = image
                slot.loadedPixel = readyPixel[photo.id] ?? 0
            } else {
                slot.layer.contents = nil
                slot.loadedPixel = 0
                requestImage(for: index, slot: slot)
            }
        }

        // 不在范围内的槽位只隐藏、不清内容：滚回来时直接命中，不用重取。
        for slot in slots {
            let visible = slot.index >= lower && slot.index < upper
            if slot.layer.isHidden == visible { slot.layer.isHidden = !visible }
        }
        applySelection()
    }

    private func setContents(_ image: NSImage?, on slot: Slot) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        slot.layer.contents = image
        CATransaction.commit()
    }

    private func requestImage(for index: Int, slot: Slot) {
        guard let loader = ThumbnailLoaderRegistry.load, index < photos.count else { return }
        let photo = photos[index]
        let itemIndex = indexOffset + index
        let targetPixel = maxPixel
        slot.requestedPixel = targetPixel
        slot.task?.cancel()
        slot.task = Task { [weak self, weak slot] in
            // 第一段：64px 微缩略图。读的是几十 KB 的小文件，通常直接命中缓存，
            // 先让每一格都有内容——滚动时就不会出现"先空着、再突然出现"。
            if targetPixel > 72,
               let tiny = await loader(photo, .grid(maxPixel: 64), itemIndex, { _ in }) {
                if let self, let slot, slot.id == photo.id {
                    self.ready[photo.id] = tiny
                    self.readyPixel[photo.id] = 64
                    slot.loadedPixel = 64
                    self.setContents(tiny, on: slot)
                }
            }
            guard !Task.isCancelled else { return }
            // 第二段：目标档位，替换掉微缩略图。
            let image = await loader(photo, .grid(maxPixel: targetPixel), itemIndex) { quick in
                Task { @MainActor in
                    guard let self, let slot, slot.id == photo.id else { return }
                    self.ready[photo.id] = quick
                    self.readyPixel[photo.id] = max(96, targetPixel * 0.6)
                    slot.loadedPixel = max(96, targetPixel * 0.6)
                    self.setContents(quick, on: slot)
                }
            }
            guard let self, let slot, !Task.isCancelled, slot.id == photo.id, let image else { return }
            self.ready[photo.id] = image
            self.readyPixel[photo.id] = targetPixel
            slot.loadedPixel = targetPixel
            self.setContents(image, on: slot)
        }
    }

    private func applySelection() {
        guard !selectedIDs.isEmpty else {
            for slot in slots where slot.layer.borderWidth != 0 {
                slot.layer.borderWidth = 0
            }
            return
        }
        let accent = accentColor.cgColor
        for slot in slots {
            guard slot.index >= 0, slot.index < photos.count else { continue }
            let selected = selectedIDs.contains(photos[slot.index].id)
            let width: CGFloat = selected ? 2.5 : 0
            if slot.layer.borderWidth != width {
                slot.layer.borderWidth = width
                slot.layer.borderColor = accent
            }
        }
    }

    // MARK: 锚点

    private struct Anchor {
        let id: UUID
        let screenOffset: CGFloat
    }

    private func currentAnchor() -> Anchor? {
        guard cellSide > 1, !photos.isEmpty, columns > 0 else { return nil }
        let stride = cellSide + spacing
        let top = visibleRect.minY
        let local = top - windowTop
        guard local >= 0 else { return nil }
        let row = max(0, Int(local / stride))
        let index = min(photos.count - 1, row * columns)
        let cellY = windowTop + CGFloat(index / columns) * stride
        return Anchor(id: photos[index].id, screenOffset: cellY - top)
    }

    private func restore(_ anchor: Anchor) {
        guard cellSide > 1, columns > 0, let scroll = enclosingScrollView,
              let index = photos.firstIndex(where: { $0.id == anchor.id }) else { return }
        let stride = cellSide + spacing
        let cellY = windowTop + CGFloat(index / columns) * stride
        let clip = scroll.contentView
        let maxOffset = max(0, frame.height - clip.bounds.height)
        let target = min(max(0, cellY - anchor.screenOffset), maxOffset)
        guard abs(clip.bounds.origin.y - target) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: 0, y: target))
        scroll.reflectScrolledClipView(clip)
    }

    // MARK: 命中与点击

    /// 把某张照片滚进视野：`minimal` 时已可见就不动（关闭查看器回到原处）。
    func reveal(_ id: UUID, minimal: Bool) {
        guard cellSide > 1, columns > 0, let scroll = enclosingScrollView,
              let visual = photos.firstIndex(where: { $0.id == id }) else { return }
        let stride = cellSide + spacing
        let cellY = windowTop + CGFloat(visual / columns) * stride
        let clip = scroll.contentView
        let height = clip.bounds.height
        var target = clip.bounds.minY
        let alreadyVisible = cellY >= target && cellY + cellSide <= target + height
        if !(minimal && alreadyVisible) {
            target = cellY - max(0, (height - cellSide) / 2)
        }
        let maxOffset = max(0, frame.height - height)
        target = min(max(0, target), maxOffset)
        guard abs(clip.bounds.minY - target) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: 0, y: target))
        scroll.reflectScrolledClipView(clip)
        refresh()
    }

    private func index(at point: NSPoint) -> Int? {
        guard cellSide > 1, !photos.isEmpty, columns > 0 else { return nil }
        let stride = cellSide + spacing
        let localY = point.y - windowTop
        guard localY >= 0 else { return nil }
        let row = Int((localY / stride).rounded(.down))
        let column = Int((point.x / stride).rounded(.down))
        guard column >= 0, column < columns else { return nil }
        let index = row * columns + column
        guard index >= 0, index < photos.count else { return nil }
        let inX = point.x - CGFloat(column) * stride
        let inY = localY - CGFloat(row) * stride
        guard inX <= cellSide, inY <= cellSide else { return nil }
        return index
    }

    package override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let hit = index(at: point)
        if event.clickCount >= 2, let hit {
            dragState = .idle
            // 记录格子位置与缩略图：查看器出现时 App 侧据此做 match-move（网格 → 查看器）。
            publishMatchMove(from: hit)
            onDoubleClick?(photos[hit].id)
            return
        }
        dragState = .down(index: hit, origin: point)
    }

    /// 把「点击的这一格」的窗口坐标、缩略图与宽高比交给 App 侧。
    private func publishMatchMove(from index: Int) {
        guard index >= 0, index < photos.count, window != nil else { return }
        let photo = photos[index]
        let rect = convert(cellFrame(at: index), to: nil)
        guard rect.width > 1, rect.height > 1 else { return }
        WallMatchMove.shared.pending = WallMatchMove.Pending(
            photoID: photo.id,
            fromWindowRect: rect,
            image: hoverImage(for: index),
            aspectRatio: photo.aspectRatio,
            cornerRadius: cornerRadius
        )
    }

    /// 键盘回车等非鼠标入口：和双击走同一条转场。
    /// 只有格子确实在视野里才记录——从屏外飞进来反而更怪。
    func prepareMatchMove(photoID: UUID) {
        guard let index = photos.firstIndex(where: { $0.id == photoID }),
              visibleRect.contains(cellFrame(at: index)) else { return }
        publishMatchMove(from: index)
    }

    /// 关闭查看器回到网格：这一格的窗口矩形；不在视野里时先滚过去。
    func cellWindowRect(for photoID: UUID, revealIfNeeded: Bool) -> CGRect? {
        guard cellSide > 1, columns > 0, window != nil,
              let index = photos.firstIndex(where: { $0.id == photoID }) else { return nil }
        if revealIfNeeded, !visibleRect.contains(cellFrame(at: index)) {
            reveal(photoID, minimal: false)
        }
        let rect = convert(cellFrame(at: index), to: nil)
        return rect.width > 1 && rect.height > 1 ? rect : nil
    }

    /// 网格区（可视范围）的窗口矩形：窗口内查看器的舞台大致就是这块。
    var areaWindowRect: CGRect? {
        guard window != nil else { return nil }
        return convert(visibleRect, to: nil)
    }

    /// 当前列数，供 App 侧的键盘上下移动按整行跨。
    var columnCount: Int { max(1, columns) }

    /// 指针下那一格的照片：空格 / 回车在没有选中项时直接打开它，不必先点一次。
    var pointerPhotoID: UUID? {
        guard let point = mousePoint, cellSide > 1,
              let index = index(at: point), index >= 0, index < photos.count else { return nil }
        return photos[index].id
    }

    package override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        switch dragState {
        case .idle, .draggingOut:
            return
        case .marqueeing(let start):
            updateMarquee(from: start, to: point)
        case .down(let hit, let origin):
            guard max(abs(point.x - origin.x), abs(point.y - origin.y)) > 4 else { return }
            // 从照片上拖：拖出到别的 App / 相簿；从空白处或按住 ⌘/⇧ 拖：框选。
            if let hit, !event.modifierFlags.contains(.shift), !event.modifierFlags.contains(.command) {
                startDragSession(from: hit, event: event)
            } else {
                dragState = .marqueeing(start: origin)
                updateMarquee(from: origin, to: point)
            }
        }
    }

    // MARK: 捏合缩放

    /// 捏合：按住期间只缩放图层，松手才提交一档。
    ///
    /// 以前捏合由外层 SwiftUI `MagnifyGesture` 每帧改 `thumbSize`，等于每帧重排整墙并取图，
    /// 捏一下卡一下。这里把预览彻底放在渲染层：一次 `CATransform3D` 就行，
    /// 松手后反算目标格子边长交给 App 写一次 `thumbSize`。
    package override func magnify(with event: NSEvent) {
        guard cellSide > 1 else { return }
        let point = convert(event.locationInWindow, from: nil)
        let phase = event.phase
        if !isPinching || phase.contains(.began) {
            pinchBaseCell = cellSide
            pinchScale = 1
            pinchAnchorID = index(at: point).flatMap { $0 >= 0 && $0 < photos.count ? photos[$0].id : nil }
            // 捏合期间不画悬停、不框选。
            mousePoint = nil
            hideHover()
            dragState = .idle
            marqueeLayer.isHidden = true
        }
        guard isPinching else { return }
        let lower = pinchCellRange.lowerBound / pinchBaseCell
        let upper = pinchCellRange.upperBound / pinchBaseCell
        pinchScale = min(upper, max(lower, pinchScale * (1 + event.magnification)))
        applyPinchTransform(scale: pinchScale, at: point)
        if phase.contains(.ended) || phase.contains(.cancelled) {
            finishPinch()
        }
    }

    private func applyPinchTransform(scale: CGFloat, at point: CGPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // 以指针为不动点缩放：松开前后指针下的照片不跑。
        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, point.x, point.y, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        transform = CATransform3DTranslate(transform, -point.x, -point.y, 0)
        layer?.transform = transform
        CATransaction.commit()
    }

    private func finishPinch() {
        let wanted = pinchBaseCell * pinchScale
        let anchor = pinchAnchorID
        let wantsZoomOut = pinchScale <= (pinchCellRange.lowerBound / pinchBaseCell) + 0.001
            && pinchScale < 0.999
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.transform = CATransform3DIdentity
        CATransaction.commit()
        pinchBaseCell = 0
        pinchScale = 1
        pinchAnchorID = nil
        if wantsZoomOut {
            // 已经到最小档还继续缩：交给 App 切到月视图（锚点是捏合开始时指针下的照片）。
            onPinchOut?(anchor)
            return
        }
        onPinchEnd?(min(pinchCellRange.upperBound, max(pinchCellRange.lowerBound, wanted)))
    }

    package override func mouseUp(with event: NSEvent) {
        switch dragState {
        case .down(let hit, _):
            if let hit {
                onClick?(photos[hit].id, event.modifierFlags)
            } else {
                onBackgroundClick?()
            }
        case .marqueeing:
            endMarquee()
        case .idle, .draggingOut:
            break
        }
        dragState = .idle
    }

    // MARK: 右键菜单

    package override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let index = index(at: point) else { return nil }
        let id = photos[index].id
        let ids = selectedIDs.contains(id) && !selectedIDs.isEmpty ? selectedIDs : [id]
        return onContextMenu?(id, ids)
    }

    // MARK: 拖出与放置

    private func startDragSession(from index: Int, event: NSEvent) {
        dragState = .draggingOut
        hideHover()
        let photo = photos[index]
        let ids = dragIDs?(photo.id) ?? [photo.id]
        // 站内拖拽用纯文本承载照片 ID（与 `PhotoDrag.provider` 同一套格式），
        // AppKit 的拖拽项需要 `NSPasteboardWriting`，直接给字符串即可。
        let payload = PhotoDrag.prefix + ids.map(\.uuidString).joined(separator: ",")
        let item = NSDraggingItem(pasteboardWriter: payload as NSString)
        item.setDraggingFrame(cellFrame(at: index), contents: ready[photo.id])
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    package override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    package override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
    package override func draggingExited(_ sender: NSDraggingInfo?) { hideHover() }

    package override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let point = convert(sender.draggingLocation, from: nil)
        guard let index = index(at: point) else { hideHover(); return .copy }
        showHover(at: index)
        return .copy
    }

    package override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let point = convert(sender.draggingLocation, from: nil)
        defer { hideHover() }
        guard let index = index(at: point) else { return false }
        let stride = cellSide + spacing
        let localX = point.x - CGFloat(index % columns) * stride
        // 转成 `NSItemProvider` 交给宿主：相簿内排序仍然走 `PhotoDrag.loadIDs`。
        guard let text = sender.draggingPasteboard.string(forType: .string),
              text.hasPrefix(PhotoDrag.prefix) else { return false }
        let provider = NSItemProvider(object: text as NSString)
        return onDrop?([provider], photos[index].id, localX > cellSide / 2) ?? false
    }

    // MARK: 框选

    private func updateMarquee(from start: NSPoint, to point: NSPoint) {
        let rect = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                          width: abs(point.x - start.x), height: abs(point.y - start.y))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marqueeLayer.frame = rect
        marqueeLayer.isHidden = rect.width < 2 || rect.height < 2
        CATransaction.commit()
        hideHover()
        onMarquee?(indices(in: rect))
    }

    private func endMarquee() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        marqueeLayer.isHidden = true
        marqueeLayer.frame = .zero
        CATransaction.commit()
    }

    /// 框选矩形覆盖到的照片。
    private func indices(in rect: CGRect) -> Set<UUID> {
        guard cellSide > 1, columns > 0, !photos.isEmpty else { return [] }
        let stride = cellSide + spacing
        let localTop = rect.minY - windowTop
        let localBottom = rect.maxY - windowTop
        let firstRow = max(0, Int((localTop / stride).rounded(.down)))
        let lastRow = Int((localBottom / stride).rounded(.down))
        let firstColumn = max(0, Int((rect.minX / stride).rounded(.down)))
        let lastColumn = min(columns - 1, Int((rect.maxX / stride).rounded(.down)))
        guard lastRow >= firstRow, lastColumn >= firstColumn else { return [] }
        var result: Set<UUID> = []
        for row in firstRow...lastRow {
            for column in firstColumn...lastColumn {
                let index = row * columns + column
                guard index >= 0, index < photos.count else { continue }
                if cellFrame(at: index).intersects(rect) {
                    result.insert(photos[index].id)
                }
            }
        }
        return result
    }

    // MARK: 悬停高光

    package override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseMoved, .mouseEnteredAndExited,
                                            .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    package override func mouseMoved(with event: NSEvent) {
        mousePoint = convert(event.locationInWindow, from: nil)
        updateHover()
    }

    package override func mouseEntered(with event: NSEvent) {
        mousePoint = convert(event.locationInWindow, from: nil)
        updateHover()
    }

    package override func mouseExited(with event: NSEvent) {
        mousePoint = nil
        hideHover()
    }

    /// 悬停高光放在共享图层上：只移动一个 rect，不为每格挂装饰视图，滚动开销接近零。
    private func updateHover() {
        // 有选中项时不画悬停：选中框和悬停框同时出现会变成"两个框"，看着像选区漏了。
        guard let point = mousePoint, cellSide > 1, !isPinching, selectedIDs.isEmpty,
              CFAbsoluteTimeGetCurrent() - lastMovementStamp > 0.12,
              let index = index(at: point) else {
            hideHover()
            return
        }
        showHover(at: index)
    }

    private func showHover(at index: Int) {
        guard index >= 0, index < photos.count, cellSide > 1 else { return }
        let cell = cellFrame(at: index)
        // 放大 3%：视觉上「浮起来」，与 SwiftUI 格子的悬停一致。
        let lifted = cell.insetBy(dx: -cell.width * 0.015, dy: -cell.height * 0.015)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverLayer.frame = lifted
        hoverCard.frame = hoverLayer.bounds
        hoverLayer.shadowPath = CGPath(roundedRect: hoverCard.bounds,
                                       cornerWidth: cornerRadius, cornerHeight: cornerRadius,
                                       transform: nil)
        hoverCard.cornerRadius = cornerRadius
        hoverCard.contents = hoverImage(for: index)
        hoverShade.frame = hoverCard.bounds
        hoverGlow.frame = hoverCard.bounds
        hoverTop.frame = CGRect(x: 0, y: 0, width: hoverCard.bounds.width, height: 1)
        hoverRim.frame = hoverLayer.bounds
        hoverRim.cornerRadius = cornerRadius
        // 指针在格子里的位置（0…1）决定径向高光的中心。
        if let point = mousePoint {
            let nx = min(max((point.x - cell.minX) / max(cell.width, 1), 0), 1)
            let ny = min(max((point.y - cell.minY) / max(cell.height, 1), 0), 1)
            hoverGlow.startPoint = CGPoint(x: nx, y: ny)
            hoverGlow.endPoint = CGPoint(x: nx + 0.9, y: ny + 0.9)
            hoverRim.shadowOffset = CGSize(width: (nx - 0.5) * 2, height: (ny - 0.5) * 2)
        }
        hoverLayer.isHidden = false
        CATransaction.commit()
    }

    /// 悬停卡片里的图片：优先用已出图缓存，其次取当前槽位的 contents。
    private func hoverImage(for index: Int) -> NSImage? {
        let photo = photos[index]
        if let image = ready[photo.id] { return image }
        if let slot = slots.first(where: { $0.index == index }) {
            return slot.layer.contents as? NSImage
        }
        return nil
    }

    private func hideHover() {
        guard !hoverLayer.isHidden else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverLayer.isHidden = true
        hoverCard.contents = nil
        CATransaction.commit()
    }

    // MARK: 角标

    /// 底部角标：评分 / 旗标 / 收藏 / 视频时长 / 堆叠张数，外加左侧色标条。
    ///
    /// 尺寸全部跟着格子走：字号、内边距、圆角、色标条宽都按 `cellSide` 缩放。
    /// 分三档，避免"小格子上挂着大胶囊"：
    /// - < 44pt：什么都不画（马赛克档，几像素的标记只会变成噪点）；
    /// - 44…71pt：只画视频时长（这是唯一影响"能不能分辨内容"的信息），字号很小；
    /// - ≥ 72pt：评分 / 旗标 / 收藏 / 堆叠一起显示。
    private func applyBadge(to slot: Slot, photo: PhotoItem) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        // 色标：任何尺寸都画，宽度随格子缩到 1.5…4pt。
        if photo.labelColor != .none, cellSide >= 32 {
            let barWidth = min(4, max(1.5, cellSide * 0.022))
            slot.labelBar.frame = CGRect(x: 0, y: 0, width: barWidth, height: cellSide)
            slot.labelBar.backgroundColor = NSColor(photo.labelColor.color).cgColor
            slot.labelBar.isHidden = false
        } else {
            slot.labelBar.isHidden = true
        }

        let showsMeta = cellSide >= 72
        var parts: [String] = []
        if showsMeta, photo.starRating > 0 { parts.append("★\(photo.starRating)") }
        if showsMeta, photo.pickFlag != .none { parts.append("⚑") }
        if showsMeta, photo.isFavorite { parts.append("♥") }
        if photo.isVideo, cellSide >= 44, let duration = photo.duration, duration > 0 {
            parts.append(formatDuration(duration))
        }
        guard !parts.isEmpty else {
            slot.badge.isHidden = true
            return
        }

        // 字号 7.5…11pt，胶囊高度跟着字号走，内边距约为字号的 0.4 倍。
        let fontSize = min(11, max(7.5, cellSide * 0.072))
        let padX = max(2.5, fontSize * 0.4)
        let padY = max(1.2, fontSize * 0.22)
        let text = NSAttributedString(string: parts.joined(separator: " "), attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
        let size = text.size()
        let height = ceil(size.height) + padY * 2
        let width = min(cellSide - 4, ceil(size.width) + padX * 2)
        let inset = max(2, cellSide * 0.03)
        slot.badge.string = text
        slot.badge.cornerRadius = max(2, min(4, height * 0.28))
        slot.badge.frame = CGRect(x: cellSide - width - inset,
                                  y: cellSide - height - inset,
                                  width: width,
                                  height: height)
        slot.badge.isHidden = false
    }

    private func cellFrame(at index: Int) -> CGRect {
        let stride = cellSide + spacing
        return CGRect(x: CGFloat(index % max(columns, 1)) * stride,
                      y: windowTop + CGFloat(index / max(columns, 1)) * stride,
                      width: cellSide,
                      height: cellSide)
    }

    // MARK: 临时诊断

    private func diag(_ text: String) {
        WallDiagnostics.note("wall \(text)")
    }
}

/// 拖出：把整选区（或单张）作为站内照片 ID 交给系统拖放。
extension PhotoWallDocumentView: NSDraggingSource {
    package func draggingSession(_ session: NSDraggingSession,
                                 sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.copy, .move] : .copy
    }
}

/// 网格 → 查看器的 match-move 起点。
///
/// 自绘墙在双击（或键盘回车）打开照片时，把格子的窗口坐标、当时的缩略图与宽高比放进这里；
/// App 侧在查看器出现的那一刻取走它，做一次「缩略图从格子长到画面」的补间。
/// 对应官方 `PXPhotosLayoutAnimationHelperMatchMove`。
@MainActor
package final class WallMatchMove {
    package static let shared = WallMatchMove()

    package struct Pending {
        package let photoID: UUID
        /// 格子在窗口坐标系里的矩形（左下原点）。
        package let fromWindowRect: CGRect
        package let image: NSImage?
        /// 宽 / 高。
        package let aspectRatio: CGFloat
        package let cornerRadius: CGFloat
    }

    package var pending: Pending?

    private init() {}
}

/// 当前在屏幕上的自绘墙（同一时刻最多一个网格页）。
///
/// App 侧需要两件事，都只有墙自己知道答案：
/// - 键盘回车打开照片时的起点（和双击同一条 match-move）；
/// - 关闭查看器时的终点（那张照片现在落在哪一格）。
@MainActor
package enum PhotoWallRegistry {
    package private(set) weak static var current: PhotoWallDocumentView?

    package static func register(_ wall: PhotoWallDocumentView) {
        current = wall
    }

    package static func unregister(_ wall: PhotoWallDocumentView) {
        guard current === wall else { return }
        current = nil
    }

    package static func prepareMatchMove(for photoID: UUID) {
        current?.prepareMatchMove(photoID: photoID)
    }

    package static func cellWindowRect(for photoID: UUID, revealIfNeeded: Bool) -> CGRect? {
        current?.cellWindowRect(for: photoID, revealIfNeeded: revealIfNeeded)
    }

    /// 网格区当前的窗口矩形：窗口内查看器的舞台大致就是这块区域。
    package static var areaWindowRect: CGRect? { current?.areaWindowRect }

    /// 指针下那一格的照片：没有选中项时，空格 / 回车直接打开它。
    package static var pointerPhotoID: UUID? { current?.pointerPhotoID }

    /// 屏幕上正在显示的墙的列数。
    ///
    /// 自绘墙没有逐格的 SwiftUI frame 缓存，App 侧的键盘上下移动只能按「一整行」跨，
    /// 这里把真实列数交出去。没有墙（瀑布流 / 列表）时返回 nil，由调用方走原路径。
    package static var columnCount: Int? {
        guard let wall = current, wall.window != nil, wall.columnCount > 1 else { return nil }
        return wall.columnCount
    }
}