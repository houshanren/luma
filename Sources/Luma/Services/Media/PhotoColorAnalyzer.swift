import CoreGraphics
import Foundation

/// 主色识别：按像素统计画面里占比较大的颜色。
///
/// 为什么不用图文模型：真实照片上 SigLIP 的颜色标签余弦只有 0.03–0.08
/// （红玫瑰 0.084、向日葵 0.083，白色 / 黑色 / 灰色更低），按场景标签的阈值根本不会触发；
/// 而颜色本身就是像素统计问题，64×64 采样足够稳定，也比过一遍模型快得多。
///
/// 两级判定：先把每个像素归到色系（红 / 橙 / 黄 / 棕 / 绿 / 青 / 蓝 / 紫 / 粉 / 白 / 黑 / 灰），
/// 色系占到画面 12% 才算命中；再看色系内部最接近的具体色（酒红、藏青、墨绿…），
/// 具体色占到该色系的 45% 才额外输出。这样既不会把一抹红拆成八个相近标签，
/// 又能给出「酒红 + 红色」这种细分结果。
///
/// 所有输出的标题都必须在 `tags.json` 的 `color` 组里存在，否则信息面板与关键词会对不上。
enum PhotoColorAnalyzer {
    /// 采样边长：64×64 = 4096 个像素。
    private static let sampleSize = 64
    /// 色系要占到画面的比例才会被记成标签。
    private static let familyShare = 0.12
    /// 具体色要占到所属色系的比例，才额外输出一个更细的名字。
    private static let shadeShare = 0.45
    /// 黑白灰整体占到这么多，才认为这是一张「低饱和照片」；
    /// 否则白墙、灰地面会把每张照片都染上「白色」。
    private static let achromaticShare = 0.50
    /// 一张照片最多输出几个颜色标签（色系 + 具体色）。
    private static let limit = 4
    /// 色相权重：色相差异放大四倍，避免「深红」被判成「棕色」这类邻近色抢走。
    private static let hueWeight = 4.0

    // MARK: - 色系与具体色

    private struct Shade {
        let title: String
        let hue: Double
        let saturation: Double
        let value: Double
    }

    private enum Family: Int, CaseIterable {
        case red, orange, yellow, brown, green, teal, blue, purple, pink, white, black, gray

        var title: String {
            switch self {
            case .red: return "红色"
            case .orange: return "橙色"
            case .yellow: return "黄色"
            case .brown: return "棕色"
            case .green: return "绿色"
            case .teal: return "青色"
            case .blue: return "蓝色"
            case .purple: return "紫色"
            case .pink: return "粉色"
            case .white: return "白色"
            case .black: return "黑色"
            case .gray: return "灰色"
            }
        }

        var isAchromatic: Bool {
            self == .white || self == .black || self == .gray
        }

        var shades: [Shade] {
            switch self {
            case .red:
                return [Shade(title: "红色", hue: 0, saturation: 0.85, value: 0.85),
                        Shade(title: "朱红", hue: 8, saturation: 0.92, value: 0.90),
                        Shade(title: "酒红", hue: 352, saturation: 0.80, value: 0.35),
                        Shade(title: "珊瑚红", hue: 6, saturation: 0.60, value: 0.92),
                        Shade(title: "橘红", hue: 16, saturation: 0.88, value: 0.92)]
            case .orange:
                return [Shade(title: "橙色", hue: 30, saturation: 0.85, value: 0.88),
                        Shade(title: "杏色", hue: 26, saturation: 0.30, value: 0.95),
                        Shade(title: "驼色", hue: 33, saturation: 0.38, value: 0.68)]
            case .yellow:
                return [Shade(title: "黄色", hue: 50, saturation: 0.86, value: 0.88),
                        Shade(title: "柠檬黄", hue: 58, saturation: 0.80, value: 0.97),
                        Shade(title: "姜黄", hue: 44, saturation: 0.70, value: 0.70),
                        Shade(title: "卡其色", hue: 45, saturation: 0.26, value: 0.60)]
            case .brown:
                return [Shade(title: "棕色", hue: 28, saturation: 0.55, value: 0.42),
                        Shade(title: "咖啡色", hue: 24, saturation: 0.62, value: 0.20)]
            case .green:
                return [Shade(title: "绿色", hue: 128, saturation: 0.75, value: 0.58),
                        Shade(title: "草绿", hue: 100, saturation: 0.70, value: 0.70),
                        Shade(title: "橄榄绿", hue: 84, saturation: 0.48, value: 0.40),
                        Shade(title: "墨绿", hue: 150, saturation: 0.65, value: 0.24),
                        Shade(title: "薄荷绿", hue: 160, saturation: 0.34, value: 0.92)]
            case .teal:
                return [Shade(title: "青色", hue: 180, saturation: 0.75, value: 0.75),
                        Shade(title: "湖蓝", hue: 195, saturation: 0.70, value: 0.74)]
            case .blue:
                return [Shade(title: "蓝色", hue: 226, saturation: 0.75, value: 0.52),
                        Shade(title: "藏青", hue: 228, saturation: 0.78, value: 0.18),
                        Shade(title: "宝蓝", hue: 222, saturation: 0.85, value: 0.74),
                        Shade(title: "天蓝", hue: 205, saturation: 0.45, value: 0.92)]
            case .purple:
                return [Shade(title: "紫色", hue: 282, saturation: 0.55, value: 0.58),
                        Shade(title: "薰衣草紫", hue: 272, saturation: 0.28, value: 0.92)]
            case .pink:
                return [Shade(title: "粉色", hue: 330, saturation: 0.45, value: 0.90),
                        Shade(title: "玫红", hue: 335, saturation: 0.72, value: 0.78),
                        Shade(title: "藕粉", hue: 348, saturation: 0.30, value: 0.93)]
            case .white:
                return [Shade(title: "白色", hue: 0, saturation: 0.04, value: 0.96),
                        Shade(title: "象牙白", hue: 45, saturation: 0.14, value: 0.93),
                        Shade(title: "米色", hue: 40, saturation: 0.22, value: 0.88)]
            case .black:
                return [Shade(title: "黑色", hue: 0, saturation: 0.05, value: 0.07),
                        Shade(title: "深灰", hue: 0, saturation: 0.06, value: 0.27)]
            case .gray:
                return [Shade(title: "灰色", hue: 0, saturation: 0.05, value: 0.50),
                        Shade(title: "浅灰", hue: 0, saturation: 0.05, value: 0.72)]
            }
        }
    }

    // MARK: - 输出

    /// 画面主色：色系按占比从高到低，最多 4 个标签（色系 + 具体色）。
    static func titles(cgImage: CGImage) -> [String] {
        guard let samples = pixelSamples(cgImage), !samples.isEmpty else { return [] }
        var familyCounts = [Int](repeating: 0, count: Family.allCases.count)
        var shadeCounts = [Family: [Int: Int]]()
        var speciesCounts = [Family: Int]()
        for sample in samples {
            guard let family = classify(sample) else { continue }
            familyCounts[family.rawValue] += 1
            speciesCounts[family, default: 0] += 1
            let shades = family.shades
            let shadeIndex = nearestShadeIndex(sample, in: shades, achromatic: family.isAchromatic)
            var counts = shadeCounts[family, default: [:]]
            counts[shadeIndex, default: 0] += 1
            shadeCounts[family] = counts
        }

        let total = Double(samples.count)
        var ranked: [(family: Family, share: Double)] = []
        for (index, count) in familyCounts.enumerated() where count > 0 {
            let family = Family(rawValue: index) ?? .gray
            let share = Double(count) / total
            guard share >= familyShare else { continue }
            ranked.append((family, share))
        }
        let achromaticTotal = ranked.filter { $0.family.isAchromatic }.reduce(0.0) { $0 + $1.share }
        if achromaticTotal < achromaticShare, ranked.contains(where: { $0.family.isAchromatic }) {
            ranked.removeAll { $0.family.isAchromatic }
        }
        ranked.sort { $0.share > $1.share }

        var titles: [String] = []
        for item in ranked where titles.count < limit {
            // 具体色：占所属色系 45% 以上才额外输出。
            let familyTotal = Double(speciesCounts[item.family] ?? 0)
            if familyTotal > 0, let counts = shadeCounts[item.family],
               let best = counts.max(by: { $0.value < $1.value }),
               Double(best.value) / familyTotal >= shadeShare {
                let shade = item.family.shades[best.key].title
                if shade != item.family.title, !titles.contains(shade) {
                    titles.append(shade)
                }
            }
            if !titles.contains(item.family.title) {
                titles.append(item.family.title)
            }
        }
        return Array(titles.prefix(limit))
    }

    // MARK: - 像素统计

    private struct HSVSample {
        let hue: Double
        let saturation: Double
        let value: Double
    }

    private static func pixelSamples(_ image: CGImage) -> [HSVSample]? {
        let size = sampleSize
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue
            | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = bytes.withUnsafeMutableBytes({ buffer -> CGContext? in
            guard let base = buffer.baseAddress else { return nil }
            return CGContext(data: base,
                             width: size,
                             height: size,
                             bitsPerComponent: 8,
                             bytesPerRow: size * 4,
                             space: CGColorSpaceCreateDeviceRGB(),
                             bitmapInfo: bitmapInfo)
        }) else { return nil }
        // 先铺白底：带透明通道的 PNG 不会被当成整片黑色。
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))

        var samples: [HSVSample] = []
        samples.reserveCapacity(size * size)
        for offset in stride(from: 0, to: bytes.count, by: 4) {
            // byteOrder32Little + premultipliedFirst = BGRA
            let blue = Double(bytes[offset]) / 255
            let green = Double(bytes[offset + 1]) / 255
            let red = Double(bytes[offset + 2]) / 255
            let maximum = max(red, green, blue)
            let minimum = min(red, green, blue)
            let delta = maximum - minimum
            let saturation = maximum > 0 ? delta / maximum : 0
            var hue: Double = 0
            if delta > 0 {
                if maximum == red {
                    hue = 60 * ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
                } else if maximum == green {
                    hue = 60 * ((blue - red) / delta + 2)
                } else {
                    hue = 60 * ((red - green) / delta + 4)
                }
                if hue < 0 { hue += 360 }
            }
            samples.append(HSVSample(hue: hue, saturation: saturation, value: maximum))
        }
        return samples
    }

    /// 像素 → 色系；返回 nil 表示这个像素不参与统计（肤色）。
    private static func classify(_ sample: HSVSample) -> Family? {
        let saturation = sample.saturation
        let value = sample.value
        if saturation < 0.18 {
            // 暖白、米白也归到这里：低饱和的暖色调肉眼就是白 / 灰，不该被算成橙色。
            if value >= 0.82 { return .white }
            if value <= 0.20 { return .black }
            return value >= 0.35 ? .gray : .black
        }
        switch sample.hue {
        case ..<12, 350...:
            return saturation < 0.62 && value > 0.65 ? .pink : .red
        case ..<35:
            // 橙色与肤色同区间：低饱和又不太暗的橙多半是皮肤，不计入颜色统计。
            if saturation <= 0.55, value >= 0.35, value < 0.95 { return nil }
            return value < 0.50 ? .brown : .orange
        case ..<66:
            return value < 0.45 ? .brown : .yellow
        case ..<160:
            return .green
        case ..<195:
            return .teal
        case ..<250:
            return .blue
        case ..<300:
            return .purple
        default:
            // 300–350 的品红：亮的看作品红 / 粉，暗的才算紫。
            return value > 0.60 ? .pink : .purple
        }
    }

    private static func nearestShadeIndex(_ sample: HSVSample,
                                          in shades: [Shade],
                                          achromatic: Bool) -> Int {
        var bestIndex = 0
        var bestDistance = Double.greatestFiniteMagnitude
        for (index, shade) in shades.enumerated() {
            var distance = 0.0
            if !achromatic {
                let raw = abs(sample.hue - shade.hue)
                let hueDelta = min(raw, 360 - raw) / 180 * hueWeight
                distance += hueDelta * hueDelta
            }
            let saturationDelta = sample.saturation - shade.saturation
            let valueDelta = sample.value - shade.value
            distance += saturationDelta * saturationDelta + valueDelta * valueDelta
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return bestIndex
    }
}
