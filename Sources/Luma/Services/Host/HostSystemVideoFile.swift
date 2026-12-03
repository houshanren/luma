import AVFoundation
import Foundation
import Photos

/// 系统「照片」里的视频 → 可被主机按 Range 读的本地文件。
///
/// 本机已下载的视频通常能直接拿到 `AVURLAsset` 的 URL；仅存 iCloud 或流式素材
/// 没有 URL，就导出成 mov 再交给 `/v1/video`。成功结果按 asset id 缓存，二次播放不再等。
enum HostSystemVideoFile {
    private static let lock = NSLock()
    private static let queue = DispatchQueue(label: "ai.luma.host.system-video", qos: .userInitiated)
    /// 只缓存成功：失败或超时可能只是「iCloud 还没下完」，下次播放要能重试。
    private static var cache: [UUID: URL] = [:]
    /// 同一段视频的并发请求共用一次解析，避免播放器连发几个 Range 请求时重复导出。
    private static var inflight: [UUID: Task<URL?, Never>] = [:]

    /// 同步等待的入口：跑在 HTTP 请求线程上，不占主线程。
    static func fileURL(for id: UUID) -> URL? {
        var result: URL?
        queue.sync {
            lock.lock()
            if let cached = cache[id] {
                lock.unlock()
                result = cached
                return
            }
            let task = inflight[id] ?? startResolve(id: id)
            lock.unlock()

            let semaphore = DispatchSemaphore(value: 0)
            var resolved: URL?
            // PhotoKit 的回调不能和请求线程互相等：放到独立任务里，这里只等结果。
            Task.detached(priority: .userInitiated) {
                resolved = await task.value
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 25)
            lock.lock()
            result = resolved ?? cache[id]
            lock.unlock()
        }
        return result
    }

    /// `/v1/playback` 换票据时先把素材准备好：等播放器真正来取片时通常已经是本地文件，
    /// 不会卡在「解析 → 导出」这几秒上。
    static func prefetch(id: UUID) {
        queue.async {
            lock.lock()
            defer { lock.unlock() }
            guard cache[id] == nil, inflight[id] == nil else { return }
            _ = startResolve(id: id)
        }
    }

    /// 调用方需持有 `lock`。
    private static func startResolve(id: UUID) -> Task<URL?, Never> {
        let task = Task.detached(priority: .userInitiated) {
            let url = await resolve(id: id)
            lock.lock()
            if let url { cache[id] = url }
            inflight[id] = nil
            lock.unlock()
            return url
        }
        inflight[id] = task
        return task
    }

    private static func resolve(id: UUID) async -> URL? {
        let outcome = await PhotoKitBridge.videoAsset(id: id)
        guard case .ready(let asset, let url) = outcome else { return nil }
        // 本机已有原片：直接交给主机按 Range 读，不复制。
        if let url, FileManager.default.fileExists(atPath: url.path) { return url }
        return await export(asset: asset, id: id)
    }

    /// 仅存云端 / 流式素材：导出成 mov 落盘后再按文件发。
    private static func export(asset: AVAsset, id: UUID) async -> URL? {
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Luma/HostVideo", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let output = directory.appendingPathComponent("\(id.uuidString).mov")
        if FileManager.default.fileExists(atPath: output.path) { return output }

        guard let session = AVAssetExportSession(asset: asset,
                                                 presetName: AVAssetExportPresetPassthrough) else {
            return nil
        }
        session.outputURL = output
        session.outputFileType = .mov
        session.shouldOptimizeForNetworkUse = false
        await session.export()
        guard session.status == .completed,
              FileManager.default.fileExists(atPath: output.path) else { return nil }
        return output
    }
}