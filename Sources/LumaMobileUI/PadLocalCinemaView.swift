#if os(iOS)
import SwiftUI
import UIKit
import LumaDomain
import LumaRemoteClient
import LumaMobileKit

/// iPad「本地影院」：主机图库里视频的横向卡片墙。
///
/// 和 Mac 本地影院同一个数据来源——主机上的影片文件；手机端只拿到视频摘要，
/// 所以这里按 16:9 剧照铺网格，点开交给全屏查看器换票据播放。
struct PadLocalCinemaView: View {
    let model: MobileHostModel
    let search: String
    var onOpen: (HostAssetSummary) -> Void

    @Environment(\.phoneTheme) private var theme

    private let columns = [GridItem(.adaptive(minimum: 240, maximum: 340), spacing: 18)]

    private var videos: [HostAssetSummary] {
        let base = model.assets.filter(\.isVideo)
        guard !search.isEmpty else { return base }
        return base.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if videos.isEmpty {
                    emptyState
                        .padding(.top, 70)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
                        ForEach(videos) { asset in
                            Button { onOpen(asset) } label: {
                                card(asset)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 50)
        }
        .background(theme.bg)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("本机影院")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.text)
            Text(model.stage == .ready ? "\(videos.count) 段视频" : "未连接主机")
                .font(.system(size: 11))
                .foregroundStyle(theme.text4)
            if !search.isEmpty {
                Text("筛选「\(search)」")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(theme.accentSoft, in: Capsule())
            }
            Spacer()
            if model.stage == .ready && model.assets.contains(where: \.isVideo) {
                Text(model.info?.libraryName ?? "")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
            }
        }
    }

    private func card(_ asset: HostAssetSummary) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottomLeading) {
                PadHostVideoThumb(client: model.client, asset: asset)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                LinearGradient(colors: [.clear, .black.opacity(0.66)],
                               startPoint: .center, endPoint: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: 11))
                HStack(alignment: .bottom, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(asset.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(dateText(asset.capturedAtEpoch))
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer(minLength: 6)
                    Text(timecode(asset.durationMs))
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule())
                }
                .padding(10)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .stroke(MobileTokens.Color.line, lineWidth: 0.5)
            }
            HStack(spacing: 5) {
                Text("\(asset.width)×\(asset.height)")
                Text("·")
                Text(sizeLabel(asset))
            }
            .font(.system(size: 10))
            .foregroundStyle(theme.text4)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch model.stage {
        case .unpaired:
            notice("还没有配对主机",
                   detail: "连接到 Mac 后，主机图库里的视频会出现在这里。")
        case .failed(let message):
            notice("连不上主机", detail: message)
        case .pairing:
            ProgressView().controlSize(.large)
                .frame(maxWidth: .infinity)
        case .ready:
            notice(search.isEmpty ? "主机图库里还没有视频" : "没有匹配的视频",
                   detail: search.isEmpty
                       ? "在 Mac 上把影片放进图库后，这里会自动出现。"
                       : "换个关键词试试。")
        }
    }

    private func notice(_ title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "film.stack")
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
    }

    private func dateText(_ epoch: Int) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(epoch)))
    }

    private func timecode(_ ms: Int) -> String {
        let seconds = max(0, ms / 1000)
        let hours = seconds / 3600
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, (seconds % 3600) / 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func sizeLabel(_ asset: HostAssetSummary) -> String {
        let megapixels = Double(asset.width * asset.height) / 1_000_000
        return String(format: "%.1f MP", megapixels)
    }
}

/// 主机视频缩略图：进入可见范围才向主机要 640px 的帧，退出时自动取消。
private struct PadHostVideoThumb: View {
    let client: HostClient?
    let asset: HostAssetSummary

    @State private var image: Image?
    @State private var failed = false

    var body: some View {
        ZStack {
            MobileTokens.Color.surface2
            if let image {
                image
                    .resizable()
                    .scaledToFill()
            } else if failed {
                Image(systemName: "film")
                    .font(.system(size: 22))
                    .foregroundStyle(MobileTokens.Color.text4)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .clipped()
        .task(id: asset.id) {
            guard image == nil, let client else { failed = true; return }
            if let data = try? await client.thumbnail(id: asset.id, pixel: 640),
               let decoded = MobileImage.decode(data) {
                image = decoded
            } else {
                failed = true
            }
        }
    }
}
#endif