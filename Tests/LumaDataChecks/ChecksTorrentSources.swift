import Foundation
import LumaHostCore
import TestSupport

/// 自定义搜索源：配置兼容与 Torznab（Prowlarr / Jackett）解析。
///
/// 只用本地 stub 响应，不发真实请求：断言的是「地址怎么拼、RSS 怎么读、旧配置怎么兼容」。
func runTorrentSourceChecks() async {
    checkLegacyConfig()
    checkTorznabConfigRoundTrip()
    await checkTorznabParsing()
    await checkMagnetSiteParsing()
    await checkLiveMagnetSite()
}

/// 可选线上冒烟：`LUMA_LIVE_MAGNET_SITE=https://站点` 时真的搜一次。
/// 只断言「能连上、有结果」，不打印任何标题。
private func checkLiveMagnetSite() async {
    guard let endpoint = ProcessInfo.processInfo.environment["LUMA_LIVE_MAGNET_SITE"],
          !endpoint.isEmpty else { return }
    let source = TorrentSourceConfig(name: "线上磁力站",
                                     searchURLTemplate: endpoint,
                                     kind: .magnetSite)
    let query = ProcessInfo.processInfo.environment["LUMA_LIVE_MAGNET_QUERY"] ?? "ubuntu"
    let response = await TorrentSearchService().search(query: query,
                                                       sources: [source],
                                                       sourceID: source.id)
    expectEqual(response.errors.count, 0, "线上磁力站可访问")
    expect(!response.hits.isEmpty, "线上磁力站能搜到结果")
    print("线上磁力站「\(query)」命中 \(response.hits.count) 条，"
          + "其中 \(response.hits.filter { $0.magnet != nil }.count) 条带磁力")

    // 翻页：第二页应该有结果，且与第一页不是同一批。
    let second = await TorrentSearchService().search(query: query,
                                                      sources: [source],
                                                      sourceID: source.id,
                                                      page: 2)
    expect(!second.hits.isEmpty, "线上磁力站第二页有结果")
    let firstHashes = Set(response.hits.compactMap { $0.infoHash })
    let secondHashes = Set(second.hits.compactMap { $0.infoHash })
    expect(firstHashes.isDisjoint(with: secondHashes), "第二页与第一页不重复")
}

/// 旧配置（没有 kind / apiKey 两个字段）必须还能读成 JSON 源。
private func checkLegacyConfig() {
    let legacy = """
    {"id":"s1","name":"旧源","searchURLTemplate":"https://example.com/a?q={query}","enabled":true}
    """
    guard let data = legacy.data(using: .utf8),
          let decoded = try? JSONDecoder().decode(TorrentSourceConfig.self, from: data) else {
        expect(false, "旧配置应能解码")
        return
    }
    expectEqual(decoded.resolvedKind, .json, "旧配置没有 kind 时按 JSON 处理")
    expect(decoded.apiKey == nil, "旧配置没有 apiKey 时不凭空补值")
}

private func checkTorznabConfigRoundTrip() {
    let source = TorrentSourceConfig(name: "Prowlarr",
                                     searchURLTemplate: "http://127.0.0.1:9696/1/api?apikey={apikey}&t=search&q={query}",
                                     kind: .torznab,
                                     apiKey: "k-123")
    guard let data = try? JSONEncoder().encode(source),
          let back = try? JSONDecoder().decode(TorrentSourceConfig.self, from: data) else {
        expect(false, "Torznab 配置应能往返")
        return
    }
    expectEqual(back.resolvedKind, .torznab, "kind 往返不丢")
    expectEqual(back.apiKey ?? "", "k-123", "apiKey 往返不丢")
}

private func checkTorznabParsing() async {
    let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:torznab="http://torznab.com/schemas/2015/feed">
      <channel>
        <item>
          <title>Demo.Show.2024.2160p.WEB-DL</title>
          <guid>https://indexer.test/download/1</guid>
          <link>https://indexer.test/download/1.torrent</link>
          <enclosure url="https://indexer.test/download/1.torrent" length="1024"
                     type="application/x-bittorrent"/>
          <size>123456789</size>
          <pubDate>Mon, 01 Jan 2024 10:00:00 +0000</pubDate>
          <torznab:attr name="seeders" value="128"/>
          <torznab:attr name="peers" value="140"/>
          <torznab:attr name="infohash" value="ABCDEF0123456789ABCDEF0123456789ABCDEF01"/>
          <torznab:attr name="category" value="2040"/>
        </item>
        <item>
          <title>Demo.Magnet.Only</title>
          <link>magnet:?xt=urn:btih:1111111111111111111111111111111111111111</link>
          <torznab:attr name="seeders" value="5"/>
          <torznab:attr name="category" value="5040"/>
        </item>
      </channel>
    </rss>
    """
    TorznabStubState.shared.reset(body: xml)

    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [TorznabStub.self]
    let service = TorrentSearchService(session: URLSession(configuration: config))
    let source = TorrentSourceConfig(name: "Stub",
                                     searchURLTemplate: "http://stub.local/api?q={query}",
                                     kind: .torznab,
                                     apiKey: "secret-key")

    let response = await service.search(query: "demo show",
                                        sources: [source],
                                        sourceID: source.id)

    expectEqual(response.hits.count, 2, "两条 item 都解析出来")
    expectEqual(response.errors.count, 0, "stub 返回正常时没有源错误")

    let first = response.hits.first { $0.title.hasPrefix("Demo.Show") }
    if let first {
        expectEqual(first.sizeBytes, 123_456_789, "size 取自 <size>")
        expectEqual(first.seeders ?? -1, 128, "seeders 取自 torznab:attr")
        expectEqual(first.leechers ?? -1, 12, "leechers 由 peers - seeders 推出")
        expectEqual(first.infoHash, "abcdef0123456789abcdef0123456789abcdef01",
                    "infohash 统一小写")
        expectEqual(first.torrentURL?.absoluteString ?? "",
                    "https://indexer.test/download/1.torrent", "下载地址取自 <link>")
        expectEqual(first.kind, .movie, "分类 2040 归到电影")
        expect(first.publishedAt != nil, "pubDate 能解析成日期")
        expectEqual(first.sourceName ?? "", "Stub", "命中带上来源名")
    } else {
        expect(false, "应解析出第一条结果")
    }

    let second = response.hits.first { $0.title.hasPrefix("Demo.Magnet") }
    if let second {
        expectEqual(second.magnet ?? "",
                    "magnet:?xt=urn:btih:1111111111111111111111111111111111111111",
                    "magnet 直接取自 <link>")
        expectEqual(second.kind, .series, "分类 5040 归到剧集")
    } else {
        expect(false, "应解析出第二条结果")
    }

    // API Key 单独填时要追加到地址上，关键词要被编码。
    let requested = TorznabStubState.shared.lastURLString
    expect(requested.contains("q=demo%20show"), "关键词按 URL 编码拼进地址")
    expect(requested.contains("apikey=secret-key"), "没有 {apikey} 占位时追加 API Key")
}

/// 网页磁力站：验证页 → 搜索列表 → 详情页内嵌磁力 的整条链路。
private func checkMagnetSiteParsing() async {
    let inner = """
    <h1 class="Information_title">Demo.Title</h1>
    <div class="Information_magnet_wrapper"><a href="magnet:?xt=urn:btih:\
    7C7DCA2AC0D75C3526FB21FD52B260E6967719E" id="down-url">magnet</a></div>
    <div>文件大小：<b>970 MB</b><br/>创建时间：<b >2017-09-10</b><br/></div>
    """
    let encoded = inner.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? inner
    let blob = Data(encoded.utf8).base64EncodedString()
    let detail = """
    <html><body><script>document.write(decodeURIComponent(atob("\(blob)")));</script></body></html>
    """
    let search = """
    <ul id="Search_list_wrapper">
      <li><div class="Search_title_wrapper"><div class="SearchListTitle_list_title">\
    <a style="border-bottom:none;" href="/information/a1" \
    class="SearchListTitle_result_title"><em>demo</em> result one</a></div></div>\
    <div class="Search_list_info"><span class="Search_result_type">\
    <i class="iconfont icon-citie Search_icon_citie"></i>90</span>\
    <em>文件大小：</em>970 MB<em>创建时间：</em>2017-09-10<em>文件格式：</em>.iso</div></li>
      <li><div class="Search_title_wrapper"><div class="SearchListTitle_list_title">\
    <a href="/information/a2" class="SearchListTitle_result_title">result two</a></div></div>\
    <div class="Search_list_info"><em>文件大小：</em>1.4 GB<em>创建时间：</em>2024-05-01</div></li>
    </ul>
    """
    let challenge = """
    <html><body><a class="challenge-c" href="javascript:;">click</a>
    <script>fetch("",{method:"POST",body:"act=challenge"})</script></body></html>
    """

    MagnetSiteStubState.shared.reset(search: search, detail: detail, challenge: challenge)
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MagnetSiteStub.self]
    let service = TorrentSearchService(session: URLSession(configuration: config))
    let source = TorrentSourceConfig(name: "磁力站",
                                     searchURLTemplate: "https://site.test/some/page?x=1",
                                     kind: .magnetSite)

    let response = await service.search(query: "demo", sources: [source], sourceID: source.id)

    expectEqual(response.hits.count, 2, "两条搜索结果都拿到磁力")
    expectEqual(response.errors.count, 0, "正常返回时没有源错误")

    let first = response.hits.first { $0.title.contains("result one") }
    if let first {
        expectEqual(first.infoHash, "7c7dca2ac0d75c3526fb21fd52b260e6967719e",
                    "详情页里的 infohash 小写保留")
        expect(first.magnet?.hasPrefix("magnet:?xt=urn:btih:7c7dca2ac0d75c3526fb21fd52b260e6967719e") == true,
               "magnet 按 hash 重新拼好")
        expectEqual(first.sizeBytes, 970 * 1024 * 1024, "列表里的 970 MB 换成字节")
        expect(first.publishedAt != nil, "列表里的创建时间能解析")
        expectEqual(first.title, "demo result one", "标题去掉 <em> 高亮后取纯文本")
    } else {
        expect(false, "应解析出第一条结果")
    }

    let requests = MagnetSiteStubState.shared.requests
    expect(requests.contains { $0.hasPrefix("POST https://site.test") }, "先过验证页（POST act=challenge）")
    expect(requests.contains { $0.contains("/search?word=") }, "搜索走 /search?word=<base64>")
    expect(requests.contains { $0.contains("/information/a1") }, "详情页逐条抓取")

    // 翻页：第二页要在地址上带 `p=2`（站点页码参数）。
    _ = await service.search(query: "demo", sources: [source], sourceID: source.id, page: 2)
    expect(MagnetSiteStubState.shared.requests.contains { $0.contains("p=2") }, "翻页请求带上 p=2")
}

/// 网页磁力站的 URLProtocol：按路径路由验证页 / 搜索页 / 详情页，并记录请求。
private final class MagnetSiteStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let state = MagnetSiteStubState.shared
        let url = request.url ?? URL(string: "https://site.test/")!
        state.record(method: request.httpMethod ?? "GET", url: url)

        let body: String
        if request.httpMethod == "POST" {
            body = #"{"code":1}"#
        } else if url.path == "/" || url.path.isEmpty {
            body = state.challenge
        } else if url.path.hasPrefix("/information/") {
            body = state.detail
        } else {
            body = state.search
        }

        let response = HTTPURLResponse(url: url,
                                       statusCode: 200,
                                       httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "text/html; charset=utf-8"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class MagnetSiteStubState: @unchecked Sendable {
    static let shared = MagnetSiteStubState()

    private let lock = NSLock()
    private var storedSearch = ""
    private var storedDetail = ""
    private var storedChallenge = ""
    private var storedRequests: [String] = []

    var search: String { lock.lock(); defer { lock.unlock() }; return storedSearch }
    var detail: String { lock.lock(); defer { lock.unlock() }; return storedDetail }
    var challenge: String { lock.lock(); defer { lock.unlock() }; return storedChallenge }
    var requests: [String] { lock.lock(); defer { lock.unlock() }; return storedRequests }

    func reset(search: String, detail: String, challenge: String) {
        lock.lock(); defer { lock.unlock() }
        storedSearch = search
        storedDetail = detail
        storedChallenge = challenge
        storedRequests = []
    }

    func record(method: String, url: URL) {
        lock.lock(); defer { lock.unlock() }
        storedRequests.append("\(method) \(url.absoluteString)")
    }
}

/// 极简 URLProtocol：固定返回一段 XML，并记下最后一次请求地址。
private final class TorznabStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let state = TorznabStubState.shared
        state.record(url: request.url)
        let response = HTTPURLResponse(url: request.url ?? URL(string: "http://stub.local")!,
                                       statusCode: 200,
                                       httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/rss+xml"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(state.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class TorznabStubState: @unchecked Sendable {
    static let shared = TorznabStubState()

    private let lock = NSLock()
    private var storedBody = ""
    private var lastURL: URL?

    var body: String {
        lock.lock(); defer { lock.unlock() }
        return storedBody
    }

    var lastURLString: String {
        lock.lock(); defer { lock.unlock() }
        return lastURL?.absoluteString ?? ""
    }

    func reset(body: String) {
        lock.lock(); defer { lock.unlock() }
        storedBody = body
        lastURL = nil
    }

    func record(url: URL?) {
        lock.lock(); defer { lock.unlock() }
        lastURL = url
    }
}