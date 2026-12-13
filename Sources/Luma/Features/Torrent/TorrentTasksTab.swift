import AppKit
import LumaHostCore
import SwiftUI

/// 任务 tab：速度控制台 + 进行中 / 已完成 / 出错 + 右侧详情抽屉。
///
/// 设计取向：把「等下载」这件事做成一个可读的工作台——速度、剩余时间、状态时间线
/// 都在一屏里，不需要为了排错去翻日志或重开任务。
struct TorrentTasksTab: View {
    @Environment(LibraryStore.self) private var library
    @State private var tasks = TorrentTaskStore.shared
    @Bindable var preferences = TorrentPreferences.shared

    @State private var segment: Segment = .active
    @State private var query = ""
    @State private var sort: Sort = .recent
    @State private var detailID: Int?

    enum Segment: String, CaseIterable, Identifiable {
        case active, done, error

        var id: String { rawValue }
        var title: String {
            switch self {
            case .active: return "进行中"
            case .done: return "已完成"
            case .error: return "出错"
            }
        }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case recent, size, progress

        var id: String { rawValue }
        var title: String {
            switch self {
            case .recent: return "最近加入"
            case .size: return "按体积"
            case .progress: return "按进度"
            }
        }
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            VStack(alignment: .leading, spacing: 12) {
                console
                segmentBar
                taskList
                footer
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if let detailID {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .onTapGesture { closeDetail() }
                    .transition(.opacity)
                TorrentTaskDetailPanel(itemID: detailID, onClose: closeDetail)
                    .frame(width: 392)
                    .padding(.vertical, 10)
                    .padding(.trailing, 10)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: detailID)
    }

    // MARK: - 控制台

    private var console: some View {
        HStack(spacing: 11) {
            // 下行：整页的总速度，是这一屏最先要看到的读数。
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
                Text(TorrentFormat.speed(tasks.totalDownloadBytesPerSecond))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Color.accentColor)
                    .contentTransition(.numericText())
                Text("MB/s")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            }

            consoleDivider

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.tertiary)
                Text(TorrentFormat.bytes(tasks.totalUploadedBytes))
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(LumaBrand.violet)
                Text("已上传")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }

            consoleDivider

            HStack(spacing: 5) {
                Circle()
                    .fill(anyRunning ? LumaBrand.mint : Color.secondary.opacity(0.45))
                    .frame(width: 5, height: 5)
                Text("\(tasks.items.filter { !$0.finished && !tasks.isError($0) }.count) 个进行中")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 10)

            HStack(spacing: 8) {
                Button {
                    if anyRunning {
                        tasks.pauseAll()
                    } else {
                        tasks.resumeAll()
                    }
                } label: {
                    Label(anyRunning ? "全部暂停" : "全部继续",
                          systemImage: anyRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 10.5, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(tasks.items.filter { !$0.finished }.isEmpty)

                Menu {
                    ForEach(TorrentSpeedSettings.presets, id: \.self) { mbps in
                        Button(TorrentSpeedSettings.title(mbps)) {
                            preferences.globalLimitMBps = mbps
                        }
                    }
                } label: {
                    chipLabel(preferences.globalLimitMBps > 0
                              ? "限速 \(TorrentSpeedSettings.title(preferences.globalLimitMBps))"
                              : "不限速",
                              active: preferences.globalLimitMBps > 0,
                              symbol: "speedometer")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Menu {
                    Button("不限") { preferences.maxConcurrent = 0 }
                    ForEach(1...5, id: \.self) { count in
                        Button("\(count) 个") { preferences.maxConcurrent = count }
                    }
                } label: {
                    chipLabel(preferences.maxConcurrent == 0
                              ? "并发不限"
                              : "并发 \(preferences.maxConcurrent) 个",
                              active: preferences.maxConcurrent > 0,
                              symbol: "square.stack.3d.down.right")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()

                Button {
                    tasks.clearFinished()
                } label: {
                    Label("清理已完成", systemImage: "trash")
                        .font(.system(size: 10.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .disabled(tasks.items.contains { $0.finished && !tasks.isPlaying($0) } == false)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(LinearGradient(colors: [Color.accentColor.opacity(0.08),
                                              .clear],
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8)
        }
    }

    private var consoleDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.09))
            .frame(width: 0.5, height: 16)
    }

    private func chipLabel(_ title: String, active: Bool, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
        }
        .foregroundStyle(active ? Color.accentColor : Color.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(active ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.05),
                    in: Capsule(style: .continuous))
        .contentShape(Capsule(style: .continuous))
    }

    // MARK: - 分段与过滤

    private var segmentBar: some View {
        HStack(spacing: 4) {
            ForEach(Segment.allCases) { item in
                let selected = segment == item
                Button {
                    withAnimation(.easeOut(duration: 0.16)) { segment = item }
                } label: {
                    HStack(spacing: 6) {
                        Text(item.title)
                            .font(.system(size: 11, weight: selected ? .semibold : .regular))
                        Text("\(count(for: item))")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.65))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background((selected ? Color.accentColor : Color.primary).opacity(0.10),
                                        in: Capsule())
                    }
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(selected ? Color.primary.opacity(0.075) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                TextField("过滤任务…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5))
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .frame(width: 158, height: 26)
            .background(Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Menu {
                ForEach(Sort.allCases) { option in
                    Button {
                        sort = option
                    } label: {
                        if sort == option {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                chipLabel(sort.title, active: false, symbol: "arrow.up.arrow.down")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func count(for segment: Segment) -> Int {
        switch segment {
        case .active: return tasks.items.filter { !$0.finished && !tasks.isError($0) }.count
        case .done: return tasks.completedItems.count
        case .error: return tasks.errorItems.count
        }
    }

    private var anyRunning: Bool {
        tasks.items.contains { !$0.finished && $0.state != "paused" }
    }

    // MARK: - 列表

    private var taskList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if visibleItems.isEmpty {
                    emptyState
                } else {
                    ForEach(visibleItems, id: \.id) { item in
                        TorrentTaskRow(item: item,
                                       library: library,
                                       onOpenDetail: { openDetail(item.id) })
                    }
                }
            }
            .padding(.bottom, 6)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var visibleItems: [HostTorrentItem] {
        let filtered = tasks.items.filter { item in
            let inSegment: Bool
            switch segment {
            case .active: inSegment = !item.finished && !tasks.isError(item)
            case .done: inSegment = item.finished
            case .error: inSegment = !item.finished && tasks.isError(item)
            }
            guard inSegment else { return false }
            guard !query.isEmpty else { return true }
            return item.name.localizedCaseInsensitiveContains(query)
        }
        switch sort {
        case .recent:
            return filtered.sorted { $0.id > $1.id }
        case .size:
            return filtered.sorted { $0.totalBytes > $1.totalBytes }
        case .progress:
            return filtered.sorted {
                let lhs = $0.totalBytes > 0 ? Double($0.progressBytes) / Double($0.totalBytes) : 0
                let rhs = $1.totalBytes > 0 ? Double($1.progressBytes) / Double($1.totalBytes) : 0
                return lhs > rhs
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: emptySymbol)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(emptyTitle)
                .font(.system(size: 13, weight: .medium))
            Text(emptyHint)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if segment == .active, tasks.items.isEmpty {
                Button {
                    UserDefaults.standard.set(TorrentPageTab.search.rawValue,
                                              forKey: "luma.torrent.pageTab")
                } label: {
                    Label("去搜索一部", systemImage: "magnifyingglass")
                }
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
        .background(Color.primary.opacity(0.03),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var emptySymbol: String {
        switch segment {
        case .active: return "arrow.down.circle"
        case .done: return "checkmark.circle"
        case .error: return "exclamationmark.triangle"
        }
    }

    private var emptyTitle: String {
        if !query.isEmpty { return "没有匹配「\(query)」的任务" }
        switch segment {
        case .active: return "没有正在下载的任务"
        case .done: return "还没有完成的任务"
        case .error: return "没有出错的任务"
        }
    }

    private var emptyHint: String {
        switch segment {
        case .active:
            return tasks.items.isEmpty
                ? "把 .torrent 拖进窗口、按 ⌥⌘M 打开磁力链接，或去搜索页找一部。"
                : "切换「已完成 / 出错」看看其它任务。"
        case .done:
            return "下完的内容会留在这里：可以继续观看、在访达显示或清理。"
        case .error:
            return "这里只显示引擎报错的任务；连接慢不一定是出错。"
        }
    }

    // MARK: - 底栏

    private var footer: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(HostTorrentEngine.currentlyRunning == nil ? Color.secondary.opacity(0.5) : LumaBrand.mint)
                .frame(width: 6, height: 6)
            Text(HostTorrentEngine.currentlyRunning == nil ? "引擎待启动" : "引擎已就绪")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Text("·")
                .foregroundStyle(.quaternary)
            Text("占用 \(TorrentFormat.bytes(tasks.totalBytes)) / \(TorrentFormat.bytes(tasks.limitBytes))")
                .font(.system(size: 10, design: .rounded))
                .foregroundStyle(.tertiary)
            Text("·")
                .foregroundStyle(.quaternary)
            Text("保存位置：\(destinationTitle)")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Spacer(minLength: 8)
            Button("打开目录") {
                if let engine = HostTorrentEngine.currentlyRunning {
                    NSWorkspace.shared.open(TorrentDestinationSettings.downloadRoot(engine: engine))
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 10))
            .foregroundStyle(Color.accentColor)
            .disabled(HostTorrentEngine.currentlyRunning == nil)
        }
        .padding(.top, 2)
    }

    private var destinationTitle: String {
        switch TorrentDestinationSettings.mode {
        case .center: return "下载中心"
        case .library: return "图库磁盘"
        case .custom: return "自定义文件夹"
        }
    }

    private func openDetail(_ id: Int) {
        withAnimation(.easeOut(duration: 0.2)) { detailID = id }
    }

    private func closeDetail() {
        withAnimation(.easeOut(duration: 0.2)) { detailID = nil }
    }
}

// MARK: - 单条任务

private struct TorrentTaskRow: View {
    let item: HostTorrentItem
    let library: LibraryStore
    var onOpenDetail: () -> Void

    @State private var tasks = TorrentTaskStore.shared
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(tasks.statusLabel(for: item))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                    Text(percentText)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.tertiary)
                    if let eta = TorrentFormat.eta(item.etaSeconds) {
                        Text("剩余 \(eta)")
                            .font(.system(size: 9.5, design: .rounded))
                            .foregroundStyle(.tertiary)
                    }
                }
                Text(item.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.system(size: 10.5, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !item.finished {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(LinearGradient(colors: [tint.opacity(0.9), tint.opacity(0.55)],
                                                     startPoint: .leading,
                                                     endPoint: .trailing))
                                .frame(width: max(3, geo.size.width * progress))
                        }
                    }
                    .frame(height: 3)
                    .padding(.top, 3)
                }
            }

            Spacer(minLength: 10)

            if !item.finished {
                TorrentSparkline(samples: tasks.speedSamples(for: item), color: tint)
                    .padding(.trailing, 2)
            }

            actions
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.055 : 0.028))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(hovering ? 0.16 : 0.08), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(hovering ? 0.09 : 0.03),
                radius: hovering ? 10 : 5, y: 2)
        .animation(.easeOut(duration: 0.16), value: hovering)
        .onHover { hovering = $0 }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpenDetail)
    }

    private var icon: String {
        if tasks.isPlaying(item) { return "play.circle.fill" }
        if item.finished { return "checkmark.circle.fill" }
        if tasks.isError(item) { return "exclamationmark.triangle.fill" }
        if item.state == "paused" { return "pause.circle.fill" }
        return "arrow.down.circle.fill"
    }

    private var progress: CGFloat {
        guard item.totalBytes > 0 else { return 0 }
        return CGFloat(min(1, max(0, Double(item.progressBytes) / Double(item.totalBytes))))
    }

    private var tint: Color {
        if tasks.isPlaying(item) { return LumaBrand.mint }
        if item.finished { return .secondary }
        if tasks.isError(item) { return LumaBrand.coral }
        if item.state == "paused" { return .secondary }
        return .accentColor
    }

    private var percentText: String {
        if item.finished { return "100%" }
        guard item.totalBytes > 0 else { return "—" }
        return "\(Int((Double(item.progressBytes) / Double(item.totalBytes) * 100).rounded()))%"
    }

    private var detail: String {
        if tasks.isError(item), let message = item.errorMessage {
            return message
        }
        var parts: [String] = []
        if item.state != "paused", !item.finished, let speed = item.downloadSpeed {
            parts.append("↓ \(speed)")
        }
        if let upload = item.uploadSpeed, item.state != "paused" {
            parts.append("↑ \(upload)")
        }
        // 连不上 peer 时 0 也要显示：否则「很慢」看不出是没有 peer 还是没有做种。
        if let peers = item.peers, item.state != "paused" {
            parts.append("\(peers) peers")
        }
        parts.append("\(TorrentFormat.bytes(item.progressBytes)) / \(TorrentFormat.bytes(item.totalBytes))")
        if item.state != "paused", !item.finished, item.progressBytes == 0, (item.peers ?? 0) == 0 {
            parts.append("暂时没有 peer，可能没有做种")
        }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 6) {
            if tasks.isError(item) {
                Button("换一个版本") {
                    // 用文件名前半段当关键词：同名资源的不同版本通常只差分辨率 / 编码后缀。
                    let base = item.name.split(separator: ".").first.map(String.init) ?? item.name
                    TorrentSearchModel.shared.query = String(base.prefix(40))
                    Task { await TorrentSearchModel.shared.search() }
                    UserDefaults.standard.set(TorrentPageTab.search.rawValue,
                                              forKey: "luma.torrent.pageTab")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if item.state == "paused" {
                actionButton("play.fill", help: "继续下载") {
                    tasks.togglePause(item)
                }
            } else if !tasks.isPlaying(item) && !item.finished {
                actionButton("pause.fill", help: "暂停下载") {
                    tasks.togglePause(item)
                }
            }

            if tasks.isPlaying(item) || item.finished {
                actionButton(item.finished ? "play.rectangle" : "play.fill",
                             help: item.finished ? "继续观看" : "正在播放") {
                    tasks.play(item, in: library)
                }
            } else {
                actionButton("play.fill", help: "边下边播") {
                    tasks.play(item, in: library)
                }
            }

            if item.finished {
                actionButton("folder", help: "在访达中显示") {
                    tasks.reveal(item)
                }
            }

            actionButton("info.circle", help: "详情") {
                onOpenDetail()
            }

            actionButton("xmark", help: "删除任务与文件") {
                tasks.remove(item)
            }
        }
    }

    private func actionButton(_ systemName: String,
                              help: String,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .background(Color.primary.opacity(0.055),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .help(help)
    }
}

// MARK: - 详情抽屉

private struct TorrentTaskDetailPanel: View {
    let itemID: Int
    var onClose: () -> Void

    @State private var tasks = TorrentTaskStore.shared
    @State private var tab: Tab = .overview

    enum Tab: String, CaseIterable, Identifiable {
        case overview, files, log

        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: return "概览"
            case .files: return "文件"
            case .log: return "日志"
            }
        }
    }

    private var item: HostTorrentItem? {
        tasks.items.first { $0.id == itemID }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            tabBar
            Divider().opacity(0.4)
            ScrollView {
                Group {
                    switch tab {
                    case .overview: overview
                    case .files: files
                    case .log: log
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.regularMaterial)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.28), radius: 26, x: -10, y: 6)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: statusIcon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(statusTint)
                .frame(width: 32, height: 32)
                .background(statusTint.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item?.name ?? "任务详情")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2)
                if let item {
                    Text(tasks.statusLabel(for: item))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(statusTint)
                }
            }
            Spacer(minLength: 6)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .background(Color.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases) { entry in
                Button {
                    withAnimation(.easeOut(duration: 0.14)) { tab = entry }
                } label: {
                    VStack(spacing: 5) {
                        Text(entry.title)
                            .font(.system(size: 10.5, weight: tab == entry ? .semibold : .regular))
                            .foregroundStyle(tab == entry ? Color.primary : Color.secondary)
                        Rectangle()
                            .fill(tab == entry ? Color.accentColor : Color.clear)
                            .frame(height: 1.5)
                    }
                    .padding(.horizontal, 8)
                    .padding(.top, 4)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 0)
    }

    private var statusIcon: String {
        guard let item else { return "info.circle" }
        if tasks.isPlaying(item) { return "play.circle.fill" }
        if item.finished { return "checkmark.circle.fill" }
        if tasks.isError(item) { return "exclamationmark.triangle.fill" }
        if item.state == "paused" { return "pause.circle.fill" }
        return "arrow.down.circle.fill"
    }

    private var statusTint: Color {
        guard let item else { return .secondary }
        if tasks.isPlaying(item) { return LumaBrand.mint }
        if item.finished { return .secondary }
        if tasks.isError(item) { return LumaBrand.coral }
        if item.state == "paused" { return .secondary }
        return .accentColor
    }

    // MARK: 概览

    @ViewBuilder
    private var overview: some View {
        if let item {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int((Double(min(item.progressBytes, item.totalBytes)) / max(1, Double(item.totalBytes)) * 100).rounded()))%")
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Spacer()
                    Text(TorrentFormat.bytes(item.progressBytes) + " / " + TorrentFormat.bytes(item.totalBytes))
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.tertiary)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(LinearGradient(colors: [Color.accentColor, LumaBrand.cyan],
                                                 startPoint: .leading,
                                                 endPoint: .trailing))
                            .frame(width: max(3, geo.size.width * min(1, Double(item.progressBytes) / max(1, Double(item.totalBytes)))))
                    }
                }
                .frame(height: 5)

                TorrentSparkline(samples: tasks.speedSamples(for: item),
                                 color: statusTint, height: 52, lineWidth: 1.6)

                VStack(spacing: 8) {
                    kv("状态", tasks.statusLabel(for: item))
                    kv("下载", item.downloadSpeed ?? "—")
                    kv("上传", item.uploadSpeed ?? "—")
                    kv("已上传", TorrentFormat.bytes(item.uploadedBytes ?? 0))
                    kv("连接", item.peers.map { "\($0) peers" } ?? "—")
                    if let eta = TorrentFormat.eta(item.etaSeconds) {
                        kv("剩余", eta)
                    }
                    kv("保存位置", item.outputFolder ?? "下载中心默认目录", mono: true)
                    kv("infoHash", String(item.infoHash.prefix(20)) + (item.infoHash.count > 20 ? "…" : ""),
                       mono: true)
                }

                if let message = item.errorMessage, !message.isEmpty {
                    Text(message)
                        .font(.system(size: 10.5))
                        .foregroundStyle(LumaBrand.coral)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LumaBrand.coral.opacity(0.09),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        } else {
            Text("这个任务已经被移除。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
        }
    }

    private func kv(_ title: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .frame(width: 60, alignment: .leading)
            Text(value)
                .font(.system(size: 10.5, design: mono ? .monospaced : .default))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
    }

    // MARK: 文件

    @ViewBuilder
    private var files: some View {
        if let item, !item.files.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(item.files, id: \.index) { file in
                    HStack(spacing: 8) {
                        Image(systemName: file.isVideo ? "film" : "doc")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(file.isVideo ? Color.accentColor : Color.secondary)
                            .frame(width: 16)
                        Text(file.name)
                            .font(.system(size: 10.5))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 6)
                        Text(TorrentFormat.bytes(file.length))
                            .font(.system(size: 9.5, design: .rounded))
                            .foregroundStyle(.tertiary)
                        Image(systemName: (file.included ?? file.isVideo)
                              ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle((file.included ?? file.isVideo)
                                             ? LumaBrand.mint : Color.secondary.opacity(0.4))
                    }
                    .padding(.vertical, 3)
                }
                Text("勾选由引擎维护：多文件种子只下视频与字幕，其余文件不占带宽。")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
        } else {
            Text("种子元数据还没到，文件列表稍后出现。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: 日志

    @ViewBuilder
    private var log: some View {
        if let item {
            let events = tasks.events(for: item)
            if events.isEmpty {
                Text("正在收集状态变化…")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                        HStack(alignment: .top, spacing: 9) {
                            VStack(spacing: 0) {
                                Circle()
                                    .fill(color(for: event.text))
                                    .frame(width: 5, height: 5)
                                    .padding(.top, 4)
                                if index < events.count - 1 {
                                    Rectangle()
                                        .fill(Color.primary.opacity(0.10))
                                        .frame(width: 1)
                                        .frame(maxHeight: .infinity)
                                }
                            }
                            .frame(width: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.text)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                Text(event.date.formatted(date: .omitted, time: .standard))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.bottom, 10)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
    }

    private func color(for text: String) -> Color {
        if text.contains("出错") { return LumaBrand.coral }
        if text.contains("完成") { return LumaBrand.mint }
        if text.contains("暂停") { return LumaBrand.amber }
        return Color.accentColor
    }
}

// MARK: - 行内速度曲线

struct TorrentSparkline: View {
    let samples: [Double]
    var color: Color
    var height: CGFloat = 22
    var lineWidth: CGFloat = 1.2

    var body: some View {
        Canvas { context, size in
            guard samples.count > 1 else { return }
            let peak = max(samples.max() ?? 0, 1)
            var path = Path()
            for (index, value) in samples.enumerated() {
                let x = size.width * CGFloat(index) / CGFloat(samples.count - 1)
                let y = size.height - size.height * CGFloat(min(1, value / peak))
                if index == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            var area = path
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(
                Gradient(colors: [color.opacity(0.28), color.opacity(0.02)]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(path, with: .color(color.opacity(0.85)),
                           style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round))
        }
        .frame(width: 66, height: height)
        .opacity(samples.contains { $0 > 0 } ? 1 : 0.35)
    }
}

// MARK: - 文案格式

enum TorrentFormat {
    static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
    }

    /// 引擎读数统一成 MB/s，和 rqbit 的展示口径一致。
    static func speed(_ bytesPerSecond: Double) -> String {
        let mbps = max(0, bytesPerSecond) / 1_000_000
        if mbps >= 10 { return String(format: "%.1f", mbps) }
        if mbps >= 1 { return String(format: "%.2f", mbps) }
        return String(format: "%.0f", max(0, bytesPerSecond) / 1_000)
    }

    static func eta(_ seconds: Int?) -> String? {
        guard let seconds, seconds > 0 else { return nil }
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds < 3600 { return "\(seconds / 60) 分" }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        return minutes == 0 ? "\(hours) 小时" : "\(hours) 小时 \(minutes) 分"
    }
}