import AVKit
import SwiftUI

/// 星图模块：发现 / 星图 / 影院 / 作品集 / 图集 / 人物。
/// 资料库不随安装包内置，入口由资料库是否加载决定。
struct AtlasHubView: View {
    @Environment(AtlasStore.self) private var atlas
    @Environment(LibraryStore.self) private var store

    var body: some View {
        content
            .background(LumaAmbientBackground(intensity: 0.55))
        .task { atlas.bootstrapIfNeeded() }
        .onAppear { consumePending() }
        .onChange(of: store.searchText) { _, _ in syncWindowSearch() }
        .onChange(of: store.searchScope) { _, _ in syncWindowSearch() }
        .onChange(of: atlas.pendingPersonID) { _, _ in consumePending() }
        .onChange(of: atlas.pendingWorkID) { _, _ in consumePending() }
        .onChange(of: atlas.pendingCode) { _, _ in consumePending() }
        .sheet(item: Binding(get: { atlas.focusedWork }, set: { atlas.focusedWork = $0 })) { work in
            AtlasWorkSheet(work: work)
                .environment(atlas)
        }
    }

    /// 顶栏搜索选「窗口内」时，把关键词下发给星图自己的检索（人物 / 番号 / 片名）。
    private func syncWindowSearch() {
        guard store.searchScope == .currentView else { return }
        let keyword = store.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard atlas.searchText != keyword else { return }
        atlas.searchText = keyword
    }

    @ViewBuilder
    private var content: some View {
        if !atlas.isAvailable && !atlas.isLoading {
            AtlasEmptyState(title: "还没有加载星图资料库",
                            message: "在菜单「文件 › 星图 › 加载星图资料库…」里选择 catalog.sqlite，加载成功后这里才会显示内容。",
                            symbol: "externaldrive.badge.questionmark")
        } else {
            switch atlas.mode {
            case .discover:
                AtlasDiscoverView()
            case .constellation:
                AtlasConstellationView()
            case .theater:
                AtlasTheaterView()
            case .works:
                AtlasWorksView()
            case .galleries:
                AtlasGalleriesView()
            case .people:
                AtlasArchiveView()
            case .domestic:
                AtlasDomesticView()
            }
        }
    }

    private func consumePending() {
        if let id = atlas.pendingPersonID {
            atlas.openPerson(id)
            atlas.pendingPersonID = nil
        }
        if let id = atlas.pendingWorkID {
            Task {
                if let work = await atlas.work(id: id) { atlas.focusedWork = work }
                atlas.pendingWorkID = nil
            }
        }
        if let code = atlas.pendingCode {
            Task {
                if let work = await atlas.work(code: code) {
                    atlas.focusedWork = work
                } else {
                    atlas.searchText = code
                    atlas.mode = .works
                }
                atlas.pendingCode = nil
            }
        }
    }
}

// MARK: - 作品详情弹层

struct AtlasWorkSheet: View {
    let work: AtlasWork
    @Environment(AtlasStore.self) private var atlas
    @Environment(CatalogBrowserModel.self) private var catalog
    @Environment(LibraryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var playingTrailer = false
    @State private var onlineVideos: [AtlasOnlineEntry] = []
    @State private var isLoadingOnline = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                AtlasRemoteImage(urlString: work.coverURL ?? work.thumbURL, seed: Int(work.id))
                    .frame(width: 190, height: 270)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 16, y: 8)

                VStack(alignment: .leading, spacing: 10) {
                    Text(work.title)
                        .font(.system(size: 17, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Text(work.dvdID)
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                        if let date = work.releaseDate {
                            Text(AtlasLook.shortDate(date))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let series = work.series, !series.isEmpty {
                        Label(series, systemImage: "rectangle.stack")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if let label = work.label, !label.isEmpty {
                        Label(label, systemImage: "building.2")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    if !work.genres.isEmpty {
                        FlowChips(items: work.genres.prefix(8).map { $0 })
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 10) {
                        if work.trailerURL != nil {
                            Button {
                                playingTrailer = true
                            } label: {
                                Label("播放试看", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Button("关闭") { dismiss() }
                            .buttonStyle(.bordered)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(20)

            if !work.samples.isEmpty {
                Divider().opacity(0.2)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(work.samples, id: \.self) { url in
                            AtlasRemoteImage(urlString: url, seed: url.count)
                                .frame(width: 150, height: 84)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
            }

            if isLoadingOnline || !onlineVideos.isEmpty {
                Divider().opacity(0.2)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "safari")
                            .font(.system(size: 10))
                        Text("在线资源")
                            .font(.system(size: 11, weight: .semibold))
                        if isLoadingOnline {
                            ProgressView().controlSize(.mini)
                        }
                        Spacer()
                        if !onlineVideos.isEmpty {
                            Text("\(onlineVideos.count) 条")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    if !onlineVideos.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(onlineVideos) { entry in
                                    AtlasOnlineCard(entry: entry,
                                                    source: catalog.sources.first { $0.id == entry.sourceID },
                                                    width: 108) {
                                        open(entry)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
        }
        .frame(width: 680)
        .background(LumaAmbientBackground(intensity: 0.35))
        .task(id: work.dvdID) { await loadOnline() }
        .sheet(isPresented: $playingTrailer) {
            if let urlString = work.trailerURL, let url = URL(string: urlString) {
                AtlasTrailerPlayer(url: url)
            }
        }
    }

    private func loadOnline() async {
        guard AtlasCatalogPaths.isLoaded else { return }
        isLoadingOnline = true
        await AtlasOnlineStore.shared.load(work.dvdID, catalog: catalog)
        onlineVideos = Array(AtlasOnlineStore.shared.videos.prefix(12))
        isLoadingOnline = false
    }

    private func open(_ entry: AtlasOnlineEntry) {
        dismiss()
        catalog.pendingInlineItem = entry.item
        catalog.focus(entry.sourceID)
        store.navigate(to: .catalogSource(entry.sourceID))
    }
}

struct FlowChips: View {
    let items: [String]

    var body: some View {
        FlowLayout(spacing: 5, lineSpacing: 5) {
            ForEach(items, id: \.self) { item in
                Text(item)
                    .font(.system(size: 10))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct AtlasTrailerPlayer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer

    init(url: URL) {
        self.url = url
        _player = State(initialValue: AVPlayer(url: url))
    }

    var body: some View {
        VStack(spacing: 0) {
            VideoPlayer(player: player)
                .frame(width: 720, height: 405)
            HStack {
                Spacer()
                Button("关闭") {
                    player.pause()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .onAppear { player.play() }
        .onDisappear { player.pause() }
    }
}

/// 极简流式布局：标签自动换行，避免每个页面各写一份。
struct FlowLayout: Layout {
    var spacing: CGFloat = 5
    var lineSpacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
