import SwiftUI
import AppKit
import CoreGraphics
import LumaContentCore


/// 设置全局搜索的一条索引项：点一下跳到对应分页。
struct SettingsSearchEntry: Identifiable {
    let title: String
    let keywords: String
    let tab: SettingsTab

    var id: String { "\(tab.rawValue)-\(title)" }
}


/// 搜索面板的一行：图标 + 标题/所在页 + 回车提示；悬停时整行高亮。
struct SearchResultRow: View {
    let entry: SettingsSearchEntry
    let query: String
    let highlighted: Bool
    let action: () -> Void

    /// 命中的那几个字加粗并染成强调色，比只列标题更快确认。
    private var title: AttributedString {
        var text = AttributedString(entry.title)
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty,
              let range = entry.title.range(of: needle, options: .caseInsensitive),
              let lower = AttributedString.Index(range.lowerBound, within: text),
              let upper = AttributedString.Index(range.upperBound, within: text) else { return text }
        text[lower..<upper].foregroundColor = .accentColor
        text[lower..<upper].font = .system(size: 12, weight: .semibold)
        return text
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: entry.tab.symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 22, height: 22)
                    .background(Color.accentColor.opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Text(entry.tab.title)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 6)
                Image(systemName: highlighted ? "return" : "arrow.turn.down.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(highlighted ? Color.accentColor : Color.secondary.opacity(0.55))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(highlighted ? Color.accentColor.opacity(0.09) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
