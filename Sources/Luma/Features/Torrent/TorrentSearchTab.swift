import SwiftUI
import LumaHostCore

/// 搜索 tab：关键词 + 七组筛选 + 结果分组 + 发现空态。
///
/// 结果行的目标是「先判断再动手」：可播性、画质、中字、体积、做种都摆在标题下面，
/// 右侧给「试播」与「加入任务」两个动作；已在任务里的种子直接标出来。
struct TorrentSearchTab: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.openSettings) private var openSettings
    @AppStorage(SettingsKeys.selectedTab) private var settingsTab: SettingsTab = .general
    @Bindable var model = TorrentSearchModel.shared
    @Bindable var preferences = TorrentPreferences.shared
    @State private var tasks = TorrentTaskStore.shared
    @State private var expandedGroups: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            searchBar
            filterBar
            results
        }
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 18)
        .onChange(of: preferences.preference) { _, _ in model.rerank() }
        .onChange(of: preferences.chineseSubFirst) { _, _ in model.rerank() }
    }

    // MARK: - 搜索框

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("搜索片名 / 演员 / 关键词", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .onSubmit { Task { await model.search() } }
                if !model.query.isEmpty {
                    Button {
                        model.clear()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .help("清空搜索")
                }
            }
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            }
            .onChange(of: model.query) { _, _ in model.scheduleSearch() }
            .help("支持内联语法：1080p、2014、-排除词、seeders:>10")

            sourceMenu
            if model.isLoading {
                ProgressView().controlSize(.small)
            }
        }
    }

    private var sourceMenu: some View {
        let name = model.sourceFilter
            .flatMap { id in model.sourceOptions.first { $0.id == id }?.name } ?? "全部源"
        return Menu {
            Button("全部源") { applySource(nil) }
            Divider()
            ForEach(model.sourceOptions) { info in
                Button(info.name) { applySource(info.id) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                    .font(.system(size: 10.5, weight: .medium))
                Text(name)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Color.primary.opacity(0.05), in: Capsule(style: .continuous))
            .contentShape(Capsule(style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("搜索源")
    }

    private func applySource(_ id: String?) {
        model.sourceFilter = id
        Task { await model.search() }
    }

    // MARK: - 七组筛选

    private var filterBar: some View {
        HStack(spacing: 6) {
            toggleMenu("类型", options: TorrentMediaKind.allCases,
                       selection: $model.filters.kinds, name: \.title)
            toggleMenu("分辨率", options: TorrentResolution.allCases,
                       selection: $model.filters.resolutions, name: \.title)
            toggleMenu("编码", options: TorrentCodec.allCases,
                       selection: $model.filters.codecs, name: \.title)
            toggleMenu("字幕", options: TorrentAudioLanguage.allCases,
                       selection: $model.filters.languages, name: \.title)
            toggleMenu("体积", options: TorrentSizeBand.allCases,
                       selection: $model.filters.sizeBands, name: \.title)
            seedMenu
            excludeMenu
            Spacer(minLength: 4)
            Button("清除筛选") {
                model.filters = TorrentSearchFilters()
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
        }
    }

    private func toggleMenu<Option: Hashable>(_ title: String,
                                              options: [Option],
                                              selection: Binding<Set<Option>>,
                                              name: @escaping (Option) -> String) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    if selection.wrappedValue.contains(option) {
                        selection.wrappedValue.remove(option)
                    } else {
                        selection.wrappedValue.insert(option)
                    }
                } label: {
                    if selection.wrappedValue.contains(option) {
                        Label(name(option), systemImage: "checkmark")
                    } else {
                        Text(name(option))
                    }
                }
            }
        } label: {
            chipLabel(title, active: !selection.wrappedValue.isEmpty)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var seedMenu: some View {
        Menu {
            Button {
                model.filters.seedFloor = nil
            } label: {
                if model.filters.seedFloor == nil {
                    Label("不限", systemImage: "checkmark")
                } else {
                    Text("不限")
                }
            }
            ForEach(TorrentSeedFloor.allCases, id: \.self) { floor in
                Button {
                    model.filters.seedFloor = floor
                } label: {
                    if model.filters.seedFloor == floor {
                        Label(floor.title, systemImage: "checkmark")
                    } else {
                        Text(floor.title)
                    }
                }
            }
        } label: {
            chipLabel(model.filters.seedFloor.map { "做种\($0.title)" } ?? "做种",
                      active: model.filters.seedFloor != nil)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var excludeMenu: some View {
        Menu {
            Button {
                model.filters.excludeCam.toggle()
            } label: {
                if model.filters.excludeCam {
                    Label("排除枪版", systemImage: "checkmark")
                } else {
                    Text("排除枪版")
                }
            }
            Button {
                model.filters.excludeSample.toggle()
            } label: {
                if model.filters.excludeSample {
                    Label("排除样张", systemImage: "checkmark")
                } else {
                    Text("排除样张")
                }
            }
            Button {
                model.filters.excludePack.toggle()
            } label: {
                if model.filters.excludePack {
                    Label("排除合集", systemImage: "checkmark")
                } else {
                    Text("排除合集")
                }
            }
        } label: {
            chipLabel("更多", active: !model.filters.excludeCam
                      || !model.filters.excludeSample || !model.filters.excludePack)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func chipLabel(_ title: String, active: Bool) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(active ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(active ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.07),
                        in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(active ? Color.accentColor.opacity(0.28) : Color.primary.opacity(0.12),
                                  lineWidth: 0.6)
            }
            .contentShape(Capsule(style: .continuous))
    }

    // MARK: - 结果

    private var results: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                if !model.errors.isEmpty {
                    errorStrip
                }

                if model.isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在搜…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                } else if !model.hasSearched {
                    discover
                } else if model.isEmptyResult {
                    emptyResult
                }

                ForEach(model.groups) { group in
                    TorrentHitRow(item: group.best,
                                  alternativeCount: group.alternatives.count,
                                  expanded: expandedGroups.contains(group.id),
                                  task: tasks.task(infoHash: group.best.hit.infoHash ?? ""),
                                  onToggleAlternatives: group.alternatives.isEmpty
                                      ? nil
                                      : { toggleGroup(group.id) },
                                  onPlay: { model.play(group.best.hit, in: library) },
                                  onAdd: { model.addToTasks(group.best.hit, in: library) },
                                  onOpenTask: openTask)

                    if expandedGroups.contains(group.id) {
                        ForEach(group.alternatives) { alternative in
                            TorrentHitRow(item: alternative,
                                          alternativeCount: 0,
                                          expanded: false,
                                          task: tasks.task(infoHash: alternative.hit.infoHash ?? ""),
                                          onToggleAlternatives: nil,
                                          onPlay: { model.play(alternative.hit, in: library) },
                                          onAdd: { model.addToTasks(alternative.hit, in: library) },
                                          onOpenTask: openTask)
                                .padding(.leading, 20)
                        }
                    }
                }

                if model.hasSearched, !model.isLoading, !model.groups.isEmpty {
                    Text("排序：可播性 → 匹配度 → 中字 → 画质 / 体积；同分按做种数、发布时间。")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 4)
                }

                // 翻页：滚到底自动取下一页，也可以点一下。
                if model.hasMore {
                    loadMoreRow
                }
            }
            .padding(.bottom, 20)
        }
    }

    private var loadMoreRow: some View {
        Button {
            Task { await model.loadMore() }
        } label: {
            HStack(spacing: 8) {
                if model.isLoadingMore {
                    ProgressView().controlSize(.small)
                    Text("正在加载第 \(model.page + 1) 页…")
                } else {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 11, weight: .semibold))
                    Text("加载更多")
                }
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.6)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(model.isLoadingMore)
        .padding(.top, 6)
        // 滚到底自动续页：竖着翻到这一行就再取一页，不用非得点。
        .onAppear {
            guard !model.isLoadingMore else { return }
            Task { await model.loadMore() }
        }
    }

    private var errorStrip: some View {
        HStack(spacing: 8) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(LumaBrand.amber)
            ForEach(model.errors) { error in
                Text("\(error.sourceName)：\(error.message)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(LumaBrand.amber.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    /// 空态 = 发现页：最近搜索、来源、语法，而不是一句「请输入关键词」。
    private var discover: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(LinearGradient(colors: [Color.accentColor, LumaBrand.violet],
                                             startPoint: .topLeading,
                                             endPoint: .bottomTrailing))
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 46, height: 46)

                VStack(alignment: .leading, spacing: 3) {
                    Text("搜到就能看")
                        .font(.system(size: 15, weight: .semibold))
                    Text("搜到之后可以先「试播」看一眼前几秒，也可以只加入下载，不打断当前正在看的内容。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
            }

            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("来源健康")
                HStack(spacing: 10) {
                    healthCard("\(model.sourceOptions.count)", "可用源", tint: LumaBrand.mint)
                    healthCard("\(model.errors.count)", "失败源",
                               tint: model.errors.isEmpty ? Color.secondary : LumaBrand.coral)
                    healthCard("\(model.recentQueries.count)", "最近搜索", tint: Color.accentColor)
                }
            }

            if !model.recentQueries.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle("最近搜索")
                    FlowRow(spacing: 7) {
                        ForEach(model.recentQueries, id: \.self) { keyword in
                            Button {
                                model.run(keyword)
                            } label: {
                                Text(keyword)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.primary.opacity(0.05),
                                                in: Capsule(style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        Button("清空") { model.clearHistory() }
                            .buttonStyle(.plain)
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("精选 · 公开链接")
                HStack(spacing: 10) {
                    ForEach(picks) { pick in
                        pickCard(pick)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("搜索语法")
                FlowRow(spacing: 7) {
                    syntaxChip("1080p", hint: "只要 1080p")
                    syntaxChip("2014", hint: "按年份")
                    syntaxChip("-CAM", hint: "排除枪版")
                    syntaxChip("seeders:>10", hint: "做种数下限")
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "globe")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text("搜索源：内置 Internet Archive + \(TorrentPreferences.shared.customSources.count) 个自定义源")
                        .font(.system(size: 11))
                    Text("单个源失败不影响其它源；结果会标出失败原因。")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                Button("管理搜索源") {
                    settingsTab = .download
                    openSettings()
                }
                .controlSize(.small)
            }
            .padding(12)
            .background(Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))

            Text("回车搜索；结果里「试播」先看前几秒，「加入任务」只下载，不打断当前播放。")
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 6)
        .padding(.bottom, 24)
    }

    /// 发现页的编辑推荐：点一下直接用这组关键词去搜公开链接。
    private struct DiscoverPick: Identifiable {
        let id: String
        let title: String
        let hint: String
    }

    private var picks: [DiscoverPick] {
        [
            DiscoverPick(id: "public domain film", title: "公共版权老电影", hint: "Internet Archive · 高清修复"),
            DiscoverPick(id: "NASA space 4K", title: "太空纪实", hint: "NASA · 4K 素材"),
            DiscoverPick(id: "silent film restored", title: "默片时代", hint: "早期电影 · 修复版")
        ]
    }

    private func pickCard(_ pick: DiscoverPick) -> some View {
        Button {
            model.run(pick.id)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(pick.title)
                    .font(.system(size: 11.5, weight: .semibold))
                Text(pick.hint)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(0.03))
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [Color.accentColor.opacity(0.10), .clear],
                                         startPoint: .topLeading,
                                         endPoint: .bottomTrailing))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("用「\(pick.id)」搜索")
    }

    private func healthCard(_ value: String, _ title: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.6)
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.tertiary)
            .textCase(.uppercase)
            .tracking(0.5)
    }

    private func syntaxChip(_ text: String, hint: String) -> some View {
        Button {
            if model.query.isEmpty {
                model.query = text
            } else {
                model.query += " " + text
            }
            model.scheduleSearch()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.accentColor)
                Text(hint)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .help("点一下加入搜索框")
    }

    private var emptyResult: some View {
        VStack(spacing: 6) {
            Text("没有找到合适的结果")
                .font(.system(size: 12, weight: .medium))
            Text("换个关键词、放宽筛选，或在设置里换一个源。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            if !model.recentQueries.isEmpty {
                Button("回到最近搜索") { model.clear() }
                    .controlSize(.small)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private func toggleGroup(_ id: String) {
        if expandedGroups.contains(id) {
            expandedGroups.remove(id)
        } else {
            expandedGroups.insert(id)
        }
    }

    private func openTask(_ task: HostTorrentItem) {
        UserDefaults.standard.set(TorrentPageTab.tasks.rawValue, forKey: "luma.torrent.pageTab")
    }
}

/// 简单流式布局：chips 自动换行，避免窄窗口把按钮挤没。
struct FlowRow: Layout {
    var spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// 单条搜索结果：可解释标签 + 试播 / 加入任务 / 已在任务里。
private struct TorrentHitRow: View {
    let item: TorrentRankedHit
    var alternativeCount: Int
    var expanded: Bool
    var task: HostTorrentItem?
    var onToggleAlternatives: (() -> Void)?
    var onPlay: () -> Void
    var onAdd: () -> Void
    var onOpenTask: (HostTorrentItem) -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                poster

                VStack(alignment: .leading, spacing: 5) {
                    Text(item.hit.title)
                        .font(.system(size: 12.5, weight: .medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 5) {
                        if let task {
                            badge(task.finished ? "已下载" : "下载中",
                                  tint: task.finished ? LumaBrand.mint : Color.accentColor)
                        }
                        badge(item.playabilityLabel, tint: playabilityTint)
                        if item.traits.resolution != .other {
                            badge(item.traits.resolution.title, tint: .secondary)
                        }
                        if item.traits.codec != .other {
                            badge(item.traits.codec.title, tint: .secondary)
                        }
                        if item.traits.hasChineseSub {
                            badge("中字", tint: .accentColor)
                        }
                        if item.hit.sizeBytes > 0 {
                            badge(TorrentFormat.bytes(item.hit.sizeBytes), tint: .secondary)
                        }
                        if let seeders = item.hit.seeders {
                            badge("▲\(seeders)", tint: .green)
                        }
                        if let leechers = item.hit.leechers {
                            badge("▼\(leechers)", tint: .secondary)
                        }
                    }
                    Text(meta)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 6) {
                    Button("试播", action: onPlay)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .help("边下边播：先取首段马上起播")
                    if let task {
                        Button("查看任务") { onOpenTask(task) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    } else {
                        Button("加入任务", action: onAdd)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("只加入下载，不打开播放页")
                    }
                }
            }

            if let onToggleAlternatives, alternativeCount > 0 {
                Button(action: onToggleAlternatives) {
                    Label("同片其它 \(alternativeCount) 个版本",
                          systemImage: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.accentColor.opacity(hovering ? 0.07 : 0.028))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(hovering ? 0.22 : 0.10), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(hovering ? 0.09 : 0.03),
                radius: hovering ? 12 : 5, y: 2)
        .animation(.easeOut(duration: 0.16), value: hovering)
        .onHover { hovering = $0 }
    }

    /// 海报占位：拿不到封面时也保持同一行高，列表不跳。
    private var poster: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(LinearGradient(colors: posterColors,
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
            Text(String(item.hit.title.prefix(1)))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
        .frame(width: 46, height: 64)
        .overlay(alignment: .bottom) {
            Text(item.traits.resolution == .other ? "BT" : item.traits.resolution.title)
                .font(.system(size: 7.5, weight: .bold))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(.black.opacity(0.35), in: Capsule())
                .padding(.bottom, 4)
        }
    }

    private var posterColors: [Color] {
        let palette: [[Color]] = [
            [Color(red: 0.23, green: 0.51, blue: 0.96), Color(red: 0.12, green: 0.23, blue: 0.54)],
            [Color(red: 0.65, green: 0.55, blue: 0.98), Color(red: 0.30, green: 0.11, blue: 0.58)],
            [Color(red: 0.13, green: 0.83, blue: 0.93), Color(red: 0.05, green: 0.45, blue: 0.56)],
            [Color(red: 0.98, green: 0.44, blue: 0.52), Color(red: 0.50, green: 0.11, blue: 0.11)]
        ]
        let index = item.hit.title.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0x7fff_ffff } % palette.count
        return palette[index]
    }

    private var playabilityTint: Color {
        switch item.playability {
        case 2: return .green
        case 0: return .orange
        default: return .accentColor
        }
    }

    private var meta: String {
        var parts: [String] = []
        if let source = item.hit.sourceName { parts.append(source) }
        if let date = item.hit.publishedAt {
            parts.append(String(Calendar.current.component(.year, from: date)))
        }
        if let files = item.hit.fileCount { parts.append("\(files) 文件") }
        if item.hit.seeders == nil { parts.append("做种未知") }
        return parts.joined(separator: " · ")
    }

    private func badge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(tint.opacity(0.12), in: Capsule(style: .continuous))
    }
}