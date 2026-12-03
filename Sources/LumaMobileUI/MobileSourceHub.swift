#if os(iOS)
import SwiftUI
import LumaMobileKit

/// 源的统一入口：影院 / 资源 / 直播 / 网盘都在「我的 › 源与接入」里配置。
/// 技能码是同一件事的快捷方式（一次性码换配置），所以放在同一个分组里。
enum MobileSourceHubKind: String, Identifiable, CaseIterable {
    case cinema
    case resource
    case tv
    case cloud

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cinema: return "网络影院源"
        case .resource: return "资源站"
        case .tv: return "直播源"
        case .cloud: return "网盘"
        }
    }

    var detail: String {
        switch self {
        case .cinema: return "苹果 CMS / FoFo / 爱看片片 / Kubb"
        case .resource: return "图集站与视频站，按站点分类浏览"
        case .tv: return "M3U / M3U8，内嵌列表导入即看"
        case .cloud: return "WebDAV · 群晖 / 威联通 / 坚果云 / Alist"
        }
    }

    var symbol: String {
        switch self {
        case .cinema: return "film.stack"
        case .resource: return "play.rectangle.on.rectangle"
        case .tv: return "tv"
        case .cloud: return "externaldrive"
        }
    }
}

/// 从「我的」打开的源管理页：顶部一行标题 + 完成，下面就是对应类型的源清单。
/// `embedded` 为 true 时作为导航栈里的一页使用：不画自己的标题栏，交给系统返回按钮。
struct MobileSourceHubSheet: View {
    let kind: MobileSourceHubKind
    var embedded = false

    @Environment(\.phoneTheme) private var theme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            if !embedded {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(theme.text)
                        Text(kind.detail)
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.text4)
                    }
                    Spacer()
                    Button("完成") { dismiss() }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(theme.accent)
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 14)
                .padding(.bottom, 8)
            }

            content
        }
        .background(theme.bg)
        .environment(\.phoneTheme, theme)
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .cinema:
            MobileSourceLibraryView(scope: .networkCinema, embedded: embedded)
        case .resource:
            MobileSourceLibraryView(scope: .catalogResource, embedded: embedded)
        case .tv:
            MobileSourceLibraryView(scope: .television, embedded: embedded)
        case .cloud:
            MobileCloudLibraryView(embedded: embedded)
        }
    }
}
#endif