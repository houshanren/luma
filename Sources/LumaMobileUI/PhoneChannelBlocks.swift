#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

// MARK: - 频道气质

/// 每个频道一套强调色：只染标题下划线、热度条、角标，不动页面底色。
enum MobileChannelTint {
    static func color(for kind: MobileChannelKind) -> Color {
        switch kind {
        case .drama:      return MobileBrand.amber
        case .movie:      return MobileBrand.danger
        case .variety:    return Color(red: 1.00, green: 0.55, blue: 0.42)
        case .documentary: return Color(red: 0.24, green: 0.62, blue: 0.55)
        case .shortPlay:  return Color(red: 0.55, green: 0.42, blue: 1.00)
        case .anime:      return Color(red: 0.34, green: 0.60, blue: 1.00)
        case .kids:       return Color(red: 1.00, green: 0.70, blue: 0.30)
        case .sports:     return Color(red: 0.24, green: 0.74, blue: 0.50)
        case .concert:    return Color(red: 1.00, green: 0.42, blue: 0.62)
        case .generic:    return MobileBrand.gold
        }
    }
}

// MARK: - 一句话现状

/// 频道顶部那行「近 7 天更新 12 部 · 连载 8 · 完结 4」。
/// 点了某一天就换成那天的说法，右侧给一枚「看全部」。
struct ChannelSummaryLine: View {
    let text: String
    let tint: Color
    var activeDay: Date?
    var onClearDay: () -> Void

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(tint)
                .frame(width: 5, height: 5)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(theme.text3)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let activeDay {
                Button(action: onClearDay) {
                    HStack(spacing: 3) {
                        Text(Self.dayLabel(activeDay))
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(tint.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    static func dayLabel(_ date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let index = calendar.component(.weekday, from: date) - 1
        return names[max(0, min(6, index))]
    }
}

// MARK: - 近 7 天更新热力条

struct ChannelHeatStrip: View {
    let days: [MobileChannelHeatDay]
    let tint: Color
    let selected: Date?
    let onPick: (Date?) -> Void

    @Environment(\.phoneTheme) private var theme

    private var peak: Int { max(1, days.map(\.count).max() ?? 1) }

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(days) { day in
                let isOn = selected.map { Calendar.current.isDate($0, inSameDayAs: day.day) } ?? false
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onPick(isOn ? nil : day.day)
                } label: {
                    VStack(spacing: 5) {
                        Text(day.count > 0 ? "\(day.count)" : "·")
                            .font(.system(size: 9, weight: .semibold).monospacedDigit())
                            .foregroundStyle(day.count > 0 ? (isOn ? tint : theme.text3) : theme.text4)
                            .frame(height: 11)
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(isOn ? tint : tint.opacity(day.count > 0 ? 0.34 : 0.10))
                            .frame(height: 6 + 34 * CGFloat(day.count) / CGFloat(peak))
                        Text(ChannelSummaryLine.dayLabel(day.day))
                            .font(.system(size: 9.5, weight: isOn ? .semibold : .regular))
                            .foregroundStyle(isOn ? theme.text : theme.text4)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.vertical, 8)
        .background(theme.surface2.opacity(0.7),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, PhoneSpacing.page)
    }
}

// MARK: - 块

/// 一个频道块：按 `style` 决定排布，卡片本身复用推荐页那一套。
struct ChannelBlockSection: View {
    let block: MobileChannelBlock
    let tint: Color
    var previewFrames: [String: [UIImage]] = [:]
    var previewTick: Int = 0
    let onOpen: (MobileCinemaCard) -> Void

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            switch block.style {
            case .grid3:
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                          spacing: 14) {
                    ForEach(block.cards) { card in
                        Button { onOpen(card) } label: {
                            CinemaPosterCard(card: card)
                        }
                        .buttonStyle(PhonePressStyle())
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            case .grid2Wide:
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10)],
                          spacing: 14) {
                    ForEach(block.cards) { card in
                        Button { onOpen(card) } label: {
                            wideCard(card)
                        }
                        .buttonStyle(PhonePressStyle())
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            case .immersive:
                LazyVStack(spacing: 12) {
                    ForEach(block.cards) { card in
                        Button { onOpen(card) } label: {
                            immersiveCard(card)
                        }
                        .buttonStyle(PhonePressStyle())
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            case .shortGrid:
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                    GridItem(.flexible(), spacing: 10)],
                          spacing: 14) {
                    ForEach(block.cards) { card in
                        Button { onOpen(card) } label: {
                            shortCard(card)
                        }
                        .buttonStyle(PhonePressStyle())
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(block.title)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(theme.text)
            Text(block.subtitle)
                .font(.system(size: 10))
                .foregroundStyle(theme.text4)
            Spacer(minLength: 0)
            Capsule()
                .fill(tint)
                .frame(width: 14, height: 2)
                .opacity(0.85)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    /// 2 列横版：一张图带一句更新时间，像影院的排片灯箱。
    private func wideCard(_ card: MobileCinemaCard) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomLeading) {
                CinemaArtwork(card: card)
                    .aspectRatio(16.0 / 10.0, contentMode: .fit)
                LinearGradient(colors: [.clear, .black.opacity(0.62)],
                               startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
                if let rating = card.rating {
                    Text(rating)
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color(red: 1.0, green: 0.82, blue: 0.35))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.5), in: Capsule())
                        .padding(7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(tint.opacity(0.30), lineWidth: 0.8)
            }

            Text(card.title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.text)
                .lineLimit(2)
            Text(card.status ?? card.note)
                .font(.system(size: 9.5))
                .foregroundStyle(theme.text4)
                .lineLimit(1)
        }
    }

    /// 单列大图：纪录片那种「一张图说一件事」的看法。
    private func immersiveCard(_ card: MobileCinemaCard) -> some View {
        ZStack(alignment: .bottomLeading) {
            CinemaArtwork(card: card)
                .frame(height: 196)
            LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .black.opacity(0.28), location: 0.45),
                .init(color: .black.opacity(0.86), location: 1)
            ], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                Text(card.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Text(card.note)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            .padding(13)
        }
        .frame(height: 196)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 0.8)
        }
    }

    /// 短剧：3:4 竖卡，封面下缘压状态，完结的在标题前给一枚「全 N 集」。
    private func shortCard(_ card: MobileCinemaCard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                CinemaArtwork(card: card)
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                LinearGradient(colors: [.clear, .black.opacity(0.55)],
                               startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
                if let status = card.status {
                    Text(status)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.5), in: Capsule())
                        .padding(8)
                }
                if let rating = card.rating {
                    Text(rating)
                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                        .foregroundStyle(Color(red: 1.0, green: 0.82, blue: 0.35))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.45), in: Capsule())
                        .padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(tint.opacity(0.28), lineWidth: 0.8)
            }

            Text(card.title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.text)
                .lineLimit(2)
            HStack(spacing: 4) {
                Text("短剧")
                    .font(.system(size: 9.5))
                    .foregroundStyle(theme.text4)
                if card.sourceCount > 1 {
                    Text("\(card.sourceCount) 源")
                        .font(.system(size: 9.5))
                        .foregroundStyle(tint)
                }
            }
        }
    }
}
#endif