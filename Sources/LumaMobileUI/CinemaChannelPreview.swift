#if os(iOS)
import SwiftUI
import UIKit
import LumaDomain
import LumaMobileKit

/// 邻频道的真实首屏：横滑时从侧边滑进来的是隔壁频道本身，而不是一块写着「下一个」的帷幕。
///
/// 只读、不可点：数据由 `PhoneCinemaView` 预取（`loadChannelRails`），这里只负责按真实版式铺出来。
/// 综合页与分类页各用首页 / 分类页的同一套组件，滑进来看到什么，切过去就是什么。
struct CinemaChannelPreview: View {
    let category: String
    let channels: [(key: String, title: String)]
    let rails: [CinemaRail]
    /// 综合页的首屏编排：父视图用同一份榜单 / 观看 / 搜索数据算好，切过去不会换一版栏目。
    let home: MobileCinemaHome
    /// 分类页的频道编排：和真实页面同一套配方（焦点带 / 一句话现状 / 配方块）。
    let channelHome: MobileChannelHome
    let channelKind: MobileChannelKind
    let isAll: Bool
    let isFeed: Bool

    @Environment(\.phoneTheme) private var theme
    /// 轮播封面主色：和真实页面同一层氛围，滑进来不会突然换一个色场。
    @State private var ambient: Color?

    private var heroCard: MobileCinemaCard? {
        isAll ? home.hero.first : channelHome.focus.first
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)
    }

    var body: some View {
        ZStack(alignment: .top) {
            // 底色跟主题走：浅色白、深色黑，和真实页面一致。
            theme.bg.ignoresSafeArea()
            CinemaAmbientWash(tint: ambient, height: 740)
                .ignoresSafeArea(edges: .top)
            if isFeed {
                // 竖滑流是整屏视频：预览先用纯黑顶住，切过去第一帧就是画面。
                Color.black.ignoresSafeArea()
            } else if isAll {
                allContent
            } else {
                categoryContent
                    .ignoresSafeArea(edges: .top)
            }
            if !isFeed {
                // 窄顶永远是轮播图或同高的深色占位：文字固定用白字。
                PhoneCinemaTopBar(channels: channels, activeKey: category, onImage: true)
            }
        }
        .allowsHitTesting(false)
        .task(id: heroCard?.posterURL) {
            ambient = await PhoneCinemaView.ambientColor(for: heroCard)
        }
        // 不能 clip：轮播要铺到状态栏后面，裁在安全区里会把顶上那条露出来。
    }

    // MARK: 综合

    private var allContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let hero = home.hero.first {
                    GeometryReader { proxy in
                        PhoneCinemaView.CinemaHeroCard(card: hero,
                                       width: proxy.size.width,
                                       height: 320,
                                       index: 0,
                                       total: home.hero.count,
                                       active: true,
                                       frames: nil,
                                       tick: 0)
                    }
                    .frame(height: 320)
                } else if rails.isEmpty {
                    // 数据没回来也先铺满，底部溶解，不让顶上露白等补。
                    CinemaHeroPlaceholder(height: 320)
                }
                ForEach(home.sections.prefix(2)) { section in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(section.kind.title)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(theme.text)
                            .padding(.horizontal, PhoneSpacing.page)
                        LazyVGrid(columns: columns, spacing: 4) {
                            ForEach(section.cards.prefix(9)) { card in
                                CinemaPosterCard(card: card)
                            }
                        }
                        .padding(.horizontal, PhoneSpacing.page)
                    }
                }
            }
            .padding(.bottom, 24)
        }
        .scrollDisabled(true)
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
    }

    // MARK: 分类

    private var categoryContent: some View {
        let tint = MobileChannelTint.color(for: channelKind)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if let hero = channelHome.focus.first {
                    // 和真实频道页一致：整屏轮播从屏幕顶端铺下来。
                    GeometryReader { proxy in
                        PhoneCinemaView.CinemaHeroCard(card: hero,
                                       width: proxy.size.width,
                                       height: 320,
                                       index: 0,
                                       total: channelHome.focus.count,
                                       active: true,
                                       frames: nil,
                                       tick: 0)
                    }
                    .frame(height: 320)
                } else {
                    // 邻频道数据还没回来：先铺满一块同高的深色，底部溶解，不露白条等补。
                    CinemaHeroPlaceholder(height: 320)
                }
                if !channelHome.summary.isEmpty {
                    ChannelSummaryLine(text: channelHome.summary, tint: tint, onClearDay: {})
                }
                ForEach(channelHome.blocks.prefix(2)) { block in
                    ChannelBlockSection(block: block, tint: tint, onOpen: { _ in })
                }
                if channelHome.blocks.isEmpty {
                    PhonePosterSkeletonGrid(rows: 3)
                        .padding(.horizontal, PhoneSpacing.page)
                }
            }
            .padding(.bottom, 24)
        }
        .scrollDisabled(true)
        .scrollIndicators(.hidden)
    }
}
#endif