import Foundation

/// @ 指认的实体：照片 / 视频之外，还能点名人物、地点、影院条目与频道。
/// 只带稳定 ref 与展示文案；具体检索、解释与播放仍在 `get / understand / play` 里做。
package struct AIMentionEntity: Identifiable, Hashable, Sendable {
    package enum Kind: String, CaseIterable, Sendable {
        case person
        case place
        case cinema
        case channel

        package var title: String {
            switch self {
            case .person: return "人物"
            case .place: return "地点"
            case .cinema: return "影院"
            case .channel: return "频道"
            }
        }

        package var symbol: String {
            switch self {
            case .person: return "person.crop.circle"
            case .place: return "mappin.and.ellipse"
            case .cinema: return "film"
            case .channel: return "tv"
            }
        }
    }

    package let kind: Kind
    /// ref 里的实体键；同一 kind 内唯一。
    package let rawID: String
    package let title: String
    package let subtitle: String
    package let ref: String

    package var id: String { "\(kind.rawValue):\(rawID)" }

    package init?(kind: Kind,
                  rawID: String,
                  title: String,
                  subtitle: String = "",
                  ref: String) {
        let trimmedID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRef = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty, !trimmedTitle.isEmpty, !trimmedRef.isEmpty else { return nil }
        self.kind = kind
        self.rawID = trimmedID
        self.title = trimmedTitle
        self.subtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.ref = trimmedRef
    }

    /// 输入框上方的胶囊文案：类型在前，避免「人物 · 张三」和照片混在一起。
    package var chipTitle: String { "\(kind.title) · \(title)" }

    /// 进入提示词的一行：带 ref，模型可以直接 `get` / `understand` / `play`。
    package var promptLine: String {
        subtitle.isEmpty
            ? "- \(kind.title)「\(title)」ref: \(ref)"
            : "- \(kind.title)「\(title)」（\(subtitle)）ref: \(ref)"
    }
}
