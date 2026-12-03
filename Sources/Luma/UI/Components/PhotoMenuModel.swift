import AppKit

/// 一段照片右键菜单的中立描述。
///
/// 同一份描述喂给两个渲染器：
/// - `PhotoContextMenu`（SwiftUI 网格 / 列表 / 卡片墙）；
/// - `PhotoWallMenu`（自绘墙的 `NSMenu`）。
///
/// 以前两边各写一套，项数、顺序、可用性都在慢慢漂移（影院刮削、压缩、编辑点
/// 只有一边有），改一处忘另一处就会让同一个照片在不同页面菜单不一样。
@MainActor
enum PhotoMenuItem {
    case action(PhotoMenuAction)
    /// 不可点的说明行（「暂无相簿」这类）。
    case note(String)
    case separator
    case submenu(title: String, icon: String?, enabled: Bool, items: [PhotoMenuItem])

    static func item(_ title: String,
                     icon: String? = nil,
                     checked: Bool = false,
                     enabled: Bool = true,
                     destructive: Bool = false,
                     _ run: @escaping () -> Void) -> PhotoMenuItem {
        .action(PhotoMenuAction(title: title,
                                icon: icon,
                                checked: checked,
                                enabled: enabled,
                                destructive: destructive,
                                run: run))
    }
}

@MainActor
struct PhotoMenuAction {
    let title: String
    let icon: String?
    let checked: Bool
    let enabled: Bool
    let destructive: Bool
    let run: () -> Void
}

/// 菜单内容的唯一来源。
@MainActor
enum PhotoMenu {
    static func items(store: LibraryStore,
                      selection: SelectionModel,
                      photo: PhotoItem,
                      ids: Set<UUID>) -> [PhotoMenuItem] {
        var items: [PhotoMenuItem] = []

        func action(_ title: String,
                    icon: String? = nil,
                    checked: Bool = false,
                    enabled: Bool = true,
                    destructive: Bool = false,
                    _ run: @escaping () -> Void) {
            items.append(.item(title, icon: icon, checked: checked, enabled: enabled,
                               destructive: destructive, run))
        }

        func separator() { items.append(.separator) }

        func submenu(_ title: String, icon: String? = nil, enabled: Bool = true,
                     _ build: (inout [PhotoMenuItem]) -> Void) {
            var inner: [PhotoMenuItem] = []
            build(&inner)
            items.append(.submenu(title: title, icon: icon, enabled: enabled, items: inner))
        }

        /// 导出 / 旋转 / 打印等仍以「选区」为入参的方法，先同步一次选区。
        func selectTargets() { selection.ids = ids }

        let multiple = ids.count > 1

        // 助手与端侧识别：只对可写范围有意义。
        action("问 AI…") {
            selectTargets()
            store.askAI("帮我看看选中的 \(ids.count) 项：")
        }
        if !photo.isVideo, !photo.isReadOnly {
            action("AI 识别事件") {
                selectTargets()
                store.startEventTripleScan(photoIDs: ids)
            }
        }
        separator()

        let flags = store.selectionCommonFlags(ids)

        // MARK: 已删除
        if photo.isDeleted {
            action("恢复") { store.restore(ids) }
            action("永久删除…", destructive: true) { store.confirmPermanentDelete(ids) }
            return items
        }

        // MARK: 系统图库
        if photo.isSystem {
            action("打开") { store.openViewer(photo.id) }
            if !photo.isVideo {
                action("查找相似照片") { store.findSimilarPhotos(to: photo.id) }
            }
            if store.canEditNativeOverlay {
                action(flags.allFavorite ? "取消收藏" : "收藏") {
                    store.toggleFavorite(ids: ids)
                }
                action(flags.allHidden ? "取消隐藏" : "隐藏") {
                    store.setHidden(ids, hidden: !flags.allHidden)
                }
                action("添加关键词…") {
                    selectTargets()
                    store.showKeywordManager = true
                }
                if store.canEditMetadataWorkflow {
                    appendMetadataSubmenus(into: &items, store: store, photo: photo, ids: ids)
                }
            }
            if store.canManageSystemAlbums {
                if !store.systemAlbums.isEmpty || !store.systemFolders.isEmpty {
                    submenu("加入相簿", icon: "rectangle.stack.badge.plus") { inner in
                        inner = systemAlbumItems(store: store, ids: ids, parent: nil, movingFrom: nil)
                    }
                }
                if case .systemAlbum(let albumID) = store.sidebarItem {
                    separator()
                    action("移出此相簿") {
                        store.removeSystemPhotos(ids, fromSystemAlbum: albumID)
                    }
                    action("移到最前") {
                        store.moveSystemPhotos(ids, inSystemAlbum: albumID, toTop: true)
                    }
                    action("移到最后") {
                        store.moveSystemPhotos(ids, inSystemAlbum: albumID, toTop: false)
                    }
                    if !store.systemAlbums.isEmpty || !store.systemFolders.isEmpty {
                        submenu("移动到相簿") { inner in
                            inner = systemAlbumItems(store: store, ids: ids,
                                                     parent: nil, movingFrom: albumID)
                        }
                    }
                }
                separator()
                if !photo.isVideo {
                    action("编辑…") { store.openEditor(photo.id) }
                }
                action("修改拍摄信息…") { store.presentSystemMetadataEditor(ids) }
                action("新建相簿并加入所选…") { store.presentNewSystemAlbumWithPhotos(ids) }
                action("移到「照片」的最近删除", destructive: true) { store.confirmDelete(ids) }
            }
            if multiple {
                action("导出所选到文件夹…") {
                    selectTargets()
                    store.presentBatchExport()
                }
            } else {
                action("导出…") { store.export(photo.id) }
            }
            action("在访达中显示") { store.revealInFinder(ids: ids) }
            if !photo.isVideo {
                action("设为桌面背景") { store.setAsDesktopBackground(photo.id) }
            }
            separator()
            action("导入到我的图库") {
                selectTargets()
                store.importSystemSelectionToLibrary()
            }
            return items
        }

        // MARK: 网盘
        if photo.isCloud {
            action("打开") { store.openViewer(photo.id) }
            if !photo.isVideo {
                action("查找相似照片") { store.findSimilarPhotos(to: photo.id) }
            }
            action(flags.allFavorite ? "取消收藏" : "收藏") {
                store.toggleFavorite(ids: ids)
            }
            if photo.isVideo {
                separator()
                appendCinemaSubmenu(into: &items, store: store, photo: photo, ids: ids)
            }
            action("添加关键词…") {
                selectTargets()
                store.showKeywordManager = true
            }
            if store.isCurrentCloudWritable {
                action("重命名…") { store.requestCloudRename(photo.id) }
            }
            if multiple {
                action("导出所选到文件夹…") {
                    selectTargets()
                    store.presentBatchExport()
                }
            } else {
                action("导出…") { store.export(photo.id) }
            }
            action("幻灯片播放") {
                selectTargets()
                store.presentSlideshow()
            }
            if !photo.isVideo {
                action("设为桌面背景") { store.setAsDesktopBackground(photo.id) }
            }
            action("打印…") {
                selectTargets()
                store.printCommand()
            }
            if store.isCurrentCloudSMB {
                action("在访达中显示") { store.revealInFinder(ids: ids) }
            }
            separator()
            action("复制文件地址") {
                Task {
                    guard let url = await store.cloudStream(for: photo)?.url else { return }
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
            if store.isCurrentCloudWritable {
                separator()
                action("从云端删除…", destructive: true) { store.confirmDeleteCloud(ids) }
            }
            return items
        }

        // MARK: 本地图库
        action("打开") { store.openViewer(photo.id) }
        if !photo.isVideo {
            action("查找相似照片") { store.findSimilarPhotos(to: photo.id) }
        }
        action(flags.allFavorite ? "取消收藏" : "收藏") {
            store.toggleFavorite(ids: ids)
        }
        if photo.isVideo {
            separator()
            appendCinemaSubmenu(into: &items, store: store, photo: photo, ids: ids)
        }
        submenu("添加到相簿", icon: "rectangle.stack.badge.plus") { inner in
            inner = localAlbumItems(store: store, ids: ids, parent: nil)
            if store.albums.isEmpty, store.folders.isEmpty {
                inner = [.note("暂无相簿")]
            } else {
                inner.append(.separator)
            }
            inner.append(.item("新建相簿…") { store.showNewAlbumSheet = true })
        }
        if let albumID = store.currentAlbumID {
            if store.currentAlbumCoverID == photo.id {
                action("恢复自动封面") { store.setAlbumCover(nil, for: albumID) }
            } else {
                action("设为相册封面") { store.setAlbumCover(photo.id, for: albumID) }
            }
        }
        action(flags.allHidden ? "取消隐藏" : "隐藏") {
            store.setHidden(ids, hidden: !flags.allHidden)
        }
        action("添加关键词…") {
            selectTargets()
            store.showKeywordManager = true
        }
        if store.canEditMetadataWorkflow {
            appendMetadataSubmenus(into: &items, store: store, photo: photo, ids: ids)
        }
        if !photo.isVideo {
            action("压缩…") { store.presentCompression(for: ids) }
            if PhotoCompressor.hasBackup(for: photo) {
                action("还原压缩前的原图") { store.revertCompression(photo.id) }
            }
        }
        if multiple {
            action("导出所选到文件夹…") {
                selectTargets()
                store.presentBatchExport()
            }
        }
        if !photo.isReadOnly {
            action("批量更改…") {
                selectTargets()
                store.presentBatchChange()
            }
        }
        separator()
        if photo.isVideo, !photo.isCloud, !photo.isSystem {
            // C2：视频编辑最小集（裁剪头尾 / 静音 / 封面 / 导出副本），不修改原片。
            action("视频编辑…") { store.presentVideoEditor(photo.id) }
        }
        if photo.isLivePhoto, !photo.isVideo, !photo.isCloud, !photo.isSystem {
            // C3：实况编辑最小集（关键帧 / 静音 / 裁剪前 3 秒），只导出副本。
            action("实况编辑…") { store.presentLiveEditor(photo.id) }
        }
        if !photo.isVideo {
            action("编辑…") { store.openEditor(photo.id) }
            if photo.hasEdits {
                action("复制编辑点") { store.copyEdits(photo.id) }
            }
            if store.copiedEditRecipe != nil {
                action("粘贴编辑点") { store.pasteEdits(photo.id) }
            }
            submenu("旋转", icon: "rotate.right") { inner in
                inner = [
                    .item("向右旋转") {
                        selectTargets()
                        store.rotateCommand(clockwise: true)
                    },
                    .item("向左旋转") {
                        selectTargets()
                        store.rotateCommand(clockwise: false)
                    }
                ]
            }
        }
        action("复制照片") {
            selectTargets()
            store.duplicateCommand()
        }
        action("打印…") {
            selectTargets()
            store.printCommand()
        }
        action("幻灯片播放") {
            selectTargets()
            store.presentSlideshow()
        }
        if !multiple {
            action("导出…") { store.export(photo.id) }
        }
        action("在访达中显示") { store.revealInFinder(ids: ids) }
        if !photo.isVideo {
            action("设为桌面背景") { store.setAsDesktopBackground(photo.id) }
        }
        separator()
        action("删除", destructive: true) { store.confirmDelete(ids) }
        return items
    }

    // MARK: - 子菜单内容

    /// 评分 / 旗标 / 色标：系统图库写入拾光叠加数据，本地图库写入自己的元数据。
    private static func appendMetadataSubmenus(into items: inout [PhotoMenuItem],
                                              store: LibraryStore,
                                              photo: PhotoItem,
                                              ids: Set<UUID>) {
        var ratings: [PhotoMenuItem] = [
            .item("无评分", icon: photo.starRating == 0 ? "checkmark" : nil,
                  checked: photo.starRating == 0) {
                store.setRating(0, ids: ids)
            },
            .separator
        ]
        for value in 1...5 {
            let current = photo.starRating == value
            ratings.append(.item("\(value) 星", icon: current ? "checkmark" : "star.fill",
                                 checked: current) {
                store.setRating(value, ids: ids)
            })
        }
        items.append(.submenu(title: "评分", icon: "star", enabled: true, items: ratings))

        let flags = PhotoFlag.allCases.map { flag in
            let current = photo.pickFlag == flag
            return PhotoMenuItem.item(flag.title, icon: current ? "checkmark" : flag.icon,
                                      checked: current) {
                store.setFlag(flag, ids: ids)
            }
        }
        items.append(.submenu(title: "旗标", icon: "flag", enabled: true, items: flags))

        let labels = PhotoColorLabel.allCases.map { label in
            let current = photo.labelColor == label
            return PhotoMenuItem.item(label.title, icon: current ? "checkmark" : "circle.fill",
                                      checked: current) {
                store.setColorLabel(label, ids: ids)
            }
        }
        items.append(.submenu(title: "色标", icon: "tag", enabled: true, items: labels))
    }

    /// 本地相簿树：文件夹先于相簿，名称按本地排序，与侧边栏一致。
    private static func localAlbumItems(store: LibraryStore,
                                        ids: Set<UUID>,
                                        parent: UUID?) -> [PhotoMenuItem] {
        var result: [PhotoMenuItem] = []
        for folder in store.childFolders(of: parent) {
            let children = localAlbumItems(store: store, ids: ids, parent: folder.id)
            result.append(.submenu(title: folder.name, icon: "folder", enabled: true,
                                   items: children.isEmpty ? [.note("空文件夹")] : children))
        }
        for album in store.albums(in: parent) {
            result.append(.item(album.name) { store.addToAlbum(album.id, photoIDs: ids) })
        }
        if parent == nil, result.isEmpty {
            return []
        }
        return result
    }

    /// 系统图库的相簿树：与侧边栏同一棵树、同一排序。
    /// `movingFrom` 非空表示「移动到相簿」：从该相簿移出再加到所选相簿。
    private static func systemAlbumItems(store: LibraryStore,
                                         ids: Set<UUID>,
                                         parent: Int64?,
                                         movingFrom: Int64?) -> [PhotoMenuItem] {
        let entries = store.systemChildren(of: parent).filter { entry in
            guard case .folder(let folder) = entry else { return true }
            return !store.systemChildren(of: folder.id).isEmpty
        }
        guard !entries.isEmpty else { return [.note("没有可用的相簿")] }
        var result: [PhotoMenuItem] = []
        for entry in entries {
            switch entry {
            case .folder(let folder):
                let children = systemAlbumItems(store: store, ids: ids,
                                                parent: folder.id, movingFrom: movingFrom)
                result.append(.submenu(title: folder.name, icon: "folder",
                                       enabled: true, items: children))
            case .album(let album):
                if let source = movingFrom {
                    result.append(.item(album.name, enabled: album.id != source) {
                        store.moveSystemPhotos(ids, fromSystemAlbum: source, toSystemAlbum: album.id)
                    })
                } else {
                    result.append(.item(album.name) {
                        store.addSystemPhotos(ids, toSystemAlbum: album.id)
                    })
                }
            }
        }
        return result
    }

    /// 影院：手动匹配、刮削、收藏与加入清单。
    private static func appendCinemaSubmenu(into items: inout [PhotoMenuItem],
                                            store: LibraryStore,
                                            photo: PhotoItem,
                                            ids: Set<UUID>) {
        let targets = store.photos(forIDs: ids).filter { $0.isVideo }
        guard !targets.isEmpty else { return }
        let entries = targets.compactMap { store.cinemaEntry(for: $0) }
        let allFavorite = targets.allSatisfy { store.cinemaUserState(for: $0.id).favorite }

        var inner: [PhotoMenuItem] = [
            .item(targets.count == 1 ? "手动匹配…" : "手动匹配所选…（\(targets.count)）") {
                store.cinemaQuickMatch = CinemaQuickMatchRequest(photos: targets)
            },
            .item(entries.isEmpty ? "刮削所选（\(targets.count)）"
                                  : "重新刮削所选（\(targets.count)）") {
                Task { await store.scrapeCinemaPhotos(targets) }
            },
            .separator,
            .item(allFavorite ? "取消影院收藏" : "加入影院收藏") {
                store.setCinemaFavorite(!allFavorite, ids: Set(targets.map(\.id)))
            }
        ]
        if store.cinemaLists.isEmpty {
            inner.append(.note("还没有影院清单"))
        } else {
            let lists = store.cinemaLists.map { list in
                PhotoMenuItem.item(list.name) {
                    for photo in targets {
                        store.addToCinemaList(list.id, entryID: photo.id)
                    }
                }
            }
            inner.append(.submenu(title: "加入影院清单", icon: "list.bullet",
                                  enabled: true, items: lists))
        }
        inner.append(.separator)
        inner.append(.item("在影院中查看") {
            if let mountID = photo.cloudMountID {
                store.navigate(to: .cloudCinema(mountID))
            } else {
                store.navigate(to: .cinema)
            }
        })
        items.append(.submenu(title: "影院", icon: "film", enabled: true, items: inner))
    }
}