import Foundation
import LumaDomain
import LumaSourceKit

/// 临时：网络资源源的播放审计（只在设了 `LUMA_AUDIT_JSON` 时运行）。
///
/// 用法：
///   LUMA_AUDIT_JSON=StreamSource/Luma-网络资源.json \
///   LUMA_AUDIT_LIMIT=10 LUMA_AUDIT_SOURCES=missav,javcl \
///   swift run LumaContentChecks
///
/// 输出每行一个 JSON：条目名一律打码（`item#N`），只保留可播性与时长。
func runNetworkSourceAuditIfRequested() async {
    let env = ProcessInfo.processInfo.environment
    guard let path = env["LUMA_AUDIT_JSON"], !path.isEmpty,
          let data = FileManager.default.contents(atPath: path),
          let sources = SourceTransferJSON.items(CatalogSource.self, from: data) else { return }
    let limit = Int(env["LUMA_AUDIT_LIMIT"] ?? "10") ?? 10
    let filter = Set((env["LUMA_AUDIT_SOURCES"] ?? "")
        .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
    let only = filter.isEmpty ? sources : sources.filter { filter.contains($0.kind.rawValue) }

    for source in only {
        guard let provider = CatalogProviders.provider(for: source.kind) else {
            emit(["source": source.kind.rawValue, "fail": "no_provider"])
            continue
        }
        var items: [CatalogItem] = []
        if let page = try? await provider.home(source: source) { items = page.items }
        if items.isEmpty, let leaf = firstLeaf(source.categories) {
            if let page = try? await provider.category(source: source, category: leaf,
                                                       sort: .latest, page: 1) {
                items = page.items
            }
        }
        if items.isEmpty {
            emit(["source": source.kind.rawValue, "fail": "empty_list"])
            continue
        }

        for (offset, item) in items.prefix(limit).enumerated() {
            var line: [String: Any] = [
                "source": source.kind.rawValue,
                "item": "item#\(offset + 1)",
                "kind": item.isGallery(in: source) ? "gallery" : "video"
            ]
            guard !item.isGallery(in: source) else {
                emit(line.merging(["fail": "gallery_skip"]) { $1 })
                continue
            }
            do {
                let detail = try await provider.detail(source: source, itemID: item.id)
                guard let episode = detail.episodes.first else {
                    emit(line.merging(["fail": "no_episode"]) { $1 })
                    continue
                }
                line["episodes"] = detail.episodes.count
                let stream = try await provider.stream(source: source, episode: episode)
                line["hls"] = stream.isHLS
                line["host"] = stream.url.host ?? "-"
                // 只在调试时输出完整地址（其余时候连地址都不落盘）。
                if env["LUMA_AUDIT_SHOW_URL"] == "1" {
                    line["url"] = stream.url.absoluteString
                }
                let probe = await HLSProbe.run(stream.url, headers: stream.headers)
                for (k, v) in probe { line[k] = v }
            } catch {
                line["fail"] = "throw"
                line["error"] = String(describing: error).prefix(120).description
            }
            emit(line)
        }
    }
}

private func firstLeaf(_ categories: [CatalogCategory]) -> CatalogCategory? {
    for category in categories {
        if let children = category.children, !children.isEmpty {
            if let leaf = firstLeaf(children) { return leaf }
            continue
        }
        if category.isGroupCategory || category.showsTagWall || category.showsArchive { continue }
        return category
    }
    return nil
}

private func emit(_ line: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]),
          let text = String(data: data, encoding: .utf8) else { return }
    print("[audit] \(text)")
    fflush(stdout)
}

/// 一次 m3u8 探测：master → media → 首分片，另外算出总时长。
private enum HLSProbe {
    static func run(_ url: URL, headers: [String: String]) async -> [String: Any] {
        var out: [String: Any] = [:]
        guard let master = await get(url, headers: headers, textLimit: 512 * 1024) else {
            out["fail"] = "master"
            out["probeURL"] = url.absoluteString
            return out
        }
        out["master"] = master.code
        out["masterMs"] = ms(master.ttfb)
        if master.code != 200 {
            out["sample"] = String(master.text.prefix(200))
        }
        guard master.code == 200 else {
            // 有的源只接受不带 Referer 的请求。
            var relaxed = headers.filter { $0.key.caseInsensitiveCompare("Referer") != .orderedSame }
            relaxed.removeValue(forKey: "Origin")
            if let retry = await get(url, headers: relaxed, textLimit: 512 * 1024) {
                out["noReferer"] = retry.code
                if retry.code == 200 {
                    return await media(retry, base: url, headers: relaxed, into: out)
                }
            }
            out["fail"] = "master"
            return out
        }
        // 直链 mp4（javgg 这类）：不是播放列表，能读到字节就说明可播。
        if !master.text.hasPrefix("#EXTM3U") {
            out["container"] = "mp4"
            out["seg"] = master.code
            out["segBytes"] = master.bytes
            return out
        }
        return await media(master, base: url, headers: headers, into: out)
    }

    private static func media(_ master: Fetch, base: URL,
                              headers: [String: String], into initial: [String: Any]) async -> [String: Any] {
        var out = initial
        var text = master.text
        var mediaURL = master.finalURL
        var mediaHeaders = headers
        if text.contains("#EXT-X-STREAM-INF") {
            guard let variant = firstURI(in: text, base: master.finalURL) else {
                out["fail"] = "no_variant"
                out["probeURL"] = master.finalURL.absoluteString
                out["sample"] = String(master.text.prefix(160))
                return out
            }
            guard let fetched = await get(variant, headers: headers, textLimit: 512 * 1024) else {
                out["fail"] = "media"
                return out
            }
            out["media"] = fetched.code
            out["mediaMs"] = ms(fetched.ttfb)
            guard fetched.code == 200 else { out["fail"] = "media"; return out }
            text = fetched.text
            mediaURL = fetched.finalURL
            mediaHeaders = headers
        }
        out["crlf"] = text.contains("\r\n")
        out["endlist"] = text.contains("#EXT-X-ENDLIST")
        out["vod"] = text.contains("#EXT-X-PLAYLIST-TYPE:VOD")
        let segments = segmentURIs(in: text, base: mediaURL)
        out["segments"] = segments.count
        guard let first = segments.first else { out["fail"] = "no_segments"; return out }
        let duration = totalSeconds(in: text)
        out["durationSec"] = Int(duration)
        out["bucket"] = bucket(duration)
        out["segDur"] = segments.count > 0 ? rounded(duration / Double(segments.count)) : 0
        guard let seg = await get(first, headers: mediaHeaders, textLimit: 256 * 1024) else {
            out["fail"] = "segment"; return out
        }
        out["seg"] = seg.code
        out["segMs"] = ms(seg.ttfb)
        out["segBytes"] = seg.bytes
        if !(seg.code == 200 || seg.code == 206) || seg.bytes == 0 { out["fail"] = "segment" }
        return out
    }

    private struct Fetch {
        var code: Int
        var ttfb: TimeInterval
        var bytes: Int
        var text: String
        var finalURL: URL
    }

    // 有的站点只走代理能通（比如 madou 的 CDN 直连超时），
    // App 里的中转本来就是「直连失败再退回系统代理」，这里保持一致，
    // 否则审计会把能播的源判成失效。
    private static func get(_ url: URL, headers: [String: String], textLimit: Int) async -> Fetch? {
        var fallback: Fetch?
        for (index, session) in [ProbeSession.direct, ProbeSession.proxied].enumerated() {
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
            let start = Date()
            do {
                let (bytes, response) = try await session.bytes(for: request)
                let ttfb = Date().timeIntervalSince(start)
                guard let http = response as? HTTPURLResponse else { continue }
                var data = Data()
                for try await byte in bytes {
                    data.append(byte)
                    if data.count >= textLimit { break }
                }
                let fetch = Fetch(code: http.statusCode, ttfb: ttfb, bytes: data.count,
                                  text: String(decoding: data, as: UTF8.self),
                                  finalURL: response.url ?? url)
                // 直连被 401/403 拦下时再用代理试一次。
                if index == 0, fetch.code == 401 || fetch.code == 403 {
                    fallback = fetch
                    continue
                }
                return fetch
            } catch {
                continue
            }
        }
        return fallback
    }

    private static func segmentURIs(in text: String, base: URL) -> [URL] {
        var result: [URL] = []
        // CRLF 在 Swift 里是单个字符（\r\n）：必须按「任意换行」切，否则地址行会被跳过。
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            if let url = URL(string: trimmed, relativeTo: base)?.absoluteURL { result.append(url) }
        }
        return result
    }

    private static func firstURI(in text: String, base: URL) -> URL? {
        segmentURIs(in: text, base: base).first
    }

    private static func totalSeconds(in text: String) -> Double {
        var total = 0.0
        // 同样必须按「任意换行」切：CRLF 列表用 "\n" 切不开，时长会算成 0。
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("#EXTINF:") else { continue }
            let raw = trimmed.dropFirst("#EXTINF:".count).split(separator: ",").first ?? ""
            if let value = Double(raw.trimmingCharacters(in: .whitespaces)) { total += value }
        }
        return total
    }

    private static func bucket(_ seconds: Double) -> String {
        switch seconds {
        case 5400...: return "movie_90m+"
        case 2700..<5400: return "long_45_90m"
        case 1200..<2700: return "episode_20_45m"
        case 300..<1200: return "clip_5_20m"
        case 1..<300: return "short_under_5m"
        default: return "unknown"
        }
    }

    private static func ms(_ value: TimeInterval) -> Int { Int(value * 1000) }
    private static func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 }
}

private enum ProbeSession {
    /// 直连：过滤掉代理，测源站真实响应。
    static let direct: URLSession = make(useProxy: false)
    /// 系统代理：和 App 中转的兜底路径一致。
    static let proxied: URLSession = make(useProxy: true)

    private static func make(useProxy: Bool) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        if !useProxy { configuration.connectionProxyDictionary = [:] }
        configuration.timeoutIntervalForRequest = 20
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }
}