import SwiftUI

/// 国内分区：与海外完全独立。
/// 左侧人物档案，中间标签星座，右侧标题索引；三块都只读资料库，不混入海外筛选。
struct AtlasDomesticView: View {
    @Environment(AtlasStore.self) private var atlas
    @State private var domestic = AtlasDomesticStore.shared

    private var obs: AtlasObservatory { atlas.observatory }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.12)
            HStack(spacing: 0) {
                peopleColumn
                    .frame(width: 300)
                columnDivider
                tagsColumn
                    .frame(maxWidth: .infinity)
                columnDivider
                titlesColumn
                    .frame(width: 330)
            }
        }
        .task { domestic.reload(query: atlas.searchText) }
        .onChange(of: atlas.searchText) { _, newValue in
            domestic.reload(query: newValue)
        }
    }

    // MARK: 顶栏

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("国内")
                    .font(.system(size: 24, weight: .black, design: .serif))
                Text("MAINLAND")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .tracking(2.4)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                Text("独立分区 · 不参与海外筛选")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }

            HStack(spacing: 6) {
                countChip("人物", AtlasLook.compact(obs.chinaPeople))
                countChip("有作品", AtlasLook.compact(obs.chinaWithWorks))
                countChip("图集", AtlasLook.compact(obs.chinaPhoto))
                countChip("影像", "\(obs.chinaVideo)")
                countChip("标签", "\(domestic.tags.count)")
                Spacer(minLength: 0)
                if let tag = domestic.selectedTag {
                    activeChip("标签 · \(tag)") { domestic.clearFilters() }
                }
                if let title = domestic.selectedTitle {
                    activeChip("标题 · \(title)") { domestic.clearFilters() }
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 12)
        .padding(.bottom, 9)
    }

    private func countChip(_ title: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(title)
                .font(.system(size: 8.5))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.05), in: Capsule())
    }

    private func activeChip(_ text: String, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 7, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.accentColor.opacity(0.12), in: Capsule())
        .foregroundStyle(Color.accentColor)
    }

    private var columnDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1)
            .padding(.vertical, 10)
    }

    // MARK: 人物

    private var peopleColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("人物档案")
                    .font(.system(size: 15, weight: .bold, design: .serif))
                Text("\(domestic.people.count) / \(AtlasLook.compact(obs.chinaPeople))")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                if domestic.isLoading {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.08)

            ScrollView {
                LazyVStack(spacing: 1) {
                    if domestic.people.isEmpty && !domestic.isLoading {
                        Text("没有匹配的国内人物。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 30)
                    } else {
                        ForEach(domestic.people) { person in
                            personRow(person)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.never)
        }
    }

    private func personRow(_ person: AtlasPerson) -> some View {
        Button {
            atlas.openPerson(person.id)
        } label: {
            HStack(spacing: 8) {
                AtlasAvatar(person: person, size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(person.name)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Text("\(person.workCount) 部")
                            .font(.system(size: 8.5, design: .monospaced))
                        if !person.tags.isEmpty {
                            Text("\(person.tags.count) 标签")
                                .font(.system(size: 8.5))
                        }
                        if !person.hasAvatar {
                            Text("无头像")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(.quaternary)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("打开 \(person.name) 的四栏档案")
    }

    // MARK: 标签星座

    private var tagsColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("标签星座")
                    .font(.system(size: 15, weight: .bold, design: .serif))
                Text("\(domestic.tags.count) 种 · 节点=人数 · 深浅=覆盖率")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.08)

            ScrollView {
                VStack(spacing: 12) {
                    if domestic.tags.isEmpty {
                        Text(domestic.isLoading ? "正在读标签…" : "这份资料库没有国内标签。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 30)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)],
                                  spacing: 10) {
                            ForEach(domestic.tags) { facet in
                                tagNode(facet)
                            }
                        }

                        HStack(spacing: 6) {
                            Image(systemName: "info.circle")
                                .font(.system(size: 8.5))
                            Text("只读预览：标签星座与自由画布将共用同一套画布引擎；当前先按人数与覆盖率排布。")
                                .font(.system(size: 8.5))
                        }
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                    }
                }
                .padding(14)
            }
            .scrollIndicators(.never)
        }
    }

    private func tagNode(_ facet: AtlasTagFacet) -> some View {
        let selected = domestic.selectedTag == facet.tag
        let coverage = obs.chinaPeople > 0 ? Double(facet.count) / Double(obs.chinaPeople) : 0
        let diameter = CGFloat(34 + min(44, sqrt(Double(facet.count)) * 2.2))
        let color = Color.accentColor

        return Button {
            domestic.selectTag(facet.tag)
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    Circle()
                        .fill(color.opacity(0.16 + 0.62 * coverage))
                    Circle()
                        .strokeBorder(selected ? color : color.opacity(0.18),
                                      lineWidth: selected ? 1.6 : 0.6)
                    Text("\(facet.count)")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(coverage > 0.35 ? .white : .secondary)
                }
                .frame(width: diameter, height: diameter)

                Text(facet.tag)
                    .font(.system(size: 9, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                    .foregroundStyle(selected ? color : .primary.opacity(0.82))

                Text("\(Int((coverage * 100).rounded()))%")
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(selected ? color.opacity(0.10) : Color.primary.opacity(0.025),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? color.opacity(0.7) : Color.white.opacity(0.05),
                                  lineWidth: selected ? 1.2 : 0.6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(facet.tag) · \(facet.count) 人 · 覆盖率 \(Int((coverage * 100).rounded()))%")
    }

    // MARK: 标题索引

    private var titlesColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("标题索引")
                    .font(.system(size: 15, weight: .bold, design: .serif))
                Text("\(AtlasLook.compact(domestic.titleTotal)) 个去重标题")
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
                if domestic.isLoadingTitles {
                    ProgressView().controlSize(.mini)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.08)

            ScrollView {
                LazyVStack(spacing: 4) {
                    if domestic.titles.isEmpty && !domestic.isLoading {
                        Text("没有匹配的标题。")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 30)
                    } else {
                        ForEach(domestic.titles) { item in
                            titleRow(item)
                        }
                        if domestic.titles.count < domestic.titleTotal {
                            Button {
                                domestic.loadMoreTitles()
                            } label: {
                                Text("加载更多 · 还有 \(AtlasLook.compact(domestic.titleTotal - domestic.titles.count))")
                                    .font(.system(size: 10, weight: .medium))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.never)
        }
    }

    private func titleRow(_ item: AtlasDomesticTitle) -> some View {
        let selected = domestic.selectedTitle == item.title
        return Button {
            domestic.selectTitle(item.title)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                    .lineLimit(2)
                    .foregroundStyle(.primary.opacity(0.9))
                HStack(spacing: 6) {
                    Text("\(item.entries) 条")
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Text("\(item.people) 人")
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                    if let host = item.sourceURL.flatMap(URL.init(string:))?.host {
                        Text(host)
                            .font(.system(size: 8))
                            .foregroundStyle(.quaternary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.025),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("按标题筛选人物")
    }
}