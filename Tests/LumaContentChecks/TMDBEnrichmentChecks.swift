import Foundation
import LumaSourceKit
import TestSupport

/// TMDB 窄接口：DTO 与「JSON → DTO」的映射在 `LumaSourceKit`，两端共用。
/// 这一段只测纯映射，不碰网络——Key 是假的，`imageURL` 只拼字符串。
func runTMDBEnrichmentChecks() {
    let api = TMDBAPI(apiKey: "test-key")

    // 单集：集号缺失的条目跳过，空标题 / 空简介归一成 nil。
    let episodeJSON: [[String: Any]] = [
        ["episode_number": 1, "name": " 第一集 ", "overview": "", "still_path": "/a.jpg",
         "runtime": 45],
        ["episode_number": 2, "name": "", "overview": "简介", "runtime": 0],
        ["name": "没有集号"],
    ]
    let episodes = TMDBEnricher.episodes(from: episodeJSON, api: api)
    expectEqual(episodes.count, 2, "没有集号的条目被跳过")
    expectEqual(episodes[1]?.name, "第一集", "单集标题去掉首尾空白")
    expectEqual(episodes[1]?.overview, nil, "空简介归一成 nil")
    expect(episodes[1]?.stillURL?.hasSuffix("/w300/a.jpg") == true, "剧照走 w300 尺寸")
    expectEqual(episodes[2]?.name, nil, "空标题归一成 nil")
    expectEqual(episodes[2]?.stillURL, nil, "没有剧照就是 nil")

    // 多季：优先挑集数与站点一致的那一季。
    let tvObject: [String: Any] = ["seasons": [
        ["season_number": 0, "episode_count": 3],
        ["season_number": 1, "episode_count": 10],
        ["season_number": 2, "episode_count": 12],
    ]]
    expectEqual(TMDBEnricher.seasonNumber(in: tvObject, episodeCount: 12), 2,
                "集数对得上就选那一季")
    expectEqual(TMDBEnricher.seasonNumber(in: tvObject, episodeCount: 99), 1,
                "对不上时从第一季开始（第 0 季是花絮）")
    expectEqual(TMDBEnricher.seasonNumber(in: [:], episodeCount: 8), 1,
                "没有 seasons 字段时默认第 1 季")

    // 作品列表：同一部片既演又导只留一条，年份从新到旧，海报缺失的排后面。
    let castJSON: [[String: Any]] = [
        ["id": 1, "media_type": "movie", "title": "老片", "release_date": "1999-03-31"],
        ["id": 1, "media_type": "movie", "title": "老片", "release_date": "1999-03-31"],
        ["id": 2, "media_type": "tv", "name": "新剧", "first_air_date": "2024-01-01",
         "poster_path": "/p.jpg", "character": " 主角 "],
        ["id": 3, "media_type": "movie", "title": "去年", "release_date": "2025-06-01",
         "poster_path": "/q.jpg"],
    ]
    let credits = TMDBEnricher.creditList(from: castJSON, api: api)
    expectEqual(credits.count, 3, "重复条目被去掉")
    expectEqual(credits.map(\.year), [2025, 2024, 1999], "按年份从新到旧")
    expect(credits.first?.posterURL?.hasSuffix("/w342/q.jpg") == true, "海报走 w342 尺寸")
    expectEqual(credits[1].isTV, true, "剧集用 name 当标题")
    expectEqual(credits[1].character, "主角", "角色去掉首尾空白")
    expectEqual(credits[1].id, "tv-2", "同一部片靠 media_type + id 去重")

    // 榜单：电影看 title、剧集看 name；没标题的丢掉，0 分当没评分。
    let trendJSON: [[String: Any]] = [
        ["title": "电影", "release_date": "2020-05-01", "vote_average": 7.5, "popularity": 10],
        ["name": "剧集", "first_air_date": "2021-02-02", "vote_average": 0],
        ["vote_average": 9],
    ]
    let tvTrends = TMDBEnricher.trendItems(from: trendJSON, kind: .tv, api: api)
    expectEqual(tvTrends.count, 2, "没有标题的条目被丢掉")
    expectEqual(tvTrends.first?.title, "电影", "同一份 JSON 里电影用 title")
    expectEqual(tvTrends.first?.rating, 7.5, "评分带上")
    expectEqual(tvTrends[1].title, "剧集", "剧集用 name")
    expectEqual(tvTrends[1].rating, nil, "0 分当成没评分")
    expectEqual(tvTrends[1].isTV, true, "榜单类型决定 isTV")
    expectEqual(TMDBEnricher.trendItems(from: trendJSON, kind: .movie, api: api).first?.isTV, false,
                "电影榜单标 isTV = false")

    // 人物：详情补齐简介 / 生日 / 出生地，搜索结果只有头像与部门。
    let hit: [String: Any] = ["id": 42, "name": "张三", "profile_path": "/face.jpg",
                              "known_for_department": "Acting"]
    let detail: [String: Any] = ["biography": " 简介 ", "birthday": "1970-01-01",
                                 "place_of_birth": "", "known_for_department": "Directing"]
    let person = TMDBEnricher.person(from: hit, detail: detail, fallbackName: "备用名", api: api)
    expectEqual(person?.id, 42, "人物 ID")
    expectEqual(person?.name, "张三", "有名字时不用备用名")
    expectEqual(person?.biography, "简介", "简介去掉首尾空白")
    expectEqual(person?.birthday, "1970-01-01", "生日透传")
    expectEqual(person?.placeOfBirth, nil, "空出生地归一成 nil")
    expectEqual(person?.knownFor, "导演", "详情里的部门优先")
    expect(person?.profileURL?.hasSuffix("/w300/face.jpg") == true, "头像走 w300 尺寸")

    let bare = TMDBEnricher.person(from: ["id": 1, "known_for_department": "Writing"],
                                  detail: nil, fallbackName: "李四", api: api)
    expectEqual(bare?.name, "李四", "搜索结果没名字时退回查询词")
    expectEqual(bare?.knownFor, "编剧", "部门翻译成中文身份")
    expectEqual(TMDBEnricher.departmentLabel("Camera"), "摄影", "常见部门都有中文")
    expectEqual(TMDBEnricher.departmentLabel("Grip"), "Grip", "没见过的部门原样透传")
    expectEqual(TMDBEnricher.departmentLabel(nil), nil, "没有部门就是 nil")
}