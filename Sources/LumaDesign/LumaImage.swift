#if canImport(AppKit)
import AppKit
import SwiftUI

/// 网格层用的位图类型：Mac 上是 `NSImage`，iPhone / iPad 上是 `UIImage`。
///
/// 缩略图加载、头像、拖拽预览都只认这一个别名，视图里不再出现 `NSImage`。
package typealias LumaImage = NSImage
#elseif canImport(UIKit)
import SwiftUI
import UIKit

package typealias LumaImage = UIImage
#endif

package extension Image {
    /// 从平台位图构造 `Image`：省掉调用方写 `nsImage:` / `uiImage:` 的平台分支。
    init(lumaImage: LumaImage) {
        #if canImport(AppKit)
        self.init(nsImage: lumaImage)
        #else
        self.init(uiImage: lumaImage)
        #endif
    }
}

package extension Color {
    /// 占位底色：与系统「四级标签色」同源，浅色 / 深色自动跟随。
    static var lumaQuaternaryLabel: Color {
        #if canImport(AppKit)
        Color(nsColor: .quaternaryLabelColor)
        #else
        Color(uiColor: .quaternaryLabel)
        #endif
    }

    /// 窗口 / 页面底色：Mac 取窗口背景色，iPhone / iPad 取系统背景色。
    static var lumaWindowBackground: Color {
        #if canImport(AppKit)
        Color(nsColor: .windowBackgroundColor)
        #else
        Color(uiColor: .systemBackground)
        #endif
    }
}

package extension LumaImage {
    /// 位图的实际像素尺寸（不是 pt）。拿不到时返回 `.zero`。
    var lumaPixelSize: CGSize {
        #if canImport(AppKit)
        guard let rep = representations.first else { return .zero }
        return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        #else
        guard let cgImage else { return .zero }
        return CGSize(width: cgImage.width, height: cgImage.height)
        #endif
    }
}

package enum LumaColorMath {
    /// 取颜色的 sRGB 分量（0–1）。拿不到时按白色算，保证亮度判断不会崩。
    package static func rgb(of color: Color) -> (red: CGFloat, green: CGFloat, blue: CGFloat) {
        #if canImport(AppKit)
        let converted = NSColor(color).usingColorSpace(.sRGB) ?? .white
        return (converted.redComponent, converted.greenComponent, converted.blueComponent)
        #else
        var red: CGFloat = 1
        var green: CGFloat = 1
        var blue: CGFloat = 1
        var alpha: CGFloat = 1
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return (red, green, blue)
        #endif
    }
}