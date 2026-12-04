#if os(iOS)
import AVFoundation
import UIKit
import LumaDomain
import LumaMobileKit

/// 轮播卡的「动图」：从正片里异步抽几帧，逐帧切换，比一张死海报多一口气。
///
/// 只在轮播当前这一张上触发，一次详情 + 一次取流 + 六帧截图；
/// 任何一步失败都安静返回空数组，界面继续用海报兜底，不弹错误、不反复重试。
@MainActor
final class CinemaFramePreview {
    static let shared = CinemaFramePreview()

    private var cache: [String: [UIImage]] = [:]
    private var failed: Set<String> = []
    private var inflight: [String: Task<[UIImage], Never>] = [:]

    /// 最多留 4 张卡的帧，够来回翻两屏，再多就让出内存。
    private let cacheLimit = 4
    private var order: [String] = []

    func frames(source: CatalogSource, item: CatalogItem) async -> [UIImage] {
        let key = "\(source.id.uuidString)|\(item.id)"
        if let hit = cache[key] { return hit }
        if failed.contains(key) { return [] }
        if let running = inflight[key] { return await running.value }

        let task = Task<[UIImage], Never> {
            await Self.capture(source: source, item: item)
        }
        inflight[key] = task
        let images = await Self.withDeadline(seconds: 10) { await task.value }
        inflight[key] = nil
        task.cancel()

        guard !images.isEmpty else {
            failed.insert(key)
            return []
        }
        if cache[key] == nil {
            order.append(key)
            while order.count > cacheLimit {
                let oldest = order.removeFirst()
                cache[oldest] = nil
            }
        }
        cache[key] = images
        return images
    }

    // MARK: - 抽帧

    private static func capture(source: CatalogSource, item: CatalogItem) async -> [UIImage] {
        guard let detail = try? await MobileCatalogClient.detail(source, item: item),
              let episode = detail.episodes.first,
              let stream = try? await MobileCatalogClient.stream(source, episode: episode) else {
            return []
        }
        // 站点大多要 Referer：不给的话 m3u8 会被 403，只能退回海报。
        var options: [String: Any] = [:]
        if !stream.headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = stream.headers
        }
        let asset = AVURLAsset(url: stream.url, options: options)
        guard (try? await asset.load(.isPlayable)) == true else { return [] }
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        guard duration.isFinite, duration > 1 else { return [] }

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.6, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.6, preferredTimescale: 600)

        // 只看开头一小段：片头最容易出画面，也不会为了抽帧把整部片子拖一遍。
        let span = min(duration, 60)
        let step = span / 7
        var images: [UIImage] = []
        for index in 1...6 {
            guard !Task.isCancelled else { break }
            let seconds = min(step * Double(index), max(duration - 0.5, 0.2))
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            if let frame = try? await generator.image(at: time).image {
                images.append(UIImage(cgImage: frame))
            }
        }
        return images
    }

    private static func withDeadline(seconds: Double,
                                     _ work: @escaping () async -> [UIImage]) async -> [UIImage] {
        await withTaskGroup(of: [UIImage]?.self) { group in
            group.addTask { await work() }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil as [UIImage]?
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? []
        }
    }
}
#endif