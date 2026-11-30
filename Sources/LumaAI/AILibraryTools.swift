import Foundation
import LumaDomain

/// 提供给智能助手的本地工具：检索、浏览、相簿、文件夹、图片与视频。
/// 所有写操作都先经过用户确认，再走 LibraryStore 现有方法落盘。
package enum AILibraryTools {
    /// 需要用户确认的写操作。
    package static let writeToolNames: Set<String> = Set([
        "create_albums", "add_photos_to_album", "remove_photos_from_album",
        "rename_album", "delete_album", "move_album", "set_album_cover",
        "create_folder", "rename_folder", "delete_folder",
        "set_favorite", "set_hidden", "set_rating", "set_flag", "set_color_label",
        "add_keywords", "remove_keywords",
        "set_title", "compress_photos", "beautify_photos", "trash_photos", "restore_photos",
        "cleanup_tv_channels", "make_smart_album"
    ])
        .union(cinemaWriteToolNames)
        .union(catalogWriteToolNames)
        .union(tvWriteToolNames)

    /// 2.2 的旧工具名（冻结基线）。PR 12 起这些工具不再有 schema，
    /// 只保留名字用于「旧工具名不得出现在提示词 / 工具面」的回归审计。
    package static let legacyToolNames: Set<String> = [
        "search_photos", "unified_search", "list_albums", "list_folders", "list_videos",
        "get_photo_info", "list_keywords", "list_people", "library_overview", "library_insights",
        "list_trips", "play_trip_memory", "library_health_report", "resume_watching", "today_digest",
        "select_photos", "open_photo", "open_search_result",
        "create_albums", "add_photos_to_album", "remove_photos_from_album",
        "rename_album", "delete_album", "move_album", "set_album_cover",
        "create_folder", "rename_folder", "delete_folder",
        "set_favorite", "set_hidden", "set_rating", "set_flag", "set_color_label",
        "add_keywords", "remove_keywords",
        "set_title", "compress_photos", "beautify_photos", "trash_photos", "restore_photos",
        "generate_share_copy", "cleanup_tv_channels", "make_smart_album", "identify_events"
    ]

    /// 2.2 旧工具全量（含影院 / 资源 / 网络影院 / 电视）的冻结数量：
    /// 只作为成本指标的分母，不再持有那 90 份 schema。
    package static let legacyToolCount = 90

    /// 能力面沿用的确定性定义：get / understand / navigate / operate 本来就是能力位，
    /// 切换后继续用同一份 schema，避免两套参数各说各话。
    package static var capabilityHostDefinitions: [AIRequestTool] {
        [getEntities, understandEntities, navigate, operateCommands]
    }

    /// 高风险写工具：「仅高风险」审批模式下仍然弹窗。
    /// 只收会删除、覆盖原文件或批量改大量数据的操作。
    package static let riskyToolNames: Set<String> = [
        "trash_photos", "compress_photos",
        "delete_album", "delete_folder",
        "scrape_cinema", "refresh_cinema_metadata",
        "ignore_cinema", "manage_cinema_progress"
    ]

    /// 同一次工具调用是否属于高风险；少数工具要按 action 判断。
    package static func isRisky(_ call: AIToolCall) -> Bool {
        if call.name == "operate" {
            let args = arguments(call.arguments)
            if bool(args["dry_run"], fallback: false) { return false }
            return risk(for: "operate", arguments: args) == .destructive
        }
        if riskyToolNames.contains(call.name) { return true }
        if call.name == "manage_cinema_list" {
            let args = arguments(call.arguments)
            let action = string(args["action"]) ?? ""
            return action == "delete" || action == "clear_items"
        }
        return false
    }

    /// 写操作判定：内置写工具 + 外部 MCP 工具（可能产生副作用，一律走审批）。
    package static func isWrite(_ name: String) -> Bool {
        writeToolNames.contains(name) || name.hasPrefix("mcp__")
    }

    /// 参数感知的写判定：`operate(dry_run: true)` 只出计划与 diff，不落盘、不审批。
    package static func isWrite(_ name: String, arguments args: [String: Any]) -> Bool {
        if name == "operate" {
            if bool(args["dry_run"], fallback: false) { return false }
            return risk(for: name, arguments: args) != .read
        }
        // `deliver` 只有沉淀成相簿时才写库；分享文案与报告是只读产物。
        if name == "deliver" {
            let type = string(args["type"]) ?? ""
            return type == "album" || type == "smart_album"
        }
        return isWrite(name)
    }

    /// 工具的风险等级：只读 / 可逆写 / 破坏性 / 外部副作用。
    /// 这是审批 2.0 的唯一分类入口，界面与执行侧不再各自维护名单。
    package static func risk(for name: String, arguments args: [String: Any] = [:]) -> AIRiskLevel {
        if name.hasPrefix("mcp__") { return .external }
        if name == "operate" {
            if bool(args["dry_run"], fallback: false) { return .read }
            let domain = string(args["domain"]) ?? ""
            let action = string(args["action"]) ?? ""
            guard let descriptor = AICommandRegistry.descriptor(domain: domain, action: action) else {
                return .reversible
            }
            return AICommandRegistry.risk(descriptor, args: (args["args"] as? [String: Any]) ?? [:])
        }
        if name == "deliver" {
            let type = string(args["type"]) ?? ""
            return (type == "album" || type == "smart_album") ? .reversible : .read
        }
        if !writeToolNames.contains(name) {
            if externalToolNames.contains(name) || name.hasPrefix("play_") {
                return .external
            }
            return .read
        }
        if riskyToolNames.contains(name) { return .destructive }
        if name == "manage_cinema_list" {
            let action = string(args["action"]) ?? ""
            if action == "delete" || action == "clear_items" { return .destructive }
        }
        if name == "compress_photos" || name == "trash_photos" { return .destructive }
        if externalToolNames.contains(name) { return .external }
        return .reversible
    }

    /// 有外部副作用的工具：会请求站点、打开外链或开始播放。
    package static let externalToolNames: Set<String> = [
        "search_catalog", "browse_catalog", "play_catalog_item",
        "play_cinema", "play_network_cinema", "play_tv_channel",
        "play_trip_memory", "open_photo", "open_search_result"
    ]

    /// 工具的中文短名：助手运行中用一句话说明「正在做什么」。
    package static func shortTitle(for name: String) -> String {
        switch name {
        // 能力面：模型调用的是这 11 个入口，旧工具名只出现在适配器内部。
        case "search": return "检索内容"
        case "get": return "读取事实"
        case "understand": return "解释与诊断"
        case "play": return "打开播放"
        case "playback": return "控制播放"
        case "deliver": return "交付成果物"
        case "help": return "查询能力"
        case "read_url": return "读取网页"
        case "ask_user": return "向你确认"
        case "search_photos", "unified_search", "list_videos", "list_albums", "list_folders",
             "search_cinema_library", "search_catalog", "list_catalog_watchlist",
             "catalog_new_today", "search_network_cinema", "list_network_cinema":
            return "检索内容"
        case "get_photo_info", "list_keywords", "list_people", "library_overview":
            return "读取图库信息"
        case "library_insights":
            return "分析图库画像"
        case "list_trips":
            return "读取旅行"
        case "play_trip_memory":
            return "播放回忆影片"
        case "library_health_report":
            return "读取图库体检"
        case "resume_watching":
            return "汇总未看完"
        case "today_digest":
            return "生成今日日报"
        case "list_cinema_items", "cinema_tree", "list_cinema_scopes",
             "list_cinema_series", "list_cinema_lists", "list_cinema_activity",
             "list_catalog_sources", "list_catalog_following", "list_network_cinema_sources",
             "network_cinema_history":
            return "读取目录与清单"
        case "search_cinema_candidates":
            return "搜索影片候选"
        case "apply_cinema_match":
            return "写回匹配结果"
        case "scrape_cinema", "refresh_cinema_metadata", "match_cinema":
            return "刮削影片资料"
        case "create_albums", "add_photos_to_album", "remove_photos_from_album",
             "rename_album", "delete_album", "move_album", "set_album_cover",
             "create_folder", "rename_folder", "delete_folder":
            return "整理相簿"
        case "compress_photos", "beautify_photos":
            return "处理图片"
        case "trash_photos", "restore_photos":
            return "整理最近删除"
        case "set_favorite", "set_hidden", "add_keywords", "remove_keywords", "set_title",
             "set_rating", "set_flag", "set_color_label":
            return "修改照片信息"
        case "operate":
            return "执行操作"
        case "update_cinema_state", "manage_cinema_list", "ignore_cinema",
             "restore_cinema_ignored", "set_cinema_intro_skip", "manage_cinema_progress":
            return "更新影院状态"
        case "navigate", "select_photos", "open_photo", "open_search_result",
             "navigate_cinema", "play_cinema", "browse_catalog",
             "play_catalog_item", "play_network_cinema",
             "navigate_tv", "play_tv_channel":
            return "调整界面"
        case "list_tv_sources", "list_tv_channels", "get_tv_guide", "tv_tonight":
            return "读取电视节目"
        case "cinema_health_report":
            return "读取影院报告"
        case "favorite_tv_channel":
            return "收藏频道"
        case "generate_share_copy":
            return "写分享文案"
        case "cleanup_tv_channels":
            return "清洗电视频道"
        case "make_smart_album":
            return "创建智能相簿"
        case "identify_events":
            return "识别事件"
        default:
            if name.hasPrefix("list_") { return "读取列表" }
            return "执行操作"
        }
    }

    // MARK: - 检索


    /// 跨来源统一检索：与界面搜索结果页共用同一套 SearchProviding 内核。


    private static var getEntities: AIRequestTool {
        AIRequestTool(
            name: "get",
            description: "按稳定 ref 批量获取任意对象（照片、相簿、人物、场景、影院、资源源、频道、节目、旅行、回忆等）的身份、事实与可执行动作。refs 来自 search 或上一轮结果，不要手写；fields 可选 identity / facts / actions，response_format 控制详略。",
            parameters: objectSchema([
                "refs": arraySchema(["type": "string"],
                                    description: "实体 ref 列表，例如 photo:UUID、album:UUID、cinema:local/UUID；最多 50 个"),
                "fields": arraySchema(["type": "string"],
                                      description: "可选字段组：identity / facts / actions / all；不传按 response_format"),
                "response_format": enumSchema(["brief", "normal", "full"],
                                              "brief 只给身份；normal 加事实与动作（默认）；full 给全部已实现字段")
            ], required: ["refs"])
        )
    }

    private static var understandEntities: AIRequestTool {
        AIRequestTool(
            name: "understand",
            description: "解释对象的画像与问题：人物的足迹 / 同框，地点的季节 / 地标，场景占比，影院为什么没识别，资源源为什么离线，频道信号与 EPG，视频为什么需要转码；联网开启后也能理解外部图片地址。每条结论都带 evidence；证据不足时返回 insufficient_evidence，不要猜测。refs 来自 search 或 get。",
            parameters: objectSchema([
                "refs": arraySchema(["type": "string"],
                                    description: "实体 ref 列表，例如 person:UUID、place:ID、scene:person、cinema:local/UUID、catalog_source:UUID、channel:ID、photo:UUID（视频）、url:https://…（图片）；最多 5 个"),
                "aspects": arraySchema(["type": "string"],
                                       description: "只要哪些方面：summary / relations / aggregates / semantic / capabilities / diagnosis；不传返回全部"),
                "prompt": stringSchema("仅当 refs 是图片 URL 时使用：想了解的重点，例如「图里写了什么字」「这是什么风格」"),
                "response_format": enumSchema(["brief", "normal", "full"],
                                              "brief 只给结论与证据摘要；normal 同 full 但受单轮预算约束（默认）；full 带完整聚合与语义")
            ], required: ["refs"])
        )
    }

    private static var operateCommands: AIRequestTool {
        // 计数从注册表读，避免新增动作后提示词里的动作数 / 领域数再次过期。
        let actionCount = AICommandRegistry.actions.count
        let domainCount = AICommandRegistry.domains.count
        return AIRequestTool(
            name: "operate",
            description: "执行一个写动作，执行前会弹审批并展示字段 diff。targets 用 search 或 get 返回的 ref，不要手写；dry_run=true 只返回计划与 diff。已支持 photo / album / folder / cinema / catalog / tv / artifact / app / library 共 \(domainCount) 个领域、\(actionCount) 个动作，例如 photo.favorite / photo.rate / album.create / folder.rename / cinema.state / catalog.watchlist / tv.favorite / artifact.remove / app.setting.set / app.export.run / app.share.create / library.switch / library.import / library.save_images / tv.source.add。app.setting.set 只接受白名单键：appearance / grid_columns / video.autoplay / video.mute_by_default / viewer.filmstrip；app.export.run 默认导出到 ~/Downloads/拾光导出-日期，可用 args.folder 指定用户目录下的路径；app.share.create 用 targets + args.title 生成 ~/Downloads/拾光分享 下的本地分享包；library.switch 必须先 search(kinds=[library]) 拿 ref；library.import 用 args.path 接入已有 .photoslibrary；library.save_images 用 args.urls 下载 http(s) 图片写入当前图库（单次最多 12 张，可带 album_name），官方「照片」图库作为当前库时走 PhotoKit 排队写入，会按设置里的审批策略确认；tv.source.add 用 args.url 添加公网 M3U 电视源（可选 name / region）。",
            parameters: objectSchema([
                "domain": enumSchema(["photo", "album", "folder", "cinema", "catalog", "tv",
                                      "library", "app", "artifact"],
                                     "动作归属领域"),
                "action": stringSchema("动作名，例如 favorite / rate / flag / keyword.add / add"),
                "targets": arraySchema(["type": "string"],
                                       description: "目标 ref 列表，例如 photo:UUID、album:UUID；上限由动作声明"),
                "args": ["type": "object",
                         "description": "动作参数，例如 {\"favorite\":true} / {\"rating\":5} / {\"keywords\":[\"海边\"]} / {\"album_id\":\"album:UUID\"}",
                         "additionalProperties": true],
                "dry_run": booleanSchema("只返回计划与 diff，不执行（默认 false）")
            ], required: ["domain", "action"])
        )
    }













    // MARK: - 浏览

    private static var navigate: AIRequestTool {
        AIRequestTool(
            name: "navigate",
            description: "切换用户当前浏览的范围，并可选设置筛选、搜索词与排序。覆盖图库、相簿、文件夹、场景、人物、关键词、地图与地点、重复项、整理工作室（评分 / 旗标 / 色标 / 图库体检）等全部页面。只改变界面视图，不修改图库内容。",
            parameters: objectSchema([
                "target": enumSchema(["library", "favorites", "videos", "screenshots", "hidden", "trash",
                                      "all_albums", "album", "folder", "collections", "recently_saved",
                                      "duplicates", "map", "places", "people", "keywords",
                                      "media_types", "scenes", "more_items", "selfies", "panoramas",
                                      "live_photos", "animated", "raws", "ocr_texts", "health",
                                      "ratings", "flags", "color_labels", "blurry",
                                      "similar_duplicates", "large_videos", "revisit",
                                      "scene", "recently_edited", "imports"],
                                     "要切换到的范围；album 需配合 album_id/album_name，folder 需配合 folder_id/folder_name，scene 需配合 scene"),
                "album_id": stringSchema("相簿 id；target = album 时使用"),
                "album_name": stringSchema("相簿名称；target = album 时可用名称代替 id"),
                "folder_id": stringSchema("文件夹 id；target = folder 时使用"),
                "folder_name": stringSchema("文件夹名称；target = folder 时可用名称代替 id"),
                "scene": stringSchema("场景 id 或名称，例如「自然风景」「美食」；target = scene 时使用"),
                "filter": enumSchema(["all", "favorites", "edited", "photos", "videos", "screenshots"],
                                     "额外筛选条件，可省略"),
                "search": stringSchema("搜索词，可省略；填了会进入搜索状态"),
                "search_scope": enumSchema(["global", "module", "window"],
                                           "搜索范围：global 打开全部来源的统一搜索结果页（默认）；module 只搜当前页面所属模块；window 只过滤当前网格"),
                "sort": enumSchema(["capturedAt", "addedAt", "title", "filename", "fileSize", "kind", "camera", "place", "duration"],
                                   "排序字段，可省略"),
                "ascending": booleanSchema("是否升序，可省略")
            ], required: ["target"])
        )
    }

    /// 打开一条统一搜索命中：引用最近一次 unified_search 的结果编号。



    // MARK: - 相簿








    // MARK: - 文件夹




    // MARK: - 图片与视频
















    /// 事件三元组：本地看图模型逐张标注活动 / 参与者 / 地点类型，按事件聚组后交给核对面板。

    // MARK: - JSON Schema 构造

    private static var photoIDsSchema: [String: Any] {
        arraySchema(["type": "string"],
                    description: "照片或视频的 id（UUID，也支持候选编号 #3 或唯一文件名）")
    }

    package static func objectSchema(_ properties: [String: Any],
                             required: [String] = []) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        return schema
    }

    package static func arraySchema(_ items: [String: Any], description: String) -> [String: Any] {
        ["type": "array", "items": items, "description": description]
    }

    package static func stringSchema(_ description: String) -> [String: Any] {
        ["type": "string", "description": description]
    }

    package static func booleanSchema(_ description: String) -> [String: Any] {
        ["type": "boolean", "description": description]
    }

    package static func integerSchema(_ description: String,
                              minimum: Int,
                              maximum: Int) -> [String: Any] {
        ["type": "integer", "description": description,
         "minimum": minimum, "maximum": maximum]
    }

    package static func enumSchema(_ values: [String], _ description: String) -> [String: Any] {
        ["type": "string", "description": description, "enum": values]
    }

    // MARK: - 参数解析

    package static func arguments(_ raw: String) -> [String: Any] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 少数模型会把参数包在 Markdown 代码块里。
        if text.hasPrefix("```") {
            text = text.replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```JSON", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return object
    }

    package static func stringArray(_ value: Any?) -> [String] {
        if let list = value as? [String] { return list }
        if let list = value as? [Any] { return list.compactMap { $0 as? String } }
        if let string = value as? String { return [string] }
        return []
    }

    package static func objectArray(_ value: Any?) -> [[String: Any]] {
        if let list = value as? [[String: Any]] { return list }
        if let list = value as? [Any] { return list.compactMap { $0 as? [String: Any] } }
        return []
    }

    package static func integer(_ value: Any?, fallback: Int) -> Int {
        if let int = value as? Int { return int }
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String, let int = Int(string) { return int }
        return fallback
    }

    package static func bool(_ value: Any?, fallback: Bool) -> Bool {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return fallback
    }

    package static func string(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    // MARK: - 一键整理指令

    /// 影院顶栏「一键智能整理」的预设指令：怎么分组、怎么判断电影 / 剧集、季集怎么对齐，
    /// 全交给模型；工具只负责提供目录树、候选与写回。
    package static func cinemaAutoMatchPrompt(scopeName: String) -> String {
        """
        请帮我把当前影院「\(scopeName)」整理匹配好。全程只写元数据与海报，不移动、不改名、不删除任何视频文件。

        步骤：
        1. 先调用 cinema_tree（省略 folder）看顶层文件夹概览；对含视频的目录用 depth 2–3、limit 1000–5000 一次性把整棵子树（含各季文件）读回来，几千个文件也尽量一两次读完，不要一个目录一个目录来回翻。
        2. 判断电影还是剧集以文件名为准，不要只看目录结构：
           - 文件名里有 SxxExx / 1x02 / EPxx / Exx / 第 N 集，或同组连续纯数字（目录或文件名带 Season N / 第 N 季 / Sxx）→ 剧集。
           - 文件名带年份、分辨率（2160p / 4K）、片源（BluRay / WEB-DL / REMUX）而没有集号 → 电影。
           - 同一文件夹里可能有多部电影：第一部 / 第二部、Part 1 / Part 2、不同年份的续集，它们是不同作品，不要当成一部剧的不同集。
        3. 先分组再匹配，同一作品的多版本只算一个作品：
           - 多版本包括 4K / 1080p、HDR / DV 杜比视界、REMUX / 蓝光原盘 / WEB-DL、国语 / 中字 / 导演剪辑版 / 加长版 / 未删减、上下部等。
           - parsed_title 相同且 parsed_year 相同的文件通常是同一部作品的不同版本；写回时这一批要放在同一次 apply_cinema_match 里，不要只写其中一份。
           - 剧集同一集的多版本（4K 与 1080p 各一份）要映射到同一个集号。
        4. 用 search_cinema_candidates 搜候选：剧集传 is_tv=true，电影传 is_tv=false；query 用干净的片名（去掉年份、分辨率、编码、字幕组、季集号与版本标签），year 用文件名或目录里的年份。优先选片名完全一致、年份一致、类型一致；同名动画 / 短片 / 不同版本不要选。
        5. 写回：
           - 剧集：apply_cinema_match 传 folder（或 photo_ids）、candidate_id、season，并用 episodes 逐文件给出集号（SxxExx / EPxx / 第 N 集 / 纯数字）。同一部剧不同季分开应用，季与集都要对得上。
           - 电影：apply_cinema_match 传 candidate_id；文件夹里只有这一部作品时可用 folder。
           - 文件夹里有续集、合集等多部作品时，必须用 photo_ids 按作品分批应用，同一作品的多版本放同一批。
        6. 每一批处理完可调用 cinema_tree(only_unmatched=true, depth=3) 复查；还有未识别的就继续，可以连续多轮，直到整理完。大批量目录一次读全、一次批量写回，减少来回调用。
        7. 最后用一段话汇总：匹配成功多少部 / 多少集（说明合并了哪些多版本），还剩多少未识别，哪些没有候选或不确定需要人工确认。

        约束：
        - 一个文件夹里的视频不一定属于同一部作品：先按文件名分组，再决定用 folder 还是 photo_ids。
        - 候选不确定时宁可跳过并在最后列出，不要乱匹配。
        - 不要调用 match_cinema 的「取第一条」快捷方式，必须自己看候选后再 apply_cinema_match。
        """
    }

    // MARK: - 确认弹窗文案

    /// 用于确认弹窗的可读描述。
    /// 各业务域先自行认领（影院 / 网络资源 / 网络电视），剩下的图库工具在这里兜底。
    package static func describe(_ call: AIToolCall) -> String {
        if let text = describeCinema(call) ?? describeCatalog(call) ?? describeTV(call) {
            return text
        }
        let args = arguments(call.arguments)
        let photoCount = stringArray(args["photo_ids"]).count
        let albumName = string(args["album_name"])
        let folderName = string(args["folder_name"])
        if call.name == "operate" {
            let domain = string(args["domain"]) ?? ""
            let action = string(args["action"]) ?? ""
            let targets = stringArray(args["targets"]).count
            if let descriptor = AICommandRegistry.descriptor(domain: domain, action: action) {
                return targets > 0 ? "\(descriptor.title)：\(targets) 项" : descriptor.title
            }
            return "执行动作 \(domain).\(action)"
        }
        switch call.name {
        case "create_albums":
            let albums = objectArray(args["albums"])
            let parts = albums.compactMap { item -> String? in
                guard let name = string(item["name"]) else { return nil }
                return "\(name)（\(stringArray(item["photo_ids"]).count) 项）"
            }
            return "创建/更新相簿：\(parts.joined(separator: "、"))"
        case "add_photos_to_album":
            return "加入相簿「\(albumName ?? "已有相簿")」：\(photoCount) 项"
        case "remove_photos_from_album":
            return "从相簿「\(albumName ?? "已有相簿")」移出：\(photoCount) 项"
        case "rename_album":
            return "相簿改名为「\(string(args["new_name"]) ?? "")」"
        case "delete_album":
            return "删除相簿「\(albumName ?? "指定相簿")」（不会删除照片）"
        case "move_album":
            return "移动相簿到「\(folderName ?? "顶层")」"
        case "set_album_cover":
            return "更新相簿「\(albumName ?? "指定相簿")」的封面"
        case "create_folder":
            return "新建文件夹「\(string(args["name"]) ?? "")」"
        case "rename_folder":
            return "文件夹改名为「\(string(args["new_name"]) ?? "")」"
        case "delete_folder":
            return "删除文件夹「\(folderName ?? "指定文件夹")」及其中的相簿（不会删除照片）"
        case "set_favorite":
            let favorite = bool(args["favorite"], fallback: true)
            return "\(favorite ? "收藏" : "取消收藏") \(photoCount) 项"
        case "set_hidden":
            let hidden = bool(args["hidden"], fallback: true)
            return "\(hidden ? "隐藏" : "取消隐藏") \(photoCount) 项"
        case "set_rating":
            let rating = integer(args["rating"], fallback: 0)
            return rating == 0 ? "清除 \(photoCount) 项的星级评分"
                : "把 \(photoCount) 项设为 \(rating) 星"
        case "set_flag":
            let flag = string(args["flag"]) ?? "none"
            return "\(photoCount) 项旗标设为「\(flag)」"
        case "set_color_label":
            let label = string(args["label"]) ?? "none"
            return "\(photoCount) 项色标设为「\(label)」"
        case "add_keywords":
            let keywords = stringArray(args["keywords"]).joined(separator: "、")
            return "为 \(photoCount) 项添加关键词：\(keywords)"
        case "remove_keywords":
            let keywords = stringArray(args["keywords"]).joined(separator: "、")
            return "从 \(photoCount) 项移除关键词：\(keywords)"
        case "set_title":
            return "为 \(photoCount) 项设置标题「\(string(args["title"]) ?? "")」"
        case "compress_photos":
            let mode = string(args["mode"]) ?? "lossy"
            if mode == "lossless" {
                return "无损压缩 \(photoCount) 张照片（保持像素与尺寸，仅移除元数据或转 PNG，会替换原文件）"
            }
            let quality = integer(args["quality"], fallback: 80)
            let maxDimension = integer(args["max_dimension"], fallback: 0)
            let sizePart = maxDimension > 0 ? "、长边 \(maxDimension)px" : ""
            return "有损压缩 \(photoCount) 张照片（质量 \(quality)%\(sizePart)，会替换原文件）"
        case "beautify_photos":
            let strength = integer(args["strength"], fallback: 100)
            return "智能美化 \(photoCount) 张照片（强度 \(strength)%，生成副本，原图保留）"
        case "trash_photos":
            return "把 \(photoCount) 项移入最近删除"
        case "restore_photos":
            return "从最近删除恢复 \(photoCount) 项"
        case "select_photos":
            return "选中 \(photoCount) 项"
        default:
            return call.name
        }
    }
}
