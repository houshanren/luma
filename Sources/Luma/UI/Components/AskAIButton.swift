import SwiftUI

/// 页面级「问 AI」按钮：没有搜索框的页面统一用它，避免每个页面各写一套。
///
/// 默认行为与搜索框里的入口一致：未打开则打开并聚焦，已打开则收起；
/// 需要自定义动作（例如先收起当前面板）时传 `action`。
struct AskAIButton: View {
    @Environment(LibraryStore.self) private var store: LibraryStore?
    var label = "问 AI"
    var height: CGFloat = 22
    /// 默认使用强调色；影院等特殊页面可以传自己的色。
    var tint: Color? = nil
    var help: String = "问 AI（⌘J）"
    /// 只留星标图标：查看器这类工具栏空间紧张的地方用。
    var iconOnly = false
    /// 自定义动作；默认打开 / 收起助手。
    var action: (() -> Void)? = nil

    private var color: Color { tint ?? Color.accentColor }

    var body: some View {
        if let store {
            Button {
                if let action {
                    action()
                } else {
                    store.toggleAIWorkspace()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10.5, weight: .semibold))
                    if !iconOnly {
                        Text(label)
                            .font(.system(size: 10.5, weight: .medium))
                    }
                }
                .foregroundStyle(color)
                .padding(.horizontal, iconOnly ? 6 : 8)
                .frame(height: height)
                .background(color.opacity(0.10), in: Capsule(style: .continuous))
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel("问 AI")
        }
    }
}
