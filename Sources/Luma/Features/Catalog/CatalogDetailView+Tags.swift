import AppKit
import SwiftUI
import LumaContentCore
import LumaSourceKit

extension CatalogDetailView {

    /// 点标签去资源页看跨源聚合结果。
    func openTagSearch(_ tag: String) {
        let keyword = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return }
        catalog.globalQuery = keyword
        catalog.setHubTab(.browse)
        store.navigate(to: .catalogSources)
    }

    /// 人物 / 机构卡片：资料库字段 + 彩色标签，整卡可点进档案，标签可点看聚合。
    struct PersonMatchCard: View {
        let match: PersonMatch
        var onOpen: () -> Void
        var onTag: (String) -> Void

        @State private var hovering = false

        private var accent: Color {
            match.role == "片商" ? LumaBrand.cyan : LumaBrand.coral
        }

        private var detailFacts: [CatalogPersonFact] {
            (match.info?.facts ?? []).filter { $0.label != "标签" }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                header
                if match.info != nil {
                    summaryText
                    factChips
                    tagRow
                    matchedNote
                } else {
                    missingNote
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { cardBackground }
            .overlay { cardBorder }
            .shadow(color: .black.opacity(hovering ? 0.18 : 0.08),
                    radius: hovering ? 12 : 5, y: hovering ? 5 : 2)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .onHover { value in
                withAnimation(.easeOut(duration: 0.16)) { hovering = value }
            }
            .help(match.hasRecord
                  ? "查看 \(match.name) 的内置资料与跨源作品"
                  : "查看 \(match.name) 的跨源作品")
        }

        @ViewBuilder
        private var summaryText: some View {
            if let info = match.info {
                Text(info.summary)
                    .font(.system(size: 11.5))
                    .lineSpacing(2.5)
                    .foregroundStyle(Color.primary.opacity(0.82))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        @ViewBuilder
        private var factChips: some View {
            if !detailFacts.isEmpty {
                CatalogFlowLayout(spacing: 5, lineSpacing: 5) {
                    ForEach(detailFacts) { fact in
                        HStack(spacing: 3) {
                            Text(fact.label)
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                            Text(fact.value)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.primary.opacity(0.78))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.primary.opacity(0.055),
                                    in: Capsule(style: .continuous))
                    }
                }
            }
        }

        @ViewBuilder
        private var tagRow: some View {
            if !match.tags.isEmpty {
                CatalogFlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(match.tags, id: \.self) { tag in
                        CatalogDatabaseTagPill(text: tag, tint: tagTint(tag)) {
                            onTag(tag)
                        }
                    }
                }
            }
        }

        @ViewBuilder
        private var matchedNote: some View {
            if let from = match.matchedFrom {
                Text("匹配自「\(from)」")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }

        private var missingNote: some View {
            Text("内置资料库暂未收录，点击查看跨源作品。")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
        }

        private var header: some View {
            HStack(spacing: 8) {
                CatalogAvatarView(name: match.name,
                                  base64: match.info?.avatarBase64,
                                  size: 30,
                                  ringColor: accent.opacity(0.34))
                    .shadow(color: accent.opacity(hovering ? 0.35 : 0.16), radius: 6, y: 2)

                Text(match.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(match.role)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: Capsule(style: .continuous))

                Spacer(minLength: 0)

                if match.hasRecord {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 8.5))
                        Text("资料库")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(accent.opacity(0.12), in: Capsule(style: .continuous))
                    .overlay {
                        Capsule().strokeBorder(accent.opacity(0.24), lineWidth: LumaControlMetrics.hairline)
                    }
                }
            }
        }

        private var cardBackground: some View {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AnyShapeStyle(
                    match.hasRecord
                    ? LinearGradient(colors: [accent.opacity(hovering ? 0.17 : 0.11),
                                              Color.primary.opacity(0.03)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
                    : LinearGradient(colors: [Color.primary.opacity(0.05),
                                              Color.primary.opacity(0.025)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
                ))
        }

        private var cardBorder: some View {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(match.hasRecord
                              ? accent.opacity(hovering ? 0.55 : 0.28)
                              : Color.primary.opacity(0.07),
                              lineWidth: hovering ? 1 : 0.7)
        }

        private func tagTint(_ tag: String) -> Color {
            let palette: [Color] = [LumaBrand.coral, LumaBrand.amber, LumaBrand.mint,
                                    LumaBrand.cyan, LumaBrand.violet, LumaBrand.pink]
            let sum = tag.unicodeScalars.reduce(0) { $0 + Int($1.value) }
            return palette[sum % palette.count]
        }
    }
}
