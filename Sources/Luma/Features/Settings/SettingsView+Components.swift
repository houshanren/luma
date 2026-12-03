import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore


/// 设置卡片悬停：跟随外观里的「卡片悬停放大」开关，只做轻微抬升与投影。
struct SettingsHoverLift: ViewModifier {
    @Environment(AppSettings.self) private var settings
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(hovering && settings.hoverLift ? SettingsHoverMetrics.liftScale : 1)
            .shadow(color: .black.opacity(hovering && settings.hoverLift ? 0.12 : 0),
                    radius: SettingsHoverMetrics.liftShadowRadius, y: 2)
            .onHover { hovering = $0 }
            .animation(SettingsHoverMetrics.animation, value: hovering)
    }
}


/// 设置里所有悬停反馈共用同一套节奏，避免有的 0.12s、有的 0.2s。
enum SettingsHoverMetrics {
    static let animation: Animation = .easeOut(duration: 0.12)
    static let liftScale: CGFloat = 1.012
    static let liftShadowRadius: CGFloat = 7
    static let rowTint: Double = 0.045
}


/// 表单行悬停：只铺一层很淡的底，不改变行高。
struct SettingsRowHover: ViewModifier {
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(hovering ? SettingsHoverMetrics.rowTint : 0))
                    .padding(.horizontal, -6)
            }
            .onHover { hovering = $0 }
            .animation(SettingsHoverMetrics.animation, value: hovering)
    }
}


extension View {
    /// 设置里的小卡片统一悬停反馈。
    func settingsHoverLift() -> some View { modifier(SettingsHoverLift()) }

    /// 表单行统一悬停高亮。
    func settingsRowHover() -> some View { modifier(SettingsRowHover()) }
}


extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}


/// 异步统计未完成时的骨架条：一条会呼吸的灰条，避免数字从空白跳变。
struct SettingsSkeleton: View {
    var width: CGFloat = 64
    var height: CGFloat = 9

    @State private var phase = false

    var body: some View {
        Capsule()
            .fill(Color.primary.opacity(phase ? 0.11 : 0.05))
            .frame(width: width, height: height)
            .animation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true), value: phase)
            .onAppear { phase = true }
            .accessibilityHidden(true)
    }
}


/// 占用环：设置里表达「已用 / 总量」的统一画法。
struct SettingsRing: View {
    let fraction: Double
    var tint: Color = .accentColor
    var lineWidth: CGFloat = 5
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.02, min(fraction, 1)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.35), value: fraction)
    }
}


/// 多段占用环：缓存 / 模型 / 图库一起画，比三个孤立数字更像「空间总览」。
struct SettingsDonut: View {
    let segments: [(value: Int64, color: Color)]
    var lineWidth: CGFloat = 10
    var size: CGFloat = 74

    private var total: Int64 { max(segments.reduce(0) { $0 + $1.value }, 1) }

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: lineWidth)
            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                Circle()
                    .trim(from: startFraction(index), to: endFraction(index))
                    .stroke(segment.color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: 0.35), value: total)
    }

    private func startFraction(_ index: Int) -> CGFloat {
        let prefix = segments.prefix(index).reduce(Int64(0)) { $0 + $1.value }
        return CGFloat(Double(prefix) / Double(total))
    }

    private func endFraction(_ index: Int) -> CGFloat {
        let prefix = segments.prefix(index + 1).reduce(Int64(0)) { $0 + $1.value }
        return CGFloat(Double(prefix) / Double(total))
    }
}
