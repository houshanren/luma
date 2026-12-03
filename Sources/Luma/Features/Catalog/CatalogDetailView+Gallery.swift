import AppKit
import SwiftUI
import LumaContentCore
import LumaSourceKit

extension CatalogDetailView {

    /// 正文区块：去掉与顶部引子完全相同的第一段。
    /// 站点常把同一段简介同时塞进概要与正文，两处都显示就是重复。
    func articleBlocks(_ detail: CatalogDetail) -> [CatalogContentBlock] {
        let lead = heroLead(detail)
        var skippedLead = false
        return detail.blocks.filter { block in
            guard block.kind == .paragraph, !skippedLead, let lead else { return true }
            if block.text.trimmingCharacters(in: .whitespacesAndNewlines) == lead {
                skippedLead = true
                return false
            }
            return true
        }
    }

    /// 正文是否还有「上面没展示过」的内容：没有就不渲染正文区。
    func hasArticleBody(_ detail: CatalogDetail) -> Bool {
        !articleBlocks(detail).isEmpty
    }

    // MARK: - 图集

    /// 只有「有图片且没有视频」的条目才走纯图集排版；
    /// 综合站里同时带视频和图集的条目按视频排版，图集网格接在播放区下面。
    func isGalleryDetail(_ detail: CatalogDetail) -> Bool {
        detail.item.mediaKind != .video && !detail.articleImages.isEmpty && detail.episodes.isEmpty
    }

    /// 看图不再自绘浮层：交给图库查看器，缩放 / 胶片条 / 幻灯片 / 保存全部复用。
    func openGalleryViewer(_ detail: CatalogDetail, startIndex: Int = 0) {
        guard let source else { return }
        selectedGalleryIndex = startIndex
        store.openCatalogGalleryViewer(source: source, item: detail.item,
                                       detail: detail, startIndex: startIndex)
    }

    /// 图集网格：与图库一致的展示形式切换 + 缩略图缩放；点开进入图库查看器。
    /// 显示形式与缩放控件已上移到窗口工具栏，正文只留图片本身。
    func gallerySection(_ detail: CatalogDetail) -> some View {
        let images = detail.articleImages
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader("全部图片", detail: "\(images.count) 张")
            if let source {
                galleryContent(source: source, detail: detail, images: images)
                    .simultaneousGesture(galleryPinchGesture)
                    .background {
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: CatalogGalleryFrameKey.self,
                                value: geo.frame(in: .named(Self.scrollSpace)))
                        }
                    }
            }
        }
        .padding(.horizontal, 26)
    }

    /// 图集页头收缩进度：向下滚动 260pt 内从原始大小收到最小。
    var galleryHeroCollapse: CGFloat {
        min(1, max(0, -scrollOffset / 260))
    }

    /// 紧凑胶囊的交接进度：页头基本滚出视野后完成淡入。
    var galleryPinnedProgress: CGFloat {
        min(1, max(0, (-scrollOffset - 150) / 90))
    }

    /// 收缩后的吸顶标题栏：片名 + 张数 + 主操作，图片从它下面滑过。
    func galleryPinnedBar(_ detail: CatalogDetail) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.82))
                .padding(6)
                .background(LumaBrand.gradient, in: Circle())

            Text(displayTitle(detail))
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)

            Text("\(detail.articleImages.count) 张")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize()

            Spacer(minLength: 10)

            Button {
                openGalleryViewer(detail, startIndex: 0)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "viewfinder")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("开始看图")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Color.black.opacity(0.86))
                .padding(.horizontal, 11)
                .frame(height: 24)
                .background(.white, in: Capsule(style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .help("从第一张开始浏览整套图集")
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(.regularMaterial,
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .padding(.leading, 20)
        .padding(.trailing, isEmbedded ? 20 : 56)
        .padding(.top, 12)
        .opacity(galleryPinnedProgress)
        .allowsHitTesting(galleryPinnedProgress > 0.6)
    }

    var galleryAspect: ThumbnailAspect {
        ThumbnailAspect(rawValue: galleryAspectRaw) ?? .actual
    }

    /// 图集缩略图预渲染：按网格位置估算可视首行，把往下几屏的缩略图提前拉进缓存。
    /// 拖动很快时格子直接命中内存缓存，不会再出现大片空白。
    func prefetchGalleryImagesIfNeeded(force: Bool = false) {
        guard let detail = catalog.detail, isGalleryDetail(detail), let source else { return }
        guard galleryFrame.width > 1 else { return }
        let images = detail.articleImages
        guard !images.isEmpty else { return }

        let columns = CatalogGalleryGridMetrics.columnCount(for: galleryThumbSize)
        let spacing: CGFloat = 10
        let tileWidth = max(40, (galleryFrame.width - spacing * CGFloat(columns - 1))
            / CGFloat(columns))
        let tileAspect: CGFloat
        switch galleryAspect {
        case .square, .list: tileAspect = 1
        case .actual, .masonry: tileAspect = 3.0 / 4.0
        }
        let rowHeight = max(1, tileWidth / tileAspect + spacing)
        let scrolled = max(0, -galleryFrame.minY)
        let lead = max(0, Int(scrolled / rowHeight) * columns)

        // 只有可视范围明显移动（超过一列）才重新预取，避免每个滚动回调都起任务。
        guard force
                || galleryPrefetchLead < 0
                || abs(lead - galleryPrefetchLead) >= columns else { return }
        galleryPrefetchLead = lead

        let start = max(0, lead - columns * 2)
        let end = min(images.count, lead + columns * 6 + 24)
        guard start < end else { return }
        prefetchGalleryURLs((start..<end).map { galleryThumbnail(images[$0]) }, source: source)
    }

    /// 返回定位后，把目标位置附近几屏的缩略图提前取好，滚过去时不会先空白。
    func prefetchGalleryThumbnails(around index: Int, span: Int = 36) {
        guard let detail = catalog.detail, isGalleryDetail(detail), let source else { return }
        let images = detail.articleImages
        guard !images.isEmpty else { return }
        let start = max(0, index - 8)
        let end = min(images.count, start + span)
        guard start < end else { return }
        prefetchGalleryURLs((start..<end).map { galleryThumbnail(images[$0]) }, source: source)
    }

    /// 批量把缩略图读进内存 / 磁盘缓存；每张之间让出下载槽位给可见格子。
    func prefetchGalleryURLs(_ urls: [String], source: CatalogSource) {
        galleryPrefetchTask?.cancel()
        galleryPrefetchTask = Task(priority: .utility) {
            for url in urls {
                if Task.isCancelled { return }
                let key = CatalogArtworkCache.cacheKey(sourceID: source.id,
                                                       urlString: url,
                                                       quick: true)
                if CatalogArtworkMemory.shared.image(for: key) != nil { continue }
                guard let image = await CatalogArtworkCache.shared.image(source: source,
                                                                         urlString: url,
                                                                         quick: true) else { continue }
                CatalogArtworkMemory.shared.store(image, for: key)
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }

    /// 与图库一致的双指捏合缩放。
    var galleryPinchGesture: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                if galleryPinchBase == nil { galleryPinchBase = galleryThumbSize }
                guard let base = galleryPinchBase else { return }
                galleryThumbSize = min(CatalogGalleryGridMetrics.sizeRange.upperBound,
                                       max(CatalogGalleryGridMetrics.sizeRange.lowerBound,
                                           base * value.magnification))
            }
            .onEnded { _ in galleryPinchBase = nil }
    }

    @ViewBuilder
    func galleryContent(source: CatalogSource, detail: CatalogDetail,
                                images: [String]) -> some View {
        switch galleryAspect {
        case .square:
            galleryGrid(source: source, detail: detail, images: images, aspect: 1)
        case .actual:
            // 完整宽高比：格子按每张图的真实比例排，整张显示、不裁切也不补黑边。
            galleryMasonry(source: source, detail: detail, images: images, autoAspect: true)
        case .masonry:
            galleryMasonry(source: source, detail: detail, images: images)
        case .list:
            galleryList(source: source, detail: detail, images: images)
        }
    }

    func galleryGrid(source: CatalogSource, detail: CatalogDetail,
                             images: [String], aspect: CGFloat) -> some View {
        // 等宽列：默认一行 6 张，缩放时列数跟着变（与顶栏滑杆同一套换算）。
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10),
                            count: CatalogGalleryGridMetrics.columnCount(for: galleryThumbSize))
        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(Array(images.enumerated()), id: \.offset) { index, url in
                CatalogGalleryTile(source: source,
                                   thumbnailURL: galleryThumbnail(url),
                                   index: index,
                                   total: images.count,
                                   aspect: aspect,
                                   isSelected: selectedGalleryIndex == index,
                                   onOpen: { openGalleryViewer(detail, startIndex: index) },
                                   onSave: { saveArticleImage(url) })
                    .id(Self.galleryTileID(index))
            }
        }
    }

    /// 瀑布流：按列轮询分配到多列，每列高度随图片比例错落，缩放时列数跟着变。
    func galleryMasonry(source: CatalogSource, detail: CatalogDetail,
                                images: [String], autoAspect: Bool = false) -> some View {
        let columnCount = CatalogGalleryGridMetrics.columnCount(for: galleryThumbSize)
        return HStack(alignment: .top, spacing: 10) {
            ForEach(0..<columnCount, id: \.self) { column in
                LazyVStack(spacing: 10) {
                    ForEach(Array(images.enumerated())
                        .filter { $0.offset % columnCount == column },
                        id: \.offset) { index, url in
                        CatalogGalleryTile(source: source,
                                           thumbnailURL: galleryThumbnail(url),
                                           index: index,
                                           total: images.count,
                                           aspect: masonryAspect(index),
                                           autoAspect: autoAspect,
                                           isSelected: selectedGalleryIndex == index,
                                           onOpen: { openGalleryViewer(detail, startIndex: index) },
                                           onSave: { saveArticleImage(url) })
                            .id(Self.galleryTileID(index))
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// 瀑布流里交错的图片比例：竖图、方图、横图轮换，避免整列看起来像等宽网格。
    func masonryAspect(_ index: Int) -> CGFloat {
        let ratios: [CGFloat] = [3.0 / 4.0, 1.0, 4.0 / 5.0, 5.0 / 6.0]
        return ratios[index % ratios.count]
    }

    func galleryList(source: CatalogSource, detail: CatalogDetail,
                             images: [String]) -> some View {
        LazyVStack(spacing: 8) {
            ForEach(Array(images.enumerated()), id: \.offset) { index, url in
                CatalogGalleryListRow(source: source,
                                      thumbnailURL: galleryThumbnail(url),
                                      title: displayTitle(detail),
                                      index: index,
                                      total: images.count,
                                      isSelected: selectedGalleryIndex == index,
                                      onOpen: { openGalleryViewer(detail, startIndex: index) },
                                      onSave: { saveArticleImage(url) })
                    .id(Self.galleryTileID(index))
            }
        }
    }

    /// 图集说明：站点正文里的模特介绍 / 拍摄笔记，排在全部图片之后。
    func hasGalleryNotes(_ detail: CatalogDetail) -> Bool {
        articleBlocks(detail).contains { $0.kind != .image }
    }

    func galleryNotesSection(_ detail: CatalogDetail) -> some View {
        let notes = articleBlocks(detail).filter { $0.kind != .image }
        return VStack(alignment: .leading, spacing: 14) {
            sectionHeader("图集说明", detail: "\(notes.count) 段")
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(notes.enumerated()), id: \.offset) { _, block in
                    if block.kind == .heading {
                        articleHeading(block.text)
                    } else {
                        articleParagraph(block.text, isLead: false)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.028))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7)
            }
        }
        .padding(.horizontal, 26)
    }

    /// 网格用缩略图：JLiji 的缩略图与原图共用目录，只差 `thumbs/` 与扩展名。
    func galleryThumbnail(_ url: String) -> String {
        guard source?.kind == .jliji else { return url }
        return JlijiCatalogProvider.thumbnailURL(url)
    }
}


// MARK: - 图集缩略格

/// 图集里的一格：竖版照片墙，悬停浮出「查看」与保存，右键也有菜单。
struct CatalogGalleryTile: View {
    let source: CatalogSource
    let thumbnailURL: String
    let index: Int
    let total: Int
    /// 缩略格宽高比：正方形 1，竖图 3:4，瀑布流按列交错。
    var aspect: CGFloat = 3.0 / 4.0
    /// 完整宽高比模式：格子高度跟随图片真实比例，整张显示、不裁切也不补黑边。
    var autoAspect: Bool = false
    /// 正在查看的那张图：返回详情页后仍保持选中描边与角标。
    var isSelected: Bool = false
    let onOpen: () -> Void
    let onSave: () -> Void

    @State private var hovering = false
    /// 图片解码后回报的真实宽高比；未加载完之前先用 3:4 占位。
    @State private var naturalAspect: CGFloat?

    private var tileAspect: CGFloat {
        autoAspect ? (naturalAspect ?? 3.0 / 4.0) : aspect
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .aspectRatio(tileAspect, contentMode: .fit)
                .overlay {
                    CatalogArtworkImage(source: source,
                                        urlString: thumbnailURL,
                                        cornerRadius: 14,
                                        fit: autoAspect,
                                        placeholderSymbol: "photo.on.rectangle.angled",
                                        onImageSize: autoAspect ? { size in
                                            guard size.width > 1, size.height > 1 else { return }
                                            let ratio = size.width / size.height
                                            guard abs(ratio - (naturalAspect ?? 0)) > 0.01 else { return }
                                            withAnimation(.easeOut(duration: 0.18)) {
                                                naturalAspect = ratio
                                            }
                                        } : nil)
                        .opacity(hovering ? 0.92 : 1)
                }
                .overlay {
                    // 底部压暗，序号在浅色照片上也读得清。
                    LinearGradient(colors: [.clear, .clear, .black.opacity(0.4)],
                                   startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false)
                }

            Text(String(format: "%02d", index + 1))
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(.black.opacity(0.42), in: Capsule(style: .continuous))
                .padding(9)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            // 选中描边与网络资源里「正在播放」的分集卡片同一套语言。
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.9)
                                         : .white.opacity(hovering ? 0.5 : 0.08),
                              lineWidth: isSelected ? 2 : (hovering ? 1.6 : 0.7))
        }
        .overlay(alignment: .topLeading) {
            if isSelected {
                HStack(spacing: 3) {
                    Image(systemName: "eye.fill")
                        .font(.system(size: 7.5, weight: .bold))
                    Text("正在看")
                        .font(.system(size: 8.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.94), in: Capsule(style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 6, y: 2)
                .padding(9)
                .transition(.opacity)
            }
        }
        .overlay(alignment: .topTrailing) {
            if hovering {
                Button(action: onSave) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.black.opacity(0.82))
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(0.94), in: Circle())
                        .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .padding(9)
                .help("保存这一张到图库")
                .transition(.opacity)
            }
        }
        .overlay {
            if hovering {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 9, weight: .bold))
                    Text("查看")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(.black.opacity(0.5), in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(.white.opacity(0.22), lineWidth: 0.6)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture(perform: onOpen)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.14)) { hovering = inside }
        }
        .animation(.easeOut(duration: 0.16), value: hovering)
        .animation(.easeOut(duration: 0.2), value: isSelected)
        .shadow(color: .black.opacity(hovering ? 0.26 : 0.08),
                radius: hovering ? 16 : 6, y: hovering ? 7 : 2)
        .shadow(color: isSelected ? Color.accentColor.opacity(0.35) : .clear, radius: 12)
        .scaleEffect(hovering ? 1.012 : 1)
        .help("第 \(index + 1) / \(total) 张 · 点击进入沉浸看图")
        .contextMenu {
            Button("查看大图", action: onOpen)
            Button("保存到图库", action: onSave)
        }
    }
}


// MARK: - 图集列表行

/// 列表模式的图集行：缩略图 + 序号 + 保存入口，适合快速核对整套图片。
struct CatalogGalleryListRow: View {
    let source: CatalogSource
    let thumbnailURL: String
    let title: String
    let index: Int
    let total: Int
    /// 正在查看的那张图：返回详情页后仍保持选中底色与描边。
    var isSelected: Bool = false
    let onOpen: () -> Void
    let onSave: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            CatalogArtworkImage(source: source,
                                urlString: thumbnailURL,
                                cornerRadius: 8,
                                placeholderSymbol: "photo.on.rectangle.angled")
                .frame(width: 92, height: 64)
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isSelected ? Color.accentColor.opacity(0.85)
                                                 : Color.primary.opacity(0.08),
                                      lineWidth: isSelected ? 1.4 : 0.6)
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text("第 \(index + 1) / \(total) 张")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 8)

            if hovering {
                Button(action: onSave) {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help("保存这一张到图库")
                .transition(.opacity)
            }

            if isSelected {
                Text("正在看")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12), in: Capsule(style: .continuous))
                    .fixedSize()
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.quaternary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.09)
                                 : Color.primary.opacity(hovering ? 0.055 : 0.028))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.85)
                                         : Color.primary.opacity(hovering ? 0.12 : 0.06),
                              lineWidth: isSelected ? 1.4 : 0.6)
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(perform: onOpen)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.14)) { hovering = inside }
        }
        .animation(.easeOut(duration: 0.2), value: isSelected)
        .help("第 \(index + 1) / \(total) 张 · 点击进入图库查看器")
        .contextMenu {
            Button("查看大图", action: onOpen)
            Button("保存到图库", action: onSave)
        }
    }
}


// MARK: - 图集页头扇形封面

/// 详情页头的三张封面：叠成扇形，悬停时展开一点，像把一叠照片摊在桌上。
struct CatalogGalleryFan: View {
    let source: CatalogSource
    let images: [String]

    @State private var hovering = false

    private var covers: [String] { Array(images.prefix(3)) }

    var body: some View {
        ZStack {
            ForEach(Array(covers.enumerated()), id: \.offset) { index, url in
                let center = Double(covers.count - 1) / 2
                let spread = hovering ? 1.45 : 1.0
                CatalogArtworkImage(source: source, urlString: url,
                                    cornerRadius: 16, quality: .full)
                    .frame(width: 150, height: 202)
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(.white.opacity(0.4), lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.5), radius: 22, y: 12)
                    .rotationEffect(.degrees((Double(index) - center) * 8 * spread))
                    .offset(x: (Double(index) - center) * 62 * spread,
                            y: abs(Double(index) - center) * 12)
                    .zIndex(Double(index))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onHover { inside in
            withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) {
                hovering = inside
            }
        }
        .overlay(alignment: .bottom) {
            HStack(spacing: 4) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 8, weight: .bold))
                Text("\(images.count) 张原图")
                    .font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.86))
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(.black.opacity(0.46), in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.6)
            }
        }
    }
}
