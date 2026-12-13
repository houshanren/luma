import Foundation
import LumaDomain
import LumaPersistence
import TestSupport

/// 数据层检查：领域模型（格式判定、地点聚类、路径分片）与持久化（SQLite、图库元数据）的边界行为。

func makePhoto(_ name: String,
               latitude: Double? = nil,
               longitude: Double? = nil,
               city: String? = nil) -> PhotoItem {
    PhotoItem(filename: "\(name).jpg",
              originalName: "\(name).jpg",
              capturedAt: Date(timeIntervalSince1970: 1_700_000_000),
              pixelWidth: 100,
              pixelHeight: 100,
              fileSize: 1024,
              latitude: latitude,
              longitude: longitude,
              placeCity: city)
}

/// 跨端分享格式与凭据键名：S1 / S6 的共享层断言。
/// 这两处一旦漂移，mac 导出的文件在手机上会被判「格式不正确」，或换端读不到同一把钥匙串。
func runSharedFormatChecks() {
    // S1：编码出来的外壳带着真源里的格式标记与版本
    let payload = SourceTransferJSON.encode(SourceTransferScope.networkCinema,
                                            items: ["a", "b"])
    expect(payload != nil, "分享包能编码")
    let header = payload.flatMap { SourceTransferJSON.header(of: $0) }
    expectEqual(header?.format, "luma.sources", "格式标记来自共享常量")
    expectEqual(header?.version, 1, "版本号来自共享常量")
    expectEqual(header?.scope, .networkCinema, "外壳里的范围可读回")

    // 同范围解码
    if let payload {
        switch SourceTransferJSON.decode(String.self, from: payload, expecting: .networkCinema) {
        case .success(let items): expectEqual(items, ["a", "b"], "同范围解码拿到条目")
        case .failure(let error): expect(false, "同范围解码不该失败：\(error.message)")
        }
    }

    // 跨范围：文案必须点出真实范围与要去的页面
    if let payload {
        switch SourceTransferJSON.decode(String.self, from: payload, expecting: .catalogResource) {
        case .success:
            expect(false, "范围不匹配必须拒绝")
        case .failure(let error):
            expect(error.message.contains("网络影院"), "错误提示里带着文件真实范围")
            expect(error.message.contains("请到「网络影院」页面"), "错误提示指向正确的入口")
        }
    }

    // 版本过新：拒绝，并区别于格式错误
    let future = """
    {"format":"luma.sources","version":2,"scope":"television",\
    "exportedAt":"2026-12-03T00:00:00Z","items":[]}
    """
    if let data = future.data(using: .utf8) {
        expectEqual(SourceTransferJSON.header(of: data)?.version, 2, "更高版本仍能读出外壳")
        switch SourceTransferJSON.decode(String.self, from: data, expecting: .television) {
        case .success:
            expect(false, "更高版本必须拒绝")
        case .failure(let error):
            expect(error.message.contains("版本过新"), "更高版本给出升级提示")
        }
    }

    // 三类范围的标题唯一来源
    expectEqual(SourceTransferScope.allCases.map(\.title),
                ["网络资源", "网络影院", "网络电视"], "三类范围的标题")

    // S6：三端读写同一把钥匙串
    expectEqual(CredentialVaultFormat.service, "com.baymax.luma.credentials", "保险库 service")
    expectEqual(CredentialVaultFormat.account, "vault", "保险库 account")
    let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    expectEqual(CredentialVaultFormat.cloudPassword(id: id),
                "cloud.password.11111111-2222-3333-4444-555555555555", "网盘密码键")
    expectEqual(CredentialVaultFormat.scraperTMDBKey, "cinema.scraper_tmdb_api_key", "TMDB 键")
    expectEqual(CredentialVaultFormat.scraperDoubanCookie, "cinema.scraper_douban_cookie", "豆瓣键")

    // 值格式：`[String: Data]` 往返不丢字节
    let storage: [String: Data] = [
        CredentialVaultFormat.cloudPassword(id: id): Data([0x00, 0x01, 0xFF]),
        CredentialVaultFormat.scraperTMDBKey: Data("secret".utf8)
    ]
    let encoded = CredentialVaultFormat.encode(storage)
    expect(encoded != nil, "保险库能编码")
    expectEqual(encoded.flatMap { CredentialVaultFormat.decode($0) }, storage, "保险库往返一致")
    expect(CredentialVaultFormat.decode(Data("not json".utf8)) == nil, "坏数据解码返回 nil")
}

func runHostCompatibilityChecks() {
    // 协议版本：只有完全相等才算兼容（破坏性改动才 +1）。
    expectEqual(HostCompatibility.status(hostVersion: 1, clientVersion: 1), .compatible,
                "版本相同即兼容")
    expectEqual(HostCompatibility.status(hostVersion: 0, clientVersion: 1), .hostOutdated,
                "主机版本更旧：该升级主机")
    expectEqual(HostCompatibility.status(hostVersion: 2, clientVersion: 1), .clientOutdated,
                "主机版本更新：该升级客户端")
    // 不传 clientVersion 时用当前协议版本，避免调用点各自传数字。
    expectEqual(HostCompatibility.status(hostVersion: HostProtocolRules.version), .compatible,
                "默认按 `HostProtocolRules.version` 判定")

    // 文案：兼容时不打扰，不兼容时给一句话，两端文案不同（能区分该升谁）。
    expectEqual(HostCompatibility.message(.compatible), nil, "兼容时不提示")
    let hostText = HostCompatibility.message(.hostOutdated) ?? ""
    let clientText = HostCompatibility.message(.clientOutdated) ?? ""
    expect(!hostText.isEmpty && !clientText.isEmpty, "两种不兼容都有可读文案")
    expect(hostText != clientText, "两种不兼容的文案能区分该升级哪一端")

    // 主机能力位：五个位逐个映射，不能错位。
    let allOn = HostFeatureFlags(library: true, cinema: true, catalog: true,
                                 television: true, cloud: true)
    let info = HostInfoResponse(protocolVersion: HostProtocolRules.version,
                                hostName: "LumaHostDev", platform: "macOS", appVersion: "2.0",
                                libraryName: "photos", assetCount: 60, videoCount: 12,
                                catalogSourceCount: 2, televisionPlaylistCount: 1,
                                features: allOn, startedAtEpoch: 0)
    expectEqual(info.compatibility, .compatible, "info 上直接拿到兼容状态")
    for capability in HostCapability.allCases {
        expect(info.hostEnables(capability), "全开时 \(capability.rawValue) 可用")
    }

    let onlyLibrary = HostInfoResponse(protocolVersion: 1, hostName: "h", platform: "windows",
                                       appVersion: "1", libraryName: "lib", assetCount: 0,
                                       videoCount: 0, catalogSourceCount: 0,
                                       televisionPlaylistCount: 0,
                                       features: HostFeatureFlags(library: true, cinema: false,
                                                                 catalog: false, television: false,
                                                                 cloud: false),
                                       startedAtEpoch: 0)
    expect(onlyLibrary.hostEnables(.library), "library 恒开")
    expect(!onlyLibrary.hostEnables(.cinema), "cinema 关闭后为 false")
    expect(!onlyLibrary.hostEnables(.catalog), "catalog 关闭后为 false")
    expect(!onlyLibrary.hostEnables(.television), "television 关闭后为 false")
    expect(!onlyLibrary.hostEnables(.cloud), "cloud 关闭后为 false")
}

func runPlaybackProgressPolicyChecks() {
    // 续播阈值：恰好等于阈值不算有进度（两端同一个语义，以前是两处各写 3）。
    expect(!PlaybackProgressPolicy.hasPosition(0), "0 秒没有位置")
    expect(!PlaybackProgressPolicy.hasPosition(PlaybackProgressPolicy.resumeThreshold),
           "恰好等于阈值仍算「只是点开过」")
    expect(PlaybackProgressPolicy.hasPosition(PlaybackProgressPolicy.resumeThreshold + 0.1),
           "超过阈值才算有位置")

    // 看完：剩余不足 10 秒算看完；时长未知（0）永远不算看完。
    expect(PlaybackProgressPolicy.isFinished(seconds: 1191, duration: 1200),
           "剩余 9 秒算看完（片尾曲不该拖成没看完）")
    expect(!PlaybackProgressPolicy.isFinished(seconds: 1189, duration: 1200),
           "剩余 11 秒不算看完")
    expect(!PlaybackProgressPolicy.isFinished(seconds: 0, duration: 0),
           "时长未知时不算看完，避免把刚起播当成已看完")
    expect(PlaybackProgressPolicy.isFinished(seconds: 1200, duration: 1200),
           "播到结尾算看完")

    // 换集：同一集保留已看到的位置，换集从头开始；没有历史记录也从头开始。
    expect(PlaybackProgressPolicy.sameEpisode(3, 3), "同一集保留位置")
    expect(!PlaybackProgressPolicy.sameEpisode(3, 4), "换集归零")
    expect(!PlaybackProgressPolicy.sameEpisode(nil, 1), "没有历史记录时从头开始")
    expect(PlaybackProgressPolicy.sameEpisode(0, 0), "直播频道集号同为 0，等价于同一个频道")
}

func runPlaybackProgressMergeChecks() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let earlier = now.addingTimeInterval(-600)

    // 时间戳更新的胜出。
    expectEqual(PlaybackProgressMerge.preferred(firstUpdatedAt: now, firstPosition: 10,
                                                secondUpdatedAt: earlier, secondPosition: 900),
                .first, "updatedAt 更新的一份胜出，与位置无关")
    expectEqual(PlaybackProgressMerge.preferred(firstUpdatedAt: earlier, firstPosition: 900,
                                                secondUpdatedAt: now, secondPosition: 10),
                .second, "另一侧更新时同理")

    // 时间戳相同：位置更靠前的胜出，避免两台设备时钟相同把进度回退。
    expectEqual(PlaybackProgressMerge.preferred(firstUpdatedAt: now, firstPosition: 300,
                                                secondUpdatedAt: now, secondPosition: 120),
                .first, "时间相同取位置更靠前的一份")
    expectEqual(PlaybackProgressMerge.preferred(firstUpdatedAt: now, firstPosition: 120,
                                                secondUpdatedAt: now, secondPosition: 300),
                .second, "反向同理")
    expectEqual(PlaybackProgressMerge.preferred(firstUpdatedAt: now, firstPosition: 120,
                                                secondUpdatedAt: now, secondPosition: 120),
                .first, "完全相同时稳定取第一份")

    // 具体记录类型：合并后整条记录（标题 / 海报 / 集号）都跟着胜出的那一份走。
    let cinemaID = UUID()
    let fresh = CinemaProgressRecord(photoID: cinemaID, title: "新标题", position: 600,
                                     duration: 1200, updatedAt: now)
    let stale = CinemaProgressRecord(photoID: cinemaID, title: "旧标题", position: 60,
                                     duration: 1200, updatedAt: earlier)
    expectEqual(stale.merged(with: fresh).title, "新标题", "影院进度取更新的那份")
    expectEqual(fresh.merged(with: stale).position, 600, "顺序无关：更新的一份始终胜出")

    let sourceID = UUID()
    let newCatalog = CatalogProgress(sourceID: sourceID, itemID: "item-1", episode: 3, seconds: 500,
                                     duration: 1000, title: "剧集", coverURL: "c.jpg", updatedAt: now)
    let oldCatalog = CatalogProgress(sourceID: sourceID, itemID: "item-1", episode: 2, seconds: 200,
                                     duration: 1000, title: "剧集", coverURL: "c.jpg", updatedAt: earlier)
    expectEqual(oldCatalog.merged(with: newCatalog).episode, 3, "资源进度取更新那份的集号")
    expectEqual(newCatalog.merged(with: oldCatalog).seconds, 500, "旧记录不会覆盖新进度")
}

func runXMLTVChecks() {
    let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <tv>
      <channel id="cctv1">
        <display-name>CCTV-1</display-name>
        <display-name>CCTV-1</display-name>
        <display-name>央视一套</display-name>
      </channel>
      <programme channel="cctv1" start="20261201190000 +0800" stop="20261201200000 +0800">
        <title>新闻联播</title>
        <desc>今日要闻</desc>
      </programme>
      <programme channel="cctv1" start="20261201200000 +0800" stop="20261201200000 +0800">
        <title>零时长不应入库</title>
      </programme>
      <programme channel="cctv1" start="20261201210000 +0800" stop="20261201220000 +0800">
        <title></title>
      </programme>
    </tv>
    """

    guard let data = XMLTVParser.parse(xml) else {
        expect(false, "合法 XMLTV 应解析成功")
        return
    }
    expectEqual(data.programs.count, 1, "零时长与空标题的节目不入库")
    expectEqual(data.programs.first?.title, "新闻联播", "标题按 <title> 取值")
    expectEqual(data.programs.first?.overview, "今日要闻", "简介按 <desc> 取值")
    expectEqual(data.channelNames["cctv1"]?.count, 2, "台名重复项被去掉")

    guard let start = data.programs.first?.start else {
        expect(false, "节目应有开播时间")
        return
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "GMT+0800")!
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: start)
    expectEqual(parts.year, 2026, "XMLTV 时间按 +0800 解析（年）")
    expectEqual(parts.month, 12, "XMLTV 时间按 +0800 解析（月）")
    expectEqual(parts.day, 1, "XMLTV 时间按 +0800 解析（日）")
    expectEqual(parts.hour, 19, "XMLTV 时间按 +0800 解析（时）")

    // 保留窗口：只留 now ± days 的节目。
    let windowed = XMLTVParser.filtered(data, days: 30, now: start)
    expectEqual(windowed.programs.count, 1, "窗口内的节目保留")
    let trimmed = XMLTVParser.filtered(data, days: 30, now: start.addingTimeInterval(-90 * 86_400))
    expectEqual(trimmed.programs.count, 0, "窗口外的节目被剔除")
    expectEqual(XMLTVParser.filtered(data, days: nil, now: start).programs.count, 1,
                "days 传 nil 时不过滤")

    expect(XMLTVParser.parse("不是 XML") == nil, "非法内容返回 nil")
}

func runFormatChecks() {
    expect(VideoFormats.isVideo(URL(fileURLWithPath: "/tmp/a.mkv")), "mkv 按扩展名识别为视频")
    expect(VideoFormats.isVideo(URL(fileURLWithPath: "/tmp/a.MOV")), "扩展名大小写不敏感")
    expect(!VideoFormats.isVideo(URL(fileURLWithPath: "/tmp/a.txt")), "txt 不是视频")
    expect(VideoFormats.isVideoExtension("m2ts"), "m2ts 在白名单里")
    expect(!VideoFormats.isVideoExtension("exe"), "exe 不在视频白名单里")

    expect(MediaTypeSupport.isImageOrVideo(URL(fileURLWithPath: "/tmp/a.png")), "png 是图片")
    expect(MediaTypeSupport.isImageOrVideo(URL(fileURLWithPath: "/tmp/a.dng")), "dng 按 RAW 白名单识别")
    expect(MediaTypeSupport.isImageOrVideo(URL(fileURLWithPath: "/tmp/a.mkv")), "mkv 是视频")
    expect(!MediaTypeSupport.isImageOrVideo(URL(fileURLWithPath: "/tmp/a.txt")), "txt 不是媒体")
}

func runCoordinateChecks() {
    expect(CoordinateValidator.isValid(latitude: 31.23, longitude: 121.47), "常规经纬度有效")
    expect(!CoordinateValidator.isValid(latitude: nil, longitude: 121.47), "缺纬度无效")
    expect(!CoordinateValidator.isValid(latitude: 0, longitude: 0), "零坐标视为无效")
    expect(!CoordinateValidator.isValid(latitude: -180, longitude: -180), "官方图库哨兵坐标无效")
    expect(!CoordinateValidator.isValid(latitude: 91, longitude: 10), "纬度超界无效")
    expect(!CoordinateValidator.isValid(latitude: .nan, longitude: 10), "NaN 坐标无效")
}

func runPlaceClusterChecks() {
    let photos = [
        makePhoto("a", latitude: 31.20, longitude: 121.40, city: "上海"),
        makePhoto("b", latitude: 31.21, longitude: 121.41, city: "上海"),
        makePhoto("c", latitude: 39.90, longitude: 116.40, city: "北京"),
        makePhoto("d") // 无坐标
    ]
    let clusters = PlaceClusterBuilder.clusters(from: photos, granularity: .city)
    expectEqual(clusters.count, 2, "按城市聚成两组")
    let shanghai = clusters.first { $0.title == "上海" }
    expectEqual(shanghai?.count ?? -1, 2, "上海组包含两张照片")
    let beijing = clusters.first { $0.title == "北京" }
    expectEqual(beijing?.count ?? -1, 1, "北京组包含一张照片")
    expectEqual(clusters.reduce(0) { $0 + $1.count }, 3, "无坐标照片不进入聚类")
}

func runPathChecks() {
    let id = UUID()
    let shard = LibraryPaths.shard(for: id)
    expectEqual(shard, String(id.uuidString.prefix(1)), "分片目录取 UUID 首字符")
    expectEqual(LibraryPaths.shard(forFilename: "abc.jpg"), "a", "文件名分片取首字符")
}

func runSQLiteChecks() {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("luma-data-checks-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    do {
        let db = try SQLiteDatabase(path: dir.appendingPathComponent("t.sqlite").path,
                                    readonly: false)
        try db.execute("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT);")
        try db.executeMany("INSERT INTO t (name) VALUES (?);", rows: [["alpha"], ["beta"]])

        let countRows = try db.query("SELECT COUNT(*) AS c FROM t;")
        expectEqual(countRows.first?["c"]?.int ?? -1, 2, "插入两行后计数为二")

        let one = try db.query("SELECT name FROM t WHERE id = ?;", [1])
        expectEqual(one.first?["name"]?.string ?? "", "alpha", "按绑定参数取回文本")

        let missing = try db.query("SELECT name FROM t WHERE id = ?;", [99])
        expect(missing.isEmpty, "不存在的行返回空结果")
    } catch {
        expect(false, "SQLite 基本读写失败：\(error)")
    }
}

func runMetadataChecks() {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("luma-metadata-checks-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    do {
        let store = try MetadataStore(url: dir.appendingPathComponent("Luma.sqlite"))
        let photo = makePhoto("shot")
        store.appendPhotos([photo])

        var count = 0
        for _ in 0..<40 {
            count = store.assetCount()
            if count == 1 { break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        expectEqual(count, 1, "追加照片后资产计数为一")

        let loaded = store.loadAssets(limit: 10, offset: 0)
        expectEqual(loaded.first?.id, photo.id, "按页读回同一张照片")
        expectEqual(loaded.first?.originalName ?? "", "shot.jpg", "文件名保持不变")

        store.setSetting("checks.key", "value")
        expectEqual(store.setting("checks.key") ?? "", "value", "设置键值可写可读")
        store.setSetting("checks.key", nil)
        expect(store.setting("checks.key") == nil, "设置键值可删除")

        // 迁移标记：新库必须写成当前 schema 版本，否则下次启动会被当成旧库重跑迁移。
        let version = try store.db.query("PRAGMA user_version").first?["user_version"]?.int ?? -1
        expectEqual(version, MetadataStore.schemaVersion, "新库写入当前 schema 版本")

        // 网络资源存储复用同一条写连接：attach 之后能写能读。
        CatalogDatabase.shared.set(Data("v".utf8), forKey: "checks.catalog.kv")
        let stored = CatalogDatabase.shared.data(forKey: "checks.catalog.kv")
        expectEqual(stored.map { String(decoding: $0, as: UTF8.self) } ?? "",
                    "v", "catalog 键值随图库连接写入后能读回")

        let record = CatalogProgress(sourceID: UUID(), itemID: "ep-1", episode: 2, seconds: 120,
                                     duration: 600, title: "剧集", coverURL: "c.jpg",
                                     updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        CatalogDatabase.shared.saveProgress(record)
        expectEqual(CatalogDatabase.shared.loadProgress()[record.key]?.episode ?? -1, 2,
                    "播放进度写入后能按 key 读回")
        CatalogDatabase.shared.deleteProgress(keys: [record.key])
        expect(CatalogDatabase.shared.loadProgress()[record.key] == nil, "播放进度可删除")

        expectEqual(CatalogDatabase.shared.evictArtwork(targetBytes: 1, force: true), 0,
                    "没有海报索引时淘汰返回 0，不会误删")
    } catch {
        expect(false, "图库元数据读写失败：\(error)")
    }
}

/// schema 版本守卫：更新版本写过的图库不能被旧版打开并降级写回。
func runSchemaVersionGuardChecks() {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("luma-schema-checks-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let url = dir.appendingPathComponent("Luma.sqlite")
    do {
        let db = try SQLiteDatabase(path: url.path, readonly: false)
        try db.execute("CREATE TABLE marker (id INTEGER PRIMARY KEY);")
        try db.execute("PRAGMA user_version = \(MetadataStore.schemaVersion + 1);")
    } catch {
        expect(false, "构造高版本图库失败：\(error)")
        return
    }

    do {
        _ = try MetadataStore(url: url)
        expect(false, "更高 schema 版本的图库应拒绝打开")
    } catch {
        expect(true, "更高 schema 版本的图库被拒绝打开")
    }

    // 被拒绝时不能把版本号改写掉：再次读回必须还是那个更高版本。
    do {
        let db = try SQLiteDatabase(path: url.path, readonly: true)
        let version = try db.query("PRAGMA user_version").first?["user_version"]?.int ?? -1
        expectEqual(version, MetadataStore.schemaVersion + 1,
                    "打开失败时不会降级改写 user_version")
    } catch {
        expect(false, "复核 user_version 失败：\(error)")
    }
}

/// `Locked` 是直连缓存与后台预热占位的唯一并发原语，单独压一遍。
func runLockedCacheChecks() {
    let counter = Locked(0)
    DispatchQueue.concurrentPerform(iterations: 2_000) { _ in
        counter.mutate { $0 += 1 }
    }
    expectEqual(counter.value, 2_000, "mutate 并发累加不丢更新")

    // 「两个入口同时发现预热没跑」必须只有一个赢家，否则会起两个全库扫描。
    let gate = Locked(false)
    let winners = Locked(0)
    DispatchQueue.concurrentPerform(iterations: 64) { _ in
        if gate.takeFirst() {
            winners.mutate { $0 += 1 }
        }
    }
    expectEqual(winners.value, 1, "takeFirst 在并发下只有一个赢家")
}

func runTrajectoryChecks() {
    let calendar = Calendar.current
    var components = DateComponents()
    components.year = 2024
    components.month = 7
    components.day = 1
    components.hour = 10
    let day1 = calendar.date(from: components)!
    let day1Late = day1.addingTimeInterval(2 * 3600)
    components.day = 2
    let day2 = calendar.date(from: components)!

    func photo(_ name: String, at date: Date, poi: String?) -> PhotoItem {
        PhotoItem(filename: "\(name).jpg",
                  originalName: "\(name).jpg",
                  capturedAt: date,
                  pixelWidth: 100,
                  pixelHeight: 100,
                  fileSize: 1024,
                  placePOI: poi)
    }

    let a = photo("a", at: day1, poi: "海边")
    let b = photo("b", at: day1Late, poi: "海边")
    let c = photo("c", at: day2, poi: "火锅店")
    let d = photo("d", at: day2, poi: nil)
    let labels: [UUID: Set<String>] = [
        a.id: ["戏水", "沙滩", "海边"],
        b.id: ["亲子互动", "儿童"],
        c.id: ["火锅", "美食"],
        d.id: ["山脉"]
    ]
    let people: [UUID: [String]] = [a.id: ["小明"], b.id: ["小明"]]

    // 规则优先级：生日压过美食；一张图只取第一个命中的活动。
    let birthday = TrajectoryFusion.activity(for: ["生日", "蛋糕", "美食"])
    expectEqual(birthday?.title ?? "", "生日庆祝", "生日优先于美食")
    expectEqual(TrajectoryFusion.activity(for: ["山脉"])?.title ?? "", "", "风景标签不单独成为活动")

    let activities = TrajectoryFusion.activities(labelsByPhoto: labels, peopleByPhoto: people)
    expectEqual(activities.count, 3, "三张有活动的照片聚成三个活动")
    let beach = activities.first { $0.title == "海边戏水" }
    expectEqual(beach?.count ?? -1, 1, "海边戏水计一张")
    let family = activities.first { $0.title == "亲子时光" }
    expectEqual(family?.companions.first?.name ?? "", "小明", "亲子活动挂上同框人物")
    expectEqual(family?.companions.first?.count ?? -1, 1, "同一张照片的人物只记一次")

    let days = TrajectoryFusion.days(photos: [a, b, c, d],
                                     labelsByPhoto: labels,
                                     peopleByPhoto: people,
                                     calendar: calendar)
    expectEqual(days.count, 2, "按天与地点聚成两段")
    let firstDay = days.first { calendar.isDate($0.date, inSameDayAs: day1) }
    expectEqual(firstDay?.place ?? "", "海边", "地点取 POI")
    expectEqual(firstDay?.photoCount ?? -1, 2, "同一天同一地点合并计数")
    expectEqual(firstDay?.activity ?? "", "亲子时光", "同分时按规则优先级取亲子时光")
    expectEqual(firstDay?.companions.first ?? "", "小明", "轨迹片段保留同框人物")
    let secondDay = days.first { calendar.isDate($0.date, inSameDayAs: day2) }
    expectEqual(secondDay?.place ?? "", "火锅店", "第二天的地点")
    expectEqual(secondDay?.activity ?? "", "美食", "美食活动命中")
    expectEqual(secondDay?.photoCount ?? -1, 1, "没有活动的照片不进入轨迹片段")
}

runFormatChecks()
runXMLTVChecks()
runCoordinateChecks()
runPlaceClusterChecks()
runPathChecks()
runSQLiteChecks()
runMetadataChecks()
runSchemaVersionGuardChecks()
runLockedCacheChecks()
runTrajectoryChecks()
runPlaybackProgressMergeChecks()
runPlaybackProgressPolicyChecks()
runHostCompatibilityChecks()
runSharedFormatChecks()
await runTorrentSourceChecks()
runRemoteContractChecks()
runSkillCodeFlowChecks()
runHostSkillHTTPChecks()
runHostInfoHTTPChecks()
runHostSourcesGateChecks()
runHostAuthHTTPChecks()
runHostLibraryHTTPChecks()
runHostImportHTTPChecks()
runHostDanmakuHTTPChecks()

CheckRecorder.shared.finish()
