#if os(iOS)
import SwiftUI
import LumaDomain
import LumaRemoteClient
import LumaMobileKit

/// iPad 相簿页：主机相簿（带数量与封面）+ 本机相簿。
/// 主机相簿点开就是按相簿 scope 分页，数量与这里显示的一致。
struct PadAlbumsView: View {
    let model: MobileHostModel
    var onOpen: (HostAssetSummary) -> Void = { _ in }
    var onOpenList: (([HostAssetSummary], Int) -> Void)?

    @Environment(\.phoneTheme) private var theme
    @State private var local = MobileLocalLibrary.shared
    @State private var catalog = HostLibraryCatalog.shared

    private let columns = [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 16)]

    private var hostAlbums: [HostAlbumNode] {
        catalog.albums.filter { !$0.isFolder }
    }

    private var hostFolders: [HostAlbumNode] {
        catalog.albums.filter(\.isFolder)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.stage == .ready && !catalog.albums.isEmpty {
                    section("主机相簿", count: hostAlbums.count) {
                        ForEach(hostAlbums) { album in
                            NavigationLink {
                                HostScopedLibraryView(model: model,
                                                      scopeKey: album.id,
                                                      title: album.name,
                                                      search: "",
                                                      onOpen: onOpen,
                                                      onOpenList: onOpenList)
                            } label: {
                                hostCard(album)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !hostFolders.isEmpty {
                        section("主机文件夹", count: hostFolders.count) {
                            ForEach(hostFolders) { folder in
                                NavigationLink {
                                    HostScopedLibraryView(model: model,
                                                          scopeKey: folder.id,
                                                          title: folder.name,
                                                          search: "",
                                                          onOpen: onOpen,
                                                          onOpenList: onOpenList)
                                } label: {
                                    folderCard(folder)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                localSection
            }
            .padding(22)
        }
        .background(theme.bg)
        .task {
            await catalog.loadAlbums(client: model.client)
            await local.prepare()
            MobileWidgetFeedScheduler.refresh(model: model, after: 12)
        }
    }

    @ViewBuilder
    private var localSection: some View {
        if !local.access.canRead && local.access != .unknown {
            notice("还没有访问照片的权限",
                   detail: "到「设置 › 隐私与安全 › 照片」里允许拾光读取，本机相簿才会出现在这里。")
        } else if local.albums.isEmpty {
            // 主机相簿已经铺满，本机空态不打扰。
            if catalog.albums.isEmpty {
                notice(local.isLoadingAlbums ? "正在读取相簿…" : "还没有相簿",
                       detail: "主机与本机「照片」App 里的相簿都会出现在这里。")
            }
        } else {
            section("本机相簿", count: local.albums.count) {
                ForEach(local.albums) { album in
                    NavigationLink {
                        PhoneAlbumView(album: album, embedded: true)
                    } label: {
                        localCard(album)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, count: Int,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text("\(count)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.text4)
                Spacer()
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                content()
            }
        }
    }

    private func hostCard(_ album: HostAlbumNode) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    HostAlbumCover(client: model.client, coverID: album.coverID)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(MobileTokens.Color.line, lineWidth: 0.5)
                }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(album.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(album.count)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.text4)
            }
        }
    }

    private func folderCard(_ folder: HostAlbumNode) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill")
                .font(.system(size: 16))
                .foregroundStyle(theme.accent)
                .frame(width: 34, height: 34)
                .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(folder.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Text("\(folder.count) 项")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.text4)
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 12)
        .frame(height: 58)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11).stroke(MobileTokens.Color.line, lineWidth: 0.5)
        }
    }

    private func localCard(_ album: MobileLocalAlbum) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            cover(album)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(MobileTokens.Color.line, lineWidth: 0.5)
                }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(album.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(album.count)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.text4)
            }
        }
    }

    @ViewBuilder
    private func cover(_ album: MobileLocalAlbum) -> some View {
        if album.preview.count >= 2 {
            // 两张以上拼 2×2，和系统相簿的封面一致；不够四张就补底色。
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 2),
                                GridItem(.flexible(), spacing: 2)], spacing: 2) {
                ForEach(0..<4, id: \.self) { index in
                    if index < album.preview.count {
                        MobileLocalThumb(asset: album.preview[index], pixel: 320)
                            .frame(maxWidth: .infinity)
                            .aspectRatio(1, contentMode: .fill)
                            .clipped()
                    } else {
                        theme.surface2.aspectRatio(1, contentMode: .fill)
                    }
                }
            }
        } else if let first = album.preview.first {
            MobileLocalThumb(asset: first, pixel: 480)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        } else {
            ZStack {
                theme.surface2
                Image(systemName: "rectangle.stack")
                    .font(.system(size: 22))
                    .foregroundStyle(theme.text4)
            }
        }
    }

    private func notice(_ title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.stack")
                .font(.system(size: 34))
                .foregroundStyle(theme.text4)
            Text(title).font(.system(size: 13.5, weight: .semibold))
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
    }
}

/// 主机相簿封面：只取一张缩略图，取不到就留底色。
private struct HostAlbumCover: View {
    let client: HostClient?
    let coverID: String?

    @State private var image: Image?

    var body: some View {
        ZStack {
            MobileTokens.Color.surface2
            if let image {
                GeometryReader { geo in
                    image.resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            } else {
                Image(systemName: "rectangle.stack")
                    .font(.system(size: 20))
                    .foregroundStyle(MobileTokens.Color.text4)
            }
        }
        .task(id: coverID) {
            guard let coverID, let client else { return }
            if let data = try? await client.thumbnail(id: coverID, pixel: 360),
               let decoded = MobileImage.decode(data) {
                image = decoded
            }
        }
    }
}
#endif