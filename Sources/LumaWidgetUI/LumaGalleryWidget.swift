import SwiftUI
import WidgetKit
import LumaDomain

/// 图库组件：回忆拼图与每日精选。
public struct LumaGalleryWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LumaGallery", provider: LumaFeedProvider(refreshMinutes: 180)) { entry in
            GalleryWidgetView(entry: entry)
        }
        .configurationDisplayName("拾光 · 图库")
        .description("最近的回忆与每天换一批的精选照片。")
        .supportedFamilies(Self.families)
        .contentMarginsDisabled()
    }

    static var families: [WidgetFamily] {
        #if os(iOS)
        [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge,
         .accessoryCircular, .accessoryRectangular, .accessoryInline]
        #else
        [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]
        #endif
    }
}

private struct GalleryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LumaWidgetEntry

    private var memory: WidgetFeed.Memory? { entry.feed.memories.first }
    private var paths: [String] {
        let memoryPaths = memory?.imagePaths ?? []
        let dailyPaths = entry.feed.daily.compactMap(\.imagePath)
        return (memoryPaths + dailyPaths).reduce(into: [String]()) { result, path in
            guard !result.contains(path) else { return }
            result.append(path)
        }
    }

    var body: some View {
        Group {
            #if os(iOS)
            switch family {
            case .accessoryCircular:
                circular
            case .accessoryRectangular:
                rectangular
            case .accessoryInline:
                Text("拾光 · \(entry.feed.totalCount.formatted()) 张照片")
                    .containerBackground(for: .widget) { Color.clear }
            default:
                system
            }
            #else
            system
            #endif
        }
        .widgetURL(URL(string: "luma://gallery"))
    }

    // MARK: - 主屏幕

    @ViewBuilder
    private var system: some View {
        switch family {
        case .systemSmall:
            small
        case .systemMedium:
            medium
        case .systemExtraLarge:
            grid(columns: 5, cells: 10, title: memory?.title ?? "每日精选")
        default:
            grid(columns: 3, cells: 9, title: memory?.title ?? "每日精选")
        }
    }

    private var small: some View {
        ZStack(alignment: .bottomLeading) {
            if paths.isEmpty, entry.feed.totalCount == 0 {
                WidgetEmptyState(icon: "photo.on.rectangle.angled", text: "打开拾光后自动更新")
            } else {
                GalleryMosaic(paths: paths, columns: 2)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.72)],
                           startPoint: .center,
                           endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                Text(memory?.title ?? "每日精选")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(memory?.subtitle ?? "\(entry.feed.totalCount.formatted()) 张照片")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
            }
            .padding(11)
        }
        .lumaWidgetBackground(WidgetBrand.amber)
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(icon: "sparkles",
                         title: memory?.title ?? "每日精选",
                         tint: WidgetBrand.amber,
                         trailing: "\(entry.feed.totalCount.formatted()) 张")
            HStack(spacing: 4) {
                WidgetImage(file: paths[widgetIndex: 0], cornerRadius: 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottomLeading) {
                        if let subtitle = memory?.subtitle {
                            Text(subtitle)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.9))
                                .lineLimit(1)
                                .padding(7)
                                .background(LinearGradient(colors: [.clear, .black.opacity(0.65)],
                                                           startPoint: .top,
                                                           endPoint: .bottom))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(spacing: 4) {
                    WidgetImage(file: paths[widgetIndex: 1], cornerRadius: 9)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    WidgetImage(file: paths[widgetIndex: 2], cornerRadius: 9)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxWidth: .infinity)
            }
            .frame(maxHeight: .infinity)
        }
        .padding(12)
        .lumaWidgetBackground(WidgetBrand.amber)
    }

    private func grid(columns: Int, cells: Int, title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(icon: "square.grid.2x2",
                         title: title,
                         tint: WidgetBrand.amber,
                         trailing: "\(entry.feed.totalCount.formatted()) 张")
            if paths.isEmpty, entry.feed.totalCount == 0 {
                WidgetEmptyState(icon: "photo.on.rectangle.angled", text: "打开拾光后自动更新")
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4),
                                         count: columns),
                          spacing: 4) {
                    ForEach(0..<cells, id: \.self) { index in
                        WidgetImage(file: paths[widgetIndex: index], cornerRadius: 6)
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(12)
        .lumaWidgetBackground(WidgetBrand.amber)
    }

    // MARK: - 锁屏 / 小组件配件

    #if os(iOS)
    private var circular: some View {
        Gauge(value: Double(min(entry.feed.totalCount, 1000)), in: 0...1000) {
            Image(systemName: "photo.on.rectangle.angled")
        } currentValueLabel: {
            Text(entry.feed.totalCount > 999 ? "999+" : "\(entry.feed.totalCount)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .containerBackground(for: .widget) { AccessoryWidgetBackground() }
    }

    private var rectangular: some View {
        HStack(spacing: 7) {
            Image(systemName: "sparkles")
                .font(.system(size: 14, weight: .medium))
            VStack(alignment: .leading, spacing: 1) {
                Text(memory?.title ?? "拾光图库")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(memory?.subtitle ?? "\(entry.feed.totalCount.formatted()) 张照片")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .containerBackground(for: .widget) { AccessoryWidgetBackground() }
    }
    #endif
}

private struct GalleryMosaic: View {
    var paths: [String]
    var columns: Int

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 3
            let columnWidth = (proxy.size.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
            let rows = max(2, Int(ceil(Double(paths.count) / Double(columns))))
            let rowHeight = (proxy.size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows)
            VStack(spacing: spacing) {
                ForEach(0..<rows, id: \.self) { row in
                    HStack(spacing: spacing) {
                        ForEach(0..<columns, id: \.self) { column in
                            WidgetImage(file: paths[widgetIndex: row * columns + column],
                                        cornerRadius: 5)
                                .frame(width: columnWidth, height: rowHeight)
                        }
                    }
                }
            }
        }
    }
}