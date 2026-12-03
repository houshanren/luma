#if os(iOS)
import SwiftUI
import UIKit
import LumaDomain
import LumaRemoteClient
import LumaMobileKit

/// iPad 收藏页：主机与本机两边点过心的，各铺一组。
/// iPhone 上收藏散在图库与回忆里，iPad 有大屏，侧栏直接给一个入口。
struct PadFavoritesView: View {
    let model: MobileHostModel
    /// 主机收藏点开：交给外层全屏查看器（视频可播、照片可看大图）。
    var onOpenHost: (HostAssetSummary) -> Void

    @Environment(\.phoneTheme) private var theme
    @State private var local = MobileLocalLibrary.shared
    @State private var viewer: PadFavoriteTarget?

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 12)]

    private var hostFavorites: [HostAssetSummary] {
        model.assets.filter(\.isFavorite)
    }

    private var localFavorites: [MobileLocalAsset] {
        local.assets.filter(\.isFavorite)
    }

    var body: some View {
        ScrollView {
            if hostFavorites.isEmpty && localFavorites.isEmpty {
                emptyNotice
                    .padding(.top, 60)
            } else {
                VStack(alignment: .leading, spacing: 26) {
                    if !hostFavorites.isEmpty {
                        section("主机收藏", count: hostFavorites.count) {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                                ForEach(hostFavorites) { asset in
                                    Button { onOpenHost(asset) } label: {
                                        hostCard(asset)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if !localFavorites.isEmpty {
                        section("本机收藏", count: localFavorites.count) {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                                ForEach(Array(localFavorites.enumerated()), id: \.element.id) { index, asset in
                                    Button { viewer = PadFavoriteTarget(index: index) } label: {
                                        localCard(asset)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(22)
            }
        }
        .background(theme.bg)
        .task { await local.prepare() }
        .fullScreenCover(item: $viewer) { target in
            PhoneLocalViewer(assets: localFavorites, startIndex: target.index)
        }
    }

    @ViewBuilder
    private var emptyNotice: some View {
        if !local.access.canRead && local.access != .unknown && model.stage != .ready {
            notice("还没有访问照片的权限",
                   detail: "到「设置 › 隐私与安全 › 照片」里允许拾光读取；主机收藏连上主机后也会出现在这里。")
        } else if local.isLoading || model.stage == .pairing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在读取收藏…")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text3)
            }
        } else {
            notice("还没有收藏",
                   detail: "主机图库与系统「照片」里点过心的条目会分别出现在这里。")
        }
    }

    private func section<Content: View>(_ title: String, count: Int,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text("\(count) 项")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer()
            }
            content()
        }
    }

    private func hostCard(_ asset: HostAssetSummary) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    PadHostFavoriteThumb(client: model.client, asset: asset)
                }
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.55)],
                           startPoint: .center, endPoint: .bottom)
            HStack(spacing: 5) {
                Image(systemName: asset.isVideo ? "play.fill" : "heart.fill")
                    .font(.system(size: 8, weight: .semibold))
                Text(asset.name)
                    .font(.system(size: 10))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(MobileTokens.Color.line, lineWidth: 0.5)
        }
    }

    private func localCard(_ asset: MobileLocalAsset) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    MobileLocalThumb(asset: asset, pixel: 360)
                }
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.55)],
                           startPoint: .center, endPoint: .bottom)
            HStack(spacing: 5) {
                Image(systemName: asset.isVideo ? "play.fill" : "heart.fill")
                    .font(.system(size: 8, weight: .semibold))
                Text(asset.name)
                    .font(.system(size: 10))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .stroke(MobileTokens.Color.line, lineWidth: 0.5)
        }
    }

    private func notice(_ title: String, detail: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "heart")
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
}

/// 查看器的起点：`fullScreenCover(item:)` 需要一个 `Identifiable`。
private struct PadFavoriteTarget: Identifiable {
    let index: Int
    var id: Int { index }
}

/// 主机收藏缩略图：进入可见范围才向主机要 360px，退出自动取消。
private struct PadHostFavoriteThumb: View {
    let client: HostClient?
    let asset: HostAssetSummary

    @State private var image: Image?
    @State private var failed = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                MobileTokens.Color.surface2
                if let image {
                    image.resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else if failed {
                    Image(systemName: asset.isVideo ? "film" : "photo")
                        .font(.system(size: 20))
                        .foregroundStyle(MobileTokens.Color.text4)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .task(id: asset.id) {
            guard image == nil, let client else { failed = true; return }
            if let data = try? await client.thumbnail(id: asset.id, pixel: 360),
               let decoded = MobileImage.decode(data) {
                image = decoded
            } else {
                failed = true
            }
        }
    }
}
#endif