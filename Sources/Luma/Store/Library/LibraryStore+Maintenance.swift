import Foundation

import CoreLocation
import UniformTypeIdentifiers

extension LibraryStore {
    // MARK: - 缓存

    /// 退出前把所有登记过的后台任务一次收掉。
    /// 之前任务字段散在各模型里，退出时没法穷举；现在每个模型都持有同一个任务中心，
    /// 这里点名即可，漏掉某一类任务的情况不会再出现。
    func cancelAllBackgroundTasks() {
        tasks.cancelAll()
        viewerModel.tasks.cancelAll()
        cloudModel.tasks.cancelAll()
        catalogModel.tasks.cancelAll()
        tvModel.tasks.cancelAll()
        networkCinemaModel.tasks.cancelAll()
    }

    /// 目录总体积：纯文件系统遍历，故意做成 nonisolated，
    /// 让资源页这类「打开就要读数」的地方可以丢到后台算，不卡主线程。
    nonisolated static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: url,
                                             includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { continue }
            total += Int64(size)
        }
        return total
    }

    /// 画廊容器里拾光旁挂数据的体积；`container` 为空（当前不是系统图库）时为 0。
    nonisolated static func sidecarSize(in container: URL?) -> Int64 {
        guard let container else { return 0 }
        let fm = FileManager.default
        return LibraryPaths.sidecarArtifacts(in: container).reduce(Int64(0)) { total, url in
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return total }
            if !isDirectory.boolValue {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return total + Int64(size)
            }
            guard let enumerator = fm.enumerator(at: url,
                                                 includingPropertiesForKeys: [.fileSizeKey]) else { return total }
            var sum = total
            for case let file as URL in enumerator {
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                sum += Int64(size)
            }
            return sum
        }
    }

    /// 缩略图缓存动辄几万个文件，遍历必须在后台做；
    /// 之前在主线程扫，打开设置页 / 资源页会卡上几百毫秒。
    func cloudThumbnailCacheSize() async -> Int64 {
        await Task.detached(priority: .utility) {
            Self.directorySize(at: LibraryPaths.cloudThumbs)
        }.value
    }

    /// 先删磁盘、删完再清内存索引，避免「索引清空了、文件还在」被重新算回体积。
    /// 有文件删不掉时如实报错，不假装清理成功。
    func clearCloudThumbnailCache() async {
        let cleared = await Self.removeAllChildren(of: LibraryPaths.cloudThumbs)
        cloudDirectoryCache.removeAll()
        ImageLoader.clearMemoryCaches()
        showToast(cleared ? "已清理网盘缩略图缓存" : "部分网盘缩略图未能删除")
    }

    func systemThumbnailCacheSize() async -> Int64 {
        await Task.detached(priority: .utility) {
            Self.directorySize(at: LibraryPaths.systemThumbs)
        }.value
    }

    func clearSystemThumbnailCache() async {
        let cleared = await Self.removeAllChildren(of: LibraryPaths.systemThumbs)
        ImageLoader.clearMemoryCaches()
        showToast(cleared ? "已清理系统图库缩略图缓存" : "部分系统图库缩略图未能删除")
    }

    /// 清空目录内容（保留目录本身）。目录不存在视为已清空。
    private nonisolated static func removeAllChildren(of url: URL) async -> Bool {
        await Task.detached(priority: .utility) { () -> Bool in
            let fm = FileManager.default
            guard let entries = try? fm.contentsOfDirectory(at: url,
                                                            includingPropertiesForKeys: nil) else {
                return !fm.fileExists(atPath: url.path)
            }
            var ok = true
            for entry in entries {
                do {
                    try fm.removeItem(at: entry)
                } catch {
                    ok = false
                }
            }
            return ok
        }.value
    }

    // MARK: - 系统图库旁挂数据

    /// 当前打开的图库就是官方「照片」图库时，拾光写进该图库包内的数据体积。
    func systemLibrarySidecarSize() -> Int64 {
        guard isNativeContainer else { return 0 }
        return Self.sidecarSize(in: LibraryPaths.containerLibraryURL)
    }

    /// 销毁拾光写进当前系统图库容器的全部旁挂数据，并把这个系统图库重新载入。
    /// 只删拾光自己的数据库 / 索引 / 缩略图 / 缓存；Apple 的 `Photos.sqlite`、`originals`、
    /// `resources/derivatives`、`resources/renders` 一律不动。
    func destroySystemLibrarySidecar() {
        guard let container = LibraryPaths.containerLibraryURL, isNativeContainer else {
            showToast("当前打开的不是系统「照片」图库")
            return
        }
        // 先让正在进行的扫描 / 索引写入作废，避免删完又被后台任务写回来。
        systemLoadToken &+= 1
        tasks.cancel(.systemAnalysis)
        // 关掉 SQLite 连接后再删文件，否则 WAL 里的内容会继续写进已删除的 inode。
        flushMetadata()
        metadataStore = nil
        let fm = FileManager.default
        for url in LibraryPaths.sidecarArtifacts(in: container) {
            try? fm.removeItem(at: url)
        }
        tasks.cancel(.libraryIndex)
        libraryIndexComplete = true
        metadataStore = try? MetadataStore(url: LibraryPaths.metadataFile)
        resetFaceClusterState()
        let data = metadataStore?.loadLibrary() ?? LibraryData()
        photos = data.photos
        albums = data.albums
        folders = data.folders
        loadSmartAlbums()
        loadPinnedItems()
        loadAnalysisIndex()
        resetCloudStateForLibrarySwitch()
        resetSystemLibraryState()
        systemLibraryPath = container.path
        systemLibraryName = container.deletingPathExtension().lastPathComponent
        metadataStore?.setSetting("system_library_path", container.path)
        reloadPerLibraryState()
        ImageLoader.clearMemoryCaches()
        loadSystemLibrary(at: container, informOnFailure: true)
        navigate(to: .systemLibrary)
        showToast("已销毁拾光在该系统图库写入的全部数据")
    }

    // MARK: - Toast

    /// 提示条状态由 `ChromeModel` 承载，这里保留 Store 侧入口，调用点不用改。
    func showToast(_ message: String) {
        chrome.showToast(message)
    }
}
