import SwiftUI
import LumaCore
import LumaDesign
import LumaDomain

package struct PhotoCell: View {
    @Environment(PhotoGridHost.self) private var host
    package let photo: PhotoItem
    package let width: CGFloat
    package let height: CGFloat
    /// 指定圆角；瀑布流等卡片式布局会传更大的半径。
    package var cornerRadius: CGFloat?
    /// 常驻投影：让卡片从背景里浮起来（瀑布流使用）。
    package var elevated: Bool = false
    /// 非图库网格（地图 / 地点 / 卡片墙）打开查看器时的顺序基准，用于序号、总数与左右翻页。
    package var viewerContext: [PhotoItem]?
    /// 在当前网格里的顺序下标（-1 = 未知）。只用于取图优先级：离视口中心越近越先解码。
    package var itemIndex: Int = -1
    @State private var image: LumaImage?
    @State private var didLoad = false
    /// 当前图片的解码档位（像素）。缩小时不重新请求更小的图，避免缩放过程中反复换图闪烁。
    @State private var loadedPixel = 0
    @State private var isHovering = false
    /// 鼠标在格子里的位置：让悬停高光跟着指针走，画面不位移也能有玻璃质感。
    @State private var hoverPoint: CGPoint?

    package init(photo: PhotoItem,
                 width: CGFloat,
                 height: CGFloat,
                 cornerRadius: CGFloat? = nil,
                 elevated: Bool = false,
                 viewerContext: [PhotoItem]? = nil,
                 itemIndex: Int = -1) {
        self.photo = photo
        self.width = width
        self.height = height
        self.cornerRadius = cornerRadius
        self.elevated = elevated
        self.viewerContext = viewerContext
        self.itemIndex = itemIndex
    }

    private var isSelected: Bool { host.selectedIDs.contains(photo.id) }

    /// 悬停高光只让位给「这一格自己的」选中框：以前要求整页没有任何选中项，
    /// 结果只要选中过一张，其它格子就再也看不到悬停光效。
    /// 选中态优先的判断按格子粒度做，才不会牵连整墙。
    private var showsHover: Bool {
        isHovering && !isMosaic && !isSelected
    }

    /// 读屏也播报视频时长（网格角标只是视觉提示）。
    private var accessibilityValueText: String {
        var parts = [DateText.dayFormatter.string(from: photo.capturedAt)]
        if photo.isVideo, host.metadata.duration, let duration = photo.duration, duration > 0 {
            parts.append(formatDuration(duration))
        }
        return parts.joined(separator: " · ")
    }

    /// 网格单元格跟随设置里的小封面圆角，和侧边栏缩略图保持同一套半径。
    private var corner: CGFloat { cornerRadius ?? host.smallCoverRadius }

    /// 马赛克档位：格子小到读不清文字时，只画照片本身与必要的角标，
    /// 省掉元数据、悬停光效与描边——这既是系统「照片」的观感，也是最小缩放能流畅的前提。
    private var isMosaic: Bool { min(width, height) < 56 }

    /// 网格加载键：只有格子尺寸档位变化时才重新解码缩略图。
    private var gridLoadKey: String {
        "\(photo.cacheKey)|\(ThumbnailSizing.bucket(for: max(width, height) * 2))"
    }

    private var actionIDs: Set<UUID> {
        host.selectedIDs.contains(photo.id) && !host.selectedIDs.isEmpty ? host.selectedIDs : [photo.id]
    }

    /// 按设置打开：查看器 / 编辑器 / 系统默认应用。
    private func openPhotoBySettings() {
        // 地图 / 地点 / 卡片墙这类网格自带顺序，查看器序号与翻页以它为准。
        if let viewerContext, host.photoOpenMode == .viewer {
            host.openViewer(photo.id, viewerContext)
        } else {
            host.openPhoto(photo.id, host.photoOpenMode)
        }
    }

    // MARK: 元数据浮层

    private var metadata: MetadataOptions { host.metadata }

    private var metadataChips: [PhotoMetadataChip] {
        var chips: [PhotoMetadataChip] = []
        if metadata.edited, photo.hasEdits {
            chips.append(PhotoMetadataChip(id: "edited", icon: "slider.horizontal.3", text: "已编辑"))
        }
        if metadata.fileType {
            let ext = (photo.displayFilename as NSString).pathExtension.uppercased()
            chips.append(PhotoMetadataChip(id: "type", icon: nil,
                                           text: ext.isEmpty ? (photo.isVideo ? "视频" : "照片") : ext))
        }
        if metadata.fileType, photo.isLivePhoto {
            chips.append(PhotoMetadataChip(id: "live", icon: "livephoto", text: "实况"))
        }
        if metadata.resolution, photo.pixelWidth > 0, photo.pixelHeight > 0 {
            chips.append(PhotoMetadataChip(id: "size",
                                           icon: nil,
                                           text: "\(photo.pixelWidth)×\(photo.pixelHeight)"))
        }
        if metadata.fileSize, photo.fileSize > 0 {
            chips.append(PhotoMetadataChip(id: "bytes",
                                           icon: nil,
                                           text: formatFileSize(photo.fileSize)))
        }
        if metadata.camera, let camera = photo.model ?? photo.make {
            chips.append(PhotoMetadataChip(id: "camera", icon: "camera", text: camera))
        }
        if metadata.location, let place = photo.placeTitle {
            chips.append(PhotoMetadataChip(id: "place",
                                           icon: "mappin.and.ellipse",
                                           text: place))
        }
        if metadata.capturedDate {
            chips.append(PhotoMetadataChip(id: "date",
                                           icon: nil,
                                           text: DateText.dayFormatter.string(from: photo.capturedAt)))
        }
        if metadata.keywords, let tags = photo.keywords, !tags.isEmpty {
            chips.append(PhotoMetadataChip(id: "tags",
                                           icon: "tag",
                                           text: tags.prefix(2).map { "#\($0)" }.joined(separator: " ")))
        }
        if metadata.source {
            let source: String
            if photo.isSystem {
                source = "引用文件"
            } else if photo.isCloud {
                source = "云端"
            } else {
                source = "本地"
            }
            chips.append(PhotoMetadataChip(id: "source", icon: "externaldrive", text: source))
        }
        return chips
    }

    private var metadataOverlay: some View {
        VStack(alignment: .leading, spacing: 3) {
            if metadata.title {
                Text(photo.displayTitle)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.65), radius: 2, y: 0.5)
                    .padding(.leading, isHovering ? 22 : 0)
            }
            Spacer(minLength: 0)
            if width >= 110 {
                let chips = metadataChips
                if !chips.isEmpty {
                    metadataChipRow(Array(chips.prefix(3)))
                    if chips.count > 3 {
                        metadataChipRow(Array(chips.dropFirst(3).prefix(3)))
                    }
                }
            }
        }
        .padding(7)
        .padding(.bottom, photo.isVideo ? 18 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(alignment: .bottom) {
            LinearGradient(colors: [.clear, .black.opacity(0.08), .black.opacity(0.62)],
                           startPoint: .center,
                           endPoint: .bottom)
        }
        .allowsHitTesting(false)
    }

    private func metadataChipRow(_ chips: [PhotoMetadataChip]) -> some View {
        HStack(spacing: 3) {
            ForEach(chips) { chip in
                HStack(spacing: 2) {
                    if let icon = chip.icon {
                        Image(systemName: icon)
                            .font(.system(size: 7, weight: .semibold))
                    }
                    Text(chip.text)
                        .font(.system(size: 8, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.95))
                .padding(.horizontal, 4)
                .padding(.vertical, 1.8)
                .background(.black.opacity(0.42), in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    /// 悬停时描边高光跟随指针方向，形成一圈会「追光」的边缘。
    private var hoverRimAngle: Angle {
        guard let point = hoverPoint, width > 0, height > 0 else { return .degrees(-45) }
        return .radians(atan2(Double(point.y - height / 2), Double(point.x - width / 2)))
    }

    package var body: some View {
        ZStack {
            // 占位：柔和的灰阶渐变，避免加载时出现一整块死灰。
            // 有图时整块被图片完全覆盖，仍然常驻就是一个纯浪费的渐变图层：
            // 整墙一百多格都挂着自己的渐变，滚动时每一帧都要参与合成。
            if image == nil {
                LinearGradient(colors: [Color.lumaQuaternaryLabel.opacity(0.22),
                                        Color.lumaQuaternaryLabel.opacity(0.10)],
                               startPoint: .topLeading,
                               endPoint: .bottomTrailing)
            }

            if let image {
                // 必须把图片约束在单元格尺寸内：aspectRatio(.fill) 会让图片按自身比例撑大
                // ZStack，导致右下角的时长角标被外层裁掉（正方形网格尤其明显）。
                // 提亮 / 提饱和是颜色滤镜，常驻会为每一格单独开一次离屏合成：
                // 整墙一百多格同时滚动就是上百次离屏渲染，所以只在真正悬停时挂上。
                Image(lumaImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height)
                    .modifier(HoverImageEffects(active: showsHover))
                    .clipped()
                    .transition(.opacity)
            } else if !isMosaic, didLoad {
                // 未加载时只留底层渐变占位，不挂进度指示器：
                // 一屏上千个 `ProgressView` 是持续动画，滚动时反而拖慢整墙；
                // 系统「照片」用的也是一张现成占位图（`noThumbnailPlaceholderImage`）。
                Image(systemName: photo.isVideo ? "video" : "photo")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(.tertiary)
            }

            // 悬停质感：轻微放大提亮 + 斜向玻璃反光 + 跟随指针的柔和高光。
            // 马赛克档位不画这些层；有选中项时也不画（选中态优先，避免两个框同时出现）。
            if showsHover {
                LinearGradient(colors: [Color.white.opacity(0.20),
                                        .clear,
                                        Color.black.opacity(0.10)],
                               startPoint: .topLeading,
                               endPoint: .bottomTrailing)
                    .blendMode(.softLight)
                    .allowsHitTesting(false)

                GeometryReader { proxy in
                    let point = hoverPoint ?? CGPoint(x: proxy.size.width / 2,
                                                      y: proxy.size.height / 2)
                    RadialGradient(colors: [Color.white.opacity(0.34), .clear],
                                   center: UnitPoint(x: min(max(point.x / max(proxy.size.width, 1), 0), 1),
                                                     y: min(max(point.y / max(proxy.size.height, 1), 0), 1)),
                                   startRadius: 0,
                                   endRadius: max(proxy.size.width, proxy.size.height) * 0.9)
                        .blendMode(.softLight)
                }
                .allowsHitTesting(false)
            }

            if !isMosaic, host.metadata.hasTextOverlay {
                metadataOverlay
            }

            // 视频角标：始终显示，让视频在网格里一眼可辨；右下角对齐系统「照片」。
            if photo.isVideo {
                if isMosaic {
                    // 最小档只留一枚小图标，省掉胶囊与时长文字。
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Image(systemName: "video.fill")
                                .font(.system(size: 7, weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.55), radius: 1.5)
                        }
                    }
                    .padding(3)
                    .allowsHitTesting(false)
                } else {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        HStack(spacing: 3) {
                            Image(systemName: "video.fill")
                                .font(.system(size: 8, weight: .semibold))
                            if host.metadata.duration, let duration = photo.duration, duration > 0 {
                                Text(formatDuration(duration))
                                    .font(.system(size: 9, weight: .semibold))
                                    .monospacedDigit()
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.42), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(.white.opacity(0.16), lineWidth: LumaControlMetrics.hairline)
                        }
                        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                    }
                    .padding(6)
                }
                .allowsHitTesting(false)
                }
            }

            if photo.isFavorite, !isMosaic, host.metadata.favorite {
                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: "heart.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(.black.opacity(0.32), in: Circle())
                            .overlay {
                                Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                            }
                            .shadow(color: .black.opacity(0.3), radius: 2)
                    }
                    Spacer()
                }
                .padding(6)
                .allowsHitTesting(false)
            }

            // 色标：左侧细条，不遮挡画面；与评分 / 旗标共同构成整理状态。
            if photo.labelColor != .none {
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(photo.labelColor.color)
                        .frame(width: 3)
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)
            }

            // 评分 / 旗标：左下角小胶囊，避免与右下角视频时长冲突。
            if (photo.starRating > 0 || photo.pickFlag != .none), !isMosaic {
                VStack {
                    Spacer()
                    HStack(spacing: 4) {
                        if photo.starRating > 0 {
                            HStack(spacing: 1.5) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 7.5, weight: .semibold))
                                Text("\(photo.starRating)")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2.5)
                            .background(.black.opacity(0.44), in: Capsule())
                        }
                        if photo.pickFlag != .none {
                            Image(systemName: photo.pickFlag.icon)
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(3.5)
                                .background(photo.pickFlag.color.opacity(0.82), in: Circle())
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(6)
                }
                .allowsHitTesting(false)
            }

            // 选中态只保留强调色描边，不再叠加勾选角标。
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay {
            // 常驻发丝边；悬停时换成跟随指针方向的强调色渐变描边，并带一圈柔和光晕。
            if showsHover && !isSelected {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        AngularGradient(colors: [
                            Color.white.opacity(0.85),
                            host.accentColor.opacity(0.85),
                            Color.white.opacity(0.25),
                            host.accentColor.opacity(0.55),
                            Color.white.opacity(0.85)
                        ], center: .center, angle: hoverRimAngle),
                        lineWidth: 1.6
                    )
                    .shadow(color: host.accentColor.opacity(0.45), radius: 6)
                    .allowsHitTesting(false)
            } else {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(Color.primary.opacity(isMosaic ? 0.04 : 0.07),
                                  lineWidth: LumaControlMetrics.hairline)
            }
        }
        .overlay(alignment: .top) {
            // 顶部 1px 高光，模拟玻璃边缘受光；只在悬停时出现，不做扫光动画。
            // 非悬停时不挂这一层：每格一个渐变图层，整墙就是上百个看不见的空图层。
            if showsHover {
                LinearGradient(colors: [.white.opacity(0.45), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: 1)
                    .padding(.horizontal, corner + 2)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if isSelected {
                // 选中态只画一圈强调色，压在画面内沿一点点。
                // 以前是「外圈强调色 + 内圈白线」双层，亮照片上看起来像图片自带的边框，
                // 多选时几格同亮很像"没选的照片也被套了框"，这里收敛成单圈。
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .inset(by: 1.5)
                    // 与悬停描边用同一个强调色：两套颜色会让人以为是两个不同的框。
                    .strokeBorder(host.accentColor, lineWidth: 3)
            }
        }
        .modifier(PhotoCellShadow(selected: isSelected, elevated: elevated && !isMosaic))
        // 悬停不做过渡：鼠标扫过去时若带 0.2～0.5s 的淡出，
        // 会同时看到好几格残留的高光 / 描边，像是选区漏到了别的照片上。
        .animation(.easeOut(duration: 0.18), value: image != nil)
        .contentShape(Rectangle())
        .onDrag {
            PhotoDrag.provider(for: actionIDs)
        } preview: {
            PhotoDragPreview(image: image, count: actionIDs.count)
        }
        .onContinuousHover { phase in
            // 马赛克档不画悬停光效，也就不必跟着鼠标逐点重算这个格子。
            guard !isMosaic else { return }
            switch phase {
            case .active(let point):
                if !isHovering { isHovering = true }
                hoverPoint = point
                // 记录指针下的照片：空格 / 回车在没有选中项时直接打开它。
                host.hoveredPhotoID = photo.id
            case .ended:
                isHovering = false
                hoverPoint = nil
                if host.hoveredPhotoID == photo.id { host.hoveredPhotoID = nil }
            }
        }
        .onDisappear {
            // 格子被回收 / 滚出视口时可能收不到 `.ended`：
            // 不清掉的话状态会跟着被复用的视图留下来，看起来就是"鼠标不在这也亮着"。
            isHovering = false
            hoverPoint = nil
            if host.hoveredPhotoID == photo.id { host.hoveredPhotoID = nil }
        }
        .photoClickActions(
            single: {
                // 单击只负责选择；打开走双击（或键盘回车），避免点选时被查看器打断。
                if LumaPlatform.isMultiSelectModifierHeld {
                    host.handleTap(photo.id)
                } else if host.selectedIDs.contains(photo.id), host.selectedIDs.count > 1 {
                    // 在多选中再次单击其中一项：保留多选，只更新锚点。
                    host.setSelectionAnchor(photo.id)
                } else {
                    host.handleTap(photo.id)
                }
            },
            double: {
                openPhotoBySettings()
            }
        )
        .onDrop(of: [.text], isTargeted: nil) { providers, location in
            host.handleCellDrop(providers, photo.id, location.x > width / 2)
        }
        .contextMenu {
            host.contextMenu(photo, actionIDs)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photo.displayTitle)
        // 马赛克档不生成日期 / 时长文案：这几行在捏合缩放的每一帧都会对全部可见格子求值。
        .accessibilityValue(isMosaic ? "" : accessibilityValueText)
        .accessibilityHint("单击选择；双击打开；按住 ⌘ 或 ⇧ 单击可多选")
        .task(id: gridLoadKey) {
            let target = ThumbnailSizing.bucket(for: max(width, height) * 2)
            // 缩小（目标档位不高于手里这张）不重新解码：直接沿用，缩放过程不换图、不闪烁。
            guard image == nil || target > loadedPixel else {
                didLoad = true
                return
            }
            didLoad = false
            guard let loader = ThumbnailLoaderRegistry.load else {
                didLoad = true
                return
            }
            let loaded = await loader(photo, .grid(maxPixel: max(width, height) * 2), itemIndex) { quick in
                // 已经有图时不再用低清快速层覆盖：大图换小图会闪一下。
                guard loadedPixel == 0, image == nil else { return }
                image = quick
                loadedPixel = ThumbnailSizing.quickPixel
                didLoad = true
            }
            guard !Task.isCancelled else { return }
            if let loaded {
                image = loaded
                // 系统图库 32px 微缩略图不是目标档位：记住实际像素，放大时才会再取更清晰的图。
                let size = loaded.lumaPixelSize
                let pixel = size.width > 0 ? Int(max(size.width, size.height)) : target
                loadedPixel = min(target, pixel)
            }
            didLoad = true
        }
    }

}

/// 悬停时的图片提亮 / 提饱和 / 轻微放大。
/// 不悬停时整条修饰链直接不挂：颜色滤镜与缩放都会让这一格走离屏合成，
/// 常驻会让整墙滚动时对每一格做一次额外渲染，是 macOS 上网格掉帧的主要来源之一。
private struct HoverImageEffects: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content
                .scaleEffect(1.03)
                .brightness(0.07)
                .saturation(1.08)
        } else {
            content
        }
    }
}

/// 网格中只在选中时添加强调阴影；瀑布流卡片（`elevated`）常驻一层轻投影，
/// 让卡片从背景里浮起来，可见数量由 Lazy 容器限制，不会整库离屏合成。
/// 悬停不改变缩放 / 阴影，避免网格里鼠标划过时卡片跳动。
private struct PhotoCellShadow: ViewModifier {
    let selected: Bool
    var elevated: Bool = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if selected || elevated {
            content
                .shadow(color: .black.opacity(elevated ? 0.12 : 0), radius: 6, y: 2)
                // 选中只加一层很淡的中性投影：强调色光晕在多选时会糊成一片蓝雾。
                .shadow(color: .black.opacity(selected ? 0.18 : 0), radius: 4, y: 1)
        } else {
            content
        }
    }
}

package struct PhotoMetadataChip: Identifiable {
    package let id: String
    package let icon: String?
    package let text: String

    package init(id: String, icon: String?, text: String) {
        self.id = id
        self.icon = icon
        self.text = text
    }
}

/// 收集网格中每个单元格的位置，用于框选命中判断。
package struct PhotoFramePreferenceKey: PreferenceKey {
    package static var defaultValue: [UUID: CGRect] = [:]

    package static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// 框选用的单元格位置缓存。用引用类型保存，更新时不触发视图重排。
package final class PhotoFrameCache {
    package var frames: [UUID: CGRect] = [:]

    /// 单个格子上报（macOS 15+ 走 onGeometryChange，每帧一次，必须是 O(1) 且不触发刷新）。
    package func store(_ frame: CGRect, for id: UUID) {
        if frames.count > 4_000 { frames.removeAll(keepingCapacity: true) }
        frames[id] = frame
    }

    /// 合并一批上报（旧系统走 Preference）。超过上限直接清空，长距离滚动后旧矩形没有价值。
    package func mergeFrames(_ other: [UUID: CGRect]) {
        if frames.count + other.count > 4_000 { frames.removeAll(keepingCapacity: true) }
        frames.merge(other) { _, new in new }
    }

    package init() {}
}

// MARK: - 单击 / 双击

/// 单击立即回调、双击额外回调的点击处理。
///
/// SwiftUI 同时挂 `onTapGesture(count: 2)` 与单击手势时，单击要等双击判定超时才回调，
/// 网格里表现为「点一下要等一下才选中」。这里只保留一个单击手势，双击靠系统的点击计数
/// （拿不到事件时退回双击间隔判断）识别：第一下点击立刻选中，双击再打开查看器。
private struct PhotoClickModifier: ViewModifier {
    let single: () -> Void
    let double: () -> Void

    @State private var lastClickTime: TimeInterval = 0

    func body(content: Content) -> some View {
        content.onTapGesture {
            if isDoubleClick() {
                self.double()
            } else {
                self.single()
            }
        }
    }

    private func isDoubleClick() -> Bool {
        if LumaPlatform.currentClickCount >= 2 {
            return true
        }
        let now = ProcessInfo.processInfo.systemUptime
        let isDouble = now - lastClickTime <= LumaPlatform.doubleClickInterval
        lastClickTime = isDouble ? 0 : now
        return isDouble
    }
}

extension View {
    /// 单击立即生效（无双击判定延迟）；双击时在单击之外再触发 `double`。
    package func photoClickActions(single: @escaping () -> Void,
                                   double: @escaping () -> Void) -> some View {
        modifier(PhotoClickModifier(single: single, double: double))
    }
}
