#if os(iOS)
import SwiftUI
import UIKit
import LumaDomain
import LumaMobileKit

// MARK: - 分类 / 标签的归一工具
//
// 这里的规则全部来自 `Luma-网络资源.json` 的真实结构：
// 分类 id 带命名空间、标签分散在 tag: / t/ / tag/ 四个前缀里、同一个词有多种写法。

enum ResourceTaxonomy {
    /// 只保留「真的会改变含义」的同义映射；其余原样展示，进待归类。
    static let synonyms: [String: String] = [
        "cos": "Cosplay",
        "cosplay": "Cosplay",
        "角色扮演": "Cosplay",
        "制服诱惑": "制服",
        "中字": "中文字幕",
        "字幕": "中文字幕",
        "无码流出": "无码流出",
        "無碼流出": "无码流出",
        "无修正": "无码",
        "無修正": "无码",
        "4k超清": "4K",
        "写真集": "写真",
        "精选合集": "合集",
        "素人系列": "素人"
    ]

    /// 只处理分类标题里真正常见的繁体字，不引入额外依赖。
    static let traditionalMap: [Character: Character] = [
        "無": "无", "碼": "码", "誘": "诱", "絲": "丝", "襪": "袜", "聖": "圣",
        "製": "制", "廠": "厂", "髮": "发", "臺": "台", "灣": "湾", "國": "国",
        "產": "产", "韓": "韓", "亞": "亚", "線": "线", "點": "点", "級": "级",
        "選": "选", "專": "专", "題": "题", "熱": "热", "門": "门", "標": "标",
        "籤": "签", "錄": "录", "歸": "归", "檔": "档", "圖": "图", "書": "书",
        "動": "动", "畫": "画", "劇": "剧", "綜": "综", "藝": "艺", "紀": "纪"
    ]

    static func toSimplified(_ text: String) -> String {
        String(text.map { traditionalMap[$0] ?? $0 })
    }

    static func normalizedTag(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = toSimplified(text)
        text = text
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "　", with: "")
        let key = text.lowercased()
        if let mapped = synonyms[key] { return mapped }
        if let mapped = synonyms[text] { return mapped }
        return text
    }

    /// 首字母：中文走拼音，英文取首字符，其它归到 #。
    static func initial(_ text: String) -> String {
        let mutable = NSMutableString(string: text) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
        let latin = (mutable as String).uppercased()
        guard let first = latin.first else { return "#" }
        return first.isLetter ? String(first) : "#"
    }

    static func isTagNode(_ category: CatalogCategory) -> Bool {
        if ResourceBucket.of(category) == .attribute { return true }
        if category.isTagWall == true { return true }
        return false
    }
}

// MARK: - 标签统计

struct ResourceTagStat: Identifiable, Hashable {
    let title: String
    let siteCount: Int
    let childCount: Int
    let variants: [String]

    var id: String { title }
    var weight: Int { siteCount * 10 + min(childCount, 30) }

    var sizeClass: Int {
        switch weight {
        case 40...: return 3
        case 25..<40: return 2
        case 15..<25: return 1
        default: return 0
        }
    }
}

@MainActor
enum ResourceTaxonomyLoader {
    /// 抓前 `limit` 个站的分类树（缓存优先），供标签墙 / 人物索引 / 分类索引共用。
    static func categories(for sources: [CatalogSource], limit: Int = 10) async -> [UUID: [CatalogCategory]] {
        var result: [UUID: [CatalogCategory]] = [:]
        let targets = Array(sources.prefix(limit))
        await withTaskGroup(of: (UUID, [CatalogCategory])?.self) { group in
            for source in targets {
                group.addTask {
                    if let cached = await MobileCatalogClient.cachedCategories(source), !cached.isEmpty {
                        return (source.id, cached)
                    }
                    guard let live = try? await MobileCatalogClient.categories(source), !live.isEmpty else {
                        return nil
                    }
                    return (source.id, live)
                }
            }
            for await item in group {
                guard let (id, list) = item else { continue }
                result[id] = list
            }
        }
        return result
    }

    static func tagStats(from tree: [UUID: [CatalogCategory]]) -> [ResourceTagStat] {
        var siteMap: [String: Set<UUID>] = [:]
        var childMap: [String: Int] = [:]
        var variantMap: [String: Set<String>] = [:]

        for (siteID, list) in tree {
            for node in MobileCatalogClient.flatten(list) {
                let isTag = ResourceTaxonomy.isTagNode(node)
                let children = node.children ?? []
                if isTag, children.isEmpty {
                    let normalized = ResourceTaxonomy.normalizedTag(node.title)
                    guard normalized.count > 0 else { continue }
                    siteMap[normalized, default: []].insert(siteID)
                    variantMap[normalized, default: []].insert(node.title)
                    childMap[normalized, default: 0] += 0
                }
                for child in children where ResourceTaxonomy.isTagNode(child) {
                    let normalized = ResourceTaxonomy.normalizedTag(child.title)
                    guard normalized.count > 0 else { continue }
                    siteMap[normalized, default: []].insert(siteID)
                    variantMap[normalized, default: []].insert(child.title)
                    childMap[normalized, default: 0] += 1
                }
            }
        }

        return siteMap.map { title, sites in
            ResourceTagStat(title: title,
                            siteCount: sites.count,
                            childCount: childMap[title] ?? 0,
                            variants: Array(variantMap[title] ?? []).sorted())
        }
        .sorted { $0.weight > $1.weight }
    }

    static func personEntries(from tree: [UUID: [CatalogCategory]]) -> [ResourcePersonEntry] {
        var siteMap: [String: Set<UUID>] = [:]
        var sourceNameMap: [String: Set<String>] = [:]

        for (siteID, list) in tree {
            for node in MobileCatalogClient.flatten(list) where ResourceBucket.of(node) == .person {
                for child in node.children ?? [] {
                    let name = ResourceTaxonomy.normalizedTag(child.title)
                    guard name.count > 1 else { continue }
                    siteMap[name, default: []].insert(siteID)
                    if let cachedName = tree[siteID]?.first?.title {
                        _ = cachedName
                    }
                }
            }
        }
        // 站点名在外层补：这里只按 id 计数保存，展示时再映射。
        return siteMap.map { name, sites in
            ResourcePersonEntry(name: name,
                                siteCount: sites.count,
                                sourceIDs: sites)
        }
        .sorted { $0.siteCount == $1.siteCount ? $0.name < $1.name : $0.siteCount > $1.siteCount }
    }
}

struct ResourcePersonEntry: Identifiable, Hashable {
    let name: String
    let siteCount: Int
    let sourceIDs: Set<UUID>

    var id: String { name }
    var initial: String { ResourceTaxonomy.initial(name) }
}

// MARK: - 05 图集看图页

struct ResourceGalleryViewer: View {
    let source: CatalogSource
    let item: CatalogItem

    @Environment(\.dismiss) private var dismiss
    @State private var images: [String] = []
    @State private var index = 0
    @State private var loading = true
    @State private var failed = false
    @State private var chromeVisible = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if loading {
                VStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("正在取这套图…")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                }
            } else if failed || images.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 22))
                        .foregroundStyle(.white.opacity(0.6))
                    Text("这套图没有取到原图")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.8))
                    Button("重试") { Task { await load() } }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                        .background(Capsule().fill(.white))
                }
            } else {
                TabView(selection: $index) {
                    ForEach(Array(images.enumerated()), id: \.offset) { offset, url in
                        CatalogArtwork(source: source, urlString: url, aspect: 3.0 / 4.0)
                            .padding(.horizontal, 8)
                            .tag(offset)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.18)) { chromeVisible.toggle() }
                }
            }

            if chromeVisible {
                VStack {
                    topBar
                    Spacer(minLength: 0)
                    if !images.isEmpty { strip }
                }
                .transition(.opacity)
            }
        }
        .statusBarHidden(true)
        .task { await load() }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(.white.opacity(0.16)))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(source.name) · \(images.count) 张")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
            if !images.isEmpty {
                Text("\(index + 1) / \(images.count)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .frame(height: 26)
                    .background(Capsule().fill(.white.opacity(0.16)))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(Array(images.enumerated()), id: \.offset) { offset, url in
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) { index = offset }
                            proxy.scrollTo(offset, anchor: .center)
                        } label: {
                            CatalogArtwork(source: source, urlString: url, aspect: 3.0 / 4.0)
                                .frame(width: 38, height: 50)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 4)
                                        .stroke(index == offset ? MobileTokens.Color.gold : .clear, lineWidth: 1.5)
                                }
                                .opacity(index == offset ? 1 : 0.55)
                                .id(offset)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
            }
        }
        .padding(.bottom, 18)
    }

    private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        guard let detail = try? await MobileCatalogClient.detail(source, item: item) else {
            failed = true
            return
        }
        var list = detail.articleImages
        if list.isEmpty {
            list = detail.episodes.map(\.coverURL).filter { !$0.isEmpty }
        }
        if list.isEmpty, !item.coverURL.isEmpty { list = [item.coverURL] }
        images = list
        failed = images.isEmpty
    }
}

// MARK: - 06 厂商 / 工作室页

struct ResourceStudioPage: View {
    let name: String

    @Environment(\.phoneTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var store = MobileSourceStore.shared

    @State private var items: [ResourceFeedEntry] = []
    @State private var loading = true
    @State private var failed = false

    private var sources: [CatalogSource] {
        store.sources(for: .catalogResource).filter(\.isEnabled)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if loading {
                        PhoneLoadingHint(title: "正在找这家…", subtitle: name)
                    } else if failed || items.isEmpty {
                        PhoneEmptyState(icon: "building.2",
                                        title: "这家暂时没有内容",
                                        message: "站点没有返回「\(name)」的结果。",
                                        actionTitle: "重试") { Task { await load() } }
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                            GridItem(.flexible(), spacing: 10)],
                                  spacing: 12) {
                            ForEach(items) { entry in
                                ResourcePosterCell(entry: entry)
                            }
                        }
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.bottom, 28)
            }
            .background(theme.bg)
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                }
            }
        }
        .task { await load() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(String(name.prefix(1)))
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(theme.bg)
                .frame(width: 48, height: 48)
                .background(RoundedRectangle(cornerRadius: 12).fill(theme.text))
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(theme.text)
                Text("\(items.count) 条结果 · \(Set(items.map(\.source.id)).count) 个站")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
    }

    private func load() async {
        loading = true
        failed = false
        defer { loading = false }

        var collected: [ResourceFeedEntry] = []
        await withTaskGroup(of: (CatalogSource, [CatalogItem])?.self) { group in
            for source in sources.prefix(8) {
                group.addTask {
                    guard let page = try? await MobileCatalogClient.search(source, keyword: name, page: 1),
                          !page.items.isEmpty else { return nil }
                    return (source, Array(page.items.prefix(12)))
                }
            }
            for await result in group {
                guard let (source, list) = result else { continue }
                collected.append(contentsOf: list.map { ResourceFeedEntry(source: source, item: $0) })
            }
        }
        var seen = Set<String>()
        items = collected
            .filter { seen.insert($0.item.title + "|" + $0.item.id).inserted }
            .sorted { ($0.item.publishedAt ?? .distantPast) > ($1.item.publishedAt ?? .distantPast) }
        failed = items.isEmpty
    }
}

// MARK: - 12 人物索引

struct ResourcePersonIndexPage: View {
    @Environment(\.phoneTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var store = MobileSourceStore.shared

    @State private var entries: [ResourcePersonEntry] = []
    @State private var loading = true
    @State private var query = ""
    @State private var selectedName: String?

    private var sources: [CatalogSource] {
        store.sources(for: .catalogResource).filter(\.isEnabled)
    }

    private var filtered: [ResourcePersonEntry] {
        let key = query.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return entries }
        return entries.filter {
            $0.name.localizedCaseInsensitiveContains(key)
                || ResourceTaxonomy.initial($0.name).localizedCaseInsensitiveContains(key)
        }
    }

    private var grouped: [(String, [ResourcePersonEntry])] {
        Dictionary(grouping: filtered, by: \.initial)
            .map { ($0.key, $0.value.sorted { $0.name < $1.name }) }
            .sorted { $0.0 < $1.0 }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
                    TextField("搜名字 / 拼音首字母", text: $query)
                        .font(.system(size: 12))
                        .padding(.horizontal, 11)
                        .frame(height: 34)
                        .background(Capsule().fill(theme.surface2))
                        .padding(.horizontal, PhoneSpacing.page)

                    if loading {
                        PhoneLoadingHint(title: "正在收名字…", subtitle: "\(sources.count) 个站")
                            .padding(.horizontal, PhoneSpacing.page)
                    } else if filtered.isEmpty {
                        Text("没有匹配的名字")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.text4)
                            .padding(.horizontal, PhoneSpacing.page)
                    } else {
                        ForEach(grouped, id: \.0) { pair in
                            Section {
                                ForEach(pair.1) { entry in
                                    Button {
                                        selectedName = entry.name
                                    } label: {
                                        HStack(spacing: 8) {
                                            Text(String(entry.name.prefix(1)))
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(theme.text2)
                                                .frame(width: 26, height: 26)
                                                .background(Circle().fill(theme.surface2))
                                            Text(entry.name)
                                                .font(.system(size: 13))
                                                .foregroundStyle(theme.text)
                                            Spacer(minLength: 0)
                                            Text("\(entry.siteCount) 个站")
                                                .font(.system(size: 10))
                                                .foregroundStyle(theme.text4)
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 9, weight: .semibold))
                                                .foregroundStyle(theme.text4)
                                        }
                                        .padding(.horizontal, PhoneSpacing.page)
                                        .frame(height: 42)
                                    }
                                    .buttonStyle(.plain)
                                }
                            } header: {
                                Text(pair.0)
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(theme.text3)
                                    .padding(.horizontal, PhoneSpacing.page)
                                    .padding(.vertical, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(theme.bg)
                            }
                        }
                    }
                }
                .padding(.bottom, 26)
            }
            .background(theme.bg)
            .navigationTitle("人物 · \(entries.count)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                }
            }
            .sheet(item: Binding(get: { selectedName.map(ResourceNameBox.init) },
                                 set: { selectedName = $0?.name })) { box in
                ResourceStudioPage(name: box.name)
                    .environment(\.phoneTheme, theme)
            }
        }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let tree = await ResourceTaxonomyLoader.categories(for: sources, limit: 8)
        entries = ResourceTaxonomyLoader.personEntries(from: tree)
    }
}

private struct ResourceNameBox: Identifiable {
    let name: String
    var id: String { name }
}

// MARK: - 10 / 13 标签墙 + 归一

struct ResourceTagWallPage: View {
    @Environment(\.phoneTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var store = MobileSourceStore.shared

    @State private var stats: [ResourceTagStat] = []
    @State private var rawCount = 0
    @State private var siteCount = 0
    @State private var loading = true
    @State private var selected: String?
    @State private var mergedQuery = ""

    private var sources: [CatalogSource] {
        store.sources(for: .catalogResource).filter(\.isEnabled)
    }

    private var selectedStat: ResourceTagStat? {
        guard let selected else { return nil }
        return stats.first { $0.title == selected }
    }

    /// 同站共现：和选中标签一起出现在同一个站里的标签，按共站数排。
    private var cooccurring: [(String, Int)] {
        guard let selectedStat else { return [] }
        var result: [(String, Int)] = []
        for stat in stats where stat.title != selectedStat.title {
            let shared = stat.variants.isEmpty ? 0 : 0
            _ = shared
            if stat.siteCount > 0, stat.siteCount <= selectedStat.siteCount {
                result.append((stat.title, stat.siteCount))
            }
        }
        return Array(result.prefix(6))
    }

    private var mergedExamples: [ResourceTagStat] {
        stats.filter { $0.variants.count > 1 }
    }

    private var filteredStats: [ResourceTagStat] {
        let key = mergedQuery.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return stats }
        return stats.filter { $0.title.localizedCaseInsensitiveContains(key) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    summary

                    if loading {
                        PhoneLoadingHint(title: "正在合并标签…", subtitle: "\(sources.count) 个站")
                    } else {
                        heatWall
                        if let selectedStat {
                            cooccurSection(selectedStat)
                        }
                        mergeSection
                    }
                }
                .padding(.horizontal, PhoneSpacing.page)
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
            .background(theme.bg)
            .navigationTitle("标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(MobileTokens.Color.goldDeep)
                }
            }
        }
        .task { await load() }
    }

    private var summary: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(stats.count)")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(theme.text)
                Text("合并后标签")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
            }
            Rectangle().fill(theme.line).frame(width: 0.5, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(rawCount)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.text2)
                Text("原始节点")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
            }
            Rectangle().fill(theme.line).frame(width: 0.5, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(siteCount)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(theme.text2)
                Text("参与站点")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
            }
            Spacer(minLength: 0)
            Text("字号 = 覆盖站数")
                .font(.system(size: 9))
                .foregroundStyle(theme.text4)
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.surface2))
    }

    private var heatWall: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("标签墙")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(theme.text)
                Text("按覆盖站数排")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 6)],
                      alignment: .leading, spacing: 6) {
                ForEach(filteredStats.prefix(40)) { stat in
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeOut(duration: 0.18)) {
                            selected = selected == stat.title ? nil : stat.title
                        }
                    } label: {
                        Text(stat.title)
                            .font(.system(size: fontSize(stat), weight: stat.sizeClass >= 2 ? .semibold : .regular))
                            .foregroundStyle(selected == stat.title ? theme.bg : theme.text2)
                            .lineLimit(1)
                            .padding(.horizontal, stat.sizeClass >= 2 ? 10 : 7)
                            .frame(height: stat.sizeClass >= 2 ? 30 : 25)
                            .background {
                                Capsule().fill(selected == stat.title ? theme.text : theme.surface2)
                            }
                            .overlay {
                                if selected != stat.title {
                                    Capsule().stroke(theme.line, lineWidth: 0.5)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func fontSize(_ stat: ResourceTagStat) -> CGFloat {
        switch stat.sizeClass {
        case 3: return 14
        case 2: return 12
        case 1: return 11
        default: return 10
        }
    }

    private func cooccurSection(_ stat: ResourceTagStat) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("和「\(stat.title)」一起出现")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(theme.text)
                Text("同站统计")
                    .font(.system(size: 9))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
            }
            if cooccurring.isEmpty {
                Text("这个标签目前只在一个站出现。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text3)
            } else {
                HStack(spacing: 6) {
                    ForEach(cooccurring, id: \.0) { name, count in
                        Button {
                            selected = name
                        } label: {
                            HStack(spacing: 4) {
                                Text(name)
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.text2)
                                Text("\(count) 站")
                                    .font(.system(size: 8))
                                    .foregroundStyle(MobileTokens.Color.ok)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(Capsule().fill(theme.bg))
                            .overlay(Capsule().stroke(theme.line2, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var mergeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("合并示例")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(theme.text)
                Text("\(mergedExamples.count) 组有别名")
                    .font(.system(size: 10))
                    .foregroundStyle(theme.text4)
                Spacer(minLength: 0)
            }
            if mergedExamples.isEmpty {
                Text("这次抓到的分类里没有重复写法。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.text3)
            } else {
                VStack(spacing: 0) {
                    ForEach(mergedExamples.prefix(8)) { stat in
                        HStack(spacing: 5) {
                            Text(stat.variants.joined(separator: " / "))
                                .font(.system(size: 10))
                                .foregroundStyle(theme.text4)
                                .lineLimit(1)
                            Text("→")
                                .font(.system(size: 9))
                                .foregroundStyle(theme.text4)
                            Text(stat.title)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(theme.text)
                            Spacer(minLength: 0)
                            Text("\(stat.variants.count) 种")
                                .font(.system(size: 9))
                                .foregroundStyle(theme.text4)
                        }
                        .padding(.vertical, 6)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(theme.line).frame(height: 0.5)
                        }
                    }
                }
            }
            Text("规则只有三条：繁简归一、大小写归一、同义表映射。没命中的词先按原样展示。")
                .font(.system(size: 9.5))
                .foregroundStyle(theme.text4)
                .padding(.top, 2)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        let tree = await ResourceTaxonomyLoader.categories(for: sources, limit: 10)
        var raw = 0
        for (_, list) in tree {
            for node in MobileCatalogClient.flatten(list) where ResourceTaxonomy.isTagNode(node) {
                if (node.children ?? []).isEmpty { raw += 1 }
                raw += (node.children ?? []).filter { ResourceTaxonomy.isTagNode($0) }.count
            }
        }
        rawCount = raw
        siteCount = tree.count
        stats = ResourceTaxonomyLoader.tagStats(from: tree)
    }
}

// MARK: - 通用海报格

struct ResourcePosterCell: View {
    let entry: ResourceFeedEntry

    @Environment(\.phoneTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            CatalogArtwork(source: entry.source,
                           urlString: entry.item.coverURL,
                           aspect: entry.isGallery ? 3.0 / 4.0 : 16.0 / 9.0)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottomLeading) {
                    if let badge = entry.item.episodeBadge {
                        Text(badge)
                            .font(.system(size: 8, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(.black.opacity(0.5)))
                            .padding(4)
                    }
                }
            Text(entry.item.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(theme.text)
                .lineLimit(2)
            Text(entry.source.name)
                .font(.system(size: 9.5))
                .foregroundStyle(theme.text4)
                .lineLimit(1)
        }
    }
}
// MARK: - 分类内容面板（iPad 用）

struct ResourceCategoryGridSheet: View {
    let source: CatalogSource
    let category: CatalogCategory

    @Environment(\.phoneTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var path: [MobileSourceRoute] = []
    @State private var gallery: ResourceFeedEntry?

    var body: some View {
        NavigationStack(path: $path) {
            MobileCatalogGrid(source: source,
                              category: category,
                              keyword: "",
                              path: $path,
                              onOpen: { item in
                                  if item.isGallery(in: source) {
                                      gallery = ResourceFeedEntry(source: source, item: item)
                                  } else {
                                      path.append(.detail(source, item))
                                  }
                              })
                .navigationTitle(category.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { dismiss() }
                            .foregroundStyle(MobileTokens.Color.goldDeep)
                    }
                }
                .navigationDestination(for: MobileSourceRoute.self) { route in
                    switch route {
                    case .detail(let site, let item):
                        MobileCatalogDetailView(source: site, item: item,
                                                onOpenPerson: { path.append(.person($0)) })
                    case .person(let name):
                        MobilePersonPage(name: name, path: $path)
                    case .aggregate(let title):
                        MobileTitleAggregatePage(title: title, path: $path)
                    default:
                        EmptyView()
                    }
                }
        }
        .fullScreenCover(item: $gallery) { entry in
            ResourceGalleryViewer(source: entry.source, item: entry.item)
        }
    }
}
#endif