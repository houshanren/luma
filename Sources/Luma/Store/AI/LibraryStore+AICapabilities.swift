import Foundation
import AVFoundation
import CoreFoundation
import LumaAI
import LumaDomain

/// 能力面：模型只看到 11 个基础能力，旧工具在适配器内部继续执行。
/// 本文件只做「能力参数 → 旧工具调用 → 统一结果」的翻译，不复制业务逻辑。
extension LibraryStore {
    /// 当前暴露给模型的能力定义（`ask_user` 由对话循环补上）。
    var aiCapabilityDefinitions: [AIRequestTool] {
        var tools = AILibraryTools.capabilityHostDefinitions + AICapabilityTools.all
        if aiConfig.webAccessEnabled { tools += AICapabilityTools.web }
        return tools
    }

    // MARK: - search

    func searchCapability(_ args: [String: Any]) async -> AIToolExecution {
        let query = AILibraryTools.string(args["query"]) ?? ""
        let kinds = AILibraryTools.stringArray(args["kinds"])
        let sources = AILibraryTools.stringArray(args["sources"])
        let limit = min(100, max(1, AILibraryTools.integer(args["limit"], fallback: 20)))
        let offset = Self.aiCapabilityOffset(args["cursor"])
        let scope = (AILibraryTools.string(args["scope"]) ?? "all").lowercased()
        let filters = (args["filters"] as? [String: Any]) ?? [:]
        let format = (AILibraryTools.string(args["response_format"]) ?? "normal").lowercased()
        let wantedKinds = Set(kinds.map { $0.lowercased() })
        let sourceSet = Set(sources.map { $0.lowercased() })

        // 智能相簿 / 地点 / 场景 / 成果物没有对应的旧列表工具，直接从 Store 读。
        var sections = aiDirectSections(kinds: wantedKinds, query: query, limit: limit)
        var errors: [String] = []

        // 联网检索：外部网页、图片地址与可播放的视频地址。
        // 开关关闭时只记一条错误，不阻断同一轮里的本地结果。
        let webRequested = sourceSet.contains { $0 == "web" || $0.hasPrefix("web_") }
        if webRequested {
            if !aiConfig.webAccessEnabled {
                errors.append("联网未开启；请在「助手设置 › 工具」里打开「联网能力」后再检索外部源")
            } else if query.isEmpty {
                errors.append("检索外部源需要 query，例如 search(query: \"西湖\", sources: [\"web\"])")
            } else {
                let media = Self.aiWebMedia(sources: sourceSet, kinds: wantedKinds, filters: filters)
                do {
                    let items = try await AIWebSearch.search(query: query,
                                                             site: AILibraryTools.string(filters["site"]),
                                                             media: media,
                                                             limit: limit)
                    sections.append(Self.aiWebSection(items: items))
                } catch {
                    errors.append("web：\(error.localizedDescription)")
                }
            }
        }

        let calls = AICapabilityRouting.searchCalls(kinds: kinds,
                                                    sources: sources,
                                                    query: query,
                                                    limit: limit,
                                                    offset: offset,
                                                    scope: scope,
                                                    filters: filters)
        if calls.isEmpty && sections.isEmpty {
            if !errors.isEmpty {
                return failure("search 没有可用结果：\(errors.joined(separator: "；"))")
            }
            return failure("search 需要 query，或 kinds / sources 至少一个；例如 kinds=[album]")
        }

        var returned = 0
        for section in sections {
            returned += (section["returned"] as? Int) ?? 0
        }
        for call in calls {
            let result = await executeAITool(AIToolCall(id: UUID().uuidString,
                                                        name: call.toolName,
                                                        arguments: Self.aiCapabilityJSON(call.arguments)))
            guard let payload = Self.aiCapabilityObject(result.json) else {
                errors.append("\(call.toolName)：返回无法解析")
                continue
            }
            if payload["ok"] as? Bool == false {
                errors.append("\(call.toolName)：\((payload["error"] as? String) ?? "失败")")
                continue
            }
            // 统一搜索自带多个来源分区，展开后每项补稳定 ref。
            if call.toolName == "unified_search" {
                for section in Self.aiUnifiedSections(payload: payload,
                                                      limit: limit,
                                                      includeRaw: format == "full") {
                    returned += (section["returned"] as? Int) ?? 0
                    sections.append(section)
                }
                continue
            }
            let section = Self.aiCapabilitySection(call: call,
                                                   payload: payload,
                                                   query: query,
                                                   limit: limit,
                                                   includeRaw: format == "full")
            returned += (section["returned"] as? Int) ?? 0
            sections.append(section)
        }
        guard !sections.isEmpty else {
            return failure("search 没有可用结果：\(errors.joined(separator: "；"))")
        }

        var page: [String: Any] = [
            "returned": returned,
            "truncated": returned >= limit
        ]
        var cursors: [String: String] = [:]
        for section in sections {
            if let cursor = section["next_cursor"] as? String,
               let kind = section["kind"] as? String {
                cursors[kind] = cursor
            }
        }
        if !cursors.isEmpty { page["cursors"] = cursors }
        if sections.count == 1, let cursor = sections[0]["next_cursor"] as? String {
            page["next_cursor"] = cursor
        }

        var payload: [String: Any] = [
            "ok": true,
            "query": query,
            "sections": sections,
            "page": page
        ]
        let unsupported = wantedKinds.subtracting(Self.aiSupportedSearchKinds).sorted()
        if !unsupported.isEmpty { payload["unsupported_kinds"] = unsupported }
        if !errors.isEmpty { payload["errors"] = errors }
        return success(payload, summary: "检索到 \(returned) 项", photoIDs: [])
    }

    private static let aiSupportedSearchKinds: Set<String> = [
        "photo", "video", "album", "folder", "person", "trip", "smart_album",
        "place", "scene", "cinema", "movie", "series", "channel", "program",
        "catalog_item", "network_cinema", "candidate", "artifact", "library",
        "web", "web_page", "web_image", "web_video", "image_url", "video_url"
    ]

    /// 外部检索要哪几类结果：默认网页，可显式只要图片 / 视频。
    private static func aiWebMedia(sources: Set<String>,
                                   kinds: Set<String>,
                                   filters: [String: Any]) -> Set<String> {
        var media: Set<String> = []
        if sources.contains("web") || sources.contains("web_page") || kinds.contains("web_page") {
            media.insert("page")
        }
        if sources.contains("web_image") || kinds.contains("web_image") || kinds.contains("image_url") {
            media.insert("image")
        }
        if sources.contains("web_video") || kinds.contains("web_video") || kinds.contains("video_url") {
            media.insert("video")
        }
        switch (AILibraryTools.string(filters["media"]) ?? "").lowercased() {
        case "image": media = ["image"]
        case "video": media = ["video"]
        case "page", "web": media = ["page"]
        case "all": media = ["page", "image", "video"]
        default: break
        }
        return media.isEmpty ? ["page"] : media
    }

    private static func aiWebSection(items: [AIWebSearchItem]) -> [String: Any] {
        let rows = items.map { item -> [String: Any] in
            var row: [String: Any] = [
                "ref": "url:\(item.url)",
                "title": item.title,
                "url": item.url,
                "provider": item.provider,
                "media_kind": item.kind.rawValue
            ]
            if !item.snippet.isEmpty { row["snippet"] = item.snippet }
            if let host = URL(string: item.url)?.host, !host.isEmpty { row["host"] = host }
            if let platform = AIWebMediaClassifier.platform(of: item.url) {
                row["platform"] = platform
            }
            if let thumbnail = item.thumbnail, !thumbnail.isEmpty {
                row["thumbnail"] = thumbnail
            }
            if let page = item.pageURL, !page.isEmpty, page != item.url {
                row["page_url"] = page
            }
            switch item.kind {
            case .video:
                let direct = AIWebMediaClassifier.isDirectPlayable(item.url)
                row["playable"] = direct
                if direct {
                    row["play_hint"] = "play(target: \"url:\(item.url)\")"
                } else if AIWebMediaClassifier.platform(of: item.url) == "xiaohongshu" {
                    row["play_hint"] = "play(target: \"url:\(item.url)\")"
                    row["open_hint"] = "小红书笔记：play 会自动解析直链；解析不了再用浏览器打开"
                } else {
                    row["open_hint"] = "站点视频页，需要浏览器打开：\(item.url)"
                }
            case .image:
                row["can_understand"] = true
                row["understand_hint"] = "understand(refs: [\"url:\(item.url)\"])"
            case .page:
                row["can_read"] = true
                row["read_hint"] = "read_url(url: \"\(item.url)\")"
            }
            return row
        }
        let kinds = Set(items.map { $0.kind.rawValue })
        let kind: String
        if kinds.count == 1, let only = kinds.first {
            switch only {
            case "image": kind = "web_image"
            case "video": kind = "web_video"
            default: kind = "web_page"
            }
        } else {
            kind = "web"
        }
        return [
            "source": "web",
            "kind": kind,
            "total": items.count,
            "returned": items.count,
            "items": rows
        ]
    }

    /// 已知图库 → 稳定 ref。名字重复时追加序号，保证同一份列表里 ref 唯一。
    func aiLibraryEntries() -> [(ref: String, entry: LibraryEntry)] {
        var used: Set<String> = []
        return knownLibraryEntries().map { entry in
            let base = AILibrarySlug.make(entry.name)
            var slug = base
            var index = 2
            while used.contains(slug) {
                slug = "\(base)-\(index)"
                index += 1
            }
            used.insert(slug)
            return ("library:\(slug)", entry)
        }
    }

    /// 没有旧列表工具的对象：直接从 Store 的现有集合读，只给 ref 与轻量字段。
    private func aiDirectSections(kinds: Set<String>,
                                  query: String,
                                  limit: Int) -> [[String: Any]] {
        var result: [[String: Any]] = []
        let lowered = query.lowercased()

        if kinds.contains("library") {
            let rows = aiLibraryEntries()
                .filter { lowered.isEmpty || $0.entry.name.lowercased().contains(lowered) }
                .prefix(limit)
                .map { pair -> [String: Any] in
                    var item: [String: Any] = [
                        "ref": pair.ref,
                        "name": pair.entry.name,
                        "is_current": pair.entry.isCurrent,
                        "is_default": pair.entry.isDefault
                    ]
                    if let modified = pair.entry.modifiedAt {
                        item["modified_at"] = ISO8601DateFormatter().string(from: modified)
                    }
                    return item
                }
            result.append(Self.aiDirectSection(source: "library",
                                               kind: "library",
                                               items: Array(rows)))
        }

        if kinds.contains("smart_album") {
            let rows = smartAlbums
                .filter { lowered.isEmpty || $0.name.lowercased().contains(lowered) }
                .prefix(limit)
                .map { album -> [String: Any] in
                    ["ref": AIRef.smartAlbum(album.id).rawValue,
                     "name": album.name,
                     "summary": album.summary]
                }
            result.append(Self.aiDirectSection(source: "library",
                                               kind: "smart_album",
                                               items: Array(rows)))
        }
        if kinds.contains("place") {
            let rows = placeClusters
                .filter {
                    lowered.isEmpty
                        || $0.title.lowercased().contains(lowered)
                        || ($0.subtitle ?? "").lowercased().contains(lowered)
                }
                .prefix(limit)
                .map { place -> [String: Any] in
                    var item: [String: Any] = [
                        "ref": AIRef.place(place.id).rawValue,
                        "title": place.title,
                        "count": place.count,
                        "group": place.group
                    ]
                    if let subtitle = place.subtitle { item["subtitle"] = subtitle }
                    return item
                }
            result.append(Self.aiDirectSection(source: "library",
                                               kind: "place",
                                               items: Array(rows)))
        }
        if kinds.contains("scene") {
            let rows = SceneCatalog.categories
                .filter {
                    lowered.isEmpty
                        || $0.title.lowercased().contains(lowered)
                        || $0.id.lowercased().contains(lowered)
                }
                .prefix(limit)
                .map { scene -> [String: Any] in
                    ["ref": AIRef.scene(scene.id).rawValue,
                     "title": scene.title,
                     "icon": scene.icon]
                }
            result.append(Self.aiDirectSection(source: "library",
                                               kind: "scene",
                                               items: Array(rows)))
        }
        if kinds.contains("artifact") {
            let rows = aiArtifacts
                .filter {
                    lowered.isEmpty
                        || $0.title.lowercased().contains(lowered)
                        || $0.detail.lowercased().contains(lowered)
                }
                .prefix(limit)
                .map { artifact -> [String: Any] in
                    ["ref": AIRef.artifact(artifact.id).rawValue,
                     "kind": artifact.kind.rawValue,
                     "title": artifact.title,
                     "detail": artifact.detail,
                     "count": artifact.count,
                     "created_at": ISO8601DateFormatter().string(from: artifact.createdAt)]
                }
            result.append(Self.aiDirectSection(source: "library",
                                               kind: "artifact",
                                               items: Array(rows)))
        }
        return result
    }

    private static func aiDirectSection(source: String,
                                        kind: String,
                                        items: [[String: Any]]) -> [String: Any] {
        ["source": source,
         "kind": kind,
         "total": items.count,
         "returned": items.count,
         "items": items]
    }

    /// 统一搜索的旧分区展开成能力面分区，并给命中补稳定 ref。
    private static func aiUnifiedSections(payload: [String: Any],
                                          limit: Int,
                                          includeRaw: Bool) -> [[String: Any]] {
        let legacySections = (payload["sections"] as? [[String: Any]]) ?? []
        return legacySections.compactMap { legacy in
            let hits = (legacy["hits"] as? [[String: Any]]) ?? []
            var items: [[String: Any]] = []
            for hit in hits.prefix(limit) {
                var row = hit
                if let ref = aiStableRef(forUnifiedHit: hit) { row["ref"] = ref }
                items.append(row)
            }
            guard !items.isEmpty else { return nil }
            var section: [String: Any] = [
                "source": legacy["source"] ?? "unified",
                "kind": "mixed",
                "total": legacy["total"] ?? items.count,
                "returned": items.count,
                "items": items
            ]
            if let kinds = legacy["kinds"] { section["kinds"] = kinds }
            if includeRaw { section["raw"] = legacy }
            return section
        }
    }

    private static func aiStableRef(forUnifiedHit hit: [String: Any]) -> String? {
        if let id = hit["photo_id"] as? String { return "photo:\(id)" }
        if let id = hit["album_id"] as? String { return "album:\(id)" }
        if let id = hit["folder_id"] as? String { return "folder:\(id)" }
        if let id = hit["person_id"] as? String { return "person:\(id)" }
        if let scene = hit["scene"] as? String { return "scene:\(scene)" }
        if let place = hit["place"] as? String { return "place:\(place)" }
        if let mount = hit["mount_id"] as? String,
           let path = hit["path"] as? String,
           let uuid = UUID(uuidString: mount) {
            let isFolder = (hit["kind"] as? String) == "cloudFolder"
            return isFolder
                ? AIRef.cloudFolder(mount: uuid, path: path).rawValue
                : AIRef.cloudFile(mount: uuid, path: path).rawValue
        }
        if let source = hit["source_id"] as? String,
           let item = hit["item_id"] as? String,
           let uuid = UUID(uuidString: source) {
            if hit["is_tv"] != nil {
                return AIRef.networkCinema(source: uuid, item: item).rawValue
            }
            return AIRef.catalog(source: uuid, item: item).rawValue
        }
        return nil
    }

    // MARK: - play

    func playCapability(_ args: [String: Any]) async -> AIToolExecution {
        guard let target = AILibraryTools.string(args["target"]), !target.isEmpty else {
            return failure("play 需要 target，传 ref 或照片 UUID")
        }
        // 播放目标属于哪个模块，就受哪个模块的开关约束。
        if let ref = AIRef(rawValue: target), let denial = AppModules.aiRefDenial(ref.kind) {
            return failure(denial)
        }
        guard let call = AICapabilityRouting.playCall(target: target, args: args) else {
            if let raw = Self.aiRemoteURLString(from: target) {
                return await playRemoteCapability(raw, args: args)
            }
            return failure("play 暂不支持这个目标「\(target)」；可先用 search / get 拿到可播放 ref")
        }
        return await executeAITool(AIToolCall(id: UUID().uuidString,
                                              name: call.toolName,
                                              arguments: Self.aiCapabilityJSON(call.arguments)))
    }

    /// 联网播放：只接受公网 http(s)，请求头固定为 App 自己的画像。
    private func playRemoteCapability(_ raw: String, args: [String: Any]) async -> AIToolExecution {
        guard aiConfig.webAccessEnabled else {
            return failure("联网播放未开启；请在「助手设置 › 工具」里打开「联网能力」")
        }
        guard let url = URL(string: raw) else {
            return failure("不是合法的 URL")
        }
        // 抖音 / 快手 / B 站等站点页面需要站点自己的播放器，不能假装能直接播；
        // 先尝试解析出直链（小红书内置解析，抖音 / 快手走用户自建服务）。
        if AIWebMediaClassifier.platform(of: raw) != nil,
           !AIWebMediaClassifier.isDirectPlayable(raw) {
            if let resolved = await AIWebPlayResolver.resolve(raw, endpoint: aiConfig.webResolveEndpoint) {
                guard let direct = URL(string: resolved.url) else {
                    return failure("解析结果不是合法地址")
                }
                switch AIURLGuard.validateResolved(direct) {
                case .rejected(let message):
                    return failure(message)
                case .allowed(let target):
                    let id = playRemoteURL(target)
                    return success([
                        "ok": true,
                        "ref": AIRef.photo(id).rawValue,
                        "url": target.absoluteString,
                        "page_url": raw,
                        "resolved_by": resolved.via,
                        "mode": "remote"
                    ], summary: "正在播放解析出的视频直链", photoIDs: [id])
                }
            }
            if AIWebMediaClassifier.platform(of: raw) == "xiaohongshu" {
                return failure("这个小红书笔记没有解析出视频直链（可能是图文笔记或链接已过期）；请在浏览器打开 \(raw)")
            }
            if aiConfig.webResolveEndpoint.isEmpty {
                return failure("这是站点页面，播放器不能直接打开；可在「助手设置 › 工具 › 联网解析服务」填一个自建解析地址后重试，或用浏览器打开 \(raw)")
            }
            return failure("解析服务没有返回可播放直链；请在浏览器打开 \(raw)")
        }
        switch AIURLGuard.validateResolved(url) {
        case .rejected(let message):
            return failure(message)
        case .allowed(let url):
            let id = playRemoteURL(url)
            return success([
                "ok": true,
                "ref": AIRef.photo(id).rawValue,
                "url": url.absoluteString,
                "mode": "remote"
            ], summary: "正在播放网页视频", photoIDs: [id])
        }
    }

    /// 打开一个公网视频地址：只保留在当前会话，不写图库。
    @discardableResult
    func playRemoteURL(_ url: URL) -> UUID {
        var photo = PhotoItem(filename: url.lastPathComponent.isEmpty ? "remote-video" : url.lastPathComponent,
                              originalName: url.host ?? "网页视频",
                              capturedAt: Date(),
                              pixelWidth: 0,
                              pixelHeight: 0,
                              fileSize: 0,
                              kind: .video)
        photo.title = url.lastPathComponent.isEmpty ? (url.host ?? "网页视频") : url.lastPathComponent
        photo.source = .cloud
        photo.cloudPath = url.absoluteString
        remotePlaybackPhotos = [photo]
        remotePlaybackURLs = [photo.id: url]
        openViewer(photo.id, context: [photo])
        return photo.id
    }

    private static func aiRemoteURLString(from target: String) -> String? {
        if let ref = AIRef(rawValue: target), ref.kind == .url {
            return ref.components.first
        }
        let lowered = target.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
            return target
        }
        return nil
    }

    // MARK: - playback

    func playbackCapability(_ args: [String: Any]) -> AIToolExecution {
        let action = (AILibraryTools.string(args["action"]) ?? "status").lowercased()
        let player = viewerModel.videoPlayer
        let viewerID = viewerModel.viewerID
        let title = viewerID.flatMap { anyPhoto(id: $0)?.displayTitle } ?? ""

        if action == "status" {
            var payload: [String: Any] = [
                "ok": true,
                "active": viewerID != nil || player.duration > 0,
                "playing": player.isPlaying,
                "current_time": player.currentTime,
                "duration": player.duration,
                "percent": player.duration > 0 ? player.currentTime / player.duration : 0,
                "speed": player.speed,
                "volume": player.volume,
                "muted": player.isMuted,
                "title": title,
                "audio_tracks": player.audioOptions.map(\.displayName),
                "subtitle_tracks": player.legibleOptions.map(\.displayName)
            ]
            if let viewerID { payload["photo"] = AIRef.photo(viewerID).rawValue }
            if let selected = player.selectedAudio { payload["selected_audio"] = selected.displayName }
            if let selected = player.selectedLegible { payload["selected_subtitle"] = selected.displayName }
            return success(payload, summary: player.isPlaying ? "正在播放：\(title)" : "当前未播放", photoIDs: [])
        }

        guard viewerID != nil || player.duration > 0 else {
            return failure("当前没有正在播放的内容；先用 play 打开一个目标")
        }
        switch action {
        case "pause":
            player.pause()
        case "resume":
            player.play()
        case "seek":
            guard let seconds = Self.aiCapabilityDouble(args["value"]) else {
                return failure("seek 需要 value（秒数）")
            }
            player.seek(to: max(0, min(player.duration, seconds)))
        case "seek_by":
            guard let delta = Self.aiCapabilityDouble(args["value"]) else {
                return failure("seek_by 需要 value（相对秒数）")
            }
            player.seek(by: delta)
        case "speed":
            guard let speed = Self.aiCapabilityDouble(args["value"]) else {
                return failure("speed 需要 value（倍速）")
            }
            player.setSpeed(min(4, max(0.25, speed)))
        case "volume":
            guard let volume = Self.aiCapabilityDouble(args["value"]) else {
                return failure("volume 需要 value（0–1）")
            }
            player.volume = min(1, max(0, volume))
            player.isMuted = false
        case "mute":
            player.isMuted = Self.aiCapabilityBool(args["value"]) ?? true
        case "subtitle":
            if args["value"] == nil {
                player.selectLegible(nil)
            } else if let raw = args["value"] as? Int,
                      raw >= 1, raw <= player.legibleOptions.count {
                player.selectLegible(player.legibleOptions[raw - 1])
            } else if let name = args["value"] as? String, !name.isEmpty,
                      let option = player.legibleOptions.first(where: {
                          $0.displayName.localizedCaseInsensitiveContains(name)
                      }) {
                player.selectLegible(option)
            } else {
                return failure("subtitle 需要轨道序号（从 1 开始）或名称；先 playback(status) 查看可选轨道")
            }
        case "audio":
            if let raw = args["value"] as? Int,
               raw >= 1, raw <= player.audioOptions.count {
                player.selectAudio(player.audioOptions[raw - 1])
            } else if let name = args["value"] as? String, !name.isEmpty,
                      let option = player.audioOptions.first(where: {
                          $0.displayName.localizedCaseInsensitiveContains(name)
                      }) {
                player.selectAudio(option)
            } else {
                return failure("audio 需要轨道序号（从 1 开始）或名称；先 playback(status) 查看可选轨道")
            }
        case "stop":
            closeViewer()
        default:
            return failure("playback 不支持 action「\(action)」")
        }

        var payload: [String: Any] = [
            "ok": true,
            "action": action,
            "playing": player.isPlaying,
            "current_time": player.currentTime,
            "duration": player.duration,
            "speed": player.speed,
            "volume": player.volume,
            "muted": player.isMuted
        ]
        if let viewerID { payload["photo"] = AIRef.photo(viewerID).rawValue }
        return success(payload, summary: "播放控制：\(action)", photoIDs: viewerID.map { [$0] } ?? [])
    }

    // MARK: - deliver

    func deliverCapability(_ args: [String: Any]) async -> AIToolExecution {
        guard let type = AILibraryTools.string(args["type"])?.lowercased() else {
            return failure("deliver 需要 type")
        }
        let title = AILibraryTools.string(args["title"]) ?? "未命名成果物"
        let refs = AILibraryTools.stringArray(args["refs"])
        let spec = (args["spec"] as? [String: Any]) ?? [:]

        switch type {
        case "album", "smart_album":
            let photoRefs = refs.filter { AIRef(rawValue: $0)?.kind == .photo }
            if type == "album" {
                return await operateTool([
                    "domain": "album",
                    "action": "create",
                    "targets": photoRefs,
                    "args": ["name": title] as [String: Any]
                ])
            }
            let description = (spec["description"] as? String) ?? title
            return await operateTool([
                "domain": "album",
                "action": "create_smart",
                "targets": [String](),
                "args": ["description": description, "name": title] as [String: Any]
            ])
        default:
            guard let call = AICapabilityRouting.deliverCall(type: type, refs: refs, spec: spec) else {
                return failure("deliver 暂不支持 type「\(type)」；当前支持 share_text / report / album / smart_album")
            }
            let result = await executeAITool(AIToolCall(id: UUID().uuidString,
                                                        name: call.toolName,
                                                        arguments: Self.aiCapabilityJSON(call.arguments)))
            guard let payload = Self.aiCapabilityObject(result.json) else {
                return result
            }
            var wrapped: [String: Any] = [
                "ok": payload["ok"] as? Bool ?? true,
                "type": type,
                "title": title,
                "result": payload
            ]
            if type == "share_text", let copies = payload["copies"] as? [String] {
                wrapped["copies"] = copies
            }
            return success(wrapped, summary: result.summary ?? "已生成\(title)", photoIDs: result.photoIDs)
        }
    }

    // MARK: - read_url

    /// 读取网页：只抓公网 http(s) 的正文与元数据，不执行脚本、不下载附件。
    func readURLTool(_ args: [String: Any]) async -> AIToolExecution {
        guard aiConfig.webAccessEnabled else {
            return failure("联网读取未开启；请在「助手设置 › 工具」里打开「联网能力」")
        }
        guard let raw = AILibraryTools.string(args["url"]), !raw.isEmpty else {
            return failure("read_url 需要 url")
        }
        guard let parsed = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return failure("不是合法的 URL")
        }
        switch AIURLGuard.validate(raw) {
        case .rejected(let message):
            return failure(message)
        case .allowed:
            break
        }
        switch AIURLGuard.validateResolved(parsed) {
        case .rejected(let message):
            return failure(message)
        case .allowed:
            break
        }

        let mode = (AILibraryTools.string(args["mode"]) ?? "extract").lowercased()
        let maxChars = min(20_000, max(200, AILibraryTools.integer(args["max_chars"], fallback: 8_000)))

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 25
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let redirectGuard = AIURLRedirectGuard()
        let session = URLSession(configuration: configuration,
                                 delegate: redirectGuard,
                                 delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: parsed)
        request.httpMethod = "GET"
        request.setValue("Luma/2.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,text/plain;q=0.9,application/json;q=0.8",
                         forHTTPHeaderField: "Accept")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else {
                return failure("响应不是 HTTP")
            }
            guard (200...299).contains(http.statusCode) else {
                return failure("网页返回 \(http.statusCode)")
            }
            let mime = (http.mimeType ?? "").lowercased()
            let allowedTypes = ["text/html", "application/xhtml+xml", "text/plain",
                                "application/json", "text/xml", "application/xml"]
            guard mime.isEmpty || allowedTypes.contains(where: { mime.hasPrefix($0) }) else {
                return failure("不支持的内容类型：\(mime)")
            }

            var data = Data()
            data.reserveCapacity(256 * 1024)
            let limit = 2 * 1024 * 1024
            for try await byte in bytes {
                data.append(byte)
                if data.count >= limit { break }
            }
            let truncatedBody = data.count >= limit
            let charset = http.textEncodingName ?? Self.aiMetaCharset(in: data)
            let html = Self.aiDecodeHTML(data, charset: charset)
            let metadata = AIHTMLText.metadata(from: html)
            let text = mode == "metadata" ? "" : AIHTMLText.plainText(from: html)
            let clipped = String(text.prefix(maxChars))

            var payload: [String: Any] = [
                "ok": true,
                "url": parsed.absoluteString,
                "mode": mode,
                "status": http.statusCode,
                "content_type": mime,
                "fetched_at": ISO8601DateFormatter().string(from: Date())
            ]
            if let finalURL = response.url?.absoluteString { payload["final_url"] = finalURL }
            if mode != "text" {
                for key in ["title", "description", "image", "site_name", "canonical"] {
                    if let value = metadata[key], !value.isEmpty { payload[key] = value }
                }
            }
            if mode != "metadata" {
                payload["text"] = clipped
                payload["chars"] = clipped.count
                payload["truncated"] = text.count > clipped.count || truncatedBody
            }
            return success(payload, summary: "已读取 " + (metadata["title"] ?? parsed.host ?? "网页"), photoIDs: [])
        } catch {
            return failure("读取失败：\(error.localizedDescription)")
        }
    }

    private static func aiMetaCharset(in data: Data) -> String? {
        let head = data.prefix(4096)
        guard let text = String(data: head, encoding: .isoLatin1) else { return nil }
        if let range = text.range(of: "charset\\s*=\\s*[\"']?([A-Za-z0-9_-]+)",
                                  options: [.regularExpression, .caseInsensitive]) {
            let raw = String(text[range])
            if let value = raw.split(separator: "=").last {
                return value.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            }
        }
        return nil
    }

    private static func aiDecodeHTML(_ data: Data, charset: String?) -> String {
        var names: [String] = []
        if let charset { names.append(charset) }
        names.append(contentsOf: ["utf-8", "gb18030", "big5", "shift_jis", "iso-8859-1"])
        for name in names {
            if let encoding = aiStringEncoding(named: name),
               let text = String(data: data, encoding: encoding) {
                return text
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func aiStringEncoding(named name: String) -> String.Encoding? {
        switch name.lowercased() {
        case "utf-8", "utf8":
            return .utf8
        case "gb18030", "gbk", "gb2312":
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            ))
        case "big5":
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.big5.rawValue)
            ))
        case "shift_jis", "shift-jis", "sjis":
            return .shiftJIS
        case "iso-8859-1", "latin1":
            return .isoLatin1
        default:
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            guard cf != kCFStringEncodingInvalidId else { return nil }
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        }
    }

    // MARK: - help

    func helpCapability(_ args: [String: Any]) -> AIToolExecution {
        let topic = AILibraryTools.string(args["topic"])?.lowercased()
        let domain = AILibraryTools.string(args["domain"])?.lowercased()

        if let topic, let capability = AICapabilityCatalog.capability(id: topic) {
            return success(["ok": true,
                            "capability": capability.jsonObject,
                            "actions": domainActions(domain).map(\.jsonObject)],
                           summary: "能力：\(capability.title)",
                           photoIDs: [])
        }
        if let topic, let action = AICommandRegistry.descriptor(id: topic) {
            if let denial = AppModules.aiDomainDenial(action.domain) {
                return failure(denial)
            }
            return success(["ok": true, "action": action.jsonObject],
                           summary: "动作：\(action.title)",
                           photoIDs: [])
        }

        var payload: [String: Any] = [
            "ok": true,
            "capabilities": AICapabilityCatalog.capabilities.map { entry -> [String: Any] in
                var object = entry.jsonObject
                if entry.id == "read_url" {
                    object["available"] = aiConfig.webAccessEnabled
                    if aiConfig.webAccessEnabled { object.removeValue(forKey: "pending") }
                }
                return object
            },
            "domains": AICommandRegistry.domains.filter { AppModules.isAIDomainEnabled($0) },
            "actions": domainActions(domain).map(\.jsonObject),
            "web_enabled": aiConfig.webAccessEnabled
        ]
        if let target = AILibraryTools.string(args["target_type"]) {
            payload["target_type"] = target
        }
        return success(payload,
                       summary: "\(AICapabilityCatalog.available(webEnabled: aiConfig.webAccessEnabled).count) 个可用能力，\(AICommandRegistry.actions.count) 个写动作",
                       photoIDs: [])
    }

    private func domainActions(_ domain: String?) -> [AICommandDescriptor] {
        let base = domain.flatMap { $0.isEmpty ? nil : $0 }.map { AICommandRegistry.actions(domain: $0) }
            ?? AICommandRegistry.actions
        // 关闭模块的动作不给模型看：既避免误调用，也不让它们在上下文里占 token。
        return base.filter { AppModules.isAIDomainEnabled($0.domain) }
    }

    // MARK: - 结果整形

    private static func aiCapabilitySection(call: AICapabilityCall,
                                            payload: [String: Any],
                                            query: String,
                                            limit: Int,
                                            includeRaw: Bool) -> [String: Any] {
        var source = "library"
        var kind = "item"
        var items: [[String: Any]] = []
        var total = 0

        switch call.toolName {
        case "search_photos":
            source = "library"
            kind = "photo"
            let photos = (payload["photos"] as? [[String: Any]]) ?? []
            items = photos.prefix(limit).map { item in
                var copy = item
                if let id = item["id"] as? String { copy["ref"] = "photo:\(id)" }
                return copy
            }
            total = (payload["total"] as? Int) ?? items.count
        case "list_albums":
            source = "library"
            kind = "album"
            let albums = (payload["albums"] as? [[String: Any]]) ?? []
            items = albums.compactMap { item in
                guard let id = item["id"] as? String else { return nil }
                if !query.isEmpty,
                   !((item["name"] as? String) ?? "").localizedCaseInsensitiveContains(query) {
                    return nil
                }
                var copy = item
                copy["ref"] = "album:\(id)"
                return copy
            }
            total = items.count
        case "list_folders":
            source = "library"
            kind = "folder"
            let folders = (payload["folders"] as? [[String: Any]]) ?? []
            items = folders.compactMap { item in
                guard let id = item["id"] as? String else { return nil }
                if !query.isEmpty,
                   !((item["name"] as? String) ?? "").localizedCaseInsensitiveContains(query) {
                    return nil
                }
                var copy = item
                copy["ref"] = "folder:\(id)"
                return copy
            }
            total = items.count
        case "list_people":
            source = "library"
            kind = "person"
            let people = (payload["people"] as? [[String: Any]]) ?? []
            items = people.prefix(limit).map { item in
                var copy = item
                if let id = item["id"] as? String { copy["ref"] = "person:\(id)" }
                return copy
            }
            total = items.count
        case "list_trips":
            source = "library"
            kind = "trip"
            let trips = (payload["trips"] as? [[String: Any]]) ?? []
            let filtered = trips.filter { item in
                guard !query.isEmpty else { return true }
                let title = (item["title"] as? String) ?? ""
                let subtitle = (item["subtitle"] as? String) ?? ""
                return title.localizedCaseInsensitiveContains(query)
                    || subtitle.localizedCaseInsensitiveContains(query)
            }
            items = filtered.prefix(limit).map { item in
                var copy = item
                if let id = item["id"] as? String { copy["ref"] = "trip:\(id)" }
                return copy
            }
            total = filtered.count
        case "search_cinema_library":
            source = "cinema"
            kind = "cinema"
            let scope = (payload["scope"] as? [String: Any])?["id"] as? String
            let movies = (payload["movies"] as? [[String: Any]]) ?? []
            let series = (payload["series"] as? [[String: Any]]) ?? []
            var merged: [[String: Any]] = []
            for item in movies {
                var copy = item
                if let scope, let id = item["id"] as? String,
                   let entry = UUID(uuidString: id) {
                    copy["ref"] = AIRef.cinema(scope: scope, entry: entry).rawValue
                }
                merged.append(copy)
            }
            for item in series {
                var copy = item
                if let scope, let id = item["series_id"] as? String {
                    copy["ref"] = AIRef.series(scope: scope, id: id).rawValue
                }
                merged.append(copy)
            }
            items = Array(merged.prefix(limit))
            total = (payload["total"] as? Int) ?? items.count
        case "search_catalog":
            source = "catalog"
            kind = "catalog_item"
            let groups = (payload["groups"] as? [[String: Any]]) ?? []
            var flat: [[String: Any]] = []
            for group in groups {
                let sourceName = (group["source"] as? String) ?? ""
                guard let sourceID = group["source_id"] as? String,
                      let source = UUID(uuidString: sourceID),
                      let groupItems = group["items"] as? [[String: Any]] else { continue }
                for item in groupItems {
                    var row = item
                    row["source_name"] = sourceName
                    if let itemID = item["item_id"] as? String {
                        row["ref"] = AIRef.catalog(source: source, item: itemID).rawValue
                    }
                    flat.append(row)
                }
            }
            items = Array(flat.prefix(limit))
            total = (payload["count"] as? Int) ?? flat.count
        case "list_tv_channels":
            source = "tv"
            kind = "channel"
            let channels = (payload["channels"] as? [[String: Any]]) ?? []
            items = channels.prefix(limit).map { item in
                var copy = item
                if let id = item["id"] as? String { copy["ref"] = AIRef.channel(id).rawValue }
                return copy
            }
            total = (payload["count"] as? Int) ?? items.count
        case "search_network_cinema":
            source = "network_cinema"
            kind = "network_cinema"
            let groups = (payload["groups"] as? [[String: Any]]) ?? []
            var flat: [[String: Any]] = []
            for group in groups {
                let sourceName = (group["source"] as? String) ?? ""
                guard let sourceID = group["source_id"] as? String,
                      let source = UUID(uuidString: sourceID),
                      let groupItems = group["items"] as? [[String: Any]] else { continue }
                for item in groupItems {
                    var row = item
                    row["source_name"] = sourceName
                    if let itemID = item["item_id"] as? String {
                        row["ref"] = AIRef.networkCinema(source: source, item: itemID).rawValue
                    }
                    flat.append(row)
                }
            }
            items = Array(flat.prefix(limit))
            total = (payload["count"] as? Int) ?? flat.count
        case "get_tv_guide":
            source = "tv"
            kind = "program"
            let programs = (payload["programs"] as? [[String: Any]]) ?? []
            items = programs.prefix(limit).map { program in
                var row = program
                row["channel"] = payload["channel"] ?? ""
                row["date"] = payload["date"] ?? ""
                // 节目 ref 需要频道 id 与开始时间；当前节目单只给时刻，先返回原文。
                row["ref_available"] = false
                return row
            }
            total = (payload["count"] as? Int) ?? items.count
        case "search_cinema_candidates":
            source = "metadata"
            kind = "candidate"
            items = ((payload["candidates"] as? [[String: Any]]) ?? []).prefix(limit).map { item in
                var row = item
                row["ref_available"] = false
                return row
            }
            total = items.count
        default:
            source = call.toolName
            kind = "item"
            items = ((payload["items"] as? [[String: Any]]) ?? []).prefix(limit).map { $0 }
            total = (payload["count"] as? Int) ?? items.count
        }

        var section: [String: Any] = [
            "source": source,
            "kind": kind,
            "total": total,
            "returned": items.count,
            "items": items
        ]
        if let next = payload["next_offset"] as? Int {
            section["next_cursor"] = String(next)
        }
        if includeRaw { section["raw"] = payload }
        return section
    }

    // MARK: - 解析辅助

    private static func aiCapabilityOffset(_ raw: Any?) -> Int {
        if let value = raw as? Int { return max(0, value) }
        if let text = raw as? String {
            if let value = Int(text) { return max(0, value) }
            // 游标形态未定义时按 0 处理；下一轮仍用数字偏移，避免假装有稳定分页。
        }
        return 0
    }

    private static func aiCapabilityDouble(_ raw: Any?) -> Double? {
        if let value = raw as? Double { return value }
        if let value = raw as? Int { return Double(value) }
        if let text = raw as? String { return Double(text) }
        return nil
    }

    private static func aiCapabilityBool(_ raw: Any?) -> Bool? {
        if let value = raw as? Bool { return value }
        if let value = raw as? Int { return value != 0 }
        if let text = raw as? String {
            if ["true", "1", "on", "yes"].contains(text.lowercased()) { return true }
            if ["false", "0", "off", "no"].contains(text.lowercased()) { return false }
        }
        return nil
    }

    static func aiCapabilityObject(_ raw: String) -> [String: Any]? {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object
    }

    static func aiCapabilityJSON(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let string = String(data: data, encoding: .utf8) else { return "{}" }
        return string
    }

    // MARK: - 图库画像（understand 的 library 分支）

    func libraryUnderstand(_ ref: AIRef) -> AIUnderstandCard {
        let insights = libraryInsightsTool(["top": 5])
        guard let payload = Self.aiCapabilityObject(insights.json) else {
            return .insufficient(ref: ref.rawValue, message: "图库画像暂时不可用")
        }
        if payload["ok"] as? Bool == false {
            return .insufficient(ref: ref.rawValue,
                                 message: (payload["error"] as? String) ?? "图库画像暂时不可用")
        }
        let total = payload["total"] as? Int ?? 0
        guard total > 0 else {
            return .insufficient(ref: ref.rawValue, message: "当前范围还没有可分析的项目")
        }

        var aggregates: [AIUnderstandAggregate] = [
            .init(name: "项目总数", value: Double(total), unit: "项"),
            .init(name: "照片", value: Double(payload["photos"] as? Int ?? 0), unit: "张"),
            .init(name: "视频", value: Double(payload["videos"] as? Int ?? 0), unit: "个"),
            .init(name: "占用", value: payload["total_gb"] as? Double ?? 0, unit: "GB")
        ]
        if let coverage = payload["coverage"] as? [String: Any] {
            for key in ["with_keywords", "rated", "located", "in_album"] {
                if let value = coverage[key] as? Int {
                    aggregates.append(.init(name: key, value: Double(value), unit: "项"))
                }
            }
        }

        var evidence: [AIEvidence] = [
            .init(ref: ref.rawValue, field: "total", value: "\(total)", source: "library_insights")
        ]
        for row in ((payload["years"] as? [[String: Any]]) ?? []).prefix(3) {
            if let year = row["year"] as? Int, let count = row["count"] as? Int {
                evidence.append(.init(ref: ref.rawValue,
                                      field: "years.\(year)",
                                      value: "\(count)",
                                      source: "library_insights"))
            }
        }
        for row in ((payload["cameras"] as? [[String: Any]]) ?? []).prefix(2) {
            if let name = row["name"] as? String, let count = row["count"] as? Int {
                evidence.append(.init(ref: ref.rawValue,
                                      field: "cameras",
                                      value: "\(name) \(count)",
                                      source: "library_insights"))
            }
        }
        for row in ((payload["places"] as? [[String: Any]]) ?? []).prefix(2) {
            if let name = row["name"] as? String, let count = row["count"] as? Int {
                evidence.append(.init(ref: ref.rawValue,
                                      field: "places",
                                      value: "\(name) \(count)",
                                      source: "library_insights"))
            }
        }
        guard evidence.count > 1 else {
            return .insufficient(ref: ref.rawValue, message: "图库画像缺少可引用的分布数据")
        }

        let photos = payload["photos"] as? Int ?? 0
        let videos = payload["videos"] as? Int ?? 0
        let gb = payload["total_gb"] as? Double ?? 0
        return AIUnderstandCard(ref: ref.rawValue,
                                summary: "当前范围共 \(total) 项（照片 \(photos) · 视频 \(videos)），占用 \(gb) GB。",
                                aggregates: aggregates,
                                evidence: evidence,
                                confidence: 1)
    }
}
