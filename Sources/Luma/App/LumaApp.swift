import SwiftUI
import AppKit
import Darwin
import LumaSourceKit

@main
struct LumaApp: App {
    @NSApplicationDelegateAdaptor(LumaAppDelegate.self) private var appDelegate
    @State private var store: LibraryStore
    /// 主机 /v1 服务：开关打开时监听端口，供 iPhone / iPad / Android / Windows 连入。
    @State private var hostServer: HostServerController
    @State private var settings = AppSettings.shared
    /// 照片网格组件（LumaUI）的宿主：组件不依赖 Store / 设置，由这里统一桥接。
    @State private var gridBridge: LibraryPhotoGridBridge
    /// 侧边栏可见性：菜单与工具栏按钮共用，收起后仍能重新打开。
    @StateObject private var sidebarChrome = SidebarChrome()
    /// 多图库聚合读数：图库总览页与窗口标题共用同一份数据。
    @StateObject private var libraryAggregate = LibraryAggregateModel()
    /// 菜单栏「关于拾光」走独立品牌窗口，与设置里的关于共用同一套动效。
    @Environment(\.openWindow) private var openWindow
    /// 星图资料库路径（空 = 未加载）：菜单项与「星图」入口都看它。
    @AppStorage(AtlasCatalogPaths.defaultsKey) private var atlasCatalogPath = ""
    /// 模块开关随当前图库保存：关掉的模块不再出现在「接入…」菜单里。
    private var cloudModule: Bool { settings.moduleCloud }
    private var localModule: Bool { settings.moduleLocal }
    private var catalogModule: Bool { settings.moduleCatalog }
    private var televisionModule: Bool { settings.moduleTelevision }
    private var cinemaModule: Bool { settings.moduleCinema }

    init() {
        // 统一屏蔽 SIGPIPE：写入已关闭的 socket / 子进程 stdin 时只应返回 EPIPE，
        // 不能让系统把整个 App 直接杀掉（表现为启动约 1 秒后静默退出，日志无崩溃记录）。
        signal(SIGPIPE, SIG_IGN)
        // 数据层日志出口：Persistence 不依赖 App，由组合根把 Diagnostics 注入进去。
        PersistenceLog.sink = { Diagnostics.record($0) }
        // 源解析层（LumaSourceKit）的宿主出口：日志、站点名词典与站点级键值都留在 App，
        // 解析层本身只依赖 Foundation 与领域模型，iOS 端不注入时自动降级。
        SourceBridge.logHandler = { Diagnostics.record($0) }
        SourceBridge.actressNames = { CatalogNameDictionary.payload.actresses }
        SourceBridge.studioNames = { CatalogNameDictionary.payload.studios }
        SourceBridge.codeMakers = { CatalogNameDictionary.codeMakers }
        SourceBridge.prewarmNames = { CatalogNameDictionary.prewarm() }
        SourceBridge.readValue = { CatalogStore.data(forKey: $0) }
        SourceBridge.writeValue = { CatalogStore.set($1, forKey: $0) }
        // 领域层的模型资源定位：Domain 不依赖模型安装目录，由组合根注入解析器。
        // 已安装模型目录优先于 App 包，因此标签 / 词表升级要在启动时同步到该目录。
        ModelRegistry.syncBundledTagAssetsIfNeeded()
        PhotoTagCatalog.resourceResolver = { LumaModelResources.file($0) }
        // 回忆影片的取图出口：功能 target 不依赖 ImageLoader，由组合根注入。
        MemoryFrameLoader.load = { photo, maxPixel in
            ImageLoader.displayImage(for: photo, maxPixel: maxPixel)
        }
        // 人物头像取图出口：组件只认注册表，解码与「按 ID 查库」留在这里。
        PersonAvatarRegistry.cachedProvider = { request in
            PersonAvatarLoader.cached(request)
        }
        // 组合根：各域 model 与长生命周期 service 先在这里建好，再交给 Store 转发。
        let environment = AppEnvironment()
        let store = LibraryStore(environment: environment)
        store.userInteraction = AppKitLibraryUserInteraction()
        // 缩略图组件（LumaUI）不依赖 Store：把原取图管线原样注入，缓存 / 解码 / 取消逻辑不变。
        ThumbnailLoaderRegistry.load = { [weak store] photo, purpose, itemIndex, onQuick in
            guard let store else { return nil }
            return await PhotoThumbnailLoader.load(photo: photo,
                                                  purpose: purpose,
                                                  itemIndex: itemIndex,
                                                  store: store,
                                                  onQuick: onQuick)
        }
        // 停手后的空闲预热：只解小图写缓存，走独立的预取闸门（不与可见格子抢槽位）。
        ThumbnailPreheatRegistry.preheat = { photos, maxPixel in
            ImageLoader.prefetchGridQuick(for: photos, maxPixel: maxPixel)
        }
        PersonAvatarRegistry.loadProvider = { [weak store] request in
            guard let store else { return nil }
            return await PersonAvatarLoader.load(request, store: store)
        }
        _store = State(wrappedValue: store)
        // 设置页与启动路径共用同一个实例，开关状态才有一致的来源。
        let hostServer = HostServerController.shared
        _hostServer = State(wrappedValue: hostServer)
        // 网格组件只认 PhotoGridHost：桥接一次，整棵视图树共用同一份。
        _gridBridge = State(wrappedValue: LibraryPhotoGridBridge(store: store,
                                                                      settings: AppSettings.shared,
                                                                      selection: store.selectionModel))
        // 菜单栏常驻：主机状态、开关、配对码都在这里。图标是否存在由
        // 「设置 › 多端访问 › 菜单栏图标」决定（默认仅运行时显示）。
        HostMenuBarPanelController.shared.install(store: store)
        // 本地模型上次已经装好并开着：启动时把本机服务拉起来，再把地址 / 模型名接进助手配置。
        // 放在 App 初始化里而不是某个设置页：用户没打开设置也要能直接用。
        Task { @MainActor in
            await LocalLLMRuntime.shared.refresh()
            store.applyLocalModelConfigIfReady()
        }
        // 主机 /v1：默认关闭，开关打开时在启动后监听端口。
        Task { @MainActor in
            hostServer.startIfEnabled(store: store)
        }
        // 网盘投递：下完的视频自动上传到选定网盘；没开开关时每 20 秒只是空转一次。
        TorrentDeliveryCenter.shared.start(store: store)
        // 源批量体检：只有设了 LUMA_SOURCE_AUDIT 才启动。
        SourceAuditHarness.startIfRequested()
        // 真播放基准：只有设了 LUMA_PLAY_BENCH 才启动。
        PlaybackBenchHarness.startIfRequested()
    }

    private var favoriteCommandTitle: String {
        store.currentIsFavorite ? "取消个人收藏" : "标记为个人收藏"
    }

    private var hideCommandTitle: String {
        let ids = store.commandTargetIDs
        let allHidden = !ids.isEmpty && ids.allSatisfy { store.photo(id: $0)?.isHidden == true }
        return allHidden ? "取消隐藏" : "隐藏"
    }

    private var canEditCommand: Bool {
        store.commandTargetIDs.contains { id in
            guard let photo = store.anyPhoto(id: id), !photo.isVideo else { return false }
            if photo.isSystem { return store.canWriteSystemLibrary }
            return !photo.isReadOnly
        }
    }

    private var canRotateCommand: Bool {
        store.commandTargetIDs.contains { id in
            guard let photo = store.photo(id: id) else { return false }
            return !photo.isVideo && !photo.isReadOnly
        }
    }

    private var canEditMetadataCommand: Bool {
        !store.commandTargetIDs.isEmpty && store.canEditMetadataWorkflow
    }

    /// 「导出视频…」只在当前目标里含视频时可用。
    private var canExportVideoCommand: Bool {
        !store.commandTargetIDs.isEmpty
            && store.commandTargetIDs.contains { store.anyPhoto(id: $0)?.isVideo == true }
    }

    private static func videoSpeedLabel(_ value: Double) -> String {
        String(format: "%g×", value)
    }

    var body: some Scene {
        // 单窗口：不再允许新建第二个主窗口；关掉主窗口即退出（见 LumaAppDelegate）。
        Window("拾光", id: "main") {
            RootView()
                .environment(store)
                .environment(store.chrome)
                .environment(settings)
                .environment(gridBridge.host)
                .environment(store.selectionModel)
                .environment(store.viewerModel)
                .environment(store.cloudModel)
                .environment(store.catalogModel)
                .environment(store.tvModel)
                .environment(AtlasStore.shared)
                .environmentObject(sidebarChrome)
                .environmentObject(libraryAggregate)
                .frame(minWidth: 1080, minHeight: 660)
                .background(MainWindowBridgeRegistrar())
        }
        .defaultSize(width: LumaAppDelegate.preferredWindowSize.width,
                     height: LumaAppDelegate.preferredWindowSize.height)
        // 窗口尺寸只由用户与状态恢复决定：默认的 `.automatic` 会让窗口跟着内容理想尺寸走，
        // 换到理想尺寸很小的页面（例如影院：内容全在 overlay 里）时窗口会被拽回最小尺寸。
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unified)
        .commands {
            appCommandGroups
            photoCommandMenu
            videoCommandMenu
            viewCommandGroup
        }

        Window("导入", id: "import") {
            ImportSheetView()
                .environment(store)
                .environment(settings)
                .environment(store.selectionModel)
                .environment(store.viewerModel)
                .environment(store.cloudModel)
                .tint(settings.accentColor)
                .accentColor(settings.accentColor)
        }
        .defaultSize(width: 900, height: 640)
        .windowResizability(.contentMinSize)

        // 图库选择器是独立小窗口（对齐系统「照片」的选取图库）：
        // 打开期间主窗口整窗隐藏（含窗口框架），选定或取消后由 RootView 恢复。
        Window("选取图库", id: "libraryPicker") {
            LibraryPickerView()
                .environment(store)
                .tint(settings.accentColor)
                .accentColor(settings.accentColor)
        }
        .windowResizability(.contentSize)

        // 关于：系统默认面板太素，这里换成带「光之河」动效的品牌窗口。
        Window("关于拾光", id: "about") {
            AboutWindowView()
                .environment(settings)
        }
        .defaultSize(width: 520, height: 500)
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)

        // 助手自己的设置窗口：系统设置只负责接入与启用，行为配置都在这里。
        Window("助手设置", id: "ai-settings") {
            AIAssistantSettingsWindow()
                .environment(store)
                .environment(settings)
                .environment(store.selectionModel)
                .environment(store.viewerModel)
                .environment(store.cloudModel)
                // 独立窗口不会继承主窗口的配色；跟着 App 的「外观」走，浅色 / 深色 / 跟随系统一致。
                .preferredColorScheme(settings.appearance.colorScheme)
        }
        .defaultSize(width: 940, height: 680)
        .windowResizability(.contentMinSize)

        Settings {
            SettingsView()
                .environment(store)
                .environment(settings)
                .environment(store.selectionModel)
                .environment(store.viewerModel)
                .environment(store.cloudModel)
        }
    }
}


// MARK: - 菜单命令

extension LumaApp {
    /// 应用级命令：关于、撤销 / 重做、新建、导入、接入、导出与选择全部。
    @CommandsBuilder
    var appCommandGroups: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于拾光") {
                openWindow(id: "about")
            }
        }
        CommandGroup(replacing: .undoRedo) {
            Button(store.undoActionName.map { "撤销\($0)" } ?? "撤销") {
                store.performUndoCommand()
            }
            .keyboardShortcut("z", modifiers: [.command])

            Button(store.redoActionName.map { "重做\($0)" } ?? "重做") {
                store.performRedoCommand()
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .newItem) {
            Button("新建相簿") {
                // 原生「照片」图库下写回系统相簿，其它范围照旧建拾光相簿。
                store.presentNewAlbumCommand()
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("新建智能相簿…") {
                store.presentSmartAlbumEditor()
            }
            .keyboardShortcut("n", modifiers: [.command, .option, .shift])
        }
        CommandGroup(after: .newItem) {
            Button(store.isImporting ? "查看导入…" : "导入照片…") {
                store.presentImportPanel()
            }
            .keyboardShortcut("i", modifiers: [.command])

            Button("从「照片」导入…") {
                store.presentPhotoPicker()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(store.isNativeContainer)

            // 磁力播放：不弹输入框，直接读剪贴板；解析与起播都在后台，主线程不卡。
            Button("播放剪贴板里的磁力链接") {
                TorrentPlayback.shared.playClipboard(in: store)
            }
            .keyboardShortcut("v", modifiers: [.command, .option, .shift])

            Button("打开磁力链接…") {
                TorrentPlayback.shared.presentOpen(in: store)
            }
            .keyboardShortcut("m", modifiers: [.command, .option])

            Button("磁力任务") {
                TorrentTaskStore.shared.open(in: store)
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])

            Button("新建图库…") {
                store.beginNewLibraryFlow()
            }
            .keyboardShortcut("n", modifiers: [.command, .option])

            // 接入：统一收进二级菜单，按「图库 / 存储 / 资源 / 影院 / 电视」列出来源。
            Menu("接入") {
                Button("其他图库…") {
                    store.presentLibraryContainerPanel()
                }
                .keyboardShortcut("o", modifiers: [.command])

                if cloudModule {
                    Button("网络存储…") {
                        store.presentCloudWizard()
                    }
                }

                // 本地存储：与网络存储共用挂载通道，但归「本地存储」模块开关管。
                if localModule {
                    Button("本地目录…") {
                        store.presentCloudWizard(flow: .localDirectory)
                    }
                }

                if catalogModule {
                    Button("网络资源…") {
                        store.presentCatalogWizard()
                    }
                }

                // 网络影院：独立于「网络存储 › 影院」，打开的是聚合影视源的跨源海报墙。
                if cinemaModule {
                    Button("网络影院…") {
                        store.navigate(to: .networkCinema)
                        store.presentCatalogWizard(domain: .networkCinema)
                    }
                }

                // 网络电视：先打开开关，再进接入面板（默认不接入任何源，可粘贴 M3U 或导入文件）。
                if televisionModule {
                    Button("网络电视…") {
                        store.tvModel.setEnabled(true)
                        store.tvModel.showWizard = true
                    }
                }
            }

            Button("切换图库…") {
                store.presentLibraryPicker()
            }
            .keyboardShortcut("o", modifiers: [.command, .option])

            Button("断开当前图库…") {
                guard let url = LibraryPaths.containerLibraryURL else { return }
                store.confirmDisconnectLibrary(
                    path: url.path,
                    name: url.deletingPathExtension().lastPathComponent)
            }
            .disabled(!store.hasContainerLibrary)
            .help("退出当前图库并回到「创建或打开图库」；图库文件与照片保留")

            Button("在「照片」中打开图库") {
                store.openContainerInPhotos()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(!store.hasContainerLibrary)

            Button("重新读取「照片」图库") {
                store.reloadSystemLibrary()
            }
            .disabled(store.systemLibraryPath == nil)

            Button(store.currentSystemScopeImportTitle) {
                store.importCurrentSystemScopeToLibrary()
            }
            .disabled(!store.canImportCurrentSystemScope || store.isNativeContainer)

            Button("导出所选…") {
                store.presentBatchExport()
            }
            .keyboardShortcut("e", modifiers: [.command])
            .disabled(!store.commandPolicy.isEnabled(.exportSelection))

            Button("压缩所选…") {
                store.presentCompression(for: store.selection)
            }
            .keyboardShortcut("k", modifiers: [.command, .shift])
            .disabled(!store.commandPolicy.isEnabled(.compressSelection))

            Button("选择全部") {
                store.selectAll()
            }
            .keyboardShortcut("a", modifiers: [.command, .option])
            .disabled(store.visibleCount == 0)

            Divider()

            // 星图资料库不随安装包内置：在「文件 › 星图」里手动选一份 catalog.sqlite，入口才会出现。
            Menu("星图") {
                Button(atlasCatalogPath.isEmpty ? "加载星图资料库…" : "更换星图资料库…") {
                    AtlasCatalogLibrary.shared.presentPicker()
                    guard AtlasCatalogLibrary.shared.isLoaded else { return }
                    AtlasStore.shared.reload()
                    store.navigate(to: .atlas)
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                if !atlasCatalogPath.isEmpty {
                    Button("在访达中显示资料库") {
                        AtlasCatalogLibrary.shared.revealInFinder()
                    }
                    Button("卸载星图资料库") {
                        AtlasCatalogLibrary.shared.unload()
                        AtlasStore.shared.reload()
                        if store.sidebarItem == .atlas {
                            store.navigate(to: .library)
                        }
                    }
                }
            }
        }
    }

    /// 「照片」菜单：浏览、编辑、整理、导出与删除。
    @CommandsBuilder
    var photoCommandMenu: some Commands {
        CommandMenu("照片") {
            Button(store.navigationParent.map { "返回「\($0.title)」" } ?? "返回上一级") {
                store.navigateUp()
            }
            .keyboardShortcut("[", modifiers: [.command])
            .disabled(!store.canNavigateUp)

            Divider()

            Button("打开所选") {
                if let id = store.commandTargetIDs.first {
                    store.openViewer(id)
                }
            }
            .disabled(store.commandTargetIDs.isEmpty)

            // 内容条目：网络影院详情打开时，命令菜单与详情页共用同一份 CommandPolicy。
            if let entry = store.networkCinemaDetail {
                Divider()
                Button(store.catalog.isFavorite(sourceID: entry.source.id, itemID: entry.item.id)
                       ? "从稍后看移除"
                       : "加入稍后看") {
                    store.toggleNetworkCinemaWatchlist()
                }
                .disabled(!store.commandPolicy.isEnabled(.watchlist))
                Button("打开影视源站点") {
                    store.openNetworkCinemaSourceSite()
                }
                .disabled(!store.commandPolicy.isEnabled(.openSourceSite))
            }

            Button("编辑…") {
                store.openEditorFromCommand()
            }
            .keyboardShortcut("e", modifiers: [.command, .option])
            .disabled(!canEditCommand)

            Button("复制编辑点") {
                if let id = store.commandTargetIDs.first {
                    store.copyEdits(id)
                }
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(!store.commandTargetIDs.contains { store.photo(id: $0)?.editRecipe != nil })

            Button("粘贴编辑点") {
                if let id = store.commandTargetIDs.first {
                    store.pasteEdits(id)
                }
            }
            .keyboardShortcut("v", modifiers: [.command, .option])
            .disabled(store.copiedEditRecipe == nil
                      || store.commandTargetIDs.isEmpty
                      || store.isReadOnlyScope)

            Button("向右旋转") {
                store.rotateCommand(clockwise: true)
            }
            .keyboardShortcut("r", modifiers: [.command])
            .disabled(!canRotateCommand)

            Button("向左旋转") {
                store.rotateCommand(clockwise: false)
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(!canRotateCommand)

            Divider()

            Button("复制照片") {
                store.duplicateCommand()
            }
            .keyboardShortcut("d", modifiers: [.command])
            .disabled(!store.commandPolicy.isEnabled(.duplicate))

            // 粘贴 Cookie 窗口打开时让出 ⌘V：否则这条菜单项会吞掉按键，
            // Cookie 输入框里无法粘贴。
            if store.catalogModel.cookiePromptSource == nil {
                Button("粘贴") {
                    store.pasteFromPasteboard()
                }
                .keyboardShortcut("v", modifiers: [.command])
                .disabled(!store.commandPolicy.isEnabled(.paste))
            }

            Button("打印…") {
                store.printCommand()
            }
            .keyboardShortcut("p", modifiers: [.command])
            .disabled(!store.commandPolicy.isEnabled(.printSelection))

            Button("设为桌面背景") {
                if let id = store.commandTargetIDs.first {
                    store.setAsDesktopBackground(id)
                }
            }
            .disabled(store.commandTargetIDs.first.flatMap { store.anyPhoto(id: $0) }?.isVideo ?? true)

            Button("幻灯片播放") {
                store.presentSlideshow()
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            .disabled(store.visibleCount == 0 || store.editorID != nil || store.showSlideshow)

            Divider()

            Button(favoriteCommandTitle) {
                store.toggleFavoriteCurrent()
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .disabled(!store.commandPolicy.isEnabled(.favorite))

            Button(hideCommandTitle) {
                store.toggleHiddenCommand()
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .disabled(store.commandTargetIDs.isEmpty || (store.isReadOnlyScope && !store.canEditNativeOverlay))

            Button("添加关键词…") {
                if store.selection.isEmpty, let id = store.viewerID {
                    store.selection = [id]
                }
                store.showKeywordManager = true
            }
            .keyboardShortcut("k", modifiers: [.command])
            .disabled(store.commandTargetIDs.isEmpty || (store.isReadOnlyScope && !store.canEditNativeOverlay))

            Menu("评分") {
                Button("无评分") { store.setRatingCurrent(0) }
                    .keyboardShortcut("0", modifiers: [.option])
                Divider()
                ForEach(1...5, id: \.self) { value in
                    Button("\(value) 星") { store.setRatingCurrent(value) }
                        .keyboardShortcut(KeyEquivalent(Character("\(value)")), modifiers: [.option])
                }
            }
            .disabled(!canEditMetadataCommand)

            Menu("旗标") {
                Button("留用") { store.setFlagCurrent(.pick) }
                    .keyboardShortcut("p", modifiers: [.option])
                Button("排除") { store.setFlagCurrent(.reject) }
                    .keyboardShortcut("x", modifiers: [.option])
                Divider()
                Button("清除旗标") { store.setFlagCurrent(.none) }
            }
            .disabled(!canEditMetadataCommand)

            Menu("色标") {
                Button("红色") { store.setColorLabelCurrent(.red) }
                    .keyboardShortcut("6", modifiers: [.option])
                Button("黄色") { store.setColorLabelCurrent(.yellow) }
                    .keyboardShortcut("7", modifiers: [.option])
                Button("绿色") { store.setColorLabelCurrent(.green) }
                    .keyboardShortcut("8", modifiers: [.option])
                Button("蓝色") { store.setColorLabelCurrent(.blue) }
                    .keyboardShortcut("9", modifiers: [.option])
                Divider()
                Button("清除色标") { store.setColorLabelCurrent(.none) }
            }
            .disabled(!canEditMetadataCommand)

            Button("批量更改…") {
                store.presentBatchChange()
            }
            .keyboardShortcut("b", modifiers: [.command, .option])
            .disabled(!store.commandPolicy.isEnabled(.batchChange))

            Divider()

            Button("复制") {
                store.copySelectionToPasteboard()
            }
            .disabled(!store.commandPolicy.isEnabled(.copy))

            Button("在访达中显示") {
                store.revealCommandTargetsInFinder()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(store.commandTargetIDs.isEmpty
                      || (store.isCloudScope && !store.isCurrentCloudSMB))

            Divider()

            Button("移到最近删除") {
                store.confirmDelete(store.commandTargetIDs)
            }
            .disabled(!store.commandPolicy.isEnabled(.deleteToTrash))

            Button("永久删除…") {
                store.confirmPermanentDelete(store.commandTargetIDs)
            }
            .disabled(!store.commandPolicy.isEnabled(.deletePermanently))

            if store.sidebarItem == .trash {
                Button("恢复") {
                    store.restore(store.commandTargetIDs)
                }
                .disabled(store.commandTargetIDs.isEmpty)
            }

            Divider()

            Button("图库体检") {
                if store.isCloudScope {
                    store.setCloudScope(.health)
                } else if store.isSystemScope {
                    store.navigate(to: .systemHealth)
                } else {
                    store.navigate(to: .health)
                }
            }

            Button("值得重看") {
                if store.isCloudScope {
                    store.setCloudScope(.revisit)
                } else {
                    store.navigate(to: store.isSystemScope ? .systemRevisit : .revisit)
                }
            }
        }
    }

    /// 「视频」菜单：播放控制、画面、音轨、字幕与导出。
    @CommandsBuilder
    var videoCommandMenu: some Commands {
        // 视频相关的操作统一收在这里：播放控制、画面调整与文件操作都只针对当前查看器里的视频。
        CommandMenu("视频") {
            Button("播放 / 暂停") {
                store.toggleVideoPlaybackCommand()
            }
            .disabled(!store.canControlVideoPlayback)

            Button("上一个视频") {
                store.viewerStepVideo(-1)
            }
            .keyboardShortcut(.upArrow, modifiers: [.command])
            .disabled(!store.videoCanStepBackward)

            Button("下一个视频") {
                store.viewerStepVideo(1)
            }
            .keyboardShortcut(.downArrow, modifiers: [.command])
            .disabled(!store.videoCanStepForward)

            Divider()

            Button("快退 10 秒") {
                store.seekVideoCommand(by: -10)
            }
            .disabled(!store.canControlVideoPlayback)

            Button("快进 10 秒") {
                store.seekVideoCommand(by: 10)
            }
            .disabled(!store.canControlVideoPlayback)

            Button("上一帧") {
                store.stepVideoFrameCommand(by: -1)
            }
            .disabled(!store.canControlVideoPlayback)

            Button("下一帧") {
                store.stepVideoFrameCommand(by: 1)
            }
            .disabled(!store.canControlVideoPlayback)

            Divider()

            Menu("播放速度") {
                ForEach([0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0], id: \.self) { value in
                    Button {
                        store.setVideoSpeedCommand(value)
                    } label: {
                        if store.videoSpeed == value {
                            Label(Self.videoSpeedLabel(value), systemImage: "checkmark")
                        } else {
                            Text(Self.videoSpeedLabel(value))
                        }
                    }
                }
            }
            .disabled(!store.canControlVideoPlayback)

            Toggle("循环播放", isOn: Binding(
                get: { store.videoIsLooping },
                set: { _ in store.toggleVideoLoopCommand() }
            ))
            .disabled(!store.canControlVideoPlayback)

            Toggle("填充画面", isOn: Binding(
                get: { store.videoUsesFill },
                set: { _ in store.toggleVideoGravityCommand() }
            ))
            .disabled(!store.canControlVideoPlayback)

            Button("旋转 90°") {
                store.rotateVideoDisplayCommand()
            }
            .disabled(!store.canControlVideoPlayback)

            Toggle("画中画", isOn: Binding(
                get: { store.videoPipActive },
                set: { _ in store.toggleVideoPipCommand() }
            ))
            .disabled(!store.canControlVideoPlayback || !store.videoPipAvailable)

            Divider()

            Toggle("静音", isOn: Binding(
                get: { store.videoIsMuted },
                set: { _ in store.toggleVideoMuteCommand() }
            ))
            .disabled(!store.canControlVideoPlayback)

            Menu("音量") {
                Button("25%") { store.setVideoVolumeCommand(0.25) }
                Button("50%") { store.setVideoVolumeCommand(0.5) }
                Button("100%") { store.setVideoVolumeCommand(1) }
            }
            .disabled(!store.canControlVideoPlayback)

            Menu("音轨") {
                if store.videoAudioChoices.isEmpty {
                    Button("暂无可切换音轨") {}
                        .disabled(true)
                } else {
                    // 菜单式 Toggle：系统自己画勾，自绘 Image 在 NSMenu 里会被丢掉。
                    ForEach(store.videoAudioChoices) { choice in
                        let title = choice.title.isEmpty ? "音轨 \(choice.index + 1)" : choice.title
                        Toggle(isOn: Binding(
                            get: { choice.index == store.videoSelectedAudioIndex },
                            set: { isOn in
                                if isOn { store.selectVideoAudioCommand(choice.index) }
                            }
                        )) {
                            Text(title)
                        }
                    }
                }
            }
            .disabled(!store.canControlVideoPlayback)

            Menu("字幕") {
                Button("载入字幕文件…") {
                    store.pickVideoSubtitleCommand()
                }

                if store.videoHasSubtitle {
                    Button("关闭字幕") {
                        store.clearVideoSubtitleCommand()
                    }
                    Divider()
                    Button("字幕延后 0.5 秒") {
                        store.adjustVideoSubtitleOffsetCommand(by: 0.5)
                    }
                    Button("字幕提前 0.5 秒") {
                        store.adjustVideoSubtitleOffsetCommand(by: -0.5)
                    }
                    Button("重置偏移") {
                        store.resetVideoSubtitleOffsetCommand()
                    }
                }

                if !store.videoLegibleOptions.isEmpty {
                    Divider()
                    ForEach(store.videoLegibleOptions.indices, id: \.self) { index in
                        let option = store.videoLegibleOptions[index]
                        Button {
                            store.selectVideoLegibleCommand(option)
                        } label: {
                            if store.isVideoLegibleSelected(option) {
                                Label(option.displayName, systemImage: "checkmark")
                            } else {
                                Text(option.displayName)
                            }
                        }
                    }
                    if store.videoHasEmbeddedSubtitle {
                        Button("关闭内嵌字幕") {
                            store.selectVideoLegibleCommand(nil)
                        }
                    }
                }
            }
            .disabled(!store.canControlVideoPlayback)

            Divider()

            Button("保存当前帧…") {
                store.saveVideoFrameCommand()
            }
            .disabled(!store.canControlVideoPlayback)

            Button("全屏播放") {
                store.toggleVideoFullScreenCommand()
            }
            .disabled(!store.canControlVideoPlayback)

            Divider()

            Button("导出视频…") {
                store.presentBatchExport()
            }
            .disabled(!canExportVideoCommand)

            Button("在访达中显示") {
                store.revealCommandTargetsInFinder()
            }
            .disabled(store.commandTargetIDs.isEmpty
                      || (store.isCloudScope && !store.isCurrentCloudSMB))
        }
    }

    /// 显示 / 分组 / 排序 / 元数据 / 缩放等视图命令。
    @CommandsBuilder
    var viewCommandGroup: some Commands {
        CommandGroup(after: .toolbar) {
            Button("搜索") {
                store.focusSearchField()
            }
            .keyboardShortcut("f", modifiers: [.command])

            Button("键盘快捷键…") {
                store.showShortcutHelp = true
            }
            .keyboardShortcut("/", modifiers: [.command])

            Button(store.aiSurfaceMode == .hidden ? "智能助手" : "收起智能助手") {
                store.toggleAIInspector()
            }
            .keyboardShortcut("j", modifiers: [.command])

            Button("智能助手浮窗…") {
                store.expandAISurface()
            }
            .keyboardShortcut("j", modifiers: [.command, .shift])

            Button("智能助手叠放…") {
                store.overlayAISurface()
            }

            Button("智能助手工作台…") {
                store.openAIWorkspacePage()
            }
            .keyboardShortcut("j", modifiers: [.command, .option])

            Button("把助手收进并排侧栏") {
                store.dockAISurface()
            }
            .disabled(store.aiSurfaceMode == .docked || store.aiSurfaceMode == .hidden || store.aiSurfaceMode == .workspace)

            Button("任务中心…") {
                store.showAITaskCenter = true
            }
            .disabled(store.aiTaskRecords.isEmpty)

            Button("智能美化…") {
                store.showBeautyPanel = true
            }
            .disabled(!store.canScanBeauty)

            Divider()

            Picker("分组方式", selection: $store.grouping) {
                ForEach(GridGrouping.allCases) { grouping in
                    Text(grouping.title).tag(grouping)
                }
            }
            .pickerStyle(.inline)
            .disabled(!store.isTimelineScope)

            Divider()

            Menu("排序") {
                ForEach(SortKey.allCases) { key in
                    Button {
                        store.applySort(key)
                    } label: {
                        Label(store.sortKey == key
                              ? "\(key.title) · \(store.sortAscending ? "升序 ↑" : "降序 ↓")"
                              : key.title,
                              systemImage: store.sortKey == key ? "checkmark" : key.icon)
                    }
                }
                Divider()
                Button(store.sortAscending ? "改为降序 ↓" : "改为升序 ↑") {
                    store.sortAscending.toggle()
                }
            }
            .disabled(!store.isGridScopeForCommands)

            Menu("相簿显示方式") {
                ForEach(AlbumDisplayStyle.allCases) { style in
                    Toggle(isOn: Binding(
                        get: { store.albumDisplayStyle == style },
                        set: { isOn in
                            guard isOn else { return }
                            store.albumDisplayStyle = style
                        }
                    )) {
                        Label(style.title, systemImage: style.icon)
                    }
                }
            }
            .disabled(!store.isAlbumOverviewScope)

            Menu("元数据") {
                Toggle("标题", isOn: Bindable(settings).metadata.title)
                Toggle("拍摄日期", isOn: Bindable(settings).metadata.capturedDate)
                Toggle("关键词", isOn: Bindable(settings).metadata.keywords)
                Toggle("已编辑", isOn: Bindable(settings).metadata.edited)
                Toggle("文件类型", isOn: Bindable(settings).metadata.fileType)
                Toggle("个人收藏", isOn: Bindable(settings).metadata.favorite)
                Toggle("位置", isOn: Bindable(settings).metadata.location)
                Toggle("相机", isOn: Bindable(settings).metadata.camera)
                Toggle("分辨率", isOn: Bindable(settings).metadata.resolution)
                Toggle("文件大小", isOn: Bindable(settings).metadata.fileSize)
                Toggle("来源", isOn: Bindable(settings).metadata.source)
                Toggle("视频时长", isOn: Bindable(settings).metadata.duration)
            }

            Divider()

            Button("显示/隐藏信息面板") {
                store.showInfoPanel.toggle()
            }
            .keyboardShortcut("i", modifiers: [.command, .shift])
            .disabled(store.viewerID == nil)

            Toggle("显示底部缩略图", isOn: Bindable(settings).viewerFilmstrip)
                .keyboardShortcut("t", modifiers: [.command, .option])
                .disabled(store.viewerID == nil)

            Button(sidebarChrome.isVisible ? "隐藏边栏" : "显示边栏") {
                sidebarChrome.isVisible.toggle()
            }
            .keyboardShortcut("s", modifiers: [.control, .command])

            Button("放大缩略图") {
                withAnimation { store.zoomStep(1) }
            }
            .keyboardShortcut("=", modifiers: [.command])

            Button("缩小缩略图") {
                withAnimation { store.zoomStep(-1) }
            }
            .keyboardShortcut("-", modifiers: [.command])

            Button("恢复默认缩略图大小") {
                withAnimation { store.resetZoom() }
            }
            .keyboardShortcut("0", modifiers: [.command])
        }
    }
}

// MARK: - 应用生命周期

/// 主窗口的 openWindow 动作：窗口被关掉后 SwiftUI 视图不再存在，
/// 由它在首次出现时把 openWindow 留给 AppDelegate，用于 Dock / 重开时补开主窗口。
@MainActor
final class MainWindowBridge {
    static let shared = MainWindowBridge()
    var open: (() -> Void)?
}

private struct MainWindowBridgeRegistrar: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onAppear {
                MainWindowBridge.shared.open = { openWindow(id: "main") }
            }
    }
}

/// 拾光只保留一个实例、一个主窗口：关掉窗口就是退出应用。
final class LumaAppDelegate: NSObject, NSApplicationDelegate {
    /// 单实例锁：进程活着才持锁，退出时主动释放，避免用进程列表误判「正在退出的旧实例」。
    private static var instanceLockFD: Int32 = -1

    private static func instanceLockURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("Luma", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent(".instance.lock")
    }

    static func acquireInstanceLock() -> Bool {
        if instanceLockFD >= 0 { return true }
        // O_CLOEXEC 必须加：否则 ffmpeg / ffprobe / ollama 等子进程会继承锁 fd，
        // App 退出后锁仍被子进程持有，下一次启动永远被判成“重复启动”而打不开。
        let fd = instanceLockURL().path.withCString { open($0, O_CREAT | O_RDWR | O_CLOEXEC, 0o644) }
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            instanceLockFD = fd
            return true
        }
        close(fd)
        return false
    }

    static func releaseInstanceLock() {
        guard instanceLockFD >= 0 else { return }
        flock(instanceLockFD, LOCK_UN)
        close(instanceLockFD)
        instanceLockFD = -1
    }

    /// 点击 Dock / 再次打开 App 时，如果主窗口已经被关掉（例如助手还在后台跑），重新开一个。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        sender.unhide(nil)
        // 最小化的窗口不会跟着 Dock 点击自己回来：先还原，再判断要不要补开。
        for window in NSApp.windows
        where window.isMiniaturized && window.styleMask.contains(.titled) && !(window is NSPanel) {
            window.deminiaturize(nil)
        }
        if Self.mainWindow() == nil {
            Diagnostics.record("重新打开主窗口：当前没有可见窗口")
            MainWindowBridge.shared.open?()
        }
        sender.activate(ignoringOtherApps: true)
        return true
    }

    /// 被另一个实例激活、或窗口已被关闭时补开主窗口；有窗口则什么都不做。
    ///
    /// 多端访问开着时不再自动补窗：菜单栏面板、审批浮窗与通知都可能让 App 变成活跃，
    /// 这时候把整个图库拽到前台会打断用户，也让后台审批失去了「不打扰」的意义。
    func applicationDidBecomeActive(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            guard Self.mainWindow() == nil else { return }
            let hostOn = MainActor.assumeIsolated {
                HostServerController.shared.isRunning
            }
            guard !hostOn else { return }
            Diagnostics.record("App 已激活但没有可见窗口，补开主窗口")
            MainWindowBridge.shared.open?()
        }
    }

    /// 真正可用的主窗口：关闭 / 整窗隐藏（`orderOut`）之后窗口对象还留在 `NSApp.windows` 里，
    /// 但它们不再属于「有窗口」。以前这里把隐形窗口也算作主窗口，导致 Dock 点击永远
    /// 认为「已经有窗口」而什么都不做，表现就是整个窗口隐藏后再也点不开。
    /// 最小化的窗口按「还在」处理：Dock 点击会先把它还原，不该再开第二个。
    private static func mainWindow() -> NSWindow? {
        NSApp.windows.first {
            ($0.isVisible || $0.isMiniaturized)
                && $0.styleMask.contains(.titled) && !($0 is NSPanel) && $0.sheetParent == nil
        }
    }

    /// 主窗口的默认尺寸：贴着当前屏幕留一点边，首屏能放下更多内容。
    static var preferredWindowSize: CGSize {
        guard let visible = NSScreen.main?.visibleFrame.size else {
            return CGSize(width: 1440, height: 900)
        }
        return CGSize(width: min(1800, max(1360, visible.width - 48)),
                      height: min(1160, max(880, visible.height - 48)))
    }

    /// 已经手动调整过的小窗口会被状态恢复带回来，这里只在明显偏小时放大。
    /// 只允许变大：窗口本来比目标大（换过显示器 / 状态恢复带回大尺寸）时原样保留，
    /// 否则启动时的这次校正会把窗口莫名缩小。
    static func enlargeMainWindowIfNeeded() {
        guard let window = NSApp.windows.first(where: {
            $0.isVisible && $0.styleMask.contains(.titled)
                && !($0 is NSPanel) && $0.sheetParent == nil
        }) else { return }
        guard let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        // 目标尺寸按窗口所在屏幕计算，不能拿 NSScreen.main 去套另一块屏幕。
        let target = CGSize(width: min(1800, max(1360, visible.width - 48)),
                            height: min(1160, max(880, visible.height - 48)))
        let current = window.contentLayoutRect.size
        guard current.width < target.width - 80 || current.height < target.height - 80 else {
            return
        }
        let width = max(current.width, min(target.width, visible.width - 32))
        let height = max(current.height, min(target.height, visible.height - 56))
        guard width > current.width + 1 || height > current.height + 1 else { return }
        window.setContentSize(NSSize(width: width, height: height))
        let frame = window.frame
        window.setFrameOrigin(NSPoint(x: visible.midX - frame.width / 2,
                                      y: visible.midY - frame.height / 2))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 只有「多端访问」在跑（或暂停、令牌保留）时才驻留后台；
        // 没开这个模式就保持原来的单机逻辑：关掉最后一个窗口即彻底退出。
        let hostResident = MainActor.assumeIsolated {
            let host = HostServerController.shared
            return host.isRunning || host.isPaused
        }
        Diagnostics.record("最后一个窗口关闭：hostResident=\(hostResident)")
        return !hostResident
    }

    /// 本地模型服务跟着 Luma 走：退出时停掉 ollama serve，模型文件保留，下次启动自动拉起。
    func applicationWillTerminate(_ notification: Notification) {
        Diagnostics.record("App terminating")
        // 先放掉单实例锁：紧接着重开 App 时新实例能立刻接管，不必等模型服务收尾。
        Self.releaseInstanceLock()
        // 重复启动时被丢掉的是「替身」实例：别人正在用的服务不能顺手关掉。
        let current = ProcessInfo.processInfo.processIdentifier
        let others = Bundle.main.bundleIdentifier.map { bundleID in
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != current }
        } ?? []
        guard others.isEmpty else { return }
        MainActor.assumeIsolated {
            LocalLLMRuntime.shared.shutdown()
            // BT 引擎是子进程：随 App 一起退出，不能留在后台继续占带宽与端口。
            TorrentPlayback.shared.shutdown()
            HostServerController.shared.stopTorrentEngine()
        }
    }

    /// 重复启动（如再次 `open Luma.app`）时激活已有实例并退出，不产生第二份进程。
    ///
    /// 不用 `NSRunningApplication` 判断：它会把正在退出、甚至半终止的旧进程也算作“还在运行”，
    /// 新实例调用 `NSApp.terminate` 后可能卡在「有窗口但没完成启动」的状态，表现为点几次都打不开。
    /// 这里改用 `flock`：进程活着才持锁；退出时在 `applicationWillTerminate` 最前面主动释放，
    /// 因此「刚退出马上重开」会短暂等锁，拿到就继续启动，而不是自我退出。
    func applicationWillFinishLaunching(_ notification: Notification) {
        Diagnostics.record("启动：尝试获取单实例锁")
        var acquired = Self.acquireInstanceLock()
        if !acquired {
            // 前一个实例可能正在退出：最多等 1.5 秒让它释放锁，拿到就正常启动。
            for _ in 0..<30 where !acquired {
                Thread.sleep(forTimeInterval: 0.05)
                acquired = Self.acquireInstanceLock()
            }
        }
        guard !acquired else {
            Diagnostics.record("启动：单实例锁已获取")
            return
        }
        // 锁被占用但没有任何活着的 Luma 实例：可能是子进程继承了旧锁。
        // 这时必须继续启动，不能因为一个残留锁把 App 永久挡在门外。
        let current = ProcessInfo.processInfo.processIdentifier
        let existing = Bundle.main.bundleIdentifier.flatMap { bundleID in
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first { $0.processIdentifier != current && !$0.isTerminated }
        }
        guard let existing else {
            Diagnostics.record("启动：单实例锁被占用但无存活实例，忽略锁继续启动")
            return
        }
        Diagnostics.record("重复启动：激活已有实例 pid=\(existing.processIdentifier)")
        existing.unhide()
        existing.activate(options: [.activateAllWindows])
        NSApp.terminate(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Diagnostics.install()
        Diagnostics.record("启动完成：applicationDidFinishLaunching")
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            if let window = note.object as? NSWindow, !(window is NSPanel), !window.title.isEmpty {
                Diagnostics.record("窗口即将关闭：\(window.title)")
            }
            // 「仅保留菜单栏」模式：最后一个主窗口关掉后把 Dock 图标收掉。
            // 放到下一轮 runloop：此刻窗口还在 NSApp.windows 里且仍标记可见。
            DispatchQueue.main.async {
                MainActor.assumeIsolated { HostDockMode.apply() }
            }
        }
        // 统一凭据只在启动时读一次：把钥匙串授权框收在一次，登录 Cookie / 网盘 / AI
        // 后续读写都走内存缓存，不再在保存登录态时单独弹框。
        LumaKeychainVault.warmUp()
        // 上次退出时窗口可能被拖小了；启动时统一拉回「默认大尺寸」。
        // 窗口由 SwiftUI 创建与还原，稍后再校正一次，避免被状态恢复覆盖。
        DispatchQueue.main.async { Self.enlargeMainWindowIfNeeded() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { Self.enlargeMainWindowIfNeeded() }
        // 文本框里兼容 Windows 的 Ctrl+C / Ctrl+V 粘贴习惯。
        ControlKeyTextShortcuts.install()
        // 空闲时预热 ffmpeg 的杜比视界运行时，把 Vulkan 初始化挪出「点开视频」的等待。
        FFmpegPrewarm.schedule()
        // 桌面小组件（D1）：启动后、回到前台时、以及每 20 分钟刷新一次快照。
        WidgetFeedScheduler.start()
        // 星图词典（上万条女优 / 片商）首次读库、建索引要一两秒：
        // 启动时放后台预热，之后打开详情页或人物页不再阻塞主线程。
        Task.detached(priority: .utility) {
            CatalogNameParser.prewarm()
        }
        guard let path = ProcessInfo.processInfo.environment["LUMA_SNAPSHOT"] else { return }
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let view = window.contentView else {
                try? Data("no-window".utf8).write(to: URL(fileURLWithPath: path + ".marker"))
                return
            }
            if let image = CGWindowListCreateImage(.null,
                                                   .optionIncludingWindow,
                                                   CGWindowID(window.windowNumber),
                                                   [.boundsIgnoreFraming, .bestResolution]) {
                let rep = NSBitmapImageRep(cgImage: image)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: path))
                }
            }
            // 退路：直接渲染内容视图，不依赖屏幕录制权限。
            if !FileManager.default.fileExists(atPath: path),
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]) {
                    try? data.write(to: URL(fileURLWithPath: path))
                }
            }
            try? Data("captured".utf8).write(to: URL(fileURLWithPath: path + ".marker"))
        }
    }
}
