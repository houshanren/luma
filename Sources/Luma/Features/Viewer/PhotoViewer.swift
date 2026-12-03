import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers
import LumaCore

struct PhotoViewerView: View {
    @Environment(LibraryStore.self) var store
    @Environment(AppSettings.self) var settings
    @Environment(ViewerModel.self) var viewer
    @Environment(\.colorScheme) var colorScheme
    /// true 表示嵌入主窗口浏览（保留侧边栏与工具栏），对应官方「照片」的窗口内查看。
    var embedded: Bool = false
    @State var image: NSImage?
    /// 动图（GIF / 动画 WebP 等）的逐帧图像，交给 `AnimatedImageView` 打开即播放。
    @State var animatedImage: NSImage?
    /// 窗口内浏览的背景图：照片/视频缩略图，用来铺满舞台两侧，避免竖图出现大片死黑。
    @State var backdropImage: NSImage?
    /// 查看器占位层：先显示网格缩略图/中等尺寸，全尺寸解码完成后直接替换。
    @State var placeholder: NSImage?
    /// 原图加载失败（文件被删除、格式不支持等）：不再无限转圈，改为明确提示。
    @State var imageLoadFailed = false
    /// 失败原因；本机目录无权限时给出「完全磁盘访问」入口。
    @State var imageLoadFailureHint: (message: String, needsFullDiskAccess: Bool) =
        ("文件可能已被删除，或格式不受支持", false)
    @State var zoom: CGFloat = 1
    @State var offset: CGSize = .zero
    /// 刚打开 / 刚换图后的一小段时间内不接管滚轮缩放：
    /// 从网格双击打开时滚动的惯性事件还没走完，会把刚「适应」的画面直接缩掉。
    @State var zoomScrollBlockedUntil: Date = .distantPast
    /// 舞台尺寸：双指滚动拖动画面时用来限制边界。
    @State var stageSize: CGSize = .zero
    /// 舞台在窗口坐标系里的矩形（左下原点）：关闭查看器时据此把画面缩回网格那一格。
    @State var stageWindowRect: CGRect = .null
    @State var baseOffset: CGSize = .zero
    @State var pinchStartZoom: CGFloat?
    @State var pinchStartOffset: CGSize = .zero
    @State var keyMonitor: Any?
    @State var scrollMonitor: Any?
    @State var hostWindow: NSWindow?
    @State var showShortcutHelp = false
    @State var livePlayer: AVPlayer?
    @State var livePlaying = false
    @State var liveEndObserver: NSObjectProtocol?
    /// 连拍逐帧播放任务。
    @State var burstPlayTask: Task<Void, Never>?
    /// 「保留所选，删除其余」的确认卡片。
    @State var confirmBurstKeep = false
    /// 顶栏与画面内控制条共享的音轨 / 字幕状态（由 ViewerModel 持有，「视频」菜单也读这一份）。
    var videoUI: VideoPlaybackUI { viewer.videoPlaybackUI }
    /// 顶栏时间点击后显示剩余时长。
    @State var videoShowsRemainingTime = false

    var videoModel: VideoPlayerModel { viewer.videoPlayer }

    var photo: PhotoItem? { store.viewerPhoto }
    /// 连拍组内浏览：组为空时按普通照片浏览。
    var burstMembers: [PhotoItem] { viewer.burstMembers }
    /// 分页模式下是当前照片附近的一小段；连拍时是整组成员；否则是完整的可见列表。
    var items: [PhotoItem] {
        if !burstMembers.isEmpty { return burstMembers }
        let strip = store.viewerStrip
        return strip.isEmpty ? store.viewerVisiblePhotos : strip
    }
    /// 序号与总数：优先用查询下标，算不出时由 Store 逐级兜底，
    /// 从相簿位置跳转、场景目录、卡片墙封面等入口打开也必须有数字。
    private var viewerPosition: (index: Int, total: Int) {
        guard let id = photo?.id else { return (0, 1) }
        if !burstMembers.isEmpty {
            return (burstMembers.firstIndex(where: { $0.id == id }) ?? 0, burstMembers.count)
        }
        return store.viewerPosition(of: id)
    }
    var totalCount: Int { viewerPosition.total }
    private var loadKey: String {
        guard let photo else { return "none" }
        // 电视线路切换会自增 token：变化后重新装片，不必退出播放器。
        return "\(photo.id.uuidString)-\(photo.editVersion)-\(settings.viewFullHDR)-\(store.tvLineTokens[photo.id, default: 0])"
    }
    var currentIndex: Int? {
        guard photo != nil else { return nil }
        return viewerPosition.index
    }

    /// 当前照片在可见列表里的位置，用于工具栏上的小进度环。
    var progressFraction: CGFloat {
        guard let currentIndex, totalCount > 0 else { return 0 }
        return min(1, max(0, CGFloat(currentIndex + 1) / CGFloat(totalCount)))
    }

    /// 把「画面实际占的那块屏幕矩形」交给 App 侧。
    ///
    /// 关闭查看器时 RootView 会把它缩回网格里的那一格，所以这里必须是**画面**的矩形，
    /// 不是舞台矩形：竖图两侧的留白不能算进去。
    /// 放大状态下画面已经超出窗口，补间没有意义，直接清掉走淡出。
    func publishStageSnapshot(for photo: PhotoItem) {
        guard stageWindowRect.width > 1, stageWindowRect.height > 1,
              zoom <= 1.01, !photo.isVideo,
              let shown = image ?? placeholder else {
            ViewerStageRegistry.clear(photoID: photo.id)
            return
        }
        let fitted = fittedSize(shown, in: stageSize)
        let originX = max(0, (stageSize.width - fitted.width) / 2)
        let originY = max(0, (stageSize.height - fitted.height) / 2)
        // 舞台顶边对应窗口坐标里的 maxY（窗口是左下原点，SwiftUI 是左上原点）。
        let rect = CGRect(x: stageWindowRect.minX + originX,
                          y: stageWindowRect.maxY - originY - fitted.height,
                          width: fitted.width,
                          height: fitted.height)
        guard rect.width > 1, rect.height > 1 else {
            ViewerStageRegistry.clear(photoID: photo.id)
            return
        }
        ViewerStageRegistry.update(photoID: photo.id,
                                   windowRect: rect,
                                   image: shown,
                                   aspectRatio: fitted.width / max(fitted.height, 1))
    }

    var body: some View {
        ZStack {
            // 视频真全屏的纯黑底：常驻在层级里、只改透明度。
            // 用 if 切换底色会改变 ZStack 的子视图结构，SwiftUI 会重建播放器，
            // 全屏时表现为「黑屏没画面，但声音还在放」。
            Color.black
                .opacity(viewer.videoImmersiveFullScreen ? 1 : 0)

            // 照片与窗口内浏览的灯箱底；全屏视频时让位给纯黑。
            photoBackdrop(immersive: !embedded)
                .opacity(viewer.videoImmersiveFullScreen ? 0 : 1)

            if let photo {
                if embedded {
                    embeddedLayout(photo)
                } else {
                    HStack(spacing: 0) {
                        ZStack {
                            stage(photo)
                            chrome(photo)
                        }
                        if viewer.showInfoPanel {
                            InfoPanelView(photo: photo)
                                .frame(width: 304)
                                .transition(.move(edge: .trailing))
                        }
                    }
                }
            }
        }
        .task(id: loadKey) {
            await load()
        }
        // 换照片（含打开查看器）时回到「适应窗口」：沿用上一张的放大倍数与拖动位移，
        // 新图会一上来就超出窗口、看起来像没自适应。
        .onChange(of: photo?.id) { _, _ in
            resetZoom()
        }
        // 画面变了（加载完成 / 缩放回到适应）：补间要用的矩形跟着更新。
        .onChange(of: zoom) { _, _ in
            if let photo { publishStageSnapshot(for: photo) }
        }
        .task(id: photo?.cacheKey) {
            await loadBackdrop()
        }
        .onChange(of: settings.viewerBackdrop) { _, enabled in
            // 关掉背景虚化时清掉已加载的模糊底图，打开时补回来。
            if enabled {
                Task { await loadBackdrop() }
            } else {
                backdropImage = nil
            }
        }
        // 打开查看器不做任何入场动画：直接出图。
        .onAppear {
            installViewerKeyMonitor()
            installViewerScrollMonitor()
        }
        .onDisappear {
            removeViewerKeyMonitor()
            removeViewerScrollMonitor()
            stopLivePhoto()
            stopBurstPlayback()
            VideoScrubPreviewCenter.shared.end()
            ViewerStageRegistry.clear()
        }
        .background(
            WindowAccessor { window in
                if hostWindow !== window { hostWindow = window }
            }
        )
        .animation(settings.motion.overlay, value: viewer.showInfoPanel)
        // 窗口内浏览：把返回、缩放、拍摄时间与操作交给统一工具栏，画面里只留照片。
        .toolbar {
            if embedded {
                embeddedToolbar
            }
        }
        // 连拍处理：保留所选，其余移入最近删除。
        .confirmationDialog("保留所选照片？",
                            isPresented: $confirmBurstKeep,
                            titleVisibility: .visible) {
            Button("保留 \(viewer.burstSelection.count) 张，删除其余 \(max(0, burstMembers.count - viewer.burstSelection.count)) 张",
                   role: .destructive) {
                store.deleteBurstPhotos(keeping: viewer.burstSelection)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("其余照片会移入最近删除，30 天内可恢复。")
        }
    }
}
