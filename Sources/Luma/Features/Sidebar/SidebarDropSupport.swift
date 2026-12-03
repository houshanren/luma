import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 侧边栏拖拽排序

/// 「固定」分区的拖动数据：拾光 / 系统图库 / 网盘共用同一种拖拽类型。
func pinnedDragProviderForSidebar(_ item: PinnedSidebarItem) -> NSItemProvider {
    let provider = NSItemProvider()
    provider.registerDataRepresentation(forTypeIdentifier: pinnedSidebarDragType.identifier,
                                        visibility: .ownProcess) { completion in
        completion(Data(item.id.utf8), nil)
        return nil
    }
    return provider
}

/// 「固定」分区的拖拽排序：只接受固定项自身的拖拽，照片拖拽仍交给相簿 / 文件夹处理。
func loadPinnedDragID(from info: DropInfo, completion: @escaping (String) -> Void) -> Bool {
    guard let provider = info.itemProviders(for: [pinnedSidebarDragType]).first else {
        return false
    }
    provider.loadDataRepresentation(forTypeIdentifier: pinnedSidebarDragType.identifier) { data, _ in
        guard let data, let raw = String(data: data, encoding: .utf8) else { return }
        DispatchQueue.main.async {
            completion(raw)
        }
    }
    return true
}

struct PinnedReorderDropDelegate: DropDelegate {
    let target: PinnedSidebarItem
    let store: LibraryStore

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [pinnedSidebarDragType])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        loadPinnedDragID(from: info) { id in
            store.movePinned(id: id, before: target.id)
        }
    }
}

/// 拖到「固定」列表末尾：移到最后一位。
struct PinnedEndDropDelegate: DropDelegate {
    let store: LibraryStore

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [pinnedSidebarDragType])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        loadPinnedDragID(from: info) { id in
            store.movePinnedToEnd(id: id)
        }
    }
}

/// 网络资源的拖动数据：只带源 id，顺序落盘在源列表里。
func catalogSourceDragProvider(_ id: UUID) -> NSItemProvider {
    let provider = NSItemProvider()
    provider.registerDataRepresentation(forTypeIdentifier: catalogSourceDragType.identifier,
                                        visibility: .ownProcess) { completion in
        completion(Data(id.uuidString.utf8), nil)
        return nil
    }
    return provider
}

private func loadCatalogSourceDragID(from info: DropInfo,
                                     completion: @escaping (UUID) -> Void) -> Bool {
    guard let provider = info.itemProviders(for: [catalogSourceDragType]).first else {
        return false
    }
    provider.loadDataRepresentation(forTypeIdentifier: catalogSourceDragType.identifier) { data, _ in
        guard let data, let raw = String(data: data, encoding: .utf8),
              let id = UUID(uuidString: raw) else { return }
        DispatchQueue.main.async {
            completion(id)
        }
    }
    return true
}

struct CatalogSourceReorderDropDelegate: DropDelegate {
    let target: UUID
    let catalog: CatalogBrowserModel
    var onTargeted: (Bool) -> Void = { _ in }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [catalogSourceDragType])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropEntered(info: DropInfo) {
        onTargeted(true)
    }

    func dropExited(info: DropInfo) {
        onTargeted(false)
    }

    func performDrop(info: DropInfo) -> Bool {
        onTargeted(false)
        return loadCatalogSourceDragID(from: info) { id in
            withAnimation(.easeOut(duration: 0.16)) {
                catalog.moveSource(id, before: target)
            }
        }
    }
}

/// 拖到网络资源列表末尾：移到最后一位。
struct CatalogSourceEndDropDelegate: DropDelegate {
    let catalog: CatalogBrowserModel

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [catalogSourceDragType])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        loadCatalogSourceDragID(from: info) { id in
            withAnimation(.easeOut(duration: 0.16)) {
                catalog.moveSourceToEnd(id)
            }
        }
    }
}

// MARK: - 网络电视源拖拽排序

/// 电视源的拖动数据：只带源 id，顺序由电视库的 position 决定。
func tvSourceDragProvider(_ id: UUID) -> NSItemProvider {
    let provider = NSItemProvider()
    provider.registerDataRepresentation(forTypeIdentifier: tvSourceDragType.identifier,
                                        visibility: .ownProcess) { completion in
        completion(Data(id.uuidString.utf8), nil)
        return nil
    }
    return provider
}

private func loadTVSourceDragID(from info: DropInfo,
                                completion: @escaping @MainActor (UUID) -> Void) -> Bool {
    guard let provider = info.itemProviders(for: [tvSourceDragType]).first else {
        return false
    }
    provider.loadDataRepresentation(forTypeIdentifier: tvSourceDragType.identifier) { data, _ in
        guard let data, let raw = String(data: data, encoding: .utf8),
              let id = UUID(uuidString: raw) else { return }
        Task { @MainActor in
            completion(id)
        }
    }
    return true
}

struct TVSourceReorderDropDelegate: DropDelegate {
    let target: UUID
    let tv: IPTVBrowserModel
    var onTargeted: (Bool) -> Void = { _ in }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [tvSourceDragType])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropEntered(info: DropInfo) {
        onTargeted(true)
    }

    func dropExited(info: DropInfo) {
        onTargeted(false)
    }

    func performDrop(info: DropInfo) -> Bool {
        onTargeted(false)
        return loadTVSourceDragID(from: info) { id in
            withAnimation(.easeOut(duration: 0.16)) {
                tv.movePlaylist(id, before: target)
            }
        }
    }
}

/// 拖到电视源列表末尾：移到最后一位。
struct TVSourceEndDropDelegate: DropDelegate {
    let tv: IPTVBrowserModel

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [tvSourceDragType])
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        loadTVSourceDragID(from: info) { id in
            withAnimation(.easeOut(duration: 0.16)) {
                tv.movePlaylistToEnd(id)
            }
        }
    }
}

// MARK: - 相簿封面

struct AlbumCoverView: View {
    @Environment(LibraryStore.self) private var store
    @Environment(CloudBrowserModel.self) private var cloud
    @Environment(AppSettings.self) private var settings
    let album: Album

    private var coverPhoto: PhotoItem? {
        if let coverID = album.coverPhotoID, album.photoIDs.contains(coverID),
           let cover = store.photo(id: coverID) {
            return cover
        }
        guard let first = album.photoIDs.first else { return nil }
        return store.photo(id: first)
    }

    var body: some View {
        Group {
            if let coverPhoto {
                PhotoThumbnailView(photo: coverPhoto, purpose: .cover(LumaMetrics.sidebarCoverSize))
            } else {
                RoundedRectangle(cornerRadius: LumaMetrics.sidebarCoverRadius, style: .continuous)
                    .fill(Color.secondary.opacity(0.14))
                    .overlay {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: LumaMetrics.sidebarCoverSize, height: LumaMetrics.sidebarCoverSize)
        .clipShape(RoundedRectangle(cornerRadius: LumaMetrics.sidebarCoverRadius, style: .continuous))
    }
}

struct SystemAlbumCoverView: View {
    @Environment(LibraryStore.self) private var store
    let albumID: Int64
    @State private var photo: PhotoItem?
    @State private var loadedAlbumID: Int64?

    var body: some View {
        Group {
            if let photo {
                PhotoThumbnailView(photo: photo, purpose: .cover(LumaMetrics.sidebarCoverSize))
            } else {
                RoundedRectangle(cornerRadius: LumaMetrics.sidebarCoverRadius, style: .continuous)
                    .fill(Color.secondary.opacity(0.14))
                    .overlay {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: LumaMetrics.sidebarCoverSize, height: LumaMetrics.sidebarCoverSize)
        .clipShape(RoundedRectangle(cornerRadius: LumaMetrics.sidebarCoverRadius, style: .continuous))
        // 封面在后台查询并按相簿缓存：侧边栏有上百个相簿时，body 里逐行查库会直接卡住滚动。
        // 索引就绪也要重取一次：索引建好前成员还没读出来，封面会是空，不能一直空着。
        .task(id: "\(albumID)#\(store.systemIndexReady)") {
            if loadedAlbumID != albumID { photo = nil }
            let loaded = await store.systemAlbumCover(albumID)
            guard !Task.isCancelled else { return }
            loadedAlbumID = albumID
            photo = loaded
        }
    }
}

/// 侧边栏文件夹封面：取子树第一张照片，没有照片时退回文件夹图标。
struct SystemFolderCoverView: View {
    @Environment(LibraryStore.self) private var store
    let folderID: Int64
    @State private var photo: PhotoItem?
    @State private var loadedFolderID: Int64?

    var body: some View {
        Group {
            if let photo {
                PhotoThumbnailView(photo: photo, purpose: .cover(LumaMetrics.sidebarCoverSize))
            } else {
                RoundedRectangle(cornerRadius: LumaMetrics.sidebarCoverRadius, style: .continuous)
                    .fill(Color.secondary.opacity(0.10))
                    .overlay {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: LumaMetrics.sidebarCoverSize, height: LumaMetrics.sidebarCoverSize)
        .clipShape(RoundedRectangle(cornerRadius: LumaMetrics.sidebarCoverRadius, style: .continuous))
        // 与相簿同一套规则：后台查询 + 按文件夹缓存，索引就绪后重取一次。
        .task(id: "\(folderID)#\(store.systemStructureRevision)#\(store.systemIndexReady)") {
            if loadedFolderID != folderID { photo = nil }
            let loaded = await store.systemFolderCover(folderID)
            guard !Task.isCancelled else { return }
            loadedFolderID = folderID
            photo = loaded
        }
    }
}

/// 拾光本地文件夹封面：走子相簿的封面 / 首张照片，取不到时退回文件夹图标。
struct LocalFolderCoverView: View {
    @Environment(LibraryStore.self) private var store
    let folderID: UUID
    @State private var photo: PhotoItem?

    var body: some View {
        Group {
            if let photo {
                PhotoThumbnailView(photo: photo, purpose: .cover(LumaMetrics.sidebarCoverSize))
            } else {
                RoundedRectangle(cornerRadius: LumaMetrics.sidebarCoverRadius, style: .continuous)
                    .fill(Color.secondary.opacity(0.10))
                    .overlay {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: LumaMetrics.sidebarCoverSize, height: LumaMetrics.sidebarCoverSize)
        .clipShape(RoundedRectangle(cornerRadius: LumaMetrics.sidebarCoverRadius, style: .continuous))
        .task(id: "\(folderID)#\(store.albums.count)#\(store.folders.count)") {
            photo = coverPhoto()
        }
    }

    /// 深度与节点数都设上限：异常目录结构下也不会在渲染时无限递归。
    private func coverPhoto() -> PhotoItem? {
        var albumByFolder: [UUID: Album] = [:]
        for album in store.albums {
            if let folder = album.folderID { albumByFolder[folder] = album }
        }
        var children: [UUID: [UUID]] = [:]
        for folder in store.folders {
            if let parent = folder.parentID { children[parent, default: []].append(folder.id) }
        }
        var pending: [UUID] = [folderID]
        var visited: Set<UUID> = []
        var budget = 64
        while let id = pending.first, budget > 0 {
            pending.removeFirst()
            budget -= 1
            guard visited.insert(id).inserted else { continue }
            if let album = albumByFolder[id] {
                if let coverID = album.coverPhotoID, let cover = store.anyPhoto(id: coverID) {
                    return cover
                }
                if let firstID = album.photoIDs.first, let cover = store.anyPhoto(id: firstID) {
                    return cover
                }
            }
            pending.append(contentsOf: children[id] ?? [])
        }
        return nil
    }
}
