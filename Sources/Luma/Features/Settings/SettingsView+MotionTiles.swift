import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore


/// 形象化的开关卡：小示意 + 标题与开关同行 + 小字说明。
struct FeatureToggleCard: View {
    let symbol: String
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                    .frame(width: 26, height: 26)
                    .background((isOn ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.05)),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Toggle("", isOn: $isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? Color.accentColor.opacity(0.07) : Color.primary.opacity(0.03))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isOn ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.07),
                                  lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}


/// 动效档位：每条曲线示意收尾的节奏，选中的那条高亮。
struct MotionTile: View {
    let preset: MotionPreset
    let detail: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                MotionCurveShape(preset: preset, active: selected)
                    .frame(height: 16)
                    .padding(.bottom, 1)
                Text(preset.title)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected
                          ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.16),
                                                                  Color.accentColor.opacity(0.06)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(Color.primary.opacity(0.04)))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.08),
                                  lineWidth: selected ? 1.2 : 0.8)
            }
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.accentColor)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)).padding(1))
                        .padding(6)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(preset.detail)
        .settingsHoverLift()
    }
}


struct MotionCurveShape: View {
    let preset: MotionPreset
    let active: Bool

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let controls = controlPoints
            Path { path in
                path.move(to: CGPoint(x: 2, y: height - 2))
                path.addCurve(to: CGPoint(x: width - 2, y: 2),
                              control1: CGPoint(x: 2 + width * controls.0, y: height - height * controls.1),
                              control2: CGPoint(x: 2 + width * controls.2, y: height - height * controls.3))
            }
            .stroke(active ? Color.accentColor : Color.secondary.opacity(0.45),
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            .overlay(alignment: .topTrailing) {
                Circle()
                    .fill(active ? Color.accentColor : Color.secondary.opacity(0.40))
                    .frame(width: 3.5, height: 3.5)
                    .offset(x: -1, y: 0.5)
            }
        }
        .animation(.easeOut(duration: 0.16), value: active)
    }

    /// 单位空间里的两个控制点：越往上翘，收尾越弹。
    private var controlPoints: (Double, Double, Double, Double) {
        switch preset {
        case .silky: return (0.16, 0.62, 0.42, -0.10)
        case .standard: return (0.28, 0.74, 0.52, 0.14)
        case .quick: return (0.18, 0.92, 0.40, 0.34)
        case .off: return (0.67, 0.67, 0.67, 0.67)
        }
    }
}
