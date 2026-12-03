import AppKit
import SwiftUI
import LumaContentCore
import LumaSourceKit

extension CatalogDetailView {
    func galleryHero(_ detail: CatalogDetail) -> some View {
        let images = detail.articleImages
        let model = detail.facts.first(where: { $0.label == "模特" })?.value
        let category = detail.facts.first(where: { $0.label == "分类" })?.value
        let collapse = galleryHeroCollapse
        return HStack(alignment: .center, spacing: 24 - 10 * collapse) {
            VStack(alignment: .leading, spacing: 12 - 5 * collapse) {
                HStack(spacing: 7) {
                    HStack(spacing: 4) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 9, weight: .bold))
                        Text("图集")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(Color.black.opacity(0.82))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(LumaBrand.gradient, in: Capsule(style: .continuous))

                    metaChip("\(images.count) 张原图")
                    if let model { metaChip(model) }
                    if let category { metaChip(category) }
                    ForEach(detail.tags.filter { $0 != model && $0 != category }.prefix(4),
                            id: \.self) { tag in
                        metaChip(tag)
                    }
                    if let source { metaChip(source.host, monospaced: true) }
                }

                Text(displayTitle(detail))
                    .font(.system(size: 27 - 5 * collapse, weight: .semibold))
                    .tracking(0.3)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 2)

                if let lead = heroLead(detail) {
                    Text(lead)
                        .font(.system(size: 11.5))
                        .lineSpacing(3)
                        .foregroundStyle(.white.opacity(0.74 - 0.5 * collapse))
                        .lineLimit(2)
                        .frame(maxWidth: 560, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(1 - collapse)
                }

                Text("双击放大 · ← → 翻页 · 右键保存单张")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.42))
                    .opacity(max(0, 1 - collapse * 1.6))

                Spacer(minLength: 8)

                HStack(spacing: 10) {
                    Button {
                        openGalleryViewer(detail, startIndex: 0)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "viewfinder")
                                .font(.system(size: 11, weight: .bold))
                            Text("开始看图")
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
                    .help("从第一张开始浏览整套图集")

                    gallerySaveAllButton(detail, dark: true)

                    heroButton(isFavorite ? "已在稍后看" : "稍后看",
                               icon: isFavorite ? "bookmark.fill" : "bookmark",
                               active: isFavorite) {
                        toggleFavorite(detail)
                    }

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

                    heroIconButton("arrow.up.right.square") {
                        guard let source, let url = URL(string: source.baseURL) else { return }
                        NSWorkspace.shared.open(url)
                    }
                    .help("打开源页面")

                    heroIconButton("arrow.clockwise") {
                        catalog.loadDetail(item: item, force: true)
                    }
                    .help("重新解析图集")

                    if catalog.isLoadingDetail {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.white)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let source {
                CatalogGalleryFan(source: source, images: images)
                    .frame(width: 330 - 110 * collapse, height: 238 - 105 * collapse)
            }
        }
        .padding(26 - 9 * collapse)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { backdrop(detail) }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.26), radius: 22, y: 10)
        .padding(.horizontal, 20)
        .padding(.top, 14)
    }

    /// 「全部保存到图库」：显示下载进度；保存期间禁用，避免重复点。
    /// `dark` 用于压在图片页头上，普通白色页面用默认的语义色。
    func gallerySaveAllButton(_ detail: CatalogDetail,
                                      dark: Bool = false) -> some View {
        let save = catalog.gallerySave
        let isSaving = save?.itemID == detail.item.id
        return Button {
            guard let source else { return }
            store.saveCatalogGalleryToLibrary(source: source, item: detail.item)
        } label: {
            HStack(spacing: 6) {
                if isSaving {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(dark ? .white : Color.accentColor)
                } else {
                    Image(systemName: "square.and.arrow.down.on.square")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(isSaving
                     ? "保存中 \(save?.completed ?? 0)/\(save?.total ?? 0)"
                     : "全部保存")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(dark ? Color.white.opacity(0.94) : Color.primary.opacity(0.88))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(dark ? AnyShapeStyle(Color.white.opacity(0.16))
                             : AnyShapeStyle(Color.primary.opacity(0.06)),
                        in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(dark ? Color.white.opacity(0.22) : Color.primary.opacity(0.12),
                                  lineWidth: 0.7)
            }
        }
        .buttonStyle(.plain)
        .disabled(isSaving || catalog.gallerySave != nil)
        .help("把这一整套原图保存到本地图库")
    }
}
