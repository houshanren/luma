import Foundation
import LumaHostCore
import TestSupport

/// 磁力搜索结果的三层排序、七组筛选与内联语法。
func runTorrentSearchChecks() {
    // 内联语法
    let inline = TorrentSearchRanking.parseInline("星际穿越 1080p 2014 -cam seeders:>10")
    expectEqual(inline.freeText, "星际穿越", "内联语法：自由文本只留片名")
    expect(inline.resolutions == [.hd1080], "内联语法：识别 1080p")
    expectEqual(inline.year ?? 0, 2014, "内联语法：识别年份")
    expect(inline.excluded.contains("cam"), "内联语法：-cam 进排除词")
    expectEqual(inline.minSeeders ?? 0, 10, "内联语法：seeders:>10")

    // 可播性硬门槛：做种多的 1080p 压过做种不足的 4K
    let slow4k = hit("Interstellar 2014 2160p x265", seeders: 2, sizeGB: 20)
    let fast1080 = hit("Interstellar 2014 1080p x264", seeders: 30, sizeGB: 5)
    var ranked = TorrentSearchRanking.rank([slow4k, fast1080],
                                           query: "Interstellar",
                                           filters: TorrentSearchFilters(),
                                           preference: .quality)
    expectEqual(ranked.first?.hit.title ?? "", fast1080.title, "做种多的 1080p 排在 4K 前面")

    // 画质优先：做种相近（同为可播层）时 4K 在前
    let healthy4k = hit("Interstellar 2014 2160p x265", seeders: 12, sizeGB: 20)
    let comparable1080 = hit("Interstellar 2014 1080p x264", seeders: 10, sizeGB: 5)
    ranked = TorrentSearchRanking.rank([comparable1080, healthy4k],
                                       query: "Interstellar",
                                       filters: TorrentSearchFilters(),
                                       preference: .quality)
    expectEqual(ranked.first?.hit.title ?? "", healthy4k.title, "做种相近时 4K 优先")

    // 2160p 做种 <5 时压不过 1080p（同为可播层时）
    let weak4k = hit("Interstellar 2014 2160p x265", seeders: 4, sizeGB: 20)
    let normal1080 = hit("Interstellar 2014 1080p x264", seeders: 5, sizeGB: 5)
    ranked = TorrentSearchRanking.rank([weak4k, normal1080],
                                       query: "Interstellar",
                                       filters: TorrentSearchFilters(),
                                       preference: .quality)
    expectEqual(ranked.first?.hit.title ?? "", normal1080.title, "4K 做种不足时让位 1080p")

    // 0 做种默认隐藏
    let dead = hit("Interstellar 2014 1080p", seeders: 0, sizeGB: 5)
    ranked = TorrentSearchRanking.rank([dead, fast1080],
                                       query: "Interstellar",
                                       filters: TorrentSearchFilters(),
                                       preference: .quality)
    expect(!ranked.contains { $0.hit.title == dead.title }, "0 做种默认隐藏")

    // 七组筛选：分辨率 + 排除样张
    var filters = TorrentSearchFilters()
    filters.resolutions = [.hd1080]
    let sample = hit("Interstellar 2014 1080p sample", seeders: 30, sizeGB: 0.1)
    ranked = TorrentSearchRanking.rank([fast1080, slow4k, sample],
                                       query: "Interstellar",
                                       filters: filters,
                                       preference: .quality)
    expect(ranked.allSatisfy { $0.traits.resolution == .hd1080 }, "分辨率筛选只留 1080p")
    expect(!ranked.contains { $0.traits.isSample }, "默认排除样张")

    // 做种下限
    filters = TorrentSearchFilters()
    filters.seedFloor = .twenty
    ranked = TorrentSearchRanking.rank([fast1080, normal1080],
                                       query: "Interstellar",
                                       filters: filters,
                                       preference: .quality)
    expect(ranked.allSatisfy { ($0.hit.seeders ?? 0) >= 20 }, "做种下限 ≥20")

    // 中字权重
    let chinese = hit("Interstellar 2014 1080p 中字 x264", seeders: 10, sizeGB: 5)
    let plain = hit("Interstellar 2014 1080p x264", seeders: 10, sizeGB: 5)
    ranked = TorrentSearchRanking.rank([plain, chinese],
                                       query: "Interstellar",
                                       filters: TorrentSearchFilters(),
                                       preference: .quality)
    expectEqual(ranked.first?.hit.title ?? "", chinese.title, "同分时中字优先")
    ranked = TorrentSearchRanking.rank([plain, chinese],
                                       query: "Interstellar",
                                       filters: TorrentSearchFilters(),
                                       preference: .quality,
                                       chineseSubFirst: false)
    expectEqual(ranked.first?.hit.title ?? "", plain.title, "关掉中字优先后按发布顺序")

    // 版本折叠：同片多清晰度合成一组
    let variants = [
        hit("Interstellar 2014 2160p x265", seeders: 30, sizeGB: 20),
        hit("Interstellar.2014.1080p.BluRay.x264", seeders: 20, sizeGB: 5),
        hit("Interstellar 2014 720p", seeders: 10, sizeGB: 2)
    ]
    let ordered = TorrentSearchRanking.rank(variants,
                                            query: "Interstellar",
                                            filters: TorrentSearchFilters(),
                                            preference: .quality)
    let groups = TorrentSearchRanking.group(ordered)
    expectEqual(groups.count, 1, "同片多版本折叠成一组")
    expectEqual(groups.first?.alternatives.count ?? 0, 2, "组内保留 2 个其它版本")

    // 内联排除：-cam 命中片名里的 cam 标记
    let camCopy = hit("Interstellar 2014 CAM 1080p", seeders: 30, sizeGB: 2)
    ranked = TorrentSearchRanking.rank([camCopy, fast1080],
                                       query: "Interstellar -cam",
                                       filters: TorrentSearchFilters(),
                                       preference: .quality)
    expect(!ranked.contains { $0.hit.title == camCopy.title }, "内联 -cam 排除枪版")
}

private func hit(_ title: String,
                 seeders: Int?,
                 sizeGB: Double,
                 magnet: String? = "magnet:?xt=urn:btih:abc") -> TorrentSearchHit {
    TorrentSearchHit(title: title,
                     infoHash: nil,
                     sizeBytes: Int64(sizeGB * 1024 * 1024 * 1024),
                     seeders: seeders,
                     magnet: magnet,
                     sourceID: "test")
}