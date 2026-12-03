#if os(iOS)
import SwiftUI
import LumaDomain

/// 冷启动的开屏：暗房里把散落的光拾起来，收进一枚光圈，再交给内容。
///
/// 概念来自 README：**拾，是拾起；光，是光影；拾光，也是时光**。
/// 所以这里不写 Logo 硬闪，而是演一件与产品同构的事——
/// 碎光从四周被拾起、汇成一粒光、光圈收拢又张开，最后让位给图库。
///
/// 只在冷启动出现，约 2 秒；点一下可以直接跳过。
public struct LumaLaunchGate<Content: View>: View {
    private let content: Content
    @State private var finished = LumaLaunchGate.shouldSkip
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKeys.mobileMotion) private var motionEnabled = true

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    /// 截图 / 冒烟直接落在某个页签时不该被开屏挡住，开一条后门。
    private static var shouldSkip: Bool {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        return environment["LUMA_DEV_SKIP_LAUNCH"] == "1" || environment["LUMA_DEV_TAB"] != nil
        #else
        return false
        #endif
    }

    public var body: some View {
        ZStack {
            content
            if !finished {
                LumaLaunchCurtain(simplified: reduceMotion || !motionEnabled) {
                    withAnimation(.easeOut(duration: 0.3)) { finished = true }
                }
                .zIndex(10)
                .transition(.opacity)
            }
        }
    }
}

/// 开屏动画本体：一条时间轴画完，不依赖多段动画叠加，掉帧也不会错位。
private struct LumaLaunchCurtain: View {
    let simplified: Bool
    var onFinish: () -> Void

    @State private var startedAt = Date()

    var body: some View {
        ZStack {
            backdrop
            if !simplified {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                    let t = max(0, timeline.date.timeIntervalSince(startedAt))
                    Canvas { context, size in
                        let center = CGPoint(x: size.width / 2, y: size.height / 2 - size.height * 0.045)
                        let radius = min(size.width, size.height) * 0.155
                        drawSpecks(context: context, center: center, radius: radius, t: t)
                        drawEcho(context: context, center: center, radius: radius, t: t)
                        drawAperture(context: context, center: center, radius: radius, t: t)
                        drawCore(context: context, center: center, radius: radius, t: t)
                    }
                    .drawingGroup()
                }
            } else {
                LumaMark(size: 64)
                    .opacity(0.9)
            }
            wordmark(simplified: simplified)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { onFinish() }
        .onAppear {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(simplified ? 0.7 : 1.85))
                onFinish()
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: - 底

    private var backdrop: some View {
        ZStack {
            Color(red: 0.043, green: 0.037, blue: 0.031)
            // 下方一团极淡的暖光，像暗房里漏进来的一线光。
            RadialGradient(colors: [MobileBrand.amber.opacity(0.16), .clear],
                           center: .init(x: 0.5, y: 0.92),
                           startRadius: 0,
                           endRadius: 320)
        }
    }

    // MARK: - 标题

    private func wordmark(simplified: Bool) -> some View {
        GeometryReader { proxy in
            let y = proxy.size.height / 2 - proxy.size.height * 0.045
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                let t = simplified ? 1 : max(0, timeline.date.timeIntervalSince(startedAt))
                let titleIn = simplified ? 1 : smooth((t - 0.90) / 0.34)
                let subIn = simplified ? 1 : smooth((t - 1.05) / 0.30)
                let ruleW = (simplified ? 1 : smooth((t - 0.95) / 0.36)) * 46

                VStack(spacing: 9) {
                    Text("拾光")
                        .font(.system(size: 31, weight: .semibold))
                        .tracking(9)
                        .foregroundStyle(MobileBrand.glow)
                        .opacity(titleIn)
                        .offset(y: (1 - titleIn) * 9)

                    Rectangle()
                        .fill(LinearGradient(colors: [.clear, MobileBrand.gold.opacity(0.75), .clear],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: ruleW, height: 0.6)
                        .opacity(simplified ? 1 : smooth((t - 0.95) / 0.3))

                    Text("拾起每一段时光")
                        .font(.system(size: 10.5, weight: .regular))
                        .tracking(3.2)
                        .foregroundStyle(MobileBrand.gold.opacity(0.62))
                        .opacity(subIn)
                        .offset(y: (1 - subIn) * 5)
                }
                .position(x: proxy.size.width / 2, y: y + min(proxy.size.width, proxy.size.height) * 0.155 + 78)
            }
        }
    }

    // MARK: - 碎光

    private struct Speck {
        let angle: Double
        let distance: Double
        let delay: Double
        let length: Double
    }

    /// 固定的 20 粒光：每次启动位置一致，不会跳。
    private static let specks: [Speck] = {
        var seed: UInt64 = 0x5DEE_CE66_D1CE_4E5B
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double((seed >> 11) & 0xFFFF_FFFF) / Double(0xFFFF_FFFF)
        }
        return (0..<20).map { index in
            Speck(angle: next() * .pi * 2,
                  distance: 1.55 + next() * 0.95,
                  delay: Double(index) * 0.021 + next() * 0.10,
                  length: 9 + next() * 15)
        }
    }()

    private func drawSpecks(context: GraphicsContext, center: CGPoint, radius: CGFloat, t: Double) {
        for speck in Self.specks {
            let progress = (t - 0.10 - speck.delay) / 0.72
            guard progress > 0, progress < 1 else { continue }
            let eased = progress * progress                       // 越靠近光，越快
            let alpha = (progress < 0.16 ? progress / 0.16 : 1) * (1 - smooth((progress - 0.72) / 0.28))
            guard alpha > 0.01 else { continue }

            let direction = CGPoint(x: cos(speck.angle), y: sin(speck.angle) * 0.86)
            let startDistance = CGFloat(speck.distance) * radius
            let distance = startDistance * CGFloat(1 - eased)
            let bend = CGPoint(x: -direction.y, y: direction.x)
            let sway = CGFloat(sin(progress * .pi)) * 10
            let point = CGPoint(x: center.x + direction.x * distance + bend.x * sway,
                                y: center.y + direction.y * distance + bend.y * sway)

            var streak = Path()
            let tail = CGPoint(x: point.x + direction.x * CGFloat(speck.length) * CGFloat(1 - eased),
                               y: point.y + direction.y * CGFloat(speck.length) * CGFloat(1 - eased))
            streak.move(to: tail)
            streak.addLine(to: point)
            context.stroke(streak,
                           with: .linearGradient(Gradient(colors: [.clear, MobileBrand.glow.opacity(0.9)]),
                                                 startPoint: tail, endPoint: point),
                           style: StrokeStyle(lineWidth: 1.1, lineCap: .round))

            let dot = CGRect(x: point.x - 1.1, y: point.y - 1.1, width: 2.2, height: 2.2)
            context.fill(Path(ellipseIn: dot), with: .color(MobileBrand.glow.opacity(alpha)))
        }
    }

    // MARK: - 光圈

    private func drawAperture(context: GraphicsContext, center: CGPoint, radius: CGFloat, t: Double) {
        let ring = smooth((t - 0.40) / 0.42)
        let blades = smooth((t - 0.52) / 0.44)
        guard ring > 0 else { return }

        var layer = context
        layer.addFilter(.shadow(color: MobileBrand.amber.opacity(0.55), radius: 9))

        let spin = (1 - ring) * -26 + max(0, t - 1.0) * 6
        let scale = 0.92 + 0.08 * ring
        let r = radius * scale

        // 外环：一笔画开的圆，像一个正在张开的镜头。
        let circle = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        layer.stroke(circle.trimmedPath(from: 0, to: ring),
                     with: .linearGradient(MobileBrand.gradient,
                                           startPoint: CGPoint(x: center.x - r, y: center.y - r),
                                           endPoint: CGPoint(x: center.x + r, y: center.y + r)),
                     style: StrokeStyle(lineWidth: max(1.1, r * 0.055), lineCap: .round))

        guard blades > 0 else { return }
        // 三片光圈叶：和品牌标志同一套几何，只是放大到开屏尺寸。
        var bladeLayer = layer
        bladeLayer.rotate(by: .degrees(spin))
        bladeLayer.translateBy(x: center.x, y: center.y)
        for index in 0..<3 {
            var blade = Path()
            let start = Angle.degrees(Double(index) * 120 - 24)
            blade.addArc(center: .zero,
                         radius: r * 0.62,
                         startAngle: start,
                         endAngle: start + .degrees(54 * blades),
                         clockwise: false)
            bladeLayer.stroke(blade,
                              with: .color(MobileBrand.glow.opacity(0.88)),
                              style: StrokeStyle(lineWidth: max(1.0, r * 0.045), lineCap: .round))
        }
    }

    /// 中间那粒光：碎光汇进来之后亮起来，带一次很轻的呼吸。
    private func drawCore(context: GraphicsContext, center: CGPoint, radius: CGFloat, t: Double) {
        let rise = smooth((t - 0.72) / 0.30)
        guard rise > 0 else { return }
        let pulse = 1 + 0.10 * sin(max(0, t - 1.0) * 7.0) * (t > 1.0 ? 1 : 0)
        let coreRadius = radius * 0.11 * CGFloat(rise) * CGFloat(pulse)

        var glow = context
        glow.addFilter(.blur(radius: radius * 0.16))
        let halo = CGRect(x: center.x - coreRadius * 3.4,
                          y: center.y - coreRadius * 3.4,
                          width: coreRadius * 6.8,
                          height: coreRadius * 6.8)
        glow.fill(Path(ellipseIn: halo), with: .color(MobileBrand.amber.opacity(0.42 * rise)))

        context.fill(Path(ellipseIn: CGRect(x: center.x - coreRadius,
                                            y: center.y - coreRadius,
                                            width: coreRadius * 2,
                                            height: coreRadius * 2)),
                     with: .color(MobileBrand.glow))
    }

    /// 光落下的回声：一圈慢慢散开、随即消失的细光。
    private func drawEcho(context: GraphicsContext, center: CGPoint, radius: CGFloat, t: Double) {
        let progress = (t - 0.98) / 0.80
        guard progress > 0, progress < 1 else { return }
        let r = radius * CGFloat(1 + progress * 1.5)
        let alpha = (1 - progress) * 0.28
        let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        context.stroke(ring,
                       with: .color(MobileBrand.gold.opacity(alpha)),
                       style: StrokeStyle(lineWidth: 0.8))
    }

    // MARK: - 缓动

    private func smooth(_ value: Double) -> Double {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }
}
#endif