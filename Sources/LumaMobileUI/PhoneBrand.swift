import SwiftUI

/// 拾光移动端的品牌色：暮金 + 余烬。
/// 取 `docs/design/icon-concepts` 里「光圈纪元 / 指尖拾光」的方向：
/// 底色是墨与暖黑，唯一的高光是光本身，不用蓝紫渐变。
///
/// 名字刻意**不叫** `LumaBrand`：那个名字属于 `LumaDesign` 里的官网色板
/// （coral / amber / mint / cyan / violet / pink，mac 侧 772 处引用）。
/// 两个同名 `LumaBrand` 会让 `LumaMobileUI` 静默遮蔽共享层那一份——
/// 同一个 `LumaBrand.amber` 在手机上解析成褐金、在 mac 上解析成浅黄，编译不报错。
///
/// 这里同时是移动端**品牌色与语义色的唯一来源**：`PhoneTheme` 只按深浅模式挑、
/// `MobileTokens` 的 ok / warn / danger 也从这里取，改一次品牌色只动这一个文件。
enum MobileBrand {
    /// 品牌色阶：暮金四步，浅 → 深。
    static let glow = Color(red: 1.000, green: 0.847, blue: 0.616)
    static let gold = Color(red: 0.949, green: 0.757, blue: 0.478)
    static let amber = Color(red: 0.886, green: 0.596, blue: 0.384)
    static let ember = Color(red: 0.780, green: 0.463, blue: 0.290)

    static let gradient = Gradient(colors: [glow, gold, amber])

    /// 品牌角标 / Logo 的底：墨黑透一点暖，像暗房里的一盏灯。
    static let tileGradient = LinearGradient(colors: [Color(red: 0.114, green: 0.098, blue: 0.078),
                                                      Color(red: 0.176, green: 0.145, blue: 0.106),
                                                      Color(red: 0.098, green: 0.086, blue: 0.075)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)

    // MARK: - 界面强调色

    /// 浅色模式用更深的褐金，白底上才够对比；深色模式直接用 `gold` 那一档。
    static let accentOnLight = Color(red: 0.596, green: 0.408, blue: 0.153)
    static let accentOnLightSoft = Color(red: 0.741, green: 0.545, blue: 0.267).opacity(0.12)
    static let accentOnDark = Color(red: 0.910, green: 0.706, blue: 0.404)
    static let accentOnDarkSoft = Color(red: 0.910, green: 0.706, blue: 0.404).opacity(0.14)

    // MARK: - 语义色

    /// 成功 / 警告 / 危险：手机（`PhoneTheme`）与 iPad（`MobileTokens`）共用同一份，
    /// 以前两套令牌各写一遍，`surface2` 那类值已经漂移过了。
    static let ok = Color(red: 0.090, green: 0.592, blue: 0.416)
    static let okOnDark = Color(red: 0.498, green: 0.820, blue: 0.725)
    static let warn = Color(red: 0.722, green: 0.475, blue: 0.102)
    static let warnOnDark = Color(red: 0.909, green: 0.706, blue: 0.404)
    static let danger = Color(red: 0.824, green: 0.271, blue: 0.247)
}

// 下面是纯视图（自绘图标 / 标志 / 角标），只在 iOS 侧编译；
// 上面的 `MobileBrand` 是纯色值，mac 也要能编译 `MobileTokens`。
#if os(iOS)

/// 品牌标志：六叶光圈里的一粒光。
/// 用在主机卡片、空状态与启动页；和 icon-concepts 的「光圈纪元」同一套语言。
struct LumaMark: View {
    var size: CGFloat = 44

    var body: some View {
        Canvas { context, canvas in
            let mini = min(canvas.width, canvas.height)
            let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)

            context.fill(Path(ellipseIn: CGRect(x: center.x - mini * 0.5,
                                                y: center.y - mini * 0.5,
                                                width: mini,
                                                height: mini)),
                         with: .radialGradient(
                            Gradient(colors: [MobileBrand.gold.opacity(0.30), MobileBrand.gold.opacity(0)]),
                            center: center,
                            startRadius: 0,
                            endRadius: mini * 0.52))

            let ring = Path(ellipseIn: CGRect(x: center.x - mini * 0.34,
                                              y: center.y - mini * 0.34,
                                              width: mini * 0.68,
                                              height: mini * 0.68))
            context.stroke(ring,
                           with: .linearGradient(MobileBrand.gradient,
                                                 startPoint: CGPoint(x: center.x - mini * 0.3,
                                                                     y: center.y - mini * 0.3),
                                                 endPoint: CGPoint(x: center.x + mini * 0.3,
                                                                   y: center.y + mini * 0.3)),
                           style: StrokeStyle(lineWidth: mini * 0.06, lineCap: .round))

            // 三片光圈叶
            for index in 0..<3 {
                var blade = Path()
                let start = Angle.degrees(Double(index) * 120 - 24)
                blade.addArc(center: center,
                             radius: mini * 0.21,
                             startAngle: start,
                             endAngle: start + .degrees(54),
                             clockwise: false)
                context.stroke(blade,
                               with: .color(MobileBrand.glow.opacity(0.85)),
                               style: StrokeStyle(lineWidth: mini * 0.05, lineCap: .round))
            }

            // 中间那粒光
            let core = CGRect(x: center.x - mini * 0.075,
                              y: center.y - mini * 0.075,
                              width: mini * 0.15,
                              height: mini * 0.15)
            context.fill(Path(ellipseIn: core), with: .color(MobileBrand.glow))
        }
        .frame(width: size, height: size)
        .drawingGroup()
    }
}

/// 品牌角标：暖黑底 + 光圈标志，替代之前的蓝紫橙渐变方块。
struct MobileBrandTile: View {
    var size: CGFloat = 46
    var corner: CGFloat = 13

    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(MobileBrand.tileGradient)
            .frame(width: size, height: size)
            .overlay {
                LumaMark(size: size * 0.62)
            }
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 0.5)
            }
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.14), .clear],
                                         startPoint: .top, endPoint: .center))
                    .frame(height: size * 0.5)
                    .allowsHitTesting(false)
            }
            .shadow(color: MobileBrand.amber.opacity(0.18), radius: 10, y: 4)
    }
}

#endif