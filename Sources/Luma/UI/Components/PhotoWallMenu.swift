import AppKit
import LumaDomain

/// 右键菜单里的一格：自己持有动作闭包，`NSMenuItem` 只用它当 target。
///
/// `NSMenuItem.target` 是弱引用，所以必须让格子自己既是 target 又是闭包的持有者，
/// 否则菜单一弹出闭包就被释放、点下去什么也不会发生。
private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: nil, keyEquivalent: "")
        target = self
        action = #selector(invoke)
        isEnabled = enabled
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func invoke() { handler() }
}

/// 自绘图库的右键菜单（`NSMenu` 版）。
///
/// 自绘墙是一个 `NSView`，用不了 SwiftUI 的 `.contextMenu`。
/// 内容来自 `PhotoMenu.items`，和 SwiftUI 网格里的那份完全同源——只换渲染器。
@MainActor
enum PhotoWallMenu {
    static func make(store: LibraryStore,
                     selection: SelectionModel,
                     photo: PhotoItem,
                     ids: Set<UUID>) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        fill(menu, with: PhotoMenu.items(store: store,
                                         selection: selection,
                                         photo: photo,
                                         ids: ids))
        return menu
    }

    private static func fill(_ menu: NSMenu, with items: [PhotoMenuItem]) {
        for item in items {
            switch item {
            case .separator:
                menu.addItem(.separator())
            case .note(let text):
                let note = NSMenuItem(title: text, action: nil, keyEquivalent: "")
                note.isEnabled = false
                menu.addItem(note)
            case .action(let action):
                let entry = ClosureMenuItem(title: action.title,
                                            enabled: action.enabled,
                                            handler: action.run)
                entry.state = action.checked ? .on : .off
                entry.image = symbol(action.icon)
                menu.addItem(entry)
            case .submenu(let title, let icon, let enabled, let children):
                let entry = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                entry.isEnabled = enabled
                entry.image = symbol(icon)
                let submenu = NSMenu()
                submenu.autoenablesItems = false
                fill(submenu, with: children)
                entry.submenu = submenu
                menu.addItem(entry)
            }
        }
    }

    private static func symbol(_ name: String?) -> NSImage? {
        guard let name else { return nil }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }
}