#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit
import LumaRemoteClient

/// 精选集：Mac 侧栏「精选集」在 iPad 上的对应页。
/// 每一项都是主机已有的分类键，点开就是同一套分页网格，不再各自造页面。
struct HostCollectionsView: View {
    let model: MobileHostModel
    let onOpen: (HostAssetSummary) -> Void
    /// 手机端整组翻页；不传就按单张打开。
    var onOpenList: (([HostAssetSummary], Int) -> Void)?

    @Environment(\.phoneTheme) private var theme
    @State private var catalog = HostLibraryCatalog.shared

    private struct Collection: Identifiable {
        let id: String
        let title: String
        let icon: String
        let tint: Color
    }

    private let collections: [Collection] = [
        Collection(id: "favorites", title: "个人收藏", icon: "heart.fill", tint: .pink),
        Collection(id: "revisit", title: "值得重看", icon: "clock.arrow.circlepath", tint: .orange),
        Collection(id: "recentlySaved", title: "最近保存", icon: "square.and.arrow.down", tint: .teal),
        Collection(id: "videos", title: "视频", icon: "film", tint: .indigo),
        Collection(id: "screenshots", title: "截屏", icon: "camera.viewfinder", tint: .blue),
        Collection(id: "portraits", title: "人像", icon: "person.crop.rectangle", tint: .purple),
        Collection(id: "panoramas", title: "全景", icon: "pano", tint: .green),
        Collection(id: "edited", title: "最近编辑", icon: "wand.and.stars", tint: .cyan),
        Collection(id: "hidden", title: "已隐藏", icon: "eye.slash", tint: .gray)
    ]

    private let columns = [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("精选集")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.text)
                    Text("按主题打包的图库切片 · 与 Mac 同一份口径")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text4)
                    Spacer()
                }
                if model.stage != .ready {
                    VStack(spacing: 8) {
                        Image(systemName: "square.stack.3d.up")
                            .font(.system(size: 30))
                            .foregroundStyle(theme.text4)
                        Text(model.stage == .unpaired ? "还没有连接主机" : model.statusText)
                            .font(.system(size: 13, weight: .semibold))
                        Text("连接 Mac 后，精选集会带着计数一起出现。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.text3)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(collections) { item in
                            NavigationLink {
                                HostScopedLibraryView(model: model,
                                                      scopeKey: item.id,
                                                      title: item.title,
                                                      search: "",
                                                      onOpen: onOpen,
                                                      onOpenList: onOpenList)
                            } label: {
                                card(item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 50)
        }
        .background(theme.bg)
        .task { await catalog.load(client: model.client) }
    }

    private func card(_ item: Collection) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(item.tint)
                .frame(width: 32, height: 32)
                .background(item.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(theme.text)
                Text(count(item.id))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.text4)
            }
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 12)
        .frame(height: 56)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11).stroke(MobileTokens.Color.line, lineWidth: 0.5)
        }
    }

    private func count(_ scope: String) -> String {
        guard let value = catalog.count(scope) else { return "— 项" }
        return "\(value) 项"
    }
}

/// 场景目录：把 Mac 侧栏那 22 类中文场景原样搬过来，计数与主机识别结果同源。
/// 侧栏不直接铺 22 行，避免和其它分组抢垂直空间；点进来再选。
struct HostSceneCatalogView: View {
    let model: MobileHostModel
    let onOpen: (HostAssetSummary) -> Void
    var onOpenList: (([HostAssetSummary], Int) -> Void)?

    @Environment(\.phoneTheme) private var theme
    @State private var catalog = HostLibraryCatalog.shared

    private var categories: [HostCategoryRow] { catalog.sceneRows() }

    private let columns = [GridItem(.adaptive(minimum: 200, maximum: 300), spacing: 10)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Text("场景")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.text)
                    Text("\(categories.count) 类 · 由主机识别")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text4)
                    Spacer()
                }
                if categories.isEmpty {
                    VStack(spacing: 9) {
                        Image(systemName: "leaf")
                            .font(.system(size: 30))
                            .foregroundStyle(theme.text4)
                        Text(model.stage == .ready ? "主机还没识别过照片内容" : "还没有连接主机")
                            .font(.system(size: 13, weight: .semibold))
                        Text("在 Mac 上跑一次「识别照片内容」，22 类场景就会同步过来。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.text3)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                        ForEach(categories) { category in
                            NavigationLink {
                                HostScopedLibraryView(model: model,
                                                      scopeKey: category.scope ?? "all",
                                                      title: category.title,
                                                      search: "",
                                                      onOpen: onOpen,
                                                      onOpenList: onOpenList)
                            } label: {
                                row(category)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 50)
        }
        .background(theme.bg)
        .task { await catalog.load(client: model.client) }
    }

    private func row(_ category: HostCategoryRow) -> some View {
        HStack(spacing: 10) {
            Image(systemName: category.icon)
                .font(.system(size: 14))
                .foregroundStyle(theme.accent)
                .frame(width: 28, height: 28)
                .background(theme.accentSoft, in: RoundedRectangle(cornerRadius: 7))
            Text(category.title)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.text)
            Spacer(minLength: 4)
            Text("\(category.count ?? 0)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.text4)
        }
        .padding(.horizontal, 11)
        .frame(height: 48)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10).stroke(MobileTokens.Color.line, lineWidth: 0.5)
        }
    }
}
#endif