import Foundation

// 磁力搜索：内置 Internet Archive 公共领域片库 + 用户自定义 JSON 源。
//
// 主机侧把搜索做成服务（`/v1/torrent/search` 复用），Mac 页面直接调用同一个实现；
// 每个源独立超时、失败互不影响。

// MARK: - 模型

public struct TorrentSearchHit: Codable, Sendable, Equatable, Identifiable {
    public var title: String
    public var infoHash: String?
    public var sizeBytes: Int64
    public var fileCount: Int?
    public var seeders: Int?
    public var leechers: Int?
    public var publishedAt: Date?
    public var magnet: String?
    public var torrentURL: URL?
    public var sourceID: String
    public var sourceName: String?
    /// 源直接声明的内容类型（内置 IA 片库固定为电影）；nil 时按标题推断。
    public var kind: TorrentMediaKind?

    public var id: String {
        "\(sourceID)#\(infoHash ?? title)#\(sizeBytes)"
    }

    public init(title: String,
                infoHash: String? = nil,
                sizeBytes: Int64 = 0,
                fileCount: Int? = nil,
                seeders: Int? = nil,
                leechers: Int? = nil,
                publishedAt: Date? = nil,
                magnet: String? = nil,
                torrentURL: URL? = nil,
                sourceID: String,
                sourceName: String? = nil,
                kind: TorrentMediaKind? = nil) {
        self.title = title
        self.infoHash = infoHash
        self.sizeBytes = sizeBytes
        self.fileCount = fileCount
        self.seeders = seeders
        self.leechers = leechers
        self.publishedAt = publishedAt
        self.magnet = magnet
        self.torrentURL = torrentURL
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.kind = kind
    }
}

/// 自定义搜索源的协议形态。
///
/// - `json`：直接返回 JSON 数组（或 `{results:[…]}` / `{hits:[…]}` 包一层）。
/// - `torznab`：Prowlarr / Jackett 的 Torznab 接口，返回 RSS + `<torznab:attr>`。
/// - `magnetSite`：没有接口的网页磁力站，按站点结构抓列表与详情页里的磁力。
public enum TorrentSourceKind: String, Codable, Sendable, CaseIterable {
    case json
    case torznab
    case magnetSite

    public var title: String {
        switch self {
        case .json: return "JSON 接口"
        case .torznab: return "Torznab（Prowlarr / Jackett）"
        case .magnetSite: return "磁力站（网页）"
        }
    }

    public var shortTitle: String {
        switch self {
        case .json: return "JSON"
        case .torznab: return "Torznab"
        case .magnetSite: return "网页"
        }
    }
}

/// 自定义搜索源：JSON 接口或 Torznab（Prowlarr / Jackett）。
///
/// JSON 元素字段：`title`、`magnet` / `torrent`、`sizeBytes`、`seeders`、`leechers`、`publishedAt`。
/// 搜索地址里的 `{query}` 会替换成 URL 编码后的关键词；Torznab 源还支持 `{apikey}`。
public struct TorrentSourceConfig: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var searchURLTemplate: String
    public var enabled: Bool
    /// 源类型；旧配置没有这个字段时按 JSON 处理。
    public var kind: TorrentSourceKind?
    /// Torznab 的 API Key（模板里也可以写 `{apikey}`，两者选一）。
    public var apiKey: String?

    public var resolvedKind: TorrentSourceKind { kind ?? .json }

    public init(id: String = UUID().uuidString,
                name: String,
                searchURLTemplate: String,
                enabled: Bool = true,
                kind: TorrentSourceKind? = nil,
                apiKey: String? = nil) {
        self.id = id
        self.name = name
        self.searchURLTemplate = searchURLTemplate
        self.enabled = enabled
        self.kind = kind
        self.apiKey = apiKey
    }
}

public struct TorrentSearchSourceInfo: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var isBuiltIn: Bool

    public init(id: String, name: String, isBuiltIn: Bool) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
    }
}

public struct TorrentSearchSourceError: Codable, Sendable, Equatable, Identifiable {
    public var id: String { sourceID }
    public var sourceID: String
    public var sourceName: String
    public var message: String

    public init(sourceID: String, sourceName: String, message: String) {
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.message = message
    }
}

public struct TorrentSearchResponse: Codable, Sendable, Equatable {
    public var hits: [TorrentSearchHit]
    public var errors: [TorrentSearchSourceError]

    public init(hits: [TorrentSearchHit] = [], errors: [TorrentSearchSourceError] = []) {
        self.hits = hits
        self.errors = errors
    }
}

/// 自定义源持久化：App 与主机服务（同机）共用同一个 UserDefaults 键。
public enum TorrentSourceStorage {
    public static let defaultsKey = "luma.torrent.customSources.v1"

    public static func load() -> [TorrentSourceConfig] {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let list = try? JSONDecoder().decode([TorrentSourceConfig].self, from: data) else {
            return []
        }
        return list
    }

    public static func save(_ sources: [TorrentSourceConfig]) {
        guard let data = try? JSONEncoder().encode(sources) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
    }
}

// MARK: - 服务

public struct TorrentSearchService: @unchecked Sendable {
    public static let internetArchiveID = "internet-archive"
    public static let internetArchiveName = "Internet Archive"

    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func availableSources() -> [TorrentSearchSourceInfo] {
        let builtIn = TorrentSearchSourceInfo(id: Self.internetArchiveID,
                                              name: Self.internetArchiveName,
                                              isBuiltIn: true)
        return [builtIn] + TorrentSourceStorage.load().map {
            TorrentSearchSourceInfo(id: $0.id, name: $0.name, isBuiltIn: false)
        }
    }

    /// 搜索。`sourceID` 为空时查全部启用的源；`page` 是翻页页码（从 1 开始）。
    public func search(query: String,
                       sources: [TorrentSourceConfig]? = nil,
                       sourceID: String? = nil,
                       page: Int = 1,
                       timeout: TimeInterval = 8) async -> TorrentSearchResponse {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return TorrentSearchResponse() }

        let customSources = (sources ?? TorrentSourceStorage.load()).filter { $0.enabled }
        let includeBuiltIn = sourceID == nil || sourceID == Self.internetArchiveID
        let selectedCustom = sourceID.map { id in customSources.filter { $0.id == id } } ?? customSources

        struct Outcome: Sendable {
            var hits: [TorrentSearchHit]
            var error: TorrentSearchSourceError?
        }

        return await withTaskGroup(of: Outcome.self) { group in
            if includeBuiltIn {
                group.addTask {
                    do {
                        let hits = try await Self.searchInternetArchive(keyword: keyword,
                                                                        page: page,
                                                                        timeout: timeout,
                                                                        session: session)
                        return Outcome(hits: hits, error: nil)
                    } catch {
                        return Outcome(hits: [], error: TorrentSearchSourceError(
                            sourceID: Self.internetArchiveID,
                            sourceName: Self.internetArchiveName,
                            message: Self.describe(error)))
                    }
                }
            }
            for source in selectedCustom {
                group.addTask {
                    do {
                        let hits = try await Self.searchCustom(source: source,
                                                               keyword: keyword,
                                                               page: page,
                                                               timeout: timeout,
                                                               session: session)
                        return Outcome(hits: hits, error: nil)
                    } catch {
                        return Outcome(hits: [], error: TorrentSearchSourceError(
                            sourceID: source.id,
                            sourceName: source.name,
                            message: Self.describe(error)))
                    }
                }
            }

            var response = TorrentSearchResponse()
            for await outcome in group {
                response.hits.append(contentsOf: outcome.hits)
                if let error = outcome.error { response.errors.append(error) }
            }
            return response
        }
    }

    // MARK: - Internet Archive

    private static func searchInternetArchive(keyword: String,
                                              page: Int = 1,
                                              timeout: TimeInterval,
                                              session: URLSession) async throws -> [TorrentSearchHit] {
        var components = URLComponents(string: "https://archive.org/advancedsearch.php")!
        let archiveQuery = "collection:feature_films AND (\(keyword))"
        components.queryItems = [
            URLQueryItem(name: "q", value: archiveQuery),
            URLQueryItem(name: "fl[]", value: "identifier"),
            URLQueryItem(name: "fl[]", value: "title"),
            URLQueryItem(name: "fl[]", value: "year"),
            URLQueryItem(name: "fl[]", value: "downloads"),
            URLQueryItem(name: "rows", value: "30"),
            URLQueryItem(name: "page", value: String(max(1, page))),
            URLQueryItem(name: "output", value: "json")
        ]
        guard let url = components.url else { throw TorrentSearchFailure.badURL }
        let data = try await fetch(url: url, timeout: timeout, session: session)
        let decoded = try JSONDecoder().decode(IAResponse.self, from: data)

        return decoded.response.docs.compactMap { doc in
            guard let identifier = doc.identifier?.value, !identifier.isEmpty else { return nil }
            let encoded = identifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? identifier
            let torrent = URL(string: "https://archive.org/download/\(encoded)/\(encoded)_archive.torrent")
            return TorrentSearchHit(title: doc.title?.value ?? identifier,
                                    infoHash: nil,
                                    sizeBytes: 0,
                                    fileCount: nil,
                                    seeders: nil,
                                    leechers: nil,
                                    publishedAt: yearDate(doc.year?.value),
                                    magnet: nil,
                                    torrentURL: torrent,
                                    sourceID: internetArchiveID,
                                    sourceName: internetArchiveName,
                                    kind: .movie)
        }
    }

    private struct IAResponse: Decodable {
        struct Response: Decodable {
            var docs: [Doc]
        }
        struct Doc: Decodable {
            var identifier: FlexibleString?
            var title: FlexibleString?
            var year: FlexibleInt?
        }
        var response: Response
    }

    // MARK: - 自定义源

    private static func searchCustom(source: TorrentSourceConfig,
                                     keyword: String,
                                     page: Int = 1,
                                     timeout: TimeInterval,
                                     session: URLSession) async throws -> [TorrentSearchHit] {
        if source.resolvedKind == .torznab {
            return try await searchTorznab(source: source,
                                           keyword: keyword,
                                           page: page,
                                           timeout: timeout,
                                           session: session)
        }
        if source.resolvedKind == .magnetSite {
            return try await MagnetSiteSource.search(source: source,
                                                     keyword: keyword,
                                                     page: page,
                                                     timeout: timeout,
                                                     session: session)
        }
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        var text = source.searchURLTemplate.replacingOccurrences(of: "{query}", with: encoded)
        // 支持 `{page}` 占位；模板没写就只能拿第一页。
        if page > 1 {
            guard text.contains("{page}") else { return [] }
            text = text.replacingOccurrences(of: "{page}", with: String(page))
        } else {
            text = text.replacingOccurrences(of: "{page}", with: "1")
        }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw TorrentSearchFailure.badURL
        }
        let data = try await fetch(url: url, timeout: timeout, session: session)
        let items: [CustomHit]
        if let list = try? JSONDecoder().decode([CustomHit].self, from: data) {
            items = list
        } else {
            let envelope = try JSONDecoder().decode(CustomEnvelope.self, from: data)
            items = envelope.results ?? envelope.hits ?? []
        }
        return items.compactMap { item in
            let title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else { return nil }
            let magnet = item.magnet ?? item.infoHash.map { hash in
                "magnet:?xt=urn:btih:\(hash)&dn=\(title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? title)"
            }
            let torrentURL = (item.torrent ?? item.url).flatMap { URL(string: $0) }
            guard magnet != nil || torrentURL != nil else { return nil }
            return TorrentSearchHit(title: title,
                                    infoHash: item.infoHash,
                                    sizeBytes: item.sizeBytes ?? item.size ?? 0,
                                    fileCount: item.fileCount,
                                    seeders: item.seeders,
                                    leechers: item.leechers,
                                    publishedAt: parseDate(item.publishedAt ?? item.published),
                                    magnet: magnet,
                                    torrentURL: torrentURL,
                                    sourceID: source.id,
                                    sourceName: source.name,
                                    kind: item.kind.flatMap { TorrentMediaKind(rawValue: $0) })
        }
    }

    // MARK: - Torznab（Prowlarr / Jackett）

    /// 把模板拼成 Torznab 搜索地址。
    ///
    /// 模板必须带 `{query}`；`{apikey}` 可以写在模板里，也可以单独填 API Key 由这里追加。
    private static func torznabURL(source: TorrentSourceConfig,
                                   keyword: String,
                                   page: Int = 1) -> URL? {
        let template = source.searchURLTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !template.isEmpty, template.contains("{query}") else { return nil }
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let key = (source.apiKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let encodedKey = key.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? key
        var text = template
            .replacingOccurrences(of: "{query}", with: encoded)
            .replacingOccurrences(of: "{apikey}", with: encodedKey)
        if !key.isEmpty,
           !template.contains("{apikey}"),
           !text.lowercased().contains("apikey=") {
            text += (text.contains("?") ? "&" : "?") + "apikey=\(encodedKey)"
        }
        // Torznab 用 offset / limit 翻页（Prowlarr 与 Jackett 都认）。
        if page > 1, !text.lowercased().contains("offset=") {
            text += (text.contains("?") ? "&" : "?") + "limit=50&offset=\((page - 1) * 50)"
        }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    private static func searchTorznab(source: TorrentSourceConfig,
                                      keyword: String,
                                      page: Int = 1,
                                      timeout: TimeInterval,
                                      session: URLSession) async throws -> [TorrentSearchHit] {
        guard let url = torznabURL(source: source, keyword: keyword, page: page) else {
            throw TorrentSearchFailure.badURL
        }
        let data = try await fetch(url: url,
                                   timeout: timeout,
                                   session: session,
                                   accept: "application/rss+xml, application/xml, text/xml, */*")
        let parser = TorznabFeedParser()
        let xml = XMLParser(data: data)
        xml.delegate = parser
        guard xml.parse() else { throw TorrentSearchFailure.badPayload }

        return parser.items.compactMap { item in
            let title = (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            var magnet = item.magnet
            var torrent: URL?
            if let link = item.link, !link.isEmpty {
                if link.lowercased().hasPrefix("magnet:") {
                    if magnet == nil { magnet = link }
                } else if let url = URL(string: link) {
                    torrent = url
                }
            }
            if torrent == nil, let enclosure = item.enclosure {
                torrent = URL(string: enclosure)
            }
            let hash = item.infoHash?.lowercased()
            if magnet == nil, let hash, !hash.isEmpty {
                let name = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? title
                magnet = "magnet:?xt=urn:btih:\(hash)&dn=\(name)"
            }
            guard magnet != nil || torrent != nil else { return nil }
            return TorrentSearchHit(title: title,
                                    infoHash: hash,
                                    sizeBytes: item.size ?? 0,
                                    fileCount: nil,
                                    seeders: item.seeders,
                                    leechers: item.leechers,
                                    publishedAt: parseDate(item.published),
                                    magnet: magnet,
                                    torrentURL: torrent,
                                    sourceID: source.id,
                                    sourceName: source.name,
                                    kind: item.kind)
        }
    }

    /// Torznab（Newznab 兼容）RSS 解析：标题、大小、下载地址、做种数与发布时间都在
    /// `<item>` 与 `<torznab:attr name="…">` 里；不同索引器用的是 `torznab:` / `newznab:` 前缀。
    private final class TorznabFeedParser: NSObject, XMLParserDelegate {
        struct Item {
            var title: String?
            var link: String?
            var enclosure: String?
            var magnet: String?
            var infoHash: String?
            var size: Int64?
            var seeders: Int?
            var leechers: Int?
            var published: String?
            var category: String?
            var kind: TorrentMediaKind?
        }

        private(set) var items: [Item] = []
        private var current: Item?
        private var buffer = ""

        func parser(_ parser: XMLParser,
                    didStartElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            buffer = ""
            switch elementName {
            case "item":
                current = Item()
            case "enclosure":
                if let url = attributeDict["url"], current?.enclosure == nil {
                    current?.enclosure = url
                }
            case "torznab:attr", "newznab:attr":
                apply(attributeDict)
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            buffer += string
        }

        func parser(_ parser: XMLParser,
                    didEndElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?) {
            guard current != nil else {
                buffer = ""
                return
            }
            let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            switch elementName {
            case "title":
                if current?.title == nil { current?.title = value }
            case "link":
                // <link> 才是下载地址；有的索引器把它放在 <guid> 后面，不能被 guid 抢先占位。
                if !value.isEmpty { current?.link = value }
            case "guid":
                if !value.isEmpty, current?.link == nil { current?.link = value }
            case "size":
                if let bytes = Int64(value) { current?.size = bytes }
            case "pubDate":
                current?.published = value
            case "torrent:magnetURI", "magnetURI":
                if !value.isEmpty { current?.magnet = value }
            case "category":
                if !value.isEmpty, current?.category == nil { current?.category = value }
            case "item":
                if let item = current { items.append(item) }
                current = nil
            default:
                break
            }
            buffer = ""
        }

        private func apply(_ attributes: [String: String]) {
            guard let name = attributes["name"]?.lowercased(),
                  let value = attributes["value"],
                  !value.isEmpty else { return }
            switch name {
            case "seeders":
                current?.seeders = Int(value)
            case "leechers":
                current?.leechers = Int(value)
            case "peers":
                if let peers = Int(value) {
                    let seeds = current?.seeders ?? 0
                    if current?.leechers == nil { current?.leechers = max(0, peers - seeds) }
                }
            case "size":
                if let bytes = Int64(value) { current?.size = bytes }
            case "infohash":
                current?.infoHash = value
            case "magneturl":
                if current?.magnet == nil { current?.magnet = value }
            case "category":
                mapCategory(value)
            default:
                break
            }
        }

        /// Torznab 分类号是 Newznab 的层级编号：2000 系列影视、5000 系列剧集。
        private func mapCategory(_ raw: String) {
            guard let code = Int(raw) else { return }
            switch code {
            case 2000..<3000:
                current?.kind = .movie
            case 5000..<6000:
                current?.kind = .series
            default:
                break
            }
        }
    }

    private struct CustomHit: Decodable {
        var title: String?
        var magnet: String?
        var torrent: String?
        var url: String?
        var infoHash: String?
        var size: Int64?
        var sizeBytes: Int64?
        var seeders: Int?
        var leechers: Int?
        var fileCount: Int?
        var kind: String?
        var publishedAt: String?
        var published: String?
    }

    private struct CustomEnvelope: Decodable {
        var results: [CustomHit]?
        var hits: [CustomHit]?
    }

    // MARK: - 网络

    private static func fetch(url: URL, timeout: TimeInterval, session: URLSession,
                              accept: String = "application/json") async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(accept, forHTTPHeaderField: "Accept")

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
            guard let data = try await group.next() else {
                throw TorrentSearchFailure.timeout
            }
            group.cancelAll()
            return data
        }
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case TorrentSearchFailure.timeout: return "超时"
        case TorrentSearchFailure.badURL: return "地址无效"
        case TorrentSearchFailure.tooLarge: return "返回内容过大"
        case TorrentSearchFailure.badPayload: return "返回格式不认识"
        case TorrentSearchFailure.http(let code): return "HTTP \(code)"
        case is DecodingError: return "返回格式不认识"
        default: return error.localizedDescription
        }
    }

    private static func yearDate(_ year: Int?) -> Date? {
        guard let year else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: 1, day: 1))
    }

    private static func parseDate(_ text: String?) -> Date? {
        guard let text, !text.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        // Torznab / RSS 的 pubDate 是 RFC 822（Mon, 01 Jan 2024 00:00:00 +0000）。
        if let date = rfc822Formatter.date(from: text) { return date }
        if let year = Int(text.prefix(4)) { return yearDate(year) }
        return nil
    }

    private static let rfc822Formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter
    }()
}

enum TorrentSearchFailure: Error {
    case timeout
    case badURL
    case tooLarge
    case badPayload
    case http(Int)
}

// MARK: - 宽松解码

/// IA 的字段有时是字符串、有时是数组：两种都收。
private struct FlexibleString: Decodable {
    var value: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let text = try? container.decode(String.self) {
            value = text
        } else if let list = try? container.decode([String].self) {
            value = list.first
        } else {
            value = nil
        }
    }
}

private struct FlexibleInt: Decodable {
    var value: Int?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Int.self) {
            value = number
        } else if let text = try? container.decode(String.self), let number = Int(text.prefix(4)) {
            value = number
        } else if let list = try? container.decode([Int].self) {
            value = list.first
        } else {
            value = nil
        }
    }
}