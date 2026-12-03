import Combine
import Foundation

/// 轻量更新检查：读取 GitHub Releases 最新版本，不引入 Sparkle 等第三方依赖。
/// 只读取版本信息与安装包地址；下载、替换与重启由 `UpdateInstaller` 完成。
struct UpdateInfo {
    let version: String
    let title: String
    let notes: String
    let pageURL: URL
    let publishedAt: Date?
    /// 发布页上的安装包（.zip）；没有附件时只能去发布页手动下载。
    let assetURL: URL?
    let assetName: String?
    let assetSize: Int64?
}

/// 最近一次「发现新版本」的结果：自动检查与设置页共用，避免两边状态不一致。
@MainActor
final class UpdateCenter: ObservableObject {
    static let shared = UpdateCenter()

    @Published private(set) var latest: UpdateInfo?

    private init() {}

    func setLatest(_ info: UpdateInfo?) {
        latest = info
    }
}

enum UpdateError: LocalizedError {
    case noAsset
    case unzipFailed
    case appNotFound
    case targetNotWritable(String)

    var errorDescription: String? {
        switch self {
        case .noAsset: return "这个版本没有提供安装包，去发布页手动下载"
        case .unzipFailed: return "安装包解压失败，去发布页手动下载"
        case .appNotFound: return "安装包里没有找到 Luma.app"
        case .targetNotWritable(let path): return "没有写入权限：\(path)"
        }
    }
}

enum UpdateChecker {
    static let repository = "houshanren/luma"
    private static let lastCheckKey = "settings.update.lastCheckAt"

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static func fetchLatest() async throws -> UpdateInfo? {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Luma/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let page = json["html_url"] as? String,
              let pageURL = URL(string: page) else {
            return nil
        }
        let name = json["name"] as? String ?? tag
        let notes = json["body"] as? String ?? ""
        let published = (json["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        let version = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        // 优先 macOS 安装包；没有时退回第一个 zip 附件。
        let assets = json["assets"] as? [[String: Any]] ?? []
        let zips = assets.filter {
            (($0["name"] as? String) ?? "").lowercased().hasSuffix(".zip")
        }
        let asset = zips.first {
            (($0["name"] as? String) ?? "").localizedCaseInsensitiveContains("macos")
        } ?? zips.first
        let assetURL = (asset?["browser_download_url"] as? String).flatMap(URL.init(string:))
        return UpdateInfo(version: version,
                          title: name,
                          notes: notes,
                          pageURL: pageURL,
                          publishedAt: published,
                          assetURL: assetURL,
                          assetName: asset?["name"] as? String,
                          assetSize: (asset?["size"] as? NSNumber)?.int64Value)
    }

    /// 语义化版本比较：只比较数字段，忽略预发布后缀。
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let left = numericComponents(candidate)
        let right = numericComponents(current)
        let count = max(left.count, right.count)
        for index in 0..<count {
            let lhs = index < left.count ? left[index] : 0
            let rhs = index < right.count ? right[index] : 0
            if lhs != rhs { return lhs > rhs }
        }
        return false
    }

    // MARK: - 自动检查

    /// 自动检查节流：每 24 小时最多一次，避免每次启动都打 GitHub。
    static func autoCheckDue(now: Date = Date()) -> Bool {
        let last = UserDefaults.standard.double(forKey: lastCheckKey)
        guard last > 0 else { return true }
        return now.timeIntervalSince1970 - last >= 24 * 3600
    }

    static func markChecked(at date: Date = Date()) {
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: lastCheckKey)
    }

    // MARK: - 下载

    /// 下载安装包到临时目录，返回本地 zip 路径；进度按 0–1 回调。
    static func download(_ info: UpdateInfo,
                         progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        guard let assetURL = info.assetURL else { throw UpdateError.noAsset }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LumaUpdate", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(info.assetName ?? "Luma-\(info.version)-macOS.zip")
        try? FileManager.default.removeItem(at: destination)

        let delegate = UpdateDownloadDelegate(destination: destination) { value in
            Task { @MainActor in progress(value) }
        }
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        return try await withCheckedThrowingContinuation { continuation in
            delegate.continuation = continuation
            session.downloadTask(with: assetURL).resume()
        }
    }

    private static func numericComponents(_ version: String) -> [Int] {
        version.split(separator: "-").first?
            .split(separator: ".")
            .map { Int($0.prefix { $0.isNumber }) ?? 0 } ?? []
    }
}

/// 大文件下载：用 URLSessionDownloadTask 落到临时文件，避免把 180 MB 读进内存。
private final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let destination: URL
    private let progress: (Double) -> Void
    private let lock = NSLock()
    private var pending: CheckedContinuation<URL, Error>?

    var continuation: CheckedContinuation<URL, Error>? {
        get { lock.lock(); defer { lock.unlock() }; return pending }
        set { lock.lock(); pending = newValue; lock.unlock() }
    }

    init(destination: URL, progress: @escaping (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession,
                    downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        do {
            let manager = FileManager.default
            try? manager.removeItem(at: destination)
            try manager.moveItem(at: location, to: destination)
            resume(.success(destination))
        } catch {
            resume(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // 成功路径已经在 didFinishDownloadingTo 里放行；这里只处理失败。
        if let error { resume(.failure(error)) }
    }

    private func resume(_ result: Result<URL, Error>) {
        lock.lock()
        let continuation = pending
        pending = nil
        lock.unlock()
        continuation?.resume(with: result)
    }
}
