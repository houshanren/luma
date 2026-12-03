#if os(iOS)
import SwiftUI
import UIKit
import LumaDomain
import LumaMobileKit

// MARK: - 热播轨

/// 综合页轮播下面那条热播轨：全网 / TMDB / 豆瓣三档切换。
struct PhoneHotRail: View {
    let networkItems: [MobileHotItem]
    let isLoadingNetwork: Bool
    var onOpenNetwork: (CatalogSource, CatalogItem) -> Void
    var onSearchTitle: (String) -> Void

    @Environment(\.phoneTheme) private var theme
    @State private var store = MobileHotStore.shared
    @State private var source: HotSource = {
        #if DEBUG
        // 截图用：SIMCTL_CHILD_LUMA_DEV_HOT=TMDB / 豆瓣
        if let raw = ProcessInfo.processInfo.environment["LUMA_DEV_HOT"],
           let hit = HotSource(rawValue: raw) {
            return hit
        }
        #endif
        return .network
    }()

    private enum HotSource: String, CaseIterable, Identifiable {
        case network = "全网"
        case tmdb = "TMDB"
        case douban = "豆瓣"

        var id: String { rawValue }
    }

    private var items: [MobileHotItem] {
        switch source {
        case .network: return networkItems
        case .tmdb: return store.tmdb
        case .douban: return store.douban
        }
    }

    private var isLoading: Bool {
        switch source {
        case .network: return isLoadingNetwork && networkItems.isEmpty
        case .tmdb: return store.isLoadingTMDB && store.tmdb.isEmpty
        case .douban: return store.isLoadingDouban && store.douban.isEmpty
        }
    }

    /// 没有数据的档直接收起来：没配 TMDB、豆瓣被墙都不留空壳。
    private var availableSources: [HotSource] {
        HotSource.allCases.filter { item in
            switch item {
            case .network: return true
            case .tmdb: return MobileTMDB.isConfigured && !store.tmdbHidden
            case .douban: return !store.doubanHidden
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            header
            if isLoading {
                skeleton
            } else if items.isEmpty {
                Text(emptyHint)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text4)
                    .padding(.horizontal, PhoneSpacing.page)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 9) {
                        ForEach(items) { item in
                            Button { open(item) } label: { card(item) }
                                .buttonStyle(PhonePressStyle())
                        }
                    }
                    .padding(.horizontal, PhoneSpacing.page)
                }
            }
        }
        .task { await store.loadIfNeeded() }
        .onChange(of: availableSources) { _, list in
            if !list.contains(source) { source = .network }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("热播")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.text)
            Text(subtitle)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.text4)
            Spacer(minLength: 0)
            ForEach(availableSources) { item in
                Button {
                    guard source != item else { return }
                    withAnimation(.easeOut(duration: 0.18)) { source = item }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 11, weight: source == item ? .semibold : .regular))
                        .foregroundStyle(source == item ? theme.text : theme.text3)
                        .padding(.horizontal, 9)
                        .frame(height: 24)
                        .background {
                            Capsule().fill(source == item ? theme.surface2 : .clear)
                        }
                        .overlay {
                            if source == item { Capsule().stroke(theme.line, lineWidth: 0.5) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private var subtitle: String {
        switch source {
        case .network:
            return networkItems.count > 1 ? "\(networkItems.count) 部在多源同时更新" : "各源首页的近期更新"
        case .tmdb:
            return "TMDB 周榜"
        case .douban:
            return "豆瓣热门"
        }
    }

    private var emptyHint: String {
        switch source {
        case .network: return "等各源的首页回来，这里会自动排出热播。"
        case .tmdb: return "在「我的 › 刮削与资料」里配置 TMDB 后显示周榜。"
        case .douban: return "豆瓣暂时没有返回热门列表。"
        }
    }

    private var skeleton: some View {
        HStack(spacing: 9) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 11)
                    .fill(theme.surface2)
                    .frame(width: 108, height: 152)
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    // MARK: 卡片

    private func card(_ item: MobileHotItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                poster(item)
                    .frame(width: 108, height: 152)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                if let badge = item.badge {
                    Text(badge)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(.black.opacity(0.55), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.18), lineWidth: 0.5))
                        .padding(6)
                }
                if item.origin != .network {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(.black.opacity(0.45), in: Circle())
                        .padding(6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }

            Text(item.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !item.subtitle.isEmpty {
                Text(item.subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.text4)
                    .lineLimit(1)
            }
        }
        .frame(width: 108)
    }

    @ViewBuilder
    private func poster(_ item: MobileHotItem) -> some View {
        if item.origin == .network, let source = item.source {
            CatalogArtwork(source: source, urlString: item.posterURL)
        } else if item.origin == .douban {
            DoubanPoster(urlString: item.posterURL)
        } else {
            RemoteArtwork(urlString: item.posterURL, aspect: 2.0 / 3.0)
        }
    }

    private func open(_ item: MobileHotItem) {
        switch item.origin {
        case .network:
            if let source = item.source, let catalogItem = item.item {
                onOpenNetwork(source, catalogItem)
            }
        case .tmdb, .douban:
            onSearchTitle(item.searchTitle)
        }
    }
}

/// 豆瓣海报有防盗链，单独取图。
private struct DoubanPoster: View {
    let urlString: String
    @Environment(\.phoneTheme) private var theme
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(theme.surface2)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo")
                        .font(.system(size: 16))
                        .foregroundStyle(theme.text4)
                }
            }
            .clipped()
            .task(id: urlString) {
                image = await MobileDouban.image(urlString)
            }
    }
}
#endif