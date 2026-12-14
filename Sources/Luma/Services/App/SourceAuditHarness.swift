import AppKit
import Foundation
import LumaDomain
import LumaSourceKit

/// 网络资源 / 网络影院源的批量取流体检。
///
/// 只有设了 `LUMA_SOURCE_AUDIT`（`luma.sources` 文件路径）才启动，平时完全不参与。
/// 每个源取首页前 N 条 → 详情 → 首集 → 播放地址 → master / media / 首片探活，
/// 同时把播放列表里 `#EXTINF` 求和当成时长，用来做「按时长分档」的播放表现对照。
///
/// 其余环境变量：
/// - `LUMA_SOURCE_AUDIT_OUT`：结果 JSON 路径，默认 `/tmp/luma_source_audit.json`
/// - `LUMA_SOURCE_AUDIT_LIMIT`：每源取几条，默认 10
/// - `LUMA_SOURCE_AUDIT_KINDS`：只测这些 kind（逗号分隔）
/// - `LUMA_SOURCE_AUDIT_QUIT=1`：跑完退出 App
enum SourceAuditHarness {
    static func startIfRequested() {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["LUMA_SOURCE_AUDIT"], !path.isEmpty else { return }
        let out = env["LUMA_SOURCE_AUDIT_OUT"] ?? "/tmp/luma_source_audit.json"
        let limit = Int(env["LUMA_SOURCE_AUDIT_LIMIT"] ?? "") ?? 10
        let kinds = Set((env["LUMA_SOURCE_AUDIT_KINDS"] ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
        Task.detached(priority: .utility) {
            await run(path: path, out: out, limit: limit, kinds: kinds)
            NSLog("[SourceAudit] 完成，结果写入 %@", out)
            if env["LUMA_SOURCE_AUDIT_QUIT"] == "1" {
                await MainActor.run { NSApp.terminate(nil) }
            }
        }
    }

    private static func run(path: String, out: String, limit: Int, kinds: Set<String>) async {
        let file = URL(fileURLWithPath: path)
        guard let data = try? Data(contentsOf: file),
              let sources = SourceTransferJSON.items(CatalogSource.self, from: data) else {
            NSLog("[SourceAudit] 读不到源文件：%@", path)
            return
        }
        CatalogTrust.sync(sources: sources)
        NSLog("[SourceAudit] 源 %d 个，每源 %d 条", sources.count, limit)

        var rows: [[String: Any]] = []
        for source in sources where kinds.isEmpty || kinds.contains(source.kind.rawValue) {
            guard let provider = CatalogProviders.provider(for: source.kind) else {
                rows.append(["source": source.name, "kind": source.kind.rawValue, "error": "no_provider"])
                continue
            }
            let page: CatalogPage
            do {
                page = try await withTimeout(30) { try await provider.home(source: source) }
            } catch {
                rows.append(["source": source.name, "kind": source.kind.rawValue,
                             "error": "home: \(error)"])
                NSLog("[SourceAudit] %@ 首页失败 %@", source.name, "\(error)")
                continue
            }
            for item in page.items.prefix(limit) {
                var row: [String: Any] = [
                    "source": source.name,
                    "kind": source.kind.rawValue,
                    "name": item.title,
                    "itemID": item.id
                ]
                do {
                    let detail = try await withTimeout(30) {
                        try await provider.detail(source: source, itemID: item.id)
                    }
                    guard let episode = detail.episodes.first else {
                        row["error"] = "no_episode"
                        rows.append(row)
                        continue
                    }
                    row["episodeDuration"] = episode.duration ?? ""
                    row["episodeCount"] = detail.episodes.count
                    let stream = try await withTimeout(30) {
                        try await provider.stream(source: source, episode: episode)
                    }
                    row["streamHost"] = stream.url.host ?? ""
                    row["isHLS"] = stream.isHLS
                    let probe = await probe(stream)
                    for (key, value) in probe { row[key] = value }
                } catch {
                    row["error"] = "\(error)"
                }
                rows.append(row)
                NSLog("[SourceAudit] %@ / %@ → %@", source.name, item.title,
                      "\(row["fail"] ?? row["error"] ?? "ok")")
            }
        }
        if let payload = try? JSONSerialization.data(withJSONObject: rows,
                                                     options: [.prettyPrinted, .withoutEscapingSlashes]) {
            try? payload.write(to: URL(fileURLWithPath: out))
        }
    }

    // MARK: - 超时

    private struct AuditTimeout: Error {}

    /// 适配器里有的请求没有总超时（重试 + 限流叠加能挂几分钟），这里给每一次调用封顶。
    private static func withTimeout<T>(_ seconds: Double,
                                                 _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T?.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return nil
            }
            let first = try await group.next() ?? nil
            group.cancelAll()
            guard let value = first else { throw AuditTimeout() }
            return value
        }
    }

    // MARK: - 取流探活

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration)
    }()

    private struct Fetched {
        var code: Int
        var ttfb: Double
        var bytes: Int
        var text: String?
        var error: String?
    }

    private static func fetch(_ url: URL, headers: [String: String], limit: Int = 512 * 1024) async -> Fetched {
        var request = URLRequest(url: url)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let start = Date()
        do {
            let (data, response) = try await session.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            let cut = data.prefix(limit)
            var text: String?
            if let mime = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type"),
               mime.contains("mpegurl") || url.pathExtension.lowercased() == "m3u8" {
                text = String(decoding: cut, as: UTF8.self)
            }
            return Fetched(code: code, ttfb: Date().timeIntervalSince(start),
                           bytes: cut.count, text: text, error: nil)
        } catch {
            return Fetched(code: -1, ttfb: Date().timeIntervalSince(start),
                           bytes: 0, text: nil, error: "\(error)")
        }
    }

    private static func probe(_ stream: CatalogStream) async -> [String: Any] {
        var result: [String: Any] = [:]
        guard stream.isHLS else {
            let one = await fetch(stream.url, headers: stream.headers, limit: 256 * 1024)
            result["direct"] = ["code": one.code, "ttfb": round(one.ttfb * 1000) / 1000,
                                "bytes": one.bytes, "error": one.error ?? ""]
            if one.error != nil || !(200...206).contains(one.code) { result["fail"] = "direct" }
            return result
        }
        let master = await fetch(stream.url, headers: stream.headers)
        result["master"] = ["code": master.code, "ttfb": round(master.ttfb * 1000) / 1000,
                            "bytes": master.bytes, "error": master.error ?? ""]
        guard master.error == nil, (200...206).contains(master.code), let text = master.text else {
            result["fail"] = "master"
            return result
        }
        var mediaURL = stream.url
        var mediaText = text
        if text.contains("#EXT-X-STREAM-INF") {
            let lines = text.split(whereSeparator: \.isNewline)
            if let index = lines.firstIndex(where: { $0.contains("#EXT-X-STREAM-INF") }),
               index + 1 < lines.count,
               let resolved = URL(string: String(lines[index + 1])
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                                  relativeTo: stream.url) {
                mediaURL = resolved.absoluteURL
                let media = await fetch(mediaURL, headers: stream.headers)
                result["media"] = ["code": media.code, "ttfb": round(media.ttfb * 1000) / 1000,
                                   "bytes": media.bytes, "error": media.error ?? ""]
                guard media.error == nil, (200...206).contains(media.code),
                      let body = media.text else {
                    result["fail"] = "media"
                    return result
                }
                mediaText = body
            }
        }
        // 时长 = 各分片 #EXTINF 之和；直播列表没有 ENDLIST，时长没有意义。
        let durations = mediaText.split(whereSeparator: \.isNewline).compactMap { line -> Double? in
            guard line.hasPrefix("#EXTINF:") else { return nil }
            return Double(line.dropFirst("#EXTINF:".count).split(separator: ",")[0])
        }
        result["segments"] = durations.count
        result["durationSec"] = Int(durations.reduce(0, +))
        result["live"] = !mediaText.contains("#EXT-X-ENDLIST")
        let segmentLine = mediaText.split(whereSeparator: \.isNewline).first {
            !$0.hasPrefix("#") && $0.trimmingCharacters(in: .whitespacesAndNewlines).count > 4
        }
        guard let segmentLine, let segmentURL = URL(string: String(segmentLine)
                .trimmingCharacters(in: .whitespacesAndNewlines), relativeTo: mediaURL) else {
            result["fail"] = "no_segments"
            return result
        }
        let segment = await fetch(segmentURL.absoluteURL, headers: stream.headers)
        result["seg"] = ["code": segment.code, "ttfb": round(segment.ttfb * 1000) / 1000,
                         "bytes": segment.bytes, "error": segment.error ?? ""]
        // 206 也是正常可播：只读了前 512KB 就主动断开。
        if segment.error != nil || !(200...206).contains(segment.code) || segment.bytes == 0 {
            result["fail"] = "segment"
            result["segHost"] = segmentURL.host ?? ""
        }
        return result
    }
}