import AppKit
import LumaHostCore
import SwiftUI

/// 设置 › 资源下载：磁力搜索、边下边播、引擎与缓存。
///
/// 这一页从磁力页的「设置」tab 挪到全局设置，是以后「一个入口搜所有资源」的落脚点：
/// 上半部分是现在就能调的引擎 / 缓存 / 搜索源，下半部分是正在长成的资源搜索中心。
struct DownloadSettingsSection: View {
    @Environment(LibraryStore.self) private var store
    @Bindable var preferences = TorrentPreferences.shared
    @Bindable var destination = TorrentDestinationPreferences.shared
    @State private var tasks = TorrentTaskStore.shared
    @State private var delivery = TorrentDeliveryCenter.shared
    @State private var editingSource: TorrentSourceConfig?
    @State private var showSourceFormat = false

    private var engine: HostTorrentEngine? { HostTorrentEngine.currentlyRunning }

    /// 可上传的网盘：目前只有 WebDAV 有写入接口。
    private var webdavMounts: [CloudMount] {
        store.cloudMounts.filter { $0.kind == .webdav }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    hero
                    pipeline
                    destinationCard
                    cloudDeliveryCard
                    engineCard
                    storageCard
                    searchCard
                    sourcesCard.id("sources")
                    roadmapCard
                }
                .padding(.horizontal, 26)
                .padding(.top, 14)
                .padding(.bottom, 40)
                .frame(maxWidth: 940, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.environment["LUMA_TESTKIT_SOURCE_EDITOR"] == "1" {
                    // 截图验收：直接展开源编辑器，并滚到「搜索源」卡片。
                    if editingSource == nil {
                        editingSource = TorrentSourceConfig(name: "磁力猫",
                                                            searchURLTemplate: "https://clm18.vip",
                                                            kind: .magnetSite)
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        proxy.scrollTo("sources", anchor: .top)
                    }
                }
                #endif
            }
        }
    }

    // MARK: - 概览

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(colors: [Color.accentColor, LumaBrand.cyan],
                                             startPoint: .topLeading,
                                             endPoint: .bottomTrailing))
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 52, height: 52)

                VStack(alignment: .leading, spacing: 4) {
                    Text("边下边播，搜到就能看")
                        .font(.system(size: 16, weight: .semibold))
                    Text("磁力 / 种子只取下起播需要的那一段，播放器在放、引擎在后面补；离开后按策略自动腾出空间。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                statusPill
            }

            HStack(spacing: 8) {
                metric("任务", engine == nil ? "—" : "\(tasks.items.count)", symbol: "tray.full")
                metric("进行中", engine == nil ? "—" : "\(tasks.activeCount)", symbol: "bolt.fill")
                metric("缓存上限", cacheLimitText, symbol: "externaldrive")
                metric("搜索源", "\(enabledSourceCount) 个", symbol: "globe")
                Spacer(minLength: 0)
            }

            if let usage = cacheUsage {
                VStack(alignment: .leading, spacing: 5) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(LinearGradient(colors: [Color.accentColor, LumaBrand.cyan],
                                                     startPoint: .leading,
                                                     endPoint: .trailing))
                                .frame(width: max(3, geo.size.width * usage.ratio))
                        }
                    }
                    .frame(height: 5)
                    Text("已占用 \(Self.bytes(usage.used)) / \(Self.bytes(usage.limit))")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.tertiary)
                }
            }

            HStack(spacing: 9) {
                Button {
                    TorrentTaskStore.shared.open(in: store, tab: .tasks)
                } label: {
                    Label("打开下载中心", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    TorrentPlayback.shared.presentOpen(in: store)
                } label: {
                    Label("打开磁力链接…", systemImage: "link")
                }
                .controlSize(.small)
                .help("粘贴 magnet 链接，或选择本地 .torrent（⌥⌘M）")

                Spacer(minLength: 8)

                Button("清空已完成") {
                    tasks.clearFinished()
                }
                .controlSize(.small)
                .disabled(!tasks.items.contains { $0.finished && !tasks.isPlaying($0) })
                .help("删除所有已完成、且不在播放的任务与文件")
            }
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color.accentColor.opacity(0.10), LumaBrand.cyan.opacity(0.05)],
                                     startPoint: .topLeading,
                                     endPoint: .bottomTrailing))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 0.8)
        }
    }

    private var statusPill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(engine == nil ? Color.secondary.opacity(0.5) : LumaBrand.mint)
                .frame(width: 6, height: 6)
            Text(engine == nil ? "引擎按需启动" : "引擎已就绪")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color.primary.opacity(0.055), in: Capsule(style: .continuous))
    }

    /// 一条内容到你眼前的四个阶段：这一页调的所有参数，最终都作用在这条链路上。
    private var pipeline: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("一条内容怎么到你眼前")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                pipelineStep("magnifyingglass", "找到片源", "标题、分辨率、中字")
                pipelineArrow
                pipelineStep("bolt.fill", "首段就绪", "先取下起播的几 MB")
                pipelineArrow
                pipelineStep("play.rectangle.on.rectangle", "边看边补", "播放器在放，引擎在补")
                pipelineArrow
                pipelineStep("externaldrive.badge.checkmark", "自动收尾", "按上限与闲置天数清理")
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.028))
        }
    }

    private func pipelineStep(_ symbol: String, _ title: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text(title)
                .font(.system(size: 11, weight: .medium))
            Text(caption)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var pipelineArrow: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.quaternary)
    }

    // MARK: - 保存位置

    private var destinationCard: some View {
        card("新下载保存到", symbol: "folder") {
            HStack(spacing: 8) {
                ForEach(TorrentDestinationMode.allCases) { mode in
                    destinationTile(mode)
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.tertiary)
                Text(destinationPathText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                if destination.mode == .custom {
                    Button("更改…") { chooseFolder() }
                        .controlSize(.small)
                }
                if let url = currentDestinationURL {
                    Button("在访达打开") { NSWorkspace.shared.open(url) }
                        .controlSize(.small)
                }
            }

            note("只影响之后新加的种子，已有任务留在原地。自定义位置与图库磁盘不参与「空间与清理」的自动回收，文件由你管理。")
        }
    }

    private func destinationTile(_ mode: TorrentDestinationMode) -> some View {
        let selected = destination.mode == mode
        let unavailable = mode == .library && LibraryPaths.containerLibraryURL == nil
        return Button {
            destination.mode = mode
            if mode == .custom, destination.customPath.isEmpty { chooseFolder() }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: mode.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    Text(mode.title)
                        .font(.system(size: 11, weight: .medium))
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(unavailable ? "先打开一个图库" : mode.caption)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.06),
                                  lineWidth: 0.8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(unavailable)
        .opacity(unavailable ? 0.55 : 1)
    }

    private var currentDestinationURL: URL? {
        TorrentDestinationSettings.folder() ?? engine?.downloadsDirectory
    }

    private var destinationPathText: String {
        if let url = currentDestinationURL { return url.path }
        switch destination.mode {
        case .center: return "启动下载中心后显示在这里"
        case .library: return "先打开一个图库"
        case .custom: return "还没有选择文件夹"
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "保存到这里"
        panel.message = "选择新种子下载到的文件夹"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        destination.customPath = url.path
        destination.mode = .custom
    }

    // MARK: - 完成后上传到网盘

    private var cloudDeliveryCard: some View {
        card("完成后上传到网盘", symbol: "icloud.and.arrow.up") {
            toggleRow("自动上传下完的视频",
                      detail: "只传每个任务里最大的视频；本地副本保留，随时还能继续播种、续看。",
                      isOn: $destination.cloudEnabled)

            if destination.cloudEnabled {
                HStack(spacing: 12) {
                    Text("网盘")
                        .font(.system(size: 11.5))
                    Spacer(minLength: 8)
                    Picker("", selection: $destination.cloudMountID) {
                        Text("选择网盘").tag(UUID?.none)
                        ForEach(webdavMounts) { mount in
                            Text(mount.name).tag(Optional(mount.id))
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("远程文件夹")
                            .font(.system(size: 11.5))
                        Text("填网盘里已存在的目录；留空表示挂载点根目录。")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    TextField(remotePathPlaceholder, text: $destination.cloudPath)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5, design: .monospaced))
                        .frame(width: 200)
                }

                if webdavMounts.isEmpty {
                    note("还没有 WebDAV 挂载点：到「数据与来源 › 网盘」添加一个，或先用上面的保存位置。")
                }

                HStack(spacing: 8) {
                    Button("立即检查已完成") {
                        delivery.scanNow()
                    }
                    .controlSize(.small)
                    .disabled(delivery.isUploading)
                    if delivery.isUploading {
                        ProgressView().controlSize(.mini)
                    }
                    if let message = delivery.lastMessage {
                        Text(message)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let error = delivery.lastError {
                        Text(error)
                            .font(.system(size: 10))
                            .foregroundStyle(LumaBrand.coral)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }

                note("目前支持 WebDAV 挂载点。上传按 infoHash 记账：同一个种子只传一次，网盘里已有同名文件会直接跳过。")
            }
        }
    }

    private var remotePathPlaceholder: String {
        let last = webdavMounts.first { $0.id == destination.cloudMountID }?.lastPath ?? ""
        return last.isEmpty ? "/" : last
    }

    // MARK: - 边下边播

    private var engineCard: some View {
        card("边下边播", symbol: "play.circle") {
            if HostServerController.torrentExecutableURL() == nil {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("磁力引擎未安装")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("下载 rqbit 后即可边下边播；约 35 MB，完成后自动启用。")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button("安装") {
                        store.dependencyGate.install([.torrentEngine],
                                                     title: "磁力引擎",
                                                     store: store)
                    }
                    .controlSize(.small)
                }
                Divider().opacity(0.35)
            }
            toggleRow("播放时暂停其它下载",
                      detail: "正在看的那条独占带宽与连接数，其它任务自动让路。",
                      isOn: $preferences.pauseOthersWhilePlaying)

            Divider().opacity(0.35)

            toggleRow("离开播放页时清理已完成任务",
                      detail: "多数人想留一会儿再删，默认关闭；开着会立即释放文件。",
                      isOn: $preferences.purgeFinishedOnClose)

            Divider().opacity(0.35)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("同时下载上限")
                        .font(.system(size: 11.5))
                    Text("只约束「下载中但没在播放」的任务；正在看的片不会被暂停。")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Stepper(value: $preferences.maxConcurrent, in: 0...5) {
                    Text(preferences.maxConcurrent == 0 ? "不限" : "\(preferences.maxConcurrent) 个")
                        .font(.system(size: 11.5, design: .rounded))
                        .frame(minWidth: 48, alignment: .trailing)
                }
                .fixedSize()
            }

            Divider().opacity(0.35)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("全局限速")
                        .font(.system(size: 11.5))
                    Text("所有磁力任务共用一个上限，正在播放的那条也受限；0 表示不限。")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Menu {
                    ForEach(TorrentSpeedSettings.presets, id: \.self) { mbps in
                        Button(TorrentSpeedSettings.title(mbps)) {
                            preferences.globalLimitMBps = mbps
                        }
                    }
                } label: {
                    Text(TorrentSpeedSettings.title(preferences.globalLimitMBps))
                        .font(.system(size: 11.5, design: .rounded))
                        .frame(minWidth: 66, alignment: .trailing)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            note("弱网下把上限压到 1–2 个，起播最稳；带宽充足时留「不限」即可。")
        }
    }

    // MARK: - 空间与清理

    private var storageCard: some View {
        card("空间与清理", symbol: "externaldrive") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("下载目录上限")
                        .font(.system(size: 11.5))
                    Text("超出后按「最久没播」的顺序删除已完成的种子，播放中的永远保留。")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Stepper(value: $preferences.cacheLimitGB, in: 0...500, step: 5) {
                    Text(preferences.cacheLimitGB == 0 ? "不限" : "\(preferences.cacheLimitGB) GB")
                        .font(.system(size: 11.5, design: .rounded))
                        .frame(minWidth: 56, alignment: .trailing)
                }
                .fixedSize()
            }

            Divider().opacity(0.35)

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("闲置清理")
                        .font(.system(size: 11.5))
                    Text("超过这个天数没再播放的已完成任务，会和文件一起收走。")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Stepper(value: $preferences.idleCleanupDays, in: 0...365) {
                    Text(preferences.idleCleanupDays == 0 ? "永不清理" : "\(preferences.idleCleanupDays) 天")
                        .font(.system(size: 11.5, design: .rounded))
                        .frame(minWidth: 56, alignment: .trailing)
                }
                .fixedSize()
            }

            HStack(spacing: 9) {
                Button("清理已完成") {
                    tasks.clearFinished()
                }
                .controlSize(.small)
                .disabled(!tasks.items.contains { $0.finished && !tasks.isPlaying($0) })

                Button("打开下载目录") {
                    if let dir = engine?.downloadsDirectory {
                        NSWorkspace.shared.open(dir)
                    }
                }
                .controlSize(.small)
                .disabled(engine == nil)
                .help(engine == nil ? "打开过一次下载中心后，引擎才会启动" : "在访达中查看种子下载的文件")

                Spacer(minLength: 0)
            }
            .padding(.top, 2)

            note("自动回收只针对下载中心默认目录，每小时最多扫一次；自定义 / 图库磁盘位置的文件不会被自动删除。只删「已完成、不在播放」的文件。")
        }
    }

    // MARK: - 搜索与排序

    private var searchCard: some View {
        card("搜索与排序", symbol: "magnifyingglass") {
            HStack(spacing: 12) {
                Text("默认排序")
                    .font(.system(size: 11.5))
                Spacer(minLength: 8)
                Picker("", selection: $preferences.preference) {
                    ForEach(TorrentSortPreference.allCases, id: \.self) { preference in
                        Text(preference.title).tag(preference)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
            }

            Divider().opacity(0.35)

            toggleRow("中字优先",
                      detail: "同分时带中文字幕的排在前面，省掉一次点开再退出的试错。",
                      isOn: $preferences.chineseSubFirst)

            note("排序只影响搜索结果的先后，不会过滤掉任何一条；筛选条件在搜索页里单独调。")
        }
    }

    // MARK: - 搜索源

    private var sourcesCard: some View {
        card("搜索源", symbol: "globe") {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "building.columns")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(TorrentSearchService.internetArchiveName)
                            .font(.system(size: 11.5, weight: .medium))
                        Text("公共领域影视片库 · 内置")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("内置")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }

                ForEach(preferences.customSources) { source in
                    HStack(spacing: 10) {
                        Toggle("", isOn: enabledBinding(for: source))
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .labelsHidden()
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(source.name)
                                    .font(.system(size: 11.5, weight: .medium))
                                Text(source.resolvedKind.shortTitle)
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(source.resolvedKind == .torznab
                                                     ? LumaBrand.violet : Color.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                            Text(source.searchURLTemplate)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Button {
                            editingSource = source
                        } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("编辑")

                        Button {
                            preferences.customSources.removeAll { $0.id == source.id }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .help("删除")
                    }
                }

                if let editing = editingSource {
                    // 源编辑器直接长在卡片里：不弹窗、不遮挡，窄窗口也不会被裁掉。
                    TorrentSourceEditor(source: editing,
                                        onSave: { save($0) },
                                        onCancel: {
                                            withAnimation(.easeOut(duration: 0.16)) {
                                                editingSource = nil
                                            }
                                        })
                        .transition(.opacity.combined(with: .move(edge: .top)))
                } else {
                    HStack {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                editingSource = TorrentSourceConfig(
                                    name: "",
                                    searchURLTemplate: "https://example.com/search?q={query}")
                            }
                        } label: {
                            Label("添加自定义源…", systemImage: "plus")
                        }
                        .controlSize(.small)
                        Spacer()
                    }
                    .padding(.top, 2)
                }
            }

            DisclosureGroup("自定义源返回格式", isExpanded: $showSourceFormat) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("JSON 接口：搜索地址里用 {query} 表示关键词。返回 JSON 数组，元素字段：")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Text("{ \"title\": \"…\", \"magnet\": \"magnet:?xt=…\", \"torrent\": \"https://…/a.torrent\", \"sizeBytes\": 123, \"seeders\": 12, \"leechers\": 3, \"publishedAt\": \"2024-01-01T00:00:00Z\" }")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text("Torznab（Prowlarr / Jackett）：填聚合器的 Torznab 地址，App 直接解析 RSS。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Prowlarr：http://127.0.0.1:9696/1/api?apikey={apikey}&t=search&q={query}")
                        Text("Jackett：http://127.0.0.1:9117/api/v2.0/indexers/all/results/torznab/api?apikey={apikey}&t=search&q={query}")
                    }
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text("只接受 http(s)；单源 8 秒超时、8 MB 上限，失败只影响这一个源。App 与主机服务共用同一份源配置。")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                .padding(.top, 6)
            }
            .font(.system(size: 11))
            .tint(Color.secondary)
        }
    }

    // MARK: - 下一站

    private var roadmapCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(LumaBrand.violet)
                Text("下一站：一个入口，搜遍所有资源")
                    .font(.system(size: 13, weight: .semibold))
                Text("规划中")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(LumaBrand.violet)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(LumaBrand.violet.opacity(0.12), in: Capsule())
                Spacer()
            }

            Text("影视源、磁力、网盘会收进同一个搜索框：一次输入，按来源分组；搜到就能直接起播或加入片单。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                roadmapTile("magnifyingglass.circle", "统一搜索", "一个框搜影视源 / 磁力 / 网盘")
                roadmapTile("line.3.horizontal.decrease.circle", "智能筛选", "分辨率、编码、中字、体积一次筛")
                roadmapTile("text.badge.plus", "一处收纳", "搜到即加入片单或下载队列")
            }

            HStack(spacing: 9) {
                Button {
                    TorrentTaskStore.shared.open(in: store, tab: .search)
                } label: {
                    Label("先去磁力搜索试试", systemImage: "arrow.up.right")
                }
                .controlSize(.small)
                Text("现在可搜：内置公共领域片库 + 你自己添加的 JSON 源。")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LumaBrand.violet.opacity(0.055))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(LumaBrand.violet.opacity(0.18),
                              style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
        }
    }

    private func roadmapTile(_ symbol: String, _ title: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(LumaBrand.violet)
            Text(title)
                .font(.system(size: 11, weight: .medium))
            Text(caption)
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.035),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - 读数与工具

    private var cacheLimitText: String {
        preferences.cacheLimitGB == 0 ? "不限" : "\(preferences.cacheLimitGB) GB"
    }

    private var enabledSourceCount: Int {
        1 + preferences.customSources.filter(\.enabled).count
    }

    /// 只有引擎在跑、任务列表已经读过、且文件确实落在下载中心默认目录时才给占用读数。
    private var cacheUsage: (used: Int64, limit: Int64, ratio: Double)? {
        guard engine != nil, !tasks.items.isEmpty, tasks.limitBytes > 0,
              TorrentDestinationSettings.mode == .center else { return nil }
        let limit = tasks.limitBytes
        let used = tasks.totalBytes
        return (used, limit, min(1, Double(used) / Double(limit)))
    }

    private func metric(_ title: String, _ value: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
            VStack(alignment: .leading, spacing: 0) {
                Text(value)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(title)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func toggleRow(_ title: String,
                           detail: String,
                           isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11.5))
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func card<Content: View>(_ title: String,
                                     symbol: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            content()
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.accentColor.opacity(0.025))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
        }
        .shadow(color: .black.opacity(0.03), radius: 6, y: 2)
    }

    private func enabledBinding(for source: TorrentSourceConfig) -> Binding<Bool> {
        Binding(
            get: { preferences.customSources.first { $0.id == source.id }?.enabled ?? source.enabled },
            set: { value in
                var list = preferences.customSources
                if let index = list.firstIndex(where: { $0.id == source.id }) {
                    list[index].enabled = value
                    preferences.customSources = list
                }
            }
        )
    }

    private func save(_ source: TorrentSourceConfig) {
        var list = preferences.customSources
        if let index = list.firstIndex(where: { $0.id == source.id }) {
            list[index] = source
        } else {
            list.append(source)
        }
        preferences.customSources = list
        editingSource = nil
    }

    private static func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, value), countStyle: .file)
    }
}

/// 自定义源编辑器：形态（JSON / Torznab）+ 名称 + 搜索地址模板 + API Key + 启用。
private struct TorrentSourceEditor: View {
    let original: TorrentSourceConfig
    var onSave: (TorrentSourceConfig) -> Void
    var onCancel: () -> Void

    @State private var name: String
    @State private var template: String
    @State private var enabled: Bool
    @State private var kind: TorrentSourceKind
    @State private var apiKey: String

    private static let jsonPlaceholder = "https://example.com/search?q={query}"
    private static let torznabPlaceholder =
        "http://127.0.0.1:9696/1/api?apikey={apikey}&t=search&q={query}"
    private static let magnetPlaceholder = "https://clm18.vip"

    init(source: TorrentSourceConfig,
         onSave: @escaping (TorrentSourceConfig) -> Void,
         onCancel: @escaping () -> Void) {
        original = source
        self.onSave = onSave
        self.onCancel = onCancel
        _name = State(initialValue: source.name)
        _template = State(initialValue: source.searchURLTemplate)
        _enabled = State(initialValue: source.enabled)
        _kind = State(initialValue: source.resolvedKind)
        _apiKey = State(initialValue: source.apiKey ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(original.name.isEmpty ? "添加搜索源" : "编辑搜索源")
                .font(.system(size: 14, weight: .semibold))

            VStack(alignment: .leading, spacing: 5) {
                Text("形态")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Picker("", selection: $kind) {
                    ForEach(TorrentSourceKind.allCases, id: \.self) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 320, alignment: .leading)
            }

            field("名称", text: $name, placeholder: "我的源")
            field("搜索地址模板", text: $template, placeholder: placeholder)

            if kind == .torznab {
                field("API Key（可选）", text: $apiKey, placeholder: "Prowlarr / Jackett 的 API Key")
            }

            Toggle("启用", isOn: $enabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.system(size: 11.5))

            Text(kind == .torznab
                 ? "填 Prowlarr 或 Jackett 的 Torznab 地址，用 {query} 表示关键词；API Key 可以写在地址里，也可以填在下面。"
                 : kind == .magnetSite
                 ? "填磁力站首页地址（如 https://clm18.vip）。会按站点结构抓搜索结果与详情页里的磁力，站点改版时需要重新适配。"
                 : "返回 JSON 数组，字段：title / magnet / torrent / sizeBytes / seeders / leechers / publishedAt。")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button("取消") { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
                    onSave(TorrentSourceConfig(id: original.id,
                                               name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                               searchURLTemplate: template.trimmingCharacters(in: .whitespacesAndNewlines),
                                               enabled: enabled,
                                               kind: kind,
                                               apiKey: key.isEmpty ? nil : key))
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(0.03))
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.accentColor.opacity(0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 0.8)
        }
        .onChange(of: kind) { _, newValue in
            let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == Self.jsonPlaceholder
                || trimmed == Self.torznabPlaceholder || trimmed == Self.magnetPlaceholder {
                switch newValue {
                case .torznab: template = Self.torznabPlaceholder
                case .magnetSite: template = Self.magnetPlaceholder
                case .json: template = Self.jsonPlaceholder
                }
            }
        }
    }

    private var placeholder: String {
        switch kind {
        case .torznab: return Self.torznabPlaceholder
        case .magnetSite: return Self.magnetPlaceholder
        case .json: return Self.jsonPlaceholder
        }
    }

    private var isValid: Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTemplate = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, !trimmedTemplate.isEmpty else { return false }
        // 网页磁力站填的是首页地址，不需要 {query} 占位。
        if kind != .magnetSite, !trimmedTemplate.contains("{query}") { return false }
        let probe = trimmedTemplate.replacingOccurrences(of: "{query}", with: "test")
        guard let scheme = URL(string: probe)?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    private func field(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))
        }
    }
}