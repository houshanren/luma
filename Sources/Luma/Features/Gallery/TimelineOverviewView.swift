import AppKit
import SwiftUI
import LumaDomain

/// 总览卡片的拼图底板：1～4 张照片铺满卡片。
private struct TimelineMosaic: View {
    let photos: [PhotoItem]
    /// 卡片实际尺寸（pt）：决定解码档位，大卡不再用 220pt 的封面图放大到糊。
    var pixelSide: CGFloat = 220

    private let gap: CGFloat = 3

    var body: some View {
        let items = Array(photos.prefix(4))
        Group {
            switch items.count {
            case 0:
                Color(nsColor: .quaternaryLabelColor).opacity(0.25)
            case 1:
                cell(items[0])
            case 2:
                HStack(spacing: gap) {
                    cell(items[0])
                    cell(items[1])
                }
            case 3:
                HStack(spacing: gap) {
                    cell(items[0])
                    VStack(spacing: gap) {
                        cell(items[1])
                        cell(items[2])
                    }
                }
            default:
                VStack(spacing: gap) {
                    HStack(spacing: gap) {
                        cell(items[0])
                        cell(items[1])
                    }
                    HStack(spacing: gap) {
                        cell(items[2])
                        cell(items[3])
                    }
                }
            }
        }
    }

    private func cell(_ photo: PhotoItem) -> some View {
        PhotoThumbnailView(photo: photo, purpose: .cover(pixelSide))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // 原图比例与格子不一致时必须裁掉溢出部分，否则会画到卡片外面。
            .clipped()
    }
}

private enum TimelineMetrics {
    static let gap: CGFloat = 14
    static let horizontal: CGFloat = 20

    static func columns(contentWidth: CGFloat, minCardWidth: CGFloat) -> Int {
        max(2, Int((contentWidth + gap) / (minCardWidth + gap)))
    }

    static func cardWidth(contentWidth: CGFloat, columns: Int) -> CGFloat {
        max(80, (contentWidth - gap * CGFloat(columns - 1)) / CGFloat(columns))
    }
}

/// 「年」总览的一张年卡：左侧年份 + 张数，右侧 2×2 拼图。
/// 对齐系统「照片」的年视图：信息与照片分区，不在照片上压渐变。
private struct YearOverviewCard: View {
    let title: String
    let subtitle: String
    let photos: [PhotoItem]
    let width: CGFloat
    let height: CGFloat
    let action: () -> Void

    @Environment(AppSettings.self) private var settings
    @State private var hovering = false

    private var corner: CGFloat { max(10, settings.cardRadius) }
    private var titleSize: CGFloat {
        min(48, max(26, height * 0.26))
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: titleSize, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)
                    Text(subtitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(width: max(88, width * 0.28), alignment: .leading)

                TimelineMosaic(photos: Array(photos.prefix(4)),
                               pixelSide: max(220, height * 1.3))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: max(8, corner - 3), style: .continuous))
            }
            .padding(12)
            .frame(width: width, height: height, alignment: .leading)
            // 卡片内的任何溢出都裁掉：图片不能盖住圆角、更不能超过卡片高度。
            .clipped()
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(hovering ? settings.accentColor.opacity(0.5) : Color.primary.opacity(0.07),
                              lineWidth: hovering ? 1.2 : 0.5)
        }
        // 悬停只提亮：不缩放、不加箭头。
        .brightness(hovering ? 0.05 : 0)
        .shadow(color: .black.opacity(hovering ? 0.18 : 0.07),
                radius: hovering ? 12 : 5,
                y: hovering ? 6 : 2)
        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .onHover { hovering = $0 }
        .animation(settings.motion.hover, value: hovering)
        // 捏合放大：下钻到这一年的月视图（与点卡片的结果一致）。
        .simultaneousGesture(
            MagnifyGesture(minimumScaleDelta: 0.02)
                .onEnded { value in
                    if value.magnification >= 1.08 { action() }
                }
        )
        .help(title)
    }
}

/// 月视图里的一天：一格一张封面，统一比例；日期与张数做成左上角胶囊。
private struct DayTile: View {
    let day: MonthDay
    let width: CGFloat
    let height: CGFloat
    let onOpen: () -> Void
    let onZoomIn: () -> Void
    let onZoomOut: () -> Void

    @Environment(AppSettings.self) private var settings
    @State private var hovering = false

    private var corner: CGFloat { max(8, settings.cardRadius) }

    var body: some View {
        Button(action: onOpen) {
            Group {
                if let cover = day.photos.first {
                    PhotoThumbnailView(photo: cover, purpose: .cover(max(260, width * 1.4)))
                } else {
                    Color(nsColor: .quaternaryLabelColor).opacity(0.3)
                }
            }
            .frame(width: width, height: height)
            .clipped()
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                Text(day.title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                Text("\(day.count) 张")
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.82))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(.black.opacity(0.46), in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
            }
            .padding(9)
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(hovering ? settings.accentColor.opacity(0.5) : Color.white.opacity(0.08),
                              lineWidth: hovering ? 1.2 : 0.5)
        }
        .brightness(hovering ? 0.07 : 0)
        .shadow(color: .black.opacity(hovering ? 0.2 : 0.1),
                radius: hovering ? 10 : 4,
                y: hovering ? 5 : 1)
        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .onHover { hovering = $0 }
        .animation(settings.motion.hover, value: hovering)
        // 连续缩放：放大进入那一天的网格，缩小回到年视图。
        .simultaneousGesture(
            MagnifyGesture(minimumScaleDelta: 0.02)
                .onEnded { value in
                    if value.magnification >= 1.08 {
                        onZoomIn()
                    } else if value.magnification <= 0.92 {
                        onZoomOut()
                    }
                }
        )
        .help(day.title)
    }
}

/// 月视图里的一天：样本最多 4 张，`count` 是当天真实总数。
struct MonthDay: Identifiable {
    let id: String
    let title: String
    let count: Int
    let photos: [PhotoItem]
}

/// 年总览的一项。
private struct YearEntry: Identifiable {
    let id: String
    let title: String
    let count: Int
    let photos: [PhotoItem]
}

/// 月总览的一个月。`days == nil` 表示直连系统图库时逐天数据还没取到。
private struct MonthEntry: Identifiable {
    let id: String
    let title: String
    let count: Int
    let days: [MonthDay]?
    let cover: PhotoItem?
}

/// 年 / 月总览**共用一个滚动视图**。
///
/// 以前年、月是两个独立的 `ScrollView`，切换档位等于整页重建：滚动位置、滚动惯性、
/// 甚至可见内容的加载都要重来，看起来就是"跳页"。现在两档由同一个视图按
/// `store.grouping` 组织内容，滚动容器只创建一次，换档只换内容并回到同一个锚点。
/// 对应官方 `PXZoomablePhotosLayout` 里"同一滚动里换档"的行为（网格档仍是独立渲染引擎）。
struct TimelineOverviewScroll: View {
    @Environment(LibraryStore.self) private var store
    let width: CGFloat

    /// 顶部可见的年份 / 月份：换档时用它做锚点。
    @State private var topVisibleYear: String?
    @State private var topVisibleMonthID: String?

    private var contentWidth: CGFloat { max(280, width - TimelineMetrics.horizontal * 2) }
    private var dayColumns: Int {
        TimelineMetrics.columns(contentWidth: contentWidth, minCardWidth: 190)
    }
    private var tileWidth: CGFloat {
        TimelineMetrics.cardWidth(contentWidth: contentWidth, columns: dayColumns)
    }
    private var tileHeight: CGFloat { tileWidth * 0.78 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if store.grouping == .years {
                        yearsGrid
                    } else {
                        monthsSections
                    }
                    Color.clear.frame(height: 70)
                }
            }
            .scrollIndicators(.automatic)
            .onAppear { consumeScrollTarget(proxy) }
            .onChange(of: store.scrollTargetSection) { _, _ in consumeScrollTarget(proxy) }
            .onChange(of: store.grouping) { _, newValue in restoreAnchor(for: newValue, proxy: proxy) }
            .task(id: store.overviewKey) { store.reloadOverviewIfNeeded() }
            .overlay {
                if store.usesSQLOverview, store.isOverviewLoading,
                   store.grouping == .years ? store.yearBuckets.isEmpty : store.monthGroups.isEmpty {
                    ProgressView()
                        .controlSize(.large)
                }
            }
        }
    }

    // MARK: 年

    @ViewBuilder
    private var yearsGrid: some View {
        let columns = TimelineMetrics.columns(contentWidth: contentWidth, minCardWidth: 340)
        let cardWidth = TimelineMetrics.cardWidth(contentWidth: contentWidth, columns: columns)
        let zoom = min(2.0, max(0.55, CGFloat(store.thumbSize) / 132))
        let cardHeight = min(420, max(150, cardWidth * 0.52 * zoom))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: TimelineMetrics.gap),
                                 count: columns),
                  spacing: TimelineMetrics.gap) {
            ForEach(yearEntries) { entry in
                YearOverviewCard(title: entry.title,
                                 subtitle: "\(entry.count.formatted()) 个项目",
                                 photos: entry.photos,
                                 width: cardWidth,
                                 height: cardHeight) {
                    if let year = Int(entry.id) { store.openMonths(of: year) }
                }
                .id(entry.id)
                .frame(maxWidth: .infinity)
                .onAppear { topVisibleYear = entry.id }
            }
        }
        .padding(.horizontal, TimelineMetrics.horizontal)
        .padding(.top, 16)
        .padding(.bottom, 24)
    }

    // MARK: 月

    @ViewBuilder
    private var monthsSections: some View {
        ForEach(monthEntries) { month in
            Section {
                Group {
                    if let days = month.days, !days.isEmpty {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: TimelineMetrics.gap),
                                                 count: dayColumns),
                                  spacing: TimelineMetrics.gap) {
                            ForEach(days) { day in
                                DayTile(day: day,
                                        width: tileWidth,
                                        height: tileHeight,
                                        onOpen: {
                                            if let first = day.photos.first {
                                                store.openAllPhotos(at: first.id)
                                            }
                                        },
                                        onZoomIn: {
                                            if let first = day.photos.first {
                                                store.openAllPhotos(at: first.id)
                                            }
                                        },
                                        onZoomOut: {
                                            if let year = Int(day.id.split(separator: "-").first ?? "") {
                                                store.openYears(anchoredAt: year)
                                            }
                                        })
                            }
                        }
                    } else {
                        monthPlaceholder(month)
                    }
                }
                .padding(.horizontal, TimelineMetrics.horizontal)
                .padding(.bottom, 24)
                .task {
                    if store.isDirectSystemIndex { store.ensureDirectMonthDays(monthID: month.id) }
                }
            } header: {
                SectionHeaderView(title: month.title, count: month.count)
                    .onAppear { topVisibleMonthID = month.id }
            }
            .id(month.id)
        }
    }

    /// 直连系统图库时逐天数据还没到：整月一张占位卡，到了再换成日格子。
    private func monthPlaceholder(_ month: MonthEntry) -> some View {
        Button {
            if let cover = month.cover { store.openAllPhotos(at: cover.id) }
        } label: {
            Group {
                if let cover = month.cover {
                    PhotoThumbnailView(photo: cover, purpose: .cover(max(320, tileHeight * 2)))
                        .frame(width: contentWidth, height: tileHeight * 1.6)
                        .clipped()
                } else {
                    Color(nsColor: .quaternaryLabelColor).opacity(0.25)
                        .frame(width: contentWidth, height: tileHeight * 1.2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: 数据

    private var yearEntries: [YearEntry] {
        if store.usesSQLOverview {
            return store.yearBuckets.map {
                YearEntry(id: $0.id,
                          title: $0.title,
                          count: $0.count,
                          photos: Array($0.photos.prefix(4)))
            }
        }
        return store.sections.compactMap { section in
            guard !section.photos.isEmpty else { return nil }
            return YearEntry(id: section.id,
                             title: section.title ?? "\(section.id)年",
                             count: section.photos.count,
                             photos: Array(section.photos.prefix(4)))
        }
    }

    private var monthEntries: [MonthEntry] {
        if store.usesSQLOverview {
            return store.monthGroups.map { month in
                let days: [MonthDay]? = {
                    if store.isDirectSystemIndex {
                        return store.directMonthDays(monthID: month.id)?.map {
                            MonthDay(id: $0.id, title: $0.title, count: $0.count, photos: $0.photos)
                        }
                    }
                    return month.days.map {
                        MonthDay(id: $0.id, title: $0.title, count: $0.count, photos: $0.photos)
                    }
                }()
                return MonthEntry(id: month.id,
                                  title: month.title,
                                  count: month.count,
                                  days: days,
                                  cover: month.samples.first)
            }
        }
        return store.sections.compactMap { section in
            guard !section.photos.isEmpty else { return nil }
            return MonthEntry(id: section.id,
                              title: section.title ?? section.id,
                              count: section.photos.count,
                              days: dayGroups(in: section.photos),
                              cover: section.photos.first)
        }
    }

    private func dayGroups(in photos: [PhotoItem]) -> [MonthDay] {
        let calendar = Calendar.current
        var order: [String] = []
        var buckets: [String: [PhotoItem]] = [:]
        var titles: [String: String] = [:]
        for photo in photos {
            let parts = calendar.dateComponents([.year, .month, .day], from: photo.capturedAt)
            let key = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
            if buckets[key] == nil {
                buckets[key] = []
                order.append(key)
                titles[key] = "\(parts.day ?? 0)日"
            }
            buckets[key]?.append(photo)
        }
        return order.compactMap { key in
            guard let items = buckets[key], let title = titles[key] else { return nil }
            return MonthDay(id: key, title: title, count: items.count, photos: items)
        }
    }

    // MARK: 滚动锚点

    private func consumeScrollTarget(_ proxy: ScrollViewProxy) {
        guard let target = store.scrollTargetSection else { return }
        DispatchQueue.main.async {
            withAnimation(.snappy(duration: 0.28)) {
                proxy.scrollTo(target, anchor: .top)
            }
            store.scrollTargetSection = nil
        }
    }

    /// 换档时把视野停在同一段时间上：进月档就落到当前年，回年档就落到当前月所属的年。
    private func restoreAnchor(for level: GridGrouping, proxy: ScrollViewProxy) {
        // 已经有明确目标（点年卡 / 捏合）时以目标为准。
        guard store.scrollTargetSection == nil else { return }
        let target: String? = {
            if level == .months {
                guard let year = topVisibleYear else { return nil }
                return monthEntries.first(where: { $0.id.hasPrefix("\(year)-") })?.id ?? year
            }
            return topVisibleMonthID.map { String($0.prefix(4)) }
        }()
        guard let target else { return }
        DispatchQueue.main.async {
            withAnimation(.snappy(duration: 0.25)) {
                proxy.scrollTo(target, anchor: .top)
            }
        }
    }
}