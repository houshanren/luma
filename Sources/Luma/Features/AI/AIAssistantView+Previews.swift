import SwiftUI
import AppKit

extension AIAssistantView {

    // MARK: - 内容渲染

    func photoStrip(_ ids: [UUID]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ids, id: \.self) { id in
                    if let photo = store.anyPhoto(id: id) {
                        photoCard(photo)
                    }
                }
            }
            .padding(.vertical, 1)
        }
    }

    func photoCard(_ photo: PhotoItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .top) {
                PhotoThumbnailView(photo: photo, purpose: .cover(84))
                    .frame(width: 84, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                HStack(spacing: 4) {
                    if let rating = photo.rating, rating > 0 {
                        Text(String(repeating: "★", count: min(rating, 5)))
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.yellow)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.42), in: Capsule())
                    }
                    Spacer(minLength: 0)
                    if photo.isVideo {
                        Image(systemName: "video.fill")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(.black.opacity(0.42), in: Circle())
                    }
                }
                .padding(5)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
            Text(photo.originalName)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 84, alignment: .leading)
        }
        .onTapGesture {
            store.openViewer(photo.id)
        }
        .help(photo.displayFilename)
    }

    struct PreviewGroup: Identifiable {
        let domain: AIResultDomain
        let items: [AIResultPreview]
        var id: String { domain.rawValue }
    }

    func previewStrip(_ previews: [AIResultPreview]) -> some View {
        let groups: [PreviewGroup] = AIResultDomain.allCases.compactMap { domain in
            let items = previews.filter { $0.domain == domain }
            return items.isEmpty ? nil : PreviewGroup(domain: domain, items: items)
        }
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(groups) { group in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: group.domain.symbol)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(moduleTint(group.domain))
                        Text(group.domain.title)
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("\(group.items.count) 项")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(group.items) { item in
                                previewCard(item)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                }
            }
        }
    }

    /// 按版式分发：影片、剧集、频道 / 节目、统计各走各的卡；旧数据回退到海报卡。
    @ViewBuilder
    func previewCard(_ item: AIResultPreview) -> some View {
        switch item.kind {
        case .movie?:
            moviePreviewCard(item)
        case .series?:
            seriesPreviewCard(item)
        case .channel?, .program?:
            rowPreviewCard(item)
        case .stats?:
            statsPreviewCard(item)
        case nil:
            legacyPreviewCard(item)
        }
    }

    func moviePreviewCard(_ item: AIResultPreview) -> some View {
        Button {
            store.openAIPreview(item)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                previewArtwork(item, width: 84, height: 118)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(item.title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                        if let badge = item.badge {
                            previewBadgePill(badge)
                        }
                        Spacer(minLength: 0)
                    }
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    if let rows = item.metaRows {
                        previewMetaRowsView(rows)
                    }
                    Spacer(minLength: 0)
                    if let progress = item.progress, progress > 0 {
                        previewProgressBar(progress, tint: moduleTint(item.domain))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .frame(width: 252, height: 138, alignment: .topLeading)
            .background(Color.primary.opacity(0.05), in: previewCardShape)
            .overlay(previewCardShape.stroke(Color.primary.opacity(0.07), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("在\(item.domain.title)中打开「\(item.title)」")
    }

    func seriesPreviewCard(_ item: AIResultPreview) -> some View {
        Button {
            store.openAIPreview(item)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "play.rectangle.on.rectangle")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(moduleTint(item.domain))
                    Text(item.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    if let badge = item.badge {
                        previewBadgePill(badge)
                    }
                    Spacer(minLength: 0)
                }
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                if let rows = item.metaRows {
                    previewMetaRowsView(rows)
                }
                Spacer(minLength: 0)
                if let progress = item.progress, progress > 0 {
                    HStack(spacing: 6) {
                        Text("观看进度")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                        previewProgressBar(progress, tint: moduleTint(item.domain))
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(10)
            .frame(width: 252, height: 138, alignment: .topLeading)
            .background(Color.primary.opacity(0.05), in: previewCardShape)
            .overlay(previewCardShape.stroke(Color.primary.opacity(0.07), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("在\(item.domain.title)中打开「\(item.title)」")
    }

    func rowPreviewCard(_ item: AIResultPreview) -> some View {
        Button {
            store.openAIPreview(item)
        } label: {
            HStack(spacing: 8) {
                if item.kind == .program || item.imageURL == nil {
                    Image(systemName: item.domain.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(moduleTint(item.domain))
                        .frame(width: 28, height: 28)
                        .background(moduleTint(item.domain).opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                } else {
                    previewArtwork(item, width: 40, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.system(size: 8.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let badge = item.badge {
                    previewBadgePill(badge)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(width: 252, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: previewCardShape)
            .overlay(previewCardShape.stroke(Color.primary.opacity(0.07), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("在\(item.domain.title)中打开「\(item.title)」")
    }

    func statsPreviewCard(_ item: AIResultPreview) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                Image(systemName: "chart.bar.doc.horizontal")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(item.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            if let stats = item.stats {
                VStack(spacing: 5) {
                    ForEach(stats) { stat in
                        HStack(spacing: 7) {
                            Text(stat.label)
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                                .frame(width: 36, alignment: .leading)
                            previewProgressBar(stat.fraction, tint: toneColor(stat.tone))
                            Text(stat.value)
                                .font(.system(size: 9, weight: .semibold, design: .rounded))
                                .foregroundStyle(.secondary)
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(width: 252, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: previewCardShape)
        .overlay(previewCardShape.stroke(Color.primary.opacity(0.07), lineWidth: 1))
    }

    func previewMetaRowsView(_ rows: [AIResultMetaRow]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(rows) { row in
                HStack(spacing: 6) {
                    Text(row.key)
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .frame(width: 28, alignment: .leading)
                    Text(row.value)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(toneColor(row.tone))
                        .lineLimit(1)
                }
            }
        }
    }

    func previewBadgePill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
    }

    func previewProgressBar(_ value: Double, tint: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(tint)
                    .frame(width: max(2, geo.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: 4)
    }

    func toneColor(_ tone: AIResultTone) -> Color {
        switch tone {
        case .normal: return .primary
        case .ok: return .green
        case .warn: return .orange
        case .danger: return .red
        }
    }

    var previewCardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
    }

    func legacyPreviewCard(_ item: AIResultPreview) -> some View {
        let width: CGFloat = item.domain.isPortrait ? 88 : 134
        let height: CGFloat = item.domain.isPortrait ? 126 : 76
        return Button {
            store.openAIPreview(item)
        } label: {
            ZStack(alignment: .topTrailing) {
                previewArtwork(item, width: width, height: height)
                LinearGradient(colors: [.clear, .black.opacity(0.68)],
                               startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.system(size: 8.5))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)

                Image(systemName: item.domain.symbol)
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(.black.opacity(0.38), in: Circle())
                    .padding(5)
                    .allowsHitTesting(false)
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help("在\(item.domain.title)中打开「\(item.title)」")
    }

    @ViewBuilder
    func previewArtwork(_ item: AIResultPreview, width: CGFloat, height: CGFloat) -> some View {
        if let raw = item.imageURL, let url = URL(string: raw) {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    modulePlaceholder(item.domain)
                }
            }
            .frame(width: width, height: height)
            .clipped()
        } else {
            modulePlaceholder(item.domain)
                .frame(width: width, height: height)
        }
    }

    func modulePlaceholder(_ domain: AIResultDomain) -> some View {
        ZStack {
            LinearGradient(colors: [moduleTint(domain).opacity(0.62),
                                    moduleTint(domain).opacity(0.24)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: domain.symbol)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.white.opacity(0.85))
        }
    }

    func moduleTint(_ domain: AIResultDomain) -> Color {
        switch domain {
        case .photo: return .blue
        case .cinema: return .orange
        case .catalog: return .purple
        case .networkCinema: return .pink
        case .tv: return .teal
        }
    }
}
