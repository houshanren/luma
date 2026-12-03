import Foundation

/// 指认：用 @ 明确指定「就是这张 / 这一段」，不靠模型猜。
extension LibraryStore {
    var aiMentionedPhotos: [PhotoItem] {
        aiMentionedPhotoIDs.compactMap { anyPhoto(id: $0) }
    }

    /// 输入 @ 时的候选：选中优先，其次是当前可见范围。
    func aiMentionCandidates(_ query: String, limit: Int = 6) -> [PhotoItem] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var seen = Set<UUID>()
        var result: [PhotoItem] = []

        func consider(_ photo: PhotoItem) {
            guard result.count < limit, seen.insert(photo.id).inserted else { return }
            guard keyword.isEmpty
                    || photo.originalName.lowercased().contains(keyword)
                    || photo.filename.lowercased().contains(keyword) else { return }
            result.append(photo)
        }

        if selection.isEmpty {
            for photo in visiblePhotos.prefix(60) { consider(photo) }
        } else {
            for id in selection {
                if let photo = anyPhoto(id: id) { consider(photo) }
            }
            for photo in visiblePhotos.prefix(60) { consider(photo) }
        }
        return result
    }

    func pinAIMention(_ photo: PhotoItem) {
        if !aiMentionedPhotoIDs.contains(photo.id) {
            aiMentionedPhotoIDs.append(photo.id)
        }
        refreshAIContextCapsules()
    }

    /// 输入 @ 时的实体候选：人物 / 地点 / 影院（当前作用域）/ 频道（已加载时）。
    /// 已指认的跳过；只给稳定 ref 与展示文案，真正解析仍走 get / understand / play。
    func aiMentionEntityCandidates(_ query: String, limit: Int = 4) -> [AIMentionEntity] {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pinned = Set(aiMentionedEntities.map(\.id))
        var result: [AIMentionEntity] = []

        func consider(_ entity: AIMentionEntity?) {
            guard let entity, result.count < limit, !pinned.contains(entity.id) else { return }
            guard keyword.isEmpty || entity.title.lowercased().contains(keyword) else { return }
            result.append(entity)
        }

        for person in visibleLocalPeople.prefix(60) {
            consider(AIMentionEntity(kind: .person,
                                     rawID: person.id.uuidString,
                                     title: person.name,
                                     subtitle: "\(person.assetIDs.count) 张",
                                     ref: AIRef.person(person.id.uuidString).rawValue))
        }

        if result.count < limit {
            for cluster in placeGroups.flatMap(\.clusters).prefix(60) {
                consider(AIMentionEntity(kind: .place,
                                         rawID: cluster.id,
                                         title: cluster.title,
                                         subtitle: "\(cluster.count) 张",
                                         ref: AIRef.place(cluster.id).rawValue))
            }
        }

        if result.count < limit, let index = cinemaIndexes[cinemaActiveScope] {
            let scope = Self.aiCinemaScopeToken(cinemaActiveScope)
            let entries = index.values.sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            }
            for entry in entries.prefix(60) {
                let detail = [entry.year.map(String.init),
                              entry.kind == .movie ? "电影" : "剧集"]
                    .compactMap { $0 }
                    .joined(separator: " · ")
                consider(AIMentionEntity(kind: .cinema,
                                         rawID: entry.id.uuidString,
                                         title: entry.title,
                                         subtitle: detail,
                                         ref: AIRef.cinema(scope: scope, entry: entry.id).rawValue))
            }
        }

        if result.count < limit {
            for channel in tvModel.channels.prefix(120) {
                consider(AIMentionEntity(kind: .channel,
                                         rawID: channel.id,
                                         title: channel.name,
                                         subtitle: channel.group,
                                         ref: AIRef.channel(channel.id).rawValue))
            }
        }

        return result
    }

    func pinAIMentionEntity(_ entity: AIMentionEntity) {
        guard !aiMentionedEntities.contains(where: { $0.id == entity.id }) else { return }
        aiMentionedEntities.append(entity)
        // 指认太多反而稀释重点：最多 6 个，超出丢弃最早的一个。
        if aiMentionedEntities.count > 6 {
            aiMentionedEntities.removeFirst(aiMentionedEntities.count - 6)
        }
        refreshAIContextCapsules()
    }

    func unpinAIMentionEntity(_ id: String) {
        aiMentionedEntities.removeAll { $0.id == id }
        refreshAIContextCapsules()
    }

    func unpinAIMention(_ id: UUID) {
        aiMentionedPhotoIDs.removeAll { $0 == id }
        refreshAIContextCapsules()
    }

    func pinAIMentionTimecode(_ seconds: Double) {
        aiMentionedTimecode = max(0, seconds)
        refreshAIContextCapsules()
    }

    func unpinAIMentionTimecode() {
        aiMentionedTimecode = nil
        refreshAIContextCapsules()
    }

    func clearAIMentions() {
        aiMentionedPhotoIDs = []
        aiMentionedTimecode = nil
        aiMentionedEntities = []
        refreshAIContextCapsules()
    }

    /// 当前视频播放位置；不在看视频时为 nil。
    var aiViewerTimecode: Double? {
        guard let photo = viewerPhoto, photo.isVideo else { return nil }
        let time = viewerModel.videoPlayer.currentTime
        return time > 0 ? time : nil
    }

    var aiViewerTimecodeLabel: String? {
        aiViewerTimecode.map { Self.aiTimecodeText($0) }
    }

    /// 从输入文本里补捞 @文件名、@mm:ss 与 @实体名：手动输入也能指认。
    func pinMentionsFromText(_ text: String) {
        if let seconds = Self.parseAITimecode(text), viewerPhoto?.isVideo == true,
           aiMentionedTimecode == nil {
            aiMentionedTimecode = seconds
        }
        let tokens = Self.mentionTokens(in: text)
        guard !tokens.isEmpty else { return }

        // 实体（人物 / 地点 / 影院 / 频道）先匹配：手打的 @名字 与面板点选等价。
        for token in tokens {
            guard aiMentionedEntities.count < 6 else { break }
            let value = token.lowercased()
            guard value.count >= 2 else { continue }
            guard let entity = aiMentionEntityCandidates(token, limit: 1).first,
                  entity.title.lowercased().hasPrefix(value) else { continue }
            pinAIMentionEntity(entity)
        }

        guard aiMentionedPhotoIDs.count < 8 else {
            refreshAIContextCapsules()
            return
        }
        var seen = Set(aiMentionedPhotoIDs)
        var pool: [PhotoItem] = []
        for id in selection {
            if let photo = anyPhoto(id: id) { pool.append(photo) }
        }
        pool.append(contentsOf: visiblePhotos.prefix(120))
        for photo in pool {
            guard seen.insert(photo.id).inserted else { continue }
            let name = photo.originalName.lowercased()
            let filename = photo.filename.lowercased()
            if tokens.contains(where: { token in
                let value = token.lowercased()
                return value.count >= 2 && (name.hasPrefix(value) || filename.hasPrefix(value))
            }) {
                aiMentionedPhotoIDs.append(photo.id)
                if aiMentionedPhotoIDs.count >= 8 { break }
            }
        }
        refreshAIContextCapsules()
    }

    /// 组装进提示词的指认段落；胶囊被关掉时整段不出现。
    func aiMentionPrompt() -> String {
        guard isAIContextEnabled(.mention) else { return "" }
        var blocks: [String] = []
        let photos = aiMentionedPhotos.prefix(8)
        if !photos.isEmpty {
            let lines = photos.map { photo in
                "- @\(photo.originalName)（\(photo.isVideo ? "视频" : "照片")）"
            }
            blocks.append("【用户指认】以下对象由用户用 @ 明确指定，回答与操作优先引用它们：\n"
                          + lines.joined(separator: "\n"))
        }
        if let timecode = aiMentionedTimecode {
            blocks.append("【指认时间点】当前视频 \(Self.aiTimecodeText(timecode))；"
                          + "问题里的「这里 / 这段 / 这个画面」都以该时间点为准。")
        }
        if !aiMentionedEntities.isEmpty {
            let lines = aiMentionedEntities.map(\.promptLine)
            blocks.append("【用户指认 · 实体】以下对象由用户用 @ 明确指定；"
                          + "直接用这些 ref 调 get / understand / play，不要按名字重新猜：\n"
                          + lines.joined(separator: "\n"))
        }
        return blocks.joined(separator: "\n")
    }

    // MARK: - 解析

    static func aiTimecodeText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// 影院 ref 的作用域段：与 `LibraryAIRefResolver` 的拼接规则保持一致。
    private static func aiCinemaScopeToken(_ scope: CinemaScope) -> String {
        switch scope {
        case .local: return "local"
        case .mount(let id): return "mount-\(id.uuidString)"
        case .allMounts: return "all"
        }
    }

    static func parseAITimecode(_ text: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: "@(\\d{1,3}):([0-5]\\d)") else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let minuteRange = Range(match.range(at: 1), in: text),
              let secondRange = Range(match.range(at: 2), in: text),
              let minutes = Int(text[minuteRange]),
              let seconds = Int(text[secondRange]) else { return nil }
        return Double(minutes * 60 + seconds)
    }

    private static func mentionTokens(in text: String) -> [String] {
        text.split(whereSeparator: { $0 == "@" || $0.isWhitespace })
            .map { token in
                String(token.prefix { !"@，。,.!?！？、；;：:".contains($0) })
            }
            .filter { !$0.isEmpty && $0.count <= 40 && !$0.allSatisfy(\.isNumber) }
    }
}
