import AppKit
import SwiftUI
import LumaContentCore
import LumaSourceKit

extension CatalogDetailView {

    // MARK: - 合集

    /// 合集是一组彼此独立的视频（如「台湾A片」52 部），不是连续剧集。
    /// 这里用视频卡片展示标题与封面，避免误标成「第 N 集」；看过的部数直接标在卡片上。
    func collectionSection(_ detail: CatalogDetail) -> some View {
        let total = detail.collectionTotal ?? detail.episodes.count
        let watched = max(0, (progress?.episode ?? 1) - 1)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("合集视频")
                    .font(.system(size: 15, weight: .semibold))
                Text("\(total) 部")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                if watched > 0 {
                    Text("已看 \(min(watched, total)) 部")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                if let progress,
                   let name = detail.episodes.first(where: { $0.index == progress.episode })?.name {
                    Text("看到：\(name)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                if progress != nil, let first = detail.episodes.first {
                    Button {
                        play(first, detail: detail)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "backward.end.fill")
                                .font(.system(size: 8, weight: .bold))
                            Text("从头播放")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06),
                                    in: Capsule(style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("从合集的第 1 部开始播放")
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 232), spacing: 14)],
                      alignment: .leading, spacing: 18) {
                ForEach(detail.episodes) { episode in
                    CatalogCollectionTile(source: source,
                                          episode: episode,
                                          fallbackCover: detail.item.coverURL,
                                          active: progress?.episode == episode.index,
                                          watched: watched >= episode.index) {
                        play(episode, detail: detail)
                    }
                }
            }

            if detail.episodes.count < total {
                HStack(spacing: 8) {
                    Text("已加载 \(detail.episodes.count) / \(total) 部")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    Button("重新解析") {
                        catalog.loadDetail(item: item, force: true)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 26)
    }
}


/// 合集里的一个视频：16:9 封面 + 标题 + 时长，悬停浮出播放键。
struct CatalogCollectionTile: View {
    let source: CatalogSource?
    let episode: CatalogEpisode
    let fallbackCover: String
    let active: Bool
    /// 已经看过的部：封面压暗并打勾，一眼能看出进度。
    var watched: Bool = false
    var onPlay: () -> Void

    @State private var hovering = false

    private var cover: String {
        episode.coverURL.isEmpty ? fallbackCover : episode.coverURL
    }

    var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 8) {
                artwork
                Text(episode.title)
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? Color.accentColor
                                            : Color.primary.opacity(watched ? 0.55 : 0.9))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(height: 34, alignment: .topLeading)
                    .help(episode.title)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }

    private var artwork: some View {
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                ZStack(alignment: .bottomTrailing) {
                    if let source {
                        CatalogArtworkImage(source: source, urlString: cover, cornerRadius: 12)
                            .opacity(watched && !active ? 0.62 : 1)
                    } else {
                        Color.primary.opacity(0.06)
                    }
                    if let duration = episode.duration, !duration.isEmpty {
                        Text(duration)
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.55), in: Capsule(style: .continuous))
                            .padding(7)
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if watched, !active {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 7.5, weight: .bold))
                        Text("已看")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.52), in: Capsule(style: .continuous))
                    .padding(7)
                }
            }
            .overlay {
                if hovering {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(.black.opacity(0.46), in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.34), lineWidth: 0.6))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(active ? Color.accentColor.opacity(0.85)
                                         : Color.primary.opacity(0.10),
                                  lineWidth: active ? 1.4 : 0.7)
            }
            .shadow(color: .black.opacity(hovering ? 0.24 : 0.10),
                    radius: hovering ? 12 : 6, y: hovering ? 6 : 2)
            .scaleEffect(hovering ? 1.012 : 1)
    }
}
