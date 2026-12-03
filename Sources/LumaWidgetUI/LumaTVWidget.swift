import SwiftUI
import WidgetKit
import LumaDomain

/// 电视组件：一个正在播的“主频道”，加一圈随时可扫的频道墙。
public struct LumaTVWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LumaTV", provider: LumaFeedProvider(refreshMinutes: 20)) { entry in
            TVWidgetView(entry: entry)
        }
        .configurationDisplayName("拾光 · 电视")
        .description("收藏频道此刻的节目与接下来一档。")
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

private struct TVWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LumaWidgetEntry

    private var rows: [WidgetFeed.TVRow] { entry.feed.tv }

    var body: some View {
        Group {
            #if os(iOS)
            switch family {
            case .accessoryCircular:
                circular
            case .accessoryRectangular:
                rectangular
            case .accessoryInline:
                Text(inlineText)
                    .containerBackground(for: .widget) { Color.clear }
            default:
                system
            }
            #else
            system
            #endif
        }
        .widgetURL(URL(string: "luma://tv"))
    }

    private var inlineText: String {
        guard let row = rows.first else { return "拾光电视 · 打开 App 后自动更新" }
        return "\(row.channel) · \(row.program)"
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
            extraLarge
        default:
            large
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 7) {
            WidgetHeader(icon: "tv",
                         title: "现在直播",
                         tint: WidgetBrand.teal,
                         trailing: rows.isEmpty ? nil : "\(rows.count) 台")
            if let first = rows.first {
                TVHeroPanel(row: first)
                    .frame(maxHeight: .infinity)
            } else {
                WidgetEmptyState(icon: "tv", text: "打开拾光后自动更新")
            }
        }
        .padding(12)
        .lumaWidgetBackground(WidgetBrand.teal)
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            if rows.isEmpty {
                WidgetEmptyState(icon: "tv", text: "打开拾光后自动更新")
            } else {
                HStack(spacing: 7) {
                    TVHeroPanel(row: rows[0])
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(spacing: 6) {
                        ForEach(Array(rows.dropFirst().prefix(3))) { row in
                            TVTile(row: row)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(12)
        .lumaWidgetBackground(WidgetBrand.teal)
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            if rows.isEmpty {
                WidgetEmptyState(icon: "tv", text: "打开拾光后自动更新")
            } else {
                TVHeroPanel(row: rows[0])
                    .frame(height: 96)
                let rest = Array(rows.dropFirst().prefix(4))
                HStack(spacing: 6) {
                    VStack(spacing: 6) {
                        ForEach(0..<2, id: \.self) { index in
                            TVTile(row: rest[widgetIndex: index])
                                .frame(maxHeight: .infinity)
                        }
                    }
                    VStack(spacing: 6) {
                        ForEach(2..<4, id: \.self) { index in
                            TVTile(row: rest[widgetIndex: index])
                                .frame(maxHeight: .infinity)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(12)
        .lumaWidgetBackground(WidgetBrand.teal)
    }

    private var extraLarge: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            if rows.isEmpty {
                WidgetEmptyState(icon: "tv", text: "打开拾光后自动更新")
            } else {
                HStack(spacing: 7) {
                    TVHeroPanel(row: rows[0])
                        .frame(width: 230, alignment: .leading)
                    let rest = Array(rows.dropFirst().prefix(6))
                    VStack(spacing: 6) {
                        ForEach(0..<2, id: \.self) { group in
                            HStack(spacing: 6) {
                                ForEach(0..<3, id: \.self) { column in
                                    TVTile(row: rest[widgetIndex: group * 3 + column])
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(12)
        .lumaWidgetBackground(WidgetBrand.teal)
    }

    private var header: some View {
        WidgetHeader(icon: "tv",
                     title: "电视 · 正在播",
                     tint: WidgetBrand.teal,
                     trailing: rows.isEmpty ? nil : "\(rows.count) 台")
    }

    // MARK: - 锁屏 / 小组件配件

    #if os(iOS)
    private var circular: some View {
        VStack(spacing: 1) {
            Circle()
                .fill(WidgetBrand.teal)
                .frame(width: 6, height: 6)
                .shadow(color: WidgetBrand.teal, radius: 3)
            Text("LIVE")
                .font(.system(size: 9, weight: .bold, design: .rounded))
        }
        .containerBackground(for: .widget) { AccessoryWidgetBackground() }
    }

    private var rectangular: some View {
        HStack(spacing: 7) {
            Image(systemName: "tv")
                .font(.system(size: 14, weight: .medium))
            VStack(alignment: .leading, spacing: 1) {
                Text(rows.first?.channel ?? "拾光电视")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(rows.first.map { "\($0.program) · \($0.timeRange)" } ?? "打开拾光后自动更新")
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

// MARK: - 主频道

private struct TVHeroPanel: View {
    let row: WidgetFeed.TVRow

    var body: some View {
        ZStack(alignment: .topLeading) {
            TVFrameBackdrop(row: row, logoScale: 0.30)
            TVScrim()

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    HStack(spacing: 5) {
                        ChannelLogo(path: row.logoPath, size: 22)
                        Text(row.channel)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(Color.black.opacity(0.48))
                            .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.6))
                    )

                    Spacer(minLength: 0)

                    HStack(spacing: 4) {
                        Circle()
                            .fill(WidgetBrand.coral)
                            .frame(width: 4.5, height: 4.5)
                            .shadow(color: WidgetBrand.coral, radius: 3)
                        Text("LIVE")
                            .font(.system(size: 8, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        if let progress = row.progress {
                            Text("\(Int(progress * 100))%")
                                .font(.system(size: 8, weight: .bold, design: .rounded))
                                .foregroundStyle(WidgetBrand.teal)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.5)))
                }

                Spacer(minLength: 2)

                Text(row.program)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let progress = row.progress {
                    WidgetProgressBar(value: progress, tint: WidgetBrand.teal)
                }

                HStack(spacing: 5) {
                    Text(row.timeRange)
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.72))
                    Spacer(minLength: 0)
                    if let next = row.nextProgram {
                        Text("接下来 \(next)")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                }
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.10), lineWidth: 0.6)
        )
    }
}

// MARK: - 频道小卡

private struct TVTile: View {
    /// nil 表示这一格没有更多频道：保留同样大小的淡色占位，不让整面墙塌下去。
    let row: WidgetFeed.TVRow?

    var body: some View {
        Group {
            if let row {
                ZStack(alignment: .bottomLeading) {
                    TVFrameBackdrop(row: row, logoScale: 0.20)
                    TVScrim(topOpacity: 0.28)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            ChannelLogo(path: row.logoPath, size: 18)
                            Text(row.channel)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.96))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if let progress = row.progress {
                                Text("\(Int(progress * 100))%")
                                    .font(.system(size: 8, weight: .bold, design: .rounded))
                                    .foregroundStyle(WidgetBrand.teal)
                            }
                        }
                        Spacer(minLength: 0)
                        Text(row.program)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                        HStack(spacing: 4) {
                            Text(row.timeRange)
                                .font(.system(size: 8, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.62))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        if let progress = row.progress {
                            WidgetProgressBar(value: progress, tint: WidgetBrand.teal, height: 2)
                        }
                    }
                    .padding(7)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.white.opacity(0.10), lineWidth: 0.5)
                )
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "tv")
                        .font(.system(size: 11, weight: .light))
                        .foregroundStyle(.white.opacity(0.18))
                    Text("暂无更多频道")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.22))
                    Spacer(minLength: 0)
                }
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.035))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.white.opacity(0.045), lineWidth: 0.5)
                        )
                )
            }
        }
    }
}

// MARK: - 直播帧底图

private struct TVFrameBackdrop: View {
    let row: WidgetFeed.TVRow
    var logoScale: CGFloat

    var body: some View {
        ZStack {
            if row.framePath != nil {
                WidgetImage(file: row.framePath, seed: row.channel)
            } else {
                LinearGradient(colors: [WidgetBrand.teal.opacity(0.24),
                                        Color.black.opacity(0.42)],
                               startPoint: .topLeading,
                               endPoint: .bottomTrailing)
                GeometryReader { proxy in
                    let side = max(32, min(proxy.size.width, proxy.size.height) * logoScale)
                    ChannelLogo(path: row.logoPath, size: side)
                        .opacity(0.12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .offset(x: side * 0.18, y: -side * 0.10)
                }
            }
        }
    }
}

private struct TVScrim: View {
    var topOpacity: Double = 0.52

    var body: some View {
        LinearGradient(stops: [
            .init(color: .black.opacity(topOpacity), location: 0),
            .init(color: .black.opacity(0.06), location: 0.34),
            .init(color: .black.opacity(0.10), location: 0.56),
            .init(color: .black.opacity(0.90), location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }
}

private struct ChannelLogo: View {
    var path: String?
    var size: CGFloat = 28

    var body: some View {
        Group {
            if path != nil {
                WidgetImage(file: path, seed: path ?? "")
            } else {
                ZStack {
                    Circle().fill(Color.white.opacity(0.09))
                    Image(systemName: "tv")
                        .font(.system(size: size * 0.4, weight: .light))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}