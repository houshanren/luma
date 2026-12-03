import Foundation

#if canImport(AppKit)
import AppKit
#endif

/// 网格层里少数几处需要「桌面才有」的输入信息，收在同一个出口。
///
/// 触屏端没有修饰键、没有鼠标双击计数，这里给出等价的默认值，
/// 视图层就不用到处写 `#if`。
package enum LumaPlatform {
    /// 点选时是否按着多选修饰键：Mac 上认 ⌘ / ⇧，触屏端恒为否。
    package static var isMultiSelectModifierHeld: Bool {
        #if canImport(AppKit)
        let flags = NSEvent.modifierFlags
        return flags.contains(.command) || flags.contains(.shift)
        #else
        return false
        #endif
    }

    /// 本次点击是第几次连击：Mac 读当前事件，触屏端交给手势的间隔判定。
    package static var currentClickCount: Int {
        #if canImport(AppKit)
        return NSApp.currentEvent?.clickCount ?? 0
        #else
        return 0
        #endif
    }

    /// 系统双击间隔（秒）。触屏端没有鼠标双击，用系统默认的 0.5 秒。
    package static var doubleClickInterval: TimeInterval {
        #if canImport(AppKit)
        return NSEvent.doubleClickInterval
        #else
        return 0.5
        #endif
    }
}