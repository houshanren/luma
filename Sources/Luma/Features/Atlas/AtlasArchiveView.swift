import SwiftUI

/// 人物模块：列表 → 详情两级。
///
/// 列表承载 92,287 人的筛选与分面；点进某个人后整页交给四栏详情，
/// 不再让花名册和档案并排挤占宽度。侧边栏的自动收起由详情视图负责。
struct AtlasArchiveView: View {
    @Environment(AtlasStore.self) private var atlas

    @State private var rosterSearchTask: Task<Void, Never>?

    var body: some View {
        Group {
            if atlas.isPersonDetailOpen,
               let detail = atlas.detail,
               detail.person.id == atlas.selectedPersonID {
                AtlasPersonDetailColumns(detail: detail)
            } else {
                rosterPage
            }
        }
        .onAppear {
            if atlas.roster.isEmpty { atlas.reloadRoster() }
            if atlas.cupFacets.isEmpty { atlas.reloadFacets() }
        }
        .onChange(of: atlas.searchText) { _, _ in scheduleRosterReload() }
    }

    private func scheduleRosterReload() {
        rosterSearchTask?.cancel()
        rosterSearchTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            atlas.reloadRoster()
        }
    }

    // MARK: 列表页

    private var rosterPage: some View {
        Group {
            switch atlas.peopleView {
            case .archive:
                VStack(spacing: 0) {
                    if atlas.hasFigureFilters || atlas.regionFilter != nil {
                        AtlasActiveFilterBar()
                    }
                    Divider().opacity(0.12)
                    rosterGrid
                }
            case .tags:
                AtlasTagMapView()
            case .bust:
                analysisShell("胸型谱") { AtlasBustChartView() }
            case .height:
                analysisShell("身高谱") { AtlasHeightChartView() }
            case .works:
                analysisShell("作品量") { AtlasWorkTierView() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 分析视角保留为人物页的二级入口，不再和工具栏分页并列成第二排胶囊。
    private func analysisShell<Content: View>(_ title: String,
                                              @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    atlas.peopleView = .archive
                } label: {
                    Label("人物档案", systemImage: "chevron.left")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)

                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .serif))

                Spacer(minLength: 0)
                if atlas.isLoadingRoster {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 9)
            Divider().opacity(0.08)
            content()
        }
    }

    private var rosterGrid: some View {
        @Bindable var atlas = atlas
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                    TextField("搜索人物", text: $atlas.searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                }
                .padding(.horizontal, 10)
                .frame(width: 240, height: 28)
                .background(Color.primary.opacity(0.05), in: Capsule(style: .continuous))

                personSortMenu
                peopleViewMenu

                Spacer(minLength: 8)

                Text(atlas.roster.count < atlas.rosterTotal
                     ? "显示前 \(atlas.roster.count) · 共 \(atlas.rosterTotal) 位"
                     : "共 \(atlas.rosterTotal) 位")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 24)

            if atlas.roster.isEmpty && atlas.isLoadingRoster {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在筛人…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if atlas.roster.isEmpty {
                AtlasEmptyState(title: "这一组没有匹配的人",
                                message: "拆掉一个条件，或者换一个视角再试。",
                                symbol: "person.text.rectangle")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 238), spacing: 12)],
                              spacing: 12) {
                        ForEach(atlas.roster) { person in
                            AtlasAnalysisPersonCard(person: person)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.never)
            }
        }
        .padding(.top, 8)
    }

    private var peopleViewMenu: some View {
        Menu {
            ForEach(AtlasPeopleView.allCases) { view in
                Button {
                    atlas.peopleView = view
                } label: {
                    if atlas.peopleView == view {
                        Label(view.title, systemImage: "checkmark")
                    } else {
                        Label(view.title, systemImage: view.symbol)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: atlas.peopleView.symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(atlas.peopleView == .archive ? "视角" : atlas.peopleView.title)
                    .font(.system(size: 10.5, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.05), in: Capsule(style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("切换人物页的二级视角")
    }

    private var personSortMenu: some View {
        Menu {
            ForEach(AtlasPersonSort.allCases) { sort in
                Button {
                    atlas.personSort = sort
                } label: {
                    if atlas.personSort == sort {
                        Label(sort.title, systemImage: "checkmark")
                    } else {
                        Label(sort.title, systemImage: sort.symbol)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 9, weight: .semibold))
                Text(atlas.personSort.title)
                    .font(.system(size: 10.5, weight: .medium))
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.tertiary)
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.05), in: Capsule(style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("花名册与分析结果的排序")
    }
}