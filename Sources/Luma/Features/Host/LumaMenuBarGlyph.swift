import AppKit

/// 菜单栏与面板头部共用的品牌小标：外环 + 六边形「光瞳」。
///
/// 不再直接缩放 1024 的 App 图标：状态栏只有 18pt，彩色圆盘缩下来会糊成一团；
/// 这里用矢量绘制并标记为 template，系统会按菜单栏明暗自动着色。
enum LumaMenuBarGlyph {
    static let image: NSImage = {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let center = NSPoint(x: rect.midX, y: rect.midY)

            // 外环：留 1.6pt 边距，菜单栏里不会贴边。
            let ring = NSBezierPath(ovalIn: NSRect(x: 1.7, y: 1.7, width: 14.6, height: 14.6))
            ring.lineWidth = 1.3
            ring.stroke()

            // 六边形光瞳：品牌里最容易被认出的形状，实心保证 18pt 下仍然清晰。
            let hexagon = NSBezierPath()
            let radius: CGFloat = 4.4
            for index in 0..<6 {
                let angle = CGFloat.pi / 3 * CGFloat(index) + .pi / 6
                let point = NSPoint(x: center.x + radius * cos(angle),
                                    y: center.y + radius * sin(angle))
                index == 0 ? hexagon.move(to: point) : hexagon.line(to: point)
            }
            hexagon.close()
            hexagon.fill()

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "拾光主机"
        return image
    }()
}