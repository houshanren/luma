import SwiftUI
import LumaCore
import LumaDesign
import LumaDomain

package struct SectionHeaderView: View {
    package let title: String
    package let count: Int

    package init(title: String, count: Int) {
        self.title = title
        self.count = count
    }

    package var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .tracking(-0.02)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text("\(count) 张照片")
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: LumaControlMetrics.hairline)
                }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
        // 悬浮分段头也走磨砂：网格滚到下面时能透出照片的颜色，而不是一块实心灰。
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(colors: [Color.accentColor.opacity(0.05), .clear],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [Color.primary.opacity(0.16), Color.primary.opacity(0.03)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 0.5)
        }
        .modifier(SectionHeaderHeightReporter())
    }
}

/// 把分段头高度实测一次写进共享视口状态：布局层换算「偏移 → 照片下标」时要减掉它。
private struct SectionHeaderHeightReporter: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.height
            } action: { height in
                WallViewportState.shared.reportSectionHeaderHeight(height)
            }
        } else {
            content.background(
                GeometryReader { geometry in
                    Color.clear.onAppear {
                        WallViewportState.shared.reportSectionHeaderHeight(geometry.size.height)
                    }
                }
            )
        }
    }
}

package struct SquarePhotoGrid: View {
    @Environment(PhotoGridHost.self) private var host
    /// 单元格矩形写进共享缓存（引用类型），滚动时不再走 Preference 逐帧回传。
    @Environment(\.photoFrames) private var frames
    package let photos: [PhotoItem]
    package let availableWidth: CGFloat
    /// 非图库网格（人物详情等）打开查看器时的顺序基准。
    package var viewerContext: [PhotoItem]?
    /// 当前网格在整页序列里的起始下标（分段网格每段一个），只用于取图优先级。
    package var indexOffset: Int = 0

    private let spacing: CGFloat = 2

    package init(photos: [PhotoItem],
                 availableWidth: CGFloat,
                 viewerContext: [PhotoItem]? = nil,
                 indexOffset: Int = 0) {
        self.photos = photos
        self.availableWidth = availableWidth
        self.viewerContext = viewerContext
        self.indexOffset = indexOffset
    }

    package var body: some View {
        // 网格直接铺满内容区，左右不再留白（对齐系统「照片」的满宽网格）。
        let contentWidth = max(120, availableWidth)
        let target = CGFloat(host.thumbSize)
        let columns = GridLayout.columns(contentWidth: contentWidth, targetSize: target, spacing: spacing)
        let cell = GridLayout.squareCellWidth(contentWidth: contentWidth, columns: columns, spacing: spacing)
        ZStack(alignment: .topLeading) {
            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(cell), spacing: spacing), count: columns),
                spacing: spacing
            ) {
                ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                    PhotoCell(photo: photo, width: cell, height: cell, cornerRadius: 0,
                              viewerContext: viewerContext,
                              itemIndex: indexOffset + index)
                        .id(photo.id)
                        .modifier(PhotoFrameReporter(id: photo.id, cache: frames))
                }
            }
            // 必须显式钉住宽度：`GridItem(.fixed:)` 的列在更宽的容器里会被整体居中，
            // 与左上对齐的容器一旦错开就是整列图片错位（图片串行）。
            .frame(width: contentWidth, alignment: .topLeading)
        }
    }
}

package struct JustifiedRowEntry: Identifiable {
    package let photo: PhotoItem
    package let width: CGFloat
    package let height: CGFloat
    /// 在原始数组里的下标：只用于取图优先级。
    package let index: Int
    package var id: UUID { photo.id }

    package init(photo: PhotoItem, width: CGFloat, height: CGFloat, index: Int = -1) {
        self.photo = photo
        self.width = width
        self.height = height
        self.index = index
    }
}

package struct JustifiedPhotoGrid: View {
    package let photos: [PhotoItem]
    package let availableWidth: CGFloat
    package let targetHeight: CGFloat

    private let spacing: CGFloat = 2

    package init(photos: [PhotoItem],
                 availableWidth: CGFloat,
                 targetHeight: CGFloat) {
        self.photos = photos
        self.availableWidth = availableWidth
        self.targetHeight = targetHeight
    }

    package var body: some View {
        let contentWidth = max(120, availableWidth)
        let rows = Self.buildRows(photos: photos, width: contentWidth,
                                  targetHeight: max(60, targetHeight), spacing: spacing)
        // 完整宽高比模式：每张缩略图保持原始比例、同一行的顶边与底边对齐。
        // 文件名不再常驻在图下方（会让行高参差、整页显得杂乱），改为悬停提示里查看。
        LazyVStack(alignment: .leading, spacing: spacing) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(rows[index]) { entry in
                        PhotoCell(photo: entry.photo, width: entry.width, height: entry.height,
                                  cornerRadius: 0,
                                  itemIndex: entry.index)
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: PhotoFramePreferenceKey.self,
                                        value: [entry.photo.id: geo.frame(in: .named(PhotoMarqueeSpace.name))]
                                    )
                                }
                            )
                            .id(entry.photo.id)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    package static func buildRows(photos: [PhotoItem], width: CGFloat,
                                  targetHeight: CGFloat, spacing: CGFloat) -> [[JustifiedRowEntry]] {
        let aspects = photos.map(\.aspectRatio)
        return GridLayout.justifiedRows(aspects: aspects,
                                        width: width,
                                        targetHeight: targetHeight,
                                        spacing: spacing).map { row in
            row.map { item in
                JustifiedRowEntry(photo: photos[item.index],
                                  width: item.width,
                                  height: item.height,
                                  index: item.index)
            }
        }
    }
}

/// 瀑布流：等宽多列、每列高度自适应，保留原始宽高比，竖图横图混排也不留空洞。
/// 卡片比其它网格更大，并常驻投影，让照片从背景里浮出来。
package struct MasonryPhotoGrid: View {
    package let photos: [PhotoItem]
    package let availableWidth: CGFloat
    package let targetWidth: CGFloat
    /// 非图库网格（地点详情等）打开查看器时的顺序基准。
    package var viewerContext: [PhotoItem]?

    private let spacing: CGFloat = 8

    package init(photos: [PhotoItem],
                 availableWidth: CGFloat,
                 targetWidth: CGFloat,
                 viewerContext: [PhotoItem]? = nil) {
        self.photos = photos
        self.availableWidth = availableWidth
        self.targetWidth = targetWidth
        self.viewerContext = viewerContext
    }

    /// 瀑布流卡片比正方形网格大 1.5 倍，减少列数、放大单张，观感更接近「瀑布」。
    private var cardWidth: CGFloat { max(180, targetWidth * 1.5) }

    package var body: some View {
        let contentWidth = max(120, availableWidth)
        // 按行铺：照片保持原始比例，同一行等高、总宽对齐内容宽度。
        //
        // 之前是「多列 HStack + 每列一个 LazyVStack」：嵌套的 LazyVStack 没有确定高度，
        // SwiftUI 会一次性把整列的子视图全部实例化——人物详情 / 地点详情 / 值得重看
        // 这类几千张的页面因此每次进页面就建满整屏外的格子。改成单层 LazyVStack 后
        // 只有可见行会被创建，滚动才开始建下一行。
        let rows = Self.buildRows(photos: photos, width: contentWidth,
                                  targetHeight: max(96, cardWidth * 0.78), spacing: spacing)
        LazyVStack(alignment: .leading, spacing: spacing) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(rows[index]) { entry in
                        PhotoCell(photo: entry.photo,
                                  width: entry.width,
                                  height: entry.height,
                                  cornerRadius: 0,
                                  elevated: true,
                                  viewerContext: viewerContext,
                                  itemIndex: entry.index)
                            .id(entry.photo.id)
                            .background(
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: PhotoFramePreferenceKey.self,
                                        value: [entry.photo.id: geo.frame(in: .named(PhotoMarqueeSpace.name))]
                                    )
                                }
                            )
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// 与 `JustifiedPhotoGrid` 共用同一套行式切分：保持宽高比、同一行等高。
    private static func buildRows(photos: [PhotoItem], width: CGFloat,
                                  targetHeight: CGFloat, spacing: CGFloat) -> [[JustifiedRowEntry]] {
        let aspects = photos.map(\.aspectRatio)
        return GridLayout.justifiedRows(aspects: aspects,
                                        width: width,
                                        targetHeight: targetHeight,
                                        spacing: spacing).map { row in
            row.map { item in
                JustifiedRowEntry(photo: photos[item.index],
                                  width: item.width,
                                  height: item.height,
                                  index: item.index)
            }
        }
    }
}

/// 列表：一行一项，缩略图 + 文件名 + 拍摄日期 / 尺寸 / 大小，适合快速查找与核对元数据。
package struct PhotoListView: View {
    @Environment(PhotoGridHost.self) private var host
    package let photos: [PhotoItem]
    package let availableWidth: CGFloat

    package init(photos: [PhotoItem], availableWidth: CGFloat) {
        self.photos = photos
        self.availableWidth = availableWidth
    }

    /// 列表缩略图跟随工具栏缩放（56…360 → 28…96）。
    private var thumbSide: CGFloat { min(96, max(28, CGFloat(host.thumbSize) * 0.34)) }
    private var showsResolution: Bool { availableWidth >= 820 }
    private var showsFileSize: Bool { availableWidth >= 700 }

    package var body: some View {
        LazyVStack(spacing: 0) {
            header
            ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                PhotoListRow(photo: photo,
                             thumbSide: thumbSide,
                             showsResolution: showsResolution,
                             showsFileSize: showsFileSize,
                             itemIndex: index)
                Rectangle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 0.5)
                    .padding(.leading, 20 + thumbSide + 12)
                    .padding(.trailing, 20)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: thumbSide, height: 1)
            Text("名称")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("拍摄日期")
                .frame(width: 120, alignment: .leading)
            if showsResolution {
                Text("尺寸")
                    .frame(width: 104, alignment: .leading)
            }
            if showsFileSize {
                Text("大小")
                    .frame(width: 82, alignment: .trailing)
            }
        }
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }
}

private struct PhotoListRow: View {
    @Environment(PhotoGridHost.self) private var host
    let photo: PhotoItem
    let thumbSide: CGFloat
    let showsResolution: Bool
    let showsFileSize: Bool
    /// 在列表里的下标：只用于取图优先级。
    var itemIndex: Int = -1

    @State private var isHovering = false

    private var isSelected: Bool { host.selectedIDs.contains(photo.id) }

    private var actionIDs: Set<UUID> {
        host.selectedIDs.contains(photo.id) && !host.selectedIDs.isEmpty ? host.selectedIDs : [photo.id]
    }

    private var kindText: String {
        var parts: [String] = []
        if photo.isVideo {
            if let duration = photo.duration, duration > 0 {
                parts.append("视频 · \(formatDuration(duration))")
            } else {
                parts.append("视频")
            }
        } else {
            parts.append(photo.isLivePhoto ? "实况照片" : "照片")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            PhotoThumbnailView(photo: photo, purpose: .cover(thumbSide), itemIndex: itemIndex)
                .frame(width: thumbSide, height: thumbSide)
                .clipShape(RoundedRectangle(cornerRadius: host.smallCoverRadius, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(photo.displayFilename)
                        .font(.system(size: 12))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if photo.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.pink)
                    }
                }
                Text(kindText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text(DateText.dayFormatter.string(from: photo.capturedAt))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 120, alignment: .leading)

            if showsResolution {
                Text(photo.pixelWidth > 0 && photo.pixelHeight > 0
                     ? "\(photo.pixelWidth) × \(photo.pixelHeight)" : "—")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 104, alignment: .leading)
            }

            if showsFileSize {
                Text(photo.fileSize > 0 ? formatFileSize(photo.fileSize) : "—")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 82, alignment: .trailing)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 5)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected
                      ? Color.accentColor.opacity(0.16)
                      : (isHovering ? Color.primary.opacity(0.05) : Color.clear))
                .padding(.horizontal, 10)
        }
        .background(
            GeometryReader { geo in
                Color.clear.preference(
                    key: PhotoFramePreferenceKey.self,
                    value: [photo.id: geo.frame(in: .named(PhotoMarqueeSpace.name))]
                )
            }
        )
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onDrag {
            PhotoDrag.provider(for: actionIDs)
        }
        .photoClickActions(
            single: {
                // 与网格一致：单击只负责选择，⌘ / ⇧ 单击多选，双击打开。
                if LumaPlatform.isMultiSelectModifierHeld {
                    host.handleTap(photo.id)
                } else if host.selectedIDs.contains(photo.id), host.selectedIDs.count > 1 {
                    host.setSelectionAnchor(photo.id)
                } else {
                    host.handleTap(photo.id)
                }
            },
            double: {
                host.openPhoto(photo.id, host.photoOpenMode)
            }
        )
        .contextMenu {
            host.contextMenu(photo, actionIDs)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photo.displayTitle)
        .accessibilityValue("\(kindText) · \(DateText.dayFormatter.string(from: photo.capturedAt))")
    }
}
