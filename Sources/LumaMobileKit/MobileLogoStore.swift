#if os(iOS)
import Foundation
import UIKit

/// 台标本地仓库（从 TV 端移植）：一张台标只下一次，之后一直读本地。
///
/// 图片库缓存（`MobileArtworkCache`）按 URL 存、会被「清理图片缓存」一并清掉；
/// 这里按「归一后的台名」把原图存进 Application Support，换源、断网、清缓存后
/// 同一条台仍然有台标。内存里再压一层，滚动频道墙不重复解码。
package final class MobileLogoStore {
    package static let shared = MobileLogoStore()

    private let lock = NSLock()
    private let memory = NSCache<NSString, UIImage>()
    private let directory: URL
    /// 同一条台被多张卡片同时请求时只下一次网络。
    private var inflight: [String: Task<UIImage?, Never>] = [:]

    private init() {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("LumaMobile/logos", isDirectory: true)
        try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
        memory.countLimit = 300
    }

    /// 已经落盘过的台标：文件太小说明上次写坏了，当作没有。
    package func cached(name: String) -> UIImage? {
        let key = Self.key(name) as NSString
        if let hit = memory.object(forKey: key) { return hit }
        let file = directory.appendingPathComponent("\(key).png")
        guard let data = try? Data(contentsOf: file), data.count > 512,
              let image = UIImage(data: data) else { return nil }
        memory.setObject(image, forKey: key)
        return image
    }

    /// 先读本地，没有再去源站拉一次并落盘；失败返回 nil，界面回落字牌。
    package func image(name: String, urlString: String?) async -> UIImage? {
        if let hit = cached(name: name) { return hit }
        guard let raw = urlString?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, let url = URL(string: raw) else { return nil }
        let key = Self.key(name)
        lock.lock()
        if let running = inflight[key] {
            lock.unlock()
            return await running.value
        }
        let directory = self.directory
        let task = Task<UIImage?, Never> {
            guard let data = try? await MobileHTTP.data(url, timeout: 8),
                  data.count > 512, let image = UIImage(data: data) else { return nil }
            // 落盘用原图数据：下次冷启动直接读文件，不再经网络。
            try? data.write(to: directory.appendingPathComponent("\(key).png"), options: .atomic)
            return image
        }
        inflight[key] = task
        lock.unlock()
        let image = await task.value
        lock.lock()
        inflight[key] = nil
        lock.unlock()
        if let image { memory.setObject(image, forKey: key as NSString) }
        return image
    }

    package func clear() {
        lock.lock()
        memory.removeAllObjects()
        lock.unlock()
        try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .forEach { try? FileManager.default.removeItem(at: $0) }
    }

    /// 概览：体积 + 张数，缓存页展示用。
    package func usage() -> (bytes: Int, count: Int) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []
        var bytes = 0
        for file in files {
            bytes += (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return (bytes, files.count)
    }

    /// 缓存键：台名去括号说明、去画质后缀、去空白后小写。
    private static func key(_ name: String) -> String {
        let clean = name
            .components(separatedBy: CharacterSet(charactersIn: "(（"))
            .first?
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "高清", with: "")
            .replacingOccurrences(of: "超清", with: "")
            .replacingOccurrences(of: "HD", with: "")
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return MobileCache.hash(clean)
    }
}
#endif