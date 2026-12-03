#if os(iOS)
import SwiftUI
import LumaMobileKit

/// 单个本机相簿：点封面进来后看这一本的网格，点任意一张看大图。
struct PhoneAlbumView: View {
    let album: MobileLocalAlbum
    /// iPad 推入自己的导航栈时为 true：不再自带 `NavigationStack`，也不重复返回按钮。
    var embedded: Bool = false

    @Environment(\.phoneTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    @State private var assets: [MobileLocalAsset] = []
    @State private var loading = true
    @State private var viewer: AlbumViewerTarget?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 3), count: 3)

    var body: some View {
        PhoneEmbeddedPage(embedded: embedded) { page }
    }

    private var page: some View {
        ScrollView {
                if loading {
                    ProgressView()
                        .controlSize(.large)
                        .padding(.top, 80)
                } else if assets.isEmpty {
                    PhoneEmptyState(icon: "rectangle.stack", title: "这本相簿是空的",
                                    message: "相簿里还没有照片，去「照片」App 里加几张再来。")
                        .padding(.top, 30)
                } else {
                    LazyVGrid(columns: columns, spacing: 3) {
                        ForEach(assets) { item in
                            cell(item)
                                .onTapGesture { open(item) }
                        }
                    }
                    .padding(.horizontal, 3)
                    .padding(.bottom, 30)
                }
            }
            .background(theme.bg)
            .navigationTitle(album.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(theme.text)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Text("\(album.count) 项")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text4)
                }
            }
            .task {
                assets = MobileLocalLibrary.shared.assets(in: album)
                loading = false
            }
            .fullScreenCover(item: $viewer) { target in
                PhoneLocalViewer(assets: target.assets, startIndex: target.index)
            }
    }

    private func cell(_ item: MobileLocalAsset) -> some View {
        ZStack(alignment: .bottomLeading) {
            theme.surface2
            MobileLocalThumb(asset: item, pixel: 400)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            if item.isVideo {
                Text(timecode(item.durationMs))
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Color(red: 0.031, green: 0.039, blue: 0.055).opacity(0.5),
                                in: RoundedRectangle(cornerRadius: 5))
                    .padding(6)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func open(_ item: MobileLocalAsset) {
        guard let index = assets.firstIndex(where: { $0.id == item.id }) else { return }
        viewer = AlbumViewerTarget(assets: assets, index: index)
    }

    private func timecode(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct AlbumViewerTarget: Identifiable {
    let id = UUID()
    let assets: [MobileLocalAsset]
    let index: Int
}
#endif