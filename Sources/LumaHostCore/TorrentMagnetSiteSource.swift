import Foundation

/// 磁力站（网页）源：磁力猫这一系站点。
///
/// 抓取链路固定三步：
/// 1. 首页如果返回「点击继续」验证页，就 POST `act=challenge` 换一个 cookie；
/// 2. `/search?word=<base64(关键词)>` 拿结果列表（`<ul id="Search_list_wrapper">`）；
/// 3. 逐条打开 `/information/<id>`，解开页面里 base64 + 百分号编码的内嵌 HTML，取出磁力。
///
/// 选择器只对齐这套站点的结构；换站要重新对齐，所以这类源在设置里单独标「网页」。
enum MagnetSiteSource {
    private struct Entry {
        let path: String
        let title: String
        let sizeBytes: Int64
        let publishedAt: Date?
        /// 少数站把磁力直接放在列表里，这时就不必再抓详情页。
        var magnet: String? = nil
    }

    static func search(source: TorrentSourceConfig,
                       keyword: String,
                       page: Int = 1,
                       timeout: TimeInterval,
                       session: URLSession) async throws -> [TorrentSearchHit] {
        guard let root = rootURL(source.searchURLTemplate) else {
            throw TorrentSearchFailure.badURL
        }
        try await ensurePass(root: root, timeout: timeout, session: session)

        let encoded = Data(keyword.utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "")
        var components = URLComponents(url: root.appendingPathComponent("search"),
                                       resolvingAgainstBaseURL: false)
        var queryItems = [
            URLQueryItem(name: "word", value: encoded),
            URLQueryItem(name: "sort", value: "rele")
        ]
        // 站点翻页参数是 `p=`（页码从 1 开始），首页不带也能拿到同样的结果。
        if page > 1 { queryItems.append(URLQueryItem(name: "p", value: String(page))) }
        components?.queryItems = queryItems
        guard let searchURL = components?.url else { throw TorrentSearchFailure.badURL }

        let listHTML = try await text(searchURL, timeout: timeout, session: session)
        let entries = parseList(listHTML)
        guard !entries.isEmpty else { return [] }

        // 磁力只在详情页里：并发抓，每批 6 个，避免一次打十几个请求。
        var hits: [TorrentSearchHit] = []
        for chunk in stride(from: 0, to: entries.count, by: 6).map({
            Array(entries[$0..<min($0 + 6, entries.count)])
        }) {
            let batch = await withTaskGroup(of: TorrentSearchHit?.self) { group in
                for entry in chunk {
                    group.addTask {
                        if let magnet = entry.magnet {
                            return directHit(entry: entry, magnet: magnet, source: source)
                        }
                        return await detailHit(entry: entry, root: root, source: source,
                                               timeout: timeout, session: session)
                    }
                }
                var collected: [TorrentSearchHit] = []
                for await hit in group where hit != nil {
                    if let hit { collected.append(hit) }
                }
                return collected
            }
            hits.append(contentsOf: batch)
        }
        return hits
    }

    // MARK: - 站点入口

    /// 只保留 scheme + host：用户粘「首页 / 某个搜索结果页 / 带参数的地址」都能用。
    private static func rootURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.host != nil else { return nil }
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private static func ensurePass(root: URL,
                                   timeout: TimeInterval,
                                   session: URLSession) async throws {
        let home = try await data(root, timeout: timeout, session: session)
        guard let html = String(data: home, encoding: .utf8),
              html.contains("act=challenge") else { return }
        _ = try await data(root,
                           timeout: timeout,
                           session: session,
                           method: "POST",
                           body: Data("act=challenge".utf8))
    }

    // MARK: - 列表

    private static func parseList(_ html: String) -> [Entry] {
        var entries: [Entry] = []
        for block in matches(#"<li>(.*?)</li>"#, in: html, options: .dotMatchesLineSeparators) {
            guard let path = match(#"href="(/information/[A-Za-z0-9]+)""#, in: block, group: 1),
                  let rawTitle = match(#"class="SearchListTitle_result_title"[^>]*>(.*?)</a>"#,
                                       in: block, group: 1, options: .dotMatchesLineSeparators)
            else { continue }
            let title = plainText(rawTitle)
            guard !title.isEmpty else { continue }
            let size = match(#"文件大小：</em>\s*([^<]+)"#, in: block, group: 1)
                .map { bytes(from: $0) } ?? 0
            let date = match(#"(?:创建时间|收录时间)：</em>\s*([^<]+)"#, in: block, group: 1)
                .flatMap { parseDay($0) }
            entries.append(Entry(path: path, title: title, sizeBytes: size, publishedAt: date))
        }
        if entries.isEmpty {
            return inlineEntries(html)
        }
        return Array(entries.prefix(20))
    }

    /// 兜底：站点把 magnet 直接写进列表时，按锚文本 + 磁力配对，不再抓详情。
    private static func inlineEntries(_ html: String) -> [Entry] {
        let pattern = #"<a[^>]*href="(magnet:[^"]+)"[^>]*>(.*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: pattern,
                                                   options: [.dotMatchesLineSeparators]) else {
            return []
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        var entries: [Entry] = []
        for result in regex.matches(in: html, range: range) {
            guard result.numberOfRanges > 2,
                  let magnetRange = Range(result.range(at: 1), in: html),
                  let textRange = Range(result.range(at: 2), in: html) else { continue }
            let magnet = String(html[magnetRange])
            let title = plainText(String(html[textRange]))
            guard !title.isEmpty, magnet.contains("btih:") else { continue }
            entries.append(Entry(path: "", title: title, sizeBytes: 0,
                                 publishedAt: nil, magnet: magnet))
        }
        return Array(entries.prefix(20))
    }

    /// 列表里已经带磁力：直接成条目。
    private static func directHit(entry: Entry,
                                  magnet: String,
                                  source: TorrentSourceConfig) -> TorrentSearchHit? {
        guard let hash = match(#"btih:([A-Za-z0-9]{32,40})"#, in: magnet, group: 1) else {
            return nil
        }
        return TorrentSearchHit(title: entry.title,
                                infoHash: hash.lowercased(),
                                sizeBytes: entry.sizeBytes,
                                fileCount: nil,
                                seeders: nil,
                                leechers: nil,
                                publishedAt: entry.publishedAt,
                                magnet: magnet,
                                torrentURL: nil,
                                sourceID: source.id,
                                sourceName: source.name,
                                kind: nil)
    }

    // MARK: - 详情

    private static func detailHit(entry: Entry,
                                  root: URL,
                                  source: TorrentSourceConfig,
                                  timeout: TimeInterval,
                                  session: URLSession) async -> TorrentSearchHit? {
        let url = root.appendingPathComponent(entry.path.hasPrefix("/")
                                              ? String(entry.path.dropFirst())
                                              : entry.path)
        guard let html = try? await text(url, timeout: timeout, session: session),
              let magnet = magnet(fromDetail: html, title: entry.title) else { return nil }
        return TorrentSearchHit(title: entry.title,
                                infoHash: magnet.hash,
                                sizeBytes: entry.sizeBytes,
                                fileCount: nil,
                                seeders: nil,
                                leechers: nil,
                                publishedAt: entry.publishedAt,
                                magnet: magnet.url,
                                torrentURL: nil,
                                sourceID: source.id,
                                sourceName: source.name,
                                kind: nil)
    }

    /// 详情页把真正的 DOM 放在 `atob("…")` 里，再整体做了百分号编码。
    private static func magnet(fromDetail html: String, title: String) -> (url: String, hash: String)? {
        guard let blob = match(#"atob\(\s*["']([A-Za-z0-9+/=]+)["']\s*\)"#, in: html, group: 1),
              let decoded = Data(base64Encoded: blob),
              let encodedHTML = String(data: decoded, encoding: .utf8),
              let inner = encodedHTML.removingPercentEncoding,
              let hash = match(#"btih:([A-Za-z0-9]{32,40})"#, in: inner, group: 1)
        else { return nil }
        let normalized = hash.lowercased()
        let name = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? title
        return ("magnet:?xt=urn:btih:\(normalized)&dn=\(name)", normalized)
    }

    // MARK: - 网络

    private static func data(_ url: URL,
                             timeout: TimeInterval,
                             session: URLSession,
                             method: String = "GET",
                             body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
                         + "(KHTML, like Gecko) Chrome/120.0 Safari/537.36",
                         forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpBody = body
            request.setValue("application/x-www-form-urlencoded",
                             forHTTPHeaderField: "Content-Type")
        }
        return try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw TorrentSearchFailure.http(http.statusCode)
                }
                guard data.count <= 8 * 1024 * 1024 else {
                    throw TorrentSearchFailure.tooLarge
                }
                return data
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0.5, timeout) * 1_000_000_000))
                throw TorrentSearchFailure.timeout
            }
            guard let data = try await group.next() else { throw TorrentSearchFailure.timeout }
            group.cancelAll()
            return data
        }
    }

    private static func text(_ url: URL,
                             timeout: TimeInterval,
                             session: URLSession) async throws -> String {
        let raw = try await data(url, timeout: timeout, session: session)
        guard let html = String(data: raw, encoding: .utf8) else {
            throw TorrentSearchFailure.badPayload
        }
        return html
    }

    // MARK: - 文本小工具

    private static func matches(_ pattern: String,
                                in text: String,
                                options: NSRegularExpression.Options = []) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { result in
            guard let range = Range(result.range, in: text) else { return nil }
            return String(text[range])
        }
    }

    private static func match(_ pattern: String,
                              in text: String,
                              group: Int,
                              options: NSRegularExpression.Options = []) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let result = regex.firstMatch(in: text, range: range),
              result.numberOfRanges > group,
              let found = Range(result.range(at: group), in: text) else { return nil }
        let value = String(text[found]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// 搜索结果标题里有 `<em>` 高亮，按纯文本取。
    private static func plainText(_ html: String) -> String {
        var text = html.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"",
                        "&#39;": "'", "&nbsp;": " ", "&apos;": "'"]
        for (key, value) in entities {
            text = text.replacingOccurrences(of: key, with: value)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 「970 MB」「1.4 GB」这类站点写法转字节；认不出就 0。
    private static func bytes(from text: String) -> Int64 {
        let trimmed = text.uppercased().replacingOccurrences(of: " ", with: "")
        guard let numberRange = trimmed.range(of: #"[\d.]+"#, options: .regularExpression),
              let value = Double(trimmed[numberRange]) else { return 0 }
        let unit = String(trimmed[numberRange.upperBound...])
        let scale: Double
        switch unit {
        case "TB": scale = 1024 * 1024 * 1024 * 1024
        case "GB": scale = 1024 * 1024 * 1024
        case "MB": scale = 1024 * 1024
        case "KB": scale = 1024
        default: scale = 1
        }
        return Int64(value * scale)
    }

    /// 站点日期只有年月日，补成当天零点。
    private static func parseDay(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}