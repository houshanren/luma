import Foundation
import LumaAI
import LumaDomain
import TestSupport

// `--suite l1` / `l2`：只跑任务卡校验，跑完直接退出。
if let suiteIndex = CommandLine.arguments.firstIndex(of: "--suite"),
   suiteIndex + 1 < CommandLine.arguments.count {
    switch CommandLine.arguments[suiteIndex + 1] {
    case "l1":
        exit(runL1CardSuite(arguments: CommandLine.arguments))
    case "l2":
        exit(runL2TrajectorySuite(arguments: CommandLine.arguments))
    case "l3":
        exit(runL3ModelSuite(arguments: CommandLine.arguments))
    default:
        break
    }
}

/// 2.2 验收台（离线部分）：
/// 1) 能力面契约：11 个能力、32 类实体、45 个动作与原生动作参数。
/// 2) 假完成判定：30 条对抗句，看「要不要动手」判得对不对。
/// 3) 工具 schema 体积：固定能力面相对旧工具全量省了多少，用来量化 prompt 成本。
/// 这些都不依赖模型与 API Key，可稳定复现；旧工具路由已下线，不再做关键词路由回归。

let actionCases: [(String, Bool)] = [
    // 该动手（15）
    ("把选中的照片按地点整理成相簿", true),
    ("新建一个「2025 上海」相簿", true),
    ("把这张照片加入旅行相簿", true),
    ("把这 10 张照片评 5 星", true),
    ("收藏这几张照片", true),
    ("把这 3 张照片隐藏起来", true),
    ("给这些照片加上「海边」关键词", true),
    ("把标题改成「外滩日落」", true),
    ("把选中的视频压缩一下", true),
    ("给这几张照片做美化副本", true),
    ("把这些照片移入最近删除", true),
    ("把最近删除里的照片恢复", true),
    ("帮我把影院里未识别的影片刮削一下", true),
    ("更新这部电影的观看进度", true),
    ("把这张照片设成相簿封面", true),
    // 不该动手（15）
    ("怎么把照片按月份整理成相簿", false),
    ("如何给照片批量打标签", false),
    ("为什么这张照片评分是 5 星", false),
    ("这张照片是什么时候拍的", false),
    ("找一下去年海边的照片", false),
    ("看看图库统计", false),
    ("列出所有人物", false),
    ("今天有什么值得看的", false),
    ("这部电影讲的是什么", false),
    ("不要删除这张照片", false),
    ("别再隐藏这几张了", false),
    ("不用压缩，保持原样", false),
    ("我不想收藏这张", false),
    ("特别模糊的照片有哪些", false),
    ("区别一下这两个相簿", false)
]

/// 工具 schema 的字符量，用来估算 prompt 成本（相对值，不需要分词器）。
func schemaCost(_ tools: [AIRequestTool]) -> Int {
    tools.reduce(0) { sum, tool in
        let params = (try? JSONSerialization.data(withJSONObject: tool.parameters, options: [.sortedKeys]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        return sum + tool.name.count + tool.description.count + params.count
    }
}

/// 能力面：模型实际看到的固定入口。
let allTools = AILibraryTools.capabilityHostDefinitions + AICapabilityTools.all
/// 旧工具名基线：schema 已在 PR 12 删除，名字保留下来做「不得泄漏」的回归。
let legacyNames = AILibraryTools.legacyToolNames
    .union(AILibraryTools.catalogToolDefinitions.map(\.name))
    .union(AILibraryTools.cinemaToolDefinitions.map(\.name))
    .union(AILibraryTools.networkCinemaToolDefinitions.map(\.name))
    .union(AILibraryTools.tvToolDefinitions.map(\.name))
print("能力入口：\(allTools.count) · 旧工具名基线：\(legacyNames.count) · 写工具：\(AILibraryTools.writeToolNames.count)")
print("图库旧工具：\(AILibraryTools.legacyToolNames.count) · 影院：\(AILibraryTools.cinemaToolDefinitions.count) · 资源：\(AILibraryTools.catalogToolDefinitions.count) · 网络影院：\(AILibraryTools.networkCinemaToolDefinitions.count) · 电视：\(AILibraryTools.tvToolDefinitions.count)")
expect(allTools.contains { $0.name == "get" }, "工具面包含 get")
expect(!AILibraryTools.isWrite("get"), "get 是只读工具，不走审批")
expect(allTools.contains { $0.name == "understand" }, "工具面包含 understand")
expect(!AILibraryTools.isWrite("understand"), "understand 是只读工具，不走审批")
expect(allTools.contains { $0.name == "operate" }, "工具面包含 operate")

// MARK: - CommandRegistry（L0）

expect(AICommandRegistry.actions.count == 45, "动作注册表覆盖 45 个动作（37 个旧工具 + 8 个原生）")
expect(AICommandRegistry.domains == ["album", "app", "artifact", "catalog", "cinema", "folder", "library", "photo", "tv"],
       "动作注册表覆盖 9 个 domain")
expect(AICommandRegistry.descriptor(domain: "photo", action: "rate")?.risk == .reversible,
       "photo.rate 是可逆写")
expect(AICommandRegistry.descriptor(domain: "photo", action: "explode") == nil,
       "未注册动作不声称支持")
expect(AICommandRegistry.actions.allSatisfy { $0.batchLimit > 0 && !$0.undoStrategy.isEmpty },
       "每个动作都声明批量上限与撤销策略")
expect(AICommandRegistry.actions.allSatisfy { !$0.permissions.isEmpty && !$0.diffFields.isEmpty },
       "每个动作都声明权限与 diff 字段")
expect(AICommandRegistry.actions.allSatisfy {
    $0.isNative || AILibraryTools.writeToolNames.contains($0.toolName)
}, "旧工具动作都有承接工具，原生动作显式声明")

let nativeActions = AICommandRegistry.actions.filter(\.isNative)
expect(nativeActions.map(\.id) == ["tv.source.add", "artifact.remove", "app.setting.set",
                                   "app.export.run", "app.share.create",
                                   "library.switch", "library.import", "library.save_images"],
       "原生动作是电视源、成果物、设置、导出、分享、图库切换 / 接入与网络图片入库")
expect(AICommandRegistry.descriptor(id: "artifact.remove")?.requiresTargets == true,
       "artifact.remove 需要成果物 ref")
expect(AICommandRegistry.descriptor(id: "app.setting.set")?.requiresTargets == false,
       "app.setting.set 不依赖 targets")
expect(AICommandRegistry.descriptor(id: "app.export.run")?.requiresTargets == true,
       "app.export.run 需要照片 ref")
expect(AICommandRegistry.descriptor(id: "app.export.run")?.batchLimit == 200,
       "单次导出上限 200 项")
expect(AICommandRegistry.descriptor(id: "library.switch")?.risk == .destructive,
       "切换图库是破坏性会话级动作")
expect(AICommandRegistry.descriptor(id: "library.import")?.isNative == true
       && AICommandRegistry.descriptor(id: "library.import")?.requiredArgs == ["path"],
       "library.import 是原生动作且必须给 path")
expect(AICommandRegistry.descriptor(id: "app.share.create")?.requiredArgs == ["title"]
       && AICommandRegistry.descriptor(id: "app.share.create")?.batchLimit == 20,
       "app.share.create 需要 title，最多 20 项")
expect(AICommandRegistry.descriptor(id: "tv.source.add")?.requiredArgs == ["url"]
       && AICommandRegistry.descriptor(id: "tv.source.add")?.availability == ["tv"],
       "tv.source.add 是只面向电视源的原生动作")
expect(AICommandRegistry.descriptor(id: "library.save_images")?.requiredArgs == ["urls"]
       && AICommandRegistry.descriptor(id: "library.save_images")?.batchLimit == 12,
       "library.save_images 需要 urls，单次最多 12 张")
expect(AILibraryTools.isRisky(AIToolCall(id: "risky-1",
                                         name: "operate",
                                         arguments: "{\"domain\":\"photo\",\"action\":\"compress\"}")),
       "operate(photo.compress) 在智能审批下仍按高风险确认")
expect(!AILibraryTools.isRisky(AIToolCall(id: "risky-2",
                                          name: "operate",
                                          arguments: "{\"domain\":\"photo\",\"action\":\"rate\"}")),
       "operate(photo.rate) 是普通可逆写")
expect(AICommandRegistry.descriptor(id: "library.switch")?.batchLimit == 1,
       "一次只能切换一个图库")
expect(AICommandRegistry.legacyArguments(AICommandRegistry.descriptor(id: "app.setting.set")!,
                                         targets: [],
                                         args: ["key": "grid_columns", "value": 5])?["key"] as? String == "grid_columns",
       "原生动作保留原始参数")
expect((AICommandRegistry.legacyArguments(AICommandRegistry.descriptor(id: "app.export.run")!,
                                          targets: ["photo:11111111-1111-1111-1111-111111111111"],
                                          args: [:])?["targets"] as? [String])?.count == 1,
       "导出动作把 ref 原样交给执行器解析")
expect(AICommandRegistry.isIrreversible(domain: "artifact", action: "remove"),
       "删除成果物没有撤销策略")
expect(AICommandRegistry.isIrreversible(domain: "app", action: "export.run"),
       "导出到外部文件夹没有撤销策略")
expect(AICommandRegistry.isIrreversible(domain: "library", action: "switch"),
       "切换图库没有撤销策略")

expect(AISettingCatalog.entries.count == 5, "设置白名单只开放 5 个键")
expect(AISettingCatalog.validate(key: "grid_columns", value: 5) == nil, "网格列数 5 合法")
expect(AISettingCatalog.validate(key: "grid_columns", value: 20) != nil, "网格列数越界被拒")
expect(AISettingCatalog.validate(key: "appearance", value: "dark") == nil, "外观 dark 合法")
expect(AISettingCatalog.validate(key: "appearance", value: "blue") != nil, "外观未知值被拒")
expect(AISettingCatalog.validate(key: "video.autoplay", value: true) == nil, "布尔设置合法")
expect(AISettingCatalog.validate(key: "video.autoplay", value: "yes") != nil, "布尔设置拒绝字符串")
expect(AISettingCatalog.validate(key: "cinemaAPIKey", value: "x") != nil, "凭据键不在白名单")
expect(AISettingCatalog.validate(key: "aiConfig.approval", value: true) != nil, "AI 权限键不在白名单")

let rateDescriptor = AICommandRegistry.descriptor(id: "photo.rate")!
let translatedRate = AICommandRegistry.legacyArguments(
    rateDescriptor,
    targets: ["photo:11111111-1111-1111-1111-111111111111"],
    args: ["rating": 5]
)
expect(translatedRate?["rating"] as? Int == 5, "operate 透传动作参数")
expect((translatedRate?["photo_ids"] as? [String])?.first == "11111111-1111-1111-1111-111111111111",
       "operate 把 ref 翻译成裸 ID")
expect(AICommandRegistry.legacyArguments(rateDescriptor,
                                          targets: ["photo:11111111-1111-1111-1111-111111111111"],
                                          args: [:]) == nil,
       "缺必填参数时拒绝翻译")
expect(AICommandRegistry.legacyArguments(rateDescriptor, targets: [], args: ["rating": 5]) == nil,
       "缺目标时拒绝翻译")

let albumAddDescriptor = AICommandRegistry.descriptor(id: "album.add")!
expect(AICommandRegistry.legacyArguments(albumAddDescriptor,
                                          targets: ["photo:11111111-1111-1111-1111-111111111111"],
                                          args: [:]) == nil,
       "album.add 必须有相簿")
expect(AICommandRegistry.legacyArguments(albumAddDescriptor,
                                          targets: ["photo:11111111-1111-1111-1111-111111111111"],
                                          args: ["album_id": "album:22222222-2222-2222-2222-222222222222"])?["album_id"] as? String == "22222222-2222-2222-2222-222222222222",
       "album.add 把相簿 ref 翻译成裸 ID")

// 照片字段与相簿 / 文件夹 / 影院 / 网络资源 / 电视的翻译
let photoRef = "photo:11111111-1111-1111-1111-111111111111"
let folderRef = "folder:33333333-3333-3333-3333-333333333333"
let albumRef = "album:22222222-2222-2222-2222-222222222222"
let cinemaRef = "cinema:local/44444444-4444-4444-4444-444444444444"

expect(AICommandRegistry.legacyArguments(AICommandRegistry.descriptor(id: "photo.hide")!,
                                          targets: [photoRef], args: ["hidden": true])?["hidden"] as? Bool == true,
       "photo.hide 透传 hidden")
expect(AICommandRegistry.descriptor(id: "photo.trash")?.risk == .destructive,
       "photo.trash 是破坏性动作")

let albumCreate = AICommandRegistry.legacyArguments(AICommandRegistry.descriptor(id: "album.create")!,
                                                    targets: [photoRef],
                                                    args: ["name": "海边", "folder_id": folderRef])
let albumSpec = (albumCreate?["albums"] as? [[String: Any]])?.first
expect(albumSpec?["name"] as? String == "海边", "album.create 组装相簿名")
expect(albumSpec?["folder_id"] as? String == "33333333-3333-3333-3333-333333333333",
       "album.create 把文件夹 ref 翻译成裸 ID")

let albumRename = AICommandRegistry.legacyArguments(AICommandRegistry.descriptor(id: "album.rename")!,
                                                    targets: [albumRef],
                                                    args: ["new_name": "新名字"])
expect(albumRename?["album_id"] as? String == "22222222-2222-2222-2222-222222222222",
       "album.rename 从相簿 ref 取 album_id")
expect(albumRename?["new_name"] as? String == "新名字", "album.rename 透传新名称")

let folderRename = AICommandRegistry.legacyArguments(AICommandRegistry.descriptor(id: "folder.rename")!,
                                                     targets: [folderRef],
                                                     args: ["new_name": "整理"])
expect(folderRename?["folder_id"] as? String == "33333333-3333-3333-3333-333333333333",
       "folder.rename 从文件夹 ref 取 folder_id")
expect(AICommandRegistry.descriptor(id: "folder.delete")?.risk == .destructive,
       "folder.delete 是破坏性动作")

let cinemaState = AICommandRegistry.legacyArguments(AICommandRegistry.descriptor(id: "cinema.state")!,
                                                    targets: [cinemaRef],
                                                    args: ["favorite": true])
expect(cinemaState?["scope"] as? String == "local", "cinema.state 从 ref 还原作用域")
expect((cinemaState?["targets"] as? [String])?.first == "44444444-4444-4444-4444-444444444444",
       "cinema.state 从 ref 还原条目 ID")
expect(AICommandRegistry.legacyArguments(AICommandRegistry.descriptor(id: "cinema.state")!,
                                          targets: [cinemaRef], args: [:]) == nil,
       "cinema.state 至少需要一个状态参数")

let listManage = AICommandRegistry.descriptor(id: "cinema.list.manage")!
expect(AICommandRegistry.risk(listManage, args: ["action": "delete"]) == .destructive,
       "cinema.list.manage 删除清单是破坏性")
expect(AICommandRegistry.risk(listManage, args: ["action": "add"]) == .reversible,
       "cinema.list.manage 加入清单是可逆写")

let watchlist = AICommandRegistry.legacyArguments(
    AICommandRegistry.descriptor(id: "catalog.watchlist")!,
    targets: ["catalog:55555555-5555-5555-5555-555555555555/item-1"],
    args: [:]
)
expect(watchlist?["source_id"] as? String == "55555555-5555-5555-5555-555555555555",
       "catalog.watchlist 从 ref 取源 ID")
expect((watchlist?["item_ids"] as? [String])?.first == "item-1", "catalog.watchlist 从 ref 取条目 ID")

let tvFavorite = AICommandRegistry.legacyArguments(AICommandRegistry.descriptor(id: "tv.favorite")!,
                                                    targets: ["channel:cctv1"],
                                                    args: ["favorite": false])
expect((tvFavorite?["targets"] as? [String])?.first == "cctv1", "tv.favorite 还原频道 ID")
expect(tvFavorite?["favorite"] as? Bool == false, "tv.favorite 透传收藏状态")
expect(AICommandRegistry.descriptor(id: "tv.cleanup")?.requiresTargets == false,
       "tv.cleanup 不需要 targets")

expect(!AILibraryTools.isWrite("operate", arguments: ["domain": "photo", "action": "rate", "dry_run": true]),
       "operate(dry_run) 只出计划，不审批")
expect(AILibraryTools.isWrite("operate", arguments: ["domain": "photo", "action": "rate"]),
       "operate 写动作需要审批")
expect(AILibraryTools.risk(for: "operate", arguments: ["domain": "photo", "action": "rate"]) == .reversible,
       "operate 风险按动作解析")
expect(AILibraryTools.risk(for: "operate",
                           arguments: ["domain": "cinema", "action": "list.manage", "args": ["action": "delete"]]) == .destructive,
       "operate 风险按动作参数细分")
expect(AILibraryTools.risk(for: "operate", arguments: ["domain": "photo", "action": "rate", "dry_run": true]) == .read,
       "operate(dry_run) 风险为只读")

// MARK: - 能力面（L0）

expect(AICapabilityCatalog.capabilities.count == 11, "能力目录声明 11 个基础能力")
expect(AICapabilityCatalog.available.count == 10, "read_url 未就绪，当前可用 10 个能力")
expect(AICapabilityCatalog.capability(id: "read_url")?.pending != nil, "read_url 明确标为待实现")
expect(AICapabilityCatalog.availableIDs.contains("search"), "search 能力可用")
expect(AICapabilityCatalog.availableIDs.contains("playback"), "playback 能力可用")

// 图库 slug：只生成可读组件，不暴露绝对路径
expect(AILibrarySlug.make("My Library") == "my-library", "图库名转小写 slug")
expect(AILibrarySlug.make("我的 图库") == "我的-图库", "中文与空格转 slug")
expect(AILibrarySlug.make("a/b:c") == "abc", "路径分隔符不进 slug")
expect(AILibrarySlug.make("   ") == "library", "空名回退为 library")
expect(AILibrarySlug.make("家庭-2026") == "家庭-2026", "已有连字符保持单段")
expect(AIRef(rawValue: "library:my-library")?.components == ["my-library"],
       "library:<slug> 能解析")
expect(AIRefKind.library.isEntity, "library 是可 get 的实体")

let capabilityNames = Set(AILibraryTools.capabilityHostDefinitions.map(\.name)
    + AICapabilityTools.all.map(\.name))
expect(capabilityNames == ["get", "understand", "navigate", "operate",
                           "search", "play", "playback", "deliver", "help"],
       "能力面只暴露 get / understand / navigate / operate / search / play / playback / deliver / help")

expect(capabilityNames.isDisjoint(with: legacyNames.subtracting(["get", "understand", "navigate", "operate"])),
       "能力面不夹带旧工具名")

let legacyNamesInPrompt = legacyNames.filter {
    !["get", "understand", "navigate", "operate"].contains($0)
        && AILibraryContext.capabilitySystemPrompt.contains($0)
}
expect(legacyNamesInPrompt.isEmpty,
       "能力提示词不含旧工具名（命中：\(legacyNamesInPrompt.sorted().joined(separator: ","))）")
expect(AILibraryContext.capabilitySystemPrompt.contains("【search】")
       && AILibraryContext.capabilitySystemPrompt.contains("【operate】")
       && AILibraryContext.capabilitySystemPrompt.contains("【playback】"),
       "能力提示词覆盖 search / operate / playback")

let searchVideos = AICapabilityRouting.searchCalls(kinds: ["video"], sources: [],
                                                   query: "海边", limit: 20, offset: 0, filters: [:])
expect(searchVideos.first?.toolName == "search_photos"
       && searchVideos.first?.arguments["filter"] as? String == "videos",
       "search(kinds=[video]) 翻译成视频筛选")
let searchAlbums = AICapabilityRouting.searchCalls(kinds: ["album"], sources: [],
                                                   query: "", limit: 20, offset: 0, filters: [:])
expect(searchAlbums.map(\.toolName) == ["list_albums"], "search(kinds=[album]) 等价于列出相簿")
let searchMetadata = AICapabilityRouting.searchCalls(kinds: ["movie"], sources: ["metadata"],
                                                     query: "沙丘", limit: 10, offset: 0, filters: [:])
expect(searchMetadata.contains { $0.toolName == "search_cinema_candidates" },
       "search(sources=[metadata]) 走影片候选")
let searchUnified = AICapabilityRouting.searchCalls(kinds: [], sources: [],
                                                    query: "杭州", limit: 20, offset: 0, filters: [:])
expect(searchUnified.map(\.toolName) == ["unified_search"], "默认检索走统一搜索")

let playPhoto = AICapabilityRouting.playCall(target: photoRef, args: [:])
expect(playPhoto?.toolName == "open_photo"
       && playPhoto?.arguments["photo_id"] as? String == "11111111-1111-1111-1111-111111111111",
       "play(photo ref) 打开查看器")
let playCinema = AICapabilityRouting.playCall(target: cinemaRef, args: ["season": 2, "episode": 3])
expect(playCinema?.toolName == "play_cinema"
       && playCinema?.arguments["scope"] as? String == "local"
       && playCinema?.arguments["season"] as? Int == 2,
       "play(cinema ref) 还原作用域与季集")
let playChannel = AICapabilityRouting.playCall(target: "channel:cctv1", args: [:])
expect(playChannel?.toolName == "play_tv_channel"
       && playChannel?.arguments["channel"] as? String == "cctv1",
       "play(channel ref) 播放直播")
let playTrip = AICapabilityRouting.playCall(target: "trip:2025-hangzhou", args: [:])
expect(playTrip?.toolName == "play_trip_memory", "play(trip ref) 播放回忆影片")
expect(AICapabilityRouting.playCall(target: "url:https://example.com/a.m3u8", args: [:]) == nil,
       "playCall 不直接映射 URL，由 Store 过安全闸门后再播")

let share = AICapabilityRouting.deliverCall(type: "share_text", refs: [photoRef], spec: [:])
expect(share?.toolName == "generate_share_copy", "deliver(share_text) 生成分享文案")
expect(AICapabilityRouting.deliverCall(type: "report", refs: [], spec: ["topic": "today"])?.toolName == "today_digest",
       "deliver(report topic=today) 走今日日报")
expect(AICapabilityRouting.deliverCall(type: "link", refs: [], spec: [:]) == nil,
       "分享链接尚未实现，不声称支持")
expect(AILibraryTools.isWrite("deliver", arguments: ["type": "album", "title": "海边"]),
       "deliver(album) 是写操作，需要审批")
expect(!AILibraryTools.isWrite("deliver", arguments: ["type": "share_text", "title": "文案"]),
       "deliver(share_text) 只读")
expect(AILibraryTools.risk(for: "deliver", arguments: ["type": "album"]) == .reversible,
       "deliver(album) 风险为可逆写")
expect(AILibraryTools.risk(for: "deliver", arguments: ["type": "report"]) == .read,
       "deliver(report) 风险为只读")

let defaultConfig = try! JSONDecoder().decode(AIConfig.self, from: Data("{}".utf8))
expect(!defaultConfig.webAccessEnabled, "联网读取默认关闭")

// MARK: - 角色提示词（L0）

expect(AILibraryContext.resolvedPersonaPrompt(custom: "") == AILibraryContext.defaultPersonaPrompt,
       "角色提示词留空时使用内置默认")
expect(AILibraryContext.resolvedPersonaPrompt(custom: "  \n ") == AILibraryContext.defaultPersonaPrompt,
       "只有空白也回到内置默认")
expect(AILibraryContext.resolvedPersonaPrompt(custom: "你是我的私人助理。") == "你是我的私人助理。",
       "自定义角色提示词原样生效")
let longPersona = String(repeating: "守", count: AILibraryContext.personaPromptLimit + 50)
expect(AILibraryContext.resolvedPersonaPrompt(custom: longPersona).count == AILibraryContext.personaPromptLimit,
       "角色提示词按上限截断")
expect(AILibraryContext.defaultPersonaPrompt.count <= 240, "内置角色提示词保持简短")
expect(AILibraryContext.defaultPersonaPrompt.contains("不编造")
       && AILibraryContext.defaultPersonaPrompt.contains("审批"),
       "内置角色提示词带上不编造与按审批执行")

let composedPersona = AILibraryContext.composeSystemPrompt(persona: "你是测试角色。",
                                                           rules: AILibraryContext.capabilitySystemPrompt)
expect(composedPersona.hasPrefix("你是测试角色。\n\n"), "角色提示词排在最前")
expect(!composedPersona.dropFirst("你是测试角色。\n\n".count)
    .hasPrefix("你是「拾光」里的智能助手"), "拼装后不再重复基础提示词的身份行")
expect(composedPersona.contains("【search】"), "拼装保留能力与规则正文")
expect(AILibraryContext.composeSystemPrompt(persona: "角色", rules: "只做只读回答。")
       == "角色\n\n只做只读回答。", "没有固定身份行时原样拼接")

let personaConfig = try! JSONDecoder().decode(AIConfig.self,
                                              from: Data(#"{"personaPrompt":"自定义角色"}"#.utf8))
expect(personaConfig.personaPrompt == "自定义角色", "角色提示词随配置解码")
expect(AIConfig().personaPrompt.isEmpty, "默认配置使用内置角色提示词")
let longPersonaJSON = #"{"personaPrompt":"\#(longPersona)"}"#
let truncatedPersona = try! JSONDecoder().decode(AIConfig.self, from: Data(longPersonaJSON.utf8))
expect(truncatedPersona.personaPrompt.count == 800, "解码时同样收敛到 800 字")

// 联网子集：默认关闭；开启后才多一个 read_url。
expect(AICapabilityCatalog.available(webEnabled: true).count == 11, "开启联网后 11 个能力全部可用")
expect(AICapabilityTools.web.map(\.name) == ["read_url"], "联网子集只新增 read_url")
let webPrompt = AILibraryContext.capabilitySystemPrompt(webEnabled: true)
expect(webPrompt.contains("【read_url】") && webPrompt.contains("11 个基础能力"),
       "联网提示词补上 read_url")
let webLegacyHits = legacyNames.filter {
    !["get", "understand", "navigate", "operate"].contains($0) && webPrompt.contains($0)
}
expect(webLegacyHits.isEmpty, "联网提示词同样不含旧工具名")

// MARK: - 推荐下一步：可执行性校验（L0）

let favoriteSuggestion = AIActionSuggestion.split("收藏这 3 张 [photo.favorite]")
expect(favoriteSuggestion.marker == "photo.favorite", "从推荐项尾部抽出动作标识")
expect(favoriteSuggestion.title == "收藏这 3 张", "抽出标识后只留可直接执行的指令")
expect(AIActionSuggestion.split("看看海边的照片").marker == nil, "无标识的推荐项保持原行为")
expect(AIActionSuggestion.split("整理成 [合集] 相簿").marker == nil, "非末尾方括号不当成标识")

expect(AIActionSuggestion.verdict(for: "photo.favorite", webEnabled: false) == .action("photo.favorite"),
       "已注册动作标识判为可执行")
expect(AIActionSuggestion.verdict(for: "search", webEnabled: false) == .capability("search"),
       "可用能力名判为可执行")
expect(AIActionSuggestion.verdict(for: "read_url", webEnabled: false) == .unsupported("read_url"),
       "联网关闭时 read_url 不算可执行")
expect(AIActionSuggestion.verdict(for: "read_url", webEnabled: true) == .capability("read_url"),
       "联网开启后 read_url 可执行")
expect(AIActionSuggestion.verdict(for: "photo.explode", webEnabled: false) == .unsupported("photo.explode"),
       "不存在的动作标识判为不可执行")
expect(AIActionSuggestion.verdict(for: "合集", webEnabled: false) == .unmarked,
       "未知裸词当作正文强调，不降级")
expect(AIActionSuggestion.verdict(for: nil, webEnabled: false) == .unmarked, "无标识时为 unmarked")
expect(!AIActionSuggestion.verdict(for: "photo.explode", webEnabled: false).isClickable,
       "不存在的动作不渲染成按钮")
expect(AIActionSuggestion.verdict(for: "photo.favorite", webEnabled: false).isClickable,
       "已有动作渲染成按钮")

expect(AICommandRegistry.actions.allSatisfy {
    AIActionSuggestion.verdict(for: $0.id, webEnabled: false).isClickable
}, "全部动作 id 都可作为推荐项标识")
expect(AICapabilityCatalog.availableIDs(webEnabled: true).allSatisfy {
    AIActionSuggestion.verdict(for: $0, webEnabled: true).isClickable
}, "全部可用能力名都可作为推荐项标识")
expect(AILibraryContext.capabilitySystemPrompt.contains("[photo.favorite]"),
       "能力提示词要求推荐项带动作标识")

let suggestionList = AIActionSuggestion.parseList(
    "收藏这 3 张 [photo.favorite]；按地点建相簿 [album.create]", webEnabled: false)
expect(suggestionList.choices.count == 2 && suggestionList.dropped.isEmpty,
       "整段推荐解析出两个可点项")
expect(suggestionList.choices.map(\.marker) == ["photo.favorite", "album.create"],
       "解析保留每项的动作标识")
expect(suggestionList.choices.map(\.index) == [0, 1], "按钮编号连续")

let mixedSuggestions = AIActionSuggestion.parseList(
    "收藏这 3 张 [photo.favorite]；清理磁盘 [photo.explode]；看看海边 [合集]", webEnabled: false)
expect(mixedSuggestions.choices.count == 2, "有效项与无标识项都生成按钮")
expect(mixedSuggestions.dropped == ["清理磁盘"], "只有无效动作标识的项降级为文字")

let numberedSuggestions = AIActionSuggestion.parseList(
    "① 收藏这几张 [photo.favorite]；② 打开相簿 [album.create]；③ 播放回忆 [play]", webEnabled: false)
expect(numberedSuggestions.choices.count == 3, "带圈序号推荐解析为三项")
expect(numberedSuggestions.choices.first?.title == "收藏这几张", "去掉序号前缀只留指令")

expect(AIActionSuggestion.parseList("收藏这 3 张 [photo.favorite]", webEnabled: false).choices.isEmpty,
       "单项推荐不渲染按钮")
expect(AIActionSuggestion.parseList("打开网页 [read_url]；看看这几张 [photo.favorite]",
                                    webEnabled: false).dropped == ["打开网页"],
       "联网关闭时 read_url 推荐项降级")

// MARK: - 输入框历史与停止恢复（L0）

let historyItems = ["最近一问", "再早一问", "最早一问"]
var composer = AIInputHistory()
let firstBack = composer.back(history: historyItems, currentInput: "")
expect(firstBack == "最近一问", "↑ 空输入载入最近一条")
let secondBack = composer.back(history: historyItems, currentInput: firstBack ?? "")
expect(secondBack == "再早一问", "继续 ↑ 往更早一条")
let thirdBack = composer.back(history: historyItems, currentInput: secondBack ?? "")
expect(thirdBack == "最早一问", "↑ 到最早一条后停住")
expect(composer.back(history: historyItems, currentInput: thirdBack ?? "") == "最早一问",
       "已在最早一条时 ↑ 不越过")
expect(composer.forward(history: historyItems) == "再早一问", "↓ 回到更新的一条")
_ = composer.forward(history: historyItems)
expect(composer.forward(history: historyItems) == "", "越过最新一条时还原草稿")
expect(composer.forward(history: historyItems) == nil, "不在翻查时 ↓ 不处理")

var idleComposer = AIInputHistory()
expect(idleComposer.back(history: historyItems, currentInput: "正在写新问题") == nil,
       "输入非空时 ↑ 留给光标")
expect(idleComposer.back(history: [], currentInput: "") == nil, "没有历史时 ↑ 不处理")

var draftedComposer = AIInputHistory()
_ = draftedComposer.back(history: historyItems, currentInput: "   ")
expect(draftedComposer.forward(history: historyItems) == "   ",
       "↓ 越过最新一条时还原开始翻查前的输入")

var editingComposer = AIInputHistory()
_ = editingComposer.back(history: historyItems, currentInput: "")
editingComposer.edited("最近一问", history: historyItems)
expect(editingComposer.index == 0, "内容与历史项一致时保持翻查")
editingComposer.edited("最近一问改", history: historyItems)
expect(editingComposer.index == nil, "手动改字后退出翻查")

let collectedHistory = AIInputHistory.collect(["  最近一问 ", "再早一问", "最近一问", "   "])
expect(collectedHistory == ["最近一问", "再早一问"], "历史收集去空、去重并保持新→旧")
expect(AIInputHistory.collect((0..<60).map { "问题\($0)" }).count == 50, "历史上限 50 条")

expect(AIStopPromptRestore.prompt(lastPrompt: "帮我整理海边照片",
                                  currentInput: "",
                                  wasResponding: true) == "帮我整理海边照片",
       "停止生成时把原提问放回空输入框")
expect(AIStopPromptRestore.prompt(lastPrompt: "帮我整理海边照片",
                                  currentInput: "我先写点别的",
                                  wasResponding: true) == nil,
       "输入框已有内容时不覆盖")
expect(AIStopPromptRestore.prompt(lastPrompt: "   ", currentInput: "", wasResponding: true) == nil,
       "空提问不回填")
expect(AIStopPromptRestore.prompt(lastPrompt: "帮我整理", currentInput: "", wasResponding: false) == nil,
       "没在生成时不做恢复")

expect(!AICommandRegistry.isIrreversible(domain: "photo", action: "favorite"),
       "可逆动作不标注不可撤销")
expect(AICommandRegistry.isIrreversible(domain: "photo", action: "compress"),
       "原地压缩没有撤销策略")
expect(!AICommandRegistry.isIrreversible(domain: "photo", action: "explode"),
       "不存在的动作不误标")
expect(AICommandRegistry.isIrreversible(toolName: "compress_photos"),
       "旧工具名 compress_photos 反查为不可撤销")
expect(AICommandRegistry.isIrreversible(toolName: "beautify_photos"),
       "旧工具名 beautify_photos 反查为不可撤销")
expect(!AICommandRegistry.isIrreversible(toolName: "set_favorite"),
       "旧工具名 set_favorite 反查为可撤销")
expect(!AICommandRegistry.isIrreversible(toolName: "not_a_tool"),
       "未知旧工具名不误标")

// URL 安全闸门
expect(AIURLGuard.validate("https://example.com/a.html").url != nil, "公网 https 放行")
expect(AIURLGuard.validate("http://127.0.0.1:8080/").message != nil, "拒绝 127.0.0.1")
expect(AIURLGuard.validate("http://10.0.0.8/").message != nil, "拒绝 10/8 内网")
expect(AIURLGuard.validate("http://192.168.1.2/").message != nil, "拒绝 192.168 内网")
expect(AIURLGuard.validate("http://169.254.169.254/latest/meta-data").message != nil,
       "拒绝云元数据地址")
expect(AIURLGuard.validate("http://[::1]/").message != nil, "拒绝 IPv6 回环")
expect(AIURLGuard.validate("file:///etc/passwd").message != nil, "拒绝 file 协议")
expect(AIURLGuard.validate("data:text/html,hi").message != nil, "拒绝 data 协议")
expect(AIURLGuard.validate("https://user:pass@example.com/").message != nil, "拒绝 URL 凭据")

// 外部媒体分类：决定联网结果能否播放 / 理解
expect(AIWebMediaClassifier.kind(of: "https://cdn.example.com/a.mp4") == .video,
       "mp4 判为可直接播放视频")
expect(AIWebMediaClassifier.kind(of: "https://cdn.example.com/live/index.m3u8?token=x") == .video,
       "m3u8 判为视频")
expect(AIWebMediaClassifier.kind(of: "https://www.youtube.com/watch?v=abc") == .video,
       "视频站点判为视频")
expect(AIWebMediaClassifier.kind(of: "https://img.example.com/cover.JPG") == .image,
       "大写扩展名也判为图片")
expect(AIWebMediaClassifier.kind(of: "https://example.com/article/123") == .page,
       "普通网页判为 page")
expect(AIWebMediaClassifier.kind(of: "not a url") == .page, "非法地址不误判为媒体")

// 国内视频站点：页面算视频结果，但不能直接交给播放器
expect(AIWebMediaClassifier.kind(of: "https://www.douyin.com/video/7123") == .video,
       "抖音视频页判为视频结果")
expect(AIWebMediaClassifier.platform(of: "https://www.douyin.com/hot/7712027736660137226") == "douyin",
       "抖音热榜条目也归到抖音平台")
expect(!AIWebMediaClassifier.isDirectPlayable("https://www.douyin.com/hot/7712027736660137226"),
       "抖音热榜 / 视频页不能谎称可直接播放")
expect(AIWebMediaClassifier.platform(of: "https://www.bilibili.com/video/BV1xx") == "bilibili",
       "识别 B 站平台")
expect(AIWebMediaClassifier.platform(of: "https://v.douyin.com/abc/") == "douyin",
       "识别抖音短链平台")
expect(AIWebMediaClassifier.platform(of: "https://www.xiaohongshu.com/explore/1") == "xiaohongshu",
       "识别小红书平台")
expect(!AIWebMediaClassifier.isDirectPlayable("https://www.bilibili.com/video/BV1xx"),
       "B 站页面不能谎称可直接播放")
expect(AIWebMediaClassifier.isDirectPlayable("https://cdn.example.com/a.mp4"),
       "mp4 直链可直接播放")
expect(AIWebMediaClassifier.isDirectPlayable("https://cdn.example.com/live/index.m3u8"),
       "m3u8 直链可直接播放")
expect(AIWebMediaClassifier.platform(of: "https://img.example.com/a.jpg") == nil,
       "图床图片不误判为视频平台")
expect(AIWebMediaClassifier.inferredSite(from: "抖音上的猫咪视频") == "douyin.com",
       "自然语言推断抖音站点")
expect(AIWebMediaClassifier.inferredSite(from: "B站 猫咪") == "bilibili.com",
       "自然语言推断 B 站")
expect(AIWebMediaClassifier.inferredSite(from: "小红书 露营") == "xiaohongshu.com",
       "自然语言推断小红书")
expect(AIWebMediaClassifier.inferredSite(from: "海边日落") == nil,
       "没有平台名时不强行收窄")

// HTML 正文与元数据
let sampleHTML = """
<html><head><title>示例 &amp; 标题</title>
<meta name="description" content="一段描述">
<meta property="og:image" content="https://example.com/cover.jpg">
<script>alert('x')</script><style>.a{color:red}</style></head>
<body><h1>标题</h1><p>第一段&nbsp;文字</p><p>第二段</p></body></html>
"""
let sampleMeta = AIHTMLText.metadata(from: sampleHTML)
expect(sampleMeta["title"] == "示例 & 标题", "抽取标题并解码实体")
expect(sampleMeta["description"] == "一段描述", "抽取 meta description")
expect(sampleMeta["image"] == "https://example.com/cover.jpg", "抽取 og:image")
let sampleText = AIHTMLText.plainText(from: sampleHTML)
expect(!sampleText.contains("alert") && !sampleText.contains("color:red"), "去掉脚本与样式")
expect(sampleText.contains("第一段 文字") && sampleText.contains("第二段"), "保留正文段落")

// search 的扩展映射
let searchBySource = AICapabilityRouting.searchCalls(kinds: [], sources: ["cinema"],
                                                     query: "沙丘", limit: 10, offset: 0,
                                                     filters: [:])
expect(searchBySource.map(\.toolName) == ["search_cinema_library"],
       "只给 sources=[cinema] 时不再混入照片检索")
let searchByLibrary = AICapabilityRouting.searchCalls(kinds: [], sources: ["library"],
                                                      query: "", limit: 10, offset: 0,
                                                      filters: [:])
expect(searchByLibrary.map(\.toolName) == ["search_photos"], "sources=[library] 只查照片")
let searchProgram = AICapabilityRouting.searchCalls(kinds: ["program"], sources: [],
                                                    query: "", limit: 10, offset: 0,
                                                    filters: ["channel": "cctv1"])
expect(searchProgram.first?.toolName == "get_tv_guide"
       && searchProgram.first?.arguments["channel"] as? String == "cctv1",
       "search(kinds=[program]) 需要频道并走节目单")
let searchWindow = AICapabilityRouting.searchCalls(kinds: [], sources: [],
                                                   query: "杭州", limit: 10, offset: 0,
                                                   scope: "window", filters: [:])
expect(searchWindow.first?.arguments["scope"] as? String == "window", "统一搜索透传 scope")
let searchCinemaFilters = AICapabilityRouting.searchCalls(kinds: ["movie"], sources: [],
                                                          query: "", limit: 10, offset: 0,
                                                          filters: ["genre": "科幻",
                                                                    "year": 2024,
                                                                    "watch_state": "unwatched"])
expect(searchCinemaFilters.first?.arguments["genre"] as? String == "科幻"
       && searchCinemaFilters.first?.arguments["year"] as? Int == 2024,
       "影院筛选透传 genre / year")
expect(AICapabilityRouting.searchCalls(kinds: ["smart_album"], sources: [],
                                       query: "", limit: 10, offset: 0,
                                       filters: [:]).isEmpty,
       "smart_album 由 Store 直接读取，不映射旧工具")

// 旧工具路由已下线：模型看到的始终是固定能力面，不再按关键词收窄。
// 旧工具的 90 份 schema 已在 PR 12 删除；36538 是删除前实测的固定基线。
let capabilityCost = schemaCost(AILibraryTools.capabilityHostDefinitions + AICapabilityTools.all)
let legacySchemaCost = 36538
print("\n工具 schema：旧工具全量 \(legacySchemaCost) 字符 → 能力面 \(capabilityCost) 字符，"
      + "节省 \(String(format: "%.1f", (1 - Double(capabilityCost) / Double(legacySchemaCost)) * 100))%")
expect(capabilityCost > 0 && capabilityCost < legacySchemaCost / 2,
       "能力面 schema 不到旧工具全量的一半")

var actionFailures = 0
for (text, expected) in actionCases {
    let actual = AIActionIntent.hasIntent(text)
    if actual != expected {
        actionFailures += 1
        print("FAIL  假完成判定：\(text) → 实际 \(actual ? "要动手" : "不动手")，期望 \(expected ? "要动手" : "不动手")")
    }
}
let actionTotal = actionCases.count
let actionAccuracy = Double(actionTotal - actionFailures) / Double(actionTotal)
print("假完成判定：\(actionTotal - actionFailures) / \(actionTotal) 通过，准确率 \(String(format: "%.1f", actionAccuracy * 100))%\n")

// 验收门槛：假完成判定 100%、能力面 schema 小于旧工具全量的一半（上面已断言）
expect(actionFailures == 0, "假完成判定 30 条全对（错 \(actionFailures) 条）")

// MARK: - Ref 闭环（L0）

let photoID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
let albumID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
let folderID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
let cinemaID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
let mountID = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!
let sourceID = UUID(uuidString: "66666666-6666-6666-6666-666666666666")!
let listID = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!
let tvSourceID = UUID(uuidString: "88888888-8888-8888-8888-888888888888")!
let smartAlbumID = UUID(uuidString: "99999999-9999-9999-9999-999999999999")!
let programStart = Date(timeIntervalSince1970: 1_798_000_000)

let refCases: [(String, AIRef)] = [
    ("photo", .photo(photoID)),
    ("album", .album(albumID)),
    ("folder", .folder(folderID)),
    ("person", .person("person-1")),
    ("place", .place("hangzhou")),
    ("scene", .scene("beach")),
    ("cinema", .cinema(scope: "local", entry: cinemaID)),
    ("series", .series(scope: "mount-\(mountID.uuidString)", id: "tmdb-123")),
    ("cinemaScope", .cinemaScope("local")),
    ("cinemaList", .cinemaList(listID)),
    ("catalog", .catalog(source: sourceID, item: "topic/2026 夏日")),
    ("networkCinema", .networkCinema(source: sourceID, item: "item-1")),
    ("catalogSource", .catalogSource(sourceID)),
    ("networkCinemaSource", .networkCinemaSource(sourceID)),
    ("catalogPerson", .catalogPerson("source|actress|name")),
    ("channel", .channel("cctv1")),
    ("program", .program(channel: "cctv1", start: programStart)),
    ("tvSource", .tvSource(tvSourceID)),
    ("smartAlbum", .smartAlbum(smartAlbumID)),
    ("trip", .trip("trip-2026")),
    ("memory", .memory("memory-1")),
    ("cloudMount", .cloudMount(mountID)),
    ("cloudFile", .cloudFile(mount: mountID, path: "/photos/a.jpg")),
    ("cloudFolder", .cloudFolder(mount: mountID, path: "/photos")),
    ("artifact", .artifact(listID)),
    ("task", .task(listID)),
    ("plan", .plan(listID)),
    ("note", .note(listID)),
    ("schedule", .schedule(listID)),
    ("job", .job(listID)),
    ("session", .session()),
    ("library", .library())
]

var refFailures = 0
for (name, ref) in refCases {
    guard let parsed = AIRef(rawValue: ref.rawValue) else {
        refFailures += 1
        print("FAIL  Ref 往返：\(name) 无法解析 \(ref.rawValue)")
        continue
    }
    if parsed != ref {
        refFailures += 1
        print("FAIL  Ref 往返：\(name) \(ref.rawValue) → \(parsed.rawValue)")
    }
}
expect(refFailures == 0, "32 类实体 Ref 往返稳定（错 \(refFailures) 条）")
expect(AIRef.catalog(source: sourceID, item: "topic/2026 夏日").rawValue.contains("%2F"),
       "catalog 条目里的斜杠被百分号编码，不会被拆成多段")

let invalidRefs = ["photo", "unknown:abc", "photo:", "photo:/abc", "photo:abc//def"]
var invalidAccepted = 0
for raw in invalidRefs where AIRef(rawValue: raw) != nil {
    invalidAccepted += 1
    print("FAIL  非法 Ref 被接受：\(raw)")
}
expect(invalidAccepted == 0, "非法 Ref 全部拒绝（误收 \(invalidAccepted) 条）")

let entityKindCount = AIRefKind.allCases.filter(\.isEntity).count
expect(entityKindCount == 32, "实体 kind 覆盖 32 类（实际 \(entityKindCount)）")

let urlRef = AIRef(rawValue: "url:https://example.com/a?b=1")!
expect(urlRef.kind == .url && urlRef.components == ["https://example.com/a?b=1"],
       "url ref 原样保留，不按斜杠拆分")
expect(AIRefKind.result.isEntity == false, "短期结果 ref 不算实体")

MainActor.assumeIsolated {
    let registry = AIEntityResolverRegistry([StubAIRefResolver()])
    expect(registry.canResolve(.album), "注册表能解析 album")
    expect(!registry.canResolve(.photo), "未注册的 photo 不应声称可解析")

    let found = registry.resolve(.album(albumID))
    expect(found.card?.title == "测试相簿", "已注册 Ref 返回实体卡片")
    expect(found.card?.ref == AIRef.album(albumID).rawValue, "卡片 ref 与输入一致")

    let identityOnly = found.card?.jsonObject(fields: ["identity"]) ?? [:]
    expect(identityOnly["title"] != nil && identityOnly["meta"] == nil,
           "identity 字段组不返回 meta")
    let withFacts = found.card?.jsonObject(fields: ["identity", "facts"]) ?? [:]
    expect(withFacts["meta"] != nil && withFacts["playable"] != nil,
           "facts 字段组返回 meta 与 playable")

    let analysisOnly = found.card?.jsonObject(fields: ["analysis"]) ?? [:]
    expect(analysisOnly["analysis"] != nil && analysisOnly["meta"] == nil,
           "analysis 字段组只返回富字段，不夹带 meta")
    expect(AIEntityCard.supportedFieldGroups.contains("insights"),
           "字段组声明包含 insights")

    let missing = registry.resolve(.photo(photoID))
    expect(missing.failure?.code == "unsupported_ref_kind", "未注册 Ref 返回 unsupported_ref_kind")

    let batch = registry.resolve([.album(albumID), .photo(photoID)])
    expect(batch.count == 2, "批量解析保持条数")
    expect(batch.first?.isFound == true && batch.last?.isFound == false, "批量解析单条失败不影响其余")
}

// MARK: - UnderstandCard（L0）

let evidence = AIEvidence(ref: AIRef.photo(photoID).rawValue,
                          field: "people",
                          value: "妈妈",
                          source: "local",
                          updatedAt: "2026-11-28T17:04:07Z")
let understandCard = AIUnderstandCard(
    ref: "person:test-1",
    summary: "镜头里留下了 12 个瞬间。",
    relations: [AIUnderstandRelation(kind: "companion", ref: "person:test-2", label: "父亲", count: 6)],
    aggregates: [AIUnderstandAggregate(name: "photos", value: 12, unit: "张")],
    semantic: [AIUnderstandSemantic(label: "偏爱傍晚的画面", confidence: 0.6, evidenceRefs: [evidence.ref])],
    evidence: [evidence],
    confidence: 0.7
)
let briefCard = understandCard.jsonObject(brief: true)
expect(briefCard["ref"] as? String == "person:test-1", "understand 卡片保留 ref")
expect((briefCard["evidence"] as? [Any])?.count == 1, "brief 返回证据摘要")
expect(briefCard["aggregates"] == nil && briefCard["relations"] == nil,
       "brief 不返回聚合与关系")
let fullCard = understandCard.jsonObject(brief: false)
expect((fullCard["aggregates"] as? [Any])?.count == 1, "full 返回聚合")
expect((fullCard["semantic"] as? [Any])?.count == 1, "full 返回语义结论")
let noEvidenceCard = AIUnderstandCard.insufficient(ref: "scene:none", message: "没有证据")
let noEvidenceObject = noEvidenceCard.jsonObject(brief: false)
expect(noEvidenceObject["insufficient_evidence"] as? Bool == true, "无证据返回 insufficient_evidence")
expect(noEvidenceObject["code"] as? String == "insufficient_evidence" && noEvidenceObject["evidence"] == nil,
       "无证据时不返回 evidence，也不编结论")

let diagnoseCard = AIUnderstandCard(
    ref: AIRef.photo(photoID).rawValue,
    summary: "容器 MKV 不在系统播放器白名单。",
    diagnosis: [AIUnderstandDiagnosis(cause: "容器 MKV 需要转封装",
                                      evidenceRefs: [AIRef.photo(photoID).rawValue],
                                      nextAction: "直接 play 会自动转封装")],
    evidence: [AIEvidence(ref: AIRef.photo(photoID).rawValue,
                          field: "container",
                          value: "mkv",
                          source: "playback")],
    confidence: 0.85
)
let diagnosisOnly = diagnoseCard.jsonObject(brief: false, aspects: ["diagnosis"])
expect((diagnosisOnly["diagnosis"] as? [Any])?.count == 1, "aspects=diagnosis 只返回诊断")
expect(diagnosisOnly["aggregates"] == nil && diagnosisOnly["summary"] == nil,
       "aspects 裁剪掉未请求的方面")
expect(diagnosisOnly["evidence"] != nil, "证据不受 aspects 裁剪")
let diagnosisItem = (diagnosisOnly["diagnosis"] as? [[String: Any]])?.first
expect(diagnosisItem?["cause"] != nil && diagnosisItem?["next_action"] != nil,
       "诊断包含 cause 与 next_action")
expect(AIUnderstandCard.supportedAspects.contains("diagnosis"), "方面声明包含 diagnosis")

// MARK: - @ 指认实体（人物 / 地点 / 影院 / 频道）

let personMention = AIMentionEntity(kind: .person,
                                    rawID: "p1",
                                    title: " 张三 ",
                                    subtitle: "12 张",
                                    ref: "person:p1")
expect(personMention?.title == "张三", "指认实体去掉标题两侧空白")
expect(personMention?.id == "person:p1", "指认实体 id 带类型前缀，跨类型不撞")
expect(personMention?.chipTitle == "人物 · 张三", "胶囊文案是「类型 · 名称」")
expect(personMention?.promptLine == "- 人物「张三」（12 张）ref: person:p1",
       "提示词行同时带副标题与 ref")

let channelMention = AIMentionEntity(kind: .channel,
                                     rawID: "cctv1",
                                     title: "CCTV-1",
                                     ref: "channel:cctv1")
expect(channelMention?.promptLine == "- 频道「CCTV-1」ref: channel:cctv1",
       "没有副标题时不带空括号")
expect(AIMentionEntity(kind: .place, rawID: "", title: "三亚", ref: "place:sanya") == nil,
       "缺少实体键时不生成指认项")
expect(AIMentionEntity(kind: .place, rawID: "sanya", title: "   ", ref: "place:sanya") == nil,
       "空标题不生成指认项")
expect(AIMentionEntity(kind: .cinema, rawID: "e1", title: "沙丘 2", ref: "") == nil,
       "缺 ref 不生成指认项")
expect(AIMentionEntity.Kind.allCases.count == 4,
       "指认实体覆盖人物 / 地点 / 影院 / 频道四类")

// MARK: - 定时任务补跑

let catchUpNow = Date(timeIntervalSince1970: 1_800_000_000)
func scheduledTask(_ title: String,
                   enabled: Bool = true,
                   nextOffset: TimeInterval?) -> AIScheduledTask {
    var task = AIScheduledTask(title: title, prompt: "图库体检")
    task.isEnabled = enabled
    task.nextRunAt = nextOffset.map { catchUpNow.addingTimeInterval($0) }
    return task
}
let missed = AIScheduleCatchUp.missed([
    scheduledTask("晚了 2 天", nextOffset: -172_800),
    scheduledTask("还没到", nextOffset: 3_600),
    scheduledTask("已暂停", enabled: false, nextOffset: -3_600),
    scheduledTask("没有排期", nextOffset: nil),
    scheduledTask("晚了 1 小时", nextOffset: -3_600)
], now: catchUpNow)
expect(missed.map(\.title) == ["晚了 2 天", "晚了 1 小时"],
       "补跑只取已到点的启用任务，并按原定时间排序")
expect(AIScheduleCatchUp.missed([], now: catchUpNow).isEmpty, "没有任务时补跑为空")
expect(AIScheduleCatchUp.promptPrefix(title: "每周体检") == "⏰ 补跑 · 每周体检：",
       "补跑提问带独立前缀")

// MARK: - 金额换算与审计解析

let unpriced = AIModelPrice()
expect(unpriced.isConfigured == false, "两项单价为 0 视为未定价")
expect(unpriced.cost(promptTokens: 1_000, completionTokens: 1_000) == nil,
       "未定价时返回 nil，不把 0 当成免费")

let price = AIModelPrice(inputPerMillion: 2, outputPerMillion: 8)
expect(price.isConfigured, "填了任一项就视为已定价")
if let cost = price.cost(promptTokens: 1_000_000, completionTokens: 500_000) {
    expect(abs(cost - 6) < 0.0001, "金额 = 输入 + 输出按百万 token 换算")
} else {
    expect(false, "已定价时应返回金额")
}
expect(price.cost(promptTokens: 0, completionTokens: 0) == 0, "零 token 记 0 元")
expect(price.amountText(0.1234) == "¥0.1234", "小于 1 元保留四位")
expect(price.amountText(12.345) == "¥12.35", "大于 1 元保留两位")
expect(AIModelPrice(inputPerMillion: -5, outputPerMillion: 0).inputPerMillion == 0, "负单价收敛为 0")

let pricingJSON = #"{"model":"deepseek-chat","pricing":{"deepseek-chat":{"inputPerMillion":2,"outputPerMillion":8}}}"#
if let data = pricingJSON.data(using: .utf8),
   let config = try? JSONDecoder().decode(AIConfig.self, from: data) {
    expect(config.pricing["deepseek-chat"]?.outputPerMillion == 8, "单价随配置解码")
    expect(config.pricing["deepseek-chat"]?.currencySymbol == "¥", "缺省货币符号是人民币")
} else {
    expect(false, "带单价的配置应能解码")
}

let auditLine = #"{"args":"id=abc","at":"2026-11-30T09:15:02Z","ok":true,"risk":"reversible","summary":"已收藏 3 张","task":"T1","tool":"photo.favorite"}"#
let auditRecord = AIAuditRecord(jsonLine: auditLine)
expect(auditRecord?.tool == "photo.favorite", "审计行解析出工具名")
expect(auditRecord?.risk == .reversible && auditRecord?.isWrite == true, "可逆写算写操作")
expect(auditRecord?.isOK == true && auditRecord?.at != nil, "审计行保留成败与时间")
expect(auditRecord?.summary == "已收藏 3 张", "审计行保留结果摘要")

let readLine = #"{"at":"2026-11-30T09:15:02.123Z","ok":false,"risk":"read","tool":"search"}"#
let readRecord = AIAuditRecord(jsonLine: readLine)
expect(readRecord?.isWrite == false, "只读不算写操作")
expect(readRecord?.isOK == false, "失败状态解析正确")
expect(readRecord?.at != nil, "带毫秒的时间也能解析")

expect(AIAuditRecord(jsonLine: "not json") == nil, "非 JSON 行被跳过")
expect(AIAuditRecord(jsonLine: #"{"tool":""}"#) == nil, "缺工具名的行被跳过")
expect(AIAuditRecord(jsonLine: #"{"tool":"search","risk":"unknown"}"#)?.risk == nil,
       "未知风险不硬塞等级")

let auditOrder = AIAuditRecord.parse("""
{"tool":"first","risk":"read"}
{"tool":"second","risk":"read"}
{"tool":"third","risk":"read"}
""", limit: 2)
expect(auditOrder.map(\.tool) == ["third", "second"], "审计读取从新到旧并遵守上限")

@MainActor
private final class StubAIRefResolver: AIEntityResolver {
    let kinds: Set<AIRefKind> = [.album]
    func resolve(_ ref: AIRef) -> AIEntityResolution {
        .found(AIEntityCard(
            ref: ref.rawValue,
            kind: ref.kind,
            title: "测试相簿",
            details: [
                "analysis": .object([
                    "state": .string("ready"),
                    "tags": .strings(["海边"])
                ])
            ]
        ))
    }
}

CheckRecorder.shared.finish()
