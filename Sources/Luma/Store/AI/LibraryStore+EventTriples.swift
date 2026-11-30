import AppKit
import Foundation
import LumaAI
import LumaContentCore

/// 一条事件三元组识别结果：活动 / 参与者 / 地点类型。
/// 参与者只作展示参考（「和谁」以人脸聚类为准），写回时只落活动与地点类型。
struct PhotoEventTriple: Identifiable, Equatable, Codable {
    let photoID: UUID
    var activity: String
    var participants: String
    var setting: String
    /// 模型自评 0–1：同一组均值偏低时在核对面板里标「建议看一眼」。
    var confidence: Double

    var id: UUID { photoID }
}

/// 按「活动 + 地点类型」聚成的事件组：识别一张就并进对应组，界面即时可见。
struct PhotoEventGroup: Identifiable, Equatable {
    var activity: String
    var setting: String
    var participants: [String]
    var photoIDs: [UUID]
    var cover: PhotoItem?
    var averageConfidence: Double

    var id: String { "\(activity)·\(setting)" }
    var needsReview: Bool { averageConfidence < 0.65 }
    var title: String { setting.isEmpty ? activity : "\(activity) · \(setting)" }
}

extension LibraryStore {
    // MARK: - 入口

    /// 侧边栏相册 / 文件夹：整批识别，边识别边写入，不弹确认。
    func presentEventTripleScan(albumID: UUID? = nil, folderID: UUID? = nil) {
        let item: SidebarItem
        if let albumID {
            item = .album(albumID)
        } else if let folderID {
            item = .folder(folderID)
        } else {
            return
        }
        let targets = photos(for: item).filter { $0.deletedAt == nil && !$0.isVideo }
        startEventScan(targets: targets,
                       scopeTitle: Self.eventScopeTitle(for: item, albums: albums, folders: folders))
    }

    /// 选中的照片：直接开跑。
    func startEventTripleScan(photoIDs: Set<UUID>) {
        let targets = photoIDs.compactMap { anyPhoto(id: $0) }
            .filter { $0.deletedAt == nil && !$0.isVideo }
            .sorted { $0.capturedAt > $1.capturedAt }
        startEventScan(targets: targets, scopeTitle: "选中的 \(targets.count) 项")
    }

    /// 系统图库（「照片」）的相簿 / 文件夹：只读，三元组存进拾光本机数据库。
    func presentSystemEventTripleScan(albumID: Int64? = nil, folderID: Int64? = nil) {
        let item: SidebarItem
        let title: String
        if let albumID {
            item = .systemAlbum(albumID)
            title = systemAlbum(id: albumID)?.name ?? "系统相簿"
        } else if let folderID {
            item = .systemFolder(folderID)
            title = systemFolders.first(where: { $0.id == folderID })?.name ?? "系统文件夹"
        } else {
            return
        }
        let targets = photos(for: item).filter { $0.deletedAt == nil && !$0.isVideo }
        startEventScan(targets: targets, scopeTitle: title)
    }

    /// 核对面板上的「重新识别」：沿用上一批照片与范围名。
    func rerunEventScan() {
        guard !lastEventScanTargets.isEmpty else { return }
        startEventScan(targets: lastEventScanTargets, scopeTitle: lastEventScanTitle)
    }

    func cancelEventScan() {
        eventScanCancelled = true
        eventScanTask?.cancel()
        eventScanTask = nil
        flushEventWrites()
        AIAssistCenter.shared.cancelEventScan()
    }

    private func startEventScan(targets: [PhotoItem], scopeTitle: String) {
        guard !targets.isEmpty else {
            showToast("这个范围里没有可识别的照片")
            return
        }
        guard eventVisionConfig() != nil else {
            showToast("事件识别需要可看图的本地档位：到「设置 › 本地模型」换 4B / 3B / 8B")
            return
        }
        guard aiAssistAvailability.isReady else {
            showToast(aiAssistAvailability.hint ?? "AI 不可用")
            return
        }
        let center = AIAssistCenter.shared
        let writableAny = targets.contains { canWriteEventKeywords(for: $0) }
        guard center.beginEventScan(scopeTitle: scopeTitle,
                                    total: targets.count,
                                    storedLocally: !writableAny) else { return }
        lastEventScanTargets = targets
        lastEventScanTitle = scopeTitle
        eventScanCancelled = false
        pendingEventWrites.removeAll()
        pendingEventWriteBefore.removeAll()
        eventScanTask?.cancel()
        eventScanTask = Task { [weak self] in
            guard let self else { return }
            await self.analyzePhotoEvents(targets: targets, scopeTitle: scopeTitle)
        }
    }

    // MARK: - 执行

    /// 逐张看压缩缩略图：识别一张就追加到事件卡，并立刻写入关键词（只读范围写进拾光数据库）。
    func analyzePhotoEvents(targets: [PhotoItem], scopeTitle: String) async {
        guard let config = eventVisionConfig() else {
            AIAssistCenter.shared.finishEventScan(error: "本地模型没有可看图的档位")
            return
        }
        let center = AIAssistCenter.shared
        let libraryPath = (LibraryPaths.containerLibraryURL ?? LibraryPaths.root)
            .standardizedFileURL.path
        let jobID = beginSourceJob(
            SourceJob(sourceID: .library(libraryPath),
                      kind: .analyze,
                      title: "识别事件 · \(scopeTitle)"),
            cancel: { [weak self] in
                Task { @MainActor in self?.cancelEventScan() }
            }
        )
        let startedAt = Date()
        var recognized = 0
        var localStore: [UUID: PhotoEventTriple] = [:]

        for (index, photo) in targets.enumerated() {
            if eventScanCancelled || Task.isCancelled { break }
            let status = analysisJobMessage(done: index,
                                            total: targets.count,
                                            filename: photo.filename,
                                            startedAt: startedAt)
            center.updateEventScan(done: index, total: targets.count, status: status)
            updateSourceJob(jobID, completed: index, total: targets.count, message: status)

            guard let dataURL = await eventImageDataURL(for: photo) else { continue }
            let request = AIChatRequest(
                config: config,
                apiKey: aiAPIKey,
                messages: [
                    AIRequestMessage(role: "system", text: Self.eventTriplePrompt),
                    AIRequestMessage(role: "user",
                                     text: "请标注这张照片的事件。",
                                     images: [dataURL])
                ]
            )
            do {
                let completion = try await AIChatProviderFactory.make(config: config).complete(request)
                if let triple = Self.parseEventTriple(completion.content, photoID: photo.id) {
                    recognized += 1
                    // 识别一个出现一个：先让卡片长出来，再写关键词 / 存本机。
                    center.appendEventTriple(triple, cover: photo)
                    if canWriteEventKeywords(for: photo) {
                        queueEventWrite(triple, for: photo)
                        if pendingEventWrites.count >= 16 { flushEventWrites() }
                    } else {
                        localStore[photo.id] = triple
                        if localStore.count >= 50 {
                            persistEventTriples(localStore)
                            localStore.removeAll()
                        }
                    }
                }
            } catch {
                if Task.isCancelled || eventScanCancelled { break }
                Diagnostics.record("事件识别失败 \(photo.filename)：\(error.localizedDescription)")
            }
            center.updateEventScan(done: index + 1, total: targets.count, status: status)
            updateSourceJob(jobID, completed: index + 1, total: targets.count, message: status)
        }

        flushEventWrites()
        if !localStore.isEmpty { persistEventTriples(localStore) }
        eventScanTask = nil

        if eventScanCancelled || Task.isCancelled {
            cancelSourceJob(jobID)
            center.finishEventScan(error: "已取消，已识别 \(recognized) 张")
        } else {
            finishSourceJob(jobID, message: "识别 \(recognized) / \(targets.count) 张")
            center.finishEventScan()
            if center.eventStoredLocally {
                showToast("已识别 \(recognized) 张，结果已存本机（原库只读）")
            } else {
                showToast("已识别 \(recognized) 张，活动与地点已写入关键词")
            }
        }
        Diagnostics.record("事件三元组：\(scopeTitle) 识别 \(recognized) / \(targets.count) 张",
                           level: .standard)
    }

    /// 本地照片直接取缩略图；网盘照片先拉缩略图再编码。
    private func eventImageDataURL(for photo: PhotoItem) async -> String? {
        if !photo.isCloud {
            return await Task.detached(priority: .utility) {
                AIImageEncoder.jpegDataURL(for: photo, maxPixel: 768, quality: 0.7)
            }.value
        }
        guard let image = await cloudThumbnail(for: photo),
              let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        return await Task.detached(priority: .utility) {
            AIImageEncoder.jpegDataURL(cgImage: cgImage, maxPixel: 768, quality: 0.7)
        }.value
    }

    // MARK: - 写回

    private func queueEventWrite(_ triple: PhotoEventTriple, for photo: PhotoItem) {
        var keywords = pendingEventWrites[photo.id] ?? []
        for keyword in [triple.activity, triple.setting]
        where !keyword.isEmpty && !keywords.contains(keyword) {
            keywords.append(keyword)
        }
        pendingEventWrites[photo.id] = keywords
        if pendingEventWriteBefore[photo.id] == nil {
            pendingEventWriteBefore[photo.id] = photo
        }
    }

    /// 能不能把关键词落到这张照片上：
    /// - 拾光本地库：直接写 `assets`；
    /// - 官方「照片」库（当前打开的是原生库）：写拾光叠加层 `asset_overlays`，不改 Photos.sqlite；
    /// - 网盘：关键词存拾光本机 settings（`cloud_marks`），界面照常显示；
    /// - 其它只读情况：返回 false，改存三元组表。
    private func canWriteEventKeywords(for photo: PhotoItem) -> Bool {
        if photo.isCloud { return true }
        if isSystemPhotoID(photo.id) { return canEditNativeOverlay }
        return !isReadOnlyScope
    }

    /// 攒一批再落盘：避免每张都整库保存。一次 flush 只记一步撤销。
    private func flushEventWrites() {
        guard !pendingEventWrites.isEmpty else { return }
        var changedLocal = false
        for (id, keywords) in pendingEventWrites where !keywords.isEmpty {
            if isSystemPhotoID(id) {
                guard canEditNativeOverlay, var list = systemPhoto(id: id)?.keywords else { continue }
                let original = list
                for keyword in keywords where !list.contains(keyword) {
                    list.append(keyword)
                }
                guard list != original else { continue }
                setSystemKeywords(list, ids: [id])
            } else if cloudPhoto(id: id) != nil {
                updateCloudKeywords([id]) { tags in
                    let original = tags
                    for keyword in keywords where !tags.contains(keyword) {
                        tags.append(keyword)
                    }
                    return tags != original
                }
            } else if let index = photos.firstIndex(where: { $0.id == id }) {
                var list = photos[index].keywords ?? []
                let original = list
                for keyword in keywords where !list.contains(keyword) {
                    list.append(keyword)
                }
                if list != original {
                    photos[index].keywords = list
                    changedLocal = true
                }
            }
        }
        let beforePhotos = pendingEventWriteBefore
        pendingEventWrites.removeAll()
        pendingEventWriteBefore.removeAll()
        guard changedLocal else { return }
        save()
        recordUndo("写入事件关键词", beforePhotos: beforePhotos)
    }

    /// 只读范围（系统图库 / 网盘 / 官方库补充层）：三元组存进拾光自己的数据库。
    private func persistEventTriples(_ triples: [UUID: PhotoEventTriple]) {
        guard !triples.isEmpty else { return }
        var merged = Self.savedEventTriples()
        for (id, triple) in triples { merged[id] = triple }
        guard let data = try? JSONEncoder().encode(merged),
              let json = String(data: data, encoding: .utf8) else { return }
        metadataStore?.setSettingAsync(Self.eventTriplesKey, json)
    }

    /// 读回存进拾光数据库的事件三元组（查看器 / 助手以后可以直接引用）。
    static func savedEventTriples() -> [UUID: PhotoEventTriple] {
        guard let json = LibraryStore.current?.metadataStore?.setting(eventTriplesKey),
              let data = json.data(using: .utf8),
              let map = try? JSONDecoder().decode([UUID: PhotoEventTriple].self, from: data) else {
            return [:]
        }
        return map
    }

    static let eventTriplesKey = "event.triples.v1"

    // MARK: - 档位与解析

    /// 事件识别只用本地可看图档位：照片不上云；当前档不可看图时自动挑已装的最小可看图档。
    private func eventVisionConfig() -> AIConfig? {
        guard aiConfig.provider == .local else { return nil }
        let runtime = LocalLLMRuntime.shared
        let installedVision = LocalLLMRuntime.options
            .filter { $0.supportsVision && runtime.installedModels.contains($0.id) }
        guard let pick = installedVision.first(where: { $0.id == aiConfig.model })
                ?? installedVision.sorted(by: { $0.bytes < $1.bytes }).first else { return nil }
        var config = aiConfig
        config.model = pick.id
        config.includeImages = true
        config.maxTokens = max(config.maxTokens, 200)
        return config
    }

    static let eventTriplePrompt = """
    你是照片事件标注器。看照片，给一个事件三元组：
    - activity：正在发生的事，4–8 个汉字，写具体动作（如「抱娃自拍」「海边散步」「切生日蛋糕」）
    - participants：画面里的人，只写人数与年龄 / 性别，多个用「、」分隔（如「一名成年男性、一名婴儿」）；没有人写「无人」
    - setting：地点类型，只写一类（室内 / 室外 / 餐厅 / 客厅 / 海滩 / 街道 / 公园 / 商场 / 车厢 / 办公室 / 学校 / 运动场）
    - confidence：0 到 1，看不清就写低分
    只输出一行 JSON，不要解释：{"activity":"...","participants":"...","setting":"...","confidence":0.8}
    """

    static func parseEventTriple(_ text: String, photoID: UUID) -> PhotoEventTriple? {
        guard let object = AIAssistCenter.jsonObject(from: text) else { return nil }
        func field(_ key: String, limit: Int) -> String {
            let raw = (object[key] as? String ?? "")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return String(raw.prefix(limit))
        }
        let activity = field("activity", limit: 12)
        let setting = field("setting", limit: 8)
        guard !activity.isEmpty || !setting.isEmpty else { return nil }
        let participants = field("participants", limit: 30)
        let rawConfidence: Double = {
            if let value = object["confidence"] as? Double { return value }
            if let value = object["confidence"] as? Int { return Double(value) }
            if let value = object["confidence"] as? String { return Double(value) ?? 0.6 }
            return 0.6
        }()
        return PhotoEventTriple(photoID: photoID,
                                activity: activity,
                                participants: participants.isEmpty ? "无人" : participants,
                                setting: setting,
                                confidence: min(1, max(0, rawConfidence)))
    }

    private static func eventScopeTitle(for item: SidebarItem,
                                       albums: [Album],
                                       folders: [AlbumFolder]) -> String {
        switch item {
        case .album(let id):
            return albums.first(where: { $0.id == id })?.name ?? "相簿"
        case .folder(let id):
            return folders.first(where: { $0.id == id })?.name ?? "文件夹"
        default:
            return "当前范围"
        }
    }

    // MARK: - 助手工具

    /// 助手工具入口：跑完返回可读摘要；识别结果已经边识别边写入。
    func identifyEventsForTool(albumName: String?, folderName: String?) async -> String? {
        let item: SidebarItem?
        if let albumName, !albumName.isEmpty {
            item = albums.first(where: { $0.name == albumName }).map { SidebarItem.album($0.id) }
        } else if let folderName, !folderName.isEmpty {
            item = folders.first(where: { $0.name == folderName }).map { SidebarItem.folder($0.id) }
        } else {
            item = sidebarItem
        }
        guard let item else { return nil }
        let targets = photos(for: item).filter { $0.deletedAt == nil && !$0.isVideo }
        guard !targets.isEmpty, eventVisionConfig() != nil else { return nil }
        let title = Self.eventScopeTitle(for: item, albums: albums, folders: folders)
        let center = AIAssistCenter.shared
        let writableAny = targets.contains { canWriteEventKeywords(for: $0) }
        guard center.beginEventScan(scopeTitle: title,
                                    total: targets.count,
                                    storedLocally: !writableAny) else { return nil }
        lastEventScanTargets = targets
        lastEventScanTitle = title
        eventScanCancelled = false
        pendingEventWrites.removeAll()
        pendingEventWriteBefore.removeAll()
        await analyzePhotoEvents(targets: targets, scopeTitle: title)
        let groups = center.eventGroups
        guard !groups.isEmpty else { return nil }
        let lines = groups.prefix(8).map { group in
            "- \(group.title)：\(group.photoIDs.count) 张"
                + (group.participants.isEmpty ? "" : "，参与者 \(group.participants.joined(separator: "、"))")
        }
        return "「\(title)」共识别 \(groups.reduce(0) { $0 + $1.photoIDs.count }) 张：\n"
            + lines.joined(separator: "\n")
    }
}
