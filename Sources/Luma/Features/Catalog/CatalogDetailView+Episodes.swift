import AppKit
import SwiftUI
import LumaContentCore
import LumaSourceKit

extension CatalogDetailView {

    func episodeSection(_ detail: CatalogDetail) -> some View {
        let episodes = visibleEpisodes(detail)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("选集")
                    .font(.system(size: 15, weight: .semibold))
                Text("共 \(detail.episodes.count) 集")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text("悬停可静默预览")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Spacer()
                if rangeCount(detail) > 1 {
                    Picker("分段", selection: $rangeIndex) {
                        ForEach(0..<rangeCount(detail), id: \.self) { index in
                            Text(rangeTitle(index, total: detail.episodes.count)).tag(index)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                }
                if let progress {
                    Text("看到第 \(progress.episode) 集")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 216), spacing: 12)],
                      spacing: 14) {
                ForEach(episodes) { episode in
                    CatalogEpisodeCard(
                        source: source,
                        episode: episode,
                        coverURL: episode.coverURL.isEmpty ? detail.item.coverURL : episode.coverURL,
                        active: progress?.episode == episode.index,
                        watched: (progress?.episode ?? 0) > episode.index,
                        previewTarget: {
                            guard let source else { return nil }
                            return await catalog.previewTarget(sourceID: source.id,
                                                               itemID: detail.item.id,
                                                               episode: episode)
                        }
                    ) {
                        play(episode, detail: detail)
                    }
                }
            }
        }
        .padding(.horizontal, 26)
    }

    func visibleEpisodes(_ detail: CatalogDetail) -> [CatalogEpisode] {
        let start = rangeIndex * Self.rangeSize
        guard start < detail.episodes.count else { return detail.episodes }
        let end = min(detail.episodes.count, start + Self.rangeSize)
        return Array(detail.episodes[start..<end])
    }

    func rangeCount(_ detail: CatalogDetail) -> Int {
        max(1, Int(ceil(Double(detail.episodes.count) / Double(Self.rangeSize))))
    }

    func rangeTitle(_ index: Int, total: Int) -> String {
        let start = index * Self.rangeSize + 1
        let end = min(total, (index + 1) * Self.rangeSize)
        return "\(start)–\(end)"
    }

    /// 打开详情后定位到「上次看到的那一集」所在分段，避免还要自己翻。
    func alignRangeToProgress() {
        guard !didAlignRange, let detail = catalog.detail else { return }
        didAlignRange = true
        guard let progress, progress.episode > 0 else { return }
        let index = (progress.episode - 1) / Self.rangeSize
        let total = rangeCount(detail)
        rangeIndex = min(max(0, index), total - 1)
    }

    // MARK: - 正文去重

    /// 顶部展示的引子：正文里的第一段。
    func heroLead(_ detail: CatalogDetail) -> String? {
        guard let text = detail.blocks.first(where: { $0.kind == .paragraph })?.text
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }
}


// MARK: - 选集卡

/// 选集卡：悬停 0.6 秒后静默播放这一集，移开立刻卸载解码器。
/// 正在看的用琥珀色标出，看过的右上角留一颗小点。
struct CatalogEpisodeCard: View {
    let source: CatalogSource?
    let episode: CatalogEpisode
    let coverURL: String
    let active: Bool
    let watched: Bool
    var previewTarget: (() async -> CatalogPreviewTarget?)?
    let onOpen: () -> Void

    @State private var isHovering = false
    @State private var previewURL: URL?
    @State private var previewHeaders: [String: String] = [:]
    @State private var previewTask: Task<Void, Never>?
    @State private var previewHandle = VideoPreviewHandle()
    @State private var isPreparingPreview = false

    private let radius: CGFloat = 12

    var body: some View {
        Button(action: onOpen) {
            artwork
        }
        .buttonStyle(.plain)
        .help("第 \(episode.index) 集 · 悬停静默预览")
        .scaleEffect(isHovering ? 1.018 : 1)
        .animation(.easeOut(duration: 0.16), value: isHovering)
        .onHover { hovering in
            if hovering { startPreview() } else { stopPreview() }
        }
        .onDisappear { stopPreview() }
    }

    private var artwork: some View {
        // 封面放 background、文字放 overlay：集数始终压在画面之上。
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: 118)
            .background {
                if let source {
                    CatalogArtworkImage(source: source, urlString: coverURL, cornerRadius: radius)
                } else {
                    Color.primary.opacity(0.06)
                }
            }
            .overlay {
                if let previewURL {
                    HoverVideoSurface(url: previewURL,
                                      headers: previewHeaders,
                                      handle: previewHandle) { _ in }
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.7)],
                               startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) { caption }
            .overlay(alignment: .topLeading) { previewChip }
            .overlay(alignment: .topTrailing) { watchedDot }
            .overlay { hoverIndicator }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(borderStyle, lineWidth: active || isHovering ? 1.4 : 0.8)
            }
            .shadow(color: active ? LumaBrand.amber.opacity(0.3)
                                  : (isHovering ? .black.opacity(0.24) : .clear),
                    radius: isHovering ? 14 : 10,
                    y: isHovering ? 6 : 3)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    private var caption: some View {
        HStack(spacing: 6) {
            Text("第 \(episode.index) 集")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(active ? Color.black.opacity(0.9) : .white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background {
                    Capsule(style: .continuous)
                        .fill(active ? AnyShapeStyle(LumaBrand.amber)
                                     : AnyShapeStyle(Color.black.opacity(0.55)))
                }
            if active {
                Text("正在看")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.black.opacity(0.35), in: Capsule(style: .continuous))
            }
        }
        .padding(9)
    }

    @ViewBuilder
    private var previewChip: some View {
        if previewURL != nil {
            HStack(spacing: 3) {
                Image(systemName: "speaker.slash.fill")
                    .font(.system(size: 7, weight: .bold))
                Text("静默预览")
                    .font(.system(size: 8.5, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.black.opacity(0.5), in: Capsule(style: .continuous))
            .padding(9)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private var watchedDot: some View {
        if watched, !active {
            Circle()
                .fill(LumaBrand.amber.opacity(0.85))
                .frame(width: 5, height: 5)
                .padding(9)
        }
    }

    /// 悬停时中央的播放提示：解析中先转圈，解析失败也还能点开播放。
    @ViewBuilder
    private var hoverIndicator: some View {
        if isHovering, previewURL == nil {
            if isPreparingPreview {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                    .frame(width: 30, height: 30)
                    .background(.black.opacity(0.45), in: Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(0.28), lineWidth: 0.6) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            } else {
                Image(systemName: source?.kind.isGallerySite == true
                      ? "photo.on.rectangle.angled" : "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.8))
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.92), in: Circle())
                    .shadow(color: .black.opacity(0.3), radius: 10, y: 3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
    }

    private var borderStyle: AnyShapeStyle {
        if active { return AnyShapeStyle(LumaBrand.amber.opacity(0.9)) }
        if isHovering { return AnyShapeStyle(LumaBrand.amber.opacity(0.55)) }
        return AnyShapeStyle(Color.primary.opacity(0.08))
    }

    private func startPreview() {
        guard previewURL == nil, let previewTarget else {
            withAnimation(.easeOut(duration: 0.12)) { isHovering = true }
            return
        }
        withAnimation(.easeOut(duration: 0.12)) { isHovering = true }
        previewTask?.cancel()
        isPreparingPreview = true
        previewTask = Task { @MainActor in
            // 停够 0.6 秒再解析：鼠标扫过选集不该每一格都发请求。
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            // 解析可能撞上并发排队或站点抖动：鼠标还停着就再试两次。
            for attempt in 0..<3 {
                if attempt > 0 {
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    guard !Task.isCancelled else { return }
                }
                if let target = await previewTarget() {
                    guard !Task.isCancelled else { return }
                    isPreparingPreview = false
                    withAnimation(.easeOut(duration: 0.22)) {
                        previewHeaders = target.headers
                        previewURL = target.url
                    }
                    return
                }
                guard !Task.isCancelled else { return }
            }
            isPreparingPreview = false
        }
    }

    private func stopPreview() {
        withAnimation(.easeOut(duration: 0.12)) { isHovering = false }
        previewTask?.cancel()
        previewTask = nil
        isPreparingPreview = false
        guard previewURL != nil || !previewHeaders.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            previewURL = nil
            previewHeaders = [:]
        }
    }
}

func catalogTimeText(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let value = Int(seconds.rounded())
    let hours = value / 3600
    let minutes = (value % 3600) / 60
    let secs = value % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, secs)
    }
    return String(format: "%d:%02d", minutes, secs)
}
