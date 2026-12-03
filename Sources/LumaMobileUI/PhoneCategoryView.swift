#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit
import LumaRemoteClient

/// iPhone 的「全部分类」：Mac 侧栏那一整套分类在手机上没法塞进侧栏，
/// 收成一张分组清单。分组、顺序、标题、图标与计数都由主机下发，
/// 点进哪一类就用同一套主机分页网格。
struct PhoneCategoryView: View {
    let model: MobileHostModel

    @Environment(\.phoneTheme) private var theme
    @State private var catalog = HostLibraryCatalog.shared
    @State private var viewer: CategoryViewerTarget?
    @State private var toast = PhoneToast()
    @State private var favorites: Set<String> = []

    private var groups: [HostCategoryGroupRows] { catalog.sidebarGroups() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if model.stage != .ready {
                    VStack(spacing: 8) {
                        Image(systemName: "square.grid.2x2")
                            .font(.system(size: 28))
                            .foregroundStyle(theme.text4)
                        Text(model.stage == .unpaired ? "还没有连接主机" : model.statusText)
                            .font(.system(size: 13, weight: .semibold))
                        Text("连上 Mac 后，分类与计数会一起出现。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.text3)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 70)
                }
                ForEach(groups) { group in
                    Text(group.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.text3)
                        .padding(.horizontal, PhoneSpacing.page)
                        .padding(.top, 18)
                        .padding(.bottom, 6)
                    VStack(spacing: 0) {
                        ForEach(group.rows) { row in
                            categoryRow(row)
                            if row.id != group.rows.last?.id {
                                Rectangle().fill(theme.line).frame(height: 0.5)
                                    .padding(.leading, 52)
                            }
                        }
                    }
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, PhoneSpacing.page)
                }
            }
            .padding(.bottom, 30)
        }
        .background(theme.bg)
        .navigationTitle("全部分类")
        .navigationBarTitleDisplayMode(.inline)
        .task { await catalog.load(client: model.client) }
        .fullScreenCover(item: $viewer) { target in
            PhoneViewer(assets: target.assets,
                        startIndex: target.index,
                        favorites: $favorites,
                        model: model,
                        toast: toast)
        }
    }

    @ViewBuilder
    private func categoryRow(_ row: HostCategoryRow) -> some View {
        switch row.section {
        case .scenes:
            NavigationLink {
                HostSceneCatalogView(model: model, onOpen: { _ in }, onOpenList: openList)
            } label: {
                label(row)
            }
            .buttonStyle(.plain)
        case .collections:
            NavigationLink {
                HostCollectionsView(model: model, onOpen: { _ in }, onOpenList: openList)
            } label: {
                label(row)
            }
            .buttonStyle(.plain)
        case .people, .places, .keywords:
            NavigationLink {
                PhoneVisionView(kind: visionKind(row.section), embedded: true)
            } label: {
                label(row)
            }
            .buttonStyle(.plain)
        case .albums:
            NavigationLink {
                PadAlbumsView(model: model, onOpen: { _ in }, onOpenList: openList)
            } label: {
                label(row)
            }
            .buttonStyle(.plain)
        case .recent:
            NavigationLink {
                PhoneRecentlyDeletedView()
            } label: {
                label(row)
            }
            .buttonStyle(.plain)
        case .health:
            NavigationLink {
                PhoneHealthView()
            } label: {
                label(row)
            }
            .buttonStyle(.plain)
        case .librarySettings:
            NavigationLink {
                PhoneLibrarySettingsView(hostTotal: model.total)
            } label: {
                label(row)
            }
            .buttonStyle(.plain)
        default:
            if let scope = row.scope {
                NavigationLink {
                    HostScopedLibraryView(model: model,
                                          scopeKey: scope,
                                          title: row.title,
                                          search: "",
                                          onOpen: { _ in },
                                          onOpenList: openList)
                } label: {
                    label(row)
                }
                .buttonStyle(.plain)
            } else {
                label(row)
            }
        }
    }

    private func visionKind(_ section: PadSection) -> MobileVisionKind {
        switch section {
        case .people: return .people
        case .places: return .place
        default: return .keyword
        }
    }

    private func label(_ row: HostCategoryRow) -> some View {
        HStack(spacing: 11) {
            Image(systemName: row.icon)
                .font(.system(size: 13.5))
                .foregroundStyle(theme.accent)
                .frame(width: 24, height: 24)
            Text(row.title)
                .font(.system(size: 14))
                .foregroundStyle(theme.text)
            Spacer(minLength: 6)
            if let count = row.count {
                Text("\(count)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(theme.text4)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(theme.text4)
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .contentShape(Rectangle())
    }

    private func openList(_ assets: [HostAssetSummary], _ index: Int) {
        viewer = CategoryViewerTarget(assets: assets, index: index)
    }
}

private struct CategoryViewerTarget: Identifiable {
    let id = UUID()
    let assets: [HostAssetSummary]
    let index: Int
}
#endif