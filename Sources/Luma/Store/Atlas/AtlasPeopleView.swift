import Foundation

/// 人物页内部再分视角：档案负责逐个看，其余四个各看一个角度。
///
/// 放在 `Store/Atlas` 而不是 Features：`AtlasStore.peopleView` 的状态类型不能来自视图层，
/// 否则 `Store` 会反向依赖 `Features`，整个 Store 层就没法单独抽成模块。
/// 这里只有值类型与展示文案，不引用 SwiftUI。
enum AtlasPeopleView: String, CaseIterable, Identifiable {
    case archive
    case bust
    case height
    case tags
    case works

    var id: String { rawValue }

    var title: String {
        switch self {
        case .archive: return "档案"
        case .bust: return "胸型谱"
        case .height: return "身高谱"
        case .tags: return "标签星座"
        case .works: return "作品量"
        }
    }

    var symbol: String {
        switch self {
        case .archive: return "person.text.rectangle"
        case .bust: return "leaf"
        case .height: return "figure.stand"
        case .tags: return "tag"
        case .works: return "star.circle"
        }
    }

    var subtitle: String {
        switch self {
        case .archive: return "杂志式档案，一键关联在线资源"
        case .bust: return "把罩杯按胸型拟人成一枚果子"
        case .height: return "从 145 到 185，站成一排"
        case .tags: return "按身材、长相、气质分成四片星区"
        case .works: return "作品数分五档，看常青与新人"
        }
    }
}