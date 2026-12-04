#if os(iOS)
import SwiftUI

/// 深浅模式：与原型「我的 → 深浅模式」一致，默认浅色，可选跟随系统。
enum PhoneAppearance: String, CaseIterable, Identifiable {
    case light, dark, system
    var id: String { rawValue }
    var label: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "深色"
        case .system: return "跟随系统"
        }
    }
    var detail: String {
        switch self {
        case .light: return "默认 · 纯白"
        case .dark: return "影院暗房 · 低亮环境"
        case .system: return "随 iOS 外观自动切换"
        }
    }
}

/// iPhone 端设计令牌，取值来自 `docs/design/assets/proto/base.css`。
/// 两套主题：浅色 / 深色；影院与电视跟随深浅模式，播放器单独固定深色。
struct PhoneTheme {
    var isDark = false
    let bg: Color
    let surface: Color
    let surface2: Color
    let surface3: Color
    let line: Color
    let line2: Color
    let text: Color
    let text2: Color
    let text3: Color
    let text4: Color
    let accent: Color
    let accentSoft: Color
    let ok: Color
    let warn: Color
    let danger: Color

    static let light = PhoneTheme(
        // 页面不铺底色：浅色就是纯白、深色就是纯黑，只有控件与分割线带灰阶。
        bg: .white,
        surface: .white,
        surface2: Color(red: 0.949, green: 0.949, blue: 0.957),
        surface3: Color(red: 0.898, green: 0.898, blue: 0.910),
        line: Color.black.opacity(0.09),
        line2: Color.black.opacity(0.15),
        text: Color(red: 0.094, green: 0.094, blue: 0.102),
        text2: Color(red: 0.361, green: 0.361, blue: 0.376),
        text3: Color(red: 0.522, green: 0.522, blue: 0.541),
        text4: Color(red: 0.678, green: 0.678, blue: 0.694),
        accent: MobileBrand.accentOnLight,
        accentSoft: MobileBrand.accentOnLightSoft,
        ok: MobileBrand.ok,
        warn: MobileBrand.warn,
        danger: MobileBrand.danger
    )

    static let dark = PhoneTheme(
        isDark: true,
        bg: .black,
        surface: Color(red: 0.110, green: 0.110, blue: 0.118),
        surface2: Color(red: 0.173, green: 0.173, blue: 0.180),
        surface3: Color(red: 0.227, green: 0.227, blue: 0.235),
        line: .white.opacity(0.08),
        line2: .white.opacity(0.14),
        text: Color(white: 0.965),
        text2: Color(white: 0.965).opacity(0.70),
        text3: Color(white: 0.965).opacity(0.50),
        text4: Color(white: 0.965).opacity(0.32),
        accent: MobileBrand.accentOnDark,
        accentSoft: MobileBrand.accentOnDarkSoft,
        ok: MobileBrand.okOnDark,
        warn: MobileBrand.warnOnDark,
        danger: MobileBrand.danger
    )

    /// 媒体层：查看器 / 播放页固定使用，与系统深浅无关。
    static let media = PhoneTheme(
        isDark: true,
        bg: .black,
        surface: Color(red: 0.110, green: 0.110, blue: 0.118),
        surface2: Color(red: 0.173, green: 0.173, blue: 0.180),
        surface3: Color(red: 0.227, green: 0.227, blue: 0.235),
        line: .white.opacity(0.08),
        line2: .white.opacity(0.14),
        text: Color(white: 0.965),
        text2: Color(white: 0.965).opacity(0.70),
        text3: Color(white: 0.965).opacity(0.50),
        text4: Color(white: 0.965).opacity(0.32),
        accent: MobileBrand.accentOnDark,
        accentSoft: MobileBrand.accentOnDarkSoft,
        ok: MobileBrand.okOnDark,
        warn: MobileBrand.warnOnDark,
        danger: MobileBrand.danger
    )

    static func resolve(_ appearance: PhoneAppearance, system: ColorScheme) -> PhoneTheme {
        switch appearance {
        case .light: return .light
        case .dark: return .dark
        case .system: return system == .dark ? .dark : .light
        }
    }
}

private struct PhoneThemeKey: EnvironmentKey {
    static let defaultValue = PhoneTheme.light
}

/// 底部胶囊栏从安全区里额外占走的高度。
/// 页面里的悬浮控件要按它往下补回来，否则会比设计位置高一截。
private struct PhoneBottomReserveKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    var phoneTheme: PhoneTheme {
        get { self[PhoneThemeKey.self] }
        set { self[PhoneThemeKey.self] = newValue }
    }

    var phoneBottomReserve: CGFloat {
        get { self[PhoneBottomReserveKey.self] }
        set { self[PhoneBottomReserveKey.self] = newValue }
    }
}

/// 全局 Toast：原型是底部 84pt、1.8 秒自动消失的单例。
@MainActor
@Observable
final class PhoneToast {
    private(set) var message: String?
    private var dismissTask: Task<Void, Never>?

    func show(_ text: String) {
        message = text
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            self?.message = nil
        }
    }
}

// MARK: - 字体

enum PhoneFont {
    static let title = Font.system(size: 29, weight: .bold)
    static let subTitle = Font.system(size: 25, weight: .bold)
    static let h2 = Font.system(size: 19, weight: .semibold)
    static let sheetTitle = Font.system(size: 17, weight: .semibold)
    static let section = Font.system(size: 14, weight: .semibold)
    static let row = Font.system(size: 13.5)
    static let body = Font.system(size: 13.5)
    static let caption = Font.system(size: 11.5)
    static let micro = Font.system(size: 10.5, weight: .semibold)
    static let tab = Font.system(size: 10, weight: .medium)
    static let mono = Font.system(size: 12, design: .monospaced)
    static let serif = Font.system(size: 28, weight: .bold, design: .serif)
}

enum PhoneSpacing {
    static let page: CGFloat = 18
    static let gridGap: CGFloat = 3
    static let cardRadius: CGFloat = 13
    static let sheetRadius: CGFloat = 22
}
#endif