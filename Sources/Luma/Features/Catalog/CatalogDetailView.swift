import AppKit
import SwiftUI
import LumaContentCore
import LumaSourceKit

/// 详情页正文的滚动偏移：图集页头用它做「向下滚动时收缩」。

/// 资源详情：剧集是第一信息，进入后直接能选某一集播放。
///
/// 版式参考流媒体的「详情页」：封面模糊成背景，前景是海报 + 标题 + 主操作，
/// 下方是分集选集区；长剧按每 50 集分段，避免一屏铺开几百个数字。
struct CatalogDetailView: View {
    let item: CatalogItem
    /// 非空表示嵌在频道页里显示（不再弹窗）：点返回就回到频道列表。
    var onClose: (() -> Void)? = nil

    @Environment(CatalogBrowserModel.self) var catalog
    @Environment(LibraryStore.self) var store
    @Environment(\.dismiss) var dismiss

    var isEmbedded: Bool { onClose != nil }

    /// 每段展示多少集。
    @State var rangeIndex = 0
    @State var didAlignRange = false
    /// 图集展示形式与缩略图尺寸：与图库一致，可切换正方形 / 完整宽高比 / 瀑布流 / 列表，并可放大缩小。
    @AppStorage("catalog.galleryAspect") var galleryAspectRaw = ThumbnailAspect.actual.rawValue
    @AppStorage("catalog.galleryThumbSize") var galleryThumbSize = CatalogGalleryGridMetrics.defaultThumbSize
    /// 捏合缩放时的起始尺寸。
    @State var galleryPinchBase: Double?
    /// 详情页正文滚动偏移：图集页头据此在向下滚动时收缩变小。
    @State var scrollOffset: CGFloat = 0
    /// 图集网格在滚动坐标系里的位置：据此估算可见首行，提前预取缩略图。
    @State var galleryFrame: CGRect = .zero
    @State var galleryPrefetchTask: Task<Void, Never>?
    @State var galleryPrefetchLead = -1
    /// 最近在查看器里看的那张图：返回详情页后，网格里给它保留选中效果。
    @State var selectedGalleryIndex: Int?
    /// 新建片单：先让用户取名，再创建并加入当前作品。
    @State var showsNewPlaylistPrompt = false
    @State var newPlaylistName = ""
    /// 封面主色：详情页底图会带一点作品本身的色调。
    @State var heroTint: Color?
    /// 点详情里的女优 / 片商名字：打开跨源档案。
    /// 状态放在模型里：工具栏返回按钮要先退回详情页。
    var personTarget: CatalogDetailPersonTarget? { catalog.detailPersonTarget }

    /// 人物与机构识别结果：只在详情变化时算一次。
    /// 以前直接在 body 里调 `personMatches`：滚动一帧就重扫一遍上万条词典，
    /// 打开图集详情时整页会被解析卡住。
    @State var personMatches: [PersonMatch] = []
    @State var personCode: String?
    @State var personMatchKey = ""

    func openPerson(_ name: String, role: String) {
        catalog.detailPersonTarget = CatalogDetailPersonTarget(name: name, role: role)
    }

    func closePerson() {
        withAnimation(.easeOut(duration: 0.18)) {
            catalog.detailPersonTarget = nil
        }
    }

    static let rangeSize = 50
    /// 滚动偏移采样的命名坐标系。
    static let scrollSpace = "catalog-detail-scroll"
    /// 滚动到正文的锚点。
    static let articleAnchor = "catalog-article"
    static let factsAnchor = "catalog-facts"
    static let episodeAnchor = "catalog-episodes"

    /// 图集格子的滚动锚点：从查看器返回时用它把详情页定位到对应图片。
    static func galleryTileID(_ index: Int) -> String { "catalog-gallery-\(index)" }

    var source: CatalogSource? { catalog.selectedSource }
    /// 人物识别结果的归属：换了详情就丢弃上一部作品的结果，避免串台。
    var detailPersonKey: String {
        guard let detail = catalog.detail else { return "" }
        return "\(source?.id.uuidString ?? "-")|\(detail.item.id)"
    }
    var currentPersonMatches: [PersonMatch] {
        personMatchKey == detailPersonKey ? personMatches : []
    }
    var currentPersonCode: String? {
        personMatchKey == detailPersonKey ? personCode : nil
    }
    var progress: CatalogProgress? {
        guard let source else { return nil }
        return catalog.progress(sourceID: source.id, itemID: item.id)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            LumaAmbientBackground(intensity: 0.9)

            Group {
                if let detail = catalog.detail {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 22) {
                                if isGalleryDetail(detail) {
                                    // 页头留在正文流里：滚轮与点击的命中范围和普通内容一致，
                                    // 不会像浮层那样挡住下面的图片。向下滚时它按滚动距离缩小淡出，
                                    // 顶部只留一条紧凑胶囊（galleryPinnedBar）。
                                    galleryHero(detail)
                                        .scaleEffect(1 - 0.16 * galleryHeroCollapse, anchor: .top)
                                        .opacity(1 - 0.7 * galleryHeroCollapse)
                                    // 图集是这一页的主体：全部图片紧跟页头，先看图再看资料。
                                    gallerySection(detail)
                                        .id(Self.articleAnchor)
                                    if !infoFacts(detail).isEmpty {
                                        factsSection(detail)
                                            .id(Self.factsAnchor)
                                    }
                                    if !detail.tags.isEmpty { tagsSection(detail) }
                                    let people = currentPersonMatches
                                    if !people.isEmpty {
                                        peopleSection(people, code: currentPersonCode)
                                    }
                                    if hasGalleryNotes(detail) {
                                        galleryNotesSection(detail)
                                    }
                                } else {
                                    hero(detail) {
                                        withAnimation(.easeInOut(duration: 0.32)) {
                                            proxy.scrollTo(Self.articleAnchor, anchor: .top)
                                        }
                                    }
                                    chapterBar(proxy: proxy, detail: detail)
                                        .padding(.top, -8)
                                    // 女优 / 片商已经由下面的「人物与机构」统一展示，
                                    // 详情里不再重复铺一遍同样的名字。
                                    if !infoFacts(detail).isEmpty {
                                        factsSection(detail)
                                            .id(Self.factsAnchor)
                                    }
                                    if !detail.tags.isEmpty {
                                        tagsSection(detail)
                                    }
                                    let people = currentPersonMatches
                                    if !people.isEmpty {
                                        peopleSection(people, code: currentPersonCode)
                                    }
                                    if detail.isCollection, !detail.episodes.isEmpty {
                                        collectionSection(detail).id(Self.episodeAnchor)
                                    } else if !detail.episodes.isEmpty {
                                        episodeSection(detail).id(Self.episodeAnchor)
                                    } else if detail.item.mediaKind == .video {
                                        CatalogVideoLockedSection(detail: detail, source: source)
                                    }
                                    if hasArticleBody(detail) {
                                        // 综合站的混合条目：上面是播放器，下面是整套图片。
                                        if !detail.articleImages.isEmpty {
                                            gallerySection(detail).id(Self.articleAnchor)
                                        } else {
                                            articleSection(detail).id(Self.articleAnchor)
                                        }
                                    }
                                }
                                if detail.episodes.isEmpty, !detail.hasArticle,
                                   detail.item.mediaKind != .video {
                                    emptyContentNote
                                }
                            }
                            .padding(.bottom, 44)
                            .background(alignment: .top) {
                                // 只用来读滚动偏移：不参与布局，也不影响正文高度。
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: CatalogDetailScrollKey.self,
                                        value: geo.frame(in: .named(Self.scrollSpace)).minY
                                    )
                                }
                            }
                        }
                        .coordinateSpace(name: Self.scrollSpace)
                        .onPreferenceChange(CatalogDetailScrollKey.self) { value in
                            scrollOffset = value
                        }
                        // 图集网格位置变化（首次布局 / 滚动 / 缩放）时重新估算可视范围。
                        .onPreferenceChange(CatalogGalleryFrameKey.self) { frame in
                            galleryFrame = frame
                            prefetchGalleryImagesIfNeeded()
                        }
                        // 从图集查看器返回：选中刚才看的那张图，并滚到它的位置。
                        .onChange(of: store.catalogGalleryReturnRequest) { _, request in
                            guard let request else { return }
                            withAnimation(.easeOut(duration: 0.2)) {
                                selectedGalleryIndex = request.index
                            }
                            // 目标位置附近的缩略图先预渲染，滚过去时不是一排空白。
                            prefetchGalleryThumbnails(around: request.index)
                            Task { @MainActor in
                                // 等查看器退场与网格重新布局，再定位到目标格子。
                                try? await Task.sleep(nanoseconds: 180_000_000)
                                withAnimation(.easeInOut(duration: 0.28)) {
                                    proxy.scrollTo(Self.galleryTileID(request.index), anchor: .center)
                                }
                            }
                        }
                        .scrollIndicators(.automatic)
                    }
                } else if let error = catalog.detailError {
                    errorState(error)
                } else {
                    loadingState
                }
            }

            // 图集滚动后只剩顶部一条紧凑胶囊：浮层里没有大块卡片，
            // 不会遮挡下面图片的点击与滚轮。
            if let detail = catalog.detail, isGalleryDetail(detail) {
                galleryPinnedBar(detail)
                    .frame(maxWidth: .infinity, alignment: .top)
            }

            if !isEmbedded {
                closeButton
                    .padding(18)
            }
        }
        // 女优 / 片商档案不再弹窗：直接盖在详情上；返回统一走窗口工具栏最左侧。
        .overlay {
            if let target = personTarget, let source {
                CatalogPersonProfileView(name: target.name,
                                         role: target.role,
                                         sourceID: source.id,
                                         onClose: closePerson,
                                         backTitle: "返回详情",
                                         showsInlineBack: false)
                    .environment(catalog)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: personTarget?.id)
        .frame(width: isEmbedded ? nil : 980, height: isEmbedded ? nil : 800)
        .onAppear {
            catalog.loadDetail(item: item)
            // 详情可能来自缓存，此时 onChange 不会触发，这里补一次定位。
            alignRangeToProgress()
        }
        .onChange(of: catalog.detail?.item.id) { _, _ in
            alignRangeToProgress()
            // 换了一部作品：上一套图集的选中位置与预取进度都不再适用。
            selectedGalleryIndex = nil
            galleryPrefetchLead = -1
            galleryFrame = .zero
        }
        // 人物与机构识别：详情出现后在后台算一次，滚动与图片回填都不会再触发词典扫描。
        .task(id: detailPersonKey) {
            await refreshPersonMatches()
        }
        // 离开详情时把叠加的档案一起收起，下次打开别的条目不会残留上一页。
        .onDisappear {
            catalog.detailPersonTarget = nil
            galleryPrefetchTask?.cancel()
        }
        .alert("新建片单", isPresented: $showsNewPlaylistPrompt) {
            TextField("片单名称", text: $newPlaylistName)
            Button("创建并加入") { createPlaylistAndAdd() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("给新片单取个名字，创建后会把当前作品加进去。")
        }
    }

    /// 按用户输入的名字创建片单，并把当前作品加进去。
    func createPlaylistAndAdd() {
        guard let source else { return }
        let trimmed = newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "片单 \(catalog.playlists.count + 1)" : trimmed
        let id = catalog.createPlaylist(name: name)
        catalog.addToPlaylist(id, source: source, item: item)
        newPlaylistName = ""
    }

    var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(.black.opacity(0.32), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .help("关闭")
        .accessibilityLabel("关闭")
    }

    // MARK: - 头部

    /// 图集页头：扇形封面 + 标题 + 主操作。没有播放按钮，
    /// 第一动作是「开始看图」，第二动作是「全部保存到图库」。
    /// 向下滚动时整块页头收缩变小，把屏幕让给图片（0 = 原始，1 = 最小）。

    func hero(_ detail: CatalogDetail,
                      onReadArticle: @escaping () -> Void) -> some View {
        // 用 background 铺模糊封面：内容尺寸完全由海报与文字决定，
        // 不会被无限伸展的背景撑高、把正文挤出可视区域。
        HStack(alignment: .bottom, spacing: 22) {
            if showsPoster {
                poster(detail)
            }
            info(detail, onReadArticle: onReadArticle)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { backdrop(detail) }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.24), radius: 22, y: 10)
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    /// 章节导航：长剧集和长文不用一路滚，像翻目录一样跳过去。
    func chapterBar(proxy: ScrollViewProxy, detail: CatalogDetail) -> some View {
        let blocks = articleBlocks(detail)
        let articleCount = detail.articleImages.isEmpty
            ? blocks.filter { $0.kind == .paragraph }.count
            : detail.articleImages.count
        return HStack(spacing: 8) {
            if !infoFacts(detail).isEmpty {
                chapterButton("详情", symbol: "list.bullet.rectangle",
                              count: infoFacts(detail).count) {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo(Self.factsAnchor, anchor: .top)
                    }
                }
            }
            if !detail.episodes.isEmpty {
                chapterButton(detail.isCollection ? "合集" : "选集",
                              symbol: "rectangle.stack",
                              count: detail.episodes.count) {
                    withAnimation(.easeInOut(duration: 0.3)) {
                        proxy.scrollTo(Self.episodeAnchor, anchor: .top)
                    }
                }
            }
            if hasArticleBody(detail) {
                if isGalleryDetail(detail) {
                    chapterButton("图集", symbol: "photo.on.rectangle.angled", count: articleCount) {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            proxy.scrollTo(Self.articleAnchor, anchor: .top)
                        }
                    }
                } else {
                    chapterButton("正文", symbol: "text.alignleft", count: articleCount) {
                        withAnimation(.easeInOut(duration: 0.3)) {
                            proxy.scrollTo(Self.articleAnchor, anchor: .top)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 26)
    }

    func chapterButton(_ title: String, symbol: String, count: Int,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                Text("\(count)")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Color.primary.opacity(0.05), in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.6)
            }
        }
        .buttonStyle(.plain)
    }

    /// 横版封面（网页源）没有再摆一张竖海报的必要：模糊底图已经是封面本身。
    var showsPoster: Bool {
        (source?.posterRatio ?? 2.0 / 3.0) <= 1.2
    }

    /// 模糊封面 + 暗色渐变：只做底，不参与布局；文字始终落在深色底上。
    /// 再叠一层从封面提取的主色，让每部作品的详情页都有自己的氛围。
    func backdrop(_ detail: CatalogDetail) -> some View {
        ZStack {
            if let source {
                CatalogArtworkImage(source: source, urlString: coverURL(detail), cornerRadius: 0,
                                    quality: .full)
                    .scaleEffect(1.08)
                    .blur(radius: 30)
            }
            if let heroTint {
                LinearGradient(colors: [heroTint.opacity(0.55),
                                        heroTint.opacity(0.20),
                                        .black.opacity(0.72),
                                        .black.opacity(0.86)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            } else {
                LinearGradient(colors: [.black.opacity(0.52),
                                        .black.opacity(0.66),
                                        .black.opacity(0.82)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .clipped()
        // 纯装饰：模糊封面在 scaleEffect + blur 之后，命中区域会远大于卡片本身
        // （SwiftUI 的裁剪只影响绘制，不影响命中），不关掉会挡住下面整片内容的点击与滚轮。
        .allowsHitTesting(false)
        .task(id: coverURL(detail)) {
            guard let source else { return }
            heroTint = await CatalogPalette.color(source: source, urlString: coverURL(detail))
        }
    }

    func poster(_ detail: CatalogDetail) -> some View {
        Group {
            if let source {
                CatalogArtworkImage(source: source, urlString: coverURL(detail), cornerRadius: 14,
                                    quality: .full)
                    .frame(width: 158, height: 237)
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(.white.opacity(0.24), lineWidth: 0.8)
                    }
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
                    .contextMenu {
                        Button {
                            saveArticleImage(coverURL(detail))
                        } label: {
                            Label("保存封面到图库", systemImage: "square.and.arrow.down")
                        }
                    }
            }
        }
    }

    func info(_ detail: CatalogDetail,
                      onReadArticle: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(displayTitle(detail))
                .font(.system(size: 27, weight: .semibold))
                .tracking(0.3)
                .foregroundStyle(.white)
                .lineLimit(2)
                .shadow(color: .black.opacity(0.35), radius: 12, y: 2)

            HStack(spacing: 7) {
                if detail.isCollection {
                    metaChip("合集 · \(detail.collectionTotal ?? detail.episodes.count) 部")
                } else if detail.episodes.isEmpty, detail.hasArticle {
                    metaChip("图文 · \(detail.articleImages.count) 张图")
                } else if source?.kind.isComprehensiveSite == true {
                    metaChip(detail.episodes.isEmpty ? "视频 · VIP 专享" : "视频 · \(detail.episodes.count) 段")
                } else {
                    metaChip("共 \(detail.episodes.count) 集")
                }
                if !item.remark.isEmpty, !detail.isCollection {
                    metaChip(item.remark)
                }
                if let source {
                    metaChip(source.host, monospaced: true)
                }
            }

            // 一段「引子」：有正文时先把故事的第一句摆出来，详情页不再是干巴巴的字段。
            // 正文只有这一段的条目（常见于纯介绍页）直接在这里展开，下面不再重复一遍。
            if let lead = heroLead(detail) {
                Text(lead)
                    .font(.system(size: 11.5))
                    .lineSpacing(3)
                    .foregroundStyle(.white.opacity(0.74))
                    .lineLimit(hasArticleBody(detail) ? 2 : 8)
                    .frame(maxWidth: 560, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let progress {
                progressRow(progress, detail: detail)
            }

            Spacer(minLength: 6)

            HStack(spacing: 10) {
                if detail.episodes.isEmpty {
                    Button(action: onReadArticle) {
                        HStack(spacing: 7) {
                            Image(systemName: isGalleryDetail(detail)
                                  ? "photo.on.rectangle.angled"
                                  : (detail.item.mediaKind == .video ? "play.slash.fill" : "text.below.photo"))
                                .font(.system(size: 11, weight: .bold))
                            Text(detail.hasArticle
                                 ? (isGalleryDetail(detail) ? "查看图集" : "阅读全文")
                                 : (detail.item.mediaKind == .video ? "会员专享" : "暂无正文"))
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.black.opacity(0.86))
                        .padding(.horizontal, 18)
                        .frame(height: 34)
                        .background(.white.opacity(hasArticleBody(detail) ? 1 : 0.55),
                                    in: Capsule(style: .continuous))
                        .shadow(color: .black.opacity(hasArticleBody(detail) ? 0.35 : 0),
                                radius: 14, y: 4)
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasArticleBody(detail))
                    .keyboardShortcut(.defaultAction)
                } else {
                    Button {
                        play(resumeEpisode(detail), detail: detail)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text(resumeTitle(detail))
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.black.opacity(0.86))
                        .padding(.horizontal, 18)
                        .frame(height: 34)
                        .background(.white, in: Capsule(style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 4)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                }

                heroButton(isFavorite ? "已在稍后看" : "稍后看",
                           icon: isFavorite ? "bookmark.fill" : "bookmark",
                           active: isFavorite) {
                    toggleFavorite(detail)
                }

                // 视频条目也可能带图文介绍：单独给一个入口，不用滚到底才知道。
                if !detail.episodes.isEmpty, hasArticleBody(detail) {
                    heroButton("读正文", icon: "text.alignleft", active: false) {
                        onReadArticle()
                    }
                }

                // 跨源片单：直接在这里把当前作品收进任意一份片单。
                Menu {
                    ForEach(catalog.playlists) { playlist in
                        Button {
                            guard let source else { return }
                            catalog.addToPlaylist(playlist.id, source: source, item: detail.item)
                        } label: {
                            if let source,
                               catalog.isInPlaylist(playlist.id, sourceID: source.id,
                                                    itemID: detail.item.id) {
                                Label(playlist.name, systemImage: "checkmark")
                            } else {
                                Text(playlist.name)
                            }
                        }
                    }
                    if !catalog.playlists.isEmpty { Divider() }
                    Button("新建片单并加入…") {
                        guard source != nil else { return }
                        newPlaylistName = "片单 \(catalog.playlists.count + 1)"
                        showsNewPlaylistPrompt = true
                    }
                } label: {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 34, height: 34)
                        .background(.white.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 34)
                .help("加入片单")

                // 同一部作品可能也被星图资料库收录：拿标题里的番号反查一次。
                if AtlasCatalogLibrary.shared.isLoaded,
                   let code = CatalogNameParser.titleMetadata(detail.item.title).code {
                    heroIconButton("sparkles") {
                        AtlasStore.shared.pendingCode = code
                        store.navigate(to: .atlas)
                    }
                    .help("在拾光星图中查看 \(code)")
                }

                heroIconButton("arrow.up.right.square") {
                    guard let source, let url = URL(string: source.baseURL) else { return }
                    NSWorkspace.shared.open(url)
                }
                .help("打开源页面")

                heroIconButton("arrow.clockwise") {
                    catalog.loadDetail(item: item, force: true)
                }
                .help("重新解析分集")

                if catalog.isLoadingDetail {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func progressRow(_ progress: CatalogProgress, detail: CatalogDetail) -> some View {
        let label: String = {
            if let name = detail.episodes.first(where: { $0.index == progress.episode })?.name,
               !name.isEmpty {
                return name
            }
            return detail.isCollection ? "第 \(progress.episode) 部" : "第 \(progress.episode) 集"
        }()
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 9.5, weight: .semibold))
                Text("上次看到：\(label) · \(catalogTimeText(progress.seconds))")
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.82))

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule().fill(LumaBrand.amber)
                        .frame(width: max(2, proxy.size.width * progress.fraction))
                }
            }
            .frame(width: 190, height: 3)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.6)
        }
    }

    func metaChip(_ text: String, monospaced: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium,
                          design: monospaced ? .monospaced : .default))
            .foregroundStyle(.white.opacity(0.86))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(.white.opacity(0.14), in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.5)
            }
    }

    func heroButton(_ title: String, icon: String, active: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(active ? LumaBrand.amber : .white.opacity(0.92))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(.white.opacity(active ? 0.18 : 0.12), in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(active ? LumaBrand.amber.opacity(0.55) : .white.opacity(0.14),
                                  lineWidth: 0.7)
            }
        }
        .buttonStyle(.plain)
    }

    func heroIconButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.12), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 详情信息

    /// 哪些字段可以点进人物档案。
}
