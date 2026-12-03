import SwiftUI

/// 手机 / 平板共用的设计令牌：取值来自 `docs/design/assets/proto/base.css`，
/// 与 `docs/design/mobile-design-tokens-2026-12.md` 一一对应。
///
/// 与 `PhoneTheme` 的分工：这一份是 **iPad 原型语言**的值层（中性灰底 + 蓝强调），
/// `PhoneTheme` 是 **iPhone 暮金语言**的深浅两层。两者是有意的产品差异，不合并；
/// 但**品牌色与语义色不再各写一遍**——`ok` / `warn` / `danger` 直接取 `MobileBrand`，
/// 以前这三处两边各存一份字面量，改色必然漏一端。
public enum MobileTokens {

    public enum Color {
        public static let bg = SwiftUI.Color.white
        public static let surface = SwiftUI.Color.white
        public static let surface2 = SwiftUI.Color(red: 0.957, green: 0.961, blue: 0.969)   // #F4F5F7
        public static let text = SwiftUI.Color(red: 0.078, green: 0.090, blue: 0.114)        // #14171D
        public static let text2 = SwiftUI.Color(red: 0.365, green: 0.392, blue: 0.447)       // #5D6472
        public static let text3 = SwiftUI.Color(red: 0.561, green: 0.592, blue: 0.647)       // #8F97A5
        public static let text4 = SwiftUI.Color(red: 0.702, green: 0.729, blue: 0.776)       // #B3BAC6
        /// 原型期的蓝强调色，只有 iPad 在用；iPhone 的强调色是 `MobileBrand.accentOnLight`。
        public static let accent = SwiftUI.Color(red: 0.184, green: 0.420, blue: 1.0)        // #2F6BFF
        public static let accentSoft = SwiftUI.Color(red: 0.184, green: 0.420, blue: 1.0).opacity(0.09)
        public static let gold = SwiftUI.Color(red: 0.909, green: 0.706, blue: 0.404)        // #E8B467
        public static let goldDeep = SwiftUI.Color(red: 0.635, green: 0.463, blue: 0.122)    // #A2761F
        public static let ok = MobileBrand.ok
        public static let warn = MobileBrand.warn
        public static let danger = MobileBrand.danger
        public static let surface3 = SwiftUI.Color(red: 0.914, green: 0.922, blue: 0.941)    // #E9EBF0
        public static let line = SwiftUI.Color(red: 0.063, green: 0.078, blue: 0.118).opacity(0.08)
        public static let line2 = SwiftUI.Color(red: 0.063, green: 0.078, blue: 0.118).opacity(0.15)

        // 深色媒体层：查看器 / 播放器 / 影院
        public static let mediaBg = SwiftUI.Color(red: 0.039, green: 0.043, blue: 0.051)     // #0A0B0D
        public static let mediaBg2 = SwiftUI.Color(red: 0.082, green: 0.090, blue: 0.106)    // #15171B
        public static let mediaText = SwiftUI.Color(red: 0.949, green: 0.957, blue: 0.973)   // #F2F4F8
    }

    public enum Spacing {
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let page: CGFloat = 18
    }

    public enum Radius {
        public static let small: CGFloat = 9
        public static let card: CGFloat = 13
        public static let large: CGFloat = 18
        public static let sheet: CGFloat = 24
    }

    public enum Font {
        public static let pageTitle = SwiftUI.Font.system(size: 29, weight: .bold)
        public static let sectionTitle = SwiftUI.Font.system(size: 14, weight: .semibold)
        public static let cardTitle = SwiftUI.Font.system(size: 13, weight: .medium)
        public static let body = SwiftUI.Font.system(size: 13)
        public static let caption = SwiftUI.Font.system(size: 11)
        public static let micro = SwiftUI.Font.system(size: 9.5, weight: .semibold)
        public static let mono = SwiftUI.Font.system(size: 15, design: .monospaced)
        public static let padTitle = SwiftUI.Font.system(size: 21, weight: .semibold)
    }
}

/// 缩略图解码：`CGImage` 方案在 iOS / macOS 都能编译，不引入 UIKit。
public enum MobileImage {
    public static func decode(_ data: Data) -> Image? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return Image(decorative: image, scale: 1)
    }
}