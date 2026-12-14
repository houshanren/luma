import Compression
import Foundation
import LumaContentCore

/// XMLTV 节目单拉取与解析。
/// 只保留前后 3 天（外加半天时区缓冲）的节目，避免一次性把几十 MB 的 EPG 全塞进内存。
/// 解析结果按地址落盘缓存：同一份 XMLTV 在 TTL 内不重复下载与解析。
enum TVEPGService {
    /// 缓存有效期：公共节目单通常几小时更新一次，6 小时足够新。
    static let cacheMaxAge: TimeInterval = 6 * 3600

    /// 节目单保留窗口：历史 3 天、未来 3 天，下午 / 上午的时区边界各留半天缓冲。
    static let windowDays: Double = 3
    static let windowBufferDays: Double = 0.5

    /// 磁盘缓存快照：启动时先把上次的节目单垫进内存，界面不用等网络。
    struct Snapshot {
        var data: TVEPGData
        var savedAt: Date
    }

    private struct CachedEPG: Codable {
        var savedAt: Date
        var programs: [TVEPGProgram]
        var channelNames: [String: [String]]
    }

    static func load(urlString: String, maxAge: TimeInterval = cacheMaxAge) async throws -> TVEPGData {
        if let cached = readCache(urlString, maxAge: maxAge) {
            return TVEPGData(programs: cached.programs, channelNames: cached.channelNames)
        }
        guard let url = URL(string: urlString) else {
            throw SourceError.parse("EPG 地址无效：\(urlString)")
        }
        let response = try await HTTPSourceTransport.shared.send(
            HTTPTransportRequest(url: url, timeout: 30),
            profile: .luma,
            retryPolicy: HTTPRetryPolicy(maxRetries: 1, baseDelay: 0.6)
        )
        // `.xml.gz` 是 gzip 文件本身（Content-Type: application/gzip），URLSession 不会替我们解，
        // 直接按 UTF-8 解码会得到乱码；先按魔数判断再解压。
        let payload = gunzipIfNeeded(response.data)
        guard let text = String(data: payload, encoding: .utf8) else {
            throw SourceError.parse("EPG 不是文本格式")
        }
        let data = try await Task.detached(priority: .utility) {
            try parse(text)
        }.value
        writeCache(data, urlString: urlString)
        return data
    }

    /// 只读磁盘缓存，不联网；过期也返回（启动时先用旧数据垫上，后台再刷新）。
    static func cachedSnapshot(urlString: String) -> Snapshot? {
        guard let cached = readCache(urlString, maxAge: .greatestFiniteMagnitude) else { return nil }
        return Snapshot(data: TVEPGData(programs: cached.programs,
                                        channelNames: cached.channelNames),
                        savedAt: cached.savedAt)
    }

    /// 缓存写入时间：只读一个几字节的旁文件，比解码整份 JSON 快得多。
    static func cachedSavedAt(urlString: String) -> Date? {
        guard let text = try? String(contentsOf: metaFile(for: urlString), encoding: .utf8),
              let stamp = TimeInterval(text.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return nil }
        return Date(timeIntervalSince1970: stamp)
    }

    // MARK: - 缓存维护

    /// 磁盘缓存占用：文件数、字节数与最近写入时间。
    struct DiskUsage {
        var files: Int
        var bytes: Int64
        var newest: Date?
    }

    static func diskUsage() -> DiskUsage {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: cacheDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]
        ) else { return DiskUsage(files: 0, bytes: 0, newest: nil) }
        var files = 0
        var bytes: Int64 = 0
        var newest: Date?
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            files += 1
            bytes += Int64(values?.fileSize ?? 0)
            if let date = values?.contentModificationDate, date > (newest ?? .distantPast) {
                newest = date
            }
        }
        return DiskUsage(files: files, bytes: bytes, newest: newest)
    }

    static func clearDiskCache() {
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    /// 淘汰超过保留天数的节目单（`.json` 与旁边的 `.meta` 一起删）。
    static func pruneCache(olderThan days: Double) {
        guard days > 0,
              let urls = try? FileManager.default.contentsOfDirectory(
                at: cacheDirectory,
                includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-days * 24 * 3600)
        for url in urls {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            if modified < cutoff { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// 缓存目录：跟着当前图库走，换库不会串用旧节目单。
    private static var cacheDirectory: URL {
        LibraryPaths.tvDir.appendingPathComponent("epg-cache", isDirectory: true)
    }

    private static func cacheFile(for urlString: String) -> URL {
        // Swift 的 hashValue 每次启动都会变，缓存会永远命中不了；这里用稳定的 FNV-1a。
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in urlString.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return cacheDirectory.appendingPathComponent("\(String(hash, radix: 16)).json", isDirectory: false)
    }

    private static func metaFile(for urlString: String) -> URL {
        cacheFile(for: urlString).deletingPathExtension().appendingPathExtension("meta")
    }

    private static func readCache(_ urlString: String, maxAge: TimeInterval) -> CachedEPG? {
        let file = cacheFile(for: urlString)
        guard let data = try? Data(contentsOf: file),
              let cached = try? JSONDecoder().decode(CachedEPG.self, from: data),
              Date().timeIntervalSince(cached.savedAt) < maxAge else { return nil }
        return cached
    }

    private static func writeCache(_ data: TVEPGData, urlString: String) {
        let savedAt = Date()
        let payload = CachedEPG(savedAt: savedAt,
                                programs: data.programs,
                                channelNames: data.channelNames)
        guard let encoded = try? JSONEncoder().encode(payload) else { return }
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        try? encoded.write(to: cacheFile(for: urlString), options: .atomic)
        try? String(savedAt.timeIntervalSince1970).write(to: metaFile(for: urlString),
                                                          atomically: true,
                                                          encoding: .utf8)
    }

    static func parse(_ text: String) throws -> TVEPGData {
        guard let parsed = XMLTVParser.parse(text) else {
            throw SourceError.parse("EPG 解析失败")
        }
        return XMLTVParser.filtered(parsed, days: windowDays, bufferDays: windowBufferDays)
    }

    /// gzip 魔数开头就解压，其余原样返回。
    /// gzip 头 10 字节、尾 8 字节（CRC32 + 原始长度），中间是一段 raw deflate，
    /// 正好可以用 `COMPRESSION_ZLIB` 解。
    static func gunzipIfNeeded(_ data: Data) -> Data {
        guard data.count > 18,
              data[data.startIndex] == 0x1f,
              data[data.startIndex + 1] == 0x8b else { return data }
        let body = data.dropFirst(10).dropLast(8)
        var capacity = max(body.count * 6, 1 << 20)
        for _ in 0..<6 {
            var output = Data(count: capacity)
            let written = output.withUnsafeMutableBytes { destination -> Int in
                body.withUnsafeBytes { source -> Int in
                    guard let dst = destination.bindMemory(to: UInt8.self).baseAddress,
                          let src = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                    return compression_decode_buffer(dst, capacity, src, body.count,
                                                     nil, COMPRESSION_ZLIB)
                }
            }
            // 写满说明缓冲不够（也可能是刚好写满），两种都再放大一次。
            if written > 0 && written < capacity { return output.prefix(written) }
            capacity *= 2
        }
        return data
    }
}
