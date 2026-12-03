#if os(iOS)
import SwiftUI
import AVFoundation
import PlaybackCore
import LumaDomain
import LumaMobileKit

struct DanmakuOverlay: View {
    let player: AVPlayer
    let timeline: DanmakuTimeline
    /// 换片标识：条目数相同但内容换了也要重排。
    var revision: String = ""
    var fontSize: Double = 25
    var opacity: Double = 0.9
    /// 弹幕占画面上方多少（1 = 全屏，0.5 = 只占上半屏）。
    var area: Double = 0.66
    var speed: Double = 1

    @State private var placements: [DanmakuPlacement] = []
    /// 一条弹幕从出现到离场最长多久：只回看这段窗口，不用每帧扫全表。
    @State private var maxSpan: Double = 10

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { _ in
                Canvas { context, size in
                    draw(&context, size: size)
                }
            }
            .task(id: layoutKey(size: proxy.size)) {
                placements = DanmakuLayout.plan(timeline.items,
                                                screenWidth: proxy.size.width,
                                                screenHeight: proxy.size.height,
                                                fontSize: fontSize,
                                                area: area,
                                                speed: speed)
                maxSpan = (placements.map(\.duration).max() ?? 10) + 0.5
            }
        }
        .opacity(opacity)
        .allowsHitTesting(false)
    }

    private func layoutKey(size: CGSize) -> String {
        "\(revision)-\(timeline.count)-\(Int(size.width))x\(Int(size.height))-\(Int(fontSize))-\(Int(area * 100))-\(Int(speed * 100))"
    }

    private func draw(_ context: inout GraphicsContext, size: CGSize) {
        guard !placements.isEmpty else { return }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite, seconds >= 0 else { return }

        let lineHeight = fontSize * 1.45
        let topInset = max(8, size.height * 0.055)
        let bottomInset = max(24, size.height * 0.13)

        // 二分到「可能还在屏上」的起点，只扫这一小段。
        var index = lowerBound(startingAt: seconds - maxSpan)
        while index < placements.count, placements[index].start <= seconds {
            let placement = placements[index]
            index += 1
            guard seconds <= placement.end else { continue }
            let color = Self.color(placement.item.color)
            let font = Font.system(size: fontSize, weight: .semibold)
            let text = Text(placement.item.text).font(font).foregroundColor(color)
            let resolved = context.resolve(text)
            let measured = resolved.measure(in: CGSize(width: 4000, height: 200))
            let width = measured.width

            var point: CGPoint
            switch placement.item.mode {
            case .scroll:
                let progress = (seconds - placement.start) / max(placement.duration, 0.001)
                point = CGPoint(x: size.width - progress * (size.width + width),
                                y: topInset + CGFloat(placement.lane) * lineHeight)
            case .top:
                point = CGPoint(x: (size.width - width) / 2,
                                y: topInset + CGFloat(placement.lane) * lineHeight)
            case .bottom:
                point = CGPoint(x: (size.width - width) / 2,
                                y: size.height - bottomInset - CGFloat(placement.lane + 1) * lineHeight)
            }

            // 黑字先偏一格再叠彩色字，浅色画面上也看得清；比描边滤镜省事且稳定。
            let shadow = context.resolve(Text(placement.item.text)
                .font(font)
                .foregroundColor(.black.opacity(0.7)))
            context.draw(shadow, at: CGPoint(x: point.x, y: point.y + 1), anchor: .topLeading)
            context.draw(resolved, at: point, anchor: .topLeading)
        }
    }

    /// 第一条 `start >= time` 的下标；放置表按出现时间有序。
    private func lowerBound(startingAt time: Double) -> Int {
        var low = 0
        var high = placements.count
        while low < high {
            let mid = (low + high) / 2
            if placements[mid].start < time { low = mid + 1 } else { high = mid }
        }
        return low
    }

    static func color(_ value: Int) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255,
              green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255)
    }
}
#endif