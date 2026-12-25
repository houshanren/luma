#if os(iOS)
import SwiftUI
import UIKit
import Observation
import LumaDomain
import LumaMobileKit

/// 页面压在深色大图 / 视频上时，系统交给我们的那层 chrome 要跟着转深：
/// - 顶部：状态栏文字转白（首页 / 推荐），浅色模式下黑字压在暗画面上等于看不见；
/// - 底部：胶囊底栏转深色玻璃、文字转白（只有整屏压着视频的首页需要）。
@MainActor
@Observable
final class PhoneChromeModel {
    var lightStatusBar = false
    var darkTabBar = false
}

/// 分段控件：不再用灰底胶囊，改成「文字 + 金色短横」的极简分段，
/// 和底部栏、筛选轨同一套语言；选中靠字重与颜色区分。
struct PhoneSegmented<Item: Hashable>: View {
    let items: [Item]
    let label: (Item) -> String
    @Binding var selection: Item
    var compact = false
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                let active = item == selection
                Button {
                    guard !active else { return }
                    // 基础规则：任何分段切换都有一声轻触感 + 一段过渡，切页签不再生硬。
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.easeOut(duration: 0.2)) { selection = item }
                } label: {
                    VStack(spacing: 6) {
                        Text(label(item))
                            .font(.system(size: compact ? 13 : 15,
                                          weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? theme.text : theme.text2)
                        Capsule()
                            .fill(active ? theme.accent : .clear)
                            .frame(width: active ? 20 : 0, height: 2)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 胶囊 chip

/// 筛选 chip：没有底、没有描边，只有文字与选中时的一小段暮金横线。
/// 来源筛选在文字前加一颗色点，一眼能认出是哪个源。
struct PhoneChip: View {
    let text: String
    var selected = false
    var tint: Color?
    var dot: Color?
    /// 右侧小标签：用来标「主机」这类来源归属。
    var tag: String?
    var action: (() -> Void)?
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        Button {
            action?()
        } label: {
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    if let dot {
                        Circle()
                            .fill(selected ? theme.accent : dot)
                            .frame(width: 5, height: 5)
                    }
                    Text(text)
                        .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                    if let tag {
                        Text(tag)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(selected ? theme.accent : theme.text4)
                            .padding(.horizontal, 4)
                            .frame(height: 14)
                            .background(theme.surface3, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                .foregroundStyle(selected ? theme.text : theme.text2)
                .frame(height: 28)

                Capsule()
                    .fill(selected ? (tint ?? theme.accent) : .clear)
                    .frame(width: selected ? 16 : 0, height: 2)
            }
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.2), value: selected)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 首页轮播

/// 影院首页的滚动轮播：一屏一张推荐卡，自动轮播，拖动即暂停，页码点在卡片下方。
///
/// 卡片改用「虚化海报铺底 + 完整海报 + 信息」三层：
/// 站点的封面几乎都是 2:3 竖版，直接裁进 16:9 会把人物和片名切掉，
/// 现在背景是同一张图的虚化铺底，右侧再放一张完整海报，
/// 既不浪费大图，也不会把脸切一半。左上角是内角标（评分 / 更新进度），
/// 负责先把「值不值得点」说清楚。
struct PhoneHeroCarousel: View {
    struct Entry: Identifiable {
        let source: CatalogSource
        let item: CatalogItem
        var id: String { source.id.uuidString + "|" + item.id }
    }

    let entries: [Entry]
    var height: CGFloat = 196
    var onOpen: (Entry) -> Void

    @Environment(\.phoneTheme) private var theme
    @State private var current: String?
    @State private var autoTask: Task<Void, Never>?
    /// 有 TMDB 匹配时的横向剧照，key 是条目 id；没匹配到就沿用模糊海报铺底。
    @State private var backdrops: [String: String] = [:]

    private var activeID: String? { current ?? entries.first?.id }

    var body: some View {
        if !entries.isEmpty {
            VStack(spacing: 9) {
                GeometryReader { proxy in
                    // 卡片宽度 = 屏宽 - 两侧页边距，翻页时不会露出半张。
                    let width = max(1, proxy.size.width - PhoneSpacing.page * 2)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 10) {
                            ForEach(entries) { entry in
                                Button { onOpen(entry) } label: {
                                    card(entry, width: width)
                                }
                                .buttonStyle(PhonePressStyle())
                                .id(entry.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: scrollBinding)
                    .contentMargins(.horizontal, PhoneSpacing.page, for: .scrollContent)
                    .onScrollPhaseChange { _, phase in
                        // 手一碰就停自动轮播，松手停稳后再继续。
                        if phase == .interacting {
                            autoTask?.cancel()
                        } else if phase == .idle {
                            startAuto()
                        }
                    }
                    .onAppear { startAuto() }
                    .onDisappear { autoTask?.cancel() }
                }
                .frame(height: height)

                if entries.count > 1 { pageDots }
            }
            .task(id: entries.map(\.id).joined(separator: "|")) { await loadBackdrops() }
        }
    }

    /// 逐条补横向剧照：TMDB 一次 multi 搜索就能拿到电影 / 剧集的 backdrop。
    /// 没配 TMDB 或没匹配到就保持模糊铺底，不阻塞首屏。
    private func loadBackdrops() async {
        #if DEBUG
        // 截图用：SIMCTL_CHILD_LUMA_DEV_BACKDROP=<图片地址> 验证有剧照时的排版。
        if let forced = ProcessInfo.processInfo.environment["LUMA_DEV_BACKDROP"], !forced.isEmpty {
            backdrops = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, forced) })
            return
        }
        #endif
        guard MobileTMDB.isConfigured else { return }
        for entry in entries {
            guard !Task.isCancelled else { return }
            if let url = await MobileTMDBBackdrops.shared.backdrop(title: entry.item.title) {
                backdrops[entry.id] = url
            }
        }
    }

    private var scrollBinding: Binding<String?> {
        Binding(get: { activeID }, set: { current = $0 })
    }

    // MARK: - 卡片

    private func card(_ entry: Entry, width: CGFloat) -> some View {
        let backdrop = backdrops[entry.id]
        return ZStack {
            if let backdrop {
                // 1. 有横向剧照：直接铺满，这才是这块大图该有的样子。
                HeroArtwork(urlString: backdrop)
                    .frame(width: width, height: height)
                    .transition(.opacity)
            } else {
                // 1'. 只有竖版封面：放大虚化铺底，卡片不会露出灰条，人物也不会被硬裁。
                HeroArtwork(source: entry.source, urlString: entry.item.coverURL)
                    .frame(width: width, height: height)
                    .scaleEffect(1.35)
                    .blur(radius: 26)
                    .overlay(Color.black.opacity(0.32))
            }
            // 2. 压暗：整体自上而下渐暗，左下再压一层，
            //    标题压在浅色剧照（天空 / 雪景）上也读得清。
            LinearGradient(stops: [.init(color: .black.opacity(0.08), location: 0),
                                   .init(color: .black.opacity(0.16), location: 0.45),
                                   .init(color: .black.opacity(0.58), location: 0.78),
                                   .init(color: .black.opacity(0.88), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [.black.opacity(0.55), .black.opacity(0.18), .clear],
                           center: UnitPoint(x: 0.02, y: 0.96),
                           startRadius: 2,
                           endRadius: width * 0.95)
        }
        .frame(width: width, height: height)
        .animation(.easeOut(duration: 0.32), value: backdrop)
        .overlay(alignment: .topLeading) {
            badges(entry).padding(13)
        }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.item.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .shadow(color: .black.opacity(0.28), radius: 6, y: 2)
                metaLine(entry)
            }
            .padding(.leading, 13)
            .padding(.bottom, 13)
            .padding(.trailing, posterWidth + 26)
        }
        .overlay(alignment: .bottomTrailing) {
            poster(entry).padding(13)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(theme.isDark ? 0.45 : 0.16), radius: 14, y: 7)
    }

    /// 右侧的完整海报：让用户先看清是一部什么片，而不是一张被裁过的脸。
    private var posterWidth: CGFloat { (height - 26) * 2 / 3 }

    private func poster(_ entry: Entry) -> some View {
        HeroArtwork(source: entry.source, urlString: entry.item.coverURL)
            .frame(width: posterWidth, height: height - 26)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(0.5), radius: 10, y: 5)
    }

    /// 内角标：来源打头，后面跟上评分与更新进度。左上角永远有内容。
    @ViewBuilder
    private func badges(_ entry: Entry) -> some View {
        let score = Self.rating(in: entry.item.remark)
        let progress = Self.progressText(in: entry.item.remark)
        HStack(spacing: 5) {
            Text(entry.source.name).modifier(HeroBadge())
            if let score {
                HStack(spacing: 3) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(Color(red: 0.98, green: 0.80, blue: 0.42))
                    Text(score)
                }
                .modifier(HeroBadge())
            }
            if let progress {
                Text(progress).modifier(HeroBadge())
            }
        }
    }

    /// 标题下面只留一行「今天上新」这类时间，不再重复来源名。
    @ViewBuilder
    private func metaLine(_ entry: Entry) -> some View {
        if let fresh = freshness(entry.item) {
            Text(fresh)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
        }
    }

    /// 「3 天前更新」这类新鲜度：站点给了上架日期才显示。
    private func freshness(_ item: CatalogItem) -> String? {
        guard let date = item.publishedAt else { return nil }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day],
                                           from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: Date())).day ?? 0
        switch days {
        case ...0: return "今天上新"
        case 1...6: return "\(days) 天前更新"
        case 7...60: return "\(days / 7) 周前更新"
        default: return nil
        }
    }

    /// 从站点 remark 里抠出评分：「更新至 7 集 · 8.1 分」→ 8.1。
    private static func rating(in remark: String) -> String? {
        guard let range = remark.range(of: #"[0-9]+(\.[0-9]+)?\s*分"#,
                                       options: .regularExpression) else { return nil }
        return remark[range]
            .replacingOccurrences(of: "分", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// 评分之外的进度描述：「更新至 7 集」「已完结」。
    /// 「HD」「正片」这类画质词不是进度，做角标没有信息量，直接丢掉。
    private static func progressText(in remark: String) -> String? {
        var text = remark
        if let range = text.range(of: #"[0-9]+(\.[0-9]+)?\s*分"#, options: .regularExpression) {
            text.removeSubrange(range)
        }
        let noise: Set<String> = ["hd", "bd", "高清", "超清", "正片", "全集", "4k", "蓝光"]
        let words = text
            .split(whereSeparator: { "·、,，/| ".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !noise.contains($0.lowercased()) }
        guard !words.isEmpty else { return nil }
        let joined = words.joined(separator: " ")
        return joined.count > 14 ? String(joined.prefix(14)) + "…" : joined
    }

    private var pageDots: some View {
        HStack(spacing: 5) {
            ForEach(entries) { entry in
                Capsule()
                    .fill(activeID == entry.id ? theme.text : theme.text3.opacity(0.35))
                    .frame(width: activeID == entry.id ? 16 : 5, height: 3.5)
            }
        }
        .animation(.easeOut(duration: 0.2), value: current)
    }

    // MARK: - 自动轮播

    private func startAuto() {
        autoTask?.cancel()
        guard entries.count > 1 else { return }
        autoTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                advance()
            }
        }
    }

    private func advance() {
        guard let id = activeID,
              let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let next = entries[(index + 1) % entries.count]
        withAnimation(.easeInOut(duration: 0.45)) { current = next.id }
    }
}

/// 轮播卡里的内角标样式：深色玻璃 + 白字，任何海报上都稳。
private struct HeroBadge: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.white.opacity(0.95))
            .padding(.horizontal, 7)
            .frame(height: 20)
            .background(Color.black.opacity(0.40), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
    }
}

/// 轮播图用的海报视图：自己拉图、按 fill 铺满。
/// 不走 `CatalogArtwork` 的 `aspectRatio`，卡片尺寸怎么变都不会露底或错位。
/// `source` 为空时按普通外链（TMDB 剧照）取图。
private struct HeroArtwork: View {
    var source: CatalogSource? = nil
    let urlString: String
    @Environment(\.phoneTheme) private var theme
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    theme.surface2
                }
            }
            .clipped()
            .task(id: urlString) {
                if let source {
                    image = await MobileArtworkCache.shared.image(for: source, urlString: urlString)
                } else {
                    image = await MobileArtworkCache.shared.backdrop(forURL: urlString)
                }
            }
    }
}

// MARK: - 卡片按压样式

/// 海报卡按下时轻微缩小，点开前有手感；比 .plain 更接近 mac 的悬停反馈。
struct PhonePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

// MARK: - 顶部频道轨

/// 影院与全屏流共用的一条频道轨：字号、字重、下划线与滑动方式只有这一份。
/// `onImage` 为真时整条压在画面上，文字转白、下划线转白；否则用主题色 + 金色下划线。
struct PhoneChannelRail: View {
    var channels: [(key: String, title: String)]
    var activeKey: String
    /// 首尾是否留出页面边距：全屏流夹在两个圆按钮中间，只留 12。
    var horizontalPadding: CGFloat = 12
    var onImage: Bool = false
    var onSelect: (String) -> Void = { _ in }

    @Namespace private var underline
    @Environment(\.phoneTheme) private var theme

    private var normalColor: Color { onImage ? .white : theme.text }
    private var dimColor: Color { onImage ? .white.opacity(0.72) : theme.text3 }

    private var barFill: AnyShapeStyle {
        if onImage { return AnyShapeStyle(Color.white) }
        return AnyShapeStyle(LinearGradient(colors: [MobileTokens.Color.gold,
                                                     MobileTokens.Color.goldDeep],
                                            startPoint: .leading,
                                            endPoint: .trailing))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 17) {
                    ForEach(channels, id: \.key) { channel in
                        let active = channel.key == activeKey
                        Button {
                            guard !active else { return }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onSelect(channel.key)
                        } label: {
                            VStack(spacing: 4) {
                                Text(channel.title)
                                    .font(.system(size: active ? 17 : 13.5,
                                                  weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? normalColor : dimColor)
                                    .shadow(color: onImage ? .black.opacity(0.5) : .clear,
                                            radius: 4, y: 1)
                                    // 选中会变大一号：给定高、按底边对齐，整条的字基线才不会跳。
                                    .frame(height: 21, alignment: .bottom)
                                ZStack {
                                    Capsule()
                                        .fill(Color.clear)
                                        .frame(width: 16, height: 2.5)
                                    if active {
                                        Capsule()
                                            .fill(barFill)
                                            .frame(width: 16, height: 2.5)
                                            .shadow(color: onImage ? .black.opacity(0.25) : .clear,
                                                    radius: 2, y: 1)
                                            .matchedGeometryEffect(id: "channel-underline", in: underline)
                                    }
                                }
                                .frame(height: 2.5)
                            }
                            .frame(height: 40)
                            .padding(.horizontal, 1)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(channel.key)
                    }
                }
                .padding(.horizontal, horizontalPadding)
            }
            // 切到靠后的频道时把它滚进可见范围，不用自己扒着找。
            .onChange(of: activeKey) { _, key in
                withAnimation(.easeInOut(duration: 0.22)) {
                    proxy.scrollTo(key, anchor: .center)
                }
            }
            // 冷启动就停在靠后的频道（比如上次看到体育）时，也让它在可见位置：
            // 不带 anchor 只滚到刚好露出，停在「首页」时是原地不动。
            .onAppear {
                DispatchQueue.main.async { proxy.scrollTo(activeKey) }
            }
        }
    }
}

// MARK: - 影院顶部浮层

/// 影院所有页面共用的一条顶栏：左 `≡`、中间频道、右「搜索 + 竖向三点」。
/// 整条压在内容上，背景只做一层从上到下的渐隐（压图用黑、浅色页用底色），
/// 所以每一页都是穿透到顶部的。
struct PhoneCinemaTopBar: View {
    var channels: [(key: String, title: String)]
    var activeKey: String
    /// 压在画面 / 轮播图上时：文字转白、按钮用半透明黑底。
    var onImage: Bool = false
    var onMenu: () -> Void = {}
    var onSelectChannel: (String) -> Void = { _ in }
    var onSearch: () -> Void = {}
    var onMore: () -> Void = {}

    @Environment(\.phoneTheme) private var theme

    private var scrim: Color { onImage ? Color.black.opacity(0.52) : theme.bg }

    var body: some View {
        HStack(spacing: 8) {
            button("line.3.horizontal", size: 16, label: "菜单", action: onMenu)

            PhoneChannelRail(channels: channels,
                             activeKey: activeKey,
                             horizontalPadding: 2,
                             onImage: onImage,
                             onSelect: onSelectChannel)
                .frame(maxWidth: .infinity)
                .frame(height: 40)

            button("magnifyingglass", size: 15, label: "搜索", action: onSearch)
            button("ellipsis", size: 13, rotated: true, label: "全部频道", action: onMore)
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .background(alignment: .top) {
            LinearGradient(colors: [scrim, scrim.opacity(0)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: onImage ? 160 : 118)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
    }

    private func button(_ name: String,
                        size: CGFloat,
                        rotated: Bool = false,
                        label: String,
                        action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            Image(systemName: name)
                .font(.system(size: size, weight: .semibold))
                .rotationEffect(.degrees(rotated ? 90 : 0))
                .foregroundStyle(onImage ? Color.white : theme.text)
                .shadow(color: onImage ? .black.opacity(0.35) : .clear, radius: 4, y: 1)
                .frame(width: 36, height: 36)
                .background(Circle().fill(onImage ? Color.black.opacity(0.30) : theme.surface2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: - 页面标题区

struct PhonePageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(PhoneFont.title).foregroundStyle(theme.text)
                Text(subtitle).font(PhoneFont.caption).foregroundStyle(theme.text3)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }
}

// MARK: - 圆形工具按钮

struct PhoneCircleButton: View {
    let systemImage: String
    var tinted = false
    var action: () -> Void
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(tinted ? theme.accent : theme.text2)
                .frame(width: 34, height: 34)
                .background(tinted ? theme.accentSoft : theme.surface, in: Circle())
                .overlay(Circle().stroke(theme.line, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 空态（原型：虚线卡 + 图标块 + 标题 + 说明 + 按钮）

struct PhoneEmptyState: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            // 一枚「光圈」代替灰色方块：暖金渐变圆底 + 一圈留白的弧线，空态也像一件东西。
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [MobileBrand.gold.opacity(0.22), theme.accent.opacity(0.05)],
                                         startPoint: .topLeading,
                                         endPoint: .bottomTrailing))
                    .frame(width: 60, height: 60)
                Circle()
                    .trim(from: 0.08, to: 0.42)
                    .stroke(MobileBrand.gold.opacity(0.55),
                            style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                    .frame(width: 74, height: 74)
                    .rotationEffect(.degrees(-24))
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(theme.accent)
            }
            .padding(.bottom, 2)

            Text(title).font(PhoneFont.section).foregroundStyle(theme.text)
            Text(message)
                .font(PhoneFont.caption)
                .foregroundStyle(theme.text3)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .background(theme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 30)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(theme.line2, style: StrokeStyle(lineWidth: 0.5, dash: [4, 4]))
        }
        .padding(.horizontal, PhoneSpacing.page)
    }
}

/// 读取中：与空态同一张卡，只把图标换成一枚呼吸的进度环。
struct PhoneLoadingCard: View {
    let title: String
    var message: String = ""
    @Environment(\.phoneTheme) private var theme
    @State private var spin = false

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(theme.accentSoft)
                    .frame(width: 60, height: 60)
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: 60, height: 60)
                    .rotationEffect(.degrees(spin ? 360 : 0))
            }
            .onAppear {
                withAnimation(.linear(duration: 1).repeatForever(autoreverses: false)) { spin = true }
            }
            Text(title).font(PhoneFont.section).foregroundStyle(theme.text)
            if !message.isEmpty {
                Text(message)
                    .font(PhoneFont.caption)
                    .foregroundStyle(theme.text3)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.vertical, 30)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(theme.line2, style: StrokeStyle(lineWidth: 0.5, dash: [4, 4]))
        }
        .padding(.horizontal, PhoneSpacing.page)
    }
}

// MARK: - Sheet 骨架

struct PhoneSheet<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var content: () -> Content
    var footer: (() -> AnyView)? = nil

    @Environment(\.phoneTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Capsule().fill(theme.line2).frame(width: 36, height: 4).padding(.top, 8)
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(PhoneFont.sheetTitle).foregroundStyle(theme.text)
                Spacer()
                Button("关闭") { dismiss() }
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.accent)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            if let subtitle {
                Text(subtitle)
                    .font(PhoneFont.caption)
                    .foregroundStyle(theme.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
            }
            ScrollView {
                VStack(spacing: 0) { content() }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
            }
            if let footer {
                footer().padding(.horizontal, 18).padding(.bottom, 8)
            }
        }
        .background(theme.bg)
        .presentationBackground(theme.bg)
        .presentationDetents([.fraction(0.72), .large])
        .presentationCornerRadius(PhoneSpacing.sheetRadius)
        .presentationDragIndicator(.hidden)
    }
}

/// Sheet 里的一行：图标 + 主标题 + 副标题 + 右侧值 + 分隔线。
struct PhoneSheetRow: View {
    let icon: String
    let title: String
    var subtitle: String?
    var value: String?
    var danger = false
    var action: (() -> Void)?
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        Button {
            action?()
        } label: {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(danger ? theme.danger.opacity(0.1) : theme.surface2)
                    .frame(width: 30, height: 30)
                    .overlay(Image(systemName: icon)
                        .font(.system(size: 13))
                        .foregroundStyle(danger ? theme.danger : theme.text2))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(danger ? theme.danger : theme.text)
                    if let subtitle {
                        Text(subtitle).font(.system(size: 10.5)).foregroundStyle(theme.text4)
                    }
                }
                Spacer(minLength: 6)
                if let value {
                    Text(value).font(.system(size: 11.5)).foregroundStyle(theme.text3)
                }
                if action != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.text4)
                }
            }
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5).padding(.leading, 41)
        }
    }
}

/// Sheet 里的开关行。
struct PhoneToggleRow: View {
    let title: String
    var subtitle: String?
    @Binding var isOn: Bool
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5)).foregroundStyle(theme.text)
                if let subtitle {
                    Text(subtitle).font(.system(size: 10.5)).foregroundStyle(theme.text4)
                }
            }
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .tint(theme.accent)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.line).frame(height: 0.5)
        }
    }
}

// MARK: - 流式 chips（最近搜索 / 标签云）

struct FlowChips: View {
    let items: [String]
    let action: (String) -> Void
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 8)],
                  alignment: .leading, spacing: 8) {
            ForEach(items, id: \.self) { item in
                Button { action(item) } label: {
                    Text(item)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text2)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(theme.surface2, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - 搜索范围胶囊（全库搜索 / 电视搜索共用）

/// 范围胶囊：选中时实底反白，未选中给一层薄边。
/// 影院 / 资源 / 电视三个搜索入口都用它，样式只维护这一份。
struct SearchScopeCapsule: View {
    let title: String
    var selected: Bool
    var action: () -> Void
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? .white : theme.text2)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background {
                    if selected {
                        Capsule().fill(theme.accent)
                    } else {
                        Capsule().fill(theme.surface2)
                    }
                }
                .overlay {
                    if !selected {
                        Capsule().stroke(theme.line, lineWidth: 0.5)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - 最近搜索（默认 10 个，其余折叠，可展开 / 可删）

/// 搜索历史胶囊：默认只露前 10 个，多出来的折起；单条带 ×，整组可清空。
struct RecentSearchChips: View {
    let words: [String]
    var onPick: (String) -> Void
    var onDelete: (String) -> Void
    var onClear: () -> Void

    @State private var expanded = false
    @Environment(\.phoneTheme) private var theme

    private var visible: [String] {
        expanded ? words : Array(words.prefix(MobileSearchHistory.collapsedCount))
    }

    private var hiddenCount: Int {
        max(0, words.count - MobileSearchHistory.collapsedCount)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("最近搜索")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
                Button(action: onClear) {
                    Text("清空")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text4)
                }
                .buttonStyle(.plain)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 7)],
                      alignment: .leading, spacing: 7) {
                ForEach(visible, id: \.self) { word in
                    chip(word)
                }
            }

            if hiddenCount > 0 {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text(expanded ? "收起" : "还有 \(hiddenCount) 个")
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .semibold))
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text3)
                    .padding(.top, 1)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func chip(_ word: String) -> some View {
        HStack(spacing: 0) {
            Button { onPick(word) } label: {
                Text(word)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text2)
                    .lineLimit(1)
                    .padding(.leading, 12)
                    .padding(.trailing, 5)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { onDelete(word) } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(theme.text4)
                    .frame(width: 20, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除 \(word)")
        }
        .background(theme.surface2, in: Capsule())
    }
}

// MARK: - 左滑删除

/// 同一张卡片里的多行共享一个展开状态：同一时间只允许一行露出删除块，
/// 划第二行时第一行自动收回，免得一屏开着好几个红色块。
@MainActor
@Observable
final class PhoneSwipeCoordinator {
    fileprivate var openID: String?
}

/// 左滑露出删除：内容跟着手指走，右侧渐显一枚珊瑚到朱红的删除块。
/// 划到 1.15 倍宽度会「上膛」——图标实心、阴影加深、一次中等震动；
/// 这时松手直接删，没过线的松手停在标准宽度，点行内任意处收回。
/// 只接管横向意图（|dx| > |dy|），竖向滑动照旧交给外层 ScrollView。
struct PhoneSwipeDelete<Content: View>: View {
    let id: String
    var coordinator: PhoneSwipeCoordinator
    var revealWidth: CGFloat = 82
    var onDelete: () -> Void
    @ViewBuilder var content: () -> Content

    @Environment(\.phoneTheme) private var theme
    @State private var offset: CGFloat = 0
    @State private var dragging = false
    @State private var armed = false
    @State private var committed = false

    private var isOpen: Bool { coordinator.openID == id }

    private var progress: CGFloat {
        min(1, max(0, -offset / revealWidth))
    }

    private var spring: Animation {
        .spring(response: 0.34, dampingFraction: 0.82)
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            deleteBackdrop
            content()
                .offset(x: offset)
                .overlay {
                    if isOpen && !dragging {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { close() }
                    }
                }
                .simultaneousGesture(dragGesture)
        }
        .clipped()
        .simultaneousGesture(
            // 点别的行时先把已经展开的那行收回，避免一屏开着红色块就去下一页。
            TapGesture().onEnded {
                guard let open = coordinator.openID, open != id else { return }
                coordinator.openID = nil
            }
        )
        .onChange(of: coordinator.openID) { _, newValue in
            guard newValue != id, offset != 0, !dragging else { return }
            withAnimation(spring) { offset = 0 }
        }
        .accessibilityAction(named: "删除") { commit() }
    }

    /// 删除块：宽度固定，靠进度淡入并轻微放大；上膛后换成实心垃圾桶。
    private var deleteBackdrop: some View {
        Button(action: commit) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(LinearGradient(colors: [Color(red: 0.937, green: 0.478, blue: 0.365),
                                                  theme.danger],
                                         startPoint: .topLeading,
                                         endPoint: .bottomTrailing))
                    .shadow(color: theme.danger.opacity(armed ? 0.5 : 0.16),
                            radius: armed ? 12 : 5, y: 2)
                HStack(spacing: 5) {
                    Image(systemName: armed ? "trash.fill" : "trash")
                        .font(.system(size: 12, weight: .semibold))
                        .scaleEffect(armed ? 1.16 : 1)
                    Text("删除")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
            }
            .frame(width: revealWidth - 8, height: 44)
            .scaleEffect(0.86 + 0.14 * progress, anchor: .trailing)
            .opacity(Double(min(1, progress * 1.8)))
        }
        .buttonStyle(.plain)
        .padding(.trailing, 8)
        .frame(maxHeight: .infinity)
        .allowsHitTesting(progress > 0.05)
        .accessibilityLabel("删除")
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard !committed else { return }
                if !dragging {
                    // 先判方向：竖向滑动不接管，滚动列表不受影响。
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    dragging = true
                    coordinator.openID = id
                }
                let base: CGFloat = isOpen ? -revealWidth : 0
                var next = base + value.translation.width
                // 已经收回到 0 之后继续往右：加阻尼，避免整行被拖出卡片。
                if next > 0 { next *= 0.22 }
                // 往左超过 1.4 倍后同样加阻尼，删除块只再撑开一点。
                let limit = revealWidth * 1.4
                if next < -limit { next = -limit + (next + limit) * 0.18 }
                offset = next

                let shouldArm = -next >= revealWidth * 1.15
                if shouldArm != armed {
                    armed = shouldArm
                    UIImpactFeedbackGenerator(style: shouldArm ? .medium : .light).impactOccurred()
                }
            }
            .onEnded { value in
                guard dragging else { return }
                dragging = false
                let projected = offset + min(0, value.predictedEndTranslation.width) * 0.2
                if !committed, armed || -projected >= revealWidth * 1.15 {
                    commit()
                } else if !committed, -projected >= revealWidth * 0.5 {
                    withAnimation(spring) { offset = -revealWidth }
                } else {
                    withAnimation(spring) { offset = 0 }
                    coordinator.openID = nil
                }
                armed = false
            }
    }

    private func close() {
        withAnimation(spring) { offset = 0 }
        coordinator.openID = nil
    }

    /// 删除：先让整行滑出，再交回数据层；成功震动放在滑出同帧，手感跟得上。
    private func commit() {
        guard !committed else { return }
        committed = true
        armed = false
        coordinator.openID = nil
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.easeIn(duration: 0.16)) { offset = -420 }
        withAnimation(.easeOut(duration: 0.2)) { onDelete() }
    }
}

// MARK: - Toast

struct PhoneToastView: View {
    let message: String
    @Environment(\.phoneTheme) private var theme

    var body: some View {
        Text(message)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Color(red: 0.957, green: 0.961, blue: 0.969))
            .padding(.horizontal, 17)
            .padding(.vertical, 10)
            .background(Color(red: 0.078, green: 0.090, blue: 0.114).opacity(0.94), in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}
#endif