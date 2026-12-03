import Foundation
import CryptoKit
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
import AVFoundation
import LumaDomain
import LumaHostCore

/// 联调主机的目录图库：扫一个本地目录，给 `/v1/query` 与 `/v1/thumb` 提供真实数据。
///
/// 只读、不落库、不写缓存：每次启动重新扫，缩略图按请求现场生成 JPEG。
/// 素材来自 `docs/design/assets/photos`（60 张），也可用 `--library <目录>` 换。
final class DevLibrary {

    struct Item {
        let id: String
        let url: URL
        let name: String
        let capturedAt: Int
        let width: Int
        let height: Int
        let isVideo: Bool
        let durationMs: Int
    }

    private static let photoExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "gif", "tif", "tiff", "webp",
    ]
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    private let items: [Item]
    let directory: URL

    init(directory: URL) {
        self.directory = directory
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .creationDateKey, .contentModificationDateKey]
        var found: [Item] = []

        if let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys)) {
            for case let url as URL in enumerator {
                let ext = url.pathExtension.lowercased()
                let isVideo = Self.videoExtensions.contains(ext)
                guard isVideo || Self.photoExtensions.contains(ext) else { continue }
                guard let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true else { continue }

                let captured = (values.creationDate ?? values.contentModificationDate ?? Date()).timeIntervalSince1970
                var width = 0
                var height = 0
                var durationMs = 0

                if isVideo {
                    // 联调机上 AVURLAsset 的同步读取已标记废弃，但只读时长/尺寸足够用。
                    let asset = AVURLAsset(url: url)
                    let seconds = asset.duration.seconds
                    durationMs = seconds.isFinite ? Int(seconds * 1000) : 0
                    if let track = asset.tracks(withMediaType: .video).first {
                        let size = track.naturalSize.applying(track.preferredTransform)
                        width = Int(abs(size.width))
                        height = Int(abs(size.height))
                    }
                } else if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                    width = props[kCGImagePropertyPixelWidth] as? Int ?? 0
                    height = props[kCGImagePropertyPixelHeight] as? Int ?? 0
                }

                found.append(Item(id: Self.assetID(for: url),
                                  url: url,
                                  name: url.lastPathComponent,
                                  capturedAt: Int(captured),
                                  width: width,
                                  height: height,
                                  isVideo: isVideo,
                                  durationMs: durationMs))
            }
        }

        self.items = found.sorted { $0.capturedAt > $1.capturedAt }
    }

    var count: Int { items.count }
    var photoCount: Int { items.lazy.filter { !$0.isVideo }.count }
    var videoCount: Int { items.lazy.filter(\.isVideo).count }

    func page(offset: Int, limit: Int) -> HostAssetPage {
        guard offset < items.count else { return HostAssetPage(items: [], total: items.count) }
        let end = min(items.count, offset + limit)
        let summaries = items[offset..<end].map { item in
            HostAssetSummary(id: item.id,
                             name: item.name,
                             capturedAtEpoch: item.capturedAt,
                             width: item.width,
                             height: item.height,
                             isVideo: item.isVideo,
                             durationMs: item.durationMs,
                             isFavorite: false)
        }
        return HostAssetPage(items: summaries, total: items.count)
    }

    /// 缩略图：ImageIO 直接解到目标边长并转 JPEG，不落地缓存。
    /// 视频暂不抽帧，客户端会显示占位（正式主机走 `HostServerController` 的解码缓存）。
    func thumbnail(id: String, pixel: Int) -> Data? {
        guard let item = items.first(where: { $0.id == id }), !item.isVideo else { return nil }
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixel,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return Self.jpegData(from: image)
    }

    // MARK: - 详情与播放

    func detail(id: String) -> HostAssetDetail? {
        guard let item = item(id: id) else { return nil }
        let size = (try? item.url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return HostAssetDetail(id: item.id,
                               name: item.name,
                               capturedAtEpoch: item.capturedAt,
                               addedAtEpoch: item.capturedAt,
                               width: item.width,
                               height: item.height,
                               fileSize: size,
                               isVideo: item.isVideo,
                               durationMs: item.durationMs,
                               isFavorite: false,
                               rating: 0)
    }

    func playbackTicket(id: String) -> HostPlaybackTicket? {
        guard let item = item(id: id) else { return nil }
        let path = item.isVideo ? HostProtocolRules.videoPath : HostProtocolRules.assetPath
        return HostPlaybackTicket(assetID: item.id,
                                  url: "\(path)?id=\(item.id)",
                                  contentType: Self.contentType(for: item.url),
                                  expiresAtEpoch: Int(Date().timeIntervalSince1970)
                                      + HostProtocolRules.playbackTicketTTLSeconds,
                                  supportsRange: true,
                                  isTranscoded: false)
    }

    func file(id: String) -> HostAssetFile? {
        guard let item = item(id: id) else { return nil }
        return HostAssetFile(path: item.url.path, contentType: Self.contentType(for: item.url))
    }

    private func item(id: String) -> Item? {
        items.first { $0.id == id }
    }

    private static func contentType(for url: URL) -> String {
        UTType(filenameExtension: url.pathExtension.lowercased())?.preferredMIMEType
            ?? "application/octet-stream"
    }

    /// 与 Windows 主机同一算法：路径 SHA-256 摘要的十六进制串取前 32 个字符，跨平台稳定。
    private static func assetID(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.path.utf8))
        return String(digest.map { String(format: "%02x", $0) }.joined().prefix(32))
    }

    private static func jpegData(from image: CGImage) -> Data? {
        let buffer = CFDataCreateMutable(nil, 0)
        guard let destination = CGImageDestinationCreateWithData(
            buffer!, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(destination, image,
                                   [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return buffer as Data?
    }
}