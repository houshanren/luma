#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

/// iPad 节目单网格：左侧频道列固定，右侧时间轴横向滚动，节目块按时长铺开。
/// 数据仍来自 `MobileEPG`，这里只负责排版。
struct PadEPGGrid: View {
    let channels: [MobileChannel]
    let epg: TVEPGData
    var selectedID: String?
    var onSelect: (MobileChannel) -> Void
    /// 点节目块：正在播的直接看直播，过去的走回看（和 iPhone 同一套判断）。
    var onPlay: ((MobileChannel, TVEPGProgram) -> Void)?

    @Environment(\.phoneTheme) private var theme
    /// 时间轴的横向偏移：表头刻度跟着正文一起走，刻度才不会错位。
    @State private var hOffset: CGFloat = 0

    private let channelWidth: CGFloat = 148
    private let rowHeight: CGFloat = 54
    private let pointsPerMinute: CGFloat = 3
    /// 从「上一个整点」开始铺 7 小时：左边留一点过去，右边够看到今晚。
    private let windowHours = 7

    private var hourWidth: CGFloat { 60 * pointsPerMinute }
    private var totalWidth: CGFloat { CGFloat(windowHours) * hourWidth }

    private var windowStart: Date {
        let calendar = Calendar.current
        let hourStart = calendar.dateInterval(of: .hour, for: Date())?.start ?? Date()
        return calendar.date(byAdding: .hour, value: -1, to: hourStart) ?? hourStart
    }

    private var windowEnd: Date {
        windowStart.addingTimeInterval(TimeInterval(windowHours) * 3600)
    }

    private var nowX: CGFloat {
        let x = CGFloat(Date().timeIntervalSince(windowStart) / 60) * pointsPerMinute
        return min(max(0, x), totalWidth - 2)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(MobileTokens.Color.line).frame(height: 0.5)
            if channels.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 30))
                        .foregroundStyle(theme.text4)
                    Text("选一个频道看今天的节目单")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            ForEach(channels) { channel in
                                channelCell(channel)
                            }
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            VStack(spacing: 0) {
                                ForEach(channels) { channel in
                                    row(channel)
                                }
                            }
                            .overlay(alignment: .topLeading) {
                                // 「现在」竖线穿过所有频道，扫一眼就知道播到哪。
                                Rectangle()
                                    .fill(theme.accent.opacity(0.55))
                                    .frame(width: 1.5, height: CGFloat(channels.count) * rowHeight)
                                    .offset(x: nowX)
                            }
                        }
                        .onScrollGeometryChange(for: CGFloat.self) { geometry in
                            geometry.contentOffset.x
                        } action: { _, fresh in
                            hOffset = fresh
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(theme.bg)
    }

    // MARK: - 表头

    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("频道")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.text3)
                Spacer(minLength: 0)
            }
            .padding(.leading, 16)
            .frame(width: channelWidth, height: 30)

            ZStack(alignment: .topLeading) {
                ForEach(0..<windowHours, id: \.self) { index in
                    Text(hourLabel(index))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(theme.text3)
                        .offset(x: CGFloat(index) * hourWidth + 6, y: 8)
                }
            }
            .frame(width: totalWidth, height: 30, alignment: .topLeading)
            .offset(x: -hOffset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
        }
        .frame(height: 30)
        .background(theme.surface2.opacity(0.6))
    }

    // MARK: - 行

    private func channelCell(_ channel: MobileChannel) -> some View {
        let active = channel.id == selectedID
        return Button { onSelect(channel) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name)
                    .font(.system(size: 12, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? theme.text : theme.text2)
                    .lineLimit(1)
                if !channel.subtitle.isEmpty {
                    Text(channel.subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(theme.text4)
                        .lineLimit(1)
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .frame(width: channelWidth, height: rowHeight, alignment: .leading)
            .background(active ? theme.accentSoft.opacity(0.45) : theme.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ channel: MobileChannel) -> some View {
        let items = programs(for: channel)
        let active = channel.id == selectedID
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(active ? theme.accentSoft.opacity(0.2) : theme.bg)

            // 整点竖线：横向滚动时也能看出时段边界。
            ForEach(1..<windowHours, id: \.self) { index in
                Rectangle()
                    .fill(theme.line.opacity(0.7))
                    .frame(width: 0.5, height: rowHeight)
                    .offset(x: CGFloat(index) * hourWidth)
            }

            if items.isEmpty {
                Text(epg.programs.isEmpty ? "节目单还没拉到" : "暂无节目单")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                    .padding(.leading, 12)
                    .padding(.top, 18)
            } else {
                ForEach(items) { program in
                    if let onPlay {
                        Button { onPlay(channel, program) } label: {
                            block(program)
                        }
                        .buttonStyle(.plain)
                    } else {
                        block(program)
                    }
                }
            }
        }
        .frame(width: totalWidth, height: rowHeight, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            Rectangle().fill(MobileTokens.Color.line).frame(height: 0.5)
        }
    }

    private func block(_ program: TVEPGProgram) -> some View {
        let from = max(program.start, windowStart)
        let to = min(program.end, windowEnd)
        let x = CGFloat(from.timeIntervalSince(windowStart) / 60) * pointsPerMinute
        let width = max(58, CGFloat(to.timeIntervalSince(from) / 60) * pointsPerMinute - 2)
        let live = program.isLive
        return VStack(alignment: .leading, spacing: 2) {
            Text(program.title)
                .font(.system(size: 11.5, weight: live ? .semibold : .regular))
                .foregroundStyle(live ? theme.accent : theme.text)
                .lineLimit(1)
            Text("\(time(program.start))–\(time(program.end))")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(theme.text4)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .frame(width: width, height: rowHeight - 12, alignment: .leading)
        .background(live ? theme.accentSoft : theme.surface2,
                    in: RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(live ? theme.accent.opacity(0.5) : MobileTokens.Color.line, lineWidth: 0.5)
        }
        .offset(x: x, y: 6)
    }

    // MARK: - 数据

    /// 只取与当前时间窗有交集的节目，跨窗口的节目按边界裁掉。
    private func programs(for channel: MobileChannel) -> [TVEPGProgram] {
        MobileEPG.programs(for: channel.tv, in: epg)
            .filter { $0.end > windowStart && $0.start < windowEnd }
    }

    private func hourLabel(_ index: Int) -> String {
        let date = windowStart.addingTimeInterval(TimeInterval(index) * 3600)
        return Self.hourFormatter.string(from: date)
    }

    private func time(_ date: Date) -> String {
        Self.clockFormatter.string(from: date)
    }

    private static let hourFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:00"
        return formatter
    }()

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}
#endif