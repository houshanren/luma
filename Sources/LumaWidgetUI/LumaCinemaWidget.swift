import SwiftUI
import WidgetKit
import LumaDomain

/// 影院组件：继续观看、跨源热播与最近更新。
public struct LumaCinemaWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LumaCinema", provider: LumaFeedProvider(refreshMinutes: 60)) { entry in
            CinemaWidgetView(entry: entry)
        }
        .configurationDisplayName("拾光 · 影院")
        .description("接着上次看，或从热播里挑一部。")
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

private struct CinemaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LumaWidgetEntry

    private var cards: [WidgetFeed.CinemaCard] { entry.feed.cinema }
    private var continueCard: WidgetFeed.CinemaCard? {
        cards.first { $0.progress != nil }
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
                Text(inlineText)
                    .containerBackground(for: .widget) { Color.clear }
            default:
                system
            }
            #else
            system
            #endif
        }
        .widgetURL(URL(string: "luma://cinema"))
    }

    private var inlineText: String {
        if let card = continueCard, let progress = card.progress {
            return "拾光影院 · \(card.title) \(Int(progress * 100))%"
        }
        if let card = cards.first {
            return "拾光影院 · \(card.title)"
        }
        return "拾光影院"
    }

    // MARK: - 主屏幕

    @ViewBuilder
    private var system: some View {
        switch family {
        case .systemSmall:
            small
        case .systemMedium:
            rail(count: 3)
        case .systemExtraLarge:
            rail(count: 8, columns: 4)
        default:
            rail(count: 6, columns: 3)
        }
    }

    private var small: some View {
        ZStack(alignment: .bottomLeading) {
            if let card = cards.first {
                CinemaPoster(card: card, titleSize: 13, subtitleSize: 9.5, showsSource: false)
            } else {
                VStack(spacing: 7) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(.white.opacity(0.35))
                    Text("打开拾光后自动更新")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let card = cards.first {
                VStack(alignment: .leading, spacing: 3) {
                    Spacer(minLength: 0)
                    HStack(spacing: 4) {
                        WidgetLiveDot(tint: WidgetBrand.coral)
                        Text(card.progress == nil ? "正在热播" : "继续观看")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Text(card.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if let progress = card.progress {
                        WidgetProgressBar(value: progress, tint: WidgetBrand.coral)
                        Text(card.subtitle)
                            .font(.system(size: 8.5))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    } else {
                        Text(card.subtitle)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
                .padding(11)
            }
        }
        .lumaWidgetBackground(WidgetBrand.coral)
    }

    private func rail(count: Int, columns: Int? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(icon: "film",
                         title: continueCard == nil ? "影院 · 正在热播" : "影院 · 继续观看",
                         tint: WidgetBrand.coral,
                         trailing: cards.isEmpty ? nil : "\(cards.count) 部")
            if cards.isEmpty {
                WidgetEmptyState(icon: "film.stack", text: "打开拾光后自动更新")
            } else if let columns {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5),
                                         count: columns),
                          spacing: 6) {
                    ForEach(Array(cards.prefix(count))) { card in
                        CinemaPoster(card: card, titleSize: 10, subtitleSize: 8, showsSource: false)
                            .aspectRatio(0.68, contentMode: .fit)
                    }
                }
                .frame(maxHeight: .infinity)
            } else {
                HStack(spacing: 5) {
                    ForEach(Array(cards.prefix(count))) { card in
                        CinemaPoster(card: card, titleSize: 10, subtitleSize: 8, showsSource: false)
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(12)
        .lumaWidgetBackground(WidgetBrand.coral)
    }

    // MARK: - 锁屏 / 小组件配件

    #if os(iOS)
    private var circular: some View {
        Group {
            if let card = continueCard, let progress = card.progress {
                Gauge(value: progress, in: 0...1) {
                    Image(systemName: "play.fill")
                } currentValueLabel: {
                    Text("\(Int(progress * 100))%")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                }
                .gaugeStyle(.accessoryCircularCapacity)
            } else {
                Gauge(value: Double(min(cards.count, 30)), in: 0...30) {
                    Image(systemName: "film")
                } currentValueLabel: {
                    Text("\(cards.count)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                }
                .gaugeStyle(.accessoryCircularCapacity)
            }
        }
        .containerBackground(for: .widget) { AccessoryWidgetBackground() }
    }

    private var rectangular: some View {
        HStack(spacing: 7) {
            Image(systemName: continueCard == nil ? "film" : "play.rectangle.fill")
                .font(.system(size: 14, weight: .medium))
            VStack(alignment: .leading, spacing: 1) {
                Text(continueCard?.title ?? cards.first?.title ?? "拾光影院")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .containerBackground(for: .widget) { AccessoryWidgetBackground() }
    }

    private var subtitle: String {
        if let card = continueCard, let progress = card.progress {
            return "继续观看 · \(Int(progress * 100))% · \(card.subtitle)"
        }
        if let card = cards.first {
            return "影院热播 · \(card.subtitle)"
        }
        return "打开拾光后自动更新"
    }
    #endif
}

private struct CinemaPoster: View {
    let card: WidgetFeed.CinemaCard
    var titleSize: CGFloat
    var subtitleSize: CGFloat
    var showsSource: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            WidgetImage(file: card.imagePath, cornerRadius: 9, seed: card.title)
            LinearGradient(colors: [.clear, .black.opacity(0.82)],
                           startPoint: .center,
                           endPoint: .bottom)
            VStack(alignment: .leading, spacing: 2) {
                if let progress = card.progress {
                    WidgetProgressBar(value: progress, tint: WidgetBrand.coral, height: 2.5)
                        .padding(.bottom, 1)
                }
                Text(card.title)
                    .font(.system(size: titleSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(showsSource ? (card.sourceName ?? card.subtitle) : card.subtitle)
                    .font(.system(size: subtitleSize, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
            }
            .padding(7)
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if let badge = card.badge {
                WidgetBadge(text: badge, tint: WidgetBrand.coral)
                    .padding(5)
            }
        }
    }
}