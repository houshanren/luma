import SwiftUI
import AppKit

/// 网格与列表共用的照片右键菜单（SwiftUI 版）。
///
/// 内容来自 `PhotoMenu.items`——与自绘墙的 `NSMenu` 同一份描述，这里只负责渲染，
/// 两边不再各维护一套菜单项。业务动作全部来自 `LibraryStore`，
/// 网格组件通过 `PhotoGridHost.contextMenu` 回调挂载，不直接依赖 Store。
struct PhotoContextMenu: View {
    @Environment(LibraryStore.self) private var store
    @Environment(SelectionModel.self) private var selectionModel
    let photo: PhotoItem
    /// 右键目标：点击的项目在选区里时是整选区，否则只有这一项（由 `PhotoCell` 计算）。
    let actionIDs: Set<UUID>

    var body: some View {
        let items = PhotoMenu.items(store: store,
                                    selection: selectionModel,
                                    photo: photo,
                                    ids: actionIDs)
        Group {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                PhotoMenuItemView(item: item)
            }
        }
    }
}

/// 一条菜单描述在 SwiftUI 里的渲染。
private struct PhotoMenuItemView: View {
    let item: PhotoMenuItem

    var body: some View {
        switch item {
        case .separator:
            Divider()
        case .note(let text):
            Text(text)
                .disabled(true)
        case .action(let action):
            Button(role: action.destructive ? .destructive : nil) {
                action.run()
            } label: {
                if action.checked {
                    Label(action.title, systemImage: "checkmark")
                } else if let icon = action.icon {
                    Label(action.title, systemImage: icon)
                } else {
                    Text(action.title)
                }
            }
            .disabled(!action.enabled)
        case .submenu(let title, let icon, let enabled, let children):
            Menu {
                ForEach(Array(children.enumerated()), id: \.offset) { _, child in
                    PhotoMenuItemView(item: child)
                }
            } label: {
                if let icon {
                    Label(title, systemImage: icon)
                } else {
                    Text(title)
                }
            }
            .disabled(!enabled)
        }
    }
}