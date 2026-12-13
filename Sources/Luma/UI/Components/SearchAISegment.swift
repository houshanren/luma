import SwiftUI

/// 搜索框尾部统一的「问 AI」入口：所有页面共用这一份逻辑。
///
/// 用法：放进任意搜索框的 `HStack` 末尾即可。搜索词非空时会带进助手输入框，
/// 输入框为空则直接打开助手；没有 `LibraryStore` 的页面（如星图）自动隐藏。
struct SearchAISegment: View {
    @Environment(LibraryStore.self) private var store: LibraryStore?
    /// 当前搜索词：非空时带进助手。
    var query: String
    /// 窄栏 / 小搜索框只显示星标。
    var compact = false
    /// 与搜索输入之间是否画一条细分割线。
    var showsDivider = true
    /// 自定义动作（例如影院要先收起搜索面板）；默认打开助手。
    var onAsk: ((String) -> Void)? = nil

    @State private var hovering = false

    var body: some View {
        if let store {
            HStack(spacing: 0) {
                if showsDivider {
                    Rectangle()
                        .fill(Color.primary.opacity(0.14))
                        .frame(width: 0.5)
                        .frame(maxHeight: .infinity)
                        .padding(.vertical, LumaToolbarMetrics.pillDividerInset)
                        .padding(.horizontal, 6)
                }
                Button {
                    let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let onAsk {
                        onAsk(text)
                    } else {
                        // 和入口按钮一致：打开状态下再点一次收起。
                        if !text.isEmpty { store.aiInput = text }
                        store.toggleAIWorkspace()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                        if !compact {
                            Text("问 AI")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, compact ? 4 : 5)
                    // 内高撑满胶囊：hover 高亮跟胶囊一样高，不再缩成中间一小条。
                    .frame(maxHeight: .infinity)
                    .background(Color.accentColor.opacity(hovering ? 0.14 : 0),
                                in: Capsule(style: .continuous))
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .frame(maxHeight: .infinity)
                .padding(.vertical, LumaToolbarMetrics.pillInnerInset)
                .onHover { hovering = $0 }
                .help(helpText)
                .accessibilityLabel("问 AI")
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var helpText: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "问 AI（⌘J）"
            : "用「\(query)」问 AI（⌘J）"
    }
}
