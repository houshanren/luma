import SwiftUI
import WidgetKit
import LumaDomain

/// 资源组件：站点活跃度与最新更新流。
public struct LumaResourcesWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LumaResources", provider: LumaFeedProvider(refreshMinutes: 60)) { entry in
            ResourcesWidgetView(entry: entry)
        }
        .configurationDisplayName("拾光 · 资源")
        .description("哪个站点有更新、刚刚上了什么。")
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

private struct ResourcesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LumaWidgetEntry

    private var rows: [WidgetFeed.ResourceRow] { entry.feed.resources }
    private var sites: [WidgetFeed.SiteActivity] { entry.feed.sites }
    private var newTotal: Int { sites.reduce(0) { $0 + $1.newCount } }

    var body: some View {
        Group {
            #if os(iOS)
            switch family {
            case .accessoryCircular:
                circular
            case .accessoryRectangular:
                rectangular
            case .accessoryInline:
                Text("拾光资源 · \(newTotal) 条新内容")
                    .containerBackground(for: .widget) { Color.clear }
            default:
                system
            }
            #else
            system
            #endif
        }
        .widgetURL(URL(string: "luma://resource"))
    }

    // MARK: - 主屏幕

    @ViewBuilder
    private var system: some View {
        switch family {
        case .systemSmall:
            small
        case .systemMedium:
            list(limit: 3, columns: 1)
        case .systemExtraLarge:
            list(limit: 9, columns: 3)
        default:
            list(limit: 6, columns: 2)
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(icon: "square.stack.3d.up",
                         title: "资源更新",
                         tint: WidgetBrand.violet,
                         trailing: newTotal > 0 ? "\(newTotal) 新" : nil)
            if sites.isEmpty && rows.isEmpty {
                WidgetEmptyState(icon: "square.stack.3d.up", text: "打开拾光后自动更新")
            } else {
                let tiles = sites.isEmpty
                    ? rows.prefix(4).map { WidgetFeed.SiteActivity(id: $0.id,
                                                                  name: $0.sourceName,
                                                                  newCount: $0.isNew ? 1 : 0) }
                    : Array(sites.prefix(4))
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 5),
                                    GridItem(.flexible(), spacing: 5)],
                          spacing: 5) {
                    ForEach(tiles) { site in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(site.newCount > 0 ? "\(site.newCount)" : "—")
                                .font(.system(size: 17, weight: .bold, design: .rounded))
                                .foregroundStyle(site.newCount > 0 ? WidgetBrand.violet : .white.opacity(0.3))
                            Text(site.name)
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.62))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.055)))
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(12)
        .lumaWidgetBackground(WidgetBrand.violet)
    }

    private func list(limit: Int, columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(icon: "square.stack.3d.up",
                         title: "资源 · 最新更新",
                         tint: WidgetBrand.violet,
                         trailing: newTotal > 0 ? "\(newTotal) 新" : nil)
            if rows.isEmpty {
                WidgetEmptyState(icon: "square.stack.3d.up", text: "打开拾光后自动更新")
            } else if columns <= 1 {
                VStack(spacing: 6) {
                    ForEach(Array(rows.prefix(limit))) { row in
                        ResourceRowView(row: row, compact: false)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6),
                                         count: columns),
                          spacing: 6) {
                    ForEach(Array(rows.prefix(limit))) { row in
                        ResourceRowView(row: row, compact: true)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(12)
        .lumaWidgetBackground(WidgetBrand.violet)
    }

    // MARK: - 锁屏 / 小组件配件

    #if os(iOS)
    private var circular: some View {
        Gauge(value: Double(min(newTotal, 100)), in: 0...100) {
            Image(systemName: "square.stack.3d.up")
        } currentValueLabel: {
            Text("\(newTotal)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .containerBackground(for: .widget) { AccessoryWidgetBackground() }
    }

    private var rectangular: some View {
        HStack(spacing: 7) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 14, weight: .medium))
            VStack(alignment: .leading, spacing: 1) {
                Text("资源更新")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(rectangularSubtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .containerBackground(for: .widget) { AccessoryWidgetBackground() }
    }

    private var rectangularSubtitle: String {
        if let row = rows.first {
            return "\(row.sourceName) · \(row.title)"
        }
        if !sites.isEmpty {
            return "\(sites.count) 个站点有更新 · \(newTotal) 条新内容"
        }
        return "打开拾光后自动更新"
    }
    #endif
}

private struct ResourceRowView: View {
    let row: WidgetFeed.ResourceRow
    var compact: Bool

    var body: some View {
        HStack(spacing: compact ? 6 : 8) {
            WidgetImage(file: row.imagePath, cornerRadius: 6, seed: row.title)
                .frame(width: compact ? 30 : 40, height: compact ? 30 : 40)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(.system(size: compact ? 9.5 : 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                Text("\(row.sourceName) · \(row.subtitle)")
                    .font(.system(size: compact ? 8 : 9))
                    .foregroundStyle(.white.opacity(0.48))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if row.isNew {
                Text("NEW")
                    .font(.system(size: 7.5, weight: .bold, design: .rounded))
                    .foregroundStyle(WidgetBrand.violet)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(WidgetBrand.violet.opacity(0.16)))
            }
        }
    }
}