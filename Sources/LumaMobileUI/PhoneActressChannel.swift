#if os(iOS)
import SwiftUI
import LumaDomain
import LumaMobileKit

/// 女优频道：把各站分类树里的「人物 / 模特 / 创作者」抽成一张人名地图。
///
/// 排版不按普通列表走：先给一条「跨站人气」导轨，再按首字母分组的头像墙；
/// 头像用名字生成稳定的品牌渐变，不猜照片，避免张冠李戴。
struct PhoneActressChannelView: View {
    let sources: [CatalogSource]
    @Binding var path: [MobileSourceRoute]

    @Environment(\.phoneTheme) private var theme

    @State private var entries: [ResourcePersonEntry] = []
    @State private var loading = true
    @State private var query = ""
    @State private var crossOnly = false
    @State private var sourceFilter: UUID?
    @State private var selectedInitial: String?

    private var crossCount: Int { entries.filter { $0.siteCount >= 2 }.count }

    private var filtered: [ResourcePersonEntry] {
        var list = entries
        if crossOnly { list = list.filter { $0.siteCount >= 2 } }
        if let sourceFilter { list = list.filter { $0.sourceIDs.contains(sourceFilter) } }
        let key = query.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return list }
        return list.filter {
            $0.name.localizedCaseInsensitiveContains(key)
                || ResourceTaxonomy.initial($0.name).localizedCaseInsensitiveContains(key)
        }
    }

    /// 按站点收人：只列真的贡献了名字的源，数量是该源收录的人数。
    private var sourceChips: [(id: UUID, name: String, count: Int)] {
        var counts: [UUID: Int] = [:]
        for entry in entries {
            for id in entry.sourceIDs { counts[id, default: 0] += 1 }
        }
        return sources.compactMap { site in
            guard let count = counts[site.id], count > 0 else { return nil }
            return (site.id, site.name, count)
        }
        .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }

    private var grouped: [(String, [ResourcePersonEntry])] {
        Dictionary(grouping: filtered, by: \.initial)
            .map { ($0.key, $0.value.sorted { $0.name < $1.name }) }
            .sorted { $0.0 < $1.0 }
    }

    private var initials: [String] { grouped.map(\.0) }

    /// 跨站人气：收录站点多的排前面，同站数按名字排。
    private var featured: [ResourcePersonEntry] {
        Array(entries.sorted {
            $0.siteCount == $1.siteCount ? $0.name < $1.name : $0.siteCount > $1.siteCount
        }.prefix(10))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                    header
                    if loading && entries.isEmpty {
                        PhoneLoadingHint(title: "正在收名字…", subtitle: "\(sources.count) 个资源的分类树")
                            .padding(.horizontal, PhoneSpacing.page)
                        actressSkeleton
                    } else if entries.isEmpty {
                        PhoneEmptyState(icon: "person.crop.circle.badge.questionmark",
                                        title: "还没有可索引的名字",
                                        message: "当前站点的分类树里没有人物 / 模特栏目。",
                                        actionTitle: "重新整理") {
                            Task { await load() }
                        }
                        .padding(.top, 16)
                    } else {
                        if !featured.isEmpty {
                            featuredRail
                        }
                        searchRow
                        if sourceChips.count > 1 {
                            sourceRail
                        }
                        initialBar(proxy: proxy)
                        if grouped.isEmpty {
                            PhoneEmptyState(icon: "magnifyingglass",
                                            title: "没有匹配的名字",
                                            message: "换个关键词、站点，或关掉「只看跨站」。")
                                .padding(.top, 12)
                        } else {
                            ForEach(grouped, id: \.0) { pair in
                                Section {
                                    actressGrid(pair.1)
                                } header: {
                                    letterHeader(pair.0)
                                        .id(initialAnchor(pair.0))
                                }
                            }
                        }
                    }
                }
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
        }
        .task { await load() }
    }

    // MARK: - 顶部

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("女优")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(theme.text)
                Text(loading ? "正在索引…" : "\(entries.count) 位 · \(crossCount) 位跨站收录")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
                Button {
                    guard let pick = filtered.randomElement() else { return }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    path.append(.person(pick.name))
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "dice").font(.system(size: 10, weight: .semibold))
                        Text("随机一位").font(.system(size: 10.5))
                    }
                    .foregroundStyle(MobileTokens.Color.goldDeep)
                }
                .buttonStyle(.plain)
                .disabled(filtered.isEmpty)
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    private var actressSkeleton: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)],
                  spacing: 12) {
            ForEach(0..<9, id: \.self) { _ in
                VStack(spacing: 6) {
                    Circle().fill(theme.surface2).frame(width: 58, height: 58)
                    RoundedRectangle(cornerRadius: 4).fill(theme.surface2).frame(width: 52, height: 10)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    // MARK: - 跨站人气

    private var featuredRail: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("跨站人气")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(theme.text)
                Text("按收录站点数")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
                Text("\(featured.count) 位")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
            }
            .padding(.horizontal, PhoneSpacing.page)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(Array(featured.enumerated()), id: \.element.id) { index, entry in
                        Button { path.append(.person(entry.name)) } label: {
                            VStack(spacing: 7) {
                                actressAvatar(entry, size: 64)
                                    .overlay(alignment: .topLeading) {
                                        if index < 3 {
                                            Text("\(index + 1)")
                                                .font(.system(size: 9, weight: .black))
                                                .foregroundStyle(.white)
                                                .frame(width: 18, height: 18)
                                                .background(Circle().fill(rankColor(index)))
                                                .offset(x: -2, y: -2)
                                        }
                                    }
                                Text(entry.name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(theme.text)
                                    .lineLimit(1)
                                    .frame(width: 76)
                                Text("\(entry.siteCount) 站收录")
                                    .font(.system(size: 9))
                                    .foregroundStyle(theme.text4)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
            }
        }
    }

    private func rankColor(_ index: Int) -> Color {
        switch index {
        case 0: return MobileTokens.Color.goldDeep
        case 1: return Color(red: 0.62, green: 0.64, blue: 0.68)
        default: return Color(red: 0.72, green: 0.47, blue: 0.28)
        }
    }

    // MARK: - 搜索 / 首字母

    private var searchRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text4)
                TextField("搜名字 / 拼音首字母", text: $query)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.text4)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(Capsule().fill(theme.surface2))

            Button {
                withAnimation(.easeOut(duration: 0.18)) { crossOnly.toggle() }
            } label: {
                Text("只看跨站")
                    .font(.system(size: 11, weight: crossOnly ? .semibold : .regular))
                    .foregroundStyle(crossOnly ? theme.bg : theme.text2)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(Capsule().fill(crossOnly ? theme.text : theme.surface2))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    private var sourceRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ResourceFilterChip(text: "全部站", selected: sourceFilter == nil) {
                    sourceFilter = nil
                }
                ForEach(sourceChips, id: \.id) { chip in
                    ResourceFilterChip(text: "\(chip.name) \(chip.count)",
                                       selected: sourceFilter == chip.id) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        sourceFilter = sourceFilter == chip.id ? nil : chip.id
                    }
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    private func initialBar(proxy: ScrollViewProxy) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(initials, id: \.self) { letter in
                    Button {
                        selectedInitial = letter
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeOut(duration: 0.22)) {
                            proxy.scrollTo(initialAnchor(letter), anchor: .top)
                        }
                    } label: {
                        Text(letter)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(selectedInitial == letter ? theme.bg : theme.text2)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(selectedInitial == letter ? theme.text : theme.surface2))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PhoneSpacing.page)
        }
    }

    private func initialAnchor(_ letter: String) -> String { "actress-initial-\(letter)" }

    private func letterHeader(_ letter: String) -> some View {
        HStack(spacing: 6) {
            Text(letter)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(theme.text2)
            Rectangle().fill(theme.line).frame(height: 0.5)
        }
        .padding(.horizontal, PhoneSpacing.page)
        .padding(.vertical, 4)
        .background(theme.bg)
    }

    // MARK: - 头像墙

    private func actressGrid(_ list: [ResourcePersonEntry]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)],
                  spacing: 14) {
            ForEach(list) { entry in
                Button { path.append(.person(entry.name)) } label: {
                    VStack(spacing: 6) {
                        actressAvatar(entry, size: 58)
                        Text(entry.name)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.text)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .frame(height: 30, alignment: .top)
                        HStack(spacing: 3) {
                            if entry.siteCount >= 2 {
                                Image(systemName: "square.stack.3d.up.fill")
                                    .font(.system(size: 7))
                                    .foregroundStyle(MobileTokens.Color.goldDeep)
                            }
                            Text("\(entry.siteCount) 站")
                                .font(.system(size: 9))
                                .foregroundStyle(theme.text4)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, PhoneSpacing.page)
    }

    /// 用名字生成稳定渐变：同一个人每次进来颜色一致，也不去猜真实照片。
    private func actressAvatar(_ entry: ResourcePersonEntry, size: CGFloat) -> some View {
        let colors = palette(for: entry.name)
        return ZStack {
            Circle().fill(LinearGradient(colors: colors,
                                         startPoint: .topLeading,
                                         endPoint: .bottomTrailing))
            Text(String(entry.name.prefix(1)))
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundStyle(.white.opacity(0.95))
        }
        .frame(width: size, height: size)
        .overlay {
            Circle().stroke(entry.siteCount >= 2
                            ? MobileTokens.Color.goldDeep.opacity(0.55)
                            : theme.line,
                            lineWidth: entry.siteCount >= 2 ? 1.2 : 0.5)
        }
        .shadow(color: colors[0].opacity(0.22), radius: 5, y: 2)
    }

    private func palette(for name: String) -> [Color] {
        let palettes: [[Color]] = [
            [MobileTokens.Color.gold, MobileTokens.Color.goldDeep],
            [Color(red: 0.86, green: 0.36, blue: 0.34), Color(red: 0.62, green: 0.16, blue: 0.28)],
            [Color(red: 0.42, green: 0.48, blue: 0.86), Color(red: 0.24, green: 0.22, blue: 0.56)],
            [Color(red: 0.30, green: 0.66, blue: 0.58), Color(red: 0.12, green: 0.40, blue: 0.42)],
            [Color(red: 0.78, green: 0.46, blue: 0.30), Color(red: 0.48, green: 0.22, blue: 0.22)],
            [Color(red: 0.58, green: 0.42, blue: 0.76), Color(red: 0.32, green: 0.20, blue: 0.50)]
        ]
        let sum = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palettes[sum % palettes.count]
    }

    // MARK: - 数据

    private func load() async {
        guard entries.isEmpty else { return }
        loading = true
        defer { loading = false }
        let tree = await ResourceTaxonomyLoader.categories(for: sources, limit: 8)
        entries = ResourceTaxonomyLoader.personEntries(from: tree)
    }
}
#endif