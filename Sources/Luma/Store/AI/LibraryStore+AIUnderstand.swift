import Foundation
import LumaAI
import LumaDomain

extension LibraryStore {
    /// `understand`：解释人物 / 地点 / 场景的画像，并按 5.3 返回证据与诊断。
    /// 只读现有引擎（`PersonInsight` / `PlaceInsight` / 场景汇总），不写库、不联网。
    func understandTool(_ args: [String: Any]) async -> AIToolExecution {
        let rawRefs = AILibraryTools.stringArray(args["refs"])
        guard !rawRefs.isEmpty else {
            return failure("refs 不能为空；先用 search 或 get 拿到 ref")
        }
        let format = (AILibraryTools.string(args["response_format"]) ?? "normal").lowercased()
        let brief = format == "brief"
        let aspects = Set(AILibraryTools.stringArray(args["aspects"])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty })
        let limit = 5
        var cards: [[String: Any]] = []
        var errors: [[String: Any]] = []
        var photoIDs: [UUID] = []
        var insufficient = 0

        for raw in rawRefs.prefix(limit) {
            guard let ref = AIRef(rawValue: raw) else {
                var error = AIRefFailure.invalidRef(raw, reason: "不是 kind:id 形式").jsonObject
                error["ref"] = raw
                errors.append(error)
                continue
            }
            let card: AIUnderstandCard?
            switch ref.kind {
            case .person:
                card = await personUnderstand(ref)
            case .place:
                card = await placeUnderstand(ref)
            case .scene:
                card = await sceneUnderstand(ref)
            case .cinema:
                card = cinemaUnderstand(ref)
            case .catalogSource, .networkCinemaSource:
                card = catalogSourceUnderstand(ref)
            case .channel:
                card = channelUnderstand(ref)
            case .photo, .cloudFile:
                card = videoUnderstand(ref)
            case .url:
                card = await webImageUnderstand(ref, prompt: AILibraryTools.string(args["prompt"]))
            case .library:
                card = libraryUnderstand(ref)
            default:
                errors.append([
                    "ref": ref.rawValue,
                    "code": "unsupported_kind",
                    "message": "understand 目前支持 person / place / scene / library / cinema / catalog_source / network_cinema_source / channel / photo(视频) / cloud_file(视频) / url(图片)",
                    "hint": "其他对象先用 get 取事实；照片的标签与 OCR 在 get(fields: analysis)"
                ])
                continue
            }
            guard let card else {
                errors.append([
                    "ref": ref.rawValue,
                    "code": "ref_stale",
                    "message": "没有找到这个对象；可能已被删除或不在当前图库",
                    "hint": "先 search 再 understand"
                ])
                continue
            }
            if card.insufficient { insufficient += 1 }
            if ref.kind == .person, let id = UUID(uuidString: ref.components[0]) {
                photoIDs.append(id)
            }
            cards.append(card.jsonObject(brief: brief, aspects: aspects))
        }

        var payload: [String: Any] = [
            "count": cards.count,
            "cards": cards,
            "errors": errors,
            "response_format": format,
            "supported_kinds": ["person", "place", "scene", "library", "cinema",
                                "catalog_source", "network_cinema_source",
                                "channel", "photo", "cloud_file", "url"]
        ]
        if !aspects.isEmpty { payload["aspects"] = aspects.sorted() }
        let unsupportedAspects = aspects.subtracting(AIUnderstandCard.supportedAspects).sorted()
        if !unsupportedAspects.isEmpty { payload["unsupported_aspects"] = unsupportedAspects }
        if insufficient > 0 { payload["insufficient_count"] = insufficient }
        if rawRefs.count > limit {
            payload["truncated"] = true
            payload["total"] = rawRefs.count
        }

        let summary = errors.isEmpty && insufficient == 0
            ? "解释了 \(cards.count) 个对象"
            : "解释 \(cards.count) 个对象，\(errors.count + insufficient) 个无结论"
        return success(payload, summary: summary, photoIDs: photoIDs)
    }

    // MARK: - 人物

    private func personUnderstand(_ ref: AIRef) async -> AIUnderstandCard? {
        guard ref.components.count == 1 else { return nil }
        let token = ref.components[0]
        if let person = localPeople.first(where: { $0.id.uuidString == token }) {
            let insight = await localPersonInsightAsync(for: person)
            return Self.personCard(ref: ref,
                                   name: person.name,
                                   insight: insight,
                                   source: "local",
                                   companionRef: Self.personCompanionRef)
        }
        if let person = systemPeople.first(where: { String($0.id) == token }) {
            let insight = await systemPersonInsightAsync(for: person)
            return Self.personCard(ref: ref,
                                   name: person.name,
                                   insight: insight,
                                   source: "system",
                                   companionRef: Self.personCompanionRef)
        }
        if let person = cloudPeople.first(where: { $0.id.uuidString == token }) {
            let insight = cloudPersonInsight(for: person)
            return Self.personCard(ref: ref,
                                   name: person.name,
                                   insight: insight,
                                   source: "cloud",
                                   companionRef: Self.personCompanionRef)
        }
        return nil
    }

    /// 同框人物的 id 可能是本地 UUID、网盘 UUID 或 `system-<Int64>`。
    private static func personCompanionRef(_ id: String) -> String? {
        if id.hasPrefix("system-") {
            let raw = String(id.dropFirst("system-".count))
            return raw.isEmpty ? nil : AIRef.person(raw).rawValue
        }
        return UUID(uuidString: id).map { AIRef.person($0.uuidString).rawValue }
    }

    private static func personCard(ref: AIRef,
                                   name: String,
                                   insight: PersonInsight,
                                   source: String,
                                   companionRef: (String) -> String?) -> AIUnderstandCard {
        let highlights = Array(insight.highlights.prefix(5))
        let evidence = highlights.map { photo in
            AIEvidence(ref: AIRef.photo(photo.id).rawValue,
                       field: "people",
                       value: name,
                       source: source,
                       updatedAt: AIRef.timestamp(photo.capturedAt))
        }
        guard insight.totalCount > 0, !evidence.isEmpty else {
            return .insufficient(ref: ref.rawValue,
                                 message: "没有足够的照片证据来判断「\(name)」；先 search 或在人物页确认识别结果")
        }

        var aggregates: [AIUnderstandAggregate] = [
            AIUnderstandAggregate(name: "photos", value: Double(insight.photoCount), unit: "张"),
            AIUnderstandAggregate(name: "videos", value: Double(insight.videoCount), unit: "个"),
            AIUnderstandAggregate(name: "years", value: Double(insight.years.count), unit: "年")
        ]
        if let active = insight.activeYear {
            aggregates.append(AIUnderstandAggregate(name: "active_year", value: Double(active.year), unit: "年"))
        }

        var relations: [AIUnderstandRelation] = insight.companions.map {
            AIUnderstandRelation(kind: "companion",
                                 ref: companionRef($0.id),
                                 label: $0.name,
                                 count: $0.count)
        }
        for place in insight.places.prefix(3) {
            relations.append(AIUnderstandRelation(kind: "place", label: place.name, count: place.count))
        }

        var clauses: [String] = ["镜头里留下了 \(insight.totalCount.formatted()) 个瞬间"]
        if let first = insight.firstDate, let last = insight.lastDate, first != last {
            clauses.append("时间跨度是 \(Self.yearText(first))–\(Self.yearText(last))")
        }
        if let active = insight.activeYear, insight.years.count > 1 {
            clauses.append("\(active.year) 年最多（\(active.count.formatted()) 张）")
        }
        if !insight.places.isEmpty {
            clauses.append("常出现在 \(insight.places.prefix(2).map(\.name).joined(separator: "、"))")
        }
        if let companion = insight.companions.first {
            clauses.append("最常与 \(companion.name) 同框（\(companion.count) 张）")
        }

        var semantic: [AIUnderstandSemantic] = []
        if let period = insight.dominantPeriod, period.fraction >= 0.35 {
            semantic.append(AIUnderstandSemantic(label: "偏爱\(period.title)的画面",
                                                 confidence: period.fraction,
                                                 evidenceRefs: evidence.map(\.ref)))
        }

        return AIUnderstandCard(ref: ref.rawValue,
                                summary: clauses.joined(separator: "；") + "。",
                                relations: relations,
                                aggregates: aggregates,
                                semantic: semantic,
                                capabilities: AIUnderstandCapabilities(playable: false,
                                                                       actions: [],
                                                                       permissions: ["library"]),
                                evidence: evidence,
                                confidence: Self.insightConfidence(total: insight.totalCount, evidence: evidence.count),
                                freshness: ["index": AIRef.timestamp(Date())])
    }

    // MARK: - 地点

    private func placeUnderstand(_ ref: AIRef) async -> AIUnderstandCard? {
        guard ref.components.count == 1 else { return nil }
        let token = ref.components[0]
        guard let place = placeClusters.first(where: { $0.id == token || $0.title == token }) else {
            return nil
        }
        let insight = await placeInsightAsync(for: place)
        let highlights = Array(insight.highlights.prefix(5))
        let evidence = highlights.map { photo in
            AIEvidence(ref: AIRef.photo(photo.id).rawValue,
                       field: "placeCity",
                       value: insight.title,
                       source: photo.isSystem ? "system" : (photo.isCloud ? "cloud" : "local"),
                       updatedAt: AIRef.timestamp(photo.capturedAt))
        }
        guard insight.totalCount > 0, !evidence.isEmpty else {
            return .insufficient(ref: ref.rawValue,
                                 message: "「\(insight.title)」还没有足够的带定位照片作证据；先补充地名或等待定位解析")
        }

        var aggregates: [AIUnderstandAggregate] = [
            AIUnderstandAggregate(name: "photos", value: Double(insight.photoCount), unit: "张"),
            AIUnderstandAggregate(name: "videos", value: Double(insight.videoCount), unit: "个"),
            AIUnderstandAggregate(name: "visit_years", value: Double(insight.visitYearCount), unit: "年")
        ]
        if let season = insight.activeSeason, season.fraction >= 0.35 {
            aggregates.append(AIUnderstandAggregate(name: "\(season.name)季", value: season.fraction, unit: "占比"))
        }

        var relations: [AIUnderstandRelation] = insight.spots
            .filter { $0.name != insight.title }
            .map {
                AIUnderstandRelation(kind: "spot", label: $0.name, count: $0.count)
            }
        relations.append(contentsOf: insight.companions.map {
            AIUnderstandRelation(kind: "companion",
                                 ref: placeCompanionRef($0),
                                 label: $0.name,
                                 count: $0.count)
        })

        var clauses: [String] = ["在这里留下了 \(insight.totalCount.formatted()) 个瞬间"]
        if let first = insight.firstDate, let last = insight.lastDate, first != last {
            clauses.append("第一次 \(Self.yearText(first))，最近一次 \(Self.yearText(last))")
        }
        if let season = insight.activeSeason, season.fraction >= 0.35 {
            clauses.append("最常出现在\(season.name)季（\(Int((season.fraction * 100).rounded()))%）")
        }
        if let spot = insight.spots.first(where: { $0.name != insight.title }) {
            clauses.append("常出现在 \(spot.name)")
        }
        if let companion = insight.companions.first {
            clauses.append("常与 \(companion.name) 同框")
        }

        var semantic: [AIUnderstandSemantic] = insight.activities.prefix(2).map { activity in
            AIUnderstandSemantic(label: activity.title,
                                 confidence: insight.totalCount > 0
                                    ? Double(activity.count) / Double(insight.totalCount)
                                    : 0,
                                 evidenceRefs: evidence.map(\.ref))
        }
        if let period = insight.dominantPeriod, period.fraction >= 0.35 {
            semantic.append(AIUnderstandSemantic(label: "镜头多落在\(period.title)",
                                                 confidence: period.fraction,
                                                 evidenceRefs: evidence.map(\.ref)))
        }

        return AIUnderstandCard(ref: ref.rawValue,
                                summary: clauses.joined(separator: "；") + "。",
                                relations: relations,
                                aggregates: aggregates,
                                semantic: semantic,
                                capabilities: AIUnderstandCapabilities(playable: false,
                                                                       actions: [],
                                                                       permissions: ["library"]),
                                evidence: evidence,
                                confidence: Self.insightConfidence(total: insight.totalCount, evidence: evidence.count),
                                freshness: ["index": AIRef.timestamp(Date())])
    }

    private func placeCompanionRef(_ companion: PhotoCompanion) -> String? {
        Self.personCompanionRef(companion.id)
    }

    // MARK: - 场景

    private func sceneUnderstand(_ ref: AIRef) async -> AIUnderstandCard? {
        guard ref.components.count == 1 else { return nil }
        let token = ref.components[0]
        guard let category = SceneCatalog.category(id: token)
                ?? SceneCatalog.categories.first(where: { $0.title == token }) else {
            return nil
        }
        let summary = await loadSceneSummary()
        let count = summary.counts[category.id] ?? 0
        guard count > 0 else {
            return .insufficient(ref: ref.rawValue,
                                 message: "当前图库没有识别到「\(category.title)」场景的照片；先运行端侧分析")
        }

        var evidence: [AIEvidence] = []
        if let coverID = summary.coverIDs[category.id] {
            evidence.append(AIEvidence(ref: AIRef.photo(coverID).rawValue,
                                       field: "labels",
                                       value: category.title,
                                       source: isSystemScope ? "system" : "local"))
        } else if let cover = summary.covers[category.id] {
            evidence.append(AIEvidence(ref: AIRef.photo(cover.id).rawValue,
                                       field: "labels",
                                       value: category.title,
                                       source: cover.isSystem ? "system" : (cover.isCloud ? "cloud" : "local"),
                                       updatedAt: AIRef.timestamp(cover.capturedAt)))
        }
        guard !evidence.isEmpty else {
            return .insufficient(ref: ref.rawValue,
                                 message: "「\(category.title)」有 \(count) 张命中，但拿不到可引用的照片；先打开场景页刷新封面")
        }

        let total = sceneCounts.values.reduce(0, +)
        let share = total > 0 ? Double(count) / Double(total) : 0
        let facts = [
            "场景「\(category.title)」在当前图库命中 \(count.formatted()) 张照片",
            total > 0 ? "占已识别照片的 \(Int((share * 100).rounded()))%" : "已识别照片总数为 0"
        ]
        return AIUnderstandCard(ref: ref.rawValue,
                                summary: facts.joined(separator: "；") + "。",
                                aggregates: [
                                    AIUnderstandAggregate(name: "photos", value: Double(count), unit: "张"),
                                    AIUnderstandAggregate(name: "share", value: share, unit: "占比")
                                ],
                                semantic: [
                                    AIUnderstandSemantic(label: category.title,
                                                         confidence: min(0.95, 0.5 + share),
                                                         evidenceRefs: evidence.map(\.ref))
                                ],
                                capabilities: AIUnderstandCapabilities(playable: false,
                                                                       actions: [],
                                                                       permissions: ["library"]),
                                evidence: evidence,
                                confidence: Self.insightConfidence(total: count, evidence: evidence.count),
                                freshness: ["analysis": AIRef.timestamp(Date())])
    }

    // MARK: - 影院 / 资源源 / 电视 / 播放诊断

    private func cinemaUnderstand(_ ref: AIRef) -> AIUnderstandCard? {
        guard ref.components.count == 2,
              let scope = Self.cinemaScope(from: ref.components[0]),
              let id = UUID(uuidString: ref.components[1]) else {
            return nil
        }
        let entry = cinemaIndexes[scope]?[id]
            ?? cinemaIndexes.values.lazy.compactMap { $0[id] }.first
        guard let entry else { return nil }

        var diagnoses: [AIUnderstandDiagnosis] = []
        var evidence: [AIEvidence] = []
        let entryRef = ref.rawValue
        let scrapedAt = AIRef.timestamp(entry.scrapedAt)

        func addEvidence(_ field: String, _ value: String) {
            evidence.append(AIEvidence(ref: entryRef, field: field, value: value,
                                       source: "cinema", updatedAt: scrapedAt))
        }

        addEvidence("matched", entry.matched ? "true" : "false")
        addEvidence("filename", entry.file.filename)
        if let folder = entry.folderHint, !folder.isEmpty {
            addEvidence("folder_hint", folder)
        }

        if !entry.matched {
            var causes: [String] = []
            if entry.tmdbID == nil {
                causes.append("刮削没有保存 TMDB ID，无法确定作品")
            }
            if let folder = entry.folderHint, !folder.isEmpty {
                causes.append("目录「\(folder)」没有匹配到 TMDB / 豆瓣结果")
            } else {
                causes.append("文件「\(entry.file.filename)」没有解析出可匹配的作品名")
            }
            if let failed = sourceJobHistory.last(where: {
                $0.kind == .scrape && $0.phase == .failed && $0.sourceID.rawValue.contains("cinema")
            }), let message = failed.message, !message.isEmpty {
                causes.append("最近一次刮削失败：\(message)")
                addEvidence("scrape_error", message)
            }
            diagnoses.append(AIUnderstandDiagnosis(
                cause: causes.joined(separator: "；"),
                evidenceRefs: [entryRef],
                nextAction: "search_cinema_candidates 搜索候选后 apply_cinema_match；或 scrape_cinema 重新刮削（需审批）"
            ))
        } else {
            if entry.posterURL == nil {
                diagnoses.append(AIUnderstandDiagnosis(
                    cause: "已识别，但刮削结果没有海报资源",
                    evidenceRefs: [entryRef],
                    nextAction: "refresh_cinema_metadata 重新补全详情（需审批）"
                ))
            }
            if entry.overview == nil || (entry.genres ?? []).isEmpty {
                diagnoses.append(AIUnderstandDiagnosis(
                    cause: "已识别，但详情未补全：缺简介或类型",
                    evidenceRefs: [entryRef],
                    nextAction: "refresh_cinema_metadata 重新补全详情（需审批）"
                ))
            }
        }

        let playback = Self.playbackDiagnoses(
            ref: entryRef,
            filename: entry.file.filename,
            codec: entry.file.videoCodec,
            isRemote: entry.file.cloudMountID != nil,
            restricted: entry.file.cloudRestricted == true
        )
        diagnoses.append(contentsOf: playback.diagnoses)
        evidence.append(contentsOf: playback.evidence)
        if entry.file.videoCodec != nil {
            addEvidence("video_codec", entry.file.videoCodec ?? "")
        }

        let summary: String
        if let first = diagnoses.first {
            summary = "《\(entry.title)》\(first.cause)。"
        } else {
            summary = "《\(entry.title)》已识别，图片、详情与播放入口正常，未发现阻塞问题。"
        }
        return AIUnderstandCard(
            ref: entryRef,
            summary: summary,
            aggregates: [
                AIUnderstandAggregate(name: "runtime", value: Double(entry.runtime ?? 0), unit: "分钟"),
                AIUnderstandAggregate(name: "rating", value: entry.rating ?? 0, unit: "分")
            ],
            capabilities: AIUnderstandCapabilities(playable: true,
                                                   actions: [],
                                                   permissions: ["library", "cinema"]),
            diagnosis: diagnoses,
            evidence: evidence,
            confidence: diagnoses.isEmpty ? 0.9 : 0.8,
            freshness: ["scrape": scrapedAt]
        )
    }

    private func catalogSourceUnderstand(_ ref: AIRef) -> AIUnderstandCard? {
        guard ref.components.count == 1, let id = UUID(uuidString: ref.components[0]) else {
            return nil
        }
        let model = catalogModel
        guard let source = model.sources.first(where: { $0.id == id }) else { return nil }

        var diagnoses: [AIUnderstandDiagnosis] = []
        var evidence: [AIEvidence] = []
        func addEvidence(_ field: String, _ value: String) {
            let updatedAt = model.healthCheckedAt[id].map { AIRef.timestamp($0) }
            evidence.append(AIEvidence(ref: ref.rawValue, field: field, value: value,
                                       source: ref.kind.rawValue, updatedAt: updatedAt))
        }

        addEvidence("enabled", source.isEnabled ? "true" : "false")
        addEvidence("cookie_state", String(describing: source.cookieState))
        if let health = model.health[id] {
            addEvidence("health", health.rawValue)
        }
        if let latency = model.healthLatency[id] {
            addEvidence("latency_ms", String(latency))
        }

        if !source.isEnabled {
            diagnoses.append(AIUnderstandDiagnosis(
                cause: "源已停用，列表与搜索都不会返回它的内容",
                evidenceRefs: [ref.rawValue],
                nextAction: "在资源页启用该源；或 list_catalog_sources 换一个已启用的源"
            ))
        }
        if model.health[id] == .offline {
            diagnoses.append(AIUnderstandDiagnosis(
                cause: "站点当前不可达（健康检测失败）",
                evidenceRefs: [ref.rawValue],
                nextAction: "list_catalog_sources 查看其它源，或稍后重试"
            ))
        } else if model.health[id] == .limited {
            diagnoses.append(AIUnderstandDiagnosis(
                cause: "站点要求验证或触发限流，内容暂时读不到",
                evidenceRefs: [ref.rawValue],
                nextAction: "稍后重试或换源；list_catalog_sources 可查看健康状态"
            ))
        } else if model.health[id] == .needsLogin || source.cookieState.needsAttention {
            diagnoses.append(AIUnderstandDiagnosis(
                cause: source.cookieState == .missing
                    ? "站点需要登录，但还没有填写 Cookie"
                    : "站点登录态已失效，需要重新获取 Cookie",
                evidenceRefs: [ref.rawValue],
                nextAction: "在资源页更新 Cookie 后重新打开该源"
            ))
        } else if model.health[id] == nil {
            diagnoses.append(AIUnderstandDiagnosis(
                cause: "还没有做过健康检测，无法判断站点是否可用",
                evidenceRefs: [ref.rawValue],
                nextAction: "list_catalog_sources 触发检测，或 browse_catalog 打开一次"
            ))
        }

        let healthTitle = model.health[id]?.title ?? "未检测"
        return AIUnderstandCard(
            ref: ref.rawValue,
            summary: "源「\(source.name)」当前状态：\(healthTitle)；\(source.isEnabled ? "已启用" : "已停用")。",
            aggregates: [
                AIUnderstandAggregate(name: "categories", value: Double(source.categories.count), unit: "个"),
                AIUnderstandAggregate(name: "latency_ms", value: Double(model.healthLatency[id] ?? 0), unit: "ms")
            ],
            capabilities: AIUnderstandCapabilities(playable: false,
                                                   actions: [],
                                                   permissions: ["network"]),
            diagnosis: diagnoses,
            evidence: evidence,
            confidence: model.health[id] == nil ? 0.4 : 0.85,
            freshness: model.healthCheckedAt[id].map { ["health": AIRef.timestamp($0)] } ?? [:]
        )
    }

    private func channelUnderstand(_ ref: AIRef) -> AIUnderstandCard? {
        guard ref.components.count == 1,
              let channel = tvModel.channels.first(where: { $0.id == ref.components[0] }) else {
            return nil
        }
        let state = tvModel.probeState(for: channel.id)
        let report = tvModel.probeReport(for: channel.id)

        var diagnostics: [AIUnderstandDiagnosis] = []
        var evidence: [AIEvidence] = []
        func addEvidence(_ field: String, _ value: String) {
            evidence.append(AIEvidence(ref: ref.rawValue, field: field, value: value,
                                       source: "tv",
                                       updatedAt: report.map { AIRef.timestamp($0.updatedAt) }))
        }
        addEvidence("probe_state", state.rawValue)
        addEvidence("lines", String(channel.lineCount))
        addEvidence("catch_up_days", String(channel.effectiveCatchUpDays))

        if channel.streamURL.isEmpty {
            diagnostics.append(AIUnderstandDiagnosis(
                cause: "频道没有可播放的流地址",
                evidenceRefs: [ref.rawValue],
                nextAction: "list_tv_channels 换一个频道，或更新该源的播放列表"
            ))
        } else if state == .unavailable {
            diagnostics.append(AIUnderstandDiagnosis(
                cause: report?.error.map { "最近一次信号探测失败：\($0)" } ?? "最近一次信号探测没有拿到画面",
                evidenceRefs: [ref.rawValue],
                nextAction: "play_tv_channel 重试；仍失败可用 cleanup_tv_channels 清理失效频道（需审批）"
            ))
        } else if state == .idle {
            diagnostics.append(AIUnderstandDiagnosis(
                cause: "还没有探测过信号，无法确认线路是否可用",
                evidenceRefs: [ref.rawValue],
                nextAction: "在信号页探测一次，或 play_tv_channel 播放以完成探测"
            ))
        }

        if tvModel.programs(on: Date(), for: channel).isEmpty {
            diagnostics.append(AIUnderstandDiagnosis(
                cause: "今天没有节目单数据（EPG 未覆盖该频道）",
                evidenceRefs: [ref.rawValue],
                nextAction: "get_tv_guide 查看其它频道，或在电视源里更新 EPG"
            ))
        }

        var aggregates: [AIUnderstandAggregate] = [
            AIUnderstandAggregate(name: "lines", value: Double(channel.lineCount), unit: "条"),
            AIUnderstandAggregate(name: "catch_up_days", value: Double(channel.effectiveCatchUpDays), unit: "天")
        ]
        if let ttfb = report?.ttfbMilliseconds {
            aggregates.append(AIUnderstandAggregate(name: "ttfb_ms", value: Double(ttfb), unit: "ms"))
        }

        let stateTitle: String
        switch state {
        case .available: stateTitle = "信号正常"
        case .unavailable: stateTitle = "信号异常"
        case .probing: stateTitle = "正在探测"
        case .idle: stateTitle = "尚未探测"
        }
        return AIUnderstandCard(
            ref: ref.rawValue,
            summary: "频道「\(channel.name)」\(stateTitle)\(diagnostics.isEmpty ? "，未发现阻塞问题" : "")。",
            aggregates: aggregates,
            capabilities: AIUnderstandCapabilities(playable: true,
                                                   actions: [],
                                                   permissions: ["network", "tv"]),
            diagnosis: diagnostics,
            evidence: evidence,
            confidence: state == .idle ? 0.5 : 0.85,
            freshness: report.map { ["probe": AIRef.timestamp($0.updatedAt)] } ?? [:]
        )
    }

    /// 外部图片：下载后交给已配置的视觉模型描述一次，不落盘、不写库。
    private func webImageUnderstand(_ ref: AIRef, prompt: String?) async -> AIUnderstandCard? {
        guard let raw = ref.components.first, AIWebMedia.isImageURL(raw) else {
            return .insufficient(ref: ref.rawValue,
                                 message: "这个链接不是图片地址；要读网页正文请用 read_url")
        }
        guard aiConfig.webAccessEnabled else {
            return .insufficient(ref: ref.rawValue,
                                 message: "联网未开启；请在「助手设置 › 工具」里打开「联网能力」")
        }
        do {
            let summary = try await AIWebMedia.describe(imageURL: raw,
                                                        prompt: prompt,
                                                        config: aiConfig,
                                                        apiKey: aiAPIKey)
            return AIUnderstandCard(
                ref: ref.rawValue,
                summary: summary,
                capabilities: AIUnderstandCapabilities(playable: false,
                                                       actions: [],
                                                       permissions: ["network"]),
                evidence: [AIEvidence(ref: ref.rawValue,
                                      field: "image_url",
                                      value: raw,
                                      source: "web",
                                      updatedAt: AIRef.timestamp(Date()))],
                confidence: 0.7,
                freshness: ["web": AIRef.timestamp(Date())]
            )
        } catch {
            return .insufficient(ref: ref.rawValue, message: error.localizedDescription)
        }
    }

    private func videoUnderstand(_ ref: AIRef) -> AIUnderstandCard? {
        let photo: PhotoItem?
        if ref.kind == .photo {
            guard ref.components.count == 1,
                  let id = UUID(uuidString: ref.components[0]) else { return nil }
            photo = anyPhoto(id: id)
        } else {
            guard ref.components.count == 2 else { return nil }
            let path = ref.components[1]
            photo = cloudModel.photos.first(where: { $0.cloudPath == path })
        }
        guard let photo else { return nil }
        guard photo.isVideo else {
            return .insufficient(ref: ref.rawValue,
                                 message: "这是一张照片，不涉及播放转码；用 get(fields: analysis) 查看标签与 OCR")
        }

        let playback = Self.playbackDiagnoses(
            ref: ref.rawValue,
            filename: photo.displayFilename,
            codec: photo.videoCodec,
            isRemote: photo.isCloud,
            restricted: photo.cloudRestricted == true
        )
        var evidence = playback.evidence
        evidence.append(AIEvidence(ref: ref.rawValue,
                                   field: "duration",
                                   value: String(format: "%.1f", photo.duration ?? 0),
                                   source: photo.isCloud ? "cloud" : (photo.isSystem ? "system" : "local"),
                                   updatedAt: AIRef.timestamp(photo.addedAt)))
        let summary = playback.diagnoses.isEmpty
            ? "「\(photo.displayTitle)」可以直接播放，未发现容器或编码问题。"
            : "「\(photo.displayTitle)」\(playback.diagnoses[0].cause)。"
        return AIUnderstandCard(
            ref: ref.rawValue,
            summary: summary,
            capabilities: AIUnderstandCapabilities(
                playable: true,
                actions: [],
                permissions: photo.isCloud ? ["cloud"] : ["library"]
            ),
            diagnosis: playback.diagnoses,
            evidence: evidence,
            confidence: playback.diagnoses.isEmpty ? 0.75 : 0.85,
            freshness: ["index": AIRef.timestamp(Date())]
        )
    }

    private struct PlaybackDiagnosisResult {
        var diagnoses: [AIUnderstandDiagnosis]
        var evidence: [AIEvidence]
    }

    /// 只用文件名 / 容器 / 已存编码判断，不跑 ffprobe；探测结果缺失时如实说明。
    private static func playbackDiagnoses(ref: String,
                                         filename: String,
                                         codec: String?,
                                         isRemote: Bool,
                                         restricted: Bool) -> PlaybackDiagnosisResult {
        var diagnoses: [AIUnderstandDiagnosis] = []
        var evidence: [AIEvidence] = []
        let ext = (filename as NSString).pathExtension.lowercased()
        let container = ext.isEmpty ? "unknown" : ext
        func addEvidence(_ field: String, _ value: String) {
            evidence.append(AIEvidence(ref: ref, field: field, value: value, source: "playback"))
        }
        addEvidence("container", container)
        if let codec, !codec.isEmpty { addEvidence("video_codec", codec) }

        if restricted {
            diagnoses.append(AIUnderstandDiagnosis(
                cause: "源站把文件标记为受限内容，播放与下载都会被拒绝",
                evidenceRefs: [ref],
                nextAction: "换一个来源或回到源站解除限制；get(cloud_file) 可确认受限状态"
            ))
        }

        let nativeContainers: Set<String> = ["mp4", "m4v", "mov", "qt"]
        let normalizedCodec = (codec ?? "").uppercased()
        let nativeCodecs = ["H.264", "AVC", "HEVC", "H.265", "PRORES"]
        let codecIsNative = nativeCodecs.contains { normalizedCodec.contains($0) }
        let codecKnown = !normalizedCodec.isEmpty

        if !nativeContainers.contains(container) {
            let cause: String
            if codecKnown, !codecIsNative {
                cause = "容器 \(container.uppercased()) 与编码 \(codec ?? "") 都不能被系统播放器直接解码，需要重编码为 H.264"
            } else {
                cause = "容器 \(container.uppercased()) 不在系统播放器白名单，播放前需要转封装为 HLS"
            }
            diagnoses.append(AIUnderstandDiagnosis(
                cause: cause,
                evidenceRefs: [ref],
                nextAction: "直接 play 会自动转封装；仍失败会降级重编码（需要 ffmpeg）"
            ))
        } else if codecKnown, !codecIsNative {
            diagnoses.append(AIUnderstandDiagnosis(
                cause: "编码 \(codec ?? "") 系统播放器不能直接解码，需要重编码为 H.264",
                evidenceRefs: [ref],
                nextAction: "直接 play 会自动重编码（需要 ffmpeg）"
            ))
        } else if !codecKnown {
            diagnoses.append(AIUnderstandDiagnosis(
                cause: "没有已保存的视频编码信息，无法确认能否直接播放",
                evidenceRefs: [ref],
                nextAction: "play 一次让播放器完成探测；get(session) 可查看当前播放状态"
            ))
        } else if isRemote {
            diagnoses.append(AIUnderstandDiagnosis(
                cause: "远端来源要通过本机代理边下边播，起播速度取决于网络而不是编码",
                evidenceRefs: [ref],
                nextAction: "网络稳定时重试；get(cloud_mount) 可查看挂载与索引状态"
            ))
        }
        return PlaybackDiagnosisResult(diagnoses: diagnoses, evidence: evidence)
    }

    private static func cinemaScope(from token: String) -> CinemaScope? {
        if token == "local" { return .local }
        if token.hasPrefix("mount-"),
           let id = UUID(uuidString: String(token.dropFirst("mount-".count))) {
            return .mount(id)
        }
        return nil
    }

    // MARK: - 工具

    /// 聚合可信度：只反映样本量，不替代证据；无证据时为 0。
    private static func insightConfidence(total: Int, evidence: Int) -> Double {
        guard evidence > 0, total > 0 else { return 0 }
        let sample = min(1, Double(total) / 50)
        return min(0.95, 0.55 + sample * 0.3 + Double(evidence) * 0.02)
    }

    private static func yearText(_ date: Date) -> String {
        String(Calendar.current.component(.year, from: date))
    }
}
