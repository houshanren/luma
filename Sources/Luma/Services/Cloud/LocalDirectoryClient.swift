import Foundation
import UniformTypeIdentifiers
import LumaSourceKit

/// 本机目录的只读访问：与网盘共用一套 `CloudEntry`，但读写都走 `FileManager`。
/// 目录根由 `CloudMount.baseURL` 给出，`containerID` 是相对这一根的路径（根目录为空串）。
///
/// 目录列举使用 POSIX `opendir` / `readdir` 而非 `FileManager.contentsOfDirectory`，
/// 原因是后者会在进程内缓存 TCC（完全磁盘访问）授权状态：用户在「系统设置」里勾选后，
/// `FileManager` 感知不到，重试多少次都返回 EPERM。POSIX API 直接走内核 syscall，授权后立即生效。
enum LocalDirectoryClient {

    /// 把相对路径拼到根目录下，并拒绝任何跳出根目录的路径（`..` 逃逸）。
    static func resolve(root: String, relativePath: String) -> URL? {
        let rootURL = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
        let trimmed = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let target = trimmed.isEmpty
            ? rootURL
            : rootURL.appendingPathComponent(trimmed).standardizedFileURL
        let rootPath = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        guard target.path == rootURL.path || target.path.hasPrefix(rootPath) else { return nil }
        return target
    }

    /// 读一层目录。排序规则与网盘一致：目录在前，同类按名称自然排序。
    ///
    /// 微信本机目录额外做三件事（只作用于 `xwechat_files` / `com.tencent.xinWeChat`）：
    /// 1. 按文件头识别伪装成 `.dat` 的图片 / 视频，明文文件直接进入媒体链路；
    /// 2. 把同一张图的 `_h` / `.dat` / `_t` 三个版本折叠成一条，优先原图；
    /// 3. 展示翻译：隐藏噪声目录、会话 hash 换成短标识（`WeChatDirectoryLayout`）。
    static func list(root: String, relativePath: String) throws -> [CloudEntry] {
        guard let directory = resolve(root: root, relativePath: relativePath) else {
            throw CloudOAuthError.api("本地目录路径无效")
        }

        let dirPath = directory.path
        guard let dir = opendir(dirPath) else {
            let err = errno
            if err == EACCES || err == EPERM {
                throw CloudOAuthError.api("没有读取该目录的权限，请在「系统设置 › 隐私与安全性 › 完全磁盘访问」里允许拾光")
            }
            throw CloudOAuthError.api("无法打开目录（错误码 \(err)）")
        }
        defer { closedir(dir) }

        let isWeChat = WeChatDirectoryLayout.isWeChat(root: root)
        var drafts: [Draft] = []

        while let raw = readdir(dir) {
            let name = withUnsafePointer(to: raw.pointee.d_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: 1024) {
                    String(cString: $0)
                }
            }
            if name == "." || name == ".." || name.hasPrefix(".") { continue }

            let fullPath = dirPath + "/" + name
            var st = stat()
            guard lstat(fullPath, &st) == 0 else { continue }

            let isDirectory = (st.st_mode & S_IFMT) == S_IFDIR
            let entryPath = Self.relativePath(for: URL(fileURLWithPath: fullPath), root: root)
            let modifiedAt = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))

            if isDirectory {
                // 微信缓存里的 `Thumb` 是聊天图片的明文缩略图，不能按通用缩略图目录跳过。
                let isWeChatThumb = isWeChat && name.lowercased() == "thumb"
                if CloudScanner.shouldSkipFolder(name), !isWeChatThumb { continue }
                drafts.append(Draft(entry: CloudEntry(path: entryPath,
                                                      name: name,
                                                      isDirectory: true,
                                                      size: Int64(st.st_size),
                                                      modifiedAt: modifiedAt,
                                                      contentType: nil),
                                    originalName: name,
                                    sniff: nil))
                continue
            }

            var contentType = UTType(filenameExtension: (name as NSString).pathExtension)?.preferredMIMEType
            var sniff: LocalMediaSniff?
            if isWeChat, LocalMediaSniffer.shouldSniff(name: name, contentType: contentType) {
                sniff = LocalMediaSniffer.detect(fullPath: fullPath)
                if let sniff { contentType = sniff.mimeType }
            }
            drafts.append(Draft(entry: CloudEntry(path: entryPath,
                                                  name: name,
                                                  isDirectory: false,
                                                  size: Int64(st.st_size),
                                                  modifiedAt: modifiedAt,
                                                  contentType: contentType),
                                originalName: name,
                                sniff: sniff))
        }

        if isWeChat {
            drafts = Self.collapseWeChatVariants(drafts)
            drafts = drafts.map { draft in
                guard let sniff = draft.sniff else { return draft }
                // `_t` / `_h` 是微信的内部版本后缀，不进入用户可读的文件名。
                let base = (draft.originalName as NSString).deletingPathExtension
                let stripped = (base.hasSuffix("_t") || base.hasSuffix("_h")) ? String(base.dropLast(2)) : base
                return Draft(entry: draft.entry.renamed(stripped + "." + sniff.fileExtension),
                             originalName: draft.originalName,
                             sniff: sniff)
            }
        }

        let entries = WeChatDirectoryLayout.decorate(drafts.map(\.entry),
                                                     root: root,
                                                     relativePath: relativePath)
        return entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// 目录列举的中间态：保留原始文件名，供 `_t` / `_h` 折叠与改名使用。
    private struct Draft {
        let entry: CloudEntry
        let originalName: String
        let sniff: LocalMediaSniff?
    }

    /// 微信同一张图最多存三份：`NAME_h.dat`（原图）、`NAME.dat`（标准）、`NAME_t.dat`（缩略图）。
    /// 只保留可读版本里优先级最高的一条；整组都不可读（加密）时直接不展示。
    /// 视频同理：`NAME.mp4` 与 `NAME_thumb.jpg` 同时存在时，封面不再单独占一个格子。
    private static func collapseWeChatVariants(_ drafts: [Draft]) -> [Draft] {
        var dropped: Set<Int> = []

        var groups: [String: [Int]] = [:]
        for (index, draft) in drafts.enumerated() {
            guard let variant = datVariant(of: draft.originalName) else { continue }
            groups[variant.base, default: []].append(index)
        }
        for indexes in groups.values {
            let readable = indexes.filter { isMediaContentType(drafts[$0].entry.contentType) }
            guard !readable.isEmpty else {
                // 全部是加密文件：它们本来也进不了网格，不必再参与扫描与索引。
                dropped.formUnion(indexes)
                continue
            }
            if let best = readable.min(by: { datRank(drafts[$0].originalName) < datRank(drafts[$1].originalName) }) {
                dropped.formUnion(indexes.filter { $0 != best })
            }
        }

        // 视频封面：同目录有同名视频时不再单独展示（网格会为视频自己出封面）。
        var videoBases: Set<String> = []
        for draft in drafts where !draft.entry.isDirectory {
            let lower = draft.originalName.lowercased()
            for ext in [".mp4", ".mov", ".m4v"] where lower.hasSuffix(ext) {
                videoBases.insert(String(draft.originalName.dropLast(ext.count)))
            }
        }
        if !videoBases.isEmpty {
            for (index, draft) in drafts.enumerated() {
                guard draft.originalName.lowercased().hasSuffix("_thumb.jpg") else { continue }
                let base = String(draft.originalName.dropLast("_thumb.jpg".count))
                if videoBases.contains(base) { dropped.insert(index) }
            }
        }

        guard !dropped.isEmpty else { return drafts }
        return drafts.enumerated().filter { !dropped.contains($0.offset) }.map(\.element)
    }

    /// 只识别微信的 `.dat` 版本命名：`xxx.dat` / `xxx_h.dat` / `xxx_t.dat`。
    private static func datVariant(of name: String) -> (base: String, rank: Int)? {
        guard name.lowercased().hasSuffix(".dat") else { return nil }
        let base = (name as NSString).deletingPathExtension
        if base.hasSuffix("_h") { return (String(base.dropLast(2)), 0) }
        if base.hasSuffix("_t") { return (String(base.dropLast(2)), 2) }
        return (base, 1)
    }

    private static func datRank(_ name: String) -> Int {
        datVariant(of: name)?.rank ?? 1
    }

    private static func isMediaContentType(_ contentType: String?) -> Bool {
        guard let lower = contentType?.lowercased() else { return false }
        return lower.hasPrefix("image/") || lower.hasPrefix("video/")
    }

    /// 测试目录是否可读（用于向导里的权限校验，不产生 entry 开销）。
    /// 与 `list` 一样走 POSIX `opendir`，授权后立即可感知。
    static func isReadable(_ path: String) -> Bool {
        guard let dir = opendir(path) else { return false }
        closedir(dir)
        return true
    }

    /// 文件 URL 相对根目录的路径，作为索引与收藏的稳定键。
    static func relativePath(for url: URL, root: String) -> String {
        let rootURL = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
        let rootPath = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(rootPath) else { return url.lastPathComponent }
        return String(path.dropFirst(rootPath.count))
    }
}
