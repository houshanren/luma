import Foundation
import LumaAI
import LumaDomain

extension LibraryStore {
    /// 真实图库的「万物皆可 get」审计：为 32 类实体各取一个样本，解析并汇报状态。
    /// 只读；用于发布前验证覆盖，不修改任何数据。
    func runAIRefAudit() -> [String: Any] {
        let samples = aiRefAuditSamples()
        let registry = aiRefResolver
        var entries: [[String: Any]] = []
        var resolved = 0
        var failed = 0
        var noSample = 0
        var unsupported = 0

        for kind in AIRefKind.allCases where kind.isEntity {
            let isRegistered = registry.canResolve(kind)
            guard let ref = samples[kind] else {
                entries.append([
                    "kind": kind.rawValue,
                    "registered": isRegistered,
                    "status": isRegistered ? "no_sample" : "unsupported"
                ])
                if isRegistered { noSample += 1 } else { unsupported += 1 }
                continue
            }

            switch registry.resolve(ref) {
            case .found(let card):
                resolved += 1
                entries.append([
                    "kind": kind.rawValue,
                    "ref": ref.rawValue,
                    "registered": true,
                    "status": "resolved",
                    "title": card.title
                ])
            case .notFound(let failure):
                failed += 1
                entries.append([
                    "kind": kind.rawValue,
                    "ref": ref.rawValue,
                    "registered": isRegistered,
                    "status": "failed",
                    "code": failure.code,
                    "message": failure.message
                ])
            }
        }

        let total = AIRefKind.allCases.filter(\.isEntity).count
        var report: [String: Any] = [
            "generated_at": AIRef.timestamp(Date()),
            "total": total,
            "resolved": resolved,
            "failed": failed,
            "no_sample": noSample,
            "unsupported": unsupported,
            "registered_kinds": registry.supportedKinds.count,
            "entries": entries
        ]
        // 照片全字段快照：`get(fields: all)` 的真实输出，用来核对 4.3.3 的字段有没有拿到值。
        if let ref = samples[.photo], case .found(let card) = registry.resolve(ref) {
            report["photo_sample"] = card.jsonObject(fields: ["all"])
        }
        return report
    }

    /// 真实图库的 `understand` 冒烟：人物 / 地点 / 场景 / 影院 / 资源源 / 频道 / 视频各取一个样本，
    /// 分批调用 `understand`，记录结论与证据。只读。
    func runAIUnderstandAudit() async -> [String: Any] {
        // 人脸名单按需载入：不在主界面停留时 `localPeople` 可能还是空的。
        loadFaceDataIfNeeded()
        var refs: [String] = []
        if let person = localPeople.first {
            refs.append(AIRef.person(person.id.uuidString).rawValue)
        } else if let person = systemPeople.first {
            refs.append(AIRef.person(String(person.id)).rawValue)
        } else if let person = cloudPeople.first {
            refs.append(AIRef.person(person.id.uuidString).rawValue)
        }
        if let place = placeClusters.first {
            refs.append(AIRef.place(place.id).rawValue)
        }
        if let scene = sceneCounts.first(where: { $0.value > 0 })?.key {
            refs.append(AIRef.scene(scene).rawValue)
        }
        if let entry = (cinemaIndexes[cinemaActiveScope] ?? [:]).values.first {
            refs.append(AIRef.cinema(scope: Self.auditScopeToken(cinemaActiveScope),
                                     entry: entry.id).rawValue)
        }
        if let source = catalogModel.sources.first {
            refs.append(AIRef.catalogSource(source.id).rawValue)
        }
        if let channel = tvModel.channels.first {
            refs.append(AIRef.channel(channel.id).rawValue)
        }
        if let video = photos.first(where: { $0.isVideo && $0.deletedAt == nil }) {
            refs.append(AIRef.photo(video.id).rawValue)
        }
        guard !refs.isEmpty else {
            return ["refs": [], "result": ["count": 0]]
        }

        var cards: [Any] = []
        var errors: [Any] = []
        var summaries: [String] = []
        var batches: [[String]] = []
        var start = 0
        while start < refs.count {
            let chunk = Array(refs[start..<min(start + 5, refs.count)])
            batches.append(chunk)
            let execution = await understandTool(["refs": chunk, "response_format": "full"])
            summaries.append(execution.summary ?? "")
            if let data = execution.json.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                cards.append(contentsOf: object["cards"] as? [Any] ?? [])
                errors.append(contentsOf: object["errors"] as? [Any] ?? [])
            }
            start += 5
        }
        return [
            "refs": refs,
            "batches": batches,
            "summary": summaries.joined(separator: " / "),
            "result": [
                "count": cards.count,
                "cards": cards,
                "errors": errors
            ]
        ]
    }

    /// 真实图库的 `operate` 冒烟：dry_run 出计划与 diff，再执行一次真正的写并读回，
    /// 最后恢复原值。只用于演示库 / 测试库。
    func runAICommandAudit() async -> [String: Any] {
        // 写动作受当前作用域限制：先切回本地图库，避免在系统 / 网盘作用域下静默不落盘。
        navigate(to: .library)
        guard let photo = photos.first(where: { $0.deletedAt == nil && !$0.isCloud }) else {
            return ["ok": false, "error": "没有可写的本地照片样本"]
        }
        let photoRef = AIRef.photo(photo.id).rawValue
        let before = photo.rating

        let dry = await operateTool([
            "domain": "photo",
            "action": "rate",
            "targets": [photoRef],
            "args": ["rating": 4] as [String: Any],
            "dry_run": true
        ])
        let write = await operateTool([
            "domain": "photo",
            "action": "rate",
            "targets": [photoRef],
            "args": ["rating": 4] as [String: Any]
        ])
        let after = photos.first(where: { $0.id == photo.id })?.rating

        // 还原原值，避免审计改变演示库。
        setRating(before ?? 0, ids: [photo.id])
        let restored = photos.first(where: { $0.id == photo.id })?.rating

        var report: [String: Any] = [
            "photo": photoRef,
            "actions": AICommandRegistry.actions.count,
            "domains": AICommandRegistry.domains,
            "before_rating": before ?? 0,
            "after_rating": after ?? 0,
            "restored_rating": restored ?? 0,
            "dry_run": Self.auditJSON(dry.json),
            "write": Self.auditJSON(write.json)
        ]

        // 其余领域只出 dry_run 计划，确认真实图库能翻译成旧工具参数。
        var plans: [String: Any] = [:]
        let hiddenPlan = await operateTool([
            "domain": "photo",
            "action": "hide",
            "targets": [photoRef],
            "args": ["hidden": true] as [String: Any],
            "dry_run": true
        ])
        plans["photo.hide"] = Self.auditJSON(hiddenPlan.json)

        if let album = albums.first {
            let renamePlan = await operateTool([
                "domain": "album",
                "action": "rename",
                "targets": [AIRef.album(album.id).rawValue],
                "args": ["new_name": "审计重命名"] as [String: Any],
                "dry_run": true
            ])
            plans["album.rename"] = Self.auditJSON(renamePlan.json)
        }
        if let folder = folders.first {
            let renamePlan = await operateTool([
                "domain": "folder",
                "action": "rename",
                "targets": [AIRef.folder(folder.id).rawValue],
                "args": ["new_name": "审计文件夹"] as [String: Any],
                "dry_run": true
            ])
            plans["folder.rename"] = Self.auditJSON(renamePlan.json)
        }
        if let entry = (cinemaIndexes[cinemaActiveScope] ?? [:]).values.first {
            let statePlan = await operateTool([
                "domain": "cinema",
                "action": "state",
                "targets": [AIRef.cinema(scope: Self.auditScopeToken(cinemaActiveScope), entry: entry.id).rawValue],
                "args": ["favorite": true] as [String: Any],
                "dry_run": true
            ])
            plans["cinema.state"] = Self.auditJSON(statePlan.json)
        }
        if let channel = tvModel.channels.first {
            let favoritePlan = await operateTool([
                "domain": "tv",
                "action": "favorite",
                "targets": [AIRef.channel(channel.id).rawValue],
                "args": ["favorite": true] as [String: Any],
                "dry_run": true
            ])
            plans["tv.favorite"] = Self.auditJSON(favoritePlan.json)
        }
        if let item = catalogModel.items.first,
           let sourceID = catalogModel.selectedSourceID ?? catalogModel.sources.first?.id {
            let watchPlan = await operateTool([
                "domain": "catalog",
                "action": "watchlist",
                "targets": [AIRef.catalog(source: sourceID, item: item.id).rawValue],
                "args": [:] as [String: Any],
                "dry_run": true
            ])
            plans["catalog.watchlist"] = Self.auditJSON(watchPlan.json)
        }
        report["plans"] = plans

        if let album = albums.first, !album.photoIDs.contains(photo.id) {
            let albumDry = await operateTool([
                "domain": "album",
                "action": "add",
                "targets": [photoRef],
                "args": ["album_id": album.id.uuidString] as [String: Any],
                "dry_run": true
            ])
            report["album_dry_run"] = Self.auditJSON(albumDry.json)
        }
        return report
    }

    private static func auditJSON(_ raw: String) -> Any {
        guard let data = raw.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) else {
            return raw
        }
        return object
    }

    /// 能力面审计：确认真实图库只暴露基础能力，且能力适配器能跑通。
    func runAICapabilityAudit() async -> [String: Any] {
        let exposed = aiToolDefinitions.map(\.name)
        let legacyNames = AILibraryTools.legacyToolNames.union(aiToolRegistry.definitions.map(\.name))
        let promptHits = legacyNames
            .filter {
                !["get", "understand", "navigate", "operate"].contains($0)
                    && AILibraryContext.capabilitySystemPrompt.contains($0)
            }
            .sorted()

        var report: [String: Any] = [
            "capabilities": AICapabilityCatalog.capabilities.map(\.jsonObject),
            "available": AICapabilityCatalog.availableIDs,
            "exposed": exposed,
            "legacy_tool_names_in_prompt": promptHits,
            "legacy_tool_count": legacyNames.count
        ]
        var errors: [String] = []

        let search = await searchCapability([
            "kinds": ["photo"],
            "query": "",
            "limit": 3,
            "response_format": "brief"
        ])
        report["search"] = Self.auditJSON(search.json)
        if let object = Self.aiCapabilityObject(search.json),
           object["ok"] as? Bool == false {
            errors.append("search 失败")
        }

        let get = await executeAITool(AIToolCall(
            id: UUID().uuidString,
            name: "get",
            arguments: Self.aiCapabilityJSON([
                "refs": [AIRef.library().rawValue],
                "fields": ["identity", "facts"],
                "response_format": "brief"
            ])
        ))
        report["get_library"] = Self.auditJSON(get.json)

        let understand = await executeAITool(AIToolCall(
            id: UUID().uuidString,
            name: "understand",
            arguments: Self.aiCapabilityJSON([
                "refs": [AIRef.library().rawValue],
                "aspects": ["aggregates"]
            ])
        ))
        report["understand_library"] = Self.auditJSON(understand.json)
        if let object = Self.aiCapabilityObject(understand.json),
           let cards = object["cards"] as? [[String: Any]],
           cards.isEmpty {
            errors.append("understand(library) 没有返回卡片")
        }

        let playback = playbackCapability(["action": "status"])
        report["playback"] = Self.auditJSON(playback.json)

        let help = helpCapability([:])
        report["help"] = Self.auditJSON(help.json)

        let deliver = await deliverCapability([
            "type": "report",
            "title": "续看汇总",
            "spec": ["topic": "resume"]
        ])
        report["deliver_resume"] = Self.auditJSON(deliver.json)

        // 直接来自 Store 的检索分区：智能相簿 / 地点 / 场景 / 成果物。
        var directSearch: [String: Any] = [:]
        for kind in ["smart_album", "place", "scene", "artifact"] {
            let result = await searchCapability(["kinds": [kind], "limit": 5])
            guard let object = Self.aiCapabilityObject(result.json) else { continue }
            let sections = (object["sections"] as? [[String: Any]]) ?? []
            directSearch[kind] = [
                "ok": object["ok"] as? Bool ?? false,
                "returned": sections.reduce(0) { $0 + (($1["returned"] as? Int) ?? 0) }
            ]
        }
        report["direct_search"] = directSearch

        // 联网能力：开启时 read_url 进入工具面，但本机 / file 地址必须被拒绝。
        let previousWeb = aiConfig.webAccessEnabled
        aiConfig.webAccessEnabled = true
        let webExposed = aiToolDefinitions.map(\.name)
        let webPromptHits = legacyNames.filter {
            !["get", "understand", "navigate", "operate"].contains($0)
                && AILibraryContext.capabilitySystemPrompt(webEnabled: true).contains($0)
        }.sorted()
        let blockedLocal = await readURLTool(["url": "http://127.0.0.1:8080/"])
        let blockedFile = await readURLTool(["url": "file:///etc/passwd"])
        aiConfig.webAccessEnabled = previousWeb
        let localBlocked = Self.aiCapabilityObject(blockedLocal.json)?["ok"] as? Bool == false
        let fileBlocked = Self.aiCapabilityObject(blockedFile.json)?["ok"] as? Bool == false
        report["web"] = [
            "enabled": previousWeb,
            "exposed_when_enabled": webExposed,
            "prompt_legacy_hits": webPromptHits,
            "blocked_localhost": localBlocked,
            "blocked_file_scheme": fileBlocked
        ]
        if !localBlocked || !fileBlocked { errors.append("read_url 安全闸门未生效") }
        if !webPromptHits.isEmpty { errors.append("联网提示词仍含旧工具名") }

        report["errors"] = errors
        return report
    }

    /// 只收集当前图库真实存在的样本；没有样本的 kind 在报告里标 `no_sample`。
    private func aiRefAuditSamples() -> [AIRefKind: AIRef] {
        var samples: [AIRefKind: AIRef] = [:]

        if let photo = photos.first(where: { $0.deletedAt == nil }) {
            samples[.photo] = .photo(photo.id)
        }
        if let album = albums.first {
            samples[.album] = .album(album.id)
        }
        if let folder = folders.first {
            samples[.folder] = .folder(folder.id)
        }
        if let person = localPeople.first {
            samples[.person] = .person(person.id.uuidString)
        } else if let person = systemPeople.first {
            samples[.person] = .person(String(person.id))
        } else if let person = cloudPeople.first {
            samples[.person] = .person(person.id.uuidString)
        }
        if let scene = SceneCatalog.categories.first {
            samples[.scene] = .scene(scene.id)
        }
        if let place = placeClusters.first {
            samples[.place] = .place(place.id)
        }

        let scopeToken = Self.auditScopeToken(cinemaActiveScope)
        if let entry = (cinemaIndexes[cinemaActiveScope] ?? [:]).values.first {
            samples[.cinema] = .cinema(scope: scopeToken, entry: entry.id)
        }
        if let series = cinemaSeries.first {
            samples[.series] = .series(scope: scopeToken, id: series.id)
        }
        samples[.cinemaScope] = .cinemaScope(scopeToken)
        if let list = cinemaLists.first {
            samples[.cinemaList] = .cinemaList(list.id)
        }

        let catalog = catalogModel
        if let item = catalog.items.first,
           let sourceID = catalog.selectedSourceID ?? catalog.sources.first?.id {
            samples[.catalog] = .catalog(source: sourceID, item: item.id)
        }
        if let source = catalog.sources.first {
            samples[.catalogSource] = .catalogSource(source.id)
        }
        if let source = catalog.sources.first(where: { $0.domain == .networkCinema }) {
            samples[.networkCinemaSource] = .networkCinemaSource(source.id)
            if let item = catalog.items.first {
                samples[.networkCinema] = .networkCinema(source: source.id, item: item.id)
            }
        }
        if let person = catalog.followedPeople.first {
            samples[.catalogPerson] = .catalogPerson(person.id)
        }

        if let channel = tvModel.channels.first {
            samples[.channel] = .channel(channel.id)
            if let program = tvModel.programs(on: Date(), for: channel).first {
                samples[.program] = .program(channel: channel.id, start: program.start)
            }
        }
        if let playlist = tvModel.playlists.first {
            samples[.tvSource] = .tvSource(playlist.id)
        }

        if let album = smartAlbums.first {
            samples[.smartAlbum] = .smartAlbum(album.id)
        }
        if let trip = trips.first {
            samples[.trip] = .trip(trip.id)
        }
        if let memory = memories.first {
            samples[.memory] = .memory(memory.id)
        }
        if let mount = cloudModel.mounts.first {
            samples[.cloudMount] = .cloudMount(mount.id)
        }
        if let photo = cloudModel.photos.first,
           let mountID = photo.cloudMountID,
           let path = photo.cloudPath, !path.isEmpty {
            samples[.cloudFile] = .cloudFile(mount: mountID, path: path)
        }
        if cloudModel.mounts.count == 1,
           let mount = cloudModel.mounts.first,
           let folder = cloudModel.folders.first {
            samples[.cloudFolder] = .cloudFolder(mount: mount.id, path: folder.path)
        }

        if let artifact = aiArtifacts.first {
            samples[.artifact] = .artifact(artifact.id)
        }
        if let task = aiTaskRecords.first {
            samples[.task] = .task(task.id)
        }
        if let plan = aiPendingPlan {
            samples[.plan] = .plan(plan.id)
        }
        if let note = aiMemories.first {
            samples[.note] = .note(note.id)
        }
        if let schedule = aiSchedules.first {
            samples[.schedule] = .schedule(schedule.id)
        }
        if let job = sourceJobHistory.first {
            samples[.job] = .job(job.id)
        }
        if viewerID != nil {
            samples[.session] = .session()
        }

        samples[.library] = .library()
        return samples
    }

    private static func auditScopeToken(_ scope: CinemaScope) -> String {
        switch scope {
        case .local: return "local"
        case .mount(let id): return "mount-\(id.uuidString)"
        case .allMounts: return "all"
        }
    }
}
