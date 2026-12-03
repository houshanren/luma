import AppKit
import SwiftUI
import LumaContentCore
import LumaSourceKit

extension CatalogDetailView {

    /// 详情里除人物 / 机构以外的结构化信息：上线日期、时长、番号等。
    /// 女优与片商统一放进「人物与机构」，避免同一批名字在两栏重复出现。
    func infoFacts(_ detail: CatalogDetail) -> [CatalogDetailFact] {
        var facts = detail.facts.filter { Self.personRole(for: $0.label) == nil }
        // 站点没给时长、但这部片已经播放过：用本地进度里的真实片长回填。
        if !facts.contains(where: { $0.label == "时长" }),
           let source,
           let progress = catalog.progress(sourceID: source.id, itemID: detail.item.id),
           progress.duration.isFinite, progress.duration > 20 {
            facts.append(CatalogDetailFact(label: "时长", value: Self.durationText(progress.duration)))
        }
        return facts
    }

    static func durationText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return "\(hours):" + String(format: "%02d:%02d", minutes, total % 60)
        }
        return "\(minutes):" + String(format: "%02d", total % 60)
    }

    /// 结构化信息（上线日期 / 更新状态 / 出品 / 播放量…）按自适应列排版。
    func factsSection(_ detail: CatalogDetail) -> some View {
        let facts = infoFacts(detail)
        return VStack(alignment: .leading, spacing: 12) {
            sectionHeader("详情", detail: "\(facts.count) 项")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 22)],
                      alignment: .leading, spacing: 16) {
                ForEach(facts) { fact in
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(LinearGradient(colors: [Color.accentColor,
                                                          Color.accentColor.opacity(0.22)],
                                                 startPoint: .top, endPoint: .bottom))
                            .frame(width: 2.5, height: 30)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(fact.label)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text(fact.value)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
            }
        }
        .padding(.horizontal, 26)
    }

    /// 站点标签：模特 / 题材 / 分类等，点一下按关键词做跨源聚合搜索。
    func tagsSection(_ detail: CatalogDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("标签", detail: "\(detail.tags.count) 个")
            CatalogFlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(detail.tags, id: \.self) { tag in
                    CatalogDatabaseTagPill(text: tag, tint: Color.accentColor) {
                        openTagSearch(tag)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
            }
        }
        .padding(.horizontal, 26)
    }
}
