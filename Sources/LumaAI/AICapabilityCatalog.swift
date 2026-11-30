import Foundation

/// 一个基础能力：模型只看到这 11 个入口，具体对象与动作通过 ref / 动作注册表发现。
/// 命名避开 `AICapability`（提供商能力位），这里是面向用户的能力条目。
package struct AICapabilityEntry: Sendable, Equatable {
    package let id: String
    package let title: String
    package let summary: String
    /// 尚未实现的能力在这里写明原因；nil 表示可用。
    package let pending: String?

    package var isAvailable: Bool { pending == nil }

    package var jsonObject: [String: Any] {
        var object: [String: Any] = [
            "id": id,
            "title": title,
            "summary": summary,
            "available": isAvailable
        ]
        if let pending { object["pending"] = pending }
        return object
    }
}

/// 能力目录：11 个基础能力是模型的全部工具面；旧工具只在能力适配器内部使用。
package enum AICapabilityCatalog {
    package static let capabilities: [AICapabilityEntry] = [
        AICapabilityEntry(id: "search",
                          title: "发现对象",
                          summary: "按关键词、来源与类型检索照片、相簿、人物、影院、网络资源与电视；联网开启后还可检索公网网页、图片与视频地址。返回带稳定 ref 的分区结果；列表也走 search。",
                          pending: nil),
        AICapabilityEntry(id: "get",
                          title: "拿到事实",
                          summary: "按 ref 批量读取身份、事实、状态、关系、权限、播放、来源、动作与分析缓存；只读缓存，不做重分析。",
                          pending: nil),
        AICapabilityEntry(id: "understand",
                          title: "解释与诊断",
                          summary: "解释人物 / 地点 / 场景 / 图库画像，诊断影院未识别、资源源离线、频道信号与视频转码；联网开启后可理解外部图片。每条结论带 evidence。",
                          pending: nil),
        AICapabilityEntry(id: "navigate",
                          title: "去到哪里",
                          summary: "切换模块、范围、筛选、排序与搜索词，选中对象或打开详情；只改界面，不修改数据。",
                          pending: nil),
        AICapabilityEntry(id: "play",
                          title: "播放任何目标",
                          summary: "播放照片 / 视频、影院条目、剧集、网络资源、网络影院、电视频道与旅行回忆；URL 播放在联网能力开启后支持。",
                          pending: nil),
        AICapabilityEntry(id: "playback",
                          title: "播放中控制",
                          summary: "查询当前播放状态，或暂停、继续、跳转、倍速、音量、静音、音轨、字幕与停止。",
                          pending: nil),
        AICapabilityEntry(id: "operate",
                          title: "操作任何对象",
                          summary: "唯一写入口：按 domain + action 修改照片、相簿、文件夹、影院、网络资源与电视，也能把网络图片下载进图库；先 dry_run 看 diff，再执行。",
                          pending: nil),
        AICapabilityEntry(id: "read_url",
                          title: "读取网页",
                          summary: "读取 http(s) 网页正文与元数据；不执行脚本、不下载附件，拒绝本机与内网地址。",
                          pending: "联网默认关闭；在设置 › 智能助手 › 工具里打开「联网能力」后可用。"),
        AICapabilityEntry(id: "deliver",
                          title: "交付成果物",
                          summary: "把对话结果沉淀成分享文案、报告或相簿；本地分享文件包走 operate(app.share.create)。",
                          pending: nil),
        AICapabilityEntry(id: "help",
                          title: "能力与动作索引",
                          summary: "返回能力说明、operate 动作语法、参数示例与当前权限；不确定动作时先 help。",
                          pending: nil),
        AICapabilityEntry(id: "ask_user",
                          title: "追问澄清",
                          summary: "信息不足或存在多种合理解释时先问；后台任务禁用，避免挂起。",
                          pending: nil)
    ]

    package static var available: [AICapabilityEntry] {
        available(webEnabled: false)
    }

    package static var availableIDs: [String] {
        availableIDs(webEnabled: false)
    }

    /// 联网开关只影响 read_url；其余能力始终可用。
    package static func available(webEnabled: Bool) -> [AICapabilityEntry] {
        capabilities.filter { $0.isAvailable || ($0.id == "read_url" && webEnabled) }
    }

    package static func availableIDs(webEnabled: Bool) -> [String] {
        available(webEnabled: webEnabled).map(\.id)
    }

    package static func capability(id: String) -> AICapabilityEntry? {
        capabilities.first { $0.id == id }
    }
}

/// 能力 → 旧工具的一次等价调用。能力适配器只做参数翻译与结果整形，
/// 行为仍由旧实现保证；这也是双轨期「结果一致」的来源。
package struct AICapabilityCall {
    package let toolName: String
    package let arguments: [String: Any]

    package init(_ toolName: String, _ arguments: [String: Any] = [:]) {
        self.toolName = toolName
        self.arguments = arguments
    }
}

/// 能力到旧工具的参数翻译：纯函数，便于 L0 断言，不依赖图库状态。
package enum AICapabilityRouting {
    /// `search` 要执行的旧工具调用；按 kinds / sources 收窄，去重且保持顺序。
    package static func searchCalls(kinds: [String],
                                    sources: [String],
                                    query: String,
                                    limit: Int,
                                    offset: Int,
                                    scope: String = "all",
                                    filters: [String: Any]) -> [AICapabilityCall] {
        var calls: [AICapabilityCall] = []
        var seen = Set<String>()
        func add(_ call: AICapabilityCall) {
            guard seen.insert(call.toolName).inserted else { return }
            calls.append(call)
        }

        let wanted = Set(kinds.map { $0.lowercased() })
        let sourceSet = Set(sources.map { $0.lowercased() })
        let hasKinds = !wanted.isEmpty

        // 只给 sources：按来源映射，不再默认塞一次照片检索。
        if !hasKinds {
            if sourceSet.isEmpty {
                if !query.isEmpty {
                    let mode = ["module", "window"].contains(scope.lowercased())
                        ? scope.lowercased()
                        : "global"
                    add(AICapabilityCall("unified_search",
                                         ["query": query, "scope": mode, "limit": limit]))
                }
                return calls
            }
            if sourceSet.contains("library") || sourceSet.contains("cloud") {
                add(AICapabilityCall("search_photos", photoArguments(query: query,
                                                                     limit: limit,
                                                                     offset: offset,
                                                                     filters: filters,
                                                                     videosOnly: false)))
            }
            if sourceSet.contains("cinema") {
                add(AICapabilityCall("search_cinema_library",
                                     cinemaArguments(query: query, limit: limit, filters: filters,
                                                     kind: nil)))
            }
            if sourceSet.contains("tv") {
                add(AICapabilityCall("list_tv_channels",
                                     channelArguments(query: query, limit: limit, filters: filters)))
            }
            if sourceSet.contains("catalog") && !query.isEmpty {
                add(AICapabilityCall("search_catalog",
                                     ["query": query, "limit": min(limit, 60)]))
            }
            if sourceSet.contains("network_cinema") && !query.isEmpty {
                add(AICapabilityCall("search_network_cinema",
                                     ["query": query, "limit": limit]))
            }
            if sourceSet.contains("metadata") && !query.isEmpty {
                add(AICapabilityCall("search_cinema_candidates",
                                     candidateArguments(query: query, limit: limit, filters: filters)))
            }
            return calls
        }

        if wanted.contains("photo") || wanted.contains("video") {
            let videosOnly = wanted.contains("video") && !wanted.contains("photo")
            add(AICapabilityCall("search_photos", photoArguments(query: query,
                                                                 limit: limit,
                                                                 offset: offset,
                                                                 filters: filters,
                                                                 videosOnly: videosOnly)))
        }
        if wanted.contains("album") { add(AICapabilityCall("list_albums")) }
        if wanted.contains("folder") { add(AICapabilityCall("list_folders")) }
        if wanted.contains("person") {
            add(AICapabilityCall("list_people", ["query": query, "limit": limit]))
        }
        if wanted.contains("trip") {
            var args: [String: Any] = ["limit": limit]
            if let year = filters["year"] { args["year"] = year }
            add(AICapabilityCall("list_trips", args))
        }
        if wanted.contains("cinema") || wanted.contains("movie") || wanted.contains("series") {
            var kind: String?
            if wanted.contains("movie") && !wanted.contains("series") { kind = "movie" }
            if wanted.contains("series") && !wanted.contains("movie") { kind = "tv" }
            add(AICapabilityCall("search_cinema_library",
                                 cinemaArguments(query: query, limit: limit, filters: filters,
                                                 kind: kind)))
        }
        if wanted.contains("channel") {
            add(AICapabilityCall("list_tv_channels",
                                 channelArguments(query: query, limit: limit, filters: filters)))
        }
        if wanted.contains("program") {
            var args: [String: Any] = ["limit": min(limit, 200)]
            if let channel = filters["channel"] { args["channel"] = channel }
            if let offset = filters["day_offset"] { args["day_offset"] = offset }
            if args["channel"] != nil {
                add(AICapabilityCall("get_tv_guide", args))
            }
        }
        if wanted.contains("catalog_item") && !query.isEmpty {
            var args: [String: Any] = ["query": query, "limit": min(limit, 60)]
            if let source = filters["source"] { args["source"] = source }
            add(AICapabilityCall("search_catalog", args))
        }
        if wanted.contains("network_cinema") && !query.isEmpty {
            var args: [String: Any] = ["query": query, "limit": limit]
            if let source = filters["source"] { args["source"] = source }
            add(AICapabilityCall("search_network_cinema", args))
        }
        if wanted.contains("candidate") && !query.isEmpty {
            add(AICapabilityCall("search_cinema_candidates",
                                 candidateArguments(query: query, limit: limit, filters: filters)))
        }
        if sourceSet.contains("metadata") && !query.isEmpty {
            add(AICapabilityCall("search_cinema_candidates",
                                 candidateArguments(query: query, limit: limit, filters: filters)))
        }
        return calls
    }

    private static func photoArguments(query: String,
                                       limit: Int,
                                       offset: Int,
                                       filters: [String: Any],
                                       videosOnly: Bool) -> [String: Any] {
        var args: [String: Any] = ["query": query, "limit": limit, "offset": offset]
        if videosOnly { args["filter"] = "videos" }
        if let favorite = filters["favorite"] as? Bool, favorite {
            args["filter"] = "favorites"
        }
        for key in ["rating_min", "flag", "color_label", "person",
                    "album_id", "album_name", "folder_id", "folder_name"] {
            if let value = filters[key] { args[key] = value }
        }
        if let value = filters["has_location"] { args["has_location"] = value }
        return args
    }

    private static func cinemaArguments(query: String,
                                        limit: Int,
                                        filters: [String: Any],
                                        kind: String?) -> [String: Any] {
        var args: [String: Any] = ["query": query, "limit": limit]
        if let kind { args["kind"] = kind }
        for key in ["filter", "genre", "year", "watch_state", "scope"] {
            if let value = filters[key] { args[key] = value }
        }
        return args
    }

    private static func channelArguments(query: String,
                                         limit: Int,
                                         filters: [String: Any]) -> [String: Any] {
        var args: [String: Any] = ["query": query, "limit": limit]
        for key in ["group", "source"] {
            if let value = filters[key] { args[key] = value }
        }
        return args
    }

    private static func candidateArguments(query: String,
                                           limit: Int,
                                           filters: [String: Any]) -> [String: Any] {
        var args: [String: Any] = ["query": query, "limit": min(limit, 20)]
        for key in ["is_tv", "year"] {
            if let value = filters[key] { args[key] = value }
        }
        return args
    }

    /// `play` 的 target → 旧播放工具；未知 / URL / 不可播放对象返回 nil。
    package static func playCall(target: String, args: [String: Any]) -> AICapabilityCall? {
        if let ref = AIRef(rawValue: target) {
            switch ref.kind {
            case .photo:
                guard let id = ref.primaryID else { return nil }
                return AICapabilityCall("open_photo", ["photo_id": id])
            case .cinema, .series:
                var callArgs: [String: Any] = ["target": ref.components.last ?? target]
                if ref.components.count == 2 { callArgs["scope"] = ref.components[0] }
                for key in ["season", "episode"] {
                    if let value = args[key] { callArgs[key] = value }
                }
                return AICapabilityCall("play_cinema", callArgs)
            case .catalog:
                guard ref.components.count == 2 else { return nil }
                return AICapabilityCall("play_catalog_item",
                                        ["source_id": ref.components[0],
                                         "item_id": ref.components[1]])
            case .networkCinema:
                guard ref.components.count == 2 else { return nil }
                return AICapabilityCall("play_network_cinema",
                                        ["source_id": ref.components[0],
                                         "item_id": ref.components[1]])
            case .channel:
                guard let id = ref.primaryID else { return nil }
                var callArgs: [String: Any] = ["channel": id]
                if let program = args["program"] as? String, !program.isEmpty {
                    callArgs["program"] = program
                    callArgs["catch_up"] = true
                }
                return AICapabilityCall("play_tv_channel", callArgs)
            case .program:
                guard let channel = ref.components.first else { return nil }
                var callArgs: [String: Any] = ["channel": channel, "catch_up": true]
                if let program = args["program"] as? String, !program.isEmpty {
                    callArgs["program"] = program
                }
                return AICapabilityCall("play_tv_channel", callArgs)
            case .trip, .memory:
                guard let id = ref.primaryID else { return nil }
                return AICapabilityCall("play_trip_memory", ["trip": id])
            case .url:
                // URL 播放依赖联网能力（PR 10），不在本轮伪装成可播。
                return nil
            default:
                return nil
            }
        }
        // 裸 UUID 视为照片 ref；http(s) 交给 PR 10。
        if UUID(uuidString: target) != nil {
            return AICapabilityCall("open_photo", ["photo_id": target])
        }
        return nil
    }

    /// `deliver` 的 type → 旧工具；需要 title / spec 的类型由 Store 层继续处理。
    package static func deliverCall(type: String,
                                    refs: [String],
                                    spec: [String: Any]) -> AICapabilityCall? {
        switch type {
        case "share_text":
            let ids = refs.compactMap { AIRef(rawValue: $0) }
                .filter { $0.kind == .photo }
                .compactMap(\.primaryID)
            guard !ids.isEmpty else { return nil }
            return AICapabilityCall("generate_share_copy", ["photo_ids": ids])
        case "report":
            switch (spec["topic"] as? String) ?? "health" {
            case "today":
                return AICapabilityCall("today_digest")
            case "resume":
                return AICapabilityCall("resume_watching")
            case "cinema":
                return AICapabilityCall("cinema_health_report")
            default:
                return AICapabilityCall("library_health_report", spec)
            }
        default:
            return nil
        }
    }
}
