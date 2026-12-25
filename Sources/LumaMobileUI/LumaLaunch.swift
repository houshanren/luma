#if os(iOS)
import SwiftUI
import LumaDomain

/// 冷启动的开屏：与 TV 端 `TvLaunchCurtain`、安卓手机端 `PhoneLaunchCurtain` 同一套叙事。
///
/// 概念来自 README：**拾，是拾起；光，是光影；拾光，也是时光**。
/// 碎片从四周沿弧线被「拾」进来 → 落成相纸 / 墨框 / 播放键 →
/// 信号波发散、光带沿边框绕行 → 「拾光 / 拾起每一段时光」浮出。
///
/// 三端共用一张时间轴与同一套几何（120 单位坐标系），只有舞台比例与停留时长不同：
/// TV 停 6 秒给客厅看，手机端故事讲完留半秒就走，点一下还能立刻跳过。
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

// MARK: - 配色与时间轴（与 TvLaunch.kt / PhoneLaunch.kt 逐条对齐）

private enum LaunchInk {
    static let bg = Color(red: 0.043, green: 0.047, blue: 0.063)      // #0B0C10
    static let text = Color(red: 0.953, green: 0.937, blue: 0.902)    // #F3EFE6
    static let orange = Color(red: 1.0, green: 0.420, blue: 0.208)    // #FF6B35
    static let rose = Color(red: 0.914, green: 0.231, blue: 0.682)    // #E93BAE
    static let ink = Color(red: 0.137, green: 0.141, blue: 0.188)     // #232430
    static let paper = Color(red: 0.965, green: 0.953, blue: 0.925)   // #F6F3EC
}

private enum LaunchTime {
    static let flyEnd = 1.60
    static let tileIn = 1.15
    static let paperIn = 1.45
    static let frameIn = 1.82
    static let playIn = 2.16
    static let flash = 2.52
    static let arcIn = 2.42
    static let bandIn = 2.72
    static let lineIn = 2.10
    static let titleIn = 2.62
    static let subIn = 2.92
    /// 故事 3.2 秒讲完，留半秒停在「继续」状态再让位。
    static let total = 3.90
    /// 图标边长占短边的比例（手机竖屏比 TV 横屏给得大一点）。
    static let boxRatio = 0.42
}

/// 开屏动画本体：一条时间轴画完，不依赖多段动画叠加，掉帧也不会错位。
private struct LumaLaunchCurtain: View {
    let simplified: Bool
    var onFinish: () -> Void

    @State private var startedAt = Date()

    var body: some View {
        ZStack {
            backdrop
            if simplified {
                LumaMark(size: 64)
                    .opacity(0.9)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                    let t = max(0, timeline.date.timeIntervalSince(startedAt))
                    Canvas { context, size in
                        let center = CGPoint(x: size.width / 2,
                                             y: size.height / 2 - size.height * 0.055)
                        let box = min(size.width, size.height) * LaunchTime.boxRatio
                        drawChips(context: context, center: center, size: size, box: box, t: t)
                        drawMark(context: context,
                                 center: center,
                                 k: box / 120,
                                 t: t)
                    }
                    .drawingGroup()
                }
            }
            wordmark(simplified: simplified)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture { onFinish() }
        .onAppear {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(simplified ? 0.7 : LaunchTime.total))
                onFinish()
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: - 底

    private var backdrop: some View {
        ZStack {
            LaunchInk.bg
            // 下方一团极淡的暖光，像暗房里漏进来的一线光（不随时间变化）。
            GeometryReader { proxy in
                let r = min(proxy.size.width, proxy.size.height) * 0.62
                RadialGradient(colors: [LaunchInk.orange.opacity(0.13), .clear],
                               center: .init(x: 0.5, y: 0.94),
                               startRadius: 0,
                               endRadius: r)
            }
        }
    }

    // MARK: - 标题

    private func wordmark(simplified: Bool) -> some View {
        GeometryReader { proxy in
            let box = min(proxy.size.width, proxy.size.height) * LaunchTime.boxRatio
            let iconCenterY = proxy.size.height / 2 - proxy.size.height * 0.055
            TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                let t = simplified ? 99 : max(0, timeline.date.timeIntervalSince(startedAt))
                let titleIn = simplified ? 1 : smooth((t - LaunchTime.titleIn) / 0.46)
                let subIn = simplified ? 1 : smooth((t - LaunchTime.subIn - 0.10) / 0.42)
                let ruleScale = simplified ? 1 : smooth((t - LaunchTime.subIn) / 0.44)

                VStack(spacing: 0) {
                    Text("拾光")
                        .font(.system(size: 30, weight: .semibold))
                        .tracking(10)
                        .foregroundStyle(LaunchInk.text)
                        .opacity(titleIn)
                        .offset(y: CGFloat((1 - titleIn) * 10))

                    Spacer().frame(height: 10)

                    Rectangle()
                        .fill(LinearGradient(colors: [.clear, LaunchInk.orange,
                                                      LaunchInk.rose, .clear],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: CGFloat(58 * ruleScale), height: 1.5)

                    Spacer().frame(height: 11)

                    Text("拾起每一段时光")
                        .font(.system(size: 11, weight: .regular))
                        .tracking(3.4)
                        .foregroundStyle(LaunchInk.text.opacity(0.55))
                        .opacity(subIn)
                }
                .position(x: proxy.size.width / 2, y: iconCenterY + box / 2 + 26 + 38)
            }
        }
    }

    // MARK: - 飞进来的碎片

    private enum ChipKind: Int, CaseIterable { case photo, video, film, tv }

    /// 十二片碎片沿二次贝塞尔弧线收进中心；越靠近中心速度越快（像被「拾」进去）。
    private func drawChips(context: GraphicsContext,
                           center: CGPoint,
                           size: CGSize,
                           box: CGFloat,
                           t: Double) {
        guard t <= LaunchTime.flyEnd + 0.2 else { return }
        var ctx = context
        let count = 12
        let shortSide = min(size.width, size.height)
        let reach = shortSide * 0.58
        let chip = box * 0.145
        let kinds = ChipKind.allCases

        for index in 0..<count {
            let delay = Double(index % 6) * 0.075
            let span = 1.05
            let raw = (t - delay) / span
            guard raw > 0, raw < 1 else { continue }
            // 越接近中心越快：像被「拾」进去，而不是匀速飘。
            let u = raw * raw
            let alpha = raw < 0.12 ? raw / 0.12 : 1 - smooth((raw - 0.72) / 0.28)
            guard alpha > 0.02 else { continue }

            let angle = (Double(index) * 360 / Double(count) + Double(index % 3) * 11) * .pi / 180
            let startRadius = reach * (0.92 + CGFloat(index % 4) * 0.14)
            let start = CGPoint(x: center.x + CGFloat(cos(angle)) * startRadius,
                                y: center.y + CGFloat(sin(angle)) * startRadius * 0.82)
            // 控制点把轨迹掰成一道弧，收进中心时正好旋转归正。
            let v = CGPoint(x: start.x - center.x, y: start.y - center.y)
            let rot: CGFloat = 0.55
            let control = CGPoint(
                x: center.x + (v.x * cos(rot) - v.y * sin(rot)) * 0.56,
                y: center.y + (v.x * sin(rot) + v.y * cos(rot)) * 0.56)
            let pos = quad(start, control, center, u)
            let prev = quad(start, control, center, max(0, u - 0.09))
            let spin = (1 - u) * (index % 2 == 0 ? 160 : -160)

            // 拖尾：一条渐隐的短线，说明它从哪来。
            var streak = Path()
            streak.move(to: prev)
            streak.addLine(to: pos)
            ctx.stroke(streak,
                       with: .color(LaunchInk.text.opacity(0.16 * alpha)),
                       style: StrokeStyle(lineWidth: chip * 0.09, lineCap: .round))

            drawChipGlyph(context: ctx,
                          kind: kinds[index % kinds.count],
                          position: pos,
                          size: chip * (0.55 + 0.45 * (1 - u)),
                          spin: spin,
                          alpha: alpha)
        }
    }

    private func drawChipGlyph(context: GraphicsContext,
                               kind: ChipKind,
                               position: CGPoint,
                               size: CGFloat,
                               spin: Double,
                               alpha: Double) {
        let half = size / 2
        var layer = context
        layer.translateBy(x: position.x, y: position.y)
        layer.rotate(by: .degrees(spin))
        layer.translateBy(x: -position.x, y: -position.y)

        let topLeft = CGPoint(x: position.x - half, y: position.y - half)
        let rounding = size * 0.24
        let rect = CGRect(x: topLeft.x, y: topLeft.y, width: size, height: size)

        switch kind {
        case .photo:
            layer.fill(Path(roundedRect: rect, cornerRadius: rounding),
                       with: .color(LaunchInk.paper.opacity(alpha)))
            layer.fill(Path(roundedRect: CGRect(x: topLeft.x + size * 0.14,
                                                y: topLeft.y + size * 0.42,
                                                width: size * 0.72,
                                                height: size * 0.40),
                            cornerRadius: size * 0.1),
                       with: .color(Color(red: 0.863, green: 0.839, blue: 0.784).opacity(alpha)))
        case .video:
            layer.fill(Path(roundedRect: rect, cornerRadius: rounding),
                       with: .color(LaunchInk.paper.opacity(alpha)))
            var play = Path()
            play.move(to: CGPoint(x: position.x - size * 0.14, y: position.y - size * 0.20))
            play.addLine(to: CGPoint(x: position.x - size * 0.14, y: position.y + size * 0.20))
            play.addLine(to: CGPoint(x: position.x + size * 0.22, y: position.y))
            play.closeSubpath()
            layer.fill(play, with: .color(LaunchInk.orange.opacity(alpha)))
        case .film:
            layer.fill(Path(roundedRect: rect, cornerRadius: rounding),
                       with: .color(LaunchInk.ink.opacity(alpha)))
            for row in 0...1 {
                for col in 0...1 {
                    let cell = CGRect(x: topLeft.x + size * (0.14 + CGFloat(col) * 0.44),
                                      y: topLeft.y + size * (0.14 + CGFloat(row) * 0.44),
                                      width: size * 0.28,
                                      height: size * 0.28)
                    layer.fill(Path(roundedRect: cell, cornerRadius: size * 0.07),
                               with: .color(LaunchInk.paper.opacity(alpha * 0.85)))
                }
            }
        case .tv:
            layer.fill(Path(roundedRect: rect, cornerRadius: rounding),
                       with: .color(LaunchInk.ink.opacity(alpha)))
            var play = Path()
            play.move(to: CGPoint(x: position.x - size * 0.08, y: position.y - size * 0.16))
            play.addLine(to: CGPoint(x: position.x - size * 0.08, y: position.y + size * 0.16))
            play.addLine(to: CGPoint(x: position.x + size * 0.20, y: position.y))
            play.closeSubpath()
            layer.fill(play, with: .color(LaunchInk.rose.opacity(alpha)))
        }
    }

    // MARK: - 落成的图标

    private func drawMark(context: GraphicsContext, center: CGPoint, k: CGFloat, t: Double) {
        var ctx = context

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: center.x + (x - 60) * k, y: center.y + (y - 60) * k)
        }
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: pt(x, y).x, y: pt(x, y).y, width: w * k, height: h * k)
        }

        // 1. 浅色底板：作为「相纸」被铺上，scale 略微回弹
        let tileIn = smooth((t - LaunchTime.tileIn) / 0.55)
        guard tileIn > 0 else { return }
        let tileScale = 0.90 + 0.10 * overshoot(tileIn)
        let gl = pt(6, 6)
        let tileRect = CGRect(x: center.x + (gl.x - center.x) * tileScale,
                              y: center.y + (gl.y - center.y) * tileScale,
                              width: 108 * k * tileScale,
                              height: 108 * k * tileScale)
        ctx.fill(
            Path(roundedRect: tileRect, cornerRadius: 26 * k),
            with: .linearGradient(
                Gradient(colors: [Color(red: 0.988, green: 0.984, blue: 0.973),
                                  Color(red: 0.945, green: 0.937, blue: 0.914),
                                  Color(red: 0.875, green: 0.863, blue: 0.831)]),
                startPoint: gl,
                endPoint: CGPoint(x: gl.x + 108 * k * 0.6, y: gl.y + 108 * k)))

        // 2. 叠相纸：三张一张压一张，彼此错开一点，右下角露出一摞厚度
        let far = smooth((t - LaunchTime.paperIn - 0.06) / 0.5)
        if far > 0 {
            ctx.fill(
                Path(roundedRect: box(23, 23 + (1 - far) * 4, 58, 58), cornerRadius: 15 * k),
                with: .color(Color(red: 0.886, green: 0.863, blue: 0.808).opacity(far * 0.95)))
        }
        let back = smooth((t - LaunchTime.paperIn) / 0.5)
        if back > 0 {
            var paper = ctx
            paper.opacity = back
            paper.fill(
                Path(roundedRect: box(27, 27 + (1 - back) * 4, 58, 58), cornerRadius: 15 * k),
                with: .linearGradient(
                    Gradient(colors: [Color(red: 0.929, green: 0.914, blue: 0.875),
                                      Color(red: 0.839, green: 0.820, blue: 0.765)]),
                    startPoint: pt(27, 27), endPoint: pt(85, 85)))
        }
        let front = smooth((t - LaunchTime.paperIn - 0.10) / 0.5)
        if front > 0 {
            var paper = ctx
            paper.opacity = front
            paper.fill(
                Path(roundedRect: box(31, 32 + (1 - front) * 5, 58, 58), cornerRadius: 15 * k),
                with: .linearGradient(
                    Gradient(colors: [Color(red: 1.0, green: 0.992, blue: 0.969),
                                      Color(red: 0.937, green: 0.922, blue: 0.882)]),
                    startPoint: pt(31, 32), endPoint: pt(89, 90)))
        }

        // 3. 墨框：从上方落下来，落定时微微压过再回来
        let frameIn = smooth((t - LaunchTime.frameIn) / 0.52)
        if frameIn > 0 {
            let drop = (1 - overshoot(frameIn)) * -18
            var frame = ctx
            frame.opacity = frameIn
            frame.fill(
                Path(roundedRect: box(38, 34 + drop, 44, 44), cornerRadius: 11 * k),
                with: .linearGradient(
                    Gradient(colors: [Color(red: 0.337, green: 0.353, blue: 0.439),
                                      Color(red: 0.173, green: 0.176, blue: 0.227),
                                      Color(red: 0.063, green: 0.067, blue: 0.098)]),
                    startPoint: pt(38, 34), endPoint: pt(82, 78)))
            frame.fill(
                Path(roundedRect: box(41.5, 37.5 + drop, 37, 37), cornerRadius: 8.5 * k),
                with: .color(Color(red: 0.988, green: 0.984, blue: 0.973)))
        }

        // 4. 播放键：从一点弹出，之后一直轻轻呼吸
        let playIn = smooth((t - LaunchTime.playIn) / 0.34)
        if playIn > 0 {
            let breathe = 1 + 0.045 * sin(max(0, t - LaunchTime.playIn - 0.4) * 2.1)
                * smooth((t - LaunchTime.playIn - 0.4) / 0.6)
            let s = CGFloat((0.35 + 0.65 * overshoot(playIn)) * breathe)
            func tri(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: center.x + (x - 60) * k * s, y: center.y + (y - 60) * k * s)
            }
            var play = Path()
            play.move(to: tri(52.5, 45.5))
            play.addLine(to: tri(52.5, 66.5))
            play.addLine(to: tri(69.5, 56))
            play.closeSubpath()
            var playContext = ctx
            playContext.opacity = playIn
            playContext.fill(
                play,
                with: .linearGradient(
                    Gradient(colors: [Color(red: 1.0, green: 0.502, blue: 0.333),
                                      Color(red: 0.898, green: 0.333, blue: 0.122)]),
                    startPoint: pt(52, 45), endPoint: pt(70, 67)))
        }

        // 5. 左下那道橙光带：从细线拉开
        let lineIn = smooth((t - LaunchTime.lineIn) / 0.38)
        if lineIn > 0 {
            var line = Path()
            line.move(to: pt(17, 97))
            line.addLine(to: pt(17 + 18 * lineIn, 97 - 8 * lineIn))
            ctx.stroke(line,
                       with: .color(LaunchInk.orange.opacity(lineIn)),
                       style: StrokeStyle(lineWidth: 4 * k, lineCap: .round))
        }

        // 6. 信号波：两道路玫红弧，一圈接一圈向外送
        drawSignalArcs(context: ctx, center: center, k: k, t: t)

        // 7. 光带沿圆角边框绕行
        drawTravelBand(context: ctx, center: center, k: k, t: t)

        // 8. 落定那一记「曝光」：极短的一下白闪
        let flashProgress = 1 - ((t - LaunchTime.flash) / 0.42)
        if flashProgress > 0, t >= LaunchTime.flash {
            let r = 86 * k
            let halo = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            ctx.fill(
                Path(ellipseIn: halo),
                with: .radialGradient(
                    Gradient(colors: [Color.white.opacity(0.20 * flashProgress * flashProgress),
                                      .clear]),
                    center: center, startRadius: 0, endRadius: r))
        }
    }

    private func drawSignalArcs(context: GraphicsContext, center: CGPoint, k: CGFloat, t: Double) {
        guard t >= LaunchTime.arcIn else { return }
        var ctx = context
        let period = 1.7
        let specs: [(CGFloat, CGFloat)] = [(13.5, 3.1), (19, 2.1)]
        for (index, spec) in specs.enumerated() {
            let phase = positiveFraction((t - LaunchTime.arcIn - Double(index) * 0.26) / period)
            let r = spec.0 * k * CGFloat(0.94 + 0.13 * phase)
            let alpha = (1 - phase) * (index == 0 ? 1.0 : 0.8)
            let arcCenter = CGPoint(x: center.x + (84 + CGFloat(index) * 7 - 60) * k,
                                    y: center.y - 4 * k)
            var arc = Path()
            arc.addArc(center: arcCenter,
                       radius: r,
                       startAngle: .degrees(-78),
                       endAngle: .degrees(78),
                       clockwise: false)
            ctx.stroke(arc,
                       with: .color(LaunchInk.rose.opacity(alpha)),
                       style: StrokeStyle(lineWidth: spec.1 * k, lineCap: .round))
        }
    }

    private func drawTravelBand(context: GraphicsContext, center: CGPoint, k: CGFloat, t: Double) {
        guard t >= LaunchTime.bandIn else { return }
        var ctx = context
        ctx.opacity = smooth((t - LaunchTime.bandIn) / 0.4)
        // 光带贴着边框内侧跑：路径往里收一点，免得一半漏到图标外面去。
        let inset: CGFloat = 1
        let rect = CGRect(x: center.x + (6 + inset - 60) * k,
                          y: center.y + (6 + inset - 60) * k,
                          width: (108 - inset * 2) * k,
                          height: (108 - inset * 2) * k)
        let outline = Path(roundedRect: rect, cornerRadius: 26 * k)
        let shading = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [LaunchInk.orange, LaunchInk.rose]),
            startPoint: CGPoint(x: center.x - 60 * k, y: center.y - 60 * k),
            endPoint: CGPoint(x: center.x + 60 * k, y: center.y + 60 * k))

        let phase = positiveFraction((t - LaunchTime.bandIn) / 3.4)
        let segment = 0.15
        let head = outline.trimmedPath(from: CGFloat(phase),
                                      to: CGFloat(min(phase + segment, 1)))
        ctx.stroke(head, with: shading, style: StrokeStyle(lineWidth: 2.4 * k, lineCap: .round))
        if phase + segment > 1 {
            let tail = outline.trimmedPath(from: 0, to: CGFloat(phase + segment - 1))
            ctx.stroke(tail, with: shading, style: StrokeStyle(lineWidth: 2.4 * k, lineCap: .round))
        }
    }

    // MARK: - 工具

    private func quad(_ p0: CGPoint, _ c: CGPoint, _ p1: CGPoint, _ u: CGFloat) -> CGPoint {
        let m = 1 - u
        return CGPoint(x: m * m * p0.x + 2 * m * u * c.x + u * u * p1.x,
                       y: m * m * p0.y + 2 * m * u * c.y + u * u * p1.y)
    }

    private func positiveFraction(_ value: Double) -> Double {
        let r = value.truncatingRemainder(dividingBy: 1)
        return r < 0 ? r + 1 : r
    }

    /// 0→1 之间的平滑过渡。
    private func smooth(_ value: Double) -> Double {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// 带一点过冲的缓动：落定不是硬停，而是轻微压过再回。
    private func overshoot(_ value: Double) -> Double {
        let t = min(max(value, 0), 1)
        let c = 1.70158
        let u = t - 1
        return 1 + (c + 1) * u * u * u + c * u * u
    }
}
#endif