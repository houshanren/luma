import AppKit
import SwiftUI
import LumaContentCore
import LumaSourceKit

extension CatalogDetailView {

    // MARK: - 状态

    /// 详情解析在后台任务里跑：页面先用列表已有的封面 / 标题 / 备注撑住版面，
    /// 内容区放骨架，不再整页空白地等网络。
    var loadingState: some View {
        let isGallery = source?.kind.isGallerySite == true
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top, spacing: 18) {
                    Group {
                        if let source {
                            CatalogArtworkImage(source: source,
                                                urlString: item.coverURL,
                                                cornerRadius: 14)
                        } else {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        }
                    }
                    .frame(width: 132, height: 176)
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
                    }

                    VStack(alignment: .leading, spacing: 9) {
                        Text(item.title)
                            .font(.system(size: 23, weight: .semibold))
                            .lineLimit(2)
                        if !item.remark.isEmpty {
                            Text(item.remark)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text(isGallery ? "正在解析图集…" : "正在解析分集…")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.top, 2)
                        Text("解析在后台进行，可以先返回列表；进度与取消在左下角任务条。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(22)
                .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.primary.opacity(0.028))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7)
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader(isGallery ? "全部图片" : "分集", detail: nil)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                             count: isGallery ? 6 : 4),
                              spacing: 10) {
                        ForEach(0..<12, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                                .aspectRatio(isGallery ? 3.0 / 4.0 : 16.0 / 9.0,
                                             contentMode: .fit)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.05), lineWidth: 0.6)
                                }
                        }
                    }
                }
                .padding(.horizontal, 26)
            }
            .padding(.bottom, 44)
        }
        .scrollIndicators(.never)
    }

    func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 24))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if let source, catalog.loginPromptNeeded(for: source) {
                Button("粘贴 Cookie…") {
                    catalog.presentCookiePrompt(for: source)
                }
                .buttonStyle(.borderedProminent)
            }
            Button("重试") {
                catalog.loadDetail(item: item, force: true)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 数据

    func coverURL(_ detail: CatalogDetail) -> String {
        detail.item.coverURL.isEmpty ? item.coverURL : detail.item.coverURL
    }

    func displayTitle(_ detail: CatalogDetail) -> String {
        detail.item.title.isEmpty ? item.title : detail.item.title
    }

    func resumeEpisode(_ detail: CatalogDetail) -> CatalogEpisode {
        if let progress, let matched = detail.episodes.first(where: { $0.index == progress.episode }) {
            return matched
        }
        return detail.episodes.first ?? CatalogEpisode(index: 1, pageURL: "")
    }

    func resumeTitle(_ detail: CatalogDetail) -> String {
        if detail.isCollection {
            return progress == nil ? "播放第一部" : "继续播放"
        }
        if let progress, progress.episode > 0 {
            return "从第 \(progress.episode) 集继续"
        }
        return "播放第 1 集"
    }

    var isFavorite: Bool {
        guard let source else { return false }
        return catalog.isFavorite(sourceID: source.id, itemID: item.id)
    }

    func toggleFavorite(_ detail: CatalogDetail) {
        guard let source else { return }
        var value = detail.item
        if value.coverURL.isEmpty { value.coverURL = item.coverURL }
        if value.title.isEmpty { value.title = item.title }
        catalog.toggleFavorite(source: source, item: value)
    }

    func play(_ episode: CatalogEpisode, detail: CatalogDetail) {
        let seconds: Double = {
            guard let progress, progress.episode == episode.index else { return 0 }
            return progress.seconds
        }()
        // 内嵌详情不要调用 dismiss：它会关掉宿主窗口，而窗口一关应用就直接退出。
        if !isEmbedded { dismiss() }
        catalog.play(item: detail.item, detail: detail, episode: episode, seconds: seconds)
    }
}


/// 资料库标签胶囊：彩色、可点，点一下去资源页看跨源聚合。
struct CatalogDatabaseTagPill: View {
    let text: String
    let tint: Color
    var action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(text)
                    .font(.system(size: 10.5, weight: .semibold))
                if hovering {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 7.5, weight: .bold))
                }
            }
            .foregroundStyle(hovering ? Color.white : tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background {
                Capsule(style: .continuous)
                    .fill(hovering ? AnyShapeStyle(tint)
                                   : AnyShapeStyle(tint.opacity(0.16)))
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(tint.opacity(hovering ? 0 : 0.36), lineWidth: 0.7)
            }
            .shadow(color: tint.opacity(hovering ? 0.32 : 0), radius: 6, y: 2)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { value in
            withAnimation(.easeOut(duration: 0.14)) { hovering = value }
        }
        .help("跨源聚合搜索「\(text)」")
    }
}
