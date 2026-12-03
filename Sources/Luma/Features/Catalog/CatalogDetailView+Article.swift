import AppKit
import SwiftUI
import LumaContentCore
import LumaSourceKit

extension CatalogDetailView {

    // MARK: - 图文内容

    /// 正文：像杂志内页一样排长文——阅读卡片、引子段、章节标题、配图与收尾。
    /// 每张图各占一整行，宽度与正文列一致，不做并排缩略图。
    func articleSection(_ detail: CatalogDetail) -> some View {
        // 顶部引子已经展示过同一段，这里从第二段开始，避免正文开头重复一遍。
        let blocks = articleBlocks(detail)
        let leadIndex = blocks.firstIndex(where: { $0.kind == .paragraph })
        let imageCount = detail.articleImages.count

        let card = VStack(alignment: .leading, spacing: 24) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                switch block.kind {
                case .heading:
                    readingColumn { articleHeading(block.text) }
                case .paragraph:
                    readingColumn {
                        articleParagraph(block.text, isLead: index == leadIndex)
                    }
                case .image:
                    articleImage(block.text, detail: detail)
                }
            }
            readingColumn { endMark }
        }
        .padding(.horizontal, 40)
        .padding(.vertical, 34)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.primary.opacity(0.028))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7)
        }

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                sectionHeader("正文", detail: imageCount == 0 ? nil : "\(imageCount) 张图")
                Spacer(minLength: 10)
                Text("点击查看大图 · 右键保存到图库")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            card
        }
        .padding(.horizontal, 26)
    }

    /// 长文正文列：卡片跟着窗口变宽，文字列限制在 900 以内保持可读。
    func readingColumn<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    func articleHeading(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
            Text(text)
                .font(.system(size: 19, weight: .bold))
                .tracking(0.2)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
    }

    func articleParagraph(_ text: String, isLead: Bool) -> some View {
        Text(text)
            .font(.system(size: isLead ? 16.5 : 15))
            .lineSpacing(isLead ? 11 : 9.5)
            .foregroundStyle(isLead ? Color.primary.opacity(0.95)
                                    : Color.primary.opacity(0.84))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, isLead ? 14 : 0)
            .overlay(alignment: .leading) {
                if isLead {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(LumaBrand.gradient)
                        .frame(width: 2.5)
                }
            }
    }

    /// 每张配图单独占一行，宽度铺满正文列，下方标注序号；悬停可保存，右键也有菜单。
    func articleImage(_ url: String, detail: CatalogDetail) -> some View {
        let index = (detail.articleImages.firstIndex(of: url) ?? 0) + 1
        let total = max(1, detail.articleImages.count)
        return CatalogArticleImageCard(source: source,
                                       urlString: url,
                                       index: index,
                                       total: total,
                                       onOpen: {
                                           if let i = detail.articleImages.firstIndex(of: url) {
                                               openGalleryViewer(detail, startIndex: i)
                                           }
                                       },
                                       onSave: { saveArticleImage(url) })
    }

    /// 把正文配图存进当前图库：写入临时文件后走图库自己的导入流程。
    func saveArticleImage(_ urlString: String) {
        guard let source else { return }
        Task { @MainActor in
            // 全尺寸优先，站点不给大图时退回缩略图，至少保证能存下来。
            var image = await CatalogArtworkCache.shared.image(source: source,
                                                               urlString: urlString,
                                                               quick: false)
            if image == nil {
                image = await CatalogArtworkCache.shared.image(source: source,
                                                               urlString: urlString,
                                                               quick: true)
            }
            guard let image,
                  let tiff = image.tiffRepresentation,
                  let bitmap = NSBitmapImageRep(data: tiff),
                  let data = bitmap.representation(using: .png, properties: [:]) else {
                store.showToast("图片保存失败")
                return
            }
            do {
                _ = try await store.ingestService.ingest(
                    IngestRequest(payload: .imageData(data, fileExtension: "png"),
                                  title: "网络资源图片",
                                  folderName: "网络资源图片")
                )
                store.showToast("已保存到图库 · 网络资源图片")
            } catch {
                store.showToast("图片保存失败：\(error.localizedDescription)")
            }
        }
    }

    /// 长文收尾：一条细线夹一枚小菱形，给阅读一个结束感。
    var endMark: some View {
        HStack(spacing: 10) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
            Image(systemName: "diamond.fill")
                .font(.system(size: 5))
                .foregroundStyle(Color.accentColor.opacity(0.55))
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
        .padding(.top, 4)
    }

    func sectionHeader(_ title: String, detail: String?) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(LumaBrand.gradient)
                .frame(width: 3, height: 14)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
            if let detail {
                Text(detail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
        }
    }

    var emptyContentNote: some View {
        // 综合站按条目判断：视频条目解析失败时提示没有视频，而不是「没有图片」。
        let isGallery = item.mediaKind.map { $0 == .gallery }
            ?? (source?.kind.isGallerySite == true)
        return VStack(spacing: 8) {
            Image(systemName: "text.below.photo")
                .font(.system(size: 22))
                .foregroundStyle(.tertiary)
            Text(isGallery
                 ? "这个条目暂时没有解析到图片"
                 : "这个条目没有可直接播放的视频")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
    }
}


/// 正文里的配图：独立成行、按图片自身比例铺满正文列，不裁切也不并排。
struct CatalogArticleImage: View {
    let source: CatalogSource?
    let urlString: String

    @State private var image: NSImage?
    @State private var hovering = false

    var body: some View {
        Group {
            if let image {
                // Color.clear 先把这一行的高度按图片比例撑开，
                // 再把图片叠上去，避免 Button / VStack 给不出宽度时图片缩成小图标。
                Color.clear
                    .aspectRatio(image.size, contentMode: .fit)
                    .overlay {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                    }
            } else {
                Color.primary.opacity(0.05)
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    .overlay {
                        ProgressView()
                            .controlSize(.small)
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(hovering ? LumaBrand.amber.opacity(0.55)
                                      : Color.primary.opacity(0.06),
                              lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.16), radius: hovering ? 18 : 8,
                y: hovering ? 8 : 4)
        .animation(.easeOut(duration: 0.16), value: hovering)
        .onHover { inside in hovering = inside }
        .task(id: urlString) {
            guard image == nil, let source, !urlString.isEmpty else { return }
            // 阅读场景不要先上缩略图：直接等解密后的原图，避免正文里忽然变清晰。
            if let full = await CatalogArtworkCache.shared.image(source: source,
                                                                urlString: urlString,
                                                                quick: false) {
                image = full
            }
        }
    }
}


/// 正文配图：点击看大图，右键或悬停按钮保存到图库。
struct CatalogArticleImageCard: View {
    let source: CatalogSource?
    let urlString: String
    let index: Int
    let total: Int
    let onOpen: () -> Void
    let onSave: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            CatalogArticleImage(source: source, urlString: urlString)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(hovering ? 0.18 : 0.07),
                                      lineWidth: 0.6)
                }
                .overlay(alignment: .topTrailing) {
                    if hovering {
                        Button(action: onSave) {
                            HStack(spacing: 4) {
                                Image(systemName: "square.and.arrow.down")
                                    .font(.system(size: 9, weight: .bold))
                                Text("保存到图库")
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .frame(height: 24)
                            .background(.black.opacity(0.52), in: Capsule(style: .continuous))
                            .overlay {
                                Capsule(style: .continuous)
                                    .strokeBorder(.white.opacity(0.2), lineWidth: 0.6)
                            }
                        }
                        .buttonStyle(.plain)
                        .padding(10)
                        .transition(.opacity)
                    }
                }
                .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onTapGesture(perform: onOpen)
                .contextMenu {
                    Button("查看大图", action: onOpen)
                    Button("保存到图库", action: onSave)
                }
                .help("点击查看大图 · 右键保存到图库")
                .onHover { inside in hovering = inside }
                .animation(.easeOut(duration: 0.15), value: hovering)

            Text("图 \(index) / \(total)")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.tertiary)
        }
    }
}
